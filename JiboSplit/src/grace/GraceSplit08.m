#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <os/lock.h>
#import <stdint.h>
#import <string.h>
#import <time.h>






static NSString *gsDecodeString(const uint8_t *cipher, NSInteger length,
                                NSInteger step, NSInteger seed) {
    char buffer[64];
    for (NSInteger i = 0; i < length; i++) {
        buffer[i] = (char)((i * step + seed) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}


BOOL gsItemResizing(_G573996df *item) {
    return item.resizing;
}

void gsSidebarPanelResetAnimation(_G554d6b94 *sidebar) {
    sidebar.panel.transform = CGAffineTransformIdentity;
    sidebar.panel.alpha = 1.0;
}

void gsSetCellControlsVisible(_Ga28eeb66 *cell, BOOL show) {
    if (!show && cell.controls.hidden) {
        return;
    }
    NSUInteger seq = cell.controlsSeq + 1;
    cell.controlsSeq = seq;
    if (show) {
        cell.controls.hidden = NO;
    }
    [UIView animateWithDuration:0.18 animations:^{
        gsCellControlsAlphaAnimation(cell, show);
    } completion:^(BOOL finished) {
        gsCellControlsHideCompletion(cell, seq, show);
    }];
    if (show) {
        __weak _Ga28eeb66 *weakCell = cell;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000000000),
                       dispatch_get_main_queue(), ^{
            gsCellControlsAutoHide(weakCell, seq);
        });
    }
}

void gsSidebarPanelSlideOutAnimation(_G554d6b94 *sidebar, double offset) {
    sidebar.panel.transform = CGAffineTransformMakeTranslation(offset, 0);
    sidebar.panel.alpha = 0;
}

void gsSidebarPanelCloseCompletion(_G554d6b94 *sidebar, NSUInteger seq) {
    if (sidebar.seq != seq) {
        return;
    }
    sidebar.expanded = NO;
    sidebar.closing = NO;
    sidebar.panel.transform = CGAffineTransformIdentity;
    sidebar.panel.alpha = 1.0;
    sidebar.flashing = YES;
    sidebar.flashSeq = sidebar.flashSeq + 1;
    gsLayoutSidebar(YES);
    if (!sidebar.window.hidden) {
        sidebar.bar.alpha = 0;
        [UIView animateWithDuration:0.12 animations:^{
            gsSidebarBarAlphaAnimation(sidebar);
        }];
        gsSidebarFlashBar(sidebar);
    }
}

void gsSidebarBarAlphaAnimation(_G554d6b94 *sidebar) {
    sidebar.bar.alpha = gsSidebarBarAlpha(sidebar);
}

double gsSidebarBarAlpha(_G554d6b94 *sidebar) {
    if (sidebar.hint || sidebar.touching) {
        return 0.85;
    }
    return sidebar.flashing ? 0.85 : 0.45;
}

void gsSidebarFlashBar(_G554d6b94 *sidebar) {
    NSUInteger seq = sidebar.flashSeq + 1;
    sidebar.flashSeq = seq;
    sidebar.flashing = YES;
    gsUpdateSidebarBar(sidebar);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450000000),
                   dispatch_get_main_queue(), ^{
        gsSidebarFlashEnd(sidebar, seq);
    });
}

NSComparisonResult gsShelvedAtComparator(_G573996df *a, _G573996df *b) {
    if (b.shelvedAt < a.shelvedAt) {
        return NSOrderedAscending;
    }
    return a.shelvedAt < b.shelvedAt ? NSOrderedDescending : NSOrderedSame;
}

void gsLayoutSidebar(BOOL rebuildCells) {
    _G554d6b94 *sidebar = gsPanel;
    if (!sidebar.window) {
        return;
    }
    BOOL hasMinimized = NO;
    for (_G573996df *item in gsItemsByBundle.allValues) {
        if (item.window && item.minimized) {
            hasMinimized = YES;
            break;
        }
    }
    if (!hasMinimized) {
        sidebar.closing = NO;
        sidebar.expanded = NO;
        if (!sidebar.hint) {
            sidebar.window.hidden = YES;
            return;
        }
    }
    sidebar.window.hidden = NO;
    GSWindowLayout layout = gsWindowGeom(sidebar.window);
    sidebar.hostSeen = layout.orientation;
    double centerY = MAX(70.0, layout.size.height * sidebar.y);
    centerY = MIN(centerY, layout.size.height - 50.0);
    sidebar.y = centerY / layout.size.height;
    NSArray *cells = rebuildCells ? sidebar.cells : @[];
    double contentH = 16.0;
    if (cells.count) {
        double y = 14.0;
        for (_Ga28eeb66 *cell in cells) {
            _G573996df *item = cell.item;
            CGSize screen = gsFixedSize();
            BOOL landscape = (NSUInteger)(item.orientation - 3) < 2;
            double sceneW = landscape ? screen.height : screen.width;
            double sceneH = landscape ? screen.width : screen.height;
            double scale = 112.0 / sceneW;
            double cellH = round(sceneH * scale);
            cell.frame = CGRectMake(14.0, y, 112.0, cellH);
            cell.clip.frame = cell.bounds;
            cell.shield.frame = cell.bounds;
            double radius = MAX(8.0, round(scale * gsDisplayCornerRadius() * 10.0) / 10.0);
            cell.clip.layer.cornerRadius = radius;
            cell.shield.layer.cornerRadius = radius;
            cell.layer.shadowPath =
                [UIBezierPath bezierPathWithRoundedRect:cell.bounds
                                           cornerRadius:radius].CGPath;
            double dotsH = 112.0;
            if (!landscape) {
                dotsH = MIN(MAX(10.0, round(scale * 54.0)), 24.0);
            }
            [cell.dots sizeToFit];
            cell.dots.center = CGPointMake(56.0, dotsH * 0.5);
            double badgeY = cellH - 8.0 - 26.0;
            cell.badge.frame = CGRectMake(43.0, badgeY, 26.0, 26.0);
            cell.controls.center = CGPointMake(56.0, MAX(16.0, cell.dots.center.y));
            cell.dotsBottom = MAX(26.0, dotsH + 12.0);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            cell.ring.frame = cell.bounds;
            cell.ringMask.frame = cell.bounds;
            cell.ringMask.path =
                [UIBezierPath bezierPathWithRoundedRect:CGRectInset(cell.bounds, 1.5, 1.5)
                                           cornerRadius:MAX(1.0, radius - 1.5)].CGPath;
            double gradientSize = ceil(hypot(112.0, cellH));
            cell.ringGradient.bounds = CGRectMake(0, 0, gradientSize, gradientSize);
            cell.ringGradient.position = CGPointMake(56.0, cellH * 0.5);
            [CATransaction commit];
            UIView *sceneView = item.sceneView;
            if (sceneView && item.window.hidden && sceneView.superview != cell.clip) {
                [cell.clip insertSubview:sceneView atIndex:0];
            }
            if (sceneView.superview == cell.clip) {
                sceneView.transform = CGAffineTransformIdentity;
                sceneView.bounds = CGRectMake(0, 0, sceneW, sceneH);
                sceneView.center = CGPointMake(56.0, cellH * 0.5);
                sceneView.transform = CGAffineTransformMakeScale(scale, scale);
            }
            y += cellH + 12.0;
        }
        contentH = y - 12.0 + 14.0;
    }
    if (rebuildCells) {
        sidebar.contentH = contentH;
    }
    contentH = sidebar.contentH;
    if (!sidebar.expanded) {
        double x = sidebar.right ? layout.size.width - 24.0 : 0;
        gsPlaceSidebarWindow(CGRectMake(x, round(centerY - 50.0), 24.0, 100.0),
                             sidebar.window, sidebar.root);
        sidebar.panel.hidden = YES;
        sidebar.barArea.hidden = NO;
        sidebar.barArea.frame = sidebar.root.bounds;
        gsUpdateSidebarBar(sidebar);
    } else {
        double panelH = MIN(contentH, layout.size.height - 90.0);
        double top = MAX(44.0, centerY - panelH * 0.5);
        top = MIN(top, layout.size.height - 30.0 - panelH);
        double x = sidebar.right ? layout.size.width - 140.0 - 2.0 : 2.0;
        gsPlaceSidebarWindow(CGRectMake(x, round(top), 140.0, panelH),
                             sidebar.window, sidebar.root);
        sidebar.barArea.hidden = YES;
        sidebar.panel.hidden = NO;
        sidebar.panel.bounds = CGRectMake(0, 0, 140.0, panelH);
        sidebar.panel.center = CGPointMake(70.0, panelH * 0.5);
        sidebar.scroll.frame = CGRectMake(0, 0, 140.0, panelH);
        sidebar.scroll.contentSize = CGSizeMake(140.0, contentH);
    }
}

