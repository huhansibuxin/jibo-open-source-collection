#!/usr/bin/env python3
"""tests/test_contract.py — 源码级静态契约（离线）

把"这份实现为什么有效"的关键约束固化成可执行检查：
  1) 三层齐全，目标方法名与二进制实证结果一致
  2) 必须 hook 的是 GPS 速度/平均速度出口，不是传感器
  3) 类型编码必须与真实方法匹配（否则运行时会跳过）
  4) 上报拦截只按 apiName 精确命中，不做整段封网
  5) 设置页使用已验证的运行时注册写法（写回 _specifiers ivar + 实现 -bundle）
"""
import os
import plistlib
import re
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


shared = read('src', 'FNSShared.h')
tweak = read('src', 'FNSTweak.m')
net = read('src', 'FNSNet.m')
cfg = read('src', 'FNSConfig.m')
prefs = read('prefs', 'FNSRootListController.m')

# ---------- 功能位 ----------
bits = dict(re.findall(r'(FNS_[A-Z_]+)\s*=\s*1u\s*<<\s*(\d+)', shared))
ck('功能位 5 个', len(bits) == 5, str(sorted(bits)))
ck('FNS_ALL_BITS = 0x1f', '0x1fu' in shared)
vals = [int(v) for v in bits.values()]
ck('位序号不重复', len(set(vals)) == len(vals), str(sorted(vals)))

keymap = dict(re.findall(r'case (FNS_[A-Z_]+):\s*return @"(fns\.\w+)";', cfg))
ck('5 个位都有偏好键', len(keymap) == 5, str(keymap))
rev = dict(re.findall(r'@"(fns\.\w+)":\s*@\(FNS_([A-Z_]+)\)', cfg))
ck('反查映射与正查一致', len(rev) == len(keymap), str(rev))

# ---------- 三层必须齐全 ----------
ck('A 层：hook CLLocation speed', '"CLLocation", "speed"' in tweak)
ck('A 层：hook CLLocation speedAccuracy', '"CLLocation", "speedAccuracy"' in tweak)
ck('A 层：钉住 HBVehicleSpeedDetectionManager 平均速度',
   '"HBVehicleSpeedDetectionManager", "calculationAverageSpeedWithCollectios:"' in tweak)
ck('A 层：钉住 HBTrafficSafetyUtils 平均速度',
   '"HBTrafficSafetyUtils", "calculationAverageSpeedWithCollectios:"' in tweak)

ck('C 层：断开 calculateOverSpeedSignal:',
   '"CVUserSpace", "calculateOverSpeedSignal:"' in tweak)
ck('C 层：断开 addOverSpeedPoint:',
   '"HBTrafficSafetySpeedDetectionHelper", "addOverSpeedPoint:"' in tweak)
ck('C 层：条件筛选返回空',
   '"_filterByConditionsSpeedPoints:overSpeedPointModel:baseRecordTime:"' in tweak)
ck('筛选结果必须是可变数组（不可变数组会被调用方 addObject 打崩）',
   'return [NSMutableArray array];' in tweak)
ck('安装 unrecognized selector 崩溃守卫',
   'doesNotRecognizeSelector:' in tweak and 'fns_dnr' in tweak)
ck('C 层：不弹提示 shouldShowWarningForSpeed:',
   '"HBOverSpeedWarningManager", "shouldShowWarningForSpeed:"' in tweak)
ck('C 层：不触发提示 triggerOverSpeedWarning:',
   '"HBOverSpeedWarningManager", "triggerOverSpeedWarning:"' in tweak)

ck('B 层：存在上报拦截安装函数', 'FNSNetInstall' in net)
ck('B 层：拦截点在上报请求层', '"MtopApiRequest"' in net and '"async"' in net)
ck('B 层：按 apiName 精确命中 iOverSpeed', 'iOverSpeed' in net)
ck('B 层：不整段封网（未命中仍走原实现）',
   'if (fns_is_overspeed_api(api))' in net and 'g_orig_async)(self, _cmd)' in net)

# ---------- 不能靠传感器 ----------
code_only = '\n'.join(l for l in tweak.splitlines() if not l.strip().startswith('//'))
ck('代码没有 import CoreMotion（超速与传感器无关）',
   '#import <CoreMotion' not in code_only and '@import CoreMotion' not in code_only)
ck('注释里说明了为什么不用传感器', '与 CoreMotion 完全无关' in tweak)

