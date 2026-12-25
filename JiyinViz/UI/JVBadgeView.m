// JVBadgeView.m — 悬浮图标（自绘，无图片资源）
// 画一个青色圆环 + 三根柱，一眼能认出是频谱
// 作者：季伯腾
#import "JVBadgeView.h"

#define JV_BADGE_SIZE 46.0f

@implementation JVBadgeView {
    CAShapeLayer *_arc;
    BOOL _active;
    BOOL _locked;
    CGPoint _startCenter;
    BOOL _moved;
}

- (instancetype)initWithFrame:(CGRect)frame {
    CGRect f = CGRectMake(frame.origin.x, frame.origin.y, JV_BADGE_SIZE, JV_BADGE_SIZE);
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = YES;

        /* 半透明底 + 青色描边 */
        self.layer.cornerRadius = JV_BADGE_SIZE * 0.5f;
        self.layer.backgroundColor =
            [UIColor colorWithRed:0.03f green:0.10f blue:0.12f alpha:0.62f].CGColor;
        self.layer.borderWidth = 1.2f;
        self.layer.borderColor =
            [UIColor colorWithRed:0.30f green:0.95f blue:1.0f alpha:0.85f].CGColor;

        /* 内部三根柱，用 layer 画，便宜 */
        _arc = [CAShapeLayer layer];
        _arc.frame = self.bounds;
        _arc.fillColor = NULL;
        _arc.strokeColor =
            [UIColor colorWithRed:0.42f green:1.0f blue:1.0f alpha:1.0f].CGColor;
        _arc.lineWidth = 2.6f;
        _arc.lineCap = @"round";
        [self.layer addSublayer:_arc];
        [self redrawBars];

        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        [self addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.maximumNumberOfTouches = 1;
        [self addGestureRecognizer:pan];
    }
    return self;
}

/* 三根柱：高度递增再递减，静态但看得出是频谱 */
- (void)redrawBars {
    CGFloat w = JV_BADGE_SIZE;
    CGFloat cx = w * 0.5f;
    CGFloat baseY = w * 0.66f;
    CGFloat heights[3] = { w * 0.20f, w * 0.34f, w * 0.26f };
    CGFloat gap = w * 0.13f;

    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int i = 0; i < 3; i++) {
        CGFloat x = cx + (i - 1) * gap;
        [p moveToPoint:CGPointMake(x, baseY)];
        [p addLineToPoint:CGPointMake(x, baseY - heights[i])];
    }
    _arc.path = p.CGPath;
}

- (void)setActive:(BOOL)active {
    _active = active;
    CGFloat a = active ? 1.0f : 0.55f;
    self.layer.borderColor =
        [UIColor colorWithRed:0.30f green:0.95f blue:1.0f alpha:(active ? 0.95f : 0.42f)].CGColor;
    _arc.strokeColor =
        [UIColor colorWithRed:0.42f green:1.0f blue:1.0f alpha:a].CGColor;
    self.layer.backgroundColor =
        [UIColor colorWithRed:0.03f green:0.10f blue:0.12f alpha:(active ? 0.68f : 0.46f)].CGColor;
}

- (void)setLocked:(BOOL)locked {
    _locked = locked;
    self.layer.borderWidth = locked ? 2.0f : 1.2f;
}

#pragma mark - 手势

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (self.onTap) self.onTap();
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    UIView *host = self.superview;
    if (!host) return;
    CGSize s = host.bounds.size;

    if (g.state == UIGestureRecognizerStateBegan) {
        _moved = NO;
        _startCenter = CGPointMake(CGRectGetMidX(self.frame), CGRectGetMidY(self.frame));
        return;
    }
    if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:host];
        if (fabs(t.x) > 3 || fabs(t.y) > 3) _moved = YES;
        CGPoint c = CGPointMake(_startCenter.x + t.x, _startCenter.y + t.y);
        /* 贴边内缩，别让图标跑出屏幕 */
        CGFloat half = JV_BADGE_SIZE * 0.5f;
        c.x = MAX(half, MIN(s.width - half, c.x));
        c.y = MAX(half + 24.f, MIN(s.height - half - 24.f, c.y));
        self.center = c;
        return;
    }
    if (g.state == UIGestureRecognizerStateEnded ||
        g.state == UIGestureRecognizerStateCancelled) {
        if (!_moved) return;
        CGPoint mid = CGPointMake(CGRectGetMidX(self.frame), CGRectGetMidY(self.frame));
        if (self.onMoved) {
            self.onMoved(CGPointMake(mid.x / MAX(1.f, s.width),
                                     mid.y / MAX(1.f, s.height)));
        }
    }
}

@end