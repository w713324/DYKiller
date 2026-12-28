// DKChatSwipeQuote.m — 私信消息左划引用回复（基线抖音 41.7.0）
// 版本日期: 2026-12-28 17:52:00
//
// 开关：DYKillerChatSwipeQuote（DKPrefBool 读取，默认关；设置项由集成方注册）。
// 关时 pan 手势 shouldBegin / shouldReceiveTouch 直接返回 NO，消息列表
// 原样；hook 本身只做挂手势 / 记录原生左划时刻，不改任何原生行为。
//
// 0.7.7.5 真机没用排查（2026-12-28，AwemeCore 二进制 ObjC 元数据 +
// 反汇编 + selref 交叉引用核实，classes.json 无类型编码这一条是坑源）：
//   ① scene 入口签名写错：-quoteReplyMessage:keyboardShow:scene: 真实
//      编码 v36@0:8@16B24@28，scene 是 NSString*（长按菜单传
//      @"im_notice" / @"feed_card_msg"），旧代码按整数 q 核对，
//      DKQOMethodMatches 恒不符，这一级从来没被调用过。已改 v@:@B@
//      并传 @"im_notice"（与 AWEIMMenuQuoteReplyComponent
//      didClickItemWithMessage:context: 的原生传参一致；它实际调的是
//      服务组件的 -quoteReplyMessage:keyboardShow:shouldAt:scene:，
//      v40@0:8@16B24B28@32，本文件也把它列为第一级、签名核对后才调）。
//   ② serverMessageID 真实编码 q16@0:8（int64），旧代码按对象 @@:
//      读恒失败（靠 messageID 兜底才没全灭）。已加 int64 读取。
//   ③ 输入控制器不止 IESIMInputViewController：它只是转发壳（引用
//      入口经 context resolveService: 转给
//      IESIMInputCustomQuoteComponent），真身还有
//      AWEIMDNewInputViewController（父类 UIViewController、非 IESIM
//      子类，引用入口签名与 IESIM 相同）。旧校验靠 config 选择子
//      兜底能过，但四个排除标志（isCompanyChat 等）任一为真就整页
//      失效且无日志。已放宽：认两类类名 / 引用入口签名，排除标志
//      只记日志不拦截，子控制器递归找，cell.delegate 也作定位路径。
//   ④ 手势竞争：旧代码 shouldRecognizeSimultaneously 恒 NO，cell 上
//      的 pan 与表格 UIScrollView 的 pan 谁先 Began 谁赢、另一个
//      直接 Failed，左划很容易被纵向滚动手势吞掉（不跟手）。已改
//      与 pan / 长按同时识别，shouldBegin 方向锁定后在 Began 时
//      临时关表格滚动、结束恢复。shouldReceiveTouch 旧版见 cell 内
//      任意 UIScrollView / UITextView 就拒收，也已放宽（只拒
//      滑杆/开关/文本框）。
//   ⑤ 防御误杀：isUserCellType / isSystemAutoMsg / recalled 预筛、
//      原生 leftSwipeReplyBegin 1.2 秒防重复、containerView 已偏移
//      就放弃触发——任一误判都让整次左划无声失效。原生
//      leftSwipeReplyBegin 在 AWEIMMessageViewModel 里是空实现
//      （8 字节），驱动方不在 AwemeCore ObjC 里。已全部改为只记
//      日志不拦截；可引用只认 canBeQuotedReply 明确为 NO 时才不
//      开始手势，读不到就放行、由原生入口自己判定。
//   ⑥ 挂载时机：performCellWithViewModel: 本体只是
//      p_trackUnusedMethodWithSourceScene:@"old_cell_base_..." 埋点
//      桩（真渲染走组件化 renderWithHolder:），但
//      AWEIMMessageListViewController willDisplayCell 里确实调用它、
//      cellForRow 里确实调用 configWithMessage:，两处 hook 都能挂上
//      手势；怕 hook 装上时 cell 已在屏上，另补 initWithStyle: 与
//      layoutSubviews 两处幂等挂载，constructor 后再延时补装几次
//      （NSBundleDidLoad 对 dyld 加载的 framework 不发通知）。
//   其余签名逐一核实无误：perform/config v@:@、canBeQuotedReply /
//   isSystemAutoMsg / isUserCellType / recalled / isMultiselect /
//   shouldShowQuoteReplyMenuItem / isShowQuoteReply / 四个排除标志
//   均为 B@:，message / viewModel / containerView / getInputViewController
//   / inputVC / quoteReplyMessageID 均为 @@:，shoudAt 版 v@:@BB、
//   config 版 v@:@B、leftSwipeReplyBegin/End v@:。
//
// 触发链（逐级验证、生效即停）：shouldAt:scene: 版（原生菜单同款，
// 输入控制器上多半没有、签名核对自动跳过）→ shoudAt 版 → scene 版
// → config 版。每级调用前核对签名，调用后以 isShowQuoteReply /
// quoteReplyMessageID 判断是否生效，没生效才试下一级；每级结果都
// 记日志（输入控制器类名、before/after ID），真机可直接看哪一级断。
//
// 手势：pan 挂在 cell 上，shouldBegin 做方向锁定（左向且横向占优，
// 阈值已放宽）与多选/编辑态检查；左划时 containerView 跟手偏移
// （阈值 48pt，超出橡皮筋），右侧露出引用徽标，过阈值震动一次；
// 松手过阈值（或快速左甩）触发原生引用，容器弹簧回弹。关键节点
// 有节流诊断日志（挂载 / shouldBegin 拒绝原因 / Began / Ended /
// 触发各级），开关关时不打。
// 0.7.7.6 真机仍失效根因（2026-12-28，参考 DY778 MessageUI 与
// DYYY 表情保存的 IM cell 定位，两家均无左划引用本身、借的是挂载
// 与取消息的路子）：41.7 私信真 cell 是组件化的
// AWEIMReusableCommonCell（renderWithHolder: / currentContext，
// 无自有 layoutSubviews），与旧 AWEIMMessageBaseTableViewCell 是
// 同级兄弟类、不是父子——此前只 hook 旧 cell 的
// perform/config/init/layout，pan 从没挂到真 cell 上，前面修的
// 签名/共存/阈值全在没被调用的代码里。DY778 的做法是 hook
// AWEIMMessageListViewController 的 willDisplayCell 给任意 cell
// 绑状态、cell 类名单里 AWEIMReusableCommonCell 排第一；取消息走
// cell.currentContext（AWEIMMessageComponentContext）.message /
// .messageViewModel，viewModel 再取 iesMessage / message /
// componentContext.message，兜底 listViewModel
// messageViewModelAtIndexPath:（DYYY 表情保存、DYK 自家
// DKChatStickerSave 也是 currentContext.message）。本版照此改：
// willDisplay 挂任意 cell 并记 controller，ReusableCommonCell
// 另挂 renderWithHolder:/prepareForReuse/init 补挂载，消息按
// 上述链解析，输入控制器优先从记录的 list VC 取。
// 另修方向锁定的一次性误杀：shouldBegin 返回 NO 时 pan 对本次
// 触摸直接 Failed 不重试，起手斜划即整次失效；改为 shouldBegin
// 不判方向，Changed 里横向占优才锁定跟手、纵向占优自取消让
// 表格滚动（同时识别，滚动不中断）。
//
// 0.7.7.8 真机反馈「左划引用会进入对方主页」根因与修复：pan 原为
// cancelsTouchesInView=NO，触摸从不取消；气泡跟手左移后手指相对
// 头像/气泡的位置几乎不变，松手时头像的 touchUpInside / tap 照常
// 触发进主页（同时识别对 tap 返回 NO 也挡不住：对方 delegate 返回
// YES 时 UIKit 仍允许同时识别，且 UIControl 根本不走手势仲裁）。
// 修复三层：① cancelsTouchesInView=YES（挂载时就定死，不能等
// Changed 再动态改——UIKit 在 pan Began 时按此值发 touchesCancelled，
// 之后改不回本次触摸；DY778 的拖动 pan 同样用 YES）：pan 一 Began
// 就取消子视图触摸，头像点击/进主页不再触发；普通点击 pan 不
// Began、delaysTouchesBegan/Ended=NO，点击与长按时序不变；纵向
// 滚动时取消触摸与 UIScrollView 原生行为一致。② 横向锁定瞬间
// 主动 fail 掉 cell 子树里仍 Possible 的 tap 手势（防对方 delegate
// 要求同时识别时 tap 在松手补触发）。③ 锁定瞬间若已有长按手势
// Began/Changed（菜单已出），放弃本次引用并自取消 pan，长按菜单
// 不受影响。
//
// 纯本地：不联网、不上报、不采集 UDID。无液态玻璃 / iOS 26 API。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#import "DKUtils.h"

