#!/usr/bin/env python3
"""resources.py — 生成并校验设置页图标（无 Pillow 依赖，纯 zlib 写 PNG）

用法：python3 resources.py
作用：在 make 之前把 29/58/87 三档图标写进 prefs/Resources（随 bundle 一起
      被 Theos 复制并封印）以及 layout/.../PreferenceLoader/Preferences。
为什么必须在 make 之前生成：FINALPACKAGE 在打包阶段已经完成封印，
      之后再往 bundle 里塞文件会让 bundle 签名失效。故不在 after-stage 里生成。
"""
import os
import struct
import sys
import zlib

S = 4  # 超采样倍数，用于抗锯齿


def canvas(n):
    return [[(0.0, 0.0, 0.0, 0.0) for _ in range(n)] for _ in range(n)]


def blend(px, x, y, r, g, b, a):
    n = len(px)
    if x < 0 or y < 0 or x >= n or y >= n:
        return
    dr, dg, db, da = px[y][x]
    na = a + da * (1 - a)
    if na <= 0:
        px[y][x] = (0.0, 0.0, 0.0, 0.0)
        return
    nr = (r * a + dr * da * (1 - a)) / na
    ng = (g * a + dg * da * (1 - a)) / na
    nb = (b * a + db * da * (1 - a)) / na
    px[y][x] = (nr, ng, nb, na)


def rounded_rect(px, x0, y0, x1, y1, radius, color):
    r, g, b, a = color
    for y in range(int(y0), int(y1)):
        for x in range(int(x0), int(x1)):
            cx = min(max(x + 0.5, x0 + radius), x1 - radius)
            cy = min(max(y + 0.5, y0 + radius), y1 - radius)
            dx, dy = x + 0.5 - cx, y + 0.5 - cy
            if dx * dx + dy * dy <= radius * radius:
                blend(px, x, y, r, g, b, a)


def ring(px, cx, cy, radius, thickness, color):
    r, g, b, a = color
    n = len(px)
    for y in range(n):
        for x in range(n):
            dx, dy = x + 0.5 - cx, y + 0.5 - cy
            d = (dx * dx + dy * dy) ** 0.5
            if abs(d - radius) <= thickness / 2:
                blend(px, x, y, r, g, b, a)


def line(px, x0, y0, x1, y1, w, color):
    import math
    r, g, b, a = color
    n = len(px)
    # 斜线沿主方向采样，副方向按距离衰减
    dxn, dyn = x1 - x0, y1 - y0
    length = math.hypot(dxn, dyn)
    if length == 0:
        return
    ux, uy = dxn / length, dyn / length
    px_nx, px_ny = -uy, ux
    steps = int(length * 2) + 1
    span = int(w) + 2
    for i in range(steps + 1):
        t = i / steps
        cx, cy = x0 + dxn * t, y0 + dyn * t
        for o in range(-span, span + 1):
            xx = int(cx + px_nx * o)
            yy = int(cy + px_ny * o)
            if 0 <= xx < n and 0 <= yy < n:
                d = abs(o)
                if d <= w:
                    alpha = a * (1.0 if d <= w - 1 else (w - d) if w >= d else 0.0)
                    if alpha > 0:
                        blend(px, xx, yy, r, g, b, alpha)


def draw(size):
    """画 S 倍超采样图再降采样"""
    n = size * S
    px = canvas(n)
    rounded_rect(px, 0, 0, n, n, n * 0.235, (0.24, 0.29, 0.38, 1.0))
    white = (0.97, 0.98, 1.0, 1.0)
    cx = cy = n / 2.0
    ring(px, cx, cy, n * 0.30, n * 0.055, white)
    ring(px, cx, cy, n * 0.115, n * 0.045, white)
    import math
    ang = math.radians(-35)
    line(px, cx - math.cos(ang) * n * 0.40, cy - math.sin(ang) * n * 0.40,
         cx + math.cos(ang) * n * 0.40, cy + math.sin(ang) * n * 0.40, n * 0.022, white)
    out = canvas(size)
    for y in range(size):
        for x in range(size):
            rr = gg = bb = aa = 0.0
            for dy in range(S):
                for dx in range(S):
                    pr, pg, pb, pa = px[y * S + dy][x * S + dx]
                    rr += pr * pa
                    gg += pg * pa
                    bb += pb * pa
                    aa += pa
            cnt = S * S
            if aa > 0:
                out[y][x] = (rr / aa, gg / aa, bb / aa, aa / cnt)
            else:
                out[y][x] = (0.0, 0.0, 0.0, 0.0)
    return out


def write_png(path, px):
    n = len(px)
    raw = bytearray()
    for y in range(n):
        raw.append(0)
        for x in range(n):
            r, g, b, a = px[y][x]
            raw += bytes((int(r * 255 + 0.5), int(g * 255 + 0.5),
                          int(b * 255 + 0.5), int(a * 255 + 0.5)))

    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + \
               struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)

    ihdr = struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + \
          chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(png)
    return png


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    bundle = os.path.join(here, 'prefs', 'Resources')
    loader = os.path.join(here, 'layout', 'Library', 'PreferenceLoader', 'Preferences')
    os.makedirs(bundle, exist_ok=True)
    os.makedirs(loader, exist_ok=True)

    for dirpath in (bundle, loader):
        write_png(os.path.join(dirpath, 'JiboSensorIcon.png'), draw(29))
        write_png(os.path.join(dirpath, 'JiboSensorIcon@2x.png'), draw(58))
        write_png(os.path.join(dirpath, 'JiboSensorIcon@3x.png'), draw(87))

    ok = 0
    for dirpath in (bundle, loader):
        for name in ('JiboSensorIcon.png', 'JiboSensorIcon@2x.png', 'JiboSensorIcon@3x.png'):
            p = os.path.join(dirpath, name)
            with open(p, 'rb') as f:
                d = f.read()
            assert d[:8] == b'\x89PNG\r\n\x1a\n', p
            w, h = struct.unpack('>II', d[16:24])
            assert w == h and w > 0, (p, w, h)
            ok += 1
    print('icons written and verified: %d' % ok)
    return 0


if __name__ == '__main__':
    sys.exit(main())