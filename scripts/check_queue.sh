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
# A run takes one of the places before its first step and holds it until it
# exits. How many there are, first that applies: CHECK_SLOTS; the owner's
# setting `runs.at_once`, which the wrapper below says (`saqlume-run
# --places`, task 558) and a waiting run asks for again; two. Two, because one run's steps leave much of the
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
# The number changes while runs go, and a run in a file past the last place
# is still a run: a free file is a place only while fewer files are locked,
# those past the last one among them, than there are places.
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
#
# Since task 148 the places are dealt by the load desk of Saqlume's helper,
# which keeps the order of the waiting runs of every session of the window;
# the places are still these files, and the lock still the run's own. How a
# run takes its place, first that applies:
#
# 1. SAQLUME_RUN_PLACE is set: the run goes inside a place already, under
#    `saqlume-run -- <command>` or a script that took one, and takes none;
#    its share is SAQLUME_RUN_CPUS and SAQLUME_RUN_MEMORY_MB.
# 2. The wrapper SAQLUME_RUN_BIN is executable (by default the one the helper
#    publishes, ~/Library/Application Support/Saqlume/bin/saqlume-run, on
#    Linux ${XDG_DATA_HOME:-~/.local/share}/saqlume/bin/saqlume-run; empty
#    means none) and CHECK_QUEUE_DIR is the desk's folder (the default one,
#    or SAQLUME_LOAD_PLACES_DIR, which the wrapper locks in too): the wrapper
#    holds the place in perl's stead (`saqlume-run --hold`), its waiting lines
#    shown as it writes them. A queue in a folder of its own, as a case's, is
#    none of the desk's. The place's number, token and share come back in the
#    file `ready`; the token is exported as SAQLUME_RUN_PLACE, so a wrapper or
#    a check inside the run sees its place.
# 3. The perl holder, as before the desk: when there is no wrapper, when the
#    wrapper says the run is none of the desk's (`outside`: not a session of
#    the window) or that it has no helper to ask (`unqueued`: an older helper
#    or none), and when it ends without an answer.
#
# Whatever the way, CHECK_SLOT_CPUS and CHECK_SLOT_MEMORY_MB say the place's
# share of the machine, which check.sh and model_queue give their runs: the
# desk's, or the cores and half the memory divided by the places. They are
# exported: a model inside the run (CHECK_QUEUE_OUTER) takes the same share.

CHECK_QUEUE_DIR="${CHECK_QUEUE_DIR:-/tmp/check-slots-$(id -u)}"
CHECK_SLOT=""
CHECK_SLOTS_IN_USE=""
CHECK_SLOT_HOLDER=""
CHECK_SLOT_CPUS=""
CHECK_SLOT_MEMORY_MB=""
CHECK_SLOT_DESK=""
CHECK_QUEUE_WAITED=0

