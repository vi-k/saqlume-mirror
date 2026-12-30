#!/bin/bash
set -euo pipefail

PROJECT_ROOT="${SRCROOT}/.."
CONTENTS_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}"
case "${CONFIGURATION}" in
  Debug*) CONFIGURATION_LOWER="debug" ;;
  *) CONFIGURATION_LOWER="release" ;;
esac
# What the helper and the hook carry is what the app carries, and Xcode says
# what that is in ARCHS. A release app is universal and its helper used to be
# arm64 alone: on an Intel Mac the window would open and nothing would be
# watched, because neither the helper nor the hook could run. Debug stays on the
# one architecture being built, because the loop it belongs to is the local one.
BUILD_ARCHS=()
if [[ "${CONFIGURATION_LOWER}" == "release" ]]; then
  read -r -a BUILD_ARCHS <<<"${ARCHS:-arm64}"
else
  NATIVE_ARCH="${CURRENT_ARCH:-}"
  if [[ -z "${NATIVE_ARCH}" || "${NATIVE_ARCH}" == "undefined_arch" ]]; then
    NATIVE_ARCH="${ARCHS%% *}"
  fi
  BUILD_ARCHS=("${NATIVE_ARCH}")
fi

ARCH_FLAGS=()
for arch in "${BUILD_ARCHS[@]}"; do
  ARCH_FLAGS+=(--arch "${arch}")
done

SWIFT_BUILD=(
  /usr/bin/xcrun swift build
  --package-path "${PROJECT_ROOT}/native"
  --configuration "${CONFIGURATION_LOWER}"
  "${ARCH_FLAGS[@]}"
)
"${SWIFT_BUILD[@]}"

BIN_DIR="$("${SWIFT_BUILD[@]}" --show-bin-path)"

/usr/bin/install -d -m 755 "${CONTENTS_DIR}/MacOS"
/usr/bin/install -d -m 755 "${CONTENTS_DIR}/Resources/bin"
/usr/bin/install -d -m 755 "${CONTENTS_DIR}/Library/LaunchAgents"
/usr/bin/install -m 755 "${BIN_DIR}/SaqlumeHelper" "${CONTENTS_DIR}/MacOS/SaqlumeHelper"
/usr/bin/install -m 755 "${BIN_DIR}/saqlume-hook" "${CONTENTS_DIR}/Resources/bin/saqlume-hook"
/usr/bin/install -m 755 "${BIN_DIR}/saqlume-mcp" "${CONTENTS_DIR}/Resources/bin/saqlume-mcp"
# The load desk's wrapper (task 148): the helper publishes it beside the MCP
# server, where scripts find it at a path no rebuild moves.
/usr/bin/install -m 755 "${BIN_DIR}/saqlume-run" "${CONTENTS_DIR}/Resources/bin/saqlume-run"
/usr/bin/install -m 644 "${SRCROOT}/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist" "${CONTENTS_DIR}/Library/LaunchAgents/com.saqlume.Saqlume.helper.plist"
# The receiver's archive holds the app and three READMEs and no `scripts/`, so
# the one thing he has to run by hand travels inside the app. Text, not Mach-O:
# nothing to sign, like the LaunchAgent plist beside it.
/usr/bin/install -m 755 "${SRCROOT}/../scripts/install-lid-grant.sh" "${CONTENTS_DIR}/Resources/install-lid-grant.sh"
# «Tools → Claude and Codex Versions…» runs it in a terminal of the window, and
# the skill whats-new runs the same copy: one script, wherever the app is.
/usr/bin/install -m 755 "${SRCROOT}/../scripts/agent-versions.sh" "${CONTENTS_DIR}/Resources/agent-versions.sh"
# The help on saqlume an agent answers by (task 624): the helper cuts it into
# topics and reads it from here.
/usr/bin/install -d -m 755 "${CONTENTS_DIR}/Resources/help"
/usr/bin/install -m 644 "${SRCROOT}/../README.md" "${SRCROOT}/../README.ru.md" "${CONTENTS_DIR}/Resources/help/"

chmod 755 "${CONTENTS_DIR}/MacOS/SaqlumeHelper" "${CONTENTS_DIR}/Resources/bin/saqlume-hook" \
  "${CONTENTS_DIR}/Resources/bin/saqlume-mcp" "${CONTENTS_DIR}/Resources/bin/saqlume-run"

# Signed here because a universal binary arrives unsigned. The linker leaves an
# ad-hoc signature on a single-architecture build, and `lipo` does not carry one
# over — so the first universal release build stopped at Xcode's own signing
# with «code object is not signed at all» over the helper. Whatever identity the
# build is using is the one used here, and the hardened runtime follows the
# build's own setting, so a Developer ID build needs nothing added.
CODESIGN_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-${CODE_SIGN_IDENTITY:--}}"
CODESIGN_FLAGS=(--force --sign "${CODESIGN_IDENTITY}")
if [[ "${ENABLE_HARDENED_RUNTIME:-NO}" == "YES" ]]; then
  CODESIGN_FLAGS+=(--options runtime)
fi
/usr/bin/codesign "${CODESIGN_FLAGS[@]}" "${CONTENTS_DIR}/MacOS/SaqlumeHelper"
/usr/bin/codesign "${CODESIGN_FLAGS[@]}" "${CONTENTS_DIR}/Resources/bin/saqlume-hook"
/usr/bin/codesign "${CODESIGN_FLAGS[@]}" "${CONTENTS_DIR}/Resources/bin/saqlume-mcp"
/usr/bin/codesign "${CODESIGN_FLAGS[@]}" "${CONTENTS_DIR}/Resources/bin/saqlume-run"
