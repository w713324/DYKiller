// DKPlaybackSpeedHooks.xm — 播放倍速 Hook（阶段一并入 DYYY）：
// 长按倍速值源与手势调档（老架构 AWEPlayInteractionSpeedController + 新架构 AWEDSpeed* 容器族）、
// 默认倍速与快捷倍速在视频起播时应用。长按倍速标签的改写不在这里：UILabel 已被
// DKInnerNotificationGlass 钩住，改写逻辑作为分支并入该文件的 -setText:（见 DKPlaybackSpeedRewriteLabelText）。
// 与 DYYY 的差异：去掉 DYYY 首启用户协议门（那是 DYYY 自己的协议，不是抖音功能）；
// 倍速值改读 DK 设置倍速表（下标查表，未设置即默认值）。
#import "DKPlaybackSpeed.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - 老架构：AWEPlayInteractionSpeedController

static BOOL dkHasChangedSpeed = NO;
static CGFloat dkCurrentLongPressSpeed = 0;
static BOOL dkGestureActive = NO;

%group DKPlaybackSpeedLegacy

%hook AWEPlayInteractionSpeedController

- (CGFloat)longPressFastSpeedValue {
    // 41.x：长按期间抖音会持续读取本方法来驱动倍速；
    // 上下滑时必须返回实时档位，否则会被原值压回（表现为固定在设定值无法调档）。
    if (dkGestureActive && dkCurrentLongPressSpeed > 0) {
        return dkCurrentLongPressSpeed;
    }
    return DKPlaybackSpeedLongPressValue();
}

- (void)changeSpeed:(double)speed {
    CGFloat longPressSpeed = DKPlaybackSpeedLongPressValue();

    if (dkGestureActive && dkCurrentLongPressSpeed > 0) {
        %orig(dkCurrentLongPressSpeed);
        return;
    }

    if (speed == 2.0) {
        if (!dkHasChangedSpeed) {
            if (longPressSpeed != 0 && longPressSpeed != 2.0) {
                dkHasChangedSpeed = YES;
                %orig(longPressSpeed);
                return;
            }
        } else {
            dkHasChangedSpeed = NO;
            %orig(1.0);
            return;
        }
    }

    if (longPressSpeed == 0 || longPressSpeed == 2) {
        %orig(speed);
        return;
    }
}

- (void)handleLongPressFastSpeed:(UILongPressGestureRecognizer *)gesture {
    %orig;

    if (!DKPrefBool(DKKeyLongPressSpeedGesture)) {
        return;
    }

    CGPoint location = [gesture locationInView:gesture.view];
    static CGFloat initialTouchY = 0;

    if (gesture.state == UIGestureRecognizerStateBegan) {
        initialTouchY = location.y;
        dkGestureActive = YES;
        dkCurrentLongPressSpeed = DKPlaybackSpeedLongPressValue();
    } else if (gesture.state == UIGestureRecognizerStateChanged && dkGestureActive) {
        CGFloat deltaY = location.y - initialTouchY;
        CGFloat threshold = 10.0;

        if (fabs(deltaY) > threshold) {
            CGFloat speedChange = (deltaY > 0) ? 0.25 : -0.25;
            CGFloat newSpeed = MAX(0.5, MIN(3.0, dkCurrentLongPressSpeed + speedChange));

            if (newSpeed != dkCurrentLongPressSpeed) {
                dkCurrentLongPressSpeed = newSpeed;
                initialTouchY = location.y;
                ((void (*)(id, SEL, double))objc_msgSend)(self, @selector(changeSpeed:), (double)dkCurrentLongPressSpeed);
            }
        }
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled) {
        dkGestureActive = NO;
        dkCurrentLongPressSpeed = 0;
        initialTouchY = 0;
    }
}
%end

%end // DKPlaybackSpeedLegacy

#pragma mark - 新架构：AWEDSpeed* 容器族

%group DKPlaybackSpeedContainers

%hook AWEDSpeedCoreContainer
- (double)longPressFastSpeedValue {
    return (double)DKPlaybackSpeedGestureLiveValue();
}

- (void)handleFastSpeed:(id)gesture {
    %orig;
    if (!DKPrefBool(DKKeyLongPressSpeedGesture)) {
        return;
    }
    if (![gesture isKindOfClass:UIGestureRecognizer.class]) {
        return;
    }
    UIGestureRecognizer *g = (UIGestureRecognizer *)gesture;
    CGPoint location = [g locationInView:g.view];
    static CGFloat dpInitialY = 0;
    if (g.state == UIGestureRecognizerStateBegan) {
        dpInitialY = location.y;
        DKPlaybackSpeedGestureBegin();
    } else if (g.state == UIGestureRecognizerStateChanged && DKPlaybackSpeedGestureCurrent() > 0) {
        CGFloat deltaY = location.y - dpInitialY;
        if (fabs(deltaY) > 10.0) {
            CGFloat newSpeed = DKPlaybackSpeedGestureCurrent() + ((deltaY > 0) ? 0.25 : -0.25);
            newSpeed = MAX(0.5, MIN(3.0, newSpeed));
            if (newSpeed != DKPlaybackSpeedGestureCurrent()) {
                DKPlaybackSpeedGestureUpdate(newSpeed);
                dpInitialY = location.y;
                ((void (*)(id, SEL, double))objc_msgSend)(self, @selector(changeSpeed:), (double)newSpeed);
            }
        }
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        DKPlaybackSpeedGestureEnd();
        dpInitialY = 0;
    }
}
%end

%hook AWEDSpeedFeedContainer
- (double)longPressFastSpeedValue {
    return (double)DKPlaybackSpeedGestureLiveValue();
}
%end

