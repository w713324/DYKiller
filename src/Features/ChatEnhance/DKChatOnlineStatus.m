// DKChatOnlineStatus.m — 在线状态常显（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:08:45
//
// 研究结论（audit-41.7/classes.json）：原生聊天页已有在线状态显示——
// AWEIMMessageListOnLineComponent（标题下方在线文字）+
// AWEIMMessageListNaviBarTitleAvatarComponent（头像圆点），数据来自
// AWEIMActiveUserManager / AWEIMActiveUserAcquirer 拉取的活跃状态。
// 但拉取与显示有多道门控，推测对应「仅好友/互关、非好友单独通道、
// 企业号、群聊、企业客服、隐私设置互惠」等条件：
//   拉取门：AWEIMActiveUserConfig/Manager 的 canPullFriendActiveStatus、
//           canPullNonFriendsActiveStatusWithSource(Key):、
//           isEnableForSourceType:、canFetchActiveWithGroup…、
//           组件 p_canPullActiveStatus / p_canAcquireGroupOnlineStatusWithConversation:
//   显示门：AWEIMActiveUserInfo canShowActiveStatus、
//           canDisplayEnterpriseNonFriendActiveStatus(…)、canShowOnlineDot:
//   创建门：AWEIMMessageListOnLineComponent +canCreateComponentWithContext:
// 开关开时把这些门一律放行，让原生组件自己拉取并显示真实状态；
// 不伪造 online 值（对方不在线/无数据时仍不显示或显示原生离线文案），
// 不碰 settingEnableDisplayOnline / canUpdateMyActiveStatus（那是自己
// 在线状态的隐私与上报，放行它们可能把自己的状态暴露给对方）。
// IESIMOnlineStatusLongConnServiceImpl 只有 startObserving…/messageReceived:，
// 是长连接下行通道，无显示门控可放，不 hook；TIMXPBNOnlineStatus 是
// protobuf 模型，无 ObjC 方法，不 hook。
// 与已有「移除在线状态显示」(DYKillerChatRemoveOnline) 同时开时以移除为准。
//
// 接口核实：下列类/selector 均在 classes.json 中逐一核对存在（见文件尾注）。
// 转储无类型编码，参数形态靠 DKCEHook 签名校验在真机兜底，不符自动跳过。
//
// 开关：DYKillerChatOnlineStatus（默认关）。关时所有 hook 直接走原实现。
// 生效时机：门控多在进聊天页/组件挂载时判定，开关变更后重新进入聊天页最稳；
// 组件 hostVC_viewWillAppear 时额外触发一次原生刷新（p_updateActiveUserState）。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEonlineEnabled(void) {
    return DKPrefBool(DKCEKeyChatOnlineStatus) && !DKPrefBool(DKCEKeyChatRemoveOnline);
}

#pragma mark - 门控放行 hook（形态各异，逐个写明）

// 无参 BOOL 门：canShowActiveStatus / p_canPullActiveStatus /
// canDisplayEnterpriseNonFriendActiveStatus / canPullFriendActiveStatus
static BOOL (*DKCEorigCanShowActiveStatus)(id, SEL);
static BOOL DKCEcanShowActiveStatusHook(id owner, SEL selector) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanShowActiveStatus(owner, selector);
}
static BOOL (*DKCEorigCanPullActiveStatus)(id, SEL);
static BOOL DKCEcanPullActiveStatusHook(id owner, SEL selector) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanPullActiveStatus(owner, selector);
}
static BOOL (*DKCEorigCanDisplayEnterprise)(id, SEL);
static BOOL DKCEcanDisplayEnterpriseHook(id owner, SEL selector) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanDisplayEnterprise(owner, selector);
}
static BOOL (*DKCEorigConfigCanPullFriend)(id, SEL);
static BOOL DKCEconfigCanPullFriendHook(id owner, SEL selector) {
    return DKCEonlineEnabled() ? YES : DKCEorigConfigCanPullFriend(owner, selector);
}
static BOOL (*DKCEorigManagerCanPullFriend)(id, SEL);
static BOOL DKCEmanagerCanPullFriendHook(id owner, SEL selector) {
    return DKCEonlineEnabled() ? YES : DKCEorigManagerCanPullFriend(owner, selector);
}

