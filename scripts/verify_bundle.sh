#!/bin/bash
# Answers one question about a built Saqlume.app: is this the artifact we ship?
#
# The pieces it looks at are the ones that have been wrong before and that no
# test can see, because they are properties of the bundle rather than of the
# code: what the helper's LaunchAgent points at, which architectures the nested
# binaries carry, whether the signature is the owner's or an ad-hoc placeholder,
# and whether anything secret was copied in.
#
# Usage: scripts/verify_bundle.sh <Saqlume.app> [--signed | --release]
#
# Without a flag the script reports rather than judges: a bundle built without
# a Developer ID is ad-hoc signed and has no team, and saying so is the point.
# --signed turns those observations into requirements: everything Apple's
# notary will ask, and everything a stranger's Mac needs, that can be read
# before Apple has answered. --release asks the same and, on top, for Apple's
# ticket in the bundle and Gatekeeper's word: only a notarized and stapled
# bundle passes. The flag is about how strict to be, not about which
# configuration the bundle was built in.
set -uo pipefail

BUNDLE=""
STRICT=0
NOTARIZED=0
for argument in "$@"; do
  case "${argument}" in
    --signed) STRICT=1 ;;
    --release) STRICT=1; NOTARIZED=1 ;;
    -*) echo "unknown option: ${argument}" >&2; exit 2 ;;
    *)
      if [[ -n "${BUNDLE}" ]]; then
        echo "one bundle at a time: ${BUNDLE} and ${argument}" >&2
        exit 2
      fi
      BUNDLE="${argument}"
      ;;
  esac
done

if [[ -z "${BUNDLE}" ]]; then
  echo "usage: scripts/verify_bundle.sh <Saqlume.app> [--signed | --release]" >&2
  exit 2
fi

BUNDLE="${BUNDLE%/}"
FAILED=()
OBSERVED=()

fail() { FAILED+=("$1"); printf '  \033[31m✗\033[0m %s\n' "$1"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$1"; }
note() { OBSERVED+=("$1"); printf '  \033[33m•\033[0m %s\n' "$1"; }
section() { printf '\n\033[1m%s\033[0m\n' "$1"; }

plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null
}

section "bundle"
if [[ ! -d "${BUNDLE}" ]]; then
  echo "no bundle at ${BUNDLE}" >&2
  exit 1
fi
[[ "${BUNDLE}" == *.app ]] || fail "a bundle should be named .app: ${BUNDLE}"
INFO="${BUNDLE}/Contents/Info.plist"
[[ -f "${INFO}" ]] || { echo "no Info.plist in ${BUNDLE}" >&2; exit 1; }
pass "found ${BUNDLE}"

section "identity"
IDENTIFIER="$(plist_value "${INFO}" CFBundleIdentifier)"
EXECUTABLE="$(plist_value "${INFO}" CFBundleExecutable)"
VERSION="$(plist_value "${INFO}" CFBundleShortVersionString)"
MINIMUM="$(plist_value "${INFO}" LSMinimumSystemVersion)"
AGENT_ONLY="$(plist_value "${INFO}" LSUIElement)"

[[ "${IDENTIFIER}" == "com.saqlume.Saqlume" ]] \
  || fail "bundle identifier is '${IDENTIFIER}', not com.saqlume.Saqlume"
[[ -n "${VERSION}" ]] || fail "no CFBundleShortVersionString"
[[ -n "${MINIMUM}" ]] || fail "no LSMinimumSystemVersion"
# The bundle is an accessory: the app turns itself into an ordinary one at
# launch (`AppWindow.activationPolicy`), and the test host, which does not,
# runs without a Dock icon.
[[ "${AGENT_ONLY}" == "true" || "${AGENT_ONLY}" == "1" ]] \
  || fail "LSUIElement is '${AGENT_ONLY}': this build would take a Dock icon"
[[ -n "${FAILED[*]:-}" ]] || pass "com.saqlume.Saqlume ${VERSION}, macOS ${MINIMUM}+, LSUIElement"

section "payload"
MAIN="${BUNDLE}/Contents/MacOS/${EXECUTABLE}"
HELPER="${BUNDLE}/Contents/MacOS/SaqlumeHelper"
HOOK="${BUNDLE}/Contents/Resources/bin/saqlume-hook"
MCP="${BUNDLE}/Contents/Resources/bin/saqlume-mcp"
RUN="${BUNDLE}/Contents/Resources/bin/saqlume-run"
AGENT="${BUNDLE}/Contents/Library/LaunchAgents/com.saqlume.Saqlume.helper.plist"
# Required, not merely observed: the archive carries no scripts/, so a bundle
# without this one promises a closed-lid hold the receiver has no way to make
# firm.
GRANT="${BUNDLE}/Contents/Resources/install-lid-grant.sh"
# Without these an agent asked what saqlume can do has nothing to answer by.
HELP="${BUNDLE}/Contents/Resources/help/README.md"
HELP_RU="${BUNDLE}/Contents/Resources/help/README.ru.md"
for required in "${MAIN}" "${HELPER}" "${HOOK}" "${MCP}" "${RUN}" "${AGENT}" "${GRANT}" \
  "${HELP}" "${HELP_RU}"; do
  if [[ -f "${required}" ]]; then
    pass "${required#"${BUNDLE}"/}"
  else
    fail "missing ${required#"${BUNDLE}"/}"
  fi
