// DKChatTypingStatus.m — 屏蔽输入状态（对方看不到你正在输入，基线抖音 41.7.0）
// 版本日期: 2026-12-28 17:04:01
//
// 语义纠正：旧版误做成「显示对方正在输入」（放行标题栏/缓存显示门），
// Zhu 真机反馈要的是屏蔽自己的输入状态上报。本版删除全部显示放行逻辑
// （shouldShowInputStateInNaviBar / canCreateComponentWithContext: /
// canCacheInputStateWithMessage: / 电商 p_shouldShowInputStatusWithShopInfo:），
// 改为开关开时彻底拦截自己输入状态的上行；对方是否显示维持原生行为。
// 开关 key 不变：DYKillerChatTypingStatus（默认关，关时全部走原实现）。
//
// 上行链路证据（audit-41.7/classes.json + AwemeCore 二进制反汇编/交叉引用，
// 41.7.0；签名编码为二进制实测值，见文件尾注）：
//
// 通道 A（私聊/B2C 商家会话，P2P 消息）：
//   AWEIMMessageListInputStateComponent
//     -inputStateDidChangeWithText:withGrowingTextView:（输入框变化）
//     -didFetchMsgWithMessageGroupArray:…（拉到消息后重评）
//     -> AWEIMInputStateManager -reportInputStateWithText:
//        门控：对方拉黑状态、enableB2CSendInputStateWithCon:（B2C 发送开关）
//        或 followStatus==2、shouldReportInputState（最近 180 秒内有有效
//        消息才为真，p_startCountdownWithMessageIfNeeded: 维护）、
//        isKeyboardActive；通过后起 repeating NSTimer（reportInterval）
//        周期调用 -p_reportInputState（心跳式持续上报，非立即发送）。
//        setIsKeyboardActive:/回前台也会以 currentText 重调 report…；
//        键盘收起/进后台/clear 走 -p_clearTimer 停表。
//     -> -p_reportInputState 组 {"input_status": state} JSON
//        （state: 1=正在输入[文本非空]、2=发送成功后清空、0=停止[清空未发]），
//        ext 带 from_role_list/to_role_list，经
//        IESIMConversationDataManager
//        -sendMessageP2P:messageType:content:ext:toConversation:complection:
//        （messageType=1，visibleUser=对方）发出；state=0 时顺带 p_clearTimer。
//   交叉引用证实 sendMessageP2P:messageType:… 全二进制仅此一处调用。
//
// 通道 B（用户动作，actionType 3/4 两种输入状态）：
//   AWEIMConversationSendUserActionManager -inputStateDidChange:
//     -> -sendUserActionWithModel:commonParamsForActionType:requestBlock:
//        requestBlock 内 [messageDataController
//          sendInputStatus:actionType extra:commonParams completion:nil]
//     -> AWEIMNewMessageDataController -sendInputStatus:extra:completion:
//     -> IESIMConversationDataManager
//          -sendInputStatus:extra:toConversation:completion:（尾调用转发）
//     -> TIMXOConversation -sendInputStatus:extra:completion:
//          （仅放行 status 3/4，其余静默丢弃且不回调 completion）
//     -> TIMXMessageSender
//          -sendInputStatusMessageWithInputStatus:conversationID:extra:completion:
//     -> TIMXPBAutoFallbackRequest
//          -sendInputStatusMessageWithStatus:extra:conversationType:
//             conversationShortID:conversationID:inInbox: 后 -send。
//   交叉引用证实上述每层在 AwemeCore 内仅有链上这一处真实调用方
//   （其余 adrp+ldr 命中经逐个核对为寄存器复用误报）。
//   completion 类型为 void (^)(NSError *)（TIMXMessageSender 失败路径实测）。
//
// 电商客服（AWEECOMIM…）无自有上行 selector：只有显示侧
// isInputStatusActive/updateInputStatusActive:/inputingMsgRemove 等；
// 给商家打字走的仍是上面 IM 栈（通道 A 的 B2C 门即为此设），一并覆盖。
// _TtC5ChatX15TypingIndicator、_TtC7FlowIMX13TypingContent 是 AI/流式
// 消息打字动画，与私聊输入状态无关，不 hook。
//
// 屏蔽点（开关开时）：
//   A1 reportInputStateWithText: 吞掉（不建心跳 timer）；仅同步 currentText
//      保持管理器状态一致，并 p_clearTimer 停掉开开关前已建的 timer。
//   A2 p_reportInputState 吞掉（实际发送点，含已运行 timer 的心跳）。
//   B1 AWEIMConversationSendUserActionManager inputStateDidChange: 吞掉。
//   B2 保险层：通道 B 的四层 sendInputStatus… 逐层吞掉并以 nil 回调
//      completion（防 Swift/动态调用等交叉引用看不到的旁路）；
//      TIMXPBAutoFallbackRequest 是请求配置层、唯一调用方是
//      TIMXMessageSender（已被 B2 覆盖），吞它可能留下半配置请求被
//      调用方继续 -send，故不 hook。
//   不碰正常消息发送、sendUserAction 的进/退会话等其它 actionType、
//   已读/在线状态通道。
//
// 已上报再开开关的补发停止：p_reportInputState 放行时按原生同一口径
// 推断并记录本管理器上次上报的 state（关联对象）。开关开后若上次为 1，
// 借原生 p_reportInputState 补发一次 state=0：临时把 currentText 置空、
// markSendSuccess 置 NO 后调原实现（其 state=0 分支还会自清 timer），
// 再恢复 currentText（markSendSuccess 保持 NO，视为已消费）。
// 前提是 A2 hook 已装上；装不上时不补发（避免误发 state=1），
// 对方靠接收端缓存超时消失。通道 B 无状态记录：开开关前已发出的
// 3/4 无法撤回，同样靠对方超时；之后不再发送。
//
// 防御式 hook 沿用 DKChatEnhanceCore.h：签名校验不符跳过并记日志，
// constructor + bundle 加载/回前台补装。纯本地零联网。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEtypingEnabled(void) { return DKPrefBool(DKCEKeyChatTypingStatus); }

