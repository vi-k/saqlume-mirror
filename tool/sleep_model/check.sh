#!/bin/bash
# Checks the TLA+ model of how the helper holds a closed lid
# (tool/sleep_model, Sleep.tla, root MC.tla). The worlds that must hold ask
# that every property they name holds and that every action of the model
# fires at least once, so the model is not empty. The worlds with a recorded
# violation ask that TLC still finds the one README.md records; when one of
# them passes, the model changed, and README.md is out of date. Exits
# non-zero when a run differs from what it expects, when the model does not
# parse, or when TLC cannot be had.
#
# Usage: tool/sleep_model/check.sh [fast | full | config ...]
#        (every world below by default;
#         fast and full run the same worlds)
#
# Needs Java. TLC is the one tool/lease_model/check.sh pins: it is downloaded
# into tool/lease_model/build/ when missing, and its checksum is checked on
# every run. Each run's full output is build/<config>.out.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${HERE}" || exit 2

# TLC, its download, and a world that passed before on the same files:
# ../tla/model_check.sh.
# shellcheck source-path=SCRIPTDIR source=../tla/model_check.sh
source "${HERE}/../tla/model_check.sh"
model_setup "${HERE}" "$@"
set -- ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}

# The violation each recorded run must find: the first one TLC reaches.
expected_violation() {
  case "$1" in
    slow_scan) echo KeepsHold ;;
    lower_fails) echo Converges ;;
    others) echo NeverLowersOthers ;;
    stale_marker) echo NeverLowersOthers ;;
    hung_write_old) echo FlagHasMarker ;;
    hung_gone) echo FlagHasMarker ;;
    hung_trace_others) echo NeverLowersOthers ;;
    *) echo "" ;;
  esac
}

# The line TLC prints for it. TLC 1.7.4 names a violated invariant but not a
# violated temporal property, so a world that expects one names only it
# under PROPERTIES.
violation_line() {
  case "$1" in
    Converges) echo "^Error: Temporal properties were violated" ;;
    *) echo "^Error: Invariant $1 is violated" ;;
  esac
}

# The actions a world that must hold may leave unfired: the owner's pmset
# in a world without it, and a late write in a world where none outgrows
# its limit. A world with either must fire its actions as well.
idle_actions() {
  case "$1" in
    others_fail) echo "Land Finish" ;;
    hung_write) echo "" ;;
    hung_trace) echo "OtherRaise OtherLower" ;;
    *) echo "OtherRaise OtherLower Land Finish" ;;
  esac
}

# The actions that fire but find no state of their own: the renewal puts the
# bit back, and the state it gives is the one before powerd wiped it.
returning_actions() {
  echo "Renew"
}

# Both tiers run every world: none is long (task 144).
FAST_WORLDS=(
  code nogrant retry_lower others_fail hung_write hung_trace
  slow_scan lower_fails others stale_marker hung_write_old hung_gone
  hung_trace_others
)
FULL_WORLDS=("${FAST_WORLDS[@]}")
model_tier_configs "$@"

# Checks one world; 0 when it holds what it must.
check_world() {
  local config="$1" out want code never action states
  out="${BUILD}/${config}.out"
  rm -rf "${BUILD}/states/${config}"
  want="$(expected_violation "${config}")"
  # A world with more than one violation reports the first one a worker
  # reaches, and with many workers that one varies. So does coverage: a
  # state goes to the first action that reaches it, and on 2026-12-02 one
  # run of nogrant in four said TimerFire never found a state of its own.
  # One worker walks breadth-first in one order; every world here is done
  # within seconds.
  java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers 1 -deadlock -coverage 60 \
    -metadir "${BUILD}/states/${config}" MC.tla >"${out}" 2>&1
  code=$?
  if [[ -n "${want}" ]]; then
    if grep -E -q "$(violation_line "${want}")" "${out}"; then
      echo "${config}: ${want} violated, as recorded"
    else
      echo "${config}: expected ${want} to be violated (TLC exited ${code}); full output: ${out}"
      return 1
    fi
    return 0
  fi
  if [[ ${code} -ne 0 ]] || ! grep -q '^Model checking completed. No error has been found' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Running |TLC2 Version|Progress|<|  )' "${out}"
    echo "${config}: TLC exited ${code}; full output: ${out}"
    return 1
  fi
  # Every action of the next-state relation has fired: TLC's coverage
  # prints <Action ...>: n:m, n the distinct states it found and m the states
  # it generated.
  never=""
  for action in $(grep -E '^<[A-Za-z]+ line .*>: 0:' "${out}" | sed -E 's/^<([A-Za-z]+) .*/\1/'); do
    [[ " $(idle_actions "${config}") " == *" ${action} "* ]] && continue
    if [[ " $(returning_actions) " == *" ${action} "* ]] \
      && ! grep -E -q "^<${action} line .*>: 0:0\$" "${out}"; then
      continue
    fi
    never+="${action} "
  done
  if [[ -n "${never}" ]]; then
    echo "${config}: never fires: ${never}; full output: ${out}"
    return 1
  fi
  # A next-state relation that is not a plain disjunction of actions is
  # reported whole, under its own name, and the check above passes with
  # nothing checked.
  if grep -E -q '^<Next line [^(]*>: ' "${out}"; then
    echo "${config}: coverage names the next-state relation, not its actions; full output: ${out}"
    return 1
  fi
  states=$(grep -E "distinct states found, 0 states left" "${out}" | tail -1 | sed -E "s/.*generated, //; s/distinct.*//; s/[^0-9]//g")
  echo "${config}: ${states} states, all hold"
  return 0
}

# What a world reads of its own: MC.tla, with the modules it names, and its
# .cfg.
world_inputs() { printf '%s\n' MC.tla "$1.cfg"; }

if model_run_worlds "${CONFIGS[@]}"; then
  model_tier_say
  echo "all checks passed"
  exit 0
fi
model_tier_say
exit 1
