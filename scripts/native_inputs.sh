#!/bin/bash
# Whether macos/Flutter/NativeInputs.xcfilelist names every file the helper is
# built from, and no file that is gone.
#
# The build phase «Build Native Helper» runs only when a file of that list has
# changed. A new file of native/Sources that is not in it goes through SwiftPM
# and every test, but Xcode does not see it: the bundle keeps the helper of the
# build before, and a show of it shows the code before (task 340, 2026-12-14).
#
# One check for both who need it: `scripts/show.sh` asks before it merges a
# branch, `BundleWiringTests` asks in the full check.
#
# Exit codes: 0 the list is whole; 1 a file is missing from it or it names one
# that is not there, each said on stderr with the line to add or to remove;
# 2 the tree or the list could not be read.
#
# Usage: scripts/native_inputs.sh [<commit>]
# With a commit or a branch, its tree is read, whatever is checked out; with
# none, the files of this copy as they lie, committed or not.
set -euo pipefail
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIST="macos/Flutter/NativeInputs.xcfilelist"
REF="${1:-}"
# What the phase reads beside native/Sources: scripts/build_native.sh copies
# all of them but itself and Package.swift into the bundle.
BESIDE="native/Package.swift
scripts/build_native.sh
scripts/install-lid-grant.sh
scripts/agent-versions.sh
README.md
README.ru.md
macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist"

work="$(mktemp -d "${TMPDIR:-/tmp}/native-inputs.XXXXXXXX")"
trap 'rm -rf "${work}"' EXIT

unreadable() {
  echo "native inputs: cannot read $1" >&2
  exit 2
}

if [[ -n "${REF}" ]]; then
  git -C "${ROOT}" ls-tree -r -z --name-only --full-tree "${REF}" -- \
    >"${work}/tree" 2>/dev/null || unreadable "the tree of ${REF}"
  tr '\0' '\n' <"${work}/tree" | sort >"${work}/there"
  git -C "${ROOT}" show "${REF}:${LIST}" >"${work}/list" 2>/dev/null ||
    unreadable "${LIST} of ${REF}"
else
  cp "${ROOT}/${LIST}" "${work}/list" 2>/dev/null || unreadable "${LIST}"
fi

# «<line>:<path from the repository's root>» of every entry. SRCROOT is macos/;
# an entry written any other way stays as it is, and no such file is there.
awk '{
  sub(/\r$/, ""); gsub(/^[ \t]+|[ \t]+$/, "")
  if ($0 == "" || /^#/) next
  path = $0
  if (index(path, "$(SRCROOT)/../") == 1) path = substr(path, 15)
  else if (index(path, "$(SRCROOT)/") == 1) path = "macos/" substr(path, 12)
  print NR ":" path
}' "${work}/list" >"${work}/entries"
sed 's/^[0-9]*://' "${work}/entries" | sort -u >"${work}/listed"

if [[ -z "${REF}" ]]; then
  {
    (cd "${ROOT}" && find native/Sources -type f ! -name .DS_Store) ||
      unreadable "native/Sources"
    while IFS= read -r path; do
      [[ ! -f "${ROOT}/${path}" ]] || printf '%s\n' "${path}"
    done <"${work}/listed"
  } | sort -u >"${work}/there"
fi

{
  grep '^native/Sources/' "${work}/there" || true
  printf '%s\n' "${BESIDE}"
} | sort -u >"${work}/needed"

comm -23 "${work}/needed" "${work}/listed" >"${work}/missing"
comm -13 "${work}/there" "${work}/listed" >"${work}/gone"
[[ -s "${work}/missing" || -s "${work}/gone" ]] || exit 0

{
  echo "${LIST} does not match the helper's files${REF:+ in ${REF}}:" \
    "Xcode would leave the helper of the build before in the bundle."
  # shellcheck disable=SC2016 # SRCROOT is Xcode's, written as it is
  while IFS= read -r path; do
    echo "missing: ${path}; add to ${LIST} the line"
    if [[ "${path}" == macos/* ]]; then
      printf '  $(SRCROOT)/%s\n' "${path#macos/}"
    else
      printf '  $(SRCROOT)/../%s\n' "${path}"
    fi
  done <"${work}/missing"
  while IFS= read -r path; do
    # The path alone, whatever stands in it: awk's -v would read a backslash.
    while IFS= read -r entry; do
      [[ "${entry#*:}" == "${path}" ]] || continue
      echo "gone: ${path} is not there; remove line ${entry%%:*} of ${LIST}"
    done <"${work}/entries"
  done <"${work}/gone"
} >&2
exit 1
