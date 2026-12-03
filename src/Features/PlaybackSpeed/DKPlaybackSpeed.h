// DKPlaybackSpeed.h — 播放倍速（阶段一并入 DYYY）：倍速表、快捷倍速状态与应用逻辑。
// 状态与应用逻辑在 DKPlaybackSpeed.m；Hook 在 DKPlaybackSpeedHooks.xm；悬浮按钮在 FloatButtons 模块。
#ifndef DKPlaybackSpeed_h
#define DKPlaybackSpeed_h

#import <UIKit/UIKit.h>

// 抖音播放控制器（DouyinHeaders.h 未声明，这里给最小接口）：setVideoControllerPlaybackRate: 为原生设速入口，
// adjustPlaybackSpeed: 由 DKPlaybackSpeedHooks.xm 以 %new 提供，内部转调原生入口。
@interface AWEAwemePlayVideoViewController : UIViewController
- (void)setVideoControllerPlaybackRate:(float)rate;
- (void)adjustPlaybackSpeed:(float)speed;
@end

@interface AWEDPlayerFeedPlayerViewController : UIViewController
- (void)setVideoControllerPlaybackRate:(float)rate;
- (void)adjustPlaybackSpeed:(float)speed;
@end

// AWEDPlayerViewController_Merge 已在 DouyinHeaders.h 声明（但没有设速方法）：
// 本模块对它一律经运行时类 + objc_msgSend 调用 setVideoControllerPlaybackRate:，不在这里补声明。

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - 快捷倍速（悬浮按钮循环列表）

/// 快捷倍速列表：解析 DKKeySpeedOptions 的逗号分隔文本，未设置时为 DYYY 的默认「1.0,1.25,1.5,2.0」。
NSArray<NSString *> *DKPlaybackSpeedOptionStrings(void);
/// 当前快捷倍速下标（DKKeySpeedCurrentIndex）；越界时复位为 0。
NSInteger DKPlaybackSpeedCurrentIndex(void);
void DKPlaybackSpeedSetCurrentIndex(NSInteger index);
/// 当前快捷倍速值；列表为空或值非法时为 1.0。
CGFloat DKPlaybackSpeedCurrent(void);

#pragma mark - 设置页倍速表（默认倍速 / 长按倍速）

// 两张表含同一组倍速值，只是把各自的默认值排在下标 0，使未写入时 integerForKey 的 0 即默认值：
// 默认倍速表下标 0 = 1.0（不干预）；长按倍速表下标 0 = 2.0（DYYY 未设置时的回退值）。
NSArray<NSNumber *> *DKPlaybackSpeedDefaultTable(void);
NSArray<NSNumber *> *DKPlaybackSpeedLongPressTable(void);
/// 默认倍速（DKKeyDefaultSpeed 下标查表）。
CGFloat DKPlaybackSpeedDefaultValue(void);
/// 长按倍速（DKKeyLongPressSpeed 下标查表）。
CGFloat DKPlaybackSpeedLongPressValue(void);
/// 倍速表对应的设置项文案，如「1.0 倍」。
NSArray<NSString *> *DKPlaybackSpeedChoiceTitles(NSArray<NSNumber *> *table);

#pragma mark - 应用

/// 是否需要处理倍速：悬浮倍速按钮开启，或默认倍速已设且不为 1.0（与 DYYYShouldHandleSpeedFeatures 等价）。
BOOL DKPlaybackSpeedShouldHandle(void);
/// 在 rootViewController 的控制器层级里递归收集全部控制器（含自身）。
NSArray<UIViewController *> *DKPlaybackSpeedControllersInHierarchy(UIViewController *rootViewController);
/// 把倍速应用到当前最顶层控制器层级内的全部播放控制器；返回是否找到至少一个。
BOOL DKPlaybackSpeedApplyToCurrentHierarchy(CGFloat speed);
/// 点按循环：推进下标、刷新按钮标题、把新倍速应用到播放控制器（悬浮倍速按钮的点按动作）。
void DKPlaybackSpeedCycleAndApply(UIButton *button);
/// 倍速标题格式：整数去小数、其余保留必要小数位，可选「x」后缀（与 DYYY 一致）。
NSString *DKPlaybackSpeedFormat(CGFloat speed, BOOL withX);
/// 长按倍速标签改写：label 的 superview 是 AFDFastSpeedView 时，把文本中第一个数字换成当前长按倍速
/// （手势进行中为实时档位）；不适用时返回 nil。供 DKInnerNotificationGlass 的 UILabel 分支调用。
NSString *DKPlaybackSpeedRewriteLabelText(NSString *text, UIView *superview);

#pragma mark - 长按手势实时档位（新架构容器族写入，值源与标签改写读取）

/// 手势开始：置活跃，实时档位初始化为设置的长按倍速。
void DKPlaybackSpeedGestureBegin(void);
/// 手势调档：更新实时档位。
void DKPlaybackSpeedGestureUpdate(CGFloat value);
/// 手势结束：清活跃与实时档位。
void DKPlaybackSpeedGestureEnd(void);
/// 当前实时档位；手势未活跃时为 0。
CGFloat DKPlaybackSpeedGestureCurrent(void);
/// 手势进行中返回实时档位，否则返回设置的长按倍速。
CGFloat DKPlaybackSpeedGestureLiveValue(void);

/// 悬浮倍速按钮标题刷新（实现在 FloatButtons 模块；按钮不存在时为空操作）。
void DKFloatSpeedButtonRefreshTitle(void);

#ifdef __cplusplus
}
#endif

#endif /* DKPlaybackSpeed_h */