void gsPlaceSidebarWindow(CGRect frame, UIWindow *window, UIView *root) {
    GSWindowLayout layout = gsWindowGeom(window);
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGRect applied = CGRectApplyAffineTransform(
        CGRectMake(0, 0, frame.size.width, frame.size.height), layout.snapped);
    window.frame = CGRectMake(
        round(layout.snapped.tx + center.y * layout.snapped.c +
              center.x * layout.snapped.a - applied.size.width * 0.5),
        round(layout.snapped.ty + center.y * layout.snapped.d +
              center.x * layout.snapped.b - applied.size.height * 0.5),
        applied.size.width, applied.size.height);
    root.transform = CGAffineTransformIdentity;
    root.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    root.center = CGPointMake(applied.size.width * 0.5, applied.size.height * 0.5);
    root.transform = layout.snapped;
}

void gsUpdateSidebarBar(_G554d6b94 *sidebar) {
    BOOL active = sidebar.hint || sidebar.touching || sidebar.flashing;
    double width = active ? 5.0 : 3.5;
    double height = active ? 64.0 : 56.0;
    sidebar.bar.bounds = CGRectMake(0, 0, width, height);
    sidebar.bar.layer.cornerRadius = width * 0.5;
    double x = sidebar.right ? 20.0 - width * 0.5 : width * 0.5 + 4.0;
    sidebar.bar.center = CGPointMake(x, 50.0);
    sidebar.bar.backgroundColor =
        [UIColor colorWithWhite:active ? 0.32 : 0.55 alpha:1.0];
    sidebar.bar.alpha = gsSidebarBarAlpha(sidebar);
}

void gsCellControlsAlphaAnimation(_Ga28eeb66 *cell, BOOL show) {
    cell.controls.alpha = show ? 1.0 : 0;
    cell.dots.alpha = show ? 0 : 1.0;
}

void gsCellControlsHideCompletion(_Ga28eeb66 *cell, NSUInteger seq, BOOL show) {
    if (!show && cell.controlsSeq == seq) {
        cell.controls.hidden = YES;
    }
}

void gsCellControlsAutoHide(_Ga28eeb66 *cell, NSUInteger seq) {
    if (cell && cell.controlsSeq == seq) {
        gsSetCellControlsVisible(cell, NO);
    }
}

void gsSidebarFlashEnd(_G554d6b94 *sidebar, NSUInteger seq) {
    if (sidebar.flashSeq != seq) {
        return;
    }
    sidebar.flashing = NO;
    [UIView animateWithDuration:0.4 animations:^{
        gsSidebarBarRefreshAnimation(sidebar);
    }];
}

void gsSidebarBarRefreshAnimation(_G554d6b94 *sidebar) {
    gsUpdateSidebarBar(sidebar);
}

void gsBuildGammaTable(void) {
    for (int i = 0; i < 1024; i++) {
        int value = (int)lround(((double)(i - 384) * 255.0) / 510.0);
        if (value > 254) {
            value = 255;
        }
        gsGammaTable[i] = (uint8_t)(value < 0 ? 0 : value);
    }
}

void gsFadeDotsOut(UIImageView *dots, BOOL (^shouldStayOut)(void)) {
    if (!dots) {
        return;
    }
    NSUInteger seq = [objc_getAssociatedObject(dots, &gsDotsSeqKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(dots, &gsDotsSeqKey, @(seq), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!objc_getAssociatedObject(dots, &gsDotsOutKey)) {
        objc_setAssociatedObject(dots, &gsDotsOutKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        double opacity = 0;
        if (dots.layer.presentationLayer && dots.window) {
            opacity = dots.layer.presentationLayer.opacity;
        }
        [dots.layer removeAnimationForKey:@"hxsDotsIn"];
        CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
        animation.fromValue = @(opacity);
        animation.toValue = @0;
        animation.duration = 0.15;
        animation.fillMode = kCAFillModeForwards;
        animation.removedOnCompletion = NO;
        [dots.layer addAnimation:animation forKey:@"hxsDotsOut"];
    }
    gsScheduleDotsFadeIn(0.2, dots, seq, shouldStayOut);
}

UIImage *gsDotsImage(CGFloat dotSize) {
    if (!gsDotsImageCache) {
        gsDotsImageCache = [NSMutableDictionary dictionary];
    }
    double size = MAX(6.0, round(dotSize));
    UIImage *image = gsDotsImageCache[@(size)];
    if (!image) {
        double spacing = size * 0.275;
        double dot = size * 0.45;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(ceil(dot * 2.0 + spacing + 2.0), ceil(spacing + 2.0))];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            gsDrawDots(dot, spacing);
        }];
        image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        gsDotsImageCache[@(size)] = image;
        image = gsDotsImageCache[@(size)];
    }
    return image;
}

CGAffineTransform gsLookTransform(CGFloat width, CGFloat height, _G573996df *item,
                                  CGAffineTransform transform) {
    double look = item.look > 0 ? item.look : 1.0;
    if (fabs(look - 1.0) < 0.0005) {
        return transform;
    }
    CGPoint anchor = item.lookAnchor;
    CGAffineTransform scale = CGAffineTransformMakeScale(look, look);
    CGAffineTransform move = CGAffineTransformMakeTranslation(
        (1.0 - look) * width * (anchor.x - 0.5),
        (1.0 - look) * height * (anchor.y - 0.5));
    return CGAffineTransformConcat(CGAffineTransformConcat(scale, move), transform);
}

void gsScheduleDotsFadeIn(double delay, UIImageView *dots, NSUInteger seq,
                          BOOL (^shouldStayOut)(void)) {
    __weak UIImageView *weakDots = dots;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * 1000000000.0)),
                   dispatch_get_main_queue(), ^{
        gsDotsFadeIn(weakDots, seq, shouldStayOut);
    });
}

