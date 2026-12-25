#!/usr/bin/env python3
# 生成设置页 plist（单页平铺，binary plist）。选项不再跳子页：1.0.17/1.0.18 的子页在 iOS 16.5 上加载不出内容。
import os, plistlib

DOMAIN = "local.jibo.batteryicon"
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PREFS = os.path.join(ROOT, "layout/Library/PreferenceLoader/Preferences")

def _ver():
    """版本号跟 control 走，避免 plist 标题和包版本对不上。"""
    with open(os.path.join(ROOT, "control"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("Version:"):
                return line.split(":", 1)[1].strip()
    return "0"


VER = _ver()


def group(label=None, footer=None):
    d = {"cell": "PSGroupCell"}
    if label:
        d["label"] = label
    if footer:
        d["footerText"] = footer
    return d


def switch(key, label, default, footer=None):
    d = {
        "cell": "PSSwitchCell",
        "label": label,
        "key": key,
        "defaults": DOMAIN,
        "default": default,
        "PostNotification": DOMAIN + "/changed",
    }
    if footer:
        d["footerText"] = footer
    return d


def edit(key, label, default, footer=None):
    d = {
        "cell": "PSEditTextCell",
        "label": label,
        "key": key,
        "defaults": DOMAIN,
        "default": default,
        "PostNotification": DOMAIN + "/changed",
    }
    if footer:
        d["footerText"] = footer
    return d


def button(label, action):
    return {"cell": "PSButtonCell", "label": label, "action": action}


def chip(kind, height):
    """1.0.30 自定义图形格子（形状 5x2 / 配色 5x1），绘制在 Preferences 进程里"""
    return {"cell": "PSTableCell", "jbKind": kind, "height": height, "label": ""}


def stepper(kind, label, height=44):
    return {"cell": "PSTableCell", "jbKind": kind, "jbTitle": label, "height": height}


ITEMS = [
    group("季伯电池图标 " + VER,
          "状态栏电池皮肤 · iOS 15.0 - 17.3.1 · 点一下即生效，不用重启"),

    switch("Enabled", "启用图标", False),

    group("形状",
          "上面选分组，下面点一下就换，状态栏立刻变。"),
    chip("shape", 128),

    group("填充颜色",
          "只换填充色，描边仍按浅底黑边 / 深底白边自动反色。"),
    chip("color", 156),
    switch("LowBatteryColor", "低电量自动转红（≤20%）", True,
           "≤10% 且没在充电时再加缓慢轻闪。"),
    switch("WaterFill", "液体水位填充（从下往上涨）", False,
           "打开后电量像水一样从底部涨落，带轻微波纹；关掉是原来的横向填充。"),

    group("描边",
          "浅色状态栏用细的清爽，深色背景用粗的醒目；压边就把字号调小一点。"),
    chip("stroke", 96),
    switch("GlossOn", "玻璃高光与竖向渐变", True,
           "图标顶部加一道反光、底部压暗一点，扁平形状也有厚度；嫌花可以关掉。"),

    group("数字",
          "关掉百分比就只剩电量条；系统字体更清晰，窄体压缩能塞更大字号。"),
    switch("DigitsEnabled", "显示图形内百分比", True),
    switch("SystemFont", "使用系统默认字体", False),
    switch("DigitStroke", "数字加细描边", True,
           "低电量时淡色空槽上也看得清；觉得字发胖可以关掉。"),
    stepper("font", "字号上限"),

    group("位置",
          "单位是图标自身单位，范围 ±40；正数往右 / 往上，负数往左 / 往下。"),
    stepper("offsetX", "左右偏移"),
    stepper("offsetY", "上下偏移"),

    group("转圈",
          "3D 翻面只在自己的框里转，不会压到旁边的图标；平面自转扫过的圆盘会盖到邻居。"),
    chip("spin", 56),
    stepper("spinSpeed", "转动速度（秒 / 圈）", 44),
    chip("spinAxis", 56),

    group("动画",
          "1 = 默认（0.78 秒呼吸 / 0.42 秒晃动）；越大越快，范围 0.2 - 5。"),
    switch("ChargeAnim", "充电动画（闪电呼吸 + 电池晃动）", True),
    switch("ChargeBreath", "电量呼吸光", True),
    edit("AnimSpeed", "动画速度倍数", "1"),
    switch("FullGlow", "满电高光（100% 闪一次）", True,
           "第一次冲到 100% 闪一次白光，掉回 100% 以下重新待命。"),

    group("其它",
          "恢复默认只动外观数值（骨形 / 经典绿 / 标准 / 0 / 4.3 / 8.9 / 1），不动开关。"),
    button("恢复默认外观与位置", "jbBattery014Reset:"),

    group("赞助与反馈",
          "感谢支持季伯电池图标的持续维护。"),
    button("查看微信赞助码", "jbBattery014Sponsor:"),
    button("加入 QQ 交流群 · 934601686", "jbBattery014QQ:"),
]

MAIN = {
    "title": "季伯电池图标",
    "entry": {
        "cell": "PSLinkCell",
        "label": "季伯电池图标",
        "icon": "JiboBatteryIcon.png",
        "items": ITEMS,
    },
    "items": ITEMS,
}

if __name__ == "__main__":
    os.makedirs(PREFS, exist_ok=True)
    with open(os.path.join(PREFS, "JiboBatteryIcon.plist"), "wb") as f:
        plistlib.dump(MAIN, f, fmt=plistlib.FMT_BINARY, sort_keys=False)
    print("written 1 plist,", len(ITEMS), "items")
