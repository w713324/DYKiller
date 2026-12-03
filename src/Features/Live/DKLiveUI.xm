// DKLiveUI.xm — 直播间界面隐藏（修订阶段并入 DYYY）：
// 自 DYYY.xm 的 DYYYHideLive* 系列（15 个开关）逐项移植，Hook 与判据与 DYYY 一一对应，
// 全部改为运行时读 DK 开关（DYYY 同样是运行时读偏好，无行为差异）。与 DYYY 的两处刻意偏差：
// 1）IESLiveButton 的早退门：DYYY 写成 !(hideClear || hideMirror || hideFull)，漏了 hideClose，
//    导致「隐藏关闭按钮」必须与另外三项之一同时开启才生效；这里补上 hideClose（该开关另有
//    IESLiveLayoutPlaceholderView 一路覆盖，意图明确是独立生效）。
// 2）隐藏动图标签：DYYY 用 objectForKey 是否存在判断（偏好一旦写过、哪怕是关，也会永久跳过
//    setupUI）；这里改成正常的布尔读值，关了即恢复。
// 「隐藏投屏按钮」只隐藏 IESLiveButton 上的投屏入口，属于界面层；投屏的 VPN 检测/PCDN 属网络层，未移植。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 以下类在 DouyinHeaders.h 里只有前向声明，这里给最小接口（均为 UIView 子类），
// 与 DKBackgroundListen 的本地声明方式一致。
@interface AWENewLiveSkylightViewController : UIViewController
@end
@interface AWELiveAutoEnterStyleAView : UIView
@end
@interface AWEVideoTypeTagView : UIView
@end
@interface AWELiveFeedLabelTagView : UIView
@end
@interface AWEPlayInteractionLiveExtendGuideView : UIView
@end
@interface IESLiveFeedDrawerEntranceView : UIView
@end
@interface AWEFeedLiveTabRevisitControlView : UIView
@end
@interface IESLiveDynamicRankListEntranceView : UIView
@end
@interface _TtC18IESLiveRevenueImpl34IESLiveDynamicRankListEntranceView : UIView
@end
@interface IESLiveMatrixEntranceView : UIView
@end
@interface IESLiveButton : UIView
@end
@interface IESLiveLayoutPlaceholderView : UIView
@end
@interface IESECLivePluginLayoutView : UIView
@end
@interface IESECLiveCardSizeComponent : UIView
@end
@interface IESECLiveGoodsCardView : UIView
@end
@interface IESLiveBottomRightCardView : UIView
@end
@interface IESLiveGameCPExplainCardContainerImpl : UIView
@end
@interface AWEPOILivePurchaseAtmosphereView : UIView
@end
@interface IESLiveActivityBannnerView : UIView
@end
@interface HTSLiveDiggView : UIView
@end
@interface IESLiveDynamicUserEnterView : UIView
@end
@interface _TtC18IESLiveRevenueImpl32IESLiveSwiftDynamicUserEnterView : UIView
@end
@interface PlatformCanvasView : UIView
@end
@interface _TtC18IESLiveRevenueImpl35IESLiveSwiftVideoLayerUserEnterView : UIView
@end
@interface IESLiveDanmakuVariousView : UIView
@end
@interface IESLiveDanmakuSupremeView : UIView
@end
@interface IESLiveHotMessageView : UIView
@end

static UIViewController *DKLiveViewControllerFromView(UIView *view) {
    UIResponder *responder = view;
    while (responder) {
        if ([responder isKindOfClass:UIViewController.class]) {
            return (UIViewController *)responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

#pragma mark - 隐藏关注顶端（DYYYHideLiveView）

%group DKLiveUISkylight

%hook AWENewLiveSkylightViewController

- (void)showSkylight:(BOOL)arg0 animated:(BOOL)arg1 actionMethod:(unsigned long long)arg2 {
    if (DKPrefBool(DKKeyHideLiveView)) {
        return;
    }
    %orig(arg0, arg1, arg2);
}

- (void)updateIsSkylightShowing:(BOOL)arg0 {
    if (DKPrefBool(DKKeyHideLiveView)) {
        %orig(NO);
    } else {
        %orig(arg0);
    }
}

%end

%hook AWELiveAutoEnterStyleAView

- (void)layoutSubviews {
    %orig;

    if (DKPrefBool(DKKeyHideLiveView)) {
        self.hidden = YES;
        return;
    }
}

%end

%end // DKLiveUISkylight

#pragma mark - 动图标签（DYYYHideLiveGIF） / 直播提示（DYYYHideLiveCapsuleView）

%group DKLiveUIFeedTag

%hook AWEVideoTypeTagView

- (void)setupUI {
    if (!DKPrefBool(DKKeyHideLiveGIF)) {
        %orig;
    }
}

%end

%hook AWELiveFeedLabelTagView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveCapsule)) {
        UIView *parentView = self.superview;
        if (parentView) {
            parentView.hidden = YES;
            return;
        } else {
            self.hidden = YES;
            return;
        }
    }
    %orig;
}

