#!/usr/bin/env python3
"""Nothing in the native tests is lost silently (task 108).

Two ways a test stops checking anything without a red line: it skips
(`XCTSkip`: no git, a socket path too long), or it is compiled out on Linux
(`#if os(macOS)`). Both are allowed only by name, with a reason, in
`native/Tests/allowed-skips.txt` and `native/Tests/macos-only.txt`. Cases
of the Linux stand-ins themselves sit under `#if os(Linux)`: macOS has the
real thing, and they are expected on Linux alone.

    test_inventory.py check --platform macos|linux --listed FILE [--dealt FILE]
        [--swift-testing LOG] LOG...

`--listed` is `swift test --list-tests` of the built bundle; the logs are
the XCTest output of the run (xctest or `swift test`, not `--parallel`,
which keeps a passing process's output to itself); `--dealt`, the cases
the run gave its processes; `--swift-testing`, the Swift Testing output.
Swift Testing cases are `@Test` functions, named `Type.function` too, and
held to the same lists. The check fails when:

- a case dealt has no line of its end in the logs (`passed`, `failed` or
  `skipped`): a name the bundle did not know runs nothing and says
  nothing, and a process killed midway leaves its case started only;

- a case skipped that `allowed-skips.txt` does not name for this platform,
  or a Swift Testing case disabled by a `.disabled` trait;
- a Swift Testing case of the run has no line of its end in its log;
- the cases the bundle has are not the cases the sources declare, less, on
  Linux, those under `#if os(macOS)` (on macOS, those under `#if os(Linux)`):
  a case gone from a run is seen;
- the cases under `#if os(macOS)` are not those `macos-only.txt` names;
- a list names a case that does not exist, or names one without a reason;
- a case sits under a condition other than `os(macOS)` or `os(Linux)`.

    test_inventory.py scan

prints what the sources declare: every case, and the macOS-only ones.

    test_inventory.py hung --listed FILE LOG...

says, in one line, the cases the logs have started and not ended and how
many of the cases listed never started: the case a step stopped at its
limit hung on, and what it never reached (task 438). A log ending in
`.jsonl` is Swift Testing's event stream: `swift test` buffers its text
written to a file, and a process stopped at its limit takes it along,
while the stream is written as the run goes.

Names are `Class.method` on both systems: XCTest on macOS writes
`-[Module.Class method]`, on Linux `Class.method` or `Module.Class.method`.
"""

import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTS = os.path.join(ROOT, "native", "Tests")
ALLOWED_SKIPS = os.path.join(TESTS, "allowed-skips.txt")
MACOS_ONLY = os.path.join(TESTS, "macos-only.txt")
PLATFORMS = ("macos", "linux")

TYPE = re.compile(r"^(?:@\w+\s+)*(?:(?:public|private|fileprivate|internal|final|open)\s+)*(class|extension|struct|enum|actor)\s+(\w+)")
CASE = re.compile(r"^    (?:@\w+(?:\([^)]*\))?\s+)*(?:(?:override|public|internal|final|nonisolated)\s+)*func\s+(test\w*)\s*\(\s*\)")
DIRECTIVE = re.compile(r"^\s*#(if|elseif|else|endif)\b(.*)$")
# Swift Testing: `@Test("title", traits…)` and the `func` that follows it.
SWIFT_TEST = re.compile(r"^\s*@Test\b(.*)$")
SWIFT_SUITE = re.compile(r"^\s*@Suite\b(.*)$")
SWIFT_FUNC = re.compile(r"\bfunc\s+(\w+)\s*\(")
SWIFT_TITLE = re.compile(r'^\(\s*"((?:[^"\\]|\\.)*)"')


class Failure(Exception):
    pass


def normalize(name):
    """`-[Module.Class method]`, `Module.Class.method`, `Module.Class/method`
    or `Class.method`: `Class.method`."""
    name = name.strip()
    bracket = re.match(r"^-\[(?:[\w]+\.)?(\w+) (\w+)\]$", name)
    if bracket:
        return f"{bracket.group(1)}.{bracket.group(2)}"
    parts = re.split(r"[./]", name)
    if len(parts) >= 2:
        return f"{parts[-2]}.{parts[-1]}"
    return name


