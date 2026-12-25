#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 1.0.33 的 40 项单页 plist 重构为 hub 分组主页 + 电池子页 + 信号子页。

产物：
  layout/.../PreferenceLoader/Preferences/JiboBatteryIcon.plist
      主入口（PreferenceLoader 格式）：entry/items = hubItems；
      额外顶层 key batteryItems/signalItems 供运行时 PSSpecifier 转换兜底。
  layout/.../DynamicLibraries/JiboBatteryIconResources.bundle/JiboBatteryIconBattery.plist
  layout/.../DynamicLibraries/JiboBatteryIconResources.bundle/JiboBatteryIconSignal.plist
      标准 PreferenceSpecifiers 格式，供 PSListController
      loadSpecifiersFromPlistName:target:bundle: 加载（不放进 PreferenceLoader
      目录，避免被当成独立设置入口）。

只做拆分/改名/文案精简，不改动任何控件 key、默认值、PostNotification。
"""
import os, copy, plistlib, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PREF_DIR = os.path.join(ROOT, "layout/Library/PreferenceLoader/Preferences")
BUNDLE_DIR = os.path.join(ROOT, "layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle")
MAIN = os.path.join(PREF_DIR, "JiboBatteryIcon.plist")

def read_control_version():
    with open(os.path.join(ROOT, "control"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("Version:"):
                return line.split(":", 1)[1].strip()
    return "0"

VER = read_control_version()

# 源数据固定从 git HEAD 的原始 40 项单页读取，保证脚本可重复运行（幂等）：
# 工作区主 plist 第一次运行后已被覆盖成 hub 结构，不能再作为源。
REL_MAIN = "layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon.plist"
def load_source_items():
    try:
        raw = subprocess.check_output(["git", "show", f"HEAD:{REL_MAIN}"], cwd=ROOT)
        return plistlib.loads(raw)["items"], "git HEAD"
    except Exception as e:
        print("!! git HEAD 源读取失败，回退当前工作区 MAIN：", e)
        with open(MAIN, "rb") as f:
            return plistlib.load(f)["items"], "worktree MAIN"

items, src_tag = load_source_items()
print("源 items 来自", src_tag, "数量", len(items))
assert len(items) == 40, f"期望 40 项，实际 {len(items)}，index 映射可能失效"

def at(i):
    return copy.deepcopy(items[i])

def group(label=None, footer=None):
    g = {"cell": "PSGroupCell"}
    if label is not None: g["label"] = label
    if footer is not None: g["footerText"] = footer
    return g

def back_cell():
    return {"cell": "PSTableCell", "jbKind": "back", "height": 44, "label": ""}

def hub_cell():
    return {"cell": "PSTableCell", "jbKind": "hub", "height": 296, "label": ""}

# ---- index 特征校验（防止 plist 被其他脚本改动后错位） ----
expect = {
    1: ("PSSwitchCell", "Enabled"),
    2: ("PSGroupCell", "电池图标"),
    3: ("PSTableCell", "shape"),
    4: ("PSGroupCell", "填充颜色"),
    5: ("PSTableCell", "color"),
    6: ("PSSwitchCell", "LowBatteryColor"),
    7: ("PSSwitchCell", "WaterFill"),
    8: ("PSGroupCell", "信号图标"),
    9: ("PSSwitchCell", "SignalEnabled"),
    10: ("PSTableCell", "signalMode"),
    11: ("PSTableCell", "signal"),
    12: ("PSTableCell", "signalSize"),
    13: ("PSGroupCell", "描边"),
    14: ("PSTableCell", "stroke"),
    15: ("PSSwitchCell", "GlossOn"),
    16: ("PSGroupCell", "数字"),
    17: ("PSSwitchCell", "DigitsEnabled"),
    18: ("PSSwitchCell", "SystemFont"),
    19: ("PSSwitchCell", "DigitStroke"),
    20: ("PSTableCell", "font"),
    21: ("PSGroupCell", "大小"),
    22: ("PSTableCell", "batterySize"),
    23: ("PSGroupCell", "位置"),
    24: ("PSTableCell", "offsetX"),
    25: ("PSTableCell", "offsetY"),
    26: ("PSGroupCell", "转圈"),
    27: ("PSTableCell", "spin"),
    28: ("PSTableCell", "spinSpeed"),
    29: ("PSTableCell", "spinAxis"),
    30: ("PSGroupCell", "动画"),
    31: ("PSSwitchCell", "ChargeAnim"),
    32: ("PSSwitchCell", "ChargeBreath"),
    33: ("PSEditTextCell", "AnimSpeed"),
    34: ("PSSwitchCell", "FullGlow"),
    35: ("PSGroupCell", "其它"),
    36: ("PSButtonCell", None),
    37: ("PSGroupCell", "赞助与反馈"),
    38: ("PSButtonCell", None),
    39: ("PSButtonCell", None),
}
for i, (cell, key) in expect.items():
    it = items[i]
    assert it.get("cell") == cell, f"[{i}] cell 期望 {cell} 实际 {it.get('cell')}"
    if key is None:
        continue
    if cell == "PSGroupCell":
        assert it.get("label") == key, f"[{i}] group label 期望 {key} 实际 {it.get('label')}"
    else:
        assert it.get("key") == key or it.get("jbKind") == key, f"[{i}] 期望 {key} 实际 {it.get('key')}/{it.get('jbKind')}"

# ---- 文案精简 / 改名（只改保留项） ----
g_battery = at(2)
g_battery["footerText"] = "选形状、配色和描边，状态栏立刻生效；上方开关可整体关闭电池皮肤。"

g_signal = at(8)
g_signal["footerText"] = ("单卡 / 双卡手动单选，选中即直接控制状态栏；选「双卡」时「单卡」自动关闭，"
                          "始终只有一个生效。25 款主题共用同一套，点卡片即换。")

g_other = at(35)
g_other["footerText"] = "恢复默认只重置外观数值（形状 / 颜色 / 描边 / 位置 / 动画 / 信号主题），不影响开关。"

g_sponsor = at(37)
g_sponsor["footerText"] = ("感谢支持季伯状态栏的持续维护。适配 iOS 15.0–17.3.1，"
                            "rootless 无根 / roothide 隐根双引擎。")

# 递归把保留项里的旧显示名换成新名（bundle id / 文件名 / key 不动）
def rename(o):
    if isinstance(o, dict):
        return {k: rename(v) for k, v in o.items()}
    if isinstance(o, list):
        return [rename(v) for v in o]
    if isinstance(o, str):
        return o.replace("季伯电池图标", "季伯状态栏")
    return o

# ---- 电池子页（保持原顺序，Enabled 移到「电池图标」组内最前） ----
battery_items = [
    group("", ""),
    back_cell(),
    g_battery,
    at(1),    # Enabled
    at(3),    # shape
    at(4), at(5), at(6), at(7),          # 填充颜色
    at(13), at(14), at(15),              # 描边
    at(16), at(17), at(18), at(19), at(20),  # 数字
    at(21), at(22),                      # 大小
    at(23), at(24), at(25),             # 位置
    at(26), at(27), at(28), at(29),     # 转圈
    at(30), at(31), at(32), at(33), at(34),  # 动画
]
battery_items = rename(battery_items)

# ---- 信号子页 ----
signal_items = [
    group("", ""),
    back_cell(),
    g_signal,
    at(9),    # SignalEnabled
    at(10),   # signalMode 互斥切换器
    at(11),   # signal 25 款主题
    at(12),   # signalSize
]
signal_items = rename(signal_items)

# ---- hub 主页 ----
hub_items = [
    group("季伯状态栏 " + VER + " 测试",
          "电池 · 信号 · WiFi · 蜂窝 状态栏美化；点卡片进入对应设置页。"),
    hub_cell(),
    g_other,
    at(36),   # 恢复默认
    g_sponsor,
    at(38),   # 微信赞助码
    at(39),   # QQ 群
]
hub_items = rename(hub_items)

# ---- 写主 plist（PreferenceLoader 格式：entry/items 双份） ----
main_plist = {
    "title": "季伯状态栏",
    "entry": {
        "cell": "PSLinkCell",
        "icon": "JiboBatteryIcon.png",
        "label": "季伯状态栏",
        "items": hub_items,
    },
    "items": hub_items,
    # 运行时 PSSpecifier 转换兜底（PreferenceLoader 会忽略未知顶层 key）
    "batteryItems": battery_items,
    "signalItems": signal_items,
}
with open(MAIN, "wb") as f:
    plistlib.dump(main_plist, f, fmt=plistlib.FMT_BINARY, sort_keys=False)

# ---- 写子 plist（标准 PreferenceSpecifiers 格式，放 Resources.bundle） ----
for name, title, its in [
    ("JiboBatteryIconBattery", "电池图标", battery_items),
    ("JiboBatteryIconSignal", "信号图标", signal_items),
]:
    path = os.path.join(BUNDLE_DIR, name + ".plist")
    with open(path, "wb") as f:
        plistlib.dump({"title": title, "PreferenceSpecifiers": its}, f,
                      fmt=plistlib.FMT_BINARY, sort_keys=False)

# ---- 校验回读 ----
def summarize(its, tag):
    seq = []
    for it in its:
        if not isinstance(it, dict): continue
        if it.get("jbKind"): seq.append("jb:" + it["jbKind"])
        elif it.get("key"): seq.append("key:" + str(it["key"]))
        elif it.get("cell") == "PSGroupCell": seq.append("G:" + str(it.get("label", "")))
        elif it.get("cell") == "PSButtonCell": seq.append("BTN:" + str(it.get("label", ""))[:14])
        else: seq.append(it.get("cell", "?"))
    print(f"[{tag}] {len(its)} 项:")
    print("   ", " | ".join(seq))

print("VER =", VER)
summarize(hub_items, "hub")
summarize(battery_items, "battery")
summarize(signal_items, "signal")

# 回读主 plist 确认双份相等 + 额外 key
chk = plistlib.load(open(MAIN, "rb"))
assert chk["items"] == chk["entry"]["items"], "hub 双份不一致"
assert len(chk["batteryItems"]) == len(battery_items)
assert len(chk["signalItems"]) == len(signal_items)
print("OK 主 plist 双份相等，battery/signal 额外 key 已写入；子 plist 已生成到 Resources.bundle")
