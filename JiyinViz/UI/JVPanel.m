// JVPanel.m — 频谱设置面板（自绘，无 xib，无 PreferenceLoader）
// 作者：季伯腾
#import "JVPanel.h"
#import "JVOverlay.h"
#import "../Support/JVPrefs.h"

static UIColor *jvColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

@interface JVPanel ()
@end

@implementation JVPanel {
    UIView *_card;
    UILabel *_hint;
    UISwitch *_showSwitch;
    UISegmentedControl *_themeSeg;
    UISlider *_sensSlider;
    UISlider *_widthSlider;
    UISwitch *_lockSwitch;
    UIButton *_autoBtn;
    UIButton *_resetBtn;
    UIButton *_closeBtn;
}

- (instancetype)initWithSize:(CGSize)screenSize {
    if ((self = [super initWithFrame:CGRectMake(0, 0, screenSize.width, screenSize.height)])) {
        self.backgroundColor = [UIColor clearColor];
        [self buildUIWithScreen:screenSize];
    }
    return self;
}

- (UILabel *)caption:(NSString *)text y:(CGFloat)y w:(CGFloat)w pad:(CGFloat)pad {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, w - pad * 2, 18)];
    l.text = text;
    l.textColor = jvColor(0.78f, 0.92f, 0.94f, 1.f);
    l.font = [UIFont systemFontOfSize:12];
    [_card addSubview:l];
    return l;
}

- (void)buildUIWithScreen:(CGSize)screen {
    CGFloat cardW = MIN(310.f, screen.width - 32.f);
    CGFloat x = (screen.width - cardW) * 0.5f;
    CGFloat y = MAX(28.f, screen.height * 0.12f);

    _card = [[UIView alloc] initWithFrame:CGRectMake(x, y, cardW, 100)];
    _card.backgroundColor = jvColor(0.05f, 0.10f, 0.12f, 0.96f);
    _card.layer.cornerRadius = 14.f;
    _card.layer.borderWidth = 1.f;
    _card.layer.borderColor = jvColor(0.20f, 0.85f, 0.92f, 0.55f).CGColor;
    [self addSubview:_card];

    CGFloat pad = 14.f;
    CGFloat cy = 12.f;

    /* 标题 + 关闭 */
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, cy, cardW - pad * 2 - 34, 22)];
    title.text = @"季音 频谱";
    title.textColor = jvColor(0.45f, 1.0f, 1.0f, 1.0f);
    title.font = [UIFont boldSystemFontOfSize:16];
    [_card addSubview:title];

    _closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeBtn.frame = CGRectMake(cardW - pad - 28, cy - 2, 28, 28);
    [_closeBtn setTitle:@"×" forState:UIControlStateNormal];
    _closeBtn.titleLabel.font = [UIFont systemFontOfSize:24];
    [_closeBtn setTitleColor:jvColor(0.55f, 0.90f, 0.95f, 1.f) forState:UIControlStateNormal];
    [_closeBtn addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_closeBtn];
    cy += 26;

    _hint = [[UILabel alloc] initWithFrame:CGRectMake(pad, cy, cardW - pad * 2, 30)];
    _hint.text = @"拖动频谱摆位置 · 双指捏合调大小 · 三指轻点屏幕开关";
    _hint.numberOfLines = 2;
    _hint.textColor = jvColor(0.60f, 0.80f, 0.82f, 1.f);
    _hint.font = [UIFont systemFontOfSize:11];
    [_card addSubview:_hint];
    cy += 34;

    /* ---- 显示总开关 ---- */
    UILabel *showL = [[UILabel alloc] initWithFrame:CGRectMake(pad, cy + 5, 120, 26)];
    showL.text = @"显示频谱";
    showL.textColor = jvColor(0.85f, 0.95f, 0.97f, 1.f);
    showL.font = [UIFont systemFontOfSize:14];
    [_card addSubview:showL];

    _showSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - pad - 51, cy, 51, 31)];
    _showSwitch.on = [[JVOverlay shared] visible];
    [_showSwitch addTarget:self action:@selector(showChanged) forControlEvents:UIControlEventValueChanged];
    [_card addSubview:_showSwitch];
    cy += 42;

    /* ---- 自动大小 + 复位 ---- */
    CGFloat halfW = (cardW - pad * 2 - 8) * 0.5f;

    _autoBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _autoBtn.frame = CGRectMake(pad, cy, halfW, 34);
    [_autoBtn setTitle:@"自动大小" forState:UIControlStateNormal];
    _autoBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    _autoBtn.backgroundColor = jvColor(0.10f, 0.40f, 0.44f, 1.f);
    _autoBtn.layer.cornerRadius = 8.f;
    [_autoBtn setTitleColor:jvColor(0.80f, 1.0f, 1.0f, 1.f) forState:UIControlStateNormal];
    [_autoBtn addTarget:self action:@selector(autoTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_autoBtn];

    _resetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _resetBtn.frame = CGRectMake(pad + halfW + 8, cy, halfW, 34);
    [_resetBtn setTitle:@"位置复位" forState:UIControlStateNormal];
    _resetBtn.titleLabel.font = [UIFont systemFontOfSize:13];
    _resetBtn.backgroundColor = jvColor(0.10f, 0.30f, 0.34f, 1.f);
    _resetBtn.layer.cornerRadius = 8.f;
    [_resetBtn setTitleColor:jvColor(0.78f, 0.96f, 0.98f, 1.f) forState:UIControlStateNormal];
    [_resetBtn addTarget:self action:@selector(resetTapped) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:_resetBtn];
    cy += 44;

    /* ---- 配色 ---- */
    [self caption:@"配色" y:cy w:cardW pad:pad];
    cy += 20;

    _themeSeg = [[UISegmentedControl alloc] initWithItems:@[@"青", @"冰白", @"荧光", @"品红"]];
    _themeSeg.frame = CGRectMake(pad, cy, cardW - pad * 2, 30);
    NSInteger cur = JVPrefsInt(@"palette", 0);
    if (cur >= 0 && cur < 4) _themeSeg.selectedSegmentIndex = cur;
    [_themeSeg addTarget:self action:@selector(themeChanged) forControlEvents:UIControlEventValueChanged];
    if (@available(iOS 13.0, *)) {
        _themeSeg.selectedSegmentTintColor = jvColor(0.10f, 0.44f, 0.50f, 1.f);
    }
    [_card addSubview:_themeSeg];
    cy += 40;

    /* ---- 灵敏度 ---- */
    [self caption:@"灵敏度" y:cy w:cardW pad:pad];
    cy += 20;

    _sensSlider = [[UISlider alloc] initWithFrame:CGRectMake(pad, cy, cardW - pad * 2, 28)];
    _sensSlider.minimumValue = 0.4f;
    _sensSlider.maximumValue = 3.0f;
    _sensSlider.value = JVPrefsFloat(@"sensitivity", 1.0f);
    [_sensSlider addTarget:self action:@selector(sensChanged) forControlEvents:UIControlEventValueChanged];
    [_card addSubview:_sensSlider];
    cy += 34;

    /* ---- 大小 ---- */
    [self caption:@"大小" y:cy w:cardW pad:pad];
    cy += 20;

    _widthSlider = [[UISlider alloc] initWithFrame:CGRectMake(pad, cy, cardW - pad * 2, 28)];
    _widthSlider.minimumValue = 0.20f;
    _widthSlider.maximumValue = 1.0f;
    _widthSlider.value = [[JVOverlay shared] widthFraction];
    [_widthSlider addTarget:self action:@selector(widthChanged) forControlEvents:UIControlEventValueChanged];
    [_card addSubview:_widthSlider];
    cy += 36;

    /* ---- 固定 ---- */
    UILabel *lockL = [[UILabel alloc] initWithFrame:CGRectMake(pad, cy + 5, 160, 26)];
    lockL.text = @"固定位置（锁定）";
    lockL.textColor = jvColor(0.85f, 0.95f, 0.97f, 1.f);
    lockL.font = [UIFont systemFontOfSize:14];
    [_card addSubview:lockL];

    _lockSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - pad - 51, cy, 51, 31)];
    _lockSwitch.on = [[JVOverlay shared] locked];
    [_lockSwitch addTarget:self action:@selector(lockChanged) forControlEvents:UIControlEventValueChanged];
    [_card addSubview:_lockSwitch];
    cy += 44;

    CGRect cf = _card.frame;
    cf.size.height = cy + 4;
    _card.frame = cf;

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped:)];
    tap.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self addGestureRecognizer:tap];
}

