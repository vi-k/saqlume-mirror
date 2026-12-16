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
# Nothing is lost silently (task 108): after the run scripts/test_inventory.py
# checks the logs and the bundle against the sources — a skip not allowed by
# name, a case compiled out of this system and not listed, a case dealt that
# never finished. Then the check checks itself through the same seam: one
# case is asked to skip, and only the refusal naming that very case counts.
#
# macOS and Linux both. On Linux there is no xcrun: the bundle is an
# executable of its own, run with the cases as its argument, a list at most
# a few hundred long (one argument holds 128 KiB there); TrackerWatchEventsTests
# waits on no fseventsd there and is required on macOS only.
#
# Usage: scripts/swift_test_shards.sh [--enable-code-coverage]
#   SWIFT_TEST_SHARDS  how many shards (default: every core); 1 runs the old
#                      serial `swift test`, for reading a failure in order.
# Expects the tests built with the same flags (swift build --build-tests).
# Exits non-zero when a shard or TrackerWatchEventsTests fails, when no case
# of that class is listed on macOS, when fewer cases run than were dealt, or
# when the inventory or its self-check fails.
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

case "$(uname -s)" in
  Darwin) platform=macos ;;
  Linux) platform=linux ;;
  *) echo "no shards for $(uname -s)" >&2; exit 2 ;;
esac
cores="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
shards="${SWIFT_TEST_SHARDS:-${cores}}"
[[ "${shards}" =~ ^[1-9][0-9]*$ ]] || { echo "SWIFT_TEST_SHARDS is no count: ${shards}" >&2; exit 2; }

