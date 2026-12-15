#!/bin/bash
# Which process is the window. Sourced by scripts/restart-app.sh and
# scripts/restart-helper.sh; on its own it does nothing.
#
# The window is the copy holding the lock of macos/Runner/SingleInstance.swift,
# whatever bundle it runs from. Not the bundle id and not the name: the test
# host of a neighbouring session's check is a copy of Saqlume too.

# The holder's pid is in it, and the holder keeps it open. The window's own
# temporary folder, TMPDIR as launchd sets it.
LOCK="$(getconf DARWIN_USER_TEMP_DIR)com.saqlume.Saqlume.app.lock"

# The pid of the copy holding the window's lock; nothing when none holds it.
holder() {
  local pid
  pid="$(tr -dc '0-9' 2>/dev/null <"${LOCK}" || true)"
  if [[ -n "${pid}" ]] && lsof -a -t -p "${pid}" "${LOCK}" >/dev/null 2>&1; then
    echo "${pid}"
  fi
}