void gsDotsFadeIn(UIImageView *dots, NSUInteger seq, BOOL (^shouldStayOut)(void)) {
    if (!dots) {
        return;
    }
    if ([objc_getAssociatedObject(dots, &gsDotsSeqKey) unsignedIntegerValue] != seq) {
        return;
    }
    if (shouldStayOut && shouldStayOut()) {
        gsScheduleDotsFadeIn(0.1, dots, seq, shouldStayOut);
        return;
    }
    objc_setAssociatedObject(dots, &gsDotsOutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    float opacity = dots.layer.presentationLayer
        ? dots.layer.presentationLayer.opacity
        : dots.layer.opacity;
    [dots.layer removeAnimationForKey:@"hxsDotsOut"];
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
    animation.fromValue = @((double)MIN(opacity, dots.layer.opacity));
    animation.toValue = @(dots.layer.opacity);
    animation.duration = 0.2;
    animation.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [dots.layer addAnimation:animation forKey:@"hxsDotsIn"];
}

void gsDrawDots(CGFloat spacing, CGFloat dotSize) {
    [[UIColor blackColor] setFill];
    for (int i = 0; i < 3; i++) {
        [[UIBezierPath bezierPathWithOvalInRect:
            CGRectMake(spacing * i + 1.0, 1.0, dotSize, dotSize)] fill];
    }
}

_G554d6b94 *gsSidebar(void) {
    if (gsPanel.window) {
        return gsPanel;
    }
    _G554d6b94 *sidebar = [_G554d6b94 new];
    gsPanel = sidebar;
    sidebar.cells = @[];
    sidebar.targets = [NSMutableArray array];
    sidebar.right = YES;
    sidebar.y = 0.4;
    _G0d5e4b2e *window = gsWindowWithScene([_G0d5e4b2e class], [gsSceneManager() windowScene]);
    window.windowLevel = UIWindowLevelStatusBar + 20.0 + 30.0;
    window.backgroundColor = [UIColor clearColor];
    window.hidden = YES;
    sidebar.window = window;
    _G6151d131 *root = [_G6151d131 new];
    [window addSubview:root];
    sidebar.root = root;
    _Ge4c26db8 *barArea = [_Ge4c26db8 new];
    barArea.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255.0];
    UIView *bar = [UIView new];
    bar.userInteractionEnabled = NO;
    bar.layer.borderWidth = 0.5;
    bar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    [barArea addSubview:bar];
    [root addSubview:barArea];
    sidebar.barArea = barArea;
    sidebar.bar = bar;
    barArea.onTouch = ^(BOOL touching) {
        gsSidebarTouchChanged(touching);
    };
    _G61912705 *panTarget = [_G61912705 new];
    __block int axis = 0;
    __block CGPoint start = CGPointZero;
    __block double startY = 0;
    __block double peakOut = 0;
    __block double peakIn = 0;
    panTarget.block = (void (^)(void))^(UIPanGestureRecognizer *gesture) {
        gsSidebarBarPan(&axis, &start, &startY, &peakOut, &peakIn, gesture);
    };
    _G61912705 *tapTarget = [_G61912705 new];
    tapTarget.block = (void (^)(void))^(UITapGestureRecognizer *sender) {
        gsSetPanelExpanded(YES);
    };
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:panTarget action:@selector(fire:)];
    pan.cancelsTouchesInView = NO;
    [barArea addGestureRecognizer:pan];
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:tapTarget action:@selector(fire:)];
    [barArea addGestureRecognizer:tap];
    _G6151d131 *panel = [_G6151d131 new];
    panel.hidden = YES;
    _G56bfa748 *scroll = [_G56bfa748 new];
    scroll.showsVerticalScrollIndicator = NO;
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.alwaysBounceVertical = YES;
    [panel addSubview:scroll];
    [root addSubview:panel];
    sidebar.panel = panel;
    sidebar.scroll = scroll;
    _G61912705 *panelTarget = [_G61912705 new];
    panelTarget.block = (void (^)(void))^(UIPanGestureRecognizer *gesture) {
        gsSidebarPanelPan(gesture);
    };
    UIPanGestureRecognizer *panelPan =
        [[UIPanGestureRecognizer alloc] initWithTarget:panelTarget action:@selector(fire:)];
    panelPan.delegate = sidebar;
    [panel addGestureRecognizer:panelPan];
    [scroll.panGestureRecognizer requireGestureRecognizerToFail:panelPan];
    sidebar.panelPan = panelPan;
    [sidebar.targets addObjectsFromArray:@[panTarget, tapTarget, panelTarget]];
    return sidebar;
}

NSArray *gsIconColors(UIImage *image) {
    NSArray *colors = @[[UIColor colorWithWhite:0.78 alpha:1.0],
                        [UIColor colorWithWhite:0.38 alpha:1.0]];
    if (!image.CGImage) {
        return colors;
    }
    uint8_t pixels[24 * 24 * 4];
    bzero(pixels, sizeof(pixels));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 24, 24, 8, 96, space, 1);
    CGColorSpaceRelease(space);
    if (!context) {
        return colors;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, 24.0, 24.0), image.CGImage);
    CGContextRelease(context);
    double blues[12] = {0};
    double greens[12] = {0};
    double reds[12] = {0};
    double weights[12] = {0};
    for (int i = 0; i < 24 * 24; i++) {
        double alpha = pixels[i * 4 + 3] / 255.0;
        if (alpha < 0.5) {
            continue;
        }
        double red = pixels[i * 4] / 255.0 / alpha;
        double green = pixels[i * 4 + 1] / 255.0 / alpha;
        double blue = pixels[i * 4 + 2] / 255.0 / alpha;
        CGFloat hue, saturation, brightness;
        [[UIColor colorWithRed:red green:green blue:blue alpha:1.0]
            getHue:&hue saturation:&saturation brightness:&brightness alpha:NULL];
        if (saturation < 0.25 || brightness < 0.2) {
            continue;
        }
        int bucket = (int)(hue * 12.0);
        if (bucket > 11) {
            bucket = 11;
        }
        double weight = saturation * brightness;
        weights[bucket] += weight;
        reds[bucket] += weight * red;
        greens[bucket] += weight * green;
        blues[bucket] += weight * blue;
    }
    int best = 0;
    for (int i = 1; i < 12; i++) {
        if (weights[best] < weights[i]) {
            best = i;
        }
    }
    if (weights[best] < 4.0) {
        return colors;
    }
    int second = -1;
    for (int i = 0; i < 12; i++) {
        int distance = abs(i - best);
        if (12 - distance < distance) {
            distance = 12 - distance;
        }
        if (distance > 1 && weights[i] >= weights[best] * 0.25 &&
            (second < 0 || weights[second] < weights[i])) {
            second = i;
        }
    }
    UIColor *first = gsHueColor(weights, blues, greens, reds, best);
    if (second < 0) {
        CGFloat hue, saturation, brightness;
        [first getHue:&hue saturation:&saturation brightness:&brightness alpha:NULL];
        double shifted = hue + 0.1;
        UIColor *other = [UIColor colorWithHue:shifted - (double)(NSInteger)shifted
                                    saturation:saturation * 0.7
                                    brightness:1.0 alpha:1.0];
        return @[first, other];
    }
    return @[first, gsHueColor(weights, blues, greens, reds, second)];
}

void gsCloseScreen(NSString *bundleId) {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"MCPVScreenUserClosed" object:bundleId];
    gsCloseItemForBundle(bundleId);
}

void gsCloseScreenAndCollapse(NSString *bundleId) {
    gsSetPanelExpanded(NO);
    gsCloseAndRelaunch(bundleId);
}

// 浮窗上的操作按钮：本来是一个小圆点里塞 SF 符号，太小又看不懂，
// 改成小胶囊 + 中文标签（关闭 / 收起 / 聚焦 / 分屏）。
static NSString *gsControlLabelForSymbol(NSString *symbol) {
    if ([symbol isEqualToString:@"xmark"]) return @"关闭";
    if ([symbol isEqualToString:@"minus"]) return @"收起";
    if ([symbol isEqualToString:@"viewfinder"]) return @"全屏";
    if ([symbol isEqualToString:@"rectangle.split.2x1"]) return @"分屏";
    if ([symbol isEqualToString:@"rectangle.split.2x1.slash"]) return @"解除";
    if ([symbol isEqualToString:@"arrow.up.left.and.arrow.down.right"]) return @"放大";
    return symbol;
}

