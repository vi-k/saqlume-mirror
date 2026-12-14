# shellcheck shell=bash
# What checks a world of the tracker's models: check_world, and what it
# reads. tool/tla/model_check.sh loads it in a process of the world's own,
# in the copy of the world's files, and the bytes of this file, not those of
# check.sh, go in the world's fingerprint (task 244): an edit here runs
# every world again, an edit of check.sh, which orders the run, none. What
# one world alone needs is in its own files: the actions of a model in its
# root module (the line "\* actions:"), the violation a world must find in
# its .cfg (the line "\* violation:"). check.sh loads this file too, for
# excused_actions. Its TLC writes into BUILD, the check's own folder.
set -uo pipefail

# The root module of a world: the stages worlds have their own.
root_module() {
  case "$1" in
    stages*) echo MCStages.tla ;;
    releases*) echo MCReleases.tla ;;
    waits*) echo MCWaits.tla ;;
    offers*) echo MCOffers.tla ;;
    limits*) echo MCStageLimits.tla ;;
    *) echo MC.tla ;;
  esac
}

# The actions of Next of root module $1, as TLC's coverage names them: its
# line "\* actions:". One missing from a world's coverage never fires
# either (an action dropped from Next, or one whose quantifier runs over
# nothing gets no line at all; the review of task 143). An action added to
# a model goes there too. Fails when the module has not one such line.
model_actions() {
  local lines
  lines="$(sed -n 's/^\\\* actions: //p' "$1")"
  if [[ -z "${lines}" || "${lines}" == *$'\n'* ]]; then
    echo "$1: needs one line \"\\* actions: <action> ...\""
    return 1
  fi
  printf '%s\n' "${lines}"
}

# Sets WANT to the violation world $1 must find, the first one TLC reaches,
# empty when it must hold: its line "\* violation: <world> <property>",
# <property> none when it must hold. One line, and its own name: a .cfg
# copied from another world does not take that world's for its own. Fails,
# saying why, when the line is not so.
expected_violation() {
  local lines name property rest
  WANT=""
  lines="$(grep -E '^\\\* violation: ' "$1.cfg")"
  if [[ -z "${lines}" || "${lines}" == *$'\n'* ]]; then
    echo "$1: $1.cfg needs one line \"\\* violation: $1 <property or none>\""
    return 1
  fi
  read -r _ _ name property rest <<<"${lines}"
  if [[ "${name}" != "$1" || -z "${property}" || -n "${rest}" ]]; then
    echo "$1: $1.cfg says \"${lines}\", not \"\\* violation: $1 <property or none>\""
    return 1
  fi
  [[ "${property}" == none ]] || WANT="${property}"
  return 0
}

# The actions world $1 is excused from moving: its line "\* never:" (a
# feature it leaves out, a walk it does not take).
excused_actions() {
  sed -n 's/^\\\* never: //p' "$1.cfg"
}

