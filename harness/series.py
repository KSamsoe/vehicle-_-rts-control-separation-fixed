"""Print one vehicle's per-tick series from a trace CSV, compactly.

    python harness/series.py <trace.csv> <index> [--from T] [--to T] [--step N]
"""
import argparse
import csv


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("index", type=int)
    ap.add_argument("--from", dest="t0", type=int, default=0)
    ap.add_argument("--to", dest="t1", type=int, default=10 ** 9)
    ap.add_argument("--step", type=int, default=1)
    args = ap.parse_args()
    prev = None
    with open(args.trace, newline="") as fh:
        for row in csv.DictReader(fh):
            t = int(row["tick"])
            if int(row["index"]) != args.index or not (args.t0 <= t <= args.t1):
                continue
            o = float(row["orientation"])
            turn = 0.0 if prev is None else ((o - prev + 0.5) % 1 - 0.5)
            prev = o
            if (t - args.t0) % args.step == 0:
                print(f"{t:5d} x={float(row['x']):7.2f} y={float(row['y']):7.2f} o={o:.4f} turn={turn:+.4f} "
                      f"v={float(row['speed']):+.4f} d={row['dist_to_target']}")


if __name__ == "__main__":
    main()
