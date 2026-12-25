#!/usr/bin/env python3
"""静态契约检查：源码里出现的每个私有类名/选择器，都必须有防御性判空。

越狱插件最常见的崩溃不是"逻辑错"，而是"我以为这个类存在"。
iOS 小版本更新会把私有类改名或删掉，直接 objc_msgSend 就是 EXC_BAD_ACCESS。
本测试扫描源码，凡是 objc_getClass("X") 之后立刻发消息的地方，
断言有对应的 respondsToSelector: 或判空 —— 没有就报出来。

另外检查几件具体的事：
  1) 所有窗口都必须 initWithWindowScene:（iOS 13+ 只给 frame 的窗口永不上屏）
  2) 短柄/环窗口的 hidden 必须被真正设置过
  3) updateSettingsWithBlock: 这种跨进程改别人 scene 的调用不能出现在本项目
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / 'Sources'

fails = []
checks = 0


def check(cond, msg):
    global checks
    checks += 1
    if not cond:
        fails.append(msg)


def strip_comments(src):
    """去掉 // 与 /* */ 注释，保留字符串字面量。

    为什么必须去注释：切片后判「哪一行在前」时，注释里提到的
    "pb.string" 会被当成真实读取点。本次真实翻车 —— 方法体里的注释
    写着「这个检查必须排在 pb.string 之前」，它的偏移比真正的过滤代码更靠前，
    CI 上稳定误报，而源码顺序其实是对的。
    顺序：先把字符串替换成占位符（避免里面的 // 被当注释），再删块注释、行注释。
    """
    s = re.sub(r'"(?:[^"\\\n]|\\.)*"', '""', src)
    s = re.sub(r'/\*.*?\*/', '', s, flags=re.S)
    s = re.sub(r'//[^\n]*', '', s)
    return s


def main():
    files = sorted(SRC.glob('*.m'))
    check(len(files) >= 6, f'expected >=6 sources, found {len(files)}')

    for f in files:
        raw = f.read_text()

        # ---- 1) objc_getClass 之后必须有防御
        for m in re.finditer(r'objc_getClass\("(\w+)"\)', raw):
            cls = m.group(1)
            tail = raw[m.end():m.end() + 900]
            guarded = ('if (!cls)' in tail or 'if (cls)' in tail
                       or '? cls' in tail or 'cls ?' in tail
                       or 'if (shared' in tail or 'if (d)' in tail
                       or '&& [shared respondsToSelector' in tail
                       or '&& [' in tail)
            check(guarded,
                  f'{f.name}: objc_getClass("{cls}") is used without a nil guard — '
                  f'a missing private class would crash on this line')

        # ---- 2) respondsToSelector 必须先于调用（有 @try 的也算合格）
        for m in re.finditer(r'Class (\w+) = objc_getClass\("(\w+)"\)', raw):
            name = m.group(1)
            tail = raw[m.end():m.end() + 1200]
            check(('respondsToSelector' in tail) or ('@try' in tail),
                  f'{f.name}: class {name} is used but never checked with '
                  f'respondsToSelector: nor wrapped in @try')

    # ---- 3) 窗口必须带 scene
    ctrl = (SRC / 'JBSQuickController.m')
    check(ctrl.exists(), 'JBSQuickController.m missing')
    if ctrl.exists():
        c = ctrl.read_text()
        check('initWithWindowScene:' in c,
              'JBSQuickController must create windows with initWithWindowScene:')
        check('initWithFrame:CGRectMake(0,0,56,140)' not in c.replace(' ', ''),
              'found a frame-only window creation (would never appear on iOS 13+)')

        for m in re.finditer(r'initWithWindowScene:', c):
            tail = c[m.end():m.end() + 700]
            check('.hidden = NO' in tail or 'hidden = NO' in tail,
                  'a window is created without ever setting hidden = NO — '
                  'it would be created but never shown')

        # ---- 5) 短柄窗口的 hitTest 必须让背景穿透
        check('hitTest:(CGPoint)point withEvent:' in c,
              'JBSHandleWindow must override hitTest:withEvent: to let background taps through')
        tail = c[c.find('hitTest:(CGPoint)point withEvent:'):][:900]
        check('return nil' in tail,
              'hitTest: override must return nil for non-handle areas (background passthrough)')

    # ---- 4) 禁止跨进程改别人 scene
    forbidden = ['updateSettingsWithBlock:', 'RBSAssertion', 'setPaneFrame:',
                 'reassertForeground', 'applyFrame:toScene:']
    for f in files:
        raw = f.read_text()
        for token in forbidden:
            check(token not in raw,
                  f'{f.name} contains "{token}" — that path mutated other apps\' '
                  f'scenes from SpringBoard and crashed the desktop (0.9.0 post-mortem)')

    # ---- 6) 每次 CFPreferences 读取都要有 fallback
    common = (SRC / 'JBSCommon.m')
    check(common.exists(), 'JBSCommon.m missing')
    if common.exists():
        cs = common.read_text()
        check('JBSQuickSeedDefaults' in cs, 'seed function missing')
        check('CFPreferencesAppSynchronize' in cs,
              'seeding must synchronize, otherwise the write may not be visible immediately')

    # ---- 7/8) 剪贴板：轮询与敏感过滤顺序（都要在去注释后的文本上判）
    clip = (SRC / 'JBSClipStore.m')
    check(clip.exists(), 'JBSClipStore.m missing')
    if clip.exists():
        cl = strip_comments(clip.read_text())

        poll = cl[cl.find('- (void)poll'):][:900]
        check('changeCount' in poll, 'poll must use changeCount to detect changes')
        # 关键：必须是"比较之后提前返回"，只出现 changeCount 不算数。
        check(re.search(r'if\s*\(\s*\w+\s*==\s*self\.lastChangeCount\s*\)\s*return', poll) is not None,
              'poll must compare changeCount and return early; without the comparison it '
              'reads pasteboard contents on every tick and triggers the system paste prompt')
        idx_cc = poll.find('changeCount')
        idx_str = poll.find('.string')
        check(idx_str == -1 or idx_cc < idx_str,
              'poll reads pasteboard contents BEFORE checking changeCount — '
              'that would trigger the system paste prompt on every tick')

        # 定位基准必须是方法体的开括号，而不是方法名/签名 ——
        # 签名里有 "(UIPasteboard *)pb"，用 find('pb.string') 会把签名误判成读取。
        sig = cl.find('- (void)captureFromPasteboard')
        check(sig != -1, 'captureFromPasteboard: method missing')
        if sig != -1:
            body_start = cl.find('{', sig)
            check(body_start != -1, 'cannot locate capture method body')
            if body_start != -1:
                nxt = cl.find('\n- (', body_start)
                cap = cl[body_start:(nxt if nxt != -1 else body_start + 2000)]
                idx_concealed = cap.find('kJBSConcealedType')
                idx_string = cap.find('pb.string')
                check(idx_concealed != -1, 'concealed type filter missing from the method body')
                # 1.3.23 起 SpringBoard 侧根本不再用公开的 pb.string（会触发系统
                # 粘贴授权，真机上把 SpringBoard 直接带走），改成私有取法。
                # 所以"完全不出现 pb.string"是最好的状态；若以后有人写回去，
                # 仍然要求它排在敏感类型过滤之后。
                check(idx_string == -1 or idx_concealed < idx_string,
                      'concealed-type filter must run BEFORE reading pasteboard.string, '
                      'otherwise the sensitive content is already read and shown in the prompt')

    # ---- 9) 长截图新内核（JiboLongShot 1.0.0 移植）的硬约束
    ls2 = SRC / 'JBSLongShotV2.m'
    core = SRC / 'ls' / 'JLSStitchCore.c'
    cfg = SRC / 'ls' / 'JLSConfig.h'
    stitch = SRC / 'ls' / 'JLStitch.c'
    check(ls2.exists(), 'JBSLongShotV2.m missing')
    check(core.exists(), 'ls/JLSStitchCore.c missing')
    check(cfg.exists(), 'ls/JLSConfig.h missing')
    check(stitch.exists(), 'ls/JLStitch.c missing')

    if ls2.exists():
        v2 = ls2.read_text()
        v2nc = strip_comments(v2)
        # 驱动必须是 dispatch_source：NSTimer 挂主线程 default mode，
        # SpringBoard 进 tracking 模式就停摆（滑着滑着抓屏全断、滑完不停）
        check('DISPATCH_SOURCE_TYPE_TIMER' in v2nc,
              'longshot driver must be a dispatch_source timer; NSTimer on the main runloop '
              'gets starved while the user is scrolling and the session never stops')
        check('scheduledTimerWithTimeInterval' not in v2nc,
              'longshot must not drive capture with NSTimer (runloop-mode starvation)')
        # 抓屏只能在主线程：CARenderServerRenderDisplay 从后台线程调会死等渲染服务器
        check('CARenderServerRenderDisplay' in v2nc,
              'screen grab implementation missing')
        check('dispatch_get_main_queue' in v2nc,
              'screen grab must be dispatched to the main queue')
        # 采集不能塞回算法队列：JLSCaptureStart 会阻塞调用线程
        if core.exists():
            c = strip_comments(core.read_text())
            check('JLSCaptureStart' not in c,
                  'JLSStitchCore must not call JLSCaptureStart from the tick path: '
                  'ReplayKit startCapture blocks the caller and freezes the whole pipeline')
            check('JLSHostCaptureStart' in c,
                  'capture must be started through the host hook')
        # 会话结束不能 free 结构体（采集线程可能还握着指针）
        check(re.search(r'\bfree\s*\(\s*c\s*\)\s*;', v2nc) is None,
              'JBSLongShotV2 must not free() the core struct: the capture queue may still hold it')
        # 顶部要盖住横幅、底部要盖住固定输入栏，否则静止判定被自己顶成"还在动"
        m_top = re.search(r'JLSStitchCoreSetInsets\([^;]*?\(int\)lround\(fh \* ([0-9.]+)\)', v2nc)
        check(m_top is not None, 'insets must be computed from frame height')
        if m_top:
            check(float(m_top.group(1)) >= 0.10,
                  'top inset must cover the capture banner + status bar (>=10% of frame height)')
        m_bot = re.search(r'JLSStitchCoreSetInsets\([^;]*?,\s*\(int\)lround\(fh \* ([0.0-9.]+)\)\s*\)', v2nc)
        if m_bot:
            check(float(m_bot.group(1)) >= 0.09,
                  'bottom inset must cover the fixed input bar (WeChat) + home indicator (>=9%)')
        # 必须有一条"画布不再增长"的兜底，不依赖像素 diff
        check('lastRows' in v2nc,
              'longshot needs a "canvas stopped growing" fallback so it always ends by itself')

    if cfg.exists():
        cc = strip_comments(cfg.read_text())
        m = re.search(r'#define\s+JLS_TRACK_COL_STEP\s+(\d+)', cc)
        check(m is not None and int(m.group(1)) <= 2,
              'JLS_TRACK_COL_STEP must be <=2: sampling every 4th column blurs small text '
              '(WeChat) and the row-profile picks the wrong shift')
        m = re.search(r'#define\s+JLS_MAX_CANVAS_ROWS\s+(\d+)', cc)
        check(m is not None and int(m.group(1)) <= 16000,
              'JLS_MAX_CANVAS_ROWS must stay <=16000 (720x4B/row => 46MB ceiling in SpringBoard)')
        m = re.search(r'#define\s+JLS_BIG_SHIFT_RATIO\s+([0-9.]+)', cc)
        check(m is not None and float(m.group(1)) <= 0.30,
              'JLS_BIG_SHIFT_RATIO must exist and be <=0.30: large shifts need a stricter '
              'cost gate, otherwise one fast flick leaves a smeared band in the long shot')
        m = re.search(r'#define\s+JLS_MAX_SHIFT_RATIO\s+([0-9.]+)', cc)
        check(m is not None and float(m.group(1)) <= 0.50,
              'JLS_MAX_SHIFT_RATIO must stay <=0.5, otherwise one flick duplicates a whole screen')

    if stitch.exists():
        st = strip_comments(stitch.read_text())
        check('frame->w != st->w' in st,
              'stitcher must reject frames whose width differs from the canvas')

    print(f'live contract: checks={checks} failures={len(fails)}')
    for x in fails:
        print('  FAIL:', x)
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())