// DKChatRecall.m — 消息防撤回（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:41:44
//
// 做法：对方消息的 content 原文在写入/渲染路径上顺手快照（内存 + 落盘），
// 撤回后把原文还回去并让展示层按正常消息渲染。只快照对方消息，自己发的
// 撤回照常消失；撤回记录直接显示在聊天界面该消息行内（红色小标
// 「已撤回」，贴在私聊时间标签右侧避开时间），不弹提醒，翻历史记录时
// 记录仍在。
//
// 2026-12-28 真机无效根因（41.7.0 AwemeCore 反汇编核实）：
// 1. 展示层撤回判定不看 TIMXOMessage.recalled / content 占位，只看
//    syncedExt[@"s:is_recalled"] == @"true"：AWEIMMessageConventor
//    convertMessageFromTIMOMessage:chatModelType: 调
//    +[AWEIMCoreStrangerMessageUtil im_messageRecalled:]，其实现就是读
//    syncedExt 的 s:is_recalled。旧版只拦截 content/recalled getter，
//    Conventor 照样建 AWEIMRecallMessage，原文永远显示不出来。
//    修：syncedExt getter 在有原文快照时返回去掉 s:is_recalled /
//    s:recall_uid / s:recall_role 的副本（不改底层存储），并 hook
//    im_messageRecalled: 兜底；已建好的 AWEIMRecallMessage 展示模型
//    再经 Conventor 重建 + componentContext setup + reBuild 换回正常气泡。
// 2. AWEIMMessageViewModel setupWithMessage: 的参数是 AWEIMMessage
//    （VM._message），TIMXO 消息在 VM.iesMessage；旧版拿参数判
//    isKindOfClass:TIMXOMessage 恒假，VM 观察口是死路。修：读 iesMessage。
// 3. 快照键曾把 nil 缓存成 NSNull 永不重试、content 指针相同就跳过，
//    身份字段后到时落盘永久缺失；captured 存的是原字典引用，原地改写
//    会连快照一起变占位。修：键每次重算、serverMessageID 与 identifier
//    双别名落盘/查找、captured 存清洗后的副本、恢复前复查自己/对方。
// 4. applyAttributesFromModel* 是批量覆盖入口（applyLogicWithModel_DouYin
//    在里面 setRecalled:/setRecalledContent:/setContent: 占位），旧版只在
//    apply 后观察。修：apply / setSyncedExt: / setContent: 占位前先快照
//    当前原文（setSyncedExt: 时 content 尚未被覆盖，是最早的撤回信号）。
//
// 接口核实（audit-41.7/classes.json + 二进制类型编码）：
// TIMXOMessage content/setContent:（NSDictionary）、recalled/setRecalled:、
// recalledContent/setRecalledContent:、syncedExt/setSyncedExt:、
// applyAttributesFromModel:/applyAttributesFromModelV2:、sender（int64）、
// belongingConversationIdentifier、serverMessageID（NSNumber）、identifier；
// AWEIMMessageViewModel setupWithMessage:/setConversation:/setMessage:、
// iesMessage/message/componentContext/conversation、
// reBuildComponentWithConfigCell:；AWEIMMessageConventor
// +convertMessageFromTIMOMessage:chatModelType:；
// AWEIMMessageComponentContext setupWithMessageViewModel:conversation:；
// AWEIMCoreStrangerMessageUtil +im_messageRecalled: 均在且签名如 hook 处。
// TIMXOModel._r 是 TIMXSDKInstance，config.uid 为 NSString（已核实 ivar）。
//
// 开关：DYKillerChatRecall（默认关）。关时所有 hook 直接走原实现、不快照；
// 开关开启前已收到的消息若从未在开启状态下被渲染/更新过则无快照，撤回
// 时无原文可恢复，属预期（开启后打开会话看过、或开启后新收到的才防）。
// 存储：Library/Application Support/DYKiller/chat-recall.json
//       { key: {"c": content字典, "t": 时间戳} }，key = JSON [账号, 会话, 消息ID]
//       （serverMessageID / identifier 各一份别名），上限 3000 条，
//       超限按时间裁到 2500。只存 JSON 安全的 content 副本；媒体本体
//       不下载，恢复靠 content 里的原始 URL 字段由抖音自己渲染。
// 2026-12-28 二次真机无效补强（对照 DY778 + 41.7 类表）：
// syncedExtInternal 与 syncedExt 同为撤回标记载体，展示/转换可能读
// internal 版，旧版只过滤 syncedExt 会漏；updateSyncedExt: 是增量写
// 标记的入口；列表层 AWEIMMessageListDataComponent recallMessage:toMessage:
// 是实时撤回替换展示的入口。三处一并 hook：internal 读过滤、增量写前
// 快照、列表替换前后观察并排展示恢复。
//
// 纯本地：不联网、不上报、不伪造服务端状态（syncedExt 只过滤本地读到的
// 副本，底层字典与服务端状态不动）。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCErecallEnabled(void) { return DKPrefBool(DKCEKeyChatRecall); }

#pragma mark - 节流诊断计数（只记次数，不记消息内容）

static long DKCEcountSnapshot, DKCEcountPersist, DKCEcountRecallHit, DKCEcountRestore;
static void DKCEcountLog(const char *name, long *counter) {
    long n = __sync_add_and_fetch(counter, 1);
    if (n == 1 || n % 50 == 0) DKCElog(@"recall %s 累计 %ld", name, n);
}

#pragma mark - content 判定与 JSON 清洗

// 可用原文：非空字典，且 text 不是撤回占位。
static BOOL DKCEcontentAvailable(id content) {
    if (![content isKindOfClass:NSDictionary.class] || ![content count]) return NO;
    id text = content[@"text"];
    return !([text isKindOfClass:NSString.class] && [text isEqualToString:@"Recall Content Hided"]);
}
static BOOL DKCEcontentIsPlaceholder(id content) {
    if (![content isKindOfClass:NSDictionary.class]) return NO;
    id text = content[@"text"];
    return [text isKindOfClass:NSString.class] && [text isEqualToString:@"Recall Content Hided"];
}
// syncedExt 撤回标记（展示层唯一判定，见文件头）：s:is_recalled == "true"。
static BOOL DKCEextIsRecalled(id ext) {
    if (![ext isKindOfClass:NSDictionary.class]) return NO;
    id value = ext[@"s:is_recalled"];
    if ([value isKindOfClass:NSString.class]) return [value isEqualToString:@"true"] || [value isEqualToString:@"1"];
    if ([value isKindOfClass:NSNumber.class]) return [value boolValue];
    return NO;
}

// 递归清洗成 JSON 安全副本（字典键须为字符串；NSData/NSURL 等直接丢弃），深度上限 8。
static id DKCEjsonValue(id value, NSUInteger depth) {
    if (depth > 8 || !value || value == NSNull.null) return nil;
    if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) return value;
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *result = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value) {
            [result addObject:DKCEjsonValue(item, depth + 1) ?: NSNull.null];
        }
        return result;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id key in value) {
            if (![key isKindOfClass:NSString.class]) continue;
            id cleaned = DKCEjsonValue(value[key], depth + 1);
            if (cleaned) result[key] = cleaned;
        }
        return result;
    }
    return nil;
}

