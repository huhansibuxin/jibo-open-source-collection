#import "JBSRingView.h"
#import "JBSQuick.h"
#import "JBSActions.h"
#import "JBSClipStore.h"
#import "../Core/JBSRingGeometry.h"
#include <math.h>

/* 偏好读取统一走 JBSCommon.m，这里不再重复定义 ——
 * 两处各写一份 static 的话，改规则必然漏掉一个。 */
#define JBSPrefDouble(k, f)  JBSQuickPrefDouble((k), (f))
#define JBSPrefBool(k, f)    JBSQuickPrefBool((k), (f))

#pragma mark - JBSQuickAction

@implementation JBSQuickAction
+ (instancetype)actionWithIdentifier:(NSString *)ident title:(NSString *)title
                              symbol:(NSString *)symbol {
    JBSQuickAction *a = [JBSQuickAction new];
    a.identifier = ident;
    a.title = title;
    a.symbol = symbol;
    return a;
}
@end

#pragma mark - 单个条目视图

/* 强调色：跟随设置里的「短柄颜色」，面板高亮和左侧指示条都用它，
 * 这样短柄和面板是同一套颜色语言。渐变档取主色。 */
static UIColor *JBSAccentColor(void) {
    NSInteger idx = JBSQuickPrefInt(@"HandleColorIndex", 0);
    switch (idx) {
        case 1: return [UIColor colorWithWhite:1 alpha:0.95];
        case 2: return [UIColor systemBlueColor];
        case 3: return [UIColor systemGreenColor];
        case 4: return [UIColor systemOrangeColor];
        case 5: return [UIColor systemPinkColor];
        case 6: return [UIColor systemPurpleColor];
        case 7: return [UIColor systemRedColor];
        case 8: return [UIColor colorWithRed:0.36 green:0.42 blue:1.00 alpha:1.0];  /* 蓝紫 */
        case 9: return [UIColor colorWithRed:0.20 green:0.78 blue:0.86 alpha:1.0];  /* 青蓝 */
        default: return [UIColor colorWithWhite:0.62 alpha:1.0];
    }
}


/* 哪些行有"长按副动作"，以及行尾该印什么。集中在这里，
 * 免得布局和文案两处各写一遍、以后改漏一处。 */
/* 行尾那行小字（"长按支付宝"/"长按区域"/"长按清空"）。
 * 1.3.59 曾经让扫一扫那三行"无条件常显"，结果设置里那个开关看着像坏了
 * （关掉还显示）—— 现在改成开关管全部，一行不留例外。
 * 默认开：不写出来没人会去长按，等于功能不存在；嫌挤的自己关掉。 */
static NSString *hintForAction(NSString *ident) {
    if (!JBSQuickPrefBool(@"ShowHoldHint", YES)) return nil;
    /* 三个"双入口"动作：点 = 主 App，长按 = 另一家 */
    if ([ident isEqualToString:@"scan"]) return @"长按支付宝";
    if ([ident isEqualToString:@"pay"]) return @"长按支付宝";
    if ([ident isEqualToString:@"myqr"]) return @"长按支付宝";
    if ([ident isEqualToString:@"screenshot"]) return @"长按区域";
    if ([ident isEqualToString:@"clipboard"]) return @"长按清空";
    return nil;
}

/* 滑条行：音量 / 亮度。这两行靠拖动，不靠点/长按。 */
static BOOL isSliderIdent(NSString *ident) {
    return [ident isEqualToString:@"volume"] || [ident isEqualToString:@"brightness"];
}

/* 行内实时状态文字。读不到的（比如这台机器没有录屏服务）就返回 nil，
 * 宁可那一行空着，也不要写个猜的上去。 */
static NSString *statusForAction(NSString *ident) {
    if ([ident isEqualToString:@"torch"]) return JBSTorchIsOn() ? @"开" : @"关";
    if ([ident isEqualToString:@"mute"]) return JBSSilentIsOn() ? @"已静音" : @"响铃";
    if ([ident isEqualToString:@"record"]) return JBSRecordingIsOn() ? @"录制中" : nil;
    if ([ident isEqualToString:@"clipboard"]) {
        NSInteger n = [JBSClipStore shared].count;
        return n > 0 ? [NSString stringWithFormat:@"%ld 条", (long)n] : nil;
    }
    return nil;
}


#pragma mark - 面板主题

/* 面板主题：设置页「面板主题」写 PanelTheme（0…8）。面板的底、描边、阴影、
 * 行文字、行尾提示、高亮色全部从这里取，不再各处硬编码颜色。
 * 8 = 穿越火线怀旧频道：钢板菱形纹底 + 整行红高亮 + 行尾青方块，
 * 照 CF 频道列表那张图的配色做（深灰钢面 / 亮灰分隔线 / 米白描边字 / 青按钮）。 */
static NSInteger JBSPanelThemeIndex(void) {
    NSInteger t = JBSQuickPrefInt(@"PanelTheme", 0);
    if (t < 0 || t > 8) t = 0;
    return t;
}

static UIColor *JBSRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static UIColor *JBSPanelThemeFill(NSInteger t) {
    switch (t) {
        case 1:  return JBSRGB(214, 230, 255, 0.30);                  /* 液态玻璃 */
        case 2:  return JBSRGB(0, 0, 0, 1.0);                         /* 纯黑 OLED */
        case 3:  return JBSRGB(252, 252, 255, 0.94);                  /* 浅色磨砂 */
        case 4:  return [JBSAccentColor() colorWithAlphaComponent:0.90]; /* 跟随短柄色 */
        case 5:  return JBSRGB(8, 8, 14, 0.95);                       /* 霓虹描边 */
        case 6:  return JBSRGB(38, 22, 16, 0.88);                     /* 日落琥珀 */
        case 7:  return JBSRGB(46, 34, 78, 0.86);                     /* 雾紫星夜 */
        case 8:  return JBSRGB(26, 27, 29, 0.985);                    /* 穿越火线怀旧 */
        default: return JBSRGB(18, 18, 23, 0.80);                     /* 深色玻璃 */
    }
}

static UIColor *JBSPanelThemeBorder(NSInteger t) {
    switch (t) {
        case 1:  return JBSRGB(255, 255, 255, 0.42);
        case 2:  return JBSRGB(255, 255, 255, 0.07);
        case 3:  return JBSRGB(0, 0, 0, 0.08);
        case 4:  return JBSRGB(140, 236, 255, 0.35);
        case 5:  return JBSRGB(0, 214, 255, 0.92);
        case 6:  return JBSRGB(255, 206, 150, 0.30);
        case 7:  return JBSRGB(214, 182, 255, 0.35);
        case 8:  return JBSRGB(150, 155, 160, 0.55);
        default: return JBSRGB(255, 255, 255, 0.10);
    }
}

static CGFloat JBSPanelThemeBorderWidth(NSInteger t) {
    switch (t) {
        case 1:  return 0.8;
        case 4:  return 0.8;
        case 5:  return 1.2;
        case 6:  return 0.6;
        case 7:  return 0.8;
        case 8:  return 1.4;
        default: return 0.5;
    }
}

/* 浅色主题要把整行的字翻成深色，否则白字压在白底上看不见 */
static BOOL JBSPanelThemeIsLight(NSInteger t) { return t == 3; }

static UIColor *JBSThemeRowTitle(NSInteger t) {
    if (t == 3) return JBSRGB(20, 20, 24, 1.0);
    return JBSRGB(255, 255, 255, 0.96);
}

static UIColor *JBSThemeRowHint(NSInteger t) {
    if (t == 3) return JBSRGB(60, 60, 70, 0.60);
    if (t == 8) return JBSRGB(255, 255, 255, 0.88);   /* 红底上白提示最清楚，青只留给方块 */
    return JBSRGB(255, 255, 255, 0.50);
}

/* 高亮态：CF 是整行压红（游戏列表的选中行），其余是强调色淡淡一层 */
static UIColor *JBSThemeRowHighlight(NSInteger t) {
    if (t == 8) return JBSRGB(198, 34, 40, 0.92);
    if (t == 5) return JBSRGB(0, 214, 255, 0.22);
    return [JBSAccentColor() colorWithAlphaComponent:0.22];
}

static CGFloat JBSThemeRowRadius(NSInteger t) { return (t == 8) ? 3.0 : 11.0; }