// 单对象参 BOOL 门：p_canAcquireGroupOnlineStatusWithConversation:（两个组件各一份）、
// canShowOnlineDot:、canFetchActiveWithGroupSessionID:、canFetchActiveWithGroupCon:、
// canPullNonFriendsActiveStatusWithSourceKey:、+canCreateComponentWithContext:
static BOOL (*DKCEorigOnlineCanAcquireGroup)(id, SEL, id);
static BOOL DKCEonlineCanAcquireGroupHook(id owner, SEL selector, id conversation) {
    return DKCEonlineEnabled() ? YES : DKCEorigOnlineCanAcquireGroup(owner, selector, conversation);
}
static BOOL (*DKCEorigCellCanAcquireGroup)(id, SEL, id);
static BOOL DKCEcellCanAcquireGroupHook(id owner, SEL selector, id conversation) {
    return DKCEonlineEnabled() ? YES : DKCEorigCellCanAcquireGroup(owner, selector, conversation);
}
static BOOL (*DKCEorigCanShowOnlineDot)(id, SEL, id);
static BOOL DKCEcanShowOnlineDotHook(id owner, SEL selector, id value) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanShowOnlineDot(owner, selector, value);
}
static BOOL (*DKCEorigCanFetchGroupSession)(id, SEL, id);
static BOOL DKCEcanFetchGroupSessionHook(id owner, SEL selector, id value) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanFetchGroupSession(owner, selector, value);
}
static BOOL (*DKCEorigCanFetchGroupCon)(id, SEL, id);
static BOOL DKCEcanFetchGroupConHook(id owner, SEL selector, id value) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanFetchGroupCon(owner, selector, value);
}
static BOOL (*DKCEorigCanPullNonFriendKey)(id, SEL, id);
static BOOL DKCEcanPullNonFriendKeyHook(id owner, SEL selector, id value) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanPullNonFriendKey(owner, selector, value);
}
static BOOL (*DKCEorigOnlineCanCreate)(id, SEL, id);
static BOOL DKCEonlineCanCreateHook(id owner, SEL selector, id context) {
    if (DKCEorigOnlineCanCreate(owner, selector, context)) return YES;
    return DKCEonlineEnabled();
}

// 双对象参 BOOL 门：canDisplayEnterpriseNonFriendActiveStatus:nonFriendActiveInfo:
static BOOL (*DKCEorigCanDisplayEnterpriseInfo)(id, SEL, id, id);
static BOOL DKCEcanDisplayEnterpriseInfoHook(id owner, SEL selector, id value, id info) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanDisplayEnterpriseInfo(owner, selector, value, info);
}

// 整型枚举参 BOOL 门：isEnableForSourceType:、canPullNonFriendsActiveStatusWithSource:
// （后者参数也可能是对象，签名校验不符时自动跳过，靠 WithSourceKey: 一路兜底）
static BOOL (*DKCEorigIsEnableForSource)(id, SEL, NSInteger);
static BOOL DKCEisEnableForSourceHook(id owner, SEL selector, NSInteger sourceType) {
    return DKCEonlineEnabled() ? YES : DKCEorigIsEnableForSource(owner, selector, sourceType);
}
static BOOL (*DKCEorigCanPullNonFriendSource)(id, SEL, NSInteger);
static BOOL DKCEcanPullNonFriendSourceHook(id owner, SEL selector, NSInteger source) {
    return DKCEonlineEnabled() ? YES : DKCEorigCanPullNonFriendSource(owner, selector, source);
}

#pragma mark - 回到聊天页时触发原生刷新

static void (*DKCEorigOnlineViewWillAppear)(id, SEL);
static void DKCEonlineViewWillAppearHook(id owner, SEL selector) {
    DKCEorigOnlineViewWillAppear(owner, selector);
    if (!DKCEonlineEnabled()) return;
    // 开关在设置页刚打开、组件此前按门控未拉取时，借原生更新口补拉一次。
    SEL update = NSSelectorFromString(@"p_updateActiveUserState");
    if ([owner respondsToSelector:update]) {
        @try { ((void (*)(id, SEL))objc_msgSend)(owner, update); }
        @catch (__unused NSException *exception) {}
    }
}

#pragma mark - 安装