UIButton *gsControlButton(UIColor *color, NSString *symbol, _G61912705 *target) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor clearColor];
    UIView *pill = [UIView new];
    pill.userInteractionEnabled = NO;
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = color;
    pill.layer.cornerRadius = 8.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor =
        [[UIColor blackColor] colorWithAlphaComponent:0.18].CGColor;
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = gsControlLabelForSymbol(symbol);
    label.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    label.textColor = [[UIColor blackColor] colorWithAlphaComponent:0.62];
    label.textAlignment = NSTextAlignmentCenter;
    label.userInteractionEnabled = NO;
    [pill addSubview:label];
    [button addSubview:pill];
    [NSLayoutConstraint activateConstraints:@[
        [pill.widthAnchor constraintEqualToConstant:34.0],
        [pill.heightAnchor constraintEqualToConstant:17.0],
        [pill.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [pill.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [label.centerXAnchor constraintEqualToAnchor:pill.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
    ]];
    [button addTarget:target action:@selector(fire:)
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

void gsCellTap(_Ga28eeb66 *cell, NSString *bundleId, UIPanGestureRecognizer *gesture) {
    if (!cell) {
        return;
    }
    if ([gesture locationInView:cell].y > cell.dotsBottom) {
        gsSetMinimized(bundleId, NO, nil, nil);
    } else {
        gsSetCellControlsVisible(cell, cell.controls.hidden);
    }
}

void gsCellPan(_Ga28eeb66 *cell, CGPoint *grab,
               double *startScale, CGPoint *startSpot,
               UIPanGestureRecognizer *gesture) {
    _G573996df *item = cell.item;
    _G554d6b94 *sidebar = gsPanel;
    if (!cell || !item.window) {
        return;
    }
    CGPoint point = gsPanGesturePoint(gesture);
    GSWindowLayout layout = gsWindowGeom(item.window);
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (!item.minimized) {
            return;
        }
        CGPoint location = [gesture locationInView:cell];
        *grab = CGPointMake(location.x - cell.bounds.size.width * 0.5,
                            location.y - cell.bounds.size.height * 0.5);
        *startScale = item.wantScale;
        *startSpot = item.spot;
        gsSetCellControlsVisible(cell, NO);
        cell.alpha = 0;
        item.minimized = NO;
        [item.window.layer removeAllAnimations];
        item.window.transform = CGAffineTransformIdentity;
        item.window.alpha = 1.0;
        item.lift = 0;
        item.bump = CGPointZero;
        item.wantScale = 0.25;
        item.spot = CGPointMake((point.x - grab->x) / layout.size.width,
                                (point.y - grab->y) / layout.size.height);
        gsLayoutFloatWindow(item);
        item.window.hidden = NO;
        gsRaiseItem(item);
        gsSetLook(1.06, 0.5, 0.5, item, YES);
        gsHaptic(NO);
        [UIView animateWithDuration:0.2 animations:^{
            gsSidebarPanelDimAnimation(sidebar);
        }];
        return;
    }
    if (item.minimized) {
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        item.spot = CGPointMake((point.x - grab->x) / layout.size.width,
                                (point.y - grab->y) / layout.size.height);
        gsLayoutFloatWindow(item);
        return;
    }
    cell.alpha = 1.0;
    sidebar.panel.alpha = 1.0;
    if (gesture.state == UIGestureRecognizerStateEnded) {
        BOOL nearEdge = sidebar.right ? point.x >= layout.size.width - 18.0
                                      : point.x <= 18.0;
        gsRefreshPanelCells();
        gsSetPanelExpanded(NO);
        gsSetLook(1.0, 0.5, 0.5, item, !nearEdge);
        if (!nearEdge) {
            item.hasHome = YES;
            item.homeSpot = *startSpot;
            item.homeScale = *startScale;
            gsThrowItem([gesture velocityInView:sidebar.root], item);
            return;
        }
    } else {
        gsRefreshPanelCells();
        gsSetPanelExpanded(NO);
        gsSetLook(1.0, 0.5, 0.5, item, NO);
    }
    item.wantScale = *startScale;
    gsSetMinimized(item.bundleId, YES, @(sidebar.right), @(sidebar.y));
    item.spot = *startSpot;
}

CGPoint gsPanGesturePoint(UIPanGestureRecognizer *gesture) {
    id<UICoordinateSpace> space = [UIScreen mainScreen].fixedCoordinateSpace;
    UIWindow *window = gsPanel.window;
    if (window.windowScene) {
        space = window.windowScene.coordinateSpace;
    }
    CGPoint point = [gesture.view convertPoint:[gesture locationInView:gesture.view]
                            toCoordinateSpace:space];
    GSWindowLayout layout = gsWindowGeom(window);
    CGAffineTransform inverse = CGAffineTransformInvert(layout.transform);
    return CGPointMake(inverse.tx + point.y * inverse.c + point.x * inverse.a,
                       inverse.ty + point.y * inverse.d + point.x * inverse.b);
}

void gsSetLook(double look, double anchorX, double anchorY, _G573996df *item, BOOL animated) {
    if (!item.content) {
        return;
    }
    double current = item.look > 0 ? item.look : 1.0;
    if (fabs(current - look) < 0.0005 &&
        item.lookAnchor.x == anchorX && item.lookAnchor.y == anchorY) {
        return;
    }
    item.look = look;
    item.lookAnchor = CGPointMake(anchorX, anchorY);
    GSWindowLayout layout = gsWindowGeom(item.window);
    CGSize size = item.content.bounds.size;
    void (^apply)(void) = ^{
        gsApplyLookTransform(item, layout.snapped, size.width, size.height);
    };
    if (animated) {
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.7
              initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction |
                                             UIViewAnimationOptionBeginFromCurrentState
                         animations:apply completion:nil];
    } else {
        apply();
    }
}

void gsSidebarPanelDimAnimation(_G554d6b94 *sidebar) {
    sidebar.panel.alpha = 0.35;
}

void gsThrowItem(CGPoint velocity, _G573996df *item) {
    gsStopThrowing(item, YES);
    GSWindowLayout layout = gsWindowGeom(item.window);
    CGSize screen = gsFixedSize();
    BOOL landscape = (NSUInteger)(item.orientation - 3) < 2;
    double sceneW = landscape ? screen.height : screen.width;
    double sceneH = landscape ? screen.width : screen.height;
    double halfH = round(item.scale * sceneH) * 0.5;
    double centerY = item.spot.y * layout.size.height + item.bump.y - item.lift;
    double maxY = halfH + 30.0;
    if (gsPrefThrowClose) {
        double threshold = round(item.scale * sceneH) * 0.4;
        if (item.lift >= threshold ||
            (velocity.y <= -2500.0 && fabs(velocity.x) < -velocity.y &&
             threshold <= maxY - ((velocity.y / 1000.0) * 0.99 / 0.01 + centerY))) {
            gsStopThrowing(item, YES);
            layout = gsWindowGeom(item.window);
            double height = round(item.scale * (landscape ? screen.width : screen.height));
            NSString *bundleId = item.bundleId;
            item.lift -= item.bump.y;
            item.spot = CGPointMake(item.spot.x + item.bump.x / layout.size.width,
                                    item.spot.y);
            item.bump = CGPointZero;
            double y = height * 0.5 + item.spot.y * layout.size.height + 28.0 + 20.0;
            double duration = MIN(y / 4000.0 + 0.22, 0.32);
            gsAnimateItem(item, item.wantScale, item.spot, y, duration, ^{
                gsCloseScreenBlock(bundleId);
            });
            return;
        }
    }
    double halfW = round(item.scale * sceneW) * 0.5;
    double pos[2] = {item.spot.x * layout.size.width + item.bump.x, centerY};
    double vel[2] = {velocity.x, velocity.y};
    if (hypot(vel[0], vel[1]) < 150.0) {
        vel[0] = 0;
        vel[1] = 0;
    }
    item.animSeq = item.animSeq + 1;
    double minPos[2] = {halfW + 4.0, halfH + 30.0};
    double maxPos[2] = {layout.size.width - halfW - 4.0,
                        layout.size.height - halfH - 12.0};
    BOOL outside[2] = {pos[0] < minPos[0] || pos[0] > maxPos[0],
                       pos[1] < minPos[1] || pos[1] > maxPos[1]};
    NSMutableArray *points = [NSMutableArray array];
    [points addObject:[NSValue valueWithCGPoint:CGPointMake(pos[0], pos[1])]];
    double bumpTime = -1.0;
    for (int frame = 1; frame < 361; frame++) {
        BOOL settled = YES;
        for (int axis = 0; axis < 2; axis++) {
            for (int step = 0; step < 8; step++) {
                double bound = pos[axis] < minPos[axis] ? minPos[axis] : maxPos[axis];
                if ((minPos[axis] <= pos[axis] && pos[axis] <= maxPos[axis]) ||
                    pos[axis] - bound == 0) {
                    vel[axis] *= 0.9895855104387523;
                } else {
                    vel[axis] += (1.0 / 960.0) *
                        (vel[axis] * -14.696938456699067 - 150.0 * (pos[axis] - bound));
                }
                pos[axis] += vel[axis] * (1.0 / 960.0);
            }
            double overshoot = 0;
            if (pos[axis] < minPos[axis] || pos[axis] > maxPos[axis]) {
                double bound = pos[axis] < minPos[axis] ? minPos[axis] : maxPos[axis];
                overshoot = pos[axis] - bound;
                if (overshoot == 0) {
                    outside[axis] = NO;
                } else {
                    if (!outside[axis] && bumpTime < 0 && fabs(vel[axis]) < 300.0) {
                        bumpTime = frame * (1.0 / 120.0);
                    }
                    outside[axis] = YES;
                }
            } else {
                outside[axis] = NO;
            }
            settled = settled && fabs(vel[axis]) <= 3.0 && fabs(overshoot) <= 0.5;
        }
        [points addObject:[NSValue valueWithCGPoint:CGPointMake(pos[0], pos[1])]];
        if (settled) {
            break;
        }
    }
    double finalX = MIN(MAX(pos[0], minPos[0]), maxPos[0]);
    double finalY = MIN(MAX(pos[1], minPos[1]), maxPos[1]);
    item.lift = 0;
    item.bump = CGPointZero;
    item.spot = CGPointMake(finalX / layout.size.width, finalY / layout.size.height);
    gsLayoutFloatWindow(item);
    if (points.count <= 2) {
        return;
    }
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:points.count];
    for (NSValue *value in points) {
        CGPoint point = value.CGPointValue;
        double dx = point.x - finalX;
        double dy = point.y - finalY;
        double tx = layout.snapped.tx + dy * layout.snapped.c + dx * layout.snapped.a;
        double ty = layout.snapped.ty + dy * layout.snapped.d + dx * layout.snapped.b;
        CATransform3D transform = CATransform3DMakeTranslation(
            round(tx * 2.0) * 0.5, round(ty * 2.0) * 0.5, 0);
        [values addObject:[NSValue valueWithCATransform3D:transform]];
    }
    values[values.count - 1] = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    animation.values = values;
    animation.duration = (points.count - 1) * (1.0 / 120.0);
    animation.calculationMode = kCAAnimationLinear;
    item.throwing = YES;
    __weak _G573996df *weakItem = item;
    NSUInteger seq = item.animSeq;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        gsThrowCompletion(weakItem, seq);
    }];
    [item.window.layer addAnimation:animation forKey:@"throw"];
    [CATransaction commit];
    if (bumpTime >= 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(bumpTime * 1000000000.0)),
                       dispatch_get_main_queue(), ^{
            gsThrowBumpCheck(weakItem, seq);
        });
    }
}

