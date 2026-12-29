#!/usr/bin/env python3
"""Runs the Flutter suite of this working copy on the owner's other Macs.

Usage: scripts/cluster_test.py [--on <mac>] [<test file or folder>...]

With no paths it takes the whole suite. The code goes as it stands here,
uncommitted edits and new files included, through `cluster`, a command of the
owner's own that sends a folder and a command to a free Mac and brings back
what is new. The run takes no place among the heavy runs of this Mac. When
both Macs are free the files are split between them.

It is a look at an edit, not the full check: nothing is written down as
passed, and landing and scripts/check_main.sh do not know of it.

Three kinds of files do not go, and the end names those left out:
  - SANDBOXED: `cluster` runs a job in a sandbox with no `ps`, no
    /private/tmp and no /Volumes, and their cases need them;
  - those tagged `fsevents`, which scripts/check.sh runs alone;
  - goldens, on any Mac but GOLDEN_MAC: another macOS draws a few pixels of
    them its own way (measured 2026-12-28).

Flutter there is the version CI names (FLUTTER_VERSION in ci.yml), taken from
fvm. The logs come to build/cluster-test/, the pictures of a failed golden
beside its test, as after a run here.

Exit codes: 0 every case sent passed; 1 a case failed; 2 the run could not be
made, the words say why; 130 and 143 interrupted, and the jobs are stopped.
"""
import argparse
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
RESULTS = os.path.join("build", "cluster-test")
OUT = "cluster-out"

SANDBOXED = {
    "test/console/shell_place_test.dart",
    "test/scripts/agent_versions_test.dart",
    "test/scripts/check_main_test.dart",
    "test/scripts/check_run_test.dart",
    "test/scripts/model_check_apart_test.dart",
    "test/scripts/model_check_files_test.dart",
    "test/scripts/model_check_jobs_test.dart",
    "test/scripts/model_check_tiers_test.dart",
    "test/scripts/reap_test_helpers_test.dart",
    "test/scripts/restart_app_test.dart",
    "test/scripts/show_test.dart",
}
GOLDEN_MAC = "mac"
# How much of the suite a Mac takes beside the other: an M1 Pro and an M1.
SPEED = {"mac": 3, "mac2": 2}

FSEVENTS = re.compile(r"""["']fsevents["']""")
# «All other tests passed!» when some were skipped.
PASSED = re.compile(r"All (other )?tests passed!$")
JOB = re.compile(r"^\[(\d+)\] ")

# Run in the job's folder. What the run made there is removed, or `cluster`
# would bring all of it back.
REMOTE = r"""#!/bin/bash
part="$1" version="$2" out="OUT/$1"
mkdir -p "$out"
fvm --version >/dev/null 2>&1
sdk="$HOME/fvm/versions/$version"
if [[ ! -x "$sdk/bin/flutter" ]]; then
  echo "no Flutter $version on this Mac: cluster --on <mac> fvm install $version" >"$out/log"
  exit 3
fi
export PATH="$sdk/bin:$PATH" TZ=UTC
touch "$out/started"
sleep 1
files=()
while IFS= read -r file; do files+=("$file"); done <"cluster-part-$part"
if flutter pub get >"$out/log" 2>&1; then
  flutter test --no-pub --exclude-tags fsevents --reporter failures-only \
    "${files[@]}" >"$out/log" 2>&1
  code=$?
  ((code == 0)) || code=1
else
  code=4
fi
rm -rf build .dart_tool
find . -type f -newer "$out/started" -not -path './OUT/*' \
  -not -path '*/failures/*' -delete
rm -f "$out/started"
exit "$code"
""".replace("OUT", OUT)


class CannotRun(Exception):
    pass


def git_files():
    """Tracked files and new ones git does not ignore, as they are on disk."""
    listed = subprocess.run(
        ["git", "ls-files", "-coz", "--exclude-standard"],
        cwd=ROOT, stdout=subprocess.PIPE, check=True,
    ).stdout.decode()
    paths = sorted({path for path in listed.split("\0") if path})
    return [path for path in paths if os.path.isfile(os.path.join(ROOT, path))]


