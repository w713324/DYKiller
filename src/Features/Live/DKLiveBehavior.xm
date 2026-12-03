// DKLiveBehavior.xm — 直播行为两项（修订阶段并入 DYYY）：
// 1）禁用自动进入直播：自 DYYY.xm 的 %hook AWELiveGuideElement 移植，关掉直播引导元素的自动进房开关。
// 2）禁止直播标签收缩：自 DYYY.xm 的 %hook AWEFeedLiveTabTopSelectionView 移植，
//    把直播页顶部标签的自动隐藏定时器置空，使标签不自动收缩。
// 注：DYYY 直播包里的投屏 VPN 检测忽略与 PCDN 屏蔽属于网络层功能，按定版清单未移植。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

#pragma mark - 禁用自动进入直播

%group DKLiveNoAutoEnter

%hook AWELiveGuideElement

- (BOOL)enableAutoEnterRoom {
    if (DKPrefBool(DKKeyLiveDisableAutoEnter)) {
        return NO;
    }
    return %orig;
}

- (BOOL)enableNewAutoEnter {
    if (DKPrefBool(DKKeyLiveDisableAutoEnter)) {
        return NO;
    }
    return %orig;
}

%end

%end // DKLiveNoAutoEnter

#pragma mark - 禁止直播标签收缩

%group DKLiveNoAutoHideTag

%hook AWEFeedLiveTabTopSelectionView

- (void)setHideTimer:(id)timer {
    if (DKPrefBool(DKKeyLiveDisableAutoHideTag)) {
        timer = nil;
    }
    %orig(timer);
}

%end

%end // DKLiveNoAutoHideTag

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyLiveDisableAutoEnter, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyLiveDisableAutoEnter, @"禁用自动进入直播",
                            @"关掉直播引导的自动进房，不再被自动带进直播间。");
    });
    DKSettingsRegister(DKKeyLiveDisableAutoHideTag, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyLiveDisableAutoHideTag, @"禁止直播标签收缩",
                            @"直播页顶部标签不再自动收缩隐藏。");
    });

    Class guide = NSClassFromString(@"AWELiveGuideElement");
    if (guide && class_getInstanceMethod(guide, @selector(enableAutoEnterRoom))) {
        %init(DKLiveNoAutoEnter);
    }
    Class selection = NSClassFromString(@"AWEFeedLiveTabTopSelectionView");
    if (selection && class_getInstanceMethod(selection, @selector(setHideTimer:))) {
        %init(DKLiveNoAutoHideTag);
    }
}
