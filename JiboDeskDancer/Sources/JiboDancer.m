// 季伯桌面舞者 (com.jiboteng.deskdancer) —— SpringBoard 侧
//
// 桌面上一个小人一直在跳舞：
//   · 挂在主屏幕那个 UIViewController 的窗口上，层级在图标之上、状态栏之下，
//     全层 userInteractionEnabled=NO，桌面和 App 的触摸一律不受影响；
//   · 切 App / 锁屏时是被系统窗口盖住，不需要自己判断前台是谁；
//   · 小人完全用 CoreGraphics 现画（没有图片资源），CADisplayLink 30fps 推进姿势；
//   · 偏好每 1 秒读一次，改设置立刻生效，不用注销。
//
// 约束：SpringBoard dylib 不出 arm64e、不用 CFString 字面量、不用 block。

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <math.h>
#include <sys/stat.h>

#pragma mark - 基础设施

static NSString *JBStr(const char *s) {
    if (!s) return nil;
    return (__bridge_transfer NSString *)CFStringCreateWithCString(kCFAllocatorDefault, s, kCFStringEncodingUTF8);
}

static void JBLog(const char *fmt, ...) {
    static FILE *fp = NULL;
    if (!fp) {
        mkdir("/var/mobile/Library/JiboDeskDancer", 0755);
        fp = fopen("/var/mobile/Library/JiboDeskDancer/trace.log", "a");
        if (!fp) fp = fopen("/tmp/jibodeskdancer.log", "a");
        if (!fp) return;
    }
    va_list ap;
    va_start(ap, fmt);
    vfprintf(fp, fmt, ap);
    va_end(ap);
    fputc('\n', fp);
    fflush(fp);
}

static NSString *JBDomainString(void) {
    static NSString *domain = nil;
    if (!domain) domain = JBStr("com.jiboteng.deskdancer");
    return domain;
}

static double JBNum(const char *key, double fallback) {
    NSString *ks = JBStr(key);
    if (!ks) return fallback;
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)ks, (__bridge CFStringRef)JBDomainString());
    double result = fallback;
    if (value) {
        CFTypeID type = CFGetTypeID(value);
        if (type == CFNumberGetTypeID()) {
            double d = 0;
            if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &d)) result = d;
        } else if (type == CFBooleanGetTypeID()) {
            result = CFBooleanGetValue((CFBooleanRef)value) ? 1.0 : 0.0;
        } else if (type == CFStringGetTypeID()) {
            result = atof([(__bridge NSString *)value UTF8String]);
        }
        CFRelease(value);
    }
    return result;
}

static BOOL JBBool(const char *key, BOOL fallback) {
    return JBNum(key, fallback ? 1.0 : 0.0) != 0.0;
}

typedef struct { double x, y; } JBPoint;

static inline JBPoint JBPointMake(double x, double y) {
    JBPoint p = { x, y };
    return p;
}

// 从关节出发按角度（0=正下方，90=向外水平，180=正上方）取一段肢体端点
static inline JBPoint JBLimb(JBPoint base, double angleDeg, double length, double side) {
    double a = angleDeg * M_PI / 180.0;
    return JBPointMake(base.x + side * length * sin(a), base.y + length * cos(a));
}

// 两段式反向运动学：膝盖朝 bendSign 那侧弯
static inline JBPoint JBKnee(JBPoint hip, JBPoint foot, double l1, double l2, double bendSign) {
    double dx = foot.x - hip.x, dy = foot.y - hip.y;
    double d = hypot(dx, dy);
    double maxD = (l1 + l2) * 0.995;
    if (d > maxD && d > 0.0001) {
        double s = maxD / d;
        dx *= s; dy *= s; d = maxD;
    }
    if (d < 0.0001) return JBPointMake(hip.x, hip.y + l1);
    double baseAngle = atan2(dy, dx);
    double cosA = (d * d + l1 * l1 - l2 * l2) / (2.0 * d * l1);
    if (cosA > 1.0) cosA = 1.0;
    if (cosA < -1.0) cosA = -1.0;
    double angle = baseAngle + bendSign * acos(cosA);
    return JBPointMake(hip.x + l1 * cos(angle), hip.y + l1 * sin(angle));
}

