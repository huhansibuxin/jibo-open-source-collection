#import "BMPrefs.h"

// SpringBoard 侧 dylib：键名一律用 C 常量，运行时再转 NSString，避免静态 CFString 字面量。
const char *kBMSuiteName     = "com.jiboteng.bordermarquee";
const char *kBMEnabled       = "BMEnabled";
const char *kBMMode         = "BMMode";
const char *kBMWidth        = "BMWidth";
const char *kBMSpeed         = "BMSpeed";
const char *kBMTrigger       = "BMTrigger";
const char *kBMColor         = "BMColor";
const char *kBMNotifySeconds = "BMNotifySeconds";

const char *kBMDirection     = "BMDirection";
const char *kBMBeadSize      = "BMBeadSize";
const char *kBMBeadGap       = "BMBeadGap";
const char *kBMEdgeInset     = "BMEdgeInset";
const char *kBMGlow          = "BMGlow";
const char *kBMScope          = "BMScope";
const char *kBMNightEnabled  = "BMNightEnabled";
const char *kBMNightStart    = "BMNightStart";
const char *kBMNightEnd       = "BMNightEnd";
const char *kBMLowPowerFlash = "BMLowPowerFlash";
const char *BMNotifyColor    = "BMNotifyColor";
const char *BMShowProgress   = "BMShowProgress";
const char *BMCustomColor     = "BMCustomColor";
const char *BMColorR          = "BMColorR";
const char *BMColorG          = "BMColorG";
const char *BMColorB          = "BMColorB";
const char *BMTopInset        = "BMTopInset";
const char *BMScale            = "BMScale";
const char *BMCornerRadius     = "BMCornerRadius";
const char *BMBreathSpeed      = "BMBreathSpeed";
const char *BMGradRainbow      = "BMGradRainbow";
const char *BMGradStart        = "BMGradStart";
const char *BMGradEnd          = "BMGradEnd";
const char *BMBrightness       = "BMBrightness";
const char *BMPauseOnState     = "BMPauseOnState";
const char *BMAutoNotch         = "BMAutoNotch";
const char *BMFlowScheme        = "BMFlowScheme";
const char *BMNightDim          = "BMNightDim";
const char *kBMNotchWrap      = "BMNotchWrap";
const char *kBMNotchWidth     = "BMNotchWidth";
const char *BMFullscreenHide    = "BMFullscreenHide";
const char *BMWidthAuto          = "BMWidthAuto";
const char *BMNotifyFlash        = "BMNotifyFlash";
const char *BMIslandEnabled      = "BMIslandEnabled";
const char *BMIslandGap          = "BMIslandGap";
const char *BMIslandWidth        = "BMIslandWidth";
const char *BMIslandOffsetY      = "BMIslandOffsetY";
const char *BMIslandScale        = "BMIslandScale";
const char *BMIslandOffsetX      = "BMIslandOffsetX";

@implementation BMPrefs

+ (NSUserDefaults *)defaults {
    // 轮询与通知回调都在主线程，无并发竞态；不使用 block / dispatch_once_f 之外的宏
    static NSUserDefaults *cached = nil;
    if (cached == nil) {
        NSString *suite = [NSString stringWithUTF8String:kBMSuiteName];
        cached = [[NSUserDefaults alloc] initWithSuiteName:suite];
    }
    return cached;
}

+ (BOOL)boolKey:(const char *)key default:(BOOL)def {
    NSNumber *n = [[self defaults] objectForKey:[NSString stringWithUTF8String:key]];
    return n ? n.boolValue : def;
}

+ (NSInteger)intKey:(const char *)key default:(NSInteger)def {
    NSNumber *n = [[self defaults] objectForKey:[NSString stringWithUTF8String:key]];
    return n ? n.integerValue : def;
}

+ (double)doubleKey:(const char *)key default:(double)def {
    NSNumber *n = [[self defaults] objectForKey:[NSString stringWithUTF8String:key]];
    return n ? n.doubleValue : def;
}

@end
