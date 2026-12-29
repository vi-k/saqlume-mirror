#!/usr/bin/env python3
"""Runs the Dart and Flutter tests of a project on every free Mac at once.

Usage: cluster_test.py [--on here|<mac>]... [<test file or folder>...]

With no paths it takes the whole suite, the packages' too. The run stands in
the queue of this Mac (`saqlume-run`) and in that of the other Macs
(`cluster`, a command of the owner's own that sends a folder and a command to
one of them) at the same time. The files are cut into portions; whichever
machine gives a place first begins, the others join as they come free, and the
run leaves a queue once nothing is left to take there. `--on` keeps it to the
machines named.

Every machine tests the same code: a snapshot of this working copy taken at
the start, uncommitted edits and new files included, what git ignores left
out. It is a repository of one commit, for the cases that ask git about the
project. A case that needs something built beforehand is skipped in it, as in a
fresh clone.

Not every file may go everywhere:
  - those the sandbox of `cluster` breaks (no `ps`, no /private/tmp, no
    /Volumes) run here only. They are listed in `.cluster-test-here` at the
    root of the project, a path a line, and in its git settings:
    git config --add cluster-test.here <file>
  - goldens run here or on GOLDEN_MAC: another macOS draws a few pixels of
    them its own way (measured 2026-12-28);
  - those tagged `fsevents` run here, one at a time, with nothing beside them.

Flutter is of the version the project names (.fvmrc, then CI), from fvm. The
logs come to cluster-test/ in the git folder of the copy, a folder a run, the
last ten kept; how long each file took is remembered beside them, in the main
copy's, to cut the next run into even portions; the pictures of a failed
golden come beside its test.

It is a look at an edit, not the full check: nothing is written down as
passed, and landing and scripts/check_main.sh do not know of it.

A project's code leaves this Mac, so only the project this script lies in is
taken, and those under the folders of CLUSTER_TEST_PROJECTS (divided by `:`).

Exit codes: 0 every file passed; 1 a case failed; 2 some file has no result,
the words say why; 143 the owner stopped the run here or on a Mac, and it is
not to be begun again without their word; 128+n interrupted by signal n.

How the machines share the portions (task 617). A job going on a Mac can be
told nothing more, so its order is fixed as it is sent: GOLDEN_MAC goes from
the end of the list, where the goldens lie, any other from its beginning. This
Mac can be told, so it takes from the middle, or towards the only Mac that
runs. A Mac says each portion before it begins it; one that is taken already
gets its job stopped. The worker is this same file, called with `--worker`,
and it speaks to the run in lines of JSON after MARK.
"""
import argparse
import base64
import collections
import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import traceback

SCRIPT = os.path.realpath(__file__)
HERE = "here"
GOLDEN_MAC = "mac"
RUN = ".cluster-test-run"
LIST = ".cluster-test-here"
MARK = "@cluster-test "
LOGS_KEPT = 10

COMMON, GOLDEN, SANDBOXED, ALONE = "common", "golden", "here", "alone"
# What this Mac runs at once, a `flutter test` a lane. Three for the portions
# all share: one compiles its files one by one, and at its end waits for the
# slowest with the cores idle (measured 2026-12-29: one lane took 17 minutes
# for what a single `flutter test` does in 12). The last is for those of the
# sandbox, which wait more than they compute.
SHARED_LANES = (0, 1, 2)
SANDBOXED_LANE = 3
PORTIONS = 12
FEWEST = 4
# How fast a machine is beside the others until it has done a portion: this
# Mac, an M1 Pro and an M1. PACE makes it bytes of tests a second.
SPEED = {HERE: 5, "mac": 3, "mac2": 2}
PACE = 11_000
# A file not timed yet weighs its size and this, for its compiling and start.
FILE_COST = 10_000
# Sending, `pub get` and the first start of Flutter take a Mac about as long.
WORTH_SENDING = 60
# A worker says it is alive every BEAT seconds; silent for LOST, its Mac is.
BEAT = float(os.environ.get("CLUSTER_TEST_BEAT", 15))
LOST = float(os.environ.get("CLUSTER_TEST_LOST", 120))
# Silent for so long, it is waited for no more, even with work only it may do.
GONE = float(os.environ.get("CLUSTER_TEST_GONE", 600))
STOP_LIMIT = 15
PICTURES_LIMIT = 5_000_000
LOG_LIMIT = 3_000_000

FSEVENTS = re.compile(r"""["']fsevents["']""")
FOR_A_SYSTEM = re.compile(r"^@TestOn\(", re.M)
JOB = re.compile(r"^\[(\d+)\] ")
# What `cluster` says of a job somebody stopped.
STOPPED = re.compile(r"^\[\d+\] (остановлена|снята до старта)")
STOPPED_HERE = "stopped by the owner"
# Where git works, said by a hook this run may be called from: with them a git
# in the snapshot would write into the owner's repository.
GIT_PLACES = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR",
              "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX")
SANDBOX = re.compile(r"Operation not permitted|PathAccessException")


class CannotRun(Exception):
    pass


class OwnerStopped(Exception):
    pass


Portion = collections.namedtuple("Portion", "kind tool package files weight")


