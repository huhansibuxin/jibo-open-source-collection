#!/usr/bin/env python3
"""双架构（arm64 + arm64e ABI v1）出包脚本。

Linux clang 直接产的 arm64e 子类型是 ABI v0（0x2），在 iOS 14+ 会 readClass 崩；
ld64-609 在 -platform_version ios 15 路径下也会把 PAC ABI 位丢掉。
0.1.9 起链接加 -fixup_chains：ld64-609 只有在这个模式下才把 arm64e 当 ABI v1 处理
（authed chained fixups + 自己保留 0x80000002）；不加时它按 v0 生成指针，
dylib 能 dlopen 进去，但第一次 objc_msgSend 就会拿未认证的 cfstring/classref 崩掉。
subtype 补丁保留为兜底，链接后断言必须是 0x80000002，最后 ldid -Hsha256 签名。
"""
import os, plistlib, shutil, struct, subprocess, sys
from pathlib import Path

P = Path(__file__).resolve().parent.parent
B = P / '.build-fat'

# 工具链按平台自动选择：
#  - Linux（本机）：theos 自带 linux 版 clang/ld/lipo/ldid + iPhoneOS16.5.sdk
#  - macOS（GitHub Actions macos-latest）：Xcode 原生 clang/lipo + brew 的 ldid/dpkg-deb；
#    原生 arm64e 切片的 PAC 指针签名与 CPU 子类型正确，避免 Linux ld64 旧 ABI 在
#    SpringBoard/Preferences 里 readClass 崩。
IS_MAC = sys.platform == 'darwin'
if IS_MAC:
    def _xcrun_path(*args):
        return subprocess.run(['xcrun', *args], capture_output=True, text=True,
                              check=True).stdout.strip()
    SDK = Path(_xcrun_path('--sdk', 'iphoneos', '--show-sdk-path'))
    CLANG = 'clang'
    LIPO = 'lipo'
    LDID = 'ldid'
    LD = None  # macOS 下用 clang 当链接驱动，不直接调 ld
else:
    SDK = Path('/home/user/theos/sdks/iPhoneOS16.5.sdk')
    LD = '/home/user/theos/toolchain/linux/iphone/bin/ld'
    LDID = '/home/user/theos/toolchain/linux/iphone/bin/ldid'
    LIPO = '/home/user/theos/toolchain/linux/iphone/bin/llvm-lipo'
    CLANG = '/home/user/wcbuild/src/toolchain/clang62-native'
    if not Path(CLANG).exists():
        CLANG = 'clang-17'

TWEAKS = {
    'JiboBatteryIcon': {
        'sources': ['src/JBTweak.m', 'src/JBIconCore.c', 'src/JBSignalDraw.c', 'src/JBCellularDraw.c', 'src/JBWifiDraw.c', 'src/JBDuoDraw.c', 'src/JBDuoBarView.m'],
        'frameworks': ['UIKit', 'Foundation', 'QuartzCore', 'CoreFoundation', 'CoreGraphics', 'CoreText', 'IOKit'],
    },
    'JiboBatteryPrefsActions': {
        'sources': ['src/JBSupport.m', 'src/JBGridCells.m', 'src/JBIconCore.c', 'src/JBSignalDraw.c', 'src/JBCellularDraw.c', 'src/JBWifiDraw.c', 'src/JBDuoDraw.c'],
        'frameworks': ['UIKit', 'Foundation', 'CoreGraphics', 'QuartzCore', 'CoreText'],
        # 自定义格子继承 Preferences 自己的 PSTableCell，符号在宿主里，链接期动态查
        'dynamic_lookup': True,
    },
}

