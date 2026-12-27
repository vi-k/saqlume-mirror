#!/bin/bash
# What the scripts of the TLA+ models (tool/<name>_model/check.sh) share:
# this file orders a run of a model's worlds, and tool/tla/model_world.sh,
# which it loads, checks each world, or says that it passed before.
# Sourced by them; on its own it does nothing.
#
# No world's fingerprint reads this file (task 578): an edit of the queue,
# the pause, the tiers, the jobs, the clean-up, the results or the words of
# a run runs no world again. What a verdict depends on stands in
# model_world.sh, whose head says where the line goes and why; nothing there,
# and no function of a model's script that checks a world, calls a function
# of this file, and this file defines none of theirs.
#
# Each check writes into a folder of its own, BUILD, build/logs/<world>.
# <time>.<pid>.<n>: two runs of one world read each other's output in
# build/ before. After its verdict TLC's states go and the output is copied
# to build/, to be read there. A run clears the folders of runs that are
# gone: their states go, and the last five of a world stay.
#
# A run stands in the queue scripts/check.sh stands in (scripts/check_queue.sh,
# task 147): before its first world it takes a place and holds it to its end,
# and TLC gets the place's share of the machine, not every core: the cores
# and half the memory, divided by the places (MODEL_WORKERS, MODEL_TLC_HEAP).
# Two sessions' TLCs took every core each, and the load stood at 55-66 on 14
# cores (2026-12-07). A run inside scripts/check.sh (CHECK_QUEUE_OUTER=1)
# takes no place of its own: the check holds one. --no-queue goes past the
# queue, and TLC takes every core again. Every run goes at a lower priority
# (nice 10), below the owner's window and editor.
#
# Usage, from a model's check.sh, once its folder is the working directory:
#   source "${HERE}/../tla/model_check.sh"
# or, for a model that checks its worlds apart,
#   mkdir -p "build/run.$$" && cp "${HERE}"/../tla/model_{check,world}.sh "build/run.$$/" || exit 2
#   MODEL_LIB_HOME="${HERE}/../tla"
#   source "build/run.$$/model_check.sh"
# and then
#   model_setup "${HERE}" "$@"
#   set -- ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"}
#   ...
#   model_run_worlds "${CONFIGS[@]}"
# with the script's own check_world <world> (or its check_world.sh's), which
# checks one world in the working directory with TLC at ${JAR}, started by
# model_java rather than java, writing into ${BUILD}, giving it
# -workers ${MODEL_WORKERS}
# where it would take every core, and -Xmx${MODEL_TLC_HEAP} when that is set,
# and returns 0 when it passed, and
# world_inputs <world>, which prints its root module and then its own files,
# a path a line, relative to the model folder; world_tools <world>, which
# prints what names the other tools the world runs, may be left out.

# What checks a world, beside this file: in the repository, or in the copy
# of the two a model's script loads (task 244).
# shellcheck source-path=SCRIPTDIR source=model_world.sh
source "$(dirname "${BASH_SOURCE[0]}")/model_world.sh" || {
  echo "cannot load model_world.sh beside ${BASH_SOURCE[0]}" >&2
  exit 2
}
TLC_URL=https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar

# Runs of the models are paused while the file models-paused stands in the
# common git folder of the repository of model folder $1, which every
# worktree shares: the owner stopped them in every session until they are
# fast (2026-12-08, epic 138), as a run of hours held sessions waiting. A
# run then says so, with what the file says, and exits 4, before it takes a
# place in the queue or starts TLC. MODEL_PAUSE_IGNORE=1 runs anyway, on the
# owner's word.
model_paused() {
  local common
  [[ "${MODEL_PAUSE_IGNORE:-}" == 1 ]] && return 0
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [[ -f "${common}/models-paused" ]] || return 0
  {
    echo "model runs are paused: ${common}/models-paused"
    cat "${common}/models-paused"
    echo "MODEL_PAUSE_IGNORE=1 runs anyway, on the owner's word."
  } >&2
  exit 4
}

# Sets the model in folder $1 up: MODEL_NAME, BUILD, JAR (TLC, downloaded
# once into the lease model's build/ and checked on every run), MODEL_FRESH,
# and MODEL_ARGS, the arguments after $1 without --fresh and --no-queue; then
# takes the run's place in the queue (model_queue). Exits 2 when TLC cannot be
# had.
model_setup() {
  model_begin "$@"
  command -v java >/dev/null || {
    echo "java not found: TLC needs a JDK" >&2
    exit 2
  }
  mkdir -p "${BUILD}" "$(dirname "${JAR}")"
  if [[ ! -f "${JAR}" ]]; then
    curl -fsSL -o "${JAR}.part" "${TLC_URL}" || {
      echo "cannot download ${TLC_URL}" >&2
      exit 2
    }
    mv "${JAR}.part" "${JAR}"
  fi
  if [[ "$(sha256 "${JAR}")" != "${TLC_SHA256}" ]]; then
    echo "${JAR} is not TLC 1.7.4 (sha256 differs); delete it to download again" >&2
    exit 2
  fi
  model_queue
  return 0
}

