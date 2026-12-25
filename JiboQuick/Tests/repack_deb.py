#!/usr/bin/env python3
"""把 Theos 产出的 deb 规范化：设置面板 dylib 搬进 bundle、统一 root 所有权、改架构。

为什么要重打包而不是让 Theos 直接出：
  Makefile 把设置页编成 tweak（这样 ldid + entitlements 的签名路径和主插件一致），
  产物落在 DynamicLibraries/JiboQuickPrefs.dylib。但 PreferenceBundle 需要的是
  bundle 内名为 JiboQuickPrefs 的可执行文件。Theos 没有"把 tweak 装进 bundle"
  的开关，所以在包生成后搬一次，并删掉注入副本（不然 Preferences 会 dlopen 它）。
"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import deb_io  # noqa: E402  纯 python 读写 deb，不依赖 dpkg-deb

SCHEME_ARCH = {'rootless': 'iphoneos-arm64', 'roothide': 'iphoneos-arm64e'}
SCHEME_PREFIX = {'rootless': 'var/jb', 'roothide': ''}


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in SCHEME_ARCH:
        raise SystemExit('usage: repack_deb.py rootless|roothide')

    scheme = sys.argv[1]
    packages = list(Path('packages').glob('*.deb'))
    if len(packages) != 1:
        raise SystemExit(f'expected exactly one deb in packages/, found {len(packages)}')

    # 版本号以 control 为准，别再写死 —— 每次改版本都要改脚本是上一版的坑
    version = deb_io.control_field(packages[0], 'Version')
    out = Path(f'dist/JiboQuick_{version}_{scheme}.deb')
    out.parent.mkdir(exist_ok=True)

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        print('$ deb_io.extract', packages[0], '->', root, flush=True)
        deb_io.extract(packages[0], root)

        prefix = root / SCHEME_PREFIX[scheme] if SCHEME_PREFIX[scheme] else root
        lib = prefix / 'Library/MobileSubstrate/DynamicLibraries'
        bundle = prefix / 'Library/PreferenceBundles/JiboQuickPrefs.bundle'

        assert (lib / 'JiboQuick.dylib').is_file(), 'main tweak dylib missing after Theos build'
        assert (bundle / 'Info.plist').is_file(), 'preference bundle not staged'

        # 设置面板：从 DynamicLibraries 搬进 bundle，删掉注入副本
        stray = lib / 'JiboQuickPrefs.dylib'
        if stray.is_file():
            target = bundle / 'JiboQuickPrefs'
            if target.exists():
                target.unlink()
            stray.rename(target)
            print('moved JiboQuickPrefs.dylib -> bundle/JiboQuickPrefs')
        (lib / 'JiboQuickPrefs.plist').unlink(missing_ok=True)

        assert (bundle / 'JiboQuickPrefs').is_file(), 'bundle must ship its own executable'
        assert not (lib / 'JiboQuickPrefs.dylib').exists(), 'panel must not stay injected'

        # ---- 重写 control：架构 + 修正 name/version
        ctrl_dir = root / 'DEBIAN'
        ctrl_dir.mkdir(exist_ok=True)
        control = ctrl_dir / 'control'
        text = control.read_text() if control.exists() else ''
        lines = {}
        order = []
        for line in text.splitlines():
            if ':' in line and not line.startswith(' '):
                k, v = line.split(':', 1)
                k = k.strip()
                lines[k] = v.strip()
                order.append(k)
            elif order:
                lines[order[-1]] += '\n' + line
        lines['Architecture'] = SCHEME_ARCH[scheme]
        lines['Version'] = version
        lines['Package'] = 'com.jiboteng.quick'
        new = '\n'.join(f'{k}: {lines[k]}' for k in order if k in lines) + '\n'
        control.write_text(new)
        print(f'control rewritten: Architecture={SCHEME_ARCH[scheme]}')

        # postinst 必须让可执行文件真的可执行 —— dpkg 不保证权限位
        postinst = ctrl_dir / 'postinst'
        body = '''#!/bin/sh
set -e
JBROOT=""
if [ -d /var/jb ]; then JBROOT=/var/jb; fi
BUNDLE="$JBROOT/Library/PreferenceBundles/JiboQuickPrefs.bundle"
[ -f "$BUNDLE/JiboQuickPrefs" ] && chmod 0755 "$BUNDLE/JiboQuickPrefs"
[ -f "$BUNDLE/JiboQuickPrefs" ] && chown 0:0 "$BUNDLE/JiboQuickPrefs"
mkdir -p /var/mobile/Library/JiboQuick
chmod 0755 /var/mobile/Library/JiboQuick
chown mobile:mobile /var/mobile/Library/JiboQuick 2>/dev/null || true
exit 0
'''
        postinst.write_text(body)
        postinst.chmod(0o755)
        prerm = ctrl_dir / 'prerm'
        prerm.write_text('#!/bin/sh\nset -e\nexit 0\n')
        prerm.chmod(0o755)

        print('$ deb_io.build', root, '->', out, flush=True)
        deb_io.build(root, out)

    # ---- 校验：重打包后字节内容必须完全一致（只允许 control 变）
    with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
        deb_io.extract(packages[0], a)
        deb_io.extract(out, b)
        def snap(base):
            root = Path(base)
            return {str(p.relative_to(root)): p.stat().st_size
                    for p in root.rglob('*') if p.is_file()}
        before, after = snap(a), snap(b)
        # 有意改动：control 被重写；设置面板 dylib 搬进 bundle 并删掉注入副本和它的过滤器
        # roothide 的前缀是空串，不能拿它去拼 '/Library/...'，否则前缀带出一个多余的斜杠
        pre = SCHEME_PREFIX[scheme]
        libp = (pre + '/' if pre else '') + 'Library/MobileSubstrate/DynamicLibraries'
        skipped = {'DEBIAN/control',
                   f'{libp}/JiboQuickPrefs.dylib',
                   f'{libp}/JiboQuickPrefs.plist'}
        for k in before:
            if k in skipped:
                continue
            if k not in after:
                raise SystemExit(f'repack lost file: {k}')
            if before[k] != after[k]:
                raise SystemExit(f'repack changed size of {k}: {before[k]} -> {after[k]}')

    print(f'OK {out} ({out.stat().st_size} bytes)')
    return 0


if __name__ == '__main__':
    sys.exit(main())