done

if [[ -f "${AGENT}" ]]; then
  AGENT_LABEL="$(plist_value "${AGENT}" Label)"
  AGENT_PROGRAM="$(plist_value "${AGENT}" BundleProgram)"
  [[ "${AGENT_LABEL}" == "com.saqlume.Saqlume.helper" ]] \
    || fail "LaunchAgent label is '${AGENT_LABEL}'"
  # Registration hands launchd this path relative to the bundle. A path that
  # points at nothing registers cleanly and then fails to spawn, which is the
  # hardest kind of broken to read.
  if [[ -f "${BUNDLE}/${AGENT_PROGRAM}" ]]; then
    pass "LaunchAgent runs ${AGENT_PROGRAM}"
  else
    fail "LaunchAgent points at ${AGENT_PROGRAM}, which is not in the bundle"
  fi
fi

section "architectures"
MACH_O=()
while IFS= read -r candidate; do
  file --brief "${candidate}" | grep -q "Mach-O" && MACH_O+=("${candidate}")
done < <(find "${BUNDLE}" -type f \( -perm +111 -o -path '*/Contents/Frameworks/*' ! -path '*/Resources/*' \))

if [[ ${#MACH_O[@]} -eq 0 ]]; then
  fail "no Mach-O files in the bundle at all"
fi
# What the app itself carries is the measure for everything beside it. A bundle
# whose app is universal and whose helper is not opens a window on an Intel Mac
# and watches nothing: the helper and the hook are separate programs, and an
# architecture the app has and they lack is a machine where half the product is
# missing. Found exactly that way in the first release build.
APP_ARCHS="$(lipo -archs "${BUNDLE}/Contents/MacOS/saqlume" 2>/dev/null || true)"
for binary in "${MACH_O[@]:-}"; do
  architectures="$(lipo -archs "${binary}" 2>/dev/null)"
  if [[ -z "${architectures}" ]]; then
    fail "${binary#"${BUNDLE}"/} has no readable architecture"
    continue
  fi
  if [[ "${architectures}" != *arm64* ]]; then
    fail "${binary#"${BUNDLE}"/} carries ${architectures}, without arm64"
    continue
  fi
  missing=""
  # An app built for one architecture agrees with itself, so a release names
  # both rather than taking the app's word for them.
  WANTED_ARCHS="${APP_ARCHS}"
  [[ "${STRICT}" == 1 ]] && WANTED_ARCHS="arm64 x86_64"
  for wanted in ${WANTED_ARCHS}; do
    [[ "${architectures}" == *"${wanted}"* ]] || missing="${missing} ${wanted}"
  done
  if [[ -n "${missing}" ]]; then
    if [[ "${STRICT}" == 1 ]]; then
      fail "${binary#"${BUNDLE}"/} carries ${architectures}, a release needs${missing}"
    else
      fail "${binary#"${BUNDLE}"/} carries ${architectures}, the app also has${missing}"
    fi
  else
    pass "${binary#"${BUNDLE}"/}: ${architectures}"
  fi
done

section "signature"
if DEEP="$(codesign --verify --deep --strict --verbose=2 "${BUNDLE}" 2>&1)"; then
  pass "signature verifies, nested code included"
else
  CULPRIT="$(printf '%s\n' "${DEEP}" | sed -n 's/^file modified: //p' | head -1)"
  CULPRIT="${CULPRIT#"${PWD}"/}"
  CULPRIT="${CULPRIT#"${BUNDLE}"/}"
  if [[ "${STRICT}" == 1 ]]; then
    fail "nested code does not verify: ${CULPRIT:-the tool did not say which}"
  else
    # A debug build writes the Dart snapshot into its own App.framework after
    # that framework was signed, so its seal is stale by design. Anything else
    # named here is ours and is worth reading.
    note "nested code does not verify: ${CULPRIT:-unnamed}"
  fi
fi

SIGNING="$(codesign -dv --verbose=2 "${BUNDLE}" 2>&1)"
TEAM="$(printf '%s\n' "${SIGNING}" | sed -n 's/^TeamIdentifier=//p')"
FLAGS="$(printf '%s\n' "${SIGNING}" | sed -n 's/^CodeDirectory .*flags=\([^ ]*\).*/\1/p')"
AUTHORITY="$(codesign -dv --verbose=4 "${BUNDLE}" 2>&1 | sed -n 's/^Authority=//p' | head -1)"

if [[ "${SIGNING}" == *"Signature=adhoc"* ]]; then
  if [[ "${STRICT}" == 1 ]]; then
    fail "ad-hoc signature: a release needs Developer ID"
  else
    note "ad-hoc signature — nothing outside this Mac will accept it"
  fi
else
  pass "signed by ${AUTHORITY:-an authority the tool did not name}"
fi

if [[ "${TEAM}" == "not set" || -z "${TEAM}" ]]; then
  if [[ "${STRICT}" == 1 ]]; then
    fail "no team identifier: a release needs Developer ID"
  else
    note "no team identifier"
  fi
else
  pass "team ${TEAM}"
fi

if [[ "${FLAGS}" == *runtime* ]]; then
  pass "hardened runtime on"
elif [[ "${STRICT}" == 1 ]]; then
  fail "hardened runtime off: notarization would refuse this"
else
  note "hardened runtime off"
fi

# The one that would have caught the release that never launched. Hardened
# runtime turns on library validation, which asks that a loaded framework be
# signed by the same team as the process loading it. An ad-hoc signature has no
# team, so every binary here is its own identity and the app cannot load its own
# Flutter: it dies in dyld before drawing anything, and every static check above
# still passes, because each piece is validly signed on its own. Measured
# 2026-09-08 on the owner's Mac, from the archive meant for a colleague.
if [[ "${FLAGS}" == *runtime* && "${FLAGS}" == *adhoc* ]]; then
  # Read out of the XML rather than with `plutil -extract`: that splits a key
  # path on dots, and this key has five of them, so it answers «no such key»
  # about a key that is right there. Whitespace is squeezed out so the key and
  # its value sit next to each other whatever the formatting.
  WAIVER="$(codesign -d --entitlements - --xml "${BUNDLE}" 2>/dev/null | tr -d ' \t\n' || true)"
  if [[ "${WAIVER}" == *"<key>com.apple.security.cs.disable-library-validation</key><true/>"* ]]; then
    pass "library validation waived, which an ad-hoc bundle needs to load its own frameworks"
  else
    fail "ad-hoc with hardened runtime and no library-validation waiver: it will die in dyld at launch"
  fi
fi

# What the notary asks of every piece, read here so that a refusal costs a line
# and not a round trip to Apple. Apple Development signs just as validly and is
# refused all the same: it is for its owner's own machines.
if [[ "${STRICT}" == 1 ]]; then
  for binary in "${MACH_O[@]:-}"; do
    PIECE="${binary#"${BUNDLE}"/}"
    WORDS="$(codesign -dv --verbose=4 "${binary}" 2>&1)"
    RIGHTS="$(codesign -d --entitlements - --xml "${binary}" 2>/dev/null | tr -d ' \t\n' || true)"
    BEFORE="${#FAILED[@]}"
    [[ "${WORDS}" == *"Authority=Developer ID Application:"* ]] \
      || fail "${PIECE} is not signed with a Developer ID"
    [[ "$(printf '%s\n' "${WORDS}" | sed -n 's/^TeamIdentifier=//p')" == "${TEAM}" ]] \
      || fail "${PIECE} is signed by another team than the app"
    # Without Apple's timestamp codesign writes «Signed Time=», this Mac's own.
    [[ $'\n'"${WORDS}" == *$'\n'"Timestamp="* ]] \
      || fail "${PIECE} has no secure timestamp"
    [[ "${RIGHTS}" != *"com.apple.security.get-task-allow"* ]] \
      || fail "${PIECE} may be debugged by anyone (get-task-allow)"
    [[ "${#FAILED[@]}" -gt "${BEFORE}" ]] || pass "${PIECE}: Developer ID, timestamped"
  done

  RIGHTS="$(codesign -d --entitlements - --xml "${BUNDLE}" 2>/dev/null | tr -d ' \t\n' || true)"
  # One team signs the app and its frameworks, so the waiver an ad-hoc build
  # lives by would only open a door.
  if [[ "${RIGHTS}" == *"com.apple.security.cs.disable-library-validation"* ]]; then
    fail "library validation is waived: a Developer ID build does not need it"
  else
    pass "library validation on"
  fi
  # Under the hardened runtime macOS refuses the app's Apple events without
  # asking the person, and a press on a session's row would not bring its
  # window of Terminal or iTerm2 forward.
  if [[ "${RIGHTS}" == *"<key>com.apple.security.automation.apple-events</key><true/>"* ]]; then
    pass "may ask for Terminal and iTerm2"
  else
    fail "no Apple events entitlement: Terminal and iTerm2 stay out of reach"
  fi
fi

if [[ "${NOTARIZED}" == 1 ]]; then
  # Asked apart from Gatekeeper: with a network Gatekeeper finds the ticket at
  # Apple and says yes to a bundle that carries none.
  if xcrun stapler validate "${BUNDLE}" >/dev/null 2>&1; then
    pass "carries Apple's ticket"
  else
    fail "no ticket stapled: the first launch would need the network"
  fi
  if spctl --assess --type execute "${BUNDLE}" >/dev/null 2>&1; then
    pass "Gatekeeper accepts it"
  else
    fail "Gatekeeper rejects it: not notarized, or not stapled"
  fi
fi

section "secrets"
# Not a general scanner. These are the shapes the product actually handles — the
# Telegram token it keeps in the Keychain and the credentials a release job is
# given — and the question is only whether one was copied into the artifact.
SECRET_PATTERN='[0-9]{8,10}:[A-Za-z0-9_-]{35}|gh[pousr]_[A-Za-z0-9]{36}|-----BEGIN [A-Z ]*PRIVATE KEY|AKIA[0-9A-Z]{16}'
if LEAKED="$(grep -rIEl "${SECRET_PATTERN}" "${BUNDLE}" 2>/dev/null)"; then
  if [[ -n "${LEAKED}" ]]; then
    while IFS= read -r file; do
      fail "secret-shaped string in ${file#"${BUNDLE}"/}"
    done <<< "${LEAKED}"
  else
    pass "no secret-shaped strings"
  fi
else
  pass "no secret-shaped strings"
fi

CARRIED="$(find "${BUNDLE}" -type f \( -name '*.p12' -o -name '*.key' -o -name '*.pem' \
  -o -name '.env' -o -name '*.mobileprovision' \) 2>/dev/null)"
if [[ -n "${CARRIED}" ]]; then
  while IFS= read -r file; do
    fail "credential file shipped: ${file#"${BUNDLE}"/}"
  done <<< "${CARRIED}"
else
  pass "no credential files"
fi

# The one check that asks whether the thing works rather than whether it is
# whole. Both defects that ever stopped a distributed build were invisible to
# every static check here: a helper that could not load its own Flutter, and a
# helper that died looking for a resource bundle nobody put in the app. Neither
# is a missing file or a bad signature — both are a program that starts and
# stops. So: start it, on a home of its own, and see whether it is still there.
# Named by this process: scripts/reap_test_helpers.sh of a run beside this one
# leaves the home of a live one alone.
HELPER_HOME="$(/usr/bin/mktemp -d "/private/tmp/sq-verify-$$-XXXXXX")"
# Started and reaped inside a subshell whose own stderr is dropped: a helper
# that traps makes bash announce «Trace/BPT trap» over the top of the answer,
# and the answer is the line below it. The helper's own output goes to the file,
# not here, so nothing worth reading is lost with it.
HELPER_ALIVE=0
(
  CFFIXED_USER_HOME="${HELPER_HOME}" HOME="${HELPER_HOME}" \
    "${BUNDLE}/Contents/MacOS/SaqlumeHelper" >"${HELPER_HOME}/helper.log" 2>&1 &
  helper_pid=$!
  sleep 3
  if kill -0 "${helper_pid}" 2>/dev/null; then
    kill "${helper_pid}" 2>/dev/null || true
    wait "${helper_pid}" 2>/dev/null || true
    exit 0
  fi
  wait "${helper_pid}" 2>/dev/null || true
  exit 1
) 2>/dev/null && HELPER_ALIVE=1
if [[ "${HELPER_ALIVE}" == 1 ]]; then
  pass "the helper starts and stays up"
else
  # Its own last words, which are the whole diagnosis in both cases so far.
  fail "the helper died at startup: $(/usr/bin/tail -n 1 "${HELPER_HOME}/helper.log")"
fi
/bin/rm -rf "${HELPER_HOME}"

printf '\n'
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf '\033[31m%d check(s) failed:\033[0m\n' "${#FAILED[@]}"
  printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
if [[ "${NOTARIZED}" == 1 ]]; then
  printf '\033[32mrelease bundle verified\033[0m\n'
elif [[ "${STRICT}" == 1 ]]; then
  printf '\033[32msigned bundle verified\033[0m, not yet notarized\n'
else
  printf '\033[32mbundle verified\033[0m — %d thing(s) a release would refuse:\n' \
    "${#OBSERVED[@]}"
  [[ ${#OBSERVED[@]} -eq 0 ]] || printf '  - %s\n' "${OBSERVED[@]}"
  printf 'run with --release to require them.\n'
fi
