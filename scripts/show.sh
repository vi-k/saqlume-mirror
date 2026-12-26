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
# The branch gets into `main` the way scripts/land.sh lands it: under the lock
# of every landing it is rebased, checked quickly and merged, so no rebase is
# due before a show. The lock is held to the end of the build, and `main`
# stands still under it. A merge past the lock can still move it: the build is
# then made again, whether it failed or not. The locks and the landing are in
# scripts/landing.sh.
#
# One show at a time: two builds in one `build/` break each other, as four
# `flutter` copies once recreated `macos/Flutter/ephemeral` at once. A second
# show waits for the first and for its restart, which can wait for the owner up
# to an hour (`scripts/restart-app.sh`); landings go on meanwhile.
#
# The main checkout holds no edits of its own: nobody works there. Tracked
# changes in it stop the show before the merge.
#
# A file of the helper that the build does not know of stops the show before
# the merge too (`scripts/native_inputs.sh`): Xcode would leave the helper of
# the build before in the bundle, and the owner would look at the code before.
# `main` is asked again before every build: it may have the branch already and
# have gone on since.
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
# Exit codes: 0 shown; 1 the build or the restart failed, or `main` kept
# moving past the lock; 2 the branch, its copy or the main checkout cannot be
# taken, the words say why; 3, 4 and 5 are `scripts/restart-app.sh`'s, the
# build being done; 6 a lock was not free in time; 7 the window is shown,
# but the helper of this build does not work, and registering it again did not
# help or could not be done: the last lines say what runs instead — the build
# before, another copy's helper or none — and what to press; 8 the
# macos/Flutter/NativeInputs.xcfilelist does not match the helper's
# files, or could not be read: nothing is merged or built; 9 a conflict with
# `main`, the branch is as it was; 10 the quick check is red, the branch stays
# rebased, nothing is merged.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/show.sh [<branch>]
# With no branch, `main` as it is is built and shown. Without SAQLUME_APP_LOG
# the window's output goes to com.saqlume.Saqlume.window.log in the user's own
# temporary folder.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRANCH="${1:-main}"
# shellcheck source=scripts/landing.sh
source "${SCRIPTS}/landing.sh"
stop_on_signals

take_lock "${WINDOW_LOCK}" "${WINDOW_WAIT}" "${BRANCH}"
take_lock "${MAIN_LOCK}" "${MAIN_WAIT}" "${BRANCH}"

main_checked_out || exit 2
edits="$(git -C "${MAIN}" status --porcelain --untracked-files=no)"
if [[ -n "${edits}" ]]; then
  echo "the main checkout ${MAIN} has edits; nobody works there, so they" \
    "are someone's to commit first:" >&2
  echo "${edits}" >&2
  exit 2
fi
refusal="not shown: main is not built"
if [[ "${BRANCH}" != main ]]; then
  landed=0
  land_branch "${BRANCH}" || landed=$?
  if ((landed)); then
    echo "not shown: ${BRANCH} is neither merged nor built" >&2
    exit "${landed}"
  fi
  refusal="not shown: main, which already has ${BRANCH}, is not built"
fi

built=""
for _ in 1 2 3; do
  main_checked_out || exit 2
  before="$(git -C "${MAIN}" rev-parse HEAD)"
  if ! "${SCRIPTS}/native_inputs.sh" main; then
    echo "${refusal}" >&2
    exit 8
  fi
  echo "building main at $(git -C "${MAIN}" log -1 --format='%h %s')"
  failed=0
  run_child_in "${MAIN}" flutter build macos --debug || failed=$?
  # Asked whatever the build said: a merge under it may be what broke it.
  if [[ "$(git -C "${MAIN}" rev-parse HEAD)" == "${before}" ]]; then
    ((!failed)) || exit 1
    built=1
    break
  fi
  echo "main moved past the lock during the build; building again"
done
if [[ -z "${built}" ]]; then
  echo "main kept moving past the lock: nothing is shown" >&2
  exit 1
fi
# The bundle is this show's while it has the window's lock.
drop_lock "${MAIN_LOCK}"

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
