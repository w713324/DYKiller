// DKChatSwipeQuote.m — 私信消息左划引用回复（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:21:14
//
// 开关：DYKillerChatSwipeQuote（DKPrefBool 读取，默认关；设置项由集成方注册）。
// 关时 pan 手势 shouldBegin 直接返回 NO，消息列表原样；hook 本身只做
// 挂手势 / 记录原生左划时刻，不改任何原生行为。
//
// 原生引用能力（audit-41.7/classes.json 核实，2026-12-28）：
//   长按菜单引用项：AWEIMMenuQuoteReplyComponent
//     -canShowItemWithMessage:context: / -didClickItemWithMessage:context:
//     （context 类型转储不可见，伪造上下文风险高，不走这条）
//   输入区引用入口：IESIMInputViewController
//     -quoteReplyMessage:keyboardShow:shoudAt:
//     -configQuoteReplyWithMessage:keyboardShow:
//     -quoteReplyMessage:keyboardShow:scene:
//     -isShowQuoteReply / -quoteReplyMessageID（触发后验证是否生效）
//   底部引用预览：AWEIMBottomQuoteReplyComponent -setupQuoteReplyWithMessage:
//     （只管预览 UI 的可能性大，发送状态在输入控制器，不单独调）
//   可引用判定：AWEIMMessage -canBeQuotedReply / -isSystemAutoMsg /
//     -recalled / -isUserCellType；cell 侧
//     AWEIMMessageBaseTableViewCell -shouldShowQuoteReplyMenuItem
//   原生左划：AWEIMMessageViewModel（及 AWEIMGiphyMessageViewModel 覆盖）
//     -leftSwipeReplyBegin / -leftSwipeReplyEnd / -leftSwipeReplyViewState
//     说明原生已有左划回复的生命周期（驱动手势不在 ObjC 转储里，疑似
//     Swift/组件层或实验分组）。本功能自加 pan，与原生并存靠两点防重复：
//     ① hook leftSwipeReplyBegin 记录时刻，1.2 秒内我们的触发直接跳过
//        （原生已在处理同一条）；② 手势开始时 containerView 已被原生
//        偏移（transform.tx 明显非零且非我们所为）则放弃本次手势。
//   消息 cell：AWEIMMessageBaseTableViewCell（无子类，组件化渲染）
//     -performCellWithViewModel: / -configWithMessage: / -message /
//     -viewModel / -containerView / -isMultiselect 均在。
//   输入控制器定位：AWEIMMessageBaseViewController /
//     AWEIMMessageListViewController 的 -getInputViewController、
//     AWEIMMessageBaseViewController -inputVC 均在；另沿响应链兜底。
//
// 触发链（逐级验证、生效即停）：shoudAt 版（带群聊 @）→ config 版 →
// scene:0 版。每级调用前核对方法签名编码，调用后以 isShowQuoteReply /
// quoteReplyMessageID 是否变化判断是否真生效，没生效才试下一级，
// 避免重复设置引用。classes.json 无类型编码，签名不符就不调、只记日志。
//
// 手势：pan 挂在 cell 上，shouldBegin 做方向锁定（左向且横向占优）
// 与可引用/多选/编辑态/输入控制器存在性检查；与表格纵向滚动靠方向
// 锁定分工，不要求滚动手势失败、不延迟点击。左划时 containerView
// 跟手偏移（阈值 56pt，超出橡皮筋），右侧露出引用徽标，过阈值震动
// 一次；松手过阈值（或快速左甩）触发原生引用，容器弹簧回弹。
// 纯本地：不联网、不上报、不采集 UDID。无液态玻璃 / iOS 26 API。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#import "DKUtils.h"

static NSString *const DKQOKeyChatSwipeQuote = @"DYKillerChatSwipeQuote";

static const CGFloat DKQOTriggerOffset = 56.0;   // 过此左划距离松手触发
static const CGFloat DKQOMaxOffset = 84.0;       // 跟手偏移上限（橡皮筋后）
static const NSTimeInterval DKQONativeDedupeWindow = 1.2;

#pragma mark - 日志

static void DKQOlog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void DKQOlog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller ChatQuote] %@", message);
}

static BOOL DKQOEnabled(void) { return DKPrefBool(DKQOKeyChatSwipeQuote); }

#pragma mark - 签名核对与防御式 swizzle（自带实现，DKQO 前缀）

