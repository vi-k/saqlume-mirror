#!/bin/bash
# Shows the owner a branch: fast-forwards `main` in the main checkout to it,
# builds the window there and restarts it on that build.
#
# Every session works in a worktree of its own, and the window is one: what
# is on the screen is always `main`, the main checkout's build, with every
# session's code in it. A bundle built in a worktree would show one session's
# code without the others', and from another path, which macOS asks its
# grants of anew. The owner's word of 2026-11-04: «как организовать работу,
# чтобы сессии не мешали друг другу вливать?», and then «да, делай».
#
# One show at a time: two builds in one `build/` break each other, as four
# `flutter` copies once recreated `macos/Flutter/ephemeral` at once. The lock
# is a directory in the repository's common git dir; a second show waits for
# the first, up to SAQLUME_SHOW_WAIT seconds (30 minutes by default), and a
# lock whose holder is gone is taken over. The restart can wait for the owner
# up to an hour (`scripts/restart-app.sh`), and the lock is held meanwhile.
#
# The main checkout holds no edits of its own: nobody works there. Tracked
# changes in it stop the show before the merge, and so does a branch that is
# not a fast-forward of `main`: rebase it first.
#
# A file of the helper that the build does not know of stops the show before
# the merge too (`scripts/native_inputs.sh`): Xcode would leave the helper of
# the build before in the bundle, and the owner would look at the code before.
# The tree that will be built is asked: the branch's own, or `main`'s when
# `main` already has the branch and may have gone on since.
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
# Exit codes: 0 shown; 1 the build or the restart failed; 2 `main` could not
# take the branch (edits in the main checkout, another branch checked out
# there, not a fast-forward); 3, 4 and 5 are `scripts/restart-app.sh`'s, the
# build being done; 6 the lock was not free in time; 7 the window is shown,
# but the helper of this build does not work, and registering it again did not
# help or could not be done: the last lines say what runs instead — the build
# before, another copy's helper or none — and what to press; 8 the
# macos/Flutter/NativeInputs.xcfilelist does not match the helper's
# files, or could not be read: nothing is merged or built.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/show.sh [<branch>]
# With no branch, `main` as it is is built and shown. Without SAQLUME_APP_LOG
# the window's output goes to com.saqlume.Saqlume.window.log in the user's own
# temporary folder.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRANCH="${1:-main}"
COMMON="$(git rev-parse --path-format=absolute --git-common-dir)"
MAIN="$(dirname "${COMMON}")"
LOCK="${COMMON}/saqlume-show.lock"
WAIT="${SAQLUME_SHOW_WAIT:-1800}"

held=0
release() {
  if ((held)); then rm -rf "${LOCK}"; fi
}
trap release EXIT

said=0
waited=0
until mkdir "${LOCK}" 2>/dev/null; do
  holder="$(cat "${LOCK}/holder" 2>/dev/null || true)"
  pid="${holder%% *}"
  # A holder gone without letting go: a lock just made has no holder yet,
  # and is waited for like any other.
  if [[ -n "${pid}" ]] && ! kill -0 "${pid}" 2>/dev/null; then
    echo "the show lock's holder (${holder}) is gone; taking the lock over"
    rm -rf "${LOCK}"
    continue
  fi
  if ((!said)); then
    echo "waiting for the show under way: ${holder:-just started}"
    said=1
  fi
  if ((waited >= WAIT)); then
    echo "the show lock was not free in ${WAIT} s: ${holder}" >&2
    exit 6
  fi
  sleep 5
  waited=$((waited + 5))
done
held=1
echo "$$ ${BRANCH} $(date '+%Y-%m-%d %H:%M:%S')" >"${LOCK}/holder"

checked_out="$(git -C "${MAIN}" symbolic-ref --short -q HEAD || true)"
if [[ "${checked_out}" != main ]]; then
  echo "the main checkout ${MAIN} is on '${checked_out:-a detached HEAD}'," \
    "not main" >&2
  exit 2
fi
edits="$(git -C "${MAIN}" status --porcelain --untracked-files=no)"
if [[ -n "${edits}" ]]; then
  echo "the main checkout ${MAIN} has edits; nobody works there, so they" \
    "are someone's to commit first:" >&2
  echo "${edits}" >&2
  exit 2
fi
built="${BRANCH}"
refusal="not shown: ${BRANCH} is neither merged nor built"
if git -C "${MAIN}" merge-base --is-ancestor "${BRANCH}" main 2>/dev/null; then
  built=main
  refusal="not shown: main is not built"
  if [[ "${BRANCH}" != main ]]; then
    refusal="not shown: main, which already has ${BRANCH}, is not built"
  fi
fi
if ! "${SCRIPTS}/native_inputs.sh" "${built}"; then
  echo "${refusal}" >&2
  exit 8
fi
if [[ "${BRANCH}" != main ]]; then
  if ! git -C "${MAIN}" merge --ff-only -q "${BRANCH}"; then
    echo "main does not fast-forward to ${BRANCH}: rebase it on main" >&2
    exit 2
  fi
fi
echo "main at $(git -C "${MAIN}" log -1 --format='%h %s')"

(cd "${MAIN}" && flutter build macos --debug)

export SAQLUME_APP_LOG="${SAQLUME_APP_LOG:-$(getconf DARWIN_USER_TEMP_DIR)com.saqlume.Saqlume.window.log}"
helper=0
"${MAIN}/scripts/restart-helper.sh" || helper=$?
if ((helper)); then
  echo "the helper is looked at again once the window is restarted"
fi
status=0
"${MAIN}/scripts/restart-app.sh" || status=$?
if ((status == 0 || helper)); then
  helper=0
  "${MAIN}/scripts/restart-helper.sh" --register || helper=$?
fi
if ((status == 0 && helper)); then
  status=7
fi
exit "${status}"
