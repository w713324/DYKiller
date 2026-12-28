// DKChatTimeLabel.m — 私聊消息时间标签（基线抖音 41.7.0）。
// 版本日期: 2026-12-28 18:10:00
//
// 开关：DYKillerChatTimeLabel（默认关）。开时每条真实聊天消息气泡旁
// 显示小时间标签：发出的贴气泡左侧、收到的贴气泡右侧（底对齐），
// 旁边空间不足时落到气泡下方（不越出 cell 边界）。不改行高、不动
// 原生时间提示（与原生居中时间可并存）。系统提示/通知/撤回/评价等
// 非消息行不加。格式智能日期：今天 HH:mm、昨天「昨天 HH:mm」、
// 今年 MM-dd HH:mm、更早 yyyy-MM-dd HH:mm。
//
// 参考社区同类插件气泡时间标签的字段口径（时间戳字段优先序、
// currentContext.message/messageViewModel 取消息、气泡锚点类名评分），
// 本文件为独立精简重写：不预留时间行高、不做位置/字号/颜色自定义。
// 挂载口与左划引用一致：list VC willDisplayCell 为主，
// AWEIMReusableCommonCell renderWithHolder:/layoutSubviews 补更新
// （气泡 frame 在 layout 后才定），prepareForReuse 藏标签防串行。
// 纯本地：不联网、不上报、不采集 UDID。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <math.h>

static NSString *const DKCTKeyChatTimeLabel = @"DYKillerChatTimeLabel";

#pragma mark - 消息与时间戳解析

static NSTimeInterval DKCTNormalized(double value) {
    if (!isfinite(value) || value <= 0) return 0;
    for (unsigned i = 0; i < 3 && value > 100000000000.0; i++) value /= 1000.0;
    if (value < 978307200.0) return 0;                    // 2001 年前视为脏数据
    if (value > NSDate.date.timeIntervalSince1970 + 86400) return 0;
    return value;
}

static NSTimeInterval DKCTTimestamp(id object) {
    if (!object) return 0;
    for (NSString *key in @[@"serverCreatedAt", @"createdAt", @"createTime",
                            @"clientCreatedAt", @"localCreatedAt", @"create_time",
                            @"sendTime", @"timestamp"]) {
        id value = DKCERead(object, key);
        double seconds = 0;
        if ([value isKindOfClass:NSDate.class]) seconds = [value timeIntervalSince1970];
        else if ([value isKindOfClass:NSNumber.class] && [value class] != [@YES class])
            seconds = [value doubleValue];
        else if ([value isKindOfClass:NSString.class]) {
            NSScanner *scanner = [NSScanner scannerWithString:value];
            if (![scanner scanDouble:&seconds] || !scanner.isAtEnd) continue;
        } else continue;
        NSTimeInterval stamp = DKCTNormalized(seconds);
        if (stamp > 0) return stamp;
    }
    return 0;
}

// 系统/通知/评价等非真实消息行不加标签（类名与标志双判）。
static BOOL DKCTExcluded(id object) {
    if (!object) return NO;
    for (Class cls = [object class]; cls && cls != NSObject.class; cls = [cls superclass]) {
        NSString *name = NSStringFromClass(cls);
        for (NSString *part in @[@"SystemMessage", @"NoticeMessage", @"DividingLine",
                                 @"RecallMessage", @"Evaluate", @"RatingMsg",
                                 @"SystemMsg", @"StrongNotice", @"GroupNotice"])
            if ([name containsString:part]) return YES;
    }
    for (NSString *key in @[@"isSystemType", @"isSystemMessage"]) {
        id flag = DKCERead(object, key);
        if ([flag isKindOfClass:NSNumber.class] && [flag boolValue]) return YES;
    }
    return NO;
}

static NSString *DKCTFormat(NSTimeInterval stamp) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:stamp];
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    if ([calendar isDateInToday:date]) {
        formatter.dateFormat = @"HH:mm";
        return [formatter stringFromDate:date];
    }
    if ([calendar isDateInYesterday:date]) {
        formatter.dateFormat = @"HH:mm";
        return [NSString stringWithFormat:@"昨天 %@", [formatter stringFromDate:date]];
    }
    NSInteger year = [calendar component:NSCalendarUnitYear fromDate:date];
    NSInteger thisYear = [calendar component:NSCalendarUnitYear fromDate:NSDate.date];
    formatter.dateFormat = year == thisYear ? @"MM-dd HH:mm" : @"yyyy-MM-dd HH:mm";
    return [formatter stringFromDate:date];
}

#pragma mark - 气泡锚点

