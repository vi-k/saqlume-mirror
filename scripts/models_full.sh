#!/bin/bash
# The full tier of every TLA+ model of saqlume on one commit, for a routine
# that runs while the owner is away from the Mac (task 152).
#
# The full tier of the eight models takes hours and the whole machine, so
# nobody ran it by hand: a model broken by a change stayed unseen until a
# fast tier happened to catch it. This script runs it when the machine is
# free, remembers what it checked and what was red, and says what changed.
#
# Usage: scripts/models_full.sh [--ref <revision>]   (main by default)
#
# The commit of the revision is fixed at the start, and the models run on a
# detached copy of it in the repository's common folder, so a merge in the
# middle of the run changes nothing. A commit already checked with the same
# Java is not run again. The run takes one place of the load desk, as
# scripts/check.sh does, and its models take none of their own.
#
# A routine's command gets SAQLUME_ROUTINE_STATE, the routine's memory, and
# SAQLUME_ROUTINE_RESULT, its result file (README.md, "Routines"); a helper
# from before task 393 gives them as SAQLUME_PERIODIC_*, read as well.
# Run by hand without them, it keeps no memory of the task and prints its
# result; a run that cannot tell still counts in models-full/cannot.json.
#
# Each model writes the result of each world to a file (MODEL_RESULTS,
# tool/tla/model_check.sh); the script reads those, not the models' words.
# Its report, <common>/models-full/runs/<id>/report.json, names the commit,
# the last green one, the worlds red with their property and output, the
# commits between, those touching each model, and Java and the place's share
# now and at the last green. The last line of its output names the report.
#
# The task's outcome is found only for news: a world red anew, its
# property changed, or a world green again. The same red as the last run
# told, on a new commit, is nothing: the last run's session filed its tasks,
# or, if it failed, they are filed from that run's report (task 392).
#
# A world that died or was refused is red too, with that word for its
# property: a model changed and not run breaks so, and its other worlds
# still say what they found (the night of 2026-12-16, task 152).
#
# Exit codes: 0 green, red or nothing to do (the result file says which);
# 1 the run could not tell (no git, python3 or Java, a model that wrote no
# results or exited with no world failed): the task's run fails and its
# memory stays. A commit that could not be told twice with the same Java is
# not run again: the next runs say nothing until a new commit (models-full/
# cannot.json). 128+n killed by signal n.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}" || exit 1

