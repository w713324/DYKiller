// DKLiveRoomClean.m — 直播间内隐藏功能组（基线抖音 41.7.0）
// 版本日期: 2026-12-28 17:55:00
//
// Zhu 原话「直播间内的隐藏功能也加上」：直播间界面元素按需隐藏，
// 每项独立开关、默认关，关时零影响（hook 只透传原实现）。
// 只隐藏显示，不碰直播播放、送礼发送、点赞发送、评论发送等逻辑。
// 纯本地：不联网、不上报、不采集 UDID。无液态玻璃 / iOS 26 API。
//
// 已有直播相关功能盘点（写本文件前 grep 全仓，2026-12-28）：
//   直播间内只有 LiveInfo 两个浮层（真实人数 DYKillerLiveViewerCount /
//   已开播时长 DYKillerLiveDuration），没有任何直播间内隐藏开关；
//   其余直播相关都在房间外：推荐页移除直播、头像直播环、直播预览卡
//   信息外观、自动连播直播跳过时长。本文件不与它们重复。
//
// 新增 7 项（证据均为 audit-41.7/classes.json 核实存在的类/selector，
// superclass 字段与子类关系一并核对；触发点统一用 UIView 的
// layoutSubviews / didMoveToWindow——目标类自有实现时 hook 自有实现，
// 没有时以 class_addMethod 在该子类上加覆盖、原 IMP 为继承实现）：
//
// 1) DYKillerLiveHideEnterNotice 隐藏进房提示
//    IESLiveUserEnterBaseView（initWithFrame:/updateWithEnterMessageNode:/
//    startAnimation）及全部子类：IESLivePrivilegeEntryView、
//    IESLiveCommonNotifyEnterView（updateWithEnterMessageNode:/
//    startAnimation 自有实现）、IESLiveMessageInteractionUserEnterView、
//    IESLiveConsumeUserEnterView（updateWithEnterMessageNode:/
//    startAnimation 自有实现）。进房/关注等横幅提示走这组 enter view；
//    转储里没有独立的「关注 toast」类（IESLiveFollowGuidePopupView 是
//    关注引导弹窗，不是提示横幅，未纳入）。
// 2) DYKillerLiveHideGiftEffect 隐藏礼物特效
//    IESLiveVideoGiftMetalView / IESLiveMultiVideoGiftMetalView
//    （均自有 layoutSubviews、renderOutput:resourceModel:process:
//    completion: 等特效渲染 selector），全屏礼物特效的 Metal 播放视图。
//    礼物飘屏横幅（谁送了什么）没有可定位的展示视图类：
//    HTSLiveGiftBanner 是 PB 消息模型，tray 展示层在 Swift 私有类里；
//    IESLiveSmallGiftComboView / IESLiveBigGiftComboView /
//    IESLiveUnifiedGiftComboView 是发送方连击按钮（longPress:/tap:/
//    onSend/sendGift），隐藏会伤送礼，未纳入。
// 3) DYKillerLiveHideDiggAnimation 隐藏点赞爱心动画
//    IESLiveDiggOwnAnimationView（initWithFrame:image:/
//    playWithEndPoint:completion:/playDoubleDiggAnimation）、
//    IESLiveDiggSpiltAnimationView（startAnimation/stopAnimation）。
//    只藏动画视图，点赞发送本身不受影响。
// 4) DYKillerLiveHidePublicScreen 隐藏聊天公屏
//    IESLivePublicScreenView（super=IESLiveMessageListView，自有
//    layoutSubviews/setHidden:/hideContainers:）及全部子类：
//    IESLiveLandscapePublicScreenView、IESLiveLittlePublicScreenView、
//    IESLiveMessageFeaturedPublicScreenView、IESLiveChatChannelScreen
//    （自有 layoutSubviews）、IESLiveSquarePublicScreen。
// 5) DYKillerLiveHideDanmaku 隐藏飘屏弹幕
//    IESLiveDanmakuBaseView（自有 setHidden:/updateWithNode:/
//    startAnimation）及全部 7 个子类：Carnival/Business/Gift/Normal/
//    NotifyEffect/Supreme/Various（IESLiveDanmaku*View）。
// 6) DYKillerLiveHideBottomBar 隐藏底部互动栏
//    IESLiveToolbar（collectionView/hide/show/showOrHide:/
//    frameOfItemInRoom:/isLandScapeTopbar，底部互动按钮栏，横屏时为
//    顶部栏）+ IESLiveCommentEntryBaseView（自有 layoutSubviews/
//    clickCommentEntry，评论输入入口）及全部 9 个子类（CommentEntry
//    View/ByteCast/FastChat/FixedChat/MessageChannel/SideStyle/Square/
//    VSLandscape/DanmakuEntrance）。输入框与互动按钮一并隐藏。
// 7) DYKillerLiveHideAnchorInfo 隐藏顶部主播信息
//    IESLiveRoomProfileInfoView（setupViews/refreshRealEnterRoom/
//    topContainer/bottomContainer）、IESLiveECRoomProfileInfoView、
//    IESLiveLifeRoomProfileInfoView（电商/本地生活房间的同位信息栏）。
//
// 0.7.7.8 补齐（对照 DYYY 直播界面净化清单与 DY778，类名均经
// audit-41.7/classes.json 核实存在；DYYY 有而本文件此前没有的）：
//   8)  HideRankEntrance 隐藏直播热榜：Swift 版
//       IESLiveDynamicRankListEntranceView（ObjC 同名类 41.7 已不存在）
//       + IESLiveMatrixEntranceView（矩阵/人气入口）。
//   9)  HideWelfareEntrance 隐藏红包悬浮：IESLiveShortTouchActionView /
//       IESLiveLotteryAnimationViewNew /
//       IESLiveConfigurableShortTouchEntranceView /
//       IESLiveRedEnvelopeAniLynxView（+其基类 LynxBaseView）。
//       只藏悬浮入口，红包助手走面板发现、不受影响。
//   10) HideKTVSong 隐藏直播点歌：IESLiveKTVSongIndicatorView。
//   11) HideGoods 隐藏商品推广：IESECLivePluginLayoutView /
//       IESECLiveCardSizeComponent / IESECLiveGoodsCardView /
//       IESLiveBottomRightCardView /
//       IESLiveGameCPExplainCardContainerImpl /
//       IESLiveActivityBannnerView（活动横幅一并）。
//   12) HideHotMessage 隐藏大家在说：IESLiveHotMessageView。
//   13) HideSticker 隐藏文字贴纸：IESLiveStickerView +
//       IESLivePreAnnouncementPanelViewNew（预约直播面板）。
//   14) HideGiftChallenge 隐藏礼物挑战：IESLiveGroupLiveComponentView。
//   15) HideEnterEffect 隐藏进场特效：Swift 会员/视频进场视图两类
//       （IESLivePrivilegeEntryView 子类；与进房提示分开开关）。
//       DYYY 的 PlatformCanvasView+Lynx 通用画布判定误伤面大，未纳入。
//   16) HideCellularAlert 隐藏流量提醒：AWELiveFlowAlertView。
//   17) HideLivePlayground 隐藏直播广场：IESLiveFeedDrawerEntranceView。
//   18) HideLiveDiscovery 隐藏直播发现：
//       AWEFeedLiveTabRevisitControlView（直播页回访/发现控件）。
//   19) HideEnterLiveTip 隐藏进入直播提示：AWELiveFeedStatusLabel +
//       AWELivePrestreamGuideView（只藏标签/引导本身，不藏祖先容器，
//       比 DYYY 藏祖父视图保守）。
//   20) 房间按钮组（IESLiveButton 按 accessibilityLabel 匹配、只藏
//       按钮本身可恢复，DYYY 是 removeFromSuperview/藏父视图）：
//       HideClearButton 退出清屏、HideMirrorButton 投屏、
//       HideFullscreenButton 横屏、HideCloseButton 关闭（标签
//       「关闭」/「退出直播」，或按钮直属 HTSLive4LayerContainerView
//       ——DYYY 同款判定；IESLiveLayoutPlaceholderView 是通用布局
//       占位类、藏它误伤面不明，未纳入）。
//   礼物展馆（DYYY 靠 BDXWebView 标题含「任务/活动Banner」匹配）
//   是通用 WebView 标题判定、误伤面大，未纳入。
//
// 未做（定位不准，宁缺毋滥）：
//   - 礼物飘屏横幅：见上 2)，无展示视图类证据。
//   - 右下角购物/小黄车：IESLiveECRoomCart 是 MTLModel 数据模型，
//     入口疑似 IESLiveToolbar 的 slot item，无独立视图类证据；
//     隐藏底部互动栏（第 6 项）会连带藏掉工具栏内的入口。
//   - 福袋/红包悬浮入口与人气榜入口：0.7.7.8 已按 DYYY 清单补齐
//     （第 8/9 项），电商/本地生活的人气榜入口类未单独纳入。
//   - 连麦/PK 浮层：IESLivePKGuestScoreView 只是嘉宾比分小组件，
//     藏它可能只剩 PK 条框体；连麦入口无独立浮层视图类证据。
//
// 实现：防御式 swizzle（DKLR 前缀），签名校验 v@: 不符跳过记日志
// （每键只打一次），类未加载时 NSBundleDidLoad + 回前台补装（幂等）。
// 显示层 hidden 兜底：开关开且视图当前可见才藏并打关联标记；开关关
// 时只恢复带标记的视图（抖音自己藏的视图不误恢复，复用安全）。
// layoutSubviews/didMoveToWindow 每次都重新判定，抖音把视图重新
// 显示出来时下一轮布局会再藏。开关变更（NSUserDefaults 变化且本组
// 键值确有改变）与回前台时扫一遍窗口视图树立即应用/恢复，不必
// 重进直播间。设置注册由集成方负责，本文件只读 DKPrefBool。
//
// 真机待验证：
//   - 7 项逐个开/关：目标元素消失/恢复，其余界面与播放不受影响；
//   - 进房提示：等一位观众进房（或关注主播）看横幅是否被藏；
//   - 礼物特效：收到大礼物时全屏特效是否被藏、飘屏横幅仍在（预期）；
//   - 点赞爱心：双击屏幕与点赞按钮后爱心动画是否被藏、点赞数仍涨；
//   - 公屏/弹幕：藏后新消息不再露出，关开关后恢复且能继续滚动；
//   - 底部栏：输入框与礼物/点赞等按钮一并消失，横屏同理；
//   - 主播信息：左上主播栏消失，电商/本地生活房间同理；
//   - 切房/离开直播间再进、开关中途切换，无残留隐藏或误恢复。

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <string.h>
#import "DKUtils.h"

