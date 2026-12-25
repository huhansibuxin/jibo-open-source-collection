#!/bin/bash
# 季伯全家桶 —— 设置包双切片构建
#   arm64  : theos 自带 clang-11（Preferences 进程 dlopen 的通用切片）
#   arm64e : clang-17，默认新 ABI（cpusubtype 0x80000002），Preferences 进程只收这个
# 产物：build/JiBoFamilyPrefs（双切片 fat）
set -e

ROOT=$(cd "$(dirname "$0")" && pwd)
C11=${C11:-/home/user/theos/toolchain/linux/iphone/bin/clang}
C17=${C17:-/home/user/tools/swift-6.2-RELEASE-ubuntu22.04/usr/bin/clang-17}
LD=${LD:-/home/user/theos/toolchain/linux/iphone/bin/ld}
LDID=${LDID:-/home/user/theos/toolchain/linux/iphone/bin/ldid}
SDK=${SDK:-/home/user/theos/sdks/iPhoneOS16.5.sdk}
INC=${INC:-/home/user/theos/vendor/include}
SRC=$ROOT/JiBoFamily/JBFamilyRootListController.m
OUT=$ROOT/build
mkdir -p "$OUT"

COMMON="-isysroot $SDK -I$INC -fobjc-arc -fobjc-exceptions -O2 -Wno-deprecated-declarations"

echo "==> arm64 编译"
$C11 -target arm64-apple-ios15.0 $COMMON -c "$SRC" -o "$OUT/JiBoFamilyPrefs.arm64.o"
$LD -arch arm64 -dylib -platform_version ios 15.0 15.0 \
  -install_name @rpath/JiBoFamilyPrefs -undefined dynamic_lookup \
  -L"$SDK/usr/lib" -F"$SDK/System/Library/Frameworks" \
  -framework UIKit -framework Foundation -lSystem \
  "$OUT/JiBoFamilyPrefs.arm64.o" -o "$OUT/JiBoFamilyPrefs.arm64"

echo "==> arm64e 编译（clang-17，ABI v1）"
$C17 -target arm64e-apple-ios15.0 $COMMON -c "$SRC" -o "$OUT/JiBoFamilyPrefs.arm64e.o"
$LD -arch arm64e -dylib -platform_version ios 15.0 15.0 \
  -install_name @rpath/JiBoFamilyPrefs -undefined dynamic_lookup \
  -L"$SDK/usr/lib" -F"$SDK/System/Library/Frameworks" \
  -framework UIKit -framework Foundation -lSystem \
  "$OUT/JiBoFamilyPrefs.arm64e.o" -o "$OUT/JiBoFamilyPrefs.arm64e"

echo "==> 签名"
$LDID -S"$ROOT/JiBoFamily/JiBoFamily.entitlements" "$OUT/JiBoFamilyPrefs.arm64"
$LDID -S"$ROOT/JiBoFamily/JiBoFamily.entitlements" "$OUT/JiBoFamilyPrefs.arm64e"

echo "==> 合并双切片"
python3 "$ROOT/tools/make_fat.py" "$OUT/JiBoFamilyPrefs.arm64" "$OUT/JiBoFamilyPrefs.arm64e" "$OUT/JiBoFamilyPrefs"

echo "==> 校验"
python3 - "$OUT/JiBoFamilyPrefs" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
assert struct.unpack('>I', d[:4])[0] == 0xcafebabe, 'not fat'
n = struct.unpack('>I', d[4:8])[0]
for i in range(n):
    cpu, sub, off, size, al = struct.unpack('>iiIII', d[8+i*20:28+i*20])
    print('  slice cpu=0x%x subtype=0x%x size=%d' % (cpu & 0xffffffff, sub & 0xffffffff, size))
PY
echo "==> 完成: $OUT/JiBoFamilyPrefs"