void gsSidebarTouchChanged(BOOL touching) {
    _G554d6b94 *sidebar = gsPanel;
    if (sidebar.touching != touching) {
        sidebar.touching = touching;
        [UIView animateWithDuration:0.15 animations:^{
            gsSidebarBarUpdateAnimation(sidebar);
        }];
    }
}

void gsSidebarBarUpdateAnimation(_G554d6b94 *sidebar) {
    gsUpdateSidebarBar(sidebar);
}

void gsSidebarBarPan(int *axis, CGPoint *start, double *startY,
                     double *peakOut, double *peakIn,
                     UIPanGestureRecognizer *gesture) {
    _G554d6b94 *sidebar = gsPanel;
    CGPoint point = gsPanGesturePoint(gesture);
    GSWindowLayout layout = gsWindowGeom(sidebar.window);
    if (gesture.state == UIGestureRecognizerStateBegan) {
        *axis = 0;
        *start = point;
        *startY = sidebar.y;
        *peakIn = 0;
        *peakOut = 0;
    }
    double dx = point.x - start->x;
    double dy = point.y - start->y;
    if (*axis == 0 && hypot(dx, dy) > 4.0) {
        *axis = fabs(dy) < fabs(dx) ? 1 : 2;
    }
    double outward = sidebar.right ? -dx : dx;
    BOOL open = sidebar.expanded && !sidebar.closing;
    if (gesture.state != UIGestureRecognizerStateBegan &&
        gesture.state != UIGestureRecognizerStateChanged) {
        if (gesture.state != UIGestureRecognizerStateEnded || *axis != 1) {
            return;
        }
        double velocity = [gesture velocityInView:sidebar.root].x;
        double outwardVelocity = sidebar.right ? -velocity : velocity;
        if (outwardVelocity > 200.0) {
            if (!open) {
                gsSetPanelExpanded(YES);
            }
        } else if (outwardVelocity < -300.0 && open) {
            gsSetPanelExpanded(NO);
        }
        return;
    }
    if (*axis == 1 && !open) {
        *peakOut = MIN(*peakOut, outward);
        if (outward - *peakOut <= 14.0) {
            return;
        }
        gsSetPanelExpanded(YES);
        *peakIn = outward;
    } else if (*axis == 2) {
        sidebar.y = dy / layout.size.height + *startY;
        gsLayoutSidebar(NO);
    } else if (*axis == 1) {
        *peakIn = MAX(*peakIn, outward);
        if (*peakIn - outward <= 24.0) {
            return;
        }
        gsSetPanelExpanded(NO);
        *peakOut = outward;
    }
}

void gsSidebarPanelPan(UIPanGestureRecognizer *gesture) {
    _G554d6b94 *sidebar = gsPanel;
    double translation = [gesture translationInView:sidebar.root].x;
    BOOL outward = (translation < 0) ^ sidebar.right;
    double offset = outward ? translation : 0;
    double panelWidth = sidebar.panel.bounds.size.width;
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        sidebar.panel.transform = CGAffineTransformMakeTranslation(offset, 0);
        double ratio = MIN(fabs(outward ? translation : 0) / panelWidth, 1.0);
        sidebar.panel.alpha = -0.6 * ratio + 1.0;
        return;
    }
    double velocity = [gesture velocityInView:sidebar.root].x;
    double outwardVelocity = sidebar.right ? velocity : -velocity;
    if (gesture.state == UIGestureRecognizerStateEnded &&
        ((fabs(translation) > 40.0 && outward) || outwardVelocity > 300.0)) {
        gsSetPanelExpanded(NO);
        return;
    }
    [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.85
          initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gsSidebarPanelResetAnimation2(sidebar);
    } completion:nil];
}

