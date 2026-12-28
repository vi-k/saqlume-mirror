#!/usr/bin/env python3
"""Ask the Saqlume helper one question from a shell, and print its answer.

    scripts/saqlume-ask.py <type> ['<json payload>']

An agent in a background session has no window, no Screen Recording and no
Accessibility, but it runs as the owner, and the helper's socket answers any
process of his. This is the agent's way in: one request of protocol version 1,
the answer's `payload` on stdout as JSON, and a refusal as `code: message` on
stderr with exit code 1. Which questions an agent may ask freely and which only
with the owner's word is in `.claude/skills/saqlume-agent-tools/SKILL.md`.

The socket is the helper's own unless `SAQLUME_SOCKET` names another: on macOS
in Application Support, on Linux where the installation's `places.json` says
(`$XDG_DATA_HOME/saqlume`, by default `~/.local/share/saqlume`), else in
`$XDG_RUNTIME_DIR/saqlume`. The
answer is waited for ten seconds: every route answers at once, `run_in_app`
too — a run the owner has yet to allow is answered `awaiting_owner`, and its
end is asked for later with `describe_run`. A capture is the exception: the
owner may be asked about it first, and the window waits two minutes for his
answer, two and a half at most, so `capture_screen` is waited for 165 seconds.

No dependencies beyond the standard library, like `register-helper.py`.
"""
import json
import os
import socket
import sys
import time

MAC_SOCKET = os.path.expanduser("~/Library/Application Support/Saqlume/run/helper.sock")
PROTOCOL_VERSION = 1
PATIENCE_SECONDS = 10
CAPTURE_PATIENCE_SECONDS = 165
BRIEF_PATIENCE_SECONDS = 60
USAGE = "usage: saqlume-ask.py <type> ['<json payload>']"


def absolute(value):
    """An XDG variable counts only when it names an absolute path."""
    return value if value and os.path.isabs(value) else None


def helper_socket(environ=os.environ, platform=sys.platform):
    """Where the helper listens (task 110): `SAQLUME_SOCKET`, else the
    platform's place."""
    named = environ.get("SAQLUME_SOCKET")
    if named:
        return named
    if not platform.startswith("linux"):
        return MAC_SOCKET
    home = environ.get("HOME") or os.path.expanduser("~")
    data = absolute(environ.get("XDG_DATA_HOME")) or os.path.join(home, ".local/share")
    try:
        with open(os.path.join(data, "saqlume", "places.json"), encoding="utf-8") as places:
            folder = json.load(places).get("socketFolder")
        if isinstance(folder, str) and os.path.isabs(folder):
            return os.path.join(folder, "helper.sock")
    except (OSError, ValueError):
        pass
    runtime = absolute(environ.get("XDG_RUNTIME_DIR")) or f"/run/user/{os.getuid()}"
    return os.path.join(runtime, "saqlume", "helper.sock")


def fail(code, message):
    print(f"{code}: {message}", file=sys.stderr)
    return 1


def patience(kind):
    """How long the answer to a request of this type is waited for."""
    if kind == "capture_screen":
        return CAPTURE_PATIENCE_SECONDS
    # git reads the copy and the project, and a package is written twice.
    if kind in ("start_review", "review_brief", "judge_brief"):
        return BRIEF_PATIENCE_SECONDS
    return PATIENCE_SECONDS


def read_answer(connection, request_id, deadline):
    """The line that answers `request_id`.

    A connection that never subscribed is sent no events, but a line about
    something else is skipped rather than taken for the answer: the id is the
    only thing that ties an answer to its question on this protocol. Every
    line the helper writes is a JSON object, so one that is not is as broken
    as one that is not JSON at all.
    """
    pending = b""
    while True:
        while b"\n" in pending:
            line, pending = pending.split(b"\n", 1)
            if not line.strip():
                continue
            answer = json.loads(line)
            if not isinstance(answer, dict):
                raise ValueError("the helper answered with a line that is not a JSON object")
            if answer.get("request_id") == request_id:
                return answer
        left = deadline - time.monotonic()
        if left <= 0:
            raise socket.timeout()
        connection.settimeout(left)
        chunk = connection.recv(65536)
        if not chunk:
            raise ConnectionError("the helper closed the connection without an answer")
        pending += chunk


def main(arguments):
    if len(arguments) not in (1, 2) or arguments[0] in ("-h", "--help"):
        print(USAGE, file=sys.stderr)
        return 2
    kind = arguments[0]
    try:
        payload = json.loads(arguments[1]) if len(arguments) == 2 else {}
    except json.JSONDecodeError as error:
        print(f"the payload is not JSON: {error}", file=sys.stderr)
        return 2
    if not isinstance(payload, dict):
        print("the payload must be a JSON object", file=sys.stderr)
        return 2

    request_id = f"saqlume-ask-{os.getpid()}-{time.time_ns()}"
    request = {
        "protocol_version": PROTOCOL_VERSION,
        "request_id": request_id,
        "type": kind,
        "payload": payload,
    }
    path = helper_socket()
    wait = patience(kind)
    deadline = time.monotonic() + wait
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
            connection.settimeout(wait)
            connection.connect(path)
            connection.sendall(json.dumps(request).encode("utf-8") + b"\n")
            answer = read_answer(connection, request_id, deadline)
    except socket.timeout:
        return fail("timed_out", f"the helper did not answer in {wait} s")
    except (FileNotFoundError, ConnectionRefusedError) as error:
        return fail("no_helper", f"nothing answers at {path}: {error.strerror}")
    except (OSError, ValueError) as error:
        return fail("helper_unreachable", str(error))

    error = answer.get("error")
    if isinstance(error, dict):
        return fail(error.get("code", "unknown"), error.get("message", ""))
    if error is not None:
        # Not the protocol's shape, so it has no code to give: it is said
        # as it came rather than lost.
        return fail("unknown", json.dumps(error, ensure_ascii=False))
    print(json.dumps(answer.get("payload"), ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