static void JBStroke(CGContextRef ctx, JBPoint a, JBPoint b, CGFloat width, UIColor *color) {
    if (!ctx || !color) return;
    CGContextSetStrokeColorWithColor(ctx, color.CGColor);
    CGContextSetLineWidth(ctx, width);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextMoveToPoint(ctx, a.x, a.y);
    CGContextAddLineToPoint(ctx, b.x, b.y);
    CGContextStrokePath(ctx);
}

static void JBFillCircle(CGContextRef ctx, JBPoint c, CGFloat r, UIColor *color) {
    if (!ctx || !color) return;
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    CGContextFillEllipseInRect(ctx, CGRectMake(c.x - r, c.y - r, r * 2, r * 2));
}

#pragma mark - 配色

typedef struct { double r, g, b; } JBRGB;

static JBRGB JBPalette(int index, int slot) {
    // slot: 0 主色 / 1 亮色 / 2 深色
    static const JBRGB table[5][3] = {
        { { 1.00, 0.37, 0.61 }, { 1.00, 0.62, 0.78 }, { 0.78, 0.19, 0.44 } }, // 樱粉
        { { 0.00, 0.84, 0.78 }, { 0.49, 0.97, 0.93 }, { 0.00, 0.62, 0.58 } }, // 极光青
        { { 1.00, 0.70, 0.20 }, { 1.00, 0.85, 0.56 }, { 0.82, 0.49, 0.00 } }, // 暖金
        { { 0.54, 0.36, 1.00 }, { 0.73, 0.64, 1.00 }, { 0.36, 0.20, 0.79 } }, // 电紫
        { { 0.90, 0.94, 1.00 }, { 1.00, 1.00, 1.00 }, { 0.66, 0.75, 0.86 } }, // 冰白
    };
    if (index < 0 || index > 4) index = 0;
    if (slot < 0 || slot > 2) slot = 0;
    return table[index][slot];
}

static UIColor *JBColor(JBRGB c) {
    return [UIColor colorWithRed:c.r green:c.g blue:c.b alpha:1.0];
}

#pragma mark - 姿势

typedef struct {
    JBPoint footL, footR, kneeL, kneeR;
    JBPoint hipC, hipL, hipR, chest, neck;
    JBPoint shoulderL, shoulderR, elbowL, elbowR, wristL, wristR;
    JBPoint headC;
    double headR, tiltRad, torsoW, limbW, shadowW, shadowH, shadowAlpha;
    CGFloat opacity;
} JBPose;

@interface JBDancerView : UIView
@property (nonatomic, assign) double t;
@property (nonatomic, assign) double speed;
@property (nonatomic, assign) double styleIndex;
@property (nonatomic, assign) double colorIndex;
@property (nonatomic, assign) double sizePt;
@property (nonatomic, assign) double anchorXRatio;
@property (nonatomic, assign) double bottomRatio;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL shadowOn;
@property (nonatomic, assign) BOOL animating;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, assign) CFTimeInterval lastStamp;
- (void)startAnimating;
- (void)stopAnimating;
- (void)jbPoll:(NSTimer *)timer;
@end

@implementation JBDancerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.layer.allowsGroupOpacity = YES;
        _styleIndex = 0;
        _speed = 1.0;
        _colorIndex = 0;
        _sizePt = 96;
        _anchorXRatio = 0.5;
        _bottomRatio = 0.88;
        _enabled = YES;
        _shadowOn = YES;
    }
    return self;
}

- (void)dealloc {
    [_link invalidate];
    _link = nil;
}

