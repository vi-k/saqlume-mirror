#!/bin/bash
# Checks the TLA+ models of the tracker (tool/tracker_model) in TLC: who
# holds a task (TrackerHold.tla, root MC.tla), the stages and gates of a
# task (TrackerStages.tla, root MCStages.tla, the worlds stages*), the
# releases (TrackerReleases.tla, root MCReleases.tla, the worlds releases*)
# a task waiting on others (TrackerWaits.tla, root MCWaits.tla, the
# world waits, task 135) and a session's offers to the owner
# (TrackerOffers.tla, root MCOffers.tla, the world offers, task 167), and the
# limits of a stage's rounds and time (TrackerStageLimits.tla, root
# MCStageLimits.tla, the world limits, task 72).
# The runs that walk the rules the code and the design have (claude,
# claude_restart, codex_rules, codex_restart, resume, stages, stages_trial,
# releases, waits, offers, limits)
# ask that every property holds and that every action of the model fires at
# least once, so the model is not empty. The other runs ask that TLC still finds the
# violation README.md records for each: before, the rules the code had before
# 2026-11-30, so the properties still catch what they caught; codex, a Codex
# window's /new under the code's rules without the rules of a Codex thread;
# codex_forgetful, a restart of the helper forgetting the threads of Codex
# windows, as the code did before 2026-12-02; resume_before, a conversation
# /resume'd in another process under the rules the code had before task 179;
# stages_broken, stages_selfclose,
# stages_earlyword and releases_broken, a desk with a bug planted, so
# GateHeld, AgentDoneOnlyOnOwnersWord and PublishOnlyAsAccepted still catch
# it. When one of them passes, the model changed, and README.md is out of
# date. Exits non-zero when a run differs from what it expects, when the model
# does not parse, or when TLC cannot be had.
#
# Usage: tool/tracker_model/check.sh [fast | full | config ...]
#        (fast, the default: every world below but stages, stages_trial
#         and resume;
#         full: every world, then every mutant)
#        tool/tracker_model/check.sh mutants [name ...]
#        (the mutants of the stages, releases, waits, offers and limits
#         models in mutants/, all by default; the full tier runs them too)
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

# The root module of a world: the stages worlds have their own.
root_module() {
  case "$1" in
    stages*) echo MCStages.tla ;;
    releases*) echo MCReleases.tla ;;
    waits*) echo MCWaits.tla ;;
    offers*) echo MCOffers.tla ;;
    limits*) echo MCStageLimits.tla ;;
    *) echo MC.tla ;;
  esac
}

# The violation each recorded run must find: the first one TLC reaches.
expected_violation() {
  case "$1" in
    codex | before) echo NoOwnRefusal ;;
    codex_forgetful) echo NoStrandedHold ;;
    resume_before) echo NoStealFromLive ;;
    stages_broken) echo GateHeld ;;
    stages_selfclose | stages_earlyword) echo AgentDoneOnlyOnOwnersWord ;;
    releases_broken) echo PublishOnlyAsAccepted ;;
    *) echo "" ;;
  esac
}

# The model, its root and its world a mutant is for, by the prefix of its
# name: releases-* are mutants of the releases model, waits-* of the waits
# model, offers-* of the offers model, limits-* of the limits model,
# trial-* of the stages model in the world with the trial on s2
# (stages_trial.cfg), the others of the stages model.
mutant_model() {
  case "$1" in
    trial-*) echo "TrackerStages.tla MCStages.tla stages_trial.cfg" ;;
    releases-*) echo "TrackerReleases.tla MCReleases.tla releases.cfg" ;;
    waits-*) echo "TrackerWaits.tla MCWaits.tla waits.cfg" ;;
    offers-*) echo "TrackerOffers.tla MCOffers.tla offers.cfg" ;;
    limits-*) echo "TrackerStageLimits.tla MCStageLimits.tla limits.cfg" ;;
    *) echo "TrackerStages.tla MCStages.tla stages.cfg" ;;
  esac
}

