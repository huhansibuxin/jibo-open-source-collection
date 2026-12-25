//
//  JBSRegionShot.m
//  JiboQuick
//
//  区域截屏：点面板里的「区域截屏」，先出一层可拖拽/缩放的选框，
//  确认后按选框把屏幕画面裁下来。
//
//  两个已经踩过的坑写在这里，别再改回去：
//  1) SpringBoard 里不能用 presentViewController —— 所有浮层一律自绘挂窗口。
//  2) 不能靠 renderInContext / drawViewHierarchy 抓前台 App 的画面：
//     别的进程的内容在 CALayerHost 里，那些 API 抓出来是空的。
//     这里在 SSScreenCapturer 上找返回 UIImage 的方法（签名可校验），
//     拿不到图就退回系统截图，绝不让功能静默失败，也绝不再调私有 C 函数。
//

#import "JBSQuick.h"
#import "JBSQuickController.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <QuartzCore/QuartzCore.h>

#pragma mark - 取图

/* 取屏幕图像：只走 Objective-C 方法，绝不直接调私有 C 函数。
 * 1.3.14 用 _UIRenderDisplay 取图，真机点保存直接把 SpringBoard 带崩了，
 * 那条路是 C 函数、签名对不上就是内存踩坏，没有任何办法兜住。
 * 这里改成在 SSScreenCapturer 上找"返回对象、无参、名字带 image/snapshot"
 * 的方法：方法签名能校验返回类型，拿到的对象还要再判是不是 UIImage。 */
static UIImage *JBSGrabScreenImage(void) {
    static BOOL dumped = NO;
    Class cls = objc_getClass("SSScreenCapturer");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        cls = objc_getClass("SSScreenCapturer");
    }
    if (!cls) return nil;

    id target = nil;
    for (NSString *selName in @[@"sharedInstance", @"mainScreenCapturer",
                                @"sharedScreenCapturer", @"defaultCapturer"]) {
        SEL sel = NSSelectorFromString(selName);
        if (![(id)cls respondsToSelector:sel]) continue;
        target = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
        if (target) break;
    }
    if (!target) target = (id)cls;

    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(target), &n);
    if (!dumped && ms) {
        dumped = YES;
        NSMutableString *names = [NSMutableString string];
        for (unsigned int i = 0; i < n; i++) [names appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
        JBSQuickLog(@"区域截图：SSScreenCapturer 方法 = %@", names);
    }
    UIImage *found = nil;
    for (unsigned int i = 0; i < n && !found; i++) {
        SEL sel = method_getName(ms[i]);
        NSString *name = NSStringFromSelector(sel).lowercaseString;
        if (!([name containsString:@"image"] || [name containsString:@"snapshot"])) continue;
        char ret[16] = {0};
        method_getReturnType(ms[i], ret, sizeof(ret));
        if (ret[0] != '@') continue;
        if (method_getNumberOfArguments(ms[i]) != 2) continue;   /* 只要无参的 */
        @try {
            id r = ((id (*)(id, SEL))objc_msgSend)(target, sel);
            if ([r isKindOfClass:UIImage.class]) {
                found = r;
                JBSQuickLog(@"区域截图：取图走 -%@", name);
            }
        } @catch (id e) {
            JBSQuickLog(@"区域截图：-%@ 抛异常 %@", name, e);
        }
    }
    if (ms) free(ms);
    return found;
}

/* 给长截图用的取图出口：同一台 SSScreenCapturer，避免两套取图逻辑各错一处 */
UIImage *JBSQuickCaptureScreen(void) {
    return JBSGrabScreenImage();
}

static void JBSTriggerSystemShot(void) {
    Class cls = objc_getClass("SSScreenCapturer");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        cls = objc_getClass("SSScreenCapturer");
    }
    if (!cls) {
        JBSQuickLog(@"区域截图：没有 SSScreenCapturer，无法兜底截屏");
        return;
    }
    SEL sel = NSSelectorFromString(@"takeScreenshot");
    if ([(id)cls respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)((id)cls, sel);
        JBSQuickLog(@"区域截图：已退化为系统全屏截屏");
    }
}

