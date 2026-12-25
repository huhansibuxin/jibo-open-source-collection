#!/usr/bin/env python3
"""tests/test_whitelist.py — 应用白名单逻辑的静态契约

白名单是本插件的核心安全门：如果判定反了，会导致
  * 应该被屏蔽的 App 没屏蔽（用户没得到效果），或
  * 所有 App 都被屏蔽（"只对选中生效"变成"对全部生效"，用户被误伤）。
因此把判定的真值表固化成可执行检查。

语义（与 SSConfig.m 实现一一对应）：
  appsOnly = NO                    -> 全部生效（返回 YES）
  appsOnly = YES, 名单为空          -> 不生效（返回 NO，安全侧）
  appsOnly = YES, 当前 App 在名单  -> 生效（YES）
  appsOnly = YES, 当前 App 不在名单 -> 不生效（NO）
"""
import os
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


cfg = open(os.path.join(ROOT, 'src', 'SSConfig.m'), encoding='utf-8').read()
tweak = open(os.path.join(ROOT, 'src', 'SSTweak.m'), encoding='utf-8').read()

# ---------- 真值表在源码里能一一对上 ----------
m = re.search(r'BOOL SSProcessAllowed\(void\) \{(.*?)\n\}', cfg, re.S)
ck('存在 SSProcessAllowed 实现', m is not None)
body = m.group(1) if m else ''

ck('appsOnly 关闭时直接放行',
   re.search(r'if \(!SSReadConfig\(\)\.appsOnly\) return YES;', body) is not None)
ck('名单为空时不生效（安全侧）',
   re.search(r'if \(apps\.count == 0\) return NO;', body) is not None)
ck('按 bundle id 精确匹配',
   re.search(r'return bid != nil && \[apps containsObject:bid\];', body) is not None)

# ---------- 调用点 ----------
ck('tweak 侧对普通 App 调用白名单判定',
   'if (!SSProcessAllowed()) return 0;' in tweak)
ck('SpringBoard 走独立开关，不受白名单影响',
   'return c.springboard ? c.mask : 0;' in tweak)
ck('白名单判定在有效掩码计算里（每次应用时重算）',
   re.search(r'static uint32_t s_effective_mask\(void\) \{.*SSProcessAllowed', tweak, re.S) is not None)

# ---------- 存储 ----------
ck('名单键为 ss.apps', 'CFSTR("ss.apps")' in cfg)
ck('写入前去重并丢弃非法项',
   'if (![item isKindOfClass:NSString.class] || [item length] == 0) continue;' in cfg)
ck('写入后同步偏好', 'return CFPreferencesAppSynchronize(CFSTR(SS_DOMAIN));' in cfg)
ck('读取时过滤空串', '[clean addObject:item];' in cfg)

# ---------- 进程标识 ----------
ck('bundle id 取自 mainBundle', '[NSBundle mainBundle].bundleIdentifier' in cfg)
ck('取不到时回退进程名', '[[NSProcessInfo processInfo] processName]' in cfg)
ck('进程标识做过缓存（避免每次调用查 bundle）',
   'static NSString *cached;' in cfg and 'dispatch_once' in cfg)

# ---------- 设置页联动 ----------
picker = open(os.path.join(ROOT, 'prefs', 'SSAppPicker.m'), encoding='utf-8').read()
ck('选择器保存后广播变更', 'SSWriteAppList(apps)' in picker and 'SSNotifyChange()' in picker)
ck('选择器展示当前已选（读同一份名单）',
   '[NSMutableSet setWithArray:SSReadAppList()]' in picker)
ck('选择器只在有改动时显示保存按钮',
   'BOOL changed = ![_picked isEqualToSet:_baseline];' in picker)
ck('失败时明确提示，不静默',
   '偏好未能同步' in picker)
ck('枚举失败时提示而非假装成功',
   '未能枚举到已安装应用' in picker)

root = open(os.path.join(ROOT, 'prefs', 'Resources', 'Root.plist'), encoding='utf-8').read()
ck('设置页有 appsOnly 开关', 'ss.appsOnly' in root)
ck('设置页有进入选择器的按钮', '<string>pickApps</string>' in root)

print('\n%d checks, %d failed' % (checks, len(fails)))
if fails:
    print('FAILED: ' + ', '.join(fails))
    sys.exit(1)
print('ALL WHITELIST CHECKS PASSED')