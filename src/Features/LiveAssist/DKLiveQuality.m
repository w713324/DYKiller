// DKLiveQuality.m — 默认直播画质（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:55:12
//
// 设置：功能增强 → 直播 →「默认直播画质」单选（DKKeyLiveQuality，
// 默认「自动」= 不干预）。进直播间 setupStreamQuality: 完成后，
// 把画质切到选定档；该档不存在时向低档回退（低档也没有时切
// 最低可用档）。
//
// 接口借鉴 DYYY（MIT）「默认直播画质」摸到的组件
// HTSLiveStreamQualityFragment，但切换路径不同——这是本次重写
// 修掉旧版问题的地方：
//   旧版/DYYY 按下标切 setResolutionWithIndex:，下标要对
//   resolutionTitles 计，而画质数组（streamQualityArray /
//   getQualities）与 titles 的顺序并不一致（41.7 反汇编确认：
//   getQualities 返回 live_reversed 后的数组，
//   generateResolutionTitles 另一条路径也做 live_reversed），
//   靠方向探测镜像换算下标很容易切错档。
//   本版改走原生按标题切换的
//   changeResolution:isManual:beginChange:completion:——
//   41.7 反汇编确认其实现是先查 resolutionTitles 是否包含该
//   标题、再自己 indexOfObject: 算下标后调
//   setResolutionWithIndex:。标题对不上时原生直接不切，
//   不存在下标错位切错档的问题。
// isManual=YES 与原生手动选档一致（DYYY 同口径）。
//
// 时序：setupStreamQuality: 时 titles 可能还没齐（异步补齐），
// 立即试一次，未成功（titles 空/目标档未出现）时 0.6s、1.8s
// 各重试一次；成功切过一次就不再干预，用户随后手动改档
// 不会被抢回。切房再次 setupStreamQuality: 时重新应用。
// 类/方法不存在或签名不符只记日志跳过，不崩溃。

#import "DKLiveAssistCore.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 单选选项（下标即存值）：0 自动＝不干预。与 0.7.7.8 短暂存在
// 过的旧版同序（自动/蓝光帧彩/蓝光/超清/高清/标清），末尾补
// 「流畅」，旧存值含义不变。
static NSArray<NSString *> *DKLQOptions(void) {
    return @[ @"自动", @"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清", @"流畅" ];
}

// 画质名高 → 低（不含「自动」）。
static NSArray<NSString *> *DKLQRank(void) {
    return @[ @"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清", @"流畅" ];
}

static NSString *DKLQPreferredName(void) {
    NSInteger index = DKPrefInteger(DKKeyLiveQuality);
    NSArray<NSString *> *options = DKLQOptions();
    if (index <= 0 || index >= (NSInteger)options.count) return nil; // 自动/越界不干预
    return options[(NSUInteger)index];
}

// 已成功应用标记（关联对象）：同一 fragment 本次进房只切一次。
static const void *kDKLQAppliedKey = &kDKLQAppliedKey;

