// DKFloatButtons.h — 悬浮按钮共享状态（阶段一并入 DYYY）：
// 播放页/评论区/纯净模式/前台四个可见性状态由 DKFloatButtonsHooks.xm 的生命周期 Hook 写入，
// 两个悬浮按钮的显隐判定都只读这里，避免各自维护一份全局变量。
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

#pragma mark - 强制隐藏（清屏联动：清屏时可连带隐藏倍速按钮，恢复时解除）

void DKFloatSpeedButtonSetForceHidden(BOOL hidden);
BOOL DKFloatSpeedButtonForceHidden(void);
void DKFloatClearButtonSetForceHidden(BOOL hidden);
BOOL DKFloatClearButtonForceHidden(void);

#pragma mark - 创建与同步

/// 按各自开关在当前 key window 上创建两个悬浮按钮（已创建的只校准尺寸），随后同步显隐。
/// 在主线程调用。
void DKFloatButtonsEnsureCreated(void);
/// 同步两个悬浮按钮的显隐。
void DKFloatButtonsSyncVisibility(void);
/// 轻量提示（走 DKPrompt 结果卡），供两个按钮的锁定切换反馈共用。
void DKFloatButtonsShowToast(NSString *text);

#ifdef __cplusplus
}
#endif
