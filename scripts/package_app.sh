#!/bin/bash
# Puts a verified Saqlume.app into a zip the owner can hand to someone.
#
# The companion to package_dmg.sh, for the case that script refuses: no
# Developer ID. A disk image is how a signed and notarized Saqlume travels, and
# package_dmg.sh will not build one out of a bundle that fails release
# verification — rightly, because a DMG says «installer» and this is not one.
# A zip says what this is: a build, handed over directly, that the receiver has
# to let past Gatekeeper themselves.
#
# Usage: scripts/package_app.sh <Saqlume.app> <output.zip>
#
# `ditto` rather than `zip`: it is the archiver that carries a bundle's symlinks
# and its signature through unchanged. A zip built any other way arrives as a
# bundle whose signature no longer verifies, and that is a Gatekeeper refusal
# nobody can talk their way past.
set -uo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: scripts/package_app.sh <Saqlume.app> <output.zip>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1%/}"
OUTPUT="$2"

[[ -d "${APP}" ]] || { echo "no bundle at ${APP}" >&2; exit 1; }
[[ "${OUTPUT}" == *.zip ]] || { echo "the output should be a .zip: ${OUTPUT}" >&2; exit 2; }

step() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }

step "refusing a debug build"
# A debug bundle carries the JIT dylib and the preview dylib and runs the
# interpreter. It is the build the owner's own machine runs all day and the one
# most likely to be sitting in the build directory, which is exactly why this
# asks: handing it over would ship a slower Saqlume that also cannot be signed
# for anyone else.
if [[ -e "${APP}/Contents/MacOS/saqlume.debug.dylib" || -e "${APP}/Contents/MacOS/__preview.dylib" ]]; then
  echo "this is a debug bundle; build with flutter build macos --release" >&2
  exit 1
fi
printf '  release layout\n'

step "verifying the bundle"
# The lenient mode on purpose. The release requirements cannot be met without a
# Developer ID, and this script exists for exactly that case — but everything
# else the verification asks is still asked, and a hard failure still stops it.
if ! "${ROOT}/scripts/verify_bundle.sh" "${APP}"; then
  echo "refusing to package a bundle that does not verify" >&2
  exit 1
fi

step "the READMEs name this version"
# Each README says near its top which version it describes. Nothing bumped
# that line with the version, and 0.4.1 and 0.5.0 went out saying `0.4.0`:
# the receiver reads the archive's own README and is told a different number
# than the app shows. The version asked is the bundle's, the one that ships.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist" 2>/dev/null)"
[[ -n "${VERSION}" ]] || { echo "no CFBundleShortVersionString in ${APP}" >&2; exit 1; }
for pair in "README.md:version" "README.ru.md:версия"; do
  note="${pair%%:*}"
  word="${pair#*:}"
  if ! grep -qF "${word} \`${VERSION}\`." "${ROOT}/${note}"; then
    echo "${note} does not say ${word} \`${VERSION}\`: bring its version line up to the bundle" >&2
    exit 1
  fi
  printf '  %s: %s\n' "${note}" "${VERSION}"
done

step "staging"
# The application and both READMEs together, under one folder named after
# the archive. What the receiver gets is everything he needs and nothing about
# building it: how to build, package and release is in docs/, which does not
# travel.
STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT
FOLDER="${STAGING}/$(basename "${OUTPUT}" .zip)"
mkdir -p "${FOLDER}"
ditto "${APP}" "${FOLDER}/$(basename "${APP}")"
for note in README.md README.ru.md; do
  if [[ ! -f "${ROOT}/${note}" ]]; then
    echo "missing ${note}: the receiver would get no instructions" >&2
    exit 1
  fi
  cp "${ROOT}/${note}" "${FOLDER}/${note}"
  printf '  %s\n' "${note}"
done
printf '  %s\n' "$(basename "${APP}")"

step "archiving"
rm -f "${OUTPUT}"
if ! ditto -c -k --sequesterRsrc --keepParent "${FOLDER}" "${OUTPUT}"; then
  echo "ditto could not write ${OUTPUT}" >&2
  exit 1
fi
printf '  %s -> %s\n' "$(basename "${FOLDER}")" "${OUTPUT}"

step "what came out"
SIZE="$(du -h "${OUTPUT}" | cut -f1 | tr -d ' ')"
SHA="$(shasum -a 256 "${OUTPUT}" | cut -d' ' -f1)"
printf '  size    %s\n' "${SIZE}"
printf '  sha256  %s\n' "${SHA}"

# The bundle's own name, not a prettier one: the receiver types these paths.
APP_NAME="$(basename "${APP}")"
printf '\n\033[33mUnsigned by Apple.\033[0m Whoever receives this has to do three things:\n'
printf '  1. Unpack the archive and move %s to /Applications.\n' "${APP_NAME}"
printf '  2. Clear the quarantine flag the download put on it:\n'
printf '       xattr -dr com.apple.quarantine /Applications/%s\n' "${APP_NAME}"
printf '     Without this macOS refuses to open it, and on recent versions the\n'
printf '     right-click-Open way around that is gone.\n'
printf '  3. Open it and allow the background item macOS asks about. saqlume\n'
printf '     registers its helper itself; allowing it is the part only a\n'
printf '     person can do, and nothing is watched until it is done.\n'
printf '\nAll three are said again, in English and Russian, in the READMEs beside the app.\n'
