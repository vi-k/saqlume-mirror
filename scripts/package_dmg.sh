#!/bin/bash
# Has Apple notarize a signed Saqlume.app and puts it into the disk image people
# download (task 634).
#
# Usage: SAQLUME_NOTARY_PROFILE=<keychain profile> \
#          scripts/package_dmg.sh <Saqlume.app> <output.dmg>
#
# scripts/release_mac.sh builds the app and calls this one. The image holds the
# app and a link to /Applications, nothing else.
#
# Apple is asked twice. The ticket for the app has to be stapled into it before
# the image closes over it: once dragged out, the app opens without a network
# only by a ticket of its own. The image then gets its own.
#
# <output.dmg> appears last, by one rename, once everything above it held. A
# refusal leaves nothing behind that could be handed to someone by mistake.
#
# Exit codes: 0 the image is there, notarized and stapled; 1 something refused,
# said on stderr, and there is no image; 2 bad usage.
set -uo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: SAQLUME_NOTARY_PROFILE=<profile> scripts/package_dmg.sh <Saqlume.app> <output.dmg>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1%/}"
OUTPUT="$2"
# How long Apple may take over one submission. Minutes, as a rule.
PATIENCE="1h"

die() { echo "package_dmg: $1" >&2; exit "${2:-1}"; }
step() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }

[[ "${OUTPUT}" == *.dmg ]] || die "the output should be a .dmg: ${OUTPUT}" 2
[[ -d "${APP}" ]] || die "no bundle at ${APP}"
[[ -d "$(dirname "${OUTPUT}")" ]] || die "no folder for ${OUTPUT}"
[[ ! -e "${OUTPUT}" ]] || die "${OUTPUT} is there already; an image given out is never replaced"
# Never looked for elsewhere: a release is a decision, not a side effect of
# whatever happens to be in the keychain.
[[ -n "${SAQLUME_NOTARY_PROFILE:-}" ]] \
  || die "SAQLUME_NOTARY_PROFILE is not set; without Apple's word there is no image"

# Beside the output, so that the last rename stays on one volume.
WORK="$(mktemp -d "$(dirname "${OUTPUT}")/.saqlume-dmg.XXXXXX")" || die "no room beside ${OUTPUT}"
trap 'rm -rf "${WORK}"' EXIT

# Submits $1 and waits for Apple's word. A refusal prints Apple's own log: it
# names the file and what is wrong with it.
notarize() {
  local answer id status
  answer="$(xcrun notarytool submit "$1" \
    --keychain-profile "${SAQLUME_NOTARY_PROFILE}" \
    --wait --timeout "${PATIENCE}" --output-format json)"
  id="$(plutil -extract id raw -o - - <<<"${answer}" 2>/dev/null)" || id=""
  status="$(plutil -extract status raw -o - - <<<"${answer}" 2>/dev/null)" || status=""
  if [[ "${status}" == "Accepted" ]]; then
    printf '  accepted, submission %s\n' "${id}"
    return 0
  fi
  echo "package_dmg: Apple did not accept $(basename "$1"): ${status:-no answer}, submission ${id:-unknown}" >&2
  if [[ -n "${id}" && ( "${status}" == "Invalid" || "${status}" == "Rejected" ) ]]; then
    xcrun notarytool log "${id}" --keychain-profile "${SAQLUME_NOTARY_PROFILE}" >&2
  elif [[ -n "${answer}" ]]; then
    printf '%s\n' "${answer}" >&2
  fi
  return 1
}

staple() {
  xcrun stapler staple "$1" >/dev/null || die "Apple's ticket could not be stapled to $(basename "$1")"
  # Read back rather than trust: the ticket is what a Mac offline reads.
  xcrun stapler validate "$1" >/dev/null || die "the ticket in $(basename "$1") does not read back"
  printf '  stapled\n'
}

step "verifying the signed bundle"
"${ROOT}/scripts/verify_bundle.sh" "${APP}" --signed || die "the bundle is not fit for Apple"

step "the READMEs name this version"
# The app carries them as its help and says near the top of each which version
# it describes. Nothing bumped that line with the version, and 0.4.1 and 0.5.0
# went out saying `0.4.0`.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist" 2>/dev/null)"
[[ -n "${VERSION}" ]] || die "no CFBundleShortVersionString in ${APP}"
for pair in "README.md:version" "README.ru.md:версия"; do
  note="${pair%%:*}"
  grep -qF "${pair#*:} \`${VERSION}\`." "${APP}/Contents/Resources/help/${note}" \
    || die "${note} in the bundle does not say ${pair#*:} \`${VERSION}\`"
  printf '  %s: %s\n' "${note}" "${VERSION}"
done

STAGE="${WORK}/image"
COPY="${STAGE}/$(basename "${APP}")"
mkdir "${STAGE}"
ditto "${APP}" "${COPY}" || die "could not copy ${APP}"

step "Apple on the app"
ditto -c -k --keepParent "${COPY}" "${WORK}/app.zip" || die "could not pack the app for Apple"
notarize "${WORK}/app.zip" || exit 1
staple "${COPY}"
"${ROOT}/scripts/verify_bundle.sh" "${COPY}" --release || die "the notarized bundle does not verify"

step "the image"
ln -s /Applications "${STAGE}/Applications"
IMAGE="${WORK}/image.dmg"
hdiutil create -volname "Saqlume" -srcfolder "${STAGE}" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 "${IMAGE}" >/dev/null \
  || die "hdiutil could not create the image"
# Whoever signed the app signs the image: the certificate by its name, read out
# of the app.
SIGNER="$(codesign -dv --verbose=4 "${COPY}" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
codesign --sign "${SIGNER}" --timestamp "${IMAGE}" || die "the image could not be signed"

step "Apple on the image"
notarize "${IMAGE}" || exit 1
staple "${IMAGE}"
spctl --assess --type open --context context:primary-signature "${IMAGE}" \
  || die "Gatekeeper rejects the image"

# -n: a name taken while Apple was thinking stays as it is. mv says nothing of
# it on macOS, so the file still here is what tells.
mv -n "${IMAGE}" "${OUTPUT}"
[[ ! -e "${IMAGE}" ]] || die "${OUTPUT} appeared meanwhile and was left alone"

step "what came out"
printf '  %s, version %s\n' "${OUTPUT}" "${VERSION}"
printf '  size    %s\n' "$(du -h "${OUTPUT}" | cut -f1 | tr -d ' ')"
printf '  sha256  %s\n' "$(shasum -a 256 "${OUTPUT}" | cut -d' ' -f1)"
printf '\n\033[32mnotarized and stapled\033[0m, ready to be given out\n'
