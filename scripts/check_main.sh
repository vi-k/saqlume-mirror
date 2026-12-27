#!/bin/bash
# One full check of `main` for every session whose work is there already
# (task 586).
#
# Sessions with one task each checked their own branches, and their code was
# nearly the same: about forty of them started some 85 full runs in the week
# before 2026-12-27, 20-40 minutes each. Here one of them checks `main` as it
# is when the run starts, and the result counts for every work that was in it.
# Work landed later waits for the next check, one for all of it.
#
# Usage, from the session's own copy, in the background:
#
#   scripts/check_main.sh [<branch or commit>...]     HEAD when none is named
#   scripts/check_main.sh --brought-by <check> <commit>...
#   scripts/check_main.sh --not-the-code <check> "<why>"
#
# Exit codes of a check:
#   0  green, the work is in it
#   1  red, and this session ran it: find whose work broke it and say so with
#      --brought-by (or --not-the-code: a full disk, a tool, the network)
#   2  not all of the work is in `main`: land it and come again
#   3  red, and whose work broke it is said: mend it if it is yours, else go on
#   4  red, and nobody said whose work it was in half an hour: find it yourself
#   5  no check could be had (no queue, or it ran out of time): run
#      scripts/check.sh in your own copy
#   6  the owner stopped it: check nothing again, here or in your own copy,
#      without their word
# A verdict exits 0, or 2 when it cannot be taken.
#
# How it goes. The caller looks for a result that has its work. With none it
# starts itself again (--run) as a command of the project's queue `main-check`,
# one place, and goes on looking: a result that has its work takes it out of
# the queue at once, whoever stands before it. The one with the place takes a
# place of the queue of heavy runs too, and only then reads `main`: what landed
# during that wait is checked as well. It writes the result before it lets the
# place go, so the next in line always sees it.
#
# The check goes in a copy of its own, .claude/worktrees/main-check, kept from
# one check to the next for its build. Only the holder of the place writes in
# it, and every check throws away whatever else lies there.
#
# What is known lies in <common git dir>/main-check/:
#   results        a line a check, tab-separated: its id, the commit, green or
#                  red, the second it ended, the caller's token, its label
#   verdicts/<id>  "brought <commit>..." or "none <why>", then who said it
#   told/<commit>  its task is written to: once, however many checks it breaks
#   running        the check under way: its id, commit, pid, start and label
#   logs/<id>.log  the output of the last checks
# A check is known by its id, not by its commit: the place is let go before a
# red one is looked into, so two may be red at once, and a commit whose red was
# not the code's is checked again.
#
# A check whose caller is gone ends with it and leaves no result, and so does
# one past CHECK_MAIN_LIMIT seconds. One left running by a killed holder is
# ended by the next holder before it touches the copy.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="${ROOT}/scripts/check_main.sh"
COMMON="$(git -C "${ROOT}" rev-parse --path-format=absolute --git-common-dir)" || exit 5
MAIN="$(dirname "${COMMON}")"
STATE="${COMMON}/main-check"
COPY="${MAIN}/.claude/worktrees/main-check"
RESULTS="${STATE}/results"
RUNNING="${STATE}/running"
QUEUE=main-check
LIMIT="${CHECK_MAIN_LIMIT:-10800}"
VERDICT_WAIT="${CHECK_MAIN_VERDICT_WAIT:-1800}"
POLL="${CHECK_MAIN_POLL:-5}"
OWN_CHECK="check your own copy instead: scripts/check.sh"

# shellcheck source=scripts/check_cache.sh
source "${ROOT}/scripts/check_cache.sh"
mkdir -p "${STATE}/verdicts" "${STATE}/told" "${STATE}/logs" || exit 5

# --- what is known ----------------------------------------------------------

