#!/usr/bin/env python3
"""package_verify.py — DEB 结构与签名静态校验

用法: python3 scripts/package_verify.py <scheme> <deb> <repo-root>
scheme: rootless | roothide

判定原则（为什么这样定）：
  * 硬性失败项只放"真正会导致装不上/崩溃/功能全失效"的问题。
  * 签名校验对象是**可执行文件**（dylib、bundle 内可执行体）。越狱插件的
    设置 bundle 由 Theos 交付，本身不含 Apple 式 _CodeSignature 资源清单；
    在 bundle 目录上下文中验签会得到
      "code has no resources but signature indicates they must be present"
    这是校验上下文不匹配，不是签名损坏。因此改为：
      1) 单独对可执行体验签；
      2) 用自写解析器直接读 CodeDirectory，检查 execSegLimit 等关键字段。
  * 反过来加严真正致命的结构项：__TEXT initprot 必须含执行位
    （签名无效时 dyld4 会把它降为 r--，构造函数一跑就 SIGBUS）。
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
    """统计该切片里的 PAC 指令数（pacibsp / autibsp / paciza ...）。

    arm64e 的 ABI 要求函数序言/尾声用 PAC 指令做指针认证。
    被标成 arm64e 却没有任何 PAC 指令的切片不是真正的 arm64e 编译产物，
    A12+ 上必崩。工具可缺失时返回 None（调用方跳过，不误判失败）。
    """
    blob = ''
    if shutil.which('llvm-objdump'):
        rc, out, err = run(['llvm-objdump', '-d', '--arch=' + arch, path])
        if rc == 0 and out:
            blob = out
    if not blob and shutil.which('otool'):
        rc, out, err = run(['otool', '-tvV', path])
        if rc == 0 and out:
            blob = out
    if not blob:
        return None
    pat = r'(pacibsp|paciasp|autibsp|autiasp|paciza|pacizb|autiza|autizb|xpaci|xpacd|retab)'
    return len(re.findall(pat, blob))


def verify_executable(r, label, path, want_arches):
    """对一个可执行 Mach-O 做结构 + 签名校验。

    want_arches 由调用方按目标给定：
      主 dylib 两种环境都只交付 arm64（arm64e 设备向后兼容；旧 ABI arm64e
      切片会在 readClass 自有类时 SIGBUS）
      设置页二进制交付 arm64 + arm64e 双切片（Preferences 进程只收 arm64e）
    """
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
            # 致命项：limit=0 时 dyld4 判定该 image 无可执行代码，__TEXT 被降为 r--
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

    # 验签上下文：bundle 内就地验签会把父 bundle 的资源清单算进来并报
    # "code has no resources but signature indicates they must be present"
    # --- Theos 交付的 bundle 无 _CodeSignature，这是上下文错配，不是签名损坏。
    staging = os.path.join(tempfile.mkdtemp(prefix='ssvfy-exe-'), os.path.basename(path))
    shutil.copy2(path, staging)
    rc, out, err = run(['codesign', '--verify', '--strict', '--verbose=2', staging])
    r.check('%s codesign --verify --strict 通过' % label, rc == 0,
            ((err or out).strip().splitlines() or [''])[-1])
    rc, out, err = run(['codesign', '-dvv', staging])
    blob = out + err
    m = re.search(r'Identifier=(\S+)', blob)
    r.check('%s 签名标识符可读' % label, rc == 0 and m is not None,
            m.group(1) if m else '')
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

    # ---------- ar 成员 ----------
    rc, out, err = run(['ar', 't', deb])
    members = out.split()
    r.check('ar 归档可读', rc == 0, err.strip()[:200])
    r.check('存在 control.tar.*', any(m.startswith('control.tar') for m in members),
            ','.join(members))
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

    # ---------- control 字段 ----------
    ctrl_path = os.path.join(ctrl_dir, 'control')
    fields = {}
    if os.path.exists(ctrl_path):
        txt = open(ctrl_path, encoding='utf-8', errors='replace').read()
        for line in txt.splitlines():
            if ':' in line and not line.startswith(' ') and not line.startswith('\t'):
                k, v = line.split(':', 1)
                fields[k.strip()] = v.strip()
    PKG = 'local.jibo.fengniao.overspeed'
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

    # ---------- 布局 ----------
    def find(rel):
        p = os.path.join(data_dir, rel.lstrip('/'))
        return p if os.path.exists(p) else None

    if scheme == 'rootless':
        prefix = 'var/jb/'
        r.check('rootless 布局在 /var/jb 下', os.path.isdir(os.path.join(data_dir, 'var/jb')))
        r.check('rootless 未污染根 /Library',
                not os.path.isdir(os.path.join(data_dir, 'Library')))
    else:
        prefix = ''
        r.check('roothide 布局不带 /var/jb 前缀',
                not os.path.isdir(os.path.join(data_dir, 'var/jb')))
        r.check('roothide 布局含 Library 顶层',
                os.path.isdir(os.path.join(data_dir, 'Library')))

    layout = sorted(os.path.relpath(os.path.join(dp, f), data_dir)
                    for dp, _, fs in os.walk(data_dir) for f in fs)
    print('layout(%d): %s' % (len(layout), ', '.join(layout[:14])))

    tweak = find(prefix + 'Library/MobileSubstrate/DynamicLibraries/Jibofengniao.dylib') \
        or find(prefix + 'usr/lib/TweakInject/Jibofengniao.dylib')
    r.check('主 dylib 存在', tweak is not None, tweak or '未找到')

    filt = find(prefix + 'Library/MobileSubstrate/DynamicLibraries/Jibofengniao.plist') \
        or find(prefix + 'usr/lib/TweakInject/Jibofengniao.plist')
    r.check('过滤 plist 存在', filt is not None)
    if filt:
        try:
            f = plistlib.load(open(filt, 'rb'))
            bundles = f.get('Filter', {}).get('Bundles', [])
            # 只注入蜂鸟众包，不能放宽到 UIKit（否则每个 App 都被注入）
            r.check('过滤规则只含蜂鸟众包',
                    bundles == ['me.ele.ios.LPDCrowdsourceAppStore'], str(bundles))
        except Exception as e:
            r.check('过滤 plist 可解析', False, str(e))

    # ---------- 主 dylib ----------
    if tweak:
        rc, out, _ = run(['otool', '-l', tweak])
        r.check('含 LC_DYLD_CHAINED_FIXUPS', 'LC_DYLD_CHAINED_FIXUPS' in out)
        minos = re.findall(r'minos\s+([0-9.]+)', out)
        r.check('最低版本 15.x', all(m.startswith('15.') for m in minos) if minos else False,
                ','.join(minos))

        rc, out, _ = run(['otool', '-L', tweak])
        deps = [l.strip() for l in out.splitlines()[1:] if l.strip()]
        r.check('链接 CoreLocation（超速走 GPS）', any('CoreLocation' in d for d in deps),
                ' / '.join(d.split('(')[0].strip() for d in deps[:8]))
        strung = ' '.join(deps).lower()
        r.check('无 CydiaSubstrate/libsubstrate 依赖',
                'cydia substrate' not in strung and 'libsubstrate' not in strung)
        rc, out2, _ = run(['nm', '-u', tweak])
        ck_m = re.findall(r'_MSHook\w+|_MSFindSymbol|_ELLog', out2)
        r.check('未导入 MSHook/ElleKit API', not ck_m, str(set(ck_m)))

        raw = open(tweak, 'rb').read()
        # 三层目标 selector + 上报关键字，都必须在产物里出现
        for s in (b'local.jibo.fengniao.overspeed', b'calculateOverSpeedSignal:',
                  b'addOverSpeedPoint:', b'shouldShowWarningForSpeed:',
                  b'triggerOverSpeedWarning:', b'calculationAverageSpeedWithCollectios:',
                  b'speedAccuracy', b'iOverSpeed', b'MtopApiRequest'):
            r.check('二进制含 %s' % s.decode(), s in raw)

        # 主 dylib 两种环境都只交付 arm64：roothide 下 ellekit/TweakInject
        # 接受 arm64，而 Linux clang11 旧 ABI 的 arm64e 切片加载期会 SIGBUS。
        info = verify_executable(r, '主 dylib', tweak, ('arm64',))
        print('cd: ' + json.dumps({a: (d.get('cd') or {}) for a, d in info.items()},
                                  ensure_ascii=False))

    # ---------- 设置 bundle ----------
    bundle = find(prefix + 'Library/PreferenceBundles/FengNiaoPrefs.bundle')
    r.check('设置 bundle 目录存在', bundle is not None)
    if bundle:
        try:
            d = plistlib.load(open(os.path.join(bundle, 'Info.plist'), 'rb'))
            r.check('bundle Info.plist 可解析', True)
            r.check('NSPrincipalClass == FNSRootListController',
                    d.get('NSPrincipalClass') == 'FNSRootListController',
                    str(d.get('NSPrincipalClass')))
            r.check('CFBundleExecutable == FengNiaoPrefs',
                    d.get('CFBundleExecutable') == 'FengNiaoPrefs')
        except Exception as e:
            r.check('bundle Info.plist 可解析', False, str(e))

        try:
            rp = plistlib.load(open(os.path.join(bundle, 'Root.plist'), 'rb'))
            switches = [i for i in rp.get('items', []) if i.get('cell') == 'PSSwitchCell']
            r.check('Root.plist 含 7 个开关', len(switches) == 7, 'got %d' % len(switches))
            keys = {i.get('key') for i in switches}
            for want_key in ('fns.enabled', 'fns.speedZero', 'fns.driftLimit',
                             'fns.killSignal', 'fns.killUI', 'fns.blockUpload',
                             'fns.keepCourse'):
                r.check('Root.plist 含键 %s' % want_key, want_key in keys)
            bad = [i.get('key') for i in switches
                   if i.get('get') != 'readPreferenceValue:'
                   or i.get('set') != 'setPreferenceValue:specifier:']
            r.check('所有开关绑定 get/set', not bad, str(bad))
            r.check('所有开关 defaults 域正确',
                    all(i.get('defaults') == PKG for i in switches))
            actions = {i['action'] for i in rp.get('items', [])
                       if i.get('cell') == 'PSButtonCell'}
            r.check('按钮动作齐全',
                    {'diagnose', 'about', 'resetSettings',
                     'showSponsor', 'joinQQGroup'} <= actions, str(sorted(actions)))
        except Exception as e:
            r.check('Root.plist 可解析', False, str(e))

        exe = os.path.join(bundle, 'FengNiaoPrefs')
        if os.path.exists(exe):
            # Preferences 进程 dlopen 只接受 arm64e；A11 及更早机型只跑 arm64。
            # 单切片会在其中一侧报 have 'arm64', need 'arm64e'，必须双切片。
            verify_executable(r, '设置页二进制', exe, ('arm64', 'arm64e'))
            rc, out, _ = run(['otool', '-L', exe])
            r.check('设置页未链接 Preferences 框架',
                    'Preferences.framework' not in out,
                    ' / '.join(l.split('(')[0].strip() for l in out.splitlines()[1:6]))
            raw = open(exe, 'rb').read()
            for s in (b'PSListController', b'FNSRootListController',
                      b'readPreferenceValue:', b'setPreferenceValue:specifier:',
                      b'diagnose', b'resetSettings', b'showSponsor', b'joinQQGroup',
                      b'mqqapi://card/show_pslcard', b'SponsorQR.png',
                      b'objc_allocateClassPair'):
                r.check('设置页二进制含 %s' % s.decode(), s in raw)
        else:
            r.check('设置页二进制存在', False)

        qr = os.path.join(bundle, 'SponsorQR.png')
        r.check('赞助收款码打进 bundle',
                os.path.exists(qr) and open(qr, 'rb').read(8) == b'\x89PNG\r\n\x1a\n',
                qr if os.path.exists(qr) else '缺失')

        for n, want_size in (('FengNiaoIcon.png', 29), ('FengNiaoIcon@2x.png', 58),
                             ('FengNiaoIcon@3x.png', 87)):
            p = os.path.join(bundle, n)
            ok = os.path.exists(p)
            if ok:
                dd = open(p, 'rb').read()
                ok = dd[:8] == b'\x89PNG\r\n\x1a\n'
                if ok:
                    w, h = struct.unpack('>II', dd[16:24])
                    ok = (w, h) == (want_size, want_size)
            r.check('图标 %s 尺寸 %d' % (n, want_size), ok)

    # ---------- PreferenceLoader ----------
    pl = find(prefix + 'Library/PreferenceLoader/Preferences/Jibofengniao.plist')
    r.check('PreferenceLoader 入口存在', pl is not None)
    if pl:
        try:
            d = plistlib.load(open(pl, 'rb'))
            e = d.get('entry', {})
            r.check('PreferenceLoader bundle 名一致', e.get('bundle') == 'FengNiaoPrefs',
                    str(e.get('bundle')))
            r.check('PreferenceLoader detail 类一致',
                    e.get('detail') == 'FNSRootListController', str(e.get('detail')))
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