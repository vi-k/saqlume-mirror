#!/bin/bash
# Strings with strings in them, which generate.mjs's fix of bash lets in.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${HERE}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${lang:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}" in
  ru*) lang=ru ;;
esac
BUNDLE="${1:-${ROOT}/build/macos/Build/Products/Debug/saqlume.app}"
java -cp "${JAR}" -deadlock "${flags[@]+"${flags[@]}"}" "${module}"
pass "${required#"${BUNDLE}"/}"
echo "    ${Y}$(t "skipped: $(basename "$1") meanwhile" "a b")${N}"
echo "every one of $(wc -l <"${BUILD}/labels" | tr -d ' ') labels"
echo "$((1 + 2)) and $(echo "(" ')') and `date` and \"quoted\""
echo "an arithmetic $(( (1 + 2) * 3 )) in a string"
# A quote that never closes, after which the rest is not a string.
echo "never closed $(a "b") ${c:-"d"}
x=1
