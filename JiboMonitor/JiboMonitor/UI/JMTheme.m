#import "JMTheme.h"
#import <math.h>

@implementation JMTheme
+ (UIColor *)hex:(NSUInteger)h a:(CGFloat)a {
    return [UIColor colorWithRed:((h >> 16) & 0xff) / 255.0
                           green:((h >> 8) & 0xff) / 255.0
                            blue:(h & 0xff) / 255.0 alpha:a];
}
+ (UIColor *)bg      { return [self hex:0x0B1020 a:1.0]; }
+ (UIColor *)card    { return [self hex:0x161C2E a:1.0]; }
+ (UIColor *)cardAlt { return [self hex:0x1E2538 a:1.0]; }
+ (UIColor *)text    { return [self hex:0xF2F5FF a:1.0]; }
+ (UIColor *)sub     { return [self hex:0x8C96AD a:1.0]; }
+ (UIColor *)accent  { return [self hex:0x34D3EB a:1.0]; }
+ (UIColor *)heat    { return [self hex:0xFF7A5A a:1.0]; }
+ (UIColor *)mem     { return [self hex:0x6EA8FF a:1.0]; }
+ (UIColor *)disk    { return [self hex:0x8CE284 a:1.0]; }
+ (UIColor *)net     { return [self hex:0xB48CFF a:1.0]; }
+ (UIColor *)battery { return [self hex:0xFFD166 a:1.0]; }
+ (UIColor *)danger  { return [self hex:0xFF4D6D a:1.0]; }
+ (UIColor *)ok      { return [self hex:0x3DDC97 a:1.0]; }

+ (UIColor *)colorForPercent:(double)p {
    if (p >= 85) return [self danger];
    if (p >= 70) return [self heat];
    if (p >= 45) return [self battery];
    return [self ok];
}

+ (UIFont *)font:(CGFloat)size weight:(UIFontWeight)w {
    UIFont *f = [UIFont systemFontOfSize:size weight:w];
    if (@available(iOS 13.0, *)) {
        f = [UIFont monospacedDigitSystemFontOfSize:size weight:w];
    }
    return f;
}
@end

/* ================= 环形 ================= */
@implementation JMRingView {
    CAShapeLayer *_track, *_ring;
    UILabel *_t1, *_t2;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [UIColor clearColor];
        _track = [CAShapeLayer layer];
        _track.fillColor = [UIColor clearColor].CGColor;
        _track.strokeColor = [[UIColor whiteColor] colorWithAlphaComponent:0.10].CGColor;
        _track.lineWidth = 9;
        [self.layer addSublayer:_track];

        _ring = [CAShapeLayer layer];
        _ring.fillColor = [UIColor clearColor].CGColor;
        _ring.strokeColor = [JMTheme accent].CGColor;
        _ring.lineWidth = 9;
        _ring.lineCap = kCALineCapRound;
        _ring.strokeEnd = 0;
        [self.layer addSublayer:_ring];

        _t1 = [UILabel new];
        _t1.textAlignment = NSTextAlignmentCenter;
        _t1.textColor = [JMTheme text];
        _t1.font = [JMTheme font:19 weight:UIFontWeightBold];
        [self addSubview:_t1];

        _t2 = [UILabel new];
        _t2.textAlignment = NSTextAlignmentCenter;
        _t2.textColor = [JMTheme sub];
        _t2.font = [JMTheme font:10 weight:UIFontWeightMedium];
        [self addSubview:_t2];

        _lineWidth = 9;
    }
    return self;
}
- (void)setLineWidth:(CGFloat)w { _lineWidth = w; _track.lineWidth = w; _ring.lineWidth = w; [self setNeedsLayout]; }
- (void)setProgress:(double)progress {
    _progress = MAX(0, MIN(1, progress));
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.45];
    _ring.strokeEnd = _progress;
    [CATransaction commit];
}
- (void)setRingColor:(UIColor *)c { _ringColor = c; _ring.strokeColor = c.CGColor; }
- (void)setCenterTitle:(NSString *)t { _centerTitle = [t copy]; _t1.text = t; }
- (void)setCenterSub:(NSString *)s { _centerSub = [s copy]; _t2.text = s; }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat inset = _lineWidth / 2 + 1;
    CGRect r = CGRectInset(b, inset, inset);
    UIBezierPath *p = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b))
                                                    radius:r.size.width / 2
                                                startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES];
    _track.path = p.CGPath;
    _ring.path = p.CGPath;
    CGFloat h = 18;
    _t1.frame = CGRectMake(0, CGRectGetMidY(b) - h + 1, b.size.width, h);
    _t2.frame = CGRectMake(0, CGRectGetMidY(b) + 2, b.size.width, 14);
}
@end

