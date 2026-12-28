// DKLiveQuality.m — 默认直播画质（基线抖音 41.7.0）。
// 版本日期: 2026-12-28 18:05:00
//
// 单选 DYKillerLiveQuality（下标，默认 0=自动不干预）：
//   0 自动 / 1 最高可用 / 2 原画 / 3 蓝光帧彩 / 4 蓝光 / 5 超清 /
//   6 高清 / 7 标清。指定档不存在时向低档回退。
// 接口借鉴社区同类插件：HTSLiveStreamQualityFragment
// setupStreamQuality: 后读 streamQualityArray / getQualities、按画质名
// 排序、setResolutionWithIndex:isManual:beginChange:completion: 切换；
// 本文件为独立重写。真实人数原地显示在 LiveInfo，不在此重复 hook。

#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>

static NSArray<NSString *> *DKLQQualityRank(void) {
    static NSArray<NSString *> *rank;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ rank = @[@"原画", @"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清"]; });
    return rank;
}

static void (*DKLQOrigSetupStreamQuality)(id, SEL, id);

static void DKLQApplyDefaultQuality(id fragment) {
    NSInteger choice = DKPrefInteger(@"DYKillerLiveQuality");
    if (choice <= 0) return; // 自动：不干预
    NSArray *qualities = DKLARead(fragment, @"streamQualityArray");
    if (![qualities isKindOfClass:NSArray.class] || !qualities.count) {
        SEL getQualities = NSSelectorFromString(@"getQualities");
        if ([fragment respondsToSelector:getQualities] &&
            DKLASignatureMatches(class_getInstanceMethod(object_getClass(fragment), getQualities), "@@:"))
            qualities = ((id (*)(id, SEL))objc_msgSend)(fragment, getQualities);
    }
    if (![qualities isKindOfClass:NSArray.class] || !qualities.count) return;

    NSArray<NSString *> *rank = DKLQQualityRank();
    NSMutableDictionary<NSString *, NSNumber *> *indexByName = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber *> *ranksInOrder = [NSMutableArray array];
    for (NSUInteger i = 0; i < qualities.count; i++) {
        NSString *name = DKLAIdentifier(DKLARead(qualities[i], @"name"));
        if (!name.length) continue;
        if (!indexByName[name]) indexByName[name] = @(i);
        NSUInteger position = [rank indexOfObject:name];
        if (position != NSNotFound) [ranksInOrder addObject:@(position)];
    }
    if (!indexByName.count) return;

    // setResolutionWithIndex: 下标按「高 -> 低」计；数组本身低 -> 高时镜像换算。
    BOOL ascending = ranksInOrder.count > 1;
    for (NSUInteger i = 1; i < ranksInOrder.count; i++)
        if (ranksInOrder[i].integerValue < ranksInOrder[i - 1].integerValue) ascending = NO;
    NSInteger (^convertIndex)(NSInteger) = ^NSInteger(NSInteger index) {
        return ascending ? (NSInteger)qualities.count - 1 - index : index;
    };

    // choice 1=最高可用；2..7 对应 rank[choice-2]，缺档向低回退。
    NSUInteger start = choice == 1 ? 0 : MIN((NSUInteger)(choice - 2), rank.count - 1);
    NSString *target = nil;
    for (NSUInteger i = start; i < rank.count && !target; i++)
        if (indexByName[rank[i]]) target = rank[i];
    if (!target) return;

    SEL setResolution = NSSelectorFromString(@"setResolutionWithIndex:isManual:beginChange:completion:");
    if (![fragment respondsToSelector:setResolution] ||
        !DKLASignatureMatches(class_getInstanceMethod(object_getClass(fragment), setResolution), "v@:qB@?@?")) {
        DKLALog(@"画质: setResolutionWithIndex 签名不符，跳过");
        return;
    }
    NSInteger index = convertIndex(indexByName[target].integerValue);
    DKLALog(@"画质: 默认切 %@（下标 %ld）", target, (long)index);
    ((void (*)(id, SEL, NSInteger, BOOL, id, id))objc_msgSend)(
        fragment, setResolution, index, YES, nil, nil);
}

static void DKLQSetupStreamQualityHook(id fragment, SEL selector, id argument) {
    DKLQOrigSetupStreamQuality(fragment, selector, argument);
    DKLQApplyDefaultQuality(fragment);
}

static void DKLQInstall(void) {
    DKLAHookChecked(NSClassFromString(@"HTSLiveStreamQualityFragment"),
                    NSSelectorFromString(@"setupStreamQuality:"),
                    (IMP)DKLQSetupStreamQualityHook,
                    (IMP *)&DKLQOrigSetupStreamQuality, "v@:@");
}

__attribute__((constructor)) static void DKLQConstructor(void) {
    DKLQInstall();
    DKLARetryInstallOnLoad(^{ DKLQInstall(); });
}
