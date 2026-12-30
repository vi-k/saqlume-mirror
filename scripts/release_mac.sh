#!/bin/bash
# Builds the release of saqlume for Mac: signed with the Developer ID, notarized
# by Apple, in a disk image a stranger opens with a double click (task 634).
#
# Usage: SAQLUME_NOTARY_PROFILE=<keychain profile> scripts/release_mac.sh <output.dmg>
#
# The identity is given to this one build and written nowhere:
# Signing.local.xcconfig, by which the app of every day is signed, stays as it
# is, and with it that app's permissions and keychain. The version is pubspec's;
# raising it is the release's work and comes before this.
#
# The profile is made once: xcrun notarytool store-credentials <profile>.
#
# Exit codes: 0 the image is there; 1 something refused, said on stderr, and
# there is no image; 2 bad usage.
set -uo pipefail

if [[ $# -ne 1 || "$1" != *.dmg ]]; then
  echo "usage: SAQLUME_NOTARY_PROFILE=<profile> scripts/release_mac.sh <output.dmg>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="$1"
[[ "${OUTPUT}" == /* ]] || OUTPUT="${PWD}/${OUTPUT}"

die() { echo "release_mac: $1" >&2; exit 1; }

# Everything that can refuse does so before the build, which takes ten minutes.
[[ ! -e "${OUTPUT}" ]] || die "${OUTPUT} is there already; an image given out is never replaced"
[[ -d "$(dirname "${OUTPUT}")" ]] || die "no folder for ${OUTPUT}"
CHANGES="$(git -C "${ROOT}" status --porcelain)" || die "git does not answer in ${ROOT}"
[[ -z "${CHANGES}" ]] || die "the tree has edits; a release is built from a commit:
${CHANGES}"
[[ -n "${SAQLUME_NOTARY_PROFILE:-}" ]] || die "SAQLUME_NOTARY_PROFILE is not set"
xcrun notarytool history --keychain-profile "${SAQLUME_NOTARY_PROFILE}" >/dev/null \
  || die "Apple's notary does not answer to the profile ${SAQLUME_NOTARY_PROFILE}"

# By its fingerprint: two certificates may share a name, and codesign would
# refuse the name as ambiguous in the middle of the build.
IDENTITIES="$(security find-identity -v -p codesigning | sed -n 's/^ *[0-9]*) \([0-9A-F]*\) "Developer ID Application: .*/\1/p' | sort -u)"
[[ -n "${IDENTITIES}" ]] || die "no valid «Developer ID Application» certificate in the keychain"
[[ "$(wc -l <<<"${IDENTITIES}")" -eq 1 ]] || die "more than one «Developer ID Application» certificate:
${IDENTITIES}"
# The team is the certificate's OU. The code in brackets after a name is the
# team's too for a Developer ID, but a person's own for Apple Development.
TEAM="$(security find-certificate -a -c "Developer ID Application" -Z -p \
  | awk -v want="${IDENTITIES}" '/^SHA-1 hash: /{ours = ($3 == want)} ours && !/^SHA-/' \
  | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
  | sed -n 's/^ *organizationalUnitName *= *//p')"
[[ -n "${TEAM}" ]] || die "the certificate names no team"

cd "${ROOT}" || die "no ${ROOT}"
# Flutter hands every FLUTTER_XCODE_<setting> to xcodebuild as <setting>.
FLUTTER_XCODE_CODE_SIGN_STYLE=Manual \
FLUTTER_XCODE_CODE_SIGN_IDENTITY="${IDENTITIES}" \
FLUTTER_XCODE_DEVELOPMENT_TEAM="${TEAM}" \
FLUTTER_XCODE_OTHER_CODE_SIGN_FLAGS=--timestamp \
FLUTTER_XCODE_CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
FLUTTER_XCODE_SAQLUME_RELEASE_ENTITLEMENTS=Runner/DeveloperID.entitlements \
  flutter build macos --release || die "the build failed"

"${ROOT}/scripts/package_dmg.sh" build/macos/Build/Products/Release/saqlume.app "${OUTPUT}"
