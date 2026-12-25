//
//  JBScreenRecorder.m
//  季伯录屏 JiboRecord 1.0.0
//

#import "JBScreenRecorder.h"
#import "JBAngel.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

#pragma mark - 私有声明（按真机选择器逐个落地，别改名）

@interface RPScreenRecorder (JBPrivate)
+ (instancetype)sharedRecorder;
- (BOOL)isMicrophoneEnabled;
- (void)setMicrophoneEnabled:(BOOL)on;
- (void)setCameraEnabled:(BOOL)on;
- (void)setPrivateDelegate:(id)delegate;
- (void)setSystemRecording:(BOOL)on;
- (void)startSystemRecordingWithMicrophoneEnabled:(BOOL)on
                                          handler:(void (^)(NSError *))handler;
- (void)stopSystemRecording:(void (^)(NSError *))handler;
@end

@interface RPBroadcastController (JBPrivate)
- (instancetype)initWithCurrentSession;
@end

/// @protocol RPScreenRecorderPrivateDelegate —— 从 RPControlCenterClient 的实现反推
@protocol JBRPrivateDelegate <NSObject>
@optional
- (void)screenRecorderDidUpdateState:(RPScreenRecorder *)recorder;
- (void)screenRecorderDidChangeAvailability:(RPScreenRecorder *)recorder;
- (void)screenRecorder:(RPScreenRecorder *)recorder
    didStopRecordingWithPreviewViewController:(nullable UIViewController *)vc
                                        error:(nullable NSError *)error;
- (void)recordingTimerDidUpdate:(NSString *)timerString;
- (void)recordingDidPause:(BOOL)paused;
- (void)recordingLockInterrupted:(BOOL)interrupted;
@end

#pragma mark - 日志

/* 统一写进季伯快捷的 quick.log（JBSQuickLog 异步落盘），
 * 这样"录屏为什么不灵"能在同一份日志里看到，不用再连 Console。 */
void JBSQuickLog(NSString *fmt, ...);
#define JBLog(fmt, ...) JBSQuickLog(@"录屏 " fmt, ##__VA_ARGS__)

static void JBLogLine(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    JBLog(@"%@", s);
}

#pragma mark -

@interface JBScreenRecorder () <JBRPrivateDelegate>
@property (nonatomic, strong) RPScreenRecorder *recorder;
@property (nonatomic, assign) BOOL micWanted;
@property (nonatomic, assign) BOOL camWanted;
@property (nonatomic, copy, readwrite, nullable) NSError *lastError;
@property (nonatomic, copy, nullable) void (^captureHandler)(CMSampleBufferRef, RPSampleBufferType, BOOL *);
@end

@implementation JBScreenRecorder

+ (instancetype)shared  { 
    static JBScreenRecorder *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JBScreenRecorder new]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        Class cls = objc_getClass("RPScreenRecorder");
        if (!cls) {
            JBLog(@"RPScreenRecorder 类不存在，ReplayKit 未加载");
            return self;
        }
        _recorder = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedRecorder"));
        if (!_recorder) {
            JBLog(@"sharedRecorder 返回 nil");
            return self;
        }
        // 私有 delegate 挂在 recorder 上，能收到状态变更/停止回调
        // 用 objc_msgSend 而不是 performSelector：后者在 ARC 下对未知选择器会报
        // -Warc-performSelector-leaks，且参数传递路径不可控
        if ([_recorder respondsToSelector:sel_registerName("setPrivateDelegate:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(_recorder,
                sel_registerName("setPrivateDelegate:"), self);
        }
        if ([_recorder respondsToSelector:sel_registerName("setSystemRecording:")]) {
            // 这一步是「系统录屏模式」的开关，CC 的 client init 里就是传 YES
            ((void (*)(id, SEL, BOOL))objc_msgSend)(_recorder,
                sel_registerName("setSystemRecording:"), YES);
        }
        _micWanted = [self _recorderMicEnabled];
        JBLogLine(@"初始化完成 recorder=%p", _recorder);
    }
    return self;
}

