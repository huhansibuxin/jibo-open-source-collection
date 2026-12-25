#!/usr/bin/env python3
"""tests/test_contract.py — 源码级静态契约测试（离线，不需要 SDK）"""
import os
import re
import plistlib
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
fails = []
checks = 0


def ck(name, ok, detail=''):
    global checks
    checks += 1
    print(('PASS  ' if ok else 'FAIL  ') + name + (('  | ' + detail) if detail else ''))
    if not ok:
        fails.append(name)


def read(*p):
    with open(os.path.join(ROOT, *p), encoding='utf-8') as f:
        return f.read()


# ---------- 位定义 ----------
shared = read('src', 'SSShared.h')
bits = dict(re.findall(r'(SS_[A-Z]+)\s*=\s*1u\s*<<\s*(\d+)', shared))
ck('位掩码含 7 个传感器', len(bits) == 7, str(sorted(bits)))
ck('SS_ALL_BITS = 0x7f', '0x7fu' in shared)
vals = [int(v) for v in bits.values()]
ck('位序号互不重复', len(set(vals)) == len(vals), str(sorted(vals)))

# ---------- Hook 表 ----------
tweak = read('src', 'SSTweak.m')
specs = re.findall(
    r'\{"([A-Za-z]+)"\s*,\s*"([^"]+)"\s*,\s*(YES|NO)\s*,\s*(R_[A-Z0-9]+)\s*,\s*(\d)\s*,'
    r'\s*\{([^}]*)\}\s*,\s*(SS_[A-Z]+)\s*,\s*\(IMP\)([A-Za-z0-9_]+)\}', tweak)
ck('解析到 Hook 条目 >= 50', len(specs) >= 50, 'got %d' % len(specs))

defined_bits = set(bits)
bad_bit = [s for s in specs if s[6] not in defined_bits]
ck('所有 Spec 的 bit 均已定义', not bad_bit, str(bad_bit[:3]))

bad_sel = []
for cls, sel, clsMethod, ret, nargs, args, bit, imp in specs:
    if sel.count(':') != int(nargs):
        bad_sel.append((sel, sel.count(':'), nargs))
ck('选择子冒号数 == 参数个数', not bad_sel, str(bad_sel[:5]))

ck('args 占位形态合法',
   all(a.strip() == '0' or a.strip().startswith('"') for _, _, _, _, _, a, _, _ in specs))

need = ['isGyroAvailable', 'isGyroActive', 'gyroData',
        'startGyroUpdatesToQueue:withHandler:', 'stopGyroUpdates',
        'isDeviceMotionAvailable', 'deviceMotion',
        'startDeviceMotionUpdatesUsingReferenceFrame:toQueue:withHandler:',
        'availableAttitudeReferenceFrames', 'isAccelerometerAvailable',
        'isMagnetometerAvailable']
sels = {s[1] for s in specs}
missing = [n for n in need if n not in sels]
ck('关键 selector 全部覆盖', not missing, str(missing))

cls_methods = [(s[0], s[1]) for s in specs if s[2] == 'YES']
ck('类方法数量合理（4~8）', 4 <= len(cls_methods) <= 8, str(cls_methods))

# ---------- 偏好键 ----------
cfg = read('src', 'SSConfig.m')
keymap = dict(re.findall(r'case (SS_[A-Z]+):\s*return @"([a-z.]+)";', cfg))
ck('7 个位都有偏好键', len(keymap) == 7, str(keymap))
rev = dict(re.findall(r'@"([a-z.]+)":\s*@\(SS_([A-Z]+)\)', cfg))
ck('反查映射与正查一致', len(rev) == len(keymap), str(rev))

root = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Root.plist'), 'rb'))
switch_keys = [i['key'] for i in root['items']
               if i.get('cell') == 'PSSwitchCell' and 'key' in i]
ck('设置页开关 10 个', len(switch_keys) == 10, str(switch_keys))
for k in switch_keys:
    if k in ('ss.enabled', 'ss.springboard', 'ss.appsOnly'):
        continue
    ck('设置页键 %s 在代码中可达' % k, k in keymap.values())
ck('白名单开关由 SSReadConfig 提供', 'c.appsOnly = ss_read_bool("ss.appsOnly"' in cfg)

for b, k in keymap.items():
    ck('位 %s 对应开关 %s 存在' % (b, k), k in switch_keys)

ck('所有 defaults 域统一',
   all(i.get('defaults') == 'local.jibo.sensor'
       for i in root['items'] if 'defaults' in i))

