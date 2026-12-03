// DKFloatButtons.m — 悬浮按钮共享状态与创建（阶段一并入 DYYY）：
// DYYY 用一组全局变量在 DYYY.xm / 两个按钮文件之间传状态，DK 这里收敛为一组 C 函数。
#import "DKFloatButtons.h"
#import "DKFloatClearButton.h"
#import "DKFloatSpeedButton.h"
#import "DKKeys.h"
#import "DKPrompt.h"
#import "DKUtils.h"

static BOOL dkInteractionVisible = NO;
static BOOL dkCommentVisible = NO;
static BOOL dkPureVisible = NO;
static BOOL dkAppActive = YES;
static BOOL dkSpeedForceHidden = NO;
static BOOL dkClearForceHidden = NO;

void DKFloatOverlaySetInteractionVisible(BOOL visible) {
    dkInteractionVisible = visible;
    DKFloatButtonsSyncVisibility();
}

void DKFloatOverlaySetCommentVisible(BOOL visible) {
    dkCommentVisible = visible;
    DKFloatButtonsSyncVisibility();
}

void DKFloatOverlaySetPureVisible(BOOL visible) {
    dkPureVisible = visible;
    DKFloatButtonsSyncVisibility();
}

void DKFloatOverlaySetAppActive(BOOL active) {
    dkAppActive = active;
    DKFloatButtonsSyncVisibility();
}

BOOL DKFloatOverlayInteractionVisible(void) { return dkInteractionVisible; }
BOOL DKFloatOverlayCommentVisible(void) { return dkCommentVisible; }
BOOL DKFloatOverlayPureVisible(void) { return dkPureVisible; }
BOOL DKFloatOverlayAppActive(void) { return dkAppActive; }

void DKFloatSpeedButtonSetForceHidden(BOOL hidden) { dkSpeedForceHidden = hidden; }
BOOL DKFloatSpeedButtonForceHidden(void) { return dkSpeedForceHidden; }
void DKFloatClearButtonSetForceHidden(BOOL hidden) { dkClearForceHidden = hidden; }
BOOL DKFloatClearButtonForceHidden(void) { return dkClearForceHidden; }

void DKFloatButtonsSyncVisibility(void) {
    DKFloatSpeedButtonSyncVisibility();
    DKFloatClearButtonSyncVisibility();
}

#pragma mark - 创建

static UIWindow *DKFloatActiveWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow) return window;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

static CGFloat DKFloatButtonSize(NSString *key, CGFloat fallback) {
    NSNumber *value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    CGFloat size = value ? value.doubleValue : fallback;
    return size > 0 ? size : fallback;
}

static void DKFloatEnsureButton(UIButton *button, UIWindow *window, CGFloat size) {
    if (![button isDescendantOfView:window]) {
        [window addSubview:button];
        if ([button respondsToSelector:@selector(loadSavedPosition)]) {
            [button performSelector:@selector(loadSavedPosition)];
        }
    }
    if (fabs(button.frame.size.width - size) > 0.5) {
        CGPoint center = button.center;
        button.frame = CGRectMake(0, 0, size, size);
        button.center = center;
        button.layer.cornerRadius = size / 2;
    }
    [window bringSubviewToFront:button];
}

void DKFloatButtonsEnsureCreated(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKFloatButtonsEnsureCreated(); });
        return;
    }
    UIWindow *window = DKFloatActiveWindow();
    if (!window) return;

    if (DKPrefBool(DKKeyFloatSpeedButton)) {
        CGFloat size = DKFloatButtonSize(DKKeyFloatSpeedButtonSize, 32.0);
        DKFloatSpeedButton *button = DKFloatSpeedButtonShared();
        if (!button) {
            CGRect screen = UIScreen.mainScreen.bounds;
            button = [[DKFloatSpeedButton alloc] initWithFrame:CGRectMake((screen.size.width - size) / 2,
                                                                          (screen.size.height - size) / 2,
                                                                          size, size)];
            DKFloatSpeedButtonSetShared(button);
            [window addSubview:button];
            [button loadSavedPosition];
            DKFloatSpeedButtonRefreshTitle();
        } else {
            [button resetButtonState];
            DKFloatEnsureButton(button, window, size);
        }
    }

    if (DKPrefBool(DKKeyFloatClearButton)) {
        CGFloat size = DKFloatButtonSize(DKKeyFloatClearButtonSize, 40.0);
        DKFloatClearButton *button = DKFloatClearButtonShared();
        if (!button) {
            button = [[DKFloatClearButton alloc] initWithFrame:CGRectMake(0, 0, size, size)];
            DKFloatClearButtonSetShared(button);
            [window addSubview:button];
        } else {
            DKFloatEnsureButton(button, window, size);
        }
    }

    DKFloatButtonsSyncVisibility();
}

#pragma mark - 提示

void DKFloatButtonsShowToast(NSString *text) {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        DKPromptContent *content = [DKPromptContent new];
        content.title = text;
        content.tone = DKPromptToneInformation;
        UIWindow *window = DKFloatActiveWindow();
        DKPromptPostResult(content, window.windowScene, @"float_buttons");
    });
}