#pragma mark - 开关与目标表

static NSString *const DKLRKeyHideEnterNotice   = @"DYKillerLiveHideEnterNotice";
static NSString *const DKLRKeyHideGiftEffect    = @"DYKillerLiveHideGiftEffect";
static NSString *const DKLRKeyHideDiggAnimation = @"DYKillerLiveHideDiggAnimation";
static NSString *const DKLRKeyHidePublicScreen  = @"DYKillerLiveHidePublicScreen";
static NSString *const DKLRKeyHideDanmaku       = @"DYKillerLiveHideDanmaku";
static NSString *const DKLRKeyHideBottomBar     = @"DYKillerLiveHideBottomBar";
static NSString *const DKLRKeyHideAnchorInfo    = @"DYKillerLiveHideAnchorInfo";
static NSString *const DKLRKeyHideRankEntrance  = @"DYKillerLiveHideRankEntrance";
static NSString *const DKLRKeyHideWelfareEntrance = @"DYKillerLiveHideWelfareEntrance";
static NSString *const DKLRKeyHideKTVSong       = @"DYKillerLiveHideKTVSong";
static NSString *const DKLRKeyHideGoods         = @"DYKillerLiveHideGoods";
static NSString *const DKLRKeyHideHotMessage    = @"DYKillerLiveHideHotMessage";
static NSString *const DKLRKeyHideSticker       = @"DYKillerLiveHideSticker";
static NSString *const DKLRKeyHideGiftChallenge = @"DYKillerLiveHideGiftChallenge";
static NSString *const DKLRKeyHideEnterEffect   = @"DYKillerLiveHideEnterEffect";
static NSString *const DKLRKeyHideCellularAlert = @"DYKillerLiveHideCellularAlert";
static NSString *const DKLRKeyHideLivePlayground = @"DYKillerLiveHideLivePlayground";
static NSString *const DKLRKeyHideLiveDiscovery = @"DYKillerLiveHideLiveDiscovery";
static NSString *const DKLRKeyHideEnterLiveTip  = @"DYKillerLiveHideEnterLiveTip";
// 房间按钮组（按 accessibilityLabel 匹配，不走类名表）。
static NSString *const DKLRKeyHideClearButton   = @"DYKillerLiveHideClearButton";
static NSString *const DKLRKeyHideMirrorButton  = @"DYKillerLiveHideMirrorButton";
static NSString *const DKLRKeyHideFullscreenButton = @"DYKillerLiveHideFullscreenButton";
static NSString *const DKLRKeyHideCloseButton   = @"DYKillerLiveHideCloseButton";

