#!/bin/bash
# Runs every mandatory check in one command, with coverage for the native suite.
#
# The four checks were run by hand, which meant they ran less often than the code
# changed: 336 green tests coexisted with four rules that could not fire. This
# script exists so a full run costs one command, and so coverage — which would
# have shown those rules' branches at zero — is collected without being asked for.
#
# Usage: scripts/check.sh [--no-app-build] [--no-coverage] [--no-queue] [--fresh]
#   [--retry]
#
# The summary always names what was skipped, so a partial run cannot be mistaken
# for a full one.
#
# A part of the code (swift, dart, app) whose files and tools are the same as on
# a run that passed it is not checked again: the summary names the run that
# did. A change to documents alone checks nothing. How the parts are split and
# where the passes are written: scripts/check_cache.sh. `--fresh` checks every
# part. A run that waited for its place asks once more when it has it: another
# may have passed the same code meanwhile.
#
# `--retry` gives a step that failed a second try, and the summary names what
# passed only then: scripts/check_main.sh, whose result many sessions share,
# runs so.
#
# Before its first step a run takes a place in the queue that every copy of the
# repository on this Mac shares (scripts/check_queue.sh), and waits while the
# places are taken; `--no-queue` goes past it, CHECK_SLOTS sets how many runs go
# at once. The summary ends with what each step cost: wall time, and processor
# time summed over everything the step started. Wall time swells when other runs
# crowd the machine; processor time hardly does, so it is the one that says
# which step is worth making cheaper.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}" || exit 2

RUN_APP_BUILD=1
RUN_COVERAGE=1
RUN_QUEUE=1
RUN_FRESH=0
RUN_RETRY=0
for argument in "$@"; do
  case "${argument}" in
    --no-app-build) RUN_APP_BUILD=0 ;;
    --no-coverage) RUN_COVERAGE=0 ;;
    --no-queue) RUN_QUEUE=0 ;;
    --fresh) RUN_FRESH=1 ;;
    --retry) RUN_RETRY=1 ;;
    *) echo "unknown option: ${argument}" >&2; exit 2 ;;
  esac
done

# Below the owner's window and editor; whatever the run starts inherits it
# (task 147). Absolute, not added: a run under nice already keeps its 10.
renice 10 -p $$ >/dev/null 2>&1 || true
# A model's script run by a case here takes no place of its own: this run
# holds one, and two checks holding both would wait for each other.
export CHECK_QUEUE_OUTER=1

FAILED=()
# What the steps that failed said of it, from their last try alone.
FAILED_LINES=""
SKIPPED=()
# What passed on the second try, and under each what the first one said.
RETRIED=()
LOG="${ROOT}/.check.log"
: >"${LOG}"

# shellcheck source=scripts/check_queue.sh
source "${ROOT}/scripts/check_queue.sh"
# shellcheck source=scripts/check_cache.sh
source "${ROOT}/scripts/check_cache.sh"

# Which parts this run checks: the code as it is before the first step, so an
# edit made while the run goes is not written down as proved.
EARLIER=()
RUN_swift=1
RUN_dart=1
RUN_app=1
# Read by name (${!name}), set through fail_parts.
# shellcheck disable=SC2034
FAILED_swift=0 FAILED_dart=0 FAILED_app=0
choose_parts() {
  local part before when where
  EARLIER=()
  check_fingerprints
  for part in "${CHECK_PARTS[@]}"; do
    printf -v "RUN_${part}" '%s' 1
    [[ "${RUN_FRESH}" == 0 ]] || continue
    before="$(check_passed_before "${part}")"
    [[ -n "${before}" ]] || continue
    printf -v "RUN_${part}" '%s' 0
    read -r _ _ when where <<<"${before}"
    EARLIER+=("${part} (${when}, ${where})")
  done
}
choose_parts

TIMES_FILE="$(mktemp -t check-times)" || TIMES_FILE=""
STEP_TIMES=()
cleanup() {
  release_check_slot
  [[ -n "${TIMES_FILE}" ]] && rm -f "${TIMES_FILE}"
  return 0
}
trap cleanup EXIT

