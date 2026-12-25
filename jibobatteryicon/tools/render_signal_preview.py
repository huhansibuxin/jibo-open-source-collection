# -*- coding: utf-8 -*-
# 季伯信号 · 五款候选预览（Pillow 矢量绘制，仅用于定风格；选定后用 CoreGraphics 复刻进插件）
# 每款都是 iOS 状态栏蜂窝信号格：4 根递增条、底部对齐。
# 注意：信号格常量统一 SIG_ 前缀，避免与主画布布局变量冲突；
#       所有半透明叠加（高光/速度线/纹理）都画到独立 overlay 再 alpha_composite，避免替换 RGBA 发暗。
import os, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = "/home/user/Doubao/chats/38458233331562498"
OUT = ROOT + "/预览/信号图标五款_候选.png"
os.makedirs(ROOT + "/预览", exist_ok=True)

FONT = "/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc"
def F(sz): return ImageFont.truetype(FONT, sz)

# ---------- 信号格逻辑设计盒（120 x 96），4 格递增、底部对齐 ----------
SW, SH = 120, 96
SBASE = 84
SBW, SGAP = 20, 9
SX0 = (SW - (4 * SBW + 3 * SGAP)) / 2
SHS = [26, 42, 58, 74]
def scx(i): return SX0 + i * (SBW + SGAP) + SBW / 2
def stop(i): return SBASE - SHS[i]

INK = (43, 43, 58)

def new_overlay(S):
    return Image.new("RGBA", (SW * S, SH * S), (0, 0, 0, 0))

def vgrad_round(layer, box, r, c_top, c_bot, S, alpha=255):
    """在 layer 上画竖向渐变圆角条（不透明主体用；若 layer 是 overlay 则为半透明叠加）。"""
    x0, y0, x1, y1 = [v * S for v in box]
    w, h = int(round(x1 - x0)), int(round(y1 - y0))
    grad = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grad)
    for yy in range(h):
        t = yy / max(1, h - 1)
        c = tuple(int(c_bot[k] + (c_top[k] - c_bot[k]) * t) for k in range(3))
        gd.line([(0, yy), (w, yy)], fill=c + (alpha,))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=int(r * S), fill=255)
    layer.paste(grad, (int(round(x0)), int(round(y0))), mask)

def glow_round(layer, box, r, color, S, blur=6, alpha=120):
    x0, y0, x1, y1 = [v * S for v in box]
    pad = int(blur * S * 2)
    gw, gh = int(x1 - x0) + pad * 2, int(y1 - y0) + pad * 2
    g = Image.new("RGBA", (gw, gh), (0, 0, 0, 0))
    ImageDraw.Draw(g).rounded_rectangle(
        [pad, pad, pad + int(x1 - x0) - 1, pad + int(y1 - y0) - 1],
        radius=int(r * S), fill=color + (alpha,))
    g = g.filter(ImageFilter.GaussianBlur(blur * S))
    layer.alpha_composite(g, (int(x0) - pad, int(y0) - pad))

def heart_poly(cx0, base, w, h, S, n=90):
    raw = []
    for i in range(n):
        t = 2 * math.pi * i / n
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        raw.append((x, y))
    xs = [p[0] for p in raw]; ys = [p[1] for p in raw]
    minx, maxx, miny, maxy = min(xs), max(xs), min(ys), max(ys)
    pts = []
    for x, y in raw:
        px = cx0 + (x - minx) / (maxx - minx) * w - w / 2
        py = base - (y - miny) / (maxy - miny) * h
        pts.append((px * S, py * S))
    return pts

def bolt_poly(cx0, cy0, w, h, S):
    pts = [(0.55, 0.0), (0.12, 0.56), (0.42, 0.56), (0.30, 1.0),
           (0.92, 0.38), (0.60, 0.38), (0.74, 0.0)]
    return [((cx0 + (x - 0.5) * w) * S, (cy0 + (y - 0.5) * h) * S) for x, y in pts]

