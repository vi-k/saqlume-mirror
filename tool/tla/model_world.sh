# shellcheck shell=bash
# What checks a world of the TLA+ models (tool/<name>_model) and says whether
# it passed before: TLC's start, the copy of the world's files, its
# fingerprint, the check and the pass (task 578). tool/tla/model_check.sh,
# which orders a run (its queue, tiers, jobs, results and words), loads it.
#
# The bytes of this file go in every world's fingerprint: an edit here, a
# comment too, runs all the worlds of all the models again, hours of TLC. An
# edit of model_check.sh runs none, and before task 578, when the two were
# one file, four lines of its queue cost a night. So the line between them:
#
# - here stands what can make a world pass, or take it for one that passed;
#   what is in doubt stands here too, for a world run in vain costs time and
#   a false green hides an error;
# - nothing here calls model_check.sh or prints the words of a run:
#   model_world_check says in MODEL_END and MODEL_WHY how a world ended, and
#   model_check.sh says it to the reader;
# - what model_check.sh hands over that shapes a check goes in the
#   fingerprint by value (_model_settings).
#
# test/scripts/model_check_border_test.dart holds the line.
#
# A world is one run of TLC on a model: a .cfg, a root module, and for some
# a recorded counterexample or a mutant. What TLC answers depends on nothing
# but the files of the model it reads, TLC and Java, so a world whose files
# have not changed since a run passed it passes again, and walking it costs
# hours for nothing: the tracker's stages world took 2 h 47 min, and a
# session walked it again after a review that changed only Swift (task 141).
#
# So each world runs on a copy of the model folder (but build/) and of TLC's
# jar, taken just before it, and has a fingerprint of that copy: the model's
# name and the world's, the jar, all `java -version` says, this file and the
# model's script as this run loaded them (not model_check.sh, task 578),
# every file of the folder, ignored by git or not, but its documents (*.md),
# Python's cache and the files that belong to one world only, plus the
# world's own: its root module, every
# module of the folder its modules name in any case (EXTENDS, INSTANCE, or a
# word in a comment, which only adds a run) or that stands in for one of
# TLC's standard modules, its .cfg, what else its script names for it, and
# what its script's world_tools says of other tools it runs, and the share
# of the machine its TLC gets (its workers shape TLC's coverage, task 244),
# and, for a world checked in the run's own shell, how that shell is set.
# A world whose fingerprint passed before is not run, and the run names the
# one that passed it; the passes are written in model-passed under the
# repository's common git folder, which every worktree shares. A world with a planted bug
# passes when TLC finds the violation the script expects. A world is written
# down only when its fingerprint is the same after its check. The scripts
# count as loaded, not as they are on disk: bash runs the functions it read,
# whatever the file says now, so what one run proved no run of other bytes
# takes. --fresh, WRITE_TRACES=1 or WRITE_COUNTEREXAMPLES=1 run every world
# named; a write runs in the model folder itself and does not record.
#
# The fingerprint reads the bytes on disk, committed or not. When it cannot be
# had (no git, no Java, a file missing, a jar not TLC's), the world runs.
#
# A model may check its worlds apart (task 244): check_world.sh in its
# folder checks a world, check_mutant.sh a mutant (mutants/<name>), each with
# its check_world, world_inputs and world_tools. Then each world goes in a
# process of its own, started in the copy of its files with none of the
# run's environment but PATH, HOME, USER, LANG, LC_*, TZ, TMPDIR and Java's
# variables, and the share of the machine. It loads the copy of this file
# the run loaded (the model's script copies it to build/run.<pid> with
# model_check.sh and loads the copies) and the file of the check from the
# copy of the world, and in its fingerprint go their bytes and that
# environment instead of the model's script, which only orders the run: an
# edit of the script runs no world again, an edit of a file of the check
# every world it checks. The run writes the pass down once the process ended
# whole.

MODEL_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
# Where this file lives in the repository, for what is found by it: TLC's
# jar and the check queue. A model's script that loads a copy of it names
# the folder (task 244).
MODEL_LIB_HOME="$(cd "${MODEL_LIB_HOME:-$(dirname "${MODEL_LIB}")}" && pwd)"
TLC_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
# The standard modules TLC 1.7.4 carries (tla2sany/StandardModules in the
# jar above): a module of the folder with one of these names stands in for
# it, and any module may reach it through another standard one.
TLC_STANDARD_MODULES="Bags FiniteSets Integers Naturals Randomization RealTime Reals Sequences TLC Toolbox"

