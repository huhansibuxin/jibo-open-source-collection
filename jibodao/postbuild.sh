#!/bin/bash
# 照《插件出包模板》的 CI 步骤做后处理：
#   1) 注入 dylib 空签      2) 设置页二进制带 entitlements 签
#   3) 注入 plist 转二进制  4) 改版本/架构/图标  5) 重打包
set -e
TC=/home/user/theos/toolchain/linux/iphone/bin
IN="$1"; OUT="$2"; SCHEME="$3"; VER="1.0.42"
WORK=$(mktemp -d); ROOT="$WORK/root"
mkdir -p "$ROOT/DEBIAN"
dpkg-deb -x "$IN" "$ROOT"
dpkg-deb -e "$IN" "$ROOT/DEBIAN"

for DYLIB in $(find "$ROOT" -path '*DynamicLibraries*' -name '*.dylib'); do
  echo "== resign dylib: $DYLIB"; "$TC/ldid" -s "$DYLIB"
done

ENT="$(dirname "$0")/JiBoDao/JiBoDaoPrefs.entitlements"
for BIN in $(find "$ROOT" -path '*PreferenceBundles*' -type f -perm -u+x); do
  echo "== resign prefs bin: $BIN"; "$TC/ldid" -S"$ENT" "$BIN"
done

python3 - "$ROOT" <<'PY'
import sys, plistlib, glob, os
root = sys.argv[1]
for p in glob.glob(root + '/**/DynamicLibraries/*.plist', recursive=True):
    d = plistlib.load(open(p, 'rb'))
    plistlib.dump(d, open(p, 'wb'), fmt=plistlib.FMT_BINARY)
    print('== bplist:', p)
PY

CTRL="$ROOT/DEBIAN/control"
perl -i -pe "s/^Version: .*/Version: ${VER}/" "$CTRL"
if [ "$SCHEME" = "rootless" ]; then
  perl -i -pe 's/^Architecture: .*/Architecture: iphoneos-arm64/' "$CTRL"
  perl -i -pe 's|^Icon: .*\n||' "$CTRL"
  echo "Icon: file:///var/jb/Library/PreferenceBundles/JiBoDaoPrefs.bundle/Icon@3x.png" >> "$CTRL"
else
  perl -i -pe 's/^Architecture: .*/Architecture: iphoneos-arm64e/' "$CTRL"
  perl -i -pe 's|^Icon: .*\n||' "$CTRL"
  echo "Icon: file:///Library/PreferenceBundles/JiBoDaoPrefs.bundle/Icon@3x.png" >> "$CTRL"
fi
find "$ROOT" -name '.DS_Store' -delete
chown -R 0:0 "$ROOT" 2>/dev/null || true
rm -f "$OUT"
dpkg-deb -b "$ROOT" "$OUT"
rm -rf "$WORK"
echo "== done: $OUT"
