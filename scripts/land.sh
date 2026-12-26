#!/bin/bash
# Lands a branch in `main`: an accepted task, a small commit of a shared
# document. What the owner is to look at goes by scripts/show.sh, which lands
# it the same way and then builds the window.
#
# Run it from the branch's own worktree or any other copy. It waits for its
# turn, rebases the branch in the copy it is checked out in, checks it quickly
# (`flutter analyze`; the helper's build when the branch changes it; nothing
# for documents alone) and fast-forwards `main`. No rebase and no second run of
# the tests is due before it. Leave the copy alone until it ends. How it works:
# scripts/landing.sh.
#
# Exit codes: 0 landed: run the tests around the files it names, if it names
# any, and read the rules it names; 2 the branch, its copy or the main checkout
# cannot be taken, the words say why; 6 the lock was not free in time; 8 a file
# of the helper is not in macos/Flutter/NativeInputs.xcfilelist, or is gone; 9
# a conflict, the branch is as it was; 10 the quick check is red, the branch
# stays rebased.
#
# Usage: scripts/land.sh <branch>
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRANCH="${1:-}"
if [[ $# -ne 1 || -z "${BRANCH}" || "${BRANCH}" == main ]]; then
  echo "usage: scripts/land.sh <branch>" >&2
  exit 2
fi
# shellcheck source=scripts/landing.sh
source "${SCRIPTS}/landing.sh"
stop_on_signals

take_lock "${MAIN_LOCK}" "${MAIN_WAIT}" "${BRANCH}"
status=0
land_branch "${BRANCH}" || status=$?
((status == 0)) || echo "not landed: ${BRANCH}" >&2
exit "${status}"
