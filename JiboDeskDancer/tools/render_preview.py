#!/usr/bin/env python3
"""按 JiboDancer.m 的同一套姿势数学预览效果（Python 版镜像，仅用于出图）。"""
import math, os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Artwork")
CJK = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
CJK_R = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"

PALETTES = [
    ((255, 94, 156), (255, 158, 199), (199, 48, 112)),   # 樱粉
    ((0, 214, 199), (125, 247, 238), (0, 158, 148)),     # 极光青
    ((255, 178, 51), (255, 218, 143), (208, 124, 0)),    # 暖金
    ((138, 92, 255), (187, 163, 255), (92, 51, 201)),    # 电紫
    ((230, 240, 255), (255, 255, 255), (169, 190, 219)), # 冰白
]
SKIN = (255, 217, 190)
INK = (43, 36, 64)


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def limb(base, angle_deg, length, side):
    a = math.radians(angle_deg)
    return (base[0] + side * length * math.sin(a), base[1] + length * math.cos(a))


def knee(hip, foot, l1, l2, bend):
    dx, dy = foot[0] - hip[0], foot[1] - hip[1]
    d = math.hypot(dx, dy)
    maxd = (l1 + l2) * 0.995
    if d > maxd and d > 1e-4:
        s = maxd / d
        dx *= s
        dy *= s
        d = maxd
    if d < 1e-4:
        return (hip[0], hip[1] + l1)
    base = math.atan2(dy, dx)
    cosA = max(-1.0, min(1.0, (d * d + l1 * l1 - l2 * l2) / (2 * d * l1)))
    ang = base + bend * math.acos(cosA)
    return (hip[0] + l1 * math.cos(ang), hip[1] + l1 * math.sin(ang))


