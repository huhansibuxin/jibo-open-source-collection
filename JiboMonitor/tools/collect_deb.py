#!/usr/bin/env python3
"""把 Theos 产出的 .deb 收进 dist/：补 Info.plist → 重写 control/postinst → 结构校验。"""
import glob
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
scheme = sys.argv[1] if len(sys.argv) > 1 else "rootless"
dist = os.path.join(ROOT, "dist")
os.makedirs(dist, exist_ok=True)
out = os.path.join(dist, "JiboMonitor_%s.deb" % scheme)
arch = "iphoneos-arm64e" if scheme == "roothide" else "iphoneos-arm64"

cands = sorted(glob.glob(os.path.join(ROOT, "packages", "*.deb")))
picked = None
for c in cands:
    base = os.path.basename(c)
    if scheme == "roothide" and "roothide" in base:
        picked = c
        break
    if scheme == "rootless" and "roothide" not in base:
        picked = c
        break
if picked is None and cands:
    picked = cands[0]

raw = os.path.join(dist, "_raw_%s.deb" % scheme)
if picked:
    print("Theos 产物:", os.path.basename(picked))
    shutil.copy2(picked, raw)
else:
    print("未找到 Theos 产物，改用自研打包")
    if subprocess.call([sys.executable, os.path.join(ROOT, "tools", "mkdeb.py"), scheme, raw]) != 0:
        print("自研打包失败")
        sys.exit(1)

# 1) 补 Info.plist（缺它桌面不会出现图标）
s1 = os.path.join(dist, "_s1_%s.deb" % scheme)
if subprocess.call([sys.executable, os.path.join(ROOT, "tools", "inject_plist.py"), raw, s1]) != 0:
    print("Info.plist 注入失败")
    sys.exit(1)

# 2) 用 layout/DEBIAN 的正式 control 与 postinst 重写
if subprocess.call([sys.executable, os.path.join(ROOT, "tools", "fix_deb_control.py"),
                    s1, out, arch]) != 0:
    print("控制信息重写失败")
    sys.exit(1)

for f in (raw, s1):
    if os.path.exists(f):
        os.remove(f)

rc = subprocess.call([sys.executable, os.path.join(ROOT, "tools", "verify_deb.py"), out])
sys.exit(rc)