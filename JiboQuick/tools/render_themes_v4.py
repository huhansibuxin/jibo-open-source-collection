#!/usr/bin/env python3
"""面板主题预览 v4：9 款（新增穿越火线怀旧频道）+ CF 主题特写。

几何与真机一致：行宽 164、行高 46、行距 2、内边距 8、圆角 22（面板宽 180）。
"""
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

FONT = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
FONT_B = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"

SCALE = 2.6
ROW_W, ROW_H, GAP, PAD, RADIUS = 164, 46, 2, 8, 22
ROWS = 6
PANEL_W = ROW_W + PAD * 2
PANEL_H = PAD * 2 + ROW_H * ROWS + GAP * (ROWS - 1)


ROWS_DATA = [("扫", "扫一扫", None), ("付", "付款码", None), ("乘", "乘车码", None),
             ("贴", "剪贴板", "长按清空"), ("截", "截屏", "长按区域"), ("注", "注销", None)]


def font(size, bold=False):
    return ImageFont.truetype(FONT_B if bold else FONT, int(size))


def rrect(size, r, fill):
    w, h = size
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(im).rounded_rectangle([0, 0, w - 1, h - 1], radius=r, fill=fill)
    return im


def vgrad(w, h, c1, c2, horiz=False):
    n = w if horiz else h
    strip = Image.new("RGBA", (n, 1) if horiz else (1, n))
    px = strip.load()
    for i in range(n):
        t = i / max(1, n - 1)
        c = tuple(int(c1[k] + (c2[k] - c1[k]) * t) for k in range(len(c1)))
        c = c + (255,) if len(c) == 3 else c
        if horiz:
            px[i, 0] = c
        else:
            px[0, i] = c
    return strip.resize((w, h), Image.BILINEAR)


