# 生成：外卖车五款（九号改电自）+ 可爱五款表情 的 C 路径数组与预览
import math
from PIL import Image, ImageDraw, ImageFont

CJK = '/usr/share/fonts/opentype/noto/NotoSansCJK-Medium.ttc'
K = 0.5522847498

# ---------------- 图元 ----------------
def circ(cx, cy, r, rev=False):
    # 四个象限锚点（y 向下，顺时针），控制点按切线方向取 K*r
    angs = [0, 90, 180, 270]
    pts = [(cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a))) for a in angs]
    segs = []
    for i in range(4):
        a0 = math.radians(angs[i]); a1 = math.radians(angs[(i + 1) % 4])
        p0, p1 = pts[i], pts[(i + 1) % 4]
        t0 = (-math.sin(a0), math.cos(a0))
        t1 = (-math.sin(a1), math.cos(a1))
        c0 = (p0[0] + K * r * t0[0], p0[1] + K * r * t0[1])
        c1 = (p1[0] - K * r * t1[0], p1[1] - K * r * t1[1])
        segs.append((p0, c0, c1, p1))
    if rev:
        segs = [(p1, c1, c0, p0) for (p0, c0, c1, p1) in reversed(segs)]
    return [('M', segs[0][0])] + [('C', s[1], (s[2], s[3])) for s in segs]

def ring(cx, cy, r, t):
    return circ(cx, cy, r) + circ(cx, cy, r - t, rev=True)

def disc(cx, cy, r):
    return circ(cx, cy, r)

def poly(pts):
    pts = list(pts)
    # 统一绕序为正面积（与 circ 外圈同向），保证重叠的实心子路径在 CG nonzero
    # 填充下是相加合并，而不是互相抵消出白缝；只有 ring 内圈/反向圆才是负向孔。
    a = 0.0
    for i in range(len(pts)):
        x0, y0 = pts[i]; x1, y1 = pts[(i + 1) % len(pts)]
        a += x0 * y1 - x1 * y0
    if a < 0:
        pts = pts[::-1]
    return [('M', pts[0])] + [('L', p) for p in pts[1:]]

def bar(p0, p1, w):
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    L = math.hypot(dx, dy)
    if L < 1e-6:
        return []
    nx, ny = -dy / L * w / 2, dx / L * w / 2
    return poly([(p0[0] + nx, p0[1] + ny), (p1[0] + nx, p1[1] + ny),
                  (p1[0] - nx, p1[1] - ny), (p0[0] - nx, p0[1] - ny)])

def rrect(x0, y0, x1, y1, r, n=6):
    pts = []
    for cx, cy, a0, a1 in [(x0 + r, y0 + r, 180, 270), (x1 - r, y0 + r, 270, 360),
                           (x1 - r, y1 - r, 0, 90), (x0 + r, y1 - r, 90, 180)]:
        for i in range(n + 1):
            a = math.radians(a0 + (a1 - a0) * i / n)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return poly(pts)