# Sets MACHINE_CORES and MACHINE_MEMORY (in bytes) as the system says them,
# each empty when it does not. MODEL_MEMINFO stands for /proc/meminfo in the
# cases.
_model_machine() {
  local meminfo="${MODEL_MEMINFO:-/proc/meminfo}"
  MACHINE_CORES="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null)"
  [[ "${MACHINE_CORES}" =~ ^[1-9][0-9]*$ ]] || MACHINE_CORES=""
  MACHINE_MEMORY="$(sysctl -n hw.memsize 2>/dev/null)"
  if ! [[ "${MACHINE_MEMORY}" =~ ^[1-9][0-9]*$ ]]; then
    # In kB; bash, not awk, multiplies: an old mawk prints past 2^31 wrong.
    MACHINE_MEMORY="$(awk '/^MemTotal:/ { print $2 }' "${meminfo}" 2>/dev/null)"
    if [[ "${MACHINE_MEMORY}" =~ ^[1-9][0-9]*$ ]]; then
      MACHINE_MEMORY=$((MACHINE_MEMORY * 1024))
    else
      MACHINE_MEMORY=""
    fi
  fi
  return 0
}

# The MaxHeapSize Java names with these words, empty if it names none.
_model_java_max_heap() {
  java "$@" -XX:+PrintFlagsFinal -version 2>/dev/null |
    awk '$2 == "MaxHeapSize" { print $4; exit }'
}

# Asks Java, as TLC starts it, whether it keeps a heap of SIZE (as 9216m).
# 0: it does; 1: it refuses to start, which its option variables may make
# it do with a first heap above SIZE; 2: they set the heap themselves
# (_JAVA_OPTIONS outranks the command line, in any spelling Java reads),
# and MODEL_JAVA_HEAP names it. Java's alignment is no setting: the heap is
# compared with the one Java keeps without its option variables. A Java
# that names no MaxHeapSize cannot say: 0, and MODEL_JAVA_HEAP_SAID empty.
_model_java_heap() {
  local size="$1" kept bare
  MODEL_JAVA_HEAP=""
  MODEL_JAVA_HEAP_SAID=1
  java -XX:+UseParallelGC "-Xmx${size}" -version >/dev/null 2>&1 || return 1
  kept="$(_model_java_max_heap -XX:+UseParallelGC "-Xmx${size}")"
  bare="$(
    unset _JAVA_OPTIONS JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS
    _model_java_max_heap -XX:+UseParallelGC "-Xmx${size}"
  )"
  if ! [[ "${kept}" =~ ^[0-9]+$ ]]; then
    MODEL_JAVA_HEAP_SAID=""
    return 0
  fi
  [[ "${bare}" =~ ^[0-9]+$ ]] || return 0
  ((kept == bare)) && return 0
  MODEL_JAVA_HEAP="$((kept / 1048576))m"
  return 2
}

# The share's heap as Java keeps it: refused or outranked, TLC keeps
# Java's own, and the run says so rather than name a share Java does not
# keep.
_model_heap_kept() {
  local status=0
  _model_java_heap "${MODEL_TLC_HEAP}" || status=$?
  case "${status}" in
    1)
      echo "Java refuses a heap of ${MODEL_TLC_HEAP}: TLC keeps Java's own"
      MODEL_TLC_HEAP=""
      ;;
    2)
      echo "Java keeps a heap of ${MODEL_JAVA_HEAP}, its options outrank -Xmx: TLC keeps it"
      MODEL_TLC_HEAP=""
      ;;
  esac
  return 0
}