/* 第二手：把当前 scene 里 SpringBoard 自己的窗口按层级画下来。
 * 桌面、设置页、面板这些场景是完整的（都在本进程里渲染）；
 * 前台是别的 App 时只有本进程的层，内容会缺，但至少不崩、也有东西可存。
 * 只用公开的 drawViewHierarchyInRect，不碰任何私有 C 函数。 */
static UIImage *JBSRenderSceneWindows(CGSize screen) {
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:screen
                                                                              format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        NSArray<UIWindow *> *windows = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class]) continue;
            if (s.activationState != UISceneActivationStateForegroundActive) continue;
            windows = ((UIWindowScene *)s).windows;
            break;
        }
        NSArray<UIWindow *> *sorted = [windows sortedArrayUsingComparator:
            ^NSComparisonResult(UIWindow *a, UIWindow *b) {
                if (a.windowLevel == b.windowLevel) return NSOrderedSame;
                return a.windowLevel < b.windowLevel ? NSOrderedAscending : NSOrderedDescending;
            }];
        for (UIWindow *w in sorted) {
            if (w.hidden || w.alpha < 0.01) continue;
            [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:NO];
        }
    }];
}

/* 按屏幕坐标的选框裁剪；比例按图像实际尺寸和屏幕 pt 换算，不假设等于 pts*scale。
 * 入参是 UIImage，先转 CGImage 再切，切完再包回 UIImage。 */
static UIImage *JBSCropFromImage(UIImage *src, CGRect rect, CGSize screen) {
    if (!src || screen.width <= 0 || screen.height <= 0) return nil;
    CGImageRef cg = src.CGImage;
    if (!cg) return nil;
    CGFloat sx = (CGFloat)CGImageGetWidth(cg) / screen.width;
    CGFloat sy = (CGFloat)CGImageGetHeight(cg) / screen.height;
    CGRect px = CGRectMake(rect.origin.x * sx, rect.origin.y * sy,
                           rect.size.width * sx, rect.size.height * sy);
    px = CGRectIntersection(px, CGRectMake(0, 0, CGImageGetWidth(cg), CGImageGetHeight(cg)));
    if (px.size.width < 1 || px.size.height < 1) return nil;
    CGImageRef crop = CGImageCreateWithImageInRect(cg, px);
    if (!crop) return nil;
    UIImage *img = [UIImage imageWithCGImage:crop scale:src.scale orientation:src.imageOrientation];
    CGImageRelease(crop);
    return img;
}

static NSString *JBSShotPath(void) {
    NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:nil error:NULL];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyyMMdd-HHmmss";
    return [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"region-%@.png", [f stringFromDate:NSDate.date]]];
}

#pragma mark - 轻提示

/* 这个宿主里 UIAlertController 经常不显示，提示一律自绘。 */
/* 全插件共用的一条轻提示（窗口自绘，不走 presentViewController） */
void JBSToastShow(NSString *text) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.windowLevel = UIWindowLevelAlert + 30;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = root;
    w.hidden = NO;

    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    CGSize max = CGSizeMake(UIScreen.mainScreen.bounds.size.width - 100, 200);
    CGSize need = [label sizeThatFits:max];
    CGFloat pw = need.width + 36, ph = need.height + 24;
    UIView *bg = [[UIView alloc] initWithFrame:CGRectMake((UIScreen.mainScreen.bounds.size.width - pw) / 2,
                                                          UIScreen.mainScreen.bounds.size.height * 0.42,
                                                          pw, ph)];
    bg.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
    bg.layer.cornerRadius = 12;
    bg.clipsToBounds = YES;
    label.frame = CGRectMake(18, 12, need.width, need.height);
    [bg addSubview:label];
    [root.view addSubview:bg];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ bg.alpha = 0; } completion:^(BOOL finished) {
            w.hidden = YES;
        }];
    });
}

