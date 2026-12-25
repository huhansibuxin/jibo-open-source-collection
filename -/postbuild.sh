#!/bin/bash
# 本地 theos 产物后处理：对齐 GitHub Actions 流程
# 用法: postbuild.sh <原始deb> <输出deb> <scheme>
set -e
TC=/home/user/theos/toolchain/linux/iphone/bin
SRC=/tmp/wca/WeatherClockTweak
ENT="$SRC/WeatherClock/WeatherClock.entitlements"
IN="$1"
OUT="$2"
SCHEME="$3"

WORK=$(mktemp -d)
ROOT="$WORK/root"
mkdir -p "$ROOT/DEBIAN"
dpkg-deb -x "$IN" "$ROOT"
dpkg-deb -e "$IN" "$ROOT/DEBIAN"

# 1) dylib 空签（不嵌 entitlement）；主包 + 全局点按监听各一份
for DYLIB in $(find "$ROOT" -path '*DynamicLibraries*' -name '*.dylib'); do
  echo "== resign dylib: $DYLIB"
  "$TC/ldid" -s "$DYLIB"
done

# 2) bundle 控制器二进制重签（嵌 entitlements）
PREFBIN=$(find "$ROOT" -path '*PreferenceBundles*' -type f -name 'WeatherClockPrefs')
if [ -n "$PREFBIN" ]; then
  echo "== resign prefs bin: $PREFBIN"
  "$TC/ldid" -S"$ENT" "$PREFBIN"
fi

# 3) 注入配置 plist 转 binary1（主包 + 全局点按监听）
for INJPLIST in $(find "$ROOT" -path '*DynamicLibraries*' -name '*.plist'); do
  echo "== bplist: $INJPLIST"
  python3 - "$INJPLIST" <<'PY'
import sys, plistlib
p = sys.argv[1]
with open(p, 'rb') as f:
    d = plistlib.load(f)
with open(p, 'wb') as f:
    plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)
PY
done

# 4) 剔除 macOS 隐藏文件
find "$ROOT" -name '.DS_Store' -delete

# 5) control：版本号纯数字；保留架构与源信息
CTRL="$ROOT/DEBIAN/control"
perl -i -pe 's/^Version: .*/Version: 2.3.4/' "$CTRL"

# 6) 属主 root:wheel（本地非 root 时跳过，安装时 dpkg 会重置属主）
chown -R 0:0 "$ROOT" || true

# 7) 重打包
rm -f "$OUT"
dpkg-deb -b "$ROOT" "$OUT"
echo "== done: $OUT"
rm -rf "$WORK"
