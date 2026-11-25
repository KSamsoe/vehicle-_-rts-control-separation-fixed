"""Draw a trace CSV as a PNG: one coloured track per vehicle, hull outlines along the way.

    python harness/plot.py <trace.csv> <out.png> [--from TICK] [--to TICK] [--every N]

No dependencies: writes the PNG by hand.
"""
import argparse
import csv
import math
import struct
import zlib

COLORS = [
    (230, 60, 60), (60, 140, 240), (60, 190, 90), (240, 170, 40),
    (170, 90, 220), (40, 200, 200), (240, 110, 180), (150, 150, 150),
]
HW, HL = 0.9, 1.3


class Canvas:
    def __init__(self, w, h, bg=(24, 26, 30)):
        self.w, self.h = w, h
        self.px = bytearray(bg * (w * h))

    def dot(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            i = (y * self.w + x) * 3
            self.px[i:i + 3] = bytes(c)

    def line(self, x0, y0, x1, y1, c):
        steps = int(max(abs(x1 - x0), abs(y1 - y0))) + 1
        for s in range(steps + 1):
            t = s / steps
            self.dot(int(round(x0 + (x1 - x0) * t)), int(round(y0 + (y1 - y0) * t)), c)

    def disc(self, x, y, r, c):
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                if dx * dx + dy * dy <= r * r:
                    self.dot(int(x) + dx, int(y) + dy, c)

    def save(self, path):
        raw = b"".join(b"\x00" + bytes(self.px[y * self.w * 3:(y + 1) * self.w * 3]) for y in range(self.h))

        def chunk(tag, data):
            body = tag + data
            return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

        with open(path, "wb") as fh:
            fh.write(b"\x89PNG\r\n\x1a\n")
            fh.write(chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0)))
            fh.write(chunk(b"IDAT", zlib.compress(raw, 6)))
            fh.write(chunk(b"IEND", b""))


def hull(x, y, o):
    a = o * 2 * math.pi
    fx, fy = math.sin(a), -math.cos(a)
    rx, ry = -fy, fx
    return [
        (x + fx * HL + rx * HW, y + fy * HL + ry * HW),
        (x + fx * HL - rx * HW, y + fy * HL - ry * HW),
        (x - fx * HL - rx * HW, y - fy * HL - ry * HW),
        (x - fx * HL + rx * HW, y - fy * HL + ry * HW),
    ]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("out")
    ap.add_argument("--from", dest="t0", type=int, default=0)
    ap.add_argument("--to", dest="t1", type=int, default=10 ** 9)
    ap.add_argument("--every", type=int, default=30, help="draw a hull outline every N ticks")
    ap.add_argument("--scale", type=int, default=14, help="pixels per tile")
    args = ap.parse_args()

    tracks = {}
    with open(args.trace, newline="") as fh:
        for row in csv.DictReader(fh):
            t = int(row["tick"])
            if args.t0 <= t <= args.t1:
                tracks.setdefault(int(row["index"]), []).append(
                    (t, float(row["x"]), float(row["y"]), float(row["orientation"])))
    pts = [(x, y) for tr in tracks.values() for _, x, y, _ in tr]
    if not pts:
        raise SystemExit("no rows in range")
    minx, maxx = min(p[0] for p in pts) - 4, max(p[0] for p in pts) + 4
    miny, maxy = min(p[1] for p in pts) - 4, max(p[1] for p in pts) + 4
    s = args.scale
    cv = Canvas(int((maxx - minx) * s), int((maxy - miny) * s))

    def to_px(x, y):
        return (x - minx) * s, (y - miny) * s

    # grid every 5 tiles
    gx = math.ceil(minx / 5) * 5
    while gx < maxx:
        x, _ = to_px(gx, 0)
        cv.line(x, 0, x, cv.h - 1, (40, 43, 50))
        gx += 5
    gy = math.ceil(miny / 5) * 5
    while gy < maxy:
        _, y = to_px(0, gy)
        cv.line(0, y, cv.w - 1, y, (40, 43, 50))
        gy += 5

    for idx, tr in sorted(tracks.items()):
        c = COLORS[(idx - 1) % len(COLORS)]
        dim = tuple(int(v * 0.55) for v in c)
        for (t0, x0, y0, _), (t1, x1, y1, _) in zip(tr, tr[1:]):
            cv.line(*to_px(x0, y0), *to_px(x1, y1), c)
        first_tick = tr[0][0]
        for t, x, y, o in tr:
            if (t - first_tick) % args.every == 0 or t == tr[-1][0]:
                col = c if t == tr[-1][0] else dim
                h = hull(x, y, o)
                for i in range(4):
                    cv.line(*to_px(*h[i]), *to_px(*h[(i + 1) % 4]), col)
                if t == tr[-1][0]:
                    # nose marker on the final hull
                    a = o * 2 * math.pi
                    cv.disc(*map(int, to_px(x + math.sin(a) * HL, y - math.cos(a) * HL)), 2, (255, 255, 255))
        cv.disc(*map(int, to_px(tr[0][1], tr[0][2])), 3, c)
    cv.save(args.out)
    print(f"wrote {args.out} {cv.w}x{cv.h} ticks {min(t[0][0] for t in tracks.values())}..{max(t[-1][0] for t in tracks.values())}")


if __name__ == "__main__":
    main()
