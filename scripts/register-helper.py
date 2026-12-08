#!/usr/bin/env python3
"""Call the app's own «Register helper» action without a click.

A rebuild of the debug bundle breaks the helper's SMAppService registration:
the service is bound to the binary's signature, and `launchctl kickstart` is
then refused by AMFI. The only cure is registering again, and registration has
to happen inside the app process — so this drives the running app through its
Dart VM service, over plain HTTP, and evaluates the one call the settings
button makes.

Reads the VM address from /private/tmp/saqlume-state-app.log, which is where
the app's output goes when it is raised for this purpose.
"""
import json
import re
import subprocess
import sys
import urllib.parse
import urllib.request

LOG = "/private/tmp/saqlume-state-app.log"
LIBRARY = "native_control.dart"
CLASS = "NativeControl"
SELECTOR = "registerHelper"


def call(uri, method, **params):
    query = urllib.parse.urlencode(params)
    with urllib.request.urlopen(f"{uri}{method}?{query}", timeout=10) as answer:
        body = json.load(answer)
    if "error" in body:
        raise SystemExit(f"{method} refused: {body['error']}")
    return body["result"]


def lid_is_closed():
    """Whether the lid is shut, by the registry's own word.

    Registering restarts the helper, and a helper restarted with the lid closed
    drops the sleep hold it is holding — which is the one moment the machine
    must not be allowed to fall asleep.
    """
    try:
        answer = subprocess.run(
            ["/usr/sbin/ioreg", "-r", "-k", "AppleClamshellState", "-d", "4"],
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


def main():
    if lid_is_closed():
        raise SystemExit(
            "the lid is closed: registering restarts the helper and would drop "
            "the sleep hold"
        )
    try:
        text = open(LOG, encoding="utf-8", errors="replace").read()
    except OSError as error:
        raise SystemExit(f"no app log to read the VM address from: {error}")
    found = re.findall(r"http://127\.0\.0\.1:\d+/[A-Za-z0-9_=-]*/", text)
    if not found:
        raise SystemExit("the app log carries no Dart VM address")
    # The log holds every address the app has ever printed there, and the app is
    # restarted often. The newest that answers is the running one; when none
    # answers, the app on screen was raised some other way — by `open`, say — and
    # has no service to talk to.
    uri, vm = None, None
    for candidate in reversed(found):
        try:
            vm = call(candidate, "getVM")
        except Exception:
            continue
        uri = candidate
        break
    if uri is None or vm is None:
        raise SystemExit(
            "no Dart VM answers at the addresses in the log: raise the app with "
            "its output going to " + LOG
        )
    isolates = vm.get("isolates") or []
    if not isolates:
        raise SystemExit("the app has no isolate to talk to")
    isolate_id = isolates[0]["id"]
    isolate = call(uri, "getIsolate", isolateId=isolate_id)
    library = next(
        (one for one in isolate.get("libraries", []) if one.get("uri", "").endswith(LIBRARY)),
        None,
    )
    if library is None:
        raise SystemExit(f"the app has no library {LIBRARY}")

    # By invoking the method rather than evaluating an expression: a debug bundle
    # started on its own has no compilation service behind the VM, and `evaluate`
    # answers «No compilation service available» there. `invoke` needs none — it
    # calls a method on an object the isolate already holds, and the channel
    # object is a `const` one the controller made at startup.
    shelf = call(uri, "getObject", isolateId=isolate_id, objectId=library["id"])
    channel = next(
        (one for one in shelf.get("classes", []) if one.get("name") == CLASS), None
    )
    if channel is None:
        raise SystemExit(f"the app has no class {CLASS}")
    living = call(
        uri, "getInstances", isolateId=isolate_id, objectId=channel["id"], limit=5
    ).get("instances", [])
    if not living:
        raise SystemExit(f"the app holds no {CLASS} to ask")

    print("Calling the existing Register helper action without UI clicks.")
    call(
        uri,
        "invoke",
        isolateId=isolate_id,
        targetId=living[0]["id"],
        selector=SELECTOR,
        argumentIds="[]",
    )
    print("Registration action finished.")


if __name__ == "__main__":
    sys.exit(main())