static BOOL JBSThemeUsesBlur(NSInteger t) { return (t != 2 && t != 8); }

/* CF 钢板：两组 45° 斜线交叉成菱形，再压一层细噪点。
 * 不用图片资源 —— 面板尺寸随行高变，纹理按当前 bounds 现画最稳。 */
static void JBSBuildPlateTexture(UIView *plate) {
    for (CALayer *l in [plate.layer.sublayers copy]) [l removeFromSuperlayer];
    plate.backgroundColor = JBSRGB(26, 27, 29, 1.0);
    CGFloat w = MAX(24.0, plate.bounds.size.width);
    CGFloat h = MAX(24.0, plate.bounds.size.height);
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat step = 9.0;
    for (CGFloat x = -h; x < w; x += step) {
        [p moveToPoint:CGPointMake(x, 0)];
        [p addLineToPoint:CGPointMake(x + h, h)];
        [p moveToPoint:CGPointMake(x + h, 0)];
        [p addLineToPoint:CGPointMake(x, h)];
    }
    CAShapeLayer *grid = [CAShapeLayer layer];
    grid.frame = CGRectMake(0, 0, w, h);
    grid.path = p.CGPath;
    grid.strokeColor = JBSRGB(255, 255, 255, 0.055).CGColor;
    grid.lineWidth = 1.0;
    grid.fillColor = nil;
    [plate.layer addSublayer:grid];
}

@interface JBSRingItemView : UIControl
@property(nonatomic, strong) UIView *bubble;
@property(nonatomic, strong) UIView *indicator;   /* 高亮时左侧那条强调色竖线 */
@property(nonatomic, strong) UIImageView *glyph;
@property(nonatomic, strong) UILabel *fallbackLabel;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) JBSQuickAction *action;
/* 不能叫 highlighted：UIControl 自带 getter=isHighlighted 的同名属性，
 * 直接同名声明在 -Werror 下是 getter 属性不匹配 + 无法合成。 */
@property(nonatomic, getter=isJitHighlighted, setter=setJitHighlighted:) BOOL jitHighlighted;
/* "这个动作现在是开着的"：手电、静音、录屏。开着时行尾亮一个小圆点。 */
@property(nonatomic) BOOL active;
@property(nonatomic, strong) UIView *activeDot;
/* 行尾的操作提示，例如截屏那行的"长按区域"：副动作不写出来没人会去长按。 */
@property(nonatomic, strong) UILabel *hintLabel;
/* 行内实时状态：手电「开/关」、静音「已静音」、录屏「录制中」、剪贴板「12 条」。
 * 和 hint 抢同一块行尾位置，所以两类不会同时出现在一行上。 */
@property(nonatomic, strong) UILabel *statusLabel;
/* 滑条行（音量 / 亮度）：整行右侧是一根胶囊，中间压百分比数字，左右拖即调。 */
@property(nonatomic) BOOL sliderRow;
@property(nonatomic, strong) UIView *sliderTrack;
@property(nonatomic, strong) UIView *sliderFill;
@property(nonatomic, strong) UILabel *sliderValue;
/* 拖动节流：每帧都去写系统会让主线程排队（录屏时更明显，表现就是"拖不动"）。
 * UI 每帧都跟手，写入合并到 25Hz，松手时强制补最后一帧。 */
@property(nonatomic) CFTimeInterval lastSliderWrite;
@property(nonatomic) CGFloat pendingSliderValue;
@property(nonatomic) BOOL hasPendingSliderWrite;
/* CF 主题行尾那个青色小方块（游戏列表右侧的执行按钮视觉） */
@property(nonatomic, strong) UIView *cfChip;
@property(nonatomic) NSInteger themeIndex;
- (void)setActiveState:(BOOL)active;
- (void)applyPanelTheme:(NSInteger)t;
@end

@implementation JBSRingItemView

