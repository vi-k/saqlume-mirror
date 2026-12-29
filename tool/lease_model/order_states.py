"""Sorts the variables of each state of a TLC counterexample by name.

TLC prints the variables of a state in an order of its own, which is not the
same in every folder it runs in (#601): the recorded counterexample and the
one found now are compared by what the states say, not by that order.

Usage: order_states.py < counterexample > ordered
"""

import sys


def ordered(text):
    lines, state = [], []

    def flush():
        lines.extend(line for variable in sorted(state) for line in variable)
        state.clear()

    for line in text.splitlines():
        if line.startswith("/\\ "):
            state.append([line])
        elif state and line.startswith(" "):
            state[-1].append(line)  # a value TLC broke over several lines
        else:
            flush()
            lines.append(line)
    flush()
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.stdout.write(ordered(sys.stdin.read()))