ref=main
while (($#)); do
  case "$1" in
    --ref)
      [[ $# -ge 2 ]] || {
        echo "--ref wants a revision" >&2
        exit 1
      }
      ref="$2"
      shift 2
      ;;
    *)
      echo "usage: scripts/models_full.sh [--ref <revision>]" >&2
      exit 1
      ;;
  esac
done

for tool in git python3; do
  command -v "${tool}" >/dev/null || {
    echo "models_full: no ${tool}" >&2
    exit 1
  }
done
if ! java_now="$(java -version 2>&1)" || [[ -z "${java_now}" ]]; then
  echo "models_full: no java" >&2
  exit 1
fi
# The version's own line: Java tools may print what they picked up first.
java_now="$(printf '%s\n' "${java_now}" | grep -m1 -E 'version' || printf '%s\n' "${java_now}" | head -1)"

common="$(git rev-parse --path-format=absolute --git-common-dir)" || exit 1
home="${common}/models-full"
mkdir -p "${home}/runs" || exit 1

# The result of the task's run: to its file, or printed when run by hand.
result_file="${SAQLUME_ROUTINE_RESULT:-${SAQLUME_PERIODIC_RESULT:-}}"
result() {
  if [[ -n "${result_file}" ]]; then
    printf 'outcome: %s\nreport: %s\n' "$1" "$2" >"${result_file}"
  fi
  printf 'outcome: %s\nreport: %s\n' "$1" "$2"
}

# One run at a time: a folder with the pid of the run that holds it. A dead
# pid's folder is no one's.
lock="${home}/lock"
if ! mkdir "${lock}" 2>/dev/null; then
  other="$(cat "${lock}/pid" 2>/dev/null)"
  if [[ -n "${other}" ]] && kill -0 "${other}" 2>/dev/null; then
    result nothing "another models_full run is going (pid ${other})"
    exit 0
  fi
  rm -rf "${lock}"
  mkdir "${lock}" || exit 1
fi
echo "$$" >"${lock}/pid"

copy=""
cleanup() {
  if [[ -n "${copy}" ]]; then
    git worktree remove --force "${copy}" >/dev/null 2>&1 || rm -rf "${copy}"
    git worktree prune >/dev/null 2>&1
  fi
  rm -rf "${lock}"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

commit="$(git rev-parse --verify --quiet "${ref}^{commit}")" || {
  echo "models_full: no commit ${ref}" >&2
  exit 1
}
short="${commit:0:7}"

memory="${SAQLUME_ROUTINE_STATE:-${SAQLUME_PERIODIC_STATE:-}}"
# What the memory says of this commit: "same" when it was checked with this
# Java, then the keys still red.
known="$(python3 - "${memory}" "${commit}" "${java_now}" "${home}/cannot.json" <<'PY'
import json, sys
path, commit, java, cannot = sys.argv[1:5]
def read(path):
    try:
        found = json.load(open(path)) if path else {}
    except (OSError, ValueError):
        found = {}
    return found if isinstance(found, dict) else {}
state = read(path)
if state.get("checked") == commit and state.get("checked_java") == java:
    print("same")
    print(", ".join(sorted((state.get("red") or {}).keys())))
else:
    told = read(cannot)
    if told.get("commit") == commit and told.get("java") == java and told.get("times", 0) >= 2:
        print("cannot")
        print(told.get("failure") or "?")
PY
)"
case "$(printf '%s\n' "${known}" | sed -n 1p)" in
  same)
    red="$(printf '%s\n' "${known}" | sed -n 2p)"
    result nothing "unchanged since ${short}${red:+; still red: ${red}}"
    exit 0
    ;;
  cannot)
    result nothing "${short} could not be told twice ($(printf '%s\n' "${known}" | sed -n 2p)); waits for a new commit"
    exit 0
    ;;
esac