class Deal:
    """Who takes which portion. It knows neither time nor processes: whoever
    calls it says what happened, and asks what to do."""

    def __init__(self, portions, machines):
        self.portions = portions
        # off, wait (in a queue), run, stop (being stopped), lost, out.
        self.state = {machine: "off" for machine in machines}
        self.owner = {}
        self.done = {}
        self.dead = set()
        self.claimed = set()
        self.bad = collections.defaultdict(set)
        self.held = {}      # what a lost machine was doing
        self.queued = set()
        self.tries = collections.Counter()
        self.crashes = collections.Counter()
        self.work = collections.Counter()
        self.spent = collections.Counter()

    # What a machine may take.

    def able(self, number, machine):
        kind = self.portions[number].kind
        if self.state.get(machine, "out") == "out":
            return False
        if kind == COMMON:
            return True
        return machine == HERE or (kind == GOLDEN and machine == GOLDEN_MAC)

    def fits(self, number, machine):
        """Able, and not the one it had no result on while another is able
        and not lost."""
        if not self.able(number, machine):
            return False
        bad = self.bad[number]
        return machine not in bad or not any(
            self.able(number, other) for other in self.state
            if other not in bad and self.state[other] != "lost"
        )

    def unclaimed(self, number):
        return not (number in self.owner or number in self.done or number in self.dead)

    def free(self, machine):
        return [
            number for number in range(len(self.portions))
            if self.unclaimed(number) and self.fits(number, machine)
        ]

    def order(self, mac):
        """The order of a Mac, fixed as its job is sent."""
        free = self.free(mac)
        return free[::-1] if mac == GOLDEN_MAC else free

    # What this Mac takes next.

    def pick(self):
        """A portion for this Mac among those the others take too: farthest
        from where they are going."""
        free = [n for n in self.free(HERE) if self.portions[n].kind in (COMMON, GOLDEN)]
        if not free:
            return None
        running = [m for m in self.state if m != HERE and self.state[m] == "run"]
        last = [m for m in running if m == GOLDEN_MAC]
        first = [m for m in running if m != GOLDEN_MAC]
        if bool(last) != bool(first):
            # Towards the one that runs. The outermost portion is kept till
            # the end: the other begins with it, if it gets a place.
            if last:
                return free[1] if len(free) > 1 else free[0]
            return free[-2] if len(free) > 1 else free[-1]
        weight = {n: self.portions[n].weight for n in free}
        ends = [m for m in self.state if m not in (HERE, GOLDEN_MAC)]
        from_first = sum(self.rate(m) for m in first or ends) or self.rate("mac2")
        from_last = self.rate(GOLDEN_MAC)
        mine = [
            n for n, machine in [*self.owner.items(), *self.done.items()]
            if machine == HERE and self.portions[n].kind in (COMMON, GOLDEN)
        ]
        if mine:
            between = [n for n in free if min(mine) < n < max(mine)]
            if between:
                return between[len(between) // 2]
            before = [n for n in free if n < min(mine)]
            after = [n for n in free if n > max(mine)]
            if not before or not after:
                return before[-1] if before else after[0]
            wait_before = sum(weight[n] for n in before) / from_first
            wait_after = sum(weight[n] for n in after) / from_last
            return before[-1] if wait_before >= wait_after else after[0]
        # The middle of this Mac's share, where the shares would meet.
        own = self.rate(HERE)
        goal = sum(weight.values()) * (from_first + own / 2) / (from_first + own + from_last)
        gone = 0
        for number in free:
            gone += weight[number]
            if gone >= goal:
                return number
        return free[-1]

    def next_of(self, kind):
        return next((n for n in self.free(HERE) if self.portions[n].kind == kind), None)

    def rate(self, machine):
        """Weight a second: measured, or guessed from those measured."""
        if self.spent[machine]:
            return self.work[machine] / self.spent[machine]
        known = [self.work[m] / self.spent[m] / SPEED.get(m, 2) for m in self.spent if self.spent[m]]
        return SPEED.get(machine, 2) * (sum(known) / len(known) if known else PACE)

    # What happened.

    def queue(self, machine):
        self.queued.add(machine)
        self.state[machine] = "wait"

    def claim(self, number, machine):
        if not (self.unclaimed(number) and self.fits(number, machine)):
            return False
        self.owner[number] = machine
        self.claimed.add((number, machine))
        return True

    def finish(self, number, machine, seconds=0):
        """True when the result counts: the first, of one let to begin it."""
        if (number, machine) not in self.claimed or number in self.done or number in self.dead:
            return False
        self.owner.pop(number, None)
        self.done[number] = machine
        if self.portions[number].kind in (COMMON, GOLDEN) and seconds > 0:
            self.work[machine] += self.portions[number].weight
            self.spent[machine] += seconds
        return True

    def no_result(self, number, machine):
        """True when the portion is given up: twice without a result."""
        if (number, machine) not in self.claimed or number in self.done or number in self.dead:
            return False
        if self.owner.get(number) == machine:
            del self.owner[number]
        self.bad[number].add(machine)
        self.tries[number] += 1
        if self.tries[number] < 2:
            return False
        self.owner.pop(number, None)
        self.dead.add(number)
        return True

    def give_back(self, machine):
        for number in [n for n, owner in self.owner.items() if owner == machine]:
            del self.owner[number]

    def left(self, machine, state="off"):
        self.give_back(machine)
        self.state[machine] = state

    def crashed(self, machine):
        self.crashes[machine] += 1
        self.left(machine, "off" if self.crashes[machine] < 2 else "out")

    def lost(self, machine):
        self.held[machine] = [n for n, owner in self.owner.items() if owner == machine]
        self.left(machine, "lost")

    def heard(self, machine):
        """A lost one is back, still at what nobody has taken from it since."""
        if self.state[machine] == "lost":
            self.state[machine] = "run"
            for number in self.held.pop(machine):
                if self.unclaimed(number):
                    self.owner[number] = machine

    # What to do.

    def wanted(self, machine):
        """Whether a machine that neither waits nor runs goes into its queue."""
        if self.state[machine] != "off":
            return False
        free = self.free(machine)
        # The first time always: `cluster` may name its Macs when this one
        # is at work already.
        if not free or machine == HERE or machine not in self.queued:
            return bool(free)
        running = [m for m in self.state if self.state[m] == "run"]
        if any(not any(self.fits(n, m) for m in running) for n in free):
            return True
        left = sum(self.portions[n].weight for n in free)
        return left / sum(self.rate(m) for m in [*running, machine]) > WORTH_SENDING

    def needless(self, machine):
        return self.state[machine] == "wait" and not self.free(machine)

    def hopeless(self):
        return [
            n for n in range(len(self.portions))
            if self.unclaimed(n) and not any(self.able(n, m) for m in self.state)
        ]

    def over(self):
        ended = len(self.done) + len(self.dead)
        return ended + len(self.hopeless()) == len(self.portions)


# The worker: in a job's folder on a Mac, or here under `saqlume-run`.


def results(path, folder, files):
    """The cases of each file by the JSON of `flutter test`, and its end: None
    when it did not come to one, else whether it calls the run a success."""
    found = {file: {"passed": 0, "skipped": 0, "failed": [], "seconds": 0} for file in files}
    suites, tests, begun, success = {}, {}, {}, None
    try:
        lines = open(path, encoding="utf-8", errors="replace")
    except OSError:
        return found, None
    with lines:
        for line in lines:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if not isinstance(event, dict):
                continue
            kind = event.get("type")
            if kind == "suite":
                whole = os.path.join(folder, event["suite"].get("path") or "")
                suites[event["suite"]["id"]] = os.path.relpath(
                    os.path.realpath(whole), os.path.realpath(folder))
            elif kind == "testStart":
                suite = event["test"]["suiteID"]
                tests[event["test"]["id"]] = (suite, event["test"]["name"])
                begun.setdefault(suites.get(suite), event.get("time", 0))
            elif kind == "testDone":
                suite, name = tests.get(event["testID"], (None, "?"))
                passed = event.get("result") == "success"
                path = suites.get(suite, "?")
                if path in found:
                    took = event.get("time", 0) - begun.get(path, 0)
                    found[path]["seconds"] = round(took / 1000, 1)
                if passed and event.get("hidden"):
                    continue
                file = found.setdefault(
                    path, {"passed": 0, "skipped": 0, "failed": [], "seconds": 0})
                if not passed:
                    file["failed"].append(name)
                elif event.get("skipped"):
                    file["skipped"] += 1
                else:
                    file["passed"] += 1
            elif kind == "done":
                success = event.get("success")
    return found, success


class Worker:
    def __init__(self, machine):
        self.machine = machine
        self.top = os.path.dirname(os.path.dirname(SCRIPT))
        with open(os.path.join(self.top, RUN, "plan.json"), encoding="utf-8") as plan:
            self.plan = json.load(plan)
        self.lock = threading.Lock()
        self.children = set()
        self.stopping = False
        self.got = set()
        self.repositories = set()
        self.sdk = None

    def say(self, kind, **words):
        line = MARK + json.dumps({"kind": kind, **words}) + "\n"
        try:
            with self.lock:
                sys.stdout.write(line)
                sys.stdout.flush()
        except (OSError, ValueError):
            self.stop()

    def beat(self):
        while True:
            time.sleep(BEAT)
            self.say("beat")

    def find_sdk(self):
        version = self.plan["flutter"]
        if self.machine != HERE:
            # On those Macs fvm sets its folder up at the first call.
            try:
                subprocess.run(["fvm", "--version"], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except OSError:
                pass
        sdk = os.path.expanduser(f"~/fvm/versions/{version}/bin")
        if os.access(os.path.join(sdk, "flutter"), os.X_OK):
            return sdk
        own = shutil.which("flutter")
        if own and own_flutter() == version:
            return os.path.dirname(own)
        get = f"fvm install {version}"
        if self.machine != HERE:
            get = f"cluster --on {self.machine} {get}"
        self.say("fail", why=f"no Flutter {version} there: {get}")
        return None

    def call(self, words, folder, log):
        environment = {
            name: value for name, value in os.environ.items()
            if not name.startswith("CLUSTER_TEST_") and name not in GIT_PLACES
        }
        environment["TZ"] = "UTC"
        environment["PATH"] = self.sdk + os.pathsep + environment.get("PATH", "")
        words = [os.path.join(self.sdk, words[0]), *words[1:]]
        with open(log, "ab") as out:
            with self.lock:
                if self.stopping:
                    return None
                child = subprocess.Popen(words, cwd=folder, env=environment,
                                         stdin=subprocess.DEVNULL, stdout=out, stderr=out)
                self.children.add(child)
            code = child.wait()
        with self.lock:
            self.children.discard(child)
        return None if self.stopping else code

    def make_repository(self, top):
        """Of the snapshot at `top`, all of it in one commit. Without git the
        cases go on: few of them ask it."""
        if top in self.repositories:
            return
        self.repositories.add(top)
        environment = {name: value for name, value in os.environ.items() if name not in GIT_PLACES}
        call = ["git", "-c", "user.name=cluster-test", "-c", "user.email=cluster-test@example.invalid",
                "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false", "-c", "gc.auto=0",
                "-c", "core.looseCompression=0"]
        try:
            for words in (["init", "-q"], ["add", "-Af", "--", ".", f":!{RUN}"],
                          ["commit", "-q", "--allow-empty", "-m", "snapshot"]):
                subprocess.run([*call, *words], cwd=top, env=environment, check=True,
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL)
            with open(os.path.join(top, ".git", "info", "exclude"), "a", encoding="utf-8") as file:
                file.write(f"/{RUN}/\n")
        except (OSError, subprocess.CalledProcessError):
            pass

    def run(self, number, top, jobs=None):
        """One portion in the snapshot at `top`, `jobs` files at once. False:
        this machine cannot."""
        try:
            return self.go(number, top, jobs)
        except Exception:     # a full disk, say: silent, it would be waited for
            self.say("done", portion=number, code=None, ended=False, files={}, seconds=0,
                     log=traceback.format_exc(), pictures={}, big=[])
            return True

    def go(self, number, top, jobs):
        portion = self.plan["portions"][number]
        self.say("start", portion=number)
        began = time.monotonic()
        self.make_repository(top)
        folder = os.path.normpath(os.path.join(top, portion["package"]))
        log = os.path.join(top, RUN, f"{number}.log")
        events = os.path.join(top, RUN, f"{number}.json")
        for old in (log, events):
            if os.path.exists(old):
                os.remove(old)
        if folder not in self.got:
            code = self.call(["flutter", "pub", "get"], folder, log)
            if code is None:
                return False
            if code:
                self.say("fail", why=f"flutter pub get ended with {code}: {tail(log)}")
                return False
            self.got.add(folder)
            os.remove(log)
        since = time.time() - 1
        words = ["flutter", "test", "--no-pub"] if portion["tool"] == "flutter" else ["dart", "test"]
        words += ["--reporter", "failures-only", "--file-reporter", f"json:{events}"]
        if portion["kind"] == ALONE:
            jobs = 1
        if jobs:
            words.append(f"--concurrency={jobs}")
        code = self.call([*words, *portion["files"]], folder, log)
        if code is None:
            return False
        files, success = results(events, folder, portion["files"])
        failed = any(file["failed"] for file in files.values())
        ran = any(file["passed"] or file["skipped"] for file in files.values())
        # Red with no failed case is the tool's own failure, but for a
        # portion where no file had a case: `flutter test` ends that in red.
        ended = success is not None and (code == 0 or failed or not ran)
        pictures, big = self.pictures(folder, top, since)
        self.say("done", portion=number, code=code, ended=ended, files=files,
                 seconds=round(time.monotonic() - began, 1), log=tail(log, LOG_LIMIT),
                 pictures=pictures, big=big)
        return True

    def pictures(self, folder, top, since):
        """What failed goldens drew, by path from the root of the project."""
        found, big, size = {}, [], 0
        for where, folders, names in os.walk(folder):
            folders[:] = [f for f in folders if f not in (".dart_tool", "build", ".git", RUN)]
            if os.path.basename(where) != "failures":
                continue
            for name in names:
                path = os.path.join(where, name)
                if os.path.getmtime(path) < since:
                    continue
                known = os.path.relpath(path, top)
                size += os.path.getsize(path)
                if size > PICTURES_LIMIT:
                    big.append(known)
                    continue
                with open(path, "rb") as picture:
                    found[known] = base64.b64encode(picture.read()).decode()
        return found, big

    def stop(self, *_):
        """Ends what it started, and itself."""
        self.stopping = True
        children = list(self.children)
        for child in children:
            child.terminate()
        until = time.monotonic() + 5
        for child in children:
            try:
                child.wait(max(0.1, until - time.monotonic()))
            except subprocess.TimeoutExpired:
                child.kill()
        self.clean()
        os._exit(143)

    def clean(self):
        """On a Mac: what the run built, or its folder keeps it for a week."""
        if self.machine == HERE:
            return
        for package in {".", *(portion["package"] for portion in self.plan["portions"])}:
            for made in ("build", ".dart_tool"):
                shutil.rmtree(os.path.join(self.top, package, made), ignore_errors=True)
        shutil.rmtree(os.path.join(self.top, ".git"), ignore_errors=True)

    def on_a_mac(self, order):
        for number in order:
            if not self.run(number, self.top):
                break
        self.say("bye")
        self.clean()

    def on_this_mac(self, folder):
        """Portions as the run says them, a line each. A lane has a copy of
        the snapshot of its own: two runs in one folder meet on `.dart_tool`."""
        for line in iter(sys.stdin.readline, ""):
            asked = json.loads(line)
            top = os.path.join(folder, f"copy-{asked['lane']}")
            if not os.path.isdir(top):
                clone = ["cp", "-Rc"] if sys.platform == "darwin" else ["cp", "-R"]
                subprocess.run([*clone, self.top, top], check=True)
            threading.Thread(target=self.run, args=(asked["run"], top, asked["jobs"]),
                             daemon=True).start()
        # The run is over, or is no more.
        if self.children:
            self.stop()

    def work(self, words):
        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(number, self.stop)
        self.say("ready")
        threading.Thread(target=self.beat, daemon=True).start()
        self.sdk = self.find_sdk()
        if self.sdk is None:
            return 3
        if self.machine == HERE:
            self.on_this_mac(words[0])
        else:
            self.on_a_mac([int(number) for number in words[0].split(",")])
        return 0


def tail(path, limit=2000):
    try:
        with open(path, "rb") as file:
            size = file.seek(0, os.SEEK_END)
            file.seek(max(0, size - limit))
            return file.read().decode(errors="replace").strip()
    except OSError:
        return ""


def take_a_place(words):
    """`saqlume-run` queues the sessions of its window alone; a run from a
    plain terminal stands in the queue of files, as scripts/check.sh does."""
    shell = os.path.join(os.path.dirname(SCRIPT), "check_queue.sh")
    if (os.environ.get("SAQLUME_RUN_PLACE") or os.environ.get("CLUSTER_TEST_PLACED")
            or not os.path.isfile(shell)):
        return
    os.environ["CLUSTER_TEST_PLACED"] = "1"
    sys.stdout.flush()
    os.execv("/bin/bash", ["/bin/bash", "-c", '. "$0"; take_check_slot "$1"; shift; "$@"',
                           shell, os.environ.get("CLUSTER_TEST_LABEL", "tests"),
                           sys.executable, SCRIPT, "--worker", *words])


# The run.


def git(*words, where=None):
    asked = subprocess.run(["git", *words], cwd=where, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE)
    if asked.returncode:
        raise CannotRun(asked.stderr.decode(errors="replace").strip())
    return asked.stdout.decode()


def repository(folder):
    """The main copy of the repository, whatever worktree `folder` is in."""
    common = os.path.realpath(
        git("rev-parse", "--path-format=absolute", "--git-common-dir", where=folder).strip())
    return os.path.dirname(common) if os.path.basename(common) == ".git" else common


def inside(path, folder):
    return folder == "." or path == folder or path.startswith(folder.rstrip("/") + "/")


def own_flutter():
    """The version of the `flutter` in PATH."""
    try:
        said = subprocess.run(["flutter", "--version"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    found = re.search(r"^Flutter (\S+)", said.stdout.decode(errors="replace"), re.M)
    return found and found[1]


class Project:
    def __init__(self):
        self.root = os.path.realpath(git("rev-parse", "--show-toplevel").strip())
        self.logs = os.path.join(git("rev-parse", "--absolute-git-dir").strip(), "cluster-test")
        # One for all the worktrees.
        self.times = os.path.join(
            git("rev-parse", "--path-format=absolute", "--git-common-dir").strip(),
            "cluster-test", "times.json")
        self.main = repository(self.root)
        self.name = os.path.basename(self.main)
        self.allow()
        listed = git("ls-files", "-coz", "--exclude-standard", where=self.root).split("\0")
        self.files = sorted({p for p in listed if p and os.path.isfile(self.at(p))})
        self.known = set(self.files)
        self.packages = sorted(
            (os.path.dirname(p) for p in self.files if os.path.basename(p) == "pubspec.yaml"),
            key=len, reverse=True)

    def allow(self):
        tops = [os.path.realpath(os.path.expanduser(top))
                for top in os.environ.get("CLUSTER_TEST_PROJECTS", "").split(os.pathsep) if top]
        if any(inside(self.main, top) for top in tops):
            return
        try:
            if repository(os.path.dirname(SCRIPT)) == self.main:
                return
        except CannotRun:
            pass
        raise CannotRun(
            f"{self.root} is none of the projects whose code may go to the other Macs"
            f" ({', '.join(tops) or 'CLUSTER_TEST_PROJECTS names none'})."
            " Run its tests here, or ask the owner")

    def at(self, path):
        return os.path.join(self.root, path)

    def text(self, path):
        with open(self.at(path), encoding="utf-8", errors="replace") as file:
            return file.read()

    def known_times(self):
        """How many seconds each file took the last times."""
        try:
            with open(self.times, encoding="utf-8") as file:
                times = json.load(file)
            return {path: float(took) for path, took in times.items() if float(took) > 0}
        except (OSError, ValueError, TypeError, AttributeError):
            return {}

    def remember(self, took):
        times = self.known_times()
        for path, seconds in took.items():
            times[path] = round((times.get(path, seconds) + seconds) / 2, 1)
        times = {path: seconds for path, seconds in times.items() if path in self.known}
        try:
            os.makedirs(os.path.dirname(self.times), exist_ok=True)
            with open(f"{self.times}.{os.getpid()}", "w", encoding="utf-8") as file:
                json.dump(times, file)
            os.replace(file.name, self.times)
        except OSError:
            pass     # the next run weighs the files by their size

    def weights(self, tests):
        """By the time each took, and for those not timed by the size, as
        much as so many bytes of the timed ones took."""
        size = {test: os.path.getsize(self.at(test)) + FILE_COST for test in tests}
        times = {test: took for test, took in self.known_times().items() if test in size}
        if not times:
            return size
        bytes_a_second = sum(size[test] for test in times) / sum(times.values())
        return {test: round(times[test] * bytes_a_second) if test in times else size[test]
                for test in tests}

    def package_of(self, test):
        return next((p for p in self.packages if not p or test.startswith(p + "/")), None)

    def tool_of(self, package):
        pubspec = self.text(os.path.join(package, "pubspec.yaml"))
        return "flutter" if re.search(r"^\s+sdk:\s*flutter\s*$", pubspec, re.M) else "dart"

    def tests(self, asked):
        found = [p for p in self.files
                 if p.endswith("_test.dart") and self.package_of(p) is not None]
        if not asked:
            return [p for p in found if inside(p, os.path.join(self.package_of(p), "test"))]
        chosen = set()
        for name in asked:
            path = os.path.relpath(os.path.realpath(name), self.root)
            under = [p for p in found if inside(p, path)]
            if not under:
                raise CannotRun(f"no tests at {name}")
            chosen.update(under)
        return sorted(chosen)

    def only_here(self, tests):
        """Those of `tests` the sandbox of `cluster` breaks."""
        listed = []
        if LIST in self.known:
            listed = [line.split("#")[0].strip() for line in self.text(LIST).splitlines()]
        set_up = subprocess.run(["git", "config", "--get-all", "cluster-test.here"],
                                cwd=self.root, stdout=subprocess.PIPE)
        listed += set_up.stdout.decode().splitlines()
        listed = [path for path in listed if path]
        for path in listed:
            if not any(inside(known, path) for known in self.files):
                print(f"{LIST} or cluster-test.here names {path}, which is not in this copy")
        return {test for test in tests if any(inside(test, path) for path in listed)}

    def flutter(self):
        if ".fvmrc" in self.known:
            found = re.search(r'"flutter"\s*:\s*"(\d[^"]*)"', self.text(".fvmrc"))
            if found:
                return found[1]
        for path in self.files:
            if re.match(r"\.github/workflows/[^/]+\.ya?ml$", path):
                found = re.search(
                    r"^\s*(?:FLUTTER_VERSION|flutter-version):\s*['\"]?(\d+\.\d+\.\d+)",
                    self.text(path), re.M)
                if found:
                    return found[1]
        version = own_flutter()
        if not version:
            raise CannotRun("which Flutter? Neither .fvmrc nor CI names one,"
                            " and there is no `flutter` in PATH")
        return version

    def overrides(self):
        """Overrides of packages git does not have: the snapshot would be
        tested with other packages than this copy is."""
        return [path for path in (os.path.join(p, "pubspec_overrides.yaml") for p in self.packages)
                if os.path.isfile(self.at(path)) and path not in self.known]


def cut(project, tests):
    """The portions, those every machine may take first, the goldens next."""
    here = project.only_here(tests)
    groups = collections.defaultdict(list)
    for test in tests:
        text = project.text(test)
        kind = (ALONE if FSEVENTS.search(text) else SANDBOXED if test in here
                else GOLDEN if "matchesGoldenFile" in text else COMMON)
        groups[kind, project.package_of(test)].append(test)
    weight = project.weights(tests)
    shared = sum(weight[t] for (kind, _), group in groups.items()
                 if kind in (COMMON, GOLDEN) for t in group)
    kinds = [COMMON, GOLDEN, SANDBOXED, ALONE]
    portions = []
    for kind, package in sorted(groups, key=lambda key: (kinds.index(key[0]), key[1])):
        group = groups[kind, package]
        count = 1
        if kind in (COMMON, GOLDEN):
            part = sum(weight[test] for test in group) / shared
            count = max(1, min(round(PORTIONS * part), len(group) // FEWEST))
        parts = [[] for _ in range(count)]
        load = [0] * count
        for test in sorted(group, key=lambda t: (-weight[t], t)):
            lightest = load.index(min(load))
            parts[lightest].append(test)
            load[lightest] += weight[test]
        # The longest first, as they came: begun last, one holds up the rest.
        portions += [
            Portion(kind, project.tool_of(package), package or ".",
                    [os.path.relpath(test, package or ".") for test in part], load[at])
            for at, part in enumerate(parts)
        ]
    return portions


class Client:
    """A call of `saqlume-run` or `cluster`. What it says comes to `events` as
    (client, kind, what): its words, its worker's messages, and its end."""

    def __init__(self, machine, words, events, cwd, stdin=subprocess.DEVNULL, environment=None):
        self.machine = machine
        self.events = events
        self.number = None
        self.asked = False
        self.last = ""
        self.heard = time.monotonic()
        # Out of the terminal's group: at Ctrl+C it is this run that stops
        # them, in its own order.
        self.process = subprocess.Popen(
            words, cwd=cwd, env=environment, stdin=stdin, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, start_new_session=True)
        # Apart: a word of `cluster` may come in the middle of a job's line.
        self.readers = [
            threading.Thread(target=self._read, args=(pipe, main), daemon=True)
            for pipe, main in ((self.process.stdout, True), (self.process.stderr, False))
        ]
        for reader in self.readers:
            reader.start()
        threading.Thread(target=self._end, daemon=True).start()

    def _read(self, pipe, main):
        for raw in pipe:
            line = raw.decode(errors="replace").rstrip()
            if main:
                self.heard = time.monotonic()
                if line.startswith(MARK):
                    try:
                        self.events.put((self, "said", json.loads(line[len(MARK):])))
                    except ValueError:
                        pass
                    continue
            if line:
                number = JOB.match(line)
                if number:
                    self.number = number[1]
                self.last = line
                self.events.put((self, "word", line))

    def _end(self):
        code = self.process.wait()
        for reader in self.readers:
            reader.join(5)
        self.events.put((self, "end", code))

    def tell(self, **words):
        try:
            self.process.stdin.write((json.dumps(words) + "\n").encode())
            self.process.stdin.flush()
        except OSError:
            pass     # it is gone, and its end is on the way

    def signal(self, number):
        try:
            os.killpg(self.process.pid, number)
        except (ProcessLookupError, PermissionError):
            pass

    def close(self):
        """Nothing more for the worker here: it ends by itself."""
        self.asked = True
        try:
            self.process.stdin.close()
        except OSError:
            pass


class Run:
    def __init__(self, project, portions, version, only):
        self.project = project
        self.portions = portions
        self.version = version
        self.events = queue.Queue()
        self.clients = {}
        self.lanes = {}
        self.stops = []
        self.left_there = []
        self.found = {}
        self.pictures = []
        self.reasons = {}
        self.unnamed = not only       # the Macs are yet to be asked for
        self.deal = Deal(portions, only or [HERE])
        self.folder = os.path.realpath(tempfile.mkdtemp(prefix="cluster-test-"))
        self.snapshot = os.path.join(self.folder, "snapshot")
        self.logs = os.path.join(
            project.logs, f"{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}")

    def say(self, line):
        print(line, flush=True)

    def take_snapshot(self):
        for path in self.project.files:
            into = os.path.join(self.snapshot, path)
            os.makedirs(os.path.dirname(into), exist_ok=True)
            try:
                shutil.copy2(self.project.at(path), into)
            except FileNotFoundError:
                pass     # deleted since git listed it
        own = os.path.join(self.snapshot, RUN)
        os.makedirs(own)
        shutil.copy2(SCRIPT, os.path.join(own, "cluster_test.py"))
        shell = os.path.join(os.path.dirname(SCRIPT), "check_queue.sh")
        if os.path.isfile(shell):
            shutil.copy2(shell, own)
        with open(os.path.join(own, "plan.json"), "w", encoding="utf-8") as plan:
            json.dump({"flutter": self.version,
                       "portions": [portion._asdict() for portion in self.portions]}, plan)

    def make_logs(self):
        os.makedirs(self.logs)
        runs = sorted(name for name in os.listdir(self.project.logs)
                      if re.fullmatch(r"\d{8}-\d{6}-\d+", name))
        for old in runs[:-LOGS_KEPT]:
            shutil.rmtree(os.path.join(self.project.logs, old), ignore_errors=True)

    # The machines.

    def ask_for_macs(self):
        """The Macs `cluster` has, asked for while this Mac may begin."""
        try:
            asked = subprocess.run(["cluster", "hosts"], stdin=subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
            said = asked.stdout.decode(errors="replace")
            macs = re.findall(r"^(\S+): .+$", said, re.M)
            why = None if macs and not asked.returncode else said.strip() or "no answer"
        except FileNotFoundError:
            why = "no `cluster` command on this Mac"
        except subprocess.TimeoutExpired:
            why = "`cluster hosts` did not answer in a minute"
        self.events.put((None, "macs", (macs if why is None else [], why)))

    def start(self, machine):
        worker = [sys.executable, os.path.join(self.snapshot, RUN, "cluster_test.py"), "--worker"]
        label = f"tests of {self.project.name}"
        if machine == HERE:
            wrapper = os.environ.get("SAQLUME_RUN_BIN")
            if wrapper is None:
                wrapper = os.path.expanduser(
                    "~/Library/Application Support/Saqlume/bin/saqlume-run")
            words = [*worker, HERE, self.folder]
            if wrapper and os.access(wrapper, os.X_OK):
                words = [wrapper, "--label", label, "--", *words]
            self.lanes = dict.fromkeys((*SHARED_LANES, SANDBOXED_LANE))
            client = Client(machine, words, self.events, self.project.root, subprocess.PIPE,
                            {**os.environ, "CLUSTER_TEST_LABEL": label})
        else:
            order = ",".join(str(number) for number in self.deal.order(machine))
            name = re.sub(r"[^\w.+-]", "-", self.project.name)
            # The first words are for the eye: `cluster list` shows them.
            command = (f": tests of {name}; exec python3 {RUN}/cluster_test.py"
                       f" --worker {machine} {order}")
            words = ["cluster", "--on", machine, "--yes", command]
            try:
                client = Client(machine, words, self.events, self.snapshot)
            except OSError as why:
                self.drop(machine, str(why))
                return
        self.clients[machine] = client
        self.deal.queue(machine)

    def drop(self, machine, why):
        self.reasons[machine] = why
        self.deal.left(machine, "out")
        self.say(f"{machine}: out of this run: {why}")

    def stop(self, client):
        if client.asked:
            return
        client.asked = True
        self.deal.left(client.machine, "stop")
        thread = threading.Thread(target=self._stop, args=(client,), daemon=True)
        thread.start()
        self.stops.append(thread)

    def _stop(self, client):
        if client.machine == HERE:
            # The wrapper hands TERM on and waits for the worker.
            client.process.terminate()
            try:
                client.process.wait(STOP_LIMIT)
            except subprocess.TimeoutExpired:
                pass
            client.signal(signal.SIGKILL)
            return
        self.stop_job(client)
        # What the job made is not wanted back.
        client.signal(signal.SIGTERM)

    def stop_job(self, client):
        until = time.monotonic() + STOP_LIMIT
        while client.number is None and time.monotonic() < until:
            if client.process.poll() is not None:
                return
            time.sleep(0.1)
        if client.number is None:
            return
        try:
            stopped = subprocess.run(
                ["cluster", "stop", client.number], stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=STOP_LIMIT)
            if stopped.returncode == 0:
                return
        except (OSError, subprocess.TimeoutExpired):
            pass
        self.left_there.append((client.machine, client.number))

    # What happens.

    def feed(self):
        """Work for the free lanes of this Mac."""
        client = self.clients.get(HERE)
        if self.deal.state.get(HERE) != "run" or client.asked:
            return
        if any(n is not None and self.portions[n].kind == ALONE for n in self.lanes.values()):
            return
        for lane in SHARED_LANES:
            if self.lanes[lane] is None:
                self.give(client, lane, self.deal.pick())
        if self.lanes[SANDBOXED_LANE] is None:
            self.give(client, SANDBOXED_LANE, self.deal.next_of(SANDBOXED))
        if all(number is None for number in self.lanes.values()):
            self.give(client, 0, self.deal.next_of(ALONE))
            if self.lanes[0] is None:
                self.deal.state[HERE] = "stop"
                client.close()

    def give(self, client, lane, number):
        if number is not None and self.deal.claim(number, HERE):
            self.lanes[lane] = number
            # A part of what `flutter test` takes by itself, but for the last.
            last = self.deal.pick() is None and self.shared_lanes_busy() == 1
            part = max(1, ((os.cpu_count() or 1) - 2) // len(SHARED_LANES))
            shared = lane in SHARED_LANES and not last
            client.tell(run=number, lane=lane, jobs=part if shared else None)

    def shared_lanes_busy(self):
        return sum(self.lanes[lane] is not None for lane in SHARED_LANES)

    def handle(self, client, kind, what):
        machine = client.machine
        if kind == "word":
            self.say(f"{machine}: {what}")
            stopped = STOPPED_HERE in what if machine == HERE else STOPPED.match(what)
            if stopped and not client.asked:
                raise OwnerStopped(f"the owner stopped the run on {machine}")
        elif kind == "end":
            if self.clients.get(machine) is not client:
                return
            del self.clients[machine]
            if client.asked:
                if self.deal.state[machine] != "out":
                    self.deal.left(machine)
            elif self.deal.state[machine] != "out":
                why = client.last or f"ended with code {what}"
                if client.number:
                    # The call is gone; the job may be there still.
                    thread = threading.Thread(target=self.stop_job, args=(client,), daemon=True)
                    thread.start()
                    self.stops.append(thread)
                self.deal.crashed(machine)
                if self.deal.state[machine] == "out":
                    self.drop(machine, f"ended twice with work left, code {what}: {why}")
                else:
                    self.say(f"{machine}: ended with work left, code {what}: {why}")
        elif kind == "said":
            self.deal.heard(machine)
            self.message(client, what)

    def message(self, client, what):
        machine, kind = client.machine, what["kind"]
        if kind == "ready":
            if self.deal.state[machine] == "wait":
                self.deal.state[machine] = "run"
                self.say(f"{machine}: has a place, begins")
        elif kind == "start":
            number = what["portion"]
            if machine != HERE and not client.asked and not self.deal.claim(number, machine):
                if self.deal.owner.get(number) != machine:
                    self.stop(client)
                    return
            if not client.asked:
                self.say(f"{machine}: portion {number + 1} of {len(self.portions)},"
                         f" files: {len(self.portions[number].files)}")
        elif kind == "done":
            self.result(machine, what)
        elif kind == "fail":
            if self.deal.state[machine] == "out":
                return
            if machine == HERE:
                self.stop(client)     # or it keeps its place to the end
            client.asked = True
            self.drop(machine, what["why"])
        elif kind == "bye":
            client.asked = True
            if self.deal.state[machine] != "out":
                self.deal.left(machine, "stop")
            client.signal(signal.SIGTERM)

    def result(self, machine, what):
        number, seconds = what["portion"], what["seconds"]
        if machine == HERE:
            # Beside another, it took but a part of this Mac's time.
            seconds /= max(1, self.shared_lanes_busy())
            for lane, running in self.lanes.items():
                if running == number:
                    self.lanes[lane] = None
        name = f"{number + 1:02}-{machine}.log"
        path = os.path.join(self.logs, name)
        if not what["ended"]:
            if ((number, machine) in self.deal.claimed
                    and number not in self.deal.done and number not in self.deal.dead):
                with open(path, "w", encoding="utf-8") as log:
                    log.write(what["log"] + "\n")
                given_up = self.deal.no_result(number, machine)
                self.say(f"{machine}: portion {number + 1} has no result, code {what['code']},"
                         f" {'given up' if given_up else 'once more'}: {path}")
                self.found[number] = {"machine": machine, "files": {}, "log": path}
            return
        if not self.deal.finish(number, machine, seconds):
            return
        with open(path, "w", encoding="utf-8") as log:
            log.write(what["log"] + "\n")
        self.found[number] = {"machine": machine, "files": what["files"], "log": path,
                              "sandbox": machine != HERE and bool(SANDBOX.search(what["log"]))}
        self.pictures += what["big"]
        for known, picture in what["pictures"].items():
            self.bring(known, picture)
        self.say(f"{machine}: portion {number + 1} done in {what['seconds']:.0f} s:"
                 f" {counted(what['files'].values())};"
                 f" portions left: {len(self.portions) - len(self.deal.done)}")
        for file, cases in what["files"].items():
            for case in cases["failed"]:
                self.say(f"  {self.whole(number, file)}: {case}")

    def whole(self, number, file):
        """A file of a portion by its path from the root of the project."""
        return os.path.normpath(os.path.join(self.portions[number].package, file))

    def bring(self, known, picture):
        into = os.path.normpath(self.project.at(known))
        if inside(into, self.project.root) and known not in self.project.known:
            os.makedirs(os.path.dirname(into), exist_ok=True)
            with open(into, "wb") as file:
                file.write(base64.b64decode(picture))

    def step(self):
        for machine in list(self.deal.state):
            client = self.clients.get(machine)
            if self.deal.needless(machine):
                self.say(f"{machine}: nothing left for it, leaves the queue")
                self.stop(client)
            elif self.deal.wanted(machine) and client is None:
                self.start(machine)
            elif (machine != HERE and self.deal.state[machine] == "run"
                    and time.monotonic() - client.heard > LOST):
                self.deal.lost(machine)
                self.say(f"{machine}: silent for {LOST:.0f} s, its portion goes to another")
            elif (self.deal.state[machine] == "lost"
                    and time.monotonic() - client.heard > GONE):
                self.stop(client)
                self.drop(machine, f"silent for {GONE:.0f} s")
        self.feed()

    def go(self):
        self.take_snapshot()
        self.make_logs()
        if self.unnamed:
            threading.Thread(target=self.ask_for_macs, daemon=True).start()
        while True:
            self.step()
            if self.deal.over() and not self.unnamed:
                return
            # With this Mac alone enough, the Macs need no answer.
            if len(self.deal.done) + len(self.deal.dead) == len(self.portions):
                return
            try:
                client, kind, what = self.events.get(timeout=1)
            except queue.Empty:
                continue
            if kind == "macs":
                self.unnamed = False
                macs, why = what
                for mac in macs:
                    self.deal.state[mac] = "off"
                if why:
                    self.reasons["cluster"] = why
                    self.say(f"cluster: only this Mac runs the tests: {why}")
            else:
                self.handle(client, kind, what)

    def end(self):
        """Stops all that goes, and leaves nothing behind."""
        for client in list(self.clients.values()):
            self.stop(client)
        until = time.monotonic() + 2 * STOP_LIMIT + 5
        for thread in self.stops:
            thread.join(max(0, until - time.monotonic()))
        for client in list(self.clients.values()):
            if client.machine == HERE:
                try:
                    client.process.wait(5)     # told to end, or stopped
                except subprocess.TimeoutExpired:
                    pass
            client.signal(signal.SIGKILL)
        shutil.rmtree(self.folder, ignore_errors=True)
        for machine, number in self.left_there:
            self.say(f"{machine}: job {number} may still go there: cluster stop {number}")

    def remember(self):
        self.project.remember({
            self.whole(number, file): cases["seconds"]
            for number in self.deal.done for file, cases in self.found[number]["files"].items()
            if cases["seconds"] and not cases["failed"]
        })

    def report(self, seconds):
        self.say("")
        failed, foreign, silent, sandbox, every = [], [], [], False, []
        by_machine = collections.defaultdict(list)
        for number, portion in enumerate(self.portions):
            found = self.found.get(number) if number in self.deal.done else None
            for file in portion.files:
                cases = found and found["files"].get(file)
                if found and (cases["passed"] or cases["skipped"] or cases["failed"]):
                    continue
                path = self.whole(number, file)
                if found and FOR_A_SYSTEM.search(self.snapshot_text(path)):
                    foreign.append(path)
                elif found:
                    silent.append((path, f"no case ran on {found['machine']}", found["log"]))
                elif number in self.deal.dead:
                    log = self.found[number]["log"]
                    silent.append((path, "the run broke off twice", log))
                else:
                    silent.append((path, "no machine could take it", None))
            if found:
                by_machine[found["machine"]].append(number)
                every += found["files"].values()
                for file, cases in found["files"].items():
                    if cases["failed"]:
                        failed.append((self.whole(number, file), found, cases["failed"]))
                        sandbox = sandbox or found["sandbox"]
        for machine, numbers in by_machine.items():
            files = [c for n in numbers for c in self.found[n]["files"].values()]
            self.say(f"{machine}: portions: {len(numbers)}, {counted(files)}")
        for machine, why in self.reasons.items():
            self.say(f"{machine} took no part or left: {why}")
        for path in foreign:
            self.say(f"for another system (@TestOn), not run: {path}")
        for path in self.pictures:
            self.say(f"a picture too large to bring: {path}")
        for path, why, log in silent:
            self.say(f"NO RESULT {path}: {why}{', ' + log if log else ''}")
        for number in sorted(self.deal.dead):
            log = self.found[number]["log"]
            self.say(f"the end of {log}:")
            for line in tail(log).splitlines()[-15:]:
                self.say(f"  {line}")
        for path, found, cases in failed:
            self.say(f"FAILED {path} on {found['machine']}, {found['log']}")
            for case in cases:
                self.say(f"  {case}")
        if sandbox:
            self.say(f"It looks like the sandbox of the Macs: run the failed files with --on {HERE};"
                     f" if they pass, add them to {LIST}"
                     " or to `git config --add cluster-test.here <file>`")
        verdict = "tests failed" if failed else "not every file has a result" if silent else "all tests passed"
        self.say(f"{verdict}: {counted(every)}, {seconds // 60:.0f}m{seconds % 60:02.0f}s;"
                 f" logs: {self.logs}")
        return 1 if failed else 2 if silent else 0

    def snapshot_text(self, path):
        try:
            with open(os.path.join(self.snapshot, path), encoding="utf-8", errors="replace") as file:
                return file.read()
        except OSError:
            return ""


def counted(files):
    files = list(files)
    failed = sum(len(file["failed"]) for file in files)
    skipped = sum(file["skipped"] for file in files)
    words = f"files: {len(files)}, passed: {sum(file['passed'] for file in files)}"
    if skipped:
        words += f", skipped: {skipped}"
    return words + (f", failed: {failed}" if failed else "")


def run(options):
    project = Project()
    overrides = project.overrides()
    if overrides:
        raise CannotRun(f"git does not have {', '.join(overrides)}:"
                        " other packages would be tested than in this copy")
    tests = project.tests(options.paths)
    if not tests:
        raise CannotRun("no Dart tests in this project")

    def interrupted(number, _):
        raise SystemExit(128 + number)

    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, interrupted)
    began = time.monotonic()
    work = Run(project, cut(project, tests), project.flutter(), list(dict.fromkeys(options.on)))
    try:
        print(f"files: {len(tests)}, portions: {len(work.portions)}, Flutter {work.version}",
              flush=True)
        work.go()
        work.remember()
        return work.report(time.monotonic() - began)
    except OwnerStopped as why:
        print(f"{why}: everything else is stopped too."
              " Begin nothing again, here or there, without their word", flush=True)
        return 143
    finally:
        # A second Ctrl+C must not leave the jobs behind.
        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(number, signal.SIG_IGN)
        work.end()


def main():
    if sys.argv[1:2] == ["--worker"]:
        if sys.argv[2] == HERE:
            take_a_place(sys.argv[2:])
        return Worker(sys.argv[2]).work(sys.argv[3:])
    parser = argparse.ArgumentParser(prog="cluster-test", add_help=False)
    parser.add_argument("-h", "--help", action="store_true")
    parser.add_argument("--on", metavar="<machine>", action="append", default=[])
    parser.add_argument("paths", nargs="*")
    options = parser.parse_args()
    if options.help:
        print(__doc__.strip())
        return 0
    try:
        return run(options)
    except CannotRun as why:
        print(f"cluster-test: {why}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
