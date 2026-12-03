// DKDoubleTapMenu.m — 双击操作菜单（阶段一并入 DYYY）：项目开关、标题与顺序与 DYYY 一致
//（保存媒体/保存音频/复制文案/打开评论/分享视频/点赞视频/长按面板，项目未设置过时视为开启）；
// 保存动作改走 DK MediaSave（DKResolveAweme + DKMediaSelect + DKMediaSaveRun）。
#import "DKDoubleTapMenu.h"
#import "DKDoubleTapComment.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveTask.h"
#import "DKMediaSelect.h"
#import "DKPrompt.h"
#import "DKUtils.h"
#import <objc/message.h>

#pragma mark - 工具

/// 菜单项目开关：与 DYYY 一致，未写入过时视为开启。
static BOOL DKMenuActionEnabled(NSString *key) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    return ![defaults objectForKey:key] || [defaults boolForKey:key];
}

static BOOL DKMenuMethod(id object, SEL selector) {
    return object && DKDoubleTapCommentMethod(object_getClass(object), selector, "v");
}

static void DKMenuToast(NSString *text) {
    DKPromptContent *content = [DKPromptContent new];
    content.title = text;
    content.tone = DKPromptToneSuccess;
    DKPromptPostResult(content, nil, @"double_tap_menu");
}

static AWEUserSheetAction *DKMenuAction(NSString *title, dispatch_block_t handler) {
    Class cls = NSClassFromString(@"AWEUserSheetAction");
    if (!cls || !DKDoubleTapCommentMethod(object_getClass(cls),
                                          @selector(actionWithTitle:imgName:handler:), "@@@@")) {
        return nil;
    }
    return [cls actionWithTitle:title imgName:nil handler:handler];
}

static void DKMenuPerform(UIViewController *controller, SEL selector) {
    if (!DKMenuMethod(controller, selector)) return;
    @try {
        ((void (*)(id, SEL))objc_msgSend)(controller, selector);
    } @catch (__unused NSException *exception) {
    }
}

#pragma mark - 组装

static NSArray<AWEUserSheetAction *> *DKMenuActions(UIViewController *controller, id model) {
    NSMutableArray<AWEUserSheetAction *> *actions = [NSMutableArray array];
    UIWindowScene *scene = controller.view.window.windowScene;

    NSDictionary *resolved = model ? DKResolveAweme(model) : nil;

    // 保存媒体（视频 / 图集当前项 / 图集全部）与保存音频：走 DK MediaSave。
    if (resolved) {
        if (DKMenuActionEnabled(DKKeyDoubleTapActionDownload)) {
            if (DKSelectAwemeIsAlbum(resolved)) {
                NSArray<DKMediaSaveItem *> *current = DKSelectAlbumItems(resolved, NO);
                if (current.count) {
                    NSString *title = DKSelectAlbumCurrentTitle(resolved) ?: @"保存当前图片";
                    AWEUserSheetAction *action = DKMenuAction(title, ^{
                        DKMediaSaveRun(current, @"DKDoubleTapMenu", scene);
                    });
                    if (action) [actions addObject:action];
                }
                NSArray<DKMediaSaveItem *> *all = DKSelectAlbumItems(resolved, YES);
                if (all.count > 1) {
                    NSString *title = DKSelectAlbumAllTitle(resolved) ?: @"保存所有图片";
                    AWEUserSheetAction *action = DKMenuAction(title, ^{
                        DKMediaSaveRun(all, @"DKDoubleTapMenu", scene);
                    });
                    if (action) [actions addObject:action];
                }
            } else {
                DKMediaSaveItem *main = DKSelectAwemeMain(resolved);
                if (main) {
                    NSString *title = DKSelectMainTitle(resolved) ?: @"保存视频";
                    AWEUserSheetAction *action = DKMenuAction(title, ^{
                        DKMediaSaveRun(@[ main ], @"DKDoubleTapMenu", scene);
                    });
                    if (action) [actions addObject:action];
                }
            }
        }
        if (DKMenuActionEnabled(DKKeyDoubleTapActionDownloadAudio)) {
            DKMediaSaveItem *music = DKSelectAwemeMusic(resolved);
            if (music) {
                AWEUserSheetAction *action = DKMenuAction(@"保存音频", ^{
                    DKMediaSaveRun(@[ music ], @"DKDoubleTapMenu", scene);
                });
                if (action) [actions addObject:action];
            }
        }
    }

    // 复制文案。
    if (model && DKMenuActionEnabled(DKKeyDoubleTapActionCopyDescription)) {
        AWEUserSheetAction *action = DKMenuAction(@"复制文案", ^{
            NSString *desc = DKDoubleTapCommentObject(model, @selector(descriptionString));
            if ([desc isKindOfClass:NSString.class]) {
                [UIPasteboard generalPasteboard].string = desc;
                DKMenuToast(@"文案已复制");
            }
        });
        if (action) [actions addObject:action];
    }

    // 打开评论（走 DK 的原生评论动作，含签名校验）。
    if (DKMenuActionEnabled(DKKeyDoubleTapActionComment)
        && DKDoubleTapCommentMethod(object_getClass(controller), @selector(performCommentAction), "v")) {
        AWEUserSheetAction *action = DKMenuAction(@"打开评论", ^{
            DKMenuPerform(controller, @selector(performCommentAction));
        });
        if (action) [actions addObject:action];
    }

    // 分享视频。
    if (DKMenuActionEnabled(DKKeyDoubleTapActionShare) && DKMenuMethod(controller, @selector(showSharePanel))) {
        AWEUserSheetAction *action = DKMenuAction(@"分享视频", ^{
            DKMenuPerform(controller, @selector(showSharePanel));
        });
        if (action) [actions addObject:action];
    }

    // 点赞视频。
    if (DKMenuActionEnabled(DKKeyDoubleTapActionLike) && DKMenuMethod(controller, @selector(performLikeAction))) {
        AWEUserSheetAction *action = DKMenuAction(@"点赞视频", ^{
            DKMenuPerform(controller, @selector(performLikeAction));
        });
        if (action) [actions addObject:action];
    }

    // 长按面板（DYYY 文案，原动作为 showDislikeOnVideo）。
    if (DKMenuActionEnabled(DKKeyDoubleTapActionDislike) && DKMenuMethod(controller, @selector(showDislikeOnVideo))) {
        AWEUserSheetAction *action = DKMenuAction(@"长按面板", ^{
            DKMenuPerform(controller, @selector(showDislikeOnVideo));
        });
        if (action) [actions addObject:action];
    }

    return actions;
}

BOOL DKDoubleTapMenuHasActions(UIViewController *controller, id model) {
    if (!controller) return NO;
    return DKMenuActions(controller, model).count > 0;
}

BOOL DKDoubleTapMenuPresent(UIViewController *controller, id model) {
    if (!controller) return NO;
    NSArray<AWEUserSheetAction *> *actions = DKMenuActions(controller, model);
    if (!actions.count) return NO;

    Class sheetClass = NSClassFromString(@"AWEUserActionSheetView");
    if (!sheetClass
        || !DKDoubleTapCommentMethod(sheetClass, @selector(setActions:), "v@")
        || !DKDoubleTapCommentMethod(sheetClass, @selector(show), "v")) {
        return NO;
    }
    AWEUserActionSheetView *sheet = [[sheetClass alloc] init];
    [sheet setActions:actions];
    [sheet show];
    return YES;
}