#pragma mark - 交互

- (void)showChanged {
    [[JVOverlay shared] setVisible:_showSwitch.isOn];
}

- (void)autoTapped {
    [[JVOverlay shared] applyAutoSize];
    _widthSlider.value = [[JVOverlay shared] widthFraction];
}

- (void)resetTapped {
    [[JVOverlay shared] resetPosition];
}

- (void)themeChanged {
    [[JVOverlay shared] setPalette:_themeSeg.selectedSegmentIndex];
}

- (void)sensChanged {
    [[JVOverlay shared] setSensitivity:_sensSlider.value];
}

- (void)widthChanged {
    [[JVOverlay shared] setWidthFraction:_widthSlider.value];
}

- (void)lockChanged {
    [[JVOverlay shared] setLocked:_lockSwitch.isOn];
}

- (void)closeTapped {
    [[JVOverlay shared] hideSettings];
}

- (void)backdropTapped:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:self];
    if (!CGRectContainsPoint(_card.frame, p)) {
        [[JVOverlay shared] hideSettings];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    CGPoint p = [touch locationInView:self];
    return !CGRectContainsPoint(_card.frame, p);
}

#pragma mark - 同步

- (void)setLocked:(BOOL)locked {
    _lockSwitch.on = locked;
}

- (void)syncWidth:(CGFloat)fraction {
    _widthSlider.value = fraction;
}

- (void)syncVisible:(BOOL)visible {
    _showSwitch.on = visible;
}

- (void)refreshStats {
}

@end