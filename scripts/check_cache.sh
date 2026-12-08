#!/bin/bash
# What `scripts/check.sh` has already proved, so a run of the same code does not
# prove it again. Sourced by scripts/check.sh; on its own it does nothing.
#
# A session checks before every show and merge, and between the two `main`
# moves: a rebase that brought only documents ran the whole check again on code
# that had passed an hour before (2026-12-04, twice in one task), and a change
# to the Dart side ran the Swift suite it cannot touch. Several sessions doing
# that at once is what kept the machine at full load.
#
# So the code is split into three parts, and each has a fingerprint: every
# file of the part as it lies in the working tree, committed or not (a
# temporary index, `git add -A`, `git write-tree`), with the tools that check
# it. A part whose fingerprint has passed before skips its steps; any change
# to its files, or to its tools, runs them again.
#
#   swift  `swift test` and its coverage: all code but the Dart side's own
#          paths. Its suite reads macos/, scripts/ and protocol/ too.
#   dart   analyze, `flutter test` and the forks' suites: all code but
#          native/. Its suite reads protocol/ and scripts/.
#   app    the build, the bundle, the host's suite and test_integration,
#          which runs the built helper: all code.
#
# Documents are no part: docs/, the top-level *.md, .github/ and .claude/,
# which no suite and no build reads. scripts/ is in every part, so a change to
# this file or to check.sh runs everything. A part is split off by what is
# left out of it rather than by a list of what is in, so a new folder lands in
# every part until someone says otherwise.
#
# The TLA+ models (tool/<name>_model/, and tla/ beside them, which their
# scripts share) are the exception: a model repeats the code rather than
# reads it, and its own check.sh checks it, so a model belongs to a part only
# when a file of that part names the model's folder, tool/<name>_model, or
# the shared one, anywhere on a line that does not start with //. On
# 2026-12-06 the lease model's traces.jsonl was read by `swift test` but in no
# swift fingerprint, and an edit of the tracker's model ran `flutter test` and
# the build, which read nothing of it. Only a // line is taken for a comment:
# # and * start code too, and a comment read as code can only check more.
# Documents and .gitignore files read nothing. A file of one model naming
# another gives it to the parts that read the first. A model with a .dart
# file, an analysis_options.yaml or a pubspec.yaml is the Dart side's whole,
# since `flutter analyze` reads them and what they include. A symbolic link, a
# binary file naming a model, or a line naming one that bash cannot read
# whole, reads every model, for none has lines to search; a link standing for
# a model is that model. A path put together from pieces, without the folder's
# whole name on one line, with its letters in another case, or in UTF-16 (a
# binary plist's string with a letter beyond ASCII), is not seen: write the
# name whole, exact and in ASCII. A model whose folder name has other letters
# than A-Z, a-z, 0-9, _, . and - counts for every part. When git cannot read
# the index, list or search, every fingerprint stays empty and the run checks
# everything.
#
# A part is written down only when all its steps ran and passed, in a file
# under the repository's common git folder, which every worktree shares: what
# one copy proved, another with the same code takes. A run with --fresh skips
# nothing and still writes what it proved.

CHECK_PASSED_FILE=""
CHECK_PARTS=(swift dart app)

# Paths no part looks at.
_check_is_document() {
  case "$1" in
    docs/* | .github/* | .claude/*) return 0 ;;
    */*) return 1 ;;
    *.md) return 0 ;;
  esac
  return 1
}

# The folder of a TLA+ model a path lies in, tool/<name>_model/, or the
# model itself when it is a symbolic link to another. The folder the models'
# scripts share, tla/ beside them, counts as one: the parts whose code names
# it read it. Its name is never written whole here, for scripts/ is in every
# part and would read it.
CHECK_MODEL_PATH='^(tool/([^/]+_model|tla))(/|$)'
# A model's name as code writes it, standing anywhere (sed -ftool/x_model/f)
# but followed by no letter of a name, so tool/x_model_old is not tool/x_model.
CHECK_MODEL_NAME='(tool/([A-Za-z0-9_.-]+_model|tla))([^A-Za-z0-9_.-]|$)'

# A file that makes its model code of the Dart side as a whole: `flutter
# analyze` reads every .dart file of the repository, and an
# analysis_options.yaml or pubspec.yaml, with the files it includes, shapes
# what it reads.
_check_is_dart_code() {
  case "$1" in
    *.dart | */analysis_options.yaml | */pubspec.yaml) return 0 ;;
  esac
  return 1
}

