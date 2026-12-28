// DKChatReadReceipt.m — 屏蔽已读（不上传自己的已读记录，基线抖音 41.7.0）
// 版本日期: 2026-12-28 19:20:00
//
// 语义（Zhu 明确）：不上传「我的」已读记录，对方看不到我已读；
// 不是屏蔽对方的已读记录——对方已读我消息的显示维持原生，不碰
// readReceipt 拉取/显示通道（TIMXOConversationReadReceipt 等一律不 hook）。
//
// 实现：TIMXMessageMarkAsReadOperator 的 markConversationAsRead:…sendToServer:
// 系列自带 sendToServer 开关，开关开时强制传 NO：本地照常标已读
// （角标/未读数本地清除），但不向服务端上报 readIndex，对方不显示已读。
// markAll/markStrangerBox 的 WithSendToServerFlag 同理强制 NO；
// p_markConversationsAsRead…sendToServerFlag 是批量同步入口，一并强制 NO，
// 防离线/批量路径补传。电商客服 TIMXECOM…sendToServer: 同口径。
// 签名校验不符自动跳过只记日志（DKChatEnhanceCore 防御式 hook）。
// 2026-12-28 真机无效根因：tillPullIndex/tillBadgeCount 实为 NSNumber 对象
// （41.7 二进制编码 v52@0:8@16@24@32@40B48），旧版写 q 整数签名，
// 全部 mark hook 被签名校验跳过、从未安装。现按实测编码修正，并补
// ecom_mark…convUnreadUnion:sendToServer: 与 syncMark… 两条电商路径。
// 注意：回复对方消息本身会暴露已看；多设备间已读同步也会停。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEreadEnabled(void) { return DKPrefBool(@"DYKillerChatBlockReadReceipt"); }

static IMP DKCEorigMark1, DKCEorigMark2, DKCEorigMark3, DKCEorigMark4;
static IMP DKCEorigMarkAll, DKCEorigMarkStranger, DKCEorigMarkBatch;
static IMP DKCEorigEcom1, DKCEorigEcom2;
static IMP DKCEorigEcomUnion1, DKCEorigEcomUnion2, DKCEorigEcomUnion3, DKCEorigEcomSync;

static void DKCEmark1(id self_, SEL _cmd, id conv, id pull, id badge, id mute, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark1) ((void (*)(id, SEL, id, id, id, id, BOOL))DKCEorigMark1)(self_, _cmd, conv, pull, badge, mute, send);
}
static void DKCEmark2(id self_, SEL _cmd, id conv, id pull, id badge, id mute, BOOL send, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark2) ((void (*)(id, SEL, id, id, id, id, BOOL, id))DKCEorigMark2)(self_, _cmd, conv, pull, badge, mute, send, completion);
}
static void DKCEmark3(id self_, SEL _cmd, id conv, id pull, id badge, id thread, id mute, BOOL send, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark3) ((void (*)(id, SEL, id, id, id, id, id, BOOL, id))DKCEorigMark3)(self_, _cmd, conv, pull, badge, thread, mute, send, completion);
}
static void DKCEmark4(id self_, SEL _cmd, id conv, id pull, id badge, id thread, id mute, BOOL send, id context, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark4) ((void (*)(id, SEL, id, id, id, id, id, BOOL, id, id))DKCEorigMark4)(self_, _cmd, conv, pull, badge, thread, mute, send, context, completion);
}
static void DKCEmarkAll(id self_, SEL _cmd, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMarkAll) ((void (*)(id, SEL, BOOL))DKCEorigMarkAll)(self_, _cmd, send);
}
static void DKCEmarkStranger(id self_, SEL _cmd, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMarkStranger) ((void (*)(id, SEL, BOOL))DKCEorigMarkStranger)(self_, _cmd, send);
}
static void DKCEmarkBatch(id self_, SEL _cmd, id convs, id models, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMarkBatch) ((void (*)(id, SEL, id, id, BOOL))DKCEorigMarkBatch)(self_, _cmd, convs, models, send);
}
static void DKCEecom1(id self_, SEL _cmd, id conv, id pull, id badge, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigEcom1) ((void (*)(id, SEL, id, id, id, BOOL))DKCEorigEcom1)(self_, _cmd, conv, pull, badge, send);
}
static void DKCEecom2(id self_, SEL _cmd, id conv, id pull, id badge, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigEcom2) ((void (*)(id, SEL, id, id, id, BOOL))DKCEorigEcom2)(self_, _cmd, conv, pull, badge, send);
}