// 开关 -> 目标视图类名表（类名证据见文件头）。
static NSDictionary<NSString *, NSArray<NSString *> *> *DKLRTargets(void) {
    static NSDictionary<NSString *, NSArray<NSString *> *> *targets;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        targets = @{
            DKLRKeyHideEnterNotice: @[
                @"IESLiveUserEnterBaseView",
                @"IESLivePrivilegeEntryView",
                @"IESLiveCommonNotifyEnterView",
                @"IESLiveMessageInteractionUserEnterView",
                @"IESLiveConsumeUserEnterView",
            ],
            DKLRKeyHideGiftEffect: @[
                @"IESLiveVideoGiftMetalView",
                @"IESLiveMultiVideoGiftMetalView",
            ],
            DKLRKeyHideDiggAnimation: @[
                @"IESLiveDiggOwnAnimationView",
                @"IESLiveDiggSpiltAnimationView",
            ],
            DKLRKeyHidePublicScreen: @[
                @"IESLivePublicScreenView",
                @"IESLiveLandscapePublicScreenView",
                @"IESLiveLittlePublicScreenView",
                @"IESLiveMessageFeaturedPublicScreenView",
                @"IESLiveChatChannelScreen",
                @"IESLiveSquarePublicScreen",
            ],
            DKLRKeyHideDanmaku: @[
                @"IESLiveDanmakuBaseView",
                @"IESLiveCarnivalDanmakuView",
                @"IESLiveDanmakuBusinessView",
                @"IESLiveDanmakuGiftView",
                @"IESLiveDanmakuNormalView",
                @"IESLiveDanmakuNotifyEffectView",
                @"IESLiveDanmakuSupremeView",
                @"IESLiveDanmakuVariousView",
            ],
            DKLRKeyHideBottomBar: @[
                @"IESLiveToolbar",
                @"IESLiveCommentEntryBaseView",
                @"IESLiveCommentEntryView",
                @"IESLiveCommentEntryByteCastView",
                @"IESLiveCommentEntryFastChatView",
                @"IESLiveCommentEntryFixedChatView",
                @"IESLiveCommentEntryMessageChannelView",
                @"IESLiveCommentEntrySideStyleView",
                @"IESLiveCommentEntrySquareView",
                @"IESLiveCommentEntryVSLandscapeView",
                @"IESLiveCommentEntryDanmakuEntranceView",
            ],
            DKLRKeyHideAnchorInfo: @[
                @"IESLiveRoomProfileInfoView",
                @"IESLiveECRoomProfileInfoView",
                @"IESLiveLifeRoomProfileInfoView",
            ],
            DKLRKeyHideRankEntrance: @[
                @"_TtC18IESLiveRevenueImpl34IESLiveDynamicRankListEntranceView",
                @"IESLiveMatrixEntranceView",
            ],
            DKLRKeyHideWelfareEntrance: @[
                @"IESLiveShortTouchActionView",
                @"IESLiveLotteryAnimationViewNew",
                @"IESLiveConfigurableShortTouchEntranceView",
                @"IESLiveRedEnvelopeLynxBaseView",
                @"IESLiveRedEnvelopeAniLynxView",
            ],
            DKLRKeyHideKTVSong: @[
                @"IESLiveKTVSongIndicatorView",
            ],
            DKLRKeyHideGoods: @[
                @"IESECLivePluginLayoutView",
                @"IESECLiveCardSizeComponent",
                @"IESECLiveGoodsCardView",
                @"IESLiveBottomRightCardView",
                @"IESLiveGameCPExplainCardContainerImpl",
                @"IESLiveActivityBannnerView",
            ],
            DKLRKeyHideHotMessage: @[
                @"IESLiveHotMessageView",
            ],
            DKLRKeyHideSticker: @[
                @"IESLiveStickerView",
                @"IESLivePreAnnouncementPanelViewNew",
            ],
            DKLRKeyHideGiftChallenge: @[
                @"IESLiveGroupLiveComponentView",
            ],
            DKLRKeyHideEnterEffect: @[
                @"_TtC18IESLiveRevenueImpl32IESLiveSwiftDynamicUserEnterView",
                @"_TtC18IESLiveRevenueImpl35IESLiveSwiftVideoLayerUserEnterView",
            ],
            DKLRKeyHideCellularAlert: @[
                @"AWELiveFlowAlertView",
            ],
            DKLRKeyHideLivePlayground: @[
                @"IESLiveFeedDrawerEntranceView",
            ],
            DKLRKeyHideLiveDiscovery: @[
                @"AWEFeedLiveTabRevisitControlView",
            ],
            DKLRKeyHideEnterLiveTip: @[
                @"AWELiveFeedStatusLabel",
                @"AWELivePrestreamGuideView",
            ],
        };
    });
    return targets;
}

