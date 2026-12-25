#!/usr/bin/env python3
"""tests/test_contract.py — 源码级静态契约（离线）

把"这份实现为什么有效"的关键约束固化成可执行检查：
  1) 偏好域 / 版本 / 通知名与 control、设置页一致
  2) 主 dylib 只编 arm64，设置页双切片 arm64+arm64e
  3) SB 侧不使用 ObjC block（动画走 CAAnimation，延迟移除走 dispatch_after_f）
  4) 设置页使用已验证的运行时注册写法（写回 _specifiers ivar + 实现 -bundle）
  5) Root.plist 开关 / 滑块 / 按钮动作齐全，defaults 域统一并绑定 get/set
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


shared = read('src', 'JBTShared.h')
cfg = read('src', 'JBTConfig.m')
tweak = read('src', 'JBTTrailTweak.m')
prefs = read('prefs', 'JBTTrailPrefsController.m')
mk = read('Makefile')

# ---------- 域 / 版本 ----------
ck('版本串 0.1.0', '#define JBT_VERSION  @"0.1.0"' in shared)
ck('偏好域 local.jibo.trail', '#define JBT_DOMAIN   "local.jibo.trail"' in shared)
ck('通知名 local.jibo.trail/changed', '#define JBT_CHANGED  "local.jibo.trail/changed"' in shared)

# ---------- 架构策略 ----------
ck('Makefile 主 dylib 只出 arm64', re.search(r'^ARCHS = arm64$', mk, re.M) is not None)
ck('Makefile 设置页双切片 arm64+arm64e',
   re.search(r'^JiboTrailPrefs_ARCHS = arm64 arm64e$', mk, re.M) is not None)
ck('Makefile 不按 scheme 切 arm64e 主 dylib', 'ARCHS = arm64e' not in mk)

# ---------- SB 侧实现约束 ----------
ck('hook UIApplication sendEvent:', '"sendEvent:"' in tweak)
ck('用 method_setImplementation 替换', 'method_setImplementation' in tweak)
ck('SB 侧无 UIView block 动画', 'UIView animateWith' not in tweak)
ck('SB 侧无 ObjC block 起始 ^{', '^{' not in tweak)
ck('延迟移除走 dispatch_after_f', 'dispatch_after_f' in tweak)
ck('selector 走 sel_registerName', 'sel_registerName' in tweak)
ck('CFString 由 C 字符串创建', 'CFStringCreateWithCString' in tweak)
ck('CFString 创建后释放', 'CFRelease(note)' in tweak)

# ---------- 配置字段 ----------
for field in ('enabled', 'trackEffect', 'fillHex', 'strokeHex',
              'opacity', 'fillSize', 'strokeWidth', 'cornerRadius', 'animDuration', 'liftScale'):
    ck('配置含字段 %s' % field, field in cfg)
ck('圆角半径有 finite/负值兜底', 'isfinite(radius)' in tweak)
ck('圆角 clamp 到短边一半', 'MIN(radius, size / 2.0)' in tweak)

# ---------- 设置页运行时注册 ----------
ck('运行时注册类', 'objc_allocateClassPair(parent, "JBTTrailPrefsController"' in prefs)
ck('实现了 -bundle', '"bundle"' in prefs)
ck('写回真实 _specifiers ivar', 'class_getInstanceVariable(parent, "_specifiers")' in prefs)
ck('ivar 缺失时回退关联对象', 'objc_setAssociatedObject(self, &g_rows_fallback' in prefs)
ck('不用 performSelector 转发', 'performSelector:' not in prefs.replace('respondsToSelector:', ''))
ck('不 import Preferences 私有头', 'Preferences/PSListController.h' not in prefs)

m = re.search(r'\{"readPreferenceValue:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', prefs)
ck('readPreferenceValue: 编码为 @@:@', m is not None and m.group(1) == '@@:@',
   m.group(1) if m else 'not found')
m2 = re.search(r'\{"setPreferenceValue:specifier:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', prefs)
ck('setPreferenceValue:specifier: 编码为 v@:@@@',
   m2 is not None and m2.group(1) == 'v@:@@@', m2.group(1) if m2 else 'not found')

# ---------- Root.plist ----------
root = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Root.plist'), 'rb'))
switches = [i for i in root['items'] if i.get('cell') == 'PSSwitchCell']
sliders = [i for i in root['items'] if i.get('cell') == 'PSSliderCell']
buttons = [i for i in root['items'] if i.get('cell') == 'PSButtonCell']

s_keys = {i['key'] for i in switches}
l_keys = {i['key'] for i in sliders}
for want in ('enabled', 'trackEffect'):
    ck('含开关 %s' % want, want in s_keys)
for want in ('opacity', 'fillSize', 'strokeWidth', 'cornerRadius', 'animDuration', 'liftScale'):
    ck('含滑块 %s' % want, want in l_keys)
actions = {i['action'] for i in buttons}
for want in ('pickFillColor', 'pickStrokeColor', 'resetSettings', 'about',
             'showSponsor', 'joinQQGroup'):
    ck('含按钮动作 %s' % want, want in actions)

ck('所有开关/滑块绑定 get/set',
   all(i.get('get') == 'readPreferenceValue:' and
       i.get('set') == 'setPreferenceValue:specifier:' for i in switches + sliders))
ck('defaults 域统一',
   all(i.get('defaults') == 'local.jibo.trail' for i in switches + sliders))

# ---------- Info.plist / Loader ----------
info = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Info.plist'), 'rb'))
ck('NSPrincipalClass 一致', info['NSPrincipalClass'] == 'JBTTrailPrefsController',
   info['NSPrincipalClass'])
ck('CFBundleExecutable 一致', info['CFBundleExecutable'] == 'JiboTrailPrefs')

loader = plistlib.load(open(os.path.join(
    ROOT, 'layout', 'Library', 'PreferenceLoader', 'Preferences', 'JiboTrail.plist'), 'rb'))
ck('PreferenceLoader bundle 名一致', loader['entry']['bundle'] == 'JiboTrailPrefs',
   loader['entry']['bundle'])
ck('PreferenceLoader detail 类一致', loader['entry']['detail'] == 'JBTTrailPrefsController',
   loader['entry']['detail'])
ck('PreferenceLoader isController 为真', loader['entry']['isController'] is True)

# ---------- 图标 ----------
for n, want in (('JiboTrailIcon.png', 29), ('JiboTrailIcon@2x.png', 58),
                ('JiboTrailIcon@3x.png', 87)):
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
