#!/usr/bin/env python3
"""生成季伯桌面舞者的包图标与设置行图标（纯矢量近似，无外部素材）。"""
from PIL import Image, ImageDraw, ImageFilter
import math, os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "layout", "Library", "PreferenceLoader", "Preferences")
S = 1024


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def rounded(draw, box, r, fill):
    draw.rounded_rectangle(box, radius=r, fill=fill)


def make_icon():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # 背景渐变（樱粉 -> 电紫）
    grad = Image.new("RGB", (S, S))
    gd = ImageDraw.Draw(grad)
    top = (255, 108, 168)
    bottom = (108, 74, 255)
    for y in range(S):
        gd.line([(0, y), (S, y)], fill=lerp(top, bottom, y / (S - 1)))
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    rounded(md, (0, 0, S - 1, S - 1), 230, 255)
    img.paste(grad, (0, 0), mask)

    # 顶部高光
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gdr = ImageDraw.Draw(glow)
    gdr.ellipse((-260, -520, S + 260, 430), fill=(255, 255, 255, 60))
    glow = glow.filter(ImageFilter.GaussianBlur(70))
    img = Image.alpha_composite(img, Image.composite(glow, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))

    d = ImageDraw.Draw(img)

    # 舞者：白色线条小人，双臂上扬
    cx, base = S * 0.5, S * 0.80
    head_r = S * 0.088
    head = (cx, S * 0.285)
    neck = (cx, S * 0.385)
    hip = (cx, S * 0.545)
    sh_l, sh_r = (cx - S * 0.075, S * 0.415), (cx + S * 0.075, S * 0.415)

    def limb(a, b, w, col=(255, 255, 255, 255)):
        d.line([a, b], fill=col, width=int(w), joint="curve")
        r = w / 2
        for p in (a, b):
            d.ellipse((p[0] - r, p[1] - r, p[0] + r, p[1] + r), fill=col)

    white = (255, 255, 255, 255)
    shadow = (86, 30, 92, 60)
    # 影子
    d.ellipse((cx - S * 0.20, base - S * 0.035, cx + S * 0.20, base + S * 0.035), fill=shadow)

    # 腿：一腿伸直一腿抬起
    hip_l = (cx - S * 0.030, S * 0.545)
    hip_r = (cx + S * 0.030, S * 0.545)
    knee_l = (cx - S * 0.105, S * 0.665)
    foot_l = (cx - S * 0.135, S * 0.785)
    knee_r = (cx + S * 0.105, S * 0.640)
    foot_r = (cx + S * 0.180, S * 0.560)
    limb(hip_l, knee_l, S * 0.055)
    limb(knee_l, foot_l, S * 0.050)
    limb(hip_r, knee_r, S * 0.055)
    limb(knee_r, foot_r, S * 0.050)

    # 躯干
    limb(hip, head, S * 0.105)
    # 手臂：左手上举、右手侧平举
    elbow_l = (cx - S * 0.145, S * 0.320)
    wrist_l = (cx - S * 0.215, S * 0.185)
    elbow_r = (cx + S * 0.155, S * 0.330)
    wrist_r = (cx + S * 0.245, S * 0.250)
    limb(sh_l, elbow_l, S * 0.052)
    limb(elbow_l, wrist_l, S * 0.047)
    limb(sh_r, elbow_r, S * 0.052)
    limb(elbow_r, wrist_r, S * 0.047)

    # 头
    d.ellipse((head[0] - head_r, head[1] - head_r, head[0] + head_r, head[1] + head_r), fill=white)
    # 笑脸
    ink = (108, 30, 96, 235)
    d.ellipse((head[0] - head_r * 0.42, head[1] - head_r * 0.20,
               head[0] - head_r * 0.16, head[1] + head_r * 0.06), fill=ink)
    d.ellipse((head[0] + head_r * 0.16, head[1] - head_r * 0.20,
               head[0] + head_r * 0.42, head[1] + head_r * 0.06), fill=ink)
    d.arc((head[0] - head_r * 0.46, head[1] - head_r * 0.05,
           head[0] + head_r * 0.46, head[1] + head_r * 0.55), 20, 160, fill=ink, width=int(S * 0.012))

    # 音符点缀
    for (nx, ny, rr, rot) in [(S * 0.815, S * 0.175, S * 0.030, 0), (S * 0.175, S * 0.505, S * 0.022, 0)]:
        d.ellipse((nx - rr, ny - rr * 0.8, nx + rr, ny + rr * 0.8), fill=(255, 255, 255, 215))
        d.line([(nx + rr * 0.9, ny), (nx + rr * 0.9, ny - S * 0.085)], fill=(255, 255, 255, 215), width=int(S * 0.012))

    return img


def main():
    icon = make_icon()
    icon.save(os.path.join(OUT, "..", "..", "..", "..", "..", "Artwork", "StoreIcon.png"))

    # 设置行图标三档（29/58/87），带 1px 透明度交由系统背景
    for name, size in [("DeskDancer.png", 29), ("DeskDancer@2x.png", 58), ("DeskDancer@3x.png", 87)]:
        icon.resize((size, size), Image.LANCZOS).save(os.path.join(OUT, name))

    # 256 预览
    icon.resize((256, 256), Image.LANCZOS).save(os.path.join(OUT, "..", "..", "..", "..", "..", "Artwork", "icon-preview-256.png"))
    print("icons written to", OUT)


if __name__ == "__main__":
    main()