#pragma mark - 选区面板

/* 交互按用户定的来：进面板后单指按下去自己划一个方块，抬手即截，
 * 不做四角把手、不做底部按钮那种拖拉式选框 —— 要的就是"划一下就完事"。
 * 左上角留一个 ✕ 退出，防止误触后出不来。 */
@interface JBSRegionShotPanel : UIViewController
@end

static UIWindow *gShotWindow = nil;
static JBSRegionShotPanel *gShotPanel = nil;

@implementation JBSRegionShotPanel {
    UIView *_dim;
    UIView *_box;
    UILabel *_sizeLabel;
    UILabel *_hint;
    CGPoint _origin;
    BOOL _drawing;
    BOOL _finished;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    CGSize screen = UIScreen.mainScreen.bounds.size;

    _dim = [[UIView alloc] initWithFrame:self.view.bounds];
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.38];
    _dim.userInteractionEnabled = NO;
    [self.view addSubview:_dim];

    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.fillRule = kCAFillRuleEvenOdd;
    mask.fillColor = UIColor.blackColor.CGColor;
    _dim.layer.mask = mask;

    _box = [[UIView alloc] initWithFrame:CGRectZero];
    _box.backgroundColor = UIColor.clearColor;
    _box.layer.borderWidth = 1.5;
    _box.layer.borderColor = UIColor.whiteColor.CGColor;
    _box.hidden = YES;
    _box.userInteractionEnabled = NO;
    [self.view addSubview:_box];

    _sizeLabel = [[UILabel alloc] init];
    _sizeLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    _sizeLabel.textColor = UIColor.whiteColor;
    _sizeLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.62];
    _sizeLabel.textAlignment = NSTextAlignmentCenter;
    _sizeLabel.layer.cornerRadius = 4;
    _sizeLabel.clipsToBounds = YES;
    _sizeLabel.hidden = YES;
    [self.view addSubview:_sizeLabel];

    _hint = [[UILabel alloc] init];
    _hint.text = @"单指划出要截的区域，抬手即截";
    _hint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    _hint.textColor = [UIColor colorWithWhite:1 alpha:0.9];
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.frame = CGRectMake(0, 64, screen.width, 24);
    [self.view addSubview:_hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(screen.width - 60, 44, 44, 44);
    [close setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    close.tintColor = UIColor.whiteColor;
    close.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    close.layer.cornerRadius = 22;
    [close addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                                   initWithTarget:self action:@selector(fingerPanned:)];
    pan.minimumNumberOfTouches = 1;
    pan.maximumNumberOfTouches = 1;
    [self.view addGestureRecognizer:pan];

    [self updateDimMask:CGRectZero];
}

- (void)updateDimMask:(CGRect)hole {
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:self.view.bounds];
    if (!CGRectIsEmpty(hole)) [path appendPath:[UIBezierPath bezierPathWithRect:hole]];
    CAShapeLayer *mask = (CAShapeLayer *)_dim.layer.mask;
    mask.path = path.CGPath;
}

