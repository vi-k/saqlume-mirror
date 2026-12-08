#!/bin/bash
# Puts a verified Saqlume.app into a disk image the owner can hand to someone.
#
# The layout is fixed rather than pretty: the app and a symlink to /Applications,
# nothing else. Two runs over the same input stage the same tree — built from
# scratch, with the timestamps a DMG would otherwise inherit pinned. The image
# itself is not byte-identical between runs: hdiutil stamps each one, and that
# is why the sha256 is printed rather than assumed.
#
# Usage: scripts/package_dmg.sh <Saqlume.app> <output.dmg>
#
# Notarization happens only when the credentials are handed over explicitly:
#
#   SAQLUME_NOTARY_PROFILE=<keychain profile> scripts/package_dmg.sh app dmg
#
# Without that variable the image is built and the script says, in its last line,
# that the image is unsigned by Apple and will warn on another machine. It does
# not look for credentials anywhere else: a release must be a decision, not a
# side effect of whatever happens to be in the keychain.
set -uo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: scripts/package_dmg.sh <Saqlume.app> <output.dmg>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1%/}"
OUTPUT="$2"
VOLUME_NAME="Saqlume"
# Pinned so two runs of the same input differ in nothing a diff would show.
SOURCE_DATE="${SOURCE_DATE_EPOCH:-1700000000}"

[[ -d "${APP}" ]] || { echo "no bundle at ${APP}" >&2; exit 1; }
[[ "${OUTPUT}" == *.dmg ]] || { echo "the output should be a .dmg: ${OUTPUT}" >&2; exit 2; }

step() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }

step "verifying the bundle first"
# Packaging an unverified bundle is how a broken artifact reaches someone. The
# release requirements are the ones that matter here, so this is not the lenient
# mode.
if ! "${ROOT}/scripts/verify_bundle.sh" "${APP}" --release; then
  echo "refusing to package a bundle that does not pass release verification" >&2
  exit 1
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT

step "staging"
ditto "${APP}" "${STAGING}/$(basename "${APP}")"
ln -s /Applications "${STAGING}/Applications"
# A DMG records what it finds, mtimes included. Pinning them keeps the staged
# tree identical between runs; the image around it still differs.
find "${STAGING}" -exec touch -h -t "$(date -r "${SOURCE_DATE}" +%Y%m%d%H%M.%S)" {} +
printf '  %s\n' "$(basename "${APP}")" "Applications -> /Applications"

step "creating ${OUTPUT}"
rm -f "${OUTPUT}"
hdiutil create \
  -volname "${VOLUME_NAME}" \
  -srcfolder "${STAGING}" \
  -fs HFS+ \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  "${OUTPUT}" >/dev/null || { echo "hdiutil could not create the image" >&2; exit 1; }

SIZE="$(du -h "${OUTPUT}" | cut -f1 | tr -d ' ')"
DIGEST="$(shasum -a 256 "${OUTPUT}" | cut -d' ' -f1)"
printf '  %s, %s\n  sha256 %s\n' "${OUTPUT}" "${SIZE}" "${DIGEST}"

if [[ -z "${SAQLUME_NOTARY_PROFILE:-}" ]]; then
  printf '\n\033[33mnot notarized\033[0m: SAQLUME_NOTARY_PROFILE was not set.\n'
  printf 'The image installs, and on any machine but this one Gatekeeper will\n'
  printf 'refuse it until it is notarized and stapled.\n'
  exit 0
fi

step "notarizing as ${SAQLUME_NOTARY_PROFILE}"
if ! xcrun notarytool submit "${OUTPUT}" \
  --keychain-profile "${SAQLUME_NOTARY_PROFILE}" \
  --wait; then
  echo "notarization failed; the image is on disk but must not be distributed" >&2
  exit 1
fi

step "stapling"
if ! xcrun stapler staple "${OUTPUT}"; then
  echo "stapling failed; without it the image needs the network to open" >&2
  exit 1
fi

# Read back rather than trust: the staple is what an offline machine reads.
if xcrun stapler validate "${OUTPUT}" >/dev/null 2>&1; then
  printf '\n\033[32mnotarized and stapled\033[0m: %s\n' "${OUTPUT}"
else
  echo "the staple does not read back; do not distribute this image" >&2
  exit 1
fi