- (instancetype)initWithAction:(JBSQuickAction *)action diameter:(CGFloat)d {
    /* 这里传进来的 "diameter" 现在当行高用：环改成了贴边的列表卡片，
     * 每一项是一整行（左边图标、右边文字），不再是一个散落的圆。 */
    /* 行高就是设置里那个数。以前这里是 `d > 40 ? d : 54`，
     * 于是把行高调到 40 以下反而画成 54 —— 越往左拖面板越高，
     * 正是用户看到的"调小反而变大"。范围已在调用侧夹到 36~60。 */
    CGFloat rowH = d;
    if (rowH < 36.0) rowH = 36.0;
    if (rowH > 60.0) rowH = 60.0;
    CGFloat rowW = 164.0;
    if ((self = [super initWithFrame:CGRectMake(0, 0, rowW, rowH)])) {
        _action = action;
        self.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = action.title;
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _bubble = [[UIView alloc] initWithFrame:self.bounds];
        _bubble.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _bubble.backgroundColor = UIColor.clearColor;
        _bubble.layer.cornerRadius = 11;
        _bubble.layer.cornerCurve = kCACornerCurveContinuous;
        _bubble.userInteractionEnabled = NO;
        [self addSubview:_bubble];

        /* 高亮时左侧亮起的竖线：比整行变白更"有指向性"，也不抢图标 */
        _indicator = [[UIView alloc] initWithFrame:CGRectMake(3.0, 10.0, 2.5, rowH - 20.0)];
        _indicator.backgroundColor = JBSAccentColor();
        _indicator.layer.cornerRadius = 1.25;
        _indicator.alpha = 0.0;
        _indicator.userInteractionEnabled = NO;
        [self addSubview:_indicator];

        CGFloat iconSide = 22.0;
        CGFloat iconX = 12.0;
        _glyph = [[UIImageView alloc] initWithFrame:CGRectMake(iconX, (rowH - iconSide) / 2,
                                                               iconSide, iconSide)];
        _glyph.contentMode = UIViewContentModeScaleAspectFit;
        _glyph.tintColor = [UIColor colorWithWhite:1 alpha:0.96];
        _glyph.userInteractionEnabled = NO;
        if (action.symbol) {
            UIImage *img = [UIImage systemImageNamed:action.symbol];
            if (img) _glyph.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        /* 自定义槽填的是 App：直接用它的真实图标，别让"定"字顶着。
         * 是原色图，所以不参与 tint，圆角依旧 5pt 像桌面图标。 */
        if ([action.identifier hasPrefix:@"custom"]) {
            UIImage *appIcon = JBSAppIconForCustomSlot(action.identifier);
            if (appIcon) {
                _glyph.image = [appIcon imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
                _glyph.contentMode = UIViewContentModeScaleAspectFill;
                _glyph.clipsToBounds = YES;
                _glyph.layer.cornerRadius = 5.0;
                _glyph.layer.cornerCurve = kCACornerCurveContinuous;
                /* 有真图标就不需要再画回退汉字 */
                _fallbackLabel.hidden = YES;
            }
        }

        CGFloat textX = iconX + iconSide + 10.0;
        CGFloat titleW = rowW - textX - 12.0;
        /* 有行尾提示的那两行，标题按提示的实测宽度让位。
         * 以前这里是固定减 62pt，结果"剪贴板"只剩 41pt、被截成"剪…"。 */
        NSString *hintEarly = hintForAction(action.identifier);
        if (hintEarly.length) {
            CGSize hsEarly = [hintEarly sizeWithAttributes:
                @{NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium]}];
            titleW = rowW - textX - (hsEarly.width + 22.0);
        }
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(textX, 0, titleW, rowH)];
        _titleLabel.text = action.title;
        /* 4 个字的标题 + "长按区域"在 164pt 里放得下；6 个字以上就截断 */
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.textColor = [UIColor colorWithWhite:1 alpha:0.96];
        _titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
        _titleLabel.userInteractionEnabled = NO;

        if (!_glyph.image) {
            /* 老系统没这个符号：用第一个汉字顶替，别留空 */
            _fallbackLabel = [[UILabel alloc] initWithFrame:CGRectMake(iconX, (rowH - 20) / 2, 22, 20)];
            NSString *fb = action.fallback.length ? action.fallback : [action.title substringToIndex:1];
            _fallbackLabel.text = fb;
            _fallbackLabel.textColor = [UIColor colorWithWhite:1 alpha:0.96];
            _fallbackLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            _fallbackLabel.textAlignment = NSTextAlignmentCenter;
            _fallbackLabel.userInteractionEnabled = NO;
            [self addSubview:_fallbackLabel];
        } else {
            [self addSubview:_glyph];
        }
        [self addSubview:_titleLabel];

        /* 行尾提示：把"长按能干什么"直接印在那一行上。
         * 只给有副动作的两行，别的行不加，免得整块面板都在喊。 */
        NSString *hint = hintForAction(action.identifier);
        if (hint.length) {
            _hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            _hintLabel.text = hint;
            _hintLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
            _hintLabel.textColor = [UIColor colorWithWhite:1 alpha:0.50];
            _hintLabel.textAlignment = NSTextAlignmentRight;
            _hintLabel.userInteractionEnabled = NO;
            CGSize hs = [hint sizeWithAttributes:@{NSFontAttributeName: _hintLabel.font}];
            /* 右边留出圆点的位置，有提示的行不会同时是"开着"状态 */
            _hintLabel.frame = CGRectMake(rowW - hs.width - 14.0, (rowH - 14.0) * 0.5,
                                          hs.width + 2.0, 14.0);
            [self addSubview:_hintLabel];
        }

        /* 开着的动作：行尾一个强调色小圆点，图标也不再压暗 */
        _activeDot = [[UIView alloc] initWithFrame:CGRectMake(rowW - 18.0, (rowH - 6.0) * 0.5,
                                                              6.0, 6.0)];
        _activeDot.backgroundColor = JBSAccentColor();
        _activeDot.layer.cornerRadius = 3.0;
        _activeDot.hidden = YES;
        _activeDot.userInteractionEnabled = NO;
        [self addSubview:_activeDot];

        /* 穿越火线怀旧主题的行尾小方块：对应 CF 频道列表右侧的那排青按钮 */
        _cfChip = [[UIView alloc] initWithFrame:CGRectMake(rowW - 18.0, (rowH - 15.0) * 0.5,
                                                          12.0, 15.0)];
        _cfChip.backgroundColor = JBSRGB(41, 182, 232, 1.0);
        _cfChip.layer.cornerRadius = 2.0;
        _cfChip.layer.borderWidth = 0.5;
        _cfChip.layer.borderColor = JBSRGB(11, 74, 102, 1.0).CGColor;
        _cfChip.hidden = YES;
        _cfChip.userInteractionEnabled = NO;
        [self addSubview:_cfChip];

        /* 行内实时状态：和行尾提示共用位置。手电/静音/录屏/剪贴板这几行才有，
         * 面板展开时 refreshActiveStates 会写一次，之后不再动。 */
        if (!isSliderIdent(action.identifier) && !hint.length) {
            _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            _statusLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
            _statusLabel.textColor = JBSThemeRowHint(0);
            _statusLabel.textAlignment = NSTextAlignmentRight;
            _statusLabel.hidden = YES;
            _statusLabel.userInteractionEnabled = NO;
            [self addSubview:_statusLabel];
        }

        /* 滑条行：音量 / 亮度。
         * 结构是「图标 + 一根胶囊轨道」，百分比数字压在轨道正中间 ——
         * 用户明确要求数字放中间，所以不占用行尾，数字跟着轨道走。
         * 点这一行什么都不做，只有左右拖动才改值（点一下直接跳到 100% 太意外）。 */
        if (isSliderIdent(action.identifier)) {
            _sliderRow = YES;
            _titleLabel.hidden = YES;
            _hintLabel.hidden = YES;
            _activeDot.hidden = YES;
            _cfChip.hidden = YES;
            CGFloat trackX = 42.0;
            CGFloat trackW = rowW - trackX - 12.0;
            CGFloat trackH = rowH - 16.0;
            if (trackH > 22.0) trackH = 22.0;
            if (trackH < 12.0) trackH = 12.0;
            _sliderTrack = [[UIView alloc] initWithFrame:CGRectMake(trackX, (rowH - trackH) * 0.5,
                                                                    trackW, trackH)];
            _sliderTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
            _sliderTrack.layer.cornerRadius = trackH * 0.5;
            _sliderTrack.layer.cornerCurve = kCACornerCurveContinuous;
            _sliderTrack.clipsToBounds = YES;
            _sliderTrack.userInteractionEnabled = NO;
            [self addSubview:_sliderTrack];

            _sliderFill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, trackH)];
            _sliderFill.backgroundColor = JBSAccentColor();
            _sliderFill.userInteractionEnabled = NO;
            [_sliderTrack addSubview:_sliderFill];

            _sliderValue = [[UILabel alloc] initWithFrame:_sliderTrack.bounds];
            _sliderValue.textAlignment = NSTextAlignmentCenter;
            /* 等宽数字：拖动时数字宽度不跳，读数不抖 */
            _sliderValue.font = [UIFont monospacedDigitSystemFontOfSize:10.5
                                                                weight:UIFontWeightSemibold];
            _sliderValue.textColor = [UIColor colorWithWhite:1 alpha:0.96];
            _sliderValue.layer.shadowColor = UIColor.blackColor.CGColor;
            _sliderValue.layer.shadowOpacity = 0.8;
            _sliderValue.layer.shadowRadius = 1.0;
            _sliderValue.layer.shadowOffset = CGSizeMake(0, 0.5);
            _sliderValue.text = @"--%";
            _sliderValue.userInteractionEnabled = NO;
            [_sliderTrack addSubview:_sliderValue];

            UIPanGestureRecognizer *pan =
                [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                        action:@selector(handleSliderPan:)];
            pan.maximumNumberOfTouches = 1;
            [self addGestureRecognizer:pan];
        }

        self.accessibilityFrame = UIAccessibilityConvertFrameToScreenCoordinates(self.bounds, self);
    }
    return self;
}

/* 开着/关着的视觉状态。图标从 0.86 提到 1.0，行尾点亮。 */
- (void)setActiveState:(BOOL)active {
    _active = active;
    _activeDot.hidden = !active;
    _glyph.alpha = active ? 1.0 : 0.86;
}

#pragma mark - 滑条行

/* 把值落到轨道上；notify=YES 时才写系统（拖动过程中写，刷新时只画不写）。 */
- (void)applySliderValue:(CGFloat)v notify:(BOOL)notify {
    if (!_sliderRow) return;
    if (!isfinite(v)) v = 0;
    v = MAX(0.0, MIN(1.0, v));
    CGFloat w = CGRectGetWidth(_sliderTrack.frame) * v;
    CGRect f = _sliderFill.frame;
    f.size.width = w;
    _sliderFill.frame = f;
    /* 数字始终居中（用户要的位置），不跟滑块跑 */
    _sliderValue.text = [NSString stringWithFormat:@"%ld%%", (long)lround(v * 100.0)];
    if (!notify) return;
    _pendingSliderValue = v;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastSliderWrite < 0.04) {
        _hasPendingSliderWrite = YES;
        return;
    }
    _lastSliderWrite = now;
    _hasPendingSliderWrite = NO;
    [self pushSliderToSystem:v];
}

/* 点按前进一档：+25%，已经到顶就绕回 25%。 */
- (void)stepSliderBy:(CGFloat)delta {
    if (!_sliderRow || !_sliderTrack) return;
    CGFloat w = CGRectGetWidth(_sliderTrack.frame);
    CGFloat cur = (w > 1.0) ? CGRectGetWidth(_sliderFill.frame) / w : 0.0;
    CGFloat next = cur + delta;
    if (next > 0.999) next = delta;      /* 满格再点回到第一档 */
    next = MAX(0.0, MIN(1.0, next));
    [self applySliderValue:next notify:YES];
    _hasPendingSliderWrite = NO;
    [self pushSliderToSystem:next];
    JBSHapticImpact(1);
    JBSQuickLog(@"滑条：%@ 点按 -> %ld%%", _action.identifier, (long)lround(next * 100.0));
}

- (void)pushSliderToSystem:(CGFloat)v {
    if ([_action.identifier isEqualToString:@"volume"]) {
        JBSVolumeSet((float)v);
    } else {
        JBSBrightnessSet((float)v);
    }
}