// 电商 union 版：conv/pull/badge/union 均为对象，末参 sendToServer。
#define DKCE_ECOM_UNION(name, orig) \
    static void name(id self_, SEL _cmd, id conv, id pull, id badge, id union_, BOOL send) { \
        if (DKCEreadEnabled()) send = NO; \
        if (orig) ((void (*)(id, SEL, id, id, id, id, BOOL))orig)(self_, _cmd, conv, pull, badge, union_, send); \
    }
DKCE_ECOM_UNION(DKCEecomUnion1, DKCEorigEcomUnion1)
DKCE_ECOM_UNION(DKCEecomUnion2, DKCEorigEcomUnion2)
DKCE_ECOM_UNION(DKCEecomUnion3, DKCEorigEcomUnion3)
DKCE_ECOM_UNION(DKCEecomSync, DKCEorigEcomSync)

static void DKCEreadInstall(void) {
    Class op = NSClassFromString(@"TIMXMessageMarkAsReadOperator");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillMuteReadBadgeCountInfos:sendToServer:"),
             (IMP)DKCEmark1, &DKCEorigMark1, "v@:@@@@B");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillMuteReadBadgeCountInfos:sendToServer:completion:"),
             (IMP)DKCEmark2, &DKCEorigMark2, "v@:@@@@B@?");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillThreadbadgeCountInfo:tillMuteReadBadgeCountInfos:sendToServer:completion:"),
             (IMP)DKCEmark3, &DKCEorigMark3, "v@:@@@@@B@?");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillThreadbadgeCountInfo:tillMuteReadBadgeCountInfos:sendToServer:context:completion:"),
             (IMP)DKCEmark4, &DKCEorigMark4, "v@:@@@@@B@@?");
    DKCEHook(op, NSSelectorFromString(@"markAllConversationsAsReadWithSendToServerFlag:"),
             (IMP)DKCEmarkAll, &DKCEorigMarkAll, "v@:B");
    DKCEHook(op, NSSelectorFromString(@"markStrangerBoxConversationsAsReadWithSendToServerFlag:"),
             (IMP)DKCEmarkStranger, &DKCEorigMarkStranger, "v@:B");
    DKCEHook(op, NSSelectorFromString(@"p_markConversationsAsReadWithReadIndexChangedConversations:readIndexChangedConversationModels:sendToServerFlag:"),
             (IMP)DKCEmarkBatch, &DKCEorigMarkBatch, "v@:@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMarkConversationReadHandler"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:sendToServer:"),
             (IMP)DKCEecom1, &DKCEorigEcom1, "v@:@@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMessageReadBridgeIMPL"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:sendToServer:"),
             (IMP)DKCEecom2, &DKCEorigEcom2, "v@:@@@B");
    DKCEHook(op, NSSelectorFromString(@"ecom_markConversationAsRead:tillPullIndex:tillBadgeCount:convUnreadUnion:sendToServer:"),
             (IMP)DKCEecomUnion1, &DKCEorigEcomUnion1, "v@:@@@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMarkConversationReadHandler"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:convUnreadUnion:sendToServer:"),
             (IMP)DKCEecomUnion2, &DKCEorigEcomUnion2, "v@:@@@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMessageReadBridgeIMPL"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:convUnreadUnion:sendToServer:"),
             (IMP)DKCEecomUnion3, &DKCEorigEcomUnion3, "v@:@@@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMarkConversationReadHandler"),
             NSSelectorFromString(@"syncMarkConversationAsRead:tillPullIndex:tillBadgeCount:convUnreadUnion:sendToServer:"),
             (IMP)DKCEecomSync, &DKCEorigEcomSync, "v@:@@@@B");
}

__attribute__((constructor)) static void DKChatReadReceiptInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DKCEreadInstall();
        DKCERetryInstallOnLoad(^{ DKCEreadInstall(); });
    });
}