// 已解析的目标类 -> 开关（指针人格 NSMapTable，类晚加载时补装刷新）。
static NSMapTable<Class, NSString *> *DKLRClassKeys(void) {
    static NSMapTable<Class, NSString *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMapTable mapTableWithKeyOptions:
                   NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                   valueOptions:NSPointerFunctionsStrongMemory];
    });
    return map;
}

static NSString *DKLRKeyForObject(id object) {
    NSMapTable<Class, NSString *> *map = DKLRClassKeys();
    @synchronized (map) {
        for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
            NSString *key = [map objectForKey:cls];
            if (key) return key;
        }
    }
    return nil;
}

#pragma mark - 隐藏应用 / 恢复

static char kDKLRHiddenByUsKey;

static void DKLRApplyKeyToView(UIView *view, NSString *key) {
    if (![view isKindOfClass:UIView.class] || !key) return;
    BOOL marked = objc_getAssociatedObject(view, &kDKLRHiddenByUsKey) != nil;
    if (DKPrefBool(key)) {
        // 只藏当前可见的并打标记；抖音自己藏着的不打标记，避免误恢复。
        if (!view.hidden) {
            view.hidden = YES;
            objc_setAssociatedObject(view, &kDKLRHiddenByUsKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (marked) {
        objc_setAssociatedObject(view, &kDKLRHiddenByUsKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = NO;
    }
}

// 房间按钮组：IESLiveButton（含 HTSLiveButton）按 accessibilityLabel
// 判定归属开关；关闭按钮另认直属 HTSLive4LayerContainerView（DYYY 同款）。
static NSString *DKLRButtonKeyForView(UIView *view) {
    // 类可能晚于首次调用才加载：查不到不缓存 nil，每次重试，
    // 查到后才固定下来（dispatch_once 会把 nil 永久缓存住）。
    static Class buttonClass;
    if (!buttonClass) buttonClass = NSClassFromString(@"IESLiveButton");
    if (!buttonClass || ![view isKindOfClass:buttonClass]) return nil;
    NSString *label = view.accessibilityLabel;
    if ([label isEqualToString:@"退出清屏"]) return DKLRKeyHideClearButton;
    if ([label isEqualToString:@"投屏"]) return DKLRKeyHideMirrorButton;
    if ([label isEqualToString:@"横屏"]) return DKLRKeyHideFullscreenButton;
    if ([label isEqualToString:@"关闭"] || [label isEqualToString:@"退出直播"])
        return DKLRKeyHideCloseButton;
    Class layerClass = NSClassFromString(@"HTSLive4LayerContainerView");
    if (layerClass && [view.superview isKindOfClass:layerClass])
        return DKLRKeyHideCloseButton;
    return nil;
}

static void DKLRApplyToView(UIView *view) {
    if (![view isKindOfClass:UIView.class]) return;
    NSString *key = DKLRKeyForObject(view) ?: DKLRButtonKeyForView(view);
    if (key) DKLRApplyKeyToView(view, key);
}

// 本组开关是否全关（类名表开关 + 房间按钮组开关）。
static BOOL DKLRAllSwitchesOff(void) {
    for (NSString *key in DKLRTargets()) {
        if (DKPrefBool(key)) return NO;
    }
    return !DKPrefBool(DKLRKeyHideClearButton) &&
           !DKPrefBool(DKLRKeyHideMirrorButton) &&
           !DKPrefBool(DKLRKeyHideFullscreenButton) &&
           !DKPrefBool(DKLRKeyHideCloseButton);
}

// 扫窗口视图树立即应用/恢复（开关变更、回前台时）。
static void DKLRSweep(void) {
    NSMutableArray<UIView *> *stack = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            [stack addObject:window];
        }
    }
    NSUInteger budget = 30000; // 防御上限，正常视图树远小于此
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        DKLRApplyToView(view);
        [stack addObjectsFromArray:view.subviews];
    }
}

#pragma mark - 防御式 swizzle（原 IMP 注册表，按触发点分表）

static NSMapTable<Class, NSValue *> *DKLROriginalsLayout(void) {
    static NSMapTable<Class, NSValue *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMapTable mapTableWithKeyOptions:
                   NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                   valueOptions:NSPointerFunctionsStrongMemory];
    });
    return map;
}

