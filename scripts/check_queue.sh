#!/bin/bash
# A queue for full checks, shared by every copy of the repository on this Mac.
# Sourced by scripts/check.sh, and by the scripts of the TLA+ models through
# tool/tla/model_check.sh; on its own it does nothing.
#
# Sessions run `scripts/check.sh` from their own worktrees, and nothing kept
# them apart: on 2026-12-04 at 16:18 five full runs went at once, the load
# average stood at 115 on 14 cores, and a run that takes 11-17 minutes alone
# took 35-99. A run that has the machine to itself is not only faster: the cases
# that time themselves stop failing under load, and nobody runs them again.
#
# A run takes one of CHECK_SLOTS places (two by default) before its first step
# and holds it until it exits. Two, because one run's steps leave much of the
# machine idle, its build and its waiting cases, and a second fills it; a
# third only splits the cores again, since `flutter test` alone starts a tester
# on every core but two. `swift test` goes in shards on the place's share of
# the cores (task 145), as TLC does. The number is a ratio of runs, not of
# cores, so it holds on any Mac.
#
# The models' TLC stood outside it and took every core: on 2026-12-07 two
# sessions' TLCs and the checks put the load at 55-66 on 14 cores. Since task
# 147 a model's run takes a place too, for its whole run, and its TLC gets
# the place's share of the machine (tool/tla/model_check.sh, model_queue). A
# model a case runs inside a check takes none: the check exports
# CHECK_QUEUE_OUTER=1, and two checks holding both places would otherwise wait
# for each other.
#
# A place is a file in CHECK_QUEUE_DIR locked with flock(2) by a small perl
# process, a child of the run. The kernel drops the lock with the process, so a
# run killed with -9 leaves no place taken: the holder sees its parent gone
# within a second and exits. The run names itself to the holder: a run killed
# before the holder read its parent left it under launchd, holding the place
# for good. The holder lets INT, TERM and HUP pass: sent to the run's whole
# group they would free the place while the run still stops what it started;
# release_check_slot sends it USR1. The folder is under /tmp and named by user, not by
# project, so another project's check can stand in the same queue by sourcing
# this file with the same folder. A queue that cannot be set up never stops the
# check: the run says so and goes on without it. hisbible's pre-commit hook
# keeps a copy of this file and runs under `set -e`, so every function here
# returns 0 unless it means otherwise.

CHECK_QUEUE_DIR="${CHECK_QUEUE_DIR:-/tmp/check-slots-$(id -u)}"
CHECK_SLOT=""
CHECK_SLOTS_IN_USE=""
CHECK_SLOT_HOLDER=""
CHECK_QUEUE_WAITED=0

# Takes a slot, writes its label into it and holds it while its owner, the
# run that names itself, is its parent: a run killed by any signal leaves
# this process under launchd, and it lets go within a second.
# shellcheck disable=SC2016 # perl, not shell: its $ are its own.
_CHECK_SLOT_HOLDER_SOURCE='
use strict;
use warnings;
use Fcntl qw(:flock O_RDWR O_CREAT);
my ($dir, $slots, $ready, $label, $owner) = @ARGV;
$SIG{$_} = "IGNORE" for qw(INT TERM HUP);
$SIG{USR1} = sub { exit 0 };
while (1) {
  exit 0 if getppid() != $owner;
  for my $n (1 .. $slots) {
    sysopen(my $fh, "$dir/$n", O_RDWR | O_CREAT, 0600)
      or die "cannot open $dir/$n: $!\n";
    if (flock($fh, LOCK_EX | LOCK_NB)) {
      truncate($fh, 0);
      syswrite($fh, "$label\n");
      open(my $out, ">", "$ready.tmp") or die "cannot write $ready: $!\n";
      print $out "$n\n";
      close($out);
      rename("$ready.tmp", $ready) or die "cannot write $ready: $!\n";
      sleep 1 while getppid() == $owner;
      exit 0;
    }
    close($fh);
  }
  sleep 1;
}
'

# Who holds the places now, one line each.
_check_slot_holders() {
  local n
  for ((n = 1; n <= CHECK_SLOTS_IN_USE; n++)); do
    [[ -s "${CHECK_QUEUE_DIR}/${n}" ]] && printf '  %s\n' "$(head -1 "${CHECK_QUEUE_DIR}/${n}")"
  done
  return 0
}

