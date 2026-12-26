#!/bin/bash
# shellcheck disable=SC2034 # the locks and the waits are for the callers
# How a branch gets into `main`: one lock over every landing, taken before the
# rebase. Sourced by scripts/land.sh, scripts/show.sh and
# scripts/restart-app.sh, under `set -euo pipefail`; on its own it does nothing.
#
# A session used to rebase its branch, run its tests for minutes and only then
# merge, and by then a neighbour had merged: on 2026-12-26 there were eleven
# landings in 45 minutes, three shows of nine were refused for a branch that had
# fallen behind, and a merge past the lock broke a build under way (task 537).
# So the order is turned round: the lock first, then the rebase, the quick
# check and the merge, and `main` stands still meanwhile. It is a measure till
# the queues of epic 538.
#
# Two locks, each a folder in the repository's common git dir with a file
# `holder` in it: the pid, the branch and the time.
#
#   saqlume-show.lock    `main` and the main checkout. A landing holds it from
#                        the rebase to the merge, a show to the end of its
#                        build. The name is the old one, which a show.sh of a
#                        copy not rebased yet takes too.
#   saqlume-window.lock  a show with its restart, or a restart on its own. The
#                        restart may wait an hour for the owner; no landing
#                        waits for it, and no build changes the bundle under it.
#
# Whoever needs both takes the window's first. An old show.sh does not: it
# holds `main` and calls the restart-app.sh of the main checkout. So a restart
# whose own ancestor holds either lock takes none.
#
# A lock whose holder is gone is taken over. The order of those who wait is not
# kept: whoever sees the lock free first has it.

COMMON="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse \
  --path-format=absolute --git-common-dir)"
MAIN="$(dirname "${COMMON}")"
MAIN_LOCK="${COMMON}/saqlume-show.lock"
WINDOW_LOCK="${COMMON}/saqlume-window.lock"
# How long a lock is waited for, in seconds. The window's may stand for the
# hour the owner has for an answer, and for the builds of the shows before.
MAIN_WAIT="${SAQLUME_LANDING_WAIT:-3600}"
WINDOW_WAIT="${SAQLUME_SHOW_WAIT:-10800}"

_held_locks=()
_child=""
_rebasing=""
_land_log=""

# The pids from this script up to launchd.
ancestors() {
  local pid=$$
  while [[ -n "${pid}" && "${pid}" -gt 1 ]]; do
    echo "${pid}"
    pid="$(ps -o ppid= -p "${pid}" | tr -d ' ')"
  done
}

# Whether the lock given is held by an ancestor of this script.
held_above() {
  local holder chain
  holder="$(cat "$1/holder" 2>/dev/null || true)"
  [[ -n "${holder%% *}" ]] || return 1
  # Read whole first: `grep -q` leaving early would fail the pipe.
  chain="$(ancestors)"
  grep -qx "${holder%% *}" <<<"${chain}"
}

# take_lock <folder> <seconds> <what for>: exits 6 when it is not free in time.
take_lock() {
  local lock="$1" limit="$2" what="$3" holder pid said="" since=${SECONDS}
  until mkdir "${lock}" 2>/dev/null; do
    holder="$(cat "${lock}/holder" 2>/dev/null || true)"
    pid="${holder%% *}"
    # A lock just made has no holder yet, and is waited for like any other.
    if [[ -n "${pid}" ]] && ! kill -0 "${pid}" 2>/dev/null; then
      echo "the holder of ${lock##*/} (${holder}) is gone; taking it over"
      rm -rf "${lock}"
      continue
    fi
    if [[ "${said}" != "${holder:-just taken}" ]]; then
      said="${holder:-just taken}"
      echo "waiting for ${lock##*/}: ${said}"
    fi
    if ((SECONDS - since >= limit)); then
      echo "${lock##*/} was not free in ${limit} s: ${said}" >&2
      exit 6
    fi
    sleep 1
  done
  _held_locks+=("${lock}")
  echo "$$ ${what} $(date '+%Y-%m-%d %H:%M:%S')" >"${lock}/holder"
}

drop_lock() {
  local lock kept=()
  for lock in "${_held_locks[@]+"${_held_locks[@]}"}"; do
    if [[ "${lock}" == "$1" ]]; then rm -rf "${lock}"; else kept+=("${lock}"); fi
  done
  _held_locks=("${kept[@]+"${kept[@]}"}")
}

# Every process below the pid given.
_below() {
  ps -A -o pid=,ppid= | awk -v root="$1" '
    { parent[$1] = $2 }
    END {
      for (pid in parent) {
        up = parent[pid]
        while (up != root && up > 1 && (up in parent)) up = parent[up]
        if (up == root) print pid
      }
    }'
}

# Runs a command so that a signal to this script reaches it at once: bash
# keeps a signal until a command in the foreground ends, but not while it waits.
run_child() {
  local code=0
  "$@" &
  _child=$!
  wait "${_child}" || code=$?
  _child=""
  return "${code}"
}