def scan():
    """Every case the sources declare, and the condition each sits under.

    A case is a `func test…()` indented one level (four spaces, as the
    sources are formatted) in the type declared or extended last at the top
    level. Brace counting would be misled by the JSON in multi-line strings.
    XCTest runs a case only in an `XCTestCase`; the check against the
    bundle's own list is what keeps this reading honest. A Swift Testing
    case is the `func` after an `@Test`, by the same type; its log names it
    by the title the `@Test` gives, or `name()` without one.
    Returns (all, macos_only, linux_only, problems, swift, disabled): swift
    maps a Swift Testing case to the name its log gives it; disabled, the
    cases a `.disabled` trait keeps from running, its suite's too."""
    every, macos, linux, problems = set(), set(), set(), []
    swift, disabled = {}, set()
    for folder, _, files in os.walk(TESTS):
        for file in sorted(files):
            if not file.endswith(".swift"):
                continue
            path = os.path.join(folder, file)
            relative = os.path.relpath(path, ROOT)
            stack = []  # (condition, in its #else)
            owner = None
            pending = None  # the text of an @Test not yet followed by its func
            suite_off = False  # an @Suite(.disabled) waiting for its type
            owner_off = False
            with open(path, encoding="utf-8") as handle:
                for number, line in enumerate(handle, 1):
                    directive = DIRECTIVE.match(line)
                    if directive:
                        word, rest = directive.group(1), directive.group(2).strip()
                        if word == "if":
                            stack.append([rest, False])
                        elif word in ("elseif", "else"):
                            if not stack:
                                problems.append(f"{relative}:{number}: #{word} without #if")
                                continue
                            stack[-1][1] = True
                            if word == "elseif":
                                stack[-1][0] = rest
                        elif word == "endif":
                            if stack:
                                stack.pop()
                        continue
                    suite = SWIFT_SUITE.match(line)
                    if suite:
                        suite_off = ".disabled" in suite.group(1)
                    declared = TYPE.match(line)
                    if declared:
                        owner = declared.group(2)
                        owner_off, suite_off = suite_off, False
                    marked = SWIFT_TEST.match(line)
                    if marked:
                        pending = marked.group(1)
                    elif pending is not None:
                        # The attribute may run over lines up to its func.
                        pending += " " + line.strip()
                    found = CASE.match(line)
                    shown = None
                    if pending is not None and owner:
                        function = SWIFT_FUNC.search(line)
                        if function:
                            text = pending.strip()
                            pending = None
                            named = SWIFT_TITLE.match(text)
                            title, off = (named.group(1) if named else None), ".disabled" in text
                            found = function
                            shown = title if title is not None else f"{function.group(1)}()"
                            if off or owner_off:
                                disabled.add(f"{owner}.{function.group(1)}")
                    if found and owner:
                        name = f"{owner}.{found.group(1)}"
                        if shown is not None:
                            swift[name] = shown
                        only = None
                        for condition, in_else in stack:
                            if condition in ("os(macOS)", "os(Linux)") and not in_else:
                                only = "macos" if condition == "os(macOS)" else "linux"
                            else:
                                problems.append(
                                    f"{relative}:{number}: {name} is under #if {condition}"
                                    f"{' (#else)' if in_else else ''}: a case leaves a platform "
                                    "only by #if os(macOS) or #if os(Linux)")
                        every.add(name)
                        if only == "macos":
                            macos.add(name)
                        elif only == "linux":
                            linux.add(name)
    return every, macos, linux, problems, swift, disabled