# The mutants of the stages, releases and waits models (check.sh mutants
# [name ...]): each file mutants/<name>.mutant names a definition of its
# model ("in:"), a line of it ("- ") and what it becomes ("+ "), and the
# property TLC must find violated ("property:"); "without:" drops properties
# (names separated by spaces) from the copy of the model's world (cfg), to see
# that another one catches the mutant too. The model, its root module and its
# world come from the prefix of the name (mutant_model). The line must
# be in its definition exactly once: when the model changes there, the
# mutant has to be looked at again. A copy of the model with the one line
# changed goes to the world's own room beside its copy in build/
# (MODEL_SCRATCH) and is gone after its run; TLC runs it with one worker, so
# the first violation it names is always the same, and the heap
# model_run_worlds_jobs gives it.
# Returns non-zero when the mutant does not apply or TLC does not name its
# property.
check_mutant() {
  local name="$1" m defn want without old new copy out count missing w absent found
  local model root cfg
  # The copy of the model the world runs on: the working directory.
  m="mutants/${name}.mutant"
  if [[ ! -f "${m}" ]]; then
    echo "mutant ${name}: no ${m}"
    return 1
  fi
  read -r model root cfg <<<"$(mutant_model "${name}")"
  defn="$(sed -n 's/^in: //p' "${m}")"
  want="$(sed -n 's/^property: //p' "${m}")"
  without="$(sed -n 's/^without: //p' "${m}")"
  old="$(sed -n 's/^- //p' "${m}")"
  new="$(sed -n 's/^+ //p' "${m}")"
  # The line, counted inside its definition: a definition starts at a
  # line "Name ==" or "Name(args) ==" in the first column.
  count="$(DEFN="${defn}" OLD="${old}" awk '
    /^[A-Za-z][A-Za-z0-9_]*(\(.*\))? ==/ { d = $0; sub(/[( ].*/, "", d) }
    d == ENVIRON["DEFN"] && $0 == ENVIRON["OLD"] { n++ }
    END { print n + 0 }' "${model}")"
  missing=""
  [[ -z "${defn}" ]] && missing+=" 'in: '"
  [[ -z "${want}" ]] && missing+=" 'property: '"
  [[ -z "${old}" ]] && missing+=" '- '"
  [[ -z "${new}" ]] && missing+=" '+ '"
  if [[ -n "${missing}" ]]; then
    echo "mutant ${name}: no line${missing}; ${m}"
    return 1
  fi
  if [[ "${count}" -ne 1 ]]; then
    echo "mutant ${name}: its line is in ${defn} ${count} times, not once; ${m}"
    return 1
  fi
  # The world's own room, gone with the copy it runs on.
  copy="${MODEL_SCRATCH}"
  out="${BUILD}/mutant-${name}.out"
  rm -rf "${copy}"
  mkdir -p "${copy}"
  DEFN="${defn}" OLD="${old}" NEW="${new}" awk '
    /^[A-Za-z][A-Za-z0-9_]*(\(.*\))? ==/ { d = $0; sub(/[( ].*/, "", d) }
    d == ENVIRON["DEFN"] && $0 == ENVIRON["OLD"] { print ENVIRON["NEW"]; next }
    { print }' "${model}" >"${copy}/${model}"
  cp "${root}" "${copy}/"
  W="${without}" awk '
    BEGIN { n = split(ENVIRON["W"], w, / +/); for (k = 1; k <= n; k++) drop[w[k]] = 1 }
    { s = $0; gsub(/^ +| +$/, "", s) } s == "" || !(s in drop)' \
    "${cfg}" >"${copy}/${cfg}"
  absent=""
  for w in ${without}; do
    grep -E -q "^ *${w} *$" "${cfg}" || absent+=" ${w}"
  done
  if [[ -n "${absent}" ]]; then
    echo "mutant ${name}: ${cfg} has no${absent} to go without; ${m}"
    rm -rf "${copy}"
    return 1
  fi
  # TLC writes into the world's own room, which the verdict reads; then its
  # output goes to build/: another run of the same mutant writes there too.
  # A temporary folder of its own: TLC unpacks its standard modules there
  # under their names, and two at once tore each other's apart (task 142).
  mkdir -p "${copy}/tmp"
  (cd "${copy}" && java -XX:+UseParallelGC -Djava.io.tmpdir="${copy}/tmp" \
    ${MODEL_HEAP:+"-Xmx${MODEL_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${cfg}" -workers 1 -deadlock -metadir "${copy}/states" \
    "${root}") >"${copy}/tlc.out" 2>&1
  found=0
  grep -E -q "^Error: (Invariant|Action property) ${want} is violated" "${copy}/tlc.out" && found=1
  if ((found)); then
    mv -f "${copy}/tlc.out" "${out}"
    rm -rf "${copy}"
    echo "mutant ${name}: ${want} violated"
    return 0
  fi
  echo "mutant ${name}: expected ${want} to be violated; found: $(grep -E -m1 '^Error: ' "${copy}/tlc.out" || echo nothing); full output: ${out}"
  mv -f "${copy}/tlc.out" "${out}"
  rm -rf "${copy}"
  return 1
}

# Checks the mutants named, all of them when none is: each is the world
# mutants/<name>, several at once (tool/tla/model_check.sh says how many,
# MODEL_JOBS sets it), and one that was caught before on the same files is
# not run again.
run_mutants() {
  local names=() name m code
  for name in "$@"; do names+=("mutants/${name}"); done
  if [[ ${#names[@]} -eq 0 ]]; then
    for m in "${HERE}"/mutants/*.mutant; do names+=("mutants/$(basename "${m}" .mutant)"); done
  fi
  model_run_worlds_jobs "${names[@]}"
  code=$?
  ((code == 0)) && echo "all mutants caught"
  return ${code}
}

# The fast tier, for a task as it works: every world but the two long
# ones of the stages model (2 h 47 min and about 2.5 h) and resume of the
# holder model (25 min, 18 million states); the full tier, at a task's
# check, adds them and runs every mutant after (task 144).
FAST_WORLDS=(claude claude_restart codex codex_rules codex_restart codex_forgetful before resume_before stages_broken stages_selfclose stages_earlyword releases releases_broken waits offers limits)
FULL_WORLDS=("${FAST_WORLDS[@]}" resume stages stages_trial)
model_tier_configs "$@"

# Checks one world, or a mutant (mutants/<name>); 0 when it holds what it
# must.
check_world() {
  local config="$1" out want workers code never
  if [[ "${config}" == mutants/* ]]; then
    check_mutant "${config#mutants/}"
    return
  fi
  out="${BUILD}/${config}.out"
  rm -rf "${BUILD}/states/${config}"
  want="$(expected_violation "${config}")"
  # A world with more than one violation reports the first one a worker
  # reaches, and with many workers that one varies (codex found
  # NoStealFromLive in two runs of six). One worker walks breadth-first in
  # one order; these worlds stop within seconds.
  workers="${MODEL_WORKERS}"
  [[ -n "${want}" ]] && workers=1
  java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers "${workers}" -deadlock -coverage 60 \
    -metadir "${BUILD}/states/${config}" "$(root_module "${config}")" >"${out}" 2>&1
  code=$?
  if [[ -n "${want}" ]]; then
    # An invariant, or an action property [][A]_vars of the stages model.
    if grep -E -q "^Error: (Invariant|Action property) ${want} is violated" "${out}"; then
      echo "${config}: ${want} violated, as recorded"
    else
      echo "${config}: expected ${want} to be violated (TLC exited ${code}); full output: ${out}"
      return 1
    fi
    return 0
  fi
  if [[ ${code} -ne 0 ]] || ! grep -q '^Model checking completed. No error has been found' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Running |TLC2 Version|Progress|<)' "${out}"
    echo "${config}: TLC exited ${code}; full output: ${out}"
    return 1
  fi
  # Every action of Next has fired: TLC's coverage prints <Action ...>: n:m,
  # n the distinct states it found. A world without a restart of the helper
  # never restarts it, and one without a Codex window has no thread to write.
  never=$(grep -E '^<[A-Za-z]+ line .*>: 0:' "${out}" | sed -E 's/^<([A-Za-z]+) .*/\1/' | tr '\n' ' ')
  if grep -q 'AllowRestart = FALSE' "${config}.cfg"; then
    never="${never//Restart /}"
  fi
  if grep -q 'Codex <- MCNoCodex' "${config}.cfg"; then
    never="${never//Write /}"
  fi
  if [[ -n "${never}" ]]; then
    echo "${config}: never fires: ${never}; full output: ${out}"
    return 1
  fi
  # When Next is not a plain disjunction of actions, TLC reports it whole as
  # one action named Next, with no place inside it in parentheses, and the
  # check above passes with nothing checked. A quantified disjunct of Next is
  # named Next too, but with its place: (line col line col).
  # The guard is narrow: it knows only a spec whose next-state relation is
  # called Next, and it misses a conjunct glued on under a quantifier (a
  # disjunct "\E i : A(i) /\ X" is still named by its place). Coverage of
  # such a disjunct names it, not its actions; read the coverage lines when
  # Next changes shape.
  if grep -E -q '^<Next line [^(]*>: ' "${out}"; then
    echo "${config}: coverage names Next, not its actions; full output: ${out}"
    return 1
  fi
  echo "${config}: $(grep -E 'distinct states found, 0 states left' "${out}" | sed -E 's/.* ([0-9]+) distinct.*/\1/') states, all hold"
  return 0
}

# What a world reads of its own, a file a line: its root module, with the
# modules it names, and its .cfg. A mutant reads its .mutant, its world's
# .cfg and root module, and the module it changes, which check_mutant reads
# itself whatever the root names.
world_inputs() {
  local model root cfg
  if [[ "$1" == mutants/* ]]; then
    read -r model root cfg <<<"$(mutant_model "${1#mutants/}")"
    printf '%s\n' "${root}" "${cfg}" "$1.mutant" "${model}"
    return 0
  fi
  printf '%s\n' "$(root_module "$1")" "$1.cfg"
}

if [[ "${1:-}" == mutants ]]; then
  shift
  run_mutants "$@"
  exit $?
fi

code=0
if model_run_worlds "${CONFIGS[@]}"; then
  MODEL_TIER_ALSO=mutants model_tier_say
  echo "all checks passed"
else
  MODEL_TIER_ALSO=mutants model_tier_say
  code=1
fi
# The full tier checks the mutants too, after the worlds.
if [[ "${MODEL_TIER}" == full ]]; then
  run_mutants || code=1
fi
exit "${code}"
