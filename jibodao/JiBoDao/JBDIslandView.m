#import "JBDIslandView.h"

@implementation JBDIslandView {
    UIImageView *_artView;
    UILabel *_titleLabel;
    UILabel *_dimLabel;
    UILabel *_hiLabel;
    CALayer *_sweepMask;
    NSMutableArray<UIView *> *_bars;
    NSString *_artKey;
    NSString *_lastTitle;
    NSString *_lastSub;
    BOOL _barsRunning;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.97];
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        _textColor = [UIColor whiteColor];

        _artView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _artView.contentMode = UIViewContentModeScaleAspectFill;
        _artView.clipsToBounds = YES;
        _artView.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1.0];
        [self addSubview:_artView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.7;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_titleLabel];

        _dimLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _dimLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        _dimLabel.textAlignment = NSTextAlignmentCenter;
        _dimLabel.adjustsFontSizeToFitWidth = YES;
        _dimLabel.minimumScaleFactor = 0.6;
        _dimLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _dimLabel.hidden = YES;
        [self addSubview:_dimLabel];

        _hiLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _hiLabel.font = _dimLabel.font;
        _hiLabel.textAlignment = NSTextAlignmentCenter;
        _hiLabel.adjustsFontSizeToFitWidth = YES;
        _hiLabel.minimumScaleFactor = 0.6;
        _hiLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _hiLabel.hidden = YES;
        [self addSubview:_hiLabel];

        _bars = [NSMutableArray arrayWithCapacity:4];
        for (NSInteger i = 0; i < 4; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
            bar.backgroundColor = [UIColor whiteColor];
            bar.layer.anchorPoint = CGPointMake(0.5, 1.0);
            bar.hidden = YES;
            [self addSubview:bar];
            [_bars addObject:bar];
        }
    }
    return self;
}

- (void)setTextColor:(UIColor *)textColor {
    _textColor = textColor ?: [UIColor whiteColor];
    _titleLabel.textColor = _textColor;
    _hiLabel.textColor = _textColor;
    _dimLabel.textColor = [_textColor colorWithAlphaComponent:0.5];
    for (UIView *bar in _bars) bar.backgroundColor = _textColor;
}

#pragma mark - 布局

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w < 60 || h < 28) return;

    self.layer.cornerRadius = h / 2.0;

    CGFloat pad = 12.0;
    CGFloat art = MIN(42.0, h - 18.0);
    _artView.frame = CGRectMake(pad, (h - art) / 2.0, art, art);
    _artView.layer.cornerRadius = (self.mode == JBDIslandModeMusic) ? art / 2.0 : 9.0;

    CGFloat barsW = (self.mode == JBDIslandModeMusic) ? 26.0 : 0.0;
    CGFloat textX = CGRectGetMaxX(_artView.frame) + 10.0;
    CGFloat textW = w - textX - pad - barsW;
    if (textW < 40) textW = MAX(20.0, w - textX - pad);

    CGFloat lineH = 16.0;
    BOOL twoLines = (_dimLabel.hidden == NO || _hiLabel.hidden == NO);
    CGFloat blockH = twoLines ? (lineH * 2.0 + 2.0) : lineH;
    CGFloat textY = (h - blockH) / 2.0;

    if (self.mode == JBDIslandModeMusic) {
        // 音乐态：歌名贴顶居中，歌词（歌手）贴底居中
        CGFloat padV = 6.0;
        _titleLabel.frame = CGRectMake(textX, padV, textW, lineH);
        CGFloat subH = 15.0;
        _dimLabel.frame = CGRectMake(textX, h - padV - subH, textW, subH);
        _hiLabel.frame = _dimLabel.frame;
    } else {
        _titleLabel.frame = CGRectMake(textX, textY, textW, lineH);
        _dimLabel.frame = CGRectMake(textX, textY + lineH + 2.0, textW, lineH);
        _hiLabel.frame = _dimLabel.frame;
    }
    _titleLabel.textAlignment = (self.mode == JBDIslandModeMusic) ? NSTextAlignmentCenter : NSTextAlignmentLeft;

    if (barsW > 0) {
        CGFloat barH = MIN(24.0, h - 22.0);
        CGFloat startX = w - pad - 22.0;
        for (NSInteger i = 0; i < _bars.count; i++) {
            UIView *bar = _bars[i];
            bar.bounds = CGRectMake(0, 0, 3.0, barH);
            bar.layer.position = CGPointMake(startX + i * 7.0 + 1.5, h / 2.0 + barH / 2.0);
        }
    }

    if (_sweepMask) {
        _sweepMask.frame = _hiLabel.bounds;
        _hiLabel.layer.mask = _sweepMask;
        [self restartSweep];
    }
}

#pragma mark - 内容

