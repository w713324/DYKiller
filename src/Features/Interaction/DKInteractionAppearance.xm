// DKInteractionAppearance.xm — 视频右侧互动按钮、头像和听音乐组件的外观定制。

#import "DKInteractionAppearance.h"
#import "DKElementRowHiding.h"
#import "DKInteractionIconRules.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKKeys.h"
#import "DKProgressTime.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

static NSHashTable<AWEElementStackView *> *gDKInteractionStacks;

#pragma mark - 取值

static id DKInteractionValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSInteger DKInteractionStoredInteger(NSString *key, NSInteger defaultValue) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:key];
    // 存值类型不可信（备份恢复/旧版本可能写进数组、字典等）：只有数字/字符串才取整数值。
    if ([raw isKindOfClass:NSNumber.class] || [raw isKindOfClass:NSString.class]) {
        return [raw integerValue];
    }
    return defaultValue;
}

static CGFloat DKInteractionAlpha(NSString *key) {
    return DKPrefFraction(key, 100);
}

static CGFloat DKInteractionScale(NSString *key) {
    return DKAdjustValue(key) / 100.0;
}

// 旧总开关迁移：总开关已无设置入口，残留存值若继续兜底会让四个单项与界面对不上、
// 识别不了的按钮也被它管着。把旧值补进未单独设置过的单项后清掉旧键，之后只认单项。
static void DKInteractionMigrateLegacyDisplay(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id legacy = [defaults objectForKey:DKKeyInteractionDisplay];
    if (!legacy) return;
    // 旧存值类型不可信：只有 NSNumber/NSString 才 integerValue 迁移，
    // 数组/字典等异类存值直接丢弃（仍清旧键，避免每次刷新重试）。
    if ([legacy isKindOfClass:NSNumber.class] || [legacy isKindOfClass:NSString.class]) {
        for (NSString *key in @[ DKKeyInteractionLikeDisplay, DKKeyInteractionCommentDisplay,
                                 DKKeyInteractionFavoriteDisplay, DKKeyInteractionShareDisplay ]) {
            if (![defaults objectForKey:key]) [defaults setInteger:[legacy integerValue] forKey:key];
        }
    }
    [defaults removeObjectForKey:DKKeyInteractionDisplay];
}

// 单个互动按钮的显示方式键：先按 accessibilityLabel 区分（DYYY 的识别法，不随点赞/收藏
// 状态与图标改名变化），识别不了再按图标名；都识别不了返回 nil，按显示处理。
static NSString *DKInteractionButtonDisplayKey(AWEFeedVideoButton *button) {
    NSString *label = button.accessibilityLabel;
    if (label.length) {
        if ([label hasPrefix:@"点赞"]) return DKKeyInteractionLikeDisplay;
        if ([label hasPrefix:@"评论"]) return DKKeyInteractionCommentDisplay;
        if ([label hasPrefix:@"收藏"]) return DKKeyInteractionFavoriteDisplay;
        if ([label hasPrefix:@"分享"]) return DKKeyInteractionShareDisplay;
    }
    switch (DKInteractionIconSlotForName(button.imageNameString)) {
        case DKInteractionIconLikeBefore: case DKInteractionIconLikeAfter:
            return DKKeyInteractionLikeDisplay;
        case DKInteractionIconComment:
            return DKKeyInteractionCommentDisplay;
        case DKInteractionIconFavoriteBefore: case DKInteractionIconFavoriteAfter:
            return DKKeyInteractionFavoriteDisplay;
        case DKInteractionIconShare:
            return DKKeyInteractionShareDisplay;
        default:
            return nil;
    }
}

static DKDisplayMode DKInteractionButtonDisplay(AWEFeedVideoButton *button) {
    NSString *key = DKInteractionButtonDisplayKey(button);
    return key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
}

// 视频时长显示在进度条上方时先让出它要的高度，设置的上移量（可为负）叠加在让位之上。view 为右侧栈或进度条容器。
static CGFloat DKInteractionOffset(UIView *view) {
    return DKAdjustValue(DKKeyInteractionOffset) + DKProgressTimeLift(view);
}

static BOOL DKInteractionGeometryActive(UIView *view) {
    return DKInteractionOffset(view) != 0
        || DKInteractionScale(DKKeyInteractionScale) != 1.0
        || DKInteractionScale(DKKeyAvatarScale) != 1.0
        || DKInteractionScale(DKKeyMusicScale) != 1.0;
}

#pragma mark - 视图识别

static BOOL DKInteractionIsClass(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    return cls && [view isKindOfClass:cls];
}

