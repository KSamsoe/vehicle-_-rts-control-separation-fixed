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
EXTRA = ["big", "cars", "convoy"]
SCENERY = ["corridor", "rocks", "hug"]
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
    "scenery_hits",
    "scenery_damage",
    "scenery_destroyed",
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


ENDED_RANK = {"all_done": 0, "deadlock": 1, "timeout": 2, "NO RESULT": 3}


def worst(runs):
    """Combine several runs of one case into the worst value seen for each row."""
    if len(runs) == 1:
        return runs[0]
    out = {}
    for row in ROWS:
        values = [r.get(row, "-") for r in runs]
        if row == "ended":
            out[row] = max(values, key=lambda v: ENDED_RANK.get(v, 3))
        elif row == "reached_slot":
            out[row] = min(values, key=lambda v: int(v.split("/")[0]) if "/" in v else -1)
        elif row == "seconds_until_all_done":
            out[row] = "never" if "never" in values or "-" in values else f"{max(float(v) for v in values):.1f}"
        elif row == "min_hull_gap":
            nums = [float(v) for v in values if v != "-"]
            out[row] = f"{min(nums):.3f}" if nums else "-"
        else:
            nums = [float(v) for v in values if v != "-"]
            if not nums:
                out[row] = "-"
            else:
                top = max(nums)
                out[row] = f"{top:.2f}" if row == "teleport_distance" else f"{top:.0f}"
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("builds", nargs="+")
    ap.add_argument("--cases", nargs="*", default=CASES)
    ap.add_argument("--extra", action="store_true", help="run the extra cases (big, cars, convoy) instead")
    ap.add_argument("--scenery", action="store_true", help="run the cases with walls and rocks instead")
    ap.add_argument("--wide", action="store_true", help="one build, cases as columns")
    ap.add_argument("--repeat", type=int, default=1, help="runs per case; the worst value of each row is shown")
    args = ap.parse_args()
    if args.extra:
        args.cases = EXTRA
    if args.scenery:
        args.cases = SCENERY

    if args.wide:
        # one build, cases as columns; with --repeat, the worst value seen in any run
        build = args.builds[0]
        results = {c: worst([run_case(build, c) for _ in range(args.repeat)]) for c in args.cases}
        print(f"build: {build}")
        print(f"{'':26}" + "".join(f"{c:>11}" for c in args.cases))
        for row in ROWS:
            print(f"{row:26}" + "".join(f"{results[c].get(row, '-'):>11}" for c in args.cases))
        return 0

    for case in args.cases:
        results = {b: worst([run_case(b, case) for _ in range(args.repeat)]) for b in args.builds}
        print(f"\n== {case}")
        print(f"{'':28}" + "".join(f"{b:>14}" for b in args.builds))
        for row in ROWS:
            print(f"{row:28}" + "".join(f"{results[b].get(row, '-'):>14}" for b in args.builds))
    return 0


if __name__ == "__main__":
    sys.exit(main())
