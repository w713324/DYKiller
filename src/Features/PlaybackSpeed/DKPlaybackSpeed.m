// DKPlaybackSpeed.m — 播放倍速的状态与应用逻辑（自 DYYY 的 DYYYFloatSpeedButton.m 辅助函数与
// DYYY.xm 的 speedButtonTapped: 移植，改为 DK 键名与 DK 设置倍速表；不依赖悬浮按钮的宿主控制器）。
#import "DKPlaybackSpeed.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - 快捷倍速

NSArray<NSString *> *DKPlaybackSpeedOptionStrings(void) {
    NSString *config = [[NSUserDefaults standardUserDefaults] stringForKey:DKKeySpeedOptions] ?: @"1.0,1.25,1.5,2.0";
    return [config componentsSeparatedByString:@","];
}

NSInteger DKPlaybackSpeedCurrentIndex(void) {
    NSInteger index = [[NSUserDefaults standardUserDefaults] integerForKey:DKKeySpeedCurrentIndex];
    NSArray<NSString *> *speeds = DKPlaybackSpeedOptionStrings();
    if (index >= (NSInteger)speeds.count || index < 0) {
        index = 0;
        [[NSUserDefaults standardUserDefaults] setInteger:index forKey:DKKeySpeedCurrentIndex];
    }
    return index;
}

void DKPlaybackSpeedSetCurrentIndex(NSInteger index) {
    NSArray<NSString *> *speeds = DKPlaybackSpeedOptionStrings();
    if (speeds.count == 0) return;
    index = index % (NSInteger)speeds.count;
    if (index < 0) index += (NSInteger)speeds.count;
    [[NSUserDefaults standardUserDefaults] setInteger:index forKey:DKKeySpeedCurrentIndex];
}

CGFloat DKPlaybackSpeedCurrent(void) {
    NSArray<NSString *> *speeds = DKPlaybackSpeedOptionStrings();
    if (speeds.count == 0) return 1.0;
    CGFloat speed = [speeds[DKPlaybackSpeedCurrentIndex()] floatValue];
    return speed > 0 ? speed : 1.0;
}

#pragma mark - 设置页倍速表

NSArray<NSNumber *> *DKPlaybackSpeedDefaultTable(void) {
    return @[ @1.0, @0.75, @1.25, @1.5, @2.0, @2.5, @3.0 ];
}

NSArray<NSNumber *> *DKPlaybackSpeedLongPressTable(void) {
    return @[ @2.0, @0.75, @1.0, @1.25, @1.5, @2.5, @3.0 ];
}

static CGFloat DKPlaybackSpeedValueForKey(NSString *key, NSArray<NSNumber *> *table) {
    NSInteger index = DKPrefInteger(key);
    if (index < 0 || index >= (NSInteger)table.count) index = 0;
    return table[index].doubleValue;
}

CGFloat DKPlaybackSpeedDefaultValue(void) {
    return DKPlaybackSpeedValueForKey(DKKeyDefaultSpeed, DKPlaybackSpeedDefaultTable());
}

CGFloat DKPlaybackSpeedLongPressValue(void) {
    return DKPlaybackSpeedValueForKey(DKKeyLongPressSpeed, DKPlaybackSpeedLongPressTable());
}

NSArray<NSString *> *DKPlaybackSpeedChoiceTitles(NSArray<NSNumber *> *table) {
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:table.count];
    for (NSNumber *value in table) {
        [titles addObject:[NSString stringWithFormat:@"%@ 倍", DKPlaybackSpeedFormat(value.doubleValue, NO)]];
    }
    return titles;
}

#pragma mark - 应用

BOOL DKPlaybackSpeedShouldHandle(void) {
    if (DKPrefBool(DKKeyFloatSpeedButton)) return YES;
    return fabs(DKPlaybackSpeedDefaultValue() - 1.0) > DBL_EPSILON;
}

NSArray<UIViewController *> *DKPlaybackSpeedControllersInHierarchy(UIViewController *rootViewController) {
    if (!rootViewController) return @[];
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray arrayWithObject:rootViewController];
    for (UIViewController *child in rootViewController.childViewControllers) {
        [controllers addObjectsFromArray:DKPlaybackSpeedControllersInHierarchy(child)];
    }
    return controllers;
}

static UIWindow *DKPlaybackSpeedActiveWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