static BOOL DKInteractionContainsClass(UIView *view, NSString *className) {
    if (!view) return NO;
    if (DKInteractionIsClass(view, className)) return YES;
    for (UIView *subview in view.subviews) {
        if (DKInteractionContainsClass(subview, className)) return YES;
    }
    return NO;
}

static NSUInteger DKInteractionCountClass(UIView *view, NSString *className) {
    if (!view) return 0;
    NSUInteger count = DKInteractionIsClass(view, className) ? 1 : 0;
    for (UIView *subview in view.subviews) count += DKInteractionCountClass(subview, className);
    return count;
}

static void DKInteractionCollectViews(UIView *root, NSString *className, NSMutableArray<UIView *> *result) {
    if (!root) return;
    if (DKInteractionIsClass(root, className)) [result addObject:root];
    for (UIView *subview in root.subviews) DKInteractionCollectViews(subview, className, result);
}

static BOOL DKInteractionIsRightStack(AWEElementStackView *stack) {
    if (!stack || !DKPlayInteractionControllerForView(stack)) return NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    if (DKInteractionContainsClass(stack, @"AWEPlayInteractionListenFeedView")) return YES;

    NSUInteger buttons = DKInteractionCountClass(stack, @"AWEFeedVideoButton");
    BOOL hasLeftAnchor = DKInteractionContainsClass(stack, @"AWEFeedAnchorContainerView");
    return buttons >= 2 && !hasLeftAnchor;
}

// 听音乐组件：AWEMusicCoverButton 的父视图，覆盖听抖音、拍同款、音乐详情唱片、玩同款等样式。
static void DKInteractionCollectMusic(UIView *stack, NSMutableArray<UIView *> *result) {
    NSMutableArray<UIView *> *covers = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEMusicCoverButton", covers);
    for (UIView *cover in covers) {
        UIView *music = cover.superview;
        if (music && music != stack && ![result containsObject:music]) [result addObject:music];
    }
}

// 冷启动静音播放时，音乐组件位置显示「取消静音」按钮；它跟随听音乐的缩放与透明度，不受显示方式影响。
static void DKInteractionCollectMute(UIView *stack, NSMutableArray<UIView *> *result) {
    DKInteractionCollectViews(stack, @"AFDCancelMuteAwemeView", result);
}

static void DKInteractionCollectClickTargets(UIView *stack, NSMutableArray<UIView *> *result) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEFeedVideoButton", buttons);
    for (UIView *button in buttons) {
        if (DKInteractionButtonDisplay((AWEFeedVideoButton *)button) != DKDisplayModeRemove) [result addObject:button];
    }
    if (DKPrefDisplayMode(DKKeyAvatarDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", result);
    }
    if (DKPrefDisplayMode(DKKeyMusicDisplay) != DKDisplayModeRemove) {
        DKInteractionCollectMusic(stack, result);
    }
}

#pragma mark - 目标应用

// 图标候选：buttonImageView 与 aweImageView 可能同时存在、只有一个在显示，两个都处理。
static NSArray<UIView *> *DKInteractionButtonImages(AWEFeedVideoButton *button) {
    NSMutableArray<UIView *> *images = [NSMutableArray array];
    for (NSString *key in @[ @"buttonImageView", @"aweImageView" ]) {
        id image = DKInteractionValue(button, key);
        if ([image isKindOfClass:UIImageView.class] && ![images containsObject:image]) [images addObject:image];
    }
    return images;
}

// 数字候选：label / buttonLabel / scrollLabelView（滚动数字容器）与直接子标签都处理，
// 只取第一个会漏掉实际显示的那个。
static NSArray<UIView *> *DKInteractionButtonLabels(AWEFeedVideoButton *button) {
    NSMutableArray<UIView *> *labels = [NSMutableArray array];
    for (NSString *key in @[ @"label", @"buttonLabel", @"scrollLabelView" ]) {
        id label = DKInteractionValue(button, key);
        if ([label isKindOfClass:UIView.class] && ![labels containsObject:label]) [labels addObject:label];
    }
    for (UIView *subview in button.subviews) {
        if ([subview isKindOfClass:UILabel.class] && ![labels containsObject:subview]) [labels addObject:subview];
    }
    return labels;
}

static char kDKInteractionButtonFadedKey;

