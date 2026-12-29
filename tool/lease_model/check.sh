#!/bin/bash
# Checks the TLA+ model of the phone lease (tool/lease_model) in TLC: every
# property of LeaseBook.tla, once without a restart of the helper and once
# with it, and then that the model is not empty: the coverage run asks that
# every branch label (Seen) of LeaseBook.tla is reached and that every action
# fires. The patient run checks the promise to a waiter in a world of the
# sessions alone. writes_fail lets a write to SQLite fail in part and asks
# that the rest holds still; lost_drop, lost_take and lost_rekey (Lost.tla)
# ask that such a failure, the helper restarting before the next write, loses
# what docs/architecture.md accepts it loses, the way <config>.counterexample
# records. forgetful walks take_device calls in flight with a desk that
# forgets whom it handed on, as the code was before 2026-11-30, and asks that
# TLC still finds NoStrandedLease violated, so the property catches what it
# caught; two_callers takes both ids of a process before its rekey for two
# callers, as the code did before 2026-12-02, and asks the same of
# NotQueuedBehindItself. The coverage run walks that world too
# (coverage_two_callers.cfg): only there do two places of one session meet in
# one queue.
# The traces run walks the model at random (Trace.tla,
# trace.cfg) and asks that traces.jsonl, which DeviceLeaseTraceTests replays on
# the book and DeviceLeaseDeskTraceTests on the desk, is what the model walks
# now. The wide runs (Wide.tla, wide_*.cfg)
# check every safety property in three worlds larger than MC's, one way each:
# two phones, a third process with A doing /clear twice, longer terms. They
# take an hour or more and run in the full tier (check.sh full) or when
# named: check.sh wide runs all three; wide_traces runs by name only.
# Exits non-zero when a property is
# violated, when a label or an action is never reached, when traces.jsonl is
# stale, when a lost_* run finds no counterexample or not the recorded one,
# when the model does not parse, or when TLC cannot be had at its pinned
# version.
#
# Usage: tool/lease_model/check.sh [fast | full | config ...]
#        (fast, the default: no_restart restart coverage patient late
#         writes_fail lost_drop lost_take lost_rekey forgetful two_callers
#         traces; full adds wide_phones wide_procs wide_time)
#        tool/lease_model/check.sh wide
#        the long runs: wide_phones wide_procs wide_time.
#        WRITE_TRACES=1 tool/lease_model/check.sh traces
#        writes traces.jsonl anew after a change of the model;
#        WRITE_COUNTEREXAMPLES=1 tool/lease_model/check.sh lost_drop ...
#        writes the counterexamples anew.
#
# Needs Java. TLC is downloaded once into tool/lease_model/build/, which git
# ignores, and its checksum is checked on every run. Each run's full output is
# build/<config>.out; a violation prints its trace.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${HERE}" || exit 2

# TLC, its download, and a world that passed before on the same files:
# ../tla/model_check.sh.
# shellcheck source-path=SCRIPTDIR source=../tla/model_check.sh
source "${HERE}/../tla/model_check.sh"
model_setup "${HERE}" "$@"
set -- ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}

# The fast tier, for a task as it works; the full tier, at a task's check,
# adds the wide worlds (task 144). wide_traces runs by name only.
FAST_WORLDS=(no_restart restart coverage patient late writes_fail lost_drop lost_take lost_rekey forgetful two_callers traces)
FULL_WORLDS=("${FAST_WORLDS[@]}" wide_phones wide_procs wide_time)
words=()
for config in "$@"; do
  if [[ "${config}" == wide ]]; then
    words+=(wide_phones wide_procs wide_time)
  else
    words+=("${config}")
  fi
done
model_tier_configs ${words[@]+"${words[@]}"}

# The traces: how many, how long, from which seed. One worker and a fixed seed
# make TLC walk the same traces every time, so the file can be checked.
TRACE_NUM=32
TRACE_DEPTH=150
TRACE_SEED=7

