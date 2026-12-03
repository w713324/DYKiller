// DKAutoPlay.xm — 自动播放（修订阶段并入 DYYY）：
// DYYY 的实现（%group AutoPlay 中与自动播放有关的五个方法）并不自建连播逻辑，而是把抖音原生
// 「iPhone 自动播放」的五个能力门控方法返回值强制为 YES，从而打开抖音自带的信息流自动连播：
//   AWEFeedIPhoneAutoPlayManager -isAutoPlayOpen / -getFeedIphoneAutoPlayState
//   AWEFeedModuleService -getFeedIphoneAutoPlayState
//   AWEAwemeDetailTableViewController -hasIphoneAutoPlaySwitch（详情页）
//   AWEAwemeDetailContainerPlayControlConfig -enableUserProfilePostAutoPlay（主页作品）
// 与 DYYY 的差异：DYYY 在 %ctor 按开关决定是否 %init（改开关需重启 App）；DK 改为运行时读开关，
// 关闭时一律 %orig，开启时与 DYYY 完全一致。同组中的 fixedCellHeight 系列 Hook 属于 DYYY 的
// 「首页全屏」（DYYYEnableFullScreen），不是自动播放，未移植（DK 已有 VideoFullscreen）。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

#pragma mark - 信息流自动播放门控

%group DKAutoPlayManager

%hook AWEFeedIPhoneAutoPlayManager

- (BOOL)isAutoPlayOpen {
    return DKPrefBool(DKKeyAutoPlay) ? YES : %orig;
}

- (BOOL)getFeedIphoneAutoPlayState {
    return DKPrefBool(DKKeyAutoPlay) ? YES : %orig;
}

%end

%end // DKAutoPlayManager

%group DKAutoPlayService

%hook AWEFeedModuleService

- (BOOL)getFeedIphoneAutoPlayState {
    return DKPrefBool(DKKeyAutoPlay) ? YES : %orig;
}

%end

%end // DKAutoPlayService

#pragma mark - 详情页 / 主页作品自动播放门控

%group DKAutoPlayDetail

%hook AWEAwemeDetailTableViewController

- (BOOL)hasIphoneAutoPlaySwitch {
    return DKPrefBool(DKKeyAutoPlay) ? YES : %orig;
}

%end

%end // DKAutoPlayDetail

%group DKAutoPlayProfile

%hook AWEAwemeDetailContainerPlayControlConfig

- (BOOL)enableUserProfilePostAutoPlay {
    return DKPrefBool(DKKeyAutoPlay) ? YES : %orig;
}

%end

%end // DKAutoPlayProfile

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyAutoPlay, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyAutoPlay, @"启用自动播放",
                            @"强制打开抖音原生的「iPhone 自动播放」开关，信息流与详情页、主页作品自动连播（使用抖音自带的连播逻辑）。");
    });

    Class manager = NSClassFromString(@"AWEFeedIPhoneAutoPlayManager");
    if (manager && class_getInstanceMethod(manager, @selector(isAutoPlayOpen))) {
        %init(DKAutoPlayManager);
    }
    Class service = NSClassFromString(@"AWEFeedModuleService");
    if (service && class_getInstanceMethod(service, @selector(getFeedIphoneAutoPlayState))) {
        %init(DKAutoPlayService);
    }
    Class detail = NSClassFromString(@"AWEAwemeDetailTableViewController");
    if (detail && class_getInstanceMethod(detail, @selector(hasIphoneAutoPlaySwitch))) {
        %init(DKAutoPlayDetail);
    }
    Class config = NSClassFromString(@"AWEAwemeDetailContainerPlayControlConfig");
    if (config && class_getInstanceMethod(config, @selector(enableUserProfilePostAutoPlay))) {
        %init(DKAutoPlayProfile);
    }
}