def wallpaper(w, h, base, blob1, blob2, bright=1.0):
    im = vgrad(w, h, base[0], base[1]).convert("RGB")
    glow = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(glow)
    d.ellipse([int(-w * .3), int(h * .05), int(w * 1.05), int(h * .75)], fill=120)
    d.ellipse([int(w * .35), int(h * .55), int(w * 1.5), int(h * 1.3)], fill=90)
    glow = glow.filter(ImageFilter.GaussianBlur(w // 5))
    im = Image.composite(Image.new("RGB", (w, h), blob1), im, glow)
    g2 = Image.new("L", (w, h), 0)
    ImageDraw.Draw(g2).ellipse([int(w * .55), int(-h * .2), int(w * 1.6), int(h * .5)], fill=110)
    im = Image.composite(Image.new("RGB", (w, h), blob2), im, g2.filter(ImageFilter.GaussianBlur(w // 4)))
    if bright != 1.0:
        im = im.point(lambda v: min(255, int(v * bright)))
    return im


THEMES = [
    dict(name="深色玻璃 · 默认", desc="默认款，任何壁纸上都稳",
         fill=(18, 18, 23, 198), border=(255, 255, 255, 34), text=(255, 255, 255),
         sub=(255, 255, 255, 130), chip=(255, 255, 255, 30), chip_t=(255, 255, 255, 235),
         sheen=.13, blur=10, wall=((26, 30, 52), (66, 52, 78), (58, 104, 150), (140, 96, 150))),
    dict(name="液态玻璃", desc="最透，像 iOS 26 的 Liquid Glass",
         fill=(214, 230, 255, 74), border=(255, 255, 255, 108), text=(255, 255, 255),
         sub=(255, 255, 255, 190), chip=(255, 255, 255, 62), chip_t=(255, 255, 255, 240),
         sheen=.26, blur=14, wall=((30, 44, 92), (96, 74, 132), (60, 132, 200), (156, 118, 190))),
    dict(name="纯黑 OLED", desc="省电、对比最强、不挡桌面",
         fill=(0, 0, 0, 255), border=(255, 255, 255, 20), text=(255, 255, 255),
         sub=(255, 255, 255, 110), chip=(255, 255, 255, 22), chip_t=(255, 255, 255, 230),
         sheen=0.0, blur=0, wall=((14, 14, 20), (26, 22, 34), (40, 40, 60), (60, 50, 80))),
    dict(name="浅色磨砂", desc="白天/浅壁纸更耐看，文字转深色",
         fill=(252, 252, 255, 232), border=(0, 0, 0, 20), text=(20, 20, 24),
         sub=(60, 60, 70, 150), chip=(0, 0, 0, 10), chip_t=(30, 30, 36, 220),
         sheen=0.0, blur=9, wall=((238, 242, 252), (206, 220, 242), (255, 255, 255), (176, 200, 236)),
         bright=1.05),
    dict(name="跟随短柄色", desc="跟短柄同色，一整片青蓝",
         fill=(16, 104, 134, 228), border=(140, 236, 255, 80), text=(255, 255, 255),
         sub=(255, 255, 255, 175), chip=(255, 255, 255, 50), chip_t=(255, 255, 255, 240),
         sheen=.18, blur=7, wall=((22, 90, 118), (10, 44, 66), (36, 150, 176), (12, 60, 96)),
         grad=((38, 156, 188), (10, 56, 80))),
    dict(name="霓虹描边", desc="黑底 + 青色发光边，夜里最亮眼",
         fill=(8, 8, 14, 242), border=(0, 214, 255, 235), text=(255, 255, 255),
         sub=(0, 214, 255, 200), chip=(0, 214, 255, 46), chip_t=(180, 244, 255, 255),
         sheen=.07, blur=5, wall=((8, 10, 18), (18, 22, 40), (0, 120, 160), (30, 40, 80)),
         glow=(0, 214, 255)),
    dict(name="日落琥珀", desc="暖色，配夜景/黄昏壁纸",
         fill=(38, 22, 16, 210), border=(255, 206, 150, 70), text=(255, 248, 240),
         sub=(255, 226, 190, 170), chip=(255, 210, 160, 46), chip_t=(255, 246, 236, 240),
         sheen=.20, blur=9, wall=((64, 26, 28), (26, 12, 20), (232, 128, 62), (150, 60, 60))),
    dict(name="雾紫星夜", desc="冷紫渐变，玻璃感最柔",
         fill=(46, 34, 78, 196), border=(214, 182, 255, 80), text=(255, 252, 255),
         sub=(226, 210, 255, 175), chip=(226, 196, 255, 44), chip_t=(255, 250, 255, 240),
         sheen=.22, blur=11, wall=((28, 20, 56), (12, 10, 26), (120, 84, 210), (60, 40, 120))),
    dict(name="穿越火线怀旧频道", desc="钢板纹 + 整行红高亮 + 青方块，照 CF 频道列表",
         fill=(26, 27, 29, 252), border=(150, 155, 160, 140), text=(255, 255, 255),
         sub=(255, 255, 255, 210), chip=(62, 64, 68, 235), chip_t=(236, 236, 236, 255),
         sheen=.04, blur=0, wall=((34, 36, 40), (14, 15, 17), (62, 66, 72), (44, 46, 52)),
         plate=True, cfchip=True, redhl=True, row_r=3, stroke=1, border_w=4),
]


def draw_clip(d, xy, text, f, fill, maxw, anchor="lm", stroke=0):
    """真机上标题是 TruncatingTail，这里也截断，别让它压到行尾提示。"""
    if d.textlength(text, font=f) <= maxw:
        d.text(xy, text, font=f, fill=fill, anchor=anchor, stroke_width=stroke, stroke_fill=(0, 0, 0, 220))
        return
    for n in range(len(text) - 1, 0, -1):
        t = text[:n] + "…"
        if d.textlength(t, font=f) <= maxw:
            d.text(xy, t, font=f, fill=fill, anchor=anchor, stroke_width=stroke, stroke_fill=(0, 0, 0, 220))
            return


def draw_panel(cell_w, cell_h, th, hi_row=0, bg=None):
    cell = Image.new("RGBA", (cell_w, cell_h), (0, 0, 0, 255))
    if bg:
        cell.paste(Image.new("RGB", (cell_w, cell_h), bg[:3]), (0, 0))
    else:
        cell.paste(wallpaper(cell_w, cell_h, (th["wall"][0], th["wall"][1]), th["wall"][2], th["wall"][3],
                             th.get("bright", 1.0)), (0, 0))

    pw, ph = int(PANEL_W * SCALE), int(PANEL_H * SCALE)
    px, py = (cell_w - pw) // 2, (cell_h - ph) // 2

    sh = rrect((pw + 40, ph + 40), int(RADIUS * SCALE) + 12, (0, 0, 0, 140))
    cell.alpha_composite(sh.filter(ImageFilter.GaussianBlur(18)), (px - 20, py - 12))

    back = cell.crop((px, py, px + pw, py + ph))
    if th["blur"]:
        back = back.filter(ImageFilter.GaussianBlur(th["blur"] * SCALE / 2))
    if th.get("grad"):
        back = Image.composite(vgrad(pw, ph, th["grad"][0], th["grad"][1]).convert("RGB"), back,
                               Image.new("L", (pw, ph), 118))
    lay = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
    lay.alpha_composite(back.convert("RGBA"))
    lay.alpha_composite(rrect((pw, ph), 0, th["fill"]))

    # 钢板菱形纹（CF）
    if th.get("plate"):
        grid = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
        gd = ImageDraw.Draw(grid)
        step = int(9 * SCALE)
        for x in range(-ph, pw + ph, step):
            gd.line([(x, 0), (x + ph, ph)], fill=(255, 255, 255, 14), width=1)
            gd.line([(x + ph, 0), (x, ph)], fill=(255, 255, 255, 14), width=1)
        # 细噪点：钢面不干净
        import random
        random.seed(7)
        for _ in range(pw * ph // 220):
            nx, ny = random.randrange(pw), random.randrange(ph)
            gd.point((nx, ny), fill=(255, 255, 255, 12))
        lay.alpha_composite(grid)

    mask = rrect((pw, ph), int(RADIUS * SCALE), (255, 255, 255, 255)).getchannel("A")
    lay.putalpha(ImageChops.multiply(lay.getchannel("A"), mask))

    if th["sheen"] > 0:
        g = Image.new("L", (pw, ph))
        gd = g.load()
        for yy in range(ph):
            for xx in range(0, pw, 3):
                t = (xx * .55 + yy) / (pw * .55 + ph)
                v = max(0.0, 1.0 - t * 2.2) * th["sheen"] * 255
                for k in range(3):
                    if xx + k < pw:
                        gd[xx + k, yy] = int(v)
        sheen = Image.new("RGBA", (pw, ph), (255, 255, 255, 255))
        sheen.putalpha(g)
        lay.alpha_composite(sheen)

    d = ImageDraw.Draw(lay)
    f_title = font(14.5 * SCALE)
    f_sub = font(10.5 * SCALE)
    f_chip = font(12.5 * SCALE, bold=True)
    row_r = int(th.get("row_r", 12) * SCALE)
    stroke = th.get("stroke", 0)
    hl = (198, 34, 40, 236) if th.get("redhl") else (255, 255, 255, 34)
    for i, (mark, title, hint) in enumerate(ROWS_DATA):
        ry = int((PAD + i * (ROW_H + GAP)) * SCALE)
        rh = int(ROW_H * SCALE)
        rx = int(PAD * SCALE)
        rw = int(ROW_W * SCALE)
        if i == hi_row:
            lay.alpha_composite(rrect((rw, rh), row_r, hl), (rx, ry))
        cs = int(30 * SCALE)
        cx, cy = rx + int(9 * SCALE), ry + (rh - cs) // 2
        chipbg = rrect((cs, cs), cs // 2, th["chip"] if not th.get("redhl") or i != hi_row else (255, 255, 255, 46))
        lay.alpha_composite(chipbg, (cx, cy))
        d.rounded_rectangle([cx, cy, cx + cs - 1, cy + cs - 1], radius=cs // 2,
                            outline=(255, 255, 255, 46) if th["text"][0] > 200 else (0, 0, 0, 30),
                            width=1)
        d.text((cx + cs / 2, cy + cs / 2 - 1 * SCALE), mark, font=f_chip, fill=th["chip_t"], anchor="mm")
        tx = cx + cs + int(10 * SCALE)
        right = rx + rw - int((20 if th.get("cfchip") else 12) * SCALE)
        hint_w = 0
        if hint:
            hint_w = d.textlength(hint, font=f_sub) + int(8 * SCALE)
            d.text((right, ry + rh / 2), hint, font=f_sub, fill=th["sub"], anchor="rm")
        draw_clip(d, (tx, ry + rh / 2), title, f_title, th["text"],
                  right - tx - hint_w, "lm", stroke)
        if th.get("cfchip"):
            cw2, ch2 = int(10 * SCALE), int(14 * SCALE)
            d.rounded_rectangle([rx + rw - int(4 * SCALE) - cw2, ry + (rh - ch2) // 2,
                                 rx + rw - int(4 * SCALE), ry + (rh + ch2) // 2],
                                radius=int(2 * SCALE), fill=(41, 182, 232, 255),
                                outline=(11, 74, 102, 255), width=1)
        if i < len(ROWS_DATA) - 1 and i != hi_row and i + 1 != hi_row:
            ly = ry + rh + int(GAP * SCALE / 2)
            d.line([rx + int(6 * SCALE), ly, rx + rw - int(6 * SCALE), ly],
                   fill=(255, 255, 255, 16) if th["text"][0] > 200 else (0, 0, 0, 14), width=1)

    cell.alpha_composite(lay, (px, py))

    if th.get("glow"):
        gl = Image.new("RGBA", (pw + 20, ph + 20), (0, 0, 0, 0))
        ImageDraw.Draw(gl).rounded_rectangle([10, 10, pw + 9, ph + 9], radius=int(RADIUS * SCALE),
                                            outline=th["glow"] + (235,), width=max(2, int(2 * SCALE)))
        cell.alpha_composite(gl.filter(ImageFilter.GaussianBlur(11)), (px - 10, py - 10))

    rim = Image.new("RGBA", (pw + 6, ph + 6), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    bw = th.get("border_w", max(2, int(1.6 * SCALE)))
    rd.rounded_rectangle([3, 3, pw + 2, ph + 2], radius=int(RADIUS * SCALE),
                         outline=th["border"], width=bw)
    rd.rounded_rectangle([3 + bw, 3 + bw, pw + 2 - bw, ph + 2 - bw],
                         radius=max(2, int(RADIUS * SCALE) - bw),
                         outline=(255, 255, 255, 40) if th["text"][0] > 200 else (0, 0, 0, 16),
                         width=max(1, int(SCALE)))
    cell.alpha_composite(rim, (px - 3, py - 3))
    return cell


def build(out, cols=3):
    cw, ch = int(252 * SCALE), int(372 * SCALE)
    gap, head, label_h = 26, 200, 100
    n = len(THEMES)
    rows = (n + cols - 1) // cols
    W = cols * cw + (cols + 1) * gap
    H = head + rows * (ch + label_h + gap) + gap
    im = Image.new("RGBA", (W, H), (12, 12, 16, 255))
    d = ImageDraw.Draw(im)
    d.text((gap + 4, 62), "季伯快捷 · 面板主题预览（9 款）", font=font(34, bold=True), fill=(255, 255, 255))
    d.text((gap + 6, 116), "真机等比：行宽 164 / 行高 46 / 圆角 22  ·  设置 →「面板主题」里任选一款",
           font=font(16), fill=(130, 132, 144))
    for i, th in enumerate(THEMES):
        r, c = divmod(i, cols)
        x = gap + c * (cw + gap)
        y = head + r * (ch + label_h + gap)
        im.alpha_composite(draw_panel(cw, ch, th, hi_row=4), (x, y))
        d.text((x + 4, y + ch + 10), th["name"], font=font(20, bold=True), fill=(255, 255, 255))
        d.text((x + 4, y + ch + 40), th["desc"], font=font(14), fill=(140, 142, 154))
        for k, col in enumerate([th["fill"][:3], th["border"][:3], th["text"][:3]]):
            px = x + 4 + k * 26
            d.ellipse([px, y + ch + 68, px + 16, y + ch + 84], fill=col + (255,), outline=(70, 72, 84, 255))
    im.convert("RGB").save(out, quality=95)
    print("ok", out, im.size)


def build_cf(out):
    """CF 主题特写 + 元素标注。"""
    Z = 3.4
    pw, ph = int(PANEL_W * Z), int(PANEL_H * Z)
    W, H = pw + 760, ph + 320
    im = Image.new("RGBA", (W, H), (12, 12, 16, 255))
    d = ImageDraw.Draw(im)
    d.text((54, 44), "穿越火线怀旧频道 · 面板主题", font=font(38, True), fill=(255, 255, 255))
    d.text((56, 100), "照你发的 CF 怀旧频道列表取的元素：深灰钢面、菱形纹、红色选中行、亮灰分隔线、米白描边字、行尾青方块",
           font=font(16), fill=(136, 140, 152))

    cell = draw_panel(pw + 120, ph + 120, THEMES[8], hi_row=4, bg=(12, 12, 16, 255))
    im.alpha_composite(cell, (40, 160))

    px, py = 100, 220
    ax = px + pw + 46
    # 钢板纹
    d.line([ax - 30, py + 30, px + pw - 30, py + 30], fill=(46, 196, 226), width=2)
    d.text((ax, py + 18), "钢板菱形纹", font=font(17, True), fill=(46, 196, 226))
    d.text((ax, py + 42), "两组 45° 斜线现画，尺寸变了也不会糊", font=font(13), fill=(136, 140, 152))
    # 红色行
    hy = py + int((PAD + 4 * (ROW_H + GAP)) * Z) + int(ROW_H * Z / 2)
    d.line([ax - 30, hy, px + pw - 20, hy], fill=(226, 60, 60), width=2)
    d.text((ax, hy - 66), "整行压红 = 选中", font=font(17, True), fill=(230, 72, 72))
    d.text((ax, hy - 42), "红底上字是纯白 + 1pt 黑描边", font=font(13), fill=(136, 140, 152))
    d.text((ax, hy - 20), "左侧青色竖线在这款里关掉", font=font(13), fill=(136, 140, 152))
    # 青方块
    d.line([ax - 30, hy + 40, px + pw - 16, hy + 40], fill=(46, 196, 226), width=2)
    d.text((ax, hy + 30), "行尾青方块", font=font(17, True), fill=(46, 196, 226))
    d.text((ax, hy + 54), "对应 CF 右侧那排小按钮", font=font(13), fill=(136, 140, 152))
    # 分隔线
    ly = py + int((PAD + 2 * (ROW_H + GAP)) * Z + ROW_H * Z + GAP * Z / 2)
    d.line([ax - 30, ly, px + pw - 40, ly], fill=(190, 194, 200), width=2)
    d.text((ax, ly - 12), "亮灰分隔线", font=font(16, True), fill=(206, 210, 216))
    d.text((ax, ly + 12), "行圆角跟着收到 3pt，像游戏列表", font=font(13), fill=(136, 140, 152))
    # 边框
    d.text((px, py - 34), "1.4pt 亮灰金属边 + 0.42 黑色投影，底色不透", font=font(14), fill=(136, 140, 152))
    im.convert("RGB").save(out, quality=95)
    print("ok", out, im.size)


if __name__ == "__main__":
    build("/home/user/Doubao/chats/38461707876958978/面板主题预览.png", cols=3)
    build_cf("/home/user/Doubao/chats/38461707876958978/穿越火线主题.png")
