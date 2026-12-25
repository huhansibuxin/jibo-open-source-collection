#import "JBSPanel.h"
#import "JBSControls.h"

static UIColor *JBSColorHex(NSUInteger hex, CGFloat a) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:a];
}

/* ================= 模式卡片 ================= */
@interface JBSModeCard ()
@property (nonatomic, strong) UIImageView *glyphView;
@property (nonatomic, strong) UILabel *titleLabel2;
@property (nonatomic, strong) UILabel *subtitleLabel;
@end

@implementation JBSModeCard {
    CAShapeLayer *_border;
}

- (instancetype)initWithMode:(JBSMode)mode glyph:(NSString *)symbol title:(NSString *)t sub:(NSString *)s {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _cardMode = mode;
    self.backgroundColor = [UIColor whiteColor];
    self.layer.cornerRadius = 24;
    self.layer.cornerCurve = kCACornerCurveContinuous;

    _border = [CAShapeLayer layer];
    _border.fillColor = UIColor.clearColor.CGColor;
    _border.strokeColor = JBSColorHex(0xE3E5EA, 1).CGColor;
    _border.lineWidth = 1.5;
    [self.layer addSublayer:_border];

    _glyphView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _glyphView.contentMode = UIViewContentModeScaleAspectFit;
    if (@available(iOS 13.0, *)) {
        _glyphView.image = [UIImage systemImageNamed:symbol];
    }
    [self addSubview:_glyphView];

    _titleLabel2 = [UILabel new];
    _titleLabel2.text = t;
    _titleLabel2.font = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
    _titleLabel2.textAlignment = NSTextAlignmentCenter;
    _titleLabel2.textColor = UIColor.blackColor;
    [self addSubview:_titleLabel2];

    _subtitleLabel = [UILabel new];
    _subtitleLabel.text = s;
    _subtitleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    _subtitleLabel.textAlignment = NSTextAlignmentCenter;
    _subtitleLabel.textColor = JBSColorHex(0x9AA0A6, 1);
    [self addSubview:_subtitleLabel];

    [self setSelectedStyle:NO];
    return self;
}

- (void)setSelectedStyle:(BOOL)sel {
    self.selected = sel;
    if (sel) {
        self.backgroundColor = JBSColorHex(0xE8F1FE, 1);
        _border.strokeColor = JBSColorHex(0x2F80ED, 1).CGColor;
        _border.lineWidth = 1.6;
        _glyphView.tintColor = JBSColorHex(0x2F80ED, 1);
        _titleLabel2.textColor = JBSColorHex(0x2F80ED, 1);
        _subtitleLabel.textColor = JBSColorHex(0x5A9BE8, 1);
    } else {
        self.backgroundColor = UIColor.whiteColor;
        _border.strokeColor = JBSColorHex(0xE3E5EA, 1).CGColor;
        _border.lineWidth = 1.5;
        _glyphView.tintColor = UIColor.blackColor;
        _titleLabel2.textColor = UIColor.blackColor;
        _subtitleLabel.textColor = JBSColorHex(0x9AA0A6, 1);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    _border.frame = self.bounds;
    _border.path = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:24].CGPath;

    CGFloat gw = 44;
    _glyphView.frame = CGRectMake((w - gw) / 2, 22, gw, gw);
    _titleLabel2.frame = CGRectMake(0, CGRectGetMaxY(_glyphView.frame) + 14, w, 24);
    _subtitleLabel.frame = CGRectMake(0, CGRectGetMaxY(_titleLabel2.frame) + 6, w, 18);
}

- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    self.alpha = h ? 0.72 : 1.0;
}
@end

/* ================= 分段控件 ================= */
@implementation JBSSegmentBar {
    NSArray<NSString *> *_titles;
    NSMutableArray<UIButton *> *_btns;
    UIView *_pillView;
    UIColor *_pillColor;
    UIColor *_trackColor;
    UIColor *_activeText;
    UIColor *_idleText;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _titles = @[];
    _btns = [NSMutableArray array];
    _pillColor = JBSColorHex(0x2F80ED, 1);
    _trackColor = JBSColorHex(0xF1F2F4, 1);
    _activeText = UIColor.whiteColor;
    _idleText = JBSColorHex(0x8A8F98, 1);
    self.backgroundColor = _trackColor;
    _pillView = [UIView new];
    _pillView.backgroundColor = _pillColor;
    [self addSubview:_pillView];
    return self;
}

- (void)setTitles:(NSArray<NSString *> *)titles {
    for (UIButton *b in _btns) [b removeFromSuperview];
    [_btns removeAllObjects];
    _titles = [titles copy];
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:titles[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        b.tag = i;
        [b addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:b];
        [_btns addObject:b];
    }
    [self restyle];
    [self setNeedsLayout];
}

- (void)restyle {
    for (NSInteger i = 0; i < (NSInteger)_btns.count; i++) {
        BOOL on = (i == self.index);
        [_btns[i] setTitleColor:(on ? _activeText : _idleText) forState:UIControlStateNormal];
        _btns[i].titleLabel.font = [UIFont systemFontOfSize:16
                                        weight:(on ? UIFontWeightBold : UIFontWeightSemibold)];
    }
}

