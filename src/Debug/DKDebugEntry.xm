// DKDebugEntry.xm — 注册调试探针开关；前台窗口变化时同步调试浮层（本版为守卫桩，无浮层）。

#import "DKDebugInspector.h"
#import "DKAudioProbe.h"
#import "DKKeys.h"
#import "DKSettings.h"

static BOOL DKEntryIsDebugWindow(UIWindow *window) {
    return [NSStringFromClass(window.class) hasPrefix:@"DKDebug"];
}

static AWESettingItemModel *DKMakeDebugSwitch(void) {
    AWESettingItemModel *item = DKMakeSwitch(DKKeyDebugInspectorEnabled, @"调试探针",
        @"开启后安装音频采样探针：旁路采样播放音频，并记录音频会话与播放器事件，供调试排查；采样包装只能在启动期装上，打开后需重启抖音才完整生效。"
        @"本版没有扳手浮层入口，采样结果不在界面内展示。关闭后探针停止记录，已安装的采样包装只透明转发。");
    void (^origBlock)(void) = [item.switchChangedBlock copy];
    item.switchChangedBlock = ^{
        if (origBlock) origBlock();
        DKAudioProbePreferenceDidChange();
        DKDebugInspectorRefreshOverlay();
    };
    return item;
}

%hook UIWindow

- (void)becomeKeyWindow {
    %orig;
    if (!DKEntryIsDebugWindow(self)) DKDebugInspectorRefreshOverlay();
}

- (void)makeKeyAndVisible {
    %orig;
    if (!DKEntryIsDebugWindow(self)) DKDebugInspectorRefreshOverlay();
}

- (void)setHidden:(BOOL)hidden {
    %orig(hidden);
    if (!hidden && !DKEntryIsDebugWindow(self)) DKDebugInspectorRefreshOverlay();
}

%end

%ctor {
    DKAudioProbeInstallIfEnabled(YES);
    // 调试探针按设备临时开关，不进备份，恢复与恢复默认都不改它。
    DKSettingsRegister(DKKeyDebugInspectorEnabled, ^AWESettingItemModel *{
        return DKSettingsWithoutBackup(DKMakeDebugSwitch());
    });
    DKDebugInspectorInstall();
}