# Checks one world; 0 when it holds what it must.
check_world() {
  local config="$1" out want workers code never excused kept a expected seen unknown root
  expected_violation "${config}" || return 1
  want="${WANT}"
  root="$(root_module "${config}")"
  out="${BUILD}/${config}.out"
  rm -rf "${BUILD}/states/${config}"
  # A world with more than one violation reports the first one a worker
  # reaches, and with many workers that one varies (codex found
  # NoStealFromLive in two runs of six). One worker walks breadth-first in
  # one order; these worlds stop within seconds.
  workers="${MODEL_WORKERS}"
  [[ -n "${want}" ]] && workers=1
  model_java -XX:+UseParallelGC ${MODEL_TLC_HEAP:+"-Xmx${MODEL_TLC_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${config}.cfg" -workers "${workers}" -deadlock -coverage 60 \
    -metadir "${BUILD}/states/${config}" "${root}" >"${out}" 2>&1
  code=$?
  if [[ -n "${want}" ]]; then
    # An invariant, or an action property [][A]_vars of the stages model.
    if grep -E -q "^Error: (Invariant|Action property) ${want} is violated" "${out}"; then
      echo "${config}: ${want} violated, as recorded"
    else
      echo "${config}: expected ${want} to be violated (TLC exited ${code}); full output: ${out}"
      return 1
    fi
    return 0
  fi
  if [[ ${code} -ne 0 ]] || ! grep -q '^Model checking completed. No error has been found' "${out}"; then
    grep -E -v '^(Parsing file|Semantic processing|Starting\.\.\.|Computing initial|Running |TLC2 Version|Progress|<)' "${out}"
    echo "${config}: TLC exited ${code}; full output: ${out}"
    return 1
  fi
  # Every action of Next has fired: TLC's coverage prints <Action ...>: n:m,
  # n the distinct states it found first, m the times it fired; an action
  # whose states others reach first counts n = 0 and fires all the same: m
  # says it (task 215). A world without a restart of the helper never
  # restarts it, and one without a Codex window has no thread to write.
  never=$(grep -E '^<[A-Za-z][A-Za-z0-9_]* line .*>: [0-9]+:0$' "${out}" | sed -E 's/^<([A-Za-z][A-Za-z0-9_]*) .*/\1/' | tr '\n' ' ')
  # An action of the model with no line in the coverage never fires either,
  # and a line of an action the list does not know means the list is old.
  expected="$(model_actions "${root}")" || {
    echo "${config}: ${expected}"
    return 1
  }
  expected=" ${expected} "
  seen=" $(grep -E '^<[A-Za-z][A-Za-z0-9_]* line .*>: [0-9]+:' "${out}" | sed -E 's/^<([A-Za-z][A-Za-z0-9_]*) .*/\1/' | sort -u | tr '\n' ' ') "
  for a in ${expected}; do
    [[ "${seen}" == *" ${a} "* ]] || never+="${a} "
  done
  unknown=""
  for a in ${seen}; do
    [[ "${a}" == Init || "${expected}" == *" ${a} "* ]] || unknown+="${a} "
  done
  if [[ -n "${unknown}" ]]; then
    echo "${config}: coverage names actions the line \"\\* actions:\" of ${root} does not list: ${unknown}; full output: ${out}"
    return 1
  fi
  if grep -q 'AllowRestart = FALSE' "${config}.cfg"; then
    never="${never//Restart /}"
  fi
  if grep -q 'Codex <- MCNoCodex' "${config}.cfg"; then
    never="${never//Write /}"
  fi
  # Without a sleeping holder (task 277) no session is unloaded.
  if grep -q 'Sleeping = FALSE' "${config}.cfg"; then
    never="${never//Sleep /}"
  fi
  # A small world of the stages model is excused what its "never:" names;
  # excused_everywhere sees that some other world moves it.
  excused=" $(excused_actions "${config}" | tr '\n' ' ') "
  kept=""
  for a in ${never}; do
    [[ "${excused}" == *" ${a} "* ]] || kept+="${a} "
  done
  never="${kept}"
  if [[ -n "${never}" ]]; then
    echo "${config}: never fires: ${never}; full output: ${out}"
    return 1
  fi
  # When Next is not a plain disjunction of actions, TLC reports it whole as
  # one action named Next, with no place inside it in parentheses, and the
  # check above passes with nothing checked. A quantified disjunct of Next is
  # named Next too, but with its place: (line col line col).
  # The guard is narrow: it knows only a spec whose next-state relation is
  # called Next, and it misses a conjunct glued on under a quantifier (a
  # disjunct "\E i : A(i) /\ X" is still named by its place). Coverage of
  # such a disjunct names it, not its actions; read the coverage lines when
  # Next changes shape.
  if grep -E -q '^<Next line [^(]*>: ' "${out}"; then
    echo "${config}: coverage names Next, not its actions; full output: ${out}"
    return 1
  fi
  echo "${config}: $(grep -E 'distinct states found, 0 states left' "${out}" | sed -E 's/.* ([0-9]+) distinct.*/\1/') states, all hold"
  return 0
}

# What a world reads of its own, a file a line: its root module, with the
# modules it names, and its .cfg.
world_inputs() {
  printf '%s\n' "$(root_module "$1")" "$1.cfg"
}
