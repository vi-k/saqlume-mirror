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
# claude_restart, codex_rules, codex_restart, resume, holder, holder_shared,
# holder_ring, the stages worlds, releases, waits, offers, limits)
# ask that every property holds and that every action of the model fires at
# least once, so the model is not empty; a small world of the stages model is
# excused the actions its line "\* never:" names, and every action must move
# in one of them (task 143). The other runs ask that TLC still finds the
# violation README.md records for each: before, the rules the code had before
# 2026-11-30, so the properties still catch what they caught; codex, a Codex
# window's /new under the code's rules without the rules of a Codex thread;
# codex_forgetful, a restart of the helper forgetting the threads of Codex
# windows, as the code did before 2026-12-02; resume_before, a conversation
# /resume'd in another process under the rules the code had before task 179;
# ring_before and shared_before, two live processes on one conversation
# without the holder as a pair of id and process (task 179);
# stages_broken, stages_selfclose,
# stages_earlyword and releases_broken, a desk with a bug planted, so
# GateHeld, AgentDoneOnlyOnOwnersWord and PublishOnlyAsAccepted still catch
# it. When one of them passes, the model changed, and README.md is out of
# date. Exits non-zero when a run differs from what it expects, when the model
# does not parse, or when TLC cannot be had.
#
# Usage: tool/tracker_model/check.sh [fast | full | config ...]
#        (fast, the default: every world below but resume and the whole
#         worlds stages and stages_trial, whose small worlds run instead
#         (task 143); full: every world but stages and stages_trial, which
#         run by name only, then every mutant)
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

# The actions of Next by root module, as TLC's coverage names them: one
# missing from a world's coverage never fires either (an action dropped
# from Next, or one whose quantifier runs over nothing gets no line at all;
# the review of task 143). An action added to a model goes here too.
model_actions() {
  case "$1" in
    MC.tla) echo "Apply Check Clear Die HandedOn Handing Observe OwnerSets Release ReleaseHolder Restart Sleep Write" ;;
    MCStages.tla) echo "Accept AgentUndefer Close Defer DoneBegin DoneEnd Drop GiveUp HandOver LetGoEpic Mode NamingWords NamingWordsEpic NamingWordsGate Release ReturnTo Retype SayBack See SetStageBegin SetStageEnd TakeTask Undefer Words WordsEpic WordsGate" ;;
    MCReleases.tla) echo "Accept Close Done Drop Mode Move NewRelease Reopen Stage Switch" ;;
    MCWaits.tla) echo "AgentWait Close Defer GiveUp HandOver Lead Lift OwnerWait Return Say Step Take" ;;
    MCOffers.tla) echo "Accept AddLater AgentDone Close CloseEpic Decide Die HandOver Offer Say Step Take Tell" ;;
    MCStageLimits.tla) echo "AcceptPress AnewPress Call GateTick Halt HandOver More Release Return Say SayAccept Step Take Tick" ;;
  esac
}

# The violation each recorded run must find: the first one TLC reaches.
expected_violation() {
  case "$1" in
    codex | before) echo NoOwnRefusal ;;
    codex_forgetful) echo NoStrandedHold ;;
    resume_before) echo NoStealFromLive ;;
    ring_before | shared_before) echo HeldByTaker ;;
    stages_broken) echo GateHeld ;;
    stages_selfclose | stages_earlyword) echo AgentDoneOnlyOnOwnersWord ;;
    releases_broken) echo PublishOnlyAsAccepted ;;
    *) echo "" ;;
  esac
}

# The model, its root and its world a mutant is for, by the prefix of its
# name: releases-* are mutants of the releases model, waits-* of the waits
# model, offers-* of the offers model, limits-* of the limits model, the
# others of the stages model, in the small world its line "world:" names
# (task 143): nothing when it names none.
mutant_model() {
  local world
  case "$1" in
    releases-*) echo "TrackerReleases.tla MCReleases.tla releases.cfg" ;;
    waits-*) echo "TrackerWaits.tla MCWaits.tla waits.cfg" ;;
    offers-*) echo "TrackerOffers.tla MCOffers.tla offers.cfg" ;;
    limits-*) echo "TrackerStageLimits.tla MCStageLimits.tla limits.cfg" ;;
    *)
      world="$(sed -n 's/^world: //p' "mutants/$1.mutant" 2>/dev/null | head -1)"
      echo "TrackerStages.tla MCStages.tla ${world:+${world}.cfg}"
      ;;
  esac
}

# The small worlds of the stages model (task 143): each walks one cycle with
# the features it checks, and together they check what the worlds stages and
# stages_trial did, which only run by name. README.md, "World and its cuts".
SMALL_STAGES=(stages_l stages_l_trial stages_l_gone stages_t stages_t_trial stages_e)

# Whether $1 is one of the small worlds, the whole name.
small_stages_world() {
  local w
  for w in "${SMALL_STAGES[@]}"; do
    [[ "$1" == "${w}" ]] && return 0
  done
  return 1
}

# The actions world $1 is excused from moving: its line "\* never:" (a
# feature it leaves out, a walk it does not take).
excused_actions() {
  sed -n 's/^\\\* never: //p' "$1.cfg"
}