def thick_arc(cx, cy, r_out, r_in, a0, a1, n=20):
    outer = [(cx + r_out * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
              cy + r_out * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]
    inner = [(cx + r_in * math.cos(math.radians(a1 - (a1 - a0) * i / n)),
              cy + r_in * math.sin(math.radians(a1 - (a1 - a0) * i / n))) for i in range(n + 1)]
    return poly(outer + inner)

def heart(cx, cy, s):
    raw = []
    for i in range(48):
        t = 2 * math.pi * i / 48
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        raw.append((x, -y))
    xs = [p[0] for p in raw]; ys = [p[1] for p in raw]
    mx, my = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    sc = s * 2 / (max(xs) - min(xs))
    return poly([(cx + (x - mx) * sc, cy + (y - my) * sc) for x, y in raw])

# ---------------- 外卖车 ----------------
def bike():
    seg = []
    seg += ring(8.0, 12.4, 5.4, 1.35)
    seg += ring(27.6, 12.4, 5.4, 1.35)
    BB, SC, HT, HB = (17.6, 12.4), (13.6, 6.4), (25.2, 7.0), (26.2, 10.0)
    seg += bar(BB, SC, 1.25); seg += bar(BB, HB, 1.30); seg += bar(SC, HT, 1.20)
    seg += bar((8.0, 12.4), BB, 1.20); seg += bar((8.0, 12.4), SC, 1.10)
    seg += bar(HB, (27.6, 12.4), 1.25); seg += bar(HT, (24.4, 4.4), 1.30)
    seg += bar((22.2, 4.1), (26.9, 4.1), 1.40)
    seg += poly([(11.3, 5.5), (11.8, 4.3), (15.7, 4.1), (16.0, 5.3)])
    seg += disc(17.6, 12.4, 1.55)
    return seg

def jiuhao_ebike():
    # 九号电自：钻石车架 + 下管电池盒 + 脚踏，区别于旧滑板车
    seg = []
    seg += ring(8.5, 13.6, 3.3, 1.25)
    seg += ring(26.5, 13.6, 3.3, 1.25)
    BB, SC, HT, HB = (16.8, 13.6), (13.6, 7.4), (23.6, 7.8), (24.2, 9.6)
    seg += bar(BB, SC, 1.25)      # 座管
    seg += bar(BB, HB, 1.30)      # 下管
    seg += bar(SC, HT, 1.20)      # 上管
    seg += bar((8.5, 13.6), BB, 1.15)   # 后下叉
    seg += bar((8.5, 13.6), SC, 1.05)   # 后上叉
    seg += bar(HB, (26.5, 13.6), 1.20)  # 前叉
    seg += bar(HT, (22.9, 4.6), 1.25)   # 把立
    seg += bar((20.6, 4.4), (25.2, 4.4), 1.35)  # 车把
    seg += poly([(11.4, 6.9), (11.9, 5.8), (15.6, 5.6), (16.0, 6.8)])  # 坐垫
    seg += poly([(15.6, 9.6), (20.6, 9.0), (21.4, 11.6), (16.4, 12.2)])  # 电池盒
    seg += disc(BB[0], BB[1], 1.35)     # 牙盘
    seg += bar((16.8, 13.6), (18.6, 14.6), 0.9)
    seg += bar((18.2, 14.9), (19.6, 14.9), 0.8)  # 脚踏
    return seg

def niu():
    seg = []
    seg += ring(8.6, 12.7, 3.15, 1.30)
    seg += ring(28.6, 12.7, 3.15, 1.30)
    seg += bar((8.6, 11.8), (18.4, 11.8), 1.70)
    seg += poly([(5.9, 10.3), (6.5, 7.5), (14.6, 7.9), (15.2, 10.7), (6.3, 11.4)])
    seg += poly([(6.2, 7.3), (6.9, 6.0), (13.8, 6.2), (14.2, 7.7)])
    seg += poly([(18.0, 11.9), (21.4, 4.9), (25.0, 5.6), (23.0, 11.6)])
    seg += disc(22.6, 7.5, 1.45)
    seg += bar((24.6, 5.2), (26.7, 3.6), 1.40)
    seg += bar((24.7, 3.4), (28.4, 3.4), 1.40)
    return seg

def blackknight():
    seg = []
    seg += ring(7.8, 13.3, 3.45, 1.35)
    seg += ring(29.4, 13.3, 3.45, 1.35)
    seg += poly([(7.9, 10.0), (9.1, 7.3), (16.0, 7.9), (20.2, 8.5),
                 (24.2, 6.1), (28.8, 6.5), (30.0, 10.4), (24.0, 12.4), (9.4, 12.6)])
    seg += bar((24.4, 6.3), (22.2, 3.4), 1.25)
    seg += bar((23.2, 3.2), (27.6, 3.2), 1.50)
    seg += poly([(28.4, 7.6), (30.6, 7.9), (30.6, 9.0), (28.4, 8.9)])
    seg += poly([(28.4, 9.6), (30.6, 9.8), (30.6, 10.8), (28.4, 10.7)])
    return seg

def zeeho():
    seg = []
    seg += ring(7.4, 13.1, 3.35, 1.35)
    seg += ring(30.0, 13.1, 3.35, 1.35)
    seg += poly([(5.6, 8.7), (8.2, 6.9), (13.6, 9.1), (19.2, 9.6),
                 (24.6, 7.1), (29.2, 7.5), (31.0, 10.0), (30.0, 12.3),
                 (22.0, 12.7), (8.4, 12.5)])
    seg += poly([(5.5, 8.7), (7.5, 6.3), (10.2, 7.7)])
    seg += bar((25.8, 7.3), (24.0, 3.7), 1.30)
    seg += bar((22.2, 3.5), (26.6, 3.5), 1.40)
    seg += poly([(27.2, 8.6), (30.9, 9.4), (30.2, 10.8), (26.8, 10.4)])
    return seg

VEHICLES = [('黑骑士', 'JBBlackKnightSteps', blackknight(), (0.300, 0.305, 0.330)),
            ('九号', 'JBJiuhaoSteps', jiuhao_ebike(), (0.360, 0.400, 0.440)),
            ('小牛', 'JBNiuSteps', niu(), (0.600, 0.240, 0.220)),
            ('极核', 'JBZeehoSteps', zeeho(), (0.280, 0.440, 0.540)),
            ('单车', 'JBBikeSteps', bike(), (0.330, 0.470, 0.360))]

# ---------------- 可爱五款 ----------------
def cute_body():
    return rrect(1.4, 3.6, 31.5, 16.4, 2.6, 7)

def face_smile():
    s = []
    s += disc(10.8, 7.4, 1.5); s += disc(22.2, 7.4, 1.5)
    s += thick_arc(16.5, 9.4, 3.4, 2.25, 18, 162)
    return s

def face_wink():
    s = []
    s += disc(10.8, 7.4, 1.5)
    s += thick_arc(22.2, 7.7, 1.7, 1.05, 195, 345)
    s += thick_arc(16.5, 9.4, 3.4, 2.25, 18, 162)
    return s

def face_heart():
    s = []
    s += heart(10.8, 7.8, 1.55); s += heart(22.2, 7.8, 1.55)
    s += thick_arc(16.5, 9.8, 3.2, 2.1, 18, 162)
    return s

def face_cool():
    s = []
    s += rrect(8.85, 6.25, 12.75, 9.15, 1.1, 5)
    s += rrect(20.25, 6.25, 24.15, 9.15, 1.1, 5)
    s += rrect(12.75, 7.15, 20.25, 7.85, 0.35, 3)
    s += bar((8.9, 7.4), (7.6, 7.0), 0.7)
    s += bar((24.1, 7.4), (25.4, 7.0), 0.7)
    s += thick_arc(16.5, 10.2, 3.0, 1.95, 20, 160)
    return s

def face_sleepy():
    s = []
    s += thick_arc(10.8, 7.8, 1.7, 1.05, 195, 345)
    s += thick_arc(22.2, 7.8, 1.7, 1.05, 195, 345)
    s += disc(16.5, 11.4, 0.95)
    return s

CUTES = [('笑脸', 'JBFaceSmileSteps', face_smile()),
         ('眨眼', 'JBFaceWinkSteps', face_wink()),
         ('爱心眼', 'JBFaceHeartSteps', face_heart()),
         ('墨镜', 'JBFaceCoolSteps', face_cool()),
         ('困困', 'JBFaceSleepySteps', face_sleepy())]

# ---------------- C 输出 ----------------
def c_array(name, seg):
    lines = ['static const JBPathStep %s[] = {' % name]
    started = False
    for st in seg:
        if st[0] == 'M':
            if started:
                lines.append(" {'Z',{0}},")
            lines.append(" {'M',{%.2f,%.2f}}," % st[1])
            started = True
        elif st[0] == 'L':
            lines.append(" {'L',{%.2f,%.2f}}," % st[1])
        else:
            c0, c1, p1 = st[1], st[2][0], st[2][1]
            lines.append(" {'C',{%.2f,%.2f,%.2f,%.2f,%.2f,%.2f}}," % (c0[0], c0[1], c1[0], c1[1], p1[0], p1[1]))
    if started:
        lines.append(" {'Z',{0}},")
    lines.append("};")
    return "\n".join(lines)

with open('/tmp/new_arrays.c', 'w', encoding='utf-8') as f:
    f.write(c_array('JBCuteBodySteps', cute_body()) + "\n\n")
    for _, name, seg in CUTES:
        f.write(c_array(name, seg) + "\n\n")
    for _, name, seg, _ in VEHICLES:
        f.write(c_array(name, seg) + "\n\n")
print('arrays written')

# ---------------- 预览渲染 ----------------
def segments(seg):
    out, cur = [], []
    for st in seg:
        if st[0] == 'M':
            if cur: out.append(cur)
            cur = [st[1]]
        elif st[0] == 'L':
            cur.append(st[1])
        else:
            c0, c1, p1 = st[1], st[2][0], st[2][1]
            p0 = cur[-1]
            for i in range(1, 13):
                t = i / 12.0; u = 1 - t
                cur.append((u*u*u*p0[0]+3*u*u*t*c0[0]+3*u*t*t*c1[0]+t*t*t*p1[0],
                            u*u*u*p0[1]+3*u*u*t*c0[1]+3*u*t*t*c1[1]+t*t*t*p1[1]))
    if cur: out.append(cur)
    return out

def area(pts):
    a = 0
    for i in range(len(pts)):
        x0, y0 = pts[i]; x1, y1 = pts[(i + 1) % len(pts)]
        a += x0 * y1 - x1 * y0
    return a / 2.0

def _inside(px, py, poly):
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]; xj, yj = poly[j]
        if ((yi > py) != (yj > py)) and (px < (xj - xi) * (py - yi) / (yj - yi + 1e-12) + xi):
            inside = not inside
        j = i
    return inside

