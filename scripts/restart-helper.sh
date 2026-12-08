#!/bin/bash
# Brings the helper up on the bundle just built, when the one running is
# another build.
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
# A build signed with a certificate is brought up by `launchctl kickstart -k`.
# An ad-hoc one is not: the launch constraint is bound to the old binary's
# hash, and a kickstart sends launchd into a loop of EX_CONFIG. That build needs
# the registration done again (`docs/development.md`, «Подпись»), and the
# script says so instead.
#
# Exit codes: 0 the helper runs the bundle's code, as it did or after the
# restart; 1 no bundle, or the restart did not bring the bundle's code up;
# 2 nothing to restart: no helper registered or running, or the one running is
# another bundle's; 3 the bundle is signed ad-hoc and needs the registration.
#
# Usage: scripts/restart-helper.sh [<bundle>]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${1:-${ROOT}/build/macos/Build/Products/Debug/saqlume.app}"
HELPER="${BUNDLE}/Contents/MacOS/SaqlumeHelper"
SERVICE="gui/$(id -u)/com.saqlume.Saqlume.helper"
# How long the new helper is waited for: it answers within a second or two.
WAIT="${SAQLUME_HELPER_WAIT:-30}"

if [[ ! -x "${HELPER}" ]]; then
  echo "no helper in ${BUNDLE}" >&2
  exit 1
fi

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

if ! launchctl print "${SERVICE}" >/dev/null 2>&1; then
  echo "helper: none registered; the window registers it" \
    "(Settings, «Служба helper»)"
  exit 2
fi
pid="$(helper_pid)"
if [[ -z "${pid}" ]]; then
  echo "helper: registered but not running; see launchctl print ${SERVICE}"
  exit 2
fi
path="$(executable "${pid}")"
if [[ "${path}" != "${HELPER}" ]]; then
  echo "helper: pid ${pid} runs ${path:-an unknown file}, not this bundle's;" \
    "left as it is"
  exit 2
fi
want="$(cdhash "${HELPER}")"
have="$(cdhash "+${pid}")"
if [[ -n "${want}" && "${want}" == "${have}" ]]; then
  echo "helper: pid ${pid} already runs this build"
  exit 0
fi
signature="$(codesign -dv "${BUNDLE}" 2>&1 || true)"
if [[ $'\n'"${signature}" == *$'\nSignature=adhoc'* ]]; then
  echo "helper: pid ${pid} runs another build, and this one is signed" \
    "ad-hoc: register the helper again (docs/development.md, «Подпись»)" >&2
  exit 3
fi

echo "helper: pid ${pid} runs another build; restarting it" \
  "(sessions already waiting are announced again)"
launchctl kickstart -k "${SERVICE}"
waited=0
while ((waited < WAIT)); do
  sleep 1
  waited=$((waited + 1))
  now="$(helper_pid)"
  [[ -n "${now}" && "${now}" != "${pid}" ]] || continue
  [[ "$(cdhash "+${now}")" == "${want}" ]] || continue
  if python3 "${ROOT}/scripts/saqlume-ask.py" hello >/dev/null 2>&1; then
    echo "helper: pid ${now} runs this build and answers"
    exit 0
  fi
done
echo "helper: no helper of this build answered in ${WAIT} s; see" \
  "launchctl print ${SERVICE}" >&2
exit 1
