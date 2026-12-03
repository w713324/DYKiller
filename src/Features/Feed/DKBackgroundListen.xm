// DKBackgroundListen.xm — 后台听视频（阶段一并入 DYYY）：
// 把作品的「听视频」状态 1 改写为 2，使其可后台播放。
// §5 去重说明：FEATURE-DIFF 把本项与 DK 的「屏蔽后台播放信息」列为方向相反的一对——实际核对源码后，
// DYYY 对 AWEFeedBackgroundPlayManager/AWEAwemeBackgroundPlayModule 的 Hook 同样是屏蔽（与 DK 同向，
// 已由 DKFeedNowPlayingBlock 覆盖，不重复移植）；DYYY 真正的「启用」语义只有这一处状态改写，
// 作用在 AWEAwemeStatusModel，与 DK 的屏蔽不在同一方法上，故按独立开关新增，两者可同时存在。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 抖音作品状态模型（DouyinHeaders.h 未声明，这里给最小接口）。
@interface AWEAwemeStatusModel : NSObject
- (void)setListenVideoStatus:(NSInteger)status;
@end

%group DKBackgroundListen

%hook AWEAwemeStatusModel

- (void)setListenVideoStatus:(NSInteger)status {
    if (status == 1 && DKPrefBool(DKKeyBackgroundListen)) {
        status = 2;
    }
    %orig(status);
}

%end

%end // DKBackgroundListen

%ctor {
    DKSettingsRegister(DKKeyBackgroundListen, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyBackgroundListen, @"后台听视频",
                            @"把作品的「听视频」状态改为可后台播放的状态。与「屏蔽视频占用灵动岛」作用在不同环节，可同时开启。");
    });

    Class statusModel = NSClassFromString(@"AWEAwemeStatusModel");
    if (statusModel && class_getInstanceMethod(statusModel, @selector(setListenVideoStatus:))) {
        %init(DKBackgroundListen);
    }
}