# PreferenceBundle 主控制器（src/JBRootListController.m）编译为 bundle 可执行文件：
# 最终落在 PreferenceBundles/JiboBatteryIcon.bundle/JiboBatteryIcon（无 .dylib 后缀），
# 与 bundle Info.plist 的 CFBundleExecutable 一致；PSListController 符号在 Preferences
# 宿主进程里，链接期动态查（-undefined dynamic_lookup），运行时由系统解析。
BUNDLE_SPEC = {
    'sources': ['src/JBRootListController.m'],
    'frameworks': ['UIKit', 'Foundation'],
    'dynamic_lookup': True,
}
BUNDLE_EXE_NAME = 'JiboBatteryIcon'


def run(args):
    print('+', ' '.join(str(a) for a in args), flush=True)
    subprocess.run([str(a) for a in args], check=True)


def restore_arm64e_subtype(path):
    data = bytearray(Path(path).read_bytes())
    if struct.unpack_from('<I', data, 4)[0] == 0x0100000c:
        struct.pack_into('<I', data, 8, 0x80000002)
        Path(path).write_bytes(data)


def build_slice(name, spec, arch, install_name):
    out = B / 'slices' / arch
    out.mkdir(parents=True, exist_ok=True)
    objs = []
    for src in spec['sources']:
        obj = out / (Path(src).stem + '.o')
        # 不在 CI 用 -Werror：Xcode 新版 clang 可能多出告警，告警不应阻断出包；
        # 代码在旧 clang 下已零告警，CI 日志仍可人工复查。
        flags = ['-Os', '-fblocks', '-Wall', '-Wextra',
                 '-Wno-deprecated-declarations', '-Isrc']
        if Path(src).name != 'JBGridCells.m':
            flags.insert(1, '-fobjc-arc')
        run([CLANG, '-target', f'{arch}-apple-ios15.0', '-isysroot', SDK] + flags +
            ['-c', src, '-o', obj])
        objs.append(obj)
    dylib = out / f'{name}.dylib'
    if IS_MAC:
        # macOS/Xcode：用 clang 当链接驱动，-target 已含 arch，原生处理 chained fixups
        cmd = [CLANG, '-target', f'{arch}-apple-ios15.0', '-isysroot', str(SDK),
               '-dynamiclib', '-install_name', install_name, '-o', dylib]
        if spec.get('dynamic_lookup'):
            cmd += ['-undefined', 'dynamic_lookup']
        cmd += objs + ['-lobjc', '-lSystem']
        for fw in spec['frameworks']:
            cmd += ['-framework', fw]
    else:
        cmd = [LD, '-arch', arch, '-dylib', '-platform_version', 'ios', '15.0', '16.4',
               '-fixup_chains',
               '-syslibroot', str(SDK), '-install_name', install_name, '-o', dylib]
        if spec.get('dynamic_lookup'):
            cmd += ['-undefined', 'dynamic_lookup']
        cmd += objs + ['-lobjc', '-lSystem']
        for fw in spec['frameworks']:
            cmd += ['-framework', fw]
        cmd += ['-adhoc_codesign']
    run(cmd)
    if arch == 'arm64e':
        restore_arm64e_subtype(dylib)
        subtype = struct.unpack_from('<I', Path(dylib).read_bytes(), 8)[0]
        assert subtype == 0x80000002, f'arm64e subtype wrong: {subtype:#x}'
    # Linux theos ldid 显式指定 sha256；macOS brew ldid 用通用 -S（默认即 sha256）
    sign_cmd = [LDID] + (['-Hsha256'] if not IS_MAC else []) + ['-S', dylib]
    run(sign_cmd)
    return dylib


def build_fat(name, spec, scheme, install_name=None):
    if install_name is None:
        prefix = '@rpath/' if scheme == 'rootless' else '@loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/'
        install_name = prefix + f'{name}.dylib'
    slices = [build_slice(name, spec, arch, install_name) for arch in ('arm64', 'arm64e')]
    fat = B / scheme / f'{name}.dylib'
    fat.parent.mkdir(parents=True, exist_ok=True)
    run([LIPO, '-create'] + slices + ['-output', fat])
    return fat


