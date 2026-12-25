#!/usr/bin/env python3
"""把 src/prefs/JBRootListController.m 编成 PreferenceBundle 主可执行文件（arm64 + arm64e 胖二进制）。

做法与季伯状态栏 1.0.48 的 tools/build_fat.py 完全一致（那套已在真机 Preferences 里验证：
设置包能正常载入、也能被归类识别）：
  - clang62-native 编译 arm64 / arm64e 两个切片
  - theos ld64 链接必须加 -fixup_chains，否则 arm64e 会按 ABI v0 生成指针，dlopen 后首次 objc_msgSend 崩
  - 链接后把 subtype 补成 0x80000002（ABI v1），并断言
  - ldid -Hsha256 -S 签名，lipo 合成胖二进制
产物：layout/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit
"""
import os, shutil, struct, subprocess, sys
from pathlib import Path

P = Path(__file__).resolve().parent.parent
OUT = P / '.build-prefs'
SDK = Path.home() / 'theos/sdks/iPhoneOS16.5.sdk'
LD = Path.home() / 'theos/toolchain/linux/iphone/bin/ld'
LDID = Path.home() / 'theos/toolchain/linux/iphone/bin/ldid'
LIPO = Path.home() / 'theos/toolchain/linux/iphone/bin/llvm-lipo'
CLANG = Path('/home/user/wcbuild/src/toolchain/clang62-native')
if not CLANG.exists():
    CLANG = Path('clang-17')

SRC = 'src/prefs/JBRootListController.m'
NAME = 'JiboSplit'
BUNDLE = P / 'layout/Library/PreferenceBundles/JiboSplit.bundle'


def run(a):
    print('+', ' '.join(str(x) for x in a), flush=True)
    subprocess.run([str(x) for x in a], check=True)


def build(arch):
    out = OUT / arch
    out.mkdir(parents=True, exist_ok=True)
    obj = out / 'JBRootListController.o'
    run([CLANG, '-target', f'{arch}-apple-ios15.0', '-isysroot', SDK,
         '-Os', '-fobjc-arc', '-fblocks', '-Wall', '-Isrc', '-c', SRC, '-o', obj])
    dylib = out / f'{NAME}.dylib'
    cmd = [LD, '-arch', arch, '-dylib', '-platform_version', 'ios', '15.0', '16.4',
           '-fixup_chains', '-syslibroot', SDK, '-install_name', f'@rpath/{NAME}',
           '-undefined', 'dynamic_lookup', obj, '-lobjc', '-lSystem',
           '-framework', 'UIKit', '-framework', 'Foundation', '-adhoc_codesign', '-o', dylib]
    run(cmd)
    if arch == 'arm64e':
        data = bytearray(dylib.read_bytes())
        if struct.unpack_from('<I', data, 4)[0] == 0x0100000c:
            struct.pack_into('<I', data, 8, 0x80000002)
            dylib.write_bytes(data)
        sub = struct.unpack_from('<I', dylib.read_bytes(), 8)[0]
        assert sub == 0x80000002, f'arm64e subtype wrong: {sub:#x}'
    run([LDID, '-Hsha256', '-S', dylib])
    return dylib


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    slices = [build('arm64'), build('arm64e')]
    fat = OUT / NAME
    run([LIPO, '-create'] + slices + ['-output', fat])
    data = fat.read_bytes()
    n = struct.unpack_from('>I', data, 4)[0]
    kinds = [struct.unpack_from('>II', data, 8 + i * 20) for i in range(n)]
    print('fat slices:', [(hex(c), hex(s)) for c, s in kinds])
    BUNDLE.mkdir(parents=True, exist_ok=True)
    dst = BUNDLE / NAME
    shutil.copy2(fat, dst)
    os.chmod(dst, 0o755)
    run([LDID, '-Hsha256', '-S', dst])
    print('OK ->', dst)


if __name__ == '__main__':
    sys.exit(main())