- (void)handleSliderPan:(UIPanGestureRecognizer *)g {
    if (!_sliderRow || !_sliderTrack) return;
    /* 按下就接管：不等位移阈值攒够，手指一动就跟手（默认 10pt 起步太肉） */
    if (g.state == UIGestureRecognizerStateBegan) {
        self.highlighted = NO;
        [self setJitHighlighted:YES];
    }
    CGPoint p = [g locationInView:self];
    CGFloat x0 = CGRectGetMinX(_sliderTrack.frame);
    CGFloat w = CGRectGetWidth(_sliderTrack.frame);
    if (w <= 1.0) return;
    CGFloat v = (p.x - x0) / w;
    /* 首尾各留一点"死区"：手指滑到最边上正好是 0% / 100%，不会差一档 */
    [self applySliderValue:v notify:YES];
    if (g.state == UIGestureRecognizerStateBegan) {
        JBSHapticImpact(1);
        JBSQuickLog(@"滑条：开始拖 %@", _action.identifier);
    } else if (g.state == UIGestureRecognizerStateEnded ||
               g.state == UIGestureRecognizerStateCancelled) {
        [self setJitHighlighted:NO];
        /* 节流期间攒下的最后一帧一定要落下去，否则"松手时停在 37%、
         * 系统还停在 34%"，看起来就像没拖到位 */
        if (_hasPendingSliderWrite) {
            _hasPendingSliderWrite = NO;
            _lastSliderWrite = CACurrentMediaTime();
            [self pushSliderToSystem:_pendingSliderValue];
        }
        JBSHapticImpact(2);
        JBSQuickLog(@"滑条：%@ 落到 %@",
                    _action.identifier,
                    [NSString stringWithFormat:@"%ld%%", (long)lround(MAX(0.0, MIN(1.0, v)) * 100.0)]);
    }
}

/* 面板展开时刷一次：滑条读数 + 行尾状态文字。 */
- (void)refreshLiveValue {
    if (_sliderRow) {
        float v = 0;
        BOOL ok = YES;
        if ([_action.identifier isEqualToString:@"volume"]) {
            ok = JBSVolumeGet(&v);
        } else {
            v = JBSBrightnessGet();
        }
        if (!ok) {
            /* 读不到就把轨道画空、数字写成 --%，别假装知道当前音量 */
            _sliderFill.frame = CGRectMake(0, 0, 0, CGRectGetHeight(_sliderTrack.frame));
            _sliderValue.text = @"--%";
            return;
        }
        [self applySliderValue:v notify:NO];
        return;
    }
    if (!_statusLabel) return;
    NSString *st = statusForAction(_action.identifier);
    _statusLabel.text = st;
    _statusLabel.hidden = (st.length == 0);
    if (st.length) {
        CGSize ss = [st sizeWithAttributes:@{NSFontAttributeName: _statusLabel.font}];
        CGFloat rightGap = (_themeIndex == 8) ? 20.0 : 14.0;
        _statusLabel.frame = CGRectMake(self.bounds.size.width - ss.width - rightGap,
                                        (self.bounds.size.height - 14.0) * 0.5,
                                        ss.width + 2.0, 14.0);
    }
}

/* 面板主题落到这一行：字色、图标色、提示色、高亮色、圆角、CF 的小方块。 */
- (void)applyPanelTheme:(NSInteger)t {
    _themeIndex = t;
    UIColor *title = JBSThemeRowTitle(t);
    _titleLabel.textColor = title;
    _fallbackLabel.textColor = title;
    _glyph.tintColor = title;
    _hintLabel.textColor = JBSThemeRowHint(t);
    if (_statusLabel) _statusLabel.textColor = JBSThemeRowHint(t);
    /* 滑条：轨道底色和填充色都跟主题走，CF 那款用它的青 */
    if (_sliderTrack) {
        _sliderTrack.backgroundColor = (t == 8) ? JBSRGB(11, 74, 102, 0.55)
                                                : [UIColor colorWithWhite:1 alpha:0.16];
        _sliderFill.backgroundColor = (t == 8) ? JBSRGB(41, 182, 232, 1.0) : JBSAccentColor();
    }

    _activeDot.backgroundColor = (t == 8) ? JBSRGB(41, 182, 232, 1.0) : JBSAccentColor();
    _bubble.layer.cornerRadius = JBSThemeRowRadius(t);
    /* CF 整行压红，左侧那条竖线就不要了，不然红底上再叠一条青线很脏 */
    _indicator.hidden = (t == 8);
    if (t == 8) {
        _titleLabel.layer.shadowColor = UIColor.blackColor.CGColor;
        _titleLabel.layer.shadowOpacity = 0.9;
        _titleLabel.layer.shadowRadius = 0.0;
        _titleLabel.layer.shadowOffset = CGSizeMake(0, 1);
        _fallbackLabel.layer.shadowColor = UIColor.blackColor.CGColor;
        _fallbackLabel.layer.shadowOpacity = 0.9;
        _fallbackLabel.layer.shadowRadius = 0.0;
        _fallbackLabel.layer.shadowOffset = CGSizeMake(0, 1);
        _cfChip.hidden = _sliderRow;
        /* 给小方块让位，行尾提示往左挪 */
        if (_hintLabel) {
            CGFloat w = _hintLabel.bounds.size.width;
            _hintLabel.frame = CGRectMake(self.bounds.size.width - w - 20.0,
                                          _hintLabel.frame.origin.y, w, _hintLabel.frame.size.height);
        }
    } else {
        _titleLabel.layer.shadowOpacity = 0.0;
        _fallbackLabel.layer.shadowOpacity = 0.0;
        _cfChip.hidden = YES;
        if (_hintLabel) {
            CGFloat w = _hintLabel.bounds.size.width;
            _hintLabel.frame = CGRectMake(self.bounds.size.width - w - 14.0,
                                          _hintLabel.frame.origin.y, w, _hintLabel.frame.size.height);
        }
    }
}

/* UIControl 的 highlighted setter 由系统在触摸进出时调用，这里转成自己的存储属性。 */
- (void)setHighlighted:(BOOL)highlighted {
    [self setJitHighlighted:highlighted];
}

- (void)setJitHighlighted:(BOOL)highlighted {
    if (_jitHighlighted == highlighted) return;
    _jitHighlighted = highlighted;
    UIColor *accent = JBSAccentColor();
    (void)accent;
    CGAffineTransform iconScale = highlighted
        ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
    self.indicator.backgroundColor = accent;
    [UIView animateWithDuration:0.16 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.bubble.backgroundColor = highlighted
            ? JBSThemeRowHighlight(self.themeIndex)
            : UIColor.clearColor;
        self.indicator.alpha = highlighted ? 1.0 : 0.0;
        self.titleLabel.alpha = highlighted ? 1.0 : 0.92;
        self.glyph.transform = iconScale;
        self.fallbackLabel.transform = iconScale;
    } completion:nil];
    if (highlighted) {
        UIImpactFeedbackGenerator *fb =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [fb impactOccurred];
    }
}
@end

#pragma mark - 环本体

@interface JBSRingView () <UIGestureRecognizerDelegate> {
    JBSRingPoint _centers[24];   /* 每页行数上限 20，留点余量；原来是 12，设到 13 行就写越界直接注销 */
    NSInteger _count;
}
@property(nonatomic) BOOL edgeRight;
@property(nonatomic) UIEdgeInsets safeInsets;
@property(nonatomic) CGPoint anchor;
@property(nonatomic) CGFloat radius;
@property(nonatomic, strong) NSArray<JBSRingItemView *> *itemViews;
/* 分页：全部动作留在 allActions 里，itemViews 只装当前页的行。
 * 一行行往下排，超过 PanelPerPage（默认 6）就翻页，面板顶部有翻页条。 */
@property(nonatomic, strong) NSArray<JBSQuickAction *> *allActions;
@property(nonatomic) NSInteger pageSize;
@property(nonatomic) NSInteger page;
@property(nonatomic) NSInteger pageCount;
@property(nonatomic, strong) UIView *pager;
@property(nonatomic, strong) UILabel *pagerLabel;
@property(nonatomic, strong) NSMutableArray<UIView *> *pagerDots;
@property(nonatomic, strong) UIView *hub;
@property(nonatomic, strong) UIView *tray;      /* 环心的"取消"提示 */
@property(nonatomic, strong) UIView *panel;      /* 贴边的深色玻璃卡片，所有行都在它里面 */
@property(nonatomic, strong) UIView *dim;        /* 轻轻压暗背景，点一下等于取消 */
@property(nonatomic) NSInteger highlighted;
@property(nonatomic) BOOL didReveal;   /* 展开动画只播一次 */
- (void)applyPanelTheme;
@end


@implementation JBSRingView