def render(seg, ink, px, box=(34.0, 20.0)):
    segs = segments(seg)
    pts = [p for s in segs for p in s]
    x0 = min(p[0] for p in pts); x1 = max(p[0] for p in pts)
    y0 = min(p[1] for p in pts); y1 = max(p[1] for p in pts)
    k = min((box[0] - 1.0) / (x1 - x0), (box[1] - 1.0) / (y1 - y0))
    ox = (box[0] - (x1 - x0) * k) / 2 - x0 * k
    oy = (box[1] - (y1 - y0) * k) / 2 - y0 * k
    W, H = int(box[0] * px), int(box[1] * px)
    mask = Image.new('L', (W, H), 0)
    d = ImageDraw.Draw(mask)
    pix = []
    for s in segs:
        pp = [((ox + p[0] * k) * px, (oy + p[1] * k) * px) for p in s]
        pix.append(pp)
        if len(pp) >= 3:
            d.polygon(pp, fill=255)
    # 反向子路径只有在被正向子路径包住时才是孔（独立的反向杆条照常填充）
    for s, pp in zip(segs, pix):
        if area(s) >= 0 or len(pp) < 3:
            continue
        cx = sum(p[0] for p in s) / len(s); cy = sum(p[1] for p in s) / len(s)
        if any(area(o) > 0 and _inside(cx, cy, o) for o in segs):
            d.polygon(pp, fill=0)
    out = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    out.paste(Image.new('RGBA', (W, H), tuple(int(c * 255) for c in ink) + (255,)), (0, 0), mask)
    return out

