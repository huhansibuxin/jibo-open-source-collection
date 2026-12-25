#!/usr/bin/env python3
"""面板主题预览图（v2）。

按真机几何等比绘制：面板宽 = 行宽 164 + 左右内边距 8x2 = 180pt，
行高 46pt，行距 2pt，上下内边距 8pt，圆角 22。
这里只画 6 行（省略录屏 / 静音 / 设置），高度刚好放进一格屏幕。

说明：真机玻璃靠 UIVisualEffectView 的真模糊，这里用"壁纸高斯模糊 +
半透明底色"近似，配色 / 描边 / 圆角是准的，透光质感略弱于真机。
"""
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

FONT = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
FONT_B = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"

SCALE = 1.8
ROW_W, ROW_H, GAP, PAD = 164, 46, 2, 8
PANEL_W = ROW_W + 16
ROWS = 6
PANEL_H = PAD * 2 + ROW_H * ROWS + GAP * (ROWS - 1)
RADIUS = 22
PW = int(PANEL_W * SCALE)
PH = int(PANEL_H * SCALE)

ACTIONS = [("扫", "扫一扫"), ("付", "付款码"), ("乘", "乘车码"),
           ("贴", "剪贴板"), ("截", "截屏"), ("注", "注销")]

THEMES = [
    dict(key="dark", name="深色玻璃 · 默认",
         fill=(18, 18, 22, 190), border=(255, 255, 255, 30),
         text=(255, 255, 255), chip=(255, 255, 255, 28),
         blur=9, sheen=0.14, glow=None, wall=0),
    dict(key="liquid", name="液态玻璃",
         fill=(228, 238, 255, 44), border=(255, 255, 255, 92),
         text=(255, 255, 255), chip=(255, 255, 255, 54),
         blur=12, sheen=0.32, glow=None, wall=0),
    dict(key="black", name="纯黑 OLED",
         fill=(0, 0, 0, 255), border=(255, 255, 255, 18),
         text=(255, 255, 255), chip=(255, 255, 255, 20),
         blur=0, sheen=0.0, glow=None, wall=0),
    dict(key="light", name="浅色磨砂",
         fill=(252, 252, 255, 228), border=(0, 0, 0, 18),
         text=(22, 22, 26), chip=(0, 0, 0, 12),
         blur=9, sheen=0.0, glow=None, wall=1),
    dict(key="accent", name="跟随短柄色",
         fill=(14, 96, 126, 226), border=(130, 232, 255, 70),
         text=(255, 255, 255), chip=(255, 255, 255, 44),
         blur=6, sheen=0.18, glow=None, wall=0,
         grad=((34, 148, 182), (10, 58, 82))),
    dict(key="neon", name="霓虹描边",
         fill=(10, 10, 16, 240), border=(0, 208, 255, 230),
         text=(255, 255, 255), chip=(0, 208, 255, 46),
         blur=4, sheen=0.06, glow=(0, 208, 255), wall=0),
]

WALLS = [((24, 30, 58), (92, 66, 116)),
         ((236, 240, 250), (188, 208, 234))]


def font(size, bold=False):
    return ImageFont.truetype(FONT_B if bold else FONT, size)


def mask_round(w, h, r):
    m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, w - 1, h - 1], radius=r, fill=255)
    return m


def round_rgba(w, h, r, fill):
    """带圆角的 RGBA 小色块。paste 会把源图 alpha 换成 mask，
    所以统一走 alpha_composite，先把 alpha 和圆角相乘。"""
    img = Image.new("RGBA", (w, h), fill)
    img.putalpha(ImageChops.multiply(img.split()[3], mask_round(w, h, r)))
    return img


def wallpaper(w, h, idx):
    a, b = WALLS[idx]
    img = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(img)
    for y in range(h):
        t = y / max(1, h - 1)
        d.line([(0, y), (w, y)],
               fill=tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)))
    return img


