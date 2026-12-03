// DKFloatButtons.h — 悬浮倍速按钮的共享状态：
// 播放页/评论区/纯净模式/前台四个可见性状态由 DKFloatButtonsHooks.xm 的生命周期 Hook 写入，
// 悬浮倍速按钮的显隐判定只读这里，避免自己维护一份全局变量。
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - 可见性状态

void DKFloatOverlaySetInteractionVisible(BOOL visible);
void DKFloatOverlaySetCommentVisible(BOOL visible);
void DKFloatOverlaySetPureVisible(BOOL visible);
void DKFloatOverlaySetAppActive(BOOL active);
BOOL DKFloatOverlayInteractionVisible(void);
BOOL DKFloatOverlayCommentVisible(void);
BOOL DKFloatOverlayPureVisible(void);
BOOL DKFloatOverlayAppActive(void);

#pragma mark - 创建与同步

/// 按开关在当前 key window 上创建悬浮倍速按钮（已创建的只校准尺寸），随后同步显隐。
/// 在主线程调用。
void DKFloatButtonsEnsureCreated(void);
/// 同步悬浮倍速按钮的显隐。
void DKFloatButtonsSyncVisibility(void);
/// 轻量提示（走 DKPrompt 结果卡），供悬浮倍速按钮的锁定切换反馈使用。
void DKFloatButtonsShowToast(NSString *text);

#ifdef __cplusplus
}
#endif