static void DKInteractionApplyButton(AWEFeedVideoButton *button) {
    if (!button) return;
    DKDisplayMode display = DKInteractionButtonDisplay(button);
    BOOL show = display == DKDisplayModeShow;
    CGFloat iconFactor = show ? DKInteractionAlpha(DKKeyInteractionIconAlpha) : 0.0;
    CGFloat labelFactor = show ? DKInteractionAlpha(DKKeyInteractionLabelAlpha) : 0.0;
    // 先整钮子视图：隐藏/移除时角标、Lottie、分享扩展等一并消失（只淡图标与数字会留残影）；
    // 显示时先恢复子视图，再按图标/数字各自的透明度。按钮自身 alpha 不动，隐藏档仍可点击。
    for (UIView *subview in button.subviews) DKAdjustAlpha(subview, show ? 1.0 : 0.0);
    for (UIView *image in DKInteractionButtonImages(button)) DKAdjustAlpha(image, iconFactor);
    for (UIView *label in DKInteractionButtonLabels(button)) DKAdjustAlpha(label, labelFactor);
    BOOL faded = !show || iconFactor < 1.0 || labelFactor < 1.0;
    objc_setAssociatedObject(button, &kDKInteractionButtonFadedKey, faded ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 按钮布局时是否需要重应用：曾被淡出（要复位）、当前档位非显示、或透明度非 100%。
static BOOL DKInteractionButtonNeedsApply(AWEFeedVideoButton *button) {
    if (objc_getAssociatedObject(button, &kDKInteractionButtonFadedKey)) return YES;
    if (DKInteractionButtonDisplay(button) != DKDisplayModeShow) return YES;
    return DKInteractionAlpha(DKKeyInteractionIconAlpha) < 1.0
        || DKInteractionAlpha(DKKeyInteractionLabelAlpha) < 1.0;
}

static void DKInteractionApplyAvatar(AWEPlayInteractionUserProfileContainerView *avatar, CGSize outset) {
    if (!avatar) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyAvatarDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyAvatarAlpha) : 0.0;
    DKAdjustFade(avatar, factor, outset);
}

static void DKInteractionApplyMusic(UIView *music, CGSize outset) {
    if (!music) return;
    DKDisplayMode display = DKPrefDisplayMode(DKKeyMusicDisplay);
    CGFloat factor = display == DKDisplayModeShow ? DKInteractionAlpha(DKKeyMusicAlpha) : 0.0;
    DKAdjustFade(music, factor, outset);
}

static void DKInteractionApplyMute(UIView *mute, CGSize outset) {
    DKAdjustFade(mute, DKInteractionAlpha(DKKeyMusicAlpha), outset);
}

static CGFloat DKInteractionRowScale(UIView *row) {
    if (DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return DKInteractionScale(DKKeyAvatarScale);
    if (DKInteractionContainsClass(row, @"AWEMusicCoverButton")
        || DKInteractionContainsClass(row, @"AFDCancelMuteAwemeView")) return DKInteractionScale(DKKeyMusicScale);
    if (DKInteractionContainsClass(row, @"AWEFeedVideoButton")) return DKInteractionScale(DKKeyInteractionScale);
    return 1.0;
}

static CGFloat DKInteractionRowContentBottom(UIView *row) {
    CGFloat bottom = CGRectGetMinY(row.bounds);
    BOOL found = NO;
    for (UIView *subview in row.subviews) {
        if (subview.hidden || CGRectIsEmpty(subview.bounds)) continue;
        bottom = MAX(bottom, CGRectGetMaxY(subview.frame));
        found = YES;
    }
    return found ? MIN(bottom, CGRectGetMaxY(row.bounds)) : CGRectGetMaxY(row.bounds);
}

// 按当前设置同步整栈各行的移除状态，返回是否有行显隐变化（变化后需再布局一次收拢/展开）。
// 移除同步原本只在栈布局前由播放页精简做；按钮身份（图标名/无障碍标签）可能在那之后
// 才写好或被复用改掉，这里与刷新、身份变化时都补同步，不等下一次栈布局。
static BOOL DKInteractionSyncRows(AWEElementStackView *stack) {
    BOOL changed = NO;
    for (UIView *row in stack.arrangedSubviews) {
        BOOL before = row.hidden;
        DKElementRowSync(row);
        if (row.hidden != before) changed = YES;
    }
    return changed;
}

void DKInteractionAppearanceApplyStack(AWEElementStackView *stack) {
    if (!DKInteractionIsRightStack(stack)) return;
    if (!gDKInteractionStacks) gDKInteractionStacks = [NSHashTable weakObjectsHashTable];
    [gDKInteractionStacks addObject:stack];
    if (DKInteractionSyncRows(stack)) [stack setNeedsLayout];

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEFeedVideoButton", buttons);
    for (UIView *button in buttons) DKInteractionApplyButton((AWEFeedVideoButton *)button);

    NSMutableArray<UIView *> *avatars = [NSMutableArray array];
    DKInteractionCollectViews(stack, @"AWEPlayInteractionUserProfileContainerView", avatars);
    for (UIView *avatar in avatars) {
        DKInteractionApplyAvatar((AWEPlayInteractionUserProfileContainerView *)avatar, stack.bounds.size);
    }

    NSMutableArray<UIView *> *music = [NSMutableArray array];
    DKInteractionCollectMusic(stack, music);
    for (UIView *view in music) DKInteractionApplyMusic(view, stack.bounds.size);

    NSMutableArray<UIView *> *mutes = [NSMutableArray array];
    DKInteractionCollectMute(stack, mutes);
    for (UIView *view in mutes) DKInteractionApplyMute(view, stack.bounds.size);

    // 每行按所含元素的比例贴右缘缩放，最底行以内容底边为锚，内容底边与进度条的间距保持 100% 时的值。
    DKAdjustStackRows(stack, DKStackEdgeRight,
                      ^CGFloat(UIView *row) { return DKInteractionRowScale(row); },
                      ^CGFloat(UIView *row) { return DKInteractionRowContentBottom(row); });
    // 上移整栈：栈的 bounds 随之上移，命中范围与显示一致；父视图不裁剪且高度覆盖上移范围。
    DKAdjustTransform(stack, CGAffineTransformMakeTranslation(0, -DKInteractionOffset(stack)));
}

#pragma mark - 移除

// 「移除」由 DKElementRowHiding 置 hidden 实现：隐藏行不参与命中，右侧栈按抖音原生排布收拢。
BOOL DKInteractionRowRemoved(UIView *row) {
    BOOL avatar = DKPrefDisplayMode(DKKeyAvatarDisplay) == DKDisplayModeRemove;
    BOOL music = DKPrefDisplayMode(DKKeyMusicDisplay) == DKDisplayModeRemove;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    UIView *stack = row.superview;
    if (!stackClass || ![stack isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)stack)) return NO;
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DKInteractionCollectViews(row, @"AWEFeedVideoButton", buttons);
    for (UIView *button in buttons) {
        if (DKInteractionButtonDisplay((AWEFeedVideoButton *)button) == DKDisplayModeRemove) return YES;
    }
    if (avatar && DKInteractionContainsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    return music && DKInteractionContainsClass(row, @"AWEMusicCoverButton");
}

#pragma mark - 命中让位

// 进度条容器层级高于同父级的右侧栈，其扩展触控区会覆盖栈底部。
// 几何偏移生效时按 UIKit 兄弟顺序探测：仅当首个接收方为右侧栈且点落在可点目标自身 bounds 内时放手。
static BOOL DKInteractionStackClaimsPoint(UIView *container, CGPoint point, UIEvent *event) {
    if (!DKInteractionGeometryActive(container)) return NO;
    NSArray<UIView *> *siblings = container.superview.subviews;
    NSUInteger index = [siblings indexOfObjectIdenticalTo:container];
    if (!siblings || index == NSNotFound) return NO;

    Class stackClass = NSClassFromString(@"AWEElementStackView");
    while (index > 0) {
        UIView *sibling = siblings[--index];
        UIView *hit = [sibling hitTest:[sibling convertPoint:point fromView:container] withEvent:event];
        if (!hit) continue;
        if (![sibling isKindOfClass:stackClass] || !DKInteractionIsRightStack((AWEElementStackView *)sibling)) return NO;
        NSMutableArray<UIView *> *targets = [NSMutableArray array];
        DKInteractionCollectClickTargets(sibling, targets);
        DKInteractionCollectMute(sibling, targets);
        for (UIView *target in targets) {
            if (![hit isDescendantOfView:target]) continue;
            return CGRectContainsPoint(target.bounds, [target convertPoint:point fromView:container]);
        }
        return NO;
    }
    return NO;
}

#pragma mark - 刷新与诊断

void DKInteractionAppearanceRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInteractionAppearanceRefresh(); });
        return;
    }
    DKInteractionMigrateLegacyDisplay();
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        DKInteractionSyncRows(stack);
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