# run_child in a folder.
run_child_in() {
  # shellcheck disable=SC2329 # run_child calls it
  _in_folder() { cd "$1" && shift && "$@"; }
  run_child _in_folder "$@"
}

landing_cleanup() {
  local lock pids _
  if [[ -n "${_child}" ]]; then
    pids="$(_below "${_child}") ${_child}"
    # shellcheck disable=SC2086 # a pid a word
    kill -TERM ${pids} 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      # shellcheck disable=SC2086
      kill -0 ${pids} 2>/dev/null || break
      sleep 0.5
    done
    # shellcheck disable=SC2086
    kill -KILL ${pids} 2>/dev/null || true
    _child=""
  fi
  if [[ -n "${_rebasing}" ]]; then
    git -C "${_rebasing}" rebase --abort >/dev/null 2>&1 || true
    _rebasing=""
  fi
  [[ -z "${_land_log}" ]] || rm -f "${_land_log}"
  for lock in "${_held_locks[@]+"${_held_locks[@]}"}"; do rm -rf "${lock}"; done
  _held_locks=()
}
trap landing_cleanup EXIT

# For the scripts whose long steps go through run_child. A restart of the
# window is not one: once the owner is asked to let the window quit, the
# script has to live to bring it back.
stop_on_signals() {
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# Whether the main checkout is on `main`: 0, or 2 with the words.
main_checked_out() {
  local checked_out
  checked_out="$(git -C "${MAIN}" symbolic-ref --short -q HEAD || true)"
  [[ "${checked_out}" == main ]] && return 0
  echo "the main checkout ${MAIN} is on '${checked_out:-a detached HEAD}'," \
    "not main" >&2
  return 2
}

# The copy a branch is checked out in; nothing when it is in none.
_copy_of() {
  git -C "${MAIN}" worktree list --porcelain |
    awk -v ref="branch refs/heads/$1" '
      sub(/^worktree /, "") { copy = $0; next }
      $0 == ref { print copy }'
}

# Whether the copy can be rebased: 0, or 2 with the words.
_copy_ready() {
  local copy="$1" edits folder name
  folder="$(git -C "${copy}" rev-parse --absolute-git-dir)"
  for name in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD \
    REVERT_HEAD; do
    [[ -e "${folder}/${name}" ]] || continue
    echo "${copy} has an unfinished git operation (${name}): finish or" \
      "abort it first" >&2
    return 2
  done
  edits="$(git -C "${copy}" status --porcelain --untracked-files=no)"
  [[ -z "${edits}" ]] && return 0
  echo "${copy} has edits; commit them first, and leave the copy alone while" \
    "it lands:" >&2
  echo "${edits}" >&2
  return 2
}

# Paths no build and no analyzer reads, as in scripts/check_cache.sh.
_is_document() {
  case "$1" in
  docs/* | .github/* | .claude/*) return 0 ;;
  */*) return 1 ;;
  *.md) return 0 ;;
  esac
  return 1
}

# One step of the quick check in the copy; its output is shown only when it
# fails.
_check_step() {
  local copy="$1"
  shift
  echo "checking: $*"
  run_child_in "${copy}" "$@" >"${_land_log}" 2>&1 && return 0
  echo "red: $*" >&2
  tail -40 "${_land_log}" >&2
  return 1
}

