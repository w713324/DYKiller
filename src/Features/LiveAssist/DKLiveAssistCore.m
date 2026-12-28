// DKLiveAssistCore.m — 直播助手组基础 swizzle。
// 版本日期: 2026-12-28 18:00:00

#import "DKLiveAssistCore.h"

void DKLAHook(NSString *clsName, SEL sel, IMP imp, IMP *orig) {
    Class cls = NSClassFromString(clsName);
    if (!cls || !sel || !imp) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { // 类方法
        m = class_getClassMethod(cls, sel);
        if (!m) return;
        cls = object_getClass(cls);
    }
    if (orig) *orig = method_getImplementation(m);
    // 本类无自有实现时加覆盖（不改父类）；已有实现才替换。
    if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, imp);
    }
}
