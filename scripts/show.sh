#!/bin/bash
# Shows the owner a branch: lands it in `main`, builds the window in the main
# checkout and restarts it on that build.
#
# Every session works in a worktree of its own, and the window is one: what
# is on the screen is always `main`, the main checkout's build, with every
# session's code in it. A bundle built in a worktree would show one session's
# code without the others', and from another path, which macOS asks its
# grants of anew. The owner's word of 2026-11-04: «как организовать работу,
# чтобы сессии не мешали друг другу вливать?», and then «да, делай».
#
# Shows asked for together are one build and one restart, with no leader and no
# word between the sessions. Each lands its branch and stands in the queue
# `show`, which has one place. With the place it looks at the last show: one
# whose build began after this was asked for and has its commit is its own, and
# it takes the result. Otherwise it builds, and what has landed by then is in.
# A session that dies while it builds leaves no result, and the next one builds.
#
# The build stands in `@main` with the landings, so `main` stands still under
# it; the restart does not, and may wait for the owner up to an hour. `main`
# moved past the queue, by an old script or by hand, has the build made again,
# whether it failed or not. A build that gets its place while a show's branch
# still waits to land lets that go first.
#
# In <common git dir>/saqlume-shows: `begun`, the number and the commit of the
# last build begun; `last`, the last result: the number, the commit, the code
# and the branches; `waiting/<pid>`, a show asked for: the number `begun` had,
# `landing` or its commit, the branch; `<number>.log`, five of them.
#
# The main checkout holds no edits of its own: nobody works there. Tracked
# changes in it stop the build. So does a file of the helper that the build does
# not know of (`scripts/native_inputs.sh`): Xcode would leave the helper of the
# build before in the bundle, and the owner would look at the code before.
#
# The helper is built with the window, and restarting the window leaves the
# old helper running: `scripts/restart-helper.sh` brings up the new one first,
# when its code differs, so the window comes back to a helper of its own build.
# It goes before the window because it does not wait for the owner, and the
# window's restart may wait an hour or not happen at all.
#
# The helper is looked at once more after the window. launchd may have taken
# another copy's helper, or none may have come up (task 348), and then the
# window registers it again, which only a window can do. So the window's output
# always goes to a file: the address it is asked at is there.
#
# A signal ends a show that waits or builds. The restart does not listen to
# one: the window has asked the owner by then, and with the script gone their
# «Выйти» would leave no window.
#
# Exit codes: of the landing, with nothing shown: 2, 9, 10, 75 and 143, as of
# scripts/land.sh. Of the show, the same for every branch in it: 0 shown; 1 the
# build or the restart failed, or `main` kept moving past the queue; 2 the main
# checkout is not on `main` or has edits; 3, 4 and 5 are
# `scripts/restart-app.sh`'s, the build being done; 7 the window is shown, but
# the helper of this build does not work, and registering it again did not help
# or could not be done: the last lines say what runs instead — the build before,
# another copy's helper or none — and what to press; 75 no place was given, the
# words say why; 143 stopped.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/show.sh [<branch>]
# With no branch, `main` as it is is built and shown. Without SAQLUME_APP_LOG
# the window's output goes to com.saqlume.Saqlume.window.log in the user's own
# temporary folder.
# By itself: show.sh --turn <number> <commit>, with the place of `show`, and
# show.sh --build <pid of the turn> <until>, with the place of `@main`.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/queue.sh
source "${SCRIPTS}/queue.sh"
# shellcheck source=scripts/old_locks.sh
source "${SCRIPTS}/old_locks.sh"
MAIN="$(dirname "${COMMON}")"
STATE="${COMMON}/saqlume-shows"
# How long the build lets landings of shows go first, and the pause before it
# stands in the queue again, in seconds. A branch may wait for a place of its
# own, and asks may keep coming.
PATIENCE="${SAQLUME_SHOW_PATIENCE:-600}"
PAUSE="${SAQLUME_SHOW_PAUSE:-2}"
# The code of a build that let a landing go first.
YIELDED=76

# put <file> <line>: whole or not at all.
put() {
  echo "$2" >"$1.$$"
  mv "$1.$$" "$1"
}