- (void)fingerPanned:(UIPanGestureRecognizer *)pan {
    if (_finished) return;
    CGPoint p = [pan locationInView:self.view];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _drawing = YES;
        _origin = p;
        _box.hidden = NO;
        _sizeLabel.hidden = NO;
        _hint.hidden = YES;
        _box.frame = CGRectMake(p.x, p.y, 0, 0);
        [self updateDimMask:CGRectZero];
        return;
    }
    if (!_drawing) return;

    CGFloat x0 = MIN(_origin.x, p.x), x1 = MAX(_origin.x, p.x);
    CGFloat y0 = MIN(_origin.y, p.y), y1 = MAX(_origin.y, p.y);
    x0 = MAX(0, x0); y0 = MAX(0, y0);
    x1 = MIN(self.view.bounds.size.width, x1);
    y1 = MIN(self.view.bounds.size.height, y1);
    CGRect box = CGRectMake(x0, y0, x1 - x0, y1 - y0);
    _box.frame = box;
    [self updateDimMask:box];

    CGFloat scale = UIScreen.mainScreen.scale;
    _sizeLabel.text = [NSString stringWithFormat:@" %ld × %ld ",
                       (long)llround(box.size.width * scale),
                       (long)llround(box.size.height * scale)];
    CGSize need = [_sizeLabel sizeThatFits:CGSizeMake(320, 40)];
    CGFloat ly = y0 - need.height - 8;
    if (ly < 8) ly = y1 + 8;
    _sizeLabel.frame = CGRectMake(round((x0 + x1) / 2 - need.width / 2), ly, need.width, need.height);

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        _drawing = NO;
        /* 太小当作误触，留在面板里等重划，不直接截 */
        if (box.size.width < 32 || box.size.height < 32) {
            _box.hidden = YES;
            _sizeLabel.hidden = YES;
            _hint.hidden = NO;
            _hint.text = @"框太小了，再划一次";
            [self updateDimMask:CGRectZero];
            return;
        }
        _finished = YES;
        [self captureWithRect:box];
    }
}

- (void)captureWithRect:(CGRect)rect {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    JBSQuickLog(@"区域截图：选区 %.0f,%.0f %.0f×%.0f",
                rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    [self closeUIKeepHandleHidden];

    /* 先把选框和遮罩撤掉，等一帧再抓图 —— 否则框和黑罩会一起被截进去 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIImage *full = JBSGrabScreenImage();
        if (!full) {
            full = JBSRenderSceneWindows(screen);
            JBSQuickLog(@"区域截图：抓图退到窗口渲染（%@）", full ? @"有成图" : @"也没成");
        }
        UIImage *cropped = JBSCropFromImage(full, rect, screen);

        if (!cropped) {
            [[JBSQuickController shared] restoreHandleAfterRegionShot];
            JBSToastShow(@"这台机器取不到屏幕图像，已改成全屏截图");
            JBSTriggerSystemShot();
            return;
        }
        UIPasteboard.generalPasteboard.image = cropped;
        NSString *path = JBSShotPath();
        NSData *png = UIImagePNGRepresentation(cropped);
        BOOL wrote = png && [png writeToFile:path atomically:YES];
        UIImageWriteToSavedPhotosAlbum(cropped, nil, NULL, NULL);
        JBSQuickLog(@"区域截图：完成 %ld×%ld 落盘=%@ (%d)",
                    (long)llround(cropped.size.width), (long)llround(cropped.size.height), path, wrote);
        [[JBSQuickController shared] restoreHandleAfterRegionShot];
        JBSToastShow(@"选区已复制到剪贴板");
    });
}

- (void)cancelTapped {
    if (_finished) return;
    JBSQuickLog(@"区域截图：取消");
    [self closeUIKeepHandleHidden];
    [[JBSQuickController shared] restoreHandleAfterRegionShot];
}

- (void)closeUIKeepHandleHidden {
    UIWindow *w = gShotWindow;
    gShotWindow = nil;
    w.hidden = YES;
    /* 不要在抬手/回调里立刻把 window 和自身释放掉 —— 手势和动画还挂着引用，
     * 当场置 nil 是这类"点一下就注销"的经典死法。留 2 秒自然退场。 */
    JBSRegionShotPanel *panel = gShotPanel;
    gShotPanel = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        (void)panel;
        (void)w;
    });
}

@end

#pragma mark - 入口

BOOL JBSQuickRegionShotOpen(void) {
    if (gShotWindow) return NO;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    if (!scene) {
        JBSQuickLog(@"区域截图：没有前台 scene");
        return NO;
    }
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 20;
    JBSRegionShotPanel *vc = [JBSRegionShotPanel new];
    w.rootViewController = vc;
    w.hidden = NO;
    gShotWindow = w;
    gShotPanel = vc;
    [[JBSQuickController shared] hideHandleForRegionShot];
    JBSQuickLog(@"区域截图：选区面板已弹出");
    return YES;
}
