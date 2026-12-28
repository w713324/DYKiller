// DKSidebarNearbyClean.m — 左侧边栏隐藏「常用小程序」+ 同城隐藏「团购」入口（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:15:44
//
// 研究结论（audit-41.7/classes.json，135314 类，下列类/selector 逐一核实存在）：
//
// 1) 常用小程序：左侧边栏是模块化 presenter 架构（AWELeftSideBarManager +
//    AWELeftSideBarBasePresenter 子类）。「常用/最近使用小程序」分区对应
//    AWELeftSideBarRecentVisitAppPresenter（容器
//    AWELeftSideBarRecentVisitAppContainerView，含 header + 小程序格子 +
//    底部 MicroAppBanner；数据 AWELeftSideBarDynamicDataAppModel /
//    AWELeftSideBarDynamicItemAppDataModel，字段 appName/microAppExtra）。
//    它自带三道门：needLoadPresenter（是否加载该模块）、moduleCanShow
//    （模块是否可显示）、cellViewHeight/calculateHeight（分区高度）。
//    开关开时三道门一律关死：模块不加载、不显示、高度为 0，
//    属数据源/模块层移除，不留空位；不碰 RecentVisitUser（常用联系人）。
//
// 2) 同城团购：转储里没有单一「团购入口」类，团购（Groupon）在同城页有
//    两条可能的入口形态，均为服务端下发的数据数组，标题/标识在模型字段里：
//    a) 金刚区入口（transformerTabs）：AWENearbySettingsResponse /
//       AWENearbySettingsManager / AWENearbyStore / AWENearbyMultiTabStore
//       的 transformerTabs，元素 AWENearbyTransformerTab
//       （title/schema/type/cardId/eventName）；显示层
//       AWENearbyTransformersViewController -updateWithTransformers:、
//       AWENearbyTransformersViewModel -setTransformers:。
//    b) 同城二级 tab（secondTab）：AWENearbyMultiFeedManager
//       curSecondTabs/secondTabDic、AWENearbySettingsManager
//       curSecondTabData、AWENearbyMultiTabStore / AWENearbySettingsManager
//       -updateCurSecondTabData:、AWENearbyMultiTabTopView /
//       AWENearbyMultiFeedSkyLightCapsuleView -updateSecondTabInfo:；
//       元素 AWENearbySecondTabInfo（tabName/tabId）或
//       AWENearbySecondaryTabSetting（data/group/cityCode，data 为数组）。
//       AWENearbyModuleService isGrouponInSecondTab 佐证团购可作二级 tab。
//    c) 顶部工具入口：AWENearbyC2HeaderToolEntranceResponse toolData，
//       元素 AWENearbyC2HeaderToolItemModel（title/showName）。
//    三条都在数据层过滤：setter 入参、getter 返回值中，标题精确为「团购」
//    或标识字段（schema/type/cardId/eventName/tabId）含 groupon 的元素移除，
//    其余原样透传；不匹配时返回原对象（不复制、不改序）。哪条形态是当前
//    账号实际下发的，哪条生效；其余 hook 无副作用。团购页内部的分类
//    segment（AWENearbyGrouponSegment*）不是入口，不碰。
//
// 写法：纯 .m 防御式 swizzle（DKSN 前缀）。转储无类型编码，安装时按期望
// 签名校验（B 兼容 BOOL 的 B/c 编码），类未加载/方法不存在/签名不符跳过
// 并在 bundle 加载、回前台时补装。开关默认关，关时全部走原实现。
// 纯本地：不联网、不上报、不采集 UDID。无液态玻璃 / iOS 26 API。
//
// 开关（设置集成方负责注册，本文件只读）：
//   DYKillerSideBarHideMiniPrograms  左边侧边栏隐藏常用小程序
//   DYKillerNearbyHideGroupBuy       同城页面隐藏团购入口
// 生效时机：侧边栏模块在侧边栏数据组装时判定、同城入口在设置数据下发/
// 读取时判定；开关变更后重新打开侧边栏 / 重新进入同城页（或下拉刷新）
// 最稳。setter 过滤是破坏性的：关掉开关后已过滤掉的团购入口要等同城
// 设置数据重新下发（重进/刷新）才回来。