%hook AWEDSpeedPinchContainer
- (double)longPressFastSpeedValue {
    return (double)DKPlaybackSpeedGestureLiveValue();
}
%end

%hook AFDPureModePageLongPressFastSpeedController
- (double)longPressFastSpeedValue {
    return (double)DKPlaybackSpeedGestureLiveValue();
}
%end

%end // DKPlaybackSpeedContainers

#pragma mark - 起播应用：默认倍速 + 快捷倍速

static void DKPlaybackSpeedApplyOnAutoPlay(id controller) {
    if (!DKPlaybackSpeedShouldHandle()) return;
    CGFloat defaultSpeed = DKPlaybackSpeedDefaultValue();
    if (defaultSpeed > 0 && defaultSpeed != 1.0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [controller setVideoControllerPlaybackRate:(float)defaultSpeed];
        });
    }
    CGFloat speed = DKPlaybackSpeedCurrent();
    if (speed != 1.0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [controller adjustPlaybackSpeed:(float)speed];
        });
    }
}

static void DKPlaybackSpeedApplyOnPrepare(id controller) {
    if (!DKPlaybackSpeedShouldHandle()) return;
    if (DKPrefBool(DKKeyAutoRestoreSpeed)) {
        DKPlaybackSpeedSetCurrentIndex(0);
    }
    CGFloat speed = DKPlaybackSpeedCurrent();
    if (speed != 1.0) {
        [controller adjustPlaybackSpeed:(float)speed];
    }
    DKFloatSpeedButtonRefreshTitle();
}

%group DKPlaybackSpeedApply

%hook AWEAwemePlayVideoViewController
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig(autoPlay);
    DKPlaybackSpeedApplyOnAutoPlay(self);
}
- (void)prepareForDisplay {
    %orig;
    DKPlaybackSpeedApplyOnPrepare(self);
}
%new
- (void)adjustPlaybackSpeed:(float)speed {
    [self setVideoControllerPlaybackRate:speed];
}
%end

%hook AWEDPlayerFeedPlayerViewController
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig(autoPlay);
    DKPlaybackSpeedApplyOnAutoPlay(self);
}
- (void)prepareForDisplay {
    %orig;
    DKPlaybackSpeedApplyOnPrepare(self);
}
%new
- (void)adjustPlaybackSpeed:(float)speed {
    [self setVideoControllerPlaybackRate:speed];
}
%end

%hook AWEDPlayerViewController_Merge
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig(autoPlay);
    DKPlaybackSpeedApplyOnAutoPlay(self);
}
- (void)prepareForDisplay {
    %orig;
    DKPlaybackSpeedApplyOnPrepare(self);
}
%new
- (void)adjustPlaybackSpeed:(float)speed {
    // 该类的设速方法未在 DouyinHeaders.h 声明，经 objc_msgSend 调用。
    ((void (*)(id, SEL, float))objc_msgSend)(self, @selector(setVideoControllerPlaybackRate:), speed);
}
%end

%end // DKPlaybackSpeedApply

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyDefaultSpeed, ^AWESettingItemModel *{
        return DKMakeChoice(DKKeyDefaultSpeed, @"默认倍速",
                            DKPlaybackSpeedChoiceTitles(DKPlaybackSpeedDefaultTable()));
    });
    DKSettingsRegister(DKKeyLongPressSpeed, ^AWESettingItemModel *{
        return DKMakeChoice(DKKeyLongPressSpeed, @"长按倍速",
                            DKPlaybackSpeedChoiceTitles(DKPlaybackSpeedLongPressTable()));
    });
    DKSettingsRegister(DKKeyLongPressSpeedGesture, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyLongPressSpeedGesture, @"长按手势调档",
                            @"长按加速时上下滑动手指，可在 0.5–3.0 倍之间实时调整长按倍速。");
    });
    DKSettingsRegister(DKKeyAutoRestoreSpeed, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyAutoRestoreSpeed, @"自动恢复默认倍速",
                            @"每个新视频准备播放时，把悬浮按钮的快捷倍速复位到列表第一项。");
    });
    DKSettingsRegister(DKKeySpeedOptions, ^AWESettingItemModel *{
        return DKMakeTextInput(DKKeySpeedOptions, @"快捷倍速数值", @"1.0,1.25,1.5,2.0", 40);
    });

    Class legacy = NSClassFromString(@"AWEPlayInteractionSpeedController");
    if (legacy && class_getInstanceMethod(legacy, @selector(longPressFastSpeedValue))
        && class_getInstanceMethod(legacy, @selector(changeSpeed:))) {
        %init(DKPlaybackSpeedLegacy);
    }

    Class core = NSClassFromString(@"AWEDSpeedCoreContainer");
    Class feed = NSClassFromString(@"AWEDSpeedFeedContainer");
    Class pinch = NSClassFromString(@"AWEDSpeedPinchContainer");
    Class pure = NSClassFromString(@"AFDPureModePageLongPressFastSpeedController");
    if ((core || feed || pinch || pure)
        && class_getInstanceMethod(core ?: feed ?: pinch ?: pure, @selector(longPressFastSpeedValue))) {
        %init(DKPlaybackSpeedContainers);
    }

    Class playVideo = NSClassFromString(@"AWEAwemePlayVideoViewController");
    Class feedPlayer = NSClassFromString(@"AWEDPlayerFeedPlayerViewController");
    Class merge = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if ((playVideo || feedPlayer || merge)
        && class_getInstanceMethod(playVideo ?: feedPlayer ?: merge, @selector(prepareForDisplay))) {
        %init(DKPlaybackSpeedApply);
    }
}
