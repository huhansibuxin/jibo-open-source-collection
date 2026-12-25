#!/usr/bin/env python3
"""包结构校验。只在 CI 里跑（需要 lipo/otool），**不安装、不启动任何包**。

检查的都是"装上去才会发现"的问题：
  1) Architecture 与 scheme 匹配（rootless=arm64，roothide=arm64e）
  2) rootless 带 var/jb 前缀，roothide 不带
  3) 主库和设置页都是 arm64 + arm64e 双切片
  4) 部署目标 = iOS 15.0
  5) 依赖里没有 libroothide / Preferences.framework
  6) 注入过滤器：主库只有 com.apple.springboard，微信组件只有 com.tencent.xin
  7) 设置 bundle 的 Root.plist / Info.plist / 图标齐全且尺寸正确
  8) 设置页可执行文件在 bundle 内、不在 DynamicLibraries、且可执行位已设
"""
import hashlib
import io
import json
import os
import plistlib
import re
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import deb_io  # noqa: E402  纯 python 读 deb，不依赖 dpkg-deb（macOS Intel 托管机没有）

EXPECTED = {
    'rootless': {'arch': 'iphoneos-arm64', 'prefix': 'var/jb'},
    'roothide': {'arch': 'iphoneos-arm64e', 'prefix': ''},
}


def run(*args):
    print('$', ' '.join(map(str, args)), flush=True)
    r = subprocess.run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(r.stdout.strip(), flush=True)
    r.check_returncode()
    return r.stdout


def deployment_target(commands):
    """只读部署目标那两条 load command，别把 dylib 的 current/compat version 混进来。"""
    found = []
    for block in re.split(r'(?m)^\s*Load command \d+\s*$', commands)[1:]:
        cmd = re.search(r'(?m)^\s*cmd\s+(LC_\w+)\s*$', block)
        if not cmd:
            continue
        kind = cmd.group(1)
        if kind not in ('LC_BUILD_VERSION', 'LC_VERSION_MIN_IPHONEOS'):
            continue
        if kind == 'LC_BUILD_VERSION':
            platforms = re.findall(r'(?m)^\s*platform\s+(\S+)\s*$', block)
            assert len(platforms) == 1, f'ambiguous platform: {platforms}'
            assert platforms[0].upper() in ('2', 'IOS'), f'not iOS platform: {platforms[0]}'
            field = 'minos'
        else:
            field = 'version'
        versions = re.findall(r'(?m)^\s*' + field + r'\s+(\d+(?:\.\d+){0,2})\s*$', block)
        assert len(versions) == 1, f'ambiguous deployment version: {versions}'
        parts = tuple(int(p) for p in versions[0].split('.'))
        found.append(parts + (0,) * (3 - len(parts)))
    assert len(found) == 1, f'expected exactly 1 deployment load command, got {len(found)}'
    return found