# 1m2.345s, as `times` prints it, in milliseconds.
to_ms() {
  local value="$1" minutes seconds
  minutes="${value%%m*}"
  seconds="${value#*m}"
  seconds="${seconds%s}"
  MS=$((10#${minutes} * 60000 + 10#${seconds%.*} * 1000 + 10#${seconds#*.}))
}

# Processor time, in milliseconds, of every finished child of this shell and
# of everything those children waited for: the second line of `times`. It must
# run in this shell, not in a $( ), whose children are its own, so it goes
# through a file. What a step leaves to die after it is not counted: `flutter
# analyze` kills its analysis server without waiting for it, launchd reaps the
# server, and the step shows a second of processor for the whole analysis.
CHILDREN_CPU_MS=0
children_cpu() {
  CHILDREN_CPU_MS=0
  [[ -n "${TIMES_FILE}" ]] || return 0
  times >"${TIMES_FILE}"
  local user system
  { read -r _; read -r user system; } <"${TIMES_FILE}"
  to_ms "${user}"
  CHILDREN_CPU_MS=${MS}
  to_ms "${system}"
  CHILDREN_CPU_MS=$((CHILDREN_CPU_MS + MS))
}

# 263 → 4m23s, 4000 → 1h06m40s.
duration() {
  local seconds="$1"
  if ((seconds >= 3600)); then
    printf '%dh%02dm%02ds' $((seconds / 3600)) $((seconds % 3600 / 60)) $((seconds % 60))
  else
    printf '%dm%02ds' $((seconds / 60)) $((seconds % 60))
  fi
}

# One line under the step, and a row for the summary. Cores is processor time
# over wall time: about one for a serial suite, near the core count for a
# build or `flutter test` that has the machine to itself.
note_step_time() {
  local name="$1" wall="$2" cpu_ms="$3" line
  STEP_TIMES+=("${wall} ${cpu_ms} ${name}")
  line="  took $(duration "${wall}"), processor $(duration $((cpu_ms / 1000)))"
  if ((wall > 0)); then
    local tenths=$((cpu_ms / (wall * 100)))
    line+=", $((tenths / 10)).$((tenths % 10)) cores"
  fi
  printf '%s\n' "${line}" | tee -a "${LOG}"
}

# A compiler's error, a case of a suite that failed.
ERROR_LINES=': error: |failed \(|\[E\]$'

step() {
  local name="$1"; shift
  printf '\n\033[1m▸ %s\033[0m\n' "${name}"
  printf '\n=== %s ===\n' "${name}" >>"${LOG}"
  local started=${SECONDS} cpu_before passed=1 before first
  children_cpu
  cpu_before=${CHILDREN_CPU_MS}
  # A four-hundred-test run scrolls the one line that matters out of the
  # terminal, so keep a copy: the summary points at it when something fails.
  before="$(wc -c <"${LOG}")"
  "$@" 2>&1 | tee -a "${LOG}" || passed=0
  # `left_testers` clears away what it found: a second look would hide it.
  if ((!passed && RUN_RETRY)) && [[ "$1" != left_testers ]]; then
    first="$(tail -c "+$((before + 1))" "${LOG}" | grep -E "${ERROR_LINES}" | head -5 | sed 's/^/  /')"
    printf '\n\033[33m▸ %s: failed, once more\033[0m\n' "${name}"
    printf '\n=== %s, once more ===\n' "${name}" >>"${LOG}"
    before="$(wc -c <"${LOG}")"
    if "$@" 2>&1 | tee -a "${LOG}"; then
      passed=1
      RETRIED+=("${name}${first:+$'\n'${first}}")
    fi
  fi
  children_cpu
  note_step_time "${name}" $((SECONDS - started)) $((CHILDREN_CPU_MS - cpu_before))
  ((passed)) && return 0
  FAILED+=("${name}")
  FAILED_LINES+="$(tail -c "+$((before + 1))" "${LOG}" | grep -E "${ERROR_LINES}" | head -20)"$'\n'
  return 1
}

print_times() {
  local entry wall cpu name total_cpu=0
  printf '\ntimes (wall, processor):\n'
  if [[ "${RUN_QUEUE}" == 1 ]]; then
    printf '  %9s  %9s  %s\n' "$(duration "${CHECK_QUEUE_WAITED}")" "" "waiting for a check slot"
  else
    printf '  %9s  %9s  %s\n' "" "" "check queue off (--no-queue)"
  fi
  for entry in "${STEP_TIMES[@]+"${STEP_TIMES[@]}"}"; do
    read -r wall cpu name <<<"${entry}"
    total_cpu=$((total_cpu + cpu))
    printf '  %9s  %9s  %s\n' "$(duration "${wall}")" "$(duration $((cpu / 1000)))" "${name}"
  done
  printf '  %9s  %9s  %s\n' "$(duration "${SECONDS}")" "$(duration $((total_cpu / 1000)))" "whole run"
}

native_tests() {
  local flags=()
  [[ "${RUN_COVERAGE}" == 1 ]] && flags+=(--enable-code-coverage)
  # Build with the same flags the test run uses: coverage instrumentation relinks
  # the hook executable, and warming the uninstrumented one warms the wrong file.
  swift build --package-path native --build-tests "${flags[@]+"${flags[@]}"}" || return 1
  # The same script CI runs, so the two cannot drift apart again.
  "${ROOT}/scripts/prewarm_hook.sh"
  # In shards, one xctest each (task 145): the place's share of the machine,
  # as TLC's, so the run holding the other place keeps its half; every core
  # when the run goes past the queue. The queue names the share
  # (CHECK_SLOT_CPUS: the load desk's, or the cores over the places).
  # SWIFT_TEST_SHARDS set by hand wins.
  local cores shards
  cores="$(sysctl -n hw.ncpu 2>/dev/null || echo 1)"
  shards="${cores}"
  if [[ "${CHECK_SLOT_CPUS:-}" =~ ^[1-9][0-9]*$ ]]; then
    shards="${CHECK_SLOT_CPUS}"
  elif [[ -n "${CHECK_SLOTS_IN_USE:-}" ]]; then
    shards=$((cores / CHECK_SLOTS_IN_USE))
  fi
  ((shards < 1)) && shards=1
  SWIFT_TEST_SHARDS="${SWIFT_TEST_SHARDS:-${shards}}" \
    "${ROOT}/scripts/swift_test_shards.sh" "${flags[@]+"${flags[@]}"}"
}

# The package once more, tests and all, with the type solver's old heuristics:
# an expression this Mac's Swift 6.3 infers in milliseconds the runner's 6.1
# gives up as «unable to type-check», and the night was the first to say so (red
# from 2026-12-14 to 24, task 512). Its own folder, so that neither build
# throws the other's work away. Green here is not green there: of 6.1's Sendable
# checks it says nothing.
old_solver_build() {
  swift build --package-path native --build-tests --scratch-path native/.build/old-solver \
    -Xswiftc -Xfrontend -Xswiftc -enable-constraint-solver-performance-hacks \
    -Xswiftc -Xfrontend -Xswiftc -solver-disable-prepared-overloads
}

# Least-covered files first: a branch nobody reaches is the signal worth reading,
# and a total percentage hides it.
native_coverage_report() {
  local bin profile binary
  bin="$(swift build --package-path native --show-bin-path)" || return 1
  binary="${bin}/SaqlumeNativePackageTests.xctest/Contents/MacOS/SaqlumeNativePackageTests"
  [[ -x "${binary}" ]] || { echo "no test binary at ${binary}"; return 1; }
  profile="${bin}/codecov/merged.profdata"
  xcrun llvm-profdata merge -sparse "${bin}"/codecov/*.profraw -o "${profile}" || return 1

  mkdir -p "${ROOT}/coverage"
  local report="${ROOT}/coverage/native-coverage.txt"
  xcrun llvm-cov report "${binary}" \
    -instr-profile "${profile}" \
    -ignore-filename-regex='(/Tests/|\.build/)' >"${report}" || return 1

  awk '
    /^TOTAL/ { total = $0 }
    /\.swift/ { printf "%s\t%s\n", $(NF-3), $1 }
  ' "${report}" | sort -n | head -12 | while IFS=$'\t' read -r percent file; do
    printf '  %7s  %s\n' "${percent}" "${file}"
  done
  printf '\n  full report: coverage/native-coverage.txt\n'
  grep '^TOTAL' "${report}" | awk '{ printf "  lines %s, functions %s, regions %s\n", $(NF-3), $7, $4 }'
}

# The Dart side is small enough that lcov needs no tooling: one pass over the file
# gives the same least-covered-first list the native report prints.
# The suite and the cases of folder events write a report each
# (`flutter_events_tests`); a line is covered if either run hit it. Without
# lcov: `--merge-coverage` merges with `lcov.base.info` through the lcov tool.
dart_coverage_report() {
  local report="${ROOT}/coverage/lcov.info"
  local events="${ROOT}/coverage/lcov.fsevents.info"
  [[ -f "${report}" ]] || { echo "no lcov.info"; return 1; }
  local reports=("${report}")
  [[ -f "${events}" ]] && reports+=("${events}")
  awk -F'[:,]' '
    /^SF:/ { file = $2 }
    /^DA:/ { key = file SUBSEP $2; lines[key] = 1; if ($3 > 0) hit[key] = 1 }
    END {
      for (key in lines) {
        split(key, part, SUBSEP)
        total[part[1]]++
        if (key in hit) covered[part[1]]++
      }
      for (file in total)
        printf "%7.1f%%  %s\n", (covered[file] / total[file]) * 100, file
    }
  ' "${reports[@]}" | sort -n | head -8
}

# The cases of macOS's own folder events (`@Tags(['fsevents'])`, a file each,
# docs/conventions.md): the suite leaves them out, and they run here alone,
# one file at a time, with nothing of the suite's own waiting on `fseventsd`
# beside them (task 253). The files are found by the tag in quotes, as the
# macOS job of CI finds `macos`, and named: `--tags` alone would compile every
# file of the suite to read the tags of its cases.
flutter_events_tests() {
  local files
  files=$(grep -rlE --include='*_test.dart' "[\"']fsevents[\"']" test | sort)
  [[ -n "${files}" ]] || { echo "no test file carries the fsevents tag"; return 1; }
  local coverage=()
  [[ "${RUN_COVERAGE}" == 1 ]] &&
    coverage=(--coverage --coverage-path coverage/lcov.fsevents.info)
  # The empty array spelled out: bash 3.2 under `set -u` takes it as unbound.
  # shellcheck disable=SC2086 # one path a line, none with spaces
  env TZ=UTC flutter test --concurrency=1 ${coverage[@]+"${coverage[@]}"} ${files}
}

# The AppKit host is not part of the SwiftPM package, so `swift test` cannot see
# it. Its suite holds the launch shape, the service registration answers and the
# one operation that moves a directory to the Trash, so it runs with the app.
runner_tests() {
  xcodebuild test \
    -workspace macos/Runner.xcworkspace \
    -scheme Runner \
    -destination 'platform=macOS' \
    -quiet
}

# The console's terminal is a fork of xterm2 kept in packages/xterm2, with its
# own pub get and its own suite: upstream's cases plus the ones each Saqlume
# change brought. Its model, xterm2_core, is Saqlume's fork too, in
# packages/xterm2/core, pure Dart with a suite of its own. The root analyze
# excludes packages/** and the root test does not walk into it, so nothing
# else runs them.
fork_tests() {
  (cd "${ROOT}/packages/xterm2" && flutter pub get && flutter test)
}

core_tests() {
  (cd "${ROOT}/packages/xterm2/core" && dart pub get && dart test)
}

# Upstream analyzed clean as it came, so whatever this finds is ours.
# The run's own `flutter_tester` processes left under launchd. A tester killed
# by `flutter test` in the middle of a `Process.start` leaves the fork child
# waiting for ever for a word from it: a one-thread `flutter_tester` that holds
# what the tester held. Seven of them stood on the owner's Mac 2026-11-13…15,
# all after the last case of run_book_test.dart, which had not waited for its
# journal's `chmod`. A tester that has just been killed may stand there for a
# moment, so only one seen twice counts. What they hold names the test; they
# are this run's, so they go.
left_testers() {
  local group
  group="$(ps -o pgid= -p $$ | tr -d ' ')"
  testers() {
    ps -A -o pid=,ppid=,pgid=,comm= |
      awk -v group="${group}" '$2 == 1 && $3 == group && $4 ~ /flutter_tester$/ { print $1 }'
  }
  local first left=()
  first="$(testers)"
  [[ -z "${first}" ]] && return 0
  sleep 3
  local pid
  for pid in $(testers); do
    grep -qx "${pid}" <<<"${first}" && left+=("${pid}")
  done
  [[ ${#left[@]} -eq 0 ]] && return 0
  for pid in "${left[@]}"; do
    echo "a flutter_tester left under launchd: ${pid}, holding:"
    lsof -p "${pid}" -Fn 2>/dev/null |
      sed -nE 's#^n(/private/(tmp|var/folders)/.*)#  \1#p' | head -5
  done
  kill -9 "${left[@]}" 2>/dev/null
  echo "a test file ended while its code still started a process; wait for it"
  return 1
}

fork_analyze() {
  (cd "${ROOT}/packages/xterm2" && flutter analyze)
}

core_analyze() {
  (cd "${ROOT}/packages/xterm2/core" && dart analyze)
}

# The html tab's nested compositor on Linux is a fork of wayland_native_view
# kept in packages/wayland_native_view (task 410). Its suite skips its cases
# for Linux on the Mac; scripts/check-linux.sh runs them on Linux.
wnv_tests() {
  (cd "${ROOT}/packages/wayland_native_view" && flutter pub get && flutter test)
}

wnv_analyze() {
  (cd "${ROOT}/packages/wayland_native_view" && flutter analyze)
}

CHECK_WHERE="${ROOT}"
[[ "${CHECK_WHERE}" == "${HOME}"/* ]] && CHECK_WHERE="~${CHECK_WHERE#"${HOME}"}"

# Nothing to check takes no place in the queue.
if [[ "${RUN_QUEUE}" == 1 ]] && ((RUN_swift || RUN_dart || RUN_app)); then
  take_check_slot "${CHECK_WHERE} (pid $$, since $(date +%H:%M))" "${LOG}" "scripts/check.sh${*:+ $*}"
  if ((CHECK_QUEUE_WAITED > 0)); then
    choose_parts
    ((RUN_swift || RUN_dart || RUN_app)) || release_check_slot
  fi
fi

# A step of `part`: its failure keeps the part from being written down.
part_step() {
  local part="$1"
  shift
  step "$@" && return 0
  fail_parts "${part}"
  return 1
}

# Keeps each part named from being written down as proved.
fail_parts() {
  local part
  for part in "$@"; do printf -v "FAILED_${part}" "%s" 1; done
}

# Before anything spawns a helper: a previous run that was killed left its
# helpers running, and they are still scanning every process on this machine.
if ((RUN_swift || RUN_app)); then
  "${ROOT}/scripts/reap_test_helpers.sh"
fi

if ((RUN_swift)); then
  part_step swift "swift test --package-path native (in shards)" native_tests
  if [[ "${RUN_COVERAGE}" == 1 ]]; then
    part_step swift "native coverage (least covered first)" native_coverage_report
  else
    SKIPPED+=("native coverage")
  fi
  part_step swift "swift build --package-path native (Swift 6.1's type solver)" old_solver_build
elif ((RUN_app)); then
  # test_integration runs the helper this builds; `swift test` built it before.
  part_step app "swift build --package-path native" swift build --package-path native
fi
# The localisations are generated, not stored: `flutter pub get` writes them
# from the .arb files, and nothing else does — analyze on a tree without them
# fails with a hundred undefined names rather than making them.
if ((RUN_dart || RUN_app)); then
  if ! step "flutter pub get" flutter pub get; then
    fail_parts dart app
  fi
fi
if ((RUN_dart)); then
  part_step dart "flutter analyze" flutter analyze
  # TZ, because the golden pictures carry charts and a chart hangs its grid and
  # its clock labels on local midnight. The owner's Mac stands at +05 and a runner
  # at UTC, which is not a whole number of the three-hour steps the dashboard
  # labels with: the five overview pictures were red on the runner every night
  # from 2026-09-03 while green here. The pictures are taken at UTC; the cases say
  # so themselves if this is ever dropped.
  if [[ "${RUN_COVERAGE}" == 1 ]]; then
    part_step dart "flutter test" env TZ=UTC flutter test --coverage --exclude-tags fsevents
    part_step dart "flutter test (folder events)" flutter_events_tests
    part_step dart "dart coverage (least covered first)" dart_coverage_report
  else
    part_step dart "flutter test" env TZ=UTC flutter test --exclude-tags fsevents
    part_step dart "flutter test (folder events)" flutter_events_tests
  fi
  part_step dart "xterm2 fork tests" fork_tests
  part_step dart "xterm2 fork analyze" fork_analyze
  part_step dart "xterm2_core fork tests" core_tests
  part_step dart "xterm2_core fork analyze" core_analyze
  part_step dart "wayland_native_view fork tests" wnv_tests
  part_step dart "wayland_native_view fork analyze" wnv_analyze
fi
if ((RUN_app)); then
  # Not under test/: these spawn the built helper and talk to it over a real
  # socket, so they belong to a run that has already built the Swift package, and
  # `flutter test` must not pick them up by walking the default directory. Not
  # under integration_test/ either — Flutter reads that name as "run this on a
  # device", which would build and launch the whole app for a case that needs
  # neither.
  part_step app "flutter test test_integration" flutter test test_integration
fi
if ((RUN_dart || RUN_app)); then
  if ! step "no flutter_tester left behind" left_testers; then
    fail_parts dart app
  fi
fi
if ((RUN_app)) && [[ "${RUN_APP_BUILD}" == 1 ]]; then
  part_step app "flutter build macos --debug" flutter build macos --debug
  # The bundle is an artifact, not code, and nothing above looks at it: what its
  # LaunchAgent points at and which architectures its nested binaries carry are
  # only visible here.
  part_step app "verify_bundle.sh" "${ROOT}/scripts/verify_bundle.sh" \
    build/macos/Build/Products/Debug/saqlume.app
  # Runs the app as its own test host, without a Dock icon: the host stays an
  # accessory (`LSUIElement`) for the couple of seconds the suite takes.
  part_step app "xcodebuild test (macos/Runner)" runner_tests
elif ((RUN_app)); then
  # The app part is proved only with its build.
  fail_parts app
  SKIPPED+=(
    "flutter build macos --debug"
    "verify_bundle.sh"
    "xcodebuild test (macos/Runner)"
  )
fi

for part in "${CHECK_PARTS[@]}"; do
  ran="RUN_${part}"
  failed="FAILED_${part}"
  ((${!ran} && !${!failed})) && check_record_pass "${part}" "${CHECK_WHERE}"
done

print_times | tee -a "${LOG}"
printf '\n'
if [[ ${#EARLIER[@]} -gt 0 ]]; then
  earlier="$(printf "%s; " "${EARLIER[@]}")"
  printf "\033[36mpassed before on the same code, not run: %s\033[0m\n" "${earlier%; }"
fi
if [[ ${#SKIPPED[@]} -gt 0 ]]; then
  printf '\033[33mskipped: %s\033[0m\n' "$(IFS=', '; echo "${SKIPPED[*]}")"
fi
for retried in "${RETRIED[@]+"${RETRIED[@]}"}"; do
  printf '\033[33mpassed on the second try: %s\033[0m\n' "${retried}" | tee -a "${LOG}"
done
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf '\033[31mfailed: %s\033[0m\n' "$(IFS=', '; echo "${FAILED[*]}")"
  grep . <<<"${FAILED_LINES}" | head -20
  printf '  full output: .check.log\n'
  exit 1
fi
printf '\033[32mall checks passed\033[0m\n'