# ---------- 五款绘制 ----------
def draw_neon(img, S):
    cols = [((45, 212, 191), (190, 250, 244)),
            ((56, 189, 248), (200, 235, 255)),
            ((167, 139, 250), (226, 220, 255)),
            ((244, 114, 182), (255, 214, 236))]
    ov = new_overlay(S)
    for i in range(4):
        x = SX0 + i * (SBW + SGAP)
        box = (x, stop(i), x + SBW, SBASE)
        glow_round(img, box, SBW / 2, cols[i][0], S, blur=6, alpha=120)
        vgrad_round(img, box, SBW / 2, cols[i][1], cols[i][0], S)
        # 顶部居中胶囊高光（画到 overlay 再混合）
        hw = SBW * 0.56
        hb = (x + (SBW - hw) / 2, box[1] + 3, x + (SBW + hw) / 2,
              box[1] + 3 + (SBASE - stop(i)) * 0.30)
        vgrad_round(ov, hb, hw / 2, (255, 255, 255), (255, 255, 255), S, alpha=95)
    img.alpha_composite(ov)

def draw_candy(img, S):
    cols = [(255, 143, 179), (255, 209, 102), (110, 231, 183), (124, 196, 255)]
    d = ImageDraw.Draw(img)
    ov = new_overlay(S); od = ImageDraw.Draw(ov)
    for i in range(4):
        x = SX0 + i * (SBW + SGAP); y = stop(i); h = SBASE - y
        box = [x * S, y * S, (x + SBW) * S, SBASE * S]
        d.rounded_rectangle(box, radius=int(SBW / 2 * S), fill=cols[i] + (255,),
                            outline=INK + (255,), width=int(4.5 * S))
        # 糖果反光：上半部偏左的柔和椭圆，落在填充区内、避开顶部圆弧描边
        ew = SBW * 0.36
        eh = max(5.0, h * 0.18)
        ecx = x + SBW * 0.38
        ecy = y + h * 0.26
        od.ellipse([(ecx - ew / 2) * S, (ecy - eh / 2) * S,
                    (ecx + ew / 2) * S, (ecy + eh / 2) * S],
                   fill=(255, 255, 255, 140))
    img.alpha_composite(ov)
    # 最高格（第4格）笑脸，放在条的中上部、避开反光
    ex = scx(3); ey = stop(3)
    for dx in (-4.2, 4.2):
        d.ellipse([(ex + dx - 1.9) * S, (ey + 34 - 1.9) * S,
                   (ex + dx + 1.9) * S, (ey + 34 + 1.9) * S], fill=INK + (255,))
    d.arc([(ex - 5) * S, (ey + 38) * S, (ex + 5) * S, (ey + 48) * S],
          start=20, end=160, fill=INK + (255,), width=int(2.6 * S))

def draw_heart(img, S):
    d = ImageDraw.Draw(img)
    ov = new_overlay(S); od = ImageDraw.Draw(ov)
    # 独立布局：4 个爱心底部对齐、递增、彼此留间隙、不超界
    centers = [16.5, 45.5, 74.5, 103.5]
    widths = [15, 20, 25, 29]
    heights = [17, 23, 29, 34]
    cols = [(255, 183, 200), (255, 120, 155), (244, 63, 94), (225, 29, 72)]
    for i in range(4):
        pts = heart_poly(centers[i], SBASE, widths[i], heights[i], S)
        d.polygon(pts, fill=cols[i] + (255,))
        d.line(pts + [pts[0]], fill=(159, 18, 57, 255), width=int(3.2 * S), joint="curve")
        hx = centers[i] - widths[i] * 0.18
        hy = SBASE - heights[i] * 0.72
        od.ellipse([(hx - 2.4) * S, (hy - 3.2) * S, (hx + 2.4) * S, (hy + 3.2) * S],
                   fill=(255, 255, 255, 140))
    img.alpha_composite(ov)