def text(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as file:
        return file.read()


def flutter_version():
    found = re.search(
        r"^\s*FLUTTER_VERSION:\s*(\S+)", text(".github/workflows/ci.yml"), re.M
    )
    if not found:
        raise CannotRun("no FLUTTER_VERSION in .github/workflows/ci.yml")
    return found.group(1)


def chosen_tests(files, asked):
    tests = [
        path for path in files
        if path.startswith("test/") and path.endswith("_test.dart")
    ]
    if not asked:
        return tests
    chosen = set()
    for name in asked:
        path = os.path.relpath(os.path.realpath(name), ROOT)
        under = [t for t in tests if t == path or t.startswith(path + os.sep)]
        if not under:
            raise CannotRun(f"no tests of the suite at {name}")
        chosen.update(under)
    return sorted(chosen)


def free_macs():
    """The Macs `cluster hosts` names, and of them the free ones."""
    try:
        asked = subprocess.run(
            ["cluster", "hosts"], stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60,
        )
    except FileNotFoundError:
        raise CannotRun("no `cluster` command on this Mac")
    except subprocess.TimeoutExpired:
        raise CannotRun("`cluster hosts` did not answer in a minute")
    said = asked.stdout.decode(errors="replace")
    macs = re.findall(r"^(\S+): (.+)$", said, re.M)
    if asked.returncode or not macs:
        raise CannotRun(f"`cluster hosts` said: {said.strip()}")
    names = [name for name, _ in macs]
    return names, [name for name, state in macs if state.strip() == "свободен"]


def split(tests, goldens, macs):
    """The files of each Mac: the largest first, each to whoever ends sooner."""
    parts = {mac: [] for mac in macs}
    load = {mac: 0.0 for mac in macs}
    size = {t: os.path.getsize(os.path.join(ROOT, t)) + 10_000 for t in tests}
    for test in sorted(tests, key=lambda t: (t not in goldens, -size[t], t)):
        able = [GOLDEN_MAC] if test in goldens else macs
        mac = min(able, key=lambda m: load[m] + size[test] / SPEED.get(m, 1))
        parts[mac].append(test)
        load[mac] += size[test] / SPEED.get(mac, 1)
    return {mac: sorted(part) for mac, part in parts.items() if part}


class Job:
    """One `cluster` call: its words go out line by line, with the Mac's name."""

    def __init__(self, mac, folder, version):
        self.mac = mac
        self.number = None
        self.process = subprocess.Popen(
            ["cluster", "--on", mac, f"bash cluster-run.sh {mac} {version}"],
            cwd=folder, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            # Out of the terminal's group: at Ctrl+C the jobs are stopped by
            # their numbers, which this script has to outlive the calls to do.
            start_new_session=True,
        )
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self):
        for raw in self.process.stdout:
            line = raw.decode(errors="replace").rstrip()
            number = JOB.match(line)
            if number:
                self.number = number.group(1)
            if line:
                print(f"{self.mac}: {line}", flush=True)

    def wait(self):
        code = self.process.wait()
        self.reader.join()
        return code

    def stop(self):
        if self.process.poll() is not None:
            return
        if self.number:
            subprocess.run(
                ["cluster", "stop", self.number], stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        self.process.terminate()


def bring_back(folder, macs):
    """The logs and the pictures of failed goldens, into this copy."""
    results = os.path.join(ROOT, RESULTS)
    shutil.rmtree(results, ignore_errors=True)
    os.makedirs(results)
    for mac in macs:
        log = os.path.join(folder, OUT, mac, "log")
        if os.path.isfile(log):
            shutil.copyfile(log, os.path.join(results, f"{mac}.log"))
    for where, _, names in os.walk(os.path.join(folder, "test")):
        if os.path.basename(where) != "failures":
            continue
        into = os.path.join(ROOT, os.path.relpath(where, folder))
        os.makedirs(into, exist_ok=True)
        for name in names:
            shutil.copyfile(os.path.join(where, name), os.path.join(into, name))


def report(mac, code):
    """Says how the part went; its code: 0 passed, 1 a case failed, 2 no run."""
    path = os.path.join(RESULTS, f"{mac}.log")
    lines = []
    if os.path.isfile(os.path.join(ROOT, path)):
        lines = text(path).splitlines()
    last = next((line for line in reversed(lines) if line.strip()), "")
    if code == 0 and PASSED.search(last):
        print(f"{mac}: {last}")
        return 0
    if code == 1 and last.endswith("Some tests failed."):
        print(f"{mac}: {last} {path}")
        for line in lines:
            if line.endswith("[E]"):
                print("  " + re.sub(r"^.*?/w/(?=test/)", "", line)[: -len(" [E]")])
        return 1
    print(f"{mac}: no result (code {code}), {path}")
    for line in lines[-15:]:
        print(f"  {line}")
    return 2


def run(options):
    files = git_files()
    version = flutter_version()
    tests = chosen_tests(files, options.paths)
    macs, free = free_macs()
    if options.on:
        if options.on not in macs:
            raise CannotRun(f"no Mac {options.on}: there are {', '.join(macs)}")
        use = [options.on]
    else:
        use = free or macs[:1]

    left = {}
    goldens = set()
    for test in tests:
        code = text(test)
        if test in SANDBOXED:
            left[test] = "the sandbox of cluster"
        elif FSEVENTS.search(code):
            left[test] = "folder events, run alone"
        elif "matchesGoldenFile" in code:
            goldens.add(test)
    if goldens and GOLDEN_MAC not in use:
        if options.on:
            left.update({t: f"a golden, only on {GOLDEN_MAC}" for t in goldens})
        elif GOLDEN_MAC in macs:
            # Busy: its part waits there, the rest goes to the free one.
            use.append(GOLDEN_MAC)
        goldens -= set(left)
    going = [test for test in tests if test not in left]
    if not going:
        raise CannotRun("none of these files can run there:\n" + named(left))

    folder = tempfile.mkdtemp(prefix="cluster-test-")
    jobs = []

    def interrupted(number, _):
        raise SystemExit(128 + number)

    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, interrupted)
    try:
        for path in files:
            into = os.path.join(folder, path)
            os.makedirs(os.path.dirname(into), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, path), into)
        parts = split(going, goldens, use)
        # Before the first call: `cluster` sends the folder as it finds it.
        with open(os.path.join(folder, "cluster-run.sh"), "w") as script:
            script.write(REMOTE)
        for mac, part in parts.items():
            with open(os.path.join(folder, f"cluster-part-{mac}"), "w") as names:
                names.write("\n".join(part) + "\n")
        for mac, part in parts.items():
            print(f"{mac}: {len(part)} files on Flutter {version}", flush=True)
            jobs.append(Job(mac, folder, version))
        codes = {job.mac: job.wait() for job in jobs}
        bring_back(folder, parts)
        print()
        worst = max(report(mac, code) for mac, code in codes.items())
        if left:
            print(f"not run there, {len(left)}, run them here:\n{named(left)}")
        return worst
    finally:
        for job in jobs:
            job.stop()
        shutil.rmtree(folder, ignore_errors=True)


def named(left):
    return "\n".join(f"  {test} ({why})" for test, why in sorted(left.items()))


def main():
    parser = argparse.ArgumentParser(
        usage="scripts/cluster_test.py [--on <mac>] [<test file or folder>...]"
    )
    parser.add_argument("--on", metavar="<mac>")
    parser.add_argument("paths", nargs="*")
    options = parser.parse_args()
    try:
        return run(options)
    except CannotRun as why:
        print(f"cluster_test: {why}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
