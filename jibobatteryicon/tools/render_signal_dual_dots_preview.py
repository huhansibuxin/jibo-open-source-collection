# -*- coding: utf-8 -*-
# 双卡副卡「点状」方案对比（Pillow 定稿）：
#   主卡(上) = 各款主题的 4 格递增条（复用 render_signal_preview 定稿）
#   副卡(下) = 4 个等大圆角方块点，与主卡 4 根条逐列对齐（依据 IMG_2633 实测几何）
#   方案 A theme：副卡点随主题配色/质感（主副同色系，推荐）
#   方案 B mono ：副卡点统一深色（最贴近参考图纯黑方块点）
import os
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.dirname(HERE)
ROOT = os.path.dirname(PROJ)
OUT = ROOT + "/预览/信号双卡_副卡点_方案对比.png"

src = open(os.path.join(HERE, "render_signal_preview.py"), encoding="utf-8").read().split("# ---------- 主画布")[0]
ns = {"__file__": os.path.abspath(os.path.join(HERE, "render_signal_preview.py"))}
exec(compile(src, "sigdefs", "exec"), ns)
SW, SH = ns["SW"], ns["SH"]
SBASE, SBW, SGAP, SX0 = ns["SBASE"], ns["SBW"], ns["SGAP"], ns["SX0"]
scx = ns["scx"]; DRAW = ns["DRAW"]; KINDS = ns["KINDS"]; F = ns["F"]
glow_round = ns["glow_round"]; vgrad_round = ns["vgrad_round"]

# ---- 组合设计盒 120 x 112；主卡 rect 与副卡点几何（按主卡条实际位置对齐）----
DW, DH = 120, 112
M_W, M_H = 98.0, 78.4
M_X, M_Y = (DW - M_W) / 2.0, 6.0
K = M_W / SW
DOT_D = SBW * K * 0.92                 # 点边长 ≈ 主卡条宽
DOT_TOP = M_Y + SBASE * K + 9.0 * K    # 主卡条基线下方
DOT_R = DOT_D * 0.30

NEON = [((45, 212, 191), (190, 250, 244)),
        ((56, 189, 248), (200, 235, 255)),
        ((167, 139, 250), (226, 220, 255)),
        ((244, 114, 182), (255, 214, 236))]
CANDY = [(255, 143, 179), (255, 209, 102), (110, 231, 183), (124, 196, 255)]
INK = (43, 43, 58)
MOTO_BOT, MOTO_TOP = (101, 163, 13), (217, 249, 157)
PIXEL_FILL, PIXEL_EDGE, PIXEL_HI = (139, 172, 15), (15, 56, 15), (188, 220, 15)
MONO = (24, 24, 28)

def single_layer(kind, S):
    img = Image.new("RGBA", (SW * S, SH * S), (0, 0, 0, 0))
    DRAW[kind](img, S)
    return img

def draw_dot(base, kind, i, cx, top, d, mode, S):
    """在组合盒坐标 (cx,top) 画第 i 个等大点。"""
    x0, y0, x1, y1 = cx - d / 2, top, cx + d / 2, top + d
    if mode == "mono":
        ImageDraw.Draw(base).rounded_rectangle(
            [x0 * S, y0 * S, x1 * S, y1 * S], radius=DOT_R * S, fill=MONO + (255,))
        return
    if kind == "neon":
        main, light = NEON[i]
        glow_round(base, (x0, y0, x1, y1), DOT_R, main, S, blur=3.2, alpha=110)
        vgrad_round(base, (x0, y0, x1, y1), DOT_R, light, main, S)
        # 顶部小高光
        hw = d * 0.42
        hb = (cx - hw / 2, y0 + d * 0.16, cx + hw / 2, y0 + d * 0.42)
        ov = Image.new("RGBA", base.size, (0, 0, 0, 0))
        vgrad_round(ov, hb, hw / 2, (255, 255, 255), (255, 255, 255), S, alpha=110)
        base.alpha_composite(ov)
    elif kind == "candy":
        col = CANDY[i]
        dr = ImageDraw.Draw(base)
        dr.rounded_rectangle([x0 * S, y0 * S, x1 * S, y1 * S], radius=DOT_R * S,
                             fill=col + (255,), outline=INK + (255,), width=int(2.6 * S))
        ew, eh = d * 0.34, d * 0.20
        ov = Image.new("RGBA", base.size, (0, 0, 0, 0))
        ImageDraw.Draw(ov).ellipse(
            [(cx - ew / 2) * S, (y0 + d * 0.24 - eh / 2) * S,
             (cx + ew / 2) * S, (y0 + d * 0.24 + eh / 2) * S], fill=(255, 255, 255, 150))
        base.alpha_composite(ov)
    elif kind == "heart":
        # 爱心款副卡：玫红圆角方块点（同色系），保持「点」的统一形态
        dr = ImageDraw.Draw(base)
        dr.rounded_rectangle([x0 * S, y0 * S, x1 * S, y1 * S], radius=DOT_R * S,
                             fill=(225, 29, 72, 255), outline=(159, 18, 57, 255), width=int(2.4 * S))
        ov = Image.new("RGBA", base.size, (0, 0, 0, 0))
        ImageDraw.Draw(ov).ellipse(
            [(cx - d * 0.20) * S, (y0 + d * 0.20) * S,
             (cx + d * 0.02) * S, (y0 + d * 0.42) * S], fill=(255, 255, 255, 150))
        base.alpha_composite(ov)
    elif kind == "moto":
        c = d * 0.26
        poly = [(x0, y0), (x1 - c, y0), (x1, y0 + c), (x1, y1), (x0, y1)]
        pts = [(px * S, py * S) for px, py in poly]
        grad = Image.new("RGBA", (int(d * S), int(d * S)), (0, 0, 0, 0))
        gd = ImageDraw.Draw(grad)
        for yy in range(grad.height):
            t = yy / max(1, grad.height - 1)
            col = tuple(int(MOTO_BOT[k] + (MOTO_TOP[k] - MOTO_BOT[k]) * t) for k in range(3))
            gd.line([(0, yy), (grad.width, yy)], fill=col + (255,))
        mask = Image.new("L", grad.size, 0)
        ImageDraw.Draw(mask).polygon(
            [(0, 0), (int((d - c) * S), 0), (int(d * S), int(c * S)),
             (int(d * S), int(d * S)), (0, int(d * S))], fill=255)
        base.paste(grad, (int(x0 * S), int(y0 * S)), mask)
        ImageDraw.Draw(base).line(pts + [pts[0]], fill=(15, 23, 42, 255),
                                  width=int(2.4 * S), joint="curve")
    elif kind == "pixel":
        dr = ImageDraw.Draw(base)
        dr.rectangle([x0 * S, y0 * S, x1 * S, y1 * S], fill=PIXEL_FILL + (255,),
                     outline=PIXEL_EDGE + (255,), width=int(2.4 * S))
        dr.rectangle([(x0 + 2) * S, (y0 + 2) * S, (x1 - 2) * S, (y0 + d * 0.30) * S],
                     fill=PIXEL_HI + (255,))
        dr.rectangle([(cx - d * 0.12) * S, (y0 + d * 0.52) * S,
                      (cx + d * 0.12) * S, (y0 + d * 0.72) * S], fill=(48, 98, 48, 220))