# ---------- 类型编码 ----------
rules = re.findall(r'"([^"]+)",\s*(YES|NO),\s*"([^"]+)"', tweak)
ck('规则表解析到条目 >= 9', len(rules) >= 9, 'got %d' % len(rules))
for sel, iscls, t in rules:
    ck('类型编码以合法返回类型开头 (%s)' % sel, t[0] in 'v@dBc', t)

ck('d 型 getter 编码为 d16@0:8', 'd16@0:8' in tweak)
ck('BOOL+double 编码为 B24@0:8d16', 'B24@0:8d16' in tweak)
ck('平均速度类方法为 d24@0:8@16', 'd24@0:8@16' in tweak)

# ---------- 安全属性 ----------
ck('原 IMP 单独保存（不信任返回值）',
   '*(r->origSlot) = method_getImplementation(m);' in tweak)
ck('安装前做类型校验', 'if (!fns_types_match(m, r->types))' in tweak)
ck('状态未变不重装', 'if (g_current[i] == want) continue;' in tweak)
ck('不匹配只计数不猜偏移', 'g_mismatch++' in tweak)
ck('无 trampoline 转发宏', 'GATE_' not in tweak)
ck('B 层有命中计数（诊断用）', 'FNSNetBlockedCount' in net)

# ---------- 注入范围 ----------
filt = plistlib.load(open(os.path.join(ROOT, 'Jibofengniao.plist'), 'rb'))
bundles = filt['Filter']['Bundles']
ck('只注入蜂鸟众包', bundles == ['me.ele.ios.LPDCrowdsourceAppStore'], str(bundles))

# ---------- 设置页 ----------
info = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Info.plist'), 'rb'))
ck('NSPrincipalClass 一致', info['NSPrincipalClass'] == 'FNSRootListController',
   info['NSPrincipalClass'])
ck('运行时注册类', 'objc_allocateClassPair(parent, "FNSRootListController"' in prefs)
ck('实现了 -bundle', '"bundle"' in prefs)
ck('写回真实 _specifiers ivar',
   'class_getInstanceVariable(parent, "_specifiers")' in prefs)
ck('ivar 缺失时回退关联对象', 'objc_setAssociatedObject(self, &g_rows_fallback' in prefs)
ck('不用 performSelector 转发',
   'performSelector:' not in prefs.replace('respondsToSelector:', ''))
ck('不 import Preferences 私有头', 'Preferences/PSListController.h' not in prefs)

m = re.search(r'\{"readPreferenceValue:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', prefs)
ck('readPreferenceValue: 编码为 @@:@', m is not None and m.group(1) == '@@:@',
   m.group(1) if m else 'not found')
m2 = re.search(r'\{"setPreferenceValue:specifier:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', prefs)
ck('setPreferenceValue:specifier: 编码为 v@:@@@',
   m2 is not None and m2.group(1) == 'v@:@@@', m2.group(1) if m2 else 'not found')

# ---------- 设置项 ----------
root = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Root.plist'), 'rb'))
switches = [i for i in root['items'] if i.get('cell') == 'PSSwitchCell']
ck('设置页 7 个开关', len(switches) == 7, str([i.get('key') for i in switches]))
keys = {i['key'] for i in switches}
for want in ('fns.enabled', 'fns.speedZero', 'fns.driftLimit', 'fns.killSignal',
             'fns.killUI', 'fns.blockUpload', 'fns.keepCourse'):
    ck('含开关 %s' % want, want in keys)
ck('所有开关绑定 get/set',
   all(i.get('get') == 'readPreferenceValue:' and
       i.get('set') == 'setPreferenceValue:specifier:' for i in switches))
ck('defaults 域统一',
   all(i.get('defaults') == 'local.jibo.fengniao.overspeed' for i in switches))

actions = {i['action'] for i in root['items'] if i.get('cell') == 'PSButtonCell'}
ck('5 个按钮动作', len(actions) == 5, str(sorted(actions)))
for a, impl in (('diagnose', 'fns_diagnose'), ('about', 'fns_about'),
                ('resetSettings', 'fns_reset'), ('showSponsor', 'fns_sponsor'),
                ('joinQQGroup', 'fns_join_qq')):
    ck('动作 %s 有实现 %s' % (a, impl), '"%s"' % a in prefs and impl in prefs)

# ---------- PreferenceLoader ----------
loader = plistlib.load(open(os.path.join(
    ROOT, 'layout', 'Library', 'PreferenceLoader', 'Preferences',
    'Jibofengniao.plist'), 'rb'))
ck('PreferenceLoader bundle 名一致',
   loader['entry']['bundle'] == 'FengNiaoPrefs', loader['entry']['bundle'])