static NSMapTable<Class, NSValue *> *DKLROriginalsWindow(void) {
    static NSMapTable<Class, NSValue *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMapTable mapTableWithKeyOptions:
                   NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                   valueOptions:NSPointerFunctionsStrongMemory];
    });
    return map;
}

static IMP DKLROriginalFor(NSMapTable<Class, NSValue *> *map, id object) {
    @synchronized (map) {
        for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
            NSValue *value = [map objectForKey:cls];
            if (value) return (IMP)value.pointerValue;
        }
    }
    return NULL;
}

// 签名归一：去偏移数字与限定符、去 @"ClassName" 的类名部分。
static void DKLRNormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
    NSUInteger length = 0;
    for (const char *p = encoding; *p && length < capacity - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') {
            while (*++p && *p != '"') {}
            continue;
        }
        out[length++] = ch;
    }
    out[length] = '\0';
}

static BOOL DKLRMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKLRNormalizeEncoding(encoding, normalized, sizeof(normalized));
    return strcmp(normalized, expected) == 0;
}

// 安装 hook：先 class_addMethod 防改到父类（目标类无自有实现时在该
// 子类上加覆盖，原 IMP 为继承实现），失败（本类已有实现）才
// method_setImplementation。幂等；类未加载/方法不存在/签名不符返回
// NO，由补装机制后续重试。失败日志每键只打一次。
static BOOL DKLRHook(NSMapTable<Class, NSValue *> *originals, NSString *className,
                     NSString *selectorName, IMP replacement) {
    Class cls = NSClassFromString(className);
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls || !selector || !replacement) return NO;
    @synchronized (originals) {
        if ([originals objectForKey:cls]) return YES;
        Method method = class_getInstanceMethod(cls, selector);
        if (!DKLRMethodMatches(method, "v@:")) {
            static NSMutableSet<NSString *> *logged;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
            NSString *key = [NSString stringWithFormat:@"%@.%@", className, selectorName];
            if (![logged containsObject:key]) {
                [logged addObject:key];
                NSLog(@"[DYKiller LiveClean] hook 跳过（类未加载/方法不存在/签名不符）: %@ 期望 v@: 实际 %s",
                      key, method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) return YES;
        [originals setObject:[NSValue valueWithPointer:(void *)previous] forKey:cls];
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
        }
        return YES;
    }
}

