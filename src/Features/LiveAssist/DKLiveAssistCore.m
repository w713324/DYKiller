// DKLiveAssistCore.m — 直播助手组基础 swizzle。
// 版本日期: 2026-12-28 20:21:22

#import "DKLiveAssistCore.h"

// 签名不符只记一次日志（bundle 加载重试会反复触发，防刷屏）。
static NSMutableSet<NSString *> *DKLAMismatchLogged(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = [NSMutableSet set]; });
    return set;
}

BOOL DKLAHookCheckedNamed(NSString *clsName, SEL sel, IMP imp, IMP *orig,
                          const char *expected) {
    if (!clsName.length || !sel || !imp || !orig || !expected) return NO;
    if (*orig) return YES; // 幂等：已装过不重装、不覆盖 orig
    Class cls = NSClassFromString(clsName);
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method) return NO; // 类/方法未加载：静默等 bundle/前台/tick 重试
    if (!DKLASignatureMatches(method, expected)) {
        NSString *key = [NSString stringWithFormat:@"%@.%@",
                         clsName, NSStringFromSelector(sel)];
        NSMutableSet<NSString *> *logged = DKLAMismatchLogged();
        BOOL first = NO;
        @synchronized (logged) {
            first = ![logged containsObject:key];
            if (first) [logged addObject:key];
        }
        if (first)
            DKLALog(@"hook 跳过（签名不符，不回落类方法）: %@ 期望 %s 实际 %s",
                    key, expected, method_getTypeEncoding(method) ?: "(无编码)");
        return NO;
    }
    *orig = method_getImplementation(method);
    // 本类无自有实现时加覆盖（不改父类）；已有实现才替换。
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, sel), imp);
    }
    return YES;
}

void DKLAHook(NSString *clsName, SEL sel, IMP imp, IMP *orig) {
    if (!clsName.length || !sel || !imp) return;
    if (orig && *orig) return; // 幂等：防 orig 被覆盖成自身 IMP 成环
    Class cls = NSClassFromString(clsName);
    // 只装实例方法：找不到就记日志跳过，绝不静默回落到同名类方法。
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m) {
        DKLALog(@"hook 跳过（类/实例方法不存在，不回落类方法）: %@.%@",
                clsName, NSStringFromSelector(sel));
        return;
    }
    if (orig) *orig = method_getImplementation(m);
    // 本类无自有实现时加覆盖（不改父类）；已有实现才替换。
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, imp);
    }
}