// 气泡候选评分：形状/渐变气泡 > 文本内容 > 表情/贴纸 > 图片 > 文字标签。
// 头像/昵称/引用卡/已读状态等附件不作锚点。
static NSInteger DKCTAnchorScore(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    for (NSString *part in @[@"Avatar", @"Portrait", @"Nickname", @"NameLabel",
                             @"Quote", @"Reference", @"ReplyCard", @"Header",
                             @"Footer", @"TimeLabel", @"ReadStatus"])
        if ([name containsString:part]) return -1;
    if ([name isEqualToString:@"AWEIMShapeView"] ||
        [name containsString:@"MessageBubbleGradient"]) return 160;
    if ([name containsString:@"TextContent"] || [name containsString:@"RichText"]) return 145;
    if ([name containsString:@"Sticker"] || [name containsString:@"Emoticon"] ||
        [name containsString:@"Emoji"] || [name containsString:@"Giphy"]) return 140;
    if ([name containsString:@"Bubble"]) return 100;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image &&
        view.bounds.size.height >= 25) return 35;
    if ([view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length) return 20;
    return 0;
}

static void DKCTFindAnchor(UIView *view, UIView *content, UILabel *ownLabel,
                           NSUInteger *budget, NSInteger *bestScore, UIView **best) {
    if (!view || !*budget || view.hidden || view.alpha < 0.01 || view == ownLabel) return;
    (*budget)--;
    NSInteger score = DKCTAnchorScore(view);
    if (score < 0) return; // 附件子树整体跳过
    if (score > 0 && score >= *bestScore && view != content) {
        CGRect frame = [view convertRect:view.bounds toView:content];
        if (!CGRectIsNull(frame) && frame.size.width > 8 && frame.size.height > 8 &&
            frame.size.width <= content.bounds.size.width + 0.5 &&
            CGRectIntersectsRect(content.bounds, frame)) {
            if (score > *bestScore || !*best) {
                *bestScore = score;
                *best = view;
            }
        }
    }
    for (UIView *child in view.subviews)
        DKCTFindAnchor(child, content, ownLabel, budget, bestScore, best);
}

#pragma mark - 标签更新

static char kDKCTLabelKey;
static char kDKCTUpdatingKey;

