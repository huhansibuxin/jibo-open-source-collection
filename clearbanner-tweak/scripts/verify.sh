#!/bin/bash
# 对编译产物执行交付前自检；关键项失败返回非零，终止 CI。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEB="$(ls -t "$ROOT"/packages/*.deb 2>/dev/null | head -n1 || true)"

if [[ -z "$DEB" ]]; then
  echo "::error::未找到 packages/*.deb，编译是否成功？"
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
dpkg-deb -x "$DEB" "$TMP"

DYLIB="$(find "$TMP" -type f -name 'ClearBanner.dylib' | head -n1 || true)"
if [[ -z "$DYLIB" ]]; then
  echo "::error::deb 内未找到 ClearBanner.dylib"
  dpkg-deb -c "$DEB"
  exit 1
fi

echo "========== 1) 架构与子类型 =========="
ARCHS="$(lipo -archs "$DYLIB")"
echo "lipo -archs => $ARCHS"
lipo -info "$DYLIB"
for a in arm64 arm64e; do
  echo "$ARCHS" | grep -qw "$a" || { echo "::error::缺少架构 $a（roothide 要求 arm64 + arm64e）"; exit 1; }
done

echo "========== 2) 最低系统版本 =========="
MINOS="$(otool -l "$DYLIB" | grep -A4 LC_BUILD_VERSION | grep minos | awk '{print $2}' | head -n1)"
echo "minos => $MINOS"
[[ "$MINOS" == "15.0.0" ]] || { echo "::error::minos 应为 15.0.0，实际 $MINOS"; exit 1; }

echo "========== 3) 未定义符号检查 =========="
UNDEFS="$(nm -u "$DYLIB")"
echo "$UNDEFS"
if echo "$UNDEFS" | grep -qiE 'CFPreferences|_CFPreferences|PreferenceLoader'; then
  echo "::error::出现不该调用的偏好设置符号"
  exit 1
fi

echo "========== 4) install_name =========="
otool -L "$DYLIB" | head -3

echo "========== 5) 包内路径与 filter 配对 =========="
CONTENTS="$(dpkg-deb -c "$DEB" | grep -E 'dylib|plist' || true)"
echo "$CONTENTS"
echo "$CONTENTS" | grep -q 'ClearBanner.dylib' || { echo "::error::deb 内缺少 dylib"; exit 1; }
echo "$CONTENTS" | grep -q 'ClearBanner.plist' || { echo "::error::deb 内缺少 filter plist"; exit 1; }

echo "========== 全部自检通过 =========="
