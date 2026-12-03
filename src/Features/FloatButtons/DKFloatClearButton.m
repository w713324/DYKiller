// DKFloatClearButton.m — 悬浮一键清屏按钮与清屏引擎（自 DYYYFloatClearButton.xm 移植，
// 原作 1KeyHideDYUI by c00kiec00k；差异见头文件注释）。
#import "DKFloatClearButton.h"
#import "DKFloatButtons.h"
#import "DKKeys.h"
#import "DKUtils.h"

static DKFloatClearButton *dkSharedClearButton = nil;

DKFloatClearButton *DKFloatClearButtonShared(void) { return dkSharedClearButton; }

void DKFloatClearButtonSetShared(DKFloatClearButton *button) { dkSharedClearButton = button; }

BOOL DKFloatClearButtonIsActive(void) {
    return dkSharedClearButton && dkSharedClearButton.isElementsHidden;
}

void DKFloatClearButtonReapplyIfNeeded(void) {
    if (DKFloatClearButtonIsActive()) {
        [dkSharedClearButton hideUIElements];
    }
}

static void DKApplyHiddenState(UIView *button, BOOL hidden) {
    if (!button) return;
    void (^apply)(UIView *) = ^(UIView *target) {
        if (target && target.hidden != hidden) target.hidden = hidden;
    };
    if ([NSThread isMainThread]) {
        apply(button);
    } else {
        __weak UIView *weakButton = button;
        dispatch_async(dispatch_get_main_queue(), ^{ apply(weakButton); });
    }
}

static BOOL DKShouldHideClearButton(void) {
    if (DKFloatClearButtonIsActive()) {
        if (!DKFloatOverlayAppActive()) return YES;
        return DKFloatClearButtonForceHidden();
    }
    if (!DKFloatOverlayAppActive()) return YES;
    if (!DKFloatOverlayInteractionVisible()) return YES;
    if (DKFloatOverlayCommentVisible()) return YES;
    if (DKFloatOverlayPureVisible()) return YES;
    if (DKFloatClearButtonForceHidden()) return YES;
    return NO;
}

void DKFloatClearButtonSyncVisibility(void) {
    DKFloatClearButton *button = dkSharedClearButton;
    if (!button) return;
    if (!DKPrefBool(DKKeyFloatClearButton)) {
        DKApplyHiddenState(button, YES);
        return;
    }
    DKApplyHiddenState(button, DKShouldHideClearButton());
}

#pragma mark - 清屏目标与恢复

static void DKFindViewsOfClassHelper(UIView *view, Class viewClass, NSMutableArray *result) {
    if ([view isKindOfClass:viewClass]) {
        [result addObject:view];
    }
    for (UIView *subview in view.subviews) {
        DKFindViewsOfClassHelper(subview, viewClass, result);
    }
}

static UIWindow *DKKeyWindow(void) {
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow) return window;
    }
    return nil;
}

/// 清屏目标类名单：基础名单 + 按当前设置追加的可选项（每次清屏现算，与 DYYY 启动时生成等价但始终最新）。
static NSArray<NSString *> *DKClearTargetClassNames(void) {
    NSMutableArray<NSString *> *list = [@[
        @"AWEHPTopBarCTAContainer", @"AWEHPDiscoverFeedEntranceView", @"AWELeftSideBarEntranceView", @"DUXBadge",
        @"AWEBaseElementView", @"AWEElementStackView", @"AWEPlayInteractionDescriptionLabel",
        @"AWEUserNameLabel", @"ACCEditTagStickerView", @"AWEFeedTemplateAnchorView", @"AWESearchFeedTagView",
        @"AWEPlayInteractionSearchAnchorView", @"AFDRecommendToFriendTagView",
        @"AWELandscapeFeedEntryView", @"AWEFeedAnchorContainerView", @"AFDAIbumFolioView", @"DUXPopover",
        @"AWEMixVideoPanelMoreView", @"AWEHotSearchInnerBottomView", @"AWEHPSegmentControlScrollView"
    ] mutableCopy];
    if (DKPrefBool(DKKeyClearHideTabBar)) {
        [list addObject:@"AWENormalModeTabBar"];
    }
    if (DKPrefBool(DKKeyClearHideDanmaku)) {
        [list addObject:@"AWEVideoPlayDanmakuContainerView"];
        [list addObject:@"AWEDanmakuContainerView"];
    }
    if (DKPrefBool(DKKeyClearHideStoryProgress)) {
        [list addObject:@"AWEStoryProgressSlideView"];
        [list addObject:@"AWEStoryProgressContainerView"];
    }
    if (DKPrefBool(DKKeyClearHideChapter)) {
        [list addObject:@"AWEDemaciaChapterProgressSlider"];
    }
    return list;
}

