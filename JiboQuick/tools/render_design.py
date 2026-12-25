#!/usr/bin/env python3
"""面板设计图：整屏贴边形态 + 面板放大结构 + 交互说明。

尺寸全部取自真机代码（JBSRingView.m / handle）：面板宽 180、行宽 164、
行高 46、行距 2、上下内边距 8、面板圆角 22、行圆角 12、徽标 30、
标题 14.5pt、行尾提示 10.5pt、贴边距 5pt、短柄默认长 140。
"""
from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONT = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
FONT_B = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
W, H = 1560, 1500
BG = (13, 13, 17)
ACCENT = (46, 196, 226)
DIM = (128, 132, 146)

PANEL_W, ROW_W, ROW_H, GAP, PAD, RAD = 180, 164, 46, 2, 8, 22
ITEMS = [("扫", "扫一扫", None), ("付", "付款码", None), ("乘", "乘车码", None),
         ("贴", "剪贴板", "长按清空"), ("截", "截屏", "长按区域"), ("电", "手电筒", None),
         ("录", "录屏", None), ("静", "静音", None), ("设", "设置", None),
         ("注", "注销", None), ("自", "自定义一", None)]
PANEL_H = PAD * 2 + ROW_H * len(ITEMS) + GAP * (len(ITEMS) - 1)


def font(sz, bold=False):
    return ImageFont.truetype(FONT_B if bold else FONT, int(sz))


def rrect_box(d, box, r, **kw):
    d.rounded_rectangle(box, radius=r, **kw)


def wallpaper(w, h):
    im = Image.new("RGB", (w, h), (18, 22, 40))
    px = im.load()
    for y in range(h):
        t = y / h
        c = (int(20 + 26 * t), int(24 + 20 * t), int(48 + 40 * t))
        for x in range(w):
            px[x, y] = c
    glow = Image.new("L", (w, h), 0)
    gd = ImageDraw.Draw(glow)
    gd.ellipse([-w * .3, h * .1, w * 1.1, h * .8], fill=130)
    gd.ellipse([w * .4, h * .5, w * 1.6, h * 1.2], fill=110)
    glow = glow.filter(ImageFilter.GaussianBlur(w // 5))
    im = Image.composite(Image.new("RGB", (w, h), (56, 104, 150)), im, glow)
    g2 = Image.new("L", (w, h), 0)
    ImageDraw.Draw(g2).ellipse([w * .5, -h * .2, w * 1.7, h * .45], fill=120)
    im = Image.composite(Image.new("RGB", (w, h), (132, 92, 156)), im, g2.filter(ImageFilter.GaussianBlur(w // 4)))
    return im


def draw_panel(canvas, x, y, s, th_dark=True, hi=0, label=False):
    """在 canvas 上画一块面板，(x,y) 左上，s=缩放。返回绘制区域。"""
    d = ImageDraw.Draw(canvas)
    pw, ph = PANEL_W * s, PANEL_H * s
    box = [x, y, x + pw, y + ph]
    # 阴影
    sh = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([box[0] - 6 * s, box[1] - 4 * s, box[2] + 6 * s, box[3] + 10 * s],
                                         radius=RAD * s, fill=(0, 0, 0, 150))
    canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(9 * s)))
    # 玻璃
    back = canvas.crop([int(v) for v in box]).filter(ImageFilter.GaussianBlur(7 * s))
    lay = Image.new("RGBA", (int(pw), int(ph)), (0, 0, 0, 0))
    lay.alpha_composite(back.convert("RGBA"))
    lay.alpha_composite(Image.new("RGBA", lay.size, (16, 17, 22, 196)))
    mask = Image.new("L", lay.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, lay.size[0] - 1, lay.size[1] - 1], radius=RAD * s, fill=255)
    lay.putalpha(mask)
    d2 = ImageDraw.Draw(lay)
    for i, (mark, title, hint) in enumerate(ITEMS):
        ry = (PAD + i * (ROW_H + GAP)) * s
        rx = PAD * s
        rw, rh = ROW_W * s, ROW_H * s
        if i == hi:
            d2.rounded_rectangle([rx, ry, rx + rw, ry + rh], radius=12 * s, fill=(255, 255, 255, 38))
        cs = 30 * s
        cx, cy = rx + 9 * s, ry + (rh - cs) / 2
        d2.ellipse([cx, cy, cx + cs, cy + cs], fill=(255, 255, 255, 30), outline=(255, 255, 255, 46), width=max(1, int(s)))
        d2.text((cx + cs / 2, cy + cs / 2), mark, font=font(12.5 * s, True), fill=(255, 255, 255, 238), anchor="mm")
        tw = rw - (cx + cs + 10 * s - rx)
        if hint:
            d2.text((rx + rw - 12 * s, ry + rh / 2), hint, font=font(10.5 * s), fill=(255, 255, 255, 132), anchor="rm")
            tw -= d2.textlength(hint, font=font(10.5 * s)) + 12 * s
        d2.text((cx + cs + 10 * s, ry + rh / 2), title, font=font(14.5 * s), fill=(255, 255, 255), anchor="lm")
        if i < len(ITEMS) - 1 and i not in (hi, hi - 1):
            ly = ry + rh + GAP * s / 2
            d2.line([rx + 6 * s, ly, rx + rw - 6 * s, ly], fill=(255, 255, 255, 16), width=1)
    canvas.alpha_composite(lay, (int(x), int(y)))
    d.rounded_rectangle(box, radius=RAD * s, outline=(255, 255, 255, 46), width=max(1, int(1.4 * s)))
    return box


def arrow(d, p0, p1, color=ACCENT, w=2, head=9):
    d.line([p0, p1], fill=color, width=w)
    import math
    ang = math.atan2(p1[1] - p0[1], p1[0] - p0[0])
    for sgn in (1, -1):
        a = ang + sgn * 0.42
        d.line([p1, (p1[0] - head * math.cos(a), p1[1] - head * math.sin(a))], fill=color, width=w)


def build(out):
    W2, H2 = 1800, 1720
    im = Image.new("RGBA", (W2, H2), BG + (255,))
    d = ImageDraw.Draw(im)

    d.text((54, 40), "季伯快捷 · 面板设计", font=font(40, True), fill=(255, 255, 255))
    d.text((56, 96), "贴边竖向卡片：短柄呼出 → 面板从边缘展开，动作竖排一列，单手拇指一次够到底",
           font=font(19), fill=DIM)

    # ---------- 左：整屏 ----------
    S = 0.94
    sw, sh = 430 * S, 932 * S
    sx, sy = 62, 206
    screen = wallpaper(int(sw), int(sh)).convert("RGBA")
    m = Image.new("L", (int(sw), int(sh)), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, sw - 1, sh - 1], radius=50, fill=255)
    screen.putalpha(m)
    im.alpha_composite(screen, (sx, sy))
    d.rounded_rectangle([sx, sy, sx + sw, sy + sh], radius=50, outline=(255, 255, 255, 60), width=2)

    handle_len, handle_th = 140 * S, 7 * S
    hx = sx + sw - 3
    hy = sy + sh * 0.5
    d.rounded_rectangle([hx - handle_th, hy - handle_len / 2, hx, hy + handle_len / 2],
                        radius=handle_th / 2, fill=(255, 255, 255, 215))
    pw, ph = PANEL_W * S, PANEL_H * S
    px = sx + sw - 5 - pw
    py = max(sy + 24, min(sy + sh - 24 - ph, hy - 60 - ph / 2))
    draw_panel(im, px, py, S, hi=4)
    # 屏内指示：面板宽 / 高
    d.line([px, py - 12, px + pw, py - 12], fill=ACCENT, width=2)
    d.line([px, py - 17, px, py - 7], fill=ACCENT, width=2)
    d.line([px + pw, py - 17, px + pw, py - 7], fill=ACCENT, width=2)
    d.text((px - 4, py - 36), "面板宽 180", font=font(14, True), fill=ACCENT)

    # 图例
    leg_y = sy + sh + 40
    d.text((sx, leg_y), "整屏形态（真机 430×932 等比）", font=font(19, True), fill=(255, 255, 255))
    legs = [("面板宽 180", "左右内边距各 8 + 行宽 164"),
            ("11 行 ≈ 542 高", "行高 46 + 行距 2，整列竖排"),
            ("距屏幕边缘 5", "贴边，右侧留一点不是全贴"),
            ("短柄 24–220", "默认 140，位置可上下拖")]
    for i, (a, b) in enumerate(legs):
        col, r = divmod(i, 2)
        x = sx + col * 226
        y = leg_y + 44 + r * 56
        d.text((x, y), a, font=font(16, True), fill=ACCENT)
        d.text((x, y + 22), b, font=font(13), fill=DIM)

    # ---------- 右：面板放大 ----------
    Z = 2.0
    zx, zy = 780, 250
    d.text((zx - 4, 196), "面板结构（放大 2 倍）", font=font(23, True), fill=(255, 255, 255))
    d.text((zx - 2, 226), "徽标 30 单字 + 标题 14.5 + 行尾提示 10.5 ｜ 面板圆角 22 ｜ 毛玻璃 + 1pt 高光边",
           font=font(14), fill=DIM)
    draw_panel(im, zx, zy, Z, hi=4)

    rw_z, rh_z = ROW_W * Z, ROW_H * Z
    ax = zx + rw_z + 34
    y1 = zy + PAD * Z
    d.line([ax + 6, y1, ax + 6, y1 + rh_z], fill=ACCENT, width=2)
    d.line([ax + 2, y1, ax + 40, y1], fill=ACCENT, width=2)
    d.line([ax + 2, y1 + rh_z, ax + 40, y1 + rh_z], fill=ACCENT, width=2)
    d.text((ax + 52, y1 + rh_z / 2 - 40), "行高 46", font=font(17, True), fill=ACCENT)
    d.text((ax + 52, y1 + rh_z / 2 - 14), "行距 2 ｜ 行圆角 12", font=font(14), fill=DIM)
    d.text((ax + 52, y1 + rh_z / 2 + 8), "按下整行提亮，不换底色", font=font(14), fill=DIM)

    hy3 = zy + (PAD + 4 * (ROW_H + GAP)) * Z + rh_z / 2
    d.line([zx + rw_z + 8, hy3 + 6, ax + 44, hy3 - 40], fill=ACCENT, width=2)
    d.text((ax + 52, hy3 - 62), "行尾提示 10.5pt", font=font(16, True), fill=ACCENT)
    d.text((ax + 52, hy3 - 38), "只给有长按副动作的行", font=font(13), fill=DIM)
    d.text((ax + 52, hy3 - 16), "（截屏→区域 ／ 剪贴板→清空）", font=font(13), fill=DIM)
    d.text((ax + 52, hy3 + 6), "第 5 行 = 手指停住的高亮态", font=font(13), fill=DIM)

    # ---------- 底部：交互 ----------
    by = 1400
    d.line([54, by - 30, W2 - 54, by - 30], fill=(48, 50, 62), width=1)
    d.text((54, by), "交互", font=font(26, True), fill=(255, 255, 255))
    rows = [("轻点一行", "执行该动作，面板随即收回"),
            ("长按「截屏」", "进区域截屏；长按「剪贴板」清空历史"),
            ("手指滑出面板", "取消，不触发任何动作"),
            ("点面板外任意处", "收回，不执行"),
            ("锁屏 / 截图时", "自动隐藏，不挡系统界面"),
            ("拖短柄", "上下改位置，长度在设置里调")]
    for i, (a, b) in enumerate(rows):
        col, r = divmod(i, 3)
        x = 54 + col * 580
        y = by + 56 + r * 76
        d.text((x, y), a, font=font(18, True), fill=ACCENT)
        d.text((x, y + 28), b, font=font(15), fill=(210, 214, 224))

    im.convert("RGB").save(out, quality=95)
    print("ok", out, im.size)


if __name__ == "__main__":
    build("/home/user/Doubao/chats/38461707876958978/面板设计图.png")
