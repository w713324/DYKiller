// DKFloatClearButton.h — 悬浮一键清屏按钮（阶段一并入 DYYY 的 HideUIButton，原作 1KeyHideDYUI by c00kiec00k）。
// 与 DYYY 的差异：不加载自定义 gif 图标（只用「隐藏/显示」文字，与 DYYY 无图标时的回退一致）；
// 不接 DYYY 全局透明度，进度条恢复统一写回 alpha 1.0；清屏目标类名单在每次清屏时按当前设置现算，
// 不再于 App 启动时一次性生成。
#import <UIKit/UIKit.h>

@interface DKFloatClearButton : UIButton
@property (nonatomic, assign) BOOL isElementsHidden;
@property (nonatomic, assign) BOOL isLocked;
@property (nonatomic, strong) NSMutableArray *hiddenViewsList;
@property (nonatomic, assign) CGFloat originalAlpha;
@property (nonatomic, strong) NSTimer *checkTimer;
@property (nonatomic, strong) NSTimer *fadeTimer;
- (void)resetFadeTimer;
- (void)hideUIElements;
- (void)findAndHideViews:(NSArray *)classNames;
- (void)safeResetState;
- (void)startPeriodicCheck;
- (UIViewController *)findViewController:(UIView *)view;
- (void)handlePan:(UIPanGestureRecognizer *)gesture;
- (void)handleTap;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
- (void)handleTouchDown;
- (void)handleTouchUpInside;
- (void)handleTouchUpOutside;
- (void)saveLockState;
- (void)loadLockState;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 共享实例；尚未创建时为 nil。创建由 DKFloatButtonsEnsureCreated 负责。
DKFloatClearButton *DKFloatClearButtonShared(void);
/// 内部用：登记/注销共享实例。
void DKFloatClearButtonSetShared(DKFloatClearButton *button);
/// 清屏是否正在生效（倍速按钮显隐判定要用）。
BOOL DKFloatClearButtonIsActive(void);
/// 按 overlay 状态同步本按钮显隐。
void DKFloatClearButtonSyncVisibility(void);
/// 信息流切换作品后重刷一次清屏（清屏未生效时为空操作）。
void DKFloatClearButtonReapplyIfNeeded(void);

#ifdef __cplusplus
}
#endif