- (void)startAnimating {
    if (self.link) return;
    UIScreen *screen = self.window.screen ?: [UIScreen mainScreen];
    CADisplayLink *link = [screen displayLinkWithTarget:self selector:@selector(jbTick:)];
    if ([link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) {
        link.preferredFramesPerSecond = 30;
    }
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.link = link;
    self.lastStamp = 0;
    self.animating = YES;
}

- (void)stopAnimating {
    [self.link invalidate];
    self.link = nil;
    self.animating = NO;
}

- (void)jbTick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    if (self.lastStamp <= 0) self.lastStamp = now;
    double dt = now - self.lastStamp;
    self.lastStamp = now;
    if (dt <= 0) return;
    if (dt > 0.2) dt = 0.2;
    self.t += dt * MAX(0.15, self.speed);
    if (self.t > 2400.0) self.t = fmod(self.t, 120.0);
    [self setNeedsDisplay];
}

- (void)jbPoll:(NSTimer *)timer {
    if (self.hidden || !self.window) {
        [self stopAnimating];
        return;
    }
    if (!self.animating && self.enabled) [self startAnimating];
}

- (JBPose)jbPoseInBounds:(CGRect)bounds {
    CGFloat W = bounds.size.width, H = bounds.size.height;
    double u = (double)MIN(W, H);
    double k = u * 1.32;
    double t = self.t;

    double groundY = H * 0.985;
    double thighLen = 0.150 * k, shinLen = 0.150 * k;
    double hipHalf = 0.045 * k, shoulderHalf = 0.070 * k;
    double spineLen = 0.235 * k;
    double upperArm = 0.105 * k, foreArm = 0.100 * k;
    double headR = 0.085 * k;

    double bounce = 0, hipDX = 0, chestDX = 0, headTilt = 0, driftX = 0;
    double armLA = 148, armLF = 168, armRA = 148, armRF = 168;
    double footLiftL = 0, footLiftR = 0, footShiftL = 0, footShiftR = 0;
    double shadowScale = 1.0, shadowAlpha = self.shadowOn ? 0.16 : 0.0;
    double stanceL = 0.085 * k, stanceR = 0.085 * k;

    int style = (int)lround(self.styleIndex);
    if (style < 0 || style > 3) style = 0;

    if (style == 0) {
        // 街舞：跟着两拍子上下颠，双臂交替上举，脚交替抬
        double beat = t * 3.2;
        bounce = 0.030 * k * fabs(sin(beat));
        hipDX = 0.018 * k * sin(t * 1.5);
        chestDX = -0.014 * k * sin(t * 1.5 + 0.9);
        headTilt = 7.0 * sin(t * 1.5 + 0.5);
        armLA = 132 + 26 * sin(beat);
        armLF = 166 + 18 * sin(beat + 1.0);
        armRA = 132 + 26 * sin(beat + M_PI);
        armRF = 166 + 18 * sin(beat + M_PI + 1.0);
        footLiftL = 0.014 * k * fmax(0.0, sin(beat));
        footLiftR = 0.014 * k * fmax(0.0, sin(beat + M_PI));
    } else if (style == 1) {
        // 摇摆：胯往两边甩，肩反向，双手举起来晃
        double s = sin(t * 2.2);
        bounce = 0.010 * k * fabs(sin(t * 2.2));
        hipDX = 0.042 * k * s;
        chestDX = -0.030 * k * s;
        headTilt = -9.0 * s;
        armLA = 112 + 48 * sin(t * 2.2 + 0.4);
        armLF = 158 + 16 * sin(t * 2.2 + 1.2);
        armRA = 112 + 48 * sin(t * 2.2 + 0.4 + M_PI);
        armRF = 158 + 16 * sin(t * 2.2 + 1.2 + M_PI);
        footShiftL = 0.010 * k * s;
        footShiftR = 0.010 * k * s;
    } else if (style == 2) {
        // 蹦跳：整只往天上弹，落地压缩，手一上一下
        double hop = fabs(sin(t * 2.6));
        bounce = 0.150 * k * hop;
        footLiftL = 0.045 * k * hop;
        footLiftR = 0.045 * k * hop;
        shadowScale = 1.0 - 0.30 * hop;
        shadowAlpha = (self.shadowOn ? 0.16 : 0.0) * (1.0 - 0.45 * hop);
        armLA = 55 + 108 * hop;
        armLF = 80 + 85 * hop;
        armRA = 55 + 108 * hop;
        armRF = 80 + 85 * hop;
        headTilt = 4.0 * sin(t * 2.6);
        stanceL = 0.060 * k;
        stanceR = 0.060 * k;
    } else {
        // 太空步：整只横着滑，脚一步步蹭，上身反向倾
        double s = sin(t * 1.3);
        driftX = 0.045 * k * s;
        bounce = 0.006 * k * fabs(sin(t * 2.6));
        chestDX = 0.020 * k * sin(t * 1.3 + 0.6);
        hipDX = 0.010 * k * s;
        headTilt = 5.0 * sin(t * 1.3 + 0.4);
        armLA = 95 + 18 * sin(t * 1.3 + 0.8);
        armRA = 48 - 16 * sin(t * 1.3 + 0.8);
        armLF = 122 + 12 * sin(t * 1.3 + 1.4);
        armRF = 72 + 10 * sin(t * 1.3 + 1.4);
        footShiftL = 0.045 * k * s;
        footShiftR = -0.045 * k * s;
        footLiftL = 0.018 * k * fmax(0.0, s);
        footLiftR = 0.018 * k * fmax(0.0, -s);
    }

    double baseX = W * 0.5 + driftX;
    double hipY = groundY - (thighLen + shinLen) * 0.975 - bounce;

    JBPoint footL = JBPointMake(baseX - stanceL + footShiftL, groundY - footLiftL);
    JBPoint footR = JBPointMake(baseX + stanceR + footShiftR, groundY - footLiftR);
    JBPoint hipL = JBPointMake(baseX + hipDX - hipHalf, hipY);
    JBPoint hipR = JBPointMake(baseX + hipDX + hipHalf, hipY);
    JBPoint hipC = JBPointMake(baseX + hipDX, hipY);

    JBPose pose;
    memset(&pose, 0, sizeof(pose));
    pose.footL = footL;
    pose.footR = footR;
    pose.kneeL = JBKnee(hipL, footL, thighLen, shinLen, +1.0);
    pose.kneeR = JBKnee(hipR, footR, thighLen, shinLen, -1.0);
    pose.hipL = hipL;
    pose.hipR = hipR;
    pose.hipC = hipC;

    JBPoint chest = JBPointMake(baseX + hipDX + chestDX, hipY - spineLen);
    pose.chest = chest;
    pose.neck = JBPointMake(chest.x, chest.y - 0.020 * k);
    pose.shoulderL = JBPointMake(chest.x - shoulderHalf, chest.y + 0.014 * k);
    pose.shoulderR = JBPointMake(chest.x + shoulderHalf, chest.y + 0.014 * k);

    pose.elbowL = JBLimb(pose.shoulderL, armLA, upperArm, -1.0);
    pose.wristL = JBLimb(pose.elbowL, armLF, foreArm, -1.0);
    pose.elbowR = JBLimb(pose.shoulderR, armRA, upperArm, +1.0);
    pose.wristR = JBLimb(pose.elbowR, armRF, foreArm, +1.0);

    double tiltRad = headTilt * M_PI / 180.0;
    double headOff = headR * 0.95 + 0.020 * k;
    pose.headC = JBPointMake(chest.x + sin(tiltRad) * headOff, chest.y - cos(tiltRad) * headOff);
    pose.headR = headR;
    pose.tiltRad = tiltRad;
    pose.torsoW = 0.115 * k;
    pose.limbW = 0.062 * k;
    pose.shadowW = 0.52 * k * shadowScale;
    pose.shadowH = 0.075 * k * shadowScale;
    pose.shadowAlpha = shadowAlpha;
    pose.opacity = 1.0;
    return pose;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextClearRect(ctx, rect);
    if (!self.enabled) return;

    CGRect bounds = self.bounds;
    CGFloat W = bounds.size.width, H = bounds.size.height;
    if (W < 2.0 || H < 2.0) return;

    JBPose p = [self jbPoseInBounds:bounds];

    JBRGB mainRGB = JBPalette((int)lround(self.colorIndex), 0);
    JBRGB lightRGB = JBPalette((int)lround(self.colorIndex), 1);
    JBRGB darkRGB = JBPalette((int)lround(self.colorIndex), 2);
    UIColor *mainC = JBColor(mainRGB);
    UIColor *lightC = JBColor(lightRGB);
    UIColor *darkC = JBColor(darkRGB);
    UIColor *skinC = [UIColor colorWithRed:1.00 green:0.85 blue:0.74 alpha:1.0];
    UIColor *inkC = [UIColor colorWithRed:0.17 green:0.14 blue:0.25 alpha:1.0];

    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsAntialiasing(ctx, true);

    // 地面影子
    if (p.shadowAlpha > 0.01) {
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:0.0 alpha:p.shadowAlpha].CGColor);
        CGContextFillEllipseInRect(ctx, CGRectMake(W * 0.5 - p.shadowW * 0.5,
                                                   H * 0.985 - p.shadowH * 0.5,
                                                   p.shadowW, p.shadowH));
    }

    // 腿
    JBStroke(ctx, p.hipL, p.kneeL, p.limbW, darkC);
    JBStroke(ctx, p.kneeL, p.footL, p.limbW * 0.92, darkC);
    JBStroke(ctx, p.hipR, p.kneeR, p.limbW, mainC);
    JBStroke(ctx, p.kneeR, p.footR, p.limbW * 0.92, mainC);
    JBFillCircle(ctx, p.footL, p.limbW * 0.55, lightC);
    JBFillCircle(ctx, p.footR, p.limbW * 0.55, lightC);

    // 躯干 + 短裤
    JBStroke(ctx, p.hipC, p.chest, p.torsoW, mainC);
    JBStroke(ctx, p.hipL, p.hipR, p.torsoW * 0.52, darkC);

    // 手臂
    JBStroke(ctx, p.shoulderL, p.elbowL, p.limbW, darkC);
    JBStroke(ctx, p.elbowL, p.wristL, p.limbW * 0.9, darkC);
    JBStroke(ctx, p.shoulderR, p.elbowR, p.limbW, mainC);
    JBStroke(ctx, p.elbowR, p.wristR, p.limbW * 0.9, mainC);
    JBFillCircle(ctx, p.wristL, p.limbW * 0.45, lightC);
    JBFillCircle(ctx, p.wristR, p.limbW * 0.45, lightC);

    // 脖子
    JBStroke(ctx, p.chest, p.neck, p.torsoW * 0.52, skinC);

    // 头（整体按摆动角度旋转）
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, p.headC.x, p.headC.y);
    CGContextRotateCTM(ctx, p.tiltRad);

    CGContextSetFillColorWithColor(ctx, skinC.CGColor);
    CGContextFillEllipseInRect(ctx, CGRectMake(-p.headR, -p.headR, p.headR * 2, p.headR * 2));

    // 头发：上半圆 + 两侧鬓角
    CGContextSetFillColorWithColor(ctx, inkC.CGColor);
    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, 0, 0, p.headR * 1.02, M_PI, 2 * M_PI, false);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextFillEllipseInRect(ctx, CGRectMake(-p.headR * 1.02, -p.headR * 0.32, p.headR * 0.42, p.headR * 1.0));
    CGContextFillEllipseInRect(ctx, CGRectMake(p.headR * 0.60, -p.headR * 0.32, p.headR * 0.42, p.headR * 1.0));

    // 眼睛
    CGContextSetFillColorWithColor(ctx, inkC.CGColor);
    CGContextFillEllipseInRect(ctx, CGRectMake(-p.headR * 0.40, p.headR * 0.02, p.headR * 0.22, p.headR * 0.24));
    CGContextFillEllipseInRect(ctx, CGRectMake(p.headR * 0.18, p.headR * 0.02, p.headR * 0.22, p.headR * 0.24));

    // 笑
    CGContextSetStrokeColorWithColor(ctx, inkC.CGColor);
    CGContextSetLineWidth(ctx, MAX(1.0, p.headR * 0.10));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, 0, p.headR * 0.18, p.headR * 0.34, 0.18 * M_PI, 0.82 * M_PI, false);
    CGContextStrokePath(ctx);

    // 腮红
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:1.0 green:0.45 blue:0.55 alpha:0.35].CGColor);
    CGContextFillEllipseInRect(ctx, CGRectMake(-p.headR * 0.66, p.headR * 0.10, p.headR * 0.30, p.headR * 0.18));
    CGContextFillEllipseInRect(ctx, CGRectMake(p.headR * 0.36, p.headR * 0.10, p.headR * 0.30, p.headR * 0.18));

    CGContextRestoreGState(ctx);
}