# Takes a slot, says its number and how many there were, writes its label into it and holds it while its owner, the
# run that names itself, is its parent: a run killed by any signal leaves
# this process under launchd, and it lets go within a second.
# shellcheck disable=SC2016 # perl, not shell: its $ are its own.
_CHECK_SLOT_HOLDER_SOURCE='
use strict;
use warnings;
use Fcntl qw(:flock O_RDWR O_CREAT);
my ($dir, $slots, $ready, $label, $owner, $bin) = @ARGV;
$SIG{$_} = "IGNORE" for qw(INT TERM HUP);
$SIG{USR1} = sub { exit 0 };
sub say_in {
  my ($file, $text) = @_;
  open(my $out, ">", "$ready.tmp") or die "cannot write $file: $!\n";
  print $out $text;
  close($out);
  rename("$ready.tmp", $file) or die "cannot write $file: $!\n";
}
# The labels of the files others hold, any number in their names.
sub busy {
  my ($mine) = @_;
  opendir(my $files, $dir) or die "cannot read $dir: $!\n";
  my @labels;
  for my $n (sort { $a <=> $b } grep { /^[1-9][0-9]*$/ } readdir($files)) {
    next if $n == $mine;
    sysopen(my $fh, "$dir/$n", O_RDWR) or next;
    next if flock($fh, LOCK_EX | LOCK_NB);
    my $line = <$fh>;
    $line = "place $n" unless defined $line && $line =~ /\S/;
    chomp($line);
    push @labels, $line;
  }
  return @labels;
}
# Not asked yet: $slots is from before the desk was, which may be long ago.
my ($asked, $told) = (0, "");
# How many places there are by now, unless it was asked $wait seconds ago.
sub ask {
  my ($wait) = @_;
  return if $bin eq "" || time - $asked < $wait;
  $asked = time;
  open(my $said, "-|", $bin, "--places") or return;
  my $number = <$said>;
  close($said);
  $slots = $1 if defined $number && $number =~ /^([1-9][0-9]{0,5})$/;
}
while (1) {
  if (getppid() != $owner) { unlink("$ready.busy"); exit 0 }
  ask(10);
  my ($mine, $held) = (0);
  for my $n (1 .. $slots) {
    sysopen(my $fh, "$dir/$n", O_RDWR | O_CREAT, 0600)
      or die "cannot open $dir/$n: $!\n";
    if (flock($fh, LOCK_EX | LOCK_NB)) { ($mine, $held) = ($n, $fh); last }
    close($fh);
  }
  # Counted with the lock in hand: two that came at once would each count
  # the other out.
  my @others = busy($mine);
  # The number may have gone down since it was asked.
  ask(1) if $mine && @others < $slots;
  if ($mine && @others < $slots) {
    truncate($held, 0);
    syswrite($held, "$label\n");
    say_in($ready, "$mine\n$slots\n");
    sleep 1 while getppid() == $owner;
    exit 0;
  }
  close($held) if $mine;
  my $now = join("\n", $slots, @others) . "\n";
  say_in("$ready.busy", $now) if $now ne $told;
  $told = $now;
  # Not in step with another that let its own go.
  select(undef, undef, undef, 1 + ($mine ? rand(1) : 0));
}
'

# A place's share when the desk names none: the cores (at least one) and a part
# of the memory, divided by the places, as the desk divides them. The part, in
# percent, into CHECK_MEMORY_SHARE: what the owner set (runs.memory_share), or
# half with nobody to ask or a wrapper older than the question.
_check_slot_share() {
  local cores memory share=""
  CHECK_MEMORY_SHARE=50
  if _check_queue_run_bin; then
    share="$("${CHECK_QUEUE_RUN_BIN}" --memory-share </dev/null 2>/dev/null)" || share=""
    [[ "${share}" =~ ^[1-9][0-9]?$ ]] && CHECK_MEMORY_SHARE="${share}"
  fi
  cores="$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null)"
  if [[ "${cores}" =~ ^[1-9][0-9]*$ ]]; then
    CHECK_SLOT_CPUS=$((cores / CHECK_SLOTS_IN_USE))
    ((CHECK_SLOT_CPUS < 1)) && CHECK_SLOT_CPUS=1
  fi
  memory="$(sysctl -n hw.memsize 2>/dev/null)"
  [[ "${memory}" =~ ^[1-9][0-9]*$ ]] && CHECK_SLOT_MEMORY_MB=$((memory * CHECK_MEMORY_SHARE / 100 / CHECK_SLOTS_IN_USE / 1048576))
  return 0
}