# Takes up the model in folder $1 for the checks of its worlds: its names
# and folders, the bytes of this file and of the model's script ($0) as
# loaded, where passes are written, and whether this run writes any.
_model_world_begin() {
  MODEL_HERE="$1"
  MODEL_NAME="$(basename "${MODEL_HERE}")"
  MODEL_BUILD="${MODEL_HERE}/build"
  BUILD="${MODEL_BUILD}"
  JAR="$(dirname "${MODEL_LIB_HOME}")/lease_model/build/tla2tools.jar"
  MODEL_LOG_N=0
  MODEL_FRESH=0
  MODEL_RECORD=1
  MODEL_HEAP=""
  MODEL_SCRATCH=""
  # Until model_queue sets the share: every core, Java's own heap.
  MODEL_WORKERS=auto
  MODEL_TLC_HEAP=""
  if [[ "${WRITE_TRACES:-}" == 1 || "${WRITE_COUNTEREXAMPLES:-}" == 1 ]]; then
    MODEL_FRESH=1
    MODEL_RECORD=0
  fi
  # $0 as the caller wrote it may be relative to a folder the script has
  # left: the script is the model's own, in its folder.
  MODEL_SCRIPT="${MODEL_HERE}/$(basename "$0")"
  MODEL_LOADED="$(_model_scripts)" || MODEL_LOADED=""
  _model_place
  return 0
}

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# The bytes of this file and of the model's script, as hashes; fails when
# one cannot be read.
_model_scripts() {
  git hash-object --no-filters "${MODEL_LIB}" "${MODEL_SCRIPT}" 2>/dev/null
}

