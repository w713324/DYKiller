// DKProfilePrivateWorks.m — 个人主页作品页隐藏私密作品（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:22:24
//
// 0.7.7.10 真机截图：作品格子里的私密作品已藏，但作品页顶部还有
// 「私密作品 6 >」入口卡——那不是作品列表元素，是横向 mix 区里的
// 私密入口模型（AWEPostWorkPrivateEntranceController 把私密模型加进
// mixDataManager，AWEProfileMixItemCollectionViewCell 渲染，标题+数量
// +箭头）。DYYY 的藏法是 hook 该 cell、accessibilityLabel==「私密作品」
// 时 hidden（只藏显示、留空位）；本版在此之上加数据层：
// - AWEPrivateMixEntranceManager canShowPrivateEntrance: /
//   shouldShowMixEntranceWithPrivateCount: 开关开时返回 NO；
// - addPrivateModelToMixDataManagerIfNeed:dataSource: 开关开时不插入，
//   rebindPrivateModel 不重绑，loadPrivateLocalCacheDatas 返回空数组；
// - AWEPostWorkHorizontalSectionManager mixDataSource 过滤私密入口
//   模型（用官方 +[AWEPrivateMixEntranceManager isPrivatePostEntrance:]
//   判定），已插入的也剔掉、mix 区可整体收拢不留空位；
// - cell 层按 DYYY 路子兜底：config 后标题/accessibilityLabel 为
//   「私密作品」时 hidden，prepareForReuse 复位防误藏合集。
// 签名均为 41.7.0 AwemeCore 实测编码（见安装表注释）。
//
// 0.7.7.6 真机仍失效的根因（41.7.0 AwemeCore 方法类型编码实测）：
// 手写签名期望串写错两处，DKPPHook 签名门把最关键的两个 hook 静默
// 跳过、从未安装——
// - didFinishRefresh... 实际 v48@0:8@16@24@32@?40，归一化
//   "v@:@@@@?"（4 个对象参数），旧期望 "v@:@@@?" 少一个 @；
// - validAwemesInList: 实际 @24@0:8@16，归一化 "@@:@"，
//   旧期望 "@:@:@" 冒号位置错。
// 于是刷新（主页首屏主路径）与 innerFeed 追加/前插完全没过滤，只剩
// append（加载更多）/setter（缓存）/sync 兜底，首屏私密作品照常显示。
// DYYY/DY778 本地源码无此功能可借（DYYY 只有空状态「私密作品」cell
// 隐藏，DY778 只在分享解析里读 status.isPrivate）；它们用 Logos %hook
// 无签名门，不会这样静默失效。本版签名串全部按二进制实测编码填写，
// 并让签名门支持 "|" 多候选（如 BOOL 的 B/c 两种编码）。
// 另外自己主页判定有个字段名 bug：AWEUserModel 的 sec ID 属性是
// secUserID（类转储核实），旧版只读 secUID/secUid 恒为 nil，控制器
// 只带 secUserID 时 ID 裁决只能靠 isCurrentUser 标志、时序不对就
// 跳过过滤。本版补读 secUserID，并用 AWEUserService
// isCurrentLoginUserWithID: 复核。渲染层再加 renderWithContext: 与
// endRefreshingWithMore:list:... 两个入口兜底（过滤 dataManager /
// list 参数），覆盖 sync 未被调用或调用时机晚于首屏渲染的路径。
//
// 开关：DYKillerProfileHidePrivateWorks（DKPrefBool 读取，默认关，设置项
// 已在 DKEnhanceSettings / DKSettingsLayout 注册）。开时自己主页「作品」
// 列表里仅自己可见作品不显示；关时原样。
//
// 0.7.7.5 真机没用的根因（41.7.0 AwemeCore 反汇编核实）：
// 旧版只 hook setDataSource:/setFilteredDataSource:，但主页作品列表的
// 真实写入根本不走 setter——
// - 刷新 didFinishRefreshWithResponse:processedAwemes:error:completion:
//   对现有 NSMutableArray dataSource 先 removeAllObjects，再
//   addObjectsFromArray:processedAwemes，原地改数组；
// - 加载更多 didFinishLoadMore... 经 appendAwemes:toDataSource:detail:，
//   本体就是 [toDataSource addObjectsFromArray:awemes]；
// - innerFeed 追加/前插经 validAwemesInList: 取有效列表后原地
//   addObjectsFromArray:/insertObjects:atIndexes:；
// - 只有缓存 loadCachedPostWorksIfNeed:withCompleted: 的完成块里调
//   setDataSource:，随后一次刷新就把未过滤数据原地写回。
// 另外旧版过滤后返回不可变 copy，而宿主会对 dataSource 调
// removeAllObjects/addObjectsFromArray:，缓存里有私密作品时有崩溃风险。
//
// 现在的过滤点（全部在数据进入/同步渲染之前，无空位、不藏 cell）：
// 1. didFinishRefresh...：过滤 processedAwemes 参数副本再交原实现；
// 2. appendAwemes:toDataSource:detail:：过滤待追加数组；
// 3. validAwemesInList:：过滤返回值（覆盖 append/prependValidAwemes）；
// 4. AWEPostWorkAwemeSectionViewModel syncDataSourceWithCheckRender:：
//    原实现读 dataManager.dataSource 做 updateByModels 前，先原地剔除
//    私密作品（覆盖缓存下发、开关后重进主页 fetch 同步等路径）；
// 5. setDataSource:/setFilteredDataSource: 保留兜底，返回 NSMutableArray。
// 分页游标（maxCursor/minCursor）与 loadmoreHasMore 不动，加载更多仍按
// 服务端游标走；作品总数标题来自服务端计数，不变。
//
// 私密判定（反汇编核实）：AWEAwemeModel.status 为 AWEAwemeStatusModel，
// 其 isPrivate 是 BOOL 计算属性：内部枚举==1，即 privacyType==1 且
// partOfVisibleStatus 不在 {1,2}（部分可见）；好友可见枚举为 2/146，
// isFriendVisible 为真、isPrivate 为假。判定以 status.isPrivate 为准，
// isFriendVisible 真时一律保留；isPrivate 读不到时退到
// privacyType/partOfVisibleStatus 同口径复算；status 缺失才退到模型
// secret（NSNumber）兜底。草稿/占位/直播卡等非 AWEAwemeModel 元素保留。
//
// 自己主页判定：控制器须为 AWEProfilePostworkDataController，且必须
// 有身份佐证——userID/secUserID（或嵌套用户对象 ID）与 AWEUserService
// currentLoginUser 对得上、或官方 isCurrentLoginUserWithID: 确认；
// isCurrentUser 可能是过期标记，单独出现不放行。任一同类 ID 明确
// 对不上时一票否决（不因另一 ID 匹配放行），防误伤他人主页。
// sync 路径认 ViewModel 的 ID 裁决作佐证（同受 ID 否决约束）。
//
// 已知限制：
// - 关开关后已被剔除的当前列表不自动恢复，需下拉刷新或重进主页。
// - 某一页全是私密作品时过滤后高度不增长，自动加载更多可能需再滑
//   一下；分页本身不丢（游标未动）。
// - justWatched/locate 详情定位模式（AWEPostworkJustWatchedPipeline）
//   的前插不经上述入口，详情滑动列表里仍可能带私密作品；主页格子
//   列表不受影响。点进详情与格子共用数据源时私密作品同样被跳过。
//
// 纯本地：不联网、不上报、不采集 UDID。符号全 DKPP 前缀防链接冲突。
// 诊断日志节流打印（入口名 + 本次/累计剔除数，不记作品内容）。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#import "DKUtils.h"