@end

#pragma mark - 挂载

static JBDancerView *gDancer = nil;
static UIWindow *gHomeWindow = nil;      // 不持有，交给系统
static NSTimer *gWatchTimer = nil;
static CFTimeInterval gLastScanWarn = 0;

static void JBApplyPreferences(JBDancerView *view) {
    if (!view) return;
    view.enabled = JBBool("enabled", YES);
    view.styleIndex = JBNum("style", 0);
    view.speed = JBNum("speed", 1.0);
    view.colorIndex = JBNum("colorIdx", 0);
    view.sizePt = JBNum("size", 96);
    view.anchorXRatio = JBNum("anchorX", 50) / 100.0;
    view.bottomRatio = JBNum("bottom", 88) / 100.0;
    view.shadowOn = JBBool("shadow", YES);
    view.alpha = MAX(0.15, MIN(1.0, JBNum("opacity", 100) / 100.0));
}

static void JBLayoutDancer(JBDancerView *view, UIView *host) {
    if (!view || !host) return;
    CGRect bounds = host.bounds;
    CGFloat h = MAX(48.0, MIN(320.0, view.sizePt));
    CGFloat w = h * 0.95;
    CGFloat cx = bounds.size.width * view.anchorXRatio;
    CGFloat bottom = bounds.size.height * view.bottomRatio;
    view.frame = CGRectIntegral(CGRectMake(cx - w * 0.5, bottom - h, w, h));
    view.hidden = !view.enabled;
    view.backgroundColor = [UIColor clearColor];
    view.opaque = NO;
}

