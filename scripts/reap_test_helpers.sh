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
set -uo pipefail

TEMPORARY_ROOT="/private/tmp"
REAPED=0

strays() {
  # -F gives one field per line: p<pid> for a process, n<name> for a file it
  # holds. Pairing them is how a socket path names the process behind it.
  lsof -U -F pn 2>/dev/null | awk -v root="${TEMPORARY_ROOT}" '
    /^p/ { pid = substr($0, 2); next }
    /^n/ {
      path = substr($0, 2)
      if (path ~ /\/Saqlume\/run\/helper\.sock$/ &&
          (index(path, root) == 1 || index(path, "/tmp/") == 1)) print pid
    }
  ' | sort -u
}

for pid in $(strays); do
  # The executable is checked rather than assumed: a PID is reused, and this
  # sends a signal.
  command="$(ps -o comm= -p "${pid}" 2>/dev/null)"
  [[ "${command}" == */SaqlumeHelper ]] || continue
  kill -TERM "${pid}" 2>/dev/null || continue
  REAPED=$((REAPED + 1))
  for _ in $(seq 1 50); do
    kill -0 "${pid}" 2>/dev/null || break
    sleep 0.1
  done
  # A helper that will not stop on its own terms still must not outlive the run.
  kill -0 "${pid}" 2>/dev/null && kill -KILL "${pid}" 2>/dev/null
done

# Removed after the processes are gone: a helper is still checkpointing its
# database when the signal lands, and a directory taken from underneath it comes
# back half there.
REMOVED=0
for home in "${TEMPORARY_ROOT}"/sq-*; do
  [[ -d "${home}" ]] || continue
  rm -rf "${home}" 2>/dev/null && REMOVED=$((REMOVED + 1))
done

if [[ "${REAPED}" -gt 0 || "${REMOVED}" -gt 0 ]]; then
  printf 'reaped %d stray helper(s), removed %d temporary home(s)\n' \
    "${REAPED}" "${REMOVED}"
fi