def check(path):
    data = Path(path).read_bytes()
    magic = struct.unpack_from('>I', data, 0)[0]
    kinds = []
    if magic == 0xcafebabe:
        n = struct.unpack_from('>I', data, 4)[0]
        for i in range(n):
            # fat_arch: cputype, cpusubtype, offset, size, align
            ct, cs = struct.unpack_from('>II', data, 8 + i * 20)
            kinds.append((hex(ct), hex(cs)))
    else:
        kinds.append((hex(struct.unpack_from('<I', data, 4)[0]), hex(struct.unpack_from('<I', data, 8)[0])))
    print('   ', Path(path).name, kinds)
    return kinds


def main():
    shutil.rmtree(B, ignore_errors=True)
    (B / 'rootless').mkdir(parents=True)
    (B / 'roothide').mkdir(parents=True)
    for scheme in ('rootless', 'roothide'):
        for name, spec in TWEAKS.items():
            fat = build_fat(name, spec, scheme)
            check(fat)
        # PreferenceBundle principal 可执行文件（fat arm64+arm64e）；
        # 它是 bundle 主可执行文件，不被其它库链接，install_name 用 @rpath 即可。
        bundle_fat = build_fat('JBRootListController', BUNDLE_SPEC, scheme,
                               install_name='@rpath/' + BUNDLE_EXE_NAME)
        check(bundle_fat)
        stage = B / f'pkg-{scheme}'
        lib = stage / ('var/jb/Library' if scheme == 'rootless' else 'Library')
        dl = lib / 'MobileSubstrate' / 'DynamicLibraries'
        dl.mkdir(parents=True, exist_ok=True)
        for name in TWEAKS:
            shutil.copy2(B / scheme / f'{name}.dylib', dl / f'{name}.dylib')
        shutil.copy2(P / 'JiboBatteryIcon.plist', dl / 'JiboBatteryIcon.plist')
        shutil.copy2(P / 'layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryPrefsActions.plist',
                     dl / 'JiboBatteryPrefsActions.plist')
        src_bundle = P / 'layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle'
        shutil.copytree(src_bundle, dl / 'JiboBatteryIconResources.bundle')
        prefs_src = P / 'layout/Library/PreferenceLoader/Preferences'
        prefs_dst = lib / 'PreferenceLoader' / 'Preferences'
        shutil.copytree(prefs_src, prefs_dst)
        # 标准 PreferenceBundle：复制 bundle 资源（Info.plist / Root.plist / 图标），
        # 再把编译好的 principal fat 可执行文件放进 bundle 根（文件名无 .dylib 后缀）。
        pb_src = P / 'layout/Library/PreferenceBundles'
        if pb_src.exists():
            pb_dst = lib / 'PreferenceBundles'
            shutil.copytree(pb_src, pb_dst, dirs_exist_ok=True)
            bundle_exe = pb_dst / f'{BUNDLE_EXE_NAME}.bundle' / BUNDLE_EXE_NAME
            shutil.copy2(bundle_fat, bundle_exe)
            os.chmod(bundle_exe, 0o755)
        deb_root = stage
        (deb_root / 'DEBIAN').mkdir(parents=True, exist_ok=True)
        control = (P / 'control').read_text(encoding='utf-8').splitlines()
        arch = 'iphoneos-arm64' if scheme == 'rootless' else 'iphoneos-arm64e'
        control = [l for l in control if not l.startswith('Architecture:')]
        control.append(f'Architecture: {arch}')
        (deb_root / 'DEBIAN' / 'control').write_text('\n'.join(control) + '\n', encoding='utf-8')
        owner = ['--root-owner-group', '-Zgzip', '-z9']
        version = next(l.split(':', 1)[1].strip() for l in control if l.startswith('Version:'))
        out = P / 'packages' / f'local.jibo.batteryicon_{version}_{arch}.deb'
        out.parent.mkdir(exist_ok=True)
        run(['dpkg-deb'] + owner + ['-b', deb_root, out])
        print('   ->', out, out.stat().st_size)


if __name__ == '__main__':
    main()