static void DKForceResetAllUIElements(void) {
    UIWindow *window = DKKeyWindow();
    if (!window) return;
    for (NSString *className in DKClearTargetClassNames()) {
        Class viewClass = NSClassFromString(className);
        if (!viewClass) continue;
        NSMutableArray *views = [NSMutableArray array];
        DKFindViewsOfClassHelper(window, viewClass, views);
        for (UIView *view in views) {
            view.alpha = 1.0;
        }
    }
}

@implementation DKFloatClearButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.layer.cornerRadius = frame.size.width / 2;
        self.layer.masksToBounds = YES;
        self.isElementsHidden = NO;
        self.hiddenViewsList = [NSMutableArray array];

        self.originalAlpha = 1.0;
        self.alpha = 0.5;

        [self loadLockState];
        // 无自定义图标时与 DYYY 一致用文字标题（DK 不加载 Documents 下的 gif 图标）。
        [self setTitle:@"隐藏" forState:UIControlStateNormal];
        [self setTitle:@"显示" forState:UIControlStateSelected];
        [self setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.7] forState:UIControlStateNormal];
        [self setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.7] forState:UIControlStateSelected];
        self.titleLabel.font = [UIFont systemFontOfSize:10];

        UIPanGestureRecognizer *panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:panGesture];

        [self addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];
        [self addTarget:self action:@selector(handleTouchDown) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(handleTouchUpInside) forControlEvents:UIControlEventTouchUpInside];
        [self addTarget:self action:@selector(handleTouchUpOutside) forControlEvents:UIControlEventTouchUpOutside];

        UILongPressGestureRecognizer *longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        [self addGestureRecognizer:longPressGesture];

        [self startPeriodicCheck];
        [self resetFadeTimer];

        // 先藏起来，满足条件时由同步逻辑显示。
        self.hidden = YES;
    }
    return self;
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (self.superview) {
        [self loadSavedPosition];
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        [self stopTimers];
        return;
    }
    [self startPeriodicCheck];
    [self resetFadeTimer];
}

- (void)startPeriodicCheck {
    if (self.checkTimer) {
        [self.checkTimer invalidate];
        self.checkTimer = nil;
    }
    __weak __typeof(self) weakSelf = self;
    self.checkTimer = [NSTimer scheduledTimerWithTimeInterval:0.2
                                                       repeats:YES
                                                         block:^(NSTimer *timer) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && strongSelf.isElementsHidden) {
            [strongSelf hideUIElements];
        }
    }];
}

- (void)resetFadeTimer {
    if (self.fadeTimer) {
        [self.fadeTimer invalidate];
        self.fadeTimer = nil;
    }
    __weak __typeof(self) weakSelf = self;
    self.fadeTimer = [NSTimer scheduledTimerWithTimeInterval:3.0
                                                      repeats:NO
                                                        block:^(NSTimer *timer) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [UIView animateWithDuration:0.3 animations:^{ strongSelf.alpha = 0.5; }];
        strongSelf.fadeTimer = nil;
    }];
    if (self.alpha != self.originalAlpha) {
        [UIView animateWithDuration:0.2 animations:^{ self.alpha = self.originalAlpha; }];
    }
}

- (void)stopTimers {
    if (self.checkTimer) {
        [self.checkTimer invalidate];
        self.checkTimer = nil;
    }
    if (self.fadeTimer) {
        [self.fadeTimer invalidate];
        self.fadeTimer = nil;
    }
}

- (void)saveButtonPosition {
    if (self.superview) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults setFloat:self.center.x / self.superview.bounds.size.width forKey:DKKeyFloatClearButtonCenterX];
        [defaults setFloat:self.center.y / self.superview.bounds.size.height forKey:DKKeyFloatClearButtonCenterY];
    }
}

- (void)loadSavedPosition {
    if (!self.superview) return;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    float centerXPercent = [defaults floatForKey:DKKeyFloatClearButtonCenterX];
    float centerYPercent = [defaults floatForKey:DKKeyFloatClearButtonCenterY];

    if (centerXPercent > 0 && centerYPercent > 0) {
        self.center = CGPointMake(centerXPercent * self.superview.bounds.size.width,
                                  centerYPercent * self.superview.bounds.size.height);
    } else {
        self.center = CGPointMake(self.superview.bounds.size.width / 2.0f,
                                  self.superview.bounds.size.height / 3.0f);
    }
}

- (void)saveLockState {
    [[NSUserDefaults standardUserDefaults] setBool:self.isLocked forKey:DKKeyFloatClearButtonLocked];
}

- (void)loadLockState {
    self.isLocked = [[NSUserDefaults standardUserDefaults] boolForKey:DKKeyFloatClearButtonLocked];
}

- (void)handleTouchDown {
    [self resetFadeTimer];
}

- (void)handleTouchUpInside {
    [self resetFadeTimer];
}

- (void)handleTouchUpOutside {
    [self resetFadeTimer];
}