# Whether `path`, relative to the model folder, belongs to one world only:
# a module, a .cfg, a recorded counterexample or a mutant.
_model_is_own() {
  case "$1" in
    */*.tla | */*.cfg | */*.counterexample) return 1 ;;
    *.tla | *.cfg | *.counterexample | mutants/*.mutant) return 0 ;;
  esac
  return 1
}

# The paths on stdin every world reads: not a document, not one world's own,
# not Python's cache of a module beside its source, which Python checks
# against the source before it trusts it. A world checked by a file of its
# own (MODEL_CHECK_FILE, task 244) reads neither the model's script nor its
# files of the check: what it runs is in MODEL_LOADED. A function of its
# own: bash 3.2 cannot parse a case inside $().
_model_common() {
  local path apart=0
  [[ -n "${MODEL_CHECK_FILE:-}" ]] && apart=1
  while IFS= read -r path; do
    path="${path#./}"
    if ((apart)); then
      case "${path}" in
        check.sh | check_world.sh | check_mutant.sh) continue ;;
      esac
    fi
    case "${path}" in
      *.md | __pycache__/* | */__pycache__/*) ;;
      *) _model_is_own "${path}" || printf '%s\n' "${path}" ;;
    esac
  done
}

# "<hash> <path>" for each path on stdin, relative to MODEL_DIR, of the
# bytes on disk; fails when one cannot be read.
_model_hash() {
  local paths=() path hashes hash i=0
  while IFS= read -r path; do
    [[ -n "${path}" ]] && paths+=("${path}")
  done
  ((${#paths[@]})) || return 0
  # --stdin-paths reads a relative path from the top of the working tree, not
  # from the current folder: the paths go whole. --no-filters: the owner's
  # core.autocrlf or a .gitattributes would give two texts TLC reads apart,
  # LF and CRLF, one hash.
  hashes="$(printf "${MODEL_DIR//%/%%}/%s\n" "${paths[@]}" |
    git -C "${MODEL_HERE}" hash-object --no-filters --stdin-paths 2>/dev/null)" || return 1
  while IFS= read -r hash; do
    printf '%s %s\n' "${hash}" "${paths[i]}"
    i=$((i + 1))
  done <<<"${hashes}"
  ((i == ${#paths[@]}))
}

# Sets MODEL_PASSED_FILE and MODEL_WHERE, the working tree's top; leaves them
# empty, and so every fingerprint, when git cannot say.
_model_place() {
  local root
  MODEL_PASSED_FILE=""
  MODEL_WHERE=""
  root="$(git -C "${MODEL_HERE}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ||
    return 0
  MODEL_PASSED_FILE="${root}/model-passed"
  MODEL_WHERE="$(git -C "${MODEL_HERE}" rev-parse --show-toplevel 2>/dev/null)"
  [[ -n "${HOME:-}" && "${MODEL_WHERE}" == "${HOME}"/* ]] && MODEL_WHERE="~${MODEL_WHERE#"${HOME}"}"
  return 0
}

# What every world of the model reads, as it is now in MODEL_DIR: TLC, Java
# as `java -version` says, whole (its first line may be a "Picked up
# JAVA_TOOL_OPTIONS" alike on any version, and the options it picked up
# shape the run too), this file and the model's script as this run loaded
# them, and every file of the folder but build/, documents and one world's
# own, whatever git ignores. Fails when it cannot be had.
_model_shared() {
  local files java
  [[ -n "${MODEL_LOADED}" ]] || return 1
  [[ -f "${MODEL_JAR}" && "$(sha256 "${MODEL_JAR}")" == "${TLC_SHA256}" ]] || return 1
  _model_java_reads_files && return 1
  java="$(java -version 2>&1)" || return 1
  files="$(cd "${MODEL_DIR}" && find . -path ./build -prune -o \( -type f -o -type l \) -print)" ||
    return 1
  files="$(_model_common <<<"${files}" | LC_ALL=C sort)"
  files="$(_model_hash <<<"${files}")" || return 1
  printf 'tlc %s\njava %s\nscripts %s\n%s' "${TLC_SHA256}" "${java}" "${MODEL_LOADED}" "${files}"
}

# Whether Java's option variables send it to a file for more options: an
# @file in JDK_JAVA_OPTIONS, -XX:VMOptionsFile or -XX:Flags in any of them.
# What such a file says `java -version` does not show, and where it is read
# from (quoted, relative to the directory TLC runs in) a script cannot tell
# for sure: then no pass is taken or written, and the worlds go one at a
# time with the heap it may set.
_model_java_reads_files() {
  local options="${_JAVA_OPTIONS:-} ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}"
  # Java joins the pieces of a quoted word: -XX:VMOpt"ions"File is the
  # option, so quotes and backslashes go before the look.
  options="${options//[\"\'\\]/}"
  [[ "${JDK_JAVA_OPTIONS:-}" == *@* || "${options}" =~ VMOptionsFile|Flags= ]]
}

# The modules of MODEL_DIR `root` reads, one a line: the root, a module of
# the folder that stands in for a standard one, and a module a module already
# counted names as a whole word, in any case, as a file system that ignores
# case finds it.
_model_modules() {
  local all=() file queue=("$1") seen=" " name
  [[ -f "${MODEL_DIR}/$1" ]] || return 1
  for file in "${MODEL_DIR}"/*.tla; do
    [[ -f "${file}" ]] || continue
    name="$(basename "${file}")"
    all+=("${name}")
    grep -q -i -x -F -e "${name%.tla}" <<<"${TLC_STANDARD_MODULES// /$'\n'}" && queue+=("${name}")
  done
  while ((${#queue[@]})); do
    file="${queue[0]}"
    queue=("${queue[@]:1}")
    [[ "${seen}" == *" ${file} "* ]] && continue
    seen+="${file} "
    printf '%s\n' "${file}"
    for name in ${all[@]+"${all[@]}"}; do
      [[ "${seen}" == *" ${name} "* ]] && continue
      grep -q -i -w -F -e "${name%.tla}" "${MODEL_DIR}/${file}" && queue+=("${name}")
    done
  done
  return 0
}

# Prints the fingerprint of `world` in MODEL_DIR, whose root module and own
# files follow, or nothing when it cannot be had.
model_fingerprint() {
  local world="$1" root="${2:-}" shared modules own tools=""
  shift
  shift
  [[ -n "${MODEL_PASSED_FILE}" ]] || return 0
  shared="$(_model_shared)" || return 0
  modules="$(_model_modules "${root}")" || return 0
  own="$(printf '%s\n' "${modules}" "$@" | _model_hash)" || return 0
  if declare -F world_tools >/dev/null; then
    tools="$(world_tools "${world}" 2>&1)" || return 0
  fi
  printf 'model %s\nworld %s\n%s\n%s\ntools %s\nsettings\n%s\n' "${MODEL_NAME}" "${world}" "${shared}" \
    "${own}" "${tools}" "$(_model_settings)" | shasum -a 256 | cut -c1-40
  return 0
}

# The variables of the environment a world checked apart gets of the run's
# (task 244): what Java, the tools and the locale read. LC_* as the run has
# them.
_model_env_names() {
  printf '%s\n' PATH HOME USER LANG TZ TMPDIR JAVA_HOME _JAVA_OPTIONS JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS
  env | sed -n 's/^\(LC_[A-Za-z_]*\)=.*/\1/p'
}