static void DKCEinstallOnlineStatus(void) {
    BOOL ok = YES;
    // 显示门 / 组件拉取门（实例方法）
    ok &= DKCEHook(NSClassFromString(@"AWEIMActiveUserInfo"),
                   NSSelectorFromString(@"canShowActiveStatus"),
                   (IMP)DKCEcanShowActiveStatusHook, (IMP *)&DKCEorigCanShowActiveStatus, "B@:");
    Class onlineComponent = NSClassFromString(@"AWEIMMessageListOnLineComponent");
    ok &= DKCEHook(onlineComponent, NSSelectorFromString(@"p_canPullActiveStatus"),
                   (IMP)DKCEcanPullActiveStatusHook, (IMP *)&DKCEorigCanPullActiveStatus, "B@:");
    ok &= DKCEHook(onlineComponent, NSSelectorFromString(@"canDisplayEnterpriseNonFriendActiveStatus"),
                   (IMP)DKCEcanDisplayEnterpriseHook, (IMP *)&DKCEorigCanDisplayEnterprise, "B@:");
    ok &= DKCEHook(onlineComponent, NSSelectorFromString(@"p_canAcquireGroupOnlineStatusWithConversation:"),
                   (IMP)DKCEonlineCanAcquireGroupHook, (IMP *)&DKCEorigOnlineCanAcquireGroup, "B@:@");
    ok &= DKCEHook(onlineComponent, NSSelectorFromString(@"hostVC_viewWillAppear"),
                   (IMP)DKCEonlineViewWillAppearHook, (IMP *)&DKCEorigOnlineViewWillAppear, "v@:");
    // 组件创建门（类方法）
    ok &= DKCEHook(object_getClass(onlineComponent), NSSelectorFromString(@"canCreateComponentWithContext:"),
                   (IMP)DKCEonlineCanCreateHook, (IMP *)&DKCEorigOnlineCanCreate, "B@:@");
    // 聊天列表圆点（附带补显，同一套活跃数据）
    ok &= DKCEHook(NSClassFromString(@"AWEIMChatCellOnLineDotComponent"),
                   NSSelectorFromString(@"p_canAcquireGroupOnlineStatusWithConversation:"),
                   (IMP)DKCEcellCanAcquireGroupHook, (IMP *)&DKCEorigCellCanAcquireGroup, "B@:@");
    // 企业客服聊天
    Class roleHelper = NSClassFromString(@"AWEIMServiceChatUserRoleHelper");
    ok &= DKCEHook(roleHelper, NSSelectorFromString(@"canShowOnlineDot:"),
                   (IMP)DKCEcanShowOnlineDotHook, (IMP *)&DKCEorigCanShowOnlineDot, "B@:@");
    ok &= DKCEHook(roleHelper, NSSelectorFromString(@"canDisplayEnterpriseNonFriendActiveStatus:nonFriendActiveInfo:"),
                   (IMP)DKCEcanDisplayEnterpriseInfoHook, (IMP *)&DKCEorigCanDisplayEnterpriseInfo, "B@:@@");
    // 拉取门（类方法）
    Class config = object_getClass(NSClassFromString(@"AWEIMActiveUserConfig"));
    ok &= DKCEHook(config, NSSelectorFromString(@"canPullFriendActiveStatus"),
                   (IMP)DKCEconfigCanPullFriendHook, (IMP *)&DKCEorigConfigCanPullFriend, "B@:");
    ok &= DKCEHook(config, NSSelectorFromString(@"canPullNonFriendsActiveStatusWithSourceKey:"),
                   (IMP)DKCEcanPullNonFriendKeyHook, (IMP *)&DKCEorigCanPullNonFriendKey, "B@:@");
    // 参数形态未定，装不上不算失败（WithSourceKey: 已覆盖同义门控）。
    DKCEHook(config, NSSelectorFromString(@"canPullNonFriendsActiveStatusWithSource:"),
             (IMP)DKCEcanPullNonFriendSourceHook, (IMP *)&DKCEorigCanPullNonFriendSource, "B@:q");
    Class manager = object_getClass(NSClassFromString(@"AWEIMActiveUserManager"));
    ok &= DKCEHook(manager, NSSelectorFromString(@"canPullFriendActiveStatus"),
                   (IMP)DKCEmanagerCanPullFriendHook, (IMP *)&DKCEorigManagerCanPullFriend, "B@:");
    ok &= DKCEHook(manager, NSSelectorFromString(@"isEnableForSourceType:"),
                   (IMP)DKCEisEnableForSourceHook, (IMP *)&DKCEorigIsEnableForSource, "B@:q");
    ok &= DKCEHook(manager, NSSelectorFromString(@"canFetchActiveWithGroupSessionID:"),
                   (IMP)DKCEcanFetchGroupSessionHook, (IMP *)&DKCEorigCanFetchGroupSession, "B@:@");
    ok &= DKCEHook(manager, NSSelectorFromString(@"canFetchActiveWithGroupCon:"),
                   (IMP)DKCEcanFetchGroupConHook, (IMP *)&DKCEorigCanFetchGroupCon, "B@:@");
    if (onlineComponent) {
        DKCElog(@"online-status hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
    }
}

__attribute__((constructor)) static void DKCEonlineStatusConstructor(void) {
    DKCEinstallOnlineStatus();
    DKCERetryInstallOnLoad(^{ DKCEinstallOnlineStatus(); });
}

// classes.json 核实记录（41.7.0，135314 类）：
// AWEIMActiveUserInfo -canShowActiveStatus ✓
// AWEIMMessageListOnLineComponent -p_canPullActiveStatus ✓
//   -canDisplayEnterpriseNonFriendActiveStatus ✓
//   -p_canAcquireGroupOnlineStatusWithConversation: ✓
//   -hostVC_viewWillAppear ✓ -p_updateActiveUserState ✓
//   +canCreateComponentWithContext: ✓
// AWEIMChatCellOnLineDotComponent -p_canAcquireGroupOnlineStatusWithConversation: ✓
// AWEIMServiceChatUserRoleHelper -canShowOnlineDot: ✓
//   -canDisplayEnterpriseNonFriendActiveStatus:nonFriendActiveInfo: ✓
// AWEIMActiveUserConfig +canPullFriendActiveStatus ✓
//   +canPullNonFriendsActiveStatusWithSourceKey: ✓
//   +canPullNonFriendsActiveStatusWithSource: ✓
// AWEIMActiveUserManager +canPullFriendActiveStatus ✓ +isEnableForSourceType: ✓
//   +canFetchActiveWithGroupSessionID: ✓ +canFetchActiveWithGroupCon: ✓