/* NS_UNAVAILABLE 只是"对外不可用"，实现仍然必须给出 ——
 * 否则 -Wincomplete-implementation 会在 -Werror 下把构建打掉。
 * 抛异常而不是 return nil：真有人走到这里说明调用点写错了，要立刻暴露。 */
- (instancetype)initWithFrame:(CGRect)frame {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                   reason:@"JBSRingView 必须用 initWithAnchor:edgeRight:safeInsets:items:"
                                 userInfo:nil];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                   reason:@"JBSRingView 不支持从 nib 加载"
                                 userInfo:nil];
}

- (instancetype)initWithAnchor:(CGPoint)anchor edgeRight:(BOOL)edgeRight
                    safeInsets:(UIEdgeInsets)safeInsets
                         items:(NSArray<JBSQuickAction *> *)items {
    CGRect frame = UIScreen.mainScreen.bounds;
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.anchor = anchor;
        self.edgeRight = edgeRight;
        self.safeInsets = safeInsets;
        self.highlighted = -1;
        self.userInteractionEnabled = YES;
        /* 环只是显示层，触摸全部交给宿主窗口转发（trackFinger:），
         * 这样手势识别器还在原窗口上，不会被这一层截断。 */
        self.accessibilityViewIsModal = YES;

        NSMutableArray<JBSQuickAction *> *usable = [NSMutableArray array];
        for (JBSQuickAction *a in items) {
            if (a.requiresAppInstalled) {
                BOOL any = NO;
                for (NSString *s in a.urlSchemes) if (JBSSchemeIsAvailable(s)) { any = YES; break; }
                if (!any) continue;
            }
            [usable addObject:a];
        }
        /* 分页之后一屏最多 8 行，_centers[12] 只装当前页，所以总数上限可以放到
         * 全部动作表那么长（17 个：12 个内置 + 5 个自定义槽）。 */
        if (usable.count > 20) [usable removeObjectsInRange:NSMakeRange(20, usable.count - 20)];

        CGFloat diameter = JBSPrefDouble(@"RingItemDiameter", 46.0);
        if (diameter < 36.0) diameter = 36.0;
        if (diameter > 60.0) diameter = 60.0;
        self.radius = JBSRingRadius(frame.size.width, frame.size.height,
                                    JBSPrefDouble(@"RingRadius", 86.0));

        /* 贴边卡片：不再是散落在屏幕上的气泡，也不再是一大块灰板。
         * 一块窄长的深色玻璃卡片贴着短柄那一侧，行内左图标右文字，
         * 视觉上就是"从短柄拉出来的一列快捷方式"。 */
        _dim = [[UIView alloc] initWithFrame:self.bounds];
        _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _dim.backgroundColor = UIColor.blackColor;
        _dim.alpha = 0.0;
        _dim.userInteractionEnabled = NO;
        [self addSubview:_dim];

        _panel = [[UIView alloc] initWithFrame:CGRectZero];
        /* 液态玻璃：一层薄薄的暗色底 + 系统材质模糊 + 顶部高光。
         * 底垫留着，万一某些机型/场景下模糊不渲染，卡片仍然看得见。 */
        /* 底色略加实：太透时毛玻璃会把身后的浅色界面吸到卡片边缘，
         * 在浅色背景上就成了一圈"白边/白角"，看着像白色阴影。 */
        _panel.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.72];
        _panel.layer.cornerRadius = 22;
        _panel.layer.cornerCurve = kCACornerCurveContinuous;
        _panel.layer.borderWidth = 0.5;
        _panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
        _panel.layer.shadowColor = UIColor.blackColor.CGColor;
        _panel.layer.shadowOpacity = 0.30;
        _panel.layer.shadowRadius = 20;
        _panel.layer.shadowOffset = CGSizeMake(0, 8);
        _panel.alpha = 0.0;
        [self addSubview:_panel];

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        if (!blur) blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:blur];
        glass.userInteractionEnabled = NO;
        glass.tag = 901;
        glass.clipsToBounds = YES;
        glass.layer.cornerRadius = 22;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        [_panel addSubview:glass];

        /* 顶部一层很淡的高光：让卡片上沿"有一道亮边"，玻璃感主要靠它 */
        UIView *sheen = [[UIView alloc] initWithFrame:CGRectZero];
        sheen.userInteractionEnabled = NO;
        sheen.tag = 902;
        /* 高光只贴卡片上沿，自己按圆角裁掉，不然两个上角会露出亮白的直角 */
        sheen.clipsToBounds = YES;
        sheen.layer.cornerRadius = 22;
        sheen.layer.cornerCurve = kCACornerCurveContinuous;
        sheen.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        CAGradientLayer *sheenLayer = [CAGradientLayer layer];
        sheenLayer.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.13].CGColor,
                              (id)[UIColor colorWithWhite:1 alpha:0.03].CGColor,
                              (id)[UIColor clearColor].CGColor];
        sheenLayer.startPoint = CGPointMake(0.5, 0.0);
        sheenLayer.endPoint = CGPointMake(0.5, 1.0);
        [sheen.layer addSublayer:sheenLayer];
        [_panel addSubview:sheen];

        /* 分页：usable 是这次要显示的全部动作，按 PanelPerPage 切页，
         * 面板里一次只装一页的行。翻页就重建这一页（最多 8 行，重建很便宜），
         * 这样 _centers / 高亮 / 命中判断全都不用改成"跨页索引"。 */
        self.allActions = usable;
        /* 每页行数还要受屏幕高度约束：20 行 × 46pt 就是一屏放不下，
         * 面板会被顶出屏幕、_centers 也会越界。这里按可用高度夹一次，
         * 设置页填 20 时实际一页放得下多少就多少。 */
        NSInteger wantRows = JBSPanelPerPage();
        CGFloat rowDiameter = JBSPrefDouble(@"RingItemDiameter", 46.0);
        if (rowDiameter < 36.0) rowDiameter = 36.0;
        if (rowDiameter > 60.0) rowDiameter = 60.0;
        CGFloat availH = self.bounds.size.height - 100.0;
        NSInteger fitRows = (NSInteger)floor((availH - 30.0 - 8.0 + 2.0) / (rowDiameter + 2.0));
        if (fitRows < 4) fitRows = 4;
        if (fitRows > 20) fitRows = 20;
        if (wantRows > fitRows) {
            JBSQuickLog(@"面板：每页设了 %ld 行，屏幕放不下，实际按 %ld 行分页",
                        (long)wantRows, (long)fitRows);
            wantRows = fitRows;
        }
        self.pageSize = wantRows;
        NSInteger total = (NSInteger)usable.count;
        self.pageCount = (NSInteger)((total + self.pageSize - 1) / MAX(self.pageSize, (NSInteger)1));
        if (self.pageCount < 1) self.pageCount = 1;
        self.page = 0;
        [self installPageRows];
        [self buildPager];

        /* 环心的取消区：手指回到环心即取消。视觉上是个小圆点，不用文字。 */
        CGFloat hubSide = diameter * 0.34;
        _hub = [[UIView alloc] initWithFrame:CGRectMake(0, 0, hubSide, hubSide)];
        _hub.center = anchor;
        _hub.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.55];
        _hub.layer.cornerRadius = hubSide * 0.5;
        _hub.layer.borderWidth = 0.5;
        _hub.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
        _hub.alpha = 0.0;
        _hub.hidden = YES;
        _hub.userInteractionEnabled = NO;
        [self addSubview:_hub];
        [self relayoutPositions];
        [self applyPanelTheme];

        /* 点按式的触摸入口。拖出式下 userInteractionEnabled 由宿主控制，
         * 事件全部落到宿主窗口的手势识别器上，这个 recognizer 收不到东西，
         * 所以两种模式可以共用一个 view 而不打架。 */
        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.cancelsTouchesInView = YES;
        [self addGestureRecognizer:tap];

        /* 长按 = 这一行的副动作（截屏→区域截屏、剪贴板→清空历史）。
         * 0.42s 起步，比点按慢一点，正常点不会有拖影。 */
        UILongPressGestureRecognizer *lp =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.42;
        lp.cancelsTouchesInView = NO;
        [self addGestureRecognizer:lp];

        /* 面板里左右一划也可翻页（和点顶部翻页条等价）。
         * 不抢行的 pan：滑条行的 pan 在子视图上，优先级高于这里。 */
        UISwipeGestureRecognizer *swL =
            [[UISwipeGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(swipeLeftTapped)];
        swL.direction = UISwipeGestureRecognizerDirectionLeft;
        swL.cancelsTouchesInView = NO;
        swL.delegate = self;
        [self addGestureRecognizer:swL];
        UISwipeGestureRecognizer *swR =
            [[UISwipeGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(swipeRightTapped)];
        swR.direction = UISwipeGestureRecognizerDirectionRight;
        swR.cancelsTouchesInView = NO;
        swR.delegate = self;
        [self addGestureRecognizer:swR];
    }
    return self;
}

