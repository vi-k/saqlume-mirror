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
# every run. Each check's full output is in a folder of its own,
# build/logs/<config>.<time>.<pid>.<n>, which its message names; a copy of
# it is build/<config>.out.
#
# This script only orders the run: which worlds, in what tiers, the
# mutants. A world is checked by check_world.sh, a mutant by
# check_mutant.sh, each in a process of its own (tool/tla/model_check.sh,
# task 244): an edit here runs no world again, an edit of one of them runs
# again what it checks.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${HERE}" || exit 2

# TLC, its download, and a world that passed before on the same files:
# ../tla/model_check.sh and ../tla/model_world.sh, loaded from copies of
# their own for the run; every world of the run loads and hashes the copy
# of model_world.sh too (tasks 244, 578): an edit of either while the run
# goes is the next run's.
mkdir -p "build/run.$$" && cp "${HERE}"/../tla/model_{check,world}.sh "build/run.$$/" || exit 2
MODEL_LIB_HOME="${HERE}/../tla"
# shellcheck source-path=SCRIPTDIR source=../tla/model_check.sh
source "build/run.$$/model_check.sh"
model_setup "${HERE}" "$@"
set -- ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}
# excused_actions, SMALL_STAGES: what the order of the run reads of them.
# shellcheck source-path=SCRIPTDIR source=check_world.sh
source "${HERE}/check_world.sh"
# shellcheck source-path=SCRIPTDIR source=check_mutant.sh
source "${HERE}/check_mutant.sh"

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
