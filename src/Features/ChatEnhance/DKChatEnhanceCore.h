// DKChatEnhanceCore.h — 聊天增强（防撤回 / 访客不上报 / 在线状态 / 输入状态）共用小工具。
// 版本日期: 2026-12-28 16:08:45
//
// 基线抖音 41.7.0。四个功能各自一个 .m，只共用本头的防御式 swizzle 与动态读字段；
// 全部 static inline + DKCE 前缀，单 dylib 多文件链接不撞符号。开关一律
// DKPrefBool(键) 读取（DKUtils.h），默认关；本头不注册设置项（集成方负责）。
// 纯本地：不联网、不上报、不采集 UDID。

#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>

#pragma mark - 开关键（与设置集成方约定，勿改名）

static NSString *const DKCEKeyChatRecall            = @"DYKillerChatRecall";
static NSString *const DKCEKeyProfileVisitNoReport  = @"DYKillerProfileVisitNoReport";
static NSString *const DKCEKeyChatOnlineStatus      = @"DYKillerChatOnlineStatus";
static NSString *const DKCEKeyChatTypingStatus      = @"DYKillerChatTypingStatus";
static NSString *const DKCEKeyChatTimeLabel         = @"DYKillerChatTimeLabel";
// 已有「移除在线状态显示」键（DKKeys.h 的 DKKeyChatRemoveOnline 同值）：
// 在线常显与它同时开时以移除为准，见 DKChatOnlineStatus.m。
static NSString *const DKCEKeyChatRemoveOnline      = @"DYKillerChatRemoveOnline";

#pragma mark - 日志

static inline void DKCElog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static inline void DKCElog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller ChatEnhance] %@", message);
}

#pragma mark - 动态读字段（不声明抖音类头文件）

// KVC 读字段：字典直取；对象先确认有 getter（含 isXxx 形态）再 valueForKey，异常吞掉返回 nil。
static inline id DKCERead(id object, NSString *key) {
    if (!object || object == NSNull.null || !key.length) return nil;
    if ([object isKindOfClass:NSDictionary.class]) {
        id value = object[key];
        return value == NSNull.null ? nil : value;
    }
    SEL selector = NSSelectorFromString(key);
    NSString *capitalized = [key stringByReplacingCharactersInRange:NSMakeRange(0, 1)
                                                         withString:[[key substringToIndex:1] uppercaseString]];
    SEL isSelector = NSSelectorFromString([@"is" stringByAppendingString:capitalized]);
    if (![object respondsToSelector:selector] && ![object respondsToSelector:isSelector]) return nil;
    @try {
        id result = [object valueForKey:key];
        return result == NSNull.null ? nil : result;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// 标识符归一：NSString 原样（空串视为无），NSNumber 转字符串，其余 nil。
static inline NSString *DKCEIdentifier(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

#pragma mark - 防御式 swizzle

// 签名归一：去掉偏移数字与限定符（rnNoORV）、去掉 @"ClassName" 的类名部分。
static inline void DKCENormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
    NSUInteger length = 0;
    for (const char *p = encoding; *p && length < capacity - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') { // @"ClassName"：跳过引号内类名
            while (*++p && *p != '"') {}
            continue;
        }
        out[length++] = ch;
    }
    out[length] = '\0';
}

// 与期望形态比较。期望写法：完整形态如 "v@:@"、"@@:@@@?"、"B@:"；
// 其中 'B' 兼容 BOOL 的 B/c 两种编码，'q' 兼容任意整型枚举编码（cCsSiIlLqQ，
// 调用方 IMP 以 NSInteger 接参、原样透传，arm64 下寄存器透传安全）。
// classes.json 转储只有 selector 名、无类型编码，故未知参数类型靠这里在
// 真机上兜底：不符就不装、只记一次日志，绝不硬挂。
static inline BOOL DKCEMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKCENormalizeEncoding(encoding, normalized, sizeof(normalized));
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char actual = normalized[i], want = expected[i];
        if (actual == want) continue;
        if (want == 'B' && (actual == 'B' || actual == 'c')) continue;
        if (want == 'q' && strchr("cCsSiIlLqQ", actual)) continue;
        return NO;
    }
    return YES;
}

// 手动 swizzle：先 class_addMethod 在目标类上加方法（防改到父类），
// 失败（本类已有实现）才 method_setImplementation。原 IMP 写入 *original。
// 类方法请传元类 object_getClass(cls)。同 TU 内同类同 selector 重复调用直接返回 YES；
// 类未加载 / 方法不存在 / 签名不符返回 NO（可由 DKCERetryInstallOnLoad 后续补装），
// 失败日志每键只打一次，避免 bundle 加载回调刷屏。
static inline BOOL DKCEHook(Class cls, SEL selector, IMP replacement, IMP *original, const char *signature) {
    if (!cls || !selector || !replacement || !original) return NO;
    static NSMutableSet<NSString *> *installed;
    static NSMutableSet<NSString *> *logged;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        installed = [NSMutableSet set];
        logged = [NSMutableSet set];
    });
    @synchronized (installed) {
        NSString *key = [NSString stringWithFormat:@"%s.%s", class_getName(cls), sel_getName(selector)];
        if ([installed containsObject:key]) return YES;
        Method method = class_getInstanceMethod(cls, selector);
        if (!DKCEMethodMatches(method, signature)) {
            if (![logged containsObject:key]) {
                [logged addObject:key];
                DKCElog(@"hook 跳过（方法不存在或签名不符）: %@ 期望 %s 实际 %s",
                        key, signature ?: "?", method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) {
            [installed addObject:key];
            return YES;
        }
        *original = previous;
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
        }
        [installed addObject:key];
        return YES;
    }
}

#pragma mark - 延迟补装

// 目标类可能在插件 constructor 时还没加载（懒加载 framework）。
// 新 bundle 加载或 App 回前台时重跑 install（install 必须幂等，DKCEHook 已保证）。
static inline void DKCERetryInstallOnLoad(void (^install)(void)) {
    if (!install) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), install);
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                        object:nil queue:nil usingBlock:retry];
    });
}
