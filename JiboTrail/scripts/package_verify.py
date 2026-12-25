#!/usr/bin/env python3
"""package_verify.py — DEB 结构与签名静态校验（季伯轨迹）

用法: python3 scripts/package_verify.py <scheme> <deb> <repo-root>
scheme: rootless | roothide

判定原则（与蜂鸟同一套）：
  * 硬性失败项只放真正会导致装不上/崩溃/功能全失效的问题。
  * 签名校验对象是可执行文件（dylib、bundle 内可执行体）；bundle 目录上下文
    就地验签会错配资源清单，故单独对可执行体验签 + 直接读 CodeDirectory。
  * 加严真正致命的结构项：__TEXT initprot 必须含执行位（否则 dyld4 降为 r--，
    构造函数一跑就 SIGBUS）。
"""
import json
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import macho_sig  # noqa: E402

PKG = 'local.jibo.trail'
TWEAK = 'JiboTrail.dylib'
BUNDLE = 'JiboTrailPrefs.bundle'
BUNDLE_EXE = 'JiboTrailPrefs'
CONTROLLER = 'JBTTrailPrefsController'

SWITCH_KEYS = ('enabled', 'trackEffect')
SLIDER_KEYS = ('opacity', 'fillSize', 'strokeWidth', 'cornerRadius', 'animDuration', 'liftScale')
BUTTON_ACTIONS = ('pickFillColor', 'pickStrokeColor', 'resetSettings', 'about')


def run(cmd, **kw):
    p = subprocess.run(cmd, capture_output=True, text=True, **kw)
    return p.returncode, p.stdout, p.stderr


class Result:
    def __init__(self):
        self.items = []
        self.failures = 0

    def check(self, name, ok, detail=''):
        self.items.append({'check': name, 'ok': bool(ok), 'detail': detail})
        if not ok:
            self.failures += 1
        print(('PASS  ' if ok else 'FAIL  ') + name + (('  | ' + detail) if detail else ''))


def pac_count(path, arch):
    blob = ''
    if shutil.which('llvm-objdump'):
        rc, out, _ = run(['llvm-objdump', '-d', '--arch=' + arch, path])
        if rc == 0 and out:
            blob = out
    if not blob and shutil.which('otool'):
        rc, out, _ = run(['otool', '-tvV', path])
        if rc == 0 and out:
            blob = out
    if not blob:
        return None
    pat = r'(pacibsp|paciasp|autibsp|autiasp|paciza|pacizb|autiza|autizb|xpaci|xpacd|retab)'
    return len(re.findall(pat, blob))


