//
//  JBScreenRecorder.h
//  季伯录屏 JiboRecord 1.0.0
//
//  在真机 iOS 16.5 (20F66, iPhone15,3, arm64e) 的
//    SpringBoard.app/SpringBoard
//    /System/Library/ControlCenter/Bundles/ReplayKitModule.bundle/ReplayKitModule
//    /usr/libexec/replayd
//  三个二进制上静态逆向确认过的私有选择器封装。
//
//  三层能力，按「要不要系统红条 + 存不存相册」区分：
//
//  ┌ Tier 1  公开 API（RPScreenRecorder）——不要红条，自己收 CMSampleBuffer
//  │   startRecordingWithHandler: / stopRecordingWithHandler: / startCaptureWithHandler:
//  │
//  ├ Tier 2  私有「系统录屏」——就是控制中心那个按钮做的事（红条 + 相册）
//  │   setSystemRecording: / startSystemRecordingWithMicrophoneEnabled:handler:
//  │   / stopSystemRecording:
//  │
//  └ Tier 3  ReplayKitAngel XPC——自己画红条/倒计时，不依赖 CCUI
//      BSServiceConnection endpoint: com.apple.ReplayKitAngel.mach
//                                 service:  com.apple.ReplayKitAngel.session
//
//  宿主进程必须带 entitlement: com.apple.private.ReplayKitAngel.client
//  （已确认 SpringBoard 自带这一条，所以注入 SpringBoard 直接可用）
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <ReplayKit/ReplayKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JBRStopReason) {
    JBRStopReasonUser = 0,
    JBRStopReasonError,
    JBRStopReasonInterrupted,
    JBRStopReasonSavedToCameraRoll,
};

typedef void (^JBRStartHandler)(NSError *_Nullable error);
typedef void (^JBRStopHandler)(NSURL *_Nullable movieURL, NSError *_Nullable error);

@interface JBScreenRecorder : NSObject

+ (instancetype)shared;

/// 宿主进程是否具备 ReplayKitAngel.client 权限（没有的话 Tier2/Tier3 会静默失败）
+ (BOOL)hasAngelEntitlement;
/// 设备/系统是否支持系统录屏（AirPlay、CarPlay、镜像、限制开启时会返回 NO）
+ (BOOL)systemRecordingSupported;

@property (nonatomic, readonly) BOOL isRecording;
@property (nonatomic, readonly) BOOL microphoneEnabled;
@property (nonatomic, readonly) BOOL cameraEnabled;

/// 最近一次开始/停止的错误，方便插件面板显示
@property (nonatomic, copy, readonly, nullable) NSError *lastError;

#pragma mark - Tier 2：系统录屏（等价于控制中心按钮）

/// 开始系统录屏。microphone=YES 时录外部声音（需要麦克风 TCC）。
- (void)startSystemRecordingWithMicrophone:(BOOL)microphone
                                   handler:(nullable JBRStartHandler)handler;

/// 停止系统录屏，视频落相册（路径在 handler 的 movieURL）
- (void)stopSystemRecordingWithHandler:(nullable JBRStopHandler)handler;

/// 公开 API 直接录（会调起系统预览界面）
- (void)startRecordingWithHandler:(nullable JBRStartHandler)handler;
- (void)stopRecordingWithHandler:(nullable JBRStopHandler)handler;

#pragma mark - Tier 1：公开 API（自己拿帧）

- (void)startCaptureWithHandler:(void (^)(CMSampleBufferRef sampleBuffer, RPSampleBufferType type, BOOL *stop))handler;

- (void)stopCaptureWithHandler:(void (^)(NSError *_Nullable))handler;

#pragma mark - 开关

- (void)setMicrophoneEnabled:(BOOL)on;
/// 摄像头画中画：仅 iOS 15+ 且入参为布尔；iOS 17 起该私有方法仍在，但画中画改由
/// screenRecordingCameraPip 控制，本封装会做 respondsToSelector 兜底
- (void)setCameraEnabled:(BOOL)on;

@end

NS_ASSUME_NONNULL_END