// 安全调无参返回对象的方法（签名先校验），失败返回 nil。
static id DKLQCallObject(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    Method method = target ? class_getInstanceMethod(object_getClass(target), selector) : NULL;
    if (!method || !DKLASignatureMatches(method, "@@:")) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// 在 titles 里找某一档的实际标题：先精确相等，再包含档名
// （服务端标题可能带后缀，如「蓝光1080P」）。找「蓝光」时
// 排除「蓝光帧彩」标题，避免误认高一档。
static NSString *DKLQTitleForRank(NSString *rankName, NSArray<NSString *> *titles) {
    for (NSString *title in titles) {
        if ([title isEqualToString:rankName]) return title;
    }
    for (NSString *title in titles) {
        if (![title containsString:rankName]) continue;
        if ([rankName isEqualToString:@"蓝光"] && [title containsString:@"帧彩"]) continue;
        return title;
    }
    return nil;
}

// 选目标标题：选定档优先，缺档向低回退，低档全缺时取最低可用档。
static NSString *DKLQTargetTitle(NSString *preferred, NSArray<NSString *> *titles) {
    NSArray<NSString *> *rank = DKLQRank();
    NSUInteger start = [rank indexOfObject:preferred];
    if (start == NSNotFound) return DKLQTitleForRank(preferred, titles);
    for (NSUInteger i = start; i < rank.count; i++) {
        NSString *title = DKLQTitleForRank(rank[i], titles);
        if (title) return title;
    }
    for (NSInteger i = (NSInteger)start - 1; i >= 0; i--) {
        NSString *title = DKLQTitleForRank(rank[(NSUInteger)i], titles);
        if (title) return title;
    }
    return nil;
}

// 应用一次。返回 YES 表示已处理完（切了或已是目标档），
// NO 表示 titles 还没齐、值得重试。
static BOOL DKLQApply(id fragment) {
    NSString *preferred = DKLQPreferredName();
    if (!preferred) return YES;
    if (objc_getAssociatedObject(fragment, kDKLQAppliedKey)) return YES;

    id rawTitles = DKLQCallObject(fragment, @"resolutionTitles");
    if (![rawTitles isKindOfClass:NSArray.class]) return NO;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (id title in (NSArray *)rawTitles) {
        if ([title isKindOfClass:NSString.class] && [(NSString *)title length])
            [titles addObject:title];
    }
    if (!titles.count) return NO;

    NSString *target = DKLQTargetTitle(preferred, titles);
    if (!target) {
        DKLALog(@"默认直播画质：可用 %@ 里没有 %@ 附近档位，跳过", titles, preferred);
        return NO;
    }

    // 已是目标档就不用切（currentQualityName/currentTitle 任一命中）。
    for (NSString *getter in @[ @"currentQualityName", @"currentTitle" ]) {
        id current = DKLQCallObject(fragment, getter);
        if ([current isKindOfClass:NSString.class] &&
            ([(NSString *)current isEqualToString:target] ||
             [(NSString *)current containsString:target])) {
            objc_setAssociatedObject(fragment, kDKLQAppliedKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return YES;
        }
    }

    SEL change = NSSelectorFromString(@"changeResolution:isManual:beginChange:completion:");
    Method method = class_getInstanceMethod(object_getClass(fragment), change);
    if (!method || !DKLASignatureMatches(method, "v@:@B@?@?")) {
        DKLALog(@"默认直播画质：changeResolution 签名不符，跳过");
        return YES; // 签名问题重试也没用
    }
    DKLALog(@"默认直播画质：切到 %@（选定 %@，可用 %@）", target, preferred, titles);
    @try {
        ((void (*)(id, SEL, id, BOOL, id, id))objc_msgSend)(
            fragment, change, target, YES, nil, nil);
    } @catch (__unused NSException *exception) {
        return NO;
    }
    objc_setAssociatedObject(fragment, kDKLQAppliedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static void (*DKLQOrigSetupStreamQuality)(id, SEL, id);

static void DKLQSetupStreamQualityHook(id fragment, SEL selector, id argument) {
    DKLQOrigSetupStreamQuality(fragment, selector, argument);
    if (!DKLQPreferredName()) return;
    // 新一房/重新 setup：清掉上次的已应用标记，重新应用。
    objc_setAssociatedObject(fragment, kDKLQAppliedKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (DKLQApply(fragment)) return;
    __weak id weakFragment = fragment;
    for (NSNumber *delay in @[ @0.6, @1.8 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           id strongFragment = weakFragment;
                           if (strongFragment) DKLQApply(strongFragment);
                       });
    }
}

static void DKLQInstall(void) {
    DKLAHookCheckedNamed(@"HTSLiveStreamQualityFragment",
                         NSSelectorFromString(@"setupStreamQuality:"),
                         (IMP)DKLQSetupStreamQualityHook,
                         (IMP *)&DKLQOrigSetupStreamQuality, "v@:@");
}

__attribute__((constructor)) static void DKLiveQualityInit(void) {
    DKSettingsRegister(DKKeyLiveQuality, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyLiveQuality, @"默认直播画质",
                                                 DKLQOptions());
        return DKSettingsWithInfo(item,
            @"进直播间自动切到选定的画质；该直播间没有这一档时切到低一级，"
            @"没有更低时切最低可用档。「自动」为抖音原生逻辑，不干预。"
            @"进房后手动改画质不受影响，下次进房再按此设置切。");
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        DKLQInstall();
        DKLARetryInstallOnLoad(^{ DKLQInstall(); });
        for (NSNumber *delay in @[ @0.5, @2, @5 ]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKLQInstall(); });
        }
    });
}
