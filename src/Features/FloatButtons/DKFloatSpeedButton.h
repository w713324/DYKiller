// DKFloatSpeedButton.h — 悬浮快捷倍速按钮（阶段一并入 DYYY 的 FloatingSpeedButton）。
// 与 DYYY 的差异：点按不再转发给宿主控制器的 %new 方法，按钮内部直接调用 DKPlaybackSpeed 的循环应用；
// 可见性状态不读 DYYY 全局变量，统一读 DKFloatButtons 的 overlay 状态。
#import <UIKit/UIKit.h>

@interface DKFloatSpeedButton : UIButton
@property (nonatomic, assign) CGPoint lastLocation;
@property (nonatomic, assign) BOOL isLocked;
@property (nonatomic, assign) BOOL justToggledLock;
@property (nonatomic, assign) BOOL originalLockState;
@property (nonatomic, assign) BOOL isResponding;
@property (nonatomic, strong) NSTimer *statusCheckTimer;
@property (nonatomic, strong) NSTimer *fadeTimer;
@property (nonatomic, assign) CGFloat originalAlpha;
- (void)saveButtonPosition;
- (void)loadSavedPosition;
- (void)resetButtonState;
- (void)toggleLockState;
- (void)resetFadeTimer;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 共享实例；尚未创建时为 nil。创建由 DKFloatButtonsEnsureCreated 负责。
DKFloatSpeedButton *DKFloatSpeedButtonShared(void);
/// 内部用：登记/注销共享实例。
void DKFloatSpeedButtonSetShared(DKFloatSpeedButton *button);
/// 按当前快捷倍速刷新按钮标题（带可选 x 后缀）；无按钮时为空操作。
void DKFloatSpeedButtonRefreshTitle(void);
/// 按 overlay 状态同步本按钮显隐。
void DKFloatSpeedButtonSyncVisibility(void);

#ifdef __cplusplus
}
#endif