void gsSidebarPanelResetAnimation2(_G554d6b94 *sidebar) {
    sidebar.panel.transform = CGAffineTransformIdentity;
    sidebar.panel.alpha = 1.0;
}

UIColor *gsHueColor(double *weights, double *blues, double *greens, double *reds, int bucket) {
    double weight = weights[bucket];
    UIColor *color = [UIColor colorWithRed:reds[bucket] / weight
                                     green:greens[bucket] / weight
                                      blue:blues[bucket] / weight alpha:1.0];
    CGFloat hue, saturation, brightness;
    [color getHue:&hue saturation:&saturation brightness:&brightness alpha:NULL];
    return [UIColor colorWithHue:hue
                      saturation:MAX(0.55, saturation)
                      brightness:MAX(0.85, brightness) alpha:1.0];
}

void gsApplyLookTransform(_G573996df *item, CGAffineTransform transform,
                          CGFloat width, CGFloat height) {
    item.content.transform = gsLookTransform(width, height, item, transform);
}

void gsThrowCompletion(_G573996df *item, NSUInteger seq) {
    if (item && item.animSeq == seq) {
        item.throwing = NO;
    }
}

void gsThrowBumpCheck(_G573996df *item, NSUInteger seq) {
    if (item.throwing && item.animSeq == seq) {
        gsHaptic(NO);
    }
}

void gsCloseScreenBlock(NSString *bundleId) {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"MCPVScreenUserClosed" object:bundleId];
    gsCloseItemForBundle(bundleId);
}

NSString *gsSwitcherLayerClassName(void) {
    static const uint8_t cipher[] = {
        0xe6, 0x86, 0x95, 0x8e, 0x84, 0x69, 0x6b, 0x4d, 0x5a, 0x55, 0x3f, 0x39,
        0x01, 0x1d, 0xf5, 0xdf, 0xd1, 0xd1, 0xae, 0x91, 0x8e, 0x9e, 0x8b, 0x6f,
        0x74, 0x42, 0x5e, 0x38, 0x15, 0x09, 0x0e, 0xe3, 0xe7
    };
    return gsDecodeString(cipher, 0x21, 0x0f, 0xb5);
}

void gsHookMethod(Class cls, SEL sel, IMP imp, IMP *original) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) {
        return;
    }
    if (method == class_getInstanceMethod(class_getSuperclass(cls), sel)) {
        class_addMethod(cls, sel, imp, method_getTypeEncoding(method));
        return;
    }
    *original = method_setImplementation(method, imp);
}

void gsSetPositionHook(CALayer *layer, SEL sel, CGPoint position) {
    if (isnan(position.x) || isnan(position.y)) {
        gsLogNaNLayer([NSString stringWithFormat:
            @"position (%f, %f)，anchorPoint (%f, %f)",
            position.x, position.y, layer.anchorPoint.x, layer.anchorPoint.y], layer);
        if (isnan(layer.anchorPoint.x) || isnan(position.y)) {
            layer.anchorPoint = CGPointMake(0.5, 0.5);
        }
        return;
    }
    if (!gsOrigLayerSetPosition) {
        struct objc_super super = {layer, class_getSuperclass(
            NSClassFromString(gsSwitcherLayerClassName()))};
        ((void (*)(struct objc_super *, SEL, CGPoint))objc_msgSendSuper)(&super, sel, position);
    } else {
        ((void (*)(id, SEL, CGPoint))gsOrigLayerSetPosition)(layer, sel, position);
    }
}

void gsSetAnchorPointHook(CALayer *layer, SEL sel, CGPoint anchorPoint) {
    if (isnan(anchorPoint.x) || isnan(anchorPoint.y)) {
        gsLogNaNLayer([NSString stringWithFormat:@"anchorPoint (%f, %f)",
                       anchorPoint.x, anchorPoint.y], layer);
        anchorPoint = CGPointMake(0.5, 0.5);
    }
    if (!gsOrigLayerSetAnchorPoint) {
        struct objc_super super = {layer, class_getSuperclass(
            NSClassFromString(gsSwitcherLayerClassName()))};
        ((void (*)(struct objc_super *, SEL, CGPoint))objc_msgSendSuper)(
            &super, sel, anchorPoint);
    } else {
        ((void (*)(id, SEL, CGPoint))gsOrigLayerSetAnchorPoint)(layer, sel, anchorPoint);
    }
}

void gsLogNaNLayer(NSString *message, CALayer *layer) {
    int count = gsNaNLogCount;
    gsNaNLogCount = count + 1;
    if (count > 4) {
        return;
    }
    id delegate = layer.delegate;
    static const uint8_t cipher[] = {
        0x0d, 0x79, 0xd6, 0x0f, 0x81, 0x04, 0x75, 0xc2, 0x20
    };
    SEL sel = NSSelectorFromString(gsDecodeString(cipher, 9, -99, 0x6c));
    id appLayout = nil;
    if ([delegate respondsToSelector:sel]) {
        appLayout = gsValueForKeySafe(delegate, @"appLayout");
    }
    NSMutableString *log = [NSMutableString stringWithFormat:
        @"!!! 卡片图层 %@ 是 NaN，拦下了（%@ %@）\n",
        message, NSStringFromClass([delegate class]), appLayout ?: @"-"];
    for (NSNumber *address in [NSThread callStackReturnAddresses]) {
        unsigned long value = address.unsignedLongValue & 0xfffffffff;
        Dl_info info;
        if (dladdr((void *)value, &info) == 0 || !info.dli_fname) {
            [log appendFormat:@"    0x%lx\n", value];
        } else {
            const char *slash = strrchr(info.dli_fname, '/');
            [log appendFormat:@"    %s +0x%lx %s\n",
                slash ? slash + 1 : info.dli_fname,
                value - (unsigned long)info.dli_fbase,
                info.dli_sname ?: "?"];
        }
    }
}

void gsDismissTapBlock(UIView *view, NSString *bundleId) {
    gsDismissApp(view, bundleId, NO, NO);
}

void gsDismissApp(UIView *view, NSString *bundleId, BOOL flagA, BOOL flagB) {
    CGPoint point = [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds),
                                                   CGRectGetMidY(view.bounds))
                    toCoordinateSpace:view.window.screen.coordinateSpace];
    if (!gsAppIsForeground(bundleId)) {
        id switcher = [NSClassFromString(gsSBMainSwitcherCoordinatorName()) performSelector:@selector(sharedInstance)];
        static const uint8_t cipher[] = {
        0xf4, 0xe2, 0xf5, 0xec, 0x15, 0x04, 0x01, 0x20, 0x09, 0x0a, 0x30, 0x0a,
        0x23, 0x26, 0x3e, 0x26, 0x28, 0x5e, 0x44, 0x7f, 0x43, 0x49, 0x4b, 0x73,
        0x6c, 0x76, 0x7c, 0x68, 0x67, 0x8b, 0x93, 0x83, 0x95, 0x87, 0x9f, 0xa0,
        0xb2, 0xbe, 0xbf, 0xac, 0xbc, 0xa6, 0xda, 0x83
    };
        SEL sel = NSSelectorFromString(gsDecodeString(cipher, 0x2c, -5, 0x90));
        if ([switcher respondsToSelector:sel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(switcher, sel, YES);
        }
    } else {
        id responder = view;
        while (responder &&
               ![responder isKindOfClass:NSClassFromString(gsSwitcherControllerClassName())]) {
            responder = [responder nextResponder];
        }
        static const uint8_t cipher[] = {
        0xd5, 0x59, 0xb9, 0x11, 0x42, 0xa1, 0x11, 0x5f, 0xab, 0x1a, 0x7d, 0xde,
        0x2d, 0x76, 0xf8, 0x32, 0x8a, 0xe6, 0x2d, 0x9c, 0xe2, 0x48, 0x96, 0xee,
        0x08
    };
        SEL sel = NSSelectorFromString(gsDecodeString(cipher, 0x19, -0x59, 0x8a));
        if (![responder respondsToSelector:sel]) {
            gsScheduleHomePress();
        } else {
            _Ge97d8538 *tap = [[_Ge97d8538 alloc] initWithTarget:nil action:nil];
            tap.fakeView = [responder view];
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(responder, sel, tap);
            } @catch (NSException *exception) {
                gsScheduleHomePress();
            }
        }
    }
    gsOpenAppAtPoint(point, bundleId, 20, flagA, flagB);
}