def pose(W, H, style, t, shadow_on=True):
    u = min(W, H)
    k = u * 1.32
    ground = H * 0.985
    thigh = shin = 0.150 * k
    hip_half, shoulder_half = 0.045 * k, 0.070 * k
    spine = 0.235 * k
    upper_arm, fore_arm = 0.105 * k, 0.100 * k
    head_r = 0.085 * k

    bounce = hipDX = chestDX = headTilt = driftX = 0.0
    armLA = armRA = 148.0
    armLF = armRF = 168.0
    footLiftL = footLiftR = footShiftL = footShiftR = 0.0
    shadow_scale, shadow_alpha = 1.0, (0.16 if shadow_on else 0.0)
    stance = 0.085 * k

    if style == 0:
        beat = t * 3.2
        bounce = 0.030 * k * abs(math.sin(beat))
        hipDX = 0.018 * k * math.sin(t * 1.5)
        chestDX = -0.014 * k * math.sin(t * 1.5 + 0.9)
        headTilt = 7.0 * math.sin(t * 1.5 + 0.5)
        armLA = 132 + 26 * math.sin(beat)
        armLF = 166 + 18 * math.sin(beat + 1.0)
        armRA = 132 + 26 * math.sin(beat + math.pi)
        armRF = 166 + 18 * math.sin(beat + math.pi + 1.0)
        footLiftL = 0.014 * k * max(0.0, math.sin(beat))
        footLiftR = 0.014 * k * max(0.0, math.sin(beat + math.pi))
    elif style == 1:
        s = math.sin(t * 2.2)
        bounce = 0.010 * k * abs(math.sin(t * 2.2))
        hipDX = 0.042 * k * s
        chestDX = -0.030 * k * s
        headTilt = -9.0 * s
        armLA = 112 + 48 * math.sin(t * 2.2 + 0.4)
        armLF = 158 + 16 * math.sin(t * 2.2 + 1.2)
        armRA = 112 + 48 * math.sin(t * 2.2 + 0.4 + math.pi)
        armRF = 158 + 16 * math.sin(t * 2.2 + 1.2 + math.pi)
        footShiftL = footShiftR = 0.010 * k * s
    elif style == 2:
        hop = abs(math.sin(t * 2.6))
        bounce = 0.150 * k * hop
        footLiftL = footLiftR = 0.045 * k * hop
        shadow_scale = 1.0 - 0.30 * hop
        shadow_alpha = (0.16 if shadow_on else 0.0) * (1.0 - 0.45 * hop)
        armLA = 55 + 108 * hop
        armLF = 80 + 85 * hop
        armRA = 55 + 108 * hop
        armRF = 80 + 85 * hop
        headTilt = 4.0 * math.sin(t * 2.6)
        stance = 0.060 * k
    else:
        s = math.sin(t * 1.3)
        driftX = 0.045 * k * s
        bounce = 0.006 * k * abs(math.sin(t * 2.6))
        chestDX = 0.020 * k * math.sin(t * 1.3 + 0.6)
        hipDX = 0.010 * k * s
        headTilt = 5.0 * math.sin(t * 1.3 + 0.4)
        armLA = 95 + 18 * math.sin(t * 1.3 + 0.8)
        armRA = 48 - 16 * math.sin(t * 1.3 + 0.8)
        armLF = 122 + 12 * math.sin(t * 1.3 + 1.4)
        armRF = 72 + 10 * math.sin(t * 1.3 + 1.4)
        footShiftL = 0.045 * k * s
        footShiftR = -0.045 * k * s
        footLiftL = 0.018 * k * max(0.0, s)
        footLiftR = 0.018 * k * max(0.0, -s)

    baseX = W * 0.5 + driftX
    hipY = ground - (thigh + shin) * 0.975 - bounce

    footL = (baseX - stance + footShiftL, ground - footLiftL)
    footR = (baseX + stance + footShiftR, ground - footLiftR)
    hipL = (baseX + hipDX - hip_half, hipY)
    hipR = (baseX + hipDX + hip_half, hipY)
    hipC = (baseX + hipDX, hipY)
    kneeL = knee(hipL, footL, thigh, shin, +1.0)
    kneeR = knee(hipR, footR, thigh, shin, -1.0)

    chest = (baseX + hipDX + chestDX, hipY - spine)
    neck = (chest[0], chest[1] - 0.020 * k)
    shL = (chest[0] - shoulder_half, chest[1] + 0.014 * k)
    shR = (chest[0] + shoulder_half, chest[1] + 0.014 * k)
    elL = limb(shL, armLA, upper_arm, -1.0)
    wrL = limb(elL, armLF, fore_arm, -1.0)
    elR = limb(shR, armRA, upper_arm, +1.0)
    wrR = limb(elR, armRF, fore_arm, +1.0)

    tilt = math.radians(headTilt)
    head_off = head_r * 0.95 + 0.020 * k
    head = (chest[0] + math.sin(tilt) * head_off, chest[1] - math.cos(tilt) * head_off)

    return dict(footL=footL, footR=footR, kneeL=kneeL, kneeR=kneeR, hipL=hipL, hipR=hipR, hipC=hipC,
                chest=chest, neck=neck, shL=shL, shR=shR, elL=elL, wrL=wrL, elR=elR, wrR=wrR,
                head=head, head_r=head_r, tilt=headTilt, torso_w=0.115 * k, limb_w=0.062 * k,
                shadow_w=0.52 * k * shadow_scale, shadow_h=0.075 * k * shadow_scale,
                shadow_a=shadow_alpha)


def draw_line(d, a, b, w, color):
    d.line([a, b], fill=color, width=max(1, int(round(w))), joint="curve")
    r = w / 2.0
    for p in (a, b):
        d.ellipse((p[0] - r, p[1] - r, p[0] + r, p[1] + r), fill=color)


