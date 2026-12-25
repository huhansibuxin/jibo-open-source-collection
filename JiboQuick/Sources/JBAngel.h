//
//  JBAngel.h
//  季伯录屏 JiboRecord 1.0.0
//
//  Tier 3：直连 ReplayKitAngel 的 BSService 连接。
//
//  真机确认（ReplayKitModule.bundle, iOS 16.5 20F66）：
//    队列  com.replaykitangel.angelProxyConnectionQueue
//    服务  com.apple.ReplayKitAngel.session
//    mach  com.apple.ReplayKitAngel.mach
//    接口  [BSServiceInterface interfaceWithIdentifier:com.apple.ReplayKitAngel.session]
//    代理  RPControlCenterAngelProxy，server 协议 RPAngelServerProtocol
//
//  好处：录屏会话由 replayd 亲手建立（跟 CC 完全一致），红条/倒计时由
//  ReplayKitAngel 自己画，插件只需要「说一句话」。
//
//  前提：宿主进程必须有 entitlement com.apple.private.ReplayKitAngel.client
//  注入 SpringBoard 时天然满足。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^JBAngelResult)(BOOL ok, NSError *_Nullable error);

@interface JBAngel : NSObject

+ (instancetype)shared;

/// 是否已连上 angel（懒连接）
@property (nonatomic, readonly) BOOL connected;

/// 建立连接；可重复调用
- (void)connectWithCompletion:(nullable JBAngelResult)completion;

- (void)disconnect;

/// 让 Angel 起 3-2-1 倒计时
- (void)startRecordingCountdown;
- (void)cancelRecordingCountdown;
- (void)setCountdownState:(NSInteger)state;
/// state: 0=pause 1=resume（对应 countdownStatusPause / countdownStatusResume）
- (void)countdownInterruptWithStatus:(BOOL)paused;

/// 显示/隐藏系统录屏红条
- (void)showRecordingBanner;
- (void)hideAndStopRecordingBanner;
- (void)stopRecordingCalled;

/// 结束当前会话（会触发 stopping → saved）
- (void)stopCurrentSession;

@end

NS_ASSUME_NONNULL_END