%end

%hook AWEPlayInteractionLiveExtendGuideView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveCapsule)) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}

%end

%end // DKLiveUIFeedTag

#pragma mark - 直播广场（DYYYHideLivePlayground） / 直播发现（DYYYHideLiveDiscovery） / 直播热榜（DYYYHideLiveDetail）

%group DKLiveUIEntrances

%hook IESLiveFeedDrawerEntranceView

- (void)layoutSubviews {
    %orig;

    if (DKPrefBool(DKKeyHideLivePlayground)) {
        self.hidden = YES;
    }
}

%end

%hook AWEFeedLiveTabRevisitControlView

- (void)layoutSubviews {
    %orig;

    if (DKPrefBool(DKKeyHideLiveDiscovery)) {
        self.hidden = YES;
        return;
    }
}

%end

%hook IESLiveDynamicRankListEntranceView

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveDetail)) {
        self.hidden = YES;
        return;
    }
}

%end

%hook _TtC18IESLiveRevenueImpl34IESLiveDynamicRankListEntranceView

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveDetail)) {
        self.hidden = YES;
        return;
    }
}

%end

%hook IESLiveMatrixEntranceView

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveDetail)) {
        self.hidden = YES;
        return;
    }
}

%end

%end // DKLiveUIEntrances

#pragma mark - 直播间按钮（DYYYHideLiveRoomClear / Mirroring / Fullscreen / Close）

%group DKLiveUIButtons

%hook IESLiveButton

- (void)layoutSubviews {
    %orig;
    BOOL hideClear = DKPrefBool(DKKeyHideLiveRoomClear);
    BOOL hideMirror = DKPrefBool(DKKeyHideLiveRoomMirroring);
    BOOL hideFull = DKPrefBool(DKKeyHideLiveRoomFullscreen);
    BOOL hideClose = DKPrefBool(DKKeyHideLiveRoomClose);

    if (!(hideClear || hideMirror || hideFull || hideClose)) {
        return;
    }

    NSString *label = self.accessibilityLabel;
    if (hideClear && [label isEqualToString:@"退出清屏"] && self.superview) {
        [self.superview removeFromSuperview];
        return;
    } else if (hideMirror && [label isEqualToString:@"投屏"] && self.superview) {
        self.superview.hidden = YES;
        return;
    } else if (hideFull && [label isEqualToString:@"横屏"] && self.superview) {
        static char kDKLiveButtonCacheKey;
        NSArray *cached = objc_getAssociatedObject(self, &kDKLiveButtonCacheKey);
        if (!cached) {
            cached = [self.subviews copy];
            objc_setAssociatedObject(self, &kDKLiveButtonCacheKey, cached, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *subview in cached) {
            subview.hidden = YES;
        }
        return;
    } else if (hideClose && [self.superview isKindOfClass:%c(HTSLive4LayerContainerView)]) {
        self.hidden = YES;
        return;
    }
}

%end

%hook IESLiveLayoutPlaceholderView

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveRoomClose)) {
        [self removeFromSuperview];
        return;
    }
}

%end

%end // DKLiveUIButtons

#pragma mark - 商品推广（DYYYHideLiveGoodsMsg）

%group DKLiveUIGoods

%hook IESECLivePluginLayoutView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESECLiveCardSizeComponent

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESECLiveGoodsCardView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveBottomRightCardView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveGameCPExplainCardContainerImpl

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        self.hidden = YES;
        return;
    }
}

%end

%hook AWEPOILivePurchaseAtmosphereView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods) && self.superview) {
        self.superview.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveActivityBannnerView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveGoods)) {
        [self removeFromSuperview];
        return;
    }
    %orig;
}

%end

%end // DKLiveUIGoods

#pragma mark - 点赞动画（DYYYHideLiveLikeAnimation） / 进场特效（DYYYHideLivePopup） / 滚动弹幕（DYYYHideLiveDanmaku） / 大家在说（DYYYHideLiveHotMessage）

%group DKLiveUIEffects

%hook HTSLiveDiggView

- (void)setIconImageView:(UIImageView *)arg1 {
    if (DKPrefBool(DKKeyHideLiveLikeAnimation)) {
        %orig(nil);
    } else {
        %orig(arg1);
    }
}

%end