def draw_moto(img, S):
    d = ImageDraw.Draw(img)
    ov = new_overlay(S); od = ImageDraw.Draw(ov)
    green_top, green_bot = (217, 249, 157), (101, 163, 13)
    mhs = [24, 38, 50, 60]  # 最高格略降，给头顶闪电留位
    for i in range(4):
        x = SX0 + i * (SBW + SGAP); y = SBASE - mhs[i]; c = 7
        poly = [(x, y), (x + SBW - c, y), (x + SBW, y + c),
                (x + SBW, SBASE), (x, SBASE)]
        pts = [(px * S, py * S) for px, py in poly]
        grad = Image.new("RGBA", (int(SBW * S), int((SBASE - y) * S)), (0, 0, 0, 0))
        gd = ImageDraw.Draw(grad)
        gh = grad.height
        for yy in range(gh):
            t = yy / max(1, gh - 1)
            col = tuple(int(green_bot[k] + (green_top[k] - green_bot[k]) * t) for k in range(3))
            gd.line([(0, yy), (grad.width, yy)], fill=col + (255,))
        mask = Image.new("L", grad.size, 0)
        md = ImageDraw.Draw(mask)
        md.polygon([(0, 0), (int((SBW - c) * S), 0), (int(SBW * S), int(c * S)),
                    (int(SBW * S), gh), (0, gh)], fill=255)
        img.paste(grad, (int(x * S), int(y * S)), mask)
        d.line(pts + [pts[0]], fill=(15, 23, 42, 255), width=int(3 * S), joint="curve")
        # 速度线：按条高比例放 1~2 条，保证不伸出条外（overlay 混合）
        h = SBASE - y
        nlines = 1 if h < 30 else 2
        for k in range(nlines):
            yy = y + h * (0.34 + 0.30 * k)
            if yy + 6 < SBASE - 2:
                od.line([(x + 4) * S, (yy + 6) * S, (x + SBW - 5) * S, yy * S],
                        fill=(255, 255, 255, 110), width=int(2 * S))
    img.alpha_composite(ov)
    # 闪电悬在最高格正上方，与条顶留缝
    bp = bolt_poly(scx(3), 9, 14, 15, S)
    d.polygon(bp, fill=(250, 204, 21, 255))
    d.line(bp + [bp[0]], fill=(15, 23, 42, 255), width=int(2.6 * S), joint="curve")

def draw_pixel(img, S):
    d = ImageDraw.Draw(img)
    ov = new_overlay(S); od = ImageDraw.Draw(ov)
    pw = 18
    phs = [24, 36, 48, 60]
    for i in range(4):
        cx = scx(i); x = cx - pw / 2; y = SBASE - phs[i]
        d.rectangle([(x + 3) * S, (y + 3) * S, (x + pw + 3) * S, (SBASE + 3) * S],
                    fill=(15, 56, 15, 255))
        d.rectangle([x * S, y * S, (x + pw) * S, SBASE * S], fill=(139, 172, 15, 255),
                    outline=(15, 56, 15, 255), width=int(3 * S))
        d.rectangle([(x + 2) * S, (y + 2) * S, (x + pw - 2) * S, (y + 6) * S],
                    fill=(188, 220, 15, 255))
        # 左侧高光列（overlay 混合）
        od.rectangle([(x + 2) * S, (y + 8) * S, (x + 5) * S, (SBASE - 2) * S],
                     fill=(188, 220, 15, 120))
        # 像素纹理点（overlay 混合）
        for ry in range(int(y) + 12, int(SBASE) - 4, 10):
            od.rectangle([(x + 8) * S, ry * S, (x + 12) * S, (ry + 4) * S],
                         fill=(48, 98, 48, 200))
    img.alpha_composite(ov)

DRAW = {"neon": draw_neon, "candy": draw_candy, "heart": draw_heart,
        "moto": draw_moto, "pixel": draw_pixel}
KINDS = [
    ("neon", "霓虹能量", "青蓝紫粉渐变 · 外发光"),
    ("candy", "糖果萌系", "粉彩胶囊 · 粗描边 · 笑脸"),
    ("heart", "爱心信号", "四颗爱心递增 · 玫红渐变"),
    ("moto", "电摩速度", "黑底荧光绿切角 · 闪电"),
    ("pixel", "像素复古", "8-bit 像素柱 · GameBoy 绿"),
]

def render_icon(kind, tw):
    th = int(round(tw * SH / SW))
    S = 4
    img = Image.new("RGBA", (SW * S, SH * S), (0, 0, 0, 0))
    DRAW[kind](img, S)
    return img.resize((tw, th), Image.LANCZOS)

# ---------- 主画布（布局变量独立命名） ----------
CW, CH = 1480, 720
out = Image.new("RGB", (CW, CH), (244, 245, 248))
od = ImageDraw.Draw(out)

od.text((32, 26), "季伯信号 · 五款候选（满格 4/4）", font=F(36), fill=(28, 30, 40))
od.text((34, 78), "状态栏蜂窝信号格 · 4 格递增底部对齐 · 上排大尺寸设计稿，下排真实状态栏比例（放大 3×）",
         font=F(18), fill=(120, 124, 140))