# Adds `model` to the readers of `part` (swift or dart), once.
_check_add_reader() {
  local name="CHECK_MODELS_$1"
  [[ "${!name}" == *" $2 "* ]] || printf -v "${name}" '%s%s ' "${!name}" "$2"
  return 0
}

# Writes down that the file at `path` reads `model`: for the part it lies in,
# or, for a file of another model, for every part that reads that model.
_check_read_by() {
  local path="$1" model="$2"
  if [[ "${path}" =~ ${CHECK_MODEL_PATH} ]]; then
    if [[ "${BASH_REMATCH[1]}" != "${model}" ]]; then
      CHECK_MODEL_FROM+=("${BASH_REMATCH[1]}")
      CHECK_MODEL_TO+=("${model}")
    fi
    return 0
  fi
  _check_is_dart_only "${path}" || _check_add_reader swift "${model}"
  [[ "${path}" == native/* ]] || _check_add_reader dart "${model}"
  return 0
}

# Sets CHECK_MODELS_swift and CHECK_MODELS_dart to the model folders of
# `tree` the code of each part reads, each one between spaces; `listing` is
# the tree's `git ls-tree -r -z`. A model whose folder name the pattern cannot
# match is read by both, a model with Dart code by the Dart side, and a
# symbolic link, a binary file naming a model or a line naming one that bash
# cannot read whole reads every model, so none is missed. A model read
# through another model's file counts for every part that reads the other.
# Fails, setting nothing it can be trusted for, when git cannot say.
_check_model_readers() {
  local tree="$1" listing="$2" models=() known=" " links=() aliases=()
  local found binary head path name line rest model named i rc changed part
  local reader
  # Bytes, not letters: a byte UTF-8 has no letter for stops neither git nor
  # bash on the line it stands in.
  local LC_ALL=C
  # The paths with a line of text that names a model, between unit
  # separators, which no path is expected to hold.
  local text=$'\x1f'
  CHECK_MODELS_swift=" "
  CHECK_MODELS_dart=" "
  CHECK_MODEL_FROM=()
  CHECK_MODEL_TO=()
  while IFS=$'\t' read -r -d '' head path; do
    if [[ "${path}" =~ ${CHECK_MODEL_PATH} ]]; then
      model="${BASH_REMATCH[1]}"
      if [[ "${known}" != *" ${model} "* ]]; then
        known+="${model} "
        if [[ "${model}/" =~ ${CHECK_MODEL_NAME} && "${BASH_REMATCH[1]}" == "${model}" ]]; then
          models+=("${model}")
        else
          _check_add_reader swift "${model}"
          _check_add_reader dart "${model}"
        fi
      fi
      _check_is_dart_code "${path}" && _check_add_reader dart "${model}"
      # A model that is a link names, through it, whatever model it points at.
      if [[ "${path}" == "${model}" ]]; then
        aliases+=("${model}")
        continue
      fi
    fi
    [[ "${head}" == 120000* ]] && ! _check_is_document "${path}" && links+=("${path}")
  done <"${listing}"
  ((${#models[@]})) || return 0
  for path in ${aliases[@]+"${aliases[@]}"}; do
    for model in "${models[@]}"; do _check_read_by "${path}/" "${model}"; done
  done
  # A link's target is a path git does not search through: whatever it
  # points at, the link reads every model.
  for path in ${links[@]+"${links[@]}"}; do
    for model in "${models[@]}"; do _check_read_by "${path}" "${model}"; done
  done
  found="$(mktemp "${TMPDIR:-/tmp}/check-models.XXXXXXXX")" || return 1
  binary="$(mktemp "${TMPDIR:-/tmp}/check-binary.XXXXXXXX")" || {
    rm -f "${found}"
    return 1
  }
  # "<tree>:<path>\0<line>\n" for each line of a text file that names a model,
  # whatever the owner's git settings say about numbers, columns, colours or
  # quoting; then every file that names one, binary ones too, NUL-ended.
  LC_ALL=C git -c grep.lineNumber=false -c grep.column=false -c grep.fullName=false \
    -c color.grep=never -c core.quotePath=false \
    grep -z -I -E -e "${CHECK_MODEL_NAME}" "${tree}" \
    -- . ':(exclude)docs' ':(exclude).github' ':(exclude).claude' \
    ':(exclude,glob)**/.gitignore' >"${found}" 2>/dev/null
  rc=$?
  # 1 is "no line names a model"; anything above it is git failing.
  if ((rc <= 1)); then
    LC_ALL=C git -c grep.fullName=false -c color.grep=never -c core.quotePath=false \
      grep -z -l -E -e "${CHECK_MODEL_NAME}" "${tree}" \
      -- . ':(exclude)docs' ':(exclude).github' ':(exclude).claude' \
      ':(exclude,glob)**/.gitignore' >"${binary}" 2>/dev/null
    rc=$?
  fi
  if ((rc > 1)); then
    rm -f "${found}" "${binary}"
    return 1
  fi
  while IFS= read -r -d '' name && IFS= read -r line; do
    path="${name#"${tree}":}"
    text+="${path}"$'\x1f'
    _check_is_document "${path}" && continue
    # A line starting with // is a comment in Dart, Swift and their kin, and
    # reads nothing. No other line is taken for one: `#` and `*` start code
    # too (a Swift #expect, a shell case), and a comment read as code can
    # only check more.
    rest="${line#"${line%%[![:space:]]*}"}"
    [[ "${rest}" == //* ]] && continue
    named=0
    while [[ "${rest}" =~ ${CHECK_MODEL_NAME} ]]; do
      named=1
      model="${BASH_REMATCH[1]}"
      rest="${rest#*"${BASH_REMATCH[0]}"}"
      [[ " ${models[*]} " == *" ${model} "* ]] && _check_read_by "${path}" "${model}"
    done
    # git found a name on the line and bash none: a NUL past git's look for
    # binary files cut it, and what it names is unknown.
    if ((!named)); then
      for model in "${models[@]}"; do _check_read_by "${path}" "${model}"; done
    fi
  done <"${found}"
  # A file that names a model on no line of text is a binary one, a plist
  # say, whose lines are no lines: it reads every model.
  while IFS= read -r -d '' name; do
    path="${name#"${tree}":}"
    [[ "${text}" == *$'\x1f'"${path}"$'\x1f'* ]] && continue
    _check_is_document "${path}" && continue
    for model in "${models[@]}"; do _check_read_by "${path}" "${model}"; done
  done <"${binary}"
  rm -f "${found}" "${binary}"
  # Through a model's own file one model reads another: the parts that read
  # the first read the second, until nothing more comes.
  changed=1
  while ((changed)); do
    changed=0
    for ((i = 0; i < ${#CHECK_MODEL_FROM[@]}; i++)); do
      for part in swift dart; do
        reader="CHECK_MODELS_${part}"
        if [[ "${!reader}" == *" ${CHECK_MODEL_FROM[i]} "* &&
          "${!reader}" != *" ${CHECK_MODEL_TO[i]} "* ]]; then
          _check_add_reader "${part}" "${CHECK_MODEL_TO[i]}"
          changed=1
        fi
      done
    done
  done
  return 0
}

# Paths only the Dart side reads: left out of the swift part.
_check_is_dart_only() {
  case "$1" in
    lib/* | test/* | testing/* | tool/* | packages/* | assets/*) return 0 ;;
    pubspec.yaml | pubspec.lock | analysis_options.yaml | l10n.yaml | dart_test.yaml | .metadata) return 0 ;;
  esac
  return 1
}

# The tools a part is checked with, as one line each. Read from files and one
# quick `--version` each: no flutter command, which may stop to wait for
# another.
_check_tools() {
  local flutter_root=""
  local flutter
  flutter="$(command -v flutter 2>/dev/null)" && flutter_root="$(dirname "$(dirname "$(readlink -f "${flutter}")")")"
  printf 'macos %s\n' "$(sw_vers -productVersion 2>/dev/null)"
  printf 'xcode %s\n' "$(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
  printf 'swift %s\n' "$(swift --version 2>/dev/null | head -1)"
  if [[ -n "${flutter_root}" ]]; then
    printf 'flutter %s\n' "$(grep -E '"(frameworkRevision|engineRevision)"' \
      "${flutter_root}/bin/cache/flutter.version.json" 2>/dev/null | tr -d ' \n')"
  fi
  return 0
}

# Sets CHECK_FINGERPRINT_<part> for every part, from the working tree as it is
# now; empty when git cannot say, and an empty one never matches.
check_fingerprints() {
  local index listing real tree="" tools part head path swift="" dart="" app=""
  local model read_by_swift read_by_dart
  CHECK_PASSED_FILE="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/check-passed"
  for part in "${CHECK_PARTS[@]}"; do printf -v "CHECK_FINGERPRINT_${part}" '%s' ""; done
  real="$(git rev-parse --path-format=absolute --git-path index 2>/dev/null)" || return 0
  # A template of its own: GNU mktemp, on a Linux runner, wants its X's.
  index="$(mktemp "${TMPDIR:-/tmp}/check-index.XXXXXXXX")" || return 0
  # The copy keeps the index's time: git trusts a file's size and time in an
  # entry only when the file is older than the index, and a copy made later
  # would have it trust a same-sized edit made in the second of a `git add`.
  # A repository with nothing added has no index yet, and git starts one.
  if [[ -e "${real}" ]]; then
    if ! cp -p "${real}" "${index}" 2>/dev/null; then
      rm -f "${index}"
      return 0
    fi
  else
    rm -f "${index}"
  fi
  # No hook of the owner's runs on the temporary index.
  GIT_INDEX_FILE="${index}" git -c core.hooksPath=/dev/null add -A >/dev/null 2>&1 &&
    tree="$(GIT_INDEX_FILE="${index}" git -c core.hooksPath=/dev/null write-tree 2>/dev/null)"
  rm -f "${index}"
  [[ -n "${tree}" ]] || return 0
  tools="$(_check_tools)"
  # "<mode> <type> <object>\t<path>", NUL-ended so that no path is quoted.
  listing="$(mktemp "${TMPDIR:-/tmp}/check-files.XXXXXXXX")" || return 0
  if ! git ls-tree -r -z --full-tree "${tree}" >"${listing}" 2>/dev/null ||
    ! _check_model_readers "${tree}" "${listing}"; then
    rm -f "${listing}"
    return 0
  fi
  while IFS=$'\t' read -r -d '' head path; do
    _check_is_document "${path}" && continue
    if [[ "${path}" =~ ${CHECK_MODEL_PATH} ]]; then
      model="${BASH_REMATCH[1]}"
      read_by_swift=0
      read_by_dart=0
      [[ "${CHECK_MODELS_swift}" == *" ${model} "* ]] && read_by_swift=1
      [[ "${CHECK_MODELS_dart}" == *" ${model} "* ]] && read_by_dart=1
      ((read_by_swift || read_by_dart)) && app+="${head} ${path}"$'\n'
      ((read_by_swift)) && swift+="${head} ${path}"$'\n'
      ((read_by_dart)) && dart+="${head} ${path}"$'\n'
      continue
    fi
    app+="${head} ${path}"$'\n'
    _check_is_dart_only "${path}" || swift+="${head} ${path}"$'\n'
    [[ "${path}" == native/* ]] || dart+="${head} ${path}"$'\n'
  done <"${listing}"
  rm -f "${listing}"
  [[ -n "${app}" ]] || return 0
  # Read by name, ${!name}.
  # shellcheck disable=SC2034
  {
    CHECK_FINGERPRINT_swift="$(printf 'swift\n%s%s' "${tools}" "${swift}" | shasum -a 256 | cut -c1-40)"
    CHECK_FINGERPRINT_dart="$(printf 'dart\n%s%s' "${tools}" "${dart}" | shasum -a 256 | cut -c1-40)"
    CHECK_FINGERPRINT_app="$(printf 'app\n%s%s' "${tools}" "${app}" | shasum -a 256 | cut -c1-40)"
  }
  return 0
}

# The line that proved `part` on this code, or nothing.
check_passed_before() {
  local part="$1" name="CHECK_FINGERPRINT_$1" fingerprint
  fingerprint="${!name}"
  [[ -n "${fingerprint}" && -n "${CHECK_PASSED_FILE}" && -f "${CHECK_PASSED_FILE}" ]] || return 0
  grep -E "^${part} ${fingerprint} " "${CHECK_PASSED_FILE}" | tail -1
  return 0
}

# Writes down that `part` passed on the code the run started with.
check_record_pass() {
  local part="$1" where="$2" name="CHECK_FINGERPRINT_$1" fingerprint
  fingerprint="${!name}"
  [[ -n "${fingerprint}" && -n "${CHECK_PASSED_FILE}" ]] || return 0
  printf '%s %s %s %s\n' "${part}" "${fingerprint}" "$(date '+%Y-%m-%dT%H:%M')" "${where}" \
    >>"${CHECK_PASSED_FILE}" 2>/dev/null
  # Only recent code comes back: keep the last thousand passes. A line another
  # run appends meanwhile may be lost, which costs a check, not a wrong skip.
  if (($(wc -l <"${CHECK_PASSED_FILE}") > 2000)); then
    tail -1000 "${CHECK_PASSED_FILE}" >"${CHECK_PASSED_FILE}.new" &&
      mv "${CHECK_PASSED_FILE}.new" "${CHECK_PASSED_FILE}"
  fi
  return 0
}