#import "DKUtils.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <string.h>

static NSString *const DKSNKeySideBarHideMiniPrograms = @"DYKillerSideBarHideMiniPrograms";
static NSString *const DKSNKeyNearbyHideGroupBuy      = @"DYKillerNearbyHideGroupBuy";

static BOOL DKSNSideBarEnabled(void) { return DKPrefBool(DKSNKeySideBarHideMiniPrograms); }
static BOOL DKSNNearbyEnabled(void)  { return DKPrefBool(DKSNKeyNearbyHideGroupBuy); }

#pragma mark - 动态读字段

// 字典直取；对象确认有 getter 才 valueForKey，异常吞掉返回 nil。
static id DKSNRead(id object, NSString *key) {
    if (!object || object == NSNull.null || !key.length) return nil;
    if ([object isKindOfClass:NSDictionary.class]) {
        id value = ((NSDictionary *)object)[key];
        return value == NSNull.null ? nil : value;
    }
    if (![object respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        id result = [object valueForKey:key];
        return result == NSNull.null ? nil : result;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *DKSNString(id object, NSString *key) {
    id value = DKSNRead(object, key);
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

#pragma mark - 团购入口识别与过滤

// 标题字段精确为「团购」，或标识字段含 groupon，即认定为团购入口。
// 只认精确标题，避免误伤「团购订单」一类功能入口。
static BOOL DKSNIsGroupBuyItem(id item) {
    if (!item || item == NSNull.null) return NO;
    if ([item isKindOfClass:NSString.class]) {
        NSString *text = [(NSString *)item stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return [text isEqualToString:@"团购"] ||
               [text rangeOfString:@"groupon" options:NSCaseInsensitiveSearch].location != NSNotFound;
    }
    for (NSString *key in @[ @"tabName", @"title", @"showName", @"name", @"tabTitle" ]) {
        NSString *title = DKSNString(item, key);
        if (!title) continue;
        NSString *trimmed = [title stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([trimmed isEqualToString:@"团购"]) return YES;
    }
    for (NSString *key in @[ @"tabId", @"tabID", @"schema", @"type", @"cardId", @"eventName" ]) {
        NSString *identifier = DKSNString(item, key);
        if (identifier &&
            [identifier rangeOfString:@"groupon" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

// 过滤任意形态的下发数据：
// - NSArray：移除团购元素；无移除返回原数组。
// - NSDictionary：移除 key/value 认定为团购的条目，并递归过滤数组型 value；
//   无变化返回原字典。
// - 模型对象（如 AWENearbySecondaryTabSetting）：其 data 数组就地过滤后
//   经 setData: 写回，返回原对象；没有 data 数组则原样返回。
static id DKSNFilteredValue(id value) {
    if ([value isKindOfClass:NSArray.class]) {
        NSArray *array = value;
        NSMutableArray *kept = nil;
        for (NSUInteger i = 0; i < array.count; i++) {
            id item = array[i];
            id filteredItem = [item isKindOfClass:NSArray.class] ||
                              [item isKindOfClass:NSDictionary.class]
                                  ? DKSNFilteredValue(item) : item;
            if (DKSNIsGroupBuyItem(item)) {
                if (!kept) kept = [array subarrayWithRange:NSMakeRange(0, i)].mutableCopy;
                continue;
            }
            if (kept) [kept addObject:filteredItem ?: item];
            else if (filteredItem != item) {
                kept = [array subarrayWithRange:NSMakeRange(0, i)].mutableCopy;
                [kept addObject:filteredItem ?: item];
            }
        }
        return kept ?: value;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dictionary = value;
        NSMutableDictionary *kept = nil;
        for (id key in dictionary) {
            id item = dictionary[key];
            if (DKSNIsGroupBuyItem(key) || DKSNIsGroupBuyItem(item)) {
                if (!kept) kept = dictionary.mutableCopy;
                [kept removeObjectForKey:key];
                continue;
            }
            if ([item isKindOfClass:NSArray.class] || [item isKindOfClass:NSDictionary.class]) {
                id filteredItem = DKSNFilteredValue(item);
                if (filteredItem != item) {
                    if (!kept) kept = dictionary.mutableCopy;
                    kept[key] = filteredItem;
                }
            }
        }
        return kept ?: value;
    }
    if (value && value != NSNull.null) {
        id data = DKSNRead(value, @"data");
        if ([data isKindOfClass:NSArray.class] &&
            [value respondsToSelector:@selector(setData:)]) {
            id filteredData = DKSNFilteredValue(data);
            if (filteredData != data) {
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(value, @selector(setData:), filteredData);
                } @catch (__unused NSException *exception) {
                }
            }
        }
    }
    return value;
}

#pragma mark - 防御式 swizzle（原 IMP 注册表）

// key = "类名.selector"，value = 原 IMP。hook 函数按 self 的类层级向上查。
static NSMutableDictionary<NSString *, NSValue *> *DKSNOriginals(void) {
    static NSMutableDictionary<NSString *, NSValue *> *originals;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ originals = [NSMutableDictionary dictionary]; });
    return originals;
}

static IMP DKSNOriginalFor(id object, SEL selector) {
    NSMutableDictionary *originals = DKSNOriginals();
    @synchronized (originals) {
        for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
            NSString *key = [NSString stringWithFormat:@"%s.%s",
                             class_getName(cls), sel_getName(selector)];
            NSValue *value = originals[key];
            if (value) return (IMP)value.pointerValue;
        }
    }
    return NULL;
}

// 签名归一：去偏移数字与限定符、去 @"ClassName" 的类名部分。
static void DKSNNormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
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

// 与期望形态比较；期望 'B' 兼容 BOOL 的 B/c 两种编码。
static BOOL DKSNMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKSNNormalizeEncoding(encoding, normalized, sizeof(normalized));
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char actual = normalized[i], want = expected[i];
        if (actual == want) continue;
        if (want == 'B' && (actual == 'B' || actual == 'c')) continue;
        return NO;
    }
    return YES;
}

// 安装 hook：先 class_addMethod 防改到父类，失败（本类已有实现）才
// method_setImplementation。幂等；类未加载/方法不存在/签名不符返回 NO，
// 由补装机制后续重试。失败日志每键只打一次。
static BOOL DKSNHook(NSString *className, NSString *selectorName, IMP replacement,
                     const char *signature) {
    Class cls = NSClassFromString(className);
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls || !selector || !replacement) return NO;
    NSMutableDictionary *originals = DKSNOriginals();
    @synchronized (originals) {
        NSString *key = [NSString stringWithFormat:@"%@.%@", className, selectorName];
        if (originals[key]) return YES;
        Method method = class_getInstanceMethod(cls, selector);
        if (!DKSNMethodMatches(method, signature)) {
            static NSMutableSet<NSString *> *logged;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
            if (![logged containsObject:key]) {
                [logged addObject:key];
                NSLog(@"[DYKiller SidebarNearby] hook 跳过（类未加载/方法不存在/签名不符）: %@ 期望 %s 实际 %s",
                      key, signature ?: "?",
                      method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) return YES;
        originals[key] = [NSValue valueWithPointer:(void *)previous];
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
        }
        return YES;
    }
}

#pragma mark - Hook 函数（按形态复用，原 IMP 查注册表）

// 侧边栏 BOOL 门：needLoadPresenter / moduleCanShow
static BOOL DKSNSideBarGateHook(id owner, SEL selector) {
    if (DKSNSideBarEnabled()) return NO;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((BOOL (*)(id, SEL))original)(owner, selector) : NO;
}

// 侧边栏高度门：cellViewHeight / calculateHeight（CGFloat，arm64 为 double）
static CGFloat DKSNSideBarHeightHook(id owner, SEL selector) {
    if (DKSNSideBarEnabled()) return 0;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((CGFloat (*)(id, SEL))original)(owner, selector) : 0;
}

// 同城数据 getter：返回前过滤团购入口
static id DKSNNearbyGetterHook(id owner, SEL selector) {
    IMP original = DKSNOriginalFor(owner, selector);
    id value = original ? ((id (*)(id, SEL))original)(owner, selector) : nil;
    return DKSNNearbyEnabled() ? DKSNFilteredValue(value) : value;
}

// 同城数据 setter / update 入口：入参先过滤再走原实现
static void DKSNNearbySetterHook(id owner, SEL selector, id value) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return;
    id filtered = DKSNNearbyEnabled() ? DKSNFilteredValue(value) : value;
    ((void (*)(id, SEL, id))original)(owner, selector, filtered);
}

#pragma mark - 安装

static void DKSNInstall(void) {
    // 1) 常用小程序分区 presenter：不加载、不可显示、高度为 0。
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"needLoadPresenter",
             (IMP)DKSNSideBarGateHook, "B@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"moduleCanShow",
             (IMP)DKSNSideBarGateHook, "B@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"cellViewHeight",
             (IMP)DKSNSideBarHeightHook, "d@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"calculateHeight",
             (IMP)DKSNSideBarHeightHook, "d@:");

    // 2a) 金刚区入口 transformerTabs：设置数据源 setter+getter、显示层 setter。
    DKSNHook(@"AWENearbySettingsManager", @"setTransformerTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsManager", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"defaultTransformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setTransformerTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyStore", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiTabStore", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyTransformersViewController", @"updateWithTransformers:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyTransformersViewModel", @"setTransformers:",
             (IMP)DKSNNearbySetterHook, "v@:@");

    // 2b) 同城二级 tab secondTab：数据源 setter+getter、更新入口。
    DKSNHook(@"AWENearbyMultiFeedManager", @"setCurSecondTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedManager", @"curSecondTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiFeedManager", @"setSecondTabDic:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedManager", @"getCurSecondTabInfoDic",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"setCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsManager", @"curSecondTabData",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"updateCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiTabStore", @"updateCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiTabTopView", @"updateSecondTabInfo:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedSkyLightCapsuleView", @"updateSecondTabInfo:",
             (IMP)DKSNNearbySetterHook, "v@:@");

    // 2c) 顶部工具入口 toolData。
    DKSNHook(@"AWENearbyC2HeaderToolEntranceResponse", @"setToolData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyC2HeaderToolEntranceResponse", @"toolData",
             (IMP)DKSNNearbyGetterHook, "@@:");
}

__attribute__((constructor)) static void DKSNConstructor(void) {
    DKSNInstall();
    // 目标类可能在 constructor 时还没加载（懒加载 framework）；
    // 新 bundle 加载或 App 回前台时补装（DKSNHook 幂等）。
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKSNInstall(); });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                        object:nil queue:nil usingBlock:retry];
    });
}