#pragma mark - Hook 函数

static void DKLRLayoutHook(id owner, SEL selector) {
    IMP original = DKLROriginalFor(DKLROriginalsLayout(), owner);
    if (original) ((void (*)(id, SEL))original)(owner, selector);
    DKLRApplyToView(owner);
}

static void DKLRWindowHook(id owner, SEL selector) {
    IMP original = DKLROriginalFor(DKLROriginalsWindow(), owner);
    if (original) ((void (*)(id, SEL))original)(owner, selector);
    DKLRApplyToView(owner);
}

// 房间按钮组专用 originals 表（不进类名表，免得所有 IESLiveButton
// 被映射到同一个开关）。
static NSMapTable<Class, NSValue *> *DKLROriginalsButton(void) {
    static NSMapTable<Class, NSValue *> *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = [NSMapTable mapTableWithKeyOptions:
                   NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                   valueOptions:NSPointerFunctionsStrongMemory];
    });
    return map;
}

static void DKLRButtonLayoutHook(id owner, SEL selector) {
    IMP original = DKLROriginalFor(DKLROriginalsButton(), owner);
    if (original) ((void (*)(id, SEL))original)(owner, selector);
    NSString *key = DKLRButtonKeyForView(owner);
    if (key) DKLRApplyKeyToView(owner, key);
}