/* ================= 横条 ================= */
@implementation JMBarView {
    UIView *_fill;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.09];
        self.layer.cornerRadius = 3;
        self.clipsToBounds = YES;
        _fill = [UIView new];
        _fill.backgroundColor = [JMTheme accent];
        _fill.layer.cornerRadius = 3;
        [self addSubview:_fill];
        _barHeight = 6;
    }
    return self;
}
- (void)setBarHeight:(CGFloat)h {
    _barHeight = h;
    self.layer.cornerRadius = h / 2;
    _fill.layer.cornerRadius = h / 2;
    [self setNeedsLayout];
}
- (void)setProgress:(double)p { _progress = MAX(0, MIN(1, p)); [self setNeedsLayout]; }
- (void)setBarColor:(UIColor *)c { _barColor = c; _fill.backgroundColor = c; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat w = b.size.width * _progress;
    if (_progress > 0 && w < _barHeight) w = _barHeight;
    _fill.frame = CGRectMake(0, 0, w, b.size.height);
    _fill.layer.cornerRadius = b.size.height / 2;
}
@end

/* ================= 指标小卡 ================= */
@implementation JMStatTile
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [JMTheme card];
        self.layer.cornerRadius = 16;
        self.layer.borderWidth = 0.6;
        self.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.07].CGColor;

        _iconBox = [UIView new];
        _iconBox.layer.cornerRadius = 9;
        [self addSubview:_iconBox];

        _iconLabel = [UILabel new];
        _iconLabel.textAlignment = NSTextAlignmentCenter;
        _iconLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
        [_iconBox addSubview:_iconLabel];

        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _titleLabel.textColor = [JMTheme sub];
        [self addSubview:_titleLabel];

        _valueLabel = [UILabel new];
        _valueLabel.font = [JMTheme font:22 weight:UIFontWeightBold];
        _valueLabel.textColor = [JMTheme text];
        [self addSubview:_valueLabel];

        _unitLabel = [UILabel new];
        _unitLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
        _unitLabel.textColor = [JMTheme sub];
        [self addSubview:_unitLabel];

        _noteLabel = [UILabel new];
        _noteLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
        _noteLabel.textColor = [JMTheme sub];
        _noteLabel.numberOfLines = 1;
        [self addSubview:_noteLabel];

        _bar = [JMBarView new];
        _bar.barHeight = 5;
        [self addSubview:_bar];
    }
    return self;
}
- (void)configureTitle:(NSString *)t icon:(NSString *)glyph color:(UIColor *)c {
    _titleLabel.text = t;
    _iconLabel.text = glyph;
    _iconLabel.textColor = c;
    _iconBox.backgroundColor = [c colorWithAlphaComponent:0.15];
    _bar.barColor = c;
}
- (void)setValue:(NSString *)v unit:(NSString *)u note:(NSString *)n progress:(double)p {
    _valueLabel.text = v;
    _unitLabel.text = u;
    _noteLabel.text = n;
    _bar.progress = p;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat pad = 12;
    _iconBox.frame = CGRectMake(pad, pad, 26, 26);
    _iconLabel.frame = _iconBox.bounds;
    _titleLabel.frame = CGRectMake(pad + 32, pad + 6, b.size.width - pad * 2 - 32, 15);
    [_valueLabel sizeToFit];
    CGFloat vw = MIN(b.size.width - pad * 2, _valueLabel.bounds.size.width);
    _valueLabel.frame = CGRectMake(pad, pad + 34, vw, 28);
    [_unitLabel sizeToFit];
    _unitLabel.frame = CGRectMake(CGRectGetMaxX(_valueLabel.frame) + 4,
                                  CGRectGetMaxY(_valueLabel.frame) - 15, 40, 14);
    _noteLabel.frame = CGRectMake(pad, b.size.height - pad - 20, b.size.width - pad * 2, 13);
    _bar.frame = CGRectMake(pad, b.size.height - pad - 4, b.size.width - pad * 2, 4);
}
@end