- (void)tap:(UIButton *)b {
    [self select:b.tag];
    if (_onChange) _onChange(b.tag);
}

- (void)select:(NSInteger)idx {
    if (idx < 0 || idx >= (NSInteger)_btns.count) return;
    self.index = idx;
    [self restyle];
    [UIView animateWithDuration:0.24 delay:0
         usingSpringWithDamping:0.86 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ [self layoutPill]; } completion:nil];
}

- (void)layoutPill {
    if (_btns.count == 0) return;
    CGFloat w = self.bounds.size.width / (CGFloat)_btns.count;
    _pillView.frame = CGRectMake(w * self.index, 0, w, self.bounds.size.height);
    _pillView.layer.cornerRadius = self.bounds.size.height / 2;
    _pillView.layer.cornerCurve = kCACornerCurveContinuous;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    CGFloat w = self.bounds.size.width / MAX(1, (CGFloat)_btns.count);
    for (NSInteger i = 0; i < (NSInteger)_btns.count; i++) {
        _btns[i].frame = CGRectMake(w * i, 0, w, self.bounds.size.height);
        _btns[i].titleLabel.font = [UIFont systemFontOfSize:16
                                        weight:(i == self.index) ? UIFontWeightBold : UIFontWeightSemibold];
    }
    [self layoutPill];
    [self bringSubviewToFront:_pillView];
    for (UIButton *b in _btns) [self bringSubviewToFront:b];
}
@end

/* ================= 应用行 ================= */
@interface JBSAppCell ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIButton *starBtn;
@end

@implementation JBSAppCell {
    UIView *_cardView;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _cardView = [UIView new];
    _cardView.backgroundColor = UIColor.whiteColor;
    _cardView.layer.cornerRadius = 20;
    _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    [self.contentView addSubview:_cardView];

    _iconView = [UIImageView new];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.layer.cornerRadius = 10;
    _iconView.layer.cornerCurve = kCACornerCurveContinuous;
    _iconView.clipsToBounds = YES;
    [_cardView addSubview:_iconView];

    _nameLabel = [UILabel new];
    _nameLabel.font = [UIFont systemFontOfSize:19 weight:UIFontWeightMedium];
    _nameLabel.textColor = UIColor.blackColor;
    [_cardView addSubview:_nameLabel];

    _starBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    [_starBtn addTarget:self action:@selector(starTapped) forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_starBtn];
    return self;
}

- (void)starTapped {
    if (self.onStar) self.onStar();
}

- (void)configure:(JBSAppItem *)item favorite:(BOOL)fav {
    UIImage *ic = [JBSAppList iconForBundle:item.bundleID size:44];
    if (!ic) {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        UIGraphicsImageRenderer *rr = [[UIGraphicsImageRenderer alloc]
                                       initWithSize:CGSizeMake(44, 44) format:fmt];
        ic = [rr imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithWhite:0.90 alpha:1] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:10] fill];
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.alignment = NSTextAlignmentCenter;
            NSDictionary *attr = @{ NSFontAttributeName: [UIFont systemFontOfSize:20 weight:UIFontWeightBold],
                                    NSForegroundColorAttributeName: [UIColor colorWithWhite:0.45 alpha:1],
                                    NSParagraphStyleAttributeName: ps };
            NSString *first = item.name.length ? [item.name substringToIndex:1] : @"?";
            [first drawInRect:CGRectMake(0, 11, 44, 24) withAttributes:attr];
        }];
    }
    _iconView.image = ic;
    _nameLabel.text = item.name;

    NSString *sym = fav ? @"star.fill" : @"star";
    if (@available(iOS 13.0, *)) {
        [_starBtn setImage:[UIImage systemImageNamed:sym] forState:UIControlStateNormal];
    }
    _starBtn.tintColor = fav ? JBSColorHex(0xF5B92E, 1) : JBSColorHex(0xC8CCD4, 1);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    _cardView.frame = CGRectMake(16, 5, w - 32, h - 10);

    CGFloat ch = _cardView.bounds.size.height;
    _iconView.frame = CGRectMake(18, (ch - 40) / 2, 40, 40);
    _nameLabel.frame = CGRectMake(CGRectGetMaxX(_iconView.frame) + 16, (ch - 26) / 2,
                                  _cardView.bounds.size.width - 140, 26);
    _starBtn.frame = CGRectMake(_cardView.bounds.size.width - 60, (ch - 44) / 2, 44, 44);
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [UIView animateWithDuration:0.12 animations:^{
        self->_cardView.transform = highlighted ? CGAffineTransformMakeScale(0.985, 0.985)
                                                 : CGAffineTransformIdentity;
        self->_cardView.backgroundColor = highlighted ? JBSColorHex(0xF7F9FC, 1) : UIColor.whiteColor;
    }];
}
@end