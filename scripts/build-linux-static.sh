#!/bin/bash
# The helper for Linux as one static binary (task 109): saqlume-helper, built
# with Swift's Static Linux SDK against musl, needing nothing on the machine
# it runs on. The other roles are links to it, by name (see ProgramRole):
# saqlume-hook, saqlume-mcp, saqlume-run, saqlume-run-routine and
# saqlume-run-periodic, its name before task 393.
#
# Runs on Linux x86_64. What it downloads is pinned and checked before use,
# on every run, from the cache too:
#   - the swift.org toolchain, by its gpg signature and the fingerprint of
#     «Swift 6.x Release Signing Key» (Fedora's own swift cannot link with
#     the SDK); skipped when SWIFT_TOOLCHAIN names one;
#   - the Static Linux SDK, by its sha256;
#   - musl builds of sqlite and zlib, Alpine packages by their sha256.
# Alpine replaces a package when it ships a fix, and the old file leaves its
# mirror: a refused download names the package to pin anew.
#
# Usage: scripts/build-linux-static.sh [<output folder>]
#   Output (default native/.build/linux-static): saqlume-helper, stripped,
#   and the four links beside it.
#   SWIFT_TOOLCHAIN   a swift.org 6.3.2 toolchain's root (the folder with
#                     usr/bin/swift); CI's swift image passes /.
#   SAQLUME_STATIC_CACHE  where downloads are kept (default
#                     ~/.cache/saqlume-static).
# Exit codes: 0 built and checked; 1 a download, a check or the build
# failed, said on stderr; 2 not Linux x86_64.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-${ROOT}/native/.build/linux-static}"
CACHE="${SAQLUME_STATIC_CACHE:-${HOME}/.cache/saqlume-static}"

SWIFT_VERSION="6.3.2"
SIGNING_KEY="52BB7E3DE28A71BE22EC05FFEF80A866B47A981F"
SDK_NAME="swift-${SWIFT_VERSION}-RELEASE_static-linux-0.1.0"
SDK_URL="https://download.swift.org/swift-${SWIFT_VERSION}-release/static-sdk/swift-${SWIFT_VERSION}-RELEASE/${SDK_NAME}.artifactbundle.tar.gz"
SDK_SHA256="3fd798bef6f4408f1ea5a6f94ce4d4052830c4326ab85ebc04f983f01b3da407"
ALPINE="https://dl-cdn.alpinelinux.org/alpine/v3.25/main/x86_64"
ALPINE_PACKAGES=(
  "sqlite-static-3.54.1-r1 71a81bbbe58516f5d1eed6d064b08afc508a5cae77232e12e20c0d644d5dd04a"
  "sqlite-dev-3.54.1-r1 d9ed3f152d1317bc56c6711e501fc10d31007dba4f3666a183ebbe51803c24da"
  "zlib-static-1.4-r0 067332c12215abcb6c9aa4ff868e71ca39cfbd068543e8344a08dde3e7247a0a"
  "zlib-dev-1.4-r0 b970ed0aa0473cc5e1a73d6a9d79580704a5f646b0777e8764f0b2f0c633e860"
)
ROLES=(saqlume-hook saqlume-mcp saqlume-run saqlume-run-routine saqlume-run-periodic)

say() { echo "build-linux-static: $*" >&2; }
die() { say "$*"; exit 1; }

[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || { say "runs on Linux x86_64"; exit 2; }
mkdir -p "${CACHE}"

# fetch <url> <file>: into the cache unless it is there already.
fetch() {
  [[ -s "${CACHE}/$2" ]] && return 0
  curl -fsSL --retry 3 -o "${CACHE}/$2.part" "$1" || die "could not download $1"
  mv "${CACHE}/$2.part" "${CACHE}/$2"
}

# sha256 <file> <expected>
sha256() {
  local got
  got="$(sha256sum "${CACHE}/$1" | cut -d' ' -f1)"
  [[ "${got}" == "$2" ]] || die "$1: sha256 ${got}, pinned $2; remove it from ${CACHE} to download again"
}

# The toolchain.
if [[ -n "${SWIFT_TOOLCHAIN:-}" ]]; then
  SWIFT="${SWIFT_TOOLCHAIN%/}/usr/bin/swift"
else
  . /etc/os-release
  case "${ID}:${VERSION_ID:-}" in
    fedora:*) platform=fedora41; dir=fedora41 ;;
    ubuntu:24.04) platform=ubuntu24.04; dir=ubuntu2404 ;;
    *) die "no pinned toolchain for ${ID} ${VERSION_ID:-}; set SWIFT_TOOLCHAIN" ;;
  esac
  archive="swift-${SWIFT_VERSION}-RELEASE-${platform}.tar.gz"
  url="https://download.swift.org/swift-${SWIFT_VERSION}-release/${dir}/swift-${SWIFT_VERSION}-RELEASE/${archive}"
  fetch "${url}" "${archive}"
  fetch "${url}.sig" "${archive}.sig"
  keys="${CACHE}/gnupg"
  mkdir -p -m 700 "${keys}"
  if ! gpg --homedir "${keys}" --list-keys "${SIGNING_KEY}" >/dev/null 2>&1; then
    fetch "https://swift.org/keys/all-keys.asc" all-keys.asc
    gpg --homedir "${keys}" --import "${CACHE}/all-keys.asc" 2>/dev/null || die "could not import swift.org's keys"
  fi
  status="$(gpg --homedir "${keys}" --status-fd 1 --verify "${CACHE}/${archive}.sig" "${CACHE}/${archive}" 2>/dev/null || true)"
  grep -q "^\[GNUPG:\] VALIDSIG ${SIGNING_KEY} " <<<"${status}" \
    || grep -q "^\[GNUPG:\] VALIDSIG .* ${SIGNING_KEY}\$" <<<"${status}" \
    || die "${archive}: no good signature by ${SIGNING_KEY}"
  toolchain="${CACHE}/toolchain-${SWIFT_VERSION}-${platform}"
  if [[ ! -x "${toolchain}/usr/bin/swift" ]]; then
    rm -rf "${toolchain}" && mkdir -p "${toolchain}"
    tar -xzf "${CACHE}/${archive}" -C "${toolchain}" --strip-components=1
  fi
  SWIFT="${toolchain}/usr/bin/swift"