static BOOL JBLockScreenIsVisible(void) {
    Class managerClass = objc_getClass("SBLockScreenManager");
    if (!managerClass) return NO;
    SEL sharedSel = sel_registerName("sharedInstance");
    if (![managerClass respondsToSelector:sharedSel]) return NO;
    id manager = ((id (*)(id, SEL))objc_msgSend)((id)managerClass, sharedSel);
    if (!manager) return NO;
    SEL visibleSel = sel_registerName("isLockScreenVisible");
    if (![manager respondsToSelector:visibleSel]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(manager, visibleSel);
}

static BOOL JBViewTreeHasIcons(UIView *view, int depth) {
    if (!view || depth > 8) return NO;
    const char *name = object_getClassName(view);
    if (name && (strstr(name, "IconView") || strstr(name, "IconScrollView") || strstr(name, "IconListView") ||
                 strstr(name, "FolderView"))) {
        return YES;
    }
    for (UIView *sub in view.subviews) {
        if (JBViewTreeHasIcons(sub, depth + 1)) return YES;
    }
    return NO;
}

static NSArray *JBAllWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray *result = [NSMutableArray array];
    if (!app) return result;
    @try {
        NSArray *list = [app windows];
        if (list.count) [result addObjectsFromArray:list];
    } @catch (NSException *e) {
    }
    @try {
        for (UIScene *scene in [app connectedScenes]) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in [(UIWindowScene *)scene windows]) {
                if (![result containsObject:w]) [result addObject:w];
            }
        }
    } @catch (NSException *e) {
    }
    return result;
}