// 签名归一：去掉偏移数字与限定符、去掉 @"ClassName" 的类名部分。
static void DKQONormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
    NSUInteger length = 0;
    for (const char *p = encoding; *p && length < capacity - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') {
            while (*++p && *p != '"') {}
            continue;
        }
        out[length++] = ch;
    }
    out[length] = '\0';
}

// 与期望形态比较：'B' 兼容 BOOL 的 B/c 编码，'q' 兼容任意整型枚举编码。
static BOOL DKQOMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKQONormalizeEncoding(encoding, normalized, sizeof(normalized));
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char actual = normalized[i], want = expected[i];
        if (actual == want) continue;
        if (want == 'B' && (actual == 'B' || actual == 'c')) continue;
        if (want == 'q' && strchr("cCsSiIlLqQ", actual)) continue;
        return NO;
    }
    return YES;
}

static BOOL DKQOSelectorMatches(id object, SEL selector, const char *expected) {
    if (!object || !selector) return NO;
    return DKQOMethodMatches(class_getInstanceMethod(object_getClass(object), selector), expected);
}

// 手动 swizzle：先 class_addMethod 防改到父类，失败才 method_setImplementation。
// 同类同 selector 重复调用直接返回 YES；类未加载/方法不存在/签名不符返回 NO。
static BOOL DKQOHook(Class cls, SEL selector, IMP replacement, IMP *original, const char *signature) {
    if (!cls || !selector || !replacement || !original) return NO;
    static NSMutableSet<NSString *> *installed;
    static NSMutableSet<NSString *> *logged;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        installed = [NSMutableSet set];
        logged = [NSMutableSet set];
    });
    @synchronized (installed) {
        NSString *key = [NSString stringWithFormat:@"%s.%s", class_getName(cls), sel_getName(selector)];
        if ([installed containsObject:key]) return YES;
        Method method = class_getInstanceMethod(cls, selector);
        if (!DKQOMethodMatches(method, signature)) {
            if (![logged containsObject:key]) {
                [logged addObject:key];
                DKQOlog(@"hook 跳过（方法不存在或签名不符）: %@ 期望 %s 实际 %s",
                        key, signature ?: "?", method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) {
            [installed addObject:key];
            return YES;
        }
        *original = previous;
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
        }
        [installed addObject:key];
        return YES;
    }
}

#pragma mark - 动态读字段（签名核对后才调用）

