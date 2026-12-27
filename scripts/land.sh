#!/bin/bash
# Lands a branch in `main`: an accepted task, a small commit of a shared
# document. What the owner is to look at goes by scripts/show.sh, which lands
# it the same way and then builds the window.
#
# Run it from the branch's own worktree or any other copy, in the background:
# it waits for its turn in the queue `@main`, rebases the branch in the copy it
# is checked out in, checks it quickly (scripts/landing_check.sh) and
# fast-forwards `main`. No rebase and no second run of the tests is due before
# it. Leave the copy alone until it ends. It is `saqlume-run --land`, and the
# owner has allowed the project's landings (docs/development.md).
#
# Exit codes: 0 landed: run the tests around the files it names, if it names
# any, and read the rules it names; 2 the branch, its copy or the main checkout
# cannot be taken, the words say why; 9 a conflict, the branch is as it was; 10
# the quick check is red, the branch stays rebased; 75 no place was given, the
# words say why: the owner has not allowed the landings, or no helper answers;
# 143 stopped, by the owner or by a signal.
#
# Usage: [SAQLUME_RUN_BIN=<wrapper>] scripts/land.sh <branch>
# An empty SAQLUME_RUN_BIN builds the wrapper from this copy (scripts/queue.sh).
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRANCH="${1:-}"
if [[ $# -ne 1 || -z "${BRANCH}" || "${BRANCH}" == main || "${BRANCH}" == -* ]]; then
  echo "usage: scripts/land.sh <branch>" >&2
  exit 2
fi
# shellcheck source=scripts/queue.sh
source "${SCRIPTS}/queue.sh"
find_run || exit
cd "${SCRIPTS}/.."
exec "${RUN}" --land "${BRANCH}" --into main