# A binary built with coverage writes default.profraw into the working
# directory unless told where, and a shard's would land in the root of the
# copy. .gitignore keeps *.profraw out of the tree (task 212). Where the run
# wants no coverage, it goes nowhere; with coverage swift test names the file
# for its own runs. --skip-build runs what check.sh built, with coverage or not.
quiet_profile=/dev/null
testing_env=(env)
((${#coverage[@]})) || testing_env=(env LLVM_PROFILE_FILE="${quiet_profile}")

bin="$(swift build --package-path native --show-bin-path)" || exit 1
# A folder on macOS, an executable on Linux.
bundle="${bin}/SaqlumeNativePackageTests.xctest"
[[ -e "${bundle}" ]] || { echo "no test bundle at ${bundle}: build the tests first" >&2; exit 1; }
work="${bin}/shards"
rm -rf "${work}"
mkdir -p "${work}" || exit 1

# Runs the cases of the list file $1 in one process, a part at a time on
# Linux; fails when any part fails. Run in the background, it is a subshell
# of its own: a TERM to it reaches the process it waits on, or a stopped
# check would leave that process running.
run_cases() {
  local list="$1" code=0 part child=
  trap '[[ -n "${child}" ]] && kill "${child}" 2>/dev/null; exit 143' TERM
  if [[ "${platform}" == macos ]]; then
    xcrun xctest -XCTest "$(paste -sd, "${list}")" "${bundle}" &
    child=$!
    wait "${child}" || code=1
  else
    split -l 400 "${list}" "${list%.list}.part-" || return 1
    for part in "${list%.list}.part-"*; do
      "${bundle}" "$(paste -sd, "${part}")" &
      child=$!
      wait "${child}" || code=1
    done
  fi
  child=
  return "${code}"
}

inventory() {
  python3 "${ROOT}/scripts/test_inventory.py" check --platform "${platform}" --listed "${work}/all.list" "$@"
}

# The inventory's own seam (task 108): a probe case of each library skips
# when asked, and the check must refuse the run by each probe's name, those
# two lines and no other of the kind. A check that reads no skip, or another
# platform's log, fails here.
self_check() {
  local xctest=TestInventoryProbeTests.testSkipsWhenTheRunAsksItTo
  local swift=TestInventorySwiftProbe.skipsWhenTheRunAsksItTo
  local slash="/"
  { grep -F ".${xctest/./${slash}}" "${work}/all.list"; grep -F ".${swift/./${slash}}()" "${work}/all.list"; } \
    >"${work}/probe.list"
  [[ $(wc -l <"${work}/probe.list" | tr -d ' ') == 2 ]] || {
    echo "inventory self-check: ${xctest} and ${swift} are not listed once each"
    return 1
  }
  grep -v '(' "${work}/probe.list" >"${work}/probe-xctest.list"
  SAQLUME_TEST_INVENTORY_PROBE=1 LLVM_PROFILE_FILE="${quiet_profile}" run_cases "${work}/probe-xctest.list" \
    >"${work}/probe.log" 2>&1
  SAQLUME_TEST_INVENTORY_PROBE=1 LLVM_PROFILE_FILE="${quiet_profile}" \
    swift test --package-path native --skip-build --disable-xctest --filter "${swift%%.*}" \
    >"${work}/probe-swift.log" 2>&1
  local said code
  said=$(inventory --dealt "${work}/probe.list" --swift-testing "${work}/probe-swift.log" "${work}/probe.log")
  code=$?
  local wants=(
    "test inventory: ${xctest} skipped on ${platform}, and allowed-skips.txt does not allow it"
    "test inventory: ${swift} skipped on ${platform}, and allowed-skips.txt does not allow it"
  )
  local want missing=0
  for want in "${wants[@]}"; do
    grep -qFx "${want}" <<<"${said}" || missing=1
  done
  if ((code == 0 || missing)) \
    || grep -E ' skipped on | never finished| is disabled' <<<"${said}" | grep -qvFx -e "${wants[0]}" -e "${wants[1]}"; then
    echo "inventory self-check: the skips asked of ${xctest} and ${swift} were not refused by their names alone:"
    echo "${said}"
    cat "${work}/probe.log" "${work}/probe-swift.log"
    return 1
  fi
  echo "inventory self-check: the skips asked of ${xctest} and ${swift} were refused by their names"
}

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

if ((shards == 1)); then
  "${testing_env[@]}" swift test --package-path native --skip-build "${coverage[@]+"${coverage[@]}"}" 2>&1 \
    | tee "${work}/serial.log"
  code=${PIPESTATUS[0]}
  inventory --dealt "${work}/all.list" --swift-testing "${work}/serial.log" "${work}/serial.log" || code=1
  self_check || code=1
  exit "${code}"
fi

alone=TrackerWatchEventsTests
grep -F ".${alone}/" "${work}/xctest.list" >"${work}/alone.list"
grep -vF ".${alone}/" "${work}/xctest.list" >"${work}/shared.list"
if [[ ! -s "${work}/alone.list" && "${platform}" == macos ]]; then
  echo "no case of ${alone} listed" >&2
  exit 1
fi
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
  LLVM_PROFILE_FILE="${profile}" run_cases "${work}/shard-${k}.list" >"${work}/shard-${k}.log" 2>&1 &
  pids+=($!)
done

failed=()
for ((k = 0; k < shards; k++)); do
  wait "${pids[k]}" || failed+=("$((k + 1))")
done
pids=()

# The machine is quiet of the shards now.
: >"${work}/alone.log"
if [[ -s "${work}/alone.list" ]]; then
  LLVM_PROFILE_FILE="${profile}" run_cases "${work}/alone.list" >"${work}/alone.log" 2>&1 &
  pids=($!)
  wait "${pids[0]}" || failed+=("${alone}")
  pids=()
fi
trap - TERM INT

# A case's end, on either system: `Test Case '-[Module.Class case]' passed`
# on macOS, `Test Case 'Class.case' passed` on Linux. The last `Executed`
# of a log counted only its last part on Linux.
finished() { grep -cE "^Test Case '[^']+' (passed|failed|skipped) \(" "$1"; }

# Whole logs one after another, not interleaved: what a shard said reads in
# its order.
ran=0
for ((k = 0; k < shards; k++)); do
  echo "── shard $((k + 1)) of ${shards}"
  cat "${work}/shard-${k}.log"
  ran=$((ran + $(finished "${work}/shard-${k}.log")))
done
echo "── ${alone}, alone"
cat "${work}/alone.log"
ran=$((ran + $(finished "${work}/alone.log")))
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
logs=("${work}"/shard-*.log "${work}/alone.log")
inventory --dealt "${work}/all.list" --swift-testing "${work}/swift-testing.log" "${logs[@]}" || code=1
self_check || code=1
((code == 0)) && echo "${cases} XCTest cases passed in ${shards} shards and ${alone}"
exit "${code}"
