#!/bin/bash
# Builds Saqlume for Linux and puts it into a tar.gz the owner can hand to
# someone (task 114): the Linux companion to release_mac.sh.
#
# One command from a clean tree: it builds the static helper and the window,
# checks what came out and packs it. The helper is built anew every time:
# CMake puts into the bundle whatever lies in native/.build/linux-static, and
# a helper left from an earlier build would ship beside a newer window.
#
# Usage: scripts/package_linux.sh [--bundle <bundle>] [<output.tar.gz>]
#   Output (default build/Saqlume-linux-x86_64.tar.gz): one folder, saqlume/,
#   with the bundle and the four READMEs. Neither name carries a version: a
#   new release unpacked in the same place keeps the path the helper's
#   service, the autostart and the menu entry point to, and the site's
#   download link goes to the latest release's file by its name.
#   --bundle <bundle>  check and pack a bundle already built, with no build.
#   SAQLUME_STATIC_CACHE  passed to build-linux-static.sh, where its
#                     downloads are kept.
# Exit codes: 0 packed; 1 a build or a check failed, said on stderr; 2 bad
# usage or not Linux x86_64.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The newest glibc the window may ask for. Every distribution with Plasma 6
# carries 2.39 or newer (Fedora 40, KDE neon on Ubuntu 24.04; Debian 13 has
# 2.41), and the build asked for 2.34 when this was written, on Fedora 45's
# 2.44. The gap catches the day a newer compiler on the build machine pulls
# in a newer symbol; raising the limit is a decision this diff shows.
GLIBC_LIMIT="2.34"

BUNDLE=""
OUTPUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bundle) [[ $# -ge 2 ]] || { echo "--bundle needs a folder" >&2; exit 2; }; BUNDLE="${2%/}"; shift 2 ;;
    -*) echo "usage: scripts/package_linux.sh [--bundle <bundle>] [<output.tar.gz>]" >&2; exit 2 ;;
    *) [[ -z "${OUTPUT}" ]] || { echo "one output only" >&2; exit 2; }; OUTPUT="$1"; shift ;;
  esac
done

[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || {
  echo "runs on Linux x86_64: Flutter builds Linux only there" >&2
  exit 2
}

step() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }
die() { echo "$*" >&2; exit 1; }
# Its words are translated («Nom:» for «Name:» in French), and the checks below
# look for the English ones.
readelf() { LC_ALL=C command readelf "$@"; }

VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9][0-9.]*\).*/\1/p' "${ROOT}/pubspec.yaml")"
[[ -n "${VERSION}" ]] || die "no version in pubspec.yaml"
NAME="Saqlume-linux-x86_64.tar.gz"
OUTPUT="${OUTPUT:-${ROOT}/build/${NAME}}"
[[ "$(basename "${OUTPUT}")" == "${NAME}" ]] || die "the archive is named ${NAME}, the name the download links ask for: not $(basename "${OUTPUT}")"

if [[ -z "${BUNDLE}" ]]; then
  step "building the helper"
  "${ROOT}/scripts/build-linux-static.sh" || die "the helper did not build"
  step "building the window"
  (cd "${ROOT}" && flutter build linux --release) || die "the window did not build"
  BUNDLE="${ROOT}/build/linux/x64/release/bundle"
fi
[[ -x "${BUNDLE}/saqlume" ]] || die "no saqlume program in ${BUNDLE}"

step "refusing a debug build"
# A debug bundle runs the interpreter from kernel_blob.bin and has no
# libapp.so: the build the developer's machine runs all day, slower, and the
# one most likely to be in the build folder.
if [[ -e "${BUNDLE}/data/flutter_assets/kernel_blob.bin" || ! -e "${BUNDLE}/lib/libapp.so" ]]; then
  die "this is a debug bundle; build with flutter build linux --release"
fi
printf '  release layout\n'

step "the helper is in it, static"
HELPER="${BUNDLE}/lib/saqlume-helper"
[[ -x "${HELPER}" ]] || die "no lib/saqlume-helper in the bundle: build it with scripts/build-linux-static.sh before flutter build linux"
headers="$(readelf -hlW "${HELPER}" 2>/dev/null)" || die "lib/saqlume-helper is not a program readelf reads"
grep -q "Advanced Micro Devices X86-64" <<<"${headers}" || die "lib/saqlume-helper is not x86-64"
! grep -q "INTERP" <<<"${headers}" || die "lib/saqlume-helper names an interpreter: not static"
printf '  static x86-64\n'

step "the html tabs' program is in it, on the system's Qt WebEngine"
# saqlume-page (task 410) is built where Qt 6 WebEngine's headers are, and
# runs where its libraries are: without them it does not start, and the
# window sends pages to the browser. A bundle without it would never show
# a page in a tab, however the receiver's system is.
PAGE="${BUNDLE}/lib/saqlume-page"
[[ -x "${PAGE}" ]] || die "no lib/saqlume-page in the bundle: install Qt 6 WebEngine's development package (docs/development.md) and build anew"
readelf -dW "${PAGE}" 2>/dev/null | grep -q 'NEEDED.*\[libQt6WebEngineWidgets\.so\.6\]' ||
  die "lib/saqlume-page does not ask for libQt6WebEngineWidgets.so.6"
