// DKNoGlassStubs.mm — 无液态玻璃版桩函数：玻璃实现已移除，引用方走原生路径。
//
// 被排除的毛玻璃 TU 里有一批纯 C 查询/动作函数，被保留 TU 引用。
// 这里按“玻璃关”的语义实现：动作类为空操作，查询类返回关闭态，
// 使引用方走原生/兜底路径。对应的 ObjC 类级玻璃功能不在此列（其引用方已一并排除）。

#import <UIKit/UIKit.h>

extern "C" {

// 聊天输入框玻璃：不施加、不恢复，输入框保持原生布局。
void DKChatInputGlassApply(id layout, BOOL clear, UIUserInterfaceStyle style) {}
void DKChatInputGlassRestore(id layout) {}

// 评论玻璃：无当前玻璃槽位（nil 使弹幕保留判定走“不保留”分支）；覆盖刷新为空操作。
UIView *DKCommentGlassCurrentSlot(void) { return nil; }
void DKCommentGlassRefreshInputCoverage(UIView *container) {}

// 长按菜单玻璃状态文案（仅诊断/设置页展示用）。
NSString *DKFeedMenuGlassStatus(void) { return @"不可用（无液态玻璃版）"; }

// 调试扳手浮层：检查器 TU 已排除，安装/刷新为空操作（调试开关保留但无浮层）。
void DKDebugInspectorInstall(void) {}
void DKDebugInspectorRefreshOverlay(void) {}

// 玻璃底栏状态查询（定义在已排除的 DKGlassTabBar.xm）：一律“玻璃关”——
// 未激活、无铆接盘/宿主/加号键视图、收缩帧为零，卫星功能（收缩/背板/页面沉浸/播放覆盖层）走原生路径。
BOOL DKGlassTabBarActive(void) { return NO; }
UIView *DKGlassBarHostCurrent(void) { return nil; }
UIView *DKGlassPlatterCurrent(void) { return nil; }
UIView *DKGlassTabBarCollapsePlatter(void) { return nil; }
UIView *DKGlassTabBarCollapsedHitView(void) { return nil; }
UIVisualEffectView *DKGlassPlusKeyCurrent(void) { return nil; }
CGRect DKGlassTabBarCollapseFrame(void) { return CGRectZero; }
void DKGlassTabBarSetCollapsed(BOOL collapsed) {}
void DKGlassTabBarPlatterDidShow(UIView *platter) {}
void DKGlassTabBarRefresh(void) {}
UITabBar *DKGlassTabBarCurrent(void) { return nil; }
CGFloat DKGlassPlusIconInset(void) { return 0; }
NSString *DKGlassPlatterGlassStatus(void) { return @"不可用（无液态玻璃版）"; }
NSString *DKGlassGeometryStatus(void) { return @"不可用（无液态玻璃版）"; }
NSString *DKGlassInkStatus(void) { return @"不可用（无液态玻璃版）"; }

// 聊天顶栏玻璃协调（定义在已排除的 DKChatTopBar.xm 等）：
// NativeLayout 必须执行调用方传入的原生布局块（玻璃关时本就走原生布局）；
// 顶栏额外高度为 0，在线圆点不离位，玻璃刷新为空操作。
void DKChatTopBarRefresh(void) {}
void DKChatTopBarNativeLayout(UIViewController *host, dispatch_block_t nativeLayout) {
    if (nativeLayout) nativeLayout();
}
BOOL DKChatTopOnlineDotAway(UIView *dot) { return NO; }
CGFloat DKChatTopHeaderExtra(UIViewController *host) { return 0; }
void DKChatEmojiTabGlassRefresh(void) {}
void DKChatFloatingGlassRefresh(void) {}
void DKChatMessageMenuGlassRefresh(void) {}

// 听歌模式玻璃导航同步（定义在已排除的 DKListenGlassNav.m）：无玻璃导航，原生导航不动。
void DKListenGlassSyncNav(UIView *host, UIButton *back, UIView *title, CGFloat titleExtra) {}

// 全屏播放覆盖层玻璃刷新（定义在已排除的 DKPlaybackOverlayGlass.xm）：为空操作。
void DKPlaybackOverlayGlassRefresh(void) {}

// 顶部栏玻璃（定义在已排除的 DKTopBarGlass.xm）：未启用、槽位不拦截点击、刷新与搜索副本应用为空操作。
BOOL DKTopBarGlassEnabled(void) { return NO; }
void DKTopBarGlassRefresh(void) {}
BOOL DKTopBarGlassSlotRejectsPoint(UIView *item, CGPoint point) { return NO; }
void DKTopBarGlassApplySearchCopy(UIView *copy, BOOL visible) {}


// 图文详情顶栏玻璃引擎（原 DKNoteTopBarGlass.m）：无玻璃版不接管顶栏，走原生布局。
id DKNoteTopBarApply(UIView *bar, id parts, BOOL animate) { return nil; }
void DKNoteTopBarRestore(UIView *bar) {}
BOOL DKNoteTopBarSyncing(UIView *bar) { return NO; }
void DKNoteTopBarTrack(UIView *bar, void (^resync)(UIView *bar)) {}
BOOL DKNoteTopBarTracked(UIView *view) { return NO; }
void DKNoteTopBarResync(UIView *bar) {}

} // extern "C"

// 分享面板玻璃钩子（原定义在已排除的 Share 玻璃 TU 中，C++ 符号）：返回 NO 表示未接管，走原生流程。
BOOL DKShareCommentSelectionChanged(id section, UIView *overlay) { return NO; }
BOOL DKShareSendButtonDidLayout(UIView *button) { return NO; }