def read_list(path, with_platform):
    """`[platform ]Class.method — reason` lines; `#` lines are notes."""
    entries, problems = {}, []
    relative = os.path.relpath(path, ROOT)
    if not os.path.exists(path):
        return entries, [f"{relative}: missing"]
    with open(path, encoding="utf-8") as handle:
        for number, raw in enumerate(handle, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            name, separator, reason = line.partition(" — ")
            if not separator or not reason.strip():
                problems.append(f"{relative}:{number}: no reason after ' — ': {line}")
                continue
            words = name.split()
            platform = "any"
            if with_platform:
                if len(words) != 2 or words[0] not in PLATFORMS + ("any",):
                    problems.append(f"{relative}:{number}: want 'macos|linux|any Class.method — reason': {line}")
                    continue
                platform, name = words
            elif len(words) != 1:
                problems.append(f"{relative}:{number}: want 'Class.method — reason': {line}")
                continue
            entries.setdefault(normalize(name), set()).add(platform)
    return entries, problems


FINISHED = re.compile(r"^Test Case '([^']+)' (?:passed|failed|skipped) \(")


def finished_in(logs):
    found = set()
    for log in logs:
        with open(log, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                match = FINISHED.match(line)
                if match:
                    found.add(normalize(match.group(1)))
    return found


SKIPPED = [
    re.compile(r"^Test Case '([^']+)' skipped"),
    re.compile(r"^\s*(?:\S+:\d+: )?(-\[[^\]]+\]|[\w.]+) : Test skipped"),
]


def skipped_in(logs):
    found = set()
    for log in logs:
        with open(log, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                for pattern in SKIPPED:
                    match = pattern.match(line)
                    if match:
                        found.add(normalize(match.group(1)))
    return found


def listed_in(path):
    with open(path, encoding="utf-8") as handle:
        # Swift Testing's names carry their parentheses; XCTest's do not.
        return {normalize(line.strip().removesuffix("()")) for line in handle if line.strip()}


# `✔ Test "title" passed after…`, `✘ Test name() failed…`, `➜ Test "title"
# skipped: …`; the mark differs by outcome and terminal, the words do not.
SWIFT_RESULT = re.compile(r'^\S+ Test (?:"((?:[^"\\]|\\.)*)"|(\w+\(\))) (passed|failed|skipped)\b')


def swift_results_in(logs):
    """The Swift Testing outcomes the logs tell, by the name each case is
    shown by."""
    found = {}
    for log in logs:
        with open(log, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                match = SWIFT_RESULT.match(line)
                if match:
                    shown = match.group(1) if match.group(1) is not None else match.group(2)
                    found.setdefault(shown, set()).add(match.group(3))
    return found


STARTED = re.compile(r"^Test Case '([^']+)' started\b")
SWIFT_STARTED = re.compile(r'^\S+ Test (?:"((?:[^"\\]|\\.)*)"|(\w+\(\))) started\.')


def events_in(path, started, ended):
    """The functions Swift Testing's event stream started and ended, by the
    name its text log shows them by: the title quoted, or `name()`."""
    if not os.path.exists(path):
        return
    shown = {}
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                record = json.loads(line)
            except ValueError:
                continue
            payload = record.get("payload") or {}
            if record.get("kind") == "test" and payload.get("kind") == "function":
                title = payload.get("displayName")
                shown[payload.get("id")] = f'"{title}"' if title is not None else payload.get("name")
            elif record.get("kind") == "event" and payload.get("testID") in shown:
                name = shown[payload["testID"]]
                if payload.get("kind") == "testStarted":
                    started.append(name)
                elif payload.get("kind") in ("testEnded", "testSkipped"):
                    ended.add(name)


def hung(listed_path, logs):
    """`hung: <cases started and not ended>; not reached: <count> of <count>`,
    for the step a limit stopped. Swift Testing names a case by its title
    when it has one, and the line quotes it as the log does. An XCTest case
    counts, hung or reached, only when the list has it: on Linux the log is
    a whole shard's, of every part beside the one stopped."""
    started, ended = [], set()
    for log in logs:
        if log.endswith(".jsonl"):
            events_in(log, started, ended)
            continue
        if not os.path.exists(log):
            continue
        with open(log, encoding="utf-8", errors="replace") as handle:
            for line in handle:
                line = line.rstrip("\n")
                match = STARTED.match(line)
                if match:
                    started.append(normalize(match.group(1)))
                    continue
                match = FINISHED.match(line)
                if match:
                    ended.add(normalize(match.group(1)))
                    continue
                match = SWIFT_STARTED.match(line)
                if match:
                    started.append(f'"{match.group(1)}"' if match.group(1) is not None else match.group(2))
                    continue
                match = SWIFT_RESULT.match(line)
                if match:
                    ended.add(f'"{match.group(1)}"' if match.group(1) is not None else match.group(2))
    with open(listed_path, encoding="utf-8") as handle:
        names = [line.strip() for line in handle if line.strip()]
    listed = len(names)
    xctest = {normalize(name) for name in names if "(" not in name}
    swift = sum(1 for name in names if "(" in name)
    # Only the step's own XCTest cases: the rest of a shard's log is other
    # parts', and a case cut short there is not this step's.
    left = [
        name for name in dict.fromkeys(started)
        if name not in ended and (name in xctest or name.endswith(")") or name.startswith('"'))
    ]
    begun = set(started)
    reached = len(begun & xctest) + min(swift, len({name for name in begun if name.endswith(")") or name.startswith('"')}))
    named = ", ".join(left) if left else "no case started and not ended in its log"
    return f"hung: {named}; not reached: {max(listed - reached, 0)} of its {listed} cases"


def check(platform, listed_path, logs, dealt_path=None, swift_logs=None):
    every, macos, linux, problems, swift, disabled = scan()
    skips, skip_problems = read_list(ALLOWED_SKIPS, with_platform=True)
    only, only_problems = read_list(MACOS_ONLY, with_platform=False)
    problems += skip_problems + only_problems

    for name in sorted(set(skips) - every):
        problems.append(f"allowed-skips.txt names {name}, which no source declares")
    for name in sorted(set(only) - every):
        problems.append(f"macos-only.txt names {name}, which no source declares")
    for name in sorted(macos - set(only)):
        problems.append(f"{name} is under #if os(macOS) but not in macos-only.txt")
    for name in sorted(set(only) - macos):
        problems.append(f"macos-only.txt names {name}, which is not under #if os(macOS)")

    expected = every - linux if platform == "macos" else every - macos
    listed = listed_in(listed_path)
    for name in sorted(expected - listed):
        problems.append(f"{name} is declared but the {platform} bundle does not have it")
    for name in sorted(listed - expected):
        problems.append(f"{name} is in the {platform} bundle but not where the sources were read")

    dealt = listed_in(dealt_path) if dealt_path else None
    if dealt is not None:
        finished = finished_in(logs)
        for name in sorted(dealt - set(swift) - finished):
            problems.append(f"{name} was dealt to the run and never finished")

    # Swift Testing: every case this platform runs ends in its log, none
    # skips unless allowed, and none is disabled unless allowed.
    if swift_logs is not None:
        results = swift_results_in(swift_logs)
        given = dealt if dealt is not None else expected
        for name in sorted(n for n in expected & given if n in swift):
            outcomes = results.get(swift[name], set())
            if not outcomes:
                problems.append(f"{name} (Swift Testing) never finished")
            elif "skipped" in outcomes:
                allowed = skips.get(name, set())
                if platform not in allowed and "any" not in allowed:
                    problems.append(f"{name} skipped on {platform}, and allowed-skips.txt does not allow it")
    for name in sorted(disabled & expected):
        allowed = skips.get(name, set())
        if platform not in allowed and "any" not in allowed:
            problems.append(f"{name} is disabled, and allowed-skips.txt does not allow it on {platform}")

    for name in sorted(skipped_in(logs)):
        allowed = skips.get(name, set())
        if platform not in allowed and "any" not in allowed:
            problems.append(f"{name} skipped on {platform}, and allowed-skips.txt does not allow it")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("check")
    run.add_argument("--platform", choices=PLATFORMS, required=True)
    run.add_argument("--listed", required=True)
    run.add_argument("--dealt")
    run.add_argument("--swift-testing", action="append",
                     help="the Swift Testing log; its cases must all end, none skipped unless allowed")
    run.add_argument("logs", nargs="*")
    commands.add_parser("scan")
    stopped = commands.add_parser("hung")
    stopped.add_argument("--listed", required=True)
    stopped.add_argument("logs", nargs="*")
    arguments = parser.parse_args()
    if arguments.command == "hung":
        print(hung(arguments.listed, arguments.logs))
        return 0
    if arguments.command == "scan":
        every, macos, linux, problems, _, _ = scan()
        for name in sorted(every):
            print(("macos " if name in macos else "linux " if name in linux else "both  ") + name)
        for problem in problems:
            print("problem: " + problem, file=sys.stderr)
        return 1 if problems else 0
    problems = check(arguments.platform, arguments.listed, arguments.logs, arguments.dealt,
                     arguments.swift_testing)
    for problem in problems:
        print("test inventory: " + problem)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