#pragma mark - 分页

/* 只装当前页的行。init 时（didReveal=NO）行 alpha 留 0，交给展开动画逐行浮现。 */
- (void)installPageRows {
    for (JBSRingItemView *iv in self.itemViews) [iv removeFromSuperview];

    CGFloat d = JBSPrefDouble(@"RingItemDiameter", 46.0);
    if (d < 36.0) d = 36.0;
    if (d > 60.0) d = 60.0;

    NSInteger start = self.page * self.pageSize;
    NSInteger end = MIN(start + self.pageSize, (NSInteger)self.allActions.count);
    NSMutableArray<JBSRingItemView *> *views = [NSMutableArray array];
    for (NSInteger i = start; i < end; i++) {
        JBSRingItemView *iv = [[JBSRingItemView alloc] initWithAction:self.allActions[(NSUInteger)i]
                                                             diameter:d];
        iv.alpha = self.didReveal ? 1.0 : 0.0;
        [_panel addSubview:iv];
        [views addObject:iv];
    }
    self.itemViews = views;
    _count = (NSInteger)views.count;
    NSInteger t = JBSPanelThemeIndex();
    for (JBSRingItemView *iv in views) [iv applyPanelTheme:t];
    /* 展开之后的翻页才需要立刻刷状态；init 阶段交给 controller 统一刷一次就够，
     * 免得在呼出的关键几帧里去查剪贴板数据库。 */
    if (self.didReveal) [self refreshActiveStates];
}

/* 面板顶部的翻页条：左右两个小箭头 + 中间一条分段指示 + 右侧 "1/2"。
 * 只有一页时整个不建，面板顶部不留空白。 */
- (void)buildPager {
    if (self.pageCount <= 1 || _pager) return;
    CGFloat rowW = 164.0;
    _pager = [[UIView alloc] initWithFrame:CGRectMake(8.0, 4.0, rowW, 22.0)];
    _pager.userInteractionEnabled = YES;
    [_panel addSubview:_pager];

    UIButton *prev = [UIButton buttonWithType:UIButtonTypeSystem];
    prev.frame = CGRectMake(-8.0, 0, 34.0, 22.0);
    [prev setImage:[UIImage systemImageNamed:@"chevron.left"] forState:UIControlStateNormal];
    prev.tintColor = [UIColor colorWithWhite:1 alpha:0.55];
    [prev addTarget:self action:@selector(pagerPrevTapped) forControlEvents:UIControlEventTouchUpInside];
    [_pager addSubview:prev];

    UIButton *next = [UIButton buttonWithType:UIButtonTypeSystem];
    next.frame = CGRectMake(rowW - 26.0, 0, 34.0, 22.0);
    [next setImage:[UIImage systemImageNamed:@"chevron.right"] forState:UIControlStateNormal];
    next.tintColor = [UIColor colorWithWhite:1 alpha:0.55];
    [next addTarget:self action:@selector(pagerNextTapped) forControlEvents:UIControlEventTouchUpInside];
    [_pager addSubview:next];

    CGFloat segW = 20.0, segGap = 6.0, segH = 4.0;
    CGFloat totalW = self.pageCount * segW + (self.pageCount - 1) * segGap;
    CGFloat sx = (rowW - totalW) * 0.5 - 10.0;
    self.pagerDots = [NSMutableArray array];
    for (NSInteger i = 0; i < self.pageCount; i++) {
        UIView *seg = [[UIView alloc] initWithFrame:CGRectMake(sx + i * (segW + segGap),
                                                               (22.0 - segH) * 0.5, segW, segH)];
        seg.layer.cornerRadius = segH * 0.5;
        seg.backgroundColor = [UIColor colorWithWhite:1 alpha:0.22];
        seg.userInteractionEnabled = NO;
        [_pager addSubview:seg];
        [self.pagerDots addObject:seg];
    }

    _pagerLabel = [[UILabel alloc] initWithFrame:CGRectMake(sx + totalW + 6.0, 0, 34.0, 22.0)];
    _pagerLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightMedium];
    _pagerLabel.textColor = [UIColor colorWithWhite:1 alpha:0.50];
    [_pager addSubview:_pagerLabel];

    [self updatePager];
}

- (void)updatePager {
    if (!_pager) return;
    _pagerLabel.text = [NSString stringWithFormat:@"%ld/%ld",
                        (long)(self.page + 1), (long)self.pageCount];
    UIColor *on = JBSAccentColor();
    if (JBSPanelThemeIndex() == 8) on = JBSRGB(41, 182, 232, 1.0);
    BOOL lightBg = JBSPanelThemeIsLight(JBSPanelThemeIndex());
    UIColor *off = lightBg ? [UIColor colorWithWhite:0 alpha:0.18]
                           : [UIColor colorWithWhite:1 alpha:0.22];
    for (NSInteger i = 0; i < (NSInteger)self.pagerDots.count; i++) {
        self.pagerDots[(NSUInteger)i].backgroundColor = (i == self.page) ? on : off;
    }
}

/* 手指落在滑条行上时，翻页手势必须让路。
 * 不然快速拖音量/亮度会被判成"左划翻页"：滑条突然消失、跳到第二页，
 * 用户的感觉就是"滑不出来"（录屏时手指更急，更明显）。 */
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if ([g isKindOfClass:UISwipeGestureRecognizer.class]) {
        CGPoint p = [g locationInView:self];
        UIView *hit = [self itemViewAtPoint:p];
        if (hit && [hit isKindOfClass:JBSRingItemView.class] &&
            ((JBSRingItemView *)hit).sliderRow) {
            JBSQuickLog(@"面板：滑条行上的划动不当翻页");
            return NO;
        }
    }
    return YES;
}

- (void)pagerPrevTapped { [self changePage:-1]; }
- (void)pagerNextTapped { [self changePage:1]; }
- (void)swipeLeftTapped { [self changePage:1]; }
- (void)swipeRightTapped { [self changePage:-1]; }

- (void)changePage:(NSInteger)delta {
    NSInteger np = self.page + delta;
    if (np < 0 || np >= self.pageCount) {
        JBSHapticImpact(0);
        return;
    }
    self.page = np;
    self.highlighted = -1;
    [self installPageRows];
    [self relayoutPositions];
    [self updatePager];
    /* 新一页从翻页方向滑进来一点点，方向感清楚 */
    CGFloat dx = (delta > 0) ? 14.0 : -14.0;
    for (JBSRingItemView *iv in self.itemViews) {
        iv.alpha = 0.0;
        iv.transform = CGAffineTransformMakeTranslation(dx, 0.0);
    }
    [UIView animateWithDuration:0.18 delay:0
                        options:UIViewAnimationOptionCurveEaseOut |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        for (JBSRingItemView *iv in self.itemViews) {
            iv.alpha = 1.0;
            iv.transform = CGAffineTransformIdentity;
        }
    } completion:nil];
    JBSHapticImpact(1);
    JBSQuickLog(@"面板：翻到第 %ld/%ld 页（%lu 行）",
                (long)(self.page + 1), (long)self.pageCount, (unsigned long)_count);
}

