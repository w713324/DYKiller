// DKLiveMisc.m — 禁用自动进入直播 + 禁用直播 PCDN（基线抖音 41.7.0）。
// 版本日期: 2026-12-28 18:05:00
//
// 开关（默认关）：
//   DYKillerLiveDisableAutoEnter  直播卡片倒计时结束不自动进房
//                                 （手动点击进房不受影响）。
//   DYKillerLiveDisablePCDN       不启动直播 PCDN（P2P 上行分发），
//                                 只走普通拉流。
// 接口借鉴社区同类插件：AWELiveGuideElement enableAutoEnterRoom /
// enableNewAutoEnter 返回 NO；HTSLiveStreamPcdnManager +start /
// +configAndStartLiveIO 与 IESLiveLaunchTaskPcdn -excute 不执行。
// 类/方法均经 audit-41.7/classes.json 核实存在；签名校验后才装。

#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>

#pragma mark - 禁用自动进入直播

static BOOL (*DKLMOrigEnableAutoEnterRoom)(id, SEL);
static BOOL (*DKLMOrigEnableNewAutoEnter)(id, SEL);

static BOOL DKLMEnableAutoEnterRoomHook(id self_, SEL _cmd) {
    if (DKPrefBool(@"DYKillerLiveDisableAutoEnter")) return NO;
    return DKLMOrigEnableAutoEnterRoom(self_, _cmd);
}
static BOOL DKLMEnableNewAutoEnterHook(id self_, SEL _cmd) {
    if (DKPrefBool(@"DYKillerLiveDisableAutoEnter")) return NO;
    return DKLMOrigEnableNewAutoEnter(self_, _cmd);
}

#pragma mark - 禁用直播 PCDN

static void (*DKLMOrigPCDNStart)(id, SEL);
static void (*DKLMOrigPCDNConfigAndStart)(id, SEL);
static void (*DKLMOrigPCDNTaskExcute)(id, SEL);

static void DKLMPCDNStartHook(id self_, SEL _cmd) {
    if (DKPrefBool(@"DYKillerLiveDisablePCDN")) {
        DKLALog(@"PCDN: +start 已拦截");
        return;
    }
    DKLMOrigPCDNStart(self_, _cmd);
}
static void DKLMPCDNConfigAndStartHook(id self_, SEL _cmd) {
    if (DKPrefBool(@"DYKillerLiveDisablePCDN")) {
        DKLALog(@"PCDN: +configAndStartLiveIO 已拦截");
        return;
    }
    DKLMOrigPCDNConfigAndStart(self_, _cmd);
}
static void DKLMPCDNTaskExcuteHook(id self_, SEL _cmd) {
    if (DKPrefBool(@"DYKillerLiveDisablePCDN")) {
        DKLALog(@"PCDN: 启动任务 excute 已拦截");
        return;
    }
    DKLMOrigPCDNTaskExcute(self_, _cmd);
}

#pragma mark - 安装

// 类方法版签名校验 hook（DKLAHookChecked 只查实例方法）。
static BOOL DKLMHookClassChecked(Class cls, SEL selector, IMP replacement,
                                 IMP *original, const char *signature) {
    if (!cls || !selector || !original || *original) return NO;
    Class meta = object_getClass(cls);
    Method method = class_getInstanceMethod(meta, selector);
    if (!DKLASignatureMatches(method, signature)) {
        DKLALog(@"hook 跳过（类方法不存在或签名不符）: +%@.%@ 期望 %s 实际 %s",
                NSStringFromClass(cls), NSStringFromSelector(selector),
                signature ?: "?", method ? method_getTypeEncoding(method) : "(无方法)");
        return NO;
    }
    *original = method_getImplementation(method);
    if (!class_addMethod(meta, selector, replacement, method_getTypeEncoding(method)))
        method_setImplementation(class_getInstanceMethod(meta, selector), replacement);
    return YES;
}

static void DKLMInstall(void) {
    Class guide = NSClassFromString(@"AWELiveGuideElement");
    DKLAHookChecked(guide, NSSelectorFromString(@"enableAutoEnterRoom"),
                    (IMP)DKLMEnableAutoEnterRoomHook,
                    (IMP *)&DKLMOrigEnableAutoEnterRoom, "B@:");
    DKLAHookChecked(guide, NSSelectorFromString(@"enableNewAutoEnter"),
                    (IMP)DKLMEnableNewAutoEnterHook,
                    (IMP *)&DKLMOrigEnableNewAutoEnter, "B@:");
    Class pcdn = NSClassFromString(@"HTSLiveStreamPcdnManager");
    DKLMHookClassChecked(pcdn, NSSelectorFromString(@"start"),
                         (IMP)DKLMPCDNStartHook, (IMP *)&DKLMOrigPCDNStart, "v@:");
    DKLMHookClassChecked(pcdn, NSSelectorFromString(@"configAndStartLiveIO"),
                         (IMP)DKLMPCDNConfigAndStartHook,
                         (IMP *)&DKLMOrigPCDNConfigAndStart, "v@:");
    DKLAHookChecked(NSClassFromString(@"IESLiveLaunchTaskPcdn"),
                    NSSelectorFromString(@"excute"),
                    (IMP)DKLMPCDNTaskExcuteHook,
                    (IMP *)&DKLMOrigPCDNTaskExcute, "v@:");
}

__attribute__((constructor)) static void DKLMConstructor(void) {
    DKLMInstall();
    DKLARetryInstallOnLoad(^{ DKLMInstall(); });
}