# ---------- 过滤 plist ----------
filt = plistlib.load(open(os.path.join(ROOT, 'JiboSensor.plist'), 'rb'))
bundles = filt['Filter']['Bundles']
ck('过滤含 com.apple.UIKit', 'com.apple.UIKit' in bundles, str(bundles))
ck('过滤含 com.apple.springboard', 'com.apple.springboard' in bundles)

# ---------- 危险写法 ----------
danger = []
for pat in (r'0x1[0-9a-fA-F]{6,}', r'base\s*\+\s*0x'):
    if re.search(pat, tweak):
        danger.append(pat)
ck('无硬编码偏移基线', not danger, str(danger))

# ---------- 关键安全属性 ----------
ck('存在签名校验函数 s_sig_ok', 'static BOOL s_sig_ok(' in tweak)
ck('安装前调用校验', 'if (!s_sig_ok(m, s)) { g_mismatch++; continue; }' in tweak)
ck('原 IMP 单独保存', 'g_slots[i].orig = method_getImplementation(m);' in tweak)
ck('状态未变不重装', 'if (sl->current == want) continue;' in tweak)
ck('SpringBoard 受独立开关控制',
   'return c.springboard ? c.mask : 0;' in tweak)
ck('普通 App 受白名单控制', 'if (!SSProcessAllowed()) return 0;' in tweak)
ck('配置层有白名单开关 ss.appsOnly', 'ss.appsOnly' in cfg)
ck('白名单按 bundle id 精确匹配',
   'return bid != nil && [apps containsObject:bid];' in cfg)
ck('白名单为空时不生效（fail-safe）',
   'if (apps.count == 0) return NO;' in cfg)
ck('无转发 trampoline 宏残留', 'DEF_GATE_' not in tweak)

# ---------- 设置页类名一致 ----------
info = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Info.plist'), 'rb'))
prefs_m = read('prefs', 'SSRootListController.m')
ck('NSPrincipalClass 与实现类一致',
   info['NSPrincipalClass'] == 'SSRootListController', info['NSPrincipalClass'])

# 改成运行时注册后，不再有静态 @implementation，改为校验真实注册代码
ck('运行时注册了 SSRootListController',
   'objc_allocateClassPair(parent, "SSRootListController"' in prefs_m)
ck('注册了 specifiers 方法', '"specifiers"' in prefs_m)
ck('实现了 bundle 方法（定位 Root.plist 的关键）', '"bundle"' in prefs_m)
ck('写回真实 _specifiers ivar',
   'class_getInstanceVariable(parent, "_specifiers")' in prefs_m)
ck('ivar 读不到时回退关联对象',
   'objc_setAssociatedObject(self, &g_rows_fallback' in prefs_m)
ck('动作方法与 Root.plist 一致',
   all(('"%s"' % a) in prefs_m for a in ('diagnose', 'about', 'resetSettings')))

picker_m = read('prefs', 'SSAppPicker.m')
ck('应用选择器页已注册', 'SSAppPickerController' in picker_m)
ck('选择器写回白名单', 'SSWriteAppList(apps)' in picker_m)
ck('设置页能唤起选择器', 'NSClassFromString(@"SSAppPickerController")' in prefs_m)

loader = plistlib.load(open(os.path.join(ROOT, 'layout', 'Library', 'PreferenceLoader',
                                         'Preferences', 'JiboSensor.plist'), 'rb'))
ck('PreferenceLoader detail 一致',
   loader['entry']['detail'] == 'SSRootListController', loader['entry']['detail'])
ck('PreferenceLoader bundle 名一致', loader['entry']['bundle'] == 'JBSensorPrefs')

# ---------- 图标 ----------
for n, want in (('JiboSensorIcon.png', 29), ('JiboSensorIcon@2x.png', 58),
                ('JiboSensorIcon@3x.png', 87)):
    p = os.path.join(ROOT, 'prefs', 'Resources', n)
    ok = os.path.exists(p)
    if ok:
        d = open(p, 'rb').read()
        ok = d[:8] == b'\x89PNG\r\n\x1a\n'
        if ok:
            w, h = struct.unpack('>II', d[16:24])
            ok = (w, h) == (want, want)
    ck('图标 %s 尺寸 %d' % (n, want), ok)

print('\n%d checks, %d failed' % (checks, len(fails)))
if fails:
    print('FAILED: ' + ', '.join(fails))
    sys.exit(1)
print('ALL CONTRACT CHECKS PASSED')