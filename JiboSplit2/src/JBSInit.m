#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <unistd.h>

#import "JBSCommon.h"
#import "JBSHandle.h"
#import "JBSSession.h"
#import "JBSPanel.h"
#import "App/JBSAppSide.h"

static void JBSBootSpringBoard(void) {
    JBSLOG(@"=== SpringBoard 侧启动 ===");
    [[JBSHandleController shared] attach];

    /* 每次回到桌面重新挂一遍，scene 可能被系统换掉 */
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JBSHandleController shared] attach];
            [[JBSHandleController shared] layout];
        });
    }];
}

/* 非 SpringBoard 进程的快速判定：只在「本次会话的目标 App」里做事。
   其余进程立刻返回，不建目录、不写日志、不开 runloop 回调。 */
static BOOL JBSIsSessionTargetProcess(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if (bid.length == 0) return NO;
    JBSMode mode = JBSModeFull;
    JBSRect r = {0, 0, 0, 0};
    return JBSSessionLookup(bid, &mode, &r);
}

__attribute__((constructor))
static void JiboSplitInit(void) {
    @autoreleasepool {
        if (!JBSIsSpringBoard()) {
            /* 先做无副作用的会话查询，未命中就直接退出，零开销 */
            if (!JBSIsSessionTargetProcess()) return;
        }

        JBSLogInit();
        JBSLOG(@"JiboSplit 载入 pid=%d bid=%@", getpid(),
               [[NSBundle mainBundle] bundleIdentifier] ?: @"?");

        dispatch_async(dispatch_get_main_queue(), ^{
            if (JBSIsSpringBoard()) {
                JBSBootSpringBoard();
                return;
            }
            JBSMode mode = JBSModeFull;
            JBSRect r = {0, 0, 0, 0};
            NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
            if (JBSSessionLookup(bid, &mode, &r)) {
                JBSLOG(@"=== App 侧启动 %@ ===", bid);
                JBSStartAppSide();
            }
        });
    }
}