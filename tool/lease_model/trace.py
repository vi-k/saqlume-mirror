#!/usr/bin/env python3
"""Turns the traces TLC's simulation wrote (Trace.tla, trace.cfg) into the
file DeviceLeaseTraceTests replays on the code: traces.jsonl.

    trace.py <trace.cfg> <out> <tr_0_0> <tr_0_1> ...

The first line says the model's time step in seconds and the constants the
test checks against the code's; every next line is one trace, its states in
order. A state carries the step that led to it and who is live in it, and the
book: leases, queues, handovers and the countdowns of gone holders, each only
when the step changed it (`delta`). Their time left is told as the step it
runs out at, counted in ticks from the start of the trace (`absolute`), so a
tick changes nothing but a late phone's queue. SQLite (`store`) comes as
`lag`: the phones whose write failed, each with the lease (null for none) and
the queue SQLite still holds for it; a phone not in it holds what the book
does. What the book does not hold (alive, idx, moves, watch, call, renamed,
unfound) stays out: liveness comes as `live`.
"""

import json
import re
import sys

SECONDS_PER_STEP = 60


def tokens(text):
    spec = r'\s*(<<|>>|\|->|:>|@@|[()\[\]{},=]|"[^"]*"|-?\d+|[A-Za-z_][A-Za-z_0-9]*)'
    pos = 0
    text = text.rstrip()
    while pos < len(text):
        m = re.compile(spec).match(text, pos)
        if not m:
            raise ValueError(f"cannot read {text[pos:pos + 40]!r}")
        yield m.group(1)
        pos = m.end()


class Reader:
    def __init__(self, text):
        self.tokens = list(tokens(text))
        self.at = 0

    def peek(self):
        return self.tokens[self.at] if self.at < len(self.tokens) else None

    def take(self, want=None):
        tok = self.tokens[self.at]
        if want is not None and tok != want:
            raise ValueError(f"want {want!r}, have {tok!r} at {self.at}")
        self.at += 1
        return tok

    def items(self, close):
        out = []
        if self.peek() == close:
            self.take(close)
            return out
        while True:
            out.append(self.value())
            if self.take() == close:
                return out

    def value(self):
        tok = self.take()
        if tok == "<<":
            return self.items(">>")
        if tok == "{":
            return sorted(self.items("}"), key=json.dumps)
        if tok == "[":
            record = {}
            while True:
                name = self.take()
                self.take("|->")
                record[name] = self.value()
                if self.take() == "]":
                    return record
        if tok == "(":
            fun = {}
            while True:
                key = self.value()
                self.take(":>")
                fun[key] = self.value()
                if self.take() == ")":
                    return fun
        if tok.startswith('"'):
            return tok[1:-1]
        if re.fullmatch(r"-?\d+", tok):
            return int(tok)
        if tok in ("TRUE", "FALSE"):
            return tok == "TRUE"
        return tok


def states(path):
    text = open(path).read()
    blocks = re.split(r"^STATE_\d+ ==\s*$", text, flags=re.M)[1:]
    for block in blocks:
        block = block.split("\n=====")[0]
        variables = {}
        for part in re.split(r"^/\\ ", block, flags=re.M)[1:]:
            name, value = part.split(" = ", 1)
            variables[name.strip()] = Reader(value).value()
        yield variables


def absolute(trace):
    """The model's time left, told as the tick it runs out at. Zero left
    says only that the end passed: such an end keeps the tick it was given
    before, or is the tick of now."""
    tick, ends = 0, {}

    def end(key, left):
        if left > 0:
            ends[key] = tick + left
        elif ends.get(key, tick + 1) > tick:
            ends[key] = tick
        return ends[key]

    out = []
    for variables in trace:
        if variables["step"]["act"] == "tick":
            tick += 1
        out.append(compact(variables, end))
    return out


def compact(variables, end):
    def leased(kind, d, lease):
        """The lease with the tick its limit is at, as the book holds it: the
        model keeps how far past the lease's end it is (`spare`)."""
        until = end((kind, d, lease["holder"]), lease["left"])
        limit = end((kind, d, lease["holder"], "limit"), lease["left"] + lease["spare"])
        return [lease["holder"], until, lease["claim"], limit]

    step = {k: v for k, v in variables["step"].items() if k != "k"}
    state = {"step": step, "live": variables["live"]}
    leases = {d: leased("lease", d, l)
              for d, l in variables["lease"].items() if l != "None"}
    queues = {d: [[w["holder"], end(("queue", d, w["holder"]), w["left"])] for w in q]
              for d, q in variables["queue"].items() if q}
    handovers = {d: [h["to"], end(("handover", d), h["left"])]
                 for d, h in variables["handover"].items() if h != "None"}
    gone = {h: end(("gone", h), n) for h, n in variables["gone"].items() if n != "None"}
    lag = {d: {"lease": None if s == "None" else
               leased("store", d, s),
               "queue": [[w["holder"], end(("places", d, w["holder"]), w["left"])]
                         for w in variables["places"][d]]}
           for d, s in variables["store"].items()
           if s != variables["lease"][d] or variables["places"][d] != variables["queue"][d]}
    for key, value in (("lease", leases), ("queue", queues),
                       ("handover", handovers), ("gone", gone), ("lag", lag)):
        if value:
            state[key] = value
    return state


BOOK = ("live", "lease", "queue", "handover", "gone", "lag")


def delta(trace):
    """Each state after the first keeps only what its step changed: a part
    left out is as it was, an empty one is gone."""
    out, before = [], {}
    for state in trace:
        changed = {"step": state["step"]}
        for key in BOOK:
            now = state.get(key, {})
            if now != before.get(key, {}):
                changed[key] = now
        out.append(changed)
        before = state
    return out


def constants(cfg):
    found = dict(re.findall(r"^\s*(MaxTerm|Claim|Extra|Grace|GoneGrace)\s*=\s*(\d+)\s*$",
                            open(cfg).read(), flags=re.M))
    return {name: int(value) for name, value in sorted(found.items())}


def main(argv):
    cfg, out, *paths = argv
    paths.sort(key=lambda p: [int(n) for n in re.findall(r"\d+", p.rsplit("/", 1)[-1])])
    header = {"seconds_per_step": SECONDS_PER_STEP, "constants": constants(cfg)}
    with open(out, "w") as f:
        f.write(json.dumps(header, separators=(",", ":")) + "\n")
        for path in paths:
            f.write(json.dumps(delta(absolute(list(states(path)))),
                               separators=(",", ":")) + "\n")


if __name__ == "__main__":
    main(sys.argv[1:])
