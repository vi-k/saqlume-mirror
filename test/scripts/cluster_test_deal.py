"""The Deal of scripts/cluster_test.py under machines that come, go, fall
silent and come back at random. Run by cluster_test_script_test.dart."""
import importlib.util
import random
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("cluster_test", sys.argv[1])
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)
HERE, MACS = script.HERE, ["mac", "mac2"]


def world(rnd):
    kinds = [script.COMMON] * rnd.randint(0, 12) + [script.GOLDEN] * rnd.randint(0, 2)
    machines = [m for m in [HERE, *MACS] if rnd.random() < 0.8] or [HERE]
    if HERE in machines:
        kinds += [script.SANDBOXED] * rnd.randint(0, 2) + [script.ALONE] * rnd.randint(0, 1)
    if machines == ["mac2"]:
        kinds = [k for k in kinds if k == script.COMMON]
    kinds = kinds or [script.COMMON]
    portions = [script.Portion(k, "flutter", ".", [], rnd.randint(1, 100) * 10_000) for k in kinds]
    return portions, machines


def play(seed, trouble):
    """Every portion ends, whatever happens; the connected never share one."""
    rnd = random.Random(seed)
    portions, machines = world(rnd)
    deal = script.Deal(portions, machines)
    orders, doing, counted = {}, {m: [] for m in machines}, []
    asleep = {m for m in machines if rnd.random() < 0.3}
    if len(asleep) == len(machines):
        asleep.clear()

    def begin(machine, number):
        for other in machines:
            if other != machine and deal.state[other] == "run":
                assert number not in doing[other] or number in deal.done, (seed, number)
        doing[machine].append(number)

    def move(machine):
        if machine == HERE:
            if len(doing[machine]) < 3:
                n = deal.pick()
                for kind in (script.SANDBOXED, script.ALONE):
                    n = deal.next_of(kind) if n is None else n
                if n is None and not doing[machine]:
                    deal.left(machine)
                elif n is not None:
                    assert deal.claim(n, machine), (seed, n)
                    begin(machine, n)
        elif not doing[machine]:
            n = orders[machine].pop(0) if orders[machine] else None
            if n is None or not deal.claim(n, machine):
                if n is not None and (n, machine) not in deal.claimed:
                    assert not deal.finish(n, machine), (seed, n, "never let to begin")
                deal.left(machine)
            else:
                begin(machine, n)

    for step in range(20_000):
        if deal.over():
            break
        for machine in machines:
            if machine not in deal.queued and deal.state[machine] == "off" and deal.free(machine):
                assert deal.wanted(machine), (seed, machine, "not even once in its queue")
            if deal.needless(machine):
                deal.left(machine)
            elif deal.wanted(machine):
                deal.queue(machine)
                doing[machine] = []
                if machine != HERE:
                    orders[machine] = deal.order(machine)
        for machine in machines:
            if deal.state[machine] == "wait":
                assert deal.free(machine), (seed, machine, "waits for nothing")
        machine = rnd.choice(machines)
        state = deal.state[machine]
        if state == "wait" and (machine not in asleep or step > 2_000):
            deal.state[machine] = "run"
        elif state in ("run", "lost"):
            luck = rnd.random()
            if trouble and luck < 0.03 and machine != HERE and state == "run":
                deal.lost(machine)
            elif trouble and luck < 0.05 and not (state == "lost" and luck < 0.045):
                deal.crashed(machine)
                doing[machine] = []
            elif doing[machine] and (machine != HERE or luck > 0.5):
                deal.heard(machine)
                n = doing[machine].pop(0)
                if trouble and luck > 0.93:
                    deal.no_result(n, machine)
                elif deal.finish(n, machine, rnd.uniform(1, 90)):
                    counted.append(n)
            else:
                deal.heard(machine)
                move(machine)
    assert deal.over(), (seed, "never ends", deal.state, deal.done, deal.owner)
    assert len(counted) == len(set(counted)) == len(deal.done), (seed, counted)
    if not trouble:
        assert len(deal.done) == len(portions), (seed, deal.done)
    for n, machine in deal.done.items():
        only = {script.GOLDEN: (HERE, "mac"), script.SANDBOXED: (HERE,), script.ALONE: (HERE,)}
        assert machine in only.get(portions[n].kind, machines), (seed, n, machine)
    for n in deal.dead:
        assert deal.tries[n] == 2, (seed, n)
    for n in deal.hopeless():
        assert all(deal.state[m] == "out" or not deal.able(n, m) for m in machines), (seed, n)


# A portion with no result here does not wait for the lost Mac that could.
one = script.Deal([script.Portion(script.COMMON, "dart", ".", [], 1)], [HERE, "mac"])
one.state = {HERE: "run", "mac": "run"}
assert one.claim(0, HERE) and not one.no_result(0, HERE)
assert one.free(HERE) == [] and one.free("mac") == [0]
one.lost("mac")
assert one.free(HERE) == [0]

for seed in range(600):
    play(seed, trouble=False)
    play(seed, trouble=True)
print("dealt")
