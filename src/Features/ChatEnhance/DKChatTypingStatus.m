// DKChatTypingStatus.m — 输入状态显示（对方正在输入，基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:08:45
//
// 研究结论（audit-41.7/classes.json）：原生私聊已有完整的「对方正在输入」
// 通道，不是没有——
//   上行（自己输入时上报）：AWEIMInputStateManager reportInputStateWithText:
//     -> TIMXOConversation sendInputStatus:extra:completion: 等；
//   下行（收到对方状态）：AWEIMP2PInputStateMessage ->
//     AWEIMInputStateReceiver（monitorInputStateWithconversationID:… 注册监听、
//     canCacheInputStateWithMessage: 决定是否缓存、partInclusive/partExclusive
//     名单、readLastOnlinePrivacyDataFromDisk 读在线隐私数据）->
//   显示：AWEIMMessageListInputStateComponent 标题栏 inputLabel，
//     shouldShowInputStateInNaviBar 决定是否在标题栏显示、
//     inputStateStringForNaviBar 给文案、hasDisplayInputState 为当前状态。
// 推测显示受关系/隐私互惠条件限制（与在线状态同一套隐私口径）。
// 开关开时放行三道门：组件创建、标题栏显示、接收端缓存；
// 文案与状态仍由原生数据驱动，不伪造「正在输入」，对方没输入就不显示。
// 不碰上行上报（自己是否上报输入状态维持原生行为，不额外暴露）。
// _TtC5ChatX15TypingIndicator 只有 init/didMoveToWindow 等视图方法、
// _TtC7FlowIMX13TypingContent 只有 description/init，属 AI/流式消息的
// 打字动画，与私聊对方输入状态无关，不 hook。
// 电商客服聊天另有 AWEECOMIM… 一套（isInputStatusActive /
// p_shouldShowInputStatusWithShopInfo:），顺带放行其显示门。
//
// 接口核实：下列类/selector 均在 classes.json 中逐一核对存在（见文件尾注）。
// 转储无类型编码，参数形态靠 DKCEHook 签名校验在真机兜底，不符自动跳过。
//
// 开关：DYKillerChatTypingStatus（默认关）。关时所有 hook 直接走原实现。
// 生效时机：监听注册多在进聊天页/组件挂载时发生，开关变更后重新进入聊天页最稳；
// 组件 hostVC_viewDidLoad 后额外触发一次原生 p_updateInputState。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEtypingEnabled(void) { return DKPrefBool(DKCEKeyChatTypingStatus); }

#pragma mark - 门控放行 hook

// 标题栏显示门：shouldShowInputStateInNaviBar
static BOOL (*DKCEorigShouldShowInputState)(id, SEL);
static BOOL DKCEshouldShowInputStateHook(id owner, SEL selector) {
    return DKCEtypingEnabled() ? YES : DKCEorigShouldShowInputState(owner, selector);
}

// 组件创建门（类方法）：+canCreateComponentWithContext:
static BOOL (*DKCEorigTypingCanCreate)(id, SEL, id);
static BOOL DKCEtypingCanCreateHook(id owner, SEL selector, id context) {
    if (DKCEorigTypingCanCreate(owner, selector, context)) return YES;
    return DKCEtypingEnabled();
}

// 接收端缓存门：canCacheInputStateWithMessage:
// （隐私名单/互惠条件挡下时状态根本不进缓存，放行后原生分发照常走）
static BOOL (*DKCEorigCanCacheInputState)(id, SEL, id);
static BOOL DKCEcanCacheInputStateHook(id owner, SEL selector, id message) {
    return DKCEtypingEnabled() ? YES : DKCEorigCanCacheInputState(owner, selector, message);
}

// 电商客服聊天显示门：p_shouldShowInputStatusWithShopInfo:
static BOOL (*DKCEorigEcomShouldShowInput)(id, SEL, id);
static BOOL DKCEecomShouldShowInputHook(id owner, SEL selector, id shopInfo) {
    return DKCEtypingEnabled() ? YES : DKCEorigEcomShouldShowInput(owner, selector, shopInfo);
}

#pragma mark - 组件挂载后触发原生刷新

static void (*DKCEorigTypingViewDidLoad)(id, SEL);
static void DKCEtypingViewDidLoadHook(id owner, SEL selector) {
    DKCEorigTypingViewDidLoad(owner, selector);
    if (!DKCEtypingEnabled()) return;
    SEL update = NSSelectorFromString(@"p_updateInputState");
    if ([owner respondsToSelector:update]) {
        @try { ((void (*)(id, SEL))objc_msgSend)(owner, update); }
        @catch (__unused NSException *exception) {}
    }
}

#pragma mark - 安装

static void DKCEinstallTypingStatus(void) {
    BOOL ok = YES;
    Class component = NSClassFromString(@"AWEIMMessageListInputStateComponent");
    ok &= DKCEHook(component, NSSelectorFromString(@"shouldShowInputStateInNaviBar"),
                   (IMP)DKCEshouldShowInputStateHook, (IMP *)&DKCEorigShouldShowInputState, "B@:");
    ok &= DKCEHook(component, NSSelectorFromString(@"hostVC_viewDidLoad"),
                   (IMP)DKCEtypingViewDidLoadHook, (IMP *)&DKCEorigTypingViewDidLoad, "v@:");
    ok &= DKCEHook(object_getClass(component), NSSelectorFromString(@"canCreateComponentWithContext:"),
                   (IMP)DKCEtypingCanCreateHook, (IMP *)&DKCEorigTypingCanCreate, "B@:@");
    ok &= DKCEHook(NSClassFromString(@"AWEIMInputStateReceiver"),
                   NSSelectorFromString(@"canCacheInputStateWithMessage:"),
                   (IMP)DKCEcanCacheInputStateHook, (IMP *)&DKCEorigCanCacheInputState, "B@:@");
    // 电商客服聊天是附带通道，装不上不算失败。
    DKCEHook(NSClassFromString(@"AWEECOMIMChatDetailNavigationView"),
             NSSelectorFromString(@"p_shouldShowInputStatusWithShopInfo:"),
             (IMP)DKCEecomShouldShowInputHook, (IMP *)&DKCEorigEcomShouldShowInput, "B@:@");
    if (component) {
        DKCElog(@"typing-status hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
    }
}

__attribute__((constructor)) static void DKCEtypingStatusConstructor(void) {
    DKCEinstallTypingStatus();
    DKCERetryInstallOnLoad(^{ DKCEinstallTypingStatus(); });
}

// classes.json 核实记录（41.7.0，135314 类）：
// AWEIMMessageListInputStateComponent -shouldShowInputStateInNaviBar ✓
//   -hostVC_viewDidLoad ✓ -p_updateInputState ✓
//   -inputStateStringForNaviBar ✓（只读不 hook）-hasDisplayInputState ✓（同上）
//   +canCreateComponentWithContext: ✓
// AWEIMInputStateReceiver -canCacheInputStateWithMessage: ✓
//   +monitorInputStateWithconversationID:secPeerUid:peerUid:conversation:type:completion: ✓（原生注册，不 hook）
// AWEECOMIMChatDetailNavigationView -p_shouldShowInputStatusWithShopInfo: ✓
// 上行通道（不 hook）：AWEIMInputStateManager -reportInputStateWithText: ✓
//   TIMXOConversation -sendInputStatus:extra:completion: ✓