is_ancestor() { git -C "${MAIN}" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

said_of() { git -C "${MAIN}" log -1 --format='%h %s' "$1"; }

# Whether every commit of WORK is in the commit given.
has_work() {
  local commit
  for commit in "${WORK[@]}"; do is_ancestor "${commit}" "$1" || return 1; done
}

# Sets R_* to the result that counts for WORK: a green one if any has it, else
# the last red one not taken back by a verdict. Fails when there is none.
R_ID="" R_COMMIT="" R_COLOUR="" R_AT="" R_CALLER="" R_LABEL=""
find_result() {
  local id commit colour at caller label
  R_ID="" R_COLOUR=""
  [[ -f "${RESULTS}" ]] || return 1
  while IFS=$'\t' read -r id commit colour at caller label; do
    [[ "${colour}" == red && "${R_COLOUR}" == green ]] && continue
    [[ "${colour}" == red && "$(verdict_of "${id}")" == none* ]] && continue
    has_work "${commit}" || continue
    R_ID="${id}" R_COMMIT="${commit}" R_COLOUR="${colour}"
    R_AT="${at}" R_CALLER="${caller}" R_LABEL="${label}"
  done <"${RESULTS}"
  [[ -n "${R_ID}" ]]
}

verdict_of() { head -1 "${STATE}/verdicts/$1" 2>/dev/null; }

# The last green commit before the check given, or nothing.
green_before() {
  awk -F'\t' -v id="$1" '$1 == id { exit } $3 == "green" { green = $2 } END { print green }' \
    "${RESULTS}" 2>/dev/null
}

# The red checks after the last green one and before the check given.
reds_before() {
  awk -F'\t' -v id="$1" '
    $1 == id { exit }
    $3 == "green" { reds = "" }
    $3 == "red" { reds = reds $1 "\n" }
    END { printf "%s", reds }' "${RESULTS}" 2>/dev/null
}

plain_log() { sed $'s/\033\\[[0-9;]*m//g' "${STATE}/logs/$1.log" 2>/dev/null; }

# --- what is said -----------------------------------------------------------

# The steps of the check given that failed once and then passed.
say_second_try() {
  plain_log "$1" | awk '
    /^passed on the second try: / { on = 1; print; next }
    on && /^  / { print; next }
    { on = 0 }'
}

say_green() {
  echo "main is green at $(said_of "${R_COMMIT}") (check ${R_ID}, run by ${R_LABEL}); your work is in it"
  say_second_try "${R_ID}"
}

say_red() {
  local green range commits count id verdict
  echo "main is RED at $(said_of "${R_COMMIT}") (check ${R_ID}, run by ${R_LABEL})"
  # The summary of scripts/check.sh, from its own `failed:`, the last one: the
  # steps before it print words like that too, and of failures that passed on
  # the second try.
  plain_log "${R_ID}" | awk '
    /^failed: / { lines = $0 "\n"; on = 1; next }
    /^  full output: / { on = 0 }
    on { lines = lines "  " substr($0, 1, 300) "\n" }
    END { printf "%s", lines }'
  say_second_try "${R_ID}"
  echo "the whole output: ${STATE}/logs/${R_ID}.log"
  green="$(green_before "${R_ID}")"
  if [[ -n "${green}" ]]; then
    range="${green}..${R_COMMIT}"
    echo "last green: $(said_of "${green}"); code landed since:"
  else
    range="${R_COMMIT}"
    echo "no check was green yet; the last code landed:"
  fi
  commits="$(git -C "${MAIN}" log --format='  %h %s' "${range}" -- . \
    ':(exclude)docs' ':(exclude).github' ':(exclude).claude' ':(exclude,glob)*.md')"
  count="$(grep -c . <<<"${commits}")"
  head -30 <<<"${commits}"
  ((count > 30)) && echo "  and $((count - 30)) more: git log ${range}"
  while read -r id; do
    [[ -n "${id}" ]] || continue
    verdict="$(verdict_of "${id}")"
    echo "red before it, and no green since: check ${id}, ${verdict:-no verdict yet}"
  done <<<"$(reds_before "${R_ID}")"
}

say_how() {
  cat <<EOF

Find whose work broke it: run what failed in your own copy at the last green
commit and at those after it. Then, once the cause of every failure is known,
say it, for others wait for it:
  scripts/check_main.sh --brought-by ${R_ID} <commit>...
or, when the code is not to blame (a full disk, a tool, the network):
  scripts/check_main.sh --not-the-code ${R_ID} "<why>"
EOF
}

# --- a verdict --------------------------------------------------------------

label_of_copy() {
  local name
  name="$(git -C "${ROOT}" symbolic-ref --short -q HEAD || git -C "${ROOT}" rev-parse --short HEAD)"
  echo "${name} (${ROOT##*/})"
}

give_verdict() {
  local kind="$1" id="${2:-}" green name commit commits=() line staged
  shift 2 2>/dev/null || true
  if [[ -z "${id}" || $# -eq 0 || -z "$1" ]]; then
    echo "usage: scripts/check_main.sh --brought-by <check> <commit>... | --not-the-code <check> \"<why>\"" >&2
    return 2
  fi
  R_COMMIT="$(awk -F'\t' -v id="${id}" '$1 == id && $3 == "red" { print $2 }' "${RESULTS}" 2>/dev/null)"
  if [[ -z "${R_COMMIT}" ]]; then
    echo "there is no red check ${id}" >&2
    return 2
  fi
  green="$(green_before "${id}")"
  if [[ "${kind}" == brought ]]; then
    for name in "$@"; do
      if ! commit="$(git -C "${ROOT}" rev-parse -q --verify "${name}^{commit}")"; then
        echo "there is no commit ${name}" >&2
        return 2
      fi
      if ! is_ancestor "${commit}" "${R_COMMIT}"; then
        echo "$(said_of "${commit}") was not in main when it was checked" >&2
        return 2
      fi
      if [[ -n "${green}" ]] && is_ancestor "${commit}" "${green}"; then
        echo "$(said_of "${commit}") was in the last green check: it broke nothing" >&2
        return 2
      fi
      commits+=("${commit}")
    done
    line="brought ${commits[*]}"
  else
    line="none $(tr '\n' ' ' <<<"$*")"
  fi
  staged="$(mktemp "${STATE}/verdicts/.new.XXXXXXXX")" || return 2
  printf '%s\n%s\n' "${line}" "$(label_of_copy)" >"${staged}"
  # A link, not a rename: it refuses when somebody was first.
  if ! ln "${staged}" "${STATE}/verdicts/${id}" 2>/dev/null; then
    rm -f "${staged}"
    echo "the check ${id} has a verdict already:" >&2
    say_verdict "${id}" >&2
    return 2
  fi
  rm -f "${staged}"
  echo "said, and those who wait hear it"
  for commit in "${commits[@]+"${commits[@]}"}"; do
    # Two checks it broke may be looked into at once, and end in any order.
    if mkdir "${STATE}/told/${commit}" 2>/dev/null; then
      echo "$(said_of "${commit}"): tell its task once what fails (post_task)"
    else
      echo "$(said_of "${commit}"): named for another check already; do NOT write to its task again"
    fi
  done
}

say_verdict() {
  local kind rest commit
  read -r kind rest <<<"$(verdict_of "$1")"
  if [[ "${kind}" == none ]]; then
    echo "not the code: ${rest}"
  else
    echo "broken by:"
    for commit in ${rest}; do echo "  $(said_of "${commit}")"; done
  fi
  echo "said by $(sed -n 2p "${STATE}/verdicts/$1")"
}

# --- processes --------------------------------------------------------------

started_at() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed 's/ *$//'; }

# The pid given and every process below it.
tree_of() {
  ps -A -o pid=,ppid= | awk -v root="$1" '
    { parent[$1] = $2 }
    END {
      print root
      for (pid in parent) {
        up = parent[pid]
        while (up != root && up > 1 && (up in parent)) up = parent[up]
        if (up == root) print pid
      }
    }'
}

end_tree() {
  local pids _
  pids="$(tree_of "$1")"
  # shellcheck disable=SC2086 # a pid a word
  kill -TERM ${pids} 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    # shellcheck disable=SC2086
    kill -0 ${pids} 2>/dev/null || return 0
    sleep 0.5
  done
  # shellcheck disable=SC2086
  kill -KILL ${pids} 2>/dev/null
  return 0
}

# --- the check itself, in the place of the queue ----------------------------

CHECK_PID=""
GUARD_PID=""

# Beside the run: tells it when its caller is gone, or when time is up.
guard() {
  local caller="$1" limit="$2" run=$$ since=${SECONDS}
  [[ -n "${GUARD_PID}" ]] && kill "${GUARD_PID}" 2>/dev/null
  (
    while kill -0 "${caller}" 2>/dev/null; do
      kill -0 "${run}" 2>/dev/null || exit
      ((limit > 0 && SECONDS - since >= limit)) && { kill -USR1 "${run}"; exit; }
      sleep "${POLL}"
    done
    kill -TERM "${run}"
  ) >/dev/null 2>&1 &
  GUARD_PID=$!
}

run_cleanup() {
  trap '' HUP INT TERM USR1
  [[ -n "${GUARD_PID}" ]] && kill "${GUARD_PID}" 2>/dev/null
  if [[ -n "${CHECK_PID}" ]]; then
    end_tree "${CHECK_PID}"
    rm -f "${RUNNING}"
  fi
  release_check_slot
}

# Ends what a killed holder left at work in the copy.
end_leftover() {
  local id commit pid start label
  [[ -f "${RUNNING}" ]] || return 0
  IFS=$'\t' read -r id commit pid start label <"${RUNNING}"
  # The start too: the pid may be another process's by now.
  if [[ -n "${pid}" && -n "${start}" && "$(started_at "${pid}")" == "${start}" ]]; then
    echo "ending the check ${id}, which ${label} left at ${commit:0:9}"
    end_tree "${pid}"
  fi
  rm -f "${RUNNING}"
}

# Puts the copy at a commit, with nothing of anybody's in it but builds.
prepare_copy() {
  local commit="$1" folder
  if [[ ! -e "${COPY}/.git" ]]; then
    git -C "${MAIN}" -c core.hooksPath=/dev/null worktree add -q -f -f --detach \
      --lock --reason "scripts/check_main.sh checks main here; nobody works in it" \
      "${COPY}" "${commit}" || return 1
  fi
  folder="$(git -C "${COPY}" rev-parse --absolute-git-dir)" || return 1
  # A git killed half-way leaves it, and nobody else writes here.
  rm -f "${folder}/index.lock"
  git -C "${COPY}" -c core.hooksPath=/dev/null checkout -q --force --detach "${commit}" &&
    git -C "${COPY}" clean -ffdq &&
    [[ "$(git -C "${COPY}" rev-parse HEAD)" == "${commit}" ]]
}

# Whether every part of the copy's code has passed before, by its own scripts.
passed_whole() {
  # shellcheck disable=SC2016 # the inner shell's own
  (cd "${COPY}" && /bin/bash -c '
    source scripts/check_cache.sh
    check_fingerprints
    for part in "${CHECK_PARTS[@]}"; do
      [[ -n "$(check_passed_before "${part}")" ]] || exit 1
    done')
}

check_id() { echo "$(date '+%Y%m%d-%H%M%S')-$(git -C "${MAIN}" rev-parse --short "$1")"; }

write_result() {
  local id="$1" commit="$2" colour="$3" old
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${id}" "${commit}" "${colour}" "$(date +%s)" "${CALLER_TOKEN}" "${LABEL}" >>"${RESULTS}"
  if (($(wc -l <"${RESULTS}") > 400)); then
    tail -200 "${RESULTS}" >"${RESULTS}.new" && mv "${RESULTS}.new" "${RESULTS}"
  fi
  # Named by their time, so the last ones sort last.
  for old in $(cd "${STATE}/logs" && printf '%s\n' *.log | sort -r | tail -n +21); do
    rm -f "${STATE}/logs/${old}"
  done
}

# Puts the copy at `main` as it is now, and says in `commit` where that is.
copy_at_main() {
  if ! commit="$(git -C "${MAIN}" rev-parse main)" || ! prepare_copy "${commit}"; then
    echo "the copy ${COPY} cannot be made ready"
    return 1
  fi
}

run_check() {
  local caller="$1" commit id log code=0 cpus
  CALLER_TOKEN="$2"
  LABEL="$3"
  shift 3
  WORK=("$@")
  # shellcheck source=scripts/check_queue.sh
  source "${ROOT}/scripts/check_queue.sh"
  trap run_cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'echo "the check went on for ${LIMIT} s and was ended: it hangs"; exit 5' USR1
  guard "${caller}" 0

  find_result && return 0
  end_leftover
  copy_at_main || return 5
  if passed_whole; then
    id="$(check_id "${commit}")"
    echo "every part of main's code has passed before" >"${STATE}/logs/${id}.log"
    write_result "${id}" "${commit}" green
    return 0
  fi

  take_check_slot "main for ${LABEL}" "" "scripts/check_main.sh"
  # Others landed while the place was waited for.
  copy_at_main || return 5
  id="$(check_id "${commit}")"
  log="${STATE}/logs/${id}.log"
  guard "${caller}" "${LIMIT}"
  echo "checking main at $(said_of "${commit}") (check ${id}); output: ${log}"
  # The place is taken here. check_queue.sh, read again inside, forgets the
  # place's share, so the one that reads it is told the cores by name. The
  # queue's place is this script's, not the suites'.
  cpus="${SWIFT_TEST_SHARDS:-${CHECK_SLOT_CPUS:-}}"
  (cd "${COPY}" && exec env -u SAQLUME_QUEUE_PLACES ${cpus:+SWIFT_TEST_SHARDS="${cpus}"} \
    /bin/bash scripts/check.sh --no-queue --retry) >"${log}" 2>&1 </dev/null &
  CHECK_PID=$!
  printf '%s\t%s\t%s\t%s\t%s\n' "${id}" "${commit}" "${CHECK_PID}" "$(started_at "${CHECK_PID}")" "${LABEL}" >"${RUNNING}"
  wait "${CHECK_PID}" || code=$?
  CHECK_PID=""
  if ((code == 0)); then
    write_result "${id}" "${commit}" green
  # Read to the end: `grep -q` leaves at the first match, and under pipefail
  # what feeds it then fails the whole.
  elif ((code == 1)) && plain_log "${id}" | grep '^failed: ' >/dev/null; then
    write_result "${id}" "${commit}" red
  else
    echo "the check ended with code ${code} and no result; its output: ${log}"
    tail -5 "${log}"
    rm -f "${RUNNING}"
    return 5
  fi
  rm -f "${RUNNING}"
}

# --- the caller -------------------------------------------------------------

# The commit of the work given that is in `main`; fails, with the words, when
# code of it is not. Documents may stay behind: the file of the work changes
# after it landed too.
work_commit() {
  local name="$1" commit base path left=()
  if ! commit="$(git -C "${ROOT}" rev-parse -q --verify "${name}^{commit}")"; then
    echo "there is no branch or commit ${name}" >&2
    return 1
  fi
  base="$(git -C "${ROOT}" merge-base "${commit}" main)" || {
    echo "${name} and main have no commit in common" >&2
    return 1
  }
  while IFS= read -r -d '' path; do
    _check_is_document "${path}" || left+=("${path}")
  done < <(
    git -C "${ROOT}" diff --name-only --no-renames -z "${base}" "${commit}"
    if [[ "${name}" == HEAD ]]; then
      git -C "${ROOT}" diff --name-only --no-renames -z HEAD
      cd "${ROOT}" && git ls-files -z --others --exclude-standard
    fi
  )
  if ((${#left[@]})); then
    echo "${name} has code that is not in main: commit it and land it (scripts/land.sh) first:" >&2
    printf '%s\n' "${left[@]}" | sort -u | head -20 | sed 's/^/  /' >&2
    return 1
  fi
  echo "${base}"
}

RUN_PID=""
# What the wrapper says, for the word of the owner's stop: its code, 143, is a
# plain signal's too.
RUN_WORDS=""
leave_queue() {
  [[ -n "${RUN_WORDS}" ]] && rm -f "${RUN_WORDS}"
  [[ -n "${RUN_PID}" ]] || return 0
  kill -TERM "${RUN_PID}" 2>/dev/null
  wait "${RUN_PID}" 2>/dev/null
  RUN_PID=""
}

# Whether the owner stopped the run that has just ended. Its last words may
# still be on their way through `tee`.
owner_stopped() {
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    grep -q 'stopped by the owner' "${RUN_WORDS}" && return 0
    sleep 0.2
  done
  return 1
}

known_state() {
  echo "$(tail -1 "${RESULTS}" 2>/dev/null) $(find "${STATE}/verdicts" -type f ! -name '.*' | wc -l)"
}

call() {
  local name commit bin label token known="" seen note started code
  WORK=()
  (($#)) || set -- HEAD
  for name in "$@"; do
    commit="$(work_commit "${name}")" || return 2
    WORK+=("${commit}")
  done
  if [[ -n "${SAQLUME_RUN_BIN+set}" ]]; then
    bin="${SAQLUME_RUN_BIN}"
  elif [[ "$(uname -s)" == Linux ]]; then
    bin="${XDG_DATA_HOME:-${HOME}/.local/share}/saqlume/bin/saqlume-run"
  else
    bin="${HOME}/Library/Application Support/Saqlume/bin/saqlume-run"
  fi
  label="$(label_of_copy)"
  token="$$.$(date +%s)"
  trap leave_queue EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  started=${SECONDS}
  note=$((SECONDS + 60))
  while :; do
    seen="$(known_state)"
    if [[ "${seen}" != "${known}" ]]; then
      known="${seen}"
      if find_result; then
        leave_queue
        if [[ "${R_COLOUR}" == green ]]; then
          say_green
          return 0
        fi
        say_red
        if [[ "${R_CALLER}" == "${token}" ]]; then
          say_how
          return 1
        fi
        await_verdict && return 3
        if green_came; then
          known=""
          continue
        fi
        if [[ -z "$(verdict_of "${R_ID}")" ]]; then
          echo
          echo "nobody said whose work it was"
          say_how
          return 4
        fi
        # Not the code: the work waits for another check.
        say_verdict "${R_ID}"
        echo "waiting for another check"
        known=""
        continue
      fi
    fi
    if [[ -z "${RUN_PID}" ]]; then
      if [[ ! -x "${bin}" ]]; then
        echo "there is no ${bin:-saqlume-run} to stand in the queue with; ${OWN_CHECK}"
        return 5
      fi
      # The queue is found by the folder the command starts in.
      cd "${ROOT}" || return 5
      [[ -n "${RUN_WORDS}" ]] || RUN_WORDS="$(mktemp "${TMPDIR:-/tmp}/check-main.XXXXXXXX")" || return 5
      "${bin}" --queue "${QUEUE}" --label "${label}" -- \
        "${SELF}" --run "$$" "${token}" "${label}" "${WORK[@]}" </dev/null \
        2> >(tee -a "${RUN_WORDS}" >&2) &
      RUN_PID=$!
    elif ! kill -0 "${RUN_PID}" 2>/dev/null; then
      code=0
      wait "${RUN_PID}" || code=$?
      RUN_PID=""
      # It wrote its result, or found one, before it ended.
      if ((code == 0)) && find_result; then
        known=""
        continue
      fi
      if ((code == 143)) && owner_stopped; then
        echo "the owner stopped the check: check nothing again, here or in your own copy, without their word"
        return 6
      fi
      echo "no check could be had (code ${code}); ${OWN_CHECK}"
      return 5
    fi
    if ((SECONDS >= note)); then
      note=$((SECONDS + 60))
      echo "waiting for a check of main, $(((SECONDS - started) / 60)) min so far; $(say_running)"
    fi
    sleep "${POLL}"
  done
}

say_running() {
  local id commit label
  if [[ -f "${RUNNING}" ]] && IFS=$'\t' read -r id commit _ _ label <"${RUNNING}"; then
    echo "now: check ${id} of $(said_of "${commit}"), run by ${label}"
  else
    echo "none goes now"
  fi
}

# Whether a green check has the work by now, R_* left as they are.
green_came() { (find_result && [[ "${R_COLOUR}" == green ]]); }

# Waits till somebody says whose work the red check R_* is; fails when it was
# not the code, when nobody said it in time, or when a later check is green.
await_verdict() {
  local until=$((R_AT + VERDICT_WAIT)) known seen
  known="$(known_state)"
  if [[ -z "$(verdict_of "${R_ID}")" ]] && (($(date +%s) < until)); then
    echo "waiting for ${R_LABEL} to say whose work broke it"
  fi
  while [[ -z "$(verdict_of "${R_ID}")" ]]; do
    (($(date +%s) < until)) || return 1
    sleep "${POLL}"
    seen="$(known_state)"
    [[ "${seen}" == "${known}" ]] && continue
    known="${seen}"
    green_came && return 1
  done
  [[ "$(verdict_of "${R_ID}")" == brought* ]] || return 1
  say_verdict "${R_ID}"
  echo "If one of them is yours, mend it, land it and come again; if not, go on."
}

case "${1:-}" in
  --run)
    shift
    run_check "$@"
    ;;
  --brought-by)
    shift
    give_verdict brought "$@"
    ;;
  --not-the-code)
    shift
    give_verdict none "$@"
    ;;
  -*)
    echo "usage: scripts/check_main.sh [<branch or commit>...]" >&2
    exit 2
    ;;
  *) call "$@" ;;
esac
