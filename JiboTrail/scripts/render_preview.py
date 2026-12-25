#!/usr/bin/env python3
"""render_preview.py — 生成「季伯轨迹」设置页排版效果图（离线 PIL）。"""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REG = '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc'
MED = '/usr/share/fonts/opentype/noto/NotoSansCJK-Medium.ttc'

W, H = 1290, 2796
BG = (242, 242, 247)
CARD = (255, 255, 255)
INK = (28, 28, 30)
SUB = (142, 142, 147)
LINE = (232, 232, 236)
PINK = (255, 59, 107)
TRACK = (229, 229, 234)
GREEN = (52, 199, 89)

def font(path, size):
    return ImageFont.truetype(path, size)

img = Image.new('RGB', (W, H), BG)
d = ImageDraw.Draw(img)

MARGIN = 48
CARD_W = W - MARGIN * 2

def rounded_card(x, y, w, h, r=28, fill=CARD):
    d.rounded_rectangle([x, y, x + w, y + h], radius=r, fill=fill)

def text(x, y, s, f, fill=INK):
    d.text((x, y), s, font=f, fill=fill)

def switch(cx, cy, on=True):
    w, h = 104, 62
    x, y = cx - w / 2, cy - h / 2
    d.rounded_rectangle([x, y, x + w, y + h], radius=h / 2,
                        fill=PINK if on else TRACK)
    r = h - 12
    mx = x + (w - r - 6) if on else x + 6
    d.ellipse([mx, y + 6, mx + r, y + r + 6], fill=(255, 255, 255))

def minus_plus(cx, cy, side):
    r = 30
    x = cx - r
    d.ellipse([x, cy - r, x + 2 * r, cy + r], outline=PINK, width=5)
    if side == 'minus':
        d.line([x + 13, cy, x + 2 * r - 13, cy], fill=PINK, width=6)
    else:
        d.line([x + 13, cy, x + 2 * r - 13, cy], fill=PINK, width=6)
        d.line([x + r, cy - 13, x + r, cy + 13], fill=PINK, width=6)

def slider(y, label, value, lo, hi, fill_ratio):
    rounded_card(MARGIN, y, CARD_W, 116)
    # 上层：标题 + 右侧数值
    text(MARGIN + 28, y + 20, label, font(MED, 34), INK)
    vf = font(REG, 32)
    vw = d.textlength(value, font=vf)
    # 下层：− 圈 / 轨道 / + 圈
    ty = y + 78
    minus_cx = MARGIN + 28 + 44
    plus_cx = W - MARGIN - 28 - 44
    text(plus_cx - 46 - vw, y + 22, value, vf, SUB)
    minus_plus(minus_cx, ty, 'minus')
    minus_plus(plus_cx, ty, 'plus')
    track_x = minus_cx + 46
    track_w = plus_cx - 46 - track_x
    d.rounded_rectangle([track_x, ty - 7, track_x + track_w, ty + 7], radius=7, fill=TRACK)
    fill_w = track_w * fill_ratio
    d.rounded_rectangle([track_x, ty - 7, track_x + fill_w, ty + 7], radius=7, fill=PINK)
    kx = track_x + fill_w
    d.ellipse([kx - 26, ty - 26, kx + 26, ty + 26], fill=(255, 255, 255),
              outline=(230, 230, 235), width=2)

# ---------- 状态栏 ----------
text(MARGIN, 56, '10:21', font(MED, 40), INK)
# 右侧：网速 / 电量环（示意）
d.ellipse([W - MARGIN - 120, 44, W - MARGIN - 40, 124], outline=GREEN, width=8)
d.ellipse([W - MARGIN - 104, 60, W - MARGIN - 56, 108], fill=(20, 20, 20))

