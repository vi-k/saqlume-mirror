#!/bin/bash
# Brings the helper up on the bundle just built, when the one running is
# another build, another copy's, or none at all.
#
# `scripts/show.sh` rebuilds the helper with the window, but restarting the
# window leaves the helper alone: launchd keeps the old process, and a window
# that asks it for something new gets «Invalid saqlume request payload». It
# happened on 2026-11-30 and again on 2026-12-04, task 76's `set_type`. The
# owner's word of 2026-12-04: the show should bring the new helper up itself.
#
# Old means another CDHash, not an older file. `build_native.sh` installs the
# helper anew on every build, so the file's time — the `built_at` the helper
# says in `hello` — moves with code that did not change. Restarting on it would
# restart the helper on every show, and a restarted helper announces every
# session already waiting once more. The CDHash moves with the code alone.
#
# Two ways to bring it up.
#
# `launchctl kickstart -k`, the way without `--register`, starts whatever
# bundle macOS has written down for the app. That is one path for the bundle
# id, and macOS moves it to the copy whose window last asked about its
# services: each window asks as it starts. On 2026-12-15 a neighbouring
# worktree's window was up, and the kickstart after the main checkout's build
# took the worktree's ad-hoc helper, which macOS killed for its launch
# constraint; the kickstarts after that failed too (task 348). So the kickstart
# is for a signed build whose own window is up, and for nothing else. An ad-hoc
# build is refused either way: its constraint is bound to the old binary's
# hash, and a kickstart sends launchd into a loop of EX_CONFIG.
#
# The registration, the way with `--register`: the service is taken down
# (`launchctl bootout`), and the window registers it again, by the same action
# as its button. It mends all of that, and needs this bundle's window up with
# its output in SAQLUME_APP_LOG, where the address of its Dart VM is
# (`scripts/register-helper.py`). Nothing is taken down until that window has
# answered.
#
# Exit codes, what is so in the end: 0 the helper runs the bundle's code and
# answers; 1 no such bundle, or the helper does not answer; 2 no helper runs;
# 3 it runs the build before of this bundle; 4 it runs another copy's. Beside
# every code but 0 the last lines say what is so and what to do.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/restart-helper.sh [--register]
#   [<bundle>]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/window_lock.sh
source "${ROOT}/scripts/window_lock.sh"
REGISTER=0
if [[ "${1:-}" == --register ]]; then
  REGISTER=1
  shift
fi
BUNDLE="${1:-${ROOT}/build/macos/Build/Products/Debug/saqlume.app}"
SERVICE="gui/$(id -u)/com.saqlume.Saqlume.helper"
# How long a kickstarted helper is waited for: it answers within a second or
# two.
WAIT="${SAQLUME_HELPER_WAIT:-30}"
# The registration makes up to two passes of twenty seconds each
# (`_runRegistrationCycle` in lib/app/app_controller.dart).
REGISTER_WAIT="${SAQLUME_REGISTER_WAIT:-60}"

if [[ ! -x "${BUNDLE}/Contents/MacOS/SaqlumeHelper" ]]; then
  echo "no helper in ${BUNDLE}" >&2
  exit 1
fi
# As a process's own path names it.
BUNDLE="$(cd "${BUNDLE}" && pwd -P)"
HELPER="${BUNDLE}/Contents/MacOS/SaqlumeHelper"

# The pid launchd names for the helper, empty when it runs none. Every command
# here is read whole before it is parsed: a reader that stops early makes the
# writer die of SIGPIPE, and under `pipefail` that fails the pipe however the
# reading went.
helper_pid() {
  local printed
  printed="$(launchctl print "${SERVICE}" 2>/dev/null || true)"
  # The service's own pid is one tab in; deeper ones belong to its parts.
  awk '/^\tpid = [0-9]+$/ && !seen { print $3; seen = 1 }' <<<"${printed}"
}

# The CDHash of a file, or of a process given as +<pid>; empty when codesign
# cannot tell.
cdhash() {
  local described
  described="$(codesign -dvvv "$1" 2>&1 || true)"
  sed -n 's/^CDHash=//p' <<<"${described}"
}

# The executable a process runs, by its full path.
executable() {
  local listed
  listed="$(lsof -a -p "$1" -d txt -Fn 2>/dev/null || true)"
  awk 'sub(/^n/, "") && !seen { print; seen = 1 }' <<<"${listed}"
}

registered() {
  launchctl print "${SERVICE}" >/dev/null 2>&1
}

want="$(cdhash "${HELPER}")"