#pragma mark - 持久化存储

static dispatch_queue_t DKCErecallQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.dykiller.chat-recall", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSString *DKCErecallFilePath(void) {
    NSString *base = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    return [[base stringByAppendingPathComponent:@"DYKiller"] stringByAppendingPathComponent:@"chat-recall.json"];
}

// 内存表（只在 DKCErecallQueue 上访问）：key -> {"c": content, "t": ts}
static NSMutableDictionary *DKCErecallTable(void) {
    static NSMutableDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMutableDictionary dictionary];
        NSData *data = [NSData dataWithContentsOfFile:DKCErecallFilePath()];
        id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([parsed isKindOfClass:NSDictionary.class]) {
            for (id key in parsed) {
                id entry = parsed[key];
                // t 必须是 NSNumber：损坏存档里 t 为字符串等类型时，
                // 裁剪排序的 compare: 会因类型不符抛异常，整条丢弃。
                if ([key isKindOfClass:NSString.class] && [entry isKindOfClass:NSDictionary.class] &&
                    [entry[@"t"] isKindOfClass:NSNumber.class] &&
                    DKCEcontentAvailable(entry[@"c"])) {
                    table[key] = entry;
                }
            }
        }
        DKCElog(@"recall 存档载入 %lu 条", (unsigned long)table.count);
    });
    return table;
}

static void DKCErecallSaveLocked(void) { // 调用方须已在 queue 上
    NSMutableDictionary *table = DKCErecallTable();
    if (table.count > 3000) {
        NSArray *keys = [table keysSortedByValueUsingComparator:^NSComparisonResult(id a, id b) {
            return [[(NSDictionary *)a objectForKey:@"t"] compare:[(NSDictionary *)b objectForKey:@"t"]];
        }];
        [table removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(0, table.count - 2500)]];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:table options:0 error:nil];
    if (!data) return;
    NSString *path = DKCErecallFilePath();
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    if ([data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication
                    error:nil]) {
        [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    }
}

static void DKCErecallPersist(NSArray<NSString *> *keys, NSDictionary *cleaned) {
    if (!keys.count || !DKCEcontentAvailable(cleaned)) return;
    dispatch_async(DKCErecallQueue(), ^{
        NSMutableDictionary *table = DKCErecallTable();
        BOOL changed = NO;
        for (NSString *key in keys) {
            if ([table[key][@"c"] isEqual:cleaned]) continue;
            table[key] = @{@"c": cleaned, @"t": @([NSDate date].timeIntervalSince1970)};
            changed = YES;
        }
        if (changed) {
            DKCErecallSaveLocked();
            DKCEcountLog("落盘", &DKCEcountPersist);
        }
    });
}

// 同步查存档（读拦截路径用；表已在内存，queue 串行保证安全）。任一别名命中即可。
static NSDictionary *DKCErecallLookup(NSArray<NSString *> *keys) {
    if (!keys.count) return nil;
    __block NSDictionary *found = nil;
    dispatch_sync(DKCErecallQueue(), ^{
        NSMutableDictionary *table = DKCErecallTable();
        for (NSString *key in keys) {
            id entry = table[key];
            if ([entry isKindOfClass:NSDictionary.class] && DKCEcontentAvailable(entry[@"c"])) {
                found = entry[@"c"];
                break;
            }
        }
    });
    return found;
}

#pragma mark - 消息身份

// 当前账号：优先消息所属 SDK 实例（TIMXOModel._r -> config.uid），
// 取不到再退到 AWEUserService 当前登录用户；都没有返回 nil。
static NSString *DKCEmessageAccountID(id message) {
    Class modelClass = NSClassFromString(@"TIMXOModel");
    Ivar rootIvar = modelClass ? class_getInstanceVariable(modelClass, "_r") : NULL;
    const char *encoding = rootIvar ? ivar_getTypeEncoding(rootIvar) : NULL;
    if (rootIvar && encoding && encoding[0] == '@' && [message isKindOfClass:modelClass]) {
        id root = object_getIvar(message, rootIvar);
        NSString *account = DKCEIdentifier(DKCERead(DKCERead(root, @"config"), @"uid"));
        if (account.length && ![account isEqualToString:@"0"]) return account;
        if (root) return nil; // 有 SDK 实例却无 uid：不继承前台账号，防串号
    }
    static NSString *cachedAccount;
    static NSTimeInterval cachedAt;
    static NSObject *cacheLock;
    static dispatch_once_t lockOnce;
    dispatch_once(&lockOnce, ^{ cacheLock = [NSObject new]; });
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    @synchronized (cacheLock) {
        if (cachedAccount && now - cachedAt < 30) return cachedAccount;
    }
    NSString *account = nil;
    Class serviceClass = NSClassFromString(@"AWEUserService");
    SEL shared = NSSelectorFromString(@"sharedService");
    if (serviceClass && [serviceClass respondsToSelector:shared]) {
        id service = ((id (*)(id, SEL))objc_msgSend)(serviceClass, shared);
        id user = DKCERead(service, @"currentLoginUser");
        account = DKCEIdentifier(DKCERead(user, @"userID")) ?: DKCEIdentifier(DKCERead(user, @"uid"));
    }
    if ([account isEqualToString:@"0"]) account = nil;
    @synchronized (cacheLock) {
        cachedAccount = account;
        cachedAt = now;
    }
    return account;
}

// 别名键：serverMessageID 与 identifier 各一份。快照时可能只有其一、
// 撤回/重启后另一个才有值，双写双查防键不一致丢原文。每次现算，不缓存 nil。
static NSArray<NSString *> *DKCEmessageKeys(id message) {
    NSString *account = DKCEmessageAccountID(message);
    NSString *conversation = DKCEIdentifier(DKCERead(message, @"belongingConversationIdentifier"));
    if (!account.length || !conversation.length) return @[];
    NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
    for (NSString *field in @[@"serverMessageID", @"identifier"]) {
        NSString *identifier = DKCEIdentifier(DKCERead(message, field));
        if (identifier.length && ![identifier isEqualToString:@"0"] &&
            ![identifiers containsObject:identifier]) {
            [identifiers addObject:identifier];
        }
    }
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:identifiers.count];
    for (NSString *identifier in identifiers) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:@[account, conversation, identifier]
                                                       options:0 error:nil];
        if (data) [keys addObject:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]];
    }
    return keys;
}

// 身份三态：只防已确认的对方消息。sender（int64）与账号相同是自己
// 发的；sender 或账号任一未知（空/"0"/取不到）为未知——未知时只做
// 内存快照，不落盘、不恢复、不显示撤回记录，等身份字段后到再判定；
// 所有缓存命中（已落盘快通/recordShown/filteredExt）前都复查身份，
// 防切号/字段后到时把自己消息当对方消息恢复。
typedef NS_ENUM(NSInteger, DKCEIdentity) {
    DKCEIdentityUnknown = 0,
    DKCEIdentityOwn,
    DKCEIdentityOther,
};

