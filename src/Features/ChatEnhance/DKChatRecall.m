// DKChatRecall.m — 消息防撤回（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:08:45
//
// 做法：对方消息的 content 原文在写入/渲染路径上顺手快照（内存 + 落盘），
// 撤回后 content 被占位（text = "Recall Content Hided"）或 recalled 翻转时，
// 读拦截把原文还回去、recalled 对外报未撤回，UI 按正常消息渲染。
// 只快照对方消息，自己发的撤回照常消失；不含存档 UI / 通知 / 气泡标记。
//
// 接口核实（audit-41.7/classes.json）：TIMXOMessage 的 content/setContent:、
// recalled/setRecalled:、recalledContent/setRecalledContent:、
// applyAttributesFromModel:/applyAttributesFromModelV2:、sender、
// belongingConversationIdentifier、serverMessageID、identifier 均在；
// AWEIMMessageViewModel setupWithMessage: 在。41.6 参考实现里的
// conversationID 在 41.7 的 TIMXOMessage 上已无此 selector，故不用。
// TIMXOModel 的 _r ivar 转储不含 ivar 信息，运行时防御式探测，取不到退到
// AWEUserService currentLoginUser（sharedService/currentLoginUser 已核实）。
//
// 开关：DYKillerChatRecall（默认关）。关时所有 hook 直接走原实现、不快照。
// 存储：Library/Application Support/DYKiller/chat-recall.json
//       { key: {"c": content字典, "t": 时间戳} }，key = JSON [账号, 会话, 消息ID]，
//       上限 3000 条，超限按时间裁到 2500。只存 JSON 安全的 content 副本；
//       媒体本体不下载，恢复靠 content 里的原始 URL 字段由抖音自己渲染。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCErecallEnabled(void) { return DKPrefBool(DKCEKeyChatRecall); }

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
                if ([key isKindOfClass:NSString.class] && [entry isKindOfClass:NSDictionary.class] &&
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

static void DKCErecallPersist(NSString *key, NSDictionary *content) {
    if (!key.length || !DKCEcontentAvailable(content)) return;
    NSDictionary *cleaned = DKCEjsonValue(content, 0);
    if (!DKCEcontentAvailable(cleaned)) return;
    dispatch_async(DKCErecallQueue(), ^{
        NSMutableDictionary *table = DKCErecallTable();
        if ([table[key][@"c"] isEqual:cleaned]) return;
        table[key] = @{@"c": cleaned, @"t": @([NSDate date].timeIntervalSince1970)};
        DKCErecallSaveLocked();
    });
}

// 同步查存档（读拦截路径用；表已在内存，queue 串行保证安全）。
static NSDictionary *DKCErecallLookup(NSString *key) {
    if (!key.length) return nil;
    __block NSDictionary *found = nil;
    dispatch_sync(DKCErecallQueue(), ^{
        id entry = DKCErecallTable()[key];
        if ([entry isKindOfClass:NSDictionary.class] && DKCEcontentAvailable(entry[@"c"])) found = entry[@"c"];
    });
    return found;
}

#pragma mark - 消息身份

// 当前账号：优先消息所属 SDK 实例（TIMXOModel._r -> config.uid，防御式探测 ivar），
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

static NSString *DKCEmessageKey(id message) {
    NSString *account = DKCEmessageAccountID(message);
    NSString *conversation = DKCEIdentifier(DKCERead(message, @"belongingConversationIdentifier"));
    NSString *identifier = DKCEIdentifier(DKCERead(message, @"serverMessageID"));
    if (!identifier.length || [identifier isEqualToString:@"0"]) {
        identifier = DKCEIdentifier(DKCERead(message, @"identifier"));
    }
    if (!account.length || !conversation.length || !identifier.length) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[account, conversation, identifier] options:0 error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

// 只防对方消息：sender 与账号相同（自己发的）不快照；身份不明时宁可快照（不丢原文）。
static BOOL DKCEmessageIsOwn(id message) {
    NSString *sender = DKCEIdentifier(DKCERead(message, @"sender"));
    NSString *account = DKCEmessageAccountID(message);
    return sender.length && account.length && [sender isEqualToString:account];
}

#pragma mark - 每条消息的内存状态

// associated object 上的状态字典：captured(原文) / recalled / key / lastPtr / persistChecked
static char kDKCErecallState;
static NSMutableDictionary *DKCEstate(id message, BOOL create) {
    NSMutableDictionary *state = objc_getAssociatedObject(message, &kDKCErecallState);
    if (!state && create) {
        state = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(message, &kDKCErecallState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

// 快照一份可用原文到状态 + 落盘。调用方已确认开关开、content 可用。
static void DKCEsnapshot(id message, id content) {
    if (!DKCEcontentAvailable(content) || DKCEmessageIsOwn(message)) return;
    NSMutableDictionary *state = DKCEstate(message, YES);
    @synchronized (state) {
        if (state[@"captured"] == content) return;
        state[@"captured"] = content;
        state[@"lastPtr"] = @((unsigned long long)(uintptr_t)content);
        if (!state[@"key"]) state[@"key"] = DKCEmessageKey(message) ?: NSNull.null;
    }
    NSString *key = state[@"key"] == NSNull.null ? nil : state[@"key"];
    if (key) DKCErecallPersist(key, content);
}

static void DKCEmarkRecalled(id message) {
    NSMutableDictionary *state = DKCEstate(message, YES);
    @synchronized (state) { state[@"recalled"] = @YES; }
}

// 取可恢复原文：内存 captured 优先；没有则查一次持久化存档（重启后恢复）。
static NSDictionary *DKCErecoverableContent(id message) {
    NSMutableDictionary *state = DKCEstate(message, YES);
    @synchronized (state) {
        if (DKCEcontentAvailable(state[@"captured"])) return state[@"captured"];
        if ([state[@"persistChecked"] boolValue]) return nil;
        state[@"persistChecked"] = @YES;
        if (!state[@"key"]) state[@"key"] = DKCEmessageKey(message) ?: NSNull.null;
    }
    NSString *key = state[@"key"] == NSNull.null ? nil : state[@"key"];
    NSDictionary *stored = DKCErecallLookup(key);
    if (stored) {
        @synchronized (state) { state[@"captured"] = stored; }
    }
    return stored;
}

// 观察一次消息当前 content（批量更新 / VM 绑定后调用，防快照被覆盖丢失）。
static void DKCEobserve(id message) {
    // 调用方保证 orig content 已装；这里经 hook 读会顺带快照/恢复，属预期。
    id content = DKCERead(message, @"content");
    if (DKCEcontentAvailable(content)) DKCEsnapshot(message, content);
    else if (DKCEcontentIsPlaceholder(content)) DKCEmarkRecalled(message);
}

#pragma mark - Hooks

static id (*DKCEorigContent)(id, SEL);
static void (*DKCEorigSetContent)(id, SEL, id);
static BOOL (*DKCEorigRecalled)(id, SEL);
static void (*DKCEorigSetRecalled)(id, SEL, BOOL);
static void (*DKCEorigSetRecalledContent)(id, SEL, id);
static void (*DKCEorigApply)(id, SEL, id);
static void (*DKCEorigApplyV2)(id, SEL, id);
static void (*DKCEorigVMSetup)(id, SEL, id);

static id DKCEcontentHook(id message, SEL selector) {
    id original = DKCEorigContent(message, selector);
    if (!DKCErecallEnabled()) return original;
    if (DKCEcontentIsPlaceholder(original)) {
        DKCEmarkRecalled(message);
        return DKCErecoverableContent(message) ?: original;
    }
    if (DKCEcontentAvailable(original)) {
        NSMutableDictionary *state = DKCEstate(message, NO);
        BOOL sameAsLast = state && [state[@"lastPtr"] unsignedLongLongValue] ==
                                     (unsigned long long)(uintptr_t)original;
        if (!sameAsLast) DKCEsnapshot(message, original); // 渲染路径顺手快照（DB 载入的消息也覆盖）
        if (state && [state[@"recalled"] boolValue]) {
            return DKCErecoverableContent(message) ?: original;
        }
    }
    return original;
}

static void DKCEsetContentHook(id message, SEL selector, id content) {
    if (DKCErecallEnabled()) {
        if (DKCEcontentAvailable(content)) DKCEsnapshot(message, content);
        else if (DKCEcontentIsPlaceholder(content)) DKCEmarkRecalled(message);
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
        if (DKCEorigContent) DKCEsnapshot(message, DKCEorigContent(message, @selector(content)));
        DKCEmarkRecalled(message);
    }
    DKCEorigSetRecalled(message, selector, recalled);
}

static void DKCEsetRecalledContentHook(id message, SEL selector, id content) {
    if (DKCErecallEnabled() && DKCEcontentAvailable(content)) {
        DKCEsnapshot(message, content); // 服务端给的撤回前原文，直接存
        DKCEmarkRecalled(message);
    }
    DKCEorigSetRecalledContent(message, selector, content);
}

static void DKCEapplyHook(id message, SEL selector, id model) {
    DKCEorigApply(message, selector, model);
    if (DKCErecallEnabled()) DKCEobserve(message);
}
static void DKCEapplyV2Hook(id message, SEL selector, id model) {
    DKCEorigApplyV2(message, selector, model);
    if (DKCErecallEnabled()) DKCEobserve(message);
}

// 消息绑定到展示层时观察一次（覆盖只走 VM、不走 setter 的载入路径）。
static void DKCEvmSetupHook(id viewModel, SEL selector, id message) {
    DKCEorigVMSetup(viewModel, selector, message);
    if (!DKCErecallEnabled() || !message) return;
    Class messageClass = NSClassFromString(@"TIMXOMessage");
    if (messageClass && [message isKindOfClass:messageClass]) DKCEobserve(message);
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
    ok &= DKCEHook(message, NSSelectorFromString(@"applyAttributesFromModel:"),
                   (IMP)DKCEapplyHook, (IMP *)&DKCEorigApply, "v@:@");
    ok &= DKCEHook(message, NSSelectorFromString(@"applyAttributesFromModelV2:"),
                   (IMP)DKCEapplyV2Hook, (IMP *)&DKCEorigApplyV2, "v@:@");
    // VM 绑定是辅助观察口，装不上不算模块失败。
    DKCEHook(NSClassFromString(@"AWEIMMessageViewModel"), NSSelectorFromString(@"setupWithMessage:"),
             (IMP)DKCEvmSetupHook, (IMP *)&DKCEorigVMSetup, "v@:@");
    DKCElog(@"recall hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
}

__attribute__((constructor)) static void DKCErecallConstructor(void) {
    DKCEinstallRecall();
    DKCERetryInstallOnLoad(^{ DKCEinstallRecall(); });
}
