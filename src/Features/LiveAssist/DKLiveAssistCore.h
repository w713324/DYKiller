// DKLiveAssistCore.h — 直播助手组（PK/红包/福袋/超级福袋/领积分）共用头。
// 版本日期: 2026-12-28 20:21:22
//
// 0.7.7.8 新增：对照社区同类插件的直播功能清单补齐 DYK 缺失项，接口
// （类名/字段/官方打开方式）借鉴其摸到的路径，本组代码为独立重写。
// 开关一律 DKPrefBool 读 NSUserDefaults、默认关；hook 防御式安装，
// 类/方法不存在或签名不符就不装，只打日志不崩溃。

#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>

// 基础 swizzle（实现见 DKLiveAssistCore.m）：只装实例方法，绝不回落到
// 同名类方法（回落会把 hook 装到元类上、orig 链全错）；类/实例方法不存在
// 时记日志跳过。orig 已写入时幂等返回，不覆盖（防 orig 指向自身成环）。
// 新代码一律用下方 DKLAHookCheckedNamed 带签名校验安装；DKLAHook 仅留给
// 尚未迁移的旧调用方（DKPKBar）兼容符号。
void DKLAHook(NSString *clsName, SEL sel, IMP imp, IMP *orig);

// 带签名校验的命名安装（实现见 DKLiveAssistCore.m）：类/方法尚未加载时
// 静默返回 NO 等重试；方法存在但签名与 expected 不符时记日志（同一
// 类/方法只记一次）并跳过，绝不静默回落类方法。expected 写归一化完整
// 编码，如 "v@:@"、"v@:B"（BOOL 的 B/c 等价）、"v@:@q"。
BOOL DKLAHookCheckedNamed(NSString *clsName, SEL sel, IMP imp, IMP *orig,
                          const char *expected);

static inline void DKLALog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static inline void DKLALog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller LiveAssist] %@", message);
}

// KVC 读字段：字典直取；对象先确认有 getter（含 isXxx 形态）再
// valueForKey，异常吞掉返回 nil。
static inline id DKLARead(id object, NSString *key) {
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
static inline NSString *DKLAIdentifier(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

// 签名归一后比较：去掉偏移数字与限定符、去掉 @"ClassName" 类名部分；
// B 与 c 视为等价（BOOL 两种编码）。expected 写完整形态，如 "v@:@"。
static inline BOOL DKLASignatureMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[128];
    NSUInteger out = 0;
    for (const char *p = encoding; *p && out < sizeof(normalized) - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') {
            while (*++p && *p != '"') {}
            continue;
        }
        normalized[out++] = ch;
    }
    normalized[out] = '\0';
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char a = normalized[i], b = expected[i];
        if (a == b) continue;
        if ((a == 'B' || a == 'c') && (b == 'B' || b == 'c')) continue;
        return NO;
    }
    return YES;
}

// 带签名校验的 hook：只查实例方法，签名不符不装（防版本漂移误伤）。
// 已装过（*original 非空）幂等返回 YES；类/方法未加载静默返回 NO 等
// 重试（懒加载 framework 常见，不是签名问题）；签名不符才记日志跳过。
static inline BOOL DKLAHookChecked(Class cls, SEL selector, IMP replacement,
                                   IMP *original, const char *signature) {
    if (!cls || !selector || !replacement || !original) return NO;
    if (*original) return YES;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    if (!DKLASignatureMatches(method, signature)) {
        DKLALog(@"hook 跳过（签名不符）: %@.%@ 期望 %s 实际 %s",
                NSStringFromClass(cls),
                NSStringFromSelector(selector), signature ?: "?",
                method_getTypeEncoding(method) ?: "(无编码)");
        return NO;
    }
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
    return YES;
}

// 目标类可能在 constructor 时还没加载（懒加载 framework）：新 bundle
// 加载或 App 回前台时重跑 install（install 必须幂等）。每文件（翻译
// 单元）只登记一次，constructor 里调用一次即可；install 在主队列跑。
static inline void DKLARetryInstallOnLoad(void (^install)(void)) {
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