static DKCEIdentity DKCEmessageIdentity(id message) {
    NSString *sender = DKCEIdentifier(DKCERead(message, @"sender"));
    NSString *account = DKCEmessageAccountID(message);
    if (!sender.length || [sender isEqualToString:@"0"] || !account.length) {
        return DKCEIdentityUnknown;
    }
    return [sender isEqualToString:account] ? DKCEIdentityOwn : DKCEIdentityOther;
}


#pragma mark - 每条消息的内存状态

// associated object 上的状态字典：captured(原文副本) / recalled / lastPtr /
// persistedKeys(已落盘别名) / filteredExt+filteredSrcPtr(syncedExt 过滤副本缓存) /
// recordShown。消息可能在任意线程被读写（网络/DB/渲染），所有状态访问
// 统一走 DKCEstateLock，锁内只做字典读写，不回调宿主（身份判定、
// content 清洗、落盘、日志都在锁外）。
static NSObject *DKCEstateLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

static char kDKCErecallState;
static NSMutableDictionary *DKCEstate(id message, BOOL create) {
    @synchronized (DKCEstateLock()) {
        NSMutableDictionary *state = objc_getAssociatedObject(message, &kDKCErecallState);
        if (!state && create) {
            state = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(message, &kDKCErecallState, state,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return state;
    }
}

// 快照一份可用原文到状态 + 落盘。调用方已确认开关开。
// 自己发的直接跳过；身份未知只存内存、不落盘（身份后到时下次快照补落盘）。
static void DKCEsnapshot(id message, id content) {
    if (!DKCEcontentAvailable(content)) return;
    DKCEIdentity identity = DKCEmessageIdentity(message);
    if (identity == DKCEIdentityOwn) return;
    // 快通：同一字典对象已快照且落盘过，不重复清洗/算键（列表滚动热路径）。
    // 缓存命中前已复查身份（上面），且只有已确认对方消息才走快通。
    NSMutableDictionary *existing = DKCEstate(message, NO);
    if (existing) {
        BOOL settled = NO;
        @synchronized (DKCEstateLock()) {
            // 已确认对方：已落盘才算快通；未知：内存已快照同一字典即可
            // 快通防反复清洗，身份确认后再走完整快照补落盘。
            settled = existing[@"captured"] &&
                [existing[@"lastPtr"] unsignedLongLongValue] ==
                    (unsigned long long)(uintptr_t)content &&
                [existing[@"persistedKeys"] count] > 0;
        }
        if (settled) return;
    }
    NSDictionary *cleaned = DKCEjsonValue(content, 0);
    // 存副本防原地改写连快照一起变占位；清洗后不可用则退到浅拷贝。
    NSDictionary *copy = DKCEcontentAvailable(cleaned) ? cleaned : [content copy];
    NSArray<NSString *> *keys = DKCEmessageKeys(message); // 未知身份也落盘，键自带账号
    NSMutableDictionary *state = DKCEstate(message, YES);
    id oldCaptured = nil;
    @synchronized (DKCEstateLock()) { oldCaptured = state[@"captured"]; }
    BOOL capturedChanged = ![oldCaptured isEqual:copy]; // isEqual 在锁外
    NSArray<NSString *> *missing = nil;
    @synchronized (DKCEstateLock()) {
        if (capturedChanged) state[@"captured"] = copy;
        state[@"lastPtr"] = @((unsigned long long)(uintptr_t)content);
        NSMutableSet *persisted = state[@"persistedKeys"];
        if (!persisted) {
            persisted = [NSMutableSet set];
            state[@"persistedKeys"] = persisted;
        }
        if (capturedChanged) [persisted removeAllObjects];
        NSMutableArray *todo = [NSMutableArray array];
        for (NSString *key in keys) {
            if (![persisted containsObject:key]) [todo addObject:key];
        }
        if (todo.count && DKCEcontentAvailable(cleaned)) {
            missing = todo;
            [persisted addObjectsFromArray:todo];
        }
    }
    if (capturedChanged) DKCEcountLog("快照", &DKCEcountSnapshot);
    if (missing) DKCErecallPersist(missing, cleaned);
}

static void DKCEmarkRecalled(id message) {
    NSMutableDictionary *state = DKCEstate(message, YES);
    BOOL first = NO;
    @synchronized (DKCEstateLock()) {
        if (![state[@"recalled"] boolValue]) {
            state[@"recalled"] = @YES;
            first = YES;
        }
    }
    if (first) DKCEcountLog("撤回命中", &DKCEcountRecallHit);
}

// 取可恢复原文：内存 captured 优先；没有则查持久化存档（重启后恢复，
// 每次现算别名键重查，不做一次性负缓存）。只有已确认对方消息才恢复：
// 自己发的永不恢复，身份未知也不恢复（缓存命中前复查身份）。
static NSDictionary *DKCErecoverableContent(id message) {
    // 身份未知不拦恢复/记录：sender/account 字段在展示路径上经常取不到，
    // 只拦已确认自己发的（真机反馈记录条不显示，收紧未知身份是主因之一）。
    if (DKCEmessageIdentity(message) == DKCEIdentityOwn) return nil;
    NSMutableDictionary *state = DKCEstate(message, YES);
    id captured = nil;
    @synchronized (DKCEstateLock()) { captured = state[@"captured"]; }
    if (DKCEcontentAvailable(captured)) return captured;
    NSDictionary *stored = DKCErecallLookup(DKCEmessageKeys(message));
    if (stored) {
        @synchronized (DKCEstateLock()) { state[@"captured"] = stored; }
    }
    return stored;
}

#pragma mark - 撤回记录（聊天界面内显示）

// 记录条实现在下方展示层一节；这里只声明刷新入口。
static void DKCErefreshRecallRecords(void);

// 实时撤回写入口调用：不弹提醒，只刷新聊天界面里可见消息行的撤回记录条
// （记录条本身由 cell 更新时按「已撤回 + 有原文」判定，历史消息同样显示）。
static void DKCErecordRecall(id message) {
    if (!DKCErecallEnabled() ||
        DKCEmessageIdentity(message) == DKCEIdentityOwn) return;
    if (!DKCErecoverableContent(message)) return; // 无原文时原生撤回提示本就可见
    DKCErefreshRecallRecords();
}

#pragma mark - Hooks（TIMXOMessage）

static id (*DKCEorigContent)(id, SEL);
static void (*DKCEorigSetContent)(id, SEL, id);
static BOOL (*DKCEorigRecalled)(id, SEL);
static void (*DKCEorigSetRecalled)(id, SEL, BOOL);
static void (*DKCEorigSetRecalledContent)(id, SEL, id);
static id (*DKCEorigSyncedExt)(id, SEL);
static void (*DKCEorigSetSyncedExt)(id, SEL, id);
static id (*DKCEorigSyncedExtInternal)(id, SEL);
static void (*DKCEorigSetSyncedExtInternal)(id, SEL, id);
static void (*DKCEorigUpdateSyncedExt)(id, SEL, id);
static void (*DKCEorigListRecall)(id, SEL, id, id);
static void (*DKCEorigApply)(id, SEL, id);
static void (*DKCEorigApplyV2)(id, SEL, id);
static BOOL (*DKCEorigImMessageRecalled)(id, SEL, id);
static void (*DKCEorigCellWillDisplay)(id, SEL, id, id, id);
static void (*DKCEorigCellRender)(id, SEL, id);
static void (*DKCEorigCellPrepareForReuse)(id, SEL);
static void (*DKCEorigCommonCellLayout)(id, SEL);
static void (*DKCEorigBaseCellLayout)(id, SEL);
static void (*DKCEorigBaseCellConfig)(id, SEL, id);
static void (*DKCEorigVMSetup)(id, SEL, id);
static void (*DKCEorigVMSetConversation)(id, SEL, id);
static void (*DKCEorigVMSetMessage)(id, SEL, id);

// 原始 content（绕过本模块读拦截，观察/快照用）。
static id DKCErawContent(id message) {
    return DKCEorigContent ? DKCEorigContent(message, @selector(content))
                           : DKCERead(message, @"content");
}
static id DKCErawSyncedExt(id message) {
    return DKCEorigSyncedExt ? DKCEorigSyncedExt(message, @selector(syncedExt))
                             : DKCERead(message, @"syncedExt");
}

// 观察一次消息当前状态（批量更新后 / VM 绑定后调用）。
static void DKCEobserve(id message) {
    id content = DKCErawContent(message);
    if (DKCEcontentAvailable(content)) DKCEsnapshot(message, content);
    else if (DKCEcontentIsPlaceholder(content)) DKCEmarkRecalled(message);
    if (DKCEextIsRecalled(DKCErawSyncedExt(message))) DKCEmarkRecalled(message);
}

#pragma mark - 撤回记录条（消息行内红色「已撤回」小标）

static char kDKCErecallBadgeKey;
static char kDKCErecallUpdatingKey;
static char kDKCErecallSettleKey;

// 该消息是否应显示撤回记录：开关开、对方消息、确已撤回、且有原文可保留。
// 判定结果缓存在消息状态里（recordShown），cell layout 热路径只读缓存；
// 未撤回的普通消息在原始标记检查处即返回，不查存档。
static BOOL DKCEshouldShowRecallRecord(id message) {
    if (!message || !DKCErecallEnabled()) return NO;
    // 缓存命中前复查身份：只拦已确认自己发的；未知身份照常显示
    // （展示路径 sender/account 常取不到，拦未知等于记录条永不显示）。
    if (DKCEmessageIdentity(message) == DKCEIdentityOwn) {
        NSMutableDictionary *stale = DKCEstate(message, NO);
        if (stale) {
            @synchronized (DKCEstateLock()) {
                [stale removeObjectForKey:@"recordShown"];
            }
        }
        return NO;
    }
    NSMutableDictionary *state = DKCEstate(message, NO);
    BOOL recordShown = NO, markedRecalled = NO;
    if (state) {
        @synchronized (DKCEstateLock()) {
            recordShown = [state[@"recordShown"] boolValue];
            markedRecalled = [state[@"recalled"] boolValue];
        }
    }
    if (recordShown) return YES;
    BOOL recalled = markedRecalled ||
                    DKCEextIsRecalled(DKCErawSyncedExt(message)) ||
                    DKCEcontentIsPlaceholder(DKCErawContent(message));
    if (!recalled) return NO;
    if (!DKCErecoverableContent(message)) return NO;
    state = DKCEstate(message, YES);
    @synchronized (DKCEstateLock()) { state[@"recordShown"] = @YES; }
    return YES;
}

// 从 cell 取 TIMXO 消息（与时间标签/左划引用同一口径，但候选更宽：
// context/viewModel 的 message 是 AWEIMMessage 展示模型、iesMessage 可能
// 不是 TIMXOMessage 本类，旧版只认 TIMXOMessage 会整行取不到消息、
// 记录条永不显示。候选逐个试：TIMXOMessage 本类优先，其次展示模型的
// transToIESMessage / recalledMsg，最后鸭子类型（同时有 content+syncedExt
// +sender 的对象）。）
static id DKCEcellMessage(UITableViewCell *cell) {
    id context = DKCERead(cell, @"currentContext");
    id viewModel = DKCERead(context, @"messageViewModel") ?:
                   DKCERead(cell, @"viewModel") ?:
                   DKCERead(cell, @"messageViewModel");
    id presentation = DKCERead(context, @"message") ?:
                      DKCERead(viewModel, @"message") ?:
                      DKCERead(DKCERead(viewModel, @"componentContext"), @"message");
    NSMutableArray *candidates = [NSMutableArray array];
    void (^add)(id) = ^(id obj) { if (obj && ![candidates containsObject:obj]) [candidates addObject:obj]; };
    add(DKCERead(viewModel, @"iesMessage"));
    add(DKCERead(context, @"message"));
    add(presentation);
    add(DKCERead(presentation, @"recalledMsg"));
    add(DKCERead(presentation, @"transToIESMessage"));
    add(DKCERead(cell, @"message"));
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    for (id candidate in candidates) {
        if (messageClass && [candidate isKindOfClass:messageClass]) return candidate;
    }
    for (id candidate in candidates) {
        if ([candidate respondsToSelector:@selector(content)] &&
            [candidate respondsToSelector:@selector(syncedExt)] &&
            [candidate respondsToSelector:@selector(sender)]) return candidate;
    }
    return nil;
}

// 找私聊时间标签（DKChatTimeLabel 挂在 contentView 上的小标签，文本
// HH:mm / 昨天 HH:mm / MM-dd HH:mm / yyyy-MM-dd HH:mm）。撤回小标贴在
// 它右侧，避免旧版居中贴底时与气泡旁的时间重叠。只认下半区的标签，
// 免得误认原生居中时间；多个候选取最靠下的（气泡旁那个底对齐）。
static BOOL DKCEisTimeLabelText(NSString *text) {
    if (!text.length) return NO;
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = [NSRegularExpression
            regularExpressionWithPattern:
                @"^(昨天 |\\d{4}-\\d{2}-\\d{2} |\\d{2}-\\d{2} )?\\d{2}:\\d{2}$"
                                 options:0 error:nil];
    });
    return [regex numberOfMatchesInString:text options:0
                                    range:NSMakeRange(0, text.length)] > 0;
}

