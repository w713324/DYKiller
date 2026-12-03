// DKFloatSpeedButton.m — 悬浮快捷倍速按钮（自 DYYYFloatSpeedButton.m 移植）。
#import "DKFloatSpeedButton.h"
#import "DKFloatButtons.h"
#import "DKFloatClearButton.h"
#import "DKKeys.h"
#import "DKPlaybackSpeed.h"
#import "DKUtils.h"
#import <objc/runtime.h>

static DKFloatSpeedButton *dkSharedSpeedButton = nil;

DKFloatSpeedButton *DKFloatSpeedButtonShared(void) { return dkSharedSpeedButton; }

void DKFloatSpeedButtonSetShared(DKFloatSpeedButton *button) { dkSharedSpeedButton = button; }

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

static BOOL DKShouldHideSpeedButton(void) {
    if (DKFloatClearButtonIsActive()) {
        if (DKPrefBool(DKKeyClearHideSpeedButton)) return YES;
        return DKFloatSpeedButtonForceHidden();
    }
    if (!DKFloatOverlayInteractionVisible()) return YES;
    if (DKFloatOverlayCommentVisible()) return YES;
    if (DKFloatSpeedButtonForceHidden()) return YES;
    return NO;
}

void DKFloatSpeedButtonSyncVisibility(void) {
    DKFloatSpeedButton *button = dkSharedSpeedButton;
    if (!button) return;
    if (!DKPrefBool(DKKeyFloatSpeedButton)) {
        DKApplyHiddenState(button, YES);
        return;
    }
    DKApplyHiddenState(button, DKShouldHideSpeedButton());
}

void DKFloatSpeedButtonRefreshTitle(void) {
    DKFloatSpeedButton *button = dkSharedSpeedButton;
    if (!button) return;
    NSString *title = DKPlaybackSpeedFormat(DKPlaybackSpeedCurrent(), DKPrefBool(DKKeyFloatSpeedButtonShowX));
    if ([NSThread isMainThread]) {
        [button setTitle:title forState:UIControlStateNormal];
    } else {
        __weak DKFloatSpeedButton *weakButton = button;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakButton setTitle:title forState:UIControlStateNormal];
        });
    }
}

@implementation DKFloatSpeedButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.accessibilityLabel = @"DKFloatSpeedButton";
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.1];
        self.layer.cornerRadius = frame.size.width / 2;
        self.layer.masksToBounds = YES;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;

        [self setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.3] forState:UIControlStateNormal];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:15];

        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOffset = CGSizeMake(0, 2);
        self.layer.shadowOpacity = 0.2;

        self.userInteractionEnabled = YES;
        self.isResponding = YES;

        self.originalAlpha = 1.0;
        self.alpha = 0.5;

        [self resetFadeTimer];
        [self ensureStatusCheckTimerRunning];
        [self setupGestureRecognizers];
        [self loadSavedPosition];

        self.justToggledLock = NO;
    }
    return self;
}

- (void)setupGestureRecognizers {
    for (UIGestureRecognizer *recognizer in [self.gestureRecognizers copy]) {
        [self removeGestureRecognizer:recognizer];
    }

    UIPanGestureRecognizer *panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:panGesture];

    UILongPressGestureRecognizer *longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPressGesture.minimumPressDuration = 0.5;
    [self addGestureRecognizer:longPressGesture];

    [self addTarget:self action:@selector(handleTouchUpInside:) forControlEvents:UIControlEventTouchUpInside];
    [self addTarget:self action:@selector(handleTouchDown:) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(handleTouchUpOutside:) forControlEvents:UIControlEventTouchUpOutside];

    panGesture.delegate = (id<UIGestureRecognizerDelegate>)self;
    longPressGesture.delegate = (id<UIGestureRecognizerDelegate>)self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return [gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class];
}

- (void)handleTouchDown:(UIButton *)sender {
    self.isResponding = YES;
    [self resetFadeTimer];
}