fi
"${SWIFT}" --version 2>&1 | grep -q "swift-${SWIFT_VERSION}-RELEASE" || die "${SWIFT} is not Swift ${SWIFT_VERSION}"

# The SDK.
fetch "${SDK_URL}" "${SDK_NAME}.artifactbundle.tar.gz"
sha256 "${SDK_NAME}.artifactbundle.tar.gz" "${SDK_SHA256}"
if ! "${SWIFT}" sdk list 2>/dev/null | grep -qx "${SDK_NAME}"; then
  "${SWIFT}" sdk install "${CACHE}/${SDK_NAME}.artifactbundle.tar.gz" --checksum "${SDK_SHA256}" \
    || die "could not install ${SDK_NAME}"
fi

# sqlite and zlib for musl.
musl="${CACHE}/musl"
rm -rf "${musl}" && mkdir -p "${musl}"
for entry in "${ALPINE_PACKAGES[@]}"; do
  read -r package sum <<<"${entry}"
  fetch "${ALPINE}/${package}.apk" "${package}.apk"
  sha256 "${package}.apk" "${sum}"
  tar -xzf "${CACHE}/${package}.apk" -C "${musl}" usr 2>/dev/null || die "${package}.apk: not an archive"
done
# SwiftPM reads sqlite3.pc and zlib.pc wherever it finds them. Ubuntu's
# zlib.pc says -L/usr/lib/x86_64-linux-gnu, and that folder's libc.a and
# libcurl.a, built for glibc, came before the SDK's: the link failed. The
# packages' own files go first, and name the packages' own folder.
for pc in "${musl}"/usr/lib/pkgconfig/*.pc; do
  # Not sed: the cache's path may hold what sed reads as its own.
  { echo "prefix=${musl}/usr"; grep -v '^prefix=' "${pc}"; } >"${pc}.new"
  mv "${pc}.new" "${pc}"
done
export PKG_CONFIG_PATH="${musl}/usr/lib/pkgconfig"

# The build. The version is the app's, before its build number: `0.5.0` of
# `version: 0.5.0+6` (task 110). Linux has no bundle to read it from.
version="$(sed -n 's/^version:[[:space:]]*\([0-9][0-9.]*\).*/\1/p' "${ROOT}/pubspec.yaml")"
[[ -n "${version}" ]] || die "no version in pubspec.yaml"
cd "${ROOT}/native"
"${SWIFT}" build -c release --swift-sdk x86_64-swift-linux-musl --product saqlume-helper \
  -Xcc -I"${musl}/usr/include" -Xcc -DSAQLUME_VERSION="\"${version}\"" -Xlinker -L"${musl}/usr/lib" \
  || die "the build failed"
bin="$("${SWIFT}" build -c release --swift-sdk x86_64-swift-linux-musl --show-bin-path)"

mkdir -p "${OUT}"
rm -f "${OUT}/saqlume-helper" "${ROLES[@]/#/${OUT}/}"
cp "${bin}/saqlume-helper" "${OUT}/saqlume-helper"
strip "${OUT}/saqlume-helper"
for role in "${ROLES[@]}"; do ln -s saqlume-helper "${OUT}/${role}"; done

# Static: no interpreter, no library to find.
headers="$(readelf -lW "${OUT}/saqlume-helper")"
dynamic="$(readelf -dW "${OUT}/saqlume-helper")"
! grep -q "INTERP" <<<"${headers}" || die "saqlume-helper names an interpreter: not static"
! grep -q "(NEEDED)" <<<"${dynamic}" || die "saqlume-helper needs a shared library: not static"

say "$(du -h "${OUT}/saqlume-helper" | cut -f1) ${OUT}/saqlume-helper, links: ${ROLES[*]}"