#pragma mark - 上次上报状态记录（补发停止用）

static const void *kDKCEtypingLastState = &kDKCEtypingLastState;

static NSInteger DKCEtypingLastState(id manager) {
    NSNumber *value = objc_getAssociatedObject(manager, kDKCEtypingLastState);
    return value ? value.integerValue : -1;
}

static void DKCEtypingSetLastState(id manager, NSInteger state) {
    objc_setAssociatedObject(manager, kDKCEtypingLastState, @(state),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 按原生 p_reportInputState 同一口径推断将要上报的 state：
// 文本非空=1；文本空且 markSendSuccess=2；其余=0。getter 缺失返回 -1。
static NSInteger DKCEtypingInferredState(id manager) {
    SEL textSel = NSSelectorFromString(@"currentText");
    SEL markSel = NSSelectorFromString(@"markSendSuccess");
    if (![manager respondsToSelector:textSel] ||
        ![manager respondsToSelector:markSel]) return -1;
    @try {
        NSString *text = ((id (*)(id, SEL))objc_msgSend)(manager, textSel);
        if ([text isKindOfClass:NSString.class] && text.length > 0) return 1;
        BOOL mark = ((BOOL (*)(id, SEL))objc_msgSend)(manager, markSel);
        return mark ? 2 : 0;
    } @catch (__unused NSException *exception) {
        return -1;
    }
}

#pragma mark - 通道 A：AWEIMInputStateManager

static void (*DKCEorigReportInputStateWithText)(id, SEL, id);
static void (*DKCEorigPReportInputState)(id, SEL);
static BOOL DKCEpReportHookInstalled = NO;

// 补发一次 state=0。仅在 A2 hook 已装、且上次上报为 1 时调用。
static void DKCEtypingForceStopReport(id manager) {
    if (!DKCEpReportHookInstalled || !DKCEorigPReportInputState) return;
    if (DKCEtypingLastState(manager) != 1) return;
    SEL textSel = NSSelectorFromString(@"currentText");
    SEL setTextSel = NSSelectorFromString(@"setCurrentText:");
    SEL setMarkSel = NSSelectorFromString(@"setMarkSendSuccess:");
    if (![manager respondsToSelector:textSel] ||
        ![manager respondsToSelector:setTextSel] ||
        ![manager respondsToSelector:setMarkSel]) {
        DKCEtypingSetLastState(manager, 0);
        return;
    }
    NSString *savedText = nil;
    BOOL textCleared = NO;
    @try {
        savedText = ((id (*)(id, SEL))objc_msgSend)(manager, textSel);
        ((void (*)(id, SEL, id))objc_msgSend)(manager, setTextSel, @"");
        textCleared = YES;
        ((void (*)(id, SEL, BOOL))objc_msgSend)(manager, setMarkSel, NO);
        DKCEorigPReportInputState(manager, NSSelectorFromString(@"p_reportInputState"));
        DKCElog(@"typing-status 已补发停止上报（state=0）");
    } @catch (__unused NSException *exception) {
    } @finally {
        // 原实现抛异常也不能把 currentText 留在临时清空状态。
        if (textCleared) {
            @try { ((void (*)(id, SEL, id))objc_msgSend)(manager, setTextSel, savedText); }
            @catch (__unused NSException *exception) {}
        }
    }
    DKCEtypingSetLastState(manager, 0);
}

static void DKCEtypingClearTimer(id manager) {
    SEL clearSel = NSSelectorFromString(@"p_clearTimer");
    if (![manager respondsToSelector:clearSel]) return;
    @try { ((void (*)(id, SEL))objc_msgSend)(manager, clearSel); }
    @catch (__unused NSException *exception) {}
}

// A1：输入变化入口。开时吞掉（不建心跳），只同步 currentText 并停旧 timer。
static void DKCEreportInputStateWithTextHook(id owner, SEL selector, id text) {
    if (!DKCEtypingEnabled()) {
        DKCEorigReportInputStateWithText(owner, selector, text);
        return;
    }
    SEL setTextSel = NSSelectorFromString(@"setCurrentText:");
    if ([owner respondsToSelector:setTextSel]) {
        @try { ((void (*)(id, SEL, id))objc_msgSend)(owner, setTextSel, text); }
        @catch (__unused NSException *exception) {}
    }
    DKCEtypingForceStopReport(owner);
    DKCEtypingClearTimer(owner);
}

// A2：实际发送点（含心跳 timer）。关时记录将上报的 state 后放行；
// 开时吞掉，必要时先补发停止。
static void DKCEpReportInputStateHook(id owner, SEL selector) {
    if (!DKCEtypingEnabled()) {
        NSInteger state = DKCEtypingInferredState(owner);
        if (state >= 0) DKCEtypingSetLastState(owner, state);
        DKCEorigPReportInputState(owner, selector);
        return;
    }
    DKCEtypingForceStopReport(owner);
}

#pragma mark - 通道 B：用户动作 sendInputStatus

// B1：触发点。开时吞掉，不组模型、不进 sendUserAction 流程。
static void (*DKCEorigInputStateDidChange)(id, SEL, id);
static void DKCEinputStateDidChangeHook(id owner, SEL selector, id state) {
    if (!DKCEtypingEnabled()) {
        DKCEorigInputStateDidChange(owner, selector, state);
    }
}

// B2 保险层：逐层吞掉，completion 以 nil（成功语义）回调。
typedef void (^DKCEtypingCompletion)(NSError *error);

static void DKCEtypingComplete(DKCEtypingCompletion completion) {
    if (completion) completion(nil);
}

static void (*DKCEorigDCSendInputStatus)(id, SEL, NSInteger, id, DKCEtypingCompletion);
static void DKCEdataControllerSendInputStatusHook(id owner, SEL selector,
                                                  NSInteger status, id extra,
                                                  DKCEtypingCompletion completion) {
    if (!DKCEtypingEnabled()) {
        DKCEorigDCSendInputStatus(owner, selector, status, extra, completion);
        return;
    }
    DKCEtypingComplete(completion);
}

static void (*DKCEorigIESIMSendInputStatus)(id, SEL, NSInteger, id, id, DKCEtypingCompletion);
static void DKCEiesimSendInputStatusHook(id owner, SEL selector,
                                         NSInteger status, id extra, id conversation,
                                         DKCEtypingCompletion completion) {
    if (!DKCEtypingEnabled()) {
        DKCEorigIESIMSendInputStatus(owner, selector, status, extra, conversation, completion);
        return;
    }
    DKCEtypingComplete(completion);
}

static void (*DKCEorigTIMXOSendInputStatus)(id, SEL, NSInteger, id, DKCEtypingCompletion);
static void DKCEtimxoSendInputStatusHook(id owner, SEL selector,
                                         NSInteger status, id extra,
                                         DKCEtypingCompletion completion) {
    if (!DKCEtypingEnabled()) {
        DKCEorigTIMXOSendInputStatus(owner, selector, status, extra, completion);
        return;
    }
    DKCEtypingComplete(completion);
}

static void (*DKCEorigSenderSendInputStatus)(id, SEL, NSInteger, id, id, DKCEtypingCompletion);
static void DKCEsenderSendInputStatusHook(id owner, SEL selector,
                                          NSInteger status, id conversationID, id extra,
                                          DKCEtypingCompletion completion) {
    if (!DKCEtypingEnabled()) {
        DKCEorigSenderSendInputStatus(owner, selector, status, conversationID, extra, completion);
        return;
    }
    DKCEtypingComplete(completion);
}

#pragma mark - 安装

static void DKCEinstallTypingStatus(void) {
    Class manager = NSClassFromString(@"AWEIMInputStateManager");
    BOOL okA1 = DKCEHook(manager, NSSelectorFromString(@"reportInputStateWithText:"),
                         (IMP)DKCEreportInputStateWithTextHook,
                         (IMP *)&DKCEorigReportInputStateWithText, "v@:@");
    BOOL okA2 = DKCEHook(manager, NSSelectorFromString(@"p_reportInputState"),
                         (IMP)DKCEpReportInputStateHook,
                         (IMP *)&DKCEorigPReportInputState, "v@:");
    if (okA2) DKCEpReportHookInstalled = YES;

    BOOL okB1 = DKCEHook(NSClassFromString(@"AWEIMConversationSendUserActionManager"),
                         NSSelectorFromString(@"inputStateDidChange:"),
                         (IMP)DKCEinputStateDidChangeHook,
                         (IMP *)&DKCEorigInputStateDidChange, "v@:@");
    // B2 保险层：任一层装上即可截断通道 B，装不上不算整体失败。
    BOOL okB2 = NO;
    okB2 |= DKCEHook(NSClassFromString(@"AWEIMNewMessageDataController"),
                     NSSelectorFromString(@"sendInputStatus:extra:completion:"),
                     (IMP)DKCEdataControllerSendInputStatusHook,
                     (IMP *)&DKCEorigDCSendInputStatus, "v@:q@@?");
    okB2 |= DKCEHook(NSClassFromString(@"IESIMConversationDataManager"),
                     NSSelectorFromString(@"sendInputStatus:extra:toConversation:completion:"),
                     (IMP)DKCEiesimSendInputStatusHook,
                     (IMP *)&DKCEorigIESIMSendInputStatus, "v@:q@@@?");
    okB2 |= DKCEHook(NSClassFromString(@"TIMXOConversation"),
                     NSSelectorFromString(@"sendInputStatus:extra:completion:"),
                     (IMP)DKCEtimxoSendInputStatusHook,
                     (IMP *)&DKCEorigTIMXOSendInputStatus, "v@:q@@?");
    okB2 |= DKCEHook(NSClassFromString(@"TIMXMessageSender"),
                     NSSelectorFromString(@"sendInputStatusMessageWithInputStatus:conversationID:extra:completion:"),
                     (IMP)DKCEsenderSendInputStatusHook,
                     (IMP *)&DKCEorigSenderSendInputStatus, "v@:q@@@?");
    if (manager) {
        DKCElog(@"typing-status 屏蔽 hook 安装 A1=%d A2=%d B1=%d B2=%d",
                okA1, okA2, okB1, okB2);
    }
}

__attribute__((constructor)) static void DKCEtypingStatusConstructor(void) {
    DKCEinstallTypingStatus();
    DKCERetryInstallOnLoad(^{ DKCEinstallTypingStatus(); });
}

// 二进制实测签名（41.7.0 AwemeCore，相对方法表类型编码）：
// AWEIMInputStateManager
//   -reportInputStateWithText: v24@0:8@16 -> 期望 "v@:@"
//   -p_reportInputState v16@0:8 -> "v@:"
//   -currentText @16@0:8 / -setCurrentText: v24@0:8@16（只动态调用）
//   -markSendSuccess B16@0:8 / -setMarkSendSuccess: v20@0:8B16（同上）
//   -p_clearTimer v16@0:8（同上）
// AWEIMConversationSendUserActionManager
//   -inputStateDidChange: v24@0:8@16 -> "v@:@"
// AWEIMNewMessageDataController
//   -sendInputStatus:extra:completion: v40@0:8q16@24@?32 -> "v@:q@@?"
// IESIMConversationDataManager
//   -sendInputStatus:extra:toConversation:completion:
//     v48@0:8q16@24@32@?40 -> "v@:q@@@?"
// TIMXOConversation
//   -sendInputStatus:extra:completion: v40@0:8q16@24@?32 -> "v@:q@@?"
// TIMXMessageSender
//   -sendInputStatusMessageWithInputStatus:conversationID:extra:completion:
//     v44@0:8i16@20@28@?36 -> "v@:q@@@?"（q 兼容 i，见 DKCEHook 说明）
// 不 hook：TIMXPBAutoFallbackRequest
//   -sendInputStatusMessageWithStatus:extra:conversationType:
//     conversationShortID:conversationID:inInbox: v52@0:8i16@20i28q32@40i48
//   （请求配置层，唯一调用方 TIMXMessageSender 已覆盖）
//
// 真机待验证：
// 1. 开关开进私聊打字/持续打字/删空/发送，对方全程看不到「正在输入」，
//    且自己消息正常发送、对方显示侧（对方打字时）维持原生。
// 2. 开关关打字，对方能看到「正在输入」（原生行为未被破坏）。
// 3. 打字中途开开关：对方提示应很快消失（补发 state=0）；
//    通道 B 已发出的状态靠对方超时消失，观察消失时长。
// 4. 给商家/客服会话打字（B2C/电商），对方看不到输入状态。
// 5. 日志出现「typing-status 屏蔽 hook 安装 A1=1 A2=1 B1=1 B2=1」；
//    任一为 0 说明该层签名/类名变化，需复查。