static id DKQOObjectGetter(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!DKQOSelectorMatches(object, selector, "@@:")) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// BOOL getter：读到写入 *out 返回 YES；方法不存在/签名不符返回 NO（调用方决定缺省）。
static BOOL DKQOBoolGetter(id object, NSString *name, BOOL *out) {
    SEL selector = NSSelectorFromString(name);
    if (!DKQOSelectorMatches(object, selector, "B@:")) return NO;
    @try {
        if (out) *out = ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL DKQOIsKind(id object, NSString *className) {
    Class cls = NSClassFromString(className);
    return cls && [object isKindOfClass:cls];
}

static NSString *DKQOIdentifierString(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

#pragma mark - 消息与可引用判定

// cell.message 优先，取不到退 viewModel.message；要求是 AWEIMMessage
//（类未加载时放宽为任意非空对象，靠后续签名核对兜底）。
static id DKQOMessageForCell(id cell, id *outViewModel) {
    id viewModel = DKQOObjectGetter(cell, @"viewModel");
    if (outViewModel) *outViewModel = viewModel;
    id message = DKQOObjectGetter(cell, @"message");
    if (!message && viewModel) message = DKQOObjectGetter(viewModel, @"message");
    if (!message) return nil;
    Class messageClass = NSClassFromString(@"AWEIMMessage");
    if (messageClass && ![message isKindOfClass:messageClass]) {
        id vmMessage = viewModel ? DKQOObjectGetter(viewModel, @"message") : nil;
        if (vmMessage && [vmMessage isKindOfClass:messageClass]) return vmMessage;
        return nil;
    }
    return message;
}

// 只对可引用消息生效：原生 canBeQuotedReply 为主判定，系统消息/已撤回/
// 非用户 cell 类型直接排除。cell 侧 shouldShowQuoteReplyMenuItem 仅作
// 参考（其是否依赖长按菜单上下文转储不可见，若它在菜单外恒为 NO，
// 以它为门会让功能整体失效；两者不一致时记日志供真机核对）。
static BOOL DKQOIsQuotable(id cell, id message) {
    if (!message) return NO;
    BOOL flag = NO;
    if (DKQOBoolGetter(message, @"isSystemAutoMsg", &flag) && flag) return NO;
    if (DKQOBoolGetter(message, @"recalled", &flag) && flag) return NO;
    if (DKQOBoolGetter(message, @"isUserCellType", &flag) && !flag) return NO;

    BOOL canQuote = NO;
    BOOL hasCanQuote = DKQOBoolGetter(message, @"canBeQuotedReply", &canQuote);
    BOOL cellGate = NO;
    BOOL hasCellGate = DKQOBoolGetter(cell, @"shouldShowQuoteReplyMenuItem", &cellGate);
    if (hasCanQuote && hasCellGate && canQuote != cellGate) {
        static NSTimeInterval lastLogAt;
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        if (now - lastLogAt > 5) {
            lastLogAt = now;
            DKQOlog(@"可引用判定不一致: canBeQuotedReply=%d cell.shouldShowQuoteReplyMenuItem=%d（以 canBeQuotedReply 为准）",
                    canQuote, cellGate);
        }
    }
    if (hasCanQuote) return canQuote;
    if (hasCellGate) return cellGate;
    return NO; // 两个原生判定都读不到：宁可不触发，不猜
}

#pragma mark - 输入控制器定位

// 普通聊天输入控制器校验：须是 IESIMInputViewController（或至少带原生
// 引用入口），公司会话 / POI / 作品详情 / 图文详情内的输入页排除
//（与现有聊天输入功能组同一口径，四个标志均已核实存在）。
static id DKQOValidateInputVC(id candidate) {
    if (!candidate) return nil;
    if (!DKQOIsKind(candidate, @"IESIMInputViewController") &&
        !DKQOSelectorMatches(candidate, NSSelectorFromString(@"configQuoteReplyWithMessage:keyboardShow:"), "v@:@B")) {
        return nil;
    }
    BOOL flag = NO;
    if (DKQOBoolGetter(candidate, @"isCompanyChat", &flag) && flag) return nil;
    if (DKQOBoolGetter(candidate, @"isShowingInPOIIMConversationViewController", &flag) && flag) return nil;
    if (DKQOBoolGetter(candidate, @"isShowingInFeedDetailViewController", &flag) && flag) return nil;
    if (DKQOBoolGetter(candidate, @"isShowingInImageVideoDisplayViewController", &flag) && flag) return nil;
    return candidate;
}

static id DKQOInputVCFromController(UIViewController *controller) {
    if (!controller) return nil;
    id direct = DKQOValidateInputVC(controller);
    if (direct) return direct;
    id viaGetter = DKQOValidateInputVC(DKQOObjectGetter(controller, @"getInputViewController"));
    if (viaGetter) return viaGetter;
    id viaProperty = DKQOValidateInputVC(DKQOObjectGetter(controller, @"inputVC"));
    if (viaProperty) return viaProperty;
    for (UIViewController *child in controller.childViewControllers) {
        id found = DKQOValidateInputVC(child);
        if (found) return found;
    }
    return nil;
}

// 沿响应链找聊天页输入控制器；找不到说明不在普通私信聊天页，不触发。
static id DKQOFindInputVC(UIView *view) {
    for (UIResponder *node = view; node; node = node.nextResponder) {
        if (![node isKindOfClass:UIViewController.class]) continue;
        id found = DKQOInputVCFromController((UIViewController *)node);
        if (found) return found;
        UIViewController *parent = ((UIViewController *)node).parentViewController;
        if (parent) {
            found = DKQOInputVCFromController(parent);
            if (found) return found;
        }
    }
    return nil;
}

#pragma mark - 触发原生引用

static char kDKQONativeSwipeKey;

// 原生左划刚开始过（同一 VM）：原生在处理，跳过我们的触发防重复引用。
static BOOL DKQONativeSwipeRecent(id viewModel) {
    if (!viewModel) return NO;
    NSDate *date = objc_getAssociatedObject(viewModel, &kDKQONativeSwipeKey);
    return date && [[NSDate date] timeIntervalSinceDate:date] < DKQONativeDedupeWindow;
}

static BOOL DKQOQuoteIsShowing(id inputVC, NSString *beforeID, NSString *messageID) {
    BOOL showing = NO;
    BOOL hasShowing = DKQOBoolGetter(inputVC, @"isShowQuoteReply", &showing);
    NSString *currentID = DKQOIdentifierString(DKQOObjectGetter(inputVC, @"quoteReplyMessageID"));
    if (currentID.length && messageID.length && [currentID isEqualToString:messageID]) return YES;
    if (hasShowing && showing) {
        // 触发前没在引用、现在在引用 → 生效；触发前已在引用别条且 ID
        // 已变化 → 已替换；ID 读不到时以 showing 为准（不再试下一级，
        // 避免重复设置）。
        if (!beforeID.length) return YES;
        if (!currentID.length) return YES;
        return ![currentID isEqualToString:beforeID];
    }
    return NO;
}

static void DKQOTriggerQuote(id cell, id message, id viewModel) {
    if (!DKQOEnabled() || !message) return;
    if (DKQONativeSwipeRecent(viewModel)) {
        DKQOlog(@"原生左划已在处理同一条消息，跳过重复触发");
        return;
    }
    id inputVC = DKQOFindInputVC(cell);
    if (!inputVC) {
        DKQOlog(@"未找到普通聊天输入控制器，左划引用不触发");
        return;
    }
    NSString *messageID = DKQOIdentifierString(DKQOObjectGetter(message, @"serverMessageID"))
        ?: DKQOIdentifierString(DKQOObjectGetter(message, @"messageID"));
    NSString *beforeID = DKQOIdentifierString(DKQOObjectGetter(inputVC, @"quoteReplyMessageID"));

    // 一级：quoteReplyMessage:keyboardShow:shoudAt:（带群聊 @，最接近长按菜单引用）
    SEL shoudAt = NSSelectorFromString(@"quoteReplyMessage:keyboardShow:shoudAt:");
    if (DKQOSelectorMatches(inputVC, shoudAt, "v@:@BB")) {
        @try {
            ((void (*)(id, SEL, id, BOOL, BOOL))objc_msgSend)(inputVC, shoudAt, message, YES, YES);
        } @catch (NSException *exception) {
            DKQOlog(@"quoteReplyMessage:keyboardShow:shoudAt: 异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已触发（shoudAt 入口）");
            return;
        }
    }
    // 二级：configQuoteReplyWithMessage:keyboardShow:
    SEL config = NSSelectorFromString(@"configQuoteReplyWithMessage:keyboardShow:");
    if (DKQOSelectorMatches(inputVC, config, "v@:@B")) {
        @try {
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(inputVC, config, message, YES);
        } @catch (NSException *exception) {
            DKQOlog(@"configQuoteReplyWithMessage:keyboardShow: 异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已触发（config 入口）");
            return;
        }
    }
    // 三级：quoteReplyMessage:keyboardShow:scene:（scene 枚举值转储不可见，传 0 兜底）
    SEL scene = NSSelectorFromString(@"quoteReplyMessage:keyboardShow:scene:");
    if (DKQOSelectorMatches(inputVC, scene, "v@:@Bq")) {
        @try {
            ((void (*)(id, SEL, id, BOOL, NSInteger))objc_msgSend)(inputVC, scene, message, YES, 0);
        } @catch (NSException *exception) {
            DKQOlog(@"quoteReplyMessage:keyboardShow:scene: 异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已触发（scene 入口）");
            return;
        }
    }
    DKQOlog(@"左划引用未生效：三个原生入口均未让引用预览出现（messageID=%@）", messageID ?: @"?");
}

#pragma mark - 每 cell 的手势状态

@interface DKQOSwipeState : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UITableViewCell *cell;
@property (nonatomic, weak) UIPanGestureRecognizer *pan;
@property (nonatomic, weak) UIView *badge;
@property (nonatomic, weak) UIView *movingView;
@property (nonatomic, strong) id gestureMessage;
@property (nonatomic, strong) id gestureViewModel;
@property (nonatomic) CGAffineTransform originalTransform;
@property (nonatomic) CGFloat appliedOffset;
@property (nonatomic) BOOL nativeConflict;
@property (nonatomic) BOOL crossedThreshold;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
- (void)resetVisualsAnimated:(BOOL)animated;
@end

@implementation DKQOSwipeState

- (UIView *)ensureBadgeBelow:(UIView *)movingView {
    UIView *host = movingView.superview ?: self.cell.contentView;
    if (!host) return nil;
    UIView *badge = self.badge;
    if (!badge || badge.superview != host) {
        [badge removeFromSuperview];
        badge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 34, 34)];
        badge.layer.cornerRadius = 17;
        badge.clipsToBounds = YES;
        badge.backgroundColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        badge.alpha = 0;
        badge.userInteractionEnabled = NO;
        UIImage *icon = [UIImage systemImageNamed:@"arrowshape.turn.up.left.fill"];
        if (icon) {
            UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
            iconView.tintColor = UIColor.whiteColor;
            iconView.contentMode = UIViewContentModeScaleAspectFit;
            iconView.frame = CGRectInset(badge.bounds, 8, 8);
            iconView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [badge addSubview:iconView];
        } else {
            UILabel *label = [[UILabel alloc] initWithFrame:badge.bounds];
            label.text = @"引用";
            label.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
            label.textColor = UIColor.whiteColor;
            label.textAlignment = NSTextAlignmentCenter;
            label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [badge addSubview:label];
        }
        if (movingView.superview == host) {
            [host insertSubview:badge belowSubview:movingView];
        } else {
            [host addSubview:badge];
        }
        self.badge = badge;
    }
    CGFloat hostWidth = host.bounds.size.width;
    CGFloat hostHeight = host.bounds.size.height;
    badge.frame = CGRectMake(hostWidth - 46, (hostHeight - 34) / 2.0, 34, 34);
    return badge;
}

- (void)resetVisualsAnimated:(BOOL)animated {
    UIView *movingView = self.movingView;
    UIView *badge = self.badge;
    CGAffineTransform original = self.originalTransform;
    BOOL restore = movingView && self.appliedOffset != 0;
    self.appliedOffset = 0;
    self.crossedThreshold = NO;
    self.nativeConflict = NO;
    if (!animated) {
        if (restore) movingView.transform = original;
        badge.alpha = 0;
        return;
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.6
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        if (restore) movingView.transform = original;
        badge.alpha = 0;
    } completion:nil];
}