/* 把偏好里的主题落到面板与每一行上。呼出时、尺寸变化后都走一次。 */
- (void)applyPanelTheme {
    NSInteger t = JBSPanelThemeIndex();
    _panel.backgroundColor = JBSPanelThemeFill(t);
    _panel.layer.borderWidth = JBSPanelThemeBorderWidth(t);
    _panel.layer.borderColor = JBSPanelThemeBorder(t).CGColor;
    if (t == 5) {
        /* 霓虹：黑底改成青色外发光，这是这款唯一的"光" */
        _panel.layer.shadowColor = JBSRGB(0, 214, 255, 1.0).CGColor;
        _panel.layer.shadowOpacity = 0.55;
        _panel.layer.shadowRadius = 12;
        _panel.layer.shadowOffset = CGSizeZero;
    } else {
        _panel.layer.shadowColor = UIColor.blackColor.CGColor;
        _panel.layer.shadowOpacity = (t == 2 || t == 8) ? 0.42 : 0.30;
        _panel.layer.shadowRadius = 20;
        _panel.layer.shadowOffset = CGSizeMake(0, 8);
    }
    _panel.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_panel.bounds
                                                            cornerRadius:22].CGPath;

    UIVisualEffectView *glass = (UIVisualEffectView *)[_panel viewWithTag:901];
    BOOL blur = JBSThemeUsesBlur(t);
    glass.hidden = !blur;
    if (blur) {
        UIBlurEffect *e = [UIBlurEffect effectWithStyle:JBSPanelThemeIsLight(t)
                              ? UIBlurEffectStyleSystemThinMaterialLight
                              : UIBlurEffectStyleSystemThinMaterialDark];
        if (!e) e = [UIBlurEffect effectWithStyle:JBSPanelThemeIsLight(t)
                          ? UIBlurEffectStyleExtraLight : UIBlurEffectStyleDark];
        if (e) glass.effect = e;
    }
    UIView *sheen = [_panel viewWithTag:902];
    sheen.hidden = (t == 2 || t == 8);

    UIView *plate = [_panel viewWithTag:903];
    if (t == 8) {
        if (!plate) {
            plate = [[UIView alloc] initWithFrame:_panel.bounds];
            plate.tag = 903;
            plate.userInteractionEnabled = NO;
            plate.clipsToBounds = YES;
            plate.layer.cornerRadius = 22;
            plate.layer.cornerCurve = kCACornerCurveContinuous;
            [_panel insertSubview:plate atIndex:0];
        }
        plate.hidden = NO;
        plate.frame = _panel.bounds;
        JBSBuildPlateTexture(plate);
    } else if (plate) {
        plate.hidden = YES;
    }

    for (JBSRingItemView *iv in self.itemViews) [iv applyPanelTheme:t];

    /* 翻页条：CF 那款是米白底，白字会糊掉，换成深色 */
    if (_pager) {
        _pagerLabel.textColor = JBSPanelThemeIsLight(t) ? [UIColor colorWithWhite:0 alpha:0.45]
                                                        : [UIColor colorWithWhite:1 alpha:0.50];
        [self updatePager];
    }
}

/* 计算所有条目落点并写进 _centers。任何尺寸变化都调这个。 */
- (void)relayoutPositions {
    if (_count <= 0) return;
    CGFloat rowH = self.itemViews.firstObject.bounds.size.height;
    CGFloat rowW = self.itemViews.firstObject.bounds.size.width;
    CGFloat padY = 8.0;
    CGFloat gap = 2.0;

    /* 有翻页条时顶部多留 30pt（条 22 + 间隙 8），一页时不多占地方 */
    CGFloat topPad = (_pageCount > 1) ? 30.0 : padY;
    CGFloat panelH = topPad + padY + rowH * _count + gap * (_count - 1);
    CGFloat panelW = rowW + 16.0;                 /* 左右各 8pt 内边距 */
    /* 居中模式：面板水平居中，给横屏和 iPad 用；贴边仍是默认。
     * 居中时不再按边距塞，屏幕上左右留白一样多。 */
    CGFloat x = self.edgeRight ? (self.bounds.size.width - panelW - 5.0) : 5.0;
    if (JBSPrefBool(@"PanelCentered", NO)) {
        x = (self.bounds.size.width - panelW) * 0.5;
    }
    CGFloat y = self.anchor.y - panelH * 0.5;
    CGFloat minY = self.safeInsets.top + 10.0;
    CGFloat maxY = self.bounds.size.height - self.safeInsets.bottom - panelH - 10.0;
    if (maxY < minY) maxY = minY;
    if (y < minY) y = minY;
    if (y > maxY) y = maxY;

    self.panel.frame = CGRectMake(x, y, panelW, panelH);
    /* 玻璃与高光跟随卡片尺寸（旋转/换行高时都要重排） */
    UIView *glass = [self.panel viewWithTag:901];
    glass.frame = self.panel.bounds;
    UIView *sheen = [self.panel viewWithTag:902];
    sheen.frame = CGRectMake(0, 0, panelW, MAX(24.0, panelH * 0.40));
    UIView *plate = [self.panel viewWithTag:903];
    plate.frame = self.panel.bounds;
    /* 阴影按圆角路径画：不让系统去算半透明内容的 alpha，边缘更干净 */
    self.panel.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:self.panel.bounds cornerRadius:22].CGPath;
    for (CALayer *l in sheen.layer.sublayers) l.frame = sheen.bounds;
    _pager.frame = CGRectMake(8.0, 6.0, rowW, 22.0);
    NSInteger n = MIN(_count, (NSInteger)24);
    for (NSInteger i = 0; i < n; i++) {
        JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
        iv.frame = CGRectMake(8.0, topPad + i * (rowH + gap), rowW, rowH);
        CGRect inSelf = [iv convertRect:iv.bounds toView:self];
        _centers[i] = (JBSRingPoint){CGRectGetMidX(inSelf), CGRectGetMidY(inSelf)};
    }
}

- (void)relayoutWithAnchor:(CGPoint)anchor edgeRight:(BOOL)edgeRight
                safeInsets:(UIEdgeInsets)safeInsets {
    self.anchor = anchor;
    self.edgeRight = edgeRight;
    self.safeInsets = safeInsets;
    self.radius = JBSRingRadius(self.bounds.size.width, self.bounds.size.height,
                                JBSPrefDouble(@"RingRadius", 86.0));
    self.hub.center = anchor;
    /* 主题可能在设置页刚改过，每次呼出按当前偏好重刷一遍 */
    [self applyPanelTheme];
    [self relayoutPositions];
    CGFloat progress = self.itemViews.firstObject.alpha > 0.5 ? 1.0 : 0.0;
    [self revealWithProgress:progress];
}

- (void)revealWithProgress:(CGFloat)progress {
    CGFloat p = MAX(0.0, MIN(1.0, progress));
    CGFloat eased = (CGFloat)JBSRingEase(p);

    if (p >= 0.999) {
        /* 点按打开：整条卡片从边缘"弹"出来，行从上到下依次浮现。
         * 只播一次，旋转重排时不再重复（那时直接把状态设成最终值）。 */
        if (self.didReveal) {
            self.dim.alpha = 0.26;
            self.panel.alpha = 1.0;
            self.panel.transform = CGAffineTransformIdentity;
            for (JBSRingItemView *iv in self.itemViews) {
                iv.alpha = 1.0;
                iv.transform = CGAffineTransformIdentity;
            }
            return;
        }
        self.didReveal = YES;
        CGFloat dir = self.edgeRight ? 1.0 : -1.0;

        self.dim.alpha = 0.0;
        [UIView animateWithDuration:0.22 animations:^{ self.dim.alpha = 0.26; }];

        self.panel.alpha = 0.0;
        self.panel.transform = CGAffineTransformMakeTranslation(dir * 18.0, 0);
        [UIView animateWithDuration:0.34 delay:0
             usingSpringWithDamping:0.84 initialSpringVelocity:0.7
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.panel.alpha = 1.0;
            self.panel.transform = CGAffineTransformIdentity;
        } completion:nil];

        NSInteger i = 0;
        for (JBSRingItemView *iv in self.itemViews) {
            iv.alpha = 0.0;
            iv.transform = CGAffineTransformMakeTranslation(dir * 8.0, 0);
            NSTimeInterval delay = 0.02 * (NSTimeInterval)i;
            [UIView animateWithDuration:0.20 delay:delay
                                options:UIViewAnimationOptionCurveEaseOut |
                                        UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                iv.alpha = 1.0;
                iv.transform = CGAffineTransformIdentity;
            } completion:nil];
            i++;
        }
        return;
    }

    /* 中间进度（拖动式/预演）：按比例直接给值，不做动画 */
    self.dim.alpha = 0.26 * eased;
    self.panel.alpha = eased;
    CGFloat dx = (self.edgeRight ? 1.0 : -1.0) * 22.0 * (1.0 - eased);
    self.panel.transform = CGAffineTransformMakeTranslation(dx, 0);
    for (JBSRingItemView *iv in self.itemViews) iv.alpha = eased;
}