# take_check_slot LABEL [LOG]
#
# Returns once a place is held, and it stays held while the calling shell
# lives. Call it in the shell that runs the check, not in a pipeline or a $( ):
# the holder lets go as soon as the shell that started it is gone. Notes go to
# stdout and, if LOG is given, to LOG too. While waiting it says so every minute,
# so a watcher that kills a run whose log has gone quiet leaves it alone.
#
# Sets CHECK_SLOT (empty if the run goes without the queue), CHECK_SLOTS_IN_USE
# and CHECK_QUEUE_WAITED (seconds).
take_check_slot() {
  local label="$1" log="${2:-}"
  # This shell's pid, read here: the words of a command sent to the
  # background are expanded in its child, where BASHPID (bash 4 and later)
  # is the child's own, and the holder would let go at once. Bash 3.2 has no
  # BASHPID, and $$ in a subshell names its parent: a shell exec'd from a
  # command substitution has this one for its parent.
  local owner="${BASHPID:-}"
  [[ -n "${owner}" ]] || owner="$(exec sh -c 'echo "${PPID}"')"
  _check_queue_note() {
    printf '%s\n' "$@"
    [[ -n "${log}" ]] && printf '%s\n' "$@" >>"${log}"
    return 0
  }

  CHECK_SLOTS_IN_USE="${CHECK_SLOTS:-2}"
  if ! [[ "${CHECK_SLOTS_IN_USE}" =~ ^[1-9][0-9]*$ ]]; then
    _check_queue_note "CHECK_SLOTS=${CHECK_SLOTS_IN_USE} is not a number of runs; using 2"
    CHECK_SLOTS_IN_USE=2
  fi

  # Named by the owner too: two subshells of one run share its $$.
  local ready="${CHECK_QUEUE_DIR}/ready.${owner}"
  if ! mkdir -p "${CHECK_QUEUE_DIR}" 2>/dev/null; then
    _check_queue_note "check queue unavailable (cannot make ${CHECK_QUEUE_DIR}); running without it"
    return 0
  fi
  # A run killed while it waited leaves its file, and a later run may get its pid.
  rm -f "${ready}" "${ready}.err" "${ready}.tmp"

  perl -e "${_CHECK_SLOT_HOLDER_SOURCE}" \
    "${CHECK_QUEUE_DIR}" "${CHECK_SLOTS_IN_USE}" "${ready}" "${label}" "${owner}" \
    </dev/null >/dev/null 2>"${ready}.err" &
  CHECK_SLOT_HOLDER=$!

  # A free place is taken in a fraction of a second, so the first two seconds
  # are polled finely and say nothing.
  local started=${SECONDS} next_note=$((SECONDS + 2)) holders="" seen=""
  while [[ ! -s "${ready}" ]]; do
    if ! kill -0 "${CHECK_SLOT_HOLDER}" 2>/dev/null; then
      [[ -s "${ready}" ]] && break
      _check_queue_note "check queue unavailable ($(head -1 "${ready}.err" 2>/dev/null)); running without it"
      CHECK_SLOT_HOLDER=""
      rm -f "${ready}" "${ready}.err"
      return 0
    fi
    if ((SECONDS >= next_note)); then
      holders="$(_check_slot_holders)"
      if [[ "${holders}" != "${seen}" ]]; then
        _check_queue_note "waiting for a check slot: all ${CHECK_SLOTS_IN_USE} are taken by" "${holders}"
        seen="${holders}"
      else
        _check_queue_note "still waiting for a check slot, $(((SECONDS - started) / 60))m so far"
      fi
      next_note=$((SECONDS + 60))
    fi
    if ((SECONDS - started < 2)); then sleep 0.1; else sleep 1; fi
  done

  CHECK_SLOT="$(head -1 "${ready}")"
  CHECK_QUEUE_WAITED=$((SECONDS - started))
  rm -f "${ready}" "${ready}.err"
  _check_queue_note "check slot ${CHECK_SLOT} of ${CHECK_SLOTS_IN_USE} taken after $((CHECK_QUEUE_WAITED / 60))m$(printf '%02d' $((CHECK_QUEUE_WAITED % 60)))s (queue: ${CHECK_QUEUE_DIR})"
}

# Lets the place go at once rather than within a second of the run's end.
release_check_slot() {
  if [[ -n "${CHECK_SLOT_HOLDER}" ]]; then
    kill -USR1 "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
    wait "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
    CHECK_SLOT_HOLDER=""
  fi
  return 0
}