#pragma mark UIGestureRecognizerDelegate

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (!DKQOEnabled()) return NO;
    // 滑杆/开关/文本编辑/嵌套横向滚动区上的触摸不接管（音频进度、图集等）。
    for (UIView *view = touch.view; view && view != self.cell; view = view.superview) {
        if ([view isKindOfClass:UISlider.class] || [view isKindOfClass:UISwitch.class] ||
            [view isKindOfClass:UITextView.class] || [view isKindOfClass:UITextField.class]) {
            return NO;
        }
        if ([view isKindOfClass:UIScrollView.class] && ![view isKindOfClass:UITableView.class]) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (!DKQOEnabled() || !self.cell.window) return NO;
    BOOL multiselect = NO;
    if (DKQOBoolGetter(self.cell, @"isMultiselect", &multiselect) && multiselect) return NO;
    for (UIView *view = self.cell.superview; view; view = view.superview) {
        if ([view isKindOfClass:UITableView.class]) {
            if (((UITableView *)view).isEditing) return NO;
            break;
        }
    }
    // 方向锁定：左向且横向占优才接管，纵向滚动不抢。
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    CGPoint velocity = [pan velocityInView:self.cell];
    CGPoint translation = [pan translationInView:self.cell];
    BOOL velocityOK = velocity.x < -30 && fabs(velocity.x) > fabs(velocity.y) * 1.4;
    BOOL translationOK = translation.x < -6 && fabs(translation.x) > fabs(translation.y) * 1.4;
    if (!velocityOK && !translationOK) return NO;

    id viewModel = nil;
    id message = DKQOMessageForCell(self.cell, &viewModel);
    if (!DKQOIsQuotable(self.cell, message)) return NO;
    if (!DKQOFindInputVC(self.cell)) return NO; // 不在普通私信聊天页
    self.gestureMessage = message;
    self.gestureViewModel = viewModel;
    return YES;
}

