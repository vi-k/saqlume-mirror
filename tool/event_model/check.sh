#!/bin/bash
# Checks the TLA+ model of how the tracker's stage events and notes reach
# the sessions (tool/event_model, Events.tla, root MC.tla). The world fixed
# asks that every property holds and that every action of the model fires
# at least once, so the model is not empty. The world clear keeps the box
# of notes as the code had it before the fix and asks that TLC still finds
# the loss README.md records; the worlds crash and twice ask for what
# README.md records as left as it is. When one of them passes, the model
# changed, and README.md is out of date. Exits non-zero when a run differs
# from what it expects, when the model does not parse, or when TLC cannot
# be had.
#
# Usage: tool/event_model/check.sh [fast | full | config ...]
#        (fixed shared clear crash twice between shared_before by default;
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
    clear) echo NoLoss ;;
    crash) echo NoLoss ;;
    twice) echo NeverTwice ;;
    between) echo NoLoss ;;
    shared_before) echo NoStranger ;;
    *) echo "" ;;
  esac
}

# Both tiers run every world: none is long (task 144).
FAST_WORLDS=(fixed shared clear crash twice between shared_before)
FULL_WORLDS=("${FAST_WORLDS[@]}")
model_tier_configs "$@"

# Checks one world; 0 when it holds what it must.
check_world() {
  local config="$1" out want workers code never
  out="${BUILD}/${config}.out"
  rm -rf "${BUILD}/states/${config}"
  want="$(expected_violation "${config}")"
  # A world with more than one violation reports the first one a worker
  # reaches, and with many workers that one varies. One worker walks
  # breadth-first in one order; these worlds stop within seconds.
  workers="${MODEL_WORKERS}"
  [[ -n "${want}" ]] && workers=1
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers "${workers}" -deadlock -coverage 60 \
    -metadir "${BUILD}/states/${config}" MC.tla >"${out}" 2>&1
  code=$?
  if [[ -n "${want}" ]]; then
    if grep -E -q "^Error: Invariant ${want} is violated" "${out}"; then
      echo "${config}: ${want} violated, as recorded"
    else
      echo "${config}: expected ${want} to be violated (TLC exited ${code}); full output: ${out}"
      return 1
    fi
    return 0
  fi
  if [[ ${code} -ne 0 ]] || ! grep -q '^Model checking completed. No error has been found' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Running |TLC2 Version|Progress|<|  line|  \|)' "${out}"
    echo "${config}: TLC exited ${code}; full output: ${out}"
    return 1
  fi
  # Every action of the world's next-state relation has fired: TLC's
  # coverage prints <Action ...>: n:m, n the distinct states it found
  # first, m the times it fired. An action whose states others reach first
  # counts n = 0 and fires all the same: m says it (task 215).
  never=$(grep -E '^<[A-Za-z]+ line .*>: [0-9]+:0$' "${out}" | sed -E 's/^<([A-Za-z]+) .*/\1/' | tr '\n' ' ')
  if [[ -n "${never}" ]]; then
    echo "${config}: never fires: ${never}; full output: ${out}"
    return 1
  fi
  # A next-state relation that is not a plain disjunction of actions is
  # reported whole, under its own name, and the check above passes with
  # nothing checked; one that TLC cannot split is reported as Next with
  # the place of the part it could not name.
  if grep -E -q '^<Next[A-Za-z]* line ' "${out}"; then
    echo "${config}: coverage names the next-state relation, not its actions; full output: ${out}"
    return 1
  fi
  echo "${config}: $(grep -E 'distinct states found, 0 states left' "${out}" | sed -E 's/.* ([0-9]+) distinct.*/\1/') states, all hold"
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