static NSString *const DKQOKeyChatSwipeQuote = @"DYKillerChatSwipeQuote";

static const CGFloat DKQOTriggerOffset = 48.0;   // 过此左划距离松手触发
static const CGFloat DKQOMaxOffset = 84.0;       // 跟手偏移上限（橡皮筋后）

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

// 节流诊断日志：同一 key 2 秒内只打一条，防 shouldBegin / 挂载刷屏。
static void DKQOlogThrottled(NSString *key, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
static void DKQOlogThrottled(NSString *key, NSString *format, ...) {
    static NSMutableDictionary<NSString *, NSDate *> *lastByKey;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lastByKey = [NSMutableDictionary dictionary]; });
    NSDate *now = [NSDate date];
    @synchronized (lastByKey) {
        NSDate *last = lastByKey[key];
        if (last && [now timeIntervalSinceDate:last] < 2.0) return;
        lastByKey[key] = now;
    }
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller ChatQuote] %@", message);
}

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

// int64 getter（serverMessageID 真实编码 q16@0:8，不是对象）。
static BOOL DKQOInt64Getter(id object, NSString *name, long long *out) {
    SEL selector = NSSelectorFromString(name);
    if (!DKQOSelectorMatches(object, selector, "q@:")) return NO;
    @try {
        if (out) *out = ((long long (*)(id, SEL))objc_msgSend)(object, selector);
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

// 消息解析按 DY778 MessageUI / DYYY 的链：真 cell
// AWEIMReusableCommonCell 没有 message/viewModel 属性，消息在
// cell.currentContext（AWEIMMessageComponentContext）.message /
// .messageViewModel 上；viewModel 再取 message /
// componentContext.message / iesMessage；旧 cell 走
// cell.message / cell.viewModel；全取不到时用记录的 list VC 的
// listViewModel messageViewModelAtIndexPath: 兜底（DY778 同款）。
// 候选里优先 AWEIMMessage（引用入口的期望类型），其次带
// canBeQuotedReply 的，iesMessage 可能是 IES 侧消息类、排最后。
static id DKQOMessageForCell(id cell, id controller, id *outViewModel) {
    id context = DKQOObjectGetter(cell, @"currentContext");
    id viewModel = DKQOObjectGetter(context, @"messageViewModel");
    if (!viewModel) viewModel = DKQOObjectGetter(cell, @"viewModel");
    if (!viewModel) viewModel = DKQOObjectGetter(cell, @"messageViewModel");
    if (!viewModel && controller) {
        id table = DKQOObjectGetter(controller, @"tableView");
        id listViewModel = DKQOObjectGetter(controller, @"listViewModel");
        SEL atPath = NSSelectorFromString(@"messageViewModelAtIndexPath:");
        if ([table isKindOfClass:UITableView.class] &&
            DKQOSelectorMatches(listViewModel, atPath, "@@:@")) {
            NSIndexPath *path = [(UITableView *)table indexPathForCell:cell];
            if (path) {
                @try {
                    viewModel = ((id (*)(id, SEL, id))objc_msgSend)(listViewModel, atPath, path);
                } @catch (__unused NSException *exception) {
                }
            }
        }
    }
    if (outViewModel) *outViewModel = viewModel;
    id candidates[] = {
        DKQOObjectGetter(context, @"message"),
        DKQOObjectGetter(viewModel, @"message"),
        DKQOObjectGetter(DKQOObjectGetter(viewModel, @"componentContext"), @"message"),
        DKQOObjectGetter(cell, @"message"),
        DKQOObjectGetter(viewModel, @"iesMessage"),
    };
    Class messageClass = NSClassFromString(@"AWEIMMessage");
    id fallback = nil;
    for (NSUInteger i = 0; i < sizeof(candidates) / sizeof(candidates[0]); i++) {
        id candidate = candidates[i];
        if (!candidate) continue;
        if (messageClass && [candidate isKindOfClass:messageClass]) return candidate;
        BOOL flag = NO;
        if (!fallback && DKQOBoolGetter(candidate, @"canBeQuotedReply", &flag)) fallback = candidate;
        if (!fallback) fallback = candidate;
    }
    if (fallback) {
        DKQOlogThrottled(@"message-class",
            @"message 候选非 AWEIMMessage，用 %@（cell=%@ context=%@ viewModel=%@）",
            NSStringFromClass([fallback class]), NSStringFromClass([cell class]),
            context ? NSStringFromClass([context class]) : @"(无)",
            viewModel ? NSStringFromClass([viewModel class]) : @"(无)");
    }
    return fallback;
}

// 可引用判定只认 canBeQuotedReply 明确为 NO 时才拦（原生 config 入口
// 内部也查它）。isSystemAutoMsg / recalled / isUserCellType / cell 侧
// shouldShowQuoteReplyMenuItem（它还叠了 enableMessageQuoteReply 实验
// 开关与 messageState==3）只记日志不拦截，免得任一语义理解偏差就整页
// 左划无声失效；canBeQuotedReply 读不到也放行，触发后由原生判定。
static BOOL DKQOIsQuotable(id cell, id message) {
    if (!message) {
        DKQOlogThrottled(@"no-message", @"可引用判定: cell 上取不到 message（cell=%@）",
                         NSStringFromClass([cell class]));
        return NO;
    }
    BOOL canQuote = NO;
    BOOL hasCanQuote = DKQOBoolGetter(message, @"canBeQuotedReply", &canQuote);
    if (hasCanQuote && canQuote) return YES;

    BOOL systemAuto = NO, recalled = NO, userCell = NO, cellGate = NO;
    BOOL hasSystem = DKQOBoolGetter(message, @"isSystemAutoMsg", &systemAuto);
    BOOL hasRecalled = DKQOBoolGetter(message, @"recalled", &recalled);
    BOOL hasUserCell = DKQOBoolGetter(message, @"isUserCellType", &userCell);
    BOOL hasCellGate = DKQOBoolGetter(cell, @"shouldShowQuoteReplyMenuItem", &cellGate);
    DKQOlogThrottled(@"quotable",
        @"可引用判定: message=%@ canBeQuotedReply=%@ isSystemAutoMsg=%@ recalled=%@ isUserCellType=%@ cell.shouldShowQuoteReplyMenuItem=%@",
        NSStringFromClass([message class]),
        hasCanQuote ? @(canQuote) : @"(读不到)",
        hasSystem ? @(systemAuto) : @"(读不到)",
        hasRecalled ? @(recalled) : @"(读不到)",
        hasUserCell ? @(userCell) : @"(读不到)",
        hasCellGate ? @(cellGate) : @"(读不到)");
    return !hasCanQuote; // 明确 NO 才拦；读不到放行
}

#pragma mark - 输入控制器定位

// 输入控制器校验：IESIMInputViewController（转发壳）与
// AWEIMDNewInputViewController（真身，父类 UIViewController）都认，
// 或至少带签名正确的原生引用入口。公司会话 / POI / 作品详情 / 图文
// 详情四个标志只记日志不拦截——旧版任一为真就整页失效且无声，
// 引用入口内部自有 isBlockState 等判定，不需要我们先杀。
static id DKQOValidateInputVC(id candidate) {
    if (!candidate) return nil;
    if (!DKQOIsKind(candidate, @"IESIMInputViewController") &&
        !DKQOIsKind(candidate, @"AWEIMDNewInputViewController") &&
        !DKQOSelectorMatches(candidate, NSSelectorFromString(@"configQuoteReplyWithMessage:keyboardShow:"), "v@:@B") &&
        !DKQOSelectorMatches(candidate, NSSelectorFromString(@"quoteReplyMessage:keyboardShow:shoudAt:"), "v@:@BB")) {
        return nil;
    }
    BOOL company = NO, poi = NO, feed = NO, imageVideo = NO;
    BOOL hasCompany = DKQOBoolGetter(candidate, @"isCompanyChat", &company);
    BOOL hasPOI = DKQOBoolGetter(candidate, @"isShowingInPOIIMConversationViewController", &poi);
    BOOL hasFeed = DKQOBoolGetter(candidate, @"isShowingInFeedDetailViewController", &feed);
    BOOL hasImageVideo = DKQOBoolGetter(candidate, @"isShowingInImageVideoDisplayViewController", &imageVideo);
    if ((hasCompany && company) || (hasPOI && poi) || (hasFeed && feed) || (hasImageVideo && imageVideo)) {
        DKQOlogThrottled(@"input-flags",
            @"输入控制器 %@ 场景标志: isCompanyChat=%@ POI=%@ feedDetail=%@ imageVideo=%@（不拦截，交原生判定）",
            NSStringFromClass([candidate class]),
            hasCompany ? @(company) : @"(读不到)", hasPOI ? @(poi) : @"(读不到)",
            hasFeed ? @(feed) : @"(读不到)", hasImageVideo ? @(imageVideo) : @"(读不到)");
    }
    return candidate;
}

static id DKQOInputVCFromController(UIViewController *controller, NSUInteger depth) {
    if (!controller || depth > 6) return nil;
    id direct = DKQOValidateInputVC(controller);
    if (direct) return direct;
    id viaGetter = DKQOValidateInputVC(DKQOObjectGetter(controller, @"getInputViewController"));
    if (viaGetter) return viaGetter;
    id viaProperty = DKQOValidateInputVC(DKQOObjectGetter(controller, @"inputVC"));
    if (viaProperty) return viaProperty;
    for (UIViewController *child in controller.childViewControllers) {
        id found = DKQOInputVCFromController(child, depth + 1);
        if (found) return found;
    }
    return nil;
}

// 沿响应链找聊天页输入控制器；cell.delegate（消息列表控制器）也作
// 一条定位路径。找不到只记日志，触发时再找一次。
static id DKQOFindInputVC(UIView *view, id recordedController) {
    // willDisplay 时记录的 list VC 最可靠（DY778 同款绑定），先从它找。
    if ([recordedController isKindOfClass:UIViewController.class]) {
        id found = DKQOInputVCFromController((UIViewController *)recordedController, 0);
        if (found) return found;
    }
    id delegate = DKQOObjectGetter(view, @"delegate");
    if ([delegate isKindOfClass:UIViewController.class]) {
        id found = DKQOInputVCFromController((UIViewController *)delegate, 0);
        if (found) return found;
    }
    for (UIResponder *node = view; node; node = node.nextResponder) {
        if (![node isKindOfClass:UIViewController.class]) continue;
        id found = DKQOInputVCFromController((UIViewController *)node, 0);
        if (found) return found;
        UIViewController *parent = ((UIViewController *)node).parentViewController;
        if (parent) {
            found = DKQOInputVCFromController(parent, 0);
            if (found) return found;
        }
    }
    DKQOlogThrottled(@"no-input-vc", @"未找到输入控制器（cell=%@ delegate=%@）",
                     NSStringFromClass([view class]),
                     delegate ? NSStringFromClass([delegate class]) : @"(无)");
    return nil;
}

#pragma mark - 触发原生引用

static char kDKQONativeSwipeKey;

// 原生左划时刻只记日志不拦截：AWEIMMessageViewModel 的
// leftSwipeReplyBegin 是空实现，驱动方不在 AwemeCore ObjC 里；
// 旧版 1.2 秒防重复若被原生手势误触发会把我们的触发一起杀掉，
// 而重复设置同一条引用本身无害。
static void DKQOLogNativeSwipeRecent(id viewModel) {
    if (!viewModel) return;
    NSDate *date = objc_getAssociatedObject(viewModel, &kDKQONativeSwipeKey);
    if (date && [[NSDate date] timeIntervalSinceDate:date] < 1.2) {
        DKQOlog(@"原生 leftSwipeReplyBegin 刚被调用过（不拦截，继续触发）");
    }
}

static BOOL DKQOQuoteIsShowing(id inputVC, NSString *beforeID, NSString *messageID) {
    BOOL showing = NO;
    BOOL hasShowing = DKQOBoolGetter(inputVC, @"isShowQuoteReply", &showing);
    if (!hasShowing) hasShowing = DKQOBoolGetter(inputVC, @"isQuoteReplying", &showing);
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

static NSString *DKQOMessageIDString(id message) {
    NSString *messageID = DKQOIdentifierString(DKQOObjectGetter(message, @"messageID"));
    if (messageID.length) return messageID;
    long long serverID = 0;
    if (DKQOInt64Getter(message, @"serverMessageID", &serverID) && serverID != 0) {
        return [NSString stringWithFormat:@"%lld", serverID];
    }
    return nil;
}

static void DKQOTriggerQuote(id cell, id message, id viewModel, id controller) {
    if (!DKQOEnabled() || !message) return;
    DKQOLogNativeSwipeRecent(viewModel);
    id inputVC = DKQOFindInputVC(cell, controller);
    if (!inputVC) {
        DKQOlog(@"左划引用未触发：未找到输入控制器（cell=%@）", NSStringFromClass([cell class]));
        return;
    }
    NSString *messageID = DKQOMessageIDString(message);
    NSString *beforeID = DKQOIdentifierString(DKQOObjectGetter(inputVC, @"quoteReplyMessageID"));
    DKQOlog(@"左划引用触发开始: inputVC=%@ message=%@ messageID=%@ beforeQuoteID=%@",
            NSStringFromClass([inputVC class]), NSStringFromClass([message class]),
            messageID ?: @"(读不到)", beforeID ?: @"(无)");

    // 一级：quoteReplyMessage:keyboardShow:shouldAt:scene:（长按菜单
    // 原生同款，scene 是 NSString；该方法在引用服务组件上，输入
    // 控制器上多半没有，签名核对不符自动跳过）。
    SEL shouldAtScene = NSSelectorFromString(@"quoteReplyMessage:keyboardShow:shouldAt:scene:");
    if (DKQOSelectorMatches(inputVC, shouldAtScene, "v@:@BB@")) {
        @try {
            ((void (*)(id, SEL, id, BOOL, BOOL, id))objc_msgSend)(
                inputVC, shouldAtScene, message, YES, YES, @"im_notice");
        } @catch (NSException *exception) {
            DKQOlog(@"shouldAt:scene: 入口异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已生效（shouldAt:scene: 入口）");
            return;
        }
        DKQOlog(@"shouldAt:scene: 入口调用后引用未出现，试下一级");
    }
    // 二级：quoteReplyMessage:keyboardShow:shoudAt:（带群聊 @）
    SEL shoudAt = NSSelectorFromString(@"quoteReplyMessage:keyboardShow:shoudAt:");
    if (DKQOSelectorMatches(inputVC, shoudAt, "v@:@BB")) {
        @try {
            ((void (*)(id, SEL, id, BOOL, BOOL))objc_msgSend)(inputVC, shoudAt, message, YES, YES);
        } @catch (NSException *exception) {
            DKQOlog(@"shoudAt: 入口异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已生效（shoudAt: 入口）");
            return;
        }
        DKQOlog(@"shoudAt: 入口调用后引用未出现，试下一级");
    } else {
        DKQOlog(@"shoudAt: 入口签名不符或不存在，跳过");
    }
    // 三级：quoteReplyMessage:keyboardShow:scene:（scene 是 NSString*，
    // 真实编码 v36@0:8@16B24@28；旧版按整数 q 核对恒不符、从未调用）
    SEL scene = NSSelectorFromString(@"quoteReplyMessage:keyboardShow:scene:");
    if (DKQOSelectorMatches(inputVC, scene, "v@:@B@")) {
        @try {
            ((void (*)(id, SEL, id, BOOL, id))objc_msgSend)(inputVC, scene, message, YES, @"im_notice");
        } @catch (NSException *exception) {
            DKQOlog(@"scene: 入口异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已生效（scene: 入口）");
            return;
        }
        DKQOlog(@"scene: 入口调用后引用未出现，试下一级");
    } else {
        DKQOlog(@"scene: 入口签名不符或不存在，跳过");
    }
    // 四级：configQuoteReplyWithMessage:keyboardShow:
    SEL config = NSSelectorFromString(@"configQuoteReplyWithMessage:keyboardShow:");
    if (DKQOSelectorMatches(inputVC, config, "v@:@B")) {
        @try {
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(inputVC, config, message, YES);
        } @catch (NSException *exception) {
            DKQOlog(@"config 入口异常: %@", exception.reason);
        }
        if (DKQOQuoteIsShowing(inputVC, beforeID, messageID)) {
            DKQOlog(@"左划引用已生效（config 入口）");
            return;
        }
    } else {
        DKQOlog(@"config 入口签名不符或不存在，跳过");
    }
    BOOL showing = NO;
    BOOL hasShowing = DKQOBoolGetter(inputVC, @"isShowQuoteReply", &showing);
    DKQOlog(@"左划引用未生效：各级入口均未让引用预览出现（inputVC=%@ isShowQuoteReply=%@ quoteReplyMessageID=%@ messageID=%@）",
            NSStringFromClass([inputVC class]),
            hasShowing ? @(showing) : @"(读不到)",
            DKQOIdentifierString(DKQOObjectGetter(inputVC, @"quoteReplyMessageID")) ?: @"(无)",
            messageID ?: @"(读不到)");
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
@property (nonatomic, weak) UITableView *lockedTableView;
@property (nonatomic, weak) UIViewController *controller; // willDisplay 记录的 list VC
@property (nonatomic) BOOL horizontalLocked;              // Changed 里确认横向左划后才跟手/触发
- (void)handlePan:(UIPanGestureRecognizer *)pan;
- (void)resetVisualsAnimated:(BOOL)animated;
@end

// 表格滚动锁按表引用计数（计数与锁定前的 scrollEnabled 存在表自身的
// 关联对象上）：双 cell 同时左划时，第二个 cell 记到的「锁定前」是已被
// 第一个关掉的 NO，各自恢复会把表永久锁死。计数归零才恢复首锁前的值。
static char kDKQOScrollLockCountKey;
static char kDKQOScrollLockWasEnabledKey;

static void DKQOLockTableScroll(UITableView *table) {
    NSInteger count = [objc_getAssociatedObject(table, &kDKQOScrollLockCountKey) integerValue];
    if (count == 0) {
        objc_setAssociatedObject(table, &kDKQOScrollLockWasEnabledKey,
                                 @(table.scrollEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(table, &kDKQOScrollLockCountKey,
                             @(count + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    table.scrollEnabled = NO;
}

static void DKQOUnlockTableScroll(UITableView *table) {
    if (!table) return;
    NSInteger count = [objc_getAssociatedObject(table, &kDKQOScrollLockCountKey) integerValue];
    if (count > 1) {
        objc_setAssociatedObject(table, &kDKQOScrollLockCountKey,
                                 @(count - 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSNumber *wasEnabled = objc_getAssociatedObject(table, &kDKQOScrollLockWasEnabledKey);
    objc_setAssociatedObject(table, &kDKQOScrollLockCountKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(table, &kDKQOScrollLockWasEnabledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (wasEnabled) table.scrollEnabled = wasEnabled.boolValue;
}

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

- (void)unlockTableScroll {
    if (self.lockedTableView) {
        DKQOUnlockTableScroll(self.lockedTableView);
        self.lockedTableView = nil;
    }
}

- (void)resetVisualsAnimated:(BOOL)animated {
    [self unlockTableScroll];
    UIView *movingView = self.movingView;
    UIView *badge = self.badge;
    CGAffineTransform original = self.originalTransform;
    BOOL restore = movingView && self.appliedOffset != 0;
    self.appliedOffset = 0;
    self.crossedThreshold = NO;
    self.nativeConflict = NO;
    self.horizontalLocked = NO;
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
    // 只拒滑杆/开关/文本框（音频进度等自带横向拖动）。旧版见 cell 内
    // 任意 UIScrollView / UITextView 就拒收：气泡文本与组件容器都
    // 可能命中，等于整条消息左划无声失效，已放宽。
    for (UIView *view = touch.view; view && view != self.cell; view = view.superview) {
        if ([view isKindOfClass:UISlider.class] || [view isKindOfClass:UISwitch.class] ||
            [view isKindOfClass:UITextField.class]) {
            DKQOlogThrottled(@"receive-touch", @"shouldReceiveTouch 拒绝: touch.view=%@ 链上有 %@",
                             NSStringFromClass([touch.view class]), NSStringFromClass([view class]));
            return NO;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (!DKQOEnabled()) return NO;
    if (!self.cell.window) {
        DKQOlogThrottled(@"should-begin", @"shouldBegin 拒绝: cell 不在 window 上");
        return NO;
    }
    BOOL multiselect = NO;
    if (DKQOBoolGetter(self.cell, @"isMultiselect", &multiselect) && multiselect) {
        DKQOlogThrottled(@"should-begin", @"shouldBegin 拒绝: 多选态");
        return NO;
    }
    for (UIView *view = self.cell.superview; view; view = view.superview) {
        if ([view isKindOfClass:UITableView.class]) {
            if (((UITableView *)view).isEditing) {
                DKQOlogThrottled(@"should-begin", @"shouldBegin 拒绝: 表格编辑态");
                return NO;
            }
            break;
        }
    }
    // 方向不在 shouldBegin 判：返回 NO 时 pan 对本次触摸直接
    // Failed 不重试，起手斜划就整次失效。方向锁定挪到 Changed：
    // 横向占优才跟手，纵向占优自取消（同时识别，滚动不中断）。
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    CGPoint velocity = [pan velocityInView:self.cell];
    CGPoint translation = [pan translationInView:self.cell];

    id viewModel = nil;
    id message = DKQOMessageForCell(self.cell, self.controller, &viewModel);
    if (!DKQOIsQuotable(self.cell, message)) {
        DKQOlogThrottled(@"should-begin", @"shouldBegin 拒绝: canBeQuotedReply 明确为 NO 或取不到 message");
        return NO;
    }
    // 输入控制器找不到不拦手势：先让气泡跟手，松手触发时再找并记日志，
    // 免得定位失败时连手势都像没装一样。
    if (!DKQOFindInputVC(self.cell, self.controller)) {
        DKQOlogThrottled(@"should-begin", @"shouldBegin 放行但暂未找到输入控制器，触发时再找");
    }
    self.gestureMessage = message;
    self.gestureViewModel = viewModel;
    DKQOlogThrottled(@"should-begin-ok",
        @"shouldBegin 放行: message=%@ velocity=(%.0f,%.0f) translation=(%.0f,%.0f)",
        NSStringFromClass([message class]), velocity.x, velocity.y, translation.x, translation.y);
    return YES;
}

// 与表格滚动 pan / 原生 pan / 长按同时识别：旧版恒 NO 时谁先 Began
// 谁赢，左划常被 UIScrollView 的 pan 吞掉导致不跟手。方向在
// Changed 里锁定，锁定后临时关表格滚动防纵向漂移。tap 明确返回
// NO（不与点击同时识别）；但对方 delegate 返回 YES 时 UIKit 仍可
// 同时识别，故锁定瞬间另行主动 fail tap（见 handlePan Changed）。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return [otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class] ||
           [otherGestureRecognizer isKindOfClass:UILongPressGestureRecognizer.class];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

// 横向锁定瞬间吞掉本次触摸的点击类手势：cell 子树里仍 Possible 的
// tap 直接 fail（enabled 拨动只取消本次识别，之后自动恢复可用），
// 防头像 tap 在松手时补触发进主页。UIControl 的 touchUpInside 由
// cancelsTouchesInView=YES 在 pan Began 时取消，不靠这里。
- (void)cancelPendingTapGestures {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:self.cell];
    NSUInteger budget = 2000;
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if ([gesture isKindOfClass:UITapGestureRecognizer.class] &&
                gesture.state == UIGestureRecognizerStatePossible) {
                gesture.enabled = NO;
                gesture.enabled = YES;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

// 是否已有长按手势在进行（菜单已弹出）：有则本次左划放弃，不抢菜单。
- (BOOL)hasActiveLongPress {
    // 长按菜单的手势可能挂在 cell 子树，也可能挂在表格等祖先上，一并查。
    for (UIView *view = self.cell.superview; view; view = view.superview) {
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if ([gesture isKindOfClass:UILongPressGestureRecognizer.class] &&
                (gesture.state == UIGestureRecognizerStateBegan ||
                 gesture.state == UIGestureRecognizerStateChanged)) {
                return YES;
            }
        }
        if ([view isKindOfClass:UITableView.class]) break;
    }
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:self.cell];
    NSUInteger budget = 2000;
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if ([gesture isKindOfClass:UILongPressGestureRecognizer.class] &&
                (gesture.state == UIGestureRecognizerStateBegan ||
                 gesture.state == UIGestureRecognizerStateChanged)) {
                return YES;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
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
                self.gestureMessage = DKQOMessageForCell(cell, self.controller, &viewModel);
                self.gestureViewModel = viewModel;
            }
            self.horizontalLocked = NO;
            // 旧 cell 移 containerView；组件化 cell 移
            // contentTargetView（DY778 取可见内容同款）；都没有移
            // contentView。
            UIView *movingView = DKQOObjectGetter(cell, @"containerView");
            if (![movingView isKindOfClass:UIView.class]) {
                movingView = DKQOObjectGetter(cell, @"contentTargetView");
            }
            if (![movingView isKindOfClass:UIView.class]) movingView = cell.contentView;
            self.movingView = movingView;
            self.originalTransform = movingView.transform;
            self.appliedOffset = 0;
            self.crossedThreshold = NO;
            // containerView 已被原生偏移：视觉上不抢 transform，但松手
            // 仍按位移触发（旧版直接放弃，误判就整次无声失效）。
            self.nativeConflict = fabs(movingView.transform.tx) > 4;
            if (!self.nativeConflict) [self ensureBadgeBelow:movingView];
            // 表格滚动等 Changed 确认横向锁定后再关，纵向滚动
            // 起手时不打扰原生滚动。
            DKQOlogThrottled(@"pan-began",
                @"pan Began: message=%@ movingView=%@ transform.tx=%.1f nativeConflict=%d",
                NSStringFromClass([self.gestureMessage class]),
                NSStringFromClass([movingView class]), movingView.transform.tx, self.nativeConflict);
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.movingView) break;
            CGPoint translation = [pan translationInView:cell];
            if (!self.horizontalLocked) {
                if (translation.x <= -8 && fabs(translation.x) > fabs(translation.y) * 1.2) {
                    if ([self hasActiveLongPress]) {
                        // 长按菜单已出：放弃本次引用，自取消 pan。
                        pan.enabled = NO;
                        pan.enabled = YES;
                        [self resetVisualsAnimated:NO];
                        self.gestureMessage = nil;
                        self.gestureViewModel = nil;
                        break;
                    }
                    self.horizontalLocked = YES;
                    [self cancelPendingTapGestures];
                    // 横向已锁定：临时关表格滚动，防纵向漂移（表级引用计数，
                    // 双 cell 同锁一张表时最后一个松手才恢复）。
                    for (UIView *view = cell.superview; view; view = view.superview) {
                        if ([view isKindOfClass:UITableView.class]) {
                            UITableView *table = (UITableView *)view;
                            if (self.lockedTableView != table) {
                                [self unlockTableScroll]; // 旧锁未解先解，防计数泄漏
                                self.lockedTableView = table;
                                DKQOLockTableScroll(table);
                            }
                            break;
                        }
                    }
                    DKQOlogThrottled(@"pan-locked", @"pan 横向锁定: tx=%.0f ty=%.0f cell=%@",
                                     translation.x, translation.y, NSStringFromClass([cell class]));
                } else if ((fabs(translation.y) > 12 && fabs(translation.y) >= fabs(translation.x)) ||
                           translation.x > 12) {
                    // 纵向滚动 / 右划（返回手势地盘）：自取消本次
                    // 识别，同时识别下表格滚动不受影响。
                    pan.enabled = NO;
                    pan.enabled = YES;
                    [self resetVisualsAnimated:NO];
                    self.gestureMessage = nil;
                    self.gestureViewModel = nil;
                    break;
                } else {
                    break; // 位移还小，继续观察方向
                }
            }
            if (self.nativeConflict) break;
            CGFloat tx = translation.x;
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
            CGFloat applied = self.appliedOffset;
            CGFloat ty = [pan translationInView:cell].y;
            BOOL shouldTrigger = DKQOEnabled() &&
                (self.horizontalLocked || (tx <= -DKQOTriggerOffset && fabs(tx) > fabs(ty))) &&
                (applied <= -DKQOTriggerOffset || tx <= -DKQOTriggerOffset ||
                 (tx <= -32 && vx < -500));
            id message = self.gestureMessage;
            id viewModel = self.gestureViewModel;
            if (shouldTrigger && message) {
                // 核对 cell 当前消息与手势开始时一致：手势中 cell 被复用/
                // 重绑到另一条消息时取消引用，防引错消息。只在能确证不同
                // （当前消息存在、非同一对象、两边 ID 都读得到且不同）时
                // 取消；读不到或 ID 缺失不误杀（包装对象重建 ID 仍相同）。
                id current = DKQOMessageForCell(cell, self.controller, NULL);
                if (current && current != message) {
                    NSString *startID = DKQOMessageIDString(message);
                    NSString *currentID = DKQOMessageIDString(current);
                    if (startID.length && currentID.length &&
                        ![startID isEqualToString:currentID]) {
                        DKQOlog(@"pan Ended 取消引用: cell 当前消息已变更 startID=%@ currentID=%@",
                                startID, currentID);
                        shouldTrigger = NO;
                    }
                }
            }
            DKQOlog(@"pan Ended: tx=%.0f vx=%.0f appliedOffset=%.0f nativeConflict=%d shouldTrigger=%d message=%@",
                    tx, vx, applied, self.nativeConflict, shouldTrigger,
                    NSStringFromClass([message class]));
            [self resetVisualsAnimated:YES];
            self.gestureMessage = nil;
            self.gestureViewModel = nil;
            if (shouldTrigger && message && DKQOIsQuotable(cell, message)) {
                DKQOTriggerQuote(cell, message, viewModel, self.controller);
            }
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            DKQOlogThrottled(@"pan-cancelled", @"pan Cancelled/Failed: state=%ld tx=%.0f",
                             (long)pan.state, [pan translationInView:cell].x);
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

// isConfig=YES 时是 cell 绑定新消息（perform/config），清视觉残留；
// init/layoutSubviews 只是补挂载，已挂过直接返回（layout 高频调用）。
static DKQOSwipeState *DKQOAttachToCell(id cellObject, BOOL isConfig) {
    if (![cellObject isKindOfClass:UITableViewCell.class]) return nil;
    UITableViewCell *cell = cellObject;
    DKQOSwipeState *state = DKQOStateForCell(cell, YES);
    if (state.pan) {
        if (isConfig && state.pan.state != UIGestureRecognizerStateBegan &&
            state.pan.state != UIGestureRecognizerStateChanged) {
            [state resetVisualsAnimated:NO];
            state.gestureMessage = nil;
            state.gestureViewModel = nil;
        }
        return state;
    }
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:state
                                                                          action:@selector(handlePan:)];
    pan.delegate = state;
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = YES;    // pan Began 即取消子视图触摸：左划松手不触发头像点击/进主页（0.7.7.8，见文件头；必须挂载时定死，Changed 再改来不及）
    pan.delaysTouchesBegan = NO;       // 不延迟点击/长按（普通点击 pan 不 Began，不受影响）
    pan.delaysTouchesEnded = NO;
    [cell addGestureRecognizer:pan];
    state.pan = pan;
    if (DKQOEnabled()) {
        DKQOlogThrottled(@"attach", @"左划引用 pan 已挂到 cell（%@）",
                         NSStringFromClass([cell class]));
    }
    return state;
}

#pragma mark - Hooks

static void (*DKQOOrigPerformCell)(id, SEL, id);
static void (*DKQOOrigConfigMessage)(id, SEL, id);
static id (*DKQOOrigInitWithStyle)(id, SEL, NSInteger, id);
static void (*DKQOOrigLayoutSubviews)(id, SEL);
static void (*DKQOOrigWillDisplayCell)(id, SEL, id, id, id);
static void (*DKQOOrigRenderWithHolder)(id, SEL, id);
static void (*DKQOOrigCommonPrepareForReuse)(id, SEL);
static id (*DKQOOrigCommonInitWithStyle)(id, SEL, NSInteger, id);
static void (*DKQOOrigLeftSwipeBegin)(id, SEL);
static void (*DKQOOrigLeftSwipeEnd)(id, SEL);
static void (*DKQOOrigGiphyLeftSwipeBegin)(id, SEL);
static void (*DKQOOrigGiphyLeftSwipeEnd)(id, SEL);

static void DKQOPerformCellHook(id cell, SEL selector, id viewModel) {
    DKQOOrigPerformCell(cell, selector, viewModel);
    DKQOAttachToCell(cell, YES);
}

static void DKQOConfigMessageHook(id cell, SEL selector, id message) {
    DKQOOrigConfigMessage(cell, selector, message);
    DKQOAttachToCell(cell, YES);
}

// 补挂载口：hook 装上时已在屏上的 cell 不会再走 perform/config，
// init 与 layoutSubviews 能保证每个消息 cell 最终都挂上 pan。
static id DKQOInitWithStyleHook(id cell, SEL selector, NSInteger style, id reuseIdentifier) {
    id result = DKQOOrigInitWithStyle(cell, selector, style, reuseIdentifier);
    DKQOAttachToCell(result ?: cell, NO);
    return result;
}

static void DKQOLayoutSubviewsHook(id cell, SEL selector) {
    DKQOOrigLayoutSubviews(cell, selector);
    DKQOAttachToCell(cell, NO);
}

// DY778 同款绑定口：list VC willDisplay 给任意 cell 挂 pan 并记
// controller——真 cell 是 AWEIMReusableCommonCell，只 hook 旧
// base cell 永远挂不上（0.7.7.6 失效根因）。
static void DKQOWillDisplayCellHook(id controller, SEL selector, id table, id cell, id path) {
    DKQOOrigWillDisplayCell(controller, selector, table, cell, path);
    DKQOSwipeState *state = DKQOAttachToCell(cell, YES);
    if (state && [controller isKindOfClass:UIViewController.class]) {
        state.controller = (UIViewController *)controller;
    }
}

static void DKQORenderWithHolderHook(id cell, SEL selector, id holder) {
    DKQOOrigRenderWithHolder(cell, selector, holder);
    DKQOAttachToCell(cell, YES);
}

static void DKQOCommonPrepareForReuseHook(id cell, SEL selector) {
    DKQOSwipeState *state = DKQOStateForCell(cell, NO);
    if (state) {
        [state resetVisualsAnimated:NO];
        state.gestureMessage = nil;
        state.gestureViewModel = nil;
        state.controller = nil;
    }
    DKQOOrigCommonPrepareForReuse(cell, selector);
}

static id DKQOCommonInitWithStyleHook(id cell, SEL selector, NSInteger style, id reuseIdentifier) {
    id result = DKQOOrigCommonInitWithStyle(cell, selector, style, reuseIdentifier);
    DKQOAttachToCell(result ?: cell, NO);
    return result;
}

// 只记录原生左划时刻供诊断日志，不改变原生行为、不拦截触发。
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
    // 各口独立安装、互不连坐：willDisplay 是主挂载口（任意
    // cell），ReusableCommonCell 是 41.7 真 cell，旧 base cell
    // 保留兼容。任一类未加载等补装回调重试（幂等）。
    BOOL willDisplayOK = DKQOHook(NSClassFromString(@"AWEIMMessageListViewController"),
        NSSelectorFromString(@"tableView:willDisplayCell:forRowAtIndexPath:"),
        (IMP)DKQOWillDisplayCellHook, (IMP *)&DKQOOrigWillDisplayCell, "v@:@@@");
    Class commonCellClass = NSClassFromString(@"AWEIMReusableCommonCell");
    BOOL commonOK = DKQOHook(commonCellClass, NSSelectorFromString(@"renderWithHolder:"),
                   (IMP)DKQORenderWithHolderHook, (IMP *)&DKQOOrigRenderWithHolder, "v@:@");
    DKQOHook(commonCellClass, NSSelectorFromString(@"prepareForReuse"),
             (IMP)DKQOCommonPrepareForReuseHook, (IMP *)&DKQOOrigCommonPrepareForReuse, "v@:");
    DKQOHook(commonCellClass, NSSelectorFromString(@"initWithStyle:reuseIdentifier:"),
             (IMP)DKQOCommonInitWithStyleHook, (IMP *)&DKQOOrigCommonInitWithStyle, "@@:q@");
    Class cellClass = NSClassFromString(@"AWEIMMessageBaseTableViewCell");
    BOOL baseOK = YES;
    baseOK &= DKQOHook(cellClass, NSSelectorFromString(@"performCellWithViewModel:"),
                   (IMP)DKQOPerformCellHook, (IMP *)&DKQOOrigPerformCell, "v@:@");
    baseOK &= DKQOHook(cellClass, NSSelectorFromString(@"configWithMessage:"),
                   (IMP)DKQOConfigMessageHook, (IMP *)&DKQOOrigConfigMessage, "v@:@");
    DKQOHook(cellClass, NSSelectorFromString(@"initWithStyle:reuseIdentifier:"),
             (IMP)DKQOInitWithStyleHook, (IMP *)&DKQOOrigInitWithStyle, "@@:q@");
    DKQOHook(cellClass, NSSelectorFromString(@"layoutSubviews"),
             (IMP)DKQOLayoutSubviewsHook, (IMP *)&DKQOOrigLayoutSubviews, "v@:");
    // 原生左划记录是诊断辅助口，装不上不算模块失败。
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
    DKQOlogThrottled(@"install",
        @"左划引用 hook 安装: willDisplay=%d ReusableCommonCell=%d 旧baseCell=%d（开关=%d）",
        willDisplayOK, commonOK, baseOK, DKQOEnabled());
}

// 目标类可能在 constructor 时还没加载：延时补装几次 + 新 bundle 加载
// / 回前台时补装（幂等）。NSBundleDidLoad 对 dyld 在启动时加载的
// framework 不发通知，不能只靠它。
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
        for (NSNumber *delay in @[@0.5, @2.0, @5.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKQOInstall(); });
        }
    });
}

__attribute__((constructor)) static void DKQOConstructor(void) {
    DKQOInstall();
    DKQORetryInstallOnLoad();
}