# What else shapes a world's check, as "name=value" lines: the share of the
# machine its TLC gets (task 244), as TLC's coverage, which the tracker
# reads, depends on its workers; for a world checked apart, the whole
# environment it gets; for one checked in the shell of the run, how that
# shell is set (task 578): model_check.sh, whose bytes are not in the
# fingerprint, may set it. The names go one by one, whatever IFS says.
_model_settings() {
  local name names=(MODEL_WORKERS MODEL_TLC_HEAP)
  if [[ -n "${MODEL_CHECK_FILE:-}" ]]; then
    names+=(MODEL_HEAP WRITE_TRACES WRITE_COUNTEREXAMPLES)
    while IFS= read -r name; do names+=("${name}"); done < <(_model_env_names)
  fi
  {
    for name in "${names[@]}"; do
      if [[ -n "${!name+x}" ]]; then printf '%s=%s\n' "${name}" "${!name}"; fi
    done
    if [[ -z "${MODEL_CHECK_FILE:-}" ]]; then
      set +o
      shopt
      printf 'IFS=%q\n' "${IFS-unset}"
    fi
  } | LC_ALL=C sort -u
}

# When and where `world` passed with `fingerprint`, or nothing.
_model_passed() {
  local line
  [[ -n "${MODEL_PASSED_FILE}" && -f "${MODEL_PASSED_FILE}" ]] || return 0
  line="$(grep -F -e "${MODEL_NAME} $1 $2 " "${MODEL_PASSED_FILE}" | tail -1)"
  [[ -n "${line}" ]] && printf '%s\n' "${line#*" $2 "}"
  return 0
}

# Writes down that `world` passed with `fingerprint`.
_model_record() {
  local kept mode
  [[ -n "${MODEL_PASSED_FILE}" ]] || return 0
  printf '%s %s %s %s %s\n' "${MODEL_NAME}" "$1" "$2" "$(date '+%Y-%m-%dT%H:%M')" "${MODEL_WHERE}" \
    >>"${MODEL_PASSED_FILE}" 2>/dev/null
  # Only recent models come back: keep the last thousand passes. A line
  # another run appends meanwhile may be lost, which costs a run, not a skip.
  if (($(wc -l <"${MODEL_PASSED_FILE}") > 2000)); then
    # Its own file: the jobs of one run share $$.
    kept="$(mktemp "${MODEL_PASSED_FILE}.XXXXXXXX" 2>/dev/null)" || return 0
    # mktemp makes it 0600: the file keeps the mode it had, which its owner
    # may have given it for a shared repository.
    # Each try on its own: GNU stat -f prints the file system's status before
    # it fails, and its text would stick to the mode.
    mode="$(stat -c %a "${MODEL_PASSED_FILE}" 2>/dev/null)" ||
      mode="$(stat -f %Lp "${MODEL_PASSED_FILE}" 2>/dev/null)"
    if [[ "${mode}" =~ ^[0-7]+$ ]] && tail -1000 "${MODEL_PASSED_FILE}" >"${kept}" 2>/dev/null &&
      chmod "${mode}" "${kept}" 2>/dev/null; then
      mv "${kept}" "${MODEL_PASSED_FILE}" 2>/dev/null || rm -f "${kept}"
    else
      rm -f "${kept}"
    fi
  fi
  return 0
}