#pragma mark - 安装与开关变更

static void DKLRInstall(void) {
    NSDictionary<NSString *, NSArray<NSString *> *> *targets = DKLRTargets();
    NSMapTable<Class, NSString *> *classKeys = DKLRClassKeys();
    for (NSString *key in targets) {
        for (NSString *className in targets[key]) {
            Class cls = NSClassFromString(className);
            if (cls) {
                @synchronized (classKeys) {
                    if (![classKeys objectForKey:cls]) {
                        [classKeys setObject:key forKey:cls];
                    }
                }
            }
            DKLRHook(DKLROriginalsLayout(), className, @"layoutSubviews",
                     (IMP)DKLRLayoutHook);
            DKLRHook(DKLROriginalsWindow(), className, @"didMoveToWindow",
                     (IMP)DKLRWindowHook);
        }
    }
    DKLRHook(DKLROriginalsButton(), @"IESLiveButton", @"layoutSubviews",
             (IMP)DKLRButtonLayoutHook);
    DKLRHook(DKLROriginalsButton(), @"HTSLiveButton", @"layoutSubviews",
             (IMP)DKLRButtonLayoutHook);
}

// 本组开关上次读到的值；NSUserDefaults 变化时确有改变才扫树，
// 避免抖音频繁写 defaults 时反复扫。
static NSMutableDictionary<NSString *, NSNumber *> *DKLRLastValues(void) {
    static NSMutableDictionary<NSString *, NSNumber *> *values;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ values = [NSMutableDictionary dictionary]; });
    return values;
}

static BOOL DKLRRefreshLastValues(void) {
    NSMutableDictionary<NSString *, NSNumber *> *last = DKLRLastValues();
    BOOL changed = NO;
    @synchronized (last) {
        NSMutableArray<NSString *> *keys =
            [DKLRTargets().allKeys mutableCopy];
        [keys addObjectsFromArray:@[DKLRKeyHideClearButton,
                                    DKLRKeyHideMirrorButton,
                                    DKLRKeyHideFullscreenButton,
                                    DKLRKeyHideCloseButton]];
        for (NSString *key in keys) {
            NSNumber *value = @(DKPrefBool(key));
            if (![last[key] isEqualToNumber:value]) {
                last[key] = value;
                changed = YES;
            }
        }
    }
    return changed;
}

__attribute__((constructor)) static void DKLRConstructor(void) {
    DKLRInstall();
    DKLRRefreshLastValues();
    // 目标类可能在 constructor 时还没加载（懒加载 framework）；
    // 新 bundle 加载或 App 回前台时补装（DKLRHook 幂等），回前台
    // 顺带扫树应用/恢复。开关变更时扫树立即生效。
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter
            addObserverForName:NSBundleDidLoadNotification object:nil queue:nil
                    usingBlock:^(__unused NSNotification *note) {
                        dispatch_async(dispatch_get_main_queue(), ^{ DKLRInstall(); });
                    }];
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:nil
                    usingBlock:^(__unused NSNotification *note) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            DKLRInstall();
                            DKLRRefreshLastValues();
                            // 全关时前台不清扫整棵视图树（关开关的恢复
                            // 走下面的 defaults 变化清扫，不受此影响）。
                            if (!DKLRAllSwitchesOff()) DKLRSweep();
                        });
                    }];
        [NSNotificationCenter.defaultCenter
            addObserverForName:NSUserDefaultsDidChangeNotification
                        object:NSUserDefaults.standardUserDefaults queue:nil
                    usingBlock:^(__unused NSNotification *note) {
                        if (DKLRRefreshLastValues()) {
                            dispatch_async(dispatch_get_main_queue(), ^{ DKLRSweep(); });
                        }
                    }];
    });
}
