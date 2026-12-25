#!/usr/bin/env python3
"""把旧式 PreferenceLoader 入口 plist 拆成标准 PreferenceBundle 结构（1.0.34 起）。

背景：旧结构把全部 items 直接写在 PreferenceLoader/Preferences/JiboBatteryIcon.plist
的顶层 items（entry 里也有一份 items），entry 没有 bundle 字段，被「插件归类」类工具
判为「旧式面板插件」，无法接管名称 / 图标 / 排序。1.0.34 改为标准 PreferenceBundle：

  入口  layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon.plist
        顶层只保留 entry（bundle / detail / isController / icon / label），与 theos 模板一致；
  bundle layout/Library/PreferenceBundles/JiboBatteryIcon.bundle/
        Info.plist（NSPrincipalClass=JBRootListController）
        Root.plist（全部 items + title，由 JBRootListController 加载）
        JiboBatteryIcon（build_fat.py 编译 src/JBRootListController.m 产出的 fat 可执行文件）
        JiboBatteryIcon.png{,@2x,@3x}（入口图标在 bundle 内留一份，双保险）

幂等：可重复运行。items 数据源优先级：
  1) 入口 plist 顶层 items（旧式完整 plist，首次拆分时）；
  2) 已拆分 bundle 的 Root.plist.items（再次运行时）。
版本号自动从 control 读取，并把 items 内「季伯状态栏 x.y.z」组头 label 同步为当前版本。
"""
import plistlib
import re
import shutil
from pathlib import Path

P = Path(__file__).resolve().parent.parent
ENTRY = P / "layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon.plist"
PREFS_DIR = ENTRY.parent
BUNDLE_DIR = P / "layout/Library/PreferenceBundles/JiboBatteryIcon.bundle"
ROOT = BUNDLE_DIR / "Root.plist"
CONTROL = P / "control"
BUNDLE_NAME = "JiboBatteryIcon"
PRINCIPAL = "JBRootListController"
ICON_BASE = "JiboBatteryIcon.png"
ICON_FILES = ["JiboBatteryIcon.png", "JiboBatteryIcon@2x.png", "JiboBatteryIcon@3x.png"]


def read_version() -> str:
    for line in CONTROL.read_text(encoding="utf-8").splitlines():
        if line.startswith("Version:"):
            return line.split(":", 1)[1].strip()
    raise SystemExit("control 中找不到 Version")


def load_plist(path: Path):
    with open(path, "rb") as f:
        return plistlib.load(f)


def main() -> None:
    version = read_version()
    entry = load_plist(ENTRY)

    # 1) 取完整 items：优先入口顶层 items（旧式），否则读 bundle Root.plist（幂等）
    items = entry.get("items")
    if not isinstance(items, list) or not items:
        if ROOT.exists():
            items = load_plist(ROOT).get("items")
    if not isinstance(items, list) or not items:
        raise SystemExit("找不到 items：入口顶层与 bundle Root.plist 均无有效数组")

    # 2) 同步 hub 组头版本 label（items[0] 为 PSGroupCell，形如「季伯状态栏 1.0.33」）
    pat = re.compile(r"^(季伯状态栏\s*)[\d.]+(.*)$")
    changed = 0
    for it in items:
        if not isinstance(it, dict):
            continue
        lab = it.get("label")
        if isinstance(lab, str):
            m = pat.match(lab)
            if m:
                new_label = f"{m.group(1)}{version}{m.group(2)}"
                if new_label != lab:
                    it["label"] = new_label
                    changed += 1

    # 3) 写 bundle Root.plist（PSListController 只认 items/title；
    #    batteryItems/signalItems 是生成脚本的历史快照，运行时零引用，不带入）
    BUNDLE_DIR.mkdir(parents=True, exist_ok=True)
    root_plist = {"title": "季伯状态栏", "items": items}
    with open(ROOT, "wb") as f:
        plistlib.dump(root_plist, f, fmt=plistlib.FMT_BINARY)

    # 4) 图标复制进 bundle（入口同目录保留原图标，bundle 内再放一份，兼容两种解析路径）
    for name in ICON_FILES:
        src = PREFS_DIR / name
        if src.exists():
            shutil.copy2(src, BUNDLE_DIR / name)

    # 5) 写精简入口 plist（标准 PreferenceBundle 入口：顶层只有 entry，
    #    与 theos preference_bundle 模板 / 已真机验证的 WeatherClock 结构一致；
    #    列表显示名来自 entry.label，不需要顶层 title）
    new_entry = {
        "entry": {
            "bundle": BUNDLE_NAME,
            "cell": "PSLinkCell",
            "detail": PRINCIPAL,
            "icon": ICON_BASE,
            "isController": True,
            "label": "季伯状态栏",
        },
    }
    with open(ENTRY, "wb") as f:
        plistlib.dump(new_entry, f, fmt=plistlib.FMT_BINARY)

    print(f"version={version} items={len(items)} label_updated={changed}")
    print("wrote", ROOT.relative_to(P))
    print("wrote", ENTRY.relative_to(P))
    print("icons copied:", sum((BUNDLE_DIR / n).exists() for n in ICON_FILES), "/ 3")


if __name__ == "__main__":
    main()
