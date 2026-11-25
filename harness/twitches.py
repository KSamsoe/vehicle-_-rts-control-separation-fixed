"""List the ticks at which each vehicle's steering reverses within 4 ticks (a twitch).

    python harness/twitches.py <trace.csv>
"""
import collections
import csv
import sys


def main():
    rows = collections.defaultdict(list)
    with open(sys.argv[1], newline="") as fh:
        for r in csv.DictReader(fh):
            rows[int(r["index"])].append((int(r["tick"]), float(r["orientation"])))
    for index, track in sorted(rows.items()):
        hits, last_sign, last_tick, prev = [], None, 0, track[0][1]
        for tick, o in track[1:]:
            turn = (o - prev + 0.5) % 1 - 0.5
            prev = o
            if abs(turn) > 0.002:
                sign = 1 if turn > 0 else -1
                if last_sign and last_sign != sign and tick - last_tick <= 4:
                    hits.append(tick)
                last_sign, last_tick = sign, tick
        print(index, len(hits), hits)


if __name__ == "__main__":
    main()
