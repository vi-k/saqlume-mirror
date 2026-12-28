#!/bin/bash
# Kills helpers left behind by a test run that was killed before its teardown.
#
# Nothing runs when a test process is killed, so the helpers it started outlive
# it, and a helper left running scans every process on the machine every five
# seconds for as long as nobody notices. Three of them once ran overnight on the
# owner's machine before `ps` showed them.
#
# A run cannot clean up after its own death, so every run cleans up after its
# predecessors. Both suites spawn the real helper — `HelperExecutableTests` on
# the Swift side and the lifecycle cases on the Dart side — so this is one place
# rather than one per suite.
#
# What separates a stray from the owner's helper is where it listens: a test
# gives it a home under /private/tmp, and the registered one lives in
# Application Support. Nothing outside that temporary root is ever signalled.
#
# What separates a stray from a neighbour's is whose child it is (task 589):
# several runs go at once, and a run that is still going has its helpers for
# children of its test process. A helper whose run was killed is launchd's. The
# homes say the same by their names: `sq-…<pid>-…`, the test process that made
# it, so that a home whose helper is not up yet is not taken from under a case.
set -uo pipefail

# Another root only for the cases of this script.
TEMPORARY_ROOT="${SAQLUME_REAP_ROOT:-/private/tmp}"
SOCKET="/Library/Application Support/Saqlume/run/helper.sock"
REAPED=0
SPARED_HOMES=$'\n'
STRAY_HOMES=$'\n'

# Where ps may not run, as in Codex's sandbox, every run looks gone: nothing is
# taken there.
[[ -n "$(ps -o comm= -p $$ 2>/dev/null)" ]] || exit 0

# Each helper that listens in a temporary home: its pid, a tab, the home. A home
# lies right in the root: one deeper is of the cases of this script, whose strays
# a run beside them would take from under them.
helpers() {
  # -F gives one field per line: p<pid> for a process, n<name> for a file it
  # holds. Pairing them is how a socket path names the process behind it.
  lsof -U -F pn 2>/dev/null | awk -v root="${TEMPORARY_ROOT}/" -v socket="${SOCKET}" '
    /^p/ { pid = substr($0, 2); next }
    /^n/ {
      path = substr($0, 2)
      if (index(path, "/tmp/") == 1) path = "/private" path
      home = length(path) - length(socket)
      if (home > length(root) && substr(path, home + 1) == socket && index(path, root) == 1 &&
          index(substr(path, length(root) + 1, home - length(root)), "/") == 0)
        print pid "\t" substr(path, 1, home)
    }
  ' | sort -u
}

# Whether process $1 is there and its run still goes. A test process under
# launchd is what a killed run left: nobody reads what it says.
run_goes() {
  local parent command
  read -r parent command < <(ps -o ppid=,comm= -p "$1" 2>/dev/null)
  [[ -n "${parent:-}" ]] || return 1
  [[ "${parent}" == 1 && "${command}" =~ (^|/)(flutter_tester|xctest)$ ]] && return 1
  return 0
}

while IFS=$'\t' read -r pid home; do
  [[ -n "${pid}" ]] || continue
  # The executable is checked rather than assumed: a PID is reused, and this
  # sends a signal.
  read -r parent command < <(ps -o ppid=,comm= -p "${pid}" 2>/dev/null)
  [[ "${command:-}" == */SaqlumeHelper ]] || continue
  if [[ "${parent}" != 1 ]] && run_goes "${parent}"; then
    SPARED_HOMES+="${home}"$'\n'
    continue
  fi
  kill -TERM "${pid}" 2>/dev/null || continue
  REAPED=$((REAPED + 1))
  STRAY_HOMES+="${home}"$'\n'
  for _ in $(seq 1 50); do
    kill -0 "${pid}" 2>/dev/null || break
    sleep 0.1
  done
  # A helper that will not stop on its own terms still must not outlive the run.
  kill -0 "${pid}" 2>/dev/null && kill -KILL "${pid}" 2>/dev/null
done < <(helpers)

# Whether nobody needs [home] any more: its helper was a stray, or the process
# its name gives is gone. A name with no process in it, as a branch from before
# task 589 makes them, and one whose number has gone to another process wait a
# day: no case lasts that long.
forsaken() {
  local home="$1"
  [[ "${SPARED_HOMES}" == *$'\n'"${home}"$'\n'* ]] && return 1
  [[ "${STRAY_HOMES}" == *$'\n'"${home}"$'\n'* ]] && return 0
  if [[ "${home##*/}" =~ ^sq-([a-z]+-)?([0-9]+)- ]] && ! run_goes "${BASH_REMATCH[2]}"; then
    return 0
  fi
  [[ -n "$(find "${home}" -maxdepth 0 -mmin +1440 2>/dev/null)" ]]
}

# Removed after the processes are gone: a helper is still checkpointing its
# database when the signal lands, and a directory taken from underneath it comes
# back half there.
REMOVED=0
for home in "${TEMPORARY_ROOT}"/sq-*; do
  [[ -d "${home}" ]] && forsaken "${home}" || continue
  rm -rf "${home}" 2>/dev/null && REMOVED=$((REMOVED + 1))
done

if [[ "${REAPED}" -gt 0 || "${REMOVED}" -gt 0 ]]; then
  printf 'reaped %d stray helper(s), removed %d temporary home(s)\n' \
    "${REAPED}" "${REMOVED}"
fi
