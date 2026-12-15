#!/usr/bin/env python3
"""Call the app's own «Register helper» action without a click.

Registration has to happen inside the app process, so this drives the running
app through its Dart VM service, over plain HTTP, and invokes what the settings
button invokes: `AppController.registerHelper`, the whole cycle. It stops the
helper, takes the registration down and registers again, twice if the first
pass does not bring the helper up.

The invocation returns at once and the cycle goes on in the window; whether the
helper came up is for the caller to see (`scripts/restart-helper.sh`).

The VM address is read from the app's own output: the file SAQLUME_APP_LOG
names, /private/tmp/saqlume-state-app.log without it.

With --check nothing is invoked: the exit code says whether it could be. Both
wait for a window that is still starting, up to SAQLUME_REGISTER_READY seconds
(20), and for a registration the window is already running.
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request

LOG = os.environ.get("SAQLUME_APP_LOG") or "/private/tmp/saqlume-state-app.log"
# What tells about the lid; the cases of this script give their own.
IOREG = os.environ.get("SAQLUME_IOREG") or "/usr/sbin/ioreg"
READY = float(os.environ.get("SAQLUME_REGISTER_READY") or 20)
# One registration by the window itself: two passes of twenty seconds.
UNDER_WAY = 60
LIBRARY = "/app_controller.dart"
CLASS = "AppController"
SELECTOR = "registerHelper"


class NotReady(Exception):
    """Why the window cannot be asked now; it may be a moment later."""


def call(uri, method, **params):
    query = urllib.parse.urlencode(params)
    with urllib.request.urlopen(f"{uri}{method}?{query}", timeout=10) as answer:
        body = json.load(answer)
    if "error" in body:
        raise NotReady(f"{method} refused: {body['error']}")
    return body["result"]


def lid_is_closed():
    """Whether the lid is shut, by the registry's own word.

    Registering restarts the helper, and a helper restarted with the lid closed
    drops the sleep hold it is holding — which is the one moment the machine
    must not be allowed to fall asleep.
    """
    try:
        answer = subprocess.run(
            [IOREG, "-r", "-k", "AppleClamshellState", "-d", "4"],
            capture_output=True,
            text=True,
            timeout=10,
        ).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    for line in answer.splitlines():
        if "AppleClamshellState" in line:
            return line.strip().endswith("Yes")
    return False


def address():
    """The address of the Dart VM that answers now."""
    try:
        with open(LOG, encoding="utf-8", errors="replace") as log:
            text = log.read()
    except OSError as error:
        raise NotReady(f"no app log to read the VM address from: {error}")
    found = re.findall(r"http://127\.0\.0\.1:\d+/[A-Za-z0-9_=-]*/", text)
    # The log holds every address the app has ever printed there, and the app is
    # restarted often. The newest that answers is the running one; when none
    # answers, the app on screen was raised some other way — by `open` without
    # its output, say — and has no service to talk to.
    for candidate in reversed(found):
        try:
            return candidate, call(candidate, "getVM")
        except (OSError, ValueError, NotReady):
            continue
    raise NotReady(
        f"no Dart VM answers at an address in {LOG}: raise the app with "
        "SAQLUME_APP_LOG set to that file"
    )


def fields(instance):
    """The plain fields of an object, by name, as the VM writes their values."""
    return {
        one.get("name") or one.get("decl", {}).get("name"): one["value"].get(
            "valueAsString"
        )
        for one in instance.get("fields", [])
        if isinstance(one.get("value"), dict)
    }


def find():
    """The controller the button calls: the VM, the isolate, its id, fields."""
    uri, vm = address()
    isolates = vm.get("isolates") or []
    if not isolates:
        raise NotReady("the app has no isolate to talk to")
    isolate_id = isolates[0]["id"]
    isolate = call(uri, "getIsolate", isolateId=isolate_id)
    library = next(
        (
            one
            for one in isolate.get("libraries", [])
            if one.get("uri", "").endswith(LIBRARY)
        ),
        None,
    )
    if library is None:
        raise NotReady(f"the app has no library {LIBRARY}")

    # By invoking the method rather than evaluating an expression: a debug bundle
    # started on its own has no compilation service behind the VM, and `evaluate`
    # answers «No compilation service available» there. `invoke` needs none — it
    # calls a method on an object the isolate already holds.
    shelf = call(uri, "getObject", isolateId=isolate_id, objectId=library["id"])
    kind = next(
        (one for one in shelf.get("classes", []) if one.get("name") == CLASS), None
    )
    if kind is None:
        raise NotReady(f"the app has no class {CLASS}")
    living = call(
        uri, "getInstances", isolateId=isolate_id, objectId=kind["id"], limit=20
    ).get("instances", [])
    for one in living:
        held = fields(call(uri, "getObject", isolateId=isolate_id, objectId=one["id"]))
        # A controller that does not speak to the host owns no registration.
        if held.get("speaksToHost") == "true":
            return uri, isolate_id, one["id"], held
    raise NotReady(f"the app holds no {CLASS} that speaks to the host yet")


def main():
    if lid_is_closed():
        raise SystemExit(
            "the lid is closed: registering restarts the helper and would drop "
            "the sleep hold"
        )
    started = time.monotonic()
    while True:
        waited = time.monotonic() - started
        try:
            uri, isolate_id, controller, held = find()
        except (OSError, ValueError, KeyError, NotReady) as error:
            if waited >= READY:
                raise SystemExit(str(error))
        else:
            if held.get("_registeringHelper") != "true":
                break
            if waited >= UNDER_WAY:
                raise SystemExit("the window is still registering the helper")
        time.sleep(0.5)
    if "--check" in sys.argv[1:]:
        return

    try:
        answer = call(
            uri,
            "invoke",
            isolateId=isolate_id,
            targetId=controller,
            selector=SELECTOR,
            argumentIds="[]",
        )
    except (OSError, ValueError, NotReady) as error:
        raise SystemExit(str(error))
    # An error thrown by the call comes back as an answer, not as a refusal.
    if answer.get("type") == "@Error":
        raise SystemExit(f"{SELECTOR} failed: {answer.get('message')}")
    print("The window is registering the helper again.")


if __name__ == "__main__":
    sys.exit(main())