is_in() { git -C "${MAIN}" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

# Every show asked for whose session is there: its number, commit and branch.
asked() {
  local file line
  for file in "${STATE}/waiting/"*; do
    [[ "${file##*/}" =~ ^[0-9]+$ ]] || continue
    if kill -0 "${file##*/}" 2>/dev/null; then
      line="$(cat "${file}" 2>/dev/null || true)"
      [[ -z "${line}" ]] || echo "${line}"
    else
      rm -f "${file}"
    fi
  done
}

# The branches of the shows a build of the number and the commit given is of,
# by name.
branches_in() {
  local number commit branch names=""
  while read -r number commit branch; do
    [[ -n "${branch}" && "${commit}" != landing ]] || continue
    if ((number < $1)) && is_in "${commit}" "$2"; then
      names="${names:+${names}, }${branch}"
    fi
  done < <(asked | LC_ALL=C sort -k 3)
  echo "${names:-main}"
}

# --- A show asked for ---------------------------------------------------------

show() {
  local branch="$1" number commit code=0
  find_run || exit
  # The steps below take the same one.
  export SAQLUME_RUN_BIN="${RUN}"
  cd "${MAIN}"
  mkdir -p "${STATE}/waiting"
  pass_signals_on
  trap 'rm -f "${STATE}/waiting/$$" "${STATE}/waiting/$$.$$"' EXIT

  # Before the landing: a build begun after it may have the commit before this
  # show stands in the queue.
  number="$(cut -d' ' -f1 "${STATE}/begun" 2>/dev/null || true)"
  number="${number:-0}"
  if [[ "${branch}" == main ]]; then
    commit="$(git rev-parse main)"
  else
    put "${STATE}/waiting/$$" "${number} landing ${branch}"
    run_child "${RUN}" --land "${branch}" --into main || code=$?
    if ((code)); then
      echo "not shown: ${branch} is not landed" >&2
      exit "${code}"
    fi
    commit="$(git rev-parse "refs/heads/${branch}")"
  fi
  put "${STATE}/waiting/$$" "${number} ${commit} ${branch}"

  run_child "${RUN}" --queue show --waits owner --label "${branch}" -- \
    "${MAIN}/scripts/show.sh" --turn "${number}" "${commit}" || code=$?
  exit "${code}"
}

# --- Its turn -----------------------------------------------------------------

# say_result <number> <code> <branches>: whose code was shown, or was not.
say_result() {
  if (($2 == 0)); then
    echo "shown together: $3"
  else
    echo "shown together, with code $2: $3; all of it: ${STATE}/$1.log"
  fi
}

# Takes the result of the last show when it is of this one too.
take_result() {
  local number commit code branches
  read -r number commit code branches 2>/dev/null <"${STATE}/last" || return 0
  ((number > $1)) && is_in "$2" "${commit}" || return 0
  ((code == 0)) || tail -40 "${STATE}/${number}.log" 2>/dev/null || true
  say_result "${number}" "${code}" "${branches}"
  exit "${code}"
}

# finish <number> <commit> <code>: the result, for those who wait too.
finish() {
  local branches
  branches="$(branches_in "$1" "$2")"
  put "${STATE}/last" "$1 $2 $3 ${branches}"
  [[ "${branches}" != *", "* ]] || say_result "$1" "$3" "${branches}"
  exit "$3"
}

# One step of the restart, its words in the log too.
logged() {
  local log="$1" code=0
  shift
  "$@" 2>&1 | tee -a "${log}" || code=${PIPESTATUS[0]}
  return "${code}"
}

turn() {
  local number commit log code until=0 helper=0
  cd "${MAIN}"
  pass_signals_on
  trap drop_locks EXIT
  take_result "$1" "$2"

  if [[ -z "${SAQLUME_RUN_BIN:-}" ]]; then find_run || exit; else RUN="${SAQLUME_RUN_BIN}"; fi
  take_lock "${WINDOW_LOCK}" show
  while :; do
    code=0
    run_child "${RUN}" --queue @main --waits none \
      --label "show: $(branches_in 999999999 main)" -- \
      "${MAIN}/scripts/show.sh" --build "$$" "${until}" || code=$?
    ((code == YIELDED)) || break
    ((until)) || until=$(($(date +%s) + PATIENCE))
    run_child sleep "${PAUSE}"
  done
  # Stopped, or no place: nothing was built, and the next one builds.
  ((code <= 2)) || exit "${code}"
  read -r number commit <"${STATE}/begun"
  ((code == 0)) || finish "${number}" "${commit}" "${code}"

  log="${STATE}/${number}.log"
  # Those the restart starts are deaf to them too, the question to the owner
  # among them.
  trap '' HUP INT TERM
  export SAQLUME_APP_LOG="${SAQLUME_APP_LOG:-$(getconf DARWIN_USER_TEMP_DIR)com.saqlume.Saqlume.window.log}"
  logged "${log}" "${MAIN}/scripts/restart-helper.sh" || helper=$?
  if ((helper)); then
    echo "the helper is looked at again once the window is restarted"
  fi
  logged "${log}" "${MAIN}/scripts/restart-app.sh" || code=$?
  if ((code == 0 || helper)); then
    helper=0
    logged "${log}" "${MAIN}/scripts/restart-helper.sh" --register || helper=$?
  fi
  if ((code == 0 && helper)); then code=7; fi
  finish "${number}" "${commit}" "${code}"
}

# --- The build ----------------------------------------------------------------

# Every process below the pid given.
# shellcheck disable=SC2329 # end_build calls it
below() {
  ps -A -o pid=,ppid= | awk -v root="$1" '
    { parent[$1] = $2 }
    END {
      for (pid in parent) {
        up = parent[pid]
        while (up != root && up > 1 && (up in parent)) up = parent[up]
        if (up == root) print pid
      }
    }'
}

# Ends the build under way with all it started, and lets the lock go.
# shellcheck disable=SC2329 # the trap of `build` calls it
end_build() {
  local pids _
  if [[ -n "${_child}" ]]; then
    pids="$(below "${_child}") ${_child}"
    # shellcheck disable=SC2086 # a pid a word
    kill -TERM ${pids} 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      # shellcheck disable=SC2086
      kill -0 ${pids} 2>/dev/null || break
      sleep 0.5
    done
    # shellcheck disable=SC2086
    kill -KILL ${pids} 2>/dev/null || true
  fi
  drop_locks
}

# Whether the main checkout can be built, or the words why not.
main_ready() {
  local branch edits
  branch="$(git symbolic-ref --short -q HEAD || true)"
  if [[ "${branch}" != main ]]; then
    echo "not shown: the main checkout ${MAIN} is on" \
      "'${branch:-a detached HEAD}', not main"
    return 1
  fi
  edits="$(git status --porcelain --untracked-files=no)"
  [[ -z "${edits}" ]] && return 0
  echo "not shown: the main checkout ${MAIN} has edits; nobody works there," \
    "so they are someone's to commit first:"
  echo "${edits}"
  return 1
}

build() {
  local turn="$1" until="$2" number commit log failed waiting words _
  cd "${MAIN}"
  trap end_build EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # A turn killed while its build waited: the window is another's by now.
  if ! kill -0 "${turn}" 2>/dev/null; then
    echo "the show this build is for is gone" >&2
    exit 143
  fi
  waiting="$(asked | awk '$2 == "landing" { printf " %s", $3 }')"
  if [[ -n "${waiting}" ]] && ((until == 0 || $(date +%s) < until)); then
    echo "letting the landings of other shows go first:${waiting}"
    exit "${YIELDED}"
  fi
  take_lock "${MAIN_LOCK}" build

  for _ in 1 2 3; do
    commit="$(git rev-parse main)"
    number="$(cut -d' ' -f1 "${STATE}/begun" 2>/dev/null || true)"
    number=$((${number:-0} + 1))
    put "${STATE}/begun" "${number} ${commit}"
    log="${STATE}/${number}.log"
    : >"${log}"
    rm -f "${STATE}/$((number - 5)).log"
    if ! words="$(main_ready)"; then
      echo "${words}" | tee -a "${log}" >&2
      exit 2
    fi
    if ! "${MAIN}/scripts/native_inputs.sh" main >>"${log}" 2>&1; then
      cat "${log}" >&2
      echo "not shown: main is not built" >&2
      exit 1
    fi
    echo "building main at $(git log -1 --format='%h %s')"
    failed=0
    run_child flutter build macos --debug >>"${log}" 2>&1 || failed=$?
    # Asked whatever the build said: a merge under it may be what broke it.
    if [[ "$(git rev-parse HEAD)" == "${commit}" ]]; then
      ((failed)) || exit 0
      tail -40 "${log}" >&2
      echo "not shown: the build failed; all of it: ${log}" >&2
      exit 1
    fi
    echo "main moved past the queue during the build; building again"
  done
  echo "main kept moving past the queue: nothing is shown" | tee -a "${log}" >&2
  exit 1
}

case "${1:-}" in
--turn)
  turn "$2" "$3"
  ;;
--build)
  build "$2" "$3"
  ;;
-*)
  echo "usage: scripts/show.sh [<branch>]" >&2
  exit 2
  ;;
*)
  if (($# > 1)); then
    echo "usage: scripts/show.sh [<branch>]" >&2
    exit 2
  fi
  show "${1:-main}"
  ;;
esac