# Lowers the run's priority, takes its place in the queue and sets the
# share of the machine TLC gets (task 147): MODEL_WORKERS, TLC's -workers
# (auto: every core), and MODEL_TLC_HEAP, its -Xmx (empty: Java's own). The
# place is held while the run's shell lives (take_check_slot), so call it in
# that shell. A share is the cores divided by the places (at least one), and
# half the memory divided by them: with two places half the cores and a
# quarter of the memory, as much as Java gives a process by default, and the
# two places leave the other half of the memory to checks and the window.
# The queue names it (CHECK_SLOT_CPUS, CHECK_SLOT_MEMORY_MB): the load desk's
# share (task 148), or the same division.
model_queue() {
  local slots="${CHECK_SLOTS:-2}" where cpus="" memory=""
  MODEL_WORKERS=auto
  MODEL_TLC_HEAP=""
  # Absolute, not added: a run under nice already, or inside a check, keeps
  # its 10. Whatever the run starts inherits it.
  renice 10 -p $$ >/dev/null 2>&1 || true
  if [[ "${MODEL_QUEUE}" == 0 ]]; then
    echo "check queue off (--no-queue): TLC takes every core"
    return 0
  fi
  [[ "${slots}" =~ ^[1-9][0-9]*$ ]] || slots=2
  if [[ "${CHECK_QUEUE_OUTER:-}" == 1 ]]; then
    echo "inside a check's slot: no slot of its own"
    # The share the check itself was given, whatever the number of places is
    # by now; a check past the queue names none.
    cpus="${CHECK_SLOT_CPUS:-}"
    memory="${CHECK_SLOT_MEMORY_MB:-}"
  else
    where="$(dirname "$(dirname "${MODEL_LIB_HOME}")")"
    # shellcheck source=scripts/check_queue.sh
    if source "${where}/scripts/check_queue.sh" 2>/dev/null; then
      [[ -n "${HOME:-}" && "${where}" == "${HOME}"/* ]] && where="~${where#"${HOME}"}"
      take_check_slot "model ${MODEL_NAME} ${MODEL_ARGS[*]:-fast}, ${where} (pid $$, since $(date +%H:%M))" \
        "" "model ${MODEL_NAME} ${MODEL_ARGS[*]:-fast}"
      slots="${CHECK_SLOTS_IN_USE}"
      cpus="${CHECK_SLOT_CPUS:-}"
      memory="${CHECK_SLOT_MEMORY_MB:-}"
    else
      # As a queue that cannot be set up: the run goes on, with its share,
      # since the machine may be busy all the same.
      echo "check queue unavailable (no ${where}/scripts/check_queue.sh); running without it"
    fi
  fi
  _model_machine
  if [[ "${cpus}" =~ ^[1-9][0-9]*$ ]]; then
    MODEL_WORKERS="${cpus}"
  elif [[ -n "${MACHINE_CORES}" ]]; then
    MODEL_WORKERS=$((MACHINE_CORES / slots))
    ((MODEL_WORKERS < 1)) && MODEL_WORKERS=1
  fi
  if [[ "${memory}" =~ ^[1-9][0-9]*$ ]]; then
    MODEL_TLC_HEAP="${memory}m"
  elif [[ -n "${MACHINE_MEMORY}" ]]; then
    MODEL_TLC_HEAP="$((MACHINE_MEMORY * ${CHECK_MEMORY_SHARE:-50} / 100 / slots / 1048576))m"
  fi
  [[ -n "${MODEL_TLC_HEAP}" ]] && _model_heap_kept

  local heap="${MODEL_TLC_HEAP:-as Java sets it}"
  [[ -n "${MODEL_TLC_HEAP}" && -z "${MODEL_JAVA_HEAP_SAID:-}" ]] &&
    heap="${MODEL_TLC_HEAP} asked (Java does not say the heap it keeps)"
  echo "TLC's share of the machine: ${MODEL_WORKERS} workers, heap ${heap}"
  return 0
}

# model_setup without TLC: the pause, what the checks of the worlds stand on
# (_model_world_begin), the arguments. What the cases of
# model_check_test.dart call.
model_begin() {
  local argument
  model_paused "$1"
  _model_world_begin "$1"
  shift
  MODEL_TIER=named
  MODEL_QUEUE=1
  MODEL_ARGS=()
  for argument in "$@"; do
    case "${argument}" in
      --fresh) MODEL_FRESH=1 ;;
      --no-queue) MODEL_QUEUE=0 ;;
      *) MODEL_ARGS+=("${argument}") ;;
    esac
  done
  return 0
}

# Sets MODEL_TIER and CONFIGS, the worlds to run, from the words after
# --fresh and the script's FAST_WORLDS and FULL_WORLDS (task 144): no word
# or fast runs the worlds of the fast tier, which a task runs as it works;
# full runs those of the full tier, which it runs at its check; worlds named
# run as they are, the tier named. fast and full stand alone: with a world
# name, among names, or with an empty word the script stops with 2. A model
# with no long worlds has the same lists in both.
# CONFIGS is the script's, which runs them.
# shellcheck disable=SC2034
model_tier_configs() {
  MODEL_TIER=fast
  CONFIGS=("${FAST_WORLDS[@]}")
  (($#)) || return 0
  case "$1" in
    fast | full)
      if (($# > 1)); then
        echo "check.sh $1 takes no world names: $*" >&2
        exit 2
      fi
      MODEL_TIER="$1"
      [[ "$1" == full ]] && CONFIGS=("${FULL_WORLDS[@]}")
      ;;
    "")
      echo "check.sh takes no empty world name" >&2
      exit 2
      ;;
    *)
      # A tier word or an empty word among the names is no world.
      local word
      for word in "$@"; do
        case "${word}" in
          fast | full)
            echo "check.sh $1 ...: $word is a tier, not a world name" >&2
            exit 2
            ;;
          "")
            echo "check.sh takes no empty world name" >&2
            exit 2
            ;;
        esac
      done
      MODEL_TIER=named
      CONFIGS=("$@")
      ;;
  esac
  return 0
}

# Says which tier ran: on the fast one, also which worlds the full tier
# adds, and what else MODEL_TIER_ALSO names (the tracker's mutants). Worlds
# named say nothing.
model_tier_say() {
  local world left=() fast
  case "${MODEL_TIER}" in
    full)
      echo "full level"
      return 0
      ;;
    fast) ;;
    *) return 0 ;;
  esac
  fast=" ${FAST_WORLDS[*]} "
  for world in "${FULL_WORLDS[@]}"; do
    [[ "${fast}" == *" ${world} "* ]] || left+=("${world}")
  done
  # shellcheck disable=SC2206 # words, one an item
  left+=(${MODEL_TIER_ALSO:-})
  if ((${#left[@]})); then
    echo "fast level; left to the full level (check.sh full): ${left[*]}"
  else
    echo "fast level, the same worlds as the full one"
  fi
  return 0
}

# Removes the copies (build/copy.<pid>...) and the copies of this file
# (build/run.<pid>, task 244) of runs that are gone, and clears their
# outputs (_model_clean_logs).
_model_clean_copies() {
  local old pid
  # A run that cannot ask after itself cannot tell the dead from the live
  # (Codex's sandbox refuses ps): it clears nothing, and its own copy of
  # this file, made before it, stays (task 244).
  ps -p $$ >/dev/null 2>&1 || return 0
  for old in "${MODEL_BUILD}"/copy.* "${MODEL_BUILD}"/run.*; do
    [[ -e "${old}" || -L "${old}" ]] || continue
    pid="${old##*/copy.}"
    pid="${pid##*/run.}"
    pid="${pid%%.*}"
    [[ "${pid}" =~ ^[0-9]+$ && "${pid}" != "$$" ]] || continue
    # ps, not kill -0: a run of another user or sandbox refuses a signal,
    # and is not dead for it.
    ps -p "${pid}" >/dev/null 2>&1 || rm -rf "${old}"
  done
  _model_clean_logs
  return 0
}

# The outputs of the checks, build/logs/<world>.<time>.<pid>.<n> (task 244):
# those of runs that are gone lose what TLC left of its states, a run
# stopped before it took them away, and only the last five of each world
# stay. A live run's are not touched: a message it is still to print names
# one.
_model_clean_logs() {
  local name rest pid world last="" count=0
  [[ -d "${MODEL_BUILD}/logs" ]] || return 0
  # Newest first, a world's together: its name, then '.', then the time.
  while IFS= read -r name; do
    rest="${name%.*}"
    pid="${rest##*.}"
    rest="${rest%.*}"
    world="${rest%.*}"
    [[ "${pid}" =~ ^[0-9]+$ && -n "${world}" ]] || continue
    ps -p "${pid}" >/dev/null 2>&1 && continue
    rm -rf "${MODEL_BUILD}/logs/${name}/states"
    [[ "${world}" == "${last}" ]] || count=0
    last="${world}"
    count=$((count + 1))
    ((count > 5)) && rm -rf "${MODEL_BUILD:?}/logs/${name}"
  done < <(cd "${MODEL_BUILD}/logs" && printf '%s\n' * | LC_ALL=C sort -r)
  return 0
}

# After the verdict: what TLC left of its states goes, and the output is
# copied to build/, where one looks for it. No check reads the copy.
_model_publish() {
  rm -rf "$1/states"
  rmdir "$1" 2>/dev/null && return 0
  cp -R "$1/." "${MODEL_BUILD}/" 2>/dev/null
  return 0
}

# Whether a world of the model may be checked apart: then every world goes
# as a job, so that a stop ends its process whole.
_model_apart() {
  [[ -f "${MODEL_HERE}/check_world.sh" || -f "${MODEL_HERE}/check_mutant.sh" ]]
}

# The file of the worlds' results (task 152): with MODEL_RESULTS set, a run
# adds a line on each world it checked, tab-separated after the header
# `# model results 1`: the world, how it ended (ran, cached, failed, died,
# refused), the folder of its output or -, and the property it broke or -.
# A job writes its line to MODEL_RESULT_TO, which the run adds when it
# prints the job. Without either nothing is written.
_model_results_wanted() { [[ -n "${MODEL_RESULT_TO:-}${MODEL_RESULTS:-}" ]]; }

# Adds the line of world $1 ended as $2, its output $3 and property $4.
_model_result() {
  if [[ -n "${MODEL_RESULT_TO:-}" ]]; then
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "${3:--}" "${4:--}" >"${MODEL_RESULT_TO}"
  elif [[ -n "${MODEL_RESULTS:-}" ]]; then
    _model_results_line "$(printf '%s\t%s\t%s\t%s' "$1" "$2" "${3:--}" "${4:--}")"
  fi
  return 0
}

# Adds `line` to MODEL_RESULTS, under its header when the file has none.
_model_results_line() {
  [[ -s "${MODEL_RESULTS}" ]] || printf '# model results 1\n' >>"${MODEL_RESULTS}"
  printf '%s\n' "$1" >>"${MODEL_RESULTS}"
}

# The property a failed world broke, from what its check printed and what
# TLC wrote (the files named): a world that should have found a violation
# says `expected <property> to be violated`, which comes first; then TLC's
# own error. `temporal` for a temporal property, - when none is said.
_model_property() {
  local files=() file name=""
  for file in "$@"; do [[ -f "${file}" ]] && files+=("${file}"); done
  if ((${#files[@]})); then
    name="$(grep -h -o -E 'expected [^ ]+ to be violated' "${files[@]}" 2>/dev/null |
      head -1 | awk '{print $2}')"
    [[ -n "${name}" ]] ||
      name="$(grep -h -o -E '^Error: Invariant [^ ]+ is violated' "${files[@]}" 2>/dev/null |
        head -1 | awk '{print $3}')"
    [[ -n "${name}" ]] ||
      name="$(grep -h -o -E '^Error: Action property [^ ]+' "${files[@]}" 2>/dev/null |
        head -1 | awk '{print $4}')"
    [[ -n "${name}" ]] || ! grep -q -h '^Error: Temporal properties were violated' "${files[@]}" 2>/dev/null ||
      name=temporal
  fi
  printf '%s\n' "${name:--}"
}

# Whether TLC gave a verdict in its output `file`: an error of a property, or
# its closing line — `Model checking completed`, or `Finished in`, which a
# walk at random (`-simulate`, the lease's traces) ends with too. A world
# that failed without one did not fail its properties: TLC did not run or
# broke off (a JVM that would not start, no memory, no disk), and the world
# died (review of task 152, finding 1). An end said after such a break is no
# verdict.
_model_verdict() {
  [[ -f "$1" ]] || return 1
  grep -q -E '^Error: (Invariant|Action property|Temporal)' "$1" 2>/dev/null && return 0
  grep -q -E 'OutOfMemoryError|No space left on device|TLC threw an unexpected exception' "$1" 2>/dev/null &&
    return 1
  grep -q -E '^Model checking completed|^Finished in' "$1" 2>/dev/null
}

# The output of the last TLC a world ran, in MODEL_LOG: the newest `.out`.
# A world may run two, as the lease's coverage does, and only the last
# says how the world ended (review of task 152, round 2).
_model_last_out() {
  local newest
  # shellcheck disable=SC2012 # TLC's outputs are the model's own names.
  newest="$(ls -t "${MODEL_LOG}"/*.out 2>/dev/null | head -1)"
  printf '%s\n' "${newest}"
}

# The result line of a world checked into MODEL_LOG: ran; failed, with the
# property from `said`, what it printed, and its last TLC output, when that
# output gives a verdict; died when it gives none.
_model_result_of() {
  local world="$1" passed="$2" said="$3" out=- property=- last=""
  [[ -d "${MODEL_LOG}" ]] && out="${MODEL_LOG}" && last="$(_model_last_out)"
  if ((passed)); then
    _model_result "${world}" ran "${out}" -
  elif [[ -n "${last}" ]] && _model_verdict "${last}"; then
    property="$(_model_property "${said}" "${last}")"
    _model_result "${world}" failed "${out}" "${property}"
  else
    _model_result "${world}" died "${out}" -
  fi
}

# One world of the run: model_world_check on a copy at `copy`, and what it
# says of the world's end, in words, in build/ and in the file of results.
# Returns 1 when the world failed.
_model_world() {
  local copy="$1" world="$2" said="" code=0
  # Said below as failed when even the file for its output cannot be made.
  MODEL_END=failed
  MODEL_WHY=""
  MODEL_LOG=""
  # With results wanted, what the check prints is kept to find the property
  # it broke, and printed after it, whole.
  if _model_results_wanted; then
    said="${copy}.said"
    mkdir -p "$(dirname "${said}")"
    model_world_check "${copy}" "${world}" >"${said}" || code=$?
    cat "${said}" 2>/dev/null
  else
    model_world_check "${copy}" "${world}" || code=$?
  fi
  case "${MODEL_END} ${MODEL_WHY}" in
    cached\ *)
      printf '%s: passed before on the same code, not run: %s\n' "${world}" "${MODEL_WHY}"
      ;;
    passed\ changed)
      printf '%s: its files, tools or scripts changed while it ran, not written down\n' "${world}"
      ;;
    failed\ no-file) echo "${world}: no file to check it with in ${MODEL_HERE}" ;;
    failed\ no-load)
      echo "${world}: $(_model_check_file "${MODEL_HERE}" "${world}") does not load"
      ;;
  esac
  [[ -n "${MODEL_LOG}" ]] && _model_publish "${MODEL_LOG}"
  if [[ -n "${said}" ]]; then
    if [[ "${MODEL_END}" == cached ]]; then
      _model_result "${world}" cached - -
    else
      _model_result_of "${world}" "$((code == 0))" "${said}"
    fi
    rm -f "${said}"
  fi
  return "${code}"
}

