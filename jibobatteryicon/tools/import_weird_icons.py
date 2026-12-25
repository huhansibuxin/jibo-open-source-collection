#!/usr/bin/env python3
"""把 Weird_Signal_Icons_Dual_SIM_5 素材包的双卡状态 PNG 规范化导入
JiboBatteryIconResources.bundle/weird/。

素材结构（每款）：
  <design>/states/<mode>/sim1_<a>_sim2_<b>@<scale>x.png
  design = 01_cyclops / 02_skeleton / 03_cyber / 04_tentacle / 05_fish
  mode   = color / white / black（1.0.33 起只导入 color + black；white 为纯白线条，
           在浅色设置页预览不可见，已下线；源素材仍保留在 zip 内，需要时把 white 加回 MODES）
  a,b    = 0..4（上排 SIM1 / 下排 SIM2 格数）
  scale  = 1/2/3（36x22 / 72x44 / 108x66 pt 逻辑尺寸）

输出扁平命名（bundle 内无子目录，SB/Prefs 用 C 函数直接拼路径）：
  w{dd}_{mode}_{a}_{b}@{scale}x.png   例：w01_color_4_2@3x.png

只打包 @2x/@3x：iOS15 最低设备 iPhone 6s 即 @2x，@1x 无真机。
GHA 直接使用已入库的 weird/ 资源，无需重跑本脚本；本脚本仅用于一次性导入/重建。
"""
import argparse
import shutil
import sys
from pathlib import Path

P = Path(__file__).resolve().parent.parent
DST = P / "layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle/weird"

DESIGNS = ["01_cyclops", "02_skeleton", "03_cyber", "04_tentacle", "05_fish"]
MODES = ["color", "black"]   # 1.0.33 下线 white（见模块 docstring）；恢复时加回 "white"
SCALES = [2, 3]
EXPECT = len(DESIGNS) * len(MODES) * 25 * len(SCALES)  # 500（5 款 × 2 配色 × 25 状态 × 2 倍率）


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="/tmp/weird5/Weird_Signal_Icons_Dual_SIM_5",
                    help="解压后的 Weird_Signal_Icons_Dual_SIM_5 目录")
    args = ap.parse_args()
    src = Path(args.src)
    if not src.is_dir():
        print("source not found:", src)
        sys.exit(1)

    if DST.exists():
        shutil.rmtree(DST)
    DST.mkdir(parents=True, exist_ok=True)

    n = 0
    total = 0
    for dd, design in enumerate(DESIGNS, start=1):
        for mode in MODES:
            for a in range(5):
                for b in range(5):
                    for scale in SCALES:
                        name = f"sim1_{a}_sim2_{b}@{scale}x.png"
                        sp = src / design / "states" / mode / name
                        if not sp.is_file():
                            print("MISSING", sp)
                            sys.exit(2)
                        out = f"w{dd:02d}_{mode}_{a}_{b}@{scale}x.png"
                        shutil.copy2(sp, DST / out)
                        n += 1
                        total += sp.stat().st_size

    print(f"copied {n} files, {total / 1048576:.2f} MB -> {DST}")
    if n != EXPECT:
        print("COUNT MISMATCH", n, "expected", EXPECT)
        sys.exit(3)

    try:
        from PIL import Image
        bad = 0
        for scale, wh in ((2, (72, 44)), (3, (108, 66))):
            for f in DST.glob(f"*@{scale}x.png"):
                with Image.open(f) as im:
                    if im.size != wh:
                        print("BAD SIZE", f.name, im.size)
                        bad += 1
        print("size check bad =", bad)
        if bad:
            sys.exit(4)
    except ImportError:
        print("PIL not available, skip size check")


if __name__ == "__main__":
    main()
