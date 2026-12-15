# shellcheck shell=bash
# What checks a mutant of the tracker's models (mutants/<name>): check_world
# by way of check_mutant, and what it reads. As check_world.sh is for the
# worlds: tool/tla/model_check.sh loads it in a process of the mutant's own,
# and its bytes, not those of check.sh, go in the mutant's fingerprint (task
# 244). check.sh loads it too, for SMALL_STAGES. TLC writes into BUILD, the
# check's own folder.
set -uo pipefail

# The model, its root and its world a mutant is for, by the prefix of its
# name: releases-* are mutants of the releases model, waits-* of the waits
# model, offers-* of the offers model, limits-* of the limits model, the
# others of the stages model, in the small world its line "world:" names
# (task 143): nothing when it names none.
mutant_model() {
  local world
  case "$1" in
    releases-*) echo "TrackerReleases.tla MCReleases.tla releases.cfg" ;;
    waits-*) echo "TrackerWaits.tla MCWaits.tla waits.cfg" ;;
    offers-*) echo "TrackerOffers.tla MCOffers.tla offers.cfg" ;;
    limits-*) echo "TrackerStageLimits.tla MCStageLimits.tla limits.cfg" ;;
    *)
      world="$(sed -n 's/^world: //p' "mutants/$1.mutant" 2>/dev/null | head -1)"
      echo "TrackerStages.tla MCStages.tla ${world:+${world}.cfg}"
      ;;
  esac
}

# The small worlds of the stages model (task 143): each walks one cycle with
# the features it checks, and together they check what the worlds stages and
# stages_trial did, which only run by name. README.md, "World and its cuts".
SMALL_STAGES=(stages_l stages_l_trial stages_l_gone stages_t stages_t_trial stages_t_back stages_e)

# Whether $1 is one of the small worlds, the whole name.
small_stages_world() {
  local w
  for w in "${SMALL_STAGES[@]}"; do
    [[ "$1" == "${w}" ]] && return 0
  done
  return 1
}

