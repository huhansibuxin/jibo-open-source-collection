#!/usr/bin/env python3
"""面板主题预览 v3：真机几何 + 玻璃质感 + 8 款配色。

几何与真机一致：行宽 164、行高 46、行距 2、内边距 8、圆角 22（面板宽 180）。
玻璃用「壁纸高斯模糊 + 半透明底色 + 斜向高光 + 双层描边」近似。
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
    """壁纸：竖向渐变 + 两个径向光斑 + 模糊，模拟 iOS 壁纸。"""
    im = vgrad(w, h, base[0], base[1]).convert("RGB")
    glow = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(glow)
    d.ellipse([int(-w * .3), int(h * .05), int(w * 1.05), int(h * .75)], fill=120)
    d.ellipse([int(w * .35), int(h * .55), int(w * 1.5), int(h * 1.3)], fill=90)
    glow = glow.filter(ImageFilter.GaussianBlur(w // 5))
    tint = Image.new("RGB", (w, h), blob1)
    im = Image.composite(tint, im, glow)
    glow2 = Image.new("L", (w, h), 0)
    ImageDraw.Draw(glow2).ellipse([int(w * .55), int(-h * .2), int(w * 1.6), int(h * .5)], fill=110)
    glow2 = glow2.filter(ImageFilter.GaussianBlur(w // 4))
    im = Image.composite(Image.new("RGB", (w, h), blob2), im, glow2)
    if bright != 1.0:
        im = im.point(lambda v: min(255, int(v * bright)))
    return im


THEMES = [
    dict(name="深色玻璃 · 默认", desc="默认款，任何壁纸上都稳",
         fill=(18, 18, 23, 198), border=(255, 255, 255, 34), text=(255, 255, 255),
         sub=(255, 255, 255, 130), chip=(255, 255, 255, 30), chip_t=(255, 255, 255, 235),
         sheen=.13, blur=10, wall=((26, 30, 52), (66, 52, 78), (58, 104, 150), (140, 96, 150)),
         grad=None, glow=None),
    dict(name="液态玻璃", desc="最透，像 iOS 26 的 Liquid Glass",
         fill=(214, 230, 255, 74), border=(255, 255, 255, 108), text=(255, 255, 255),
         sub=(255, 255, 255, 190), chip=(255, 255, 255, 62), chip_t=(255, 255, 255, 240),
         sheen=.26, blur=14, wall=((30, 44, 92), (96, 74, 132), (60, 132, 200), (156, 118, 190)),
         grad=None, glow=None),
    dict(name="纯黑 OLED", desc="省电、对比最强、不挡桌面",
         fill=(0, 0, 0, 255), border=(255, 255, 255, 20), text=(255, 255, 255),
         sub=(255, 255, 255, 110), chip=(255, 255, 255, 22), chip_t=(255, 255, 255, 230),
         sheen=0.0, blur=0, wall=((14, 14, 20), (26, 22, 34), (40, 40, 60), (60, 50, 80)),
         grad=None, glow=None),
    dict(name="浅色磨砂", desc="白天/浅壁纸更耐看，文字转深色",
         fill=(252, 252, 255, 232), border=(0, 0, 0, 20), text=(20, 20, 24),
         sub=(60, 60, 70, 150), chip=(0, 0, 0, 10), chip_t=(30, 30, 36, 220),
         sheen=0.0, blur=9, wall=((238, 242, 252), (206, 220, 242), (255, 255, 255), (176, 200, 236)),
         grad=None, glow=None, bright=1.05),
    dict(name="跟随短柄色", desc="跟短柄同色，一整片青蓝",
         fill=(16, 104, 134, 228), border=(140, 236, 255, 80), text=(255, 255, 255),
         sub=(255, 255, 255, 175), chip=(255, 255, 255, 50), chip_t=(255, 255, 255, 240),
         sheen=.18, blur=7, wall=((22, 90, 118), (10, 44, 66), (36, 150, 176), (12, 60, 96)),
         grad=((38, 156, 188), (10, 56, 80)), glow=None),
    dict(name="霓虹描边", desc="黑底 + 青色发光边，夜里最亮眼",
         fill=(10, 10, 16, 242), border=(0, 214, 255, 235), text=(255, 255, 255),
         sub=(0, 214, 255, 200), chip=(0, 214, 255, 46), chip_t=(180, 244, 255, 255),
         sheen=.07, blur=5, wall=((8, 10, 18), (18, 22, 40), (0, 120, 160), (30, 40, 80)),
         grad=None, glow=(0, 214, 255)),
    dict(name="日落琥珀", desc="暖色，配夜景/黄昏壁纸",
         fill=(38, 22, 16, 210), border=(255, 206, 150, 70), text=(255, 248, 240),
         sub=(255, 226, 190, 170), chip=(255, 210, 160, 46), chip_t=(255, 246, 236, 240),
         sheen=.20, blur=9, wall=((64, 26, 28), (26, 12, 20), (232, 128, 62), (150, 60, 60)),
         grad=None, glow=None),
    dict(name="雾紫星夜", desc="冷紫渐变，玻璃感最柔",
         fill=(46, 34, 78, 196), border=(214, 182, 255, 80), text=(255, 252, 255),
         sub=(226, 210, 255, 175), chip=(226, 196, 255, 44), chip_t=(255, 250, 255, 240),
         sheen=.22, blur=11, wall=((28, 20, 56), (12, 10, 26), (120, 84, 210), (60, 40, 120)),
         grad=None, glow=None),
]


def draw_panel(cell_w, cell_h, th, hi_row=0):
    """返回一张 cell：壁纸 + 居中面板。"""
    cell = Image.new("RGBA", (cell_w, cell_h), (0, 0, 0, 255))
    wall = wallpaper(cell_w, cell_h, (th["wall"][0], th["wall"][1]), th["wall"][2], th["wall"][3],
                     th.get("bright", 1.0))
    cell.paste(wall, (0, 0))

    pw, ph = int(PANEL_W * SCALE), int(PANEL_H * SCALE)
    px, py = (cell_w - pw) // 2, (cell_h - ph) // 2

    # 阴影
    sh = rrect((pw + 40, ph + 40), int(RADIUS * SCALE) + 12, (0, 0, 0, 130))
    sh = sh.filter(ImageFilter.GaussianBlur(18))
    cell.alpha_composite(sh, (px - 20, py - 12))

    # 玻璃底：模糊壁纸 + 底色
    back = cell.crop((px, py, px + pw, py + ph)).filter(
        ImageFilter.GaussianBlur(max(1, th["blur"]) * SCALE / 2))
    if th["grad"]:
        back = Image.composite(vgrad(pw, ph, th["grad"][0], th["grad"][1]).convert("RGB"), back,
                               Image.new("L", (pw, ph), 118))
    lay = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
    lay.alpha_composite(back.convert("RGBA"))
    lay.alpha_composite(rrect((pw, ph), 0, th["fill"]))
    mask = rrect((pw, ph), int(RADIUS * SCALE), (255, 255, 255, 255)).getchannel("A")
    lay.putalpha(ImageChops.multiply(lay.getchannel("A"), mask))

    # 斜向高光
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

    # 行
    r = int(ROW_H * ROWS * 0 + RADIUS * SCALE)
    d = ImageDraw.Draw(lay)
    f_title = font(14.5 * SCALE)
    f_sub = font(10.5 * SCALE)
    f_chip = font(12.5 * SCALE, bold=True)
    for i, (mark, title, hint) in enumerate(ROWS_DATA):
        ry = int((PAD + i * (ROW_H + GAP)) * SCALE)
        rh = int(ROW_H * SCALE)
        rx = int(PAD * SCALE)
        rw = int(ROW_W * SCALE)
        if i == hi_row:
            hl = rrect((rw, rh), int(12 * SCALE), (255, 255, 255, 34))
            lay.alpha_composite(hl, (rx, ry))
        # 徽标
        cs = int(30 * SCALE)
        cx, cy = rx + int(9 * SCALE), ry + (rh - cs) // 2
        chipbg = rrect((cs, cs), cs // 2, th["chip"])
        chipgrad = vgrad(cs, cs, (255, 255, 255, 26), (0, 0, 0, 26))
        chipgrad.putalpha(ImageChops.multiply(chipgrad.getchannel("A"), chipbg.getchannel("A")))
        lay.alpha_composite(chipbg, (cx, cy))
        lay.alpha_composite(chipgrad, (cx, cy))
        d.rounded_rectangle([cx, cy, cx + cs - 1, cy + cs - 1], radius=cs // 2,
                           outline=(255, 255, 255, 40) if th["text"][0] > 200 else (0, 0, 0, 30),
                           width=1)
        d.text((cx + cs / 2, cy + cs / 2 - 1 * SCALE), mark, font=f_chip, fill=th["chip_t"], anchor="mm")
        # 标题
        tx = cx + cs + int(10 * SCALE)
        tw = rw - (tx - rx)
        if hint:
            d.text((rx + rw - int(12 * SCALE), ry + rh / 2), hint, font=f_sub, fill=th["sub"], anchor="rm")
            tw -= int(d.textlength(hint, font=f_sub) + 14 * SCALE)
        d.text((tx, ry + rh / 2), title, font=f_title, fill=th["text"], anchor="lm")
        # 分隔线
        if i < len(ROWS_DATA) - 1 and i != hi_row and i + 1 != hi_row:
            ly = ry + rh + int(GAP * SCALE / 2)
            d.line([rx + int(6 * SCALE), ly, rx + rw - int(6 * SCALE), ly],
                   fill=(255, 255, 255, 16) if th["text"][0] > 200 else (0, 0, 0, 14), width=1)

    # 双层描边 / 发光
    if th["glow"]:
        gl = Image.new("RGBA", (pw + 20, ph + 20), (0, 0, 0, 0))
        ImageDraw.Draw(gl).rounded_rectangle([10, 10, pw + 9, ph + 9], radius=int(RADIUS * SCALE),
                                            outline=th["glow"] + (235,), width=max(2, int(2 * SCALE)))
        gl = gl.filter(ImageFilter.GaussianBlur(11))
        cell.alpha_composite(gl, (px - 10, py - 10))
    cell.alpha_composite(lay, (px, py))
    # 描边：只画 outline，绝不填充（否则整块被 border 色染掉）
    rim = Image.new("RGBA", (pw + 6, ph + 6), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    bw = max(2, int(1.6 * SCALE))
    rd.rounded_rectangle([3, 3, pw + 2, ph + 2], radius=int(RADIUS * SCALE),
                         outline=th["border"], width=bw)
    rd.rounded_rectangle([3 + bw, 3 + bw, pw + 2 - bw, ph + 2 - bw],
                         radius=max(2, int(RADIUS * SCALE) - bw),
                         outline=(255, 255, 255, 40) if th["text"][0] > 200 else (0, 0, 0, 16),
                         width=max(1, int(SCALE)))
    cell.alpha_composite(rim, (px - 3, py - 3))
    return cell


def build(out, cols=4):
    cw, ch = int(252 * SCALE), int(372 * SCALE)
    gap = 26
    head = 200
    label_h = 96
    n = len(THEMES)
    rows = (n + cols - 1) // cols
    W = cols * cw + (cols + 1) * gap
    H = head + rows * (ch + label_h + gap) + gap
    im = Image.new("RGBA", (W, H), (12, 12, 16, 255))
    d = ImageDraw.Draw(im)
    d.text((gap + 4, 62), "季伯快捷 · 面板主题预览", font=font(34, bold=True), fill=(255, 255, 255))
    d.text((gap + 6, 116), "真机等比：行宽 164 / 行高 46 / 圆角 22  ·  每款都是「短柄呼出后的面板」实际样子",
           font=font(16), fill=(130, 132, 144))

    for i, th in enumerate(THEMES):
        r, c = divmod(i, cols)
        x = gap + c * (cw + gap)
        y = head + r * (ch + label_h + gap)
        cell = draw_panel(cw, ch, th, hi_row=0)
        im.alpha_composite(cell, (x, y))
        # 选中/角标
        d.text((x + 4, y + ch + 10), th["name"], font=font(20, bold=True), fill=(255, 255, 255))
        d.text((x + 4, y + ch + 40), th["desc"], font=font(14), fill=(140, 142, 154))
        # 色点
        for k, col in enumerate([th["fill"][:3], th["border"][:3], th["text"][:3]]):
            px = x + 4 + k * 26
            d.ellipse([px, y + ch + 66, px + 16, y + ch + 82], fill=col + (255,),
                      outline=(70, 72, 84, 255))
    im.convert("RGB").save(out, quality=95)
    print("ok", out, im.size)


if __name__ == "__main__":
    build("/home/user/Doubao/chats/38461707876958978/面板主题预览.png", cols=4)
