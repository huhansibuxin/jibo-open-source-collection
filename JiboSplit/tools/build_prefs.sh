#!/bin/bash
# 编译 PreferenceBundle 主可执行文件（arm64 + arm64e）。
#  - macOS（GitHub Actions / 本机 Xcode）：用 Xcode 原生 clang + lipo，arm64e 走 USERLAND24 chained fixups，
#    这是真机 Preferences 唯一接受的格式（季伯状态栏 1.0.48 的 bundle 就是这样编的）。
#  - Linux：走 tools/build_prefs.py（theos ld64-609），仅用于本地快速语法校验，产物别上真机。
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$(uname)" = "Darwin" ]; then
  SDK=$(xcrun --sdk iphoneos --show-sdk-path)
  OUT=.build-prefs
  rm -rf "$OUT"; mkdir -p "$OUT"
  for arch in arm64 arm64e; do
    clang -target "$arch-apple-ios15.0" -isysroot "$SDK" -Os -fobjc-arc -fblocks -Isrc \
          -c src/prefs/JBRootListController.m -o "$OUT/prefs-$arch.o"
    clang -target "$arch-apple-ios15.0" -isysroot "$SDK" -dynamiclib \
          -install_name @rpath/JiboSplit -undefined dynamic_lookup \
          "$OUT/prefs-$arch.o" -framework UIKit -framework Foundation -o "$OUT/JiboSplit-$arch"
    ldid -S "$OUT/JiboSplit-$arch"
  done
  lipo -create "$OUT/JiboSplit-arm64" "$OUT/JiboSplit-arm64e" -output "$OUT/JiboSplit"
  ldid -S "$OUT/JiboSplit"
  lipo -info "$OUT/JiboSplit"
  mkdir -p layout/Library/PreferenceBundles/JiboSplit.bundle
  cp -f "$OUT/JiboSplit" layout/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit
  chmod 755 layout/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit
else
  python3 tools/build_prefs.py
fi
