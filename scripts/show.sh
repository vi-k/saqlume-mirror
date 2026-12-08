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
# The helper is built with the window, and restarting the window leaves the
# old helper running: `scripts/restart-helper.sh` brings up the new one first,
# when its code differs, so the window comes back to a helper of its own build.
# It goes before the window because it does not wait for the owner, and the
# window's restart may wait an hour or not happen at all.
#
# Exit codes: 0 shown; 1 the build or the restart failed; 2 `main` could not
# take the branch (edits in the main checkout, another branch checked out
# there, not a fast-forward); 3, 4 and 5 are `scripts/restart-app.sh`'s, the
# build being done; 6 the lock was not free in time; 7 the window is shown,
# but the helper still runs the build before: the restart did not bring it up,
# or the build is signed ad-hoc and the helper needs registering again.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/show.sh [<branch>]
# With no branch, `main` as it is is built and shown.
set -euo pipefail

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
if [[ "${BRANCH}" != main ]]; then
  if ! git -C "${MAIN}" merge --ff-only -q "${BRANCH}"; then
    echo "main does not fast-forward to ${BRANCH}: rebase it on main" >&2
    exit 2
  fi
fi
echo "main at $(git -C "${MAIN}" log -1 --format='%h %s')"

(cd "${MAIN}" && flutter build macos --debug)

helper=0
"${MAIN}/scripts/restart-helper.sh" || helper=$?
status=0
"${MAIN}/scripts/restart-app.sh" || status=$?
# No helper to restart, or another bundle's (2), is not this show's to fix.
if ((status == 0)) && ((helper == 1 || helper == 3)); then
  status=7
fi
exit "${status}"
