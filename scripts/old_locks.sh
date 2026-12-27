#!/bin/bash
# shellcheck disable=SC2034 # the locks are for the callers
# The two locks the scripts had before the queues (tasks 537 and 546), held
# beside a queue's place while there are branches with the scripts of then.
# Sourced by scripts/show.sh and scripts/restart-app.sh, under
# `set -euo pipefail`; on its own it does nothing. It goes in the last task of
# epic 538, once no copy has scripts/landing.sh.
#
# A lock is a folder in the repository's common git dir with a file `holder` in
# it: the pid, what for and the time.
#
#   saqlume-window.lock  a show, to the end of its restart, or a restart on its
#                        own.
#   saqlume-show.lock    `main` and the main checkout: a build here, a landing
#                        or a build of an old script.
#
# Whoever needs both takes the window's first. A show.sh older than task 537
# holds the second alone and calls the restart-app.sh of the main checkout: a
# restart whose own ancestor holds either takes none.

COMMON="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse \
  --path-format=absolute --git-common-dir)"
MAIN_LOCK="${COMMON}/saqlume-show.lock"
WINDOW_LOCK="${COMMON}/saqlume-window.lock"

_held_locks=()

# The pids from this script up to launchd.
ancestors() {
  local pid=$$
  while [[ -n "${pid}" && "${pid}" -gt 1 ]]; do
    echo "${pid}"
    pid="$(ps -o ppid= -p "${pid}" | tr -d ' ')"
  done
}

# Whether the lock given is held by an ancestor of this script.
held_above() {
  local holder chain
  holder="$(cat "$1/holder" 2>/dev/null || true)"
  [[ -n "${holder%% *}" ]] || return 1
  # Read whole first: `grep -q` leaving early would fail the pipe.
  chain="$(ancestors)"
  grep -qx "${holder%% *}" <<<"${chain}"
}

# take_lock <folder> <what for>: waits as long as it takes. A lock whose holder
# is gone is taken over.
take_lock() {
  local lock="$1" what="$2" holder pid said=""
  until mkdir "${lock}" 2>/dev/null; do
    holder="$(cat "${lock}/holder" 2>/dev/null || true)"
    pid="${holder%% *}"
    # A lock just made has no holder yet, and is waited for like any other.
    if [[ -n "${pid}" ]] && ! kill -0 "${pid}" 2>/dev/null; then
      echo "the holder of ${lock##*/} (${holder}) is gone; taking it over"
      rm -rf "${lock}"
      continue
    fi
    if [[ "${said}" != "${holder:-just taken}" ]]; then
      said="${holder:-just taken}"
      echo "waiting for ${lock##*/}: ${said}"
    fi
    sleep 1
  done
  _held_locks+=("${lock}")
  echo "$$ ${what} $(date '+%Y-%m-%d %H:%M:%S')" >"${lock}/holder"
}

drop_locks() {
  local lock
  for lock in "${_held_locks[@]+"${_held_locks[@]}"}"; do rm -rf "${lock}"; done
  _held_locks=()
}
