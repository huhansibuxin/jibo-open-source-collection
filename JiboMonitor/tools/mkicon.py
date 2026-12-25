#!/usr/bin/env python3
"""纯 Python 生成 JiboMonitor 图标（无第三方依赖，仅 zlib/struct）。"""
import os
import struct
import zlib

OUT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "JiboMonitor"))
os.makedirs(OUT, exist_ok=True)
S = 512


def blend(dst, src, a):
    return tuple(int(dst[i] * (1 - a) + src[i] * a) for i in range(3))


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[(0.0, 0.0, 0.0, 0.0)] * w for _ in range(h)]

    def put(self, x, y, rgb, a):
        if 0 <= x < self.w and 0 <= y < self.h:
            d = self.px[y][x]
            na = a + d[3] * (1 - a)
            if na <= 0:
                return
            nr = (rgb[0] * a + d[0] * d[3] * (1 - a)) / na
            ng = (rgb[1] * a + d[1] * d[3] * (1 - a)) / na
            nb = (rgb[2] * a + d[2] * d[3] * (1 - a)) / na
            self.px[y][x] = (nr, ng, nb, na)

    def rect(self, x0, y0, x1, y1, rgb, a=1.0, r=0):
        for y in range(max(0, int(y0)), min(self.h, int(y1) + 1)):
            for x in range(max(0, int(x0)), min(self.w, int(x1) + 1)):
                if r > 0:
                    cx = min(max(x, x0 + r), x1 - r)
                    cy = min(max(y, y0 + r), y1 - r)
                    if (x - cx) ** 2 + (y - cy) ** 2 > r * r:
                        continue
                self.put(x, y, rgb, a)

    def circle(self, cx, cy, rad, rgb, a=1.0, thick=None):
        for y in range(max(0, int(cy - rad - 1)), min(self.h, int(cy + rad + 2))):
            for x in range(max(0, int(cx - rad - 1)), min(self.w, int(cx + rad + 2))):
                d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
                if thick:
                    if rad - thick <= d <= rad:
                        self.put(x, y, rgb, a)
                elif d <= rad:
                    self.put(x, y, rgb, a)

    def arc(self, cx, cy, rad, thick, start, end, rgb, a=1.0):
        import math
        steps = 720
        for i in range(steps + 1):
            ang = start + (end - start) * i / steps
            for t in range(int(thick)):
                rr = rad - t
                x = cx + rr * math.cos(ang)
                y = cy + rr * math.sin(ang)
                self.put(int(x), int(y), rgb, a)

    def save(self, path):
        raw = bytearray()
        for y in range(self.h):
            raw.append(0)
            for x in range(self.w):
                r, g, b, a = self.px[y][x]
                raw += bytes((min(255, max(0, int(r))), min(255, max(0, int(g))),
                              min(255, max(0, int(b))), min(255, max(0, int(a * 255)))))
        def chunk(tag, data):
            return (struct.pack(">I", len(data)) + tag + data +
                    struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
        png = b"\x89PNG\r\n\x1a\n"
        png += chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 6, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        png += chunk(b"IEND", b"")
        with open(path, "wb") as f:
            f.write(png)


def make(size):
    c = Canvas(size, size)
    k = size / 512.0
    # 背景渐变
    for y in range(size):
        t = y / (size - 1)
        rgb = (int(14 + t * 24), int(20 + t * 4), int(44 + t * 18))
        for x in range(size):
            c.px[y][x] = (rgb[0], rgb[1], rgb[2], 1.0)
    # 圆角遮罩
    rad = int(112 * k)
    for y in range(size):
        for x in range(size):
            cx = min(max(x, rad), size - 1 - rad)
            cy = min(max(y, rad), size - 1 - rad)
            if (x - cx) ** 2 + (y - cy) ** 2 > rad * rad:
                r, g, b, _ = c.px[y][x]
                c.px[y][x] = (r, g, b, 0.0)

    import math
    # 三个环
    specs = [(124 * k, 214 * k, 56 * k, 15 * k, 0.68, (52, 211, 235)),
             (232 * k, 194 * k, 56 * k, 15 * k, 0.45, (255, 122, 90)),
             (340 * k, 230 * k, 56 * k, 15 * k, 0.82, (140, 226, 132))]
    for cx, cy, rr, th, pct, rgb in specs:
        c.circle(cx, cy, rr, (255, 255, 255), 0.16, thick=th)
        c.arc(cx, cy, rr, th, -math.pi / 2, -math.pi / 2 + 2 * math.pi * pct, rgb, 1.0)

    # 温度计
    c.rect(226 * k, 90 * k, 250 * k, 165 * k, (255, 255, 255), 0.95, r=12 * k)
    c.circle(238 * k, 176 * k, 22 * k, (255, 122, 90), 1.0)
    c.rect(232 * k, 128 * k, 244 * k, 160 * k, (255, 122, 90), 1.0, r=6 * k)

    # 底部列表卡
    c.rect(48 * k, 310 * k, 464 * k, 440 * k, (255, 255, 255), 0.10, r=22 * k)
    bars = [(0.86, (52, 211, 235)), (0.60, (255, 172, 90)), (0.38, (160, 190, 255))]
    for i, (frac, rgb) in enumerate(bars):
        y = 332 * k + i * 39 * k
        c.rect(70 * k, y, 238 * k, y + 22 * k, (255, 255, 255), 0.14, r=11 * k)
        c.rect(70 * k, y, 70 * k + 168 * k * frac, y + 22 * k, rgb, 0.95, r=11 * k)
    return c


base = make(S)
base.save(os.path.join(OUT, "AppIcon512.png"))
base.save(os.path.join(OUT, "AppIcon1024.png"))
for name, sz in [("AppIcon60@3x.png", 180), ("AppIcon60@2x.png", 120),
                 ("AppIcon29@3x.png", 87), ("AppIcon29@2x.png", 58), ("AppIcon40@2x.png", 80)]:
    make(sz).save(os.path.join(OUT, name))
print("icons ok:", sorted(f for f in os.listdir(OUT) if f.endswith(".png")))