#!/bin/bash
# The queues of the project for its scripts: which `saqlume-run` stands in
# them, and how a long step is run so that a signal reaches it. Sourced by
# scripts/land.sh, scripts/show.sh and scripts/restart-app.sh, under
# `set -euo pipefail`; on its own it does nothing.
#
# The queues, their order and the landing are Saqlume's own
# (docs/architecture.md, «Очереди проекта» and «Вливание»). The scripts used to
# have locks of their own till task 546.

QUEUE_COPY="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN=""

# Whether a wrapper can do what the scripts ask of it: by its usage, which it
# prints for a word it does not know. One that does not start says nothing.
_run_knows() {
  local said
  [[ -x "$1" ]] || return 1
  said="$("$1" --help 2>&1 </dev/null || true)"
  [[ "${said}" == *"--land "* && "${said}" == *"--waits "* ]]
}

# Sets RUN to the wrapper there is; 1 when there is none that does. An empty
# SAQLUME_RUN_BIN passes over the one installed: a mend of the queues
# themselves is landed with the wrapper of its own copy.
installed_run() {
  local bin
  if [[ -n "${SAQLUME_RUN_BIN+set}" ]]; then
    [[ -n "${SAQLUME_RUN_BIN}" ]] || return 1
    if _run_knows "${SAQLUME_RUN_BIN}"; then
      RUN="${SAQLUME_RUN_BIN}"
      return 0
    fi
  fi
  if [[ "$(uname -s)" == Linux ]]; then
    bin="${XDG_DATA_HOME:-${HOME}/.local/share}/saqlume/bin/saqlume-run"
  else
    bin="${HOME}/Library/Application Support/Saqlume/bin/saqlume-run"
  fi
  _run_knows "${bin}" || return 1
  RUN="${bin}"
}

# Sets RUN to the wrapper installed, or to one built here when that is older
# than the scripts, broken or not there. 75, a place not given, when neither
# does.
find_run() {
  installed_run && return 0
  echo "no saqlume-run installed that these scripts can use: building it" \
    "from ${QUEUE_COPY}" >&2
  RUN="${QUEUE_COPY}/native/.build/debug/saqlume-run"
  if swift build --package-path "${QUEUE_COPY}/native" \
    --product saqlume-run >&2 && _run_knows "${RUN}"; then
    return 0
  fi
  echo "no saqlume-run to stand in the queues with" >&2
  return 75
}

_child=""
_signalled=""

# A signal to the script goes to the command it waits for, and the script
# ends when that has. With none, the script ends at once.
pass_signals_on() {
  trap '_pass_on 129' HUP
  trap '_pass_on 130' INT
  trap '_pass_on 143' TERM
}

_pass_on() {
  [[ -n "${_child}" ]] || exit "$1"
  _signalled=1
  # TERM whatever came: bash starts a command in the background deaf to INT.
  kill -TERM "${_child}" 2>/dev/null || true
}

# Runs a command and waits for it. In the background, since bash keeps a signal
# till a command in the foreground ends, but not while it waits.
run_child() {
  local code=0 again
  "$@" &
  _child=$!
  _signalled=""
  wait "${_child}" || code=$?
  while [[ -n "${_signalled}" ]]; do
    _signalled=""
    again=0
    wait "${_child}" 2>/dev/null || again=$?
    # 127: the wait before had its code already, and the signal came after.
    ((again == 127)) || code=${again}
  done
  _child=""
  return "${code}"
}