static CGRect DKCEtimeLabelFrame(UIView *content, UILabel *badge) {
    CGRect best = CGRectNull;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:content];
    NSUInteger budget = 400;
    while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view != content && view != badge && !view.hidden && view.alpha >= 0.01 &&
            [view isKindOfClass:UILabel.class] &&
            DKCEisTimeLabelText(((UILabel *)view).text)) {
            CGRect frame = [view convertRect:view.bounds toView:content];
            if (!CGRectIsNull(frame) &&
                frame.size.width >= 20 && frame.size.width <= 140 &&
                frame.size.height >= 8 && frame.size.height <= 20 &&
                CGRectGetMaxY(frame) > content.bounds.size.height * 0.4 &&
                CGRectIntersectsRect(content.bounds, frame) &&
                (CGRectIsNull(best) || CGRectGetMaxY(frame) > CGRectGetMaxY(best))) {
                best = frame;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return best;
}

static void DKCEupdateRecallBadge(UITableViewCell *cell) {
    if (![cell isKindOfClass:UITableViewCell.class]) return;
    UILabel *badge = objc_getAssociatedObject(cell, &kDKCErecallBadgeKey);
    if (!DKCEshouldShowRecallRecord(DKCEcellMessage(cell))) {
        badge.hidden = YES;
        return;
    }
    if (objc_getAssociatedObject(cell, &kDKCErecallUpdatingKey)) return;
    UIView *content = cell.contentView;
    if (!content || content.bounds.size.width < 80 || content.bounds.size.height < 24) {
        badge.hidden = YES;
        return;
    }
    if (!badge) {
        badge = [UILabel new];
        badge.isAccessibilityElement = YES;
        badge.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.layer.cornerRadius = 8;
        badge.layer.masksToBounds = YES;
        badge.userInteractionEnabled = NO;
        objc_setAssociatedObject(cell, &kDKCErecallBadgeKey, badge,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    badge.text = @"已撤回";
    badge.accessibilityLabel = @"已撤回";
    badge.textColor = UIColor.systemRedColor;
    badge.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.55];
    if (badge.superview != content) [content addSubview:badge];
    CGSize textSize = [badge sizeThatFits:CGSizeMake(content.bounds.size.width - 32, 16)];
    CGFloat width = ceil(textSize.width) + 16;
    CGFloat height = 16;
    CGFloat cellWidth = content.bounds.size.width;
    CGFloat cellHeight = content.bounds.size.height;
    // 优先贴时间标签右侧同高（气泡 → 时间 → 已撤回 一行排开，不重叠）；
    // 右侧放不下时移到时间上方，仍放不下贴时间左侧；没有时间标签
    // （私聊时间开关关）时回退行内底部居中。
    CGRect timeFrame = DKCEtimeLabelFrame(content, badge);
    CGRect frame;
    if (!CGRectIsNull(timeFrame)) {
        CGFloat x = CGRectGetMaxX(timeFrame) + 6;
        CGFloat y = CGRectGetMidY(timeFrame) - height / 2.0;
        if (x + width > cellWidth - 4) {
            CGFloat aboveY = CGRectGetMinY(timeFrame) - height - 2;
            if (aboveY >= 2) {
                x = MIN(MAX(4, CGRectGetMaxX(timeFrame) - width), cellWidth - width - 4);
                y = aboveY;
            } else {
                x = MAX(4, CGRectGetMinX(timeFrame) - width - 6);
            }
        }
        y = MIN(MAX(0, y), MAX(0, cellHeight - height));
        frame = CGRectMake(round(x), round(y), width, height);
    } else {
        frame = CGRectMake(round((cellWidth - width) / 2.0),
                           round(cellHeight - height - 2),
                           width, height);
    }
    objc_setAssociatedObject(cell, &kDKCErecallUpdatingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!CGRectEqualToRect(badge.frame, frame)) badge.frame = frame;
    badge.hidden = NO;
    badge.alpha = 1.0;
    badge.layer.zPosition = 999;
    if (content.subviews.lastObject != badge) [content bringSubviewToFront:badge];
    objc_setAssociatedObject(cell, &kDKCErecallUpdatingKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// layout 时时间标签可能在本模块之后才定位（hook 链顺序），下一轮
// runloop 再校准一次小标位置；每 cell 合并调度，滚动时不堆积。
static void DKCEscheduleRecallBadgeSettle(UITableViewCell *cell) {
    UILabel *badge = objc_getAssociatedObject(cell, &kDKCErecallBadgeKey);
    if (!badge || badge.hidden) return;
    if (objc_getAssociatedObject(cell, &kDKCErecallSettleKey)) return;
    objc_setAssociatedObject(cell, &kDKCErecallSettleKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UITableViewCell *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(weakCell, &kDKCErecallSettleKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKCEupdateRecallBadge(weakCell);
    });
}

// 扫一遍窗口里的 cell 刷新记录条（实时撤回后让已显示的那行立刻带上记录）。
static void DKCEsweepRecallBadges(void) {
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
            DKCEupdateRecallBadge((UITableViewCell *)view);
        [stack addObjectsFromArray:view.subviews];
    }
}

static void DKCErefreshRecallRecords(void) {
    static BOOL scheduled;
    @synchronized (DKCEstateLock()) {
        if (scheduled) return;
        scheduled = YES;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (DKCEstateLock()) { scheduled = NO; }
        DKCEsweepRecallBadges();
        // 展示模型重建/列表替换可能稍后才落定，再补扫一次。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ DKCEsweepRecallBadges(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ DKCEsweepRecallBadges(); });
    });
}

static id DKCEcontentHook(id message, SEL selector) {
    id original = DKCEorigContent(message, selector);
    if (!DKCErecallEnabled()) return original;
    if (DKCEcontentIsPlaceholder(original)) {
        DKCEmarkRecalled(message);
        return DKCErecoverableContent(message) ?: original;
    }
    if (DKCEcontentAvailable(original)) {
        // 缓存命中前复查身份：自己发的原样返回；未知只做内存快照。
        DKCEIdentity identity = DKCEmessageIdentity(message);
        if (identity == DKCEIdentityOwn) return original;
        NSMutableDictionary *state = DKCEstate(message, NO);
        // 热路径快通：同一字典对象且已落盘过别名键，不重复快照；
        // 身份后到导致没落盘时 persistedKeys 为空，仍会走快照补落盘。
        BOOL settled = NO, recalled = NO;
        if (state) {
            @synchronized (DKCEstateLock()) {
                settled = [state[@"lastPtr"] unsignedLongLongValue] ==
                              (unsigned long long)(uintptr_t)original &&
                          [state[@"persistedKeys"] count] > 0;
                recalled = [state[@"recalled"] boolValue];
            }
        }
        if (!settled || identity != DKCEIdentityOther) {
            DKCEsnapshot(message, original); // 渲染路径顺手快照（DB 载入也覆盖）
        }
        if (recalled && identity != DKCEIdentityOwn) {
            return DKCErecoverableContent(message) ?: original;
        }
    }
    return original;
}

static void DKCEsetContentHook(id message, SEL selector, id content) {
    if (DKCErecallEnabled()) {
        if (DKCEcontentAvailable(content)) {
            DKCEsnapshot(message, content);
        } else if (DKCEcontentIsPlaceholder(content)) {
            DKCEsnapshot(message, DKCErawContent(message)); // 覆盖前抢救当前原文
            DKCEmarkRecalled(message);
            DKCErecordRecall(message);
        }
    }
    DKCEorigSetContent(message, selector, content);
}

static BOOL DKCErecalledHook(id message, SEL selector) {
    BOOL original = DKCEorigRecalled(message, selector);
    if (!original || !DKCErecallEnabled()) return original;
    DKCEmarkRecalled(message);
    // 有原文可恢复时对外报未撤回，让 UI 按正常消息渲染。
    return DKCErecoverableContent(message) ? NO : original;
}

static void DKCEsetRecalledHook(id message, SEL selector, BOOL recalled) {
    if (recalled && DKCErecallEnabled()) {
        // 翻转前先把当前原文快照下来（此刻 content 可能还没被占位覆盖）。
        DKCEsnapshot(message, DKCErawContent(message));
        DKCEmarkRecalled(message);
        DKCErecordRecall(message);
    }
    DKCEorigSetRecalled(message, selector, recalled);
}

static void DKCEsetRecalledContentHook(id message, SEL selector, id content) {
    if (DKCErecallEnabled()) {
        if (DKCEcontentAvailable(content)) DKCEsnapshot(message, content); // 服务端给的撤回前原文
        DKCEmarkRecalled(message);
        DKCErecordRecall(message);
    }
    DKCEorigSetRecalledContent(message, selector, content);
}

// 展示层撤回判定的源头：有原文快照时，读到的 syncedExt 不带撤回标记，
// Conventor 才会建正常气泡。只过滤返回的副本，底层字典不动。
static id DKCEsyncedExtHook(id message, SEL selector) {
    id original = DKCEorigSyncedExt(message, selector);
    if (!DKCErecallEnabled() || !DKCEextIsRecalled(original)) return original;
    DKCEmarkRecalled(message);
    if (!DKCErecoverableContent(message)) return original; // 无快照（如开启前收到的）原样
    // recoverableContent 已复查身份（仅已确认对方消息才有原文），
    // filteredExt 缓存命中同样受此门控。
    NSMutableDictionary *state = DKCEstate(message, YES);
    id cached = nil;
    @synchronized (DKCEstateLock()) {
        if ([state[@"filteredSrcPtr"] unsignedLongLongValue] ==
                (unsigned long long)(uintptr_t)original) {
            cached = state[@"filteredExt"];
        }
    }
    if (cached) return cached;
    NSMutableDictionary *filtered = [original mutableCopy];
    [filtered removeObjectForKey:@"s:is_recalled"];
    [filtered removeObjectForKey:@"s:recall_uid"];
    [filtered removeObjectForKey:@"s:recall_role"];
    @synchronized (DKCEstateLock()) {
        state[@"filteredExt"] = filtered;
        state[@"filteredSrcPtr"] = @((unsigned long long)(uintptr_t)original);
    }
    return filtered;
}

static void DKCEsetSyncedExtHook(id message, SEL selector, id ext) {
    if (DKCErecallEnabled() && DKCEextIsRecalled(ext)) {
        // 最早的撤回信号：此刻 content 还是原文，先快照再让它写入。
        DKCEsnapshot(message, DKCErawContent(message));
        DKCEmarkRecalled(message);
        DKCErecordRecall(message);
    }
    DKCEorigSetSyncedExt(message, selector, ext);
}

// syncedExtInternal 同口径：读过滤撤回标记、写标记前快照原文。
static id DKCEsyncedExtInternalHook(id message, SEL selector) {
    id original = DKCEorigSyncedExtInternal(message, selector);
    if (!DKCErecallEnabled() || !DKCEextIsRecalled(original)) return original;
    DKCEmarkRecalled(message);
    if (!DKCErecoverableContent(message)) return original;
    NSMutableDictionary *filtered = [original mutableCopy];
    [filtered removeObjectForKey:@"s:is_recalled"];
    [filtered removeObjectForKey:@"s:recall_uid"];
    [filtered removeObjectForKey:@"s:recall_role"];
    return filtered;
}
static void DKCEsetSyncedExtInternalHook(id message, SEL selector, id ext) {
    if (DKCErecallEnabled() && DKCEextIsRecalled(ext)) {
        DKCEsnapshot(message, DKCErawContent(message));
        DKCEmarkRecalled(message);
        DKCErecordRecall(message);
    }
    DKCEorigSetSyncedExtInternal(message, selector, ext);
}
static void DKCEupdateSyncedExtHook(id message, SEL selector, id ext) {
    if (DKCErecallEnabled() && DKCEextIsRecalled(ext)) {
        DKCEsnapshot(message, DKCErawContent(message));
        DKCEmarkRecalled(message);
        DKCErecordRecall(message);
    }
    DKCEorigUpdateSyncedExt(message, selector, ext);
    if (DKCErecallEnabled() && DKCEextIsRecalled(ext)) DKCEobserve(message);
}

static void DKCEapplyHook(id message, SEL selector, id model) {
    if (DKCErecallEnabled()) DKCEsnapshot(message, DKCErawContent(message)); // 覆盖前原文
    DKCEorigApply(message, selector, model);
    if (DKCErecallEnabled()) DKCEobserve(message);
}
static void DKCEapplyV2Hook(id message, SEL selector, id model) {
    if (DKCErecallEnabled()) DKCEsnapshot(message, DKCErawContent(message));
    DKCEorigApplyV2(message, selector, model);
    if (DKCErecallEnabled()) DKCEobserve(message);
}

// +[AWEIMCoreStrangerMessageUtil im_messageRecalled:] 兜底（它本就读
// syncedExt，过滤后已返回 NO；这里防它以后改读别处）。
static BOOL DKCEimMessageRecalledHook(id cls, SEL selector, id message) {
    BOOL original = DKCEorigImMessageRecalled(cls, selector, message);
    if (!original || !DKCErecallEnabled() || !message) return original;
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    if (!messageClass || ![message isKindOfClass:messageClass]) return original;
    DKCEmarkRecalled(message);
    return DKCErecoverableContent(message) ? NO : original;
}

#pragma mark - 展示层恢复（已建好的 AWEIMRecallMessage 换回正常气泡）

static char kDKCEvmRestoreState;
static BOOL DKCErestoringPresentation; // 仅主线程读写

static void DKCEscheduleRestore(id viewModel, id message, NSUInteger attempt);

// 在主线程把 VM 的撤回展示模型重建为正常消息；失败回滚，最多重试 3 次。
static void DKCErestorePresentation(id viewModel, id message, NSUInteger attempt) {
    if (!DKCErecallEnabled() || DKCErestoringPresentation) return;
    if (DKCERead(viewModel, @"iesMessage") != message) return; // VM 已复用到别的消息
    Class recallClass = NSClassFromString(@"AWEIMRecallMessage");
    id oldPresentation = DKCERead(viewModel, @"message");
    if (!recallClass || ![oldPresentation isKindOfClass:recallClass]) return;
    if (!DKCErecoverableContent(message)) return; // 无快照不折腾，原样显示撤回
    Class converter = NSClassFromString(@"AWEIMMessageConventor");
    Class messageClass = NSClassFromString(@"AWEIMMessage");
    id componentContext = DKCERead(viewModel, @"componentContext");
    SEL convert = NSSelectorFromString(@"convertMessageFromTIMOMessage:chatModelType:");
    SEL setup = NSSelectorFromString(@"setupWithMessageViewModel:conversation:");
    SEL rebuild = NSSelectorFromString(@"reBuildComponentWithConfigCell:");
    SEL setMessage = NSSelectorFromString(@"setMessage:");
    if (!converter || !messageClass || !componentContext) return;
    if (!DKCEMethodMatches(class_getClassMethod(converter, convert), "@@:@q") ||
        !DKCEMethodMatches(class_getInstanceMethod([componentContext class], setup), "v@:@@" ) ||
        !DKCEMethodMatches(class_getInstanceMethod([viewModel class], rebuild), "v@:B") ||
        ![viewModel respondsToSelector:setMessage]) {
        DKCElog(@"recall 展示重建签名不符，跳过");
        return;
    }
    long long chatModelType = [DKCERead(oldPresentation, @"chatModelType") longLongValue];
    DKCErestoringPresentation = YES;
    BOOL replaced = NO, succeeded = NO;
    @try {
        id presentation = ((id (*)(id, SEL, id, long long))objc_msgSend)(converter, convert, message, chatModelType);
        if ([presentation isKindOfClass:messageClass] &&
            ![presentation isKindOfClass:recallClass] &&
            ![DKCERead(presentation, @"isSliverLoadingFakeMessage") boolValue] &&
            DKCERead(viewModel, @"iesMessage") == message) {
            ((void (*)(id, SEL, id))objc_msgSend)(viewModel, setMessage, presentation);
            replaced = YES;
            ((void (*)(id, SEL, id, id))objc_msgSend)(componentContext, setup, viewModel,
                                                      DKCERead(viewModel, @"conversation"));
            ((void (*)(id, SEL, BOOL))objc_msgSend)(viewModel, rebuild, YES);
            succeeded = DKCERead(viewModel, @"message") == presentation;
        }
    } @catch (__unused NSException *exception) {
        succeeded = NO;
    } @finally {
        if (replaced && !succeeded && DKCERead(viewModel, @"iesMessage") == message) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(viewModel, setMessage, oldPresentation);
                ((void (*)(id, SEL, id, id))objc_msgSend)(componentContext, setup, viewModel,
                                                          DKCERead(viewModel, @"conversation"));
            } @catch (__unused NSException *exception) {}
        }
        DKCErestoringPresentation = NO;
    }
    if (succeeded) {
        DKCEcountLog("展示恢复", &DKCEcountRestore);
        DKCErefreshRecallRecords();
    } else if (attempt < 3) {
        // 异步构建中 / 刚换模型时可能失败，稍后重试（仍是同一条才做）。
        __weak id weakVM = viewModel;
        __weak id weakMessage = message;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (weakVM && weakMessage) DKCErestorePresentation(weakVM, weakMessage, attempt + 1);
        });
    }
}

