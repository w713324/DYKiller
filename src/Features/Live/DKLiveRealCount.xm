// DKLiveRealCount.xm — 直播真实人数（修订阶段并入 DYYY）：
// 自 DYYY.xm 的 %hook IESLiveUserSeqlistFragment 移植：直播间人数刷新时，抖音会把真实人数
// trueValue 格式化成「x.x万」之类的文案再显示；开启后把竖屏/横屏两个文案参数都换成真实数值字符串。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 抖音直播在线人数组件（DouyinHeaders.h 未声明，这里给最小接口，与 DYYY 的 AwemeHeaders.h 一致）。
@interface IESLiveUserSeqlistFragment : NSObject
- (void)refreshVerticalUserCount:(id)arg1 horizontalUserCount:(id)arg2 trueValue:(NSInteger)arg3;
@end

%group DKLiveRealCount

%hook IESLiveUserSeqlistFragment

- (void)refreshVerticalUserCount:(id)arg1 horizontalUserCount:(id)arg2 trueValue:(NSInteger)trueValue {
    if (trueValue > 0 && DKPrefBool(DKKeyLiveRealCount)) {
        NSString *realStr = [NSString stringWithFormat:@"%ld", (long)trueValue];
        %orig(realStr, realStr, trueValue);
    } else {
        %orig;
    }
}

%end

%end // DKLiveRealCount

%ctor {
    DKSettingsRegister(DKKeyLiveRealCount, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyLiveRealCount, @"直播真实人数",
                            @"直播显示具体的在线人数，而不是「x.x万」的格式化文案。");
    });

    Class fragment = NSClassFromString(@"IESLiveUserSeqlistFragment");
    if (fragment && class_getInstanceMethod(fragment, @selector(refreshVerticalUserCount:horizontalUserCount:trueValue:))) {
        %init(DKLiveRealCount);
    }
}