def render_dual_dots(kind, mode, W=210, H=210, S=4):
    base = Image.new("RGBA", (DW * S, DH * S), (0, 0, 0, 0))
    layer = single_layer(kind, S)
    scaled = layer.resize((int(M_W * S), int(M_H * S)), Image.LANCZOS)
    base.alpha_composite(scaled, (int(M_X * S), int(M_Y * S)))
    for i in range(4):
        cx = M_X + scx(i) * K
        draw_dot(base, kind, i, cx, DOT_TOP, DOT_D, mode, S)
    return base.resize((int(W), int(H)), Image.LANCZOS)

# ================= 对比画布 =================
CW, CH = 1480, 1080
out = Image.new("RGB", (CW, CH), (244, 245, 248))
od = ImageDraw.Draw(out)
od.text((32, 24), "双卡副卡「点状」方案对比（主卡保持五款主题，副卡改为 4 个等大圆角方块点 · 与主卡逐列对齐）",
        font=F(32), fill=(28, 30, 40))
od.text((34, 70), "依据 IMG_2633 实测：点边长≈主卡条宽、中心与条对齐、主副间距约 0.6 个条宽。",
        font=F(18), fill=(120, 124, 140))

def card_gradient(box, r, c_top, c_bot):
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    grad = Image.new("RGB", (w, h), c_top)
    gd = ImageDraw.Draw(grad)
    for yy in range(h):
        t = yy / max(1, h - 1)
        gd.line([(0, yy), (w, yy)],
                fill=tuple(int(c_top[k] + (c_bot[k] - c_top[k]) * t) for k in range(3)))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=r, fill=255)
    out.paste(grad, (x0, y0), mask)

CARD_W, CARD_H, GAP, X0 = 264, 330, 24, 32
def row(y, mode, title, sub):
    od.text((34, y - 8), title, font=F(24), fill=(40, 42, 56))
    od.text((34, y + 26), sub, font=F(16), fill=(120, 124, 140))
    cy = y + 56
    for i, (kind, nm, desc) in enumerate(KINDS):
        x = X0 + i * (CARD_W + GAP)
        card_gradient((x, cy, x + CARD_W, cy + CARD_H), 26, (32, 34, 56), (18, 19, 34))
        od.text((x + 22, cy + 16), f"0{i+1}", font=F(18), fill=(120, 130, 170))
        combo = render_dual_dots(kind, mode, 200, 200)
        out.paste(combo, (x + (CARD_W - 200) // 2, cy + 40), combo)
        tb = od.textbbox((0, 0), nm, font=F(25))
        od.text((x + (CARD_W - (tb[2] - tb[0])) // 2, cy + 250), nm, font=F(25), fill=(245, 246, 252))
        db = od.textbbox((0, 0), desc, font=F(14))
        od.text((x + (CARD_W - (db[2] - db[0])) // 2, cy + 288), desc, font=F(14), fill=(150, 156, 180))

row(118, "theme", "方案 A · 副卡点随主题配色（推荐：主副同色系，深浅状态栏都清晰）",
    "霓虹=发光彩点 / 糖果=描边彩点 / 爱心=玫红点 / 电摩=切角绿点 / 像素=像素绿点")
row(560, "mono", "方案 B · 副卡统一纯黑方块点（最贴近你发的参考图；深色状态栏需自动反色）",
    "五款主卡保持彩色，副卡统一黑色圆角方块点")

out.save(OUT)
print("saved", OUT, out.size)
print("geom M", M_X, M_Y, M_W, M_H, "K", round(K, 4), "DOT_D", round(DOT_D, 2), "DOT_TOP", round(DOT_TOP, 2))