static NSString *const DKPPKeyHidePrivateWorks = @"DYKillerProfileHidePrivateWorks";

static BOOL DKPPEnabled(void) { return DKPrefBool(DKPPKeyHidePrivateWorks); }

static void DKPPLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void DKPPLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller ProfilePrivate] %@", message);
}

// 节流诊断：同一入口 10 秒内只打一条，带累计剔除数。
static void DKPPLogThrottled(NSString *entry, NSUInteger removed) {
    static NSMutableDictionary<NSString *, NSNumber *> *lastLogAt;
    static NSUInteger totalRemoved;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lastLogAt = [NSMutableDictionary dictionary]; });
    @synchronized (lastLogAt) {
        totalRemoved += removed;
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        NSNumber *last = lastLogAt[entry];
        if (last && now - last.doubleValue < 10) return;
        lastLogAt[entry] = @(now);
        DKPPLog(@"%@ 剔除私密作品 %lu（累计 %lu）", entry,
                (unsigned long)removed, (unsigned long)totalRemoved);
    }
}

#pragma mark - 动态读字段

// KVC 读字段：先确认有 getter 再 valueForKey，异常吞掉返回 nil。
static id DKPPRead(id object, NSString *key) {
    if (!object || object == NSNull.null || !key.length) return nil;
    if (![object respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        id value = [object valueForKey:key];
        return value == NSNull.null ? nil : value;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// 读 BOOL 字段：NSNumber 真值；读不到返回 NO 并把 *found 置 NO。
static BOOL DKPPReadBool(id object, NSString *key, BOOL *found) {
    id value = DKPPRead(object, key);
    if (found) *found = [value isKindOfClass:NSNumber.class];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

// 读整数字段：读不到返回 NO 并把 *found 置 NO。
static NSInteger DKPPReadInteger(id object, NSString *key, BOOL *found) {
    id value = DKPPRead(object, key);
    if (found) *found = [value isKindOfClass:NSNumber.class];
    return [value isKindOfClass:NSNumber.class] ? [value integerValue] : 0;
}

// 读 ID 字段：NSString 原样、NSNumber 转字符串；空串与 "0" 视为无。
static NSString *DKPPReadID(id object, NSString *key) {
    id value = DKPPRead(object, key);
    NSString *text = nil;
    if ([value isKindOfClass:NSString.class]) text = value;
    else if ([value isKindOfClass:NSNumber.class]) text = [value stringValue];
    if (!text.length || [text isEqualToString:@"0"]) return nil;
    return text;
}

#pragma mark - 私密判定

static BOOL DKPPIsPrivateWork(id item) {
    if (!item || item == NSNull.null) return NO;
    // 只认作品模型（子类亦可）；类未加载时退到「有 status 字段」判定，
    // 避免把草稿 / 占位 / 卡片元素误当作品。
    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    if (awemeClass && ![item isKindOfClass:awemeClass]) return NO;

    id status = DKPPRead(item, @"status");
    if (status) {
        // 好友可见一律保留（与 isPrivate 本就互斥，双保险）。
        if (DKPPReadBool(status, @"isFriendVisible", NULL)) return NO;
        BOOL found = NO;
        BOOL isPrivate = DKPPReadBool(status, @"isPrivate", &found);
        if (found) return isPrivate;
        // isPrivate 读不到时按其内部口径复算：privacyType==1 且
        // partOfVisibleStatus 不在 {1,2}（部分可见）。
        BOOL typeFound = NO;
        NSInteger privacyType = DKPPReadInteger(status, @"privacyType", &typeFound);
        if (!typeFound) return NO;
        if (privacyType != 1) return NO;
        BOOL partFound = NO;
        NSInteger part = DKPPReadInteger(status, @"partOfVisibleStatus", &partFound);
        return !(partFound && (part == 1 || part == 2));
    }
    // status 缺失兜底：模型自身 secret 真值。
    return DKPPReadBool(item, @"secret", NULL);
}

#pragma mark - 自己主页判定

// 当前登录用户 ID（userID/secUID），取不到为 nil。
static void DKPPCurrentLoginIDs(NSString **userID, NSString **secUserID) {
    *userID = nil;
    *secUserID = nil;
    Class serviceClass = NSClassFromString(@"AWEUserService");
    SEL shared = NSSelectorFromString(@"sharedService");
    if (!serviceClass || ![serviceClass respondsToSelector:shared]) return;
    id service = ((id (*)(id, SEL))objc_msgSend)(serviceClass, shared);
    id user = DKPPRead(service, @"currentLoginUser");
    if (!user) return;
    *userID = DKPPReadID(user, @"userID") ?: DKPPReadID(user, @"uid");
    // AWEUserModel 的属性名是 secUserID（41.7.0 类转储核实）；
    // secUID/secUid 只是其他模型上的别名，留作兜底。
    *secUserID = DKPPReadID(user, @"secUserID")
        ?: DKPPReadID(user, @"secUID") ?: DKPPReadID(user, @"secUid");
}

// 用 AWEUserService 官方判定复核某个 ID 是否当前登录用户。
static BOOL DKPPServiceSaysCurrentUser(NSString *identifier) {
    if (!identifier.length) return NO;
    Class serviceClass = NSClassFromString(@"AWEUserService");
    SEL shared = NSSelectorFromString(@"sharedService");
    SEL check = NSSelectorFromString(@"isCurrentLoginUserWithID:");
    if (!serviceClass || ![serviceClass respondsToSelector:shared]) return NO;
    id service = ((id (*)(id, SEL))objc_msgSend)(serviceClass, shared);
    if (!service || ![service respondsToSelector:check]) return NO;
    @try {
        return ((BOOL (*)(id, SEL, id))objc_msgSend)(service, check, identifier);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// 一组同类 ID 的裁决：任一同类 ID 明确不一致一票否决（-1），不因
// 另一 ID 匹配或官方判定放行；无否决且有匹配/官方确认才为 1。
static NSInteger DKPPIDVerdictForIDs(NSString *userID, NSString *secUserID,
                                     NSString *loginID, NSString *loginSecID) {
    BOOL mismatch = (userID && loginID && ![userID isEqualToString:loginID]) ||
                    (secUserID && loginSecID && ![secUserID isEqualToString:loginSecID]);
    if (mismatch) return -1;
    BOOL match = (userID && loginID && [userID isEqualToString:loginID]) ||
                 (secUserID && loginSecID && [secUserID isEqualToString:loginSecID]);
    if (match) return 1;
    if (DKPPServiceSaysCurrentUser(userID) ||
        DKPPServiceSaysCurrentUser(secUserID)) {
        return 1;
    }
    return 0;
}

static void DKPPReadIDs(id object, NSString **userID, NSString **secUserID) {
    *userID = DKPPReadID(object, @"userID") ?: DKPPReadID(object, @"uid");
    *secUserID = DKPPReadID(object, @"secUserID")
        ?: DKPPReadID(object, @"secUID") ?: DKPPReadID(object, @"secUid");
}

// ID 裁决：1 对得上、-1 同类 ID 明确对不上、0 无从判断。
// 本体 ID 无结论时再看嵌套用户对象（user/userModel 等）的 ID 作佐证；
// 嵌套对象出现明确不一致同样否决。
static NSInteger DKPPIDVerdict(id controller) {
    NSString *loginID = nil, *loginSecID = nil;
    DKPPCurrentLoginIDs(&loginID, &loginSecID);
    NSString *userID = nil, *secUserID = nil;
    DKPPReadIDs(controller, &userID, &secUserID);
    NSInteger verdict = DKPPIDVerdictForIDs(userID, secUserID, loginID, loginSecID);
    if (verdict != 0) return verdict;
    for (NSString *key in @[ @"user", @"userModel", @"owner", @"profileUser",
                             @"author", @"currentUser" ]) {
        id nested = DKPPRead(controller, key);
        if (!nested || nested == controller) continue;
        NSString *nestedID = nil, *nestedSecID = nil;
        DKPPReadIDs(nested, &nestedID, &nestedSecID);
        if (!nestedID && !nestedSecID) continue;
        NSInteger nestedVerdict = DKPPIDVerdictForIDs(nestedID, nestedSecID,
                                                      loginID, loginSecID);
        if (nestedVerdict != 0) return nestedVerdict;
    }
    return 0;
}

static BOOL DKPPIsPostworkController(id controller) {
    Class postworkClass = NSClassFromString(@"AWEProfilePostworkDataController");
    return postworkClass && [controller isKindOfClass:postworkClass];
}

// 控制器是否为自己主页的作品列表。必须有身份佐证才放行：控制器 ID
// 对得上（verdict>0），或上层 ViewModel 的 ID 已确认（extraCorroborated）。
// isCurrentUser 可能是复用/切号后残留的过期标记，单独出现不放行；
// ID 明确对不上时一票否决（extraCorroborated 也不例外）。
static BOOL DKPPIsOwnPostworkController(id controller, BOOL extraCorroborated) {
    if (!DKPPIsPostworkController(controller)) return NO;
    NSInteger verdict = DKPPIDVerdict(controller);
    if (verdict < 0) return NO;
    return verdict > 0 || extraCorroborated;
}

#pragma mark - 过滤

// 过滤数组：无私密作品时原样返回入参（不换数组身份）；有则返回
// NSMutableArray 副本（宿主会对 dataSource 原地增删），不改原数组。
static id DKPPFilterArray(id array, NSString *entry) {
    if (![array isKindOfClass:NSArray.class]) return array;
    NSArray *list = array;
    NSMutableArray *kept = nil;
    NSUInteger removed = 0;
    for (NSUInteger i = 0; i < list.count; i++) {
        id item = list[i];
        if (DKPPIsPrivateWork(item)) {
            removed++;
            if (!kept) kept = [[list subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
        } else if (kept) {
            [kept addObject:item];
        }
    }
    if (!kept) return array;
    DKPPLogThrottled(entry, removed);
    return kept;
}

// 开关 + 自己主页双门后的过滤；开关开着但身份没确认时节流记一条，
// 方便真机排查「没生效」卡在哪一门。
static id DKPPMaybeFilter(id controller, id array, NSString *entry) {
    if (!DKPPEnabled()) return array;
    if (!DKPPIsOwnPostworkController(controller, NO)) {
        if (DKPPIsPostworkController(controller)) {
            DKPPLogThrottled([entry stringByAppendingString:@"（跳过：非自己主页或身份未确认）"], 0);
        }
        return array;
    }
    return DKPPFilterArray(array, entry);
}

// 原地剔除控制器 dataSource 里的私密作品（sync 渲染前用）。可变数组
// 直接删索引；不可变时换过滤后的可变副本经 setter 写回。
static void DKPPFilterControllerInPlace(id controller, BOOL extraCorroborated, NSString *entry) {
    if (!DKPPEnabled() || !DKPPIsOwnPostworkController(controller, extraCorroborated)) return;
    id dataSource = DKPPRead(controller, @"dataSource");
    if (![dataSource isKindOfClass:NSArray.class]) return;
    NSArray *list = dataSource;
    NSMutableIndexSet *indexes = nil;
    for (NSUInteger i = 0; i < list.count; i++) {
        if (DKPPIsPrivateWork(list[i])) {
            if (!indexes) indexes = [NSMutableIndexSet indexSet];
            [indexes addIndex:i];
        }
    }
    if (!indexes) return;
    @try {
        if ([list isKindOfClass:NSMutableArray.class]) {
            [(NSMutableArray *)list removeObjectsAtIndexes:indexes];
        } else {
            NSMutableArray *kept = [list mutableCopy];
            [kept removeObjectsAtIndexes:indexes];
            SEL setter = NSSelectorFromString(@"setDataSource:");
            if ([controller respondsToSelector:setter]) {
                ((void (*)(id, SEL, id))objc_msgSend)(controller, setter, kept);
            }
        }
        DKPPLogThrottled(entry, indexes.count);
    } @catch (__unused NSException *exception) {
    }
}

#pragma mark - 防御式 swizzle

// 签名归一：去掉偏移数字与限定符、去掉 @"ClassName" 的类名部分。
static void DKPPNormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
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

// 与期望形态比较（期望如 "v@:@"，可用 "|" 给多个候选，如 BOOL 参数
// 在不同版本可能是 B 或 c）；不符就不装、只记一次日志，绝不硬挂。
// 期望串必须按二进制实测编码填写：归一化形态 = 返回类型 + "@:" +
// 各参数类型（对象 @、block @?、BOOL B），0.7.7.6 就是手写少了
// 一个 @ / 冒号错位，两个关键 hook 被静默跳过。
static BOOL DKPPMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKPPNormalizeEncoding(encoding, normalized, sizeof(normalized));
    char candidates[160];
    strncpy(candidates, expected, sizeof(candidates) - 1);
    candidates[sizeof(candidates) - 1] = '\0';
    for (char *candidate = strtok(candidates, "|"); candidate;
         candidate = strtok(NULL, "|")) {
        if (strcmp(normalized, candidate) == 0) return YES;
    }
    return NO;
}

// 手动 swizzle：先 class_addMethod 在目标类上加方法（防改到父类），
// 失败（本类已有实现）才 method_setImplementation。原 IMP 写入 *original。
// 幂等：同类同 selector 重复调用直接返回 YES；类未加载 / 方法不存在 /
// 签名不符返回 NO，可由延迟补装重试，失败日志每键只打一次。
static BOOL DKPPHook(Class cls, SEL selector, IMP replacement, IMP *original,
                     const char *signature) {
    if (!cls || !selector || !replacement || !original) return NO;
    static NSMutableSet<NSString *> *installed;
    static NSMutableSet<NSString *> *logged;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        installed = [NSMutableSet set];
        logged = [NSMutableSet set];
    });
    @synchronized (installed) {
        NSString *key = [NSString stringWithFormat:@"%s.%s",
                         class_getName(cls), sel_getName(selector)];
        if ([installed containsObject:key]) return YES;
        Method method = class_getInstanceMethod(cls, selector);
        if (!DKPPMethodMatches(method, signature)) {
            if (![logged containsObject:key]) {
                [logged addObject:key];
                DKPPLog(@"hook 跳过（方法不存在或签名不符）: %@ 期望 %s 实际 %s",
                        key, signature ?: "?",
                        method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) {
            [installed addObject:key];
            return YES;
        }
        *original = previous;
        if (!class_addMethod(cls, selector, replacement,
                             method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(cls, selector),
                                     replacement);
        }
        [installed addObject:key];
        return YES;
    }
}

#pragma mark - Hook 实现

static void (*DKPPOrigSetDataSource)(id, SEL, id);
static void DKPPSetDataSource(id owner, SEL selector, id array) {
    DKPPOrigSetDataSource(owner, selector, DKPPMaybeFilter(owner, array, @"setDataSource"));
}

static void (*DKPPOrigSetFilteredDataSource)(id, SEL, id);
static void DKPPSetFilteredDataSource(id owner, SEL selector, id array) {
    // 挂在基类 AWEListDataController 上，靠 DKPPMaybeFilter 内的
    // 类 + 自己主页双门限定只处理自己主页作品列表，其余列表原样。
    DKPPOrigSetFilteredDataSource(owner, selector,
                                  DKPPMaybeFilter(owner, array, @"setFilteredDataSource"));
}

// 刷新：原实现把 processedAwemes 原地 addObjectsFromArray: 进
// dataSource，入口处先过滤参数副本（不改调用方原数组）。
static void (*DKPPOrigDidFinishRefresh)(id, SEL, id, id, id, id);
static void DKPPDidFinishRefresh(id owner, SEL selector, id response,
                                 id processedAwemes, id error, id completion) {
    DKPPOrigDidFinishRefresh(owner, selector, response,
                             DKPPMaybeFilter(owner, processedAwemes, @"didFinishRefresh"),
                             error, completion);
}

// 加载更多：原实现 [toDataSource addObjectsFromArray:awemes]，
// 入口处先过滤待追加数组。
static void (*DKPPOrigAppendAwemes)(id, SEL, id, id, id);
static void DKPPAppendAwemes(id owner, SEL selector, id awemes, id dataSource, id detail) {
    DKPPOrigAppendAwemes(owner, selector,
                         DKPPMaybeFilter(owner, awemes, @"appendAwemes"),
                         dataSource, detail);
}

// innerFeed 追加/前插的有效列表：过滤返回值。
static id (*DKPPOrigValidAwemesInList)(id, SEL, id);
static id DKPPValidAwemesInList(id owner, SEL selector, id list) {
    id result = DKPPOrigValidAwemesInList(owner, selector, list);
    if (!DKPPEnabled() || !DKPPIsOwnPostworkController(owner, NO)) return result;
    return DKPPFilterArray(result, @"validAwemesInList");
}

// ViewModel 层身份：只有 VM 的 ID 裁决对得上才算身份佐证传给
// dataManager（isCurrentUser 过期标记单独不放行）；VM 无结论时仍走
// dataManager 自己的 ID 裁决；VM 的 ID 明确对不上（他人主页）时跳过。
static void DKPPFilterFromViewModel(id owner, NSString *entry) {
    if (!DKPPEnabled()) return;
    NSInteger verdict = DKPPIDVerdict(owner);
    if (verdict < 0) return;
    DKPPFilterControllerInPlace(DKPPRead(owner, @"dataManager"), verdict > 0, entry);
}

// 渲染同步：原实现读 dataManager.dataSource 组装格子前，先原地剔除。
// 覆盖缓存下发与开关后重进主页（fetch 同步）等不经上述入口的路径。
static void (*DKPPOrigSyncDataSource)(id, SEL, BOOL);
static void DKPPSyncDataSource(id owner, SEL selector, BOOL checkRender) {
    DKPPFilterFromViewModel(owner, @"syncDataSource");
    DKPPOrigSyncDataSource(owner, selector, checkRender);
}

// 渲染入口兜底：sync 可能没被调用或晚于首屏渲染，render 前再剔一遍
// dataManager.dataSource（已过滤时无私密作品、直接返回，无副作用）。
static void (*DKPPOrigRenderWithContext)(id, SEL, id);
static void DKPPRenderWithContext(id owner, SEL selector, id context) {
    DKPPFilterFromViewModel(owner, @"renderWithContext");
    DKPPOrigRenderWithContext(owner, selector, context);
}

// 刷新结束兜底：list 参数可能是直接拿去组装格子的作品列表，过滤
// 副本再交原实现；同时剔 dataManager。list 里非作品元素原样保留。
static void (*DKPPOrigEndRefreshing)(id, SEL, BOOL, id, id, id, BOOL);
static void DKPPEndRefreshing(id owner, SEL selector, BOOL hasMore, id list,
                              id error, id beginDate, BOOL preload) {
    id filtered = list;
    NSInteger verdict = DKPPEnabled() ? DKPPIDVerdict(owner) : -1;
    if (verdict >= 0 &&
        (verdict > 0 ||
         DKPPIsOwnPostworkController(DKPPRead(owner, @"dataManager"), verdict > 0))) {
        filtered = DKPPFilterArray(list, @"endRefreshing");
    }
    DKPPFilterFromViewModel(owner, @"endRefreshingDataManager");
    DKPPOrigEndRefreshing(owner, selector, hasMore, filtered, error, beginDate, preload);
}

#pragma mark - 私密作品入口卡（顶部「私密作品 N >」）

// 官方判定：模型是否为私密入口（+[AWEPrivateMixEntranceManager
// isPrivatePostEntrance:]，41.7.0 实测 B24@0:8@16）。读不到时退到
// 模型标题字段精确等于「私密作品」。
static BOOL DKPPIsPrivateEntranceModel(id model) {
    if (!model || model == NSNull.null) return NO;
    Class manager = NSClassFromString(@"AWEPrivateMixEntranceManager");
    SEL check = NSSelectorFromString(@"isPrivatePostEntrance:");
    if (manager && [manager respondsToSelector:check]) {
        @try {
            return ((BOOL (*)(id, SEL, id))objc_msgSend)(manager, check, model);
        } @catch (__unused NSException *exception) {
        }
    }
    for (NSString *key in @[@"title", @"name", @"mixName"]) {
        id value = DKPPRead(model, key);
        if ([value isKindOfClass:NSString.class] &&
            [value isEqualToString:@"私密作品"]) {
            return YES;
        }
    }
    return NO;
}

// 门控：开关开时私密入口一律不可见（只影响自己主页入口展示，
// 不动私密作品本身与服务端数据）。
static BOOL (*DKPPOrigCanShowPrivateEntrance)(id, SEL, id);
static BOOL DKPPCanShowPrivateEntrance(id owner, SEL selector, id user) {
    if (DKPPEnabled()) return NO;
    return DKPPOrigCanShowPrivateEntrance(owner, selector, user);
}

static BOOL (*DKPPOrigShouldShowMixEntrance)(id, SEL, NSInteger);
static BOOL DKPPShouldShowMixEntrance(id owner, SEL selector, NSInteger count) {
    if (DKPPEnabled()) return NO;
    return DKPPOrigShouldShowMixEntrance(owner, selector, count);
}

// 插入点：开关开时不把私密模型加进 mix 数据源，入口卡无从渲染。
static void (*DKPPOrigAddPrivateModel)(id, SEL, BOOL, id);
static void DKPPAddPrivateModel(id owner, SEL selector, BOOL flag, id dataSource) {
    if (DKPPEnabled()) {
        DKPPLogThrottled(@"addPrivateModel（跳过插入私密入口）", 0);
        return;
    }
    DKPPOrigAddPrivateModel(owner, selector, flag, dataSource);
}

// 重绑同样跳过，防已缓存模型被重新绑回数据源。
static void (*DKPPOrigRebindPrivateModel)(id, SEL);
static void DKPPRebindPrivateModel(id owner, SEL selector) {
    if (DKPPEnabled()) return;
    DKPPOrigRebindPrivateModel(owner, selector);
}

// 本地缓存私密数据：开关开时给空数组，首屏不闪入口卡。
static id (*DKPPOrigLoadPrivateLocalCache)(id, SEL);
static id DKPPLoadPrivateLocalCache(id owner, SEL selector) {
    if (DKPPEnabled()) return @[];
    return DKPPOrigLoadPrivateLocalCache(owner, selector);
}

// 数据源兜底：已插入的私密入口模型从 mixDataSource 里剔掉（返回
// 过滤副本，不改宿主原数组）；无私密入口时原样返回。
static id (*DKPPOrigMixDataSource)(id, SEL);
static id DKPPMixDataSource(id owner, SEL selector) {
    id result = DKPPOrigMixDataSource(owner, selector);
    if (!DKPPEnabled() || ![result isKindOfClass:NSArray.class]) return result;
    NSArray *list = result;
    NSMutableArray *kept = nil;
    for (NSUInteger i = 0; i < list.count; i++) {
        if (DKPPIsPrivateEntranceModel(list[i])) {
            if (!kept) kept = [[list subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
        } else if (kept) {
            [kept addObject:list[i]];
        }
    }
    if (!kept) return result;
    DKPPLogThrottled(@"mixDataSource（剔除私密入口）", list.count - kept.count);
    return kept;
}

// cell 兜底（DYYY 路子）：config 后标题为「私密作品」时藏掉整卡；
// 数据层已剔除时这里不会触发，只防未知插入路径。自己藏过的 cell 打
// associated flag：关开关/复用/标题变了立即只恢复自己藏的，不动
// 宿主原本的隐藏状态。
static char DKPPEntranceHiddenKey;

static void DKPPRestoreEntranceCell(id cell) {
    if (!objc_getAssociatedObject(cell, &DKPPEntranceHiddenKey)) return;
    objc_setAssociatedObject(cell, &DKPPEntranceHiddenKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(
        cell, NSSelectorFromString(@"setHidden:"), NO);
}

static void DKPPApplyEntranceCellVisibility(id cell) {
    if (!DKPPEnabled()) {
        DKPPRestoreEntranceCell(cell);
        return;
    }
    NSString *label = DKPPRead(cell, @"accessibilityLabel");
    id titleLabel = DKPPRead(cell, @"titleLabel");
    NSString *title = DKPPRead(titleLabel, @"text");
    if ([label isEqualToString:@"私密作品"] ||
        [title isEqualToString:@"私密作品"]) {
        objc_setAssociatedObject(cell, &DKPPEntranceHiddenKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ((void (*)(id, SEL, BOOL))objc_msgSend)(
            cell, NSSelectorFromString(@"setHidden:"), YES);
        DKPPLogThrottled(@"mixItemCell（隐藏私密入口卡）", 0);
    } else {
        DKPPRestoreEntranceCell(cell);
    }
}

// 关开关立即恢复：扫一遍窗口里带 flag 的入口 cell 取消隐藏，
// 不等下一次 config/复用。
static void DKPPRestoreEntranceCells(void) {
    Class cellClass = NSClassFromString(@"AWEProfileMixItemCollectionViewCell");
    if (!cellClass) return;
    NSMutableArray<UIView *> *stack = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            [stack addObject:window];
        }
    }
    NSUInteger budget = 20000;
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:cellClass]) DKPPRestoreEntranceCell(view);
        [stack addObjectsFromArray:view.subviews];
    }
}

static void (*DKPPOrigConfigMixItem)(id, SEL, id, BOOL, BOOL);
static void DKPPConfigMixItem(id owner, SEL selector, id model, BOOL tip, BOOL highlight) {
    DKPPOrigConfigMixItem(owner, selector, model, tip, highlight);
    DKPPApplyEntranceCellVisibility(owner);
}

static void (*DKPPOrigConfigMixItemShort)(id, SEL, id);
static void DKPPConfigMixItemShort(id owner, SEL selector, id model) {
    DKPPOrigConfigMixItemShort(owner, selector, model);
    DKPPApplyEntranceCellVisibility(owner);
}

static void (*DKPPOrigPrepareForReuse)(id, SEL);
static void DKPPPrepareForReuse(id owner, SEL selector) {
    DKPPOrigPrepareForReuse(owner, selector);
    DKPPRestoreEntranceCell(owner); // 只恢复自己藏过的，宿主隐藏状态不动
}

#pragma mark - 安装

static void DKPPInstall(void) {
    Class postwork = NSClassFromString(@"AWEProfilePostworkDataController");
    struct {
        Class cls;
        const char *selector;
        IMP replacement;
        IMP *original;
        const char *signature;
    } hooks[] = {
        {postwork, "setDataSource:", (IMP)DKPPSetDataSource,
         (IMP *)&DKPPOrigSetDataSource, "v@:@"},
        {NSClassFromString(@"AWEListDataController"), "setFilteredDataSource:",
         (IMP)DKPPSetFilteredDataSource, (IMP *)&DKPPOrigSetFilteredDataSource, "v@:@"},
        // 签名串为 41.7.0 AwemeCore 实测编码归一化：
        // didFinishRefresh v48@0:8@16@24@32@?40 -> "v@:@@@@?"
        // validAwemesInList @24@0:8@16 -> "@@:@"
        {postwork, "didFinishRefreshWithResponse:processedAwemes:error:completion:",
         (IMP)DKPPDidFinishRefresh, (IMP *)&DKPPOrigDidFinishRefresh, "v@:@@@@?"},
        {postwork, "appendAwemes:toDataSource:detail:", (IMP)DKPPAppendAwemes,
         (IMP *)&DKPPOrigAppendAwemes, "v@:@@@"},
        {postwork, "validAwemesInList:", (IMP)DKPPValidAwemesInList,
         (IMP *)&DKPPOrigValidAwemesInList, "@@:@"},
        {NSClassFromString(@"AWEPostWorkAwemeSectionViewModel"),
         "syncDataSourceWithCheckRender:", (IMP)DKPPSyncDataSource,
         (IMP *)&DKPPOrigSyncDataSource, "v@:B|v@:c"},
        {NSClassFromString(@"AWEPostWorkAwemeSectionViewModel"),
         "renderWithContext:", (IMP)DKPPRenderWithContext,
         (IMP *)&DKPPOrigRenderWithContext, "v@:@"},
        // endRefreshing v48@0:8B16@20@28@36B44 -> "v@:B@@@B"
        {NSClassFromString(@"AWEPostWorkAwemeSectionViewModel"),
         "endRefreshingWithMore:list:error:beginDate:preload:",
         (IMP)DKPPEndRefreshing, (IMP *)&DKPPOrigEndRefreshing,
         "v@:B@@@B|v@:c@@@c"},
        // 私密入口卡：签名为 41.7.0 AwemeCore 实测编码归一化：
        // canShowPrivateEntrance B24@0:8@16 -> "B@:@"
        // shouldShowMixEntranceWithPrivateCount B24@0:8q16 -> "B@:q"
        // addPrivateModel... v28@0:8B16@20 -> "v@:B@"
        // loadPrivateLocalCacheDatas @16@0:8 -> "@@:"
        // mixDataSource @16@0:8 -> "@@:"
        // config...highlight v32@0:8@16B24B28 -> "v@:@BB"
        {NSClassFromString(@"AWEPrivateMixEntranceManager"),
         "canShowPrivateEntrance:", (IMP)DKPPCanShowPrivateEntrance,
         (IMP *)&DKPPOrigCanShowPrivateEntrance, "B@:@"},
        {NSClassFromString(@"AWEPrivateMixEntranceManager"),
         "shouldShowMixEntranceWithPrivateCount:",
         (IMP)DKPPShouldShowMixEntrance,
         (IMP *)&DKPPOrigShouldShowMixEntrance, "B@:q"},
        {NSClassFromString(@"AWEPostWorkPrivateEntranceController"),
         "addPrivateModelToMixDataManagerIfNeed:dataSource:",
         (IMP)DKPPAddPrivateModel, (IMP *)&DKPPOrigAddPrivateModel,
         "v@:B@|v@:c@"},
        {NSClassFromString(@"AWEPostWorkPrivateEntranceController"),
         "rebindPrivateModel", (IMP)DKPPRebindPrivateModel,
         (IMP *)&DKPPOrigRebindPrivateModel, "v@:"},
        {NSClassFromString(@"AWEPostWorkPrivateEntranceController"),
         "loadPrivateLocalCacheDatas", (IMP)DKPPLoadPrivateLocalCache,
         (IMP *)&DKPPOrigLoadPrivateLocalCache, "@@:"},
        {NSClassFromString(@"AWEPostWorkHorizontalSectionManager"),
         "mixDataSource", (IMP)DKPPMixDataSource,
         (IMP *)&DKPPOrigMixDataSource, "@@:"},
        {NSClassFromString(@"AWEProfileMixItemCollectionViewCell"),
         "configWithMixVideoModel:mixManagerNeedRecommendTip:highlight:",
         (IMP)DKPPConfigMixItem, (IMP *)&DKPPOrigConfigMixItem,
         "v@:@BB|v@:@cc"},
        {NSClassFromString(@"AWEProfileMixItemCollectionViewCell"),
         "configWithMixVideoModel:", (IMP)DKPPConfigMixItemShort,
         (IMP *)&DKPPOrigConfigMixItemShort, "v@:@"},
        {NSClassFromString(@"AWEProfileMixItemCollectionViewCell"),
         "prepareForReuse", (IMP)DKPPPrepareForReuse,
         (IMP *)&DKPPOrigPrepareForReuse, "v@:"},
    };
    NSUInteger installed = 0;
    NSUInteger total = sizeof(hooks) / sizeof(hooks[0]);
    for (NSUInteger i = 0; i < total; i++) {
        if (DKPPHook(hooks[i].cls, NSSelectorFromString(@(hooks[i].selector)),
                     hooks[i].replacement, hooks[i].original, hooks[i].signature)) {
            installed++;
        }
    }
    if (postwork) {
        DKPPLog(@"hide-private-works hook 安装 %lu/%lu",
                (unsigned long)installed, (unsigned long)total);
    }
}

// 目标类可能在 constructor 时还没加载：新 bundle 加载、回前台或延迟
// 数秒时补装（DKPPHook 幂等，重复调用无副作用）。
static void DKPPRetryInstallOnLoad(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKPPInstall(); });
        };
        [NSNotificationCenter.defaultCenter
            addObserverForName:NSBundleDidLoadNotification
                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter
            addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                        object:nil queue:nil usingBlock:retry];
        for (NSNumber *delay in @[@2, @8]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKPPInstall(); });
        }
    });
}

__attribute__((constructor)) static void DKPPConstructor(void) {
    DKPPInstall();
    DKPPRetryInstallOnLoad();
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __block BOOL lastValue = DKPPEnabled();
        [NSNotificationCenter.defaultCenter
            addObserverForName:NSUserDefaultsDidChangeNotification
                        object:NSUserDefaults.standardUserDefaults queue:nil
                    usingBlock:^(__unused NSNotification *note) {
                        BOOL value = DKPPEnabled();
                        if (value == lastValue) return;
                        lastValue = value;
                        if (!value) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                DKPPRestoreEntranceCells();
                            });
                        }
                    }];
    });
}