void gsOpenAppAtPoint(CGPoint point, NSString *bundleId, NSInteger tries,
                      BOOL flagA, BOOL flagB) {
    _G573996df *item = gsItemsByBundle[bundleId];
    if (flagA && item.window) {
        if (!item.minimized) {
            gsSetMinimized(bundleId, YES, nil, nil);
        }
        return;
    }
    if (tries >= 1 && gsAppIsForeground(bundleId)) {
        if (tries == 12) {
            gsScheduleHomePress();
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150000000),
                       dispatch_get_main_queue(), ^{
            gsOpenAppRetry(bundleId, point, tries, flagA, flagB);
        });
        return;
    }
    BOOL added = NO;
    if (flagB && !gsItemsByBundle[bundleId]) {
        if (!gsSplitLaunching) {
            gsSplitLaunching = [NSMutableSet set];
        }
        [gsSplitLaunching addObject:bundleId];
        added = YES;
    }
    gsOpenFloatWindow(point, bundleId, ^(id error) {
        gsOpenAppCompletion(bundleId, added, flagA, flagB, error);
    });
}

void gsOpenAppRetry(NSString *bundleId, CGPoint point, NSInteger tries,
                    BOOL flagA, BOOL flagB) {
    gsOpenAppAtPoint(point, bundleId, tries - 1, flagA, flagB);
}

void gsOpenAppCompletion(NSString *bundleId, BOOL added, BOOL flagA, BOOL flagB, id error) {
    if (added) {
        [gsSplitLaunching removeObject:bundleId];
    }
    if (error) {
        gsShowToast(error, 2, 3);
        return;
    }
    if (flagB) {
        if (added) {
            gsSplitCardPendingBundleId = bundleId;
        }
        if (((_G573996df *)gsItemsByBundle[bundleId]).window &&
            ![bundleId isEqualToString:gsSplitTopBundleId ?: @""] &&
            ![bundleId isEqualToString:gsSplitBottomBundleId ?: @""]) {
            if (!gsSplitTopBundleId || gsSplitGestureArmed) {
                gsShowSplitCard(bundleId, NO);
            } else {
                id object = gsStartSplit(gsSplitTopBundleId, bundleId);
                if (object) {
                    gsShowToast(object, 0, 3);
                }
            }
        }
        if (added && ![gsSplitCardBundleId isEqualToString:bundleId] &&
            [gsSplitCardPendingBundleId isEqualToString:bundleId]) {
            gsSplitCardPendingBundleId = nil;
        }
    } else if (flagA) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300000000),
                       dispatch_get_main_queue(), ^{
            gsMinimizeAppBlock(bundleId);
        });
    }
}

void gsMinimizeAppBlock(NSString *bundleId) {
    gsSetMinimized(bundleId, YES, nil, nil);
}

void gsShowSplitCard(NSString *bundleId, BOOL fromDock) {
    _G573996df *item = gsItemsByBundle[bundleId];
    if (!fromDock && !(item.window && item.splitRole == 0)) {
        return;
    }
    if (gsSplitCardBundleId && ![gsSplitCardBundleId isEqualToString:bundleId]) {
        gsSwitchSplitCard(bundleId, NO);
        return;
    }
    gsSplitCardBundleId = bundleId;
    gsSplitCardFromDock = fromDock;
    if (item.window) {
        gsSetControlsVisible(item, NO);
        if (item.minimized) {
            gsSetMinimized(bundleId, NO, nil, nil);
        }
        gsStopThrowing(item, NO);
        [UIView animateWithDuration:0.2 animations:^{
            gsHideSplitItemWindow(item);
        } completion:^(BOOL finished) {
            gsHideSplitWindowCompletion(bundleId, item);
        }];
    }
    gsSplitRaisedMark = gsRaiseSeq;
    gsShowSplitCardWindow(item.iconImage ?: gsAppIcon(bundleId), NO);
    gsHaptic(NO);
    [gsSplitCardTimer invalidate];
    _G61912705 *target = [_G61912705 new];
    target.block = (void (^)(void))^(id sender) {
        gsSplitCardClose();
    };
    gsSplitCardTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:target
                                                      selector:@selector(fire:)
                                                      userInfo:nil repeats:YES];
}

void gsSwitchSplitCard(NSString *bundleId, BOOL flag) {
    NSString *current = gsSplitCardBundleId;
    if (!current || [bundleId isEqualToString:current]) {
        return;
    }
    BOOL pending = [gsSplitCardPendingBundleId isEqualToString:current];
    if (flag && gsSplitCardShown && !gsSplitCardWindow.hidden) {
        GSWindowLayout layout = gsWindowGeom(gsSplitCardWindow);
        if (layout.size.width <= layout.size.height) {
            gsSplitCardShown = NO;
            gsSwitchSplitCardAnimated(current, bundleId);
        }
    }
    if (gsSplitCardSwitching) {
        gsSplitCardShown = NO;
    }
    gsClearSplitCard(NO);
    BOOL fromDock = gsSplitCardFromDock;
    void (^block)(void) = ^{
        gsSplitSwitchCompletion(current, bundleId, flag, pending, fromDock);
    };
    if (!((_G573996df *)gsItemsByBundle[current]).window) {
        gsLaunchSplitPartner(current, ^(id error) {
            gsLaunchCompletion(block, error);
        });
    } else {
        block();
    }
}

void gsHideSplitItemWindow(_G573996df *item) {
    item.window.alpha = 0;
}

void gsHideSplitWindowCompletion(NSString *bundleId, _G573996df *item) {
    if ([gsSplitCardBundleId isEqualToString:bundleId]) {
        item.window.hidden = YES;
    }
}

