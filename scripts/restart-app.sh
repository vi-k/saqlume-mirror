#!/bin/bash
# Restarts the Saqlume window on the bundle just built, the way the owner left
# it: in front if it was in front, behind his work if it was not.
#
# An agent restarts the window after every build, and the owner may be in it at
# that moment, working in a console. A quiet restart then takes the window from
# under his hands: it comes back behind whatever macOS put in front once it
# quit. His word of 2026-10-20: «если приложение в фокусе, то и перезагружать
# его так, чтобы оно выходило вперёд, а если не активно, тогда как сейчас».
#
# `lsappinfo front` names the application in front without the Accessibility
# grant an agent's session does not have.
#
# The quit is the window's own, the one Cmd-Q makes: a terminal running a
# command has the window ask the owner first, and nothing running quits it at
# once. The owner's word of 2026-10-28: «если работает процесс, то
# предупреждение. если не работает, то спокойный рестарт в любое время».
# The question waits for the owner's answer, and so does this script, up to an
# hour: an agent runs it in the background. «Отмена» keeps the window as it is
# and is not restarted; the script then exits 3. An hour with no answer exits
# 4, and the question is still open in the window: quitting there leaves the
# window closed.
#
# A window that is an ancestor of this script — an agent whose claude daemon
# was started from a console of Saqlume — is not restarted: its quit could take
# the daemon and every background session with it, the agent's own among them.
# The script says so and exits 5.
#
# The window is the copy holding its lock (macos/Runner/SingleInstance.swift),
# and the quit goes to that process by its pid. Not by the bundle id: the test
# host `xcodebuild test` starts for a neighbouring session's check is a copy of
# Saqlume too, from DerivedData, and on 2026-11-27 `tell application id` gave
# the quit to one started 80 ms before, while the window lived on. `pgrep`
# finds the test host as well, and does not list its own ancestors, so the
# waits go by the lock and the pid.
#
# With SAQLUME_APP_LOG set to a path, the window's own output, the Flutter
# errors of a debug build among it, goes to that file; `open` drops it
# otherwise.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/restart-app.sh [<bundle>]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${1:-${ROOT}/build/macos/Build/Products/Debug/saqlume.app}"
# The window's lock: the holder's pid is in it, and the holder keeps it open.
# The window's own temporary folder, TMPDIR as launchd sets it.
LOCK="$(getconf DARWIN_USER_TEMP_DIR)com.saqlume.Saqlume.app.lock"
# How long the quit waits for the owner's answer. AppleScript's own default is
# two minutes, and an answer given after it still quits the window.
PATIENCE=3600

if [[ ! -d "${BUNDLE}" ]]; then
  echo "no bundle at ${BUNDLE}" >&2
  exit 1
fi

# Sends the quit Apple event to the process of the pid given and waits for its
# answer as long as given. Says the answer's error number, 0 for none: -128 is
# the owner's «Отмена», -1712 the end of the patience, -600 a process gone.
# The error comes back through `$()`: a `Ref()` there crashes osascript.
QUIT='ObjC.import("Foundation")
function run(argv) {
  const target = $.NSAppleEventDescriptor
    .descriptorWithProcessIdentifier(Number(argv[0]))
  // aevt quit, kAutoGenerateReturnID, kAnyTransactionID.
  const quit = $.NSAppleEventDescriptor
    .appleEventWithEventClassEventIDTargetDescriptorReturnIDTransactionID(
      0x61657674, 0x71756974, target, -1, 0)
  const error = $()
  // kAEWaitReply | kAECanInteract, as AppleScript sends it.
  const reply = quit.sendEventWithOptionsTimeoutError(
    0x3 | 0x20, Number(argv[1]), error)
  if (reply.isNil()) return String(error.code)
  const number = reply.paramDescriptorForKeyword(0x6572726e) // errn
  return number.isNil() ? "0" : String(number.int32Value)
}'