def verify(deb_path, scheme):
    deb = Path(deb_path).resolve()
    assert deb.is_file(), f'missing {deb}'
    exp = EXPECTED[scheme]

    # ---- 1) 架构
    arch = deb_io.control_field(deb, 'Architecture')
    assert arch == exp['arch'], f'{scheme}: Architecture {arch!r} != {exp["arch"]!r}'
    assert deb_io.control_field(deb, 'Package') == 'com.jiboteng.quick'
    # 版本以仓库 control 为准，不要在脚本里再钉一个数字
    repo_control = Path(__file__).resolve().parent.parent / 'control'
    want_version = re.search(r'(?m)^Version:\s*(.+)$',
                             repo_control.read_text()).group(1).strip()
    assert deb_io.control_field(deb, 'Version') == want_version, \
        f'Version {deb_io.control_field(deb, "Version")!r} != control {want_version!r}'
    assert '季伯快捷' in deb_io.control_field(deb, 'Name')

    # ---- 归档安全
    raw = deb_io.fsys_tar_bytes(deb)
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:') as tar:
        members = tar.getmembers()
        assert members, 'empty archive'
        bad_owner = [m.name for m in members if m.uid != 0 or m.gid != 0]
        assert not bad_owner, f'non-root ownership: {bad_owner[:3]}'
        for m in members:
            assert not m.name.startswith('/'), f'absolute path: {m.name}'
            assert '..' not in Path(m.name).parts, f'dot-dot path: {m.name}'
            assert not m.issym() and not m.islnk(), f'link in archive: {m.name}'

    with tempfile.TemporaryDirectory() as td:
        deb_io.extract(deb, td)
        root = Path(td) / exp['prefix'] if exp['prefix'] else Path(td)

        lib = root / 'Library/MobileSubstrate/DynamicLibraries'
        bundle = root / 'Library/PreferenceBundles/JiboQuickPrefs.bundle'
        entry = root / 'Library/PreferenceLoader/Preferences/JiboQuick.plist'
        dylib = lib / 'JiboQuick.dylib'
        panel = bundle / 'JiboQuickPrefs'

        # ---- 2/8) 布局
        for f in [dylib, lib / 'JiboQuick.plist', panel, bundle / 'Info.plist',
                  bundle / 'Root.plist', entry]:
            assert f.is_file(), f'missing {f.relative_to(root)}'
        assert not (lib / 'JiboQuickPrefs.dylib').exists(), \
            'panel left in DynamicLibraries — Preferences would dlopen it'
        if scheme == 'roothide':
            assert not (Path(td) / 'var/jb').exists(), 'roothide package must not carry var/jb'

        # ---- 6) 过滤器
        filt = plistlib.loads((lib / 'JiboQuick.plist').read_bytes())
        assert filt == {'Filter': {'Bundles': ['com.apple.springboard']}}, \
            f'unexpected filter: {filt}'

        # ---- 7) 设置 bundle
        info = plistlib.loads((bundle / 'Info.plist').read_bytes())
        assert info['CFBundleExecutable'] == 'JiboQuickPrefs'
        root_plist = plistlib.loads((bundle / 'Root.plist').read_bytes())
        switches = {i['key']: i for i in root_plist['items']
                    if i.get('cell') == 'PSSwitchCell'}
        assert switches, 'Root.plist has no switches'
        for key in ['Enabled', 'HandleEdgeRight', 'ActionScan', 'ActionPay',
                    'ActionClipboard', 'ClipHistoryEnabled']:
            assert key in switches, f'Root.plist missing switch {key}'
        assert switches['Enabled']['default'] is True
        assert switches['ActionClipboard']['default'] is True
        # 1.3.29 起「短柄长度」「行高」是真滑块（自绘 UISlider，不走
        # PSControlCell）。全表滑块都要有合法区间，并且这两项的范围必须
        # 等于 SpringBoard 侧的夹取范围 —— 否则又会退回"数字和实际不一致"。
        sliders = [i for i in root_plist['items'] if i.get('cell') == 'PSSliderCell']
        for s in sliders:
            assert 'min' in s and 'max' in s, f'slider {s.get("key")} missing min/max'
            assert s['min'] < s['max'], f'slider {s.get("key")} has min>=max'
            if s.get('key'):
                assert 'step' in s, f'slider {s["key"]} missing step'
                assert s['min'] <= s['default'] <= s['max'], \
                    f'slider {s["key"]} default outside range'
        by_action = {i.get('action'): i for i in sliders}
        for act, key, lo, hi in [('handleLengthSlider', 'HandleLength', 24, 220),
                                 ('rowHeightSlider', 'RingItemDiameter', 36, 60)]:
            s = by_action.get(act)
            assert s, f'Root.plist missing slider {act}'
            assert s['key'] == key, f'{act} binds {s["key"]}, expected {key}'
            assert (s['min'], s['max']) == (lo, hi), \
                f'{act} range {(s["min"], s["max"])} != SpringBoard clamp {(lo, hi)}'

        buttons = {i.get('action') for i in root_plist['items']
                   if i.get('cell') == 'PSButtonCell'}
        # cycleRingRadius 是旧环形菜单的半径档位，1.1.8 起面板改成贴边列表，
        # 半径不再有意义，只剩行高（cycleItemDiameter）这一项可调。
        for act in ['cycleClipMax', 'showLog', 'openNow', 'resetHandlePosition',
                    'clearClipboard', 'showStats']:
            assert act in buttons, f'Root.plist missing button action {act}'

        e = plistlib.loads(entry.read_bytes())['entry']
        assert e['bundle'] == 'JiboQuickPrefs'
        # 入口二选一：老写法 detail + isController，或只给 bundle（走 NSPrincipalClass）。
        if 'detail' in e:
            assert e['detail'] == info['NSPrincipalClass'], 'entry detail != NSPrincipalClass'
            assert e.get('isController') is True, 'entry detail without isController'
        else:
            assert info.get('NSPrincipalClass'), 'bundle Info.plist needs NSPrincipalClass'
        assert e['icon'] == 'JiboQuickIcon.png', f'entry icon {e["icon"]!r}'

        for fname, size in [('JiboQuickIcon.png', 29), ('JiboQuickIcon@2x.png', 58),
                            ('JiboQuickIcon@3x.png', 87)]:
            for base in [bundle, entry.parent]:
                b = (base / fname).read_bytes()
                assert b[:8] == b'\x89PNG\r\n\x1a\n', f'{fname} not PNG'
                w = int.from_bytes(b[16:20], 'big')
                h = int.from_bytes(b[20:24], 'big')
                assert (w, h) == (size, size), f'{fname} is {w}x{h}, want {size}x{size}'
            assert (bundle / fname).read_bytes() == (entry.parent / fname).read_bytes(), \
                f'{fname} differs between bundle and entry dir'

        # ---- 3/4/5) 二进制
        binaries = []
        # 微信侧小组件：收款码直达要靠它，掉了就是功能静默失效
        wx_dylib = lib / 'JiboQuickWX.dylib'
        wx_plist = lib / 'JiboQuickWX.plist'
        for f in [wx_dylib, wx_plist]:
            assert f.is_file(), f'missing {f.relative_to(root)}'
        assert plistlib.loads(wx_plist.read_bytes()) == \
            {'Filter': {'Bundles': ['com.tencent.xin']}}, 'WeChat filter must be com.tencent.xin only'

        for binary in [dylib, panel, wx_dylib]:
            assert os.stat(binary).st_mode & 0o111, f'{binary.name} not executable'
            slices = run('lipo', '-archs', str(binary)).split()
            assert set(slices) == {'arm64', 'arm64e'}, \
                f'{binary.name} slices {slices} — need arm64 + arm64e'

            deps = run('otool', '-L', str(binary))
            assert '/Users/runner/' not in deps, f'{binary.name} has build path in load commands'
            assert 'theos/vendor' not in deps, f'{binary.name} links theos vendor'
            if binary == panel:
                assert 'libroothide' not in deps, 'panel must not depend on libroothide'
                assert 'Preferences.framework' not in deps, \
                    'panel hard-links private Preferences — must resolve at load time'

            for cpu in ['arm64', 'arm64e']:
                cmds = run('otool', '-arch', cpu, '-l', str(binary))
                assert deployment_target(cmds) == [(15, 0, 0)], \
                    f'{binary.name} ({cpu}) deployment target != 15.0'
                assert 'LC_CODE_SIGNATURE' in cmds, f'{binary.name} ({cpu}) not signed'

            binaries.append({
                'name': binary.name,
                'sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
                'slices': slices,
            })

        # 主库必须真的带我们的代码（不是空壳）
        symbols = run('nm', '-arch', 'arm64', '-g', str(dylib))
        for sym in ['_OBJC_CLASS_$_JBSQuickController',
                    '_OBJC_CLASS_$_JBSRingView',
                    '_OBJC_CLASS_$_JBSClipStore']:
            assert re.search(r'(?m)^\s*[0-9a-fA-F]+\s+[A-TV-Z]\s+' + re.escape(sym) + r'\s*$',
                             symbols), f'missing defined class {sym}'

        # 设置页类必须在 panel 里，父类只能来自系统（PSListController 或
        # UIViewController）。1.1.7 起不再继承 PSListController —— 它内部要读
        # 自己的 _specifiers 数组，自绘表格下必崩。
        psym = run('nm', '-arch', 'arm64', '-g', str(panel))
        base = re.search(r'(?m)^\s*U\s+_OBJC_CLASS_\$_(PSListController|UIViewController)\s*$', psym)
        assert base, 'panel has neither PSListController nor UIViewController superclass'

        # 真正的红线：面板是独立进程，不能引用主插件 dylib 里的任何符号，
        # 否则 Preferences dlopen 直接 symbol not found。
        leaked = [ln for ln in psym.splitlines()
                  if re.search(r'\bU\s+_?(_OBJC_CLASS_\$_JBS|JBSQuickPref|JBSClipStore|kJBSQuickDomain)', ln)]
        assert not leaked, f'panel depends on main-dylib symbols: {leaked}'

    print(json.dumps({
        'scheme': scheme,
        'deb_sha256': hashlib.sha256(deb.read_bytes()).hexdigest(),
        'deb_bytes': deb.stat().st_size,
        'native_binaries': binaries,
        'package_checks': 'PASS',
        'device_tested': False,
    }, ensure_ascii=False, indent=2))
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('usage: verify_deb.py file.deb rootless|roothide')
    sys.exit(verify(*sys.argv[1:]))