//
//  JBCamReplace.h —— 拍照替换 对外接口
//
//  三条通路：
//    1) 预览层插入 AVSampleBufferDisplayLayer + 30ms 帧泵
//    2) 动态 hook 业务方 delegate 的 didOutputSampleBuffer，换 sampleBuffer
//    3) 拍照回调 / AVCapturePhoto 取数据方法，返回假图
//

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好域：设置页与注入侧共用
extern NSString *const kJBPrefDomain;     // com.jiboteng.camreplace
/// 素材目录：设置页写好素材后，注入侧从这里取
extern NSString *const kJBMediaDir;       // /var/mobile/Library/JiboCamReplace
extern NSString *const kJBDefaultMediaName; // source.mov

typedef NS_ENUM(NSInteger, JBCamFillMode) {
    JBCamFillAspectFill = 0,   // 铺满裁切（默认）
    JBCamFillStretch    = 1,   // 拉伸铺满
};

/// 运行时配置，落在 /var/mobile/Library/Preferences/com.jiboteng.camreplace.plist
/// 键名与设置页 Root.plist 一一对应：Enabled / MediaPath / FillMode / PumpWhenIdle /
/// ReplacePhoto / ReplaceVideo / FrameInterval。
@interface JBCamReplaceConfig : NSObject

@property (nonatomic, assign) BOOL      enabled;        // 总开关
@property (nonatomic, copy)   NSString *mediaPath;      // 素材绝对路径（视频；图片已在设置页转成视频）
@property (nonatomic, assign) JBCamFillMode fillMode;   // 填充方式
@property (nonatomic, assign) BOOL      pumpWhenIdle;   // session 未 running 时是否继续灌帧
@property (nonatomic, assign) BOOL      replacePhoto;   // 是否替换拍照结果
@property (nonatomic, assign) BOOL      replaceVideo;   // 是否替换录像 / 扫码帧
@property (nonatomic, assign) double    frameInterval;  // 帧间隔，默认 0.030

+ (instancetype)loadFromDisk;

@end

@interface JBCamReplace : NSObject

/// 装 hook（+load 会自动调用一次）
+ (void)load;

/// 重新读配置：换了素材 / 改了开关后由偏好通知触发
+ (void)reload;

/// 立刻停掉替换并卸掉假层
+ (void)stopReplacement;

@end

NS_ASSUME_NONNULL_END