- (UIViewController *)findViewController:(UIView *)view {
    UIResponder *responder = view;
    while (responder) {
        if ([responder isKindOfClass:UIViewController.class]) {
            return (UIViewController *)responder;
        }
        responder = [responder nextResponder];
    }
    return nil;
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (self.isLocked) return;

    [self resetFadeTimer];
    CGPoint translation = [gesture translationInView:self.superview];
    CGPoint newCenter = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);
    newCenter.x = MAX(self.frame.size.width / 2, MIN(newCenter.x, self.superview.frame.size.width - self.frame.size.width / 2));
    newCenter.y = MAX(self.frame.size.height / 2, MIN(newCenter.y, self.superview.frame.size.height - self.frame.size.height / 2));
    self.center = newCenter;
    [gesture setTranslation:CGPointZero inView:self.superview];

    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        [self saveButtonPosition];
    }
}

- (void)handleTap {
    [self resetFadeTimer];
    if (!self.isElementsHidden) {
        [self hideUIElements];
        self.isElementsHidden = YES;
        self.selected = YES;

        if (DKPrefBool(DKKeyClearHideSpeedButton)) {
            DKFloatSpeedButtonSetForceHidden(YES);
            DKFloatButtonsSyncVisibility();
        }
    } else {
        DKForceResetAllUIElements();
        [self restoreProgressContainerView];
        self.isElementsHidden = NO;
        [self.hiddenViewsList removeAllObjects];
        self.selected = NO;

        if (DKPrefBool(DKKeyClearHideSpeedButton)) {
            DKFloatSpeedButtonSetForceHidden(NO);
            DKFloatButtonsSyncVisibility();
        }
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self resetFadeTimer];
        self.isLocked = !self.isLocked;
        [self saveLockState];
        DKFloatButtonsShowToast(self.isLocked ? @"按钮已锁定" : @"按钮已解锁");
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [generator prepare];
            [generator impactOccurred];
        }
    }
}

#pragma mark - 清屏执行

- (void)hideUIElements {
    [self.hiddenViewsList removeAllObjects];
    [self findAndHideViews:DKClearTargetClassNames()];
    [self hideProgressContainerView];
    self.isElementsHidden = YES;
    DKFloatClearButtonSyncVisibility();
    if (self.superview) {
        [self.superview bringSubviewToFront:self];
    }
}

- (void)findAndHideViews:(NSArray *)classNames {
    Class sidebarEntranceClass = NSClassFromString(@"AWELeftSideBarEntranceView");
    Class feedContainerClass = NSClassFromString(@"AWEFeedContainerViewController");
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        for (NSString *className in classNames) {
            Class viewClass = NSClassFromString(className);
            if (!viewClass) continue;
            NSMutableArray *views = [NSMutableArray array];
            DKFindViewsOfClassHelper(window, viewClass, views);
            for (UIView *view in views) {
                if (view == self) continue;
                if (sidebarEntranceClass && [view isKindOfClass:sidebarEntranceClass]) {
                    UIViewController *controller = [self findViewController:view];
                    if (!feedContainerClass || ![controller isKindOfClass:feedContainerClass]) {
                        continue;
                    }
                }
                [self.hiddenViewsList addObject:view];
                view.alpha = 0.0;
            }
        }
    }
}

#pragma mark - 播放进度条容器（单独处理：不在目标类名单里）

- (void)hideProgressContainerView {
    if (!DKPrefBool(DKKeyClearHideProgress)) return;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        [self recursivelySetProgressContainerInView:window hidden:YES];
    }
}

- (void)restoreProgressContainerView {
    // 恢复不看当前开关：清屏期间用户可能已把开关关掉，仍须把进度条写回。
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        [self recursivelySetProgressContainerInView:window hidden:NO];
    }
}

- (void)recursivelySetProgressContainerInView:(UIView *)view hidden:(BOOL)hidden {
    Class containerClass = NSClassFromString(@"AWEPlayInteractionProgressContainerView");
    if (containerClass && [view isKindOfClass:containerClass]) {
        // DK 无全局透明度功能，隐藏用 alpha 0、恢复统一写回 1.0（DYYY 的 Remove 模式用 hidden，这里合并为 alpha 口径）。
        view.alpha = hidden ? 0.0 : 1.0;
        if (hidden) [self.hiddenViewsList addObject:view];
        return;
    }
    for (UIView *subview in view.subviews) {
        [self recursivelySetProgressContainerInView:subview hidden:hidden];
    }
}

- (void)safeResetState {
    DKForceResetAllUIElements();
    [self restoreProgressContainerView];
    self.isElementsHidden = NO;
    [self.hiddenViewsList removeAllObjects];
    self.selected = NO;

    if (self.superview) {
        [self.superview bringSubviewToFront:self];
    }

    if (DKPrefBool(DKKeyClearHideSpeedButton)) {
        DKFloatSpeedButtonSetForceHidden(NO);
        DKFloatButtonsSyncVisibility();
    }
}

- (void)dealloc {
    [self stopTimers];
}

@end
