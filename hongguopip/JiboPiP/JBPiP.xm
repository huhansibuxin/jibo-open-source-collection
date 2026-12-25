// 点悬浮球 → 调用红果自己的画中画管理器开/关小窗
#import <UIKit/UIKit.h>
#import "JBPrefs.h"

@interface FQVPictureInPictureManager : NSObject
- (void)preparePictureInPicture;
- (void)startPictureInPicture;
- (void)stopPictureInPicture;
- (void)stopAndRestore;
@end

static NSString *JBLogPathPip(void) {
    static NSString *p;
    if (p) return p;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    p = docs ? [docs stringByAppendingPathComponent:@"JiboPiP.log"] : @"/tmp/JiboPiP.log";
    return p;
}
static void JBLogPip(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[红果增强] %@", m);
    @autoreleasepool {
        NSString *p = JBLogPathPip();
        NSData *d = [[m stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *a = [fm attributesOfItemAtPath:p error:NULL];
        if (a && [a fileSize] > 200 * 1024) { [d writeToFile:p atomically:YES]; return; }
        if (![fm fileExistsAtPath:p]) { [d writeToFile:p atomically:YES]; return; }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        @try { [fh seekToEndOfFile]; [fh writeData:d]; } @catch (NSException *e) { (void)e; } @finally { [fh closeFile]; }
    }
}

static __unsafe_unretained FQVPictureInPictureManager *gPipMgr;
static BOOL gPipRunning;

@interface JBPiPBallView : UIView
@end

@implementation JBPiPBallView
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect r = CGRectInset(self.bounds, 1.0, 1.0);
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0.98 green:0.30 blue:0.20 alpha:1.0].CGColor);
    CGContextFillEllipseInRect(ctx, r);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.85].CGColor);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextStrokeEllipseInRect(ctx, r);
    NSString *t = gPipRunning ? @"关" : @"窗";
    NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy],
                            NSForegroundColorAttributeName: [UIColor whiteColor]};
    CGSize s = [t sizeWithAttributes:attrs];
    [t drawAtPoint:CGPointMake((self.bounds.size.width - s.width) * 0.5,
                               (self.bounds.size.height - s.height) * 0.5) withAttributes:attrs];
}
@end

@interface JBPiPBallWindow : UIWindow
@end
@implementation JBPiPBallWindow
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *v in self.subviews) {
        if (!v.hidden && v.alpha > 0.01 && CGRectContainsPoint(v.frame, point)) return YES;
    }
    return NO;
}
@end

@interface JBPiPBall : NSObject
@property (nonatomic, strong) JBPiPBallWindow *win;
@property (nonatomic, strong) JBPiPBallView *ball;
@property (nonatomic, assign) CGPoint touchOffset;
@end

@implementation JBPiPBall

+ (instancetype)shared {
    static JBPiPBall *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[JBPiPBall alloc] init]; });
    return s;
}

- (CGFloat)side { return 46.0; }

- (void)show {
    if (self.win) { self.win.hidden = NO; return; }
    UIWindowScene *scene = nil;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)sc; break; }
    }
    JBPiPBallWindow *w = scene ? [[JBPiPBallWindow alloc] initWithWindowScene:scene]
                               : [[JBPiPBallWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    w.windowLevel = UIWindowLevelAlert + 5;
    w.backgroundColor = [UIColor clearColor];
    w.rootViewController = [[UIViewController alloc] init];
    w.rootViewController.view.backgroundColor = [UIColor clearColor];

    CGFloat side = [self side];
    CGFloat x = [JBPrefs doubleKey:"JBFreeX" default:-1];
    CGFloat y = [JBPrefs doubleKey:"JBFreeY" default:420];
    CGRect f = CGRectMake(x < 0 ? 8 : x, y, side, side);
    JBPiPBallView *ball = [[JBPiPBallView alloc] initWithFrame:f];
    ball.backgroundColor = [UIColor clearColor];
    ball.userInteractionEnabled = YES;
    [w addSubview:ball];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
    [ball addGestureRecognizer:pan];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap)];
    [ball addGestureRecognizer:tap];

    self.win = w; self.ball = ball;
    w.hidden = NO;
    [ball setNeedsDisplay];
}

- (void)hide {
    self.win.hidden = YES;
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view;
    CGPoint p = [g translationInView:v.superview];
    CGPoint np = CGPointMake(v.center.x + p.x, v.center.y + p.y);
    CGFloat half = v.bounds.size.width * 0.5;
    CGFloat maxX = v.superview.bounds.size.width - half;
    CGFloat maxY = v.superview.bounds.size.height - half;
    np.x = MAX(half, MIN(maxX, np.x));
    np.y = MAX(half + 20.0, MIN(maxY, np.y));
    v.center = np;
    [g setTranslation:CGPointZero inView:v.superview];
    if (g.state == UIGestureRecognizerStateEnded) {
        NSUserDefaults *d = [JBPrefs defaults];
        [d setDouble:v.frame.origin.x forKey:@"JBFreeX"];
        [d setDouble:v.frame.origin.y forKey:@"JBFreeY"];
        [d synchronize];
    }
}

- (void)onTap {
    if (gPipRunning) {
        if (gPipMgr && [gPipMgr respondsToSelector:@selector(stopPictureInPicture)]) {
            [gPipMgr stopPictureInPicture];
            JBLogPip(@"已调用 usePip stopPictureInPicture");
            gPipRunning = NO;
            [self.ball setNeedsDisplay];
            return;
        }
        JBLogPip(@"没有 PiP 管理器，无法关闭");
        return;
    }
    BOOL ok = NO;
    if (gPipMgr && [gPipMgr respondsToSelector:@selector(startPictureInPicture)]) {
        @try {
            if ([gPipMgr respondsToSelector:@selector(preparePictureInPicture)]) [gPipMgr preparePictureInPicture];
            [gPipMgr startPictureInPicture];
            ok = YES;
            JBLogPip(@"已调用红果 PiP startPictureInPicture");
        } @catch (NSException *e) { JBLogPip(@"PiP 调用异常 %@", e.reason); }
    }
    if (!ok) {
        JBLogPip(@"还没捕获到 FQVPictureInPictureManager（管理器未创建）");
    }
    gPipRunning = ok;
    [self.ball setNeedsDisplay];
}
@end

%hook FQVPictureInPictureManager

- (instancetype)init {
    id r = %orig;
    if (r) { gPipMgr = (id)r; JBLogPip(@"捕获 PiP 管理器 %p", r); }
    return r;
}

- (void)preparePictureInPicture {
    gPipMgr = self;
    %orig;
}

- (void)startPictureInPicture {
    gPipMgr = self;
    gPipRunning = YES;
    JBLogPip(@"红果内部已在开小窗");
    %orig;
}

- (void)stopPictureInPicture {
    gPipRunning = NO;
    %orig;
}

%end

static void JBSyncBall(void) {
    BOOL on = [JBPrefs boolKey:"JBShowBall" default:YES];
    if (on) { [[JBPiPBall shared] show]; }
    else { [[JBPiPBall shared] hide]; }
}

%ctor {
    JBLogPip(@"小窗悬浮球模块加载");
    static dispatch_source_t t;
    t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                              (uint64_t)(1.0 * NSEC_PER_SEC), (uint64_t)(0.3 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(t, ^{ JBSyncBall(); });
    dispatch_resume(t);
}