# Checks each world with check_world, unless a run passed its fingerprint
# before: then it names that run. Each world runs, and has its fingerprint
# taken, on a copy of its files made just before it; it is written down only
# when the fingerprint is the same after its check. Sets MODEL_FAILED to the
# worlds that failed and returns 1 when one did.
model_run_worlds() {
  local world
  # A model that checks its worlds apart runs them as jobs, one at a time:
  # INT and TERM stop the process of a world with all it started.
  if _model_apart; then
    MODEL_JOBS_NOW=1
    _model_run_jobs "$@"
    return
  fi
  MODEL_FAILED=()
  _model_clean_copies
  for world in "$@"; do
    MODEL_LOG_N=$((MODEL_LOG_N + 1))
    _model_world "${MODEL_BUILD}/copy.$$" "${world}" || MODEL_FAILED+=("${world}")
  done
  ((${#MODEL_FAILED[@]} == 0))
}

# Sets MODEL_JOBS_NOW, how many of `total` worlds go at once, and MODEL_HEAP,
# each one's Java heap: as many as the run's place has cores (MODEL_WORKERS,
# task 147; the machine's with no place; MODEL_JOBS, when it is given), but
# no more than shares of 1.5 GiB fit in the place's heap (MODEL_TLC_HEAP; a
# quarter of the machine's memory with no place, what Java gives one process
# by default), nor more than there are worlds. Together they take that heap.
# One at a time when the machine does not say its memory, or its cores and
# no MODEL_JOBS is given, or _JAVA_OPTIONS sets the heap or java.io.tmpdir.
_model_jobs() {
  local total="${1:-1}" cores memory pool share=$((3 * 1024 * 1024 * 1024 / 2))
  MODEL_JOBS_NOW=1
  # One at a time, a job has the place's heap, which Java took when the run
  # took its place (model_queue); with no place, Java's own.
  MODEL_HEAP="${MODEL_TLC_HEAP:-}"
  # _JAVA_OPTIONS outranks the command line: a heap it sets keeps no share,
  # and a java.io.tmpdir it names is one for all, where TLCs at once tear
  # each other's standard modules apart. Then the worlds go one at a time,
  # as before task 142, with what it says.
  if [[ "${_JAVA_OPTIONS:-}" =~ -Xm[sx]|MaxHeapSize|InitialHeapSize|MaxRAM|java\.io\.tmpdir ]]; then
    echo "_JAVA_OPTIONS sets the heap or java.io.tmpdir: the worlds go one at a time" >&2
    return 0
  fi
  # JAVA_TOOL_OPTIONS and JDK_JAVA_OPTIONS give way to the command line, but
  # a first heap they set above a share stops the JVM before TLC starts.
  if [[ "${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}" =~ -Xms|InitialHeapSize ]]; then
    echo "JAVA_TOOL_OPTIONS or JDK_JAVA_OPTIONS sets the first heap: the worlds go one at a time" >&2
    return 0
  fi
  if _model_java_reads_files; then
    echo "Java's options read a file: the worlds go one at a time, no pass taken or written" >&2
    return 0
  fi
  _model_machine
  cores="${MACHINE_CORES}"
  memory="${MACHINE_MEMORY}"
  [[ "${MODEL_WORKERS:-}" =~ ^[1-9][0-9]*$ ]] && cores="${MODEL_WORKERS}"
  # Without the memory no share can be kept to: one at a time.
  if [[ -n "${memory}" ]]; then
    pool=$((memory / 4))
    [[ "${MODEL_TLC_HEAP:-}" =~ ^([1-9][0-9]*)m$ ]] && pool=$((BASH_REMATCH[1] * 1048576))
    [[ "${MODEL_JOBS:-}" =~ ^[1-9][0-9]*$ ]] && cores="${MODEL_JOBS}"
    if [[ "${cores}" =~ ^[1-9][0-9]*$ ]]; then
      MODEL_JOBS_NOW="${cores}"
      ((MODEL_JOBS_NOW > pool / share)) && MODEL_JOBS_NOW=$((pool / share))
    fi
  fi
  ((MODEL_JOBS_NOW > total)) && MODEL_JOBS_NOW="${total}"
  ((MODEL_JOBS_NOW < 1)) && MODEL_JOBS_NOW=1
  # Read by the model's script, which gives it to TLC as -Xmx.
  # shellcheck disable=SC2034
  [[ -n "${memory}" ]] && MODEL_HEAP="$((pool / MODEL_JOBS_NOW / 1048576))m"
  # Java's option variables may hold a heap setting no list here knows,
  # which a share does not satisfy: Java is asked. It refuses, and the
  # worlds go one at a time in the place's heap, which Java took; it keeps
  # a heap of its options, and they go one at a time in that.
  if [[ -n "${MODEL_HEAP}" ]]; then
    local status=0
    _model_java_heap "${MODEL_HEAP}" || status=$?
    case "${status}" in
      1)
        echo "Java refuses a heap of ${MODEL_HEAP}: the worlds go one at a time" >&2
        MODEL_JOBS_NOW=1
        MODEL_HEAP="${MODEL_TLC_HEAP:-}"
        ;;
      2)
        echo "Java keeps a heap of ${MODEL_JAVA_HEAP} of its options: the worlds go one at a time" >&2
        MODEL_JOBS_NOW=1
        MODEL_HEAP=""
        ;;
    esac
  fi
  return 0
}

# Ends the process groups named, each led by a job of this run: whatever a
# job started stays in its group after the job's own shell is gone. TERM,
# then ten seconds for the groups to empty, then KILL: the run goes on, or
# ends, after them, not before. A group found empty leaves MODEL_GROUPS,
# where the run keeps each group it started until then: bash reaps a dead
# job on its own, and its pid alone says nothing of whom it belongs to.
_model_end_groups() {
  local group i
  _model_live_groups "$@"
  set -- ${MODEL_LIVE[@]+"${MODEL_LIVE[@]}"}
  for group in "$@"; do kill -TERM -- "-${group}" 2>/dev/null; done
  for group in "$@"; do kill -CONT -- "-${group}" 2>/dev/null; done
  for ((i = 0; i < 100 && ${#MODEL_LIVE[@]}; i++)); do
    sleep 0.1
    _model_live_groups ${MODEL_LIVE[@]+"${MODEL_LIVE[@]}"}
  done
  for group in ${MODEL_LIVE[@]+"${MODEL_LIVE[@]}"}; do kill -KILL -- "-${group}" 2>/dev/null; done
  for ((i = 0; i < 10 && ${#MODEL_LIVE[@]}; i++)); do
    sleep 0.1
    _model_live_groups ${MODEL_LIVE[@]+"${MODEL_LIVE[@]}"}
  done
  return 0
}

# Sets MODEL_LIVE to the groups named with someone in them; a group found
# empty leaves MODEL_GROUPS and is never signalled again: its number may be
# another group's by the next look.
_model_live_groups() {
  local group
  MODEL_LIVE=()
  for group in "$@"; do
    # Struck off before: not the run's to signal, whoever leads it now.
    [[ "${MODEL_GROUPS}" == *" ${group} "* ]] || continue
    if kill -0 -- "-${group}" 2>/dev/null; then
      MODEL_LIVE+=("${group}")
    else
      MODEL_GROUPS="${MODEL_GROUPS/ ${group} / }"
    fi
  done
  return 0
}

# Stops the worlds still going, with whatever they run, and takes away the
# copies of this run. Each job is a process group of its own: what it
# started stays in it after the job's shell is killed, and a group stopped
# whole can fork no process the signal misses.
_model_stop_jobs() {
  local groups=() group last="" nounset=0
  # A second INT or TERM would start this again over groups half stopped,
  # and its exit would leave TLC frozen: none comes in until it is done.
  trap '' INT TERM
  # $! is unset before the first job, and ${!:-} is an indirection to bash:
  # read under set +u.
  [[ $- == *u* ]] && nounset=1
  set +u
  last="$!"
  ((nounset)) && set -u
  # The groups of the run, and of a job forked just before the signal, its
  # pid not yet written down: the last child, while it is still this run's.
  for group in ${MODEL_GROUPS}; do groups+=("${group}"); done
  if [[ -n "${last}" && "${MODEL_GROUPS}" != *" ${last} "* &&
    "$(ps -o ppid= -p "${last}" 2>/dev/null | tr -d ' ')" == "$$" ]]; then
    groups+=("${last}")
    MODEL_GROUPS+="${last} "
  fi
  _model_live_groups ${groups[@]+"${groups[@]}"}
  groups=(${MODEL_LIVE[@]+"${MODEL_LIVE[@]}"})
  for group in ${groups[@]+"${groups[@]}"}; do kill -STOP -- "-${group}" 2>/dev/null; done
  _model_end_groups ${groups[@]+"${groups[@]}"}
  # The leaders are gone by now: reaped without a wait that could hang.
  for group in ${groups[@]+"${groups[@]}"}; do wait "${group}" 2>/dev/null; done
  rm -rf "${BUILD}/copy.$$".*
  return 0
}

# The result line of job `base` of `world` ended with `code`: the job's own
# line, the property its print says first, died when the job died, failed
# when it said nothing.
_model_job_result() {
  local world="$1" code="$2" base="$3" line="" name status out property said
  if [[ "${code}" == died ]]; then
    printf '%s\tdied\t-\t-\n' "${world}"
    return 0
  fi
  [[ -s "${base}.result" ]] && line="$(head -1 "${base}.result")"
  IFS=$'\t' read -r name status out property <<<"${line}"
  if [[ "${name}" != "${world}" || -z "${status}" ]]; then
    # No line of its own: what it printed says whether TLC gave a verdict.
    status=died
    ((code == 0)) && status=ran
    [[ "${code}" != 0 ]] && _model_verdict "${base}.log" && status=failed
    out=-
    property=-
  fi
  if [[ "${status}" == failed ]]; then
    said="$(_model_property "${base}.log")"
    [[ "${said}" != - ]] && property="${said}"
  fi
  printf '%s\t%s\t%s\t%s\n' "${world}" "${status}" "${out:--}" "${property:--}"
}

# Called by a job once the code of its world ($1) is written; nothing here.
# The cases hold a job there to kill it after its code.
_model_job_done() { return 0; }

# model_run_worlds with several worlds at once (_model_jobs says how many),
# each a job of its own on its own copy, for worlds TLC walks with one
# worker. What each world prints comes out whole, in the order of the
# worlds, once the ones before it are done. INT or TERM stops every job
# and its TLC, takes the copies away and exits 130.
model_run_worlds_jobs() {
  _model_jobs "$#"
  _model_run_jobs "$@"
}

# The worlds as jobs, MODEL_JOBS_NOW at once: model_run_worlds_jobs.
_model_run_jobs() {
  local worlds=("$@") total=$# started=0 printed=0 running i run base code
  MODEL_FAILED=()
  MODEL_PIDS=()
  MODEL_STATUS=()
  MODEL_CODES=()
  MODEL_GROUPS=" "
  # One job at a time too goes this way: INT and TERM stop it and its TLC.
  trap '_model_stop_jobs; exit 130' INT TERM
  _model_clean_copies
  # Anything under this pid is a dead run's that had it before.
  rm -rf "${BUILD}/copy.$$".*
  # A folder of this run's own: a file a run that died left under the same
  # pid, reused since, is never taken for one of this run's. Without it no
  # world runs: a run that cannot stop its TLC starts none.
  if ! mkdir -p "${BUILD}" || ! run="$(mktemp -d "${BUILD}/copy.$$.XXXXXX" 2>/dev/null)"; then
    # The trap stays: a TERM that cut mktemp short is still to come in, and
    # it, not this, says how the run ended.
    echo "cannot make a folder for the run in ${BUILD}" >&2
    MODEL_FAILED=("$@")
    if [[ -n "${MODEL_RESULTS:-}" ]]; then
      for i in "$@"; do _model_results_line "$(printf '%s\trefused\t-\t-' "${i}")"; done
    fi
    return 1
  fi
  base="${run}/world"
  while ((printed < total)); do
    running=0
    for ((i = printed; i < started; i++)); do
      [[ -n "${MODEL_PIDS[i]}" ]] || continue
      if [[ -s "${base}.${i}.code" ]]; then
        # Done: reaped now, and its pid off the list, not when it is printed;
        # its code kept, whatever becomes of the file.
        MODEL_CODES[i]="$(cat "${base}.${i}.code" 2>/dev/null)"
        wait "${MODEL_PIDS[i]}" 2>/dev/null
        MODEL_STATUS[i]=$?
        # Whatever it left running goes with it.
        _model_end_groups "${MODEL_PIDS[i]}"
        MODEL_PIDS[i]=""
      else
        # A job dead without its code holds a place until its print, but
        # its group, once empty, is not the run's to signal any longer.
        kill -0 "${MODEL_PIDS[i]}" 2>/dev/null || _model_live_groups "${MODEL_PIDS[i]}"
        running=$((running + 1))
      fi
    done
    if ((started < total && running < MODEL_JOBS_NOW)); then
      # Job control for the fork alone: the job leads a process group of its
      # own, which _model_stop_jobs signals whole.
      MODEL_LOG_N=$((MODEL_LOG_N + 1))
      set -m
      (
        # A job's own: what INT or TERM does is the run's, not the job's.
        trap - INT TERM
        # The job leads its group; what it starts stays in it. Job control
        # left on here would have bash move each child about, and say so
        # when the system refuses (seen once under load: "child setpgid …
        # Operation not permitted").
        set +m
        MODEL_PASS_TO="${base}.${started}.pass"
        [[ -n "${MODEL_RESULTS:-}" ]] && MODEL_RESULT_TO="${base}.${started}.result"
        _model_world "${base}.${started}" "${worlds[started]}" \
          >"${base}.${started}.log" 2>"${base}.${started}.err"
        echo $? >"${base}.${started}.code"
        _model_job_done "${worlds[started]}"
      ) &
      MODEL_PIDS[started]=$!
      MODEL_GROUPS+="$! "
      set +m
      started=$((started + 1))
      continue
    fi
    code="${MODEL_CODES[printed]:-}"
    [[ -n "${code}" ]] || code="$(cat "${base}.${printed}.code" 2>/dev/null)"
    # Reaped, and no code: its files are gone from under the run.
    [[ -z "${code}" && -z "${MODEL_PIDS[printed]}" ]] && code=died
    if [[ -z "${code}" && -n "${MODEL_PIDS[printed]}" ]] && ! kill -0 "${MODEL_PIDS[printed]}" 2>/dev/null; then
      wait "${MODEL_PIDS[printed]}" 2>/dev/null
      # Gone without saying how: killed from outside, or its files could
      # not be written whole.
      code="$(cat "${base}.${printed}.code" 2>/dev/null)"
      [[ -n "${code}" ]] || code=died
    fi
    if [[ -n "${code}" ]]; then
      if [[ -n "${MODEL_PIDS[printed]}" ]]; then
        wait "${MODEL_PIDS[printed]}" 2>/dev/null
        MODEL_STATUS[printed]=$?
        # A job killed from outside leaves its TLC behind: it goes too, and
        # the run waits for it.
        _model_end_groups "${MODEL_PIDS[printed]}"
      fi
      # A job ends with its code written: killed after it, it said nothing
      # it can be held to.
      [[ "${MODEL_STATUS[printed]:-0}" == 0 ]] || code=died
      cat "${base}.${printed}.log" 2>/dev/null
      cat "${base}.${printed}.err" >&2 2>/dev/null
      [[ "${code}" == died ]] && echo "${worlds[printed]}: its run died"
      [[ -n "${MODEL_RESULTS:-}" ]] &&
        _model_results_line "$(_model_job_result "${worlds[printed]}" "${code}" "${base}.${printed}")"
      if [[ "${code}" == 0 ]]; then
        [[ -s "${base}.${printed}.pass" ]] &&
          _model_record "${worlds[printed]}" "$(cat "${base}.${printed}.pass")"
      else
        MODEL_FAILED+=("${worlds[printed]}")
      fi
      rm -rf "${base}.${printed}" "${base}.${printed}".*
      MODEL_PIDS[printed]=""
      printed=$((printed + 1))
      continue
    fi
    sleep 0.2
  done
  rm -rf "${run}"
  trap - INT TERM
  ((${#MODEL_FAILED[@]} == 0))
}
