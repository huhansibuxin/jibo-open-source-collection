#!/usr/bin/env python3
"""图标像素级回归。

为什么需要这一层：
  generate_metadata 的校验只能证明「是个尺寸对的 PNG」。一张底图颜色错了、
  三个点画丢了、中心短柄透明了，PNG 依然合法、宽高依然正确，
  一路装到手机上才发现设置页图标是块蓝方块或者空白。

  所以这里直接解 PNG、看像素：
    1) 四角必须透明（圆角抠出来了，不是整块方图）
    2) 中心短柄：白带不透明且近白，内层细条明显更暗
    3) 三个动作点必须明显比背景亮（点丢了会立刻变红）
    4) 背景是蓝紫渐变：左上与右下的蓝色分量差够大
    5) 同一尺寸连续渲染两次逐字节一致（确定性）
    6) layout/ 里实际生成的 PNG 必须和渲染器当时的输出一致

  这些断言不依赖 Apple SDK，也不依赖 Pillow —— 自己解 zlib。
"""
import hashlib
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'tools'))

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def decode_png(data):
    """解一个我们自己编码的 PNG（8bit RGBA、filter 0）。"""
    assert data[:8] == b'\x89PNG\r\n\x1a\n', 'not a PNG'
    pos = 8
    width = height = None
    idat = b''
    while pos < len(data):
        (ln,) = struct.unpack('>I', data[pos:pos + 4])
        tag = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if tag == b'IHDR':
            width, height, depth, ctype = struct.unpack('>IIBB', body[:10])
            assert depth == 8 and ctype == 6, f'unsupported PNG depth/type {depth}/{ctype}'
        elif tag == b'IDAT':
            idat += body
        elif tag == b'IEND':
            break
    assert width and height
    raw = zlib.decompress(idat)
    stride = width * 4
    rows = []
    for y in range(height):
        off = y * (stride + 1)
        assert raw[off] == 0, f'row {y} uses filter {raw[off]}, expected 0'
        rows.append(raw[off + 1:off + 1 + stride])
    return width, height, rows


def px(rows, x, y):
    r = rows[y]
    return (r[x * 4], r[x * 4 + 1], r[x * 4 + 2], r[x * 4 + 3])


def luma(c):
    return 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]


def main():
    from render_icon import icon_png

    for size in (29, 58, 87):
        data = icon_png(size)
        w, h, rows = decode_png(data)
        check(w == size and h == size, f'{size}: decoded {w}x{h}')

        # ---- 5) 确定性
        check(hashlib.sha256(data).hexdigest() ==
              hashlib.sha256(icon_png(size)).hexdigest(),
              f'{size}: renderer is not deterministic')

        # ---- 1) 四角透明（圆角真的抠了）
        corners = [px(rows, 0, 0), px(rows, size - 1, 0),
                   px(rows, 0, size - 1), px(rows, size - 1, size - 1)]
        for i, c in enumerate(corners):
            check(c[3] < 32, f'{size}: corner {i} alpha={c[3]}, expected near 0 '
                             f'(rounded corners would be lost)')

        # ---- 2) 中心短柄：外层必须不透明且偏白，内层细条必须明显更暗
        # bar_rect 的 y 范围是 36..66（按 87 基准），内层 accent 是 40.5..61.5。
        # 所以白色带在 y≈0.443×size，深色细条在 y≈0.58×size —— 别拿细条当白色fail。
        cx = size // 2
        white_pt = px(rows, cx, int(size * 0.443))
        check(white_pt[3] >= 250,
              f'{size}: handle alpha={white_pt[3]} at white band, should be opaque')
        check(luma(white_pt) > 200,
              f'{size}: handle luma={luma(white_pt):.0f} at white band, should be near-white')

        inner_pt = px(rows, cx, int(size * 0.58))
        check(inner_pt[3] >= 250,
              f'{size}: inner stripe alpha={inner_pt[3]}, should be opaque too')
        check(luma(inner_pt) < luma(white_pt) - 60,
              f'{size}: inner stripe luma={luma(inner_pt):.0f} vs white band '
              f'{luma(white_pt):.0f} — the accent stripe is missing or too light')

        # ---- 3) 三个动作点必须比周围背景亮
        dots = [(0.5, 0.207), (0.759, 0.644), (0.241, 0.644)]
        for i, (fx, fy) in enumerate(dots):
            dx, dy = int(size * fx), int(size * fy)
            dx = min(max(dx, 0), size - 1)
            dy = min(max(dy, 0), size - 1)
            d = px(rows, dx, dy)
            # 同一高度的背景参考点（避开三个点和短柄）
            bx, by = int(size * 0.5), int(size * 0.90)
            bgc = px(rows, min(bx, size - 1), min(by, size - 1))
            check(luma(d) > luma(bgc) + 60,
                  f'{size}: dot {i} luma={luma(d):.0f} not clearly brighter than '
                  f'background luma={luma(bgc):.0f} — dot may be missing')

        # ---- 4) 背景是渐变：左上与右下必须都是蓝系、但蓝色分量有明显差
        tl = px(rows, max(1, size // 12), max(1, size // 12))
        br = px(rows, size - 1 - max(1, size // 12), size - 1 - max(1, size // 12))
        check(tl[3] > 200 and br[3] > 200, f'{size}: gradient corners must be opaque')
        check(tl[2] > tl[0] and br[2] > br[0],
              f'{size}: corners are not blue-dominant (tl={tl} br={br})')
        check(abs(tl[0] - br[0]) >= 20 or abs(tl[1] - br[1]) >= 15 or abs(tl[2] - br[2]) >= 20,
              f'{size}: gradient too flat (tl={tl} br={br}) — solid fill would look like this')

    # ---- 6) 与生成出来的文件对齐：layout 里的 PNG 必须和渲染器一致
    bundle = (ROOT / 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle')
    entry = (ROOT / 'layout/Library/PreferenceLoader/Preferences')
    if bundle.exists():
        for suffix, size in [('', 29), ('@2x', 58), ('@3x', 87)]:
            name = f'JiboQuickIcon{suffix}.png'
            for base in (bundle, entry):
                f = base / name
                check(f.exists(), f'{name} missing from {base.name}')
                if f.exists():
                    check(f.read_bytes() == icon_png(size),
                          f'{name} in {base.name} differs from renderer output — '
                          f'the committed PNG was produced by something else')
    else:
        print('note: layout/ not generated; skipping file-vs-renderer check')

    print(f'icon: checks={checks} failures={len(fails)}')
    for x in fails:
        print('  FAIL:', x)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())