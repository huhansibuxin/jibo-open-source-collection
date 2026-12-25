//
//  JBCamReplace.m —— 配置读写（逐键读偏好域，和设置页 PSSwitchCell 写盘完全对齐）
//

#import "JBCamReplace.h"

NSString *const kJBPrefDomain = @"com.jiboteng.camreplace";

/// 通用素材目录：设置页把视频/图片转好的文件放这里，注入侧从这里读
NSString *const kJBMediaDir = @"/var/mobile/Library/JiboCamReplace";
/// 没有指定路径时的默认素材名
NSString *const kJBDefaultMediaName = @"source.mov";

@implementation JBCamReplaceConfig

- (instancetype)init {
    if ((self = [super init])) {
        _enabled       = YES;
        _mediaPath     = @"";
        _fillMode      = JBCamFillAspectFill;
        _pumpWhenIdle  = NO;
        _replacePhoto  = YES;
        _replaceVideo  = YES;
        _frameInterval = 0.030;
    }
    return self;
}

/// 读一个键：优先偏好域，键不存在返回 nil（不要拿默认值硬覆盖，否则“关”会被读成“开”）
static id JBReadPref(NSString *key) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kJBPrefDomain];
    if (!d) return nil;
    id v = [d objectForKey:key];
    if ([v isKindOfClass:[NSNull class]]) return nil;
    return v;
}

+ (instancetype)loadFromDisk {
    JBCamReplaceConfig *c = [[self alloc] init];

    id v = nil;
    if ((v = JBReadPref(@"Enabled")))       c.enabled      = [v boolValue];
    if ((v = JBReadPref(@"MediaPath")))     c.mediaPath    = [v isKindOfClass:NSString.class] ? v : nil;
    if ((v = JBReadPref(@"FillMode")))      c.fillMode     = (JBCamFillMode)[v integerValue];
    if ((v = JBReadPref(@"PumpWhenIdle")))  c.pumpWhenIdle = [v boolValue];
    if ((v = JBReadPref(@"ReplacePhoto")))  c.replacePhoto = [v boolValue];
    if ((v = JBReadPref(@"ReplaceVideo")))  c.replaceVideo = [v boolValue];
    if ((v = JBReadPref(@"FrameInterval"))) c.frameInterval= [v doubleValue];

    if (!c.mediaPath) c.mediaPath = @"";
    if (c.fillMode != JBCamFillStretch) c.fillMode = JBCamFillAspectFill;
    if (c.frameInterval < 0.001 || c.frameInterval > 1.0) c.frameInterval = 0.030;
    return c;
}

@end