- (void)handleTouchUpInside:(UIButton *)sender {
    if (self.justToggledLock) {
        self.justToggledLock = NO;
        return;
    }
    [self resetFadeTimer];
    // 点按直接走 DKPlaybackSpeed 的循环应用（DYYY 这里转发给宿主控制器的 %new 方法）。
    DKPlaybackSpeedCycleAndApply(self);
}

- (void)handleTouchUpOutside:(UIButton *)sender {
    self.justToggledLock = NO;
    [self resetFadeTimer];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    self.isResponding = YES;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self resetFadeTimer];
        self.originalLockState = self.isLocked;
        [self toggleLockState];
    }
}

- (void)toggleLockState {
    self.isLocked = !self.isLocked;
    self.justToggledLock = YES;

    DKFloatButtonsShowToast(self.isLocked ? @"按钮已锁定" : @"按钮已解锁");

    if (self.isLocked) {
        [self saveButtonPosition];
    }

    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator prepare];
        [generator impactOccurred];
    }

    __weak __typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) strongSelf.justToggledLock = NO;
    });
}

- (void)resetButtonState {
    self.justToggledLock = NO;
    self.isResponding = YES;
    self.userInteractionEnabled = YES;
    self.transform = CGAffineTransformIdentity;
    self.alpha = self.originalAlpha;

    [self resetFadeTimer];
    [self setupGestureRecognizers];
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

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (self.isLocked) return;

    self.justToggledLock = NO;
    [self resetFadeTimer];

    if (pan.state == UIGestureRecognizerStateBegan) {
        self.lastLocation = self.center;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [pan translationInView:self.superview];
        CGPoint newCenter = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);

        newCenter.x = MAX(self.frame.size.width / 2, MIN(newCenter.x, self.superview.frame.size.width - self.frame.size.width / 2));
        newCenter.y = MAX(self.frame.size.height / 2, MIN(newCenter.y, self.superview.frame.size.height - self.frame.size.height / 2));

        self.center = newCenter;
        [pan setTranslation:CGPointZero inView:self.superview];

        self.alpha = 0.8;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        self.alpha = self.originalAlpha;
        [self saveButtonPosition];
    }
}

- (void)saveButtonPosition {
    if (self.superview) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults setFloat:self.center.x / self.superview.bounds.size.width forKey:DKKeyFloatSpeedButtonCenterX];
        [defaults setFloat:self.center.y / self.superview.bounds.size.height forKey:DKKeyFloatSpeedButtonCenterY];
        [defaults setBool:self.isLocked forKey:DKKeyFloatSpeedButtonLocked];
    }
}

- (void)loadSavedPosition {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    float centerXPercent = [defaults floatForKey:DKKeyFloatSpeedButtonCenterX];
    float centerYPercent = [defaults floatForKey:DKKeyFloatSpeedButtonCenterY];

    self.isLocked = [defaults boolForKey:DKKeyFloatSpeedButtonLocked];

    if (centerXPercent > 0 && centerYPercent > 0 && self.superview) {
        self.center = CGPointMake(centerXPercent * self.superview.bounds.size.width,
                                  centerYPercent * self.superview.bounds.size.height);
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        [self stopTimers];
        return;
    }
    [self ensureStatusCheckTimerRunning];
    [self resetFadeTimer];
}

- (void)ensureStatusCheckTimerRunning {
    if (self.statusCheckTimer && [self.statusCheckTimer isValid]) return;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:60.0 target:self
                                                      selector:@selector(checkAndRecoverButtonStatus)
                                                      userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.statusCheckTimer = timer;
}

- (void)stopTimers {
    if (self.statusCheckTimer) {
        [self.statusCheckTimer invalidate];
        self.statusCheckTimer = nil;
    }
    if (self.fadeTimer) {
        [self.fadeTimer invalidate];
        self.fadeTimer = nil;
    }
}

- (void)checkAndRecoverButtonStatus {
    if (!self.isResponding) {
        [self resetButtonState];
        self.isResponding = YES;
    }
}

- (void)dealloc {
    [self stopTimers];
}

@end
