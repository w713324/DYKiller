// DKDoubleTapMenu.h — 双击操作菜单（阶段一并入 DYYY）：双击时用抖音自己的
// AWEUserActionSheetView 弹出可配置的操作菜单。下载类动作一律走 DK 的 MediaSave 管线，
// 不移植 DYYYManager；接口保存/制作视频是 DYYY 的 P1 功能，阶段一不移植。
#ifndef DKDoubleTapMenu_h
#define DKDoubleTapMenu_h

#import <UIKit/UIKit.h>
#import "DouyinHeaders.h"

// 抖音操作表视图与动作（DouyinHeaders.h 未声明，这里给最小接口；实例一律运行时取类）。
@interface AWEUserSheetAction : NSObject
+ (instancetype)actionWithTitle:(NSString *)title imgName:(NSString *)imgName handler:(dispatch_block_t)handler;
@end

@interface AWEUserActionSheetView : UIView
- (void)setActions:(NSArray *)actions;
- (void)show;
@end

// AWEPlayInteractionViewController 在 DouyinHeaders.h 只声明了 performCommentAction，这里补菜单要用的三个。
@interface AWEPlayInteractionViewController (DKDoubleTapMenu)
- (void)showSharePanel;
- (void)performLikeAction;
- (void)showDislikeOnVideo;
@end

/// 是否有至少一个可用的菜单项（开关开启且目标方法存在）。
BOOL DKDoubleTapMenuHasActions(UIViewController *controller, id model);
/// 组装并弹出菜单；无可用项时不弹并返回 NO。
BOOL DKDoubleTapMenuPresent(UIViewController *controller, id model);

#endif /* DKDoubleTapMenu_h */
