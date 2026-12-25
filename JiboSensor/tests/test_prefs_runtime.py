#!/usr/bin/env python3
"""tests/test_prefs_runtime.py — 设置页行为静态审查（离线）

空白页的根因是"表格行数来自 PSListController 缓存的 _specifiers ivar，
只覆盖 -specifiers 而不写回 ivar 就会一行都不显示"。这里把这条约束
固化成可执行的检查，避免以后改动又退回空白页。
"""
import os
import plistlib
import re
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


src = open(os.path.join(ROOT, 'prefs', 'SSRootListController.m'), encoding='utf-8').read()

# ---------- bundle ----------
ck('实现 -bundle（Preferences 用它定位 Root.plist）',
   re.search(r'static NSBundle \*ss_bundle\(', src) is not None)
ck('注册了 bundle 方法', '"bundle"' in src)
ck('g_panel 由 dladdr 推导（不依赖 bundleForClass:）',
   'dladdr((void *)&ss_register_prefs_page' in src)

# ---------- specifiers 写回 ----------
ck('实现 -specifiers', re.search(r'static NSArray \*ss_specifiers\(', src) is not None)
ck('从真实 ivar 读', 'object_getIvar(self, g_rows)' in src)
ck('写回真实 ivar', 'object_setIvarWithStrongDefault(self, g_rows, items)' in src)
ck('ivar 用 class_getInstanceVariable 解析',
   'class_getInstanceVariable(parent, "_specifiers")' in src)
ck('ivar 缺失时回退关联对象', 'objc_setAssociatedObject(self, &g_rows_fallback' in src)
ck('只在取到内容时才写回（空数组不覆盖）', 'if (items.count > 0) {' in src)

# ---------- 类型编码 ----------
m = re.search(r'\{"readPreferenceValue:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', src)
# id 返回(@) + self(@) + _cmd(:) + id 参数(@) = "@@:@"
ck('readPreferenceValue: 编码为 @@:@（id 返回 + self + _cmd + id 参数）',
   m is not None and m.group(1) == '@@:@', m.group(1) if m else 'not found')

m2 = re.search(r'\{"setPreferenceValue:specifier:",\s*\(IMP\)\w+,\s*"([^"]*)"\s*\}', src)
ck('setPreferenceValue:specifier: 编码为 v@:@@@',
   m2 is not None and m2.group(1) == 'v@:@@@', m2.group(1) if m2 else 'not found')

ck('viewWillAppear 用真实方法的类型编码（不硬编码 B/c）',
   'method_getTypeEncoding(vwa)' in src)

# ---------- 动作方法齐全 ----------
root = plistlib.load(open(os.path.join(ROOT, 'prefs', 'Resources', 'Root.plist'), 'rb'))
actions = {i['action'] for i in root['items'] if i.get('cell') == 'PSButtonCell'}
ck('Root.plist 有 5 个按钮动作', len(actions) == 5, str(sorted(actions)))
IMPL_NAMES = {'diagnose': 'ss_diagnose', 'about': 'ss_about',
              'resetSettings': 'ss_reset',
              'pickApps': 'ss_pick_apps', 'appsSummary': 'ss_apps_summary'}
for a in actions:
    impl = IMPL_NAMES.get(a)
    ck('动作 %s 在控制器中已注册' % a,
       impl is not None and ('"%s"' % a) in src and impl in src,
       'impl=%s' % impl)

# ---------- 读写方法的实现要点 ----------
ck('setPreferenceValue 做写后读回校验', 'id back = ss_read_pref(self, _cmd, specifier);' in src)
ck('校验失败会提示而不是静默', 'ss_fail' in src and '未能确认保存' in src)
ck('读取直接来自 CFPreferences（与 tweak 同源）', 'SSReadConfig()' in src)
ck('未使用 NSUserDefaults（跨进程不可靠）', 'NSUserDefaults' not in src)

# ---------- 防止常见退化 ----------
code_lines = [l for l in src.splitlines() if not l.strip().startswith('//')]
ck('没有静态 @interface PSListController 假声明',
   not any('@interface PSListController' in l for l in code_lines))
ck('没有访问未声明父类 ivar（->_specifiers 直接引用）',
   '->_specifiers' not in src)
ck('不 import Preferences 私有头（避免链接失败）',
   'Preferences/PSListController.h' not in src)
ck('没有 performSelector（ARC 下 -Werror 会失败）',
   'performSelector' not in src)

print('\n%d checks, %d failed' % (checks, len(fails)))
if fails:
    print('FAILED: ' + ', '.join(fails))
    sys.exit(1)
print('ALL PREFS RUNTIME CHECKS PASSED')