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
# A yes is not the end of the process: AppKit then tears the app down, and a
# window built before task 259 waited there on its Dart VM, a minute on
# 2026-12-12 and once for good. A window that said yes and is still there
# after GONE seconds is ended, TERM and then KILL: its consoles are let go or
# its three seconds for them ran out, its main isolate is stopped by the
# teardown, its lock is given up, and Launch Services hands every launch to
# it while it lingers. One this script did not ask — a copy left by
# an earlier run, or one whose own quit waits for the owner without the lock —
# is waited for and never ended.
#
# With SAQLUME_APP_LOG set to a path, the window's own output, the Flutter
# errors of a debug build among it, goes to that file; `open` drops it
# otherwise.
#
# A restart asked for by itself stands in the project's queue `show`, after the
# show under way and those before it. One of them may restart the window
# meanwhile, and then there is nothing left to do: exit code 0. Without the
# queue — Saqlume is not installed, or the owner has not made it — it goes at
# once and says so. A restart a show calls has the show's place.
#
# From the question to the owner on no signal ends the script, but KILL: their
# «Выйти» would leave no window.
#
# Usage: [SAQLUME_APP_LOG=<file>] scripts/restart-app.sh [<bundle>]
# By itself: restart-app.sh --instead-of <pid of the window or 0> <bundle>, with
# the place of `show`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# The window there was when the restart was asked for; nothing out of the queue.
INSTEAD_OF=""
if [[ "${1:-}" == --instead-of ]]; then
  INSTEAD_OF="$2"
  shift 2
fi
BUNDLE="${1:-${ROOT}/build/macos/Build/Products/Debug/saqlume.app}"
# shellcheck source=scripts/window_lock.sh
source "${ROOT}/scripts/window_lock.sh"
# shellcheck source=scripts/queue.sh
source "${ROOT}/scripts/queue.sh"
# shellcheck source=scripts/old_locks.sh
source "${ROOT}/scripts/old_locks.sh"
# How long the quit waits for the owner's answer. AppleScript's own default is
# two minutes, and an answer given after it still quits the window.
PATIENCE=3600
# How long a window that said yes may take to go. One of this build goes in a
# second (macos/Runner/ConsoleTerminal.swift, `TeardownDeadline`); 13 s is the
# longest healthy end of an older one measured.
GONE=20

if [[ ! -d "${BUNDLE}" ]]; then
  echo "no bundle at ${BUNDLE}" >&2
  exit 1
fi
# As the process's own path names it: the copies of this bundle are found by it.
BUNDLE="$(cd "${BUNDLE}" && pwd -P)"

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

# The program of this bundle, as a copy's command line starts.
PROGRAM="${BUNDLE}/Contents/MacOS/saqlume"

# `ps` in UTF-8 whatever the caller's locale: in the C locale it writes the
# bytes of a name past ASCII as `M-…`, and a path in Cyrillic matched nothing.
cps() {
  LC_ALL=en_US.UTF-8 ps "$@"
}

# The command line of the pid given; nothing when it is gone.
command_of() {
  cps -ww -o command= -p "$1" 2>/dev/null || true
}

# Whether the pid given still runs the command line given. By the command
# line, not by the pid alone: a pid that went is given to the next process,
# and a signal would then go to it. The line is the process's own, read
# before: the window may be a copy of another bundle than the one launched.
runs() {
  [[ -n "$2" && "$(command_of "$1")" == "$2" ]]
}

# Whether the pid given, running the command line given, is gone within the
# seconds given.
gone() {
  local _
  for _ in $(seq 1 $(($2 * 4))); do
    runs "$1" "$3" || return 0
    sleep 0.25
  done
  ! runs "$1" "$3"
}

# The copies of this bundle still running, the window among them. `ps`, not
# `pgrep`: `pgrep -f` takes the path for a pattern, `[Debug]` and the dot in
# `.app` among it, and leaves its own ancestors out.
copies() {
  local pid command
  cps -axww -o pid=,command= | while read -r pid command; do
    if [[ "${command}" == "${PROGRAM}" || "${command}" == "${PROGRAM} "* ]]; then
      echo "${pid}"
    fi
  done
}

# Waits for the shows and the restarts before this one, with the place of
# `show`: exits with the code of the restart made there, or returns to make it
# here when there is no such queue.
stand_in_queue() {
  local code=0 window
  installed_run || return 0
  window="$(holder)"
  pass_signals_on
  cd "${ROOT}"
  run_child "${RUN}" --queue show --waits owner --label restart -- \
    "${ROOT}/scripts/restart-app.sh" --instead-of "${window:-0}" "${BUNDLE}" ||
    code=$?
  ((code == 75)) || exit "${code}"
}

# Whether another restart has done it meanwhile.
is_done() {
  local window
  [[ -n "${INSTEAD_OF}" ]] || return 1
  window="$(holder)"
  [[ -n "${window}" && "${window}" != "${INSTEAD_OF}" ]] || return 1
  [[ " $(copies | tr '\n' ' ')" == *" ${window} "* ]]
}

# One restart at a time, and none while a show builds the bundle. A show calls
# this script with the window's old lock its own; one older than task 537 holds
# only the lock of `main`, and waiting here for a newer show, which waits for
# those locks, would stand both.
if ! held_above "${WINDOW_LOCK}" && ! held_above "${MAIN_LOCK}"; then
  if [[ -z "${INSTEAD_OF}" ]]; then
    stand_in_queue
    echo "restarting without the queue of the shows"
  fi
  trap drop_locks EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  take_lock "${WINDOW_LOCK}" restart
  if is_done; then
    echo "the window is restarted already: pid $(holder)"
    exit 0
  fi
fi

# osascript below too: it waits for the owner's answer.
trap '' HUP INT TERM
window="$(holder)"
# Read before the quit, while it runs: what the waits below know it by.
window_command=""
[[ -z "${window}" ]] || window_command="$(command_of "${window}")"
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
    "a terminal running a command asks the owner first," \
    "and no signal ends this script till they answer"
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
  if ! gone "${window}" "${GONE}" "${window_command}"; then
    if [[ "${answer}" != 0 ]]; then
      echo "the window (pid ${window}) did not quit in ${GONE} s;" \
        "left it running" >&2
      exit 1
    fi
    echo "the window (pid ${window}) said yes and is still there after" \
      "${GONE} s: ending it" >&2
    ! runs "${window}" "${window_command}" ||
      kill -TERM "${window}" 2>/dev/null || true
    if ! gone "${window}" 5 "${window_command}"; then
      ! runs "${window}" "${window_command}" ||
        kill -KILL "${window}" 2>/dev/null || true
      if ! gone "${window}" 5 "${window_command}"; then
        echo "the window (pid ${window}) outlived KILL" >&2
        exit 1
      fi
    fi
  fi
fi

# A copy that quit before this run and still lingers: the launch would go to
# it. It is not ours to end.
for pid in $(copies); do
  # The window this script runs in, quitting: the lock went at the start of
  # its quit, and its plaque may wait for the owner.
  if grep -qx "${pid}" <<<"${chain}"; then
    echo "a copy of the app (pid ${pid}) that is quitting is an ancestor of" \
      "this script: its quit could end this agent's session; restart it by" \
      "hand" >&2
    exit 5
  fi
  if ! gone "${pid}" "${GONE}" "$(command_of "${pid}")"; then
    echo "a copy of the app (pid ${pid}) without the window's lock is still" \
      "running after ${GONE} s; quit it or end it, then run this again" >&2
    exit 1
  fi
done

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
