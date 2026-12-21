#!/bin/bash
# The window's own native code on Linux, which scripts/check.sh on the Mac
# cannot build: the html tab's nested compositor, Saqlume's fork of
# wayland_native_view (task 410), its Dart cases and the html tab's, which
# skip on the Mac; and the rules of saqlume-page, the program of the tab's
# pages (linux/page/page_policy.h), tested on their own with Qt's Core and
# Test.
# CI's window-linux job runs it, and so does a Linux stand (a copy of the
# tree, then this script over ssh). The helper's package has
# scripts/check-linux.sh.
#
# Usage: scripts/check-linux-window.sh
# Exit codes: 0 green; 1 the build or a case failed; 2 not Linux.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}" || exit 2

[[ "$(uname -s)" == Linux ]] || { echo "check-linux-window.sh is for Linux; macOS has scripts/check.sh" >&2; exit 2; }

step() {
  echo "▸ $1"
  shift
  "$@" || { echo "✗ failed: $*" >&2; exit 1; }
}

step "flutter pub get" flutter pub get
# The native cases link the plugin's objects from this build.
step "flutter build linux --debug" flutter build linux --debug
step "wayland_native_view native cases" python3 packages/wayland_native_view/test/native/run_tests.py
step "page_policy_test configure" cmake -S linux/page/test -B build/page-test -DCMAKE_BUILD_TYPE=Debug
step "page_policy_test build" cmake --build build/page-test
step "page_policy_test" build/page-test/page_policy_test
step "wayland_native_view Dart cases" bash -c 'cd packages/wayland_native_view && flutter pub get && flutter test'
# The html tab's own cases that draw the view, which skip on the Mac.
step "html tab cases" flutter test test/window/linux_pages_test.dart
echo "all window checks passed"