def card_gradient(box, r, c_top, c_bot):
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    grad = Image.new("RGB", (w, h), c_top)
    gd = ImageDraw.Draw(grad)
    for yy in range(h):
        t = yy / max(1, h - 1)
        gd.line([(0, yy), (w, yy)], fill=tuple(int(c_top[k] + (c_bot[k] - c_top[k]) * t) for k in range(3)))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=r, fill=255)
    out.paste(grad, (x0, y0), mask)

CARD_W, CARD_H, CARD_GAP, CARD_X, CARD_Y = 264, 330, 24, 32, 112
for i, (kind, nm, desc) in enumerate(KINDS):
    x = CARD_X + i * (CARD_W + CARD_GAP)
    card_gradient((x, CARD_Y, x + CARD_W, CARD_Y + CARD_H), 26, (32, 34, 56), (18, 19, 34))
    od.text((x + 22, CARD_Y + 18), f"0{i+1}", font=F(18), fill=(120, 130, 170))
    icon = render_icon(kind, 200)
    out.paste(icon, (x + (CARD_W - 200) // 2, CARD_Y + 52), icon)
    tb = od.textbbox((0, 0), nm, font=F(26))
    od.text((x + (CARD_W - (tb[2] - tb[0])) // 2, CARD_Y + 222), nm, font=F(26), fill=(245, 246, 252))
    db = od.textbbox((0, 0), desc, font=F(15))
    od.text((x + (CARD_W - (db[2] - db[0])) // 2, CARD_Y + 262), desc, font=F(15), fill=(150, 156, 180))

# ---------- 真实状态栏比例行 ----------
od.text((34, 470), "嵌入真实状态栏（放大 3× 示意：左时间 · 右信号 / WiFi / 电池）", font=F(22), fill=(40, 42, 56))

def draw_wifi(d, x, y, s, color=(255, 255, 255)):
    cx0, cy0 = x + s / 2, y + s * 0.92
    for r in (s * 0.42, s * 0.28, s * 0.14):
        d.arc([cx0 - r, cy0 - r, cx0 + r, cy0 + r], 200, 340, fill=color, width=max(2, int(s * 0.11)))
    d.ellipse([cx0 - s * 0.07, cy0 - s * 0.07, cx0 + s * 0.07, cy0 + s * 0.07], fill=color)

def draw_battery(d, x, y, w, h, color=(255, 255, 255)):
    d.rounded_rectangle([x, y, x + w, y + h], radius=3, outline=color, width=2)
    d.rounded_rectangle([x + 2, y + 2, x + w * 0.72, y + h - 2], radius=2, fill=(120, 220, 120))
    d.rectangle([x + w + 1, y + h * 0.32, x + w + 3, y + h * 0.68], fill=color)

MINI_H, MY = 92, 500
for i, (kind, nm, desc) in enumerate(KINDS):
    x = CARD_X + i * (CARD_W + CARD_GAP)
    card_gradient((x, MY, x + CARD_W, MY + MINI_H), 20, (38, 40, 66), (22, 23, 42))
    od.text((x + 20, MY + MINI_H // 2 - 13), "9:41", font=F(22), fill=(255, 255, 255))
    sig = render_icon(kind, 52)
    grp_w = 52 + 8 + 22 + 8 + 28
    gx = x + CARD_W - 18 - grp_w
    gy = MY + (MINI_H - sig.height) // 2
    out.paste(sig, (gx, gy), sig)
    wx = gx + 52 + 8
    draw_wifi(od, wx, MY + MINI_H // 2 - 11, 22)
    bx = wx + 22 + 8
    draw_battery(od, bx, MY + MINI_H // 2 - 7, 26, 14)
    tb = od.textbbox((0, 0), nm, font=F(16))
    od.text((x + (CARD_W - (tb[2] - tb[0])) // 2, MY + MINI_H + 8), nm, font=F(16), fill=(90, 94, 112))

od.text((34, 648), "说明：弱信号（未激活格）统一用同色系约 25% 透明度表达；选定款式后用 CoreGraphics 复刻进插件，可与现有电池主题（可爱 / 外卖车电摩 / 液态）联动。",
        font=F(16), fill=(120, 124, 140))
od.text((34, 676), "五款可单选，也可做成「信号主题」分组像电池形状一样在设置页切换；配色、格数、圆角、描边均可微调。",
        font=F(16), fill=(120, 124, 140))

out.save(OUT)
print("saved", OUT, out.size)