- (NSInteger)trackFinger:(CGPoint)finger {
    if (_count <= 0) return -1;
    CGFloat itemD = self.itemViews.firstObject.bounds.size.width;
    /* 手指离环心太近 → 视为取消意图，不高亮任何条目 */
    CGPoint d = CGPointMake(finger.x - self.anchor.x, finger.y - self.anchor.y);
    CGFloat distFromAnchor = sqrt(d.x * d.x + d.y * d.y);
    NSInteger hit = -1;
    if (distFromAnchor > itemD * 0.55) {
        hit = JBSRingHitTest((JBSRingPoint){finger.x, finger.y}, _centers,
                             (int)_count, itemD * 1.35);
    }
    if (hit != self.highlighted) {
        for (NSInteger i = 0; i < _count; i++)
            ((JBSRingItemView *)self.itemViews[(NSUInteger)i]).highlighted = (i == hit);
        self.highlighted = hit;
        if (hit >= 0) {
            /* 高亮时把环心提示收掉，视觉上聚焦到选中项 */
            [UIView animateWithDuration:0.12 animations:^{ self.hub.alpha = 0.0; }];
        } else {
            [UIView animateWithDuration:0.12 animations:^{ self.hub.alpha = 0.9; }];
        }
    }
    return hit;
}

- (NSInteger)highlightedIndex { return self.highlighted; }

- (void)setHighlightedIndex:(NSInteger)index {
    if (index < -1 || index >= _count) index = -1;
    if (index == self.highlighted) return;
    for (NSInteger i = 0; i < _count; i++)
        ((JBSRingItemView *)self.itemViews[(NSUInteger)i]).highlighted = (i == index);
    self.highlighted = index;
}

- (UIView *)itemViewAtPoint:(CGPoint)point {
    if (!self.tapSelectEnabled) return nil;
    /* 不能"第一个包含点的就算" —— 环形排布时相邻气泡的外接矩形会重叠，
     * 按下"付款码"很可能先命中排在它前面的"扫一扫"，表现就是点付款码弹出扫一扫。
     * 所以在所有包含该点的条目里，取圆心离手指最近的那个。 */
    JBSRingItemView *best = nil;
    CGFloat bestDist = CGFLOAT_MAX;
    for (JBSRingItemView *iv in self.itemViews) {
        /* 命中区按气泡本身算，但往外放 6pt —— 手指不会正好点在圆心，
         * 而且标题在气泡下面，点标题也该算选中。 */
        CGRect bubble = CGRectInset(iv.bubble.frame, -6, -6);
        bubble = [iv convertRect:bubble toView:self];
        CGRect withTitle = CGRectUnion(bubble, [iv convertRect:iv.titleLabel.frame toView:self]);
        if (!CGRectContainsPoint(withTitle, point)) continue;
        CGPoint c = iv.center;
        CGFloat dx = point.x - c.x, dy = point.y - c.y;
        CGFloat d = sqrt(dx * dx + dy * dy);
        if (d < bestDist) { bestDist = d; best = iv; }
    }
    return best;
}

/* 面板打开时刷一次各行的"开着"状态。放这里而不是定时轮询：
 * 面板停留通常一两秒，够用，也不增加后台负担。 */
- (void)refreshActiveStates {
    for (JBSRingItemView *iv in self.itemViews) {
        [iv setActiveState:JBSActionIsOn(iv.action.identifier)];
        /* 滑条读数、手电开/关、静音状态、剪贴板条数 —— 面板一展开就得是对的 */
        [iv refreshLiveValue];
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)g {
    if (!self.tapSelectEnabled) return;
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:self];
    UIView *hit = [self itemViewAtPoint:p];
    if (!hit) return;
    JBSRingItemView *iv = (JBSRingItemView *)hit;
    if (iv.sliderRow) return;   /* 滑条行只有拖动，长按不算副动作 */
    NSUInteger idx = [self.itemViews indexOfObject:iv];
    if (idx != NSNotFound) [self setHighlightedIndex:(NSInteger)idx];
    JBSQuickLog(@"环：长按 %@", iv.action.identifier);
    JBSHapticImpact(2);
    void (^cb)(JBSQuickAction *) = self.onItemLongPressed;
    if (cb) cb(iv.action);
}

- (void)handleTap:(UITapGestureRecognizer *)g {
    /* 先记一笔再判断开关：不然"点了没反应"时日志里空空的，分不清是
     * 手势没到、还是选择被关掉了。 */
    JBSQuickLog(@"环：点击手势 state=%ld tapEnabled=%d count=%lu",
                (long)g.state, (int)self.tapSelectEnabled, (unsigned long)self.itemViews.count);
    if (!self.tapSelectEnabled) return;
    /* UIGestureRecognizerStateRecognized 在 UIKit 里就是 Ended 的别名（同值），
     * 这里只需要确认"手势已结束"。 */
    if (g.state != UIGestureRecognizerStateEnded)
        return;
    CGPoint p = [g locationInView:self];
    UIView *hit = [self itemViewAtPoint:p];
    JBSQuickLog(@"环：点击 (%.0f,%.0f) 命中=%@", p.x, p.y,
                hit ? ((JBSRingItemView *)hit).action.identifier : @"空白");
    if (!hit) {
        /* 点空白 = 取消。这个反馈很重要：用户点歪了要知道是"关掉了"。 */
        if (self.onCancel) self.onCancel();
        return;
    }
    [self itemTapped:(JBSRingItemView *)hit];
}

- (void)itemTapped:(JBSRingItemView *)iv {
    if (!self.tapSelectEnabled) return;
    /* 滑条行：点一下前进一档（+25%，到头回到 25%），不收面板。
     * 拖动是主用法，但手指按不稳的时候（录屏、单手、戴手套）点按还能调，
     * 不然"拖不动"就等于这条滑条废了。 */
    if (iv.sliderRow) {
        [iv stepSliderBy:0.25];
        JBSQuickLog(@"环：点了滑条行 %@，前进一档", iv.action.identifier);
        return;
    }
    NSUInteger found = [self.itemViews indexOfObject:iv];
    if (found == NSNotFound) return;
    NSInteger idx = (NSInteger)found;
    [self setHighlightedIndex:idx];
    JBSQuickAction *a = iv.action;
    void (^cb)(JBSQuickAction *) = self.onItemSelected;
    JBSHapticImpact(1);
    if (cb) cb(a);
}

- (BOOL)containsFinger:(CGPoint)finger {
    CGFloat itemD = self.itemViews.firstObject.bounds.size.width;
    CGFloat maxR = self.radius + itemD * 1.6;
    CGPoint d = CGPointMake(finger.x - self.anchor.x, finger.y - self.anchor.y);
    return sqrt(d.x * d.x + d.y * d.y) <= maxR;
}

- (JBSQuickAction *)commit {
    NSInteger i = self.highlighted;
    if (i < 0 || i >= _count) return nil;
    JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
    JBSHapticImpact(1);
    return iv.action;
}

- (void)dismissWithSelection:(BOOL)selection completion:(void (^)(void))completion {
    NSInteger sel = self.highlighted;
    CGFloat dir = self.edgeRight ? 1.0 : -1.0;
    [UIView animateWithDuration:selection ? 0.07 : 0.16 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionCurveEaseIn
                     animations:^{
        for (NSInteger i = 0; i < self->_count; i++) {
            JBSRingItemView *iv = self.itemViews[(NSUInteger)i];
            iv.alpha = 0.0;
            /* 选中的那一行轻轻放大一下再消失，其余行沿用"贴回边缘"的位移 */
            if (i == sel) {
                iv.transform = CGAffineTransformMakeScale(1.04, 1.04);
            } else {
                iv.transform = CGAffineTransformMakeTranslation(dir * 10.0, 0);
            }
        }
        self.hub.alpha = 0.0;
        /* 面板和压暗层以前不参与淡出：行里的图标文字先没了，深色卡片还
         * 挂在屏幕上，真机看起来就是"右边缘一块空黑框"。现在一起淡。 */
        self.panel.alpha = 0.0;
        self.dim.alpha = 0.0;
        self.panel.transform = CGAffineTransformMakeTranslation(dir * 14.0, 0);
    } completion:^(BOOL finished) {
        self.hidden = YES;
        [self removeFromSuperview];
        if (completion) completion();
    }];
}

@end