static NSString *DKInteractionDisplayText(DKDisplayMode value) {
    switch (value) {
        case DKDisplayModeHide: return @"隐藏";
        case DKDisplayModeRemove: return @"移除";
        default: return @"显示";
    }
}

NSString *DKInteractionAppearanceStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"互动按钮图标=%ld%% 数字=%ld%% 缩放=%ld%% 点赞=%@ 评论=%@ 收藏=%@ 分享=%@\n",
        (long)DKInteractionStoredInteger(DKKeyInteractionIconAlpha, 100),
        (long)DKInteractionStoredInteger(DKKeyInteractionLabelAlpha, 100),
        (long)DKAdjustValue(DKKeyInteractionScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionLikeDisplay)),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionCommentDisplay)),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionFavoriteDisplay)),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyInteractionShareDisplay))];
    [out appendFormat:@"头像透明度=%ld%% 缩放=%ld%% 显示=%@ · 听音乐透明度=%ld%% 缩放=%ld%% 显示=%@\n",
        (long)DKInteractionStoredInteger(DKKeyAvatarAlpha, 100),
        (long)DKAdjustValue(DKKeyAvatarScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyAvatarDisplay)),
        (long)DKInteractionStoredInteger(DKKeyMusicAlpha, 100),
        (long)DKAdjustValue(DKKeyMusicScale),
        DKInteractionDisplayText(DKPrefDisplayMode(DKKeyMusicDisplay))];
    [out appendFormat:@"上移=%ldpt\n", (long)DKAdjustValue(DKKeyInteractionOffset)];
    [out appendFormat:@"可见交互栈=%lu\n", (unsigned long)gDKInteractionStacks.allObjects.count];
    for (AWEElementStackView *stack in gDKInteractionStacks.allObjects) {
        NSMutableArray<UIView *> *music = [NSMutableArray array];
        DKInteractionCollectMusic(stack, music);
        [out appendFormat:@"  %@ frame=%@ 按钮=%lu 头像=%@ 音乐=%@\n",
            NSStringFromClass(stack.class), NSStringFromCGRect(stack.frame),
            (unsigned long)DKInteractionCountClass(stack, @"AWEFeedVideoButton"),
            DKInteractionContainsClass(stack, @"AWEPlayInteractionUserProfileContainerView") ? @"有" : @"无",
            music.count ? NSStringFromClass(music.firstObject.class) : @"无"];
        NSMutableArray<UIView *> *buttons = [NSMutableArray array];
        DKInteractionCollectViews(stack, @"AWEFeedVideoButton", buttons);
        for (AWEFeedVideoButton *button in buttons) {
            [out appendFormat:@"    按钮 图标名=%@ 标签=%@ 档位=%@\n",
                button.imageNameString ?: @"", button.accessibilityLabel ?: @"",
                DKInteractionDisplayText(DKInteractionButtonDisplay(button))];
        }
    }
    return out;
}