static void DKCTUpdateCell(UITableViewCell *cell) {
    if (![cell isKindOfClass:UITableViewCell.class]) return;
    UILabel *label = objc_getAssociatedObject(cell, &kDKCTLabelKey);
    if (!DKPrefBool(DKCTKeyChatTimeLabel)) {
        label.hidden = YES;
        return;
    }
    if (objc_getAssociatedObject(cell, &kDKCTUpdatingKey)) return;

    id context = DKCERead(cell, @"currentContext");
    id viewModel = DKCERead(context, @"messageViewModel") ?:
                   DKCERead(cell, @"viewModel") ?:
                   DKCERead(cell, @"messageViewModel");
    id message = DKCERead(context, @"message") ?:
                 DKCERead(viewModel, @"iesMessage") ?:
                 DKCERead(viewModel, @"message") ?:
                 DKCERead(DKCERead(viewModel, @"componentContext"), @"message") ?:
                 DKCERead(cell, @"message");
    if (DKCTExcluded(cell) || DKCTExcluded(viewModel) || DKCTExcluded(message)) {
        label.hidden = YES;
        return;
    }
    NSTimeInterval stamp = DKCTTimestamp(message);
    if (!stamp) stamp = DKCTTimestamp(viewModel);
    if (!stamp) {
        label.hidden = YES;
        return;
    }

    UIView *content = cell.contentView;
    if (!content || content.bounds.size.width < 40) {
        label.hidden = YES;
        return;
    }
    if (!label) {
        label = [UILabel new];
        label.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
        label.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        label.userInteractionEnabled = NO;
        label.isAccessibilityElement = YES;
        objc_setAssociatedObject(cell, &kDKCTLabelKey, label,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (label.superview != content) [content addSubview:label];
    NSString *text = DKCTFormat(stamp);
    if (![label.text isEqualToString:text]) {
        label.text = text;
        label.accessibilityLabel = text;
    }
    CGSize size = [label sizeThatFits:CGSizeMake(160, 16)];
    size.width = ceil(size.width) + 2;
    size.height = ceil(size.height);

    NSUInteger budget = 400;
    NSInteger bestScore = 0;
    UIView *anchor = nil;
    DKCTFindAnchor(content, content, label, &budget, &bestScore, &anchor);
    if (!anchor) {
        label.hidden = YES;
        return;
    }
    CGRect bubble = [anchor convertRect:anchor.bounds toView:content];
    CGFloat cellWidth = content.bounds.size.width;
    CGFloat cellHeight = content.bounds.size.height;
    BOOL outgoing = CGRectGetMidX(bubble) > cellWidth / 2.0;
    CGFloat x, y = CGRectGetMaxY(bubble) - size.height;
    if (outgoing) {
        x = CGRectGetMinX(bubble) - size.width - 6;
        if (x < 4) { // 旁边放不下：落到气泡下方左对齐
            x = MAX(4, CGRectGetMinX(bubble));
            y = CGRectGetMaxY(bubble) + 2;
        }
    } else {
        x = CGRectGetMaxX(bubble) + 6;
        if (x + size.width > cellWidth - 4) {
            x = MIN(MAX(4, CGRectGetMinX(bubble)), cellWidth - size.width - 4);
            y = CGRectGetMaxY(bubble) + 2;
        }
    }
    y = MIN(MAX(0, y), MAX(0, cellHeight - size.height));
    objc_setAssociatedObject(cell, &kDKCTUpdatingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    label.frame = CGRectMake(round(x), round(y), size.width, size.height);
    label.hidden = NO;
    [content bringSubviewToFront:label];
    objc_setAssociatedObject(cell, &kDKCTUpdatingKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Hooks

static void (*DKCTOrigWillDisplayCell)(id, SEL, id, id, id);
static void (*DKCTOrigRenderWithHolder)(id, SEL, id);
static void (*DKCTOrigPrepareForReuse)(id, SEL);
static void (*DKCTOrigCommonLayout)(id, SEL);
static void (*DKCTOrigBaseLayout)(id, SEL);
static void (*DKCTOrigConfigMessage)(id, SEL, id);

static void DKCTWillDisplayCellHook(id controller, SEL selector, id table, id cell, id path) {
    DKCTOrigWillDisplayCell(controller, selector, table, cell, path);
    DKCTUpdateCell(cell);
    // 气泡 frame 可能在下一轮 layout 才定，补一次。
    __weak UITableViewCell *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{ DKCTUpdateCell(weakCell); });
}
static void DKCTRenderWithHolderHook(id cell, SEL selector, id holder) {
    DKCTOrigRenderWithHolder(cell, selector, holder);
    DKCTUpdateCell(cell);
}
static void DKCTPrepareForReuseHook(id cell, SEL selector) {
    UILabel *label = objc_getAssociatedObject(cell, &kDKCTLabelKey);
    label.hidden = YES;
    DKCTOrigPrepareForReuse(cell, selector);
}
static void DKCTCommonLayoutHook(id cell, SEL selector) {
    DKCTOrigCommonLayout(cell, selector);
    DKCTUpdateCell(cell);
}
static void DKCTBaseLayoutHook(id cell, SEL selector) {
    DKCTOrigBaseLayout(cell, selector);
    DKCTUpdateCell(cell);
}
static void DKCTConfigMessageHook(id cell, SEL selector, id message) {
    DKCTOrigConfigMessage(cell, selector, message);
    DKCTUpdateCell(cell);
}

static void DKCTInstall(void) {
    DKCEHook(NSClassFromString(@"AWEIMMessageListViewController"),
             NSSelectorFromString(@"tableView:willDisplayCell:forRowAtIndexPath:"),
             (IMP)DKCTWillDisplayCellHook, (IMP *)&DKCTOrigWillDisplayCell, "v@:@@@");
    Class commonCell = NSClassFromString(@"AWEIMReusableCommonCell");
    DKCEHook(commonCell, NSSelectorFromString(@"renderWithHolder:"),
             (IMP)DKCTRenderWithHolderHook, (IMP *)&DKCTOrigRenderWithHolder, "v@:@");
    DKCEHook(commonCell, NSSelectorFromString(@"prepareForReuse"),
             (IMP)DKCTPrepareForReuseHook, (IMP *)&DKCTOrigPrepareForReuse, "v@:");
    DKCEHook(commonCell, NSSelectorFromString(@"layoutSubviews"),
             (IMP)DKCTCommonLayoutHook, (IMP *)&DKCTOrigCommonLayout, "v@:");
    Class baseCell = NSClassFromString(@"AWEIMMessageBaseTableViewCell");
    DKCEHook(baseCell, NSSelectorFromString(@"layoutSubviews"),
             (IMP)DKCTBaseLayoutHook, (IMP *)&DKCTOrigBaseLayout, "v@:");
    DKCEHook(baseCell, NSSelectorFromString(@"configWithMessage:"),
             (IMP)DKCTConfigMessageHook, (IMP *)&DKCTOrigConfigMessage, "v@:@");
}

// 开关变更时扫一遍窗口里的 cell 立即显隐（只在本键值确有改变时扫）。
static void DKCTSweep(void) {
    NSMutableArray<UIView *> *stack = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows)
            [stack addObject:window];
    }
    NSUInteger budget = 20000;
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:UITableViewCell.class])
            DKCTUpdateCell((UITableViewCell *)view);
        [stack addObjectsFromArray:view.subviews];
    }
}

__attribute__((constructor)) static void DKCTConstructor(void) {
    DKCTInstall();
    DKCERetryInstallOnLoad(^{ DKCTInstall(); });
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __block BOOL lastValue = DKPrefBool(DKCTKeyChatTimeLabel);
        [NSNotificationCenter.defaultCenter
            addObserverForName:NSUserDefaultsDidChangeNotification
                        object:NSUserDefaults.standardUserDefaults queue:nil
                    usingBlock:^(__unused NSNotification *note) {
                        BOOL value = DKPrefBool(DKCTKeyChatTimeLabel);
                        if (value == lastValue) return;
                        lastValue = value;
                        dispatch_async(dispatch_get_main_queue(), ^{ DKCTSweep(); });
                    }];
    });
}