ck('PreferenceLoader detail 类一致',
   loader['entry']['detail'] == 'FNSRootListController', loader['entry']['detail'])

ck('赞助面板方法已注册', '{"showSponsor",' in prefs)
ck('关闭方法已注册', '{"closeSponsorPanel",' in prefs)
ck('QQ 群深链 uin 正确', 'uin=934601686' in prefs)
p_qr = os.path.join(ROOT, 'prefs', 'Resources', 'SponsorQR.png')
ck('收款码资源存在', os.path.exists(p_qr) and open(p_qr, 'rb').read(8) == b'\x89PNG\r\n\x1a\n')

# ---------- 图标 ----------
for n, want in (('FengNiaoIcon.png', 29), ('FengNiaoIcon@2x.png', 58),
                ('FengNiaoIcon@3x.png', 87)):
    p = os.path.join(ROOT, 'prefs', 'Resources', n)
    ok = os.path.exists(p)
    if ok:
        d = open(p, 'rb').read()
        ok = d[:8] == b'\x89PNG\r\n\x1a\n'
        if ok:
            w, h = struct.unpack('>II', d[16:24])
            ok = (w, h) == (want, want)
    ck('图标 %s 尺寸 %d' % (n, want), ok)

# ---------- 0.1.1 回归项 ----------
mk = read('Makefile')
ck('Makefile 主 dylib 只出 arm64', re.search(r'^ARCHS = arm64$', mk, re.M) is not None)
ck('Makefile 设置页双切片 arm64+arm64e',
   re.search(r'^FengNiaoPrefs_ARCHS = arm64 arm64e$', mk, re.M) is not None)
ck('Makefile 不再按 scheme 切 arm64e 主 dylib', 'ARCHS = arm64e' not in mk)
ck('轮询定时器有静态强引用',
   'static dispatch_source_t g_poll_timer' in tweak and 'g_poll_timer = timer;' in tweak)
net_code = '\n'.join(l for l in net.splitlines() if not l.strip().startswith('//'))
ck('B 层热路径不读 CFPreferences',
   'FNSReadConfig' not in net_code and 'FNSCurrentMask()' in net_code)
ck('B 层掩码来自原子快照', '__atomic_load_n(&g_mask' in tweak)
ck('每轮通知/轮询都刷新报告', 'fns_apply_now();\n    fns_report();' in tweak)
ck('tweak 与设置页共用版本串', '#define FNS_VERSION  @"0.1.7"' in shared)
ck('报告三通道齐全',
   'CFPreferencesSetAppValue' in tweak
   and 'local.jibo.fengniao.overspeed.report-%@.plist' in tweak
   and 'fns-report.plist' in tweak)
ck('写共享文件前先探目录可写', 'isWritableFileAtPath' in tweak)
ck('诊断代码有异常兜底', '@catch (NSException *e)' in tweak)
ck('非法类名不再 addObject:nil', 's ?: @"<non-utf8>"' in tweak)
ck('启动面包屑写入沙盒 Documents', 'fns-boot.txt' in tweak)
ck('报告区分 Self/App 两个进程',
   'SelfReport' in tweak and 'AppReport' in tweak
   and 'FNSReadReportKey(@"SelfReport")' in prefs)
ck('报告带 appVer 与关联类', 'appVer' in tweak and 'SpeedDetection' in tweak)

# ---------- 图标交付物 ----------
icon_dir = os.path.join(ROOT, 'icon')
same = True
for n, _ in (('FengNiaoIcon.png', 29), ('FengNiaoIcon@2x.png', 58),
             ('FengNiaoIcon@3x.png', 87)):
    a = os.path.join(ROOT, 'prefs', 'Resources', n)
    b = os.path.join(icon_dir, n)
    if not (os.path.exists(a) and os.path.exists(b)) or open(a, 'rb').read() != open(b, 'rb').read():
        same = False
ck('打包图标与 icon/ 交付物字节一致', same)
ck('图标 SVG 源在库', os.path.exists(os.path.join(icon_dir, 'FengNiaoIcon.svg')))
ck('图标 SHA256SUMS 在库', os.path.exists(os.path.join(icon_dir, 'SHA256SUMS')))
ck('resources.py 不再自绘（采用交付物）', 'def draw(' not in read('resources.py') and 'icon' in read('resources.py'))

print('\n%d checks, %d failed' % (checks, len(fails)))
if fails:
    print('FAILED: ' + ', '.join(fails))
    sys.exit(1)
print('ALL CONTRACT CHECKS PASSED')