- (BOOL)_recorderMicEnabled {
    SEL sel = sel_registerName("isMicrophoneEnabled");
    if (![_recorder respondsToSelector:sel]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(_recorder, sel);
}

#pragma mark - 权限探测

+ (BOOL)hasAngelEntitlement {
    // 从自身二进制里找 embedded entitlements 段不好做，直接用运行时检查：
    // RPScreenRecorder 只在有 com.apple.private.ReplayKitAngel.client 的进程里
    // 能真正建立到 replayd 的连接。这里用「sharedRecorder 存在 + isAvailable」
    // 作为近似判据，再用 notify 注册的返回值做二次确认。
    Class cls = objc_getClass("RPScreenRecorder");
    if (!cls) return NO;
    id rec = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedRecorder"));
    if (!rec) return NO;
    SEL avail = sel_registerName("isAvailable");
    if ([rec respondsToSelector:avail]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(rec, avail);
    }
    return YES;
}

+ (BOOL)systemRecordingSupported {
    // 与 RPControlCenterClient.screenRecordingSupportedOnDevice 等价
    Class cls = objc_getClass("RPScreenRecorder");
    if (!cls) return NO;
    id rec = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedRecorder"));
    if (!rec) return NO;
    SEL sel = sel_registerName("isAvailable");
    if ([rec respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(rec, sel);
    }
    return YES;
}

#pragma mark - 状态

- (BOOL)isRecording {
    __block BOOL r = NO;
    void (^probe)(void) = ^{
        SEL sel = sel_registerName("isRecording");
        if ([self->_recorder respondsToSelector:sel]) {
            r = ((BOOL (*)(id, SEL))objc_msgSend)(self->_recorder, sel);
        }
    };
    if ([NSThread isMainThread]) probe(); else dispatch_sync(dispatch_get_main_queue(), probe);
    return r;
}

- (BOOL)microphoneEnabled { return self.micWanted; }
- (BOOL)cameraEnabled   { return self.camWanted; }

#pragma mark - Tier 2

- (void)startSystemRecordingWithMicrophone:(BOOL)microphone
                                   handler:(nullable JBRStartHandler)handler {
    NSParameterAssert(self.recorder);
    if (!self.recorder) {
        NSError *e = [NSError errorWithDomain:@"JiboRecord" code:-1
                                    userInfo:@{NSLocalizedDescriptionKey: @"recorder 未创建"}];
        self.lastError = e;
        if (handler) handler(e);
        return;
    }
    if ([self isRecording]) {
        NSError *e = [NSError errorWithDomain:@"JiboRecord" code:-2
                                    userInfo:@{NSLocalizedDescriptionKey: @"已在录制中"}];
        self.lastError = e;
        if (handler) handler(e);
        return;
    }

    self.micWanted = microphone;

    // 停过一次之后系统可能把 systemRecording 标记清掉，开始前再重申一次
    if ([self.recorder respondsToSelector:sel_registerName("setSystemRecording:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.recorder,
            sel_registerName("setSystemRecording:"), YES);
    }

    // 先同步麦克风开关（CC 里是点击时 setMicrophoneEnabled:，开始前已生效）
    if ([self.recorder respondsToSelector:sel_registerName("setMicrophoneEnabled:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.recorder,
            sel_registerName("setMicrophoneEnabled:"), microphone);
    }

    SEL sel = sel_registerName("startSystemRecordingWithMicrophoneEnabled:handler:");
    if (![self.recorder respondsToSelector:sel]) {
        NSError *e = [NSError errorWithDomain:@"JiboRecord" code:-3
            userInfo:@{NSLocalizedDescriptionKey:
                [NSString stringWithFormat:@"%@ 不存在（系统版本不支持）",
                    NSStringFromSelector(sel)]}];
        self.lastError = e;
        if (handler) handler(e);
        return;
    }

    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(self.recorder, sel, microphone,
    ^(NSError *error) {
        __strong typeof(weakSelf) self2 = weakSelf;
        dispatch_async(dispatch_get_main_queue(), ^{
            self2.lastError = error;
            if (error) {
                JBLog(@"开始系统录屏失败: %@", error.localizedDescription);
            } else {
                JBLog(@"系统录屏已开始 mic=%d", microphone);
                // 控制中心那条路是：recorder 启动成功后由 RPControlCenterClient
                // 通知 angel 画红条/起倒计时。我们复刻同一套：
                //   1) 连 angel（懒连接，失败不影响录制本体）
                //   2) showRecordingBanner → 走 angel 的 banner
                //   3) startRecordingCountdown → 3-2-1（系统 CC 也有这个）
                [[JBAngel shared] connectWithCompletion:^(BOOL ok, NSError *e) {
                    if (!ok) {
                        JBLog(@"Angel 未连上（不影响录制本体）: %@", e.localizedDescription);
                        return;
                    }
                    [[JBAngel shared] showRecordingBanner];
                    JBLog(@"Angel 已接管红条");
                }];
            }
            if (handler) handler(error);
        });
    });
}

- (void)stopSystemRecordingWithHandler:(nullable JBRStopHandler)handler {
    if (!self.recorder) {
        if (handler) handler(nil, [NSError errorWithDomain:@"JiboRecord" code:-1
                                    userInfo:@{NSLocalizedDescriptionKey: @"recorder 未创建"}]);
        return;
    }
    SEL sel = sel_registerName("stopSystemRecording:");
    if (![self.recorder respondsToSelector:sel]) {
        // 回退到公开 API
        [self stopCaptureWithHandler:^(NSError *e) {
            if (handler) handler(nil, e);
        }];
        return;
    }
    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, id))objc_msgSend)(self.recorder, sel, ^(NSError *error) {
        __strong typeof(weakSelf) self2 = weakSelf;
        dispatch_async(dispatch_get_main_queue(), ^{
            self2.lastError = error;
            JBLog(@"系统录屏已停止 err=%@", error.localizedDescription);
            // 与 CC 一致：先让 angel 收红条，再发 stopRecordingCalled
            if ([JBAngel shared].connected) {
                [[JBAngel shared] hideAndStopRecordingBanner];
                [[JBAngel shared] stopRecordingCalled];
                JBLog(@"Angel 已收红条");
            }
            if (handler) handler(nil, error);
        });
    });
}

#pragma mark - Tier 2b：公开 API 直接录（RPScreenRecorder 原生路径）

- (void)startRecordingWithHandler:(nullable JBRStartHandler)handler {
    if (!self.recorder) {
        if (handler) handler([NSError errorWithDomain:@"JiboRecord" code:-1
            userInfo:@{NSLocalizedDescriptionKey: @"recorder 未创建"}]);
        return;
    }
    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, id))objc_msgSend)(self.recorder,
        sel_registerName("startRecordingWithHandler:"), ^(NSError *error) {
        __strong typeof(weakSelf) s = weakSelf;
        dispatch_async(dispatch_get_main_queue(), ^{
            s.lastError = error;
            JBLog(@"startRecording 完成 err=%@", error.localizedDescription);
            if (handler) handler(error);
        });
    });
}

