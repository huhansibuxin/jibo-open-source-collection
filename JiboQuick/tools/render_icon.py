# -*- coding: utf-8 -*-
"""纯 Python 确定性图标绘制 + PNG 编码。

为什么不用 Assets/*.b64：
  二进制资产经文本渠道（GitHub contents API / 剪贴板）传输时会被截断或重编码，
  而且是**静默**的 —— CI 的 generate_metadata 只校验「PNG magic + 宽高」，
  一张被重新编码过、像素已经变了的图能一路通过，最后装到手机上才发现图标不对。
  本次就是真实翻车：本地 87pt 是 2544B，CI 解码出来 2035B，宽高都对、PNG 也合法。

改成确定性绘制的好处：
  - 同一份代码在任何机器（macOS runner / Alpine iSH）产出**逐字节相同**的 PNG
  - 不需要传输二进制，仓库里只有文本
  - 像素可以断言（Tests/test_icon.py 检查中心颜色、圆点亮度、圆角透明度）

实现：2x2 超采样抗锯齿 + 手写 PNG 编码（zlib 是标准库）。
采样数必须固定：换采样数就会改变每一个边缘像素，两个环境的产物就不再一致了。
"""
import struct
import zlib


def _lerp(a, b, t):
    return a + (b - a) * t


def _hex(color):
    return (int(color[1:3], 16), int(color[3:5], 16), int(color[5:7], 16))


def _rounded_rect_sdf(px, py, x0, y0, x1, y1, r):
    """圆角矩形的有符号距离场（负值在内部）。同 Inigo Quilez 的公式。"""
    cx = (x0 + x1) * 0.5
    cy = (y0 + y1) * 0.5
    hx = (x1 - x0) * 0.5 - r
    hy = (y1 - y0) * 0.5 - r
    dx = abs(px - cx) - hx
    dy = abs(py - cy) - hy
    ox = max(dx, 0.0)
    oy = max(dy, 0.0)
    return (ox * ox + oy * oy) ** 0.5 + min(max(dx, dy), 0.0) - r


def _circle_sdf(px, py, cx, cy, r):
    dx = px - cx
    dy = py - cy
    return (dx * dx + dy * dy) ** 0.5 - r


def _coverage(sdf, aa=0.75):
    """把 SDF 变成 0..1 覆盖率。aa 是过渡带宽度（像素）。"""
    if sdf <= -aa:
        return 1.0
    if sdf >= aa:
        return 0.0
    return 0.5 - sdf / (2.0 * aa)


def render_icon(size):
    """渲染一张 size×size 的 RGBA 像素数组（每像素 4 字节）。"""
    # 设计稿按 87pt 基准绘制，其它尺寸等比缩放
    k = size / 87.0
    # 2x2 而不是 4x4：iSH 里 4x4 跑 87pt 要 68 秒，CI 上虽然快得多，
    # 但两个环境要产出**逐字节相同**的 PNG，采样数必须统一。
    # 2x2 在 29pt 下的圆角和圆点边缘仍然够平滑（这是图标，不是照片）。
    SS = 2                      # 每轴超采样数
    samples = SS * SS

    bg0 = _hex('#2B5BFF')
    bg1 = _hex('#6B2BFF')
    white = (255, 255, 255)
    accent = _hex('#3A4BE0')

    out = bytearray(size * size * 4)
    radius = 19.0 * k

    # 三个动作点 + 中心短柄（与 Assets/JiboQuickIcon.svg 一致）
    dots = [(43.5 * k, 18.0 * k, 7.4 * k, 1.00),
            (66.0 * k, 56.0 * k, 7.4 * k, 0.90),
            (21.0 * k, 56.0 * k, 7.4 * k, 0.90)]
    bar_rect = (40.2 * k, 36.0 * k, 46.8 * k, 66.0 * k, 3.3 * k)
    bar_inner = (42.2 * k, 40.5 * k, 44.8 * k, 61.5 * k, 1.3 * k)

    idx = 0
    for y in range(size):
        for x in range(size):
            acc_r = acc_g = acc_b = acc_a = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    px = x + (sx + 0.5) / SS
                    py = y + (sy + 0.5) / SS

                    # 底：圆角矩形 + 对角渐变
                    inside = _coverage(_rounded_rect_sdf(px, py, 0.0, 0.0,
                                                         float(size), float(size), radius))
                    if inside <= 0.0:
                        continue
                    t = ((px / size) + (py / size)) * 0.5
                    r = _lerp(bg0[0], bg1[0], t)
                    g = _lerp(bg0[1], bg1[1], t)
                    b = _lerp(bg0[2], bg1[2], t)

                    # 三个白点（下面两个带一点透明度）
                    for cx, cy, cr, alpha in dots:
                        c = _coverage(_circle_sdf(px, py, cx, cy, cr)) * alpha
                        if c > 0.0:
                            r = _lerp(r, white[0], c)
                            g = _lerp(g, white[1], c)
                            b = _lerp(b, white[2], c)

                    # 中心短柄：白底 + 内层深色细条
                    c = _coverage(_rounded_rect_sdf(px, py, *bar_rect))
                    if c > 0.0:
                        r = _lerp(r, white[0], c)
                        g = _lerp(g, white[1], c)
                        b = _lerp(b, white[2], c)
                    c = _coverage(_rounded_rect_sdf(px, py, *bar_inner))
                    if c > 0.0:
                        r = _lerp(r, accent[0], c)
                        g = _lerp(g, accent[1], c)
                        b = _lerp(b, accent[2], c)

                    acc_r += r * inside
                    acc_g += g * inside
                    acc_b += b * inside
                    acc_a += inside

            out[idx] = int(round(acc_r / samples)) & 0xFF
            out[idx + 1] = int(round(acc_g / samples)) & 0xFF
            out[idx + 2] = int(round(acc_b / samples)) & 0xFF
            out[idx + 3] = int(round(acc_a / samples * 255.0)) & 0xFF
            idx += 4
    return bytes(out)


def _png_chunk(tag, data):
    return (struct.pack('>I', len(data)) + tag + data
            + struct.pack('>I', zlib.crc32(tag + data) & 0xFFFFFFFF))


def encode_png(width, height, rgba):
    """最小 PNG 编码器：8bit RGBA，无隔行，filter=0。"""
    stride = width * 4
    raw = bytearray()
    for y in range(height):
        raw.append(0)                       # filter type 0 = None
        raw += rgba[y * stride:(y + 1) * stride]
    ihdr = struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0)
    return (b'\x89PNG\r\n\x1a\n'
            + _png_chunk(b'IHDR', ihdr)
            + _png_chunk(b'IDAT', zlib.compress(bytes(raw), 9))
            + _png_chunk(b'IEND', b''))


_CACHE = {}


def icon_png(size):
    """渲染并编码。同进程内按尺寸缓存 —— 测试会多次取同一张图，
    不缓存的话每次都要重跑一遍像素循环（87pt 在 iSH 上要六秒多）。"""
    if size not in _CACHE:
        _CACHE[size] = encode_png(size, size, render_icon(size))
    return _CACHE[size]


if __name__ == '__main__':
    import hashlib
    import sys
    sizes = [int(a) for a in sys.argv[1:]] or [29, 58, 87]
    for s in sizes:
        data = icon_png(s)
        print(f'{s}x{s}: {len(data)}B sha256={hashlib.sha256(data).hexdigest()[:16]}')