// 不与滚动/长按同时识别：方向锁定决定归谁，避免左划时列表还纵向漂移。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

#pragma mark Pan 处理

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UITableViewCell *cell = self.cell;
    if (!cell) return;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            if (!self.gestureMessage) {
                id viewModel = nil;
                self.gestureMessage = DKQOMessageForCell(cell, &viewModel);
                self.gestureViewModel = viewModel;
            }
            UIView *movingView = DKQOObjectGetter(cell, @"containerView");
            if (![movingView isKindOfClass:UIView.class]) movingView = cell.contentView;
            self.movingView = movingView;
            self.originalTransform = movingView.transform;
            self.appliedOffset = 0;
            self.crossedThreshold = NO;
            // containerView 已被原生左划偏移：放弃本次，不与原生抢 transform。
            self.nativeConflict = fabs(movingView.transform.tx) > 4;
            if (!self.nativeConflict) [self ensureBadgeBelow:movingView];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (self.nativeConflict || !self.movingView) break;
            CGFloat tx = [pan translationInView:cell].x;
            CGFloat offset;
            if (tx >= 0) {
                offset = 0; // 只左划，右拖不动
            } else if (tx >= -DKQOTriggerOffset) {
                offset = tx;
            } else {
                offset = -DKQOTriggerOffset + (tx + DKQOTriggerOffset) * 0.35; // 橡皮筋
            }
            offset = MAX(offset, -DKQOMaxOffset);
            self.appliedOffset = offset;
            CGAffineTransform transform = self.originalTransform;
            transform.tx += offset;
            self.movingView.transform = transform;

            CGFloat progress = MIN(1.0, fabs(offset) / DKQOTriggerOffset);
            UIView *badge = [self ensureBadgeBelow:self.movingView];
            badge.alpha = progress;
            CGFloat scale = 0.7 + 0.3 * progress;
            badge.transform = CGAffineTransformMakeScale(scale, scale);
            badge.backgroundColor = progress >= 1.0
                ? [UIColor colorWithRed:0.996 green:0.173 blue:0.333 alpha:1.0]
                : [UIColor colorWithWhite:0.55 alpha:1.0];
            if (progress >= 1.0 && !self.crossedThreshold) {
                self.crossedThreshold = YES;
                UIImpactFeedbackGenerator *feedback =
                    [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
                [feedback impactOccurred];
            } else if (progress < 1.0) {
                self.crossedThreshold = NO;
            }
            break;
        }
        case UIGestureRecognizerStateEnded: {
            CGFloat tx = [pan translationInView:cell].x;
            CGFloat vx = [pan velocityInView:cell].x;
            BOOL shouldTrigger = !self.nativeConflict && DKQOEnabled() &&
                (self.appliedOffset <= -DKQOTriggerOffset || (tx <= -36 && vx < -600));
            id message = self.gestureMessage;
            id viewModel = self.gestureViewModel;
            [self resetVisualsAnimated:YES];
            self.gestureMessage = nil;
            self.gestureViewModel = nil;
            if (shouldTrigger && message && DKQOIsQuotable(cell, message)) {
                DKQOTriggerQuote(cell, message, viewModel);
            }
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            [self resetVisualsAnimated:YES];
            self.gestureMessage = nil;
            self.gestureViewModel = nil;
            break;
        }
        default:
            break;
    }
}