static UIWindow *JBFindHomeWindow(void) {
    NSArray *windows = JBAllWindows();
    if (windows.count == 0) return nil;
    if (gHomeWindow && [windows containsObject:gHomeWindow]) return gHomeWindow;
    gHomeWindow = nil;

    UIWindow *fallback = nil;
    for (UIWindow *window in windows) {
        const char *name = object_getClassName(window);
        if (!name) continue;
        if (strstr(name, "StatusBar") || strstr(name, "Keyboard") || strstr(name, "Alert") ||
            strstr(name, "Wallpaper") || strstr(name, "LockScreen") || strstr(name, "Passcode") ||
            strstr(name, "JBDancer")) {
            continue;
        }
        if (strstr(name, "HomeScreen")) {
            gHomeWindow = window;
            return window;
        }
        if (!fallback && window.windowLevel <= UIWindowLevelNormal + 0.5 && JBViewTreeHasIcons(window, 0)) {
            fallback = window;
        }
    }
    gHomeWindow = fallback;
    return fallback;
}

static void JBRefreshDancer(void) {
    if (!gDancer) {
        gDancer = [[JBDancerView alloc] initWithFrame:CGRectZero];
        JBLog("[deskdancer] dancer view created");
    }

    JBApplyPreferences(gDancer);

    UIWindow *window = JBFindHomeWindow();
    if (!window) {
        CFTimeInterval now = CACurrentMediaTime();
        if (now - gLastScanWarn > 10.0) {
            gLastScanWarn = now;
            NSArray *all = JBAllWindows();
            JBLog("[deskdancer] no home window, app=%s windows=%lu",
                  object_getClassName([UIApplication sharedApplication]), (unsigned long)all.count);
            for (UIWindow *w in all) {
                JBLog("[deskdancer]   %s level=%.0f hidden=%d size=%.0fx%.0f",
                      object_getClassName(w), w.windowLevel, (int)w.hidden,
                      w.bounds.size.width, w.bounds.size.height);
            }
        }
        return;
    }

    if (gDancer.superview != window) {
        [gDancer removeFromSuperview];
        [window addSubview:gDancer];
        JBLog("[deskdancer] attached to %s (level %.0f)", object_getClassName(window), window.windowLevel);
    }
    [window bringSubviewToFront:gDancer];

    JBLayoutDancer(gDancer, window);

    if (!gDancer.enabled) {
        [gDancer stopAnimating];
        return;
    }
    if (JBLockScreenIsVisible()) {
        [gDancer stopAnimating];
        return;
    }
    if (!gDancer.animating) [gDancer startAnimating];
}