# Walks the model into build/traces.jsonl and compares it with traces.jsonl.
traces() {
  local out="${BUILD}/traces.out" dir="${BUILD}/traces"
  rm -rf "${dir}" "${BUILD}/states/traces" && mkdir -p "${dir}"
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config trace.cfg -simulate "file=${dir}/tr,num=${TRACE_NUM}" -depth "${TRACE_DEPTH}" \
    -seed "${TRACE_SEED}" -workers 1 -deadlock \
    -metadir "${BUILD}/states/traces" Trace.tla >"${out}" 2>&1
  local code=$? walked
  walked=$(find "${dir}" -name 'tr_*' | wc -l | tr -d ' ')
  if [[ ${code} -ne 0 || "${walked}" -ne "${TRACE_NUM}" ]] || ! grep -q '^Finished in' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Running |TLC2 Version|Progress)' "${out}"
    echo "TLC exited ${code} with ${walked} of ${TRACE_NUM} traces; full output: ${out}"
    return 1
  fi
  python3 trace.py trace.cfg "${BUILD}/traces.jsonl" "${dir}"/tr_* || return 1
  if [[ "${WRITE_TRACES:-}" == 1 ]]; then
    cp "${BUILD}/traces.jsonl" traces.jsonl
    echo "traces.jsonl written: ${TRACE_NUM} traces of ${TRACE_DEPTH} states"
  elif cmp -s "${BUILD}/traces.jsonl" traces.jsonl; then
    echo "traces.jsonl is what the model walks: ${TRACE_NUM} traces of ${TRACE_DEPTH} states"
  else
    echo "traces.jsonl is not what the model walks now: write it anew with"
    echo "  WRITE_TRACES=1 tool/lease_model/check.sh traces"
    echo "and run swift test --filter 'DeviceLease(Desk)?TraceTests'; the walk: ${BUILD}/traces.jsonl"
    return 1
  fi
}

# A run of an accepted loss: TLC must find the violation, and its shortest
# counterexample, without the places in the model TLC names, must be the one
# <config>.counterexample records. One worker makes the search, and so the
# counterexample, the same every time; the order TLC prints the variables in
# is not, and order_states.py puts them in one.
lost() {
  local config="$1" out="${BUILD}/$1.out" found="${BUILD}/$1.counterexample"
  rm -rf "${BUILD}/states/${config}"
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers 1 -deadlock \
    -metadir "${BUILD}/states/${config}" Lost.tla >"${out}" 2>&1
  local code=$?
  sed -n '/^Error: /,/states generated/p' "${out}" | grep -v 'states generated' |
    sed -E 's/ line [0-9]+, col [0-9]+ to line [0-9]+, col [0-9]+ of module [A-Za-z]+//' |
    python3 order_states.py >"${found}"
  if [[ ${code} -ne 12 && ${code} -ne 13 ]] || ! grep -q '^Error: The behavior up to this point is:' "${found}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Finished computing|Running |TLC2 Version|Progress\()' "${out}"
    echo "TLC exited ${code} and found no counterexample: the loss is gone, or the run broke; full output: ${out}"
    return 1
  fi
  if [[ "${WRITE_COUNTEREXAMPLES:-}" == 1 ]]; then
    cp "${found}" "${config}.counterexample"
    echo "${config}.counterexample written: $(grep -c '^State ' "${found}") states"
  elif cmp -s "${found}" "${config}.counterexample"; then
    echo "the accepted loss, as recorded: $(head -1 "${found}")"
  else
    diff "${config}.counterexample" "${found}"
    echo "${config}: not the recorded counterexample; read it, and if the loss is still"
    echo "the accepted one, write it anew with"
    echo "  WRITE_COUNTEREXAMPLES=1 tool/lease_model/check.sh ${config}"
    return 1
  fi
}

# The coverage world without OneCaller (coverage_two_callers.cfg): the one
# branch only it reaches, the merge of two places of one session, counts
# too. Every property is checked there as well; fails when one is violated.
coverage_two_callers() {
  local out="${BUILD}/coverage_two_callers.out"
  rm -rf "${BUILD}/states/coverage_two_callers"
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config coverage_two_callers.cfg -workers "${MODEL_WORKERS}" -deadlock \
    -metadir "${BUILD}/states/coverage_two_callers" MC.tla >"${out}" 2>&1
  local code=$?
  if [[ ${code} -eq 0 ]] && grep -q '^Model checking completed. No error has been found.' "${out}"; then
    grep -E '^[0-9]+ states generated|^Finished in' "${out}" | sed 's/^/without OneCaller: /'
    return 0
  fi
  grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Finished computing|Running |TLC2 Version|Progress\(|<<"seen")' "${out}"
  echo "TLC exited ${code} without OneCaller; full output: ${out}"
  return 1
}

# What the coverage runs missed, one line each; nothing when they missed
# nothing. The labels are the Seen("...") of LeaseBook.tla; coverage.cfg makes
# each one print itself the first time a worker reaches its branch, and a
# label printed in any of the outputs counts. The actions are TLC's own
# coverage lines of the first, "<Action ...>: distinct:generated".
coverage_gaps() {
  local out="$1"
  grep -o 'Seen("[^"]*"' LeaseBook.tla | sed 's/^Seen(//' | sort | uniq -d |
    sed 's/^/label written twice: /'
  grep -o 'Seen("[^"]*"' LeaseBook.tla | sed 's/^Seen(//' | sort -u >"${BUILD}/labels"
  sed -n 's/^<<"seen", \(".*"\)>>$/\1/p' "$@" | sort -u >"${BUILD}/seen"
  comm -23 "${BUILD}/labels" "${BUILD}/seen" | sed 's/^/branch never reached: /'
  grep -E '^<[A-Za-z]+ line [0-9]+.*>: [0-9]+:0$' "${out}" | sed 's/^/action never fired: /'
  grep -q -E '^<[A-Za-z]+ line [0-9]+.*>: [0-9]+:[0-9]+$' "${out}" ||
    echo "no action counts in the output: was -coverage given?"
}