@end

#pragma mark - 挂手势

static char kDKQOStateKey;

static DKQOSwipeState *DKQOStateForCell(UITableViewCell *cell, BOOL create) {
    DKQOSwipeState *state = objc_getAssociatedObject(cell, &kDKQOStateKey);
    if (!state && create) {
        state = [DKQOSwipeState new];
        state.cell = cell;
        objc_setAssociatedObject(cell, &kDKQOStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static void DKQOAttachToCell(id cellObject) {
    if (![cellObject isKindOfClass:UITableViewCell.class]) return;
    UITableViewCell *cell = cellObject;
    DKQOSwipeState *state = DKQOStateForCell(cell, YES);
    // cell 复用绑定新消息：清掉上条的视觉残留（只还原我们改过的 transform）。
    if (state.pan.state != UIGestureRecognizerStateBegan &&
        state.pan.state != UIGestureRecognizerStateChanged) {
        [state resetVisualsAnimated:NO];
        state.gestureMessage = nil;
        state.gestureViewModel = nil;
    }
    if (state.pan) return;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:state
                                                                          action:@selector(handlePan:)];
    pan.delegate = state;
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = YES;    // 左划成立后取消子视图触摸（防按钮/长按残留）
    pan.delaysTouchesBegan = NO;       // 不延迟点击/长按
    pan.delaysTouchesEnded = NO;
    [cell addGestureRecognizer:pan];
    state.pan = pan;
}

#pragma mark - Hooks

static void (*DKQOOrigPerformCell)(id, SEL, id);
static void (*DKQOOrigConfigMessage)(id, SEL, id);
static void (*DKQOOrigLeftSwipeBegin)(id, SEL);
static void (*DKQOOrigLeftSwipeEnd)(id, SEL);
static void (*DKQOOrigGiphyLeftSwipeBegin)(id, SEL);
static void (*DKQOOrigGiphyLeftSwipeEnd)(id, SEL);

static void DKQOPerformCellHook(id cell, SEL selector, id viewModel) {
    DKQOOrigPerformCell(cell, selector, viewModel);
    DKQOAttachToCell(cell);
}

static void DKQOConfigMessageHook(id cell, SEL selector, id message) {
    DKQOOrigConfigMessage(cell, selector, message);
    DKQOAttachToCell(cell);
}

// 只记录原生左划时刻供防重复，不改变原生行为。
static void DKQOMarkNativeSwipe(id viewModel) {
    if (viewModel) {
        objc_setAssociatedObject(viewModel, &kDKQONativeSwipeKey, [NSDate date],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void DKQOLeftSwipeBeginHook(id viewModel, SEL selector) {
    DKQOMarkNativeSwipe(viewModel);
    DKQOOrigLeftSwipeBegin(viewModel, selector);
}
static void DKQOLeftSwipeEndHook(id viewModel, SEL selector) {
    DKQOOrigLeftSwipeEnd(viewModel, selector);
}
static void DKQOGiphyLeftSwipeBeginHook(id viewModel, SEL selector) {
    DKQOMarkNativeSwipe(viewModel);
    DKQOOrigGiphyLeftSwipeBegin(viewModel, selector);
}
static void DKQOGiphyLeftSwipeEndHook(id viewModel, SEL selector) {
    DKQOOrigGiphyLeftSwipeEnd(viewModel, selector);
}

#pragma mark - 安装

static void DKQOInstall(void) {
    Class cellClass = NSClassFromString(@"AWEIMMessageBaseTableViewCell");
    if (!cellClass) return; // 类未加载，等补装回调
    BOOL ok = YES;
    ok &= DKQOHook(cellClass, NSSelectorFromString(@"performCellWithViewModel:"),
                   (IMP)DKQOPerformCellHook, (IMP *)&DKQOOrigPerformCell, "v@:@");
    ok &= DKQOHook(cellClass, NSSelectorFromString(@"configWithMessage:"),
                   (IMP)DKQOConfigMessageHook, (IMP *)&DKQOOrigConfigMessage, "v@:@");
    // 原生左划记录是防重复的辅助口，装不上不算模块失败（仍有 transform 冲突检测）。
    Class viewModelClass = NSClassFromString(@"AWEIMMessageViewModel");
    DKQOHook(viewModelClass, NSSelectorFromString(@"leftSwipeReplyBegin"),
             (IMP)DKQOLeftSwipeBeginHook, (IMP *)&DKQOOrigLeftSwipeBegin, "v@:");
    DKQOHook(viewModelClass, NSSelectorFromString(@"leftSwipeReplyEnd"),
             (IMP)DKQOLeftSwipeEndHook, (IMP *)&DKQOOrigLeftSwipeEnd, "v@:");
    Class giphyClass = NSClassFromString(@"AWEIMGiphyMessageViewModel");
    DKQOHook(giphyClass, NSSelectorFromString(@"leftSwipeReplyBegin"),
             (IMP)DKQOGiphyLeftSwipeBeginHook, (IMP *)&DKQOOrigGiphyLeftSwipeBegin, "v@:");
    DKQOHook(giphyClass, NSSelectorFromString(@"leftSwipeReplyEnd"),
             (IMP)DKQOGiphyLeftSwipeEndHook, (IMP *)&DKQOOrigGiphyLeftSwipeEnd, "v@:");
    DKQOlog(@"左划引用 hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
}

// 目标类可能在 constructor 时还没加载：新 bundle 加载或回前台时补装（幂等）。
static void DKQORetryInstallOnLoad(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKQOInstall(); });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                        object:nil queue:nil usingBlock:retry];
    });
}

__attribute__((constructor)) static void DKQOConstructor(void) {
    DKQOInstall();
    DKQORetryInstallOnLoad();
}