- (void)applyMusicTitle:(NSString *)title subtitle:(NSString *)subtitle artwork:(UIImage *)artwork playing:(BOOL)playing {
    BOOL becameMusic = (self.mode != JBDIslandModeMusic);
    self.mode = JBDIslandModeMusic;
    self.musicPlaying = playing;

    BOOL contentChanged = becameMusic;

    NSString *head = title.length ? title : @"正在播放";
    if (![(head ?: @"") isEqualToString:(_lastTitle ?: @"")]) {
        _lastTitle = head;
        _titleLabel.text = head;
        contentChanged = YES;
    }

    NSString *sub = subtitle.length ? subtitle : @"";
    BOOL subChanged = ![(sub ?: @"") isEqualToString:(_lastSub ?: @"")];
    if (subChanged) {
        _lastSub = sub;
        _dimLabel.text = sub;
        _hiLabel.text = sub;
        _dimLabel.hidden = (sub.length == 0);
        _hiLabel.hidden = (sub.length == 0);
        contentChanged = YES;
    }

    NSString *artKey = artwork ? [NSString stringWithFormat:@"%p", artwork] : @"";
    if (![(artKey ?: @"") isEqualToString:(_artKey ?: @"")]) {
        _artKey = artKey;
        _artView.image = artwork;
        contentChanged = YES;
    }

    if (sub.length && _sweepMask == nil) {
        _sweepMask = [CALayer layer];
        _sweepMask.backgroundColor = [UIColor whiteColor].CGColor;
        _sweepMask.anchorPoint = CGPointZero;
        _sweepMask.position = CGPointZero;
        _hiLabel.layer.mask = _sweepMask;
    }

    if (contentChanged) {
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }

    if ((subChanged || becameMusic) && sub.length && _hiLabel.hidden == NO) {
        _sweepMask.frame = _hiLabel.bounds;
        [self restartSweep];
    }

    for (UIView *bar in _bars) bar.hidden = !playing;
    [self updateSpin:playing];
    if (playing) [self startBars];
    else [self stopBars];
}

- (void)applyMessageApp:(NSString *)appName title:(NSString *)title body:(NSString *)body icon:(UIImage *)icon {
    BOOL becameMessage = (self.mode != JBDIslandModeMessage);
    self.mode = JBDIslandModeMessage;
    self.musicPlaying = NO;

    NSString *head = title.length ? title : (appName.length ? appName : @"新消息");
    NSString *sub = body.length ? body : (appName.length ? appName : @"");
    BOOL contentChanged = becameMessage;

    if (![(head ?: @"") isEqualToString:(_lastTitle ?: @"")]) {
        _lastTitle = head;
        _titleLabel.text = head;
        contentChanged = YES;
    }
    if (![(sub ?: @"") isEqualToString:(_lastSub ?: @"")]) {
        _lastSub = sub;
        _dimLabel.text = sub;
        contentChanged = YES;
    }
    _dimLabel.hidden = (sub.length == 0);
    _dimLabel.alpha = 1.0;

    NSString *artKey = icon ? [NSString stringWithFormat:@"%p", icon] : @"";
    if (![(artKey ?: @"") isEqualToString:(_artKey ?: @"")]) {
        _artKey = artKey;
        _artView.image = icon;
        contentChanged = YES;
    }

    if (becameMessage) {
        [self stopAnimating];
        _hiLabel.hidden = YES;
        _hiLabel.layer.mask = nil;
        _sweepMask = nil;
        for (UIView *bar in _bars) bar.hidden = YES;
    }

    if (contentChanged) {
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }
}

- (void)resumeAnimations {
    if (self.mode != JBDIslandModeMusic || !self.musicPlaying) return;
    [self updateSpin:YES];
    [self startBars];
    if (_sweepMask && _hiLabel.hidden == NO) {
        _sweepMask.frame = _hiLabel.bounds;
        [self restartSweep];
    }
}

#pragma mark - 动画

- (void)updateSpin:(BOOL)playing {
    BOOL spinning = (_artView.layer.animationKeys.count > 0);
    if (playing && !spinning && _artView.image) {
        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @(0.0);
        spin.toValue = @(M_PI * 2.0);
        spin.duration = 10.0;
        spin.repeatCount = HUGE_VALF;
        [_artView.layer addAnimation:spin forKey:@"jbd.spin"];
    } else if ((!playing && spinning) || _artView.image == nil) {
        [_artView.layer removeAnimationForKey:@"jbd.spin"];
    }
}

- (void)startBars {
    if (_barsRunning) return;
    _barsRunning = YES;
    for (NSInteger i = 0; i < _bars.count; i++) {
        UIView *bar = _bars[i];
        [bar.layer removeAllAnimations];
        bar.transform = CGAffineTransformIdentity;
        [UIView animateWithDuration:0.34 + i * 0.07
                              delay:i * 0.06
                            options:UIViewAnimationOptionRepeat | UIViewAnimationOptionAutoreverse | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             bar.transform = CGAffineTransformMakeScale(1.0, (i % 2 == 0) ? 0.45 : 0.7);
                         } completion:nil];
    }
}

- (void)stopBars {
    if (!_barsRunning) return;
    _barsRunning = NO;
    for (UIView *bar in _bars) {
        [bar.layer removeAllAnimations];
        bar.transform = CGAffineTransformIdentity;
    }
}

- (void)restartSweep {
    if (!_sweepMask || _hiLabel.hidden) return;
    [_sweepMask removeAnimationForKey:@"jbd.sweep"];
    CGFloat full = CGRectGetWidth(_hiLabel.bounds);
    if (full <= 1.0) return;
    _sweepMask.bounds = CGRectMake(0, 0, full, CGRectGetHeight(_hiLabel.bounds));
    CABasicAnimation *sweep = [CABasicAnimation animationWithKeyPath:@"bounds.size.width"];
    sweep.fromValue = @(0.0);
    sweep.toValue = @(full);
    sweep.duration = MAX(3.0, full / 45.0);
    sweep.repeatCount = HUGE_VALF;
    sweep.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [_sweepMask addAnimation:sweep forKey:@"jbd.sweep"];
}

- (void)stopAnimating {
    [_artView.layer removeAnimationForKey:@"jbd.spin"];
    _barsRunning = NO;
    for (UIView *bar in _bars) {
        [bar.layer removeAllAnimations];
        bar.transform = CGAffineTransformIdentity;
    }
    [_sweepMask removeAnimationForKey:@"jbd.sweep"];
}

@end