# Java for TLC: `java` with the arguments given and a temporary folder of
# its own, -Djava.io.tmpdir, made for this one start and gone when it ends
# (task 183). TLC unpacks its standard modules (Naturals.tla, TLC.tla) into
# Java's temporary folder under their own names and deletes them as it
# exits: two TLCs in one folder at once tore each other's files, and a world
# failed, "TLC exited", for nothing of its model (task 142, the mutants).
# The folder is in the world's own room, MODEL_SCRATCH (BUILD when there is
# none), which goes with the world's copy, and that of a run that died with
# the next run's clean-up (_model_clean_copies). No trap of its own: bash
# runs a trap only once the TLC it waits for is done. Returns Java's code,
# or 1, Java not started, when the folder cannot be made.
model_java() {
  local room="${MODEL_SCRATCH:-${BUILD}}" tmp code=0
  if ! mkdir -p "${room}" || ! tmp="$(mktemp -d "${room}/java-tmp.XXXXXX")"; then
    echo "cannot make a temporary folder for TLC in ${room}"
    return 1
  fi
  java "-Djava.io.tmpdir=${tmp}" "$@" || code=$?
  rm -rf "${tmp}"
  return "${code}"
}

# Sets MODEL_LOG to a new folder of `world`'s check, its own BUILD: no other
# check, of this run or another, writes or reads it (task 244). Two runs of
# one world read each other's output in build/ before.
_model_log() {
  MODEL_LOG="${MODEL_BUILD}/logs/${1//\//-}.$(date +%Y%m%d-%H%M%S).$$.${MODEL_LOG_N}"
  rm -rf "${MODEL_LOG}"
  mkdir -p "${MODEL_LOG}"
}