@interface JBWatchdog : NSObject
@end

@implementation JBWatchdog
- (void)tick:(NSTimer *)timer {
    JBRefreshDancer();
}
@end

static JBWatchdog *gWatchdog = nil;

static void JBStartWatchdog(void *context) {
    if (gWatchTimer) return;
    gWatchdog = [[JBWatchdog alloc] init];
    gWatchTimer = [NSTimer timerWithTimeInterval:1.5 target:gWatchdog selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:gWatchTimer forMode:NSRunLoopCommonModes];
    JBRefreshDancer();
    JBLog("[deskdancer] watchdog started");
}

static void JBInstallDancer(UIViewController *controller) {
    (void)controller;
    JBRefreshDancer();
}

#pragma mark - 钩子

typedef struct { Class cls; IMP original; } JBHookEntry;

static JBHookEntry gAppearHooks[12];
static JBHookEntry gLayoutHooks[12];
static JBHookEntry gDisappearHooks[12];
static int gAppearCount = 0, gLayoutCount = 0, gDisappearCount = 0;

typedef void (*JBAppearIMP)(id, SEL, BOOL);
typedef void (*JBLayoutIMP)(id, SEL);
typedef void (*JBDisappearIMP)(id, SEL, BOOL);

static JBAppearIMP JBOriginalAppear(id self) {
    Class cls = object_getClass(self);
    for (int i = 0; i < gAppearCount; i++) {
        if (gAppearHooks[i].cls == cls) return (JBAppearIMP)gAppearHooks[i].original;
    }
    return NULL;
}