# The pid of the copy holding the window's lock; nothing when none holds it.
holder() {
  local pid
  pid="$(tr -dc '0-9' 2>/dev/null <"${LOCK}" || true)"
  if [[ -n "${pid}" ]] && lsof -a -t -p "${pid}" "${LOCK}" >/dev/null 2>&1; then
    echo "${pid}"
  fi
}

# The pids from this script up to launchd.
ancestors() {
  local pid=$$
  while [[ -n "${pid}" && "${pid}" -gt 1 ]]; do
    echo "${pid}"
    pid="$(ps -o ppid= -p "${pid}" | tr -d ' ')"
  done
}

window="$(holder)"
# Read whole first: `grep -q` leaving the pipe early would fail the pipe under
# pipefail, and the check with it.
chain="$(ancestors)"
if [[ -n "${window}" ]] && grep -qx "${window}" <<<"${chain}"; then
  echo "the window (pid ${window}) is an ancestor of this script: quitting it" \
    "could end this agent's session; restart it by hand" >&2
  exit 5
fi

front=0
if [[ -n "${window}" ]] &&
  [[ "$(lsappinfo info -only pid "$(lsappinfo front)" | sed -n 's/^"pid"=//p')" == "${window}" ]]; then
  front=1
fi

if [[ -n "${window}" ]]; then
  echo "asking the window (pid ${window}) to quit;" \
    "a terminal running a command asks the owner first"
  # The answer comes back when the owner gives it: «Выйти» is 0, «Отмена»
  # -128, and the end of the patience -1712.
  answer="$(osascript -l JavaScript -e "${QUIT}" "${window}" "${PATIENCE}" 2>&1)" ||
    true
  case "${answer}" in
  0 | -600) ;;
  -128)
    echo "the owner kept the window: a terminal runs a command;" \
      "not restarted" >&2
    exit 3
    ;;
  -1712)
    echo "no answer from the owner in ${PATIENCE} s; the question is" \
      "still open in the window, and quitting there leaves it closed" >&2
    exit 4
    ;;
  *)
    # The wait below says whether the window went all the same.
    echo "quit: ${answer}" >&2
    ;;
  esac
  # Quitting lets the consoles go first, which takes up to three seconds.
  for _ in $(seq 1 40); do
    kill -0 "${window}" 2>/dev/null || break
    sleep 0.25
  done
  if kill -0 "${window}" 2>/dev/null; then
    echo "the window (pid ${window}) did not quit in 10 s; left it running" >&2
    exit 1
  fi
fi

# Bash 3.2 calls an empty array unbound under set -u: spelled so it is not.
output=()
if [[ -n "${SAQLUME_APP_LOG:-}" ]]; then
  output=(--stdout "${SAQLUME_APP_LOG}" --stderr "${SAQLUME_APP_LOG}")
fi
if ((front)); then
  launch=(open ${output[@]+"${output[@]}"} "${BUNDLE}")
  mode="in front, as it was"
else
  launch=(open -g ${output[@]+"${output[@]}"} --env SAQLUME_QUIET_LAUNCH=1 "${BUNDLE}")
  mode="behind, as it was"
fi
# Launch Services may still hold the window just gone: `open` then fails
# with -600, and a second later goes (docs/handoff.md, 2026-09-23). The
# owner launched the window by hand after a show on 2026-12-02.
for attempt in 1 2 3 4 5; do
  "${launch[@]}" && break
  ((attempt < 5)) || exit 1
  sleep 1
done

# The new window is the copy that took the lock.
for _ in $(seq 1 40); do
  pid="$(holder)"
  [[ -n "${pid}" ]] && break
  sleep 0.25
done
if [[ -z "${pid}" ]]; then
  echo "the window did not start" >&2
  exit 1
fi

echo "restarted ${mode}: pid ${pid}, started $(ps -p "${pid}" -o lstart=)"
echo "bundle built $(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' \
  "${BUNDLE}/Contents/Frameworks/App.framework/Resources/flutter_assets/kernel_blob.bin")"
# The Dart kernel stays as it was when only the AppKit host changed: the
# host's own binary tells that build.
echo "host built $(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "${BUNDLE}/Contents/MacOS/saqlume")"
