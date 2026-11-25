"""Draw two runs of the same scenario side by side, same scale and same view.

    python harness/compare.py <before.csv> <after.csv> <out.png> [--scale N] [--every N]
                              [--circle x,y,r ...] [--hline y ...]

Left is the first trace, right the second. Each vehicle is one coloured track from its start
(dot) to where it ended (bright hull, white dot on the nose). --circle and --hline draw scenery
(rocks, walls) that the traces do not record.
"""
import argparse
import csv
import math

from plot import COLORS, Canvas, hull


def load(path):
    tracks = {}
    with open(path, newline="") as fh:
        for row in csv.DictReader(fh):
            tracks.setdefault(int(row["index"]), []).append(
                (int(row["tick"]), float(row["x"]), float(row["y"]), float(row["orientation"])))
    return tracks


def render(tracks, bounds, scale, every, circles, hlines):
    minx, miny, maxx, maxy = bounds
    cv = Canvas(int((maxx - minx) * scale), int((maxy - miny) * scale))

    def px(x, y):
        return (x - minx) * scale, (y - miny) * scale

    grid = (38, 41, 48)
    gx = math.ceil(minx / 5) * 5
    while gx < maxx:
        x, _ = px(gx, 0)
        cv.line(x, 0, x, cv.h - 1, grid)
        gx += 5
    gy = math.ceil(miny / 5) * 5
    while gy < maxy:
        _, y = px(0, gy)
        cv.line(0, y, cv.w - 1, y, grid)
        gy += 5

    scenery = (120, 110, 95)
    for cx, cy, r in circles:
        steps = 48
        for s in range(steps):
            a0, a1 = 2 * math.pi * s / steps, 2 * math.pi * (s + 1) / steps
            cv.line(*px(cx + r * math.cos(a0), cy + r * math.sin(a0)),
                    *px(cx + r * math.cos(a1), cy + r * math.sin(a1)), scenery)
    for y in hlines:
        for dy in (-0.5, 0.5):
            cv.line(*px(minx, y + dy), *px(maxx, y + dy), scenery)

    for idx, tr in sorted(tracks.items()):
        c = COLORS[(idx - 1) % len(COLORS)]
        dim = tuple(int(v * 0.45) for v in c)
        first = tr[0][0]
        for t, x, y, o in tr:
            if every and (t - first) % every == 0 and t != tr[-1][0]:
                h = hull(x, y, o)
                for i in range(4):
                    cv.line(*px(*h[i]), *px(*h[(i + 1) % 4]), dim)
    for idx, tr in sorted(tracks.items()):
        c = COLORS[(idx - 1) % len(COLORS)]
        for (_, x0, y0, _), (_, x1, y1, _) in zip(tr, tr[1:]):
            cv.line(*px(x0, y0), *px(x1, y1), c)
    for idx, tr in sorted(tracks.items()):
        c = COLORS[(idx - 1) % len(COLORS)]
        _, x, y, o = tr[-1]
        h = hull(x, y, o)
        for i in range(4):
            for off in (0, 1):                      # two pixels thick
                a, b = px(*h[i]), px(*h[(i + 1) % 4])
                cv.line(a[0] + off, a[1], b[0] + off, b[1], c)
                cv.line(a[0], a[1] + off, b[0], b[1] + off, c)
        a = o * 2 * math.pi
        cv.disc(*map(int, px(x + math.sin(a) * 1.3, y - math.cos(a) * 1.3)), 2, (255, 255, 255))
        cv.disc(*map(int, px(tr[0][1], tr[0][2])), 3, c)
    return cv


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("before")
    ap.add_argument("after")
    ap.add_argument("out")
    ap.add_argument("--scale", type=int, default=12)
    ap.add_argument("--every", type=int, default=0, help="faint hull outline every N ticks (0: none)")
    ap.add_argument("--circle", action="append", default=[])
    ap.add_argument("--hline", action="append", default=[], type=float)
    ap.add_argument("--pad", type=float, default=4)
    args = ap.parse_args()

    a, b = load(args.before), load(args.after)
    pts = [(x, y) for tracks in (a, b) for tr in tracks.values() for _, x, y, _ in tr]
    bounds = (min(p[0] for p in pts) - args.pad, min(p[1] for p in pts) - args.pad,
              max(p[0] for p in pts) + args.pad, max(p[1] for p in pts) + args.pad)
    circles = [tuple(float(v) for v in c.split(",")) for c in args.circle]
    left = render(a, bounds, args.scale, args.every, circles, args.hline)
    right = render(b, bounds, args.scale, args.every, circles, args.hline)

    gap = 14
    out = Canvas(left.w + gap + right.w, left.h, bg=(70, 74, 82))
    for y in range(left.h):
        row = y * out.w * 3
        out.px[row:row + left.w * 3] = left.px[y * left.w * 3:(y + 1) * left.w * 3]
        start = row + (left.w + gap) * 3
        out.px[start:start + right.w * 3] = right.px[y * right.w * 3:(y + 1) * right.w * 3]
    out.save(args.out)
    last_a = max(tr[-1][0] for tr in a.values())
    last_b = max(tr[-1][0] for tr in b.values())
    print(f"wrote {args.out} {out.w}x{out.h}; before ran to tick {last_a}, after to tick {last_b}; right panel starts at x={left.w + gap}")


if __name__ == "__main__":
    main()