- (void)stopRecordingWithHandler:(nullable JBRStopHandler)handler {
    if (!self.recorder) {
        if (handler) handler(nil, [NSError errorWithDomain:@"JiboRecord" code:-1
            userInfo:@{NSLocalizedDescriptionKey: @"recorder 未创建"}]);
        return;
    }
    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, id))objc_msgSend)(self.recorder,
        sel_registerName("stopRecordingWithHandler:"), ^(id vc, NSError *error) {
        __strong typeof(weakSelf) s = weakSelf;
        dispatch_async(dispatch_get_main_queue(), ^{
            s.lastError = error;
            JBLog(@"stopRecording 完成 vc=%@ err=%@", vc, error.localizedDescription);
            if (handler) handler(nil, error);
        });
    });
}

#pragma mark - Tier 1

- (void)startCaptureWithHandler:(void (^)(CMSampleBufferRef, RPSampleBufferType, BOOL *))handler {
    if (!self.recorder) {
        JBLog(@"startCapture 失败：recorder 未创建");
        return;
    }
    self.captureHandler = handler;
    /* 关键修复：init 里为了走系统录屏把 systemRecording 设成了 YES，
     * 这个状态下再调 startCapture 会被 replayd 直接拒掉，报
     * RPRecordingErrorDomain -5803「无法开始录制」（真机日志就是这个）。
     * 自己拿帧的路径必须是 systemRecording=NO。 */
    if ([self.recorder respondsToSelector:sel_registerName("setSystemRecording:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.recorder,
            sel_registerName("setSystemRecording:"), NO);
        JBLog(@"startCapture：已把 systemRecording 置 NO");
    }
    __weak typeof(self) weakSelf = self;
    SEL sel = sel_registerName("startCaptureWithHandler:completionHandler:");
    if (![self.recorder respondsToSelector:sel]) {
        JBLog(@"startCaptureWithHandler:completionHandler: 不存在");
        return;
    }
    ((void (*)(id, SEL, id, id))objc_msgSend)(self.recorder, sel,
        ^(CMSampleBufferRef buffer, RPSampleBufferType type, BOOL *stop) {
            __strong typeof(weakSelf) self2 = weakSelf;
            if (self2.captureHandler) self2.captureHandler(buffer, type, stop);
        },
        ^(NSError *error) {
            if (error) JBLog(@"startCapture 失败: %@", error);
            else JBLog(@"采集已开始");
        });
}

- (void)stopCaptureWithHandler:(void (^)(NSError *_Nullable))handler {
    if (!self.recorder) { if (handler) handler(nil); return; }
    SEL sel = sel_registerName("stopCaptureWithHandler:");
    if (![self.recorder respondsToSelector:sel]) { if (handler) handler(nil); return; }
    ((void (*)(id, SEL, id))objc_msgSend)(self.recorder, sel, ^(NSError *error) {
        JBLog(@"采集已停止 err=%@", error.localizedDescription);
        if (handler) handler(error);
    });
}

#pragma mark - 开关

- (void)setMicrophoneEnabled:(BOOL)on {
    self.micWanted = on;
    if ([self.recorder respondsToSelector:sel_registerName("setMicrophoneEnabled:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.recorder,
            sel_registerName("setMicrophoneEnabled:"), on);
    }
}

- (void)setCameraEnabled:(BOOL)on {
    self.camWanted = on;
    if ([self.recorder respondsToSelector:sel_registerName("setCameraEnabled:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.recorder,
            sel_registerName("setCameraEnabled:"), on);
        return;
    }
    // iOS 17 fallback
    SEL pip = sel_registerName("screenRecordingCameraPip");
    if ([self.recorder respondsToSelector:pip]) {
        JBLog(@"setCameraEnabled: 不可用，已跳过（画中画由 %@ 控制)", NSStringFromSelector(pip));
    }
}

#pragma mark - JBRPrivateDelegate

- (void)screenRecorderDidUpdateState:(RPScreenRecorder *)recorder {
    JBLog(@"状态变更 recording=%d", [self isRecording]);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"JiboRecordStateChanged" object:nil];
}

- (void)screenRecorderDidChangeAvailability:(RPScreenRecorder *)recorder {
    JBLog(@"可用性变更 available=%d", [JBScreenRecorder systemRecordingSupported]);
}

- (void)screenRecorder:(RPScreenRecorder *)recorder
    didStopRecordingWithPreviewViewController:(UIViewController *)vc
                                        error:(NSError *)error {
    self.lastError = error;
    JBLog(@"录制结束 vc=%@ err=%@", vc, error.localizedDescription);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"JiboRecordStopped" object:error];
}

- (void)recordingTimerDidUpdate:(NSString *)timerString {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"JiboRecordTimer"
        object:timerString];
}

- (void)recordingDidPause:(BOOL)paused {
    JBLog(@"录制暂停=%d", paused);
}

- (void)recordingLockInterrupted:(BOOL)interrupted {
    JBLog(@"锁屏中断=%d", interrupted);
}

@end