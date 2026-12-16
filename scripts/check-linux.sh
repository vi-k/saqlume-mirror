#!/bin/bash
# The helper's package on Linux: its build and its tests, with the inventory
# scripts/swift_test_shards.sh keeps (task 108): no case skips or leaves
# Linux unnamed. CI's helper-linux job runs it, and so does a Linux stand
# (a copy of the tree, then this script over ssh). macOS has scripts/check.sh.
#
# Not as root: root passes the file permissions the refusal cases set
# (`chmod 0o555` and the like), and those cases would stop checking
# anything.
#
# Usage: scripts/check-linux.sh
#   SWIFT_TEST_SHARDS  as for scripts/swift_test_shards.sh (default: every
#                      core).
# Exit codes: 0 green; 1 the build, a case or the inventory failed; 2 not
# Linux, or root.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}" || exit 2

[[ "$(uname -s)" == Linux ]] || { echo "check-linux.sh is for Linux; macOS has scripts/check.sh" >&2; exit 2; }
(($(id -u) != 0)) || { echo "check-linux.sh runs as a user, not root: root passes the permissions the cases test" >&2; exit 2; }

swift --version || exit 1
swift build --package-path native --build-tests || exit 1
"${ROOT}/scripts/swift_test_shards.sh"