# The invariant a world without one of the rules must break, so that the
# invariant still catches what it caught; nothing for any other world.
breaks() {
  case "$1" in
    forgetful) echo NoStrandedLease ;;
    two_callers) echo NotQueuedBehindItself ;;
  esac
}

# Checks one world; 0 when it holds what it must.
check_world() {
  local config="$1" broken out flags module code gaps
  printf '\n\033[1m▸ %s\033[0m\n' "${config}"
  if [[ "${config}" == traces ]]; then
    traces
    return
  fi
  if [[ "${config}" == lost_* ]]; then
    lost "${config}"
    return
  fi
  broken="$(breaks "${config}")"
  if [[ -n "${broken}" ]]; then
    rm -rf "${BUILD}/states/${config}"
    model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
      -config "${config}.cfg" -workers "${MODEL_WORKERS}" -deadlock \
      -metadir "${BUILD}/states/${config}" MC.tla >"${BUILD}/${config}.out" 2>&1
    if grep -q "^Error: Invariant ${broken} is violated" "${BUILD}/${config}.out"; then
      echo "${broken} violated, as recorded"
      return 0
    fi
    echo "expected ${broken} to be violated; full output: ${BUILD}/${config}.out"
    return 1
  fi
  [[ -f "${config}.cfg" ]] || {
    echo "no ${config}.cfg"
    return 1
  }
  out="${BUILD}/${config}.out"
  rm -rf "${BUILD}/states/${config}"
  flags=()
  [[ "${config}" == coverage ]] && flags=(-coverage 60)
  module=MC.tla
  # A wide run checks its liveness properties once, at the end: by default TLC
  # checks them over the graph walked so far again and again, each time longer.
  if [[ "${config}" == wide_* ]]; then
    module=Wide.tla
    flags=(-lncheck final)
  fi
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers "${MODEL_WORKERS}" -deadlock "${flags[@]+"${flags[@]}"}" \
    -metadir "${BUILD}/states/${config}" "${module}" >"${out}" 2>&1
  code=$?
  # TLC's code says a violation or a parse error, and its closing line says the
  # whole state space was looked at. Both are asked for, so that neither a run
  # cut short nor a code TLC failed to give passes for a check.
  if [[ ${code} -ne 0 ]] || ! grep -q '^Model checking completed. No error has been found.' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Finished computing|Running |TLC2 Version|Progress\(|<<"seen")' "${out}"
    echo "TLC exited ${code}; full output: ${out}"
    return 1
  fi
  grep -E '^[0-9]+ states generated|^Finished in' "${out}"
  [[ "${config}" == coverage ]] || return 0
  coverage_two_callers || return 1
  gaps="$(coverage_gaps "${out}" "${BUILD}/coverage_two_callers.out")"
  if [[ -n "${gaps}" ]]; then
    echo "${gaps}"
    echo "full output: ${out}"
    return 1
  fi
  echo "every one of $(wc -l <"${BUILD}/labels" | tr -d ' ') branch labels reached, every action fired"
  return 0
}

# What a world reads of its own, a file a line: its root module, with the
# modules it names, its .cfg, and a recorded counterexample, or for coverage
# its second world and LeaseBook.tla, whose labels coverage_gaps reads
# whatever MC.tla extends. traces.jsonl and trace.py, which are no world's
# own, every world reads. What else a world runs, world_tools names.
world_tools() {
  # traces runs trace.py: which Python, and what PYTHON* says to it.
  [[ "$1" == traces ]] || return 0
  command -v python3
  python3 -VV
  env | grep '^PYTHON' | LC_ALL=C sort
  return 0
}

world_inputs() {
  case "$1" in
    traces) printf '%s\n' Trace.tla trace.cfg ;;
    lost_*) printf '%s\n' Lost.tla "$1.cfg" "$1.counterexample" ;;
    coverage) printf '%s\n' MC.tla coverage.cfg coverage_two_callers.cfg LeaseBook.tla ;;
    wide_*) printf '%s\n' Wide.tla "$1.cfg" ;;
    *) printf '%s\n' MC.tla "$1.cfg" ;;
  esac
}

model_run_worlds "${CONFIGS[@]}"

printf '\n'
model_tier_say
if [[ ${#MODEL_FAILED[@]} -gt 0 ]]; then
  printf '\033[31mfailed: %s\033[0m\n' "${MODEL_FAILED[*]}"
  exit 1
fi
printf '\033[32mall properties hold\033[0m\n'
