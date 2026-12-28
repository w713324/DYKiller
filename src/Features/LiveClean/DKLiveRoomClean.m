// DKLiveRoomClean.m — 直播间内隐藏功能组（基线抖音 41.7.0）
// 版本日期: 2026-12-28 17:03:21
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
// 未做（定位不准，宁缺毋滥）：
//   - 礼物飘屏横幅：见上 2)，无展示视图类证据。
//   - 右下角购物/小黄车：IESLiveECRoomCart 是 MTLModel 数据模型，
//     入口疑似 IESLiveToolbar 的 slot item，无独立视图类证据；
//     隐藏底部互动栏（第 6 项）会连带藏掉工具栏内的入口。
//   - 福袋/红包悬浮入口：转储里只有 IESLiveWelfareToolbarView
//     （工具栏福利图标动画视图，证据弱）与大量 IM 红包类，
//     无直播间悬浮入口视图类证据。
//   - 人气榜入口：只有电商/本地生活的
//     IESLiveECDynamicRankListEntranceView /
//     IESLiveLifeDynamicRankListEntranceView，通用房间人气榜入口
//     未定位到，不单独做。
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

static void DKLRApplyToView(UIView *view) {
    if (![view isKindOfClass:UIView.class]) return;
    NSString *key = DKLRKeyForObject(view);
    if (!key) return;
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
        for (NSString *key in DKLRTargets()) {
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
                            DKLRSweep();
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