def verify_executable(r, label, path, want_arches):
    info = macho_sig.parse(path)
    missing = [a for a in want_arches if a not in info]
    r.check('%s 含期望架构 %s' % (label, '+'.join(want_arches)),
            not missing, '实际=%s 缺失=%s' % (list(info.keys()), missing))

    for arch, d in info.items():
        r.check('%s[%s] __TEXT initprot 含执行位 r-x' % (label, arch),
                d['text_initprot'] is not None and (d['text_initprot'] & 0x4) != 0,
                'initprot=%s' % d['text_initprot'])
        cd = d.get('cd')
        r.check('%s[%s] 存在 CodeDirectory' % (label, arch), cd is not None)
        if not cd:
            continue
        r.check('%s[%s] CodeDirectory 版本 >= 0x20400' % (label, arch),
                int(cd['version'], 16) >= 0x20400, cd['version'])
        r.check('%s[%s] nCodeSlots > 0' % (label, arch), cd['n_code'] > 0, str(cd['n_code']))
        if 'exec_seg_limit' in cd:
            r.check('%s[%s] execSegLimit 非 0' % (label, arch),
                    cd['exec_seg_limit'] > 0, hex(cd['exec_seg_limit']))
            r.check('%s[%s] execSegBase 为 0（__TEXT 起始）' % (label, arch),
                    cd['exec_seg_base'] == 0, hex(cd['exec_seg_base']))
        if arch == 'arm64e':
            n = pac_count(path, arch)
            if n is None:
                print('SKIP  %s[arm64e] PAC 检测（镜像无 llvm-objdump/otool）' % label)
            else:
                r.check('%s[arm64e] 含 PAC 指令（否则 A12+ 会崩）' % label, n > 0,
                        'pac指令数=%d' % n)

    staging = os.path.join(tempfile.mkdtemp(prefix='ssvfy-exe-'), os.path.basename(path))
    shutil.copy2(path, staging)
    rc, out, err = run(['codesign', '--verify', '--strict', '--verbose=2', staging])
    r.check('%s codesign --verify --strict 通过' % label, rc == 0,
            ((err or out).strip().splitlines() or [''])[-1])
    rc, out, err = run(['codesign', '-dvv', staging])
    blob = out + err
    m = re.search(r'Identifier=(\S+)', blob)
    r.check('%s 签名标识符可读' % label, rc == 0 and m is not None, m.group(1) if m else '')
    return info


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    scheme = sys.argv[1]
    deb = os.path.abspath(sys.argv[2])
    r = Result()
    tmp = tempfile.mkdtemp(prefix='ssverify-')

    if not os.path.isfile(deb):
        r.check('deb 文件存在', False, deb)
        print(json.dumps({'scheme': scheme, 'failures': r.failures}))
        return 1
    r.check('deb 文件存在', True, '%d B' % os.path.getsize(deb))

    rc, out, _ = run(['ar', 't', deb])
    members = out.split()
    r.check('ar 归档可读', rc == 0)
    r.check('存在 control.tar.*', any(m.startswith('control.tar') for m in members), ','.join(members))
    r.check('存在 data.tar.*', any(m.startswith('data.tar') for m in members))
    r.check('存在 debian-binary', 'debian-binary' in members)

    rc, _, err = run(['ar', 'x', deb], cwd=tmp)
    r.check('ar x 解包成功', rc == 0, err.strip()[:200])

    ctrl_dir = os.path.join(tmp, 'ctrl')
    data_dir = os.path.join(tmp, 'data')
    os.makedirs(ctrl_dir, exist_ok=True)
    os.makedirs(data_dir, exist_ok=True)
    ok_ctrl = ok_data = False
    for member in os.listdir(tmp):
        if member.startswith('control.tar'):
            rc, _, _ = run(['tar', '-xf', os.path.join(tmp, member)], cwd=ctrl_dir)
            ok_ctrl = rc == 0
        elif member.startswith('data.tar'):
            rc, _, _ = run(['tar', '-xf', os.path.join(tmp, member)], cwd=data_dir)
            ok_data = rc == 0
    r.check('control.tar 解开', ok_ctrl)
    r.check('data.tar 解开', ok_data)

    ctrl_path = os.path.join(ctrl_dir, 'control')
    fields = {}
    if os.path.exists(ctrl_path):
        txt = open(ctrl_path, encoding='utf-8', errors='replace').read()
        for line in txt.splitlines():
            if ':' in line and not line.startswith(' ') and not line.startswith('\t'):
                k, v = line.split(':', 1)
                fields[k.strip()] = v.strip()
    r.check('Package == %s' % PKG, fields.get('Package') == PKG, fields.get('Package', ''))
    r.check('Version 非空', bool(fields.get('Version')), fields.get('Version', ''))
    r.check('Depends 含 firmware (>= 15.0)', 'firmware (>= 15.0)' in fields.get('Depends', ''),
            fields.get('Depends', ''))
    r.check('Depends 含 preferenceloader', 'preferenceloader' in fields.get('Depends', ''))
    r.check('Conflicts 声明双引擎互斥',
            PKG + '.rootless' in fields.get('Conflicts', '')
            and PKG + '.roothide' in fields.get('Conflicts', ''),
            fields.get('Conflicts', ''))
    for k in ('Maintainer', 'Author', 'Description', 'Architecture'):
        r.check('control 字段 %s' % k, bool(fields.get(k)))

    def find(rel):
        p = os.path.join(data_dir, rel.lstrip('/'))
        return p if os.path.exists(p) else None

    if scheme == 'rootless':
        prefix = 'var/jb/'
        r.check('rootless 布局在 /var/jb 下', os.path.isdir(os.path.join(data_dir, 'var/jb')))
        r.check('rootless 未污染根 /Library', not os.path.isdir(os.path.join(data_dir, 'Library')))
    else:
        prefix = ''
        r.check('roothide 布局不带 /var/jb 前缀', not os.path.isdir(os.path.join(data_dir, 'var/jb')))
        r.check('roothide 布局含 Library 顶层', os.path.isdir(os.path.join(data_dir, 'Library')))

    tweak = find(prefix + 'Library/MobileSubstrate/DynamicLibraries/' + TWEAK) \
        or find(prefix + 'usr/lib/TweakInject/' + TWEAK)
    r.check('主 dylib 存在', tweak is not None, tweak or '未找到')

    filt = find(prefix + 'Library/MobileSubstrate/DynamicLibraries/JiboTrail.plist') \
        or find(prefix + 'usr/lib/TweakInject/JiboTrail.plist')
    r.check('过滤 plist 存在', filt is not None)
    if filt:
        try:
            f = plistlib.load(open(filt, 'rb'))
            bundles = f.get('Filter', {}).get('Bundles', [])
            r.check('过滤规则只含 SpringBoard', bundles == ['com.apple.springboard'], str(bundles))
        except Exception as e:
            r.check('过滤 plist 可解析', False, str(e))

    if tweak:
        rc, out, _ = run(['otool', '-l', tweak])
        r.check('含 LC_DYLD_CHAINED_FIXUPS', 'LC_DYLD_CHAINED_FIXUPS' in out)
        minos = re.findall(r'minos\s+([0-9.]+)', out)
        r.check('最低版本 15.x', all(m.startswith('15.') for m in minos) if minos else False,
                ','.join(minos))

        rc, out, _ = run(['otool', '-L', tweak])
        deps = [l.strip() for l in out.splitlines()[1:] if l.strip()]
        strung = ' '.join(deps).lower()
        r.check('无 CydiaSubstrate/libsubstrate 依赖',
                'cydia substrate' not in strung and 'libsubstrate' not in strung)
        rc, out2, _ = run(['nm', '-u', tweak])
        ck_m = re.findall(r'_MSHook\w+|_MSFindSymbol|_ELLog', out2)
        r.check('未导入 MSHook/ElleKit API', not ck_m, str(set(ck_m)))

        raw = open(tweak, 'rb').read()
        for s in (b'local.jibo.trail', b'sendEvent:'):
            r.check('二进制含 %s' % s.decode(), s in raw)

        # 主 dylib 两种环境都只交付 arm64。
        verify_executable(r, '主 dylib', tweak, ('arm64',))

    bundle = find(prefix + 'Library/PreferenceBundles/' + BUNDLE)
    r.check('设置 bundle 目录存在', bundle is not None)
    if bundle:
        try:
            d = plistlib.load(open(os.path.join(bundle, 'Info.plist'), 'rb'))
            r.check('bundle Info.plist 可解析', True)
            r.check('NSPrincipalClass == %s' % CONTROLLER,
                    d.get('NSPrincipalClass') == CONTROLLER, str(d.get('NSPrincipalClass')))
            r.check('CFBundleExecutable == %s' % BUNDLE_EXE,
                    d.get('CFBundleExecutable') == BUNDLE_EXE)
        except Exception as e:
            r.check('bundle Info.plist 可解析', False, str(e))

        try:
            rp = plistlib.load(open(os.path.join(bundle, 'Root.plist'), 'rb'))
            switches = [i for i in rp.get('items', []) if i.get('cell') == 'PSSwitchCell']
            sliders = [i for i in rp.get('items', []) if i.get('cell') == 'PSSliderCell']
            s_keys = {i.get('key') for i in switches}
            l_keys = {i.get('key') for i in sliders}
            for want in SWITCH_KEYS:
                r.check('Root.plist 含开关 %s' % want, want in s_keys)
            for want in SLIDER_KEYS:
                r.check('Root.plist 含滑块 %s' % want, want in l_keys)
            bad = [i.get('key') for i in switches + sliders
                   if i.get('get') != 'readPreferenceValue:'
                   or i.get('set') != 'setPreferenceValue:specifier:']
            r.check('所有开关/滑块绑定 get/set', not bad, str(bad))
            r.check('所有开关/滑块 defaults 域正确',
                    all(i.get('defaults') == PKG for i in switches + sliders))
            actions = {i['action'] for i in rp.get('items', [])
                       if i.get('cell') == 'PSButtonCell'}
            r.check('按钮动作齐全', set(BUTTON_ACTIONS) <= actions, str(sorted(actions)))
        except Exception as e:
            r.check('Root.plist 可解析', False, str(e))

        exe = os.path.join(bundle, BUNDLE_EXE)
        if os.path.exists(exe):
            verify_executable(r, '设置页二进制', exe, ('arm64', 'arm64e'))
            rc, out, _ = run(['otool', '-L', exe])
            r.check('设置页未链接 Preferences 框架',
                    'Preferences.framework' not in out,
                    ' / '.join(l.split('(')[0].strip() for l in out.splitlines()[1:6]))
            raw = open(exe, 'rb').read()
            for s in (b'PSListController', CONTROLLER.encode(),
                      b'readPreferenceValue:', b'setPreferenceValue:specifier:',
                      b'pickFillColor', b'pickStrokeColor', b'resetSettings', b'about',
                      b'objc_allocateClassPair'):
                r.check('设置页二进制含 %s' % s.decode(), s in raw)
        else:
            r.check('设置页二进制存在', False)

        for n, want_size in (('JiboTrailIcon.png', 29), ('JiboTrailIcon@2x.png', 58),
                             ('JiboTrailIcon@3x.png', 87)):
            p = os.path.join(bundle, n)
            ok = os.path.exists(p)
            if ok:
                dd = open(p, 'rb').read()
                ok = dd[:8] == b'\x89PNG\r\n\x1a\n'
                if ok:
                    w, h = struct.unpack('>II', dd[16:24])
                    ok = (w, h) == (want_size, want_size)
            r.check('图标 %s 尺寸 %d' % (n, want_size), ok)

    pl = find(prefix + 'Library/PreferenceLoader/Preferences/JiboTrail.plist')
    r.check('PreferenceLoader 入口存在', pl is not None)
    if pl:
        try:
            d = plistlib.load(open(pl, 'rb'))
            e = d.get('entry', {})
            r.check('PreferenceLoader bundle 名一致', e.get('bundle') == 'JiboTrailPrefs',
                    str(e.get('bundle')))
            r.check('PreferenceLoader detail 类一致', e.get('detail') == CONTROLLER,
                    str(e.get('detail')))
            r.check('PreferenceLoader isController 为真', e.get('isController') is True)
        except Exception as e:
            r.check('PreferenceLoader 可解析', False, str(e))

    summary = {'scheme': scheme, 'deb': deb, 'bytes': os.path.getsize(deb),
               'checks': len(r.items), 'failures': r.failures}
    print(json.dumps(summary, ensure_ascii=False))
    if r.failures:
        print('VERIFY FAILED: %d check(s)' % r.failures)
        return 1
    print('VERIFY OK: %d checks passed' % len(r.items))
    return 0


if __name__ == '__main__':
    sys.exit(main())