void gsShowSplitCardWindow(UIImage *icon, BOOL hideClose) {
    if (!gsSplitCardWindow) {
        _G0d5e4b2e *window = gsWindowWithScene([_G0d5e4b2e class], [gsSceneManager() windowScene]);
        window.backgroundColor = [UIColor clearColor];
        window.windowLevel = UIWindowLevelStatusBar - 2.0;
        UIView *card = [UIView new];
        card.tag = 1;
        card.backgroundColor = [UIColor clearColor];
        card.clipsToBounds = YES;
        gsToneGradientLayer(card);
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.layer.shadowOpacity = 0;
        UIImageView *iconView = [UIImageView new];
        iconView.tag = 2;
        iconView.bounds = CGRectMake(0, 0, 40.0, 40.0);
        iconView.layer.cornerRadius = 9.0;
        iconView.layer.cornerCurve = kCACornerCurveContinuous;
        iconView.clipsToBounds = YES;
        [card addSubview:iconView];
        UILabel *label = [UILabel new];
        label.tag = 3;
        label.text = @"选另一个 App";
        label.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
        label.textColor = [UIColor secondaryLabelColor];
        label.textAlignment = NSTextAlignmentCenter;
        label.adjustsFontSizeToFitWidth = YES;
        [card addSubview:label];
        gsSplitCardCloseTarget = [_G61912705 new];
        gsSplitCardCloseTarget.block = (void (^)(void))^(id sender) {
            gsClearSplitCard(YES);
        };
        UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
        close.tag = 4;
        close.bounds = CGRectMake(0, 0, 44.0, 44.0);
        [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"
                                withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:24.0 weight:4]]
               forState:UIControlStateNormal];
        close.tintColor = [UIColor tertiaryLabelColor];
        close.accessibilityLabel = @"取消分屏";
        [close addTarget:gsSplitCardCloseTarget action:@selector(fire:)
        forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:close];
        [window addSubview:card];
        gsSplitCardWindow = window;
    }
    _G0d5e4b2e *window = gsSplitCardWindow;
    UIImageView *iconView = (UIImageView *)[window viewWithTag:2];
    UIView *card = [window viewWithTag:1];
    CAGradientLayer *wash = gsToneGradientLayer(card);
    wash.opacity = 1.0;
    BOOL dark = window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (gsSplitCardShown && !window.hidden) {
        if (iconView.image != icon) {
            iconView.image = icon;
            wash.colors = gsToneColors(icon, nil, dark);
        }
        window.windowLevel = UIWindowLevelStatusBar + (hideClose ? 15.0 : -2.0);
        [window viewWithTag:4].hidden = hideClose;
        gsLayoutIslandCard();
        return;
    }
    iconView.image = icon;
    wash.colors = gsToneColors(icon, nil, dark);
    window.windowLevel = UIWindowLevelStatusBar + (hideClose ? 15.0 : -2.0);
    [window viewWithTag:4].hidden = hideClose;
    gsSplitCardShown = YES;
    window.hidden = NO;
    gsLayoutIslandCard();
    GSWindowLayout layout = gsWindowGeom(window);
    CGPoint center = card.center;
    CGSize size = card.bounds.size;
    CGPoint offset = layout.size.width > layout.size.height
        ? CGPointMake(-size.width, 0) : CGPointMake(0, -size.height);
    card.center = CGPointMake(
        center.x + offset.y * layout.snapped.c + offset.x * layout.snapped.a,
        15.0 + offset.y * layout.snapped.d + offset.x * layout.snapped.b);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.9
          initialSpringVelocity:0 options:0 animations:^{
        gsSetViewCenterAnimation(card, CGPointMake(center.x, 15.0));
    } completion:nil];
}

void gsSplitCardClose(void) {
    NSString *current = gsSplitCardBundleId;
    _G573996df *item = gsItemsByBundle[current];
    if (!current || (!gsSplitCardFromDock && !item.window)) {
        gsClearSplitCard(NO);
        return;
    }
    if (item.window) {
        item.window.alpha = 0;
        item.window.hidden = YES;
    }
    gsLayoutIslandCard();
    if (gsIsSwitcherVisible() || gsSwitcherTransitioning()) {
        return;
    }
    NSString *front = gsForegroundBundleId();
    if (front && !gsIsWebAppSplit(front) && ![front isEqualToString:current]) {
        gsSwitchSplitCard(front, YES);
        return;
    }
    _G573996df *best = nil;
    for (_G573996df *each in gsItemsByBundle.allValues) {
        if (each != item && each.window && each.scene && !each.minimized &&
            each.splitRole == 0 && each.raisedAt > gsSplitRaisedMark &&
            (!best || each.raisedAt > best.raisedAt)) {
            best = each;
        }
    }
    if (best) {
        gsSwitchSplitCard(best.bundleId, NO);
    }
}

void gsSwitchSplitCardAnimated(NSString *oldId, NSString *newId) {
    _G0d5e4b2e *window = gsSplitCardWindow;
    UIView *card = [window viewWithTag:1];
    if (!window || !card) {
        return;
    }
    GSWindowLayout layout = gsWindowGeom(window);
    gsSplitCardSwitching = YES;
    window.windowLevel = UIWindowLevelStatusBar - 1.0;
    gsSplitCardShown = NO;
    CGRect topFrame = gsSplitRectForRole(0.5, 1);
    CGRect bottomFrame = gsSplitRectForRole(0.5, 2);
    UIView *gradientView = [[UIView alloc] initWithFrame:window.bounds];
    BOOL dark = window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = gradientView.bounds;
    gradient.colors = gsToneColors(gsAppIcon(oldId), gsAppIcon(newId), dark);
    gradient.locations = @[@0.15, @0.85];
    gradient.startPoint = CGPointZero;
    gradient.endPoint = CGPointMake(1.0, 1.0);
    [gradientView.layer addSublayer:gradient];
    gradientView.alpha = 0;
    [window insertSubview:gradientView belowSubview:card];
    UIColor *color = dark ? [UIColor colorWithWhite:0 alpha:0.32]
                          : [UIColor colorWithWhite:1.0 alpha:0.5];
    UIView *other = [[UIView alloc] initWithFrame:
        CGRectOffset(bottomFrame, 0, layout.size.height - bottomFrame.origin.y)];
    other.backgroundColor = color;
    other.layer.cornerCurve = kCACornerCurveContinuous;
    other.layer.cornerRadius = 26.0;
    other.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    UIImageView *icon = [[UIImageView alloc] initWithImage:gsAppIcon(newId)];
    icon.bounds = CGRectMake(0, 0, 56.0, 56.0);
    icon.layer.cornerRadius = 12.5;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.center = CGPointMake(bottomFrame.size.width * 0.5,
                              bottomFrame.size.height * 0.5);
    icon.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                            UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleTopMargin |
                            UIViewAutoresizingFlexibleBottomMargin;
    [other addSubview:icon];
    [window addSubview:other];
    UIImageView *oldIcon = [card viewWithTag:2];
    UILabel *label = [card viewWithTag:3];
    UIButton *close = [card viewWithTag:4];
    gradientView.alpha = 1.0;
    CAGradientLayer *wash = gsToneGradientLayer(card);
    CALayer *oldWash = nil;
    for (CALayer *layer in card.layer.sublayers) {
        if ([layer.name isEqualToString:@"hxsWash"]) {
            oldWash = layer;
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    wash.opacity = 0;
    oldWash.opacity = 0;
    [CATransaction commit];
    card.backgroundColor = color;
    [UIView animateWithDuration:0.15 animations:^{
        gsFadeViewsOut(label, close);
    }];
    [UIView animateWithDuration:0.3 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        gsLayoutSplitCardAnimation(card, oldIcon, other, topFrame, bottomFrame);
    } completion:nil];
    double start = CACurrentMediaTime();
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES
                                                       block:^(NSTimer *timer) {
        gsSplitCardTimerTick(timer, oldId, newId, window, card, other, gradientView, label, close,
                  wash, oldWash, oldIcon, start);
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

void gsClearSplitCard(BOOL restore) {
    NSString *current = gsSplitCardBundleId;
    if (!current) {
        return;
    }
    gsSplitCardBundleId = nil;
    [gsSplitCardTimer invalidate];
    gsSplitCardTimer = nil;
    gsHideIslandCard();
    _G573996df *item = gsItemsByBundle[current];
    BOOL pending = [gsSplitCardPendingBundleId isEqualToString:current];
    gsSplitCardPendingBundleId = nil;
    if (restore && pending) {
        gsCloseItemForBundle(current);
    } else if (restore && item.window && !gsSplitCardFromDock && item.splitRole == 0) {
        item.window.hidden = NO;
        [UIView animateWithDuration:0.2 animations:^{
            gsShowItemWindowAnimation(item);
        }];
    }
}
