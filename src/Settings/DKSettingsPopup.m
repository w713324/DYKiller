// DKSettingsPopup.m — 设置页弹层：ⓘ 说明气泡。

#import "DKSettingsInternal.h"

static UIColor *DKDynamicColor(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

static UIColor *DKRGB(uint32_t hex, CGFloat alpha) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0 green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:alpha];
}

#pragma mark - 说明气泡与承载层

@interface DKSettingsTipView : UIView
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, assign) CGFloat arrowX;
@property (nonatomic, assign) BOOL arrowUp;
- (void)dkApplyThemeForDark:(BOOL)dark;
@end

@interface DKSettingsPopupHost : UIView
@property (nonatomic, strong) UIView *content;
- (void)dismiss;
@end

static __weak DKSettingsPopupHost *gPopup = nil;

@implementation DKSettingsPopupHost

- (instancetype)initWithWindow:(UIWindow *)window dimmed:(BOOL)dimmed {
    if ((self = [super initWithFrame:window.bounds])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = dimmed ? [UIColor colorWithWhite:0.0 alpha:0.35] : UIColor.clearColor;
        self.overrideUserInterfaceStyle = DKSettingsThemeStyle(window);
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dismiss)
                                                   name:UIApplicationWillResignActiveNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dkUpdateTheme)
                                                   name:@"AWEUIThemeChangeNotification" object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)dkUpdateTheme {
    UIUserInterfaceStyle style = DKSettingsThemeStyle(self.window ?: self);
    self.overrideUserInterfaceStyle = style;
    if ([self.content isKindOfClass:DKSettingsTipView.class]) {
        [(DKSettingsTipView *)self.content dkApplyThemeForDark:(style == UIUserInterfaceStyleDark)];
    }
}

// 弹层自身的空白处也会把触摸转发到这里，按落点区分。
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    CGPoint point = [touches.anyObject locationInView:self];
    if (self.content && CGRectContainsPoint(self.content.frame, point)) return;
    [self dismiss];
}

// 气泡从尖角处放大展开，卡片从略大缩回。
- (void)presentFromScale:(CGFloat)scale {
    self.alpha = 0.0;
    self.content.transform = CGAffineTransformMakeScale(scale, scale);
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1.0;
        self.content.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismiss {
    if (gPopup == self) gPopup = nil;
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

static DKSettingsPopupHost *DKMakeHost(UIView *anchor, BOOL dimmed) {
    UIWindow *window = anchor.window;
    if (!window) return nil;
    [gPopup dismiss];
    DKSettingsPopupHost *host = [[DKSettingsPopupHost alloc] initWithWindow:window dimmed:dimmed];
    [window addSubview:host];
    gPopup = host;
    return host;
}

#pragma mark - 说明气泡

static const CGFloat kDKTipMaxWidth = 264.0;
static const CGFloat kDKTipPadH = 12.0;
static const CGFloat kDKTipPadV = 10.0;
static const CGFloat kDKTipArrowW = 12.0;
static const CGFloat kDKTipArrowH = 6.0;
static const CGFloat kDKTipMargin = 12.0;
static const CGFloat kDKTipIconHalf = 10.0;   // 尖角离 ⓘ 图标中心的距离

// 圆角矩形 + 指向 ⓘ 的尖角，用 CAShapeLayer 画；尖角在上（气泡在下方）或在下。
@implementation DKSettingsTipView

+ (Class)layerClass {
    return CAShapeLayer.class;
}

- (void)dkApplyThemeForDark:(BOOL)dark {
    ((CAShapeLayer *)self.layer).fillColor = (dark ? DKRGB(0x3A3B46, 1.0) : DKRGB(0x1C1D24, 0.94)).CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds), h = CGRectGetHeight(self.bounds);
    CGRect body = self.arrowUp ? CGRectMake(0, kDKTipArrowH, w, h - kDKTipArrowH)
                               : CGRectMake(0, 0, w, h - kDKTipArrowH);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:12.0];
    CGFloat baseY = self.arrowUp ? kDKTipArrowH : h - kDKTipArrowH;
    CGFloat tipY = self.arrowUp ? 0 : h;
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(self.arrowX - kDKTipArrowW / 2.0, baseY)];
    [arrow addLineToPoint:CGPointMake(self.arrowX, tipY)];
    [arrow addLineToPoint:CGPointMake(self.arrowX + kDKTipArrowW / 2.0, baseY)];
    [arrow closePath];
    [path appendPath:arrow];
    ((CAShapeLayer *)self.layer).path = path.CGPath;
    self.label.frame = CGRectInset(body, kDKTipPadH, kDKTipPadV);
}

@end

void DKSettingsShowTip(UIView *source, NSString *text) {
    if (!source || !text.length) return;
    DKSettingsPopupHost *host = DKMakeHost(source, NO);
    if (!host) return;

    DKSettingsTipView *tip = [[DKSettingsTipView alloc] init];
    [tip dkApplyThemeForDark:(DKSettingsThemeStyle(source) == UIUserInterfaceStyleDark)];
    tip.layer.shadowColor = UIColor.blackColor.CGColor;
    tip.layer.shadowOpacity = 0.18;
    tip.layer.shadowRadius = 12.0;
    tip.layer.shadowOffset = CGSizeMake(0, 6);

    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = UIColor.whiteColor;
    tip.label = label;
    [tip addSubview:label];

    CGSize textSize = [label sizeThatFits:CGSizeMake(kDKTipMaxWidth - kDKTipPadH * 2.0, CGFLOAT_MAX)];
    CGFloat width = ceil(textSize.width) + kDKTipPadH * 2.0;
    CGFloat height = ceil(textSize.height) + kDKTipPadV * 2.0 + kDKTipArrowH;

    // 默认放在 ⓘ 下方，下方放不下且上方放得下时翻到上方。
    CGRect anchor = [source convertRect:source.bounds toView:host];
    UIEdgeInsets safe = source.window.safeAreaInsets;   // 承载层刚插入、尚未布局，安全区取窗口的
    CGFloat belowY = CGRectGetMidY(anchor) + kDKTipIconHalf;
    CGFloat aboveY = CGRectGetMidY(anchor) - kDKTipIconHalf - height;
    BOOL below = belowY + height <= CGRectGetHeight(host.bounds) - safe.bottom - kDKTipMargin
              || aboveY < safe.top + kDKTipMargin;
    CGFloat x = MIN(MAX(CGRectGetMidX(anchor) - width / 2.0, kDKTipMargin),
                    CGRectGetWidth(host.bounds) - kDKTipMargin - width);
    tip.arrowUp = below;
    tip.arrowX = MIN(MAX(CGRectGetMidX(anchor) - x, 16.0), width - 16.0);

    // 缩放从尖角处展开。
    tip.layer.anchorPoint = CGPointMake(tip.arrowX / width, below ? 0.0 : 1.0);
    tip.frame = CGRectMake(x, below ? belowY : aboveY, width, height);
    host.content = tip;
    [host addSubview:tip];
    [host presentFromScale:0.9];
}

