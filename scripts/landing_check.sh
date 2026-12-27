#!/bin/bash
# The quick check of a landing: `saqlume-run --land` runs it in the branch's
# copy, rebased on `main` already, before it moves `main`.
#
# What the branch changes against `main` is built and analyzed on it: enough to
# see a name that `main` has changed meanwhile, and nothing more. The tests are
# the session's, before the landing. Documents alone need nothing.
#
# A file of the helper missing from macos/Flutter/NativeInputs.xcfilelist is
# red too: Xcode would leave the helper of the build before in the bundle
# (scripts/native_inputs.sh).
#
# A step's output is shown only when it fails: the last lines of a green check
# are shown to the session, and they are for the rules that came with `main`.
# AGENTS.md is named by the landing itself, docs/conventions.md here.
#
# Usage: by `saqlume-run --land`, which gives the commits in
# SAQLUME_LANDING_BASE, _FROM and _TO.
set -euo pipefail

if [[ -z "${SAQLUME_LANDING_FROM:-}" || -z "${SAQLUME_LANDING_TO:-}" ]]; then
  echo "the check of a landing: scripts/land.sh <branch> runs it" >&2
  exit 2
fi
FROM="${SAQLUME_LANDING_FROM}"
TO="${SAQLUME_LANDING_TO}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

log="$(mktemp -t saqlume-landing.XXXXXX)"
trap 'rm -f "${log}"' EXIT

step() {
  echo "checking: $*"
  "$@" >"${log}" 2>&1 && return 0
  tail -30 "${log}"
  # Last: of a long output the landing shows the end.
  echo "red: $*"
  exit 1
}

# Paths no build and no analyzer reads, as in scripts/check_cache.sh.
is_document() {
  case "$1" in
  docs/* | .github/* | .claude/*) return 0 ;;
  */*) return 1 ;;
  *.md) return 0 ;;
  esac
  return 1
}

dart=0
swift=0
while IFS= read -r -d '' path; do
  ! is_document "${path}" || continue
  case "${path}" in
  native/*) swift=1 ;;
  protocol/*) swift=1 dart=1 ;;
  *) dart=1 ;;
  esac
done < <(git diff --name-only -z "${FROM}" "${TO}")

step scripts/native_inputs.sh "${TO}"
if ((dart)); then
  # It writes the localisations too, which git does not keep: without it the
  # analyzer is red for a string a neighbour has just added.
  step flutter pub get
  step flutter analyze
fi
if ((swift)); then
  step swift build --package-path native --build-tests
fi

if ! git diff --quiet "${SAQLUME_LANDING_BASE:-${FROM}}" "${FROM}" -- docs/conventions.md; then
  echo "the rules changed; read them again:"
  echo "  docs/conventions.md"
fi