# ---------- 导航栏 ----------
text(MARGIN, 176, '<', font(MED, 46), (10, 90, 255))
text(MARGIN + 56, 182, '季伯轨迹', font(MED, 38), (10, 90, 255))
# 中间小图标
icon = Image.open(os.path.join(ROOT, 'icon', 'JiboTrailIcon@3x.png')).resize((72, 72), Image.LANCZOS)
img.paste(icon, (W // 2 - 36, 176), icon)

# ---------- 头部卡片 ----------
hy = 288
rounded_card(MARGIN, hy, CARD_W, 196)
big = Image.open(os.path.join(ROOT, 'icon', 'JiboTrailIcon@3x.png')).resize((116, 116), Image.LANCZOS)
img.paste(big, (MARGIN + 28, hy + 40), big)
text(MARGIN + 176, hy + 38, '季伯轨迹', font(MED, 44), INK)
text(MARGIN + 176, hy + 96, '触摸圆点 · 轨迹连线 · 录屏演示', font(REG, 28), SUB)
text(MARGIN + 176, hy + 138, '版本 0.1.0 (1)', font(REG, 24), SUB)
# 启用胶囊
pw, ph = 150, 48
px, py = W - MARGIN - 28 - pw, hy + 40
d.rounded_rectangle([px, py, px + pw, py + ph], radius=ph / 2,
                    fill=(224, 247, 230))
d.ellipse([px + 20, py + 17, px + 33, py + 30], fill=GREEN)
text(px + 46, py + 11, '已启用', font(MED, 26), GREEN)

# ---------- 分组 1：基础 ----------
gy = 540
text(MARGIN, gy, '基础', font(REG, 28), SUB)
c1y = gy + 48
rounded_card(MARGIN, c1y, CARD_W, 116)
row_h = 116
text(MARGIN + 28, c1y + 38, '启用季伯轨迹', font(MED, 34), INK)
switch(W - MARGIN - 80, c1y + row_h / 2, True)

# ---------- 分组 2：触摸外观 ----------
gy2 = c1y + row_h + 60
text(MARGIN, gy2, '触摸外观', font(REG, 28), SUB)
c2y = gy2 + 48
rounded_card(MARGIN, c2y, CARD_W, 6 * 116)
# 颜色行
def color_row(y, label, hex_color):
    text(MARGIN + 28, y + 38, label, font(MED, 34), INK)
    r = 38
    cx = W - MARGIN - 28 - r
    d.ellipse([cx - r, y + 30, cx + r, y + 30 + 2 * r], fill=hex_color,
              outline=(255, 255, 255), width=4)
    d.ellipse([cx - r - 5, y + 25, cx + r + 5, y + 30 + 2 * r + 5],
              outline=LINE, width=2)

color_row(c2y, '填充颜色', (255, 107, 157))
d.line([MARGIN + 28, c2y + 116, W - MARGIN, c2y + 116], fill=LINE, width=2)
color_row(c2y + 116, '边框颜色', (255, 59, 107))
# 滑块行
slider(c2y + 232, '不透明度', '50%', 0, 1, 0.5)
slider(c2y + 348, '填充大小', '40.0 pt', 8, 200, (40 - 8) / 192)
slider(c2y + 464, '边框宽度', '3.0 pt', 0, 20, 3 / 20)
slider(c2y + 580, '圆角半径', '30.0 pt', 0, 100, 30 / 100)

# ---------- 分组 3：动画 ----------
gy3 = c2y + 6 * 116 + 56
text(MARGIN, gy3, '动画', font(REG, 28), SUB)
c3y = gy3 + 48
rounded_card(MARGIN, c3y, CARD_W, 3 * 116)
slider(c3y, '动画持续时间', '0.3 s', 0.05, 2, (0.3 - 0.05) / 1.95)
slider(c3y + 116, '抬起缩放', '2.0 x', 1, 5, (2.0 - 1) / 4)
text(MARGIN + 28, c3y + 232 + 38, '轨迹连线效果', font(MED, 34), INK)
switch(W - MARGIN - 80, c3y + 232 + row_h / 2, True)

# ---------- 底部 ----------
fy = c3y + 3 * 116 + 70
text(MARGIN, fy, '季伯轨迹 · 由 季伯腾 制作', font(REG, 26), SUB)
text(MARGIN, fy + 44, '适配 iOS 15.0 – 17.3.1 · 无根 / 隐根双引擎', font(REG, 24), SUB)

out = os.path.join(ROOT, 'preview-设置页.png')
img.save(out, 'PNG')
print('saved', out, img.size)
