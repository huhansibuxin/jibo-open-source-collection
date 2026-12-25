#!/usr/bin/env python3
"""设置项契约检查。

这套检查专门抓 0.8.9 那个 bug 类：
  Root.plist 里写着 default=True，看起来"默认开启"，
  但偏好域里根本没有这个键，CFPreferencesGetAppBooleanValue 返回 NO，
  于是功能实际是关的 —— 只有本机能用，新装机器全废。

规则：
  1) Root.plist 里每个 switch 的 key 都必须在 JBSQuickSeedDefaults() 里有种子
  2) 种子的布尔值必须和 Root.plist 的 default 一致
  3) 每个 PSButtonCell 的 action 必须在 Prefs.m 里有对应方法
  4) 每个声明的 key 在 Root.plist 里不能重复出现
  5) 所有 cell 的 defaults 域必须一致，写错域名 = 设置存了但插件读不到
"""
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = ROOT / 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle/Root.plist'
COMMON = ROOT / 'Sources/JBSCommon.m'
PREFS = ROOT / 'Prefs/Prefs.m'
DOMAIN = 'com.jiboteng.quick'

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def main():
    _update_notes_once()
    if not BUNDLE.exists():
        print(f'SKIP: {BUNDLE} not generated yet (run generate_metadata.py first)')
        return 0

    root = plistlib.loads(BUNDLE.read_bytes())
    items = root['items']
    common_src = COMMON.read_text()
    prefs_src = PREFS.read_text()

    # 解析 JBSQuickSeedDefaults() 里的 seeds 表
    m = re.search(r'seeds\[\]\s*=\s*\{(.*?)\n\s*\};', common_src, re.S)
    check(m is not None, 'cannot locate seeds[] table in JBSCommon.m')
    seeds = {}
    if m:
        for km in re.finditer(r'\{"(\w+)",\s*([^}]+)\}', m.group(1)):
            key, val = km.group(1), km.group(2).strip()
            if val.startswith('@YES'):
                seeds[key] = True
            elif val.startswith('@NO'):
                seeds[key] = False
            else:
                vm = re.match(r'@\(?(-?\d+(?:\.\d+)?)\)?$', val)
                seeds[key] = float(vm.group(1)) if vm else None

    check(len(seeds) >= 10, f'seed table too small: {len(seeds)}')

    # ---- 1/2/4: switch 与种子对照
    seen_keys = {}
    for it in items:
        if it.get('cell') != 'PSSwitchCell':
            continue
        key = it.get('key')
        check(bool(key), 'switch cell without key')
        if not key:
            continue
        check(key not in seen_keys, f'duplicate key in Root.plist: {key}')
        seen_keys[key] = it.get('default')
        check(key in seeds, f'Root.plist key "{key}" has NO seed in JBSQuickSeedDefaults — '
                            f'default in plist is display-only, runtime will read NO/0')

        plist_default = it.get('default')
        if key in seeds and isinstance(seeds[key], bool) and isinstance(plist_default, bool):
            check(seeds[key] == plist_default,
                  f'default mismatch for {key}: plist={plist_default} seed={seeds[key]} '
                  f'(plist is display-only; seed is what the runtime actually sees)')

        check(it.get('defaults', DOMAIN) == DOMAIN,
              f'{key} defaults domain is {it.get("defaults")!r}, expected {DOMAIN}')

    # ---- 3: 按钮 action 必须在 Prefs.m 里有实现
    for it in items:
        if it.get('cell') != 'PSButtonCell':
            continue
        action = it.get('action')
        check(bool(action), f'button "{it.get("label")}" without action')
        if not action:
            continue
        # 实现允许两种写法：原名，或带 jbsImpl_ 前缀（历史上为避开
        # Preferences 的同名 selector 才加的，别把前缀当成"没实现"）。
        pat = re.compile(r'-\s*\(\s*void\s*\)\s*(?:jbsImpl_)?' + re.escape(action)
                         + r'\s*:\s*\(\s*id\s*\)')
        check(pat.search(prefs_src) is not None,
              f'button action "{action}" has no "- (void){action}:(id)" in Prefs.m '
              f'— tapping it will do nothing')

    # ---- 滑块也要检查 min<max 和默认值在区间内
    for it in items:
        if it.get('cell') != 'PSSliderCell':
            continue
        key = it.get('key')
        lo, hi, dv = it.get('min'), it.get('max'), it.get('default')
        check(isinstance(lo, (int, float)) and isinstance(hi, (int, float)),
              f'slider {key} missing min/max')
        if isinstance(lo, (int, float)) and isinstance(hi, (int, float)):
            check(lo < hi, f'slider {key} has min>=max ({lo}..{hi})')
            check(isinstance(dv, (int, float)) and lo <= dv <= hi,
                  f'slider {key} default {dv} outside [{lo},{hi}]')
            check(key in seeds, f'slider {key} has no seed — '
                                f'first launch will read 0 which is outside [{lo},{hi}]')

    # ---- 5: 全表域名一致
    for it in items:
        if 'defaults' in it:
            check(it['defaults'] == DOMAIN,
                  f'{it.get("key") or it.get("label")} uses domain {it["defaults"]!r}')

    # ---- PostNotification 必须和 JBSCommon.m 里的实际通知名一致
    notify_src = re.search(r'kJBSQuickPrefsChanged\s*=\s*@"([^"]+)"', common_src)
    check(notify_src is not None, 'cannot find kJBSQuickPrefsChanged in JBSCommon.m')
    if notify_src:
        actual = notify_src.group(1)
        for it in items:
            if 'PostNotification' in it:
                check(it['PostNotification'] == actual,
                      f'PostNotification mismatch: plist={it["PostNotification"]!r} '
                      f'code={actual!r} — settings changes would not reach SpringBoard')

    print(f'prefs contract: checks={checks} failures={len(fails)}')
    for f in fails:
        print('  FAIL:', f)
    return 1 if fails else 0

def _update_notes_once():
    """更新说明弹窗必须"先记 LastSeenVersion 再弹"，否则用户点卡片外面关掉时
    每次进设置页都会重弹同一版内容。"""
    src = PREFS.read_text(encoding="utf-8")
    i = src.find("- (void)jbsAutoShowUpdateNotes {")
    body = src[i:i + 2600]
    a = body.find('JBSPrefStore(@"LastSeenVersion"')
    b = body.find("JBSShowCard(")
    check(a > 0 and b > 0 and a < b,
          "jbsAutoShowUpdateNotes must store LastSeenVersion before showing the card, "
          "so dismissing by tapping outside still counts as read")
    check("CFPreferencesAppSynchronize" in body,
          "update-notes flow must synchronize prefs after storing LastSeenVersion")


if __name__ == '__main__':
    sys.exit(main())