def draw_dancer(img, box, style, t, color_index=0, shadow_on=True):
    """box = (x, y, w, h) 对应 view 的 frame。"""
    x, y, W, H = box
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    p = pose(W, H, style, t, shadow_on)
    ox, oy = x, y

    def T(pt):
        return (ox + pt[0], oy + pt[1])

    main, light, dark = PALETTES[color_index % len(PALETTES)]

    if p["shadow_a"] > 0.01:
        cx, cy = W * 0.5, H * 0.985
        sw, sh = p["shadow_w"], p["shadow_h"]
        d.ellipse((ox + cx - sw / 2, oy + cy - sh / 2, ox + cx + sw / 2, oy + cy + sh / 2),
                  fill=(0, 0, 0, int(255 * p["shadow_a"])))

    lw, tw = p["limb_w"], p["torso_w"]
    draw_line(d, T(p["hipL"]), T(p["kneeL"]), lw, dark)
    draw_line(d, T(p["kneeL"]), T(p["footL"]), lw * 0.92, dark)
    draw_line(d, T(p["hipR"]), T(p["kneeR"]), lw, main)
    draw_line(d, T(p["kneeR"]), T(p["footR"]), lw * 0.92, main)
    for f in (p["footL"], p["footR"]):
        c = T(f)
        r = lw * 0.55
        d.ellipse((c[0] - r, c[1] - r, c[0] + r, c[1] + r), fill=light)

    draw_line(d, T(p["hipC"]), T(p["chest"]), tw, main)
    draw_line(d, T(p["hipL"]), T(p["hipR"]), tw * 0.52, dark)

    draw_line(d, T(p["shL"]), T(p["elL"]), lw, dark)
    draw_line(d, T(p["elL"]), T(p["wrL"]), lw * 0.9, dark)
    draw_line(d, T(p["shR"]), T(p["elR"]), lw, main)
    draw_line(d, T(p["elR"]), T(p["wrR"]), lw * 0.9, main)
    for w_ in (p["wrL"], p["wrR"]):
        c = T(w_)
        r = lw * 0.45
        d.ellipse((c[0] - r, c[1] - r, c[0] + r, c[1] + r), fill=light)

    draw_line(d, T(p["chest"]), T(p["neck"]), tw * 0.52, SKIN)

    # 头：单独一层，按 tilt 旋转
    hr = p["head_r"]
    size = int(hr * 4)
    head_img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hd = ImageDraw.Draw(head_img)
    cx = cy = size / 2
    hd.ellipse((cx - hr, cy - hr, cx + hr, cy + hr), fill=SKIN)
    hd.pieslice((cx - hr * 1.02, cy - hr * 1.02, cx + hr * 1.02, cy + hr * 1.02), 180, 360, fill=INK)
    hd.ellipse((cx - hr * 1.02, cy - hr * 0.32, cx - hr * 0.60, cy + hr * 0.68), fill=INK)
    hd.ellipse((cx + hr * 0.60, cy - hr * 0.32, cx + hr * 1.02, cy + hr * 0.68), fill=INK)
    eye_w = hr * 0.22
    hd.ellipse((cx - hr * 0.40, cy + hr * 0.02, cx - hr * 0.40 + eye_w, cy + hr * 0.26), fill=INK)
    hd.ellipse((cx + hr * 0.18, cy + hr * 0.02, cx + hr * 0.18 + eye_w, cy + hr * 0.26), fill=INK)
    hd.arc((cx - hr * 0.34, cy + hr * 0.18 - hr * 0.34, cx + hr * 0.34, cy + hr * 0.18 + hr * 0.34),
            20, 160, fill=INK, width=max(1, int(hr * 0.10)))
    hd.ellipse((cx - hr * 0.66, cy + hr * 0.10, cx - hr * 0.36, cy + hr * 0.28), fill=(255, 115, 140, 90))
    hd.ellipse((cx + hr * 0.36, cy + hr * 0.10, cx + hr * 0.66, cy + hr * 0.28), fill=(255, 115, 140, 90))
    head_img = head_img.rotate(p["tilt"], resample=Image.BICUBIC, center=(cx, cy))
    hx = ox + p["head"][0] - size / 2
    hy = oy + p["head"][1] - size / 2
    layer.alpha_composite(head_img, (int(hx), int(hy)))

    img.alpha_composite(layer)


def wallpaper(w, h):
    img = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(img)
    top, bottom = (46, 28, 74), (18, 14, 34)
    for y in range(h):
        d.line([(0, y), (w, y)], fill=lerp(top, bottom, y / (h - 1)))
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((-w * 0.35, h * 0.02, w * 0.55, h * 0.42), fill=(255, 92, 158, 90))
    gd.ellipse((w * 0.45, h * 0.18, w * 1.35, h * 0.62), fill=(96, 92, 255, 80))
    gd.ellipse((w * 0.1, h * 0.62, w * 0.9, h * 1.05), fill=(0, 200, 190, 46))
    glow = glow.filter(ImageFilter.GaussianBlur(int(w * 0.12)))
    return Image.alpha_composite(img.convert("RGBA"), glow)