static JBLayoutIMP JBOriginalLayout(id self) {
    Class cls = object_getClass(self);
    for (int i = 0; i < gLayoutCount; i++) {
        if (gLayoutHooks[i].cls == cls) return (JBLayoutIMP)gLayoutHooks[i].original;
    }
    return NULL;
}

static JBDisappearIMP JBOriginalDisappear(id self) {
    Class cls = object_getClass(self);
    for (int i = 0; i < gDisappearCount; i++) {
        if (gDisappearHooks[i].cls == cls) return (JBDisappearIMP)gDisappearHooks[i].original;
    }
    return NULL;
}

static void JBHookAppear(id self, SEL _cmd, BOOL animated) {
    JBAppearIMP original = JBOriginalAppear(self);
    if (original) original(self, _cmd, animated);
    JBInstallDancer((UIViewController *)self);
}

static void JBHookLayout(id self, SEL _cmd) {
    JBLayoutIMP original = JBOriginalLayout(self);
    if (original) original(self, _cmd);
    JBInstallDancer((UIViewController *)self);
}

static void JBHookDisappear(id self, SEL _cmd, BOOL animated) {
    JBDisappearIMP original = JBOriginalDisappear(self);
    if (original) original(self, _cmd, animated);
    (void)animated;
    JBRefreshDancer();
}

static BOOL JBClassIsViewController(Class cls) {
    Class cursor = cls;
    int guard = 0;
    while (cursor && guard++ < 24) {
        if (cursor == [UIViewController class]) return YES;
        cursor = class_getSuperclass(cursor);
    }
    return NO;
}

static void JBSwizzle(Class cls, SEL sel, IMP replacement, JBHookEntry *store, int *count) {
    if (!cls || !sel || !replacement || !store || !count) return;
    if (*count >= 12) return;
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return;
    // 只替换"真正定义在本类"的实现，继承来的交给父类那一轮处理
    unsigned int methodCount = 0;
    Method *list = class_copyMethodList(cls, &methodCount);
    BOOL owns = NO;
    for (unsigned int i = 0; i < methodCount; i++) {
        if (method_getName(list[i]) == sel) { owns = YES; break; }
    }
    if (list) free(list);
    if (!owns) return;
    for (int i = 0; i < *count; i++) {
        if (store[i].cls == cls) return;
    }
    IMP original = method_setImplementation(method, replacement);
    if (!original) return;
    store[*count].cls = cls;
    store[*count].original = original;
    (*count)++;
    JBLog("[deskdancer] hooked %s -%s", class_getName(cls), sel_getName(sel));
}

static void JBInstallHooks(void *context) {
    int total = objc_getClassList(NULL, 0);
    if (total <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)total);
    if (!classes) return;
    total = objc_getClassList(classes, total);

    int matches = 0;
    for (int i = 0; i < total; i++) {
        Class cls = classes[i];
        const char *name = class_getName(cls);
        if (!name) continue;
        if (!strstr(name, "HomeScreen")) continue;
        if (!JBClassIsViewController(cls)) continue;
        matches++;
        JBSwizzle(cls, sel_registerName("viewDidAppear:"), (IMP)JBHookAppear, gAppearHooks, &gAppearCount);
        JBSwizzle(cls, sel_registerName("viewDidLayoutSubviews"), (IMP)JBHookLayout, gLayoutHooks, &gLayoutCount);
        JBSwizzle(cls, sel_registerName("viewWillDisappear:"), (IMP)JBHookDisappear, gDisappearHooks, &gDisappearCount);
    }
    free(classes);
    JBLog("[deskdancer] home screen candidates: %d, hooks: %d/%d/%d", matches, gAppearCount, gLayoutCount, gDisappearCount);
}

__attribute__((constructor)) static void JBDancerInit(void) {
    JBLog("[deskdancer] dylib loaded (1.0.2)");
    // 主线程 1 秒后开始看门狗：不依赖任何类名，直接找主屏幕窗口挂图层
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                     dispatch_get_main_queue(), NULL, JBStartWatchdog);
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                     dispatch_get_main_queue(), NULL, JBInstallHooks);
}