# Any Qt 6 has the version Qt_6; one with a minor number (Qt_6.12) keeps the
# program from starting on every Qt older than that.
versions="$(readelf -VW "${PAGE}")" || die "readelf cannot read the versions lib/saqlume-page asks for"
newer="$(grep -o 'Name: Qt_6\.[0-9.]*' <<<"${versions}" | sed 's/Name: //' | sort -Vu | tail -1)"
[[ -z "${newer}" ]] || die "lib/saqlume-page asks for ${newer}: it would not start on an older Qt 6 (QT_NO_VERSION_TAGGING in linux/page/CMakeLists.txt)"
printf '  lib/saqlume-page on libQt6WebEngineWidgets.so.6, no minor Qt version asked\n'

step "the help an agent answers by is in it"
for page in README.md README.ru.md README.linux.md README.linux.ru.md; do
  [[ -s "${BUNDLE}/data/help/${page}" ]] || die "no data/help/${page} in the bundle"
done
printf '  data/help with four READMEs\n'

step "glibc no newer than ${GLIBC_LIMIT}"
# What each part asks of the system's glibc: the versions it needs, from
# its .gnu.version_r. The helper is static and asks for none.
newest=""
for part in "${BUNDLE}/saqlume" "${BUNDLE}"/lib/*.so "${PAGE}"; do
  asked="$(readelf -VW "${part}" 2>/dev/null | grep -o 'Name: GLIBC_[0-9.]*' | sed 's/Name: GLIBC_//' | sort -V | tail -1)"
  [[ -n "${asked}" ]] || continue
  if [[ "$(printf '%s\n%s\n' "${asked}" "${GLIBC_LIMIT}" | sort -V | tail -1)" != "${GLIBC_LIMIT}" ]]; then
    die "$(basename "${part}") asks for GLIBC_${asked}, newer than ${GLIBC_LIMIT}: distributions with Plasma 6 may not have it"
  fi
  newest="$(printf '%s\n%s\n' "${asked}" "${newest:-0}" | sort -V | tail -1)"
done
printf '  newest asked: GLIBC_%s\n' "${newest:-none}"

step "one version everywhere"
# The window's, the helper's and the READMEs' must agree with pubspec.yaml's.
# A helper of another version would be installed again at every start of the
# receiver's window, which sees another release and has only this one to
# install.
window="$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' "${BUNDLE}/data/flutter_assets/version.json" 2>/dev/null)"
[[ "${window}" == "${VERSION}" ]] || die "the window is ${window:-of no version}, pubspec.yaml says ${VERSION}"
helper="$("${HELPER}" --version 2>/dev/null)"
[[ "${helper}" == "saqlume-helper ${VERSION}" ]] || die "the helper says «${helper}», the window is ${VERSION}: build both anew"
printf '  window and helper: %s\n' "${VERSION}"
for pair in "README.md:version" "README.ru.md:версия" "README.linux.md:version" "README.linux.ru.md:версия"; do
  note="${pair%%:*}"
  word="${pair#*:}"
  [[ -f "${ROOT}/${note}" ]] || die "missing ${note}: the receiver would get no instructions"
  grep -qF "${word} \`${VERSION}\`." "${ROOT}/${note}" || die "${note} does not say ${word} \`${VERSION}\`: bring its version line up to the bundle"
  printf '  %s: %s\n' "${note}" "${VERSION}"
done

step "staging"
STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT
FOLDER="${STAGING}/saqlume"
cp -a "${BUNDLE}" "${FOLDER}" || die "could not copy the bundle"
for note in README.linux.md README.linux.ru.md README.md README.ru.md; do
  cp "${ROOT}/${note}" "${FOLDER}/${note}"
done
printf '  saqlume/ with the bundle and four READMEs\n'

step "archiving"
# No owner, group or order of the build machine's: what the receiver unpacks
# says nothing about who packed it.
mkdir -p "$(dirname "${OUTPUT}")"
rm -f "${OUTPUT}"
tar --owner=0 --group=0 --numeric-owner --sort=name -czf "${OUTPUT}" -C "${STAGING}" saqlume \
  || die "tar could not write ${OUTPUT}"
printf '  saqlume/ -> %s\n' "${OUTPUT}"

step "what came out"
printf '  size    %s\n' "$(du -h "${OUTPUT}" | cut -f1)"
printf '  sha256  %s\n' "$(sha256sum "${OUTPUT}" | cut -d' ' -f1)"

printf '\nWhoever receives this, on KDE Plasma 6 under Wayland:\n'
printf '  1. Unpack it into ~/Applications (or a folder of their own, not\n'
printf '     ~/.local/share or $XDG_DATA_HOME, where saqlume/ is the data\n'
printf '     folder).\n'
printf '  2. Run saqlume/saqlume once, from Dolphin or a terminal. It installs\n'
printf '     its helper as a service and puts itself into the applications menu.\n'
printf '  3. From then on, start it from the menu.\n'
printf '\nAll three are said again, in English and Russian, in README.linux.md\n'
printf 'and README.linux.ru.md beside the app.\n'