# What is so now, as an exit code: `state`, with the helper's `pid` and `path`.
look() {
  path=""
  pid="$(helper_pid)"
  if [[ -z "${pid}" ]]; then
    state=2
    return
  fi
  path="$(executable "${pid}")"
  if [[ "${path}" != "${HELPER}" ]]; then
    state=4
  elif [[ -z "${want}" || "$(cdhash "+${pid}")" != "${want}" ]]; then
    state=3
  else
    state=0
  fi
}

answers() {
  python3 "${ROOT}/scripts/saqlume-ask.py" hello >/dev/null 2>&1
}

# Waits up to the seconds given for a helper of this build that answers.
came_up() {
  local waited=0
  while ((waited < $1)); do
    sleep 1
    waited=$((waited + 1))
    look
    if ((state == 0)) && answers; then
      echo "helper: pid ${pid} runs this build and answers"
      return 0
    fi
  done
  return 1
}

# The bundle of the window that is up; nothing when none is.
window_bundle() {
  local window program
  window="$(holder)"
  [[ -n "${window}" ]] || return 0
  program="$(executable "${window}")"
  echo "${program%/Contents/MacOS/*}"
}

# The last word: what is so, and the one thing to do. Exits with the state.
give_up() {
  look
  {
    case "${state}" in
    0)
      echo "helper: pid ${pid} runs this build but does not answer"
      state=1
      ;;
    2)
      if registered; then
        echo "helper: not running, though it is registered"
      else
        echo "helper: not running and not registered"
      fi
      ;;
    3) echo "helper: pid ${pid} still runs the build before" ;;
    4) echo "helper: pid ${pid} runs another copy: ${path:-an unknown file}" ;;
    esac
    local window
    window="$(window_bundle)"
    if ((!REGISTER)); then
      echo "to mend it: scripts/restart-helper.sh --register, once the window" \
        "of ${BUNDLE} is up"
    elif [[ "${window}" == "${BUNDLE}" ]]; then
      echo "to mend it: in the window press «Настройки → Служба helper →" \
        "Зарегистрировать helper»"
    else
      echo "to mend it: quit the window${window:+ of ${window}} if it is up," \
        "open ${BUNDLE} and press «Настройки → Служба helper →" \
        "Зарегистрировать helper» there"
    fi
  } >&2
  exit "${state}"
}

look
if ((state == 0)); then
  if ((!REGISTER)) || answers; then
    echo "helper: pid ${pid} already runs this build"
    exit 0
  fi
  # Just started, perhaps: it is given its time before it is taken down.
  ! came_up "${WAIT}" || exit 0
fi

if ((REGISTER)); then
  if [[ "$(window_bundle)" != "${BUNDLE}" ]]; then
    echo "helper: the window of this bundle is not up, and only it can" \
      "register the helper" >&2
    give_up
  fi
  # Asked before anything is taken down: without the window's answer the
  # helper that runs, whatever it is, is better than none.
  if ! python3 "${ROOT}/scripts/register-helper.py" --check; then
    echo "helper: the window cannot be asked to register it" >&2
    give_up
  fi
  # The window may have been registering it by itself as it started.
  look
  if ((state == 0)) && answers; then
    echo "helper: pid ${pid} runs this build and answers"
    exit 0
  fi
  echo "helper: registering it again through the window" \
    "(sessions already waiting are announced again)"
  ! registered || launchctl bootout "${SERVICE}" || true
  python3 "${ROOT}/scripts/register-helper.py" || give_up
  ! came_up "${REGISTER_WAIT}" || exit 0
  echo "helper: none of this build answered in ${REGISTER_WAIT} s after the" \
    "registration" >&2
  give_up
fi

# No kickstart for a helper that is gone or another copy's: launchd has shown
# what it would start.
((state == 3)) || give_up
if [[ "$(window_bundle)" != "${BUNDLE}" ]]; then
  echo "helper: not restarted: the window of this bundle is not up, and" \
    "launchd could take the helper of another copy" >&2
  give_up
fi
signature="$(codesign -dv "${BUNDLE}" 2>&1 || true)"
if [[ $'\n'"${signature}" == *$'\nSignature=adhoc'* ]]; then
  echo "helper: not restarted: this build is signed ad-hoc" \
    "(docs/development.md, «Подпись»)" >&2
  give_up
fi

echo "helper: pid ${pid} runs another build; restarting it" \
  "(sessions already waiting are announced again)"
launchctl kickstart -k "${SERVICE}" || true
! came_up "${WAIT}" || exit 0
echo "helper: none of this build answered in ${WAIT} s after the restart" >&2
give_up
