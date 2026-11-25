"""Run every separation case for one or more builds and print a comparison table.

    python harness/suite.py baseline fork
    python harness/suite.py fork --cases funnel shuffle
"""
import argparse
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CASES = ["funnel", "same_point", "head_on", "parked", "crossing", "circle", "regroup"]
ROWS = [
    "ended",
    "seconds_until_all_done",
    "reached_slot",
    "still_driving_at_end",
    "min_hull_gap",
    "final_overlapping_pairs",
    "overlap_pair_ticks",
    "contact_pair_ticks",
    "crowd_pair_ticks",
    "teleport_ticks",
    "teleport_distance",
    "speed_jerks",
    "gear_flips",
    "steer_flips",
    "steer_twitches",
    "impact_hits",
    "impact_damage",
    "destroyed",
]


def run_case(build, case):
    subprocess.run(
        [sys.executable, os.path.join(REPO, "harness", "run.py"), build, "sep", "--arg", case,
         "--ticks", "6000", "--quiet"],
        check=False, stdout=subprocess.DEVNULL,
    )
    path = os.path.join(REPO, ".instance", build, "script-output", f"sep_{case}.txt")
    result = {}
    if os.path.isfile(path):
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                key, _, value = line.partition(" = ")
                result[key.strip()] = value.strip()
        keep = os.path.join(REPO, ".instance", "results", build)
        os.makedirs(keep, exist_ok=True)
        for name in (f"sep_{case}.txt", f"trace_{case}.csv", f"events_{case}.csv"):
            src = os.path.join(REPO, ".instance", build, "script-output", name)
            if os.path.isfile(src):
                with open(src, "rb") as a, open(os.path.join(keep, name), "wb") as b:
                    b.write(a.read())
    else:
        result["ended"] = "NO RESULT"
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("builds", nargs="+")
    ap.add_argument("--cases", nargs="*", default=CASES)
    ap.add_argument("--wide", action="store_true", help="one build, cases as columns")
    args = ap.parse_args()

    if args.wide:
        # one build, cases as columns
        build = args.builds[0]
        results = {c: run_case(build, c) for c in args.cases}
        print(f"build: {build}")
        print(f"{'':26}" + "".join(f"{c:>11}" for c in args.cases))
        for row in ROWS:
            print(f"{row:26}" + "".join(f"{results[c].get(row, '-'):>11}" for c in args.cases))
        return 0

    for case in args.cases:
        results = {b: run_case(b, case) for b in args.builds}
        print(f"\n== {case}")
        print(f"{'':28}" + "".join(f"{b:>14}" for b in args.builds))
        for row in ROWS:
            print(f"{row:28}" + "".join(f"{results[b].get(row, '-'):>14}" for b in args.builds))
    return 0


if __name__ == "__main__":
    sys.exit(main())
