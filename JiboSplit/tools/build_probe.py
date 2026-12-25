#!/usr/bin/env python3
"""极简探针 dylib 的胖二进制（arm64 + arm64e），走季伯状态栏验证过的同一条 Linux 流水线：
clang62-native 编译 → ld64 -fixup_chains → subtype 补 0x80000002 → ldid -Hsha256 → lipo。
探针里没有任何 ObjC 类，只是为了让「加载器认不认这个包」这件事单独成立。
"""
import shutil, struct, subprocess, sys
from pathlib import Path

P = Path(__file__).resolve().parent.parent
OUT = P / '.build-probe'
SDK = Path.home() / 'theos/sdks/iPhoneOS16.5.sdk'
LD = Path.home() / 'theos/toolchain/linux/iphone/bin/ld'
LDID = Path.home() / 'theos/toolchain/linux/iphone/bin/ldid'
LIPO = Path.home() / 'theos/toolchain/linux/iphone/bin/llvm-lipo'
CLANG = Path('/home/user/wcbuild/src/toolchain/clang62-native')
if not CLANG.exists():
    CLANG = Path('clang-17')


def run(a):
    print('+', ' '.join(str(x) for x in a), flush=True)
    subprocess.run([str(x) for x in a], check=True)


def build(name, arch, key, tag):
    out = OUT / f'{name}-{arch}'
    out.mkdir(parents=True, exist_ok=True)
    obj = out / 'p.o'
    run([CLANG, '-target', f'{arch}-apple-ios15.0', '-isysroot', SDK, '-Os', '-fobjc-arc', '-fblocks',
         f'-DJB_PROBE_KEY=@"{key}"', f'-DJB_PROBE_TAG=@"{tag}"',
         '-c', 'src/JBProbe.m', '-o', obj])
    dylib = out / f'{name}.dylib'
    run([LD, '-arch', arch, '-dylib', '-platform_version', 'ios', '15.0', '16.4', '-fixup_chains',
         '-syslibroot', SDK, '-install_name', f'@rpath/{name}.dylib', '-undefined', 'dynamic_lookup',
         obj, '-lobjc', '-lSystem', '-framework', 'UIKit', '-framework', 'Foundation',
         '-adhoc_codesign', '-o', dylib])
    if arch == 'arm64e':
        d = bytearray(dylib.read_bytes())
        if struct.unpack_from('<I', d, 4)[0] == 0x0100000c:
            struct.pack_into('<I', d, 8, 0x80000002)
            dylib.write_bytes(d)
    run([LDID, '-Hsha256', '-S', dylib])
    return dylib


def main():
    name, key, tag = 'JiboSplitProbeFat', 'JBProbeFat', 'probeFat'
    shutil.rmtree(OUT / name, ignore_errors=True)
    a = build(name, 'arm64', key, tag)
    b = build(name, 'arm64e', key, tag)
    dl = P / 'layout/Library/MobileSubstrate/DynamicLibraries'
    dl.mkdir(parents=True, exist_ok=True)
    fat = dl / f'{name}.dylib'
    run([LIPO, '-create', a, b, '-output', fat])
    run([LDID, '-Hsha256', '-S', fat])
    d = fat.read_bytes()
    n = struct.unpack_from('>I', d, 4)[0]
    # 第三份：换个扫描目录（有些引导器走 usr/lib/TweakInject），瘦 arm64
    ti_name, ti_key, ti_tag = 'JiboSplitProbeTI', 'JBProbeTI', 'probeTI'
    ti_src = build(ti_name, 'arm64', ti_key, ti_tag)
    ti_dir = P / 'layout/usr/lib/TweakInject'
    ti_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ti_src, ti_dir / f'{ti_name}.dylib')
    run([LDID, '-Hsha256', '-S', ti_dir / f'{ti_name}.dylib'])
    print('fat', [(hex(struct.unpack_from('>II', d, 8 + i * 20)[0]),
                  hex(struct.unpack_from('>II', d, 8 + i * 20)[1])) for i in range(n)])


if __name__ == '__main__':
    sys.exit(main())
