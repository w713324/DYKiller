// DKLiveAssistCore.h — 直播助手组（数据/PK/红包/福袋/超级福袋/领积分/画质）共用头。
// 版本日期: 2026-12-28 18:00:00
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

// 基础 swizzle（实现见 DKLiveAssistCore.m）：先试实例方法、再试类方法；
// orig 写入当前 IMP（可链式叠加同方法多 hook），调用方保证只装一次
// （以 orig 是否已写入为幂等判据）。
void DKLAHook(NSString *clsName, SEL sel, IMP imp, IMP *orig);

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

// 带签名校验的 hook：签名不符不装（防版本漂移误伤）。
static inline BOOL DKLAHookChecked(Class cls, SEL selector, IMP replacement,
                                   IMP *original, const char *signature) {
    if (!cls || !selector || !original || *original) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    if (!DKLASignatureMatches(method, signature)) {
        DKLALog(@"hook 跳过（类/方法不存在或签名不符）: %@.%@ 期望 %s 实际 %s",
                cls ? NSStringFromClass(cls) : @"(无类)",
                NSStringFromSelector(selector), signature ?: "?",
                method ? method_getTypeEncoding(method) : "(无方法)");
        return NO;
    }
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
    return YES;
}

// 目标类可能在 constructor 时还没加载（懒加载 framework）：新 bundle
// 加载或 App 回前台时重跑 install（install 必须幂等）。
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