static void DKCEscheduleRestore(id viewModel, id message, NSUInteger attempt) {
    if (!viewModel || !message) return;
    // 同一 VM+消息只排一次，避免 setMessage:/setup 连环触发重复重建。
    unsigned long long ptr = (unsigned long long)(uintptr_t)message;
    @synchronized (DKCEstateLock()) {
        NSMutableDictionary *state = objc_getAssociatedObject(viewModel, &kDKCEvmRestoreState);
        if (!state) {
            state = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(viewModel, &kDKCEvmRestoreState, state,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([state[@"msgPtr"] unsignedLongLongValue] == ptr &&
            [state[@"scheduled"] boolValue]) return;
        state[@"msgPtr"] = @(ptr);
        state[@"scheduled"] = @YES;
    }
    __weak id weakVM = viewModel;
    __weak id weakMessage = message;
    dispatch_async(dispatch_get_main_queue(), ^{
        id vm = weakVM;
        if (!vm || !weakMessage) return;
        @synchronized (DKCEstateLock()) {
            NSMutableDictionary *s = objc_getAssociatedObject(vm, &kDKCEvmRestoreState);
            s[@"scheduled"] = @NO;
        }
        DKCErestorePresentation(vm, weakMessage, attempt);
    });
}

// VM 绑定后观察：iesMessage 才是 TIMXO 消息（setupWithMessage: 的参数是
// AWEIMMessage 展示模型，旧版判它恒假）。展示已是撤回模型时，试着从
// recalledMsg 补快照，再排展示恢复。
static void DKCEobserveViewModel(id viewModel) {
    if (!DKCErecallEnabled() || DKCErestoringPresentation || !viewModel) return;
    id message = DKCERead(viewModel, @"iesMessage");
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    if (!message || !messageClass || ![message isKindOfClass:messageClass]) return;
    DKCEobserve(message);
    Class recallClass = NSClassFromString(@"AWEIMRecallMessage");
    id presentation = DKCERead(viewModel, @"message");
    if (recallClass && [presentation isKindOfClass:recallClass]) {
        DKCEmarkRecalled(message);
        if (!DKCErecoverableContent(message)) {
            id origin = DKCERead(presentation, @"recalledMsg");
            id originContent = DKCERead(origin, @"getContentDict");
            if (DKCEcontentAvailable(originContent)) DKCEsnapshot(message, originContent);
        }
        DKCEscheduleRestore(viewModel, message, 1);
    }
    id cell = DKCERead(viewModel, @"cell");
    if ([cell isKindOfClass:UITableViewCell.class]) DKCEupdateRecallBadge(cell);
}

static void DKCEvmSetupHook(id viewModel, SEL selector, id message) {
    DKCEorigVMSetup(viewModel, selector, message);
    DKCEobserveViewModel(viewModel);
}
static void DKCEvmSetConversationHook(id viewModel, SEL selector, id conversation) {
    DKCEorigVMSetConversation(viewModel, selector, conversation);
    DKCEobserveViewModel(viewModel);
}
static void DKCEvmSetMessageHook(id viewModel, SEL selector, id message) {
    DKCEorigVMSetMessage(viewModel, selector, message);
    DKCEobserveViewModel(viewModel); // 撤回时展示模型被换成 AWEIMRecallMessage 也走这里
}

// 列表层实时撤回入口：替换前后观察相关消息/VM，展示已变撤回模型时排恢复。
// 参数形态不预设：TIMXO 消息直接观察，带 iesMessage 的当 VM 观察。
static void DKCEobserveAny(id obj) {
    if (!obj || !DKCErecallEnabled()) return;
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    if (messageClass && [obj isKindOfClass:messageClass]) { DKCEobserve(obj); return; }
    if (DKCERead(obj, @"iesMessage")) DKCEobserveViewModel(obj);
}
static void DKCElistRecallHook(id self_, SEL selector, id from, id to) {
    if (DKCErecallEnabled()) { DKCEobserveAny(from); DKCEobserveAny(to); }
    DKCEorigListRecall(self_, selector, from, to);
    if (!DKCErecallEnabled()) return;
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    if (messageClass) {
        if ([from isKindOfClass:messageClass]) DKCErecordRecall(from);
        if ([to isKindOfClass:messageClass]) DKCErecordRecall(to);
    }
    DKCEobserveAny(from); DKCEobserveAny(to);
    __weak id weakFrom = from; __weak id weakTo = to;
    dispatch_async(dispatch_get_main_queue(), ^{
        DKCEobserveAny(weakFrom); DKCEobserveAny(weakTo);
    });
}

#pragma mark - 记录条 cell 挂载（与时间标签同口径，hook 链式叠加）

static void DKCEcellWillDisplayHook(id controller, SEL selector, id table, id cell, id path) {
    DKCEorigCellWillDisplay(controller, selector, table, cell, path);
    DKCEupdateRecallBadge(cell);
    __weak UITableViewCell *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{ DKCEupdateRecallBadge(weakCell); });
}
static void DKCEcellRenderHook(id cell, SEL selector, id holder) {
    DKCEorigCellRender(cell, selector, holder);
    DKCEupdateRecallBadge(cell);
}
static void DKCEcellPrepareForReuseHook(id cell, SEL selector) {
    UILabel *badge = objc_getAssociatedObject(cell, &kDKCErecallBadgeKey);
    badge.hidden = YES; // 防串行：复用到别的消息先藏，config/render 时再判定
    DKCEorigCellPrepareForReuse(cell, selector);
}
static void DKCEcommonCellLayoutHook(id cell, SEL selector) {
    DKCEorigCommonCellLayout(cell, selector);
    DKCEupdateRecallBadge(cell);
    DKCEscheduleRecallBadgeSettle(cell);
}
static void DKCEbaseCellLayoutHook(id cell, SEL selector) {
    DKCEorigBaseCellLayout(cell, selector);
    DKCEupdateRecallBadge(cell);
    DKCEscheduleRecallBadgeSettle(cell);
}
static void DKCEbaseCellConfigHook(id cell, SEL selector, id message) {
    DKCEorigBaseCellConfig(cell, selector, message);
    DKCEupdateRecallBadge(cell);
}

#pragma mark - 安装

static void DKCEinstallRecall(void) {
    Class message = NSClassFromString(@"TIMXOMessage");
    if (!message) return; // 类未加载，等补装回调
    BOOL ok = YES;
    ok &= DKCEHook(message, @selector(content), (IMP)DKCEcontentHook, (IMP *)&DKCEorigContent, "@@:");
    ok &= DKCEHook(message, @selector(setContent:), (IMP)DKCEsetContentHook, (IMP *)&DKCEorigSetContent, "v@:@");
    ok &= DKCEHook(message, @selector(recalled), (IMP)DKCErecalledHook, (IMP *)&DKCEorigRecalled, "B@:");
    ok &= DKCEHook(message, @selector(setRecalled:), (IMP)DKCEsetRecalledHook, (IMP *)&DKCEorigSetRecalled, "v@:B");
    ok &= DKCEHook(message, NSSelectorFromString(@"setRecalledContent:"),
                   (IMP)DKCEsetRecalledContentHook, (IMP *)&DKCEorigSetRecalledContent, "v@:@");
    ok &= DKCEHook(message, @selector(syncedExt), (IMP)DKCEsyncedExtHook, (IMP *)&DKCEorigSyncedExt, "@@:");
    ok &= DKCEHook(message, NSSelectorFromString(@"setSyncedExt:"),
                   (IMP)DKCEsetSyncedExtHook, (IMP *)&DKCEorigSetSyncedExt, "v@:@");
    DKCEHook(message, NSSelectorFromString(@"syncedExtInternal"),
             (IMP)DKCEsyncedExtInternalHook, (IMP *)&DKCEorigSyncedExtInternal, "@@:");
    DKCEHook(message, NSSelectorFromString(@"setSyncedExtInternal:"),
             (IMP)DKCEsetSyncedExtInternalHook, (IMP *)&DKCEorigSetSyncedExtInternal, "v@:@");
    DKCEHook(message, NSSelectorFromString(@"updateSyncedExt:"),
             (IMP)DKCEupdateSyncedExtHook, (IMP *)&DKCEorigUpdateSyncedExt, "v@:@");
    DKCEHook(NSClassFromString(@"AWEIMMessageListDataComponent"),
             NSSelectorFromString(@"recallMessage:toMessage:"),
             (IMP)DKCElistRecallHook, (IMP *)&DKCEorigListRecall, "v@:@@");
    ok &= DKCEHook(message, NSSelectorFromString(@"applyAttributesFromModel:"),
                   (IMP)DKCEapplyHook, (IMP *)&DKCEorigApply, "v@:@");
    ok &= DKCEHook(message, NSSelectorFromString(@"applyAttributesFromModelV2:"),
                   (IMP)DKCEapplyV2Hook, (IMP *)&DKCEorigApplyV2, "v@:@");
    // 展示层判定兜底 + VM 观察/恢复是辅助口，装不上不算模块失败。
    Class util = NSClassFromString(@"AWEIMCoreStrangerMessageUtil");
    if (util) {
        DKCEHook(object_getClass(util), NSSelectorFromString(@"im_messageRecalled:"),
                 (IMP)DKCEimMessageRecalledHook, (IMP *)&DKCEorigImMessageRecalled, "B@:@");
    }
    // 记录条挂载口（辅助口，装不上不算模块失败）。
    DKCEHook(NSClassFromString(@"AWEIMMessageListViewController"),
             NSSelectorFromString(@"tableView:willDisplayCell:forRowAtIndexPath:"),
             (IMP)DKCEcellWillDisplayHook, (IMP *)&DKCEorigCellWillDisplay, "v@:@@@");
    Class commonCell = NSClassFromString(@"AWEIMReusableCommonCell");
    DKCEHook(commonCell, NSSelectorFromString(@"renderWithHolder:"),
             (IMP)DKCEcellRenderHook, (IMP *)&DKCEorigCellRender, "v@:@");
    DKCEHook(commonCell, NSSelectorFromString(@"prepareForReuse"),
             (IMP)DKCEcellPrepareForReuseHook, (IMP *)&DKCEorigCellPrepareForReuse, "v@:");
    DKCEHook(commonCell, NSSelectorFromString(@"layoutSubviews"),
             (IMP)DKCEcommonCellLayoutHook, (IMP *)&DKCEorigCommonCellLayout, "v@:");
    Class baseCell = NSClassFromString(@"AWEIMMessageBaseTableViewCell");
    DKCEHook(baseCell, NSSelectorFromString(@"layoutSubviews"),
             (IMP)DKCEbaseCellLayoutHook, (IMP *)&DKCEorigBaseCellLayout, "v@:");
    DKCEHook(baseCell, NSSelectorFromString(@"configWithMessage:"),
             (IMP)DKCEbaseCellConfigHook, (IMP *)&DKCEorigBaseCellConfig, "v@:@");
    Class viewModel = NSClassFromString(@"AWEIMMessageViewModel");
    DKCEHook(viewModel, NSSelectorFromString(@"setupWithMessage:"),
             (IMP)DKCEvmSetupHook, (IMP *)&DKCEorigVMSetup, "v@:@");
    DKCEHook(viewModel, NSSelectorFromString(@"setConversation:"),
             (IMP)DKCEvmSetConversationHook, (IMP *)&DKCEorigVMSetConversation, "v@:@");
    DKCEHook(viewModel, NSSelectorFromString(@"setMessage:"),
             (IMP)DKCEvmSetMessageHook, (IMP *)&DKCEorigVMSetMessage, "v@:@");
    static BOOL logged;
    if (!logged) {
        logged = YES;
        DKCElog(@"recall hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
    }
}

__attribute__((constructor)) static void DKCErecallConstructor(void) {
    DKCEinstallRecall();
    DKCERetryInstallOnLoad(^{ DKCEinstallRecall(); });
}