# The actions excused in every small world of the stages model: none may be,
# or an action of the model is checked by no world. Prints them.
excused_everywhere() {
  local common w a next
  common="$(excused_actions "${SMALL_STAGES[0]}")"
  for w in "${SMALL_STAGES[@]:1}"; do
    next=""
    for a in ${common}; do
      [[ " $(excused_actions "${w}" | tr '\n' ' ') " == *" ${a} "* ]] && next+="${a} "
    done
    common="${next}"
  done
  echo "${common}"
}

# The mutants of the stages, releases and waits models (check.sh mutants
# [name ...]): each file mutants/<name>.mutant names a definition of its
# model ("in:"), a line of it ("- ") and what it becomes ("+ "), and the
# property TLC must find violated ("property:"); "without:" drops properties
# (names separated by spaces) from the copy of the model's world (cfg), to see
# that another one catches the mutant too. The model, its root module and its
# world come from the prefix of the name, a stages mutant's world from its
# line "world:" (mutant_model). The line must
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
  [[ -z "${cfg}" ]] && missing+=" 'world: '"
  if [[ -n "${missing}" ]]; then
    echo "mutant ${name}: no line${missing}; ${m}"
    return 1
  fi
  if [[ ! -f "${cfg}" ]]; then
    echo "mutant ${name}: no world ${cfg}; ${m}"
    return 1
  fi
  # A world with a bug planted catches anything, and a whole world is no
  # tier's: a stages mutant goes in a small world only.
  # One line "world:", naming one small world whole: "stages_l stages_t"
  # is no world, though both its words are (the review of task 143).
  if [[ "${model}" == TrackerStages.tla && "$(grep -c '^world: ' "${m}")" -ne 1 ]]; then
    echo "mutant ${name}: more than one line 'world: '; ${m}"
    return 1
  fi
  if [[ "${model}" == TrackerStages.tla ]] && ! small_stages_world "${cfg%.cfg}"; then
    echo "mutant ${name}: '${cfg%.cfg}' is no small world of the stages model (${SMALL_STAGES[*]}); ${m}"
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

# The fast tier, for a task as it works: every world, the small ones of the
# stages model among them, but the long ones of the holder model, resume,
# the holder* worlds of task 179 and asleep of task 277 (5 to 10 min each,
# 12 to 19 million states; task 250); the full tier, at a task's check,
# adds them and runs every mutant after (task 144). The two whole worlds of
# the stages model, stages and stages_trial, run by name only: the small
# ones check what they do (task 143).
FAST_WORLDS=(claude claude_restart codex codex_rules codex_restart codex_forgetful before resume_before ring_before shared_before "${SMALL_STAGES[@]}" stages_broken stages_selfclose stages_earlyword releases releases_broken waits offers limits limits_findings)
FULL_WORLDS=("${FAST_WORLDS[@]}" resume holder holder_ring holder_shared asleep)
model_tier_configs "$@"

# Checks one world, or a mutant (mutants/<name>); 0 when it holds what it
# must.
check_world() {
  local config="$1" out want workers code never excused kept a expected seen unknown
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
  never=$(grep -E '^<[A-Za-z][A-Za-z0-9_]* line .*>: 0:' "${out}" | sed -E 's/^<([A-Za-z][A-Za-z0-9_]*) .*/\1/' | tr '\n' ' ')
  # An action of the model with no line in the coverage never fires either,
  # and a line of an action the list does not know means the list is old.
  expected=" $(model_actions "$(root_module "${config}")") "
  seen=" $(grep -E '^<[A-Za-z][A-Za-z0-9_]* line .*>: [0-9]+:' "${out}" | sed -E 's/^<([A-Za-z][A-Za-z0-9_]*) .*/\1/' | sort -u | tr '\n' ' ') "
  for a in ${expected}; do
    [[ "${seen}" == *" ${a} "* ]] || never+="${a} "
  done
  unknown=""
  for a in ${seen}; do
    [[ "${a}" == Init || "${expected}" == *" ${a} "* ]] || unknown+="${a} "
  done
  if [[ -n "${unknown}" ]]; then
    echo "${config}: coverage names actions model_actions does not list: ${unknown}; full output: ${out}"
    return 1
  fi
  if grep -q 'AllowRestart = FALSE' "${config}.cfg"; then
    never="${never//Restart /}"
  fi
  if grep -q 'Codex <- MCNoCodex' "${config}.cfg"; then
    never="${never//Write /}"
  fi
  # Without a sleeping holder (task 277) no session is unloaded.
  if grep -q 'Sleeping = FALSE' "${config}.cfg"; then
    never="${never//Sleep /}"
  fi
  # A small world of the stages model is excused what its "never:" names;
  # excused_everywhere sees that some other world moves it.
  excused=" $(excused_actions "${config}" | tr '\n' ' ') "
  kept=""
  for a in ${never}; do
    [[ "${excused}" == *" ${a} "* ]] || kept+="${a} "
  done
  never="${kept}"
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
    # A stages mutant reads its world from its file, here and again in the
    # copy it runs on: with every small world in its fingerprint, the world
    # it ran in is there whichever "world:" each reading met (the review of
    # task 143).
    [[ "${model}" == TrackerStages.tla ]] && printf '%s.cfg\n' "${SMALL_STAGES[@]}"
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
# Every action of the stages model is one some small world must move.
everywhere="$(excused_everywhere)"
if [[ -n "${everywhere// /}" ]]; then
  echo "stages: every small world is excused from ${everywhere}(\"\\* never:\"): no world checks it"
  code=1
fi
if ((code == 0)) && model_run_worlds "${CONFIGS[@]}"; then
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