def phone_mock():
    W, H = 1170, 2532
    canvas = wallpaper(W, H)
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)

    # 图标网格
    cols, rows = 4, 6
    margin_x, top = 96, 300
    cell = (W - margin_x * 2) / cols
    icon = 168
    labels = ["照片", "相机", "时钟", "天气", "日历", "地图", "音乐", "设置", "邮件", "商店", "文件", "健康",
              "提醒", "钱包", "股票", "播客", "图书", "视频", "家庭", "快捷", "翻译", "计算", "备忘", "测距"]
    label_font = ImageFont.truetype(CJK_R, 30)
    for i in range(cols * rows):
        r, c = divmod(i, cols)
        cx = margin_x + cell * c + cell / 2
        cy = top + r * (cell + 34) + icon / 2
        box = (cx - icon / 2, cy - icon / 2, cx + icon / 2, cy + icon / 2)
        d.rounded_rectangle(box, radius=42, fill=(255, 255, 255, 44), outline=(255, 255, 255, 26), width=2)
        s = icon * 0.26
        d.ellipse((cx - s, cy - s, cx + s, cy + s), fill=(255, 255, 255, 60))
        tw = d.textlength(labels[i], font=label_font)
        d.text((cx - tw / 2, cy + icon / 2 + 8), labels[i], font=label_font, fill=(255, 255, 255, 185))

    # Dock
    dock_top = H - 300
    d.rounded_rectangle((60, dock_top, W - 60, H - 70), radius=96, fill=(255, 255, 255, 38))
    for i in range(4):
        cx = 60 + (W - 120) / 4 * (i + 0.5)
        cy = dock_top + 115
        d.rounded_rectangle((cx - 84, cy - 84, cx + 84, cy + 84), radius=42, fill=(255, 255, 255, 54))

    # 状态栏
    clock = ImageFont.truetype(CJK, 40)
    d.text((90, 90), "23:26", font=clock, fill=(255, 255, 255, 235))
    d.rounded_rectangle((W - 330, 92, W - 250, 128), radius=18, fill=(255, 255, 255, 190))
    d.rounded_rectangle((W - 240, 96, W - 110, 124), radius=14, fill=(255, 255, 255, 190))

    canvas = Image.alpha_composite(canvas, overlay)

    # 舞者
    size_pt = 96
    hgt = size_pt / 393 * W
    wid = hgt * 0.95
    cx = W * 0.5
    bottom = H * 0.88
    draw_dancer(canvas, (cx - wid / 2, bottom - hgt, wid, hgt), 0, 1.15, 0)

    canvas.convert("RGB").save(os.path.join(OUT, "桌面效果.png"), quality=95)


def steps_strip():
    cell_w, cell_h = 420, 520
    W, H = cell_w * 4, cell_h + 130
    img = Image.new("RGBA", (W, H), (16, 13, 26, 255))
    d = ImageDraw.Draw(img)
    names = ["街舞", "摇摆", "蹦跳", "太空步"]
    phases = [1.15, 0.55, 0.62, 1.05]
    fonts = ImageFont.truetype(CJK, 46)
    for i, name in enumerate(names):
        ox = i * cell_w
        d.rounded_rectangle((ox + 16, 16, ox + cell_w - 16, cell_h - 6), radius=44, fill=(255, 255, 255, 12))
        size = 330
        draw_dancer(img, (ox + cell_w / 2 - size * 0.95 / 2, cell_h - 40 - size, size * 0.95, size),
                    i, phases[i], i)
        tw = d.textlength(name, font=fonts)
        d.text((ox + (cell_w - tw) / 2, cell_h + 8), name, font=fonts, fill=(255, 255, 255, 235))
    img.convert("RGB").save(os.path.join(OUT, "四步预览.png"), quality=95)


if __name__ == "__main__":
    phone_mock()
    steps_strip()
    print("previews written to", OUT)