// classes.json 核实记录（41.7.0，135314 类）：
// AWELeftSideBarRecentVisitAppPresenter -needLoadPresenter ✓ -moduleCanShow ✓
//   -cellViewHeight ✓ -calculateHeight ✓（父类 AWELeftSideBarBasePresenter）
// AWENearbySettingsManager -setTransformerTabs: ✓ -transformerTabs ✓
//   -defaultTransformerTabs ✓ -setCurSecondTabData: ✓ -curSecondTabData ✓
//   -updateCurSecondTabData: ✓
// AWENearbySettingsResponse -setTransformerTabs: ✓ -transformerTabs ✓
// AWENearbyStore -transformerTabs ✓
// AWENearbyMultiTabStore -transformerTabs ✓ -updateCurSecondTabData: ✓
// AWENearbyTransformersViewController -updateWithTransformers: ✓
// AWENearbyTransformersViewModel -setTransformers: ✓
// AWENearbyMultiFeedManager -setCurSecondTabs: ✓ -curSecondTabs ✓
//   -setSecondTabDic: ✓ -getCurSecondTabInfoDic ✓
// AWENearbyMultiTabTopView -updateSecondTabInfo: ✓
// AWENearbyMultiFeedSkyLightCapsuleView -updateSecondTabInfo: ✓
// AWENearbyC2HeaderToolEntranceResponse -setToolData: ✓ -toolData ✓
// 元素模型字段：AWENearbyTransformerTab title/schema/type/cardId/eventName ✓
// AWENearbySecondTabInfo tabName/tabId ✓
// AWENearbySecondaryTabSetting data/group/cityCode ✓
// AWENearbyC2HeaderToolItemModel title/showName ✓
