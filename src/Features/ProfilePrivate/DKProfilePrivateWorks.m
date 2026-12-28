// DKProfilePrivateWorks.m — 个人主页作品页隐藏私密作品（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:15:49
//
// 开关：DYKillerProfileHidePrivateWorks（DKPrefBool 读取，默认关）。
// 开时：自己主页「作品」列表里私密（仅自己可见）作品不显示；关时原样。
// 设置项注册由集成方负责，本文件只读开关。
//
// 过滤层级（数据源层，不藏 cell、不留空位）：
// 主页作品列表的数据控制器 AWEProfilePostworkDataController
// （AWEListDataController 子类）写入 dataSource 前，先把私密作品从数组里
// 剔除再交给原实现；基类 setFilteredDataSource: 同样过滤（仅限该子类
// 实例），覆盖「已筛列表」被单独写入的路径。两处过滤幂等。
// 分页游标（maxCursor/minCursor）与 loadmoreHasMore 不动，加载更多仍按
// 服务端游标走，不会因过滤卡住分页；作品总数标题来自服务端计数，不变。
//
// 接口核实（audit-41.7/classes.json，135314 类）：
// - AWEProfilePostworkDataController < AWEListDataController，自有
//   setDataSource:、dataSource、isCurrentUser / setIsCurrentUser:、
//   userID / secUserID、loadMoreWithCompletion: 等均在转储中。
// - AWEListDataController 自有 setDataSource:、setFilteredDataSource:、
//   filteredDataSource、calculateFilteredDataSource。
// - AWEAwemeModel 自有 status、secret、visibleType、labelPrivate、
//   isNewestPrivateWork；status 的模型类 AWEAwemeStatusModel 自有
//   isPrivate（无 setter，计算属性）、isFriendVisible、isNotPublic、
//   isSelfSeeing、privacyType。转储无类型编码，字段一律 KVC 防御式读取。
//
// 私密判定：以 status.isPrivate 为准（仅自己可见）；好友可见 / 部分可见
// 的 isPrivate 应为 NO，保留显示。status 缺失时才退到模型自身 secret
// 真值兜底（status 在场时忽略 secret，避免私密账号等情形误伤整列）。
// visibleType / labelPrivate 取值语义无从核实，不参与判定。
// 草稿、本地占位、直播卡、推荐位等非作品元素没有 status.isPrivate，
// 一律保留。只对 isCurrentUser 的控制器过滤，他人主页不受影响。
//
// 已知限制：
// - 关开关后，已被过滤的当前列表不会自动恢复私密作品，需下拉刷新或
//   重进主页（新数组写入时按新开关处理）。
// - 若某一页作品全是私密的，过滤后列表高度不增长，滚动触发的自动
//   加载更多可能不立即再触发，需再滑一下 / 下拉刷新；分页本身不丢。
// - 从作品格点进详情后，详情滑动列表与格子共用同一数据源，私密作品
//   同样被跳过（与「列表里不显示」口径一致）。
// - 若抖音某条路径绕过 setDataSource: 直接原地改数组，本过滤不生效，
//   需真机验证（现有广告过滤同走 setDataSource: 写入层）。
//
// 纯本地：不联网、不上报、不采集 UDID。符号全 DKPP 前缀防链接冲突。

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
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

#pragma mark - 私密判定

static BOOL DKPPIsPrivateWork(id item) {
    if (!item || item == NSNull.null) return NO;
    // 只认作品模型（子类亦可）；类未加载时退到「有 status 字段」判定，
    // 避免把草稿 / 占位 / 卡片元素误当作品。
    Class awemeClass = NSClassFromString(@"AWEAwemeModel");
    if (awemeClass && ![item isKindOfClass:awemeClass]) return NO;

    id status = DKPPRead(item, @"status");
    if (status) {
        BOOL found = NO;
        BOOL isPrivate = DKPPReadBool(status, @"isPrivate", &found);
        if (found) return isPrivate;
        // status 在场但 isPrivate 读不到：不猜，保留显示。
        return NO;
    }
    // status 缺失兜底：模型自身 secret 真值。
    return DKPPReadBool(item, @"secret", NULL);
}

// 控制器是否为自己主页的作品列表：类对上且 isCurrentUser 为真。
// isCurrentUser 读不到时不滤（原样显示，宁漏勿误伤他人主页）。
static BOOL DKPPIsOwnPostworkController(id controller) {
    Class postworkClass = NSClassFromString(@"AWEProfilePostworkDataController");
    if (!postworkClass || ![controller isKindOfClass:postworkClass]) return NO;
    BOOL found = NO;
    BOOL mine = DKPPReadBool(controller, @"isCurrentUser", &found);
    return found && mine;
}

// 过滤数组：无私密作品时原样返回入参（不换数组身份）；有则返回新数组，
// 不改宿主持有的原数组。
static id DKPPFilterArray(id array) {
    if (![array isKindOfClass:NSArray.class]) return array;
    NSArray *list = array;
    NSMutableArray *kept = nil;
    for (NSUInteger i = 0; i < list.count; i++) {
        id item = list[i];
        if (DKPPIsPrivateWork(item)) {
            if (!kept) kept = [[list subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
        } else if (kept) {
            [kept addObject:item];
        }
    }
    return kept ? [kept copy] : array;
}

static id DKPPMaybeFilter(id controller, id array) {
    if (!DKPPEnabled() || !DKPPIsOwnPostworkController(controller)) return array;
    return DKPPFilterArray(array);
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

// 与期望形态比较（期望如 "v@:@"）；转储只有 selector 名、无类型编码，
// 未知签名靠真机运行时兜底：不符就不装、只记一次日志，绝不硬挂。
static BOOL DKPPMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKPPNormalizeEncoding(encoding, normalized, sizeof(normalized));
    return strcmp(normalized, expected) == 0;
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
    DKPPOrigSetDataSource(owner, selector, DKPPMaybeFilter(owner, array));
}

static void (*DKPPOrigSetFilteredDataSource)(id, SEL, id);
static void DKPPSetFilteredDataSource(id owner, SEL selector, id array) {
    // 挂在基类 AWEListDataController 上，靠 DKPPMaybeFilter 内的
    // 类 + isCurrentUser 双门限定只处理自己主页作品列表，其余列表原样。
    DKPPOrigSetFilteredDataSource(owner, selector, DKPPMaybeFilter(owner, array));
}

#pragma mark - 安装

static void DKPPInstall(void) {
    BOOL ok = YES;
    ok &= DKPPHook(NSClassFromString(@"AWEProfilePostworkDataController"),
                   NSSelectorFromString(@"setDataSource:"),
                   (IMP)DKPPSetDataSource, (IMP *)&DKPPOrigSetDataSource, "v@:@");
    ok &= DKPPHook(NSClassFromString(@"AWEListDataController"),
                   NSSelectorFromString(@"setFilteredDataSource:"),
                   (IMP)DKPPSetFilteredDataSource,
                   (IMP *)&DKPPOrigSetFilteredDataSource, "v@:@");
    if (NSClassFromString(@"AWEProfilePostworkDataController")) {
        DKPPLog(@"hide-private-works hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
    }
}

// 目标类可能在 constructor 时还没加载：新 bundle 加载或回前台时补装
//（DKPPHook 幂等，重复调用无副作用）。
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
    });
}

__attribute__((constructor)) static void DKPPConstructor(void) {
    DKPPInstall();
    DKPPRetryInstallOnLoad();
}