BOOL DKPlaybackSpeedApplyToCurrentHierarchy(CGFloat speed) {
    UIViewController *root = DKPlaybackSpeedActiveWindow().rootViewController;
    while (root && root.presentedViewController) root = root.presentedViewController;
    if (!root) return NO;

    BOOL applied = NO;
    // 两个播放控制器类必须在运行时解析（NSClassFromString），不能直接写 ClassName.class：
    // 链接时不存在 _OBJC_CLASS_$_AWEAwemePlayVideoViewController / _OBJC_CLASS_$_AWEDPlayerFeedPlayerViewController
    // 符号（41.2.0 二进制里无此二类，DYYY 原版亦用 %c/NSClassFromString 运行时查找）。
    Class playVCClass1 = NSClassFromString(@"AWEAwemePlayVideoViewController");
    Class playVCClass2 = NSClassFromString(@"AWEDPlayerFeedPlayerViewController");
    Class mergeClass = NSClassFromString(@"AWEDPlayerViewController_Merge");
    for (UIViewController *controller in DKPlaybackSpeedControllersInHierarchy(root)) {
        if (playVCClass1 && [controller isKindOfClass:playVCClass1]) {
            ((void (*)(id, SEL, float))objc_msgSend)(controller,
                                                     @selector(setVideoControllerPlaybackRate:), (float)speed);
            applied = YES;
        }
        if (playVCClass2 && [controller isKindOfClass:playVCClass2]) {
            ((void (*)(id, SEL, float))objc_msgSend)(controller,
                                                     @selector(setVideoControllerPlaybackRate:), (float)speed);
            applied = YES;
        }
        if (mergeClass && [controller isKindOfClass:mergeClass]) {
            ((void (*)(id, SEL, float))objc_msgSend)(controller,
                                                     @selector(setVideoControllerPlaybackRate:), (float)speed);
            applied = YES;
        }
    }
    return applied;
}

NSString *DKPlaybackSpeedFormat(CGFloat speed, BOOL withX) {
    NSString *formatted;
    if (fmod(speed, 1.0) == 0) {
        formatted = [NSString stringWithFormat:@"%.0f", speed];
    } else if (fmod(speed * 10, 1.0) == 0) {
        formatted = [NSString stringWithFormat:@"%.1f", speed];
    } else {
        formatted = [NSString stringWithFormat:@"%.2f", speed];
    }
    return withX ? [formatted stringByAppendingString:@"x"] : formatted;
}

void DKPlaybackSpeedCycleAndApply(UIButton *button) {
    NSArray<NSString *> *speeds = DKPlaybackSpeedOptionStrings();
    if (speeds.count == 0) return;

    NSInteger newIndex = (DKPlaybackSpeedCurrentIndex() + 1) % (NSInteger)speeds.count;
    DKPlaybackSpeedSetCurrentIndex(newIndex);
    CGFloat newSpeed = [speeds[newIndex] floatValue];

    [button setTitle:DKPlaybackSpeedFormat(newSpeed, DKPrefBool(DKKeyFloatSpeedButtonShowX))
            forState:UIControlStateNormal];

    [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionCurveEaseOut
        animations:^{ button.transform = CGAffineTransformMakeScale(1.1, 1.1); }
        completion:^(BOOL finished) {
            [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionCurveEaseIn
                animations:^{ button.transform = CGAffineTransformIdentity; }
                completion:nil];
        }];

    DKPlaybackSpeedApplyToCurrentHierarchy(newSpeed);
}

#pragma mark - 长按手势实时档位

static BOOL dkGestureLiveActive = NO;
static CGFloat dkGestureLiveCurrent = 0;

void DKPlaybackSpeedGestureBegin(void) {
    dkGestureLiveActive = YES;
    dkGestureLiveCurrent = DKPlaybackSpeedLongPressValue();
}

void DKPlaybackSpeedGestureUpdate(CGFloat value) {
    dkGestureLiveCurrent = value;
}

void DKPlaybackSpeedGestureEnd(void) {
    dkGestureLiveActive = NO;
    dkGestureLiveCurrent = 0;
}

CGFloat DKPlaybackSpeedGestureCurrent(void) {
    return dkGestureLiveActive ? dkGestureLiveCurrent : 0;
}

CGFloat DKPlaybackSpeedGestureLiveValue(void) {
    if (dkGestureLiveActive && dkGestureLiveCurrent > 0) return dkGestureLiveCurrent;
    return DKPlaybackSpeedLongPressValue();
}

#pragma mark - 长按倍速标签改写

NSString *DKPlaybackSpeedRewriteLabelText(NSString *text, UIView *superview) {
    Class fastSpeedView = NSClassFromString(@"AFDFastSpeedView");
    if (!fastSpeedView || !text || ![superview isKindOfClass:fastSpeedView]) return nil;

    CGFloat displaySpeed = DKPlaybackSpeedGestureLiveValue();
    NSString *speedString = [NSString stringWithFormat:@"%.2f", displaySpeed];
    if ([speedString hasSuffix:@".00"]) {
        speedString = [speedString substringToIndex:speedString.length - 3];
    } else if ([speedString hasSuffix:@"0"] && [speedString containsString:@"."]) {
        speedString = [speedString substringToIndex:speedString.length - 1];
    }

    static NSRegularExpression *regex;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"[0-9]+(\\.[0-9]+)?" options:0 error:nil];
    });
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return nil;
    return [text stringByReplacingCharactersInRange:match.range withString:speedString];
}
