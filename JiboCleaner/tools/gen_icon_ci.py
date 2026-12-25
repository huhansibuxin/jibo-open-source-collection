#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""清道夫图标 —— 用 assets/icon 下的两张母图裁出 AppIcon.appiconset 全尺寸。

母图来源：清道夫插件图标 v1「清扫扇」
  assets/icon/JiboCleanerIcon-1024.png        完整版
  assets/icon/JiboCleanerIcon@mini-1024.png   微尺寸优化版（≤87px 用这张，细节不糊）
四角是透明的，iOS 按自己的圆角裁切，所以要先垫一层和图标本体一致的底色，
否则小尺寸上会出现黑角。
"""
import os, json, sys
from PIL import Image

ICONSET = "JiboCleaner/Assets.xcassets/AppIcon.appiconset"
FULL = "assets/icon/JiboCleanerIcon-1024.png"
MINI = "assets/icon/JiboCleanerIcon@mini-1024.png"
MINI_MAX_PX = 87          # 这个尺寸以下用微尺寸母图

for p in (FULL, MINI):
    if not os.path.exists(p):
        sys.exit("找不到图标母图：%s" % p)

full = Image.open(FULL).convert("RGBA")
mini = Image.open(MINI).convert("RGBA")
if full.size != (1024, 1024) or mini.size != (1024, 1024):
    sys.exit("母图必须是 1024x1024")


def bleed(im, zoom=1.10):
    """母图四角是透明的圆角，直接垫纯色会在角上露出色块。
    这里把母图放大后居中当底，再把原图叠上去，角上就是自己的渐变色，接缝看不出来。"""
    w, h = im.size
    big = im.resize((int(w * zoom), int(h * zoom)), Image.LANCZOS)
    canvas = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    canvas.paste(big, ((w - big.size[0]) // 2, (h - big.size[1]) // 2))
    canvas.alpha_composite(im)
    return canvas


full = bleed(full)
mini = bleed(mini)


def body_color(im):
    """图标本体底色：取左中位置，避开四角"""
    w, h = im.size
    for x in range(int(w * 0.02), int(w * 0.10)):
        r, g, b, a = im.getpixel((x, h // 2))
        if a == 255:
            return (r, g, b)
    return (11, 90, 88)


BG = body_color(mini)

NEED = [
    ("iphone", "20x20", "2x", 40), ("iphone", "20x20", "3x", 60),
    ("iphone", "29x29", "2x", 58), ("iphone", "29x29", "3x", 87),
    ("iphone", "40x40", "2x", 80), ("iphone", "40x40", "3x", 120),
    ("iphone", "60x60", "2x", 120), ("iphone", "60x60", "3x", 180),
    ("ipad", "20x20", "1x", 20), ("ipad", "20x20", "2x", 40),
    ("ipad", "29x29", "1x", 29), ("ipad", "29x29", "2x", 58),
    ("ipad", "40x40", "1x", 40), ("ipad", "40x40", "2x", 80),
    ("ipad", "76x76", "1x", 76), ("ipad", "76x76", "2x", 152),
    ("ipad", "83.5x83.5", "2x", 167),
    ("ios-marketing", "1024x1024", "1x", 1024),
]

os.makedirs(ICONSET, exist_ok=True)
for fn in os.listdir(ICONSET):
    if fn.endswith(".png"):
        os.remove(os.path.join(ICONSET, fn))

images, made = [], {}
for idiom, size, scale, px in NEED:
    name = "icon-%d.png" % px
    if px not in made:
        src = mini if px <= MINI_MAX_PX else full
        im = src.resize((px, px), Image.LANCZOS)
        flat = Image.new("RGB", (px, px), BG)
        flat.paste(im, (0, 0), im)
        flat.save(os.path.join(ICONSET, name), "PNG", optimize=True)
        made[px] = name
    images.append({"idiom": idiom, "size": size, "scale": scale, "filename": made[px]})

with open(os.path.join(ICONSET, "Contents.json"), "w") as fh:
    json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, fh, indent=2)

with open("JiboCleaner/Assets.xcassets/Contents.json", "w") as fh:
    json.dump({"info": {"author": "xcode", "version": 1}}, fh, indent=2)

# 包内直读图标（Sileo / 设置里有时不走 Assets，需要根目录图标兜底）
bundle_icon = os.path.join("JiboCleaner", "AppIcon60x60@2x.png")
small = mini.resize((120, 120), Image.LANCZOS)
flat = Image.new("RGB", (120, 120), BG)
flat.paste(small, (0, 0), small)
flat.save(bundle_icon, "PNG", optimize=True)

print("图标生成完成：%d 个尺寸，%d 项映射，底色 #%02X%02X%02X" % (len(made), len(images), BG[0], BG[1], BG[2]))
for px in sorted(made):
    print("  %-14s %8d B" % (made[px], os.path.getsize(os.path.join(ICONSET, made[px]))))