# The file that checks `world` apart (task 244) in model folder `dir`:
# check_mutant.sh for a mutant (mutants/<name>), check_world.sh for the
# others; fails when the model has none.
_model_check_file() {
  local file=check_world.sh
  [[ "$2" == mutants/* ]] && file=check_mutant.sh
  [[ -f "$1/${file}" ]] || return 1
  printf '%s\n' "${file}"
}

# Copies the model folder but build/ to `copy`, and TLC's jar beside it as
# `copy`.jar; fails, leaving nothing, when it cannot.
_model_copy() {
  local copy="$1" entry
  rm -rf "${copy}" "${copy}.jar"
  mkdir -p "${copy}" || return 1
  for entry in "${MODEL_HERE}"/* "${MODEL_HERE}"/.[!.]* "${MODEL_HERE}"/..?*; do
    [[ -e "${entry}" || -L "${entry}" ]] || continue
    [[ "${entry}" == "${BUILD}" ]] && continue
    # -L: a link becomes what it points at, which a link relative to the
    # folder would miss one level deeper, and a world reads it as it was.
    cp -pRL "${entry}" "${copy}/" 2>/dev/null || {
      rm -rf "${copy}"
      return 1
    }
  done
  # A clone where the file system has them, a copy elsewhere.
  if [[ -f "${JAR}" ]]; then
    cp -c "${JAR}" "${copy}.jar" 2>/dev/null || cp "${JAR}" "${copy}.jar" 2>/dev/null || {
      rm -rf "${copy}" "${copy}.jar"
      return 1
    }
  fi
  return 0
}

# One world, whole: a copy of its files at `copy`, its fingerprint, the run
# that passed it or its check, and the pass written down. MODEL_SCRATCH,
# `copy`.scratch, is the world's own room for what it makes besides build/,
# gone with the copy. Returns 1 when the world failed, and says nothing to
# the reader but sets, for _model_world of model_check.sh to say:
#   MODEL_END  cached, passed or failed
#   MODEL_WHY  cached: when and where it passed before; passed: changed, when
#              the pass is not written down, for the files changed as it ran;
#              failed: no-file or no-load, when the file of its check is not
#              there or does not load; empty otherwise
#   MODEL_LOG  the folder of its output, empty when it did not run
# shellcheck disable=SC2034 # read by _model_world of model_check.sh
model_world_check() {
  local copy="$1" world="$2" fingerprint inputs=() line jar="${JAR}" passed=0 file
  MODEL_END=failed
  MODEL_WHY=""
  MODEL_LOG=""
  if file="$(_model_check_file "${MODEL_HERE}" "${world}")"; then
    _model_world_apart "${copy}" "${world}" "${file}"
    return
  fi
  while IFS= read -r line; do
    inputs+=("${line}")
  done < <(world_inputs "${world}")
  MODEL_DIR="${MODEL_HERE}"
  MODEL_JAR="${jar}"
  MODEL_SCRATCH="${copy}.scratch"
  if ((MODEL_RECORD)) && [[ -n "${MODEL_PASSED_FILE}" ]] && _model_copy "${copy}"; then
    MODEL_DIR="${copy}"
    MODEL_JAR="${copy}.jar"
  fi
  fingerprint=""
  [[ "${MODEL_DIR}" == "${copy}" ]] &&
    fingerprint="$(model_fingerprint "${world}" ${inputs[@]+"${inputs[@]}"})"
  if ((!MODEL_FRESH)) && [[ -n "${fingerprint}" ]]; then
    MODEL_WHY="$(_model_passed "${world}" "${fingerprint}")"
    if [[ -n "${MODEL_WHY}" ]]; then
      MODEL_END=cached
      rm -rf "${copy}" "${copy}.jar" "${MODEL_SCRATCH}"
      return 0
    fi
  fi
  _model_log "${world}"
  if cd "${MODEL_DIR}"; then
    JAR="${MODEL_JAR}"
    BUILD="${MODEL_LOG}"
    check_world "${world}" && passed=1
    BUILD="${MODEL_BUILD}"
    JAR="${jar}"
    cd "${MODEL_HERE}" || passed=0
  fi
  if ((passed)); then
    MODEL_END=passed
    if [[ -n "${fingerprint}" ]]; then
      if [[ "$(model_fingerprint "${world}" ${inputs[@]+"${inputs[@]}"})" == "${fingerprint}" ]]; then
        # A job of model_run_worlds_jobs hands it to the run, which writes it
        # down only once it knows the job ended whole.
        if [[ -n "${MODEL_PASS_TO:-}" ]]; then
          printf '%s\n' "${fingerprint}" >"${MODEL_PASS_TO}"
        else
          _model_record "${world}" "${fingerprint}"
        fi
      else
        MODEL_WHY=changed
      fi
    fi
  fi
  rm -rf "${copy}" "${copy}.jar" "${MODEL_SCRATCH}"
  ((passed))
}

# One world checked apart (task 244): a process of its own, started in a
# copy of its files with none of this run's environment but what
# _model_env_names lists and what it is told, loads this file as the run
# loaded it and then the world's file of the check from the copy. It takes
# the fingerprint, looks for a pass, checks, and hands the pass to the run,
# which writes it down once the process ended whole; what model_world_check
# sets besides comes back in a file, `copy`.end. So nothing of the model's
# script, which only orders the run, or of model_check.sh shapes the check:
# their functions, variables and traps stay in the run, and their bytes are
# in no fingerprint. Returns 1 when the world failed.
# shellcheck disable=SC2034 # as model_world_check
_model_world_apart() {
  local copy="$1" world="$2" file="$3" dir="${MODEL_HERE}" jar="${JAR}" passed="" code=0
  local pass_to="${MODEL_PASS_TO:-}" end_to="${copy}.end" settings=() name end=""
  _model_log "${world}"
  MODEL_SCRATCH="${copy}.scratch"
  if ((MODEL_RECORD)) && [[ -n "${MODEL_PASSED_FILE}" ]] && _model_copy "${copy}"; then
    dir="${copy}"
    jar="${copy}.jar"
    passed="${MODEL_PASSED_FILE}"
  fi
  # Not a job's: the pass comes here and is written down below.
  [[ -n "${pass_to}" ]] || pass_to="${copy}.pass"
  rm -f "${pass_to}" "${end_to}"
  while IFS= read -r name; do
    [[ -n "${!name+x}" ]] && settings+=("${name}=${!name}")
  done < <(_model_env_names; printf '%s\n' WRITE_TRACES WRITE_COUNTEREXAMPLES)
  # A mutant's TLC takes the heap the jobs give it; a world's, the share.
  if [[ "${world}" == mutants/* ]]; then
    settings+=("MODEL_HEAP=${MODEL_HEAP:-}")
  else
    settings+=("MODEL_WORKERS=${MODEL_WORKERS}" "MODEL_TLC_HEAP=${MODEL_TLC_HEAP:-}")
  fi
  _model_apart_process || code=$?
  [[ -s "${end_to}" ]] && IFS=' ' read -r end MODEL_WHY <"${end_to}"
  if ((code == 0)); then
    MODEL_END=passed
    [[ "${end}" == cached ]] && MODEL_END=cached
    if [[ -z "${MODEL_PASS_TO:-}" && -s "${pass_to}" ]]; then
      _model_record "${world}" "$(cat "${pass_to}")"
    fi
  fi
  [[ -n "${MODEL_PASS_TO:-}" ]] || rm -f "${pass_to}"
  rm -rf "${copy}" "${copy}.jar" "${end_to}" "${MODEL_SCRATCH}"
  return "${code}"
}

# The process of _model_world_apart, started with its locals: dir,
# settings, passed, pass_to, jar, world and end_to.
_model_apart_process() {
  (cd "${dir}" && exec env -i ${settings[@]+"${settings[@]}"} \
    MODEL_NAME="${MODEL_NAME}" MODEL_PASSED_FILE="${passed}" MODEL_WHERE="${MODEL_WHERE}" \
    MODEL_FRESH="${MODEL_FRESH}" MODEL_RECORD="${MODEL_RECORD}" MODEL_PASS_TO="${pass_to}" \
    MODEL_SCRATCH="${MODEL_SCRATCH}" JAR="${jar}" BUILD="${MODEL_LOG}" \
    MODEL_END_TO="${end_to}" \
    "${BASH}" "${MODEL_LIB}" --world "${world}")
}

# The fingerprint of `world` in the process of _model_world_apart, nothing
# when it cannot be had: its world_inputs fails, or world_tools does.
_model_world_print() {
  local text inputs=() line
  text="$(world_inputs "$1")" || return 0
  while IFS= read -r line; do
    [[ -n "${line}" ]] && inputs+=("${line}")
  done <<<"${text}"
  model_fingerprint "$1" ${inputs[@]+"${inputs[@]}"}
}

# Hands the run what the process of a world checked apart has to say of its
# end: MODEL_END and MODEL_WHY.
_model_world_end() {
  [[ -n "${MODEL_END_TO:-}" ]] && printf '%s %s\n' "$1" "$2" >"${MODEL_END_TO}"
  return 0
}

# The process of a world checked apart, in its folder: what
# _model_world_apart says. Returns 1 when the world failed.
_model_world_process() {
  local world="$1" file fingerprint="" earlier passed=0
  MODEL_HERE="${PWD}"
  MODEL_DIR="${PWD}"
  MODEL_JAR="${JAR}"
  file="$(_model_check_file "${MODEL_DIR}" "${world}")" || {
    _model_world_end failed no-file
    return 1
  }
  MODEL_CHECK_FILE="${file}"
  # This file as loaded, a copy no one edits, and the file of the check as
  # it is in the copy of the world, which is what is loaded next.
  MODEL_LOADED="$(git hash-object --no-filters "${MODEL_LIB}" "${MODEL_DIR}/${file}" 2>/dev/null)" ||
    MODEL_LOADED=""
  # shellcheck source=/dev/null
  source "./${file}" || {
    _model_world_end failed no-load
    return 1
  }
  [[ -n "${MODEL_PASSED_FILE}" ]] && fingerprint="$(_model_world_print "${world}")"
  if ((!MODEL_FRESH)) && [[ -n "${fingerprint}" ]]; then
    earlier="$(_model_passed "${world}" "${fingerprint}")"
    if [[ -n "${earlier}" ]]; then
      _model_world_end cached "${earlier}"
      return 0
    fi
  fi
  check_world "${world}" && passed=1
  if ((passed)) && [[ -n "${fingerprint}" ]]; then
    if [[ "$(_model_world_print "${world}")" == "${fingerprint}" ]]; then
      printf '%s\n' "${fingerprint}" >"${MODEL_PASS_TO}"
    else
      _model_world_end passed changed
    fi
  fi
  ((passed))
}

# Run, not loaded: the process of one world checked apart (task 244).
if [[ "${BASH_SOURCE[0]}" == "$0" && "${1:-}" == --world ]]; then
  _model_world_process "$2"
  exit $?
fi