# The wrapper the desk is reached through into CHECK_QUEUE_RUN_BIN; fails
# when there is none, or when this queue's folder is not the desk's.
_check_queue_run_bin() {
  local bin
  if [[ -n "${SAQLUME_RUN_BIN+set}" ]]; then
    bin="${SAQLUME_RUN_BIN}"
  elif [[ "$(uname -s)" == Linux ]]; then
    local data="${XDG_DATA_HOME:-}"
    [[ "${data}" == /* ]] || data="${HOME:+${HOME}/.local/share}"
    bin="${data:+${data}/saqlume/bin/saqlume-run}"
  else
    bin="${HOME:+${HOME}/Library/Application Support/Saqlume/bin/saqlume-run}"
  fi
  CHECK_QUEUE_RUN_BIN=""
  [[ -n "${bin}" && -f "${bin}" && -x "${bin}" ]] || return 1
  [[ "${CHECK_QUEUE_DIR}" == "${SAQLUME_LOAD_PLACES_DIR:-/tmp/check-slots-$(id -u)}" ]] || return 1
  CHECK_QUEUE_RUN_BIN="${bin}"
}

# How many places there are into CHECK_SLOTS_IN_USE, and whom to ask again
# while the run waits into CHECK_QUEUE_PLACES_BIN: nobody when CHECK_SLOTS
# says it, when the queue is none of the desk's, or when the wrapper is older
# than the question.
_check_slot_places() {
  local number
  CHECK_QUEUE_PLACES_BIN=""
  CHECK_SLOTS_IN_USE=2
  if [[ -n "${CHECK_SLOTS:-}" ]]; then
    if [[ "${CHECK_SLOTS}" =~ ^[1-9][0-9]*$ ]]; then
      CHECK_SLOTS_IN_USE="${CHECK_SLOTS}"
    else
      _check_queue_note "CHECK_SLOTS=${CHECK_SLOTS} is not a number of runs; using 2"
    fi
  elif _check_queue_run_bin; then
    number="$("${CHECK_QUEUE_RUN_BIN}" --places </dev/null 2>/dev/null)" || number=""
    if [[ "${number}" =~ ^[1-9][0-9]*$ ]]; then
      CHECK_SLOTS_IN_USE="${number}"
      CHECK_QUEUE_PLACES_BIN="${CHECK_QUEUE_RUN_BIN}"
    fi
  fi
  return 0
}

# Exports the place for what the run starts: a wrapper or a check inside it
# takes no place of its own.
_check_slot_export() {
  export SAQLUME_RUN_STATE="$1" SAQLUME_RUN_PLACE="$2"
  export SAQLUME_RUN_CPUS="${CHECK_SLOT_CPUS}" SAQLUME_RUN_MEMORY_MB="${CHECK_SLOT_MEMORY_MB}"
}

# The holder's waiting lines not shown yet, from the file `notes`; counts
# them in `shown`. Both are take_check_slot's.
_check_slot_notes() {
  [[ -f "${notes}" ]] || return 0
  local text n=0
  # A line still being written has no newline yet and is read next time.
  while IFS= read -r text; do
    n=$((n + 1))
    ((n > shown)) || continue
    _check_queue_note "${text}"
    shown=${n}
  done <"${notes}"
  return 0
}

# Takes the place through the desk: `saqlume-run --hold` started in this
# shell, so that the shell is its parent, and held as the perl holder is.
# Returns 0 with the place held or the run inside one, 1 with the file queue
# still to try, having said why.
_check_slot_desk() {
  local ready="$1" owner="$2" label="$3" command="$4"
  local notes="${ready}.notes" shown=0 code=0 first token cpus memory
  local words=(--hold --owner "${owner}" --ready "${ready}" --notes "${notes}")
  [[ -n "${log}" ]] && words+=(--log "${log}")
  words+=(--label "${label}" --command "${command}")
  rm -f "${notes}"
  # Its stderr is the run's: what it says once the place is held (the owner
  # stopped the run) reaches whoever started the run, and its log.
  "${CHECK_QUEUE_RUN_BIN}" "${words[@]}" </dev/null >/dev/null &
  CHECK_SLOT_HOLDER=$!

  local started=${SECONDS}
  while [[ ! -s "${ready}" ]]; do
    _check_slot_notes
    if ! kill -0 "${CHECK_SLOT_HOLDER}" 2>/dev/null; then
      [[ -s "${ready}" ]] && break
      wait "${CHECK_SLOT_HOLDER}" 2>/dev/null || code=$?
      _check_slot_notes
      _check_queue_note "not through the load desk (saqlume-run ended with code ${code} and no answer): file queue"
      CHECK_SLOT_HOLDER=""
      rm -f "${ready}" "${notes}"
      return 1
    fi
    if ((SECONDS - started < 2)); then sleep 0.1; else sleep 1; fi
  done
  _check_slot_notes

  first="$(sed -n 1p "${ready}")"
  token="$(sed -n 2p "${ready}")"
  cpus="$(sed -n 3p "${ready}")"
  memory="$(sed -n 4p "${ready}")"
  rm -f "${ready}" "${notes}"
  CHECK_QUEUE_WAITED=$((SECONDS - started))
  if [[ "${first}" =~ ^[1-9][0-9]*$ || "${first}" == nested ]]; then
    [[ "${cpus}" =~ ^[1-9][0-9]*$ ]] && CHECK_SLOT_CPUS="${cpus}"
    [[ "${memory}" =~ ^[1-9][0-9]*$ ]] && CHECK_SLOT_MEMORY_MB="${memory}"
  fi
  if [[ "${first}" =~ ^[1-9][0-9]*$ ]]; then
    CHECK_SLOT="${first}"
    CHECK_SLOT_DESK=1
    _check_slot_export held "${token}"
    _check_queue_note "check slot ${CHECK_SLOT} taken through the load desk after $((CHECK_QUEUE_WAITED / 60))m$(printf '%02d' $((CHECK_QUEUE_WAITED % 60)))s, share: ${CHECK_SLOT_CPUS} cpus, ${CHECK_SLOT_MEMORY_MB} MB (queue: ${CHECK_QUEUE_DIR})"
    return 0
  fi
  # Any other answer, and the holder ends by itself.
  kill -USR1 "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
  wait "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
  CHECK_SLOT_HOLDER=""
  if [[ "${first}" == nested ]]; then
    _check_slot_export nested "${token}"
    _check_queue_note "inside a place of the load desk: no check slot of its own, share: ${CHECK_SLOT_CPUS} cpus, ${CHECK_SLOT_MEMORY_MB} MB"
    return 0
  fi
  _check_queue_note "not through the load desk (${first:-an empty answer}): file queue"
  return 1
}

# take_check_slot LABEL [LOG [COMMAND]]
#
# Returns once a place is held, and it stays held while the calling shell
# lives. Call it in the shell that runs the check, not in a pipeline or a $( ):
# the holder lets go as soon as the shell that started it is gone. Notes go to
# stdout and, if LOG is given, to LOG too. While waiting it says so every minute,
# so a watcher that kills a run whose log has gone quiet leaves it alone.
# COMMAND (LABEL when not given) is what the desk shows the owner the run is.
#
# Sets CHECK_SLOT (empty if the run goes without the queue or inside a place),
# CHECK_SLOTS_IN_USE, CHECK_SLOT_CPUS and CHECK_SLOT_MEMORY_MB (the place's
# share, empty when the machine does not say) and CHECK_QUEUE_WAITED (seconds).
take_check_slot() {
  local label="$1" log="${2:-}" command="${3:-$1}"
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

  CHECK_SLOT=""
  CHECK_SLOT_CPUS=""
  CHECK_SLOT_MEMORY_MB=""
  CHECK_SLOT_DESK=""
  CHECK_QUEUE_WAITED=0
  export CHECK_SLOT_CPUS CHECK_SLOT_MEMORY_MB
  _check_slot_places

  # Until the desk names the place's: kept by the file queue, and by a run
  # that goes without any queue, since the machine may be busy all the same.
  _check_slot_share

  if [[ -n "${SAQLUME_RUN_PLACE:-}" ]]; then
    [[ "${SAQLUME_RUN_CPUS:-}" =~ ^[1-9][0-9]*$ ]] && CHECK_SLOT_CPUS="${SAQLUME_RUN_CPUS}"
    [[ "${SAQLUME_RUN_MEMORY_MB:-}" =~ ^[1-9][0-9]*$ ]] && CHECK_SLOT_MEMORY_MB="${SAQLUME_RUN_MEMORY_MB}"
    _check_queue_note "inside a place of the load desk: no check slot of its own, share: ${CHECK_SLOT_CPUS:-every} cpus, ${CHECK_SLOT_MEMORY_MB:-?} MB"
    return 0
  fi

  # Named by the owner too: two subshells of one run share its $$.
  local ready="${CHECK_QUEUE_DIR}/ready.${owner}"
  if ! mkdir -p "${CHECK_QUEUE_DIR}" 2>/dev/null; then
    _check_queue_note "check queue unavailable (cannot make ${CHECK_QUEUE_DIR}); running without it"
    return 0
  fi
  # A run killed while it waited leaves its file, and a later run may get its pid.
  rm -f "${ready}" "${ready}.err" "${ready}.tmp" "${ready}.busy"

  if _check_queue_run_bin && _check_slot_desk "${ready}" "${owner}" "${label}" "${command}"; then
    return 0
  fi
  rm -f "${ready}" "${ready}.err" "${ready}.tmp"

  perl -e "${_CHECK_SLOT_HOLDER_SOURCE}" \
    "${CHECK_QUEUE_DIR}" "${CHECK_SLOTS_IN_USE}" "${ready}" "${label}" "${owner}" \
    "${CHECK_QUEUE_PLACES_BIN}" \
    </dev/null >/dev/null 2>"${ready}.err" &
  CHECK_SLOT_HOLDER=$!

  # A free place is taken in a fraction of a second, so the first two seconds
  # are polled finely and say nothing.
  local started=${SECONDS} next_note=$((SECONDS + 2)) holders="" seen="" places
  while [[ ! -s "${ready}" ]]; do
    if ! kill -0 "${CHECK_SLOT_HOLDER}" 2>/dev/null; then
      [[ -s "${ready}" ]] && break
      _check_queue_note "check queue unavailable ($(head -1 "${ready}.err" 2>/dev/null)); running without it"
      CHECK_SLOT_HOLDER=""
      rm -f "${ready}" "${ready}.err" "${ready}.busy"
      return 0
    fi
    if ((SECONDS >= next_note)) && [[ -s "${ready}.busy" ]]; then
      # How many places there are, then who holds one, a line each.
      holders="$(cat "${ready}.busy")"
      if [[ "${holders}" != "${seen}" ]]; then
        _check_queue_note "waiting for a check slot: all ${holders%%$'\n'*} are taken by" "$(sed '1d; s/^/  /' <<<"${holders}")"
        seen="${holders}"
      else
        _check_queue_note "still waiting for a check slot, $(((SECONDS - started) / 60))m so far"
      fi
      next_note=$((SECONDS + 60))
    fi
    if ((SECONDS - started < 2)); then sleep 0.1; else sleep 1; fi
  done

  CHECK_SLOT="$(sed -n 1p "${ready}")"
  places="$(sed -n 2p "${ready}")"
  CHECK_QUEUE_WAITED=$((SECONDS - started))
  rm -f "${ready}" "${ready}.err" "${ready}.busy"
  if [[ "${places}" != "${CHECK_SLOTS_IN_USE}" ]]; then
    CHECK_SLOTS_IN_USE="${places}"
    _check_slot_share
  fi
  _check_queue_note "check slot ${CHECK_SLOT} of ${CHECK_SLOTS_IN_USE} taken after $((CHECK_QUEUE_WAITED / 60))m$(printf '%02d' $((CHECK_QUEUE_WAITED % 60)))s (queue: ${CHECK_QUEUE_DIR})"
}

# Lets the place go at once rather than within a second of the run's end;
# the perl holder and the desk's both leave on USR1. A run inside a place it
# did not take has nothing to let go.
release_check_slot() {
  if [[ -n "${CHECK_SLOT_HOLDER}" ]]; then
    kill -USR1 "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
    wait "${CHECK_SLOT_HOLDER}" 2>/dev/null || true
    CHECK_SLOT_HOLDER=""
  fi
  if [[ -n "${CHECK_SLOT_DESK}" ]]; then
    unset SAQLUME_RUN_STATE SAQLUME_RUN_PLACE SAQLUME_RUN_CPUS SAQLUME_RUN_MEMORY_MB
    CHECK_SLOT_DESK=""
  fi
  export -n CHECK_SLOT_CPUS CHECK_SLOT_MEMORY_MB
  return 0
}