/* ================= 卡片 ================= */
@implementation JMCardView
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = [JMTheme card];
        self.layer.cornerRadius = 18;
        self.layer.borderWidth = 0.6;
        self.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.06].CGColor;

        _headerLabel = [UILabel new];
        _headerLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        _headerLabel.textColor = [JMTheme text];
        [self addSubview:_headerLabel];

        _content = [UIView new];
        [self addSubview:_content];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _headerLabel.frame = CGRectMake(16, 14, b.size.width - 32, 18);
    _content.frame = CGRectMake(0, 38, b.size.width, b.size.height - 38);
}
@end

/* ================= 格式化 ================= */
@implementation JMFormat
+ (NSString *)bytes:(uint64_t)b {
    return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile];
}
+ (NSString *)bytesShort:(uint64_t)b {
    double v = (double)b;
    if (v >= 1073741824.0) return [NSString stringWithFormat:@"%.2fG", v / 1073741824.0];
    if (v >= 1048576.0) return [NSString stringWithFormat:@"%.1fM", v / 1048576.0];
    if (v >= 1024.0) return [NSString stringWithFormat:@"%.0fK", v / 1024.0];
    return [NSString stringWithFormat:@"%lluB", b];
}
+ (NSString *)rate:(uint64_t)bps {
    if (bps >= 1048576) return [NSString stringWithFormat:@"%.1f MB/s", bps / 1048576.0];
    if (bps >= 1024) return [NSString stringWithFormat:@"%.0f KB/s", bps / 1024.0];
    return [NSString stringWithFormat:@"%llu B/s", bps];
}
+ (NSString *)percent:(double)p { return [NSString stringWithFormat:@"%.0f%%", p]; }
+ (NSString *)duration:(NSTimeInterval)s {
    if (s < 60) return [NSString stringWithFormat:@"%.0f 秒", s];
    if (s < 3600) return [NSString stringWithFormat:@"%.0f 分钟", s / 60];
    if (s < 86400) return [NSString stringWithFormat:@"%.1f 小时", s / 3600];
    return [NSString stringWithFormat:@"%.1f 天", s / 86400];
}
+ (NSString *)timeAgo:(NSTimeInterval)ts {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval d = now - ts;
    if (d < 1) return @"刚刚";
    return [[self duration:d] stringByAppendingString:@"前"];
}
+ (UIColor *)colorForKey:(NSString *)key {
    if (!key.length) return [JMTheme accent];
    uint32_t h = 2166136261u;
    for (NSUInteger i = 0; i < key.length; i++) {
        h ^= (uint32_t)[key characterAtIndex:i];
        h *= 16777619u;
    }
    CGFloat hue = (h % 360) / 360.0;
    return [UIColor colorWithHue:hue saturation:0.55 brightness:0.95 alpha:1.0];
}
+ (UIImage *)glyphIconForText:(NSString *)text color:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size)
                                                     cornerRadius:size * 0.26];
    [color setFill];
    [p fill];

    /* 渐变高光 */
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGColorRef c1 = [[UIColor whiteColor] colorWithAlphaComponent:0.28].CGColor;
    CGColorRef c2 = [[UIColor whiteColor] colorWithAlphaComponent:0.02].CGColor;
    const CGFloat *comps = NULL;
    (void)comps;
    CGColorRef colors[2] = { c1, c2 };
    CFArrayRef cols = CFArrayCreate(kCFAllocatorDefault, (const void **)colors, 2,
                                    &kCFTypeArrayCallBacks);
    CGGradientRef g = CGGradientCreateWithColors(cs, cols, NULL);
    CFRelease(cols);
    CGContextSaveGState(ctx);
    [p addClip];
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(size, size), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(g);
    CGColorSpaceRelease(cs);

    NSString *glyph = text.length ? [text substringToIndex:1] : @"•";
    NSDictionary *attr = @{ NSFontAttributeName: [UIFont systemFontOfSize:size * 0.55 weight:UIFontWeightHeavy],
                            NSForegroundColorAttributeName: [UIColor whiteColor] };
    CGSize gs = [glyph sizeWithAttributes:attr];
    [glyph drawAtPoint:CGPointMake((size - gs.width) / 2, (size - gs.height) / 2) withAttributes:attr];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
@end

UIImage *JMAppIconImage(UIImage *src, CGFloat size, CGFloat radius) {
    if (!src) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:radius];
    [p addClip];
    [src drawInRect:CGRectMake(0, 0, size, size)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}