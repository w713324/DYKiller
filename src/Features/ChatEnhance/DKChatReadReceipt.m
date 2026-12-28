// DKChatReadReceipt.m — 屏蔽已读（不上传自己的已读记录，基线抖音 41.7.0）
// 版本日期: 2026-12-28 18:12:00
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
// 注意：回复对方消息本身会暴露已看；多设备间已读同步也会停。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEreadEnabled(void) { return DKPrefBool(@"DYKillerChatBlockReadReceipt"); }

static IMP DKCEorigMark1, DKCEorigMark2, DKCEorigMark3, DKCEorigMark4;
static IMP DKCEorigMarkAll, DKCEorigMarkStranger, DKCEorigMarkBatch;
static IMP DKCEorigEcom1, DKCEorigEcom2;

static void DKCEmark1(id self_, SEL _cmd, id conv, long long pull, long long badge, id mute, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark1) ((void (*)(id, SEL, id, long long, long long, id, BOOL))DKCEorigMark1)(self_, _cmd, conv, pull, badge, mute, send);
}
static void DKCEmark2(id self_, SEL _cmd, id conv, long long pull, long long badge, id mute, BOOL send, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark2) ((void (*)(id, SEL, id, long long, long long, id, BOOL, id))DKCEorigMark2)(self_, _cmd, conv, pull, badge, mute, send, completion);
}
static void DKCEmark3(id self_, SEL _cmd, id conv, long long pull, long long badge, id thread, id mute, BOOL send, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark3) ((void (*)(id, SEL, id, long long, long long, id, id, BOOL, id))DKCEorigMark3)(self_, _cmd, conv, pull, badge, thread, mute, send, completion);
}
static void DKCEmark4(id self_, SEL _cmd, id conv, long long pull, long long badge, id thread, id mute, BOOL send, id context, id completion) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigMark4) ((void (*)(id, SEL, id, long long, long long, id, id, BOOL, id, id))DKCEorigMark4)(self_, _cmd, conv, pull, badge, thread, mute, send, context, completion);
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
static void DKCEecom1(id self_, SEL _cmd, id conv, long long pull, long long badge, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigEcom1) ((void (*)(id, SEL, id, long long, long long, BOOL))DKCEorigEcom1)(self_, _cmd, conv, pull, badge, send);
}
static void DKCEecom2(id self_, SEL _cmd, id conv, long long pull, long long badge, BOOL send) {
    if (DKCEreadEnabled()) send = NO;
    if (DKCEorigEcom2) ((void (*)(id, SEL, id, long long, long long, BOOL))DKCEorigEcom2)(self_, _cmd, conv, pull, badge, send);
}

static void DKCEreadInstall(void) {
    Class op = NSClassFromString(@"TIMXMessageMarkAsReadOperator");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillMuteReadBadgeCountInfos:sendToServer:"),
             (IMP)DKCEmark1, &DKCEorigMark1, "v@:@qq@B");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillMuteReadBadgeCountInfos:sendToServer:completion:"),
             (IMP)DKCEmark2, &DKCEorigMark2, "v@:@qq@B@?");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillThreadbadgeCountInfo:tillMuteReadBadgeCountInfos:sendToServer:completion:"),
             (IMP)DKCEmark3, &DKCEorigMark3, "v@:@qq@@B@?");
    DKCEHook(op, NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:tillThreadbadgeCountInfo:tillMuteReadBadgeCountInfos:sendToServer:context:completion:"),
             (IMP)DKCEmark4, &DKCEorigMark4, "v@:@qq@@B@@?");
    DKCEHook(op, NSSelectorFromString(@"markAllConversationsAsReadWithSendToServerFlag:"),
             (IMP)DKCEmarkAll, &DKCEorigMarkAll, "v@:B");
    DKCEHook(op, NSSelectorFromString(@"markStrangerBoxConversationsAsReadWithSendToServerFlag:"),
             (IMP)DKCEmarkStranger, &DKCEorigMarkStranger, "v@:B");
    DKCEHook(op, NSSelectorFromString(@"p_markConversationsAsReadWithReadIndexChangedConversations:readIndexChangedConversationModels:sendToServerFlag:"),
             (IMP)DKCEmarkBatch, &DKCEorigMarkBatch, "v@:@@B");
    DKCEHook(NSClassFromString(@"TIMXECOMMarkConversationReadHandler"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:sendToServer:"),
             (IMP)DKCEecom1, &DKCEorigEcom1, "v@:@qqB");
    DKCEHook(NSClassFromString(@"TIMXECOMMessageReadBridgeIMPL"),
             NSSelectorFromString(@"markConversationAsRead:tillPullIndex:tillBadgeCount:sendToServer:"),
             (IMP)DKCEecom2, &DKCEorigEcom2, "v@:@qqB");
}

__attribute__((constructor)) static void DKChatReadReceiptInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DKCEreadInstall();
        DKCERetryInstallOnLoad(^{ DKCEreadInstall(); });
    });
}