# What the branch changes against `main`, built and analyzed on it: enough to
# see a name that `main` has changed meanwhile, and nothing more. The tests are
# the session's, before the landing.
_quick_check() {
  local copy="$1" from="$2" to="$3" path dart=0 swift=0
  while IFS= read -r -d '' path; do
    ! _is_document "${path}" || continue
    case "${path}" in
    native/*) swift=1 ;;
    protocol/*) swift=1 dart=1 ;;
    *) dart=1 ;;
    esac
  done < <(git -C "${copy}" diff --name-only -z "${from}" "${to}")
  if ((dart)); then
    # It writes the localisations too, which git does not keep: without it the
    # analyzer is red for a string a neighbour has just added.
    _check_step "${copy}" flutter pub get || return 1
    _check_step "${copy}" flutter analyze || return 1
  fi
  if ((swift)); then
    _check_step "${copy}" swift build --package-path native --build-tests ||
      return 1
  fi
}

# Says what the session has to look at once more: the files both the branch
# and `main` changed since the branch left it, a renamed one by both its names,
# and the rules that came.
_say_shared() {
  local base="$1" from="$2" to="$3" path shared=() rules=()
  while IFS= read -r path; do
    _is_document "${path}" || shared+=("${path}")
  done < <(comm -12 \
    <(git -C "${MAIN}" -c core.quotePath=false diff --name-only --no-renames "${base}" "${from}" | LC_ALL=C sort) \
    <(git -C "${MAIN}" -c core.quotePath=false diff --name-only --no-renames "${from}" "${to}" | LC_ALL=C sort))
  while IFS= read -r path; do
    rules+=("${path}")
  done < <(git -C "${MAIN}" diff --name-only "${base}" "${from}" -- \
    AGENTS.md docs/conventions.md)
  if ((${#shared[@]})); then
    echo "main changed these files of the branch too; run the tests around them:"
    printf '  %s\n' "${shared[@]}"
  fi
  if ((${#rules[@]})); then
    echo "the rules changed; read them again:"
    printf '  %s\n' "${rules[@]}"
  fi
}

# land_branch <branch>, with the lock of `main` held: rebases it in its copy,
# checks it and fast-forwards `main` to it. Returns 0 landed, or `main` has it
# already; 2 the branch, its copy or the main checkout cannot be taken; 8 the
# list of the helper's files is not whole; 9 a conflict, the branch is as it
# was; 10 the quick check is red, the branch stays rebased.
land_branch() {
  local branch="$1" copy base base_file from to files stopped
  main_checked_out || return 2
  if ! git -C "${MAIN}" rev-parse -q --verify "refs/heads/${branch}" \
    >/dev/null; then
    echo "there is no branch ${branch}" >&2
    return 2
  fi
  base_file="${COMMON}/landing-bases/${branch}"
  if git -C "${MAIN}" merge-base --is-ancestor "refs/heads/${branch}" main; then
    rm -f "${base_file}"
    echo "main already has ${branch}"
    return 0
  fi
  copy="$(_copy_of "${branch}")"
  if [[ -z "${copy}" ]]; then
    echo "${branch} is checked out in no copy, or a rebase stands unfinished" \
      "there: check it out in a worktree, or finish the rebase" >&2
    return 2
  fi
  _copy_ready "${copy}" || return 2

  # Where the branch left `main` the first time it came here: after a refusal
  # it stands on a newer `main`, and what came with it would go unsaid.
  base="$(cat "${base_file}" 2>/dev/null || true)"
  if [[ -z "${base}" ]] ||
    ! git -C "${copy}" merge-base --is-ancestor "${base}" HEAD 2>/dev/null; then
    base="$(git -C "${copy}" merge-base HEAD main)" || {
      echo "${branch} and main have no commit in common" >&2
      return 2
    }
    mkdir -p "$(dirname "${base_file}")"
    echo "${base}" >"${base_file}"
  fi
  [[ -n "${_land_log}" ]] || _land_log="$(mktemp -t saqlume-landing.XXXXXX)"

  # Again when `main` moved past the lock meanwhile, by a merge of a session
  # with the old rules or a commit of the owner's.
  local _
  for _ in 1 2 3; do
    from="$(git -C "${MAIN}" rev-parse main)"
    if ! git -C "${copy}" merge-base --is-ancestor "${from}" HEAD; then
      echo "rebasing ${branch} on main at $(git -C "${MAIN}" log -1 --format='%h %s' "${from}")"
      _rebasing="${copy}"
      if ! GIT_EDITOR=true run_child git -C "${copy}" -c rebase.autoStash=false \
        rebase "${from}" >"${_land_log}" 2>&1; then
        files="$(git -C "${copy}" -c core.quotePath=false diff --name-only --diff-filter=U)"
        stopped="$(git -C "${copy}" log -1 --format='%h %s' REBASE_HEAD 2>/dev/null || true)"
        git -C "${copy}" rebase --abort >/dev/null 2>&1 || true
        _rebasing=""
        if [[ -z "${files}" ]]; then
          echo "git would not rebase ${branch}:" >&2
          tail -20 "${_land_log}" >&2
          return 2
        fi
        echo "a conflict with main at ${stopped}; ${branch} is as it was." \
          "Rebase it on main, resolve it, run the tests it touches, and" \
          "come again:" >&2
        # shellcheck disable=SC2001 # every line of them
        sed 's/^/  /' <<<"${files}" >&2
        return 9
      fi
      _rebasing=""
    fi
    to="$(git -C "${copy}" rev-parse HEAD)"
    "${SCRIPTS}/native_inputs.sh" "${to}" || return 8
    if ! _quick_check "${copy}" "${from}" "${to}"; then
      echo "${branch} is rebased on main and does not pass: mend it there and" \
        "come again" >&2
      return 10
    fi
    _copy_ready "${copy}" || return 2
    if [[ "$(git -C "${MAIN}" rev-parse "refs/heads/${branch}")" != "${to}" ]]; then
      echo "${branch} got other commits while it was checked: come again" >&2
      return 2
    fi
    if [[ "$(git -C "${MAIN}" rev-parse main)" == "${from}" ]]; then
      if git -C "${MAIN}" merge --ff-only -q "${to}"; then
        rm -f "${base_file}"
        echo "main at $(git -C "${MAIN}" log -1 --format='%h %s')"
        _say_shared "${base}" "${from}" "${to}"
        return 0
      fi
      if [[ "$(git -C "${MAIN}" rev-parse main)" == "${from}" ]]; then
        echo "the main checkout ${MAIN} would not take ${branch}: see above" >&2
        return 2
      fi
    fi
    echo "main moved past the lock; once more"
  done
  echo "main kept moving past the lock: come again" >&2
  return 2
}
