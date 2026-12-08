#!/bin/bash
# Runs the hook executable once so the next run does not pay for its first.
#
# The hook is measured against a 0.4 s budget because it runs on every agent
# event, thousands of times a day. The first execution of a freshly linked binary
# also pays macOS for validating its signature — a one-off cost of the operating
# system, not of this code — and measuring that instead has produced a failure on
# a developer machine (0.40 s against the budget) and on CI (0.67 s), both times
# looking like a flake and neither time meaning anything about the hook.
#
# Warming it here rather than in each caller keeps the local run and the CI run
# doing the same thing. They did not, which is the whole reason CI went red on a
# commit that passed locally.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
executable="${ROOT}/native/.build/debug/saqlume-hook"
[[ -x "${executable}" ]] || exit 0

home="$(mktemp -d)"
# LLVM_PROFILE_FILE keeps an instrumented binary from dropping a profraw into the
# working directory: the prewarm's coverage is noise, and the repository is not a
# scratch space.
CFFIXED_USER_HOME="${home}" LLVM_PROFILE_FILE="${home}/prewarm.profraw" \
  "${executable}" --vendor codex >/dev/null 2>&1 </dev/null || true
rm -rf "${home}"
