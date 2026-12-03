// DKFloatButtonsHooks.xm — 悬浮倍速按钮的生命周期接线与设置。
// 接线只用 DK 未占用的方法：AWEPlayInteractionViewController 的 viewWillAppear:/viewDidAppear:/viewDidDisappear:
//（DYYY 原用 viewDidLayoutSubviews 创建倍速按钮，该方法已被 DK 的 VideoFullscreen/PlaybackClean 占用，
// 这里改为 appear 阶段创建 + 右侧按钮栏存在性检查，效果等价）；评论区与纯净模式用各自的 viewDidAppear:/viewDidDisappear:。
// DYYY 靠全局 UIViewController Hook 维护的「转场中」状态未移植（DK 不做全局 Hook）。
#import "DKFloatButtons.h"
#import "DKFloatSpeedButton.h"
#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

#pragma mark - 右侧按钮栏检查（与 DYYY 创建倍速按钮时的判据一致）

static BOOL DKViewContainsClass(UIView *view, Class cls) {
    if (!cls) return NO;
    if ([view isKindOfClass:cls]) return YES;
    for (UIView *subview in view.subviews) {
        if (DKViewContainsClass(subview, cls)) return YES;
    }
    return NO;
}

static BOOL DKInteractionHasRightStack(AWEPlayInteractionViewController *controller) {
    Class stackClass = NSClassFromString(@"AWEElementStackView");
    Class avatarClass = NSClassFromString(@"AWEPlayInteractionUserAvatarView");
    if (!stackClass) return NO;
    for (UIView *subview in controller.view.subviews) {
        if ([subview isKindOfClass:stackClass]
            && ([subview.accessibilityLabel isEqualToString:@"right"]
                || DKViewContainsClass(controller.view, avatarClass))) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - 播放页

%group DKFloatInteraction

%hook AWEPlayInteractionViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKFloatOverlaySetInteractionVisible(YES);
    if (DKInteractionHasRightStack(self)) {
        DKFloatButtonsEnsureCreated();
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    // 首次出现时右侧按钮栏可能晚于 viewWillAppear: 才装配，这里再补一次创建。
    if (DKInteractionHasRightStack(self)) {
        DKFloatOverlaySetInteractionVisible(YES);
        DKFloatButtonsEnsureCreated();
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (DKInteractionHasRightStack(self)) {
        DKFloatOverlaySetInteractionVisible(NO);
        DKFloatOverlaySetCommentVisible([self isCommentVCShowing]);
    }
}

%end

%end // DKFloatInteraction

#pragma mark - 评论区

%group DKFloatComment

%hook AWECommentContainerViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKFloatOverlaySetCommentVisible(YES);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKFloatOverlaySetCommentVisible(NO);
}

%end

%end // DKFloatComment

#pragma mark - 纯净模式

%group DKFloatPure

%hook AFDPureModePageContainerViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKFloatOverlaySetPureVisible(YES);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKFloatOverlaySetPureVisible(NO);
}

%end

%end // DKFloatPure

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyFloatSpeedButton, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyFloatSpeedButton, @"悬浮快捷倍速按钮",
            @"播放页右下角悬浮一个圆形按钮，点按按「快捷倍速数值」列表循环切换倍速；拖动移位，长按锁定位置。"),
            ^{ DKFloatButtonsEnsureCreated(); DKFloatButtonsSyncVisibility(); });
    });
    DKSettingsRegister(DKKeyFloatSpeedButtonShowX, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyFloatSpeedButtonShowX, @"倍速按钮显示后缀",
            @"按钮标题在倍速数字后带「x」，如 1.5x。"),
            ^{ DKFloatSpeedButtonRefreshTitle(); });
    });
    DKSettingsRegister(DKKeyFloatSpeedButtonSize, ^AWESettingItemModel *{
        return DKMakeUnitSlider(DKKeyFloatSpeedButtonSize, @"倍速按钮大小", @"悬浮快捷倍速按钮的边长。",
                                24, 64, 32, @" pt",
                                ^(NSInteger value) { DKFloatButtonsEnsureCreated(); });
    });
    // 前后台状态（DYYY 在 AppDelegate 里维护，DK 改用通知，不新增 AppDelegate Hook）。
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        DKFloatOverlaySetAppActive(YES);
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification
                                                      object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        DKFloatOverlaySetAppActive(NO);
    }];

    Class interaction = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interaction && class_getInstanceMethod(interaction, @selector(viewWillAppear:))) {
        %init(DKFloatInteraction);
    }
    Class comment = NSClassFromString(@"AWECommentContainerViewController");
    if (comment && class_getInstanceMethod(comment, @selector(viewDidAppear:))) {
        %init(DKFloatComment);
    }
    Class pure = NSClassFromString(@"AFDPureModePageContainerViewController");
    if (pure && class_getInstanceMethod(pure, @selector(viewDidAppear:))) {
        %init(DKFloatPure);
    }
}
