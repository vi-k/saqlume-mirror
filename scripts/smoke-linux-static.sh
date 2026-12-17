#!/bin/sh
# Every role of the static helper starts on a Linux with nothing of Swift
# (task 109): CI runs it in an Alpine container on what
# scripts/build-linux-static.sh built. POSIX sh: Alpine has busybox alone.
#
# Usage: scripts/smoke-linux-static.sh <folder with saqlume-helper and links>
# Exit codes: 0 every role answered; 1 one did not, said on stderr.
set -u

DIR="${1:?usage: smoke-linux-static.sh <folder>}"
WORK="$(mktemp -d)"
helper=""
# Only the helper this run started: a bare `kill 0` would end the whole group.
trap '[ -n "${helper}" ] && kill "${helper}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export HOME="${WORK}/home"
mkdir -p "${HOME}"

fail() { echo "smoke-linux-static: $*" >&2; exit 1; }

# A name not in the table.
ln -s "${DIR}/saqlume-helper" "${WORK}/saqlume-other"
"${WORK}/saqlume-other" 2>/dev/null
[ $? -eq 64 ] || fail "an unknown name did not exit 64"

# saqlume-run: its usage, exit 2.
"${DIR}/saqlume-run" </dev/null >/dev/null 2>&1
[ $? -eq 2 ] || fail "saqlume-run without arguments did not exit 2"

# saqlume-run-routine and its name before task 393: not a number, exit 2.
for name in saqlume-run-routine saqlume-run-periodic; do
  "${DIR}/${name}" abc >/dev/null 2>&1
  [ $? -eq 2 ] || fail "${name} abc did not exit 2"
done

# saqlume-mcp answers initialize.
answer="$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}}' \
  | "${DIR}/saqlume-mcp" 2>/dev/null | head -n 1)"
case "${answer}" in
  *'"id":1'*'"result"'*|*'"result"'*'"id":1'*) ;;
  *) fail "saqlume-mcp did not answer initialize: ${answer}" ;;
esac

# saqlume-hook takes an event with no helper to hear it, and exits 0.
printf '{}' | "${DIR}/saqlume-hook" claude SessionStart >/dev/null 2>&1
[ $? -eq 0 ] || fail "saqlume-hook did not exit 0"

# The helper raises its socket and ends on SIGTERM.
socket="${HOME}/.local/share/Saqlume/run/helper.sock"
"${DIR}/saqlume-helper" 2>"${WORK}/helper.log" &
helper=$!
tries=0
while [ ! -S "${socket}" ]; do
  tries=$((tries + 1))
  [ "${tries}" -le 100 ] || { cat "${WORK}/helper.log" >&2; fail "the helper raised no socket in 20 s"; }
  kill -0 "${helper}" 2>/dev/null || { cat "${WORK}/helper.log" >&2; fail "the helper died"; }
  sleep 0.2
done
kill -TERM "${helper}"
wait "${helper}"
status=$?
helper=""
[ "${status}" -eq 0 ] || { cat "${WORK}/helper.log" >&2; fail "the helper ended ${status} on SIGTERM"; }

echo "smoke-linux-static: every role answered"