# A mutant of the stages, releases, waits, offers or limits model: the file
# mutants/<name>.mutant names a definition of its model ("in:"), a line of
# it ("- ") and what it becomes ("+ "), and the property TLC must find
# violated ("property:"); "without:" drops properties (names separated by
# spaces) from the copy of the model's world (cfg), to see that another one
# catches the mutant too. The model, its root module and its world come from
# the prefix of the name, a stages mutant's world from its line "world:"
# (mutant_model). The line must be in its definition exactly once: when the
# model changes there, the mutant has to be looked at again. A copy of the
# model with the one line changed goes to the world's own room beside its
# copy in build/ (MODEL_SCRATCH) and is gone after its run; TLC runs it with
# one worker, so the first violation it names is always the same, and the
# heap model_run_worlds_jobs gives it.
# Returns non-zero when the mutant does not apply or TLC does not name its
# property.
check_mutant() {
  local name="$1" m defn want without old new copy out count missing w absent found
  local model root cfg
  # The copy of the model the world runs on: the working directory.
  m="mutants/${name}.mutant"
  if [[ ! -f "${m}" ]]; then
    echo "mutant ${name}: no ${m}"
    return 1
  fi
  read -r model root cfg <<<"$(mutant_model "${name}")"
  defn="$(sed -n 's/^in: //p' "${m}")"
  want="$(sed -n 's/^property: //p' "${m}")"
  without="$(sed -n 's/^without: //p' "${m}")"
  old="$(sed -n 's/^- //p' "${m}")"
  new="$(sed -n 's/^+ //p' "${m}")"
  # The line, counted inside its definition: a definition starts at a
  # line "Name ==" or "Name(args) ==" in the first column.
  count="$(DEFN="${defn}" OLD="${old}" awk '
    /^[A-Za-z][A-Za-z0-9_]*(\(.*\))? ==/ { d = $0; sub(/[( ].*/, "", d) }
    d == ENVIRON["DEFN"] && $0 == ENVIRON["OLD"] { n++ }
    END { print n + 0 }' "${model}")"
  missing=""
  [[ -z "${defn}" ]] && missing+=" 'in: '"
  [[ -z "${want}" ]] && missing+=" 'property: '"
  [[ -z "${old}" ]] && missing+=" '- '"
  [[ -z "${new}" ]] && missing+=" '+ '"
  [[ -z "${cfg}" ]] && missing+=" 'world: '"
  if [[ -n "${missing}" ]]; then
    echo "mutant ${name}: no line${missing}; ${m}"
    return 1
  fi
  if [[ ! -f "${cfg}" ]]; then
    echo "mutant ${name}: no world ${cfg}; ${m}"
    return 1
  fi
  # A world with a bug planted catches anything, and a whole world is no
  # tier's: a stages mutant goes in a small world only.
  # One line "world:", naming one small world whole: "stages_l stages_t"
  # is no world, though both its words are (the review of task 143).
  if [[ "${model}" == TrackerStages.tla && "$(grep -c '^world: ' "${m}")" -ne 1 ]]; then
    echo "mutant ${name}: more than one line 'world: '; ${m}"
    return 1
  fi
  if [[ "${model}" == TrackerStages.tla ]] && ! small_stages_world "${cfg%.cfg}"; then
    echo "mutant ${name}: '${cfg%.cfg}' is no small world of the stages model (${SMALL_STAGES[*]}); ${m}"
    return 1
  fi
  if [[ "${count}" -ne 1 ]]; then
    echo "mutant ${name}: its line is in ${defn} ${count} times, not once; ${m}"
    return 1
  fi
  # The world's own room, gone with the copy it runs on.
  copy="${MODEL_SCRATCH}"
  out="${BUILD}/mutant-${name}.out"
  rm -rf "${copy}"
  mkdir -p "${copy}"
  DEFN="${defn}" OLD="${old}" NEW="${new}" awk '
    /^[A-Za-z][A-Za-z0-9_]*(\(.*\))? ==/ { d = $0; sub(/[( ].*/, "", d) }
    d == ENVIRON["DEFN"] && $0 == ENVIRON["OLD"] { print ENVIRON["NEW"]; next }
    { print }' "${model}" >"${copy}/${model}"
  cp "${root}" "${copy}/"
  W="${without}" awk '
    BEGIN { n = split(ENVIRON["W"], w, / +/); for (k = 1; k <= n; k++) drop[w[k]] = 1 }
    { s = $0; gsub(/^ +| +$/, "", s) } s == "" || !(s in drop)' \
    "${cfg}" >"${copy}/${cfg}"
  absent=""
  for w in ${without}; do
    grep -E -q "^ *${w} *$" "${cfg}" || absent+=" ${w}"
  done
  if [[ -n "${absent}" ]]; then
    echo "mutant ${name}: ${cfg} has no${absent} to go without; ${m}"
    rm -rf "${copy}"
    return 1
  fi
  # TLC writes into the world's own room, which the verdict reads; then its
  # output goes to the check's own folder.
  # A temporary folder of its own: TLC unpacks its standard modules there
  # under their names, and two at once tore each other's apart (task 142).
  mkdir -p "${copy}/tmp"
  (cd "${copy}" && java -XX:+UseParallelGC -Djava.io.tmpdir="${copy}/tmp" \
    ${MODEL_HEAP:+"-Xmx${MODEL_HEAP}"} -cp "${JAR}" tlc2.TLC \
    -config "${cfg}" -workers 1 -deadlock -metadir "${copy}/states" \
    "${root}") >"${copy}/tlc.out" 2>&1
  found=0
  grep -E -q "^Error: (Invariant|Action property) ${want} is violated" "${copy}/tlc.out" && found=1
  if ((found)); then
    mv -f "${copy}/tlc.out" "${out}"
    rm -rf "${copy}"
    echo "mutant ${name}: ${want} violated"
    return 0
  fi
  echo "mutant ${name}: expected ${want} to be violated; found: $(grep -E -m1 '^Error: ' "${copy}/tlc.out" || echo nothing); full output: ${out}"
  mv -f "${copy}/tlc.out" "${out}"
  rm -rf "${copy}"
  return 1
}

# Checks mutants/<name>; 0 when TLC names its property.
check_world() {
  check_mutant "${1#mutants/}"
}

# What a mutant reads of its own, a file a line: its .mutant, its world's
# .cfg and root module, and the module it changes, which check_mutant reads
# itself whatever the root names.
world_inputs() {
  local model root cfg
  read -r model root cfg <<<"$(mutant_model "${1#mutants/}")"
  printf '%s\n' "${root}" "${cfg}" "$1.mutant" "${model}"
  # A stages mutant reads its world from its file, here and again in the
  # copy it runs on: with every small world in its fingerprint, the world
  # it ran in is there whichever "world:" each reading met (the review of
  # task 143).
  [[ "${model}" == TrackerStages.tla ]] && printf '%s.cfg\n' "${SMALL_STAGES[@]}"
  return 0
}