%hook IESLiveDynamicUserEnterView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveEnterEffect)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook _TtC18IESLiveRevenueImpl32IESLiveSwiftDynamicUserEnterView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveEnterEffect)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook PlatformCanvasView

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeyHideLiveEnterEffect)) {
        UIView *pview = self.superview;
        UIView *gpview = pview.superview;
        // 基于 accessibilityLabel 的判断（与 DYYY 一致）。
        BOOL isLynxView = [pview isKindOfClass:%c(UILynxView)] && [gpview isKindOfClass:%c(LynxView)] &&
                          [gpview.accessibilityLabel isEqualToString:@"lynxview"];
        // 基于最近的视图控制器 IESLiveAudienceViewController 的判断（与 DYYY 一致）。
        UIViewController *vc = DKLiveViewControllerFromView(self);
        BOOL isLiveAudienceVC = [vc isKindOfClass:%c(IESLiveAudienceViewController)];
        if (isLynxView && isLiveAudienceVC) {
            self.hidden = YES;
        }
    }
    return;
}

%end

%hook _TtC18IESLiveRevenueImpl35IESLiveSwiftVideoLayerUserEnterView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveEnterEffect)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveDanmakuVariousView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveDanmaku)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveDanmakuSupremeView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveDanmaku)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%hook IESLiveHotMessageView

- (void)layoutSubviews {
    if (DKPrefBool(DKKeyHideLiveHotMessage)) {
        self.hidden = YES;
        return;
    }
    %orig;
}

%end

%end // DKLiveUIEffects

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyHideLiveView, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveView, @"隐藏关注顶端", @"隐藏关注页顶端的直播天窗视图。");
    });
    DKSettingsRegister(DKKeyHideLiveGIF, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveGIF, @"隐藏动图标签", @"不创建视频类型标签视图（动图/直播标签）。");
    });
    DKSettingsRegister(DKKeyHideLiveCapsule, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveCapsule, @"隐藏直播提示", @"隐藏信息流上的直播标签提示与直播扩展引导。");
    });
    DKSettingsRegister(DKKeyHideLivePlayground, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLivePlayground, @"隐藏直播广场", @"隐藏直播广场入口视图。");
    });
    DKSettingsRegister(DKKeyHideLiveRoomClose, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveRoomClose, @"隐藏关闭按钮", @"隐藏直播间右上方关闭按钮。");
    });
    DKSettingsRegister(DKKeyHideLiveRoomFullscreen, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveRoomFullscreen, @"隐藏横屏按钮", @"隐藏直播间横屏按钮的内容。");
    });
    DKSettingsRegister(DKKeyHideLiveRoomClear, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveRoomClear, @"隐藏退出清屏", @"隐藏直播间退出清屏按钮。");
    });
    DKSettingsRegister(DKKeyHideLiveRoomMirroring, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveRoomMirroring, @"隐藏投屏按钮", @"只隐藏直播间投屏按钮本身，不影响投屏功能逻辑。");
    });
    DKSettingsRegister(DKKeyHideLiveDiscovery, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveDiscovery, @"隐藏直播发现", @"隐藏直播页的回访/发现条。");
    });
    DKSettingsRegister(DKKeyHideLiveDetail, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveDetail, @"隐藏直播热榜", @"隐藏直播热榜入口与矩阵入口。");
    });
    DKSettingsRegister(DKKeyHideLiveGoods, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveGoods, @"隐藏商品推广", @"隐藏直播间商品卡片、右下角卡片与活动横幅等推广元素。");
    });
    DKSettingsRegister(DKKeyHideLiveLikeAnimation, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveLikeAnimation, @"隐藏点赞动画", @"直播间点赞时不再设置点赞动画图标。");
    });
    DKSettingsRegister(DKKeyHideLiveEnterEffect, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveEnterEffect, @"隐藏进场特效", @"隐藏用户进场特效视图与视频层进场特效。");
    });
    DKSettingsRegister(DKKeyHideLiveDanmaku, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveDanmaku, @"隐藏滚动弹幕", @"隐藏直播间滚动弹幕层（不影响弹幕功能本身的数据）。");
    });
    DKSettingsRegister(DKKeyHideLiveHotMessage, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideLiveHotMessage, @"隐藏大家在说", @"隐藏直播间「大家在说」热门消息视图。");
    });

    if (NSClassFromString(@"AWENewLiveSkylightViewController")) {
        %init(DKLiveUISkylight);
    }
    if (NSClassFromString(@"AWEVideoTypeTagView")) {
        %init(DKLiveUIFeedTag);
    }
    if (NSClassFromString(@"IESLiveFeedDrawerEntranceView")) {
        %init(DKLiveUIEntrances);
    }
    if (NSClassFromString(@"IESLiveButton")) {
        %init(DKLiveUIButtons);
    }
    if (NSClassFromString(@"IESECLivePluginLayoutView")) {
        %init(DKLiveUIGoods);
    }
    if (NSClassFromString(@"HTSLiveDiggView")) {
        %init(DKLiveUIEffects);
    }
}
