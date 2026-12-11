#!/bin/bash
# Runs the native package's tests in shards, all at once (task 145).
#
# `swift test` alone runs the 4266 XCTest cases one after another on one core:
# 9 min 53 s on 2026-12-10, more than two of them spent waiting on timeouts,
# pauses and sockets. `swift test --parallel` starts an xctest process for
# every single case: twice as fast and four times the processor. Here the
# cases are dealt round-robin into SWIFT_TEST_SHARDS lists, each list one
# xctest process, every process at once: seven shards took 88 s and less
# processor than the serial run. Round-robin, not by class: the cases of a
# class spread over the shards, and the longest class (TrackerRouteTests,
# 143 s) no longer bounds the run. The design and its measurements:
# docs/records/2026-12-10-swift-test-shards-design.md.
#
# The cases that wait on macOS's own folder events (TrackerWatchEventsTests)
# run after the shards, alone: `fseventsd` is one for the whole Mac, and
# beside the shards an event came after a case gave up (task 253,
# docs/records/2026-12-11-file-wait-tests-design.md).
#
# Usage: scripts/swift_test_shards.sh [--enable-code-coverage]
#   SWIFT_TEST_SHARDS  how many shards (default: every core); 1 runs the old
#                      serial `swift test`, for reading a failure in order.
# Expects the tests built with the same flags (swift build --build-tests).
# Exits non-zero when a shard or TrackerWatchEventsTests fails, when no case
# of that class is listed, or when fewer cases run than were dealt.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}" || exit 2

coverage=()
for argument in "$@"; do
  case "${argument}" in
    --enable-code-coverage) coverage=(--enable-code-coverage) ;;
    *) echo "unknown option: ${argument}" >&2; exit 2 ;;
  esac
done

shards="${SWIFT_TEST_SHARDS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 1)}"
[[ "${shards}" =~ ^[1-9][0-9]*$ ]] || { echo "SWIFT_TEST_SHARDS is no count: ${shards}" >&2; exit 2; }

# A binary built with coverage writes default.profraw into the working
# directory unless told where: native/default.profraw is in the repository
# (task 212), and a shard's would land in the root of the copy. Where the run
# wants no coverage, it goes nowhere; with coverage swift test names the file
# for its own runs. --skip-build runs what check.sh built, with coverage or not.
quiet_profile=/dev/null
testing_env=(env)
((${#coverage[@]})) || testing_env=(env LLVM_PROFILE_FILE="${quiet_profile}")

if ((shards == 1)); then
  exec "${testing_env[@]}" swift test --package-path native --skip-build "${coverage[@]+"${coverage[@]}"}"
fi

bin="$(swift build --package-path native --show-bin-path)" || exit 1
bundle="${bin}/SaqlumeNativePackageTests.xctest"
[[ -d "${bundle}" ]] || { echo "no test bundle at ${bundle}: build the tests first" >&2; exit 1; }
work="${bin}/shards"
rm -rf "${work}"
mkdir -p "${work}" || exit 1

# The cases, from the binary itself. Swift Testing's have "()" in the name and
# run below through swift test; xctest runs only XCTest.
LLVM_PROFILE_FILE="${quiet_profile}" \
  swift test --package-path native --skip-build --list-tests >"${work}/all.list" 2>"${work}/list.err" || {
  cat "${work}/list.err"
  echo "swift test --list-tests failed" >&2
  exit 1
}
grep -v '(' "${work}/all.list" >"${work}/xctest.list"
cases=$(wc -l <"${work}/xctest.list" | tr -d ' ')
((cases > 0)) || { echo "no XCTest cases listed" >&2; exit 1; }
alone=TrackerWatchEventsTests
grep -F ".${alone}/" "${work}/xctest.list" >"${work}/alone.list"
grep -vF ".${alone}/" "${work}/xctest.list" >"${work}/shared.list"
[[ -s "${work}/alone.list" ]] || { echo "no case of ${alone} listed" >&2; exit 1; }
dealt=$(wc -l <"${work}/shared.list" | tr -d ' ')
((shards > dealt)) && shards=${dealt}
awk -v n="${shards}" -v d="${work}" '{ print > (d "/shard-" (NR - 1) % n ".list") }' "${work}/shared.list"

# A run's coverage is its own: what an earlier run left would count too.
((${#coverage[@]})) && rm -f "${bin}"/codecov/*.profraw
# Swift Testing first and on its own, before the shards write their coverage
# beside its.
if ! "${testing_env[@]}" swift test --package-path native --skip-build --disable-xctest \
  "${coverage[@]+"${coverage[@]}"}" >"${work}/swift-testing.log" 2>&1; then
  cat "${work}/swift-testing.log"
  echo "Swift Testing failed"
  exit 1
fi

if ((${#coverage[@]})); then
  # The pattern swift test gives its xctest, one file a process: the coverage
  # step merges codecov/*.profraw.
  mkdir -p "${bin}/codecov"
  profile="${bin}/codecov/XCTest%m.%p.profraw"
else
  profile="${quiet_profile}"
fi

pids=()
# Called from the traps below: a check stopped mid-run leaves no shard behind.
# shellcheck disable=SC2329
stop_shards() {
  ((${#pids[@]})) && kill "${pids[@]}" 2>/dev/null
  wait 2>/dev/null
}
trap 'stop_shards; exit 143' TERM
trap 'stop_shards; exit 130' INT

echo "${cases} XCTest cases: ${dealt} in ${shards} shards, then $((cases - dealt)) of ${alone}; $(grep -c '(' "${work}/all.list") Swift Testing beside"
for ((k = 0; k < shards; k++)); do
  LLVM_PROFILE_FILE="${profile}" xcrun xctest -XCTest "$(paste -sd, "${work}/shard-${k}.list")" "${bundle}" \
    >"${work}/shard-${k}.log" 2>&1 &
  pids+=($!)
done

failed=()
for ((k = 0; k < shards; k++)); do
  wait "${pids[k]}" || failed+=("$((k + 1))")
done
pids=()

# The machine is quiet of the shards now.
LLVM_PROFILE_FILE="${profile}" xcrun xctest -XCTest "$(paste -sd, "${work}/alone.list")" "${bundle}" \
  >"${work}/alone.log" 2>&1 &
pids=($!)
wait "${pids[0]}" || failed+=("${alone}")
pids=()
trap - TERM INT

# Whole logs one after another, not interleaved: what a shard said reads in
# its order.
ran=0
for ((k = 0; k < shards; k++)); do
  echo "── shard $((k + 1)) of ${shards}"
  cat "${work}/shard-${k}.log"
  executed=$(grep -E 'Executed [0-9]+ tests?' "${work}/shard-${k}.log" | tail -1 | sed -E 's/.*Executed ([0-9]+) tests?.*/\1/')
  ran=$((ran + ${executed:-0}))
done
echo "── ${alone}, alone"
cat "${work}/alone.log"
executed=$(grep -E 'Executed [0-9]+ tests?' "${work}/alone.log" | tail -1 | sed -E 's/.*Executed ([0-9]+) tests?.*/\1/')
ran=$((ran + ${executed:-0}))
echo "── Swift Testing"
cat "${work}/swift-testing.log"

code=0
if ((${#failed[@]})); then
  echo "failed: ${failed[*]} (shards of ${shards}, or ${alone})"
  code=1
fi
if ((ran != cases)); then
  echo "the shards and ${alone} ran ${ran} XCTest cases of ${cases}"
  code=1
fi
((code == 0)) && echo "${cases} XCTest cases passed in ${shards} shards and ${alone}"
exit "${code}"
