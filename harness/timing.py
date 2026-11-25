"""Time a fixed window of ticks for one or more builds and print milliseconds per tick.

    python harness/timing.py baseline dist --cases lanes30 lanes60 thirty --runs 5

For each case three things are timed, each the median of --runs runs:
    idle    vehicles spawned, no orders: the game and the mods doing nothing
    driving the same vehicles under orders
and the difference, which is what driving them costs, in total and per vehicle.

The time is wall clock for the whole game update (the scenario's profiler), so it includes the
game itself and the four companion mods. The harness does no measuring during the window.
"""
import argparse
import os
import re
import statistics
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def one(build, case, mode):
    subprocess.run(
        [sys.executable, os.path.join(REPO, "harness", "run.py"), build, "sep", "--arg", f"{case}:{mode}",
         "--ticks", "6000", "--quiet"],
        check=False, stdout=subprocess.DEVNULL,
    )
    path = os.path.join(REPO, ".instance", build, "script-output", f"perf_{case}_{mode}.txt")
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    ticks = int(re.search(r"ticks = (\d+)", text).group(1))
    vehicles = int(re.search(r"vehicles = (\d+)", text).group(1))
    moving = int(re.search(r"still_moving_at_end = (\d+)", text).group(1))
    ms = float(re.search(r"([\d.]+)\s*ms", text).group(1))
    return ms / ticks, vehicles, moving


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("builds", nargs="+")
    ap.add_argument("--cases", nargs="+", default=["lanes30", "lanes60", "thirty"])
    ap.add_argument("--runs", type=int, default=5)
    args = ap.parse_args()

    print(f"{'case':10}{'build':>10}{'vehicles':>10}{'idle':>9}{'driving':>9}{'cost':>9}{'per veh':>9}{'moving':>8}   (ms per tick, median of {args.runs})")
    for case in args.cases:
        for build in args.builds:
            idle = statistics.median(one(build, case, "idle")[0] for _ in range(args.runs))
            runs = [one(build, case, "time") for _ in range(args.runs)]
            driving = statistics.median(r[0] for r in runs)
            vehicles, moving = runs[0][1], runs[0][2]
            cost = driving - idle
            print(f"{case:10}{build:>10}{vehicles:>10}{idle:>9.3f}{driving:>9.3f}{cost:>9.3f}{cost / vehicles:>9.4f}{moving:>8}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