# 外卖车预览
S = 11
cell = int(34 * S), int(20 * S)
img = Image.new('RGB', (len(VEHICLES) * (cell[0] + 14) + 14, cell[1] + 96), (245, 245, 247))
d = ImageDraw.Draw(img)
fL = ImageFont.truetype(CJK, 19)
for i, (label, name, seg, ink) in enumerate(VEHICLES):
    x = 14 + i * (cell[0] + 14)
    d.rectangle([x - 6, 8, x + cell[0] + 6, 8 + cell[1] + 10], fill=(255, 255, 255), outline=(232, 232, 238))
    img.paste(render(seg, ink, S), (x, 13), render(seg, ink, S))
    tiny = render(seg, ink, 25.0 / 34.0, box=(25.0, 12.0)).resize((25 * 8, 12 * 8), Image.NEAREST)
    img.paste(tiny, (x, 8 + cell[1] + 16), tiny)
    d.text((x, 8 + cell[1] + 24 + 96), label, font=fL, fill=(70, 70, 76))
img.save('/home/user/Doubao/chats/38458233331562498/预览/外卖车五款_新九号.png')

# 可爱预览：双拼底 + 白五官
def render_cute(face_seg, px=14, box=(33.0, 18.0)):
    body = cute_body()
    segs_b = segments(body)
    pts = [p for s in segs_b for p in s]
    x0 = min(p[0] for p in pts); x1 = max(p[0] for p in pts)
    y0 = min(p[1] for p in pts); y1 = max(p[1] for p in pts)
    k = min((box[0] - 1.0) / (x1 - x0), (box[1] - 1.0) / (y1 - y0))
    ox = (box[0] - (x1 - x0) * k) / 2 - x0 * k
    oy = (box[1] - (y1 - y0) * k) / 2 - y0 * k
    W, H = int(box[0] * px), int(box[1] * px)
    img = Image.new('RGBA', (W, H), (28, 28, 30, 255))
    d = ImageDraw.Draw(img)
    def tr(p): return ((ox + p[0] * k) * px, (oy + p[1] * k) * px)
    # 空槽蓝灰
    for s in segs_b:
        pp = [tr(p) for p in s]
        d.polygon(pp, fill=(107, 122, 153, 255))
    # 左 60% 粉
    fx = X0 = 1.4 + (31.5 - 1.4) * 0.6
    mask = Image.new('L', (W, H), 0)
    dm = ImageDraw.Draw(mask)
    for s in segs_b:
        pp = [tr(p) for p in s]
        dm.polygon(pp, fill=255 if area(s) > 0 else 0)
    fill = Image.new('RGBA', (W, H), (232, 106, 140, 255))
    # 用矩形裁左半
    cut = Image.new('L', (W, H), 0)
    dc = ImageDraw.Draw(cut)
    dc.rectangle([0, 0, tr((fx, 0))[0], H], fill=255)
    img.paste(fill, (0, 0), Image.composite(mask, Image.new('L', (W, H), 0), cut))
    # 五官
    for s in segments(face_seg):
        pp = [tr(p) for p in s]
        if len(pp) < 3: continue
        d.polygon(pp, fill=(255, 255, 255, 255))
    return img

S2 = 14
cw, ch = int(33 * S2), int(18 * S2)
img2 = Image.new('RGB', (len(CUTES) * (cw + 16) + 16, ch + 110), (242, 242, 245))
d2 = ImageDraw.Draw(img2)
fT = ImageFont.truetype(CJK, 26)
fS = ImageFont.truetype(CJK, 17)
d2.text((16, 12), '可爱五款 · 双拼空槽（上放大 / 下 25pt 实际）', font=fT, fill=(28, 28, 30))
for i, (label, name, seg) in enumerate(CUTES):
    x = 16 + i * (cw + 16)
    im = render_cute(seg)
    img2.paste(im, (x, 52), im)
    tiny = im.resize((int(25 * 8), int(12 * 8)), Image.LANCZOS)
    img2.paste(tiny, (x, 52 + ch + 14), tiny)
    d2.text((x, 52 + ch + 20 + 96), label, font=fS, fill=(70, 70, 76))
img2.save('/home/user/Doubao/chats/38458233331562498/预览/可爱五款.png')
print('previews done')