#pragma mark - 按钮身份变化

// 图标名写好/改掉、按钮布局后按新身份重判：同步所在行移除状态并重应用外观。
// 身份常在栈布局之后才配置好（异步渲染、cell 复用），只靠栈布局会漏掉或用旧身份。
static void DKInteractionButtonIdentityChanged(AWEFeedVideoButton *button, BOOL forceSync) {
    if (!NSThread.isMainThread) return;
    Class stackClass = NSClassFromString(@"AWEElementStackView");
    UIView *row = nil;
    AWEElementStackView *stack = nil;
    for (UIView *parent = button.superview; parent; parent = parent.superview) {
        if ([parent isKindOfClass:stackClass]) { stack = (AWEElementStackView *)parent; break; }
        row = parent;
    }
    if (!stack) return;
    // 布局路径先廉价门控：行未被藏、档位与透明度都默认且没淡出过时不做栈判定。
    if (!forceSync && !row.hidden && !DKInteractionButtonNeedsApply(button)) return;
    if (!DKInteractionIsRightStack(stack)) return;
    BOOL changed = DKInteractionSyncRows(stack);
    DKInteractionApplyButton(button);
    if (changed) [stack setNeedsLayout];
}

#pragma mark - Hook

%hook AWEFeedVideoButton

- (void)setImageNameString:(NSString *)name {
    %orig;
    DKInteractionButtonIdentityChanged(self, YES);
}

- (void)setImageNameString:(NSString *)name hdrColor:(id)color {
    %orig;
    DKInteractionButtonIdentityChanged(self, YES);
}

- (void)layoutSubviews {
    %orig;
    DKInteractionButtonIdentityChanged(self, NO);
}

%end

%hook AWEDPlayerProgressContainerView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig(point, event);
    if (hit && DKInteractionStackClaimsPoint(self, point, event)) return nil;
    return hit;
}

%end

%ctor {
    DKInteractionMigrateLegacyDisplay();
    %init;
}