id="${SAQLUME_ROUTINE_RUN:-${SAQLUME_PERIODIC_RUN:-$(date +%Y%m%d-%H%M%S)}}.$$"
run="${home}/runs/${id}"
mkdir -p "${run}" || exit 1
# The last 20 runs are kept.
# shellcheck disable=SC2012 # the runs' names are the script's own: no odd bytes.
ls -1dt "${home}"/runs/*/ 2>/dev/null | tail -n +21 | while IFS= read -r old; do rm -rf "${old}"; done

# shellcheck source=scripts/check_queue.sh
source "${ROOT}/scripts/check_queue.sh"
take_check_slot "models full" "${run}/journal" "scripts/models_full.sh"
# The models inside take no place of their own, whichever way this one was
# taken: in the file queue with one place they would wait for this run.
export CHECK_QUEUE_OUTER=1
waited="${CHECK_QUEUE_WAITED:-0}"
share="${CHECK_SLOT_CPUS:-?} cpus, ${CHECK_SLOT_MEMORY_MB:-?} MB"
started=${SECONDS}

# Copies of runs that died.
for dead in "${home}"/copy.*; do
  [[ -d "${dead}" ]] || continue
  kill -0 "${dead##*.}" 2>/dev/null && continue
  git worktree remove --force "${dead}" >/dev/null 2>&1 || rm -rf "${dead}"
done
git worktree prune >/dev/null 2>&1
copy="${home}/copy.$$"
git worktree add --quiet --detach "${copy}" "${commit}" >/dev/null 2>&1 || {
  copy=""
  echo "models_full: cannot make a copy of ${short}" >&2
  exit 1
}
# TLC's jar of this copy, a clone: model_setup checks its sum or fetches it.
jar="${ROOT}/tool/lease_model/build/tla2tools.jar"
if [[ -f "${jar}" ]]; then
  mkdir -p "${copy}/tool/lease_model/build"
  cp -c "${jar}" "${copy}/tool/lease_model/build/" 2>/dev/null ||
    cp "${jar}" "${copy}/tool/lease_model/build/"
fi

models=()
for check in "${copy}"/tool/*_model/check.sh; do
  [[ -f "${check}" ]] || continue
  name="$(basename "$(dirname "${check}")")"
  models+=("${name%_model}")
done
codes=()
for model in ${models[@]+"${models[@]}"}; do
  echo "${model}: full tier"
  code=0
  MODEL_RESULTS="${run}/${model}.results" \
    bash "${copy}/tool/${model}_model/check.sh" full >"${run}/${model}.log" 2>&1 || code=$?
  echo "${model}: exit ${code}"
  if ((code == 4)); then
    result nothing "model runs are paused (models-paused)"
    exit 0
  fi
  ((code >= 128)) && exit "${code}"
  codes+=("${model}=${code}")
done

# The report, the memory and the result, from the files of results.
python3 - "${run}" "${commit}" "${memory}" "${java_now}" "${share}" \
  "${waited}" "$((SECONDS - started))" "${result_file}" \
  ${codes[@]+"${codes[@]}"} <<'PY'
import datetime, json, os, subprocess, sys

run, commit, memory, java, share, waited, took, result_path = sys.argv[1:9]
codes = dict(item.split("=", 1) for item in sys.argv[9:])
now = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
short = commit[:7]

try:
    state = json.load(open(memory)) if memory else {}
except (OSError, ValueError):
    state = {}
if not isinstance(state, dict):
    state = {}
green = state.get("green")
was_red = state.get("red") or {}


def git(*words):
    done = subprocess.run(["git", *words], capture_output=True, text=True)
    return done.stdout.splitlines() if done.returncode == 0 else []


def tail(folder, to):
    """What TLC wrote into the world's output, its last MiB, kept by the run."""
    if not os.path.isdir(folder):
        return None
    names = sorted(n for n in os.listdir(folder) if os.path.isfile(os.path.join(folder, n)))
    outs = [n for n in names if n.endswith(".out")] or names
    data = b""
    for name in outs:
        with open(os.path.join(folder, name), "rb") as f:
            data += f.read()
    with open(to, "wb") as f:
        f.write(data[-(1 << 20):])
    return to


failure = None
models, red = [], []
for model, code in codes.items():
    code = int(code)
    path = os.path.join(run, model + ".results")
    worlds = {"ran": [], "cached": [], "failed": []}
    lines = []
    if os.path.isfile(path):
        lines = open(path).read().splitlines()
    if not lines:
        failure = failure or f"{model}: no results"
    elif lines[0] != "# model results 1":
        failure = failure or f"{model}: results of another version: {lines[0]}"
    for line in lines[1:]:
        fields = line.split("\t")
        if len(fields) != 4:
            failure = failure or f"{model}: a line it does not read: {line}"
            continue
        world, status, out, prop = fields
        if status in ("died", "refused"):
            # Red with no verdict: the world could not be checked.
            status, prop = "failed", status
        if status in worlds:
            worlds[status].append(world)
            if status == "failed":
                key = f"{model}/{world}"
                kept = tail(out, os.path.join(run, f"{model}.{world.replace('/', '-')}.out"))
                red.append({"key": key, "model": model, "world": world,
                            "property": prop, "out": kept})
        else:
            failure = failure or f"{model}: a status it does not know: {status}"
    if lines[1:] == [] and lines:
        failure = failure or f"{model}: no world in its results"
    if code == 2:
        failure = failure or f"{model}: exit 2 (no Java, or no TLC)"
    elif code != 0 and not worlds["failed"]:
        failure = failure or f"{model}: exit {code} and no world failed"
    models.append({"name": model, "code": code, **worlds})

red_keys = {each["key"] for each in red}
healed = sorted(k for k in was_red if k not in red_keys)
commits = git("log", "--format=%h %s", f"{green}..{commit}") if green else []
touching = {}
if green:
    for each in models:
        touching[each["name"]] = git("log", "--format=%h %s", f"{green}..{commit}",
                                     "--", f"tool/{each['name']}_model/", "tool/tla/")
report = {
    "commit": commit, "green": green, "models": models, "red": red,
    "healed": healed, "commits": commits, "touching": touching,
    "env": {"java": java, "green_java": state.get("green_java"),
            "share": share, "green_share": state.get("green_share")},
    "started": now, "waited_s": int(waited), "took_s": int(took),
}
if failure:
    report["failure"] = failure
path = os.path.join(run, "report.json")
with open(path, "w") as f:
    json.dump(report, f, indent=2, ensure_ascii=False)
    f.write("\n")

ran = sum(len(m["ran"]) for m in models)
cached = sum(len(m["cached"]) for m in models)


def length(seconds):
    seconds = int(seconds)
    if seconds >= 3600:
        return f"{seconds // 3600} h {seconds % 3600 // 60} min"
    return f"{seconds // 60} min"


cannot = os.path.join(os.path.dirname(os.path.dirname(run)), "cannot.json")
if failure:
    # The same commit twice is enough: a third run would only fail again.
    try:
        told = json.load(open(cannot))
    except (OSError, ValueError):
        told = {}
    if not isinstance(told, dict) or told.get("commit") != commit or told.get("java") != java:
        told = {}
    with open(cannot, "w") as f:
        json.dump({"commit": commit, "java": java, "failure": failure,
                   "times": told.get("times", 0) + 1}, f, ensure_ascii=False)
    print(f"models_full: {failure}")
    print(f"report.json: {path}")
    sys.exit(1)
if os.path.exists(cannot):
    os.remove(cannot)

was_checked = state.get("checked")
state.update({"version": 1, "checked": commit, "checked_at": now, "checked_java": java})
if red:
    state["red"] = {e["key"]: {"property": e["property"],
                               "since": (was_red.get(e["key"]) or {}).get("since", commit)}
                    for e in red}
    words = ", ".join(f"{e['key']} ({e['property']})" for e in red)
    # The red the last run told, world by world and property by property:
    # its session filed the tasks, and a new one would find nothing to do
    # (task 392). A world red anew, a property changed or a world green
    # again wakes it.
    same = set(was_red) == red_keys and all(
        isinstance(was_red[e["key"]], dict)
        and was_red[e["key"]].get("property") == e["property"] for e in red)
    if same:
        outcome = "nothing"
        line = (f"same red at {short} as at {(was_checked or '?')[:7]}: {words}; "
                f"{ran} run, {cached} cached")
    else:
        outcome = "found"
        line = f"red: {words}; {ran} run, {cached} cached"
        if healed:
            line += "; green again: " + ", ".join(healed)
else:
    state.update({"green": commit, "green_at": now, "green_java": java,
                  "green_share": share, "red": {}})
    outcome = "found" if healed else "nothing"
    line = (f"green at {short}: {ran} worlds run, {cached} cached, "
            f"{length(took)}, waited {length(waited)}")
    if healed:
        line += "; green again: " + ", ".join(healed)
if memory:
    with open(memory, "w") as f:
        json.dump(state, f, ensure_ascii=False)
if result_path:
    with open(result_path, "w") as f:
        f.write(f"outcome: {outcome}\nreport: {line}\n")
print(f"outcome: {outcome}\nreport: {line}")
print(f"report.json: {path}")
PY
