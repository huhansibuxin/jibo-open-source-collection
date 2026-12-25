#!/usr/bin/env python3
"""元数据可部署性检查。

编译能过、包能打出来，不代表装上能用。这个脚本检查那些"装上去才发现"的问题：
  1) control 里的包名/版本/架构和 generate_metadata.py 一致
  2) 注入过滤器只指向 com.apple.springboard（打错字=插件永不加载）
  3) PreferenceLoader 入口的 bundle/detail/icon 名字必须和真实文件对得上
     （对不上 = 设置页出现一行点了没反应，或者一行空白）
  4) 图标三档尺寸与 PNG 头一致，且 bundle 与入口目录各一份、内容相同
  5) Info.plist 的 CFBundleExecutable 必须等于 Makefile 期望的文件名
  6) Root.plist 里所有 cell 类型必须是系统认识的那几种
"""
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = ROOT / 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle'
ENTRY = ROOT / 'layout/Library/PreferenceLoader/Preferences/JiboQuick.plist'
FILTER = ROOT / 'JiboQuick.plist'
CONTROL = ROOT / 'control'
MAKE = ROOT / 'Makefile'
ICON = 'JiboQuickIcon'

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def main():
    for need in [BUNDLE / 'Root.plist', BUNDLE / 'Info.plist', ENTRY, FILTER, CONTROL]:
        check(need.exists(), f'missing {need.relative_to(ROOT)}')
        if not need.exists():
            print(f'FAIL early: {need} not generated; run generate_metadata.py')
            return 1

    # ---- 1) control
    ctrl = CONTROL.read_text()
    def field(name):
        m = re.search(rf'(?m)^{name}:\s*(.+)$', ctrl)
        return m.group(1).strip() if m else ''

    check(field('Package') == 'com.jiboteng.quick', f'Package is {field("Package")!r}')
    check(re.fullmatch(r'\d+\.\d+\.\d+', field('Version')) is not None,
          f'Version is {field("Version")!r} (want x.y.z)')
    check(field('Architecture') == 'iphoneos-arm64',
          f'Architecture is {field("Architecture")!r} (rootless expected here; '
          f'roothide is rewritten at package time)')
    check('季伯快捷' in field('Name'), f'Name is {field("Name")!r}')
    check('mobilesubstrate' in field('Depends'), 'Depends must include mobilesubstrate')
    check('firmware (>= 15.0)' in field('Depends'), 'Depends must declare firmware >= 15.0')

    # ---- 2) 注入过滤器
    filt = plistlib.loads(FILTER.read_bytes())
    bundles = filt.get('Filter', {}).get('Bundles', [])
    check(bundles == ['com.apple.springboard'],
          f'filter bundles = {bundles} — a typo here means the tweak never loads')

    # ---- 3) PreferenceLoader 入口
    entry = plistlib.loads(ENTRY.read_bytes())['entry']
    check(entry.get('bundle') == 'JiboQuickPrefs', f'entry bundle = {entry.get("bundle")!r}')
    info = plistlib.loads((BUNDLE / 'Info.plist').read_bytes())
    # 两种写法都合法，但只能二选一：
    #   a) 老写法 detail + isController（PreferenceLoader 自己实例化）
    #   b) 通用写法只给 bundle（Preferences 按 NSPrincipalClass 实例化）
    # 现在的约定是 b：a 在 roothide 上会给不完整的对象发消息，一点行就闪退。
    if entry.get('detail'):
        check(entry.get('isController') is True,
              'entry with detail must also set isController')
        check(entry.get('detail') == info.get('NSPrincipalClass'),
              f'entry detail {entry.get("detail")!r} != Info NSPrincipalClass')
    else:
        check(not entry.get('isController'),
              'entry without detail must not set isController')
        check(bool(info.get('NSPrincipalClass')),
              'bundle Info.plist must declare NSPrincipalClass when entry has no detail')
    check(entry.get('bundle') == BUNDLE.name.replace('.bundle', ''),
          f'entry bundle {entry.get("bundle")!r} must match directory {BUNDLE.name}')
    icon_name = entry.get('icon', '')
    check(icon_name.startswith(ICON) and icon_name.endswith('.png'),
          f'entry icon {icon_name!r} does not look like {ICON}*.png')

    # ---- 4) 图标
    for suffix, size in [('', 29), ('@2x', 58), ('@3x', 87)]:
        name = f'{ICON}{suffix}.png'
        for base in [BUNDLE, ENTRY.parent]:
            f = base / name
            check(f.exists(), f'missing {name} in {base.name}')
            if not f.exists():
                continue
            raw = f.read_bytes()
            check(raw[:8] == b'\x89PNG\r\n\x1a\n', f'{name} is not a PNG')
            w = int.from_bytes(raw[16:20], 'big')
            h = int.from_bytes(raw[20:24], 'big')
            check((w, h) == (size, size), f'{name} is {w}x{h}, expected {size}x{size}')
        a, b = BUNDLE / name, ENTRY.parent / name
        if a.exists() and b.exists():
            check(a.read_bytes() == b.read_bytes(), f'{name} differs between bundle and entry dir')

    # ---- 5) 可执行文件名
    exe = info.get('CFBundleExecutable')
    check(exe == 'JiboQuickPrefs', f'CFBundleExecutable is {exe!r}')
    mk = MAKE.read_text()
    check('JiboQuickPrefs_FILES' in mk, 'Makefile lost the Prefs target')
    check(exe in mk, 'Makefile does not reference the prefs executable')

    # ---- 6) cell 类型白名单
    known = {'PSGroupCell', 'PSSwitchCell', 'PSButtonCell', 'PSLinkCell',
             'PSSliderCell', 'PSSegmentCell', 'PSListGroup', 'PSStaticTextCell',
             'PSEditTextCell'}
    root = plistlib.loads((BUNDLE / 'Root.plist').read_bytes())
    for it in root['items']:
        c = it.get('cell')
        check(c in known, f'unknown cell type {c!r} — Preferences will render it as an empty row')

    # ---- 7) 所有 switch 的 PostNotification 必须带斜杠域名格式
    for it in root['items']:
        pn = it.get('PostNotification')
        if pn:
            check('/' in pn, f'PostNotification {pn!r} malformed (want domain/name)')

    # ---- 8) title 与设置页 label 一致
    check(root.get('title') == entry.get('label'),
          f'Root.title {root.get("title")!r} != entry.label {entry.get("label")!r}')

    # ---- 9) 版本号唯一来源与更新内容表
    ver_control = None
    for line in CONTROL.read_text(errors='replace').splitlines():
        if line.startswith('Version:'):
            ver_control = line.split(':', 1)[1].strip()
            break
    changelog = (ROOT / 'Sources/JBSChangelog.h').read_text(errors='replace')
    m = re.search(r'JBSChangelogVersion\(void\)\s*\{\s*return\s*@"([^"]+)"', changelog)
    check(bool(m), 'JBSChangelogVersion() not found in Sources/JBSChangelog.h')
    if m:
        check(m.group(1) == ver_control,
              f'JBSChangelogVersion {m.group(1)!r} != control Version {ver_control!r}')
        check(f'@"v": @"{ver_control}"' in changelog,
              f'changelog has no entry for {ver_control} — update dialog would be empty')
    # 更新内容只在设置页弹：桌面弹会被短柄的全屏窗口吃掉点击（真机=关不掉）
    entry_m = (ROOT / 'Sources/JBSEntry.m').read_text(errors='replace')
    check('JBSShowUpdateNotesIfNeeded()' not in entry_m,
          'JBSEntry calls JBSShowUpdateNotesIfNeeded() — update dialog must live in '
          'Preferences, not SpringBoard (its taps get eaten by the handle window)')
    prefs_m = (ROOT / 'Prefs/Prefs.m').read_text(errors='replace')
    check('jbsAutoShowUpdateNotes' in prefs_m,
          'Prefs.m has no auto update-notes popup')
    check('LastSeenVersion' in prefs_m, 'Prefs.m never records LastSeenVersion')

    # ---- 10) 设置页不得引用只在主插件 dylib 里定义的全局符号
    #      踩过两次：JBSClipStore 类、JBSQuickLog 函数。编译期有
    #      -undefined dynamic_lookup 兜着不会报错，真机 dlopen 才炸成
    #      "symbol not found in flat namespace"。
    pb_files = set()
    mm = re.search(r'JiboQuickPrefs_FILES\s*=\s*((?:[^\n]*\\\n)*[^\n]*)', MAKE.read_text())
    if mm:
        for f in re.findall(r'(Sources/\w+\.m|Prefs/\w+\.m)', mm.group(1)):
            pb_files.add(f)
    check(bool(pb_files), 'cannot parse JiboQuickPrefs_FILES from Makefile')
    tw_files = set()
    mm = re.search(r'JiboQuick_FILES\s*=\s*((?:[^\n]*\\\n)*[^\n]*)', MAKE.read_text())
    if mm:
        for f in re.findall(r'(Sources/\w+\.m|Prefs/\w+\.m)', mm.group(1)):
            tw_files.add(f)
    pb_only_missing = tw_files - pb_files
    defined = set()
    for f in pb_only_missing:
        src = (ROOT / f).read_text(errors='replace')
        for line in src.splitlines():
            t = line.strip()
            # 只算真正的全局定义：static 是文件内私有，extern 只是声明
            if t.startswith('static') or t.startswith('extern'):
                continue
            if t.endswith(';'):
                continue          # 只是前向声明，不是定义
            mm2 = re.match(r'^[A-Za-z_][A-Za-z0-9_ \*]*?\b(JBS[A-Za-z0-9_]+)\s*\(', t)
            if mm2:
                defined.add(mm2.group(1))
    prefs_src = (ROOT / 'Prefs/Prefs.m').read_text(errors='replace')
    # 注释里提到名字不算调用（否则"同步 SpringBoard 侧某函数"这种说明会误报）
    prefs_src = re.sub(r'/\*.*?\*/', '', prefs_src, flags=re.S)
    prefs_src = re.sub(r'//[^\n]*', '', prefs_src)
    for name in sorted(defined):
        if re.search(r'\b' + name + r'\s*\(', prefs_src):
            check(False, f'Prefs.m calls {name}() — defined only in the SpringBoard dylib, '
                         f'Preferences would fail to dlopen (symbol not found in flat namespace)')

    print(f'deployment: checks={checks} failures={len(fails)}')
    for x in fails:
        print('  FAIL:', x)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())