def draw_panel(canvas, x, y, th):
    r = int(RADIUS * SCALE)

    if th["blur"]:
        bg = canvas.crop((x, y, x + PW, y + PH)).filter(
            ImageFilter.GaussianBlur(th["blur"])).convert("RGBA")
        bg.putalpha(mask_round(PW, PH, r))
        canvas.alpha_composite(bg, (x, y))

    layer = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    if th.get("grad"):
        c0, c1 = th["grad"]
        for yy in range(PH):
            t = yy / max(1, PH - 1)
            ld.line([(0, yy), (PW, yy)],
                    fill=tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))
                    + (th["fill"][3],))
    else:
        ld.rectangle([0, 0, PW, PH], fill=th["fill"])
    layer.putalpha(ImageChops.multiply(layer.split()[3], mask_round(PW, PH, r)))
    canvas.alpha_composite(layer, (x, y))

    if th["glow"]:
        pad = 26
        halo = Image.new("RGBA", (PW + pad * 2, PH + pad * 2), (0, 0, 0, 0))
        ImageDraw.Draw(halo).rounded_rectangle(
            [pad, pad, pad + PW - 1, pad + PH - 1], radius=r,
            outline=th["glow"] + (220,), width=3)
        halo = halo.filter(ImageFilter.GaussianBlur(9))
        canvas.alpha_composite(halo, (x - pad, y - pad))

    if th["sheen"] > 0:
        sh = int(PH * 0.45)
        sh_img = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
        sd = ImageDraw.Draw(sh_img)
        for yy in range(sh):
            t = 1.0 - yy / max(1, sh - 1)
            sd.line([(0, yy), (PW, yy)],
                    fill=(255, 255, 255, int(255 * th["sheen"] * (t ** 1.8))))
        canvas.alpha_composite(sh_img, (x, y))

    bd = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
    ImageDraw.Draw(bd).rounded_rectangle(
        [0, 0, PW - 1, PH - 1], radius=r, outline=th["border"],
        width=max(1, int(SCALE)))
    canvas.alpha_composite(bd, (x, y))

    d = ImageDraw.Draw(canvas)
    f_row = font(int(14.5 * SCALE))
    f_chip = font(int(11.5 * SCALE), bold=True)
    pad = int(PAD * SCALE)
    row_h = int(ROW_H * SCALE)
    row_w = int(ROW_W * SCALE)
    gap = int(GAP * SCALE)
    chip = int(22 * SCALE)

    for i, (mark, label) in enumerate(ACTIONS):
        ry = y + pad + i * (row_h + gap)
        rx = x + pad
        if i == 0:
            hl = round_rgba(row_w, row_h, int(9 * SCALE),
                            (255, 255, 255, 26) if th["key"] != "light" else (0, 0, 0, 14))
            canvas.alpha_composite(hl, (rx, ry))
        cx, cy = rx, ry + (row_h - chip) // 2
        canvas.alpha_composite(round_rgba(chip, chip, int(7 * SCALE), th["chip"]), (cx, cy))
        d.text((cx + chip / 2, cy + chip / 2), mark, font=f_chip,
               fill=th["text"], anchor="mm")
        d.text((rx + chip + int(9 * SCALE), ry + row_h / 2), label,
               font=f_row, fill=th["text"], anchor="lm")


def build():
    cell_w, cell_h = 372, 610
    cols, rows_n = 2, 3
    mx, gy, gapx, title_h = 28, 40, 28, 44
    W = mx * 2 + cell_w * cols + gapx
    H = 92 + (cell_h + title_h) * rows_n + gy * (rows_n - 1)
    out = Image.new("RGB", (W, H), (12, 12, 14))
    d = ImageDraw.Draw(out)
    d.text((mx, 26), "季伯快捷 · 面板主题预览", font=font(30, bold=True),
           fill=(242, 242, 248))
    d.text((mx, 64), "等比绘制 · 行宽 164 / 行高 46 / 圆角 22（真机模糊更厚一点）",
           font=font(15), fill=(144, 144, 154))

    for idx, th in enumerate(THEMES):
        col, row = idx % cols, idx // cols
        cx = mx + col * (cell_w + gapx)
        cy = 96 + row * (cell_h + title_h + gy)
        screen = wallpaper(cell_w, cell_h, th["wall"]).convert("RGBA")
        draw_panel(screen, cell_w - PW - 10, (cell_h - PH) // 2, th)
        out.paste(screen.convert("RGB"), (cx, cy), mask_round(cell_w, cell_h, 20))
        d.text((cx + 2, cy + cell_h + 8), th["name"], font=font(19, bold=True),
               fill=(236, 236, 242))

    out.save("/home/user/Doubao/chats/38461707876958978/面板主题预览.png")
    print("ok", out.size)


if __name__ == "__main__":
    build()
