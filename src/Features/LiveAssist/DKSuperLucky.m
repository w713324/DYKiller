// DKSuperLucky.m — 超级福袋助手（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:21:22
// 接口（种子发现/原生请求/任务类型/团购识别）借鉴社区同类开源插件（MIT），本文件代码为独立重写。
// 策略：开关 DYKillerLiveSuperLucky 默认关。电商福袋只做明确免费的已知任务：
//   观看（type=2）、指定评论（type=3）、已确认免费的购物粉丝团（type=6，需等级 0 且免费路由校验通过）。
//   can_participate 必须明确为 YES 才执行任何任务，为 NO/未知一律不动作（含购物粉丝团）。
// 付费字段/文案、未知任务、附加门槛、资格限制一律跳过；每个动作每场只尝试一次，不重复发评论/报名。
// 团购福袋只处理单一免费评论条件，经官方页面按钮完成。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <string.h>

#pragma mark - 基础工具（本文件自包含）

static id ZSLGet(id obj, NSString *key) {
    if (!obj || obj == NSNull.null || !key.length) return nil;
    @try {
        id v = [obj isKindOfClass:NSDictionary.class] ? [obj objectForKey:key] : [obj valueForKey:key];
        return v == NSNull.null ? nil : v;
    } @catch (__unused NSException *e) { return nil; }
}
static NSDictionary *ZSLDict(id v) { return [v isKindOfClass:NSDictionary.class] ? v : nil; }
static NSString *ZSLStr(id v) {
    if ([v isKindOfClass:NSAttributedString.class]) v = [(NSAttributedString *)v string];
    if ([v isKindOfClass:NSNumber.class]) v = [(NSNumber *)v stringValue];
    return [v isKindOfClass:NSString.class] ? v : nil;
}
static NSString *ZSLCompact(id v) {
    NSString *s = ZSLStr(v);
    if (!s) return @"";
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            componentsJoinedByString:@""];
}
static BOOL ZSLContainsAny(NSString *text, NSArray<NSString *> *words) {
    for (NSString *w in words) if ([text containsString:w]) return YES;
    return NO;
}
static NSString *ZSLID(id v) {
    if ([v isKindOfClass:NSNumber.class]) {
        const char *t = [(NSNumber *)v objCType];
        if (!t || !strchr("sSiIlLqQ", *t)) return nil;
        v = [(NSNumber *)v stringValue];
    }
    NSString *s = ZSLStr(v);
    if (!s.length || s.length > 32) return nil;
    BOOL positive = NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
        positive |= c != '0';
    }
    return positive ? s : nil;
}
static BOOL ZSLInt(id v, long long *out) {
    if (![v isKindOfClass:NSNumber.class] || [v class] == [@(YES) class]) return NO;
    double d = [v doubleValue];
    if (!isfinite(d) || d < -2147483648.0 || d > 2147483647.0 || floor(d) != d) return NO;
    if (out) *out = [v longLongValue];
    return YES;
}
static BOOL ZSLBoolValue(id v, BOOL *out) {
    if (![v isKindOfClass:NSNumber.class]) return NO;
    long long n = [v longLongValue];
    if (n != 0 && n != 1) return NO;
    if (out) *out = n == 1;
    return YES;
}
static BOOL ZSLEmpty(id v) {
    return !v || v == NSNull.null ||
        ([v isKindOfClass:NSString.class] && ![v length]) ||
        (([v isKindOfClass:NSArray.class] || [v isKindOfClass:NSDictionary.class]) && ![v count]);
}
static BOOL ZSLCanCall(id obj, NSString *selName, const char *ret, const char *args) {
    if (!obj) return NO;
    @try {
        SEL sel = NSSelectorFromString(selName);
        if (![obj respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != strlen(args) + 2) return NO;
        const char *r = sig.methodReturnType;
        while (r && *r && strchr("rnNoORV", *r)) r++;
        if (!r || !strchr(ret, *r)) return NO;
        for (NSUInteger i = 0; i < strlen(args); i++) {
            const char *a = [sig getArgumentTypeAtIndex:i + 2];
            while (a && *a && strchr("rnNoORV", *a)) a++;
            if (!a || *a != args[i]) return NO;
        }
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}
static NSString *ZSLRoomIDInner(id obj, NSUInteger depth, NSHashTable *seen) {
    if (!obj || depth > 8 || [seen containsObject:obj]) return nil;
    [seen addObject:obj];
    NSString *room = ZSLID(ZSLGet(obj, @"roomID")) ?: ZSLID(ZSLGet(obj, @"roomIdStr")) ?:
                     ZSLID(ZSLGet(obj, @"roomId")) ?: ZSLID(ZSLGet(obj, @"room_id"));
    if (!room) {
        id model = ZSLGet(obj, @"roomModel");
        if (model && model != obj) room = ZSLRoomIDInner(model, depth + 1, seen);
    }
    return room;
}
static NSString *ZSLRoomID(id obj) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    return ZSLRoomIDInner(obj, 0, seen);
}
static id ZSLJSON(id v) {
    if (![v isKindOfClass:NSString.class] || [v length] > 1024 * 1024) return v;
    NSString *t = [v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![t hasPrefix:@"{"] && ![t hasPrefix:@"["]) return v;
    return [NSJSONSerialization JSONObjectWithData:[t dataUsingEncoding:NSUTF8StringEncoding]
                                           options:0 error:NULL] ?: v;
}

#pragma mark - 种子发现（官方 Lynx 模板 + room/activity 绑定）

static BOOL ZSLOfficialTemplate(NSString *text) {
    NSURLComponents *url = [NSURLComponents componentsWithString:text ?: @""];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        ![url.host.lowercaseString isEqualToString:@"lf-webcast-sourcecdn-tos.bytegecko.com"])
        return NO;
    for (NSString *page in @[@"small_icon", @"bottom_more_task_panel", @"result_panel"])
        for (NSString *ext in @[@"js", @"html"])
            if ([url.path hasSuffix:[NSString stringWithFormat:
                @"/fe_lynx_ecommerce_lottery/%@/template.%@", page, ext]]) return YES;
    return NO;
}

// 递归收集 payload 里的 room/activity/sec_shop_id/scene/extra，并确认官方模板特征。
// room 不一致、activity 冲突、超预算都判无效（不猜）。
static BOOL ZSLCollect(id input, NSString *room, NSMutableOrderedSet *activities,
                       NSMutableDictionary *query, BOOL *official,
                       NSUInteger depth, NSUInteger *budget, NSHashTable *seen) {
    if (!input || input == NSNull.null) return YES;
    if (depth > 16 || !*budget) return NO;
    (*budget)--;
    id value = ZSLJSON(input);
    if ([value isKindOfClass:NSURL.class]) value = [(NSURL *)value absoluteString];
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = value;
        if (ZSLOfficialTemplate(text)) *official = YES;
        // URL query 里的绑定字段也收集（sslocal/aweme 包装同理）
        NSRange q = [text rangeOfString:@"?"];
        if (q.location != NSNotFound && [text containsString:@"://"]) {
            NSString *qs = [text substringFromIndex:NSMaxRange(q)];
            NSMutableDictionary *pairs = [NSMutableDictionary dictionary];
            for (NSString *pair in [qs componentsSeparatedByString:@"&"]) {
                NSRange eq = [pair rangeOfString:@"="];
                if (eq.location == NSNotFound) continue;
                NSString *k = [[pair substringToIndex:eq.location] stringByRemovingPercentEncoding];
                NSString *val = [[pair substringFromIndex:NSMaxRange(eq)] stringByRemovingPercentEncoding];
                if (k.length && val) {
                    if (pairs[k] && ![pairs[k] isEqualToString:val]) return NO;
                    pairs[k] = val;
                }
            }
            if (pairs.count)
                return ZSLCollect(pairs, room, activities, query, official, depth + 1, budget, seen);
        }
        return YES;
    }
    if (![value isKindOfClass:NSDictionary.class] && ![value isKindOfClass:NSArray.class])
        return YES;
    if ([seen containsObject:value]) return NO;
    [seen addObject:value];
    BOOL valid = YES;
    if ([value count] > 256) valid = NO;
    else if ([value isKindOfClass:NSArray.class]) {
        for (id item in value)
            if (!ZSLCollect(item, room, activities, query, official, depth + 1, budget, seen)) {
                valid = NO; break;
            }
    } else {
        for (id key in value) {
            if (![key isKindOfClass:NSString.class]) { valid = NO; break; }
            id item = [value objectForKey:key];
            if ([@[@"room_id", @"roomId", @"roomID", @"room_id_str"] containsObject:key]) {
                if (![ZSLID(item) isEqualToString:room]) { valid = NO; break; }
            } else if ([@[@"activity_id", @"activityId"] containsObject:key]) {
                NSString *aid = ZSLID(item);
                if (!aid) { valid = NO; break; }
                [activities addObject:aid];
            } else if ([key isEqualToString:@"activity_id_list"]) {
                id list = ZSLJSON(item);
                if ([list isKindOfClass:NSString.class])
                    list = [(NSString *)list componentsSeparatedByString:@","];
                if (![list isKindOfClass:NSArray.class] || ![list count] || [list count] > 32) {
                    valid = NO; break;
                }
                for (id member in list) {
                    NSString *aid = ZSLID(member);
                    if (!aid) { valid = NO; break; }
                    [activities addObject:aid];
                }
                if (!valid) break;
            } else if ([key isEqualToString:@"lottery_list"]) {
                id list = ZSLJSON(item);
                if (![list isKindOfClass:NSArray.class] || ![list count] || [list count] > 32) {
                    valid = NO; break;
                }
                for (id member in list) {
                    if (!ZSLID(ZSLGet(member, @"activity_id")) ||
                        !ZSLCollect(member, room, activities, query, official,
                                    depth + 1, budget, seen)) { valid = NO; break; }
                }
                if (!valid) break;
            } else if ([@[@"sec_shop_id", @"scene", @"extra"] containsObject:key]) {
                if ([item isKindOfClass:NSNumber.class]) item = [(NSNumber *)item stringValue];
                if ([item isKindOfClass:NSString.class] && [item length] <= 8192) {
                    if (query[key] && ![query[key] isEqual:item]) { valid = NO; break; }
                    query[key] = item;
                }
            } else if (![@[@"log", @"logs", @"trace", @"tracking", @"trackParams",
                           @"log_params", @"event_params"] containsObject:key]) {
                if (!ZSLCollect(item, room, activities, query, official,
                                depth + 1, budget, seen)) { valid = NO; break; }
            }
        }
    }
    [seen removeObject:value];
    return valid && activities.count <= 32;
}

static NSArray<NSDictionary *> *ZSLSeedsFromPayload(id payload, NSString *room) {
    if (!ZSLID(room)) return @[];
    NSMutableOrderedSet *activities = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    BOOL official = NO;
    NSUInteger budget = 2048;
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    if (!ZSLCollect(payload, room, activities, query, &official, 0, &budget, seen) ||
        !official || !activities.count) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *activity in activities) {
        NSMutableDictionary *params = [query mutableCopy];
        params[@"room_id"] = room;
        params[@"activity_id"] = activity;
        if (!params[@"scene"]) params[@"scene"] = @"1";
        [result addObject:@{@"roomID": room, @"activityID": activity, @"detailQuery": params}];
    }
    return result;
}

static NSDictionary *ZSLAreaPayload(id area) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    id payload = ZSLGet(area, @"containerPayload");
    if (payload) fields[@"containerPayload"] = payload;
    id info = ZSLGet(area, @"shortTouchInfo");
    for (NSString *key in @[@"shortTouchURL", @"shortTouchFallbackURL", @"jumpSchema", @"subItemListArray"]) {
        id v = ZSLGet(info, key);
        if (v) fields[key] = v;
    }
    return fields;
}
static NSDictionary *ZSLEntryPayload(id entry) {
    NSMutableDictionary *payload = [ZSLAreaPayload(ZSLGet(entry, @"area")) mutableCopy];
    for (NSString *key in @[@"events", @"cycleEvents"]) {
        id v = ZSLGet(entry, key);
        if (v) payload[key] = v;
    }
    id hybrid = ZSLGet(entry, @"hybridView");
    for (NSString *key in @[@"url", @"sourceURL", @"initialData", @"globalProps", @"sourceData"]) {
        id v = ZSLGet(hybrid, key);
        if (v) payload[key] = v;
    }
    id current = ZSLGet(hybrid, @"getCurrentData") ?:
                 ZSLGet(ZSLGet(hybrid, @"lynxView"), @"getCurrentData");
    if (ZSLDict(current)) payload[@"currentData"] = current;
    return payload;
}

static __weak UIViewController *ZSLHost;
static NSString *ZSLRoom;

static NSArray<NSDictionary *> *ZSLDiscoverSeeds(void) {
    UIViewController *host = ZSLHost;
    NSString *room = ZSLRoom;
    if (!host || !room) return @[];
    NSMutableArray *result = [NSMutableArray array];
    void (^addSeeds)(id) = ^(id payload) {
        for (NSDictionary *seed in ZSLSeedsFromPayload(payload, room)) {
            BOOL exists = NO;
            for (NSDictionary *old in result)
                if ([old[@"activityID"] isEqual:seed[@"activityID"]]) exists = YES;
            if (!exists) [result addObject:seed];
        }
    };
    // 1) 视图树里的电商入口
    Class entryClass = NSClassFromString(@"IESLiveConfigurableShortTouchView");
    if (entryClass && host.viewIfLoaded) {
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:host.viewIfLoaded];
        NSUInteger budget = 800;
        while (stack.count && budget--) {
            UIView *view = stack.lastObject; [stack removeLastObject];
            [stack addObjectsFromArray:view.subviews];
            if ([view isKindOfClass:entryClass] &&
                [room isEqualToString:ZSLRoomID(ZSLGet(view, @"room"))])
                addSeeds(ZSLEntryPayload(view));
        }
    }
    // 2) roomModel.shortTouchAreaConfig.elements
    id config = ZSLGet(ZSLGet(host, @"roomModel"), @"shortTouchAreaConfig");
    id elements = ZSLGet(config, @"elements");
    id dict = ZSLDict(elements) ?: ZSLGet(elements, @"_dictionary");
    if ([dict isKindOfClass:NSDictionary.class] && [dict count] <= 128)
        for (id area in [dict allValues]) addSeeds(ZSLAreaPayload(area));
    return result;
}

#pragma mark - 原生请求（IESLiveCommonNetworkRequester）

static BOOL ZSLHostCurrent(void) {
    UIViewController *host = ZSLHost;
    return host && ZSLRoom &&
        [ZSLRoom isEqualToString:ZSLRoomID(host)] &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
        host.viewIfLoaded.window && !host.isBeingDismissed;
}

// operation: detail(GET) / participate(POST) / execute_task(POST)，body 字段白名单校验
static void ZSLRequest(NSDictionary *seed, NSString *operation, NSDictionary *body,
                       void (^done)(NSDictionary *response)) {
    NSString *room = ZSLRoom;
    NSString *activity = ZSLID(seed[@"activityID"]);
    __block BOOL finished = NO;
    __block id keeper = nil; // 防请求途中 requester/model 被释放；finish（含超时）时清掉
    void (^finish)(NSDictionary *) = ^(NSDictionary *response) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            keeper = nil;
            done(response);
        });
    };
    if (!ZSLHostCurrent() || !activity || ![room isEqualToString:seed[@"roomID"]] ||
        ![@[@"detail", @"participate", @"execute_task"] containsObject:operation]) {
        finish(nil); return;
    }
    BOOL detail = [operation isEqualToString:@"detail"];
    NSMutableDictionary *params = [@{@"b_type_new": @2, @"sub_b_type": @3} mutableCopy];
    NSMutableDictionary *data = [NSMutableDictionary dictionary];
    if (detail) {
        NSDictionary *original = ZSLDict(seed[@"detailQuery"]);
        for (NSString *key in @[@"scene", @"sec_shop_id", @"extra"]) {
            id v = original[key];
            if (v && ![v isKindOfClass:NSString.class]) { finish(nil); return; }
            if (v) params[key] = v;
        }
        params[@"room_id"] = room;
        params[@"activity_id"] = activity;
        if (!params[@"scene"]) params[@"scene"] = @"1";
    } else {
        NSSet *keys = [NSSet setWithArray:[operation isEqualToString:@"participate"]
            ? @[@"room_id", @"activity_id", @"task_ids", @"has_participate"]
            : @[@"room_id", @"activity_id", @"task_id", @"task_type", @"task_activity_id"]];
        for (id key in body) if (![keys containsObject:key]) { finish(nil); return; }
        [data addEntriesFromDictionary:body];
        data[@"room_id"] = room;
        data[@"activity_id"] = activity;
        if ([operation isEqualToString:@"execute_task"]) {
            long long type = 0;
            if (!ZSLID(data[@"task_id"]) || !ZSLInt(data[@"task_type"], &type) || type != 6) {
                finish(nil); return;
            }
        }
    }
    NSDictionary *plan = @{@"url": [NSString stringWithFormat:
                               @"https://lianmengapi.snssdk.com/live/lottery/%@/", operation],
                           @"method": detail ? @"GET" : @"POST",
                           @"version": @"v1", @"params": params, @"data": data};
    @try {
        Class requesterClass = NSClassFromString(@"IESLiveCommonNetworkRequester");
        Class modelClass = NSClassFromString(@"IESLiveJSNetworkJsonRequest");
        id requester = [requesterClass new];
        id model = [modelClass new];
        if (!requester || !model ||
            !ZSLCanCall(requester, @"request:numToString:callback:", "v", "@B@")) {
            finish(nil); return;
        }
        for (NSString *key in plan) {
            NSString *setter = [NSString stringWithFormat:@"set%@%@:",
                [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
            if (!ZSLCanCall(model, setter, "v", "@")) { finish(nil); return; }
            ((void (*)(id, SEL, id))objc_msgSend)(model, NSSelectorFromString(setter), plan[key]);
        }
        keeper = @[requester, model];
        void (^callback)(long long, NSDictionary *) = ^(long long code, NSDictionary *envelope) {
            (void)code;
            NSDictionary *raw = ZSLDict(ZSLJSON(ZSLDict(envelope)[@"raw"]));
            if (!raw && ZSLDict(envelope)[@"status_code"]) raw = ZSLDict(envelope);
            keeper = nil;
            finish(raw);
        };
        if (!ZSLHostCurrent()) { finish(nil); return; }
        ((void (*)(id, SEL, id, BOOL, id))objc_msgSend)(requester,
            NSSelectorFromString(@"request:numToString:callback:"), model, NO, callback);
    } @catch (__unused NSException *e) { finish(nil); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ finish(nil); });
}

#pragma mark - 评论服务 / 观看交接

static id ZSLCommentService(void) {
    UIViewController *host = ZSLHost;
    Protocol *protocol = NSProtocolFromString(@"IESLiveCommentService");
    if (!host || !protocol) return nil;
    NSMutableArray *containers = [NSMutableArray array];
    for (id source in @[host, ZSLGet(host, @"roomConfig") ?: NSNull.null,
                        ZSLGet(host, @"containerContext") ?: NSNull.null]) {
        id di = ZSLGet(source, @"roomDI");
        if (di && ![containers containsObject:di]) [containers addObject:di];
    }
    id context = ZSLGet(host, @"attachingDIContext");
    Class managerClass = NSClassFromString(@"IESLiveDIManager");
    if (context && ZSLCanCall(managerClass, @"shared", "@", "")) {
        id manager = ((id (*)(id, SEL))objc_msgSend)(managerClass, NSSelectorFromString(@"shared"));
        if (ZSLCanCall(manager, @"aDIForContext:", "@", "@")) {
            id di = ((id (*)(id, SEL, id))objc_msgSend)(manager,
                        NSSelectorFromString(@"aDIForContext:"), context);
            if (di && ![containers containsObject:di]) [containers addObject:di];
        }
    }
    for (id di in containers) {
        id roomService = ZSLGet(di, @"roomService") ?: ZSLGet(di, @"getRoomService");
        if (![ZSLRoom isEqualToString:ZSLRoomID(roomService)]) continue;
        for (NSString *sel in @[@"cacheObjectWithProtocol:", @"objectWithProtocol:"]) {
            if (!ZSLCanCall(di, sel, "@", "@")) continue;
            id service = ((id (*)(id, SEL, id))objc_msgSend)(di, NSSelectorFromString(sel), protocol);
            NSString *ownRoom = ZSLRoomID(ZSLGet(service, @"room"));
            if (service && (!ownRoom.length || [ownRoom isEqualToString:ZSLRoom])) return service;
        }
    }
    return nil;
}

static void ZSLSendComment(NSString *text, void (^done)(BOOL ok)) {
    __block BOOL finished = NO;
    void (^finish)(BOOL) = ^(BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            done(ok);
        });
    };
    if (!ZSLHostCurrent() || !text.length || text.length > 500) { finish(NO); return; }
    // 正在编辑评论时不抢草稿
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:ZSLHost.viewIfLoaded];
    NSUInteger budget = 300;
    while (stack.count && budget--) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) &&
            v.isFirstResponder) { finish(NO); return; }
        [stack addObjectsFromArray:v.subviews];
    }
    id service = ZSLCommentService();
    NSString *selName = @"sendComment:enterSource:requestSource:trackParams:completion:";
    if (!ZSLCanCall(service, selName, "v", "@q@@@")) { finish(NO); return; }
    id injector = ZSLGet(service, @"injector");
    id store = ZSLGet(injector, @"store");
    for (id obj in @[service, injector ?: NSNull.null, store ?: NSNull.null])
        for (NSString *key in @[@"commentForbidden", @"isBanned", @"isForbidden",
                                @"disableComment", @"disableInputComment"])
            if ([ZSLGet(obj, key) boolValue]) { finish(NO); return; }
    NSString *draft = ZSLStr(ZSLGet(ZSLGet(injector, @"commentContext"), @"plainText"));
    if (draft.length && ![draft isEqualToString:text]) { finish(NO); return; }
    void (^callback)(BOOL) = ^(BOOL success) { finish(success); };
    @try {
        ((void (*)(id, SEL, id, long long, id, id, id))objc_msgSend)(service,
            NSSelectorFromString(selName), text, 42, @"super_lottery",
            @{@"request_source": @"super_lottery", @"request_page": @""}, callback);
    } @catch (__unused NSException *e) { finish(NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ finish(NO); });
}

static BOOL ZSLWatchHandoff(NSDictionary *seed, NSString *taskID, NSString *taskActivityID,
                            NSDictionary *watch, double remaining) {
    long long seconds = 0, cycle = 0;
    if (!ZSLHostCurrent() || !ZSLID(taskID) || !ZSLID(taskActivityID) ||
        !ZSLInt(watch[@"task_time"], &seconds) || seconds <= 0 || seconds > 86400 ||
        !ZSLInt(watch[@"report_cycle"], &cycle) || cycle <= 0 || cycle > 86400) return NO;
    Class events = NSClassFromString(@"IESECXBridgeEvent");
    if (!ZSLCanCall(events, @"publishEventWithName:params:", "Bc", "@@")) return NO;
    double taskTime = remaining > 0 ? MAX(0, MIN((double)seconds, remaining)) : (double)seconds;
    NSDictionary *params = @{@"task_time": @(taskTime), @"task_id": taskID,
                             @"activity_id": taskActivityID, @"report_cycle": @(cycle),
                             @"activityId": seed[@"activityID"]};
    @try {
        return ((BOOL (*)(id, SEL, id, id))objc_msgSend)(events,
            NSSelectorFromString(@"publishEventWithName:params:"),
            @"ecom.lottery.task.time", params);
    } @catch (__unused NSException *e) { return NO; }
}

#pragma mark - 任务计划（只放行明确免费的已知任务）

static BOOL ZSLPaidText(NSString *text) {
    return text.length && ZSLContainsAny(text, @[@"支付", @"付款", @"付费", @"购买", @"下单",
        @"消费", @"充值", @"送礼", @"赠送礼物", @"抖币", @"钻石", @"开通会员", @"灯牌", @"粉丝牌"]);
}
static BOOL ZSLPaidFields(NSDictionary *dict) {
    for (NSString *key in @[@"price", @"fee", @"amount", @"cost", @"pay_amount", @"join_price",
                            @"join_cost", @"required_amount", @"diamond_count", @"gift_count"]) {
        id v = dict[key];
        long long n = 0;
        if (!ZSLEmpty(v) && (!ZSLInt(v, &n) || n != 0)) return YES;
    }
    for (NSString *key in @[@"need_pay", @"requires_payment", @"need_purchase", @"need_gift"]) {
        id v = dict[key];
        BOOL flag = NO;
        if (!ZSLEmpty(v) && (!ZSLBoolValue(v, &flag) || flag)) return YES;
    }
    return NO;
}
static BOOL ZSLRoomStayText(NSString *text) {
    return [@[@"参与后请留在直播间至开奖，中途离开会失去抽奖资格哦",
              @"请勿离开直播间，否则会失去抽奖资格哦",
              @"参与后请留在直播间至开奖"] containsObject:text ?: @""];
}
// 购物粉丝团免费路由：sslocal 弹窗 -> 官方 fans_club Lynx 模板，且绑定当前房间。
// 外层与内层 query 都走精确白名单：出现任何额外参数（付费/自动入团类开关
// 都可能藏在额外参数里）一律判不免费、跳过，绝不猜参数含义。
static BOOL ZSLFreeShopRoute(id schema, NSString *room) {
    NSString *text = ZSLStr(schema);
    NSString *prefix = @"sslocal://webcast_lynxview?";
    if (!text.length || text.length > 8192 ||
        ![text hasPrefix:prefix] || [text containsString:@"#"]) return NO;
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    for (NSString *pair in [[text substringFromIndex:prefix.length]
                            componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) return NO;
        NSString *k = [[pair substringToIndex:eq.location] stringByRemovingPercentEncoding];
        NSString *v = [[pair substringFromIndex:NSMaxRange(eq)] stringByRemovingPercentEncoding];
        if (!k.length || !v || query[k]) return NO;
        query[k] = v;
    }
    // 外层白名单：只允许 type/url/room_id 三个参数且必须齐全
    if (![[NSSet setWithArray:query.allKeys] isEqualToSet:
            [NSSet setWithArray:@[@"type", @"url", @"room_id"]]]) return NO;
    if (![query[@"type"] isEqualToString:@"popup"] ||
        ![room isEqualToString:ZSLID(query[@"room_id"])] || ZSLPaidFields(query)) return NO;
    NSURLComponents *inner = [NSURLComponents componentsWithString:query[@"url"] ?: @""];
    if (!inner || inner.user.length || inner.password.length || inner.port ||
        inner.fragment.length) return NO;
    // 内层 query 白名单：只允许 room_id（且必须与当前房间一致），其余一律跳过
    for (NSURLQueryItem *item in inner.queryItems ?: @[]) {
        if (![item.name isEqualToString:@"room_id"] ||
            ![room isEqualToString:ZSLID(item.value)]) return NO;
    }
    if ((inner.queryItems.count > 1)) return NO; // room_id 重复也不采信
    return [inner.scheme isEqualToString:@"https"] &&
        [inner.host isEqualToString:@"lf-webcast-sourcecdn-tos.bytegecko.com"] &&
        [inner.path isEqualToString:
            @"/obj/byte-gurd-source/webcast/ecom/lynx/fe_lynx_ecommerce_fans_club/entrance/template.js"];
}

// 返回计划字典：action = joined/expired/skip/shopFans/comment/startWatch/watch/participate
static NSDictionary *ZSLPlan(NSDictionary *detail, NSDictionary *seed) {
    NSString *room = seed[@"roomID"];
    NSString *activity = seed[@"activityID"];
    NSDictionary *skip = @{@"action": @"skip"};
    if (!detail || detail.count > 128) return skip;
    if (![activity isEqualToString:ZSLID(detail[@"activity_id"])] ||
        (detail[@"room_id"] && ![room isEqualToString:ZSLID(detail[@"room_id"])])) return skip;
    long long status = -1;
    if (!ZSLInt(detail[@"status_code"], &status) || status != 0 ||
        !ZSLEmpty(detail[@"error"])) return skip;
    BOOL joined = NO, canParticipate = NO;
    if (!ZSLBoolValue(detail[@"has_participate"], &joined)) return skip;
    BOOL canKnown = ZSLBoolValue(detail[@"can_participate"], &canParticipate);
    long long openTime = 0, serverTime = 0;
    if (!ZSLInt(detail[@"open_time"], &openTime) || openTime <= 0) return skip;
    double now = NSDate.date.timeIntervalSince1970;
    if (ZSLInt(detail[@"server_time"], &serverTime) && serverTime > now) now = serverTime;
    if (now >= openTime) return @{@"action": @"expired"};
    if (joined) return @{@"action": @"joined"};
    if (!canKnown) return skip; // 参与资格未知不动作
    if (!canParticipate) return skip; // 明确不可参与：任何任务都不执行（含购物粉丝团/观看/评论）
    // 顶层附加条件/限制
    NSString *conditionLabel = ZSLStr(detail[@"condition_label"]);
    NSString *buttonLabel = ZSLStr(detail[@"button_label"]);
    if (ZSLPaidFields(detail) || ZSLPaidText(conditionLabel) || ZSLPaidText(buttonLabel)) return skip;
    if (!ZSLEmpty(detail[@"condition_label"]) && !ZSLRoomStayText(conditionLabel)) return skip;
    if (!ZSLEmpty(detail[@"shark_reason"]) || !ZSLEmpty(detail[@"user_shark_decision"]) ||
        !ZSLEmpty(detail[@"task_thresholds"])) return skip;

    id rawTasks = detail[@"task_infos_v2"];
    if (![rawTasks isKindOfClass:NSArray.class] || ![rawTasks count] || [rawTasks count] > 32)
        return skip;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *comment = nil, *commentID = nil, *shopID = nil, *watchID = nil;
    NSDictionary *watchData = nil;
    BOOL watchStarted = NO, allFulfilled = YES;
    double watchRemaining = 0;
    for (id raw in rawTasks) {
        NSDictionary *task = ZSLDict(raw);
        NSString *taskID = ZSLID(task[@"task_id"]);
        NSString *desc = ZSLStr(task[@"task_desc"]);
        long long type = -1, state = -1;
        if (!task || task.count > 32 || !taskID || [seen containsObject:taskID] ||
            !ZSLInt(task[@"task_type"], &type) || type < 0 ||
            !ZSLInt(task[@"task_state"], &state) ||
            !(state == 0 || state == 2 || (type == 2 && state == 1))) return skip;
        [seen addObject:taskID];
        [ids addObject:taskID];
        BOOL fulfilled = state == 2;
        allFulfilled &= fulfilled;
        if (fulfilled) {
            if (ZSLPaidFields(task)) return skip;
            continue;
        }
        if (!desc.length || desc.length > 1024) return skip;
        NSString *taskComment = ZSLStr(ZSLDict(task[@"comment"])[@"text"]);
        BOOL commentDesc = type == 3 && taskComment.length &&
            [desc isEqualToString:[@"发送评论：" stringByAppendingString:taskComment]];
        if (ZSLPaidFields(task) || (!commentDesc && ZSLPaidText(desc)) ||
            ZSLPaidText(ZSLStr(task[@"condition_label"]))) return skip;
        if (!ZSLEmpty(task[@"task_thresholds"])) return skip;
        if (!ZSLEmpty(task[@"condition_label"]) &&
            !ZSLRoomStayText(ZSLStr(task[@"condition_label"]))) return skip;
        if (type == 3) {
            if (!commentDesc || comment) return skip;
            comment = taskComment; commentID = taskID;
        } else if (type == 6) {
            NSDictionary *fans = ZSLDict(task[@"shop_fans_group"]);
            long long need = -1, current = -1;
            if (![desc isEqualToString:@"加入购物粉丝团"] || !fans || shopID ||
                !ZSLInt(fans[@"need_level"], &need) || !ZSLInt(fans[@"current_level"], &current) ||
                ZSLPaidFields(fans)) return skip;
            // 只认「等级 0/0 + 免费路由」的购物粉丝团，其余跳过
            if (need != 0 || current != 0 || !ZSLFreeShopRoute(fans[@"schema"], room)) return skip;
            for (id key in fans)
                if (![@[@"need_level", @"current_level", @"schema", @"price", @"fee", @"amount",
                        @"cost", @"pay_amount", @"join_price", @"join_cost", @"required_amount",
                        @"diamond_count", @"gift_count", @"need_pay", @"requires_payment",
                        @"need_purchase", @"need_gift"] containsObject:key]) return skip;
            shopID = taskID;
        } else if (type == 2) {
            NSDictionary *watch = ZSLDict(task[@"watch"]);
            long long seconds = 0;
            NSString *compact = ZSLCompact(desc);
            BOOL shape = ZSLInt(watch[@"task_time"], &seconds) && seconds > 0 && seconds <= 86400 &&
                [compact hasPrefix:@"观看直播"] && [compact hasSuffix:@"分钟"];
            if (shape) {
                NSString *digits = [compact substringWithRange:
                    NSMakeRange(4, compact.length - 6)];
                shape = digits.length && [digits integerValue] * 60 == seconds;
            }
            for (NSString *key in @[@"comment", @"shop_fans_group", @"fans_club",
                                    @"follow", @"gift", @"purchase"])
                if (!ZSLEmpty(task[key])) shape = NO;
            if (!shape || watchID) return skip;
            watchID = taskID;
            watchData = watch;
            watchStarted = state == 1;
            if (watchStarted) {
                long long finish = 0, cycle = 0;
                if (!ZSLInt(watch[@"finish_time"], &finish) ||
                    !ZSLInt(watch[@"report_cycle"], &cycle) || cycle <= 0 ||
                    !ZSLID(detail[@"task_activity_id"])) return skip;
                watchRemaining = MAX(0, finish - now);
            } else {
                watchRemaining = seconds;
            }
            if (openTime - now <= watchRemaining + 2) return skip; // 来不及看完+报名
        } else {
            return skip; // 未知任务类型
        }
    }
    NSMutableDictionary *plan = [@{@"taskIDsCSV": [ids componentsJoinedByString:@","],
                                   @"hasParticipate": @(joined)} mutableCopy];
    if (shopID) {
        plan[@"action"] = @"shopFans"; plan[@"taskID"] = shopID;
    } else if (comment) {
        plan[@"action"] = @"comment"; plan[@"taskID"] = commentID; plan[@"comment"] = comment;
    } else if (watchID) {
        plan[@"action"] = watchStarted ? @"watch" : @"startWatch";
        plan[@"taskID"] = watchID;
        plan[@"watchData"] = watchData ?: @{};
        plan[@"watchRemaining"] = @(watchRemaining);
        plan[@"taskActivityID"] = ZSLID(detail[@"task_activity_id"]) ?: @"";
    } else if (allFulfilled) { // canParticipate 已在上方确认为 YES
        plan[@"action"] = @"participate";
    } else {
        return skip;
    }
    return plan;
}

#pragma mark - 电商福袋状态机（每场每动作只尝试一次）

static NSMutableDictionary<NSString *, NSMutableDictionary *> *ZSLStates;
static NSMutableArray<NSString *> *ZSLStateOrder; // 按最近使用排序（旧->新），供淘汰
static BOOL ZSLBusy;

static NSMutableDictionary *ZSLStateFor(NSDictionary *seed) {
    if (!ZSLStates) ZSLStates = [NSMutableDictionary dictionary];
    if (!ZSLStateOrder) ZSLStateOrder = [NSMutableArray array];
    NSString *key = [NSString stringWithFormat:@"%@/%@", seed[@"roomID"], seed[@"activityID"]];
    NSMutableDictionary *state = ZSLStates[key];
    if (!state) {
        state = [@{@"attempts": [NSMutableSet set], @"nextDetail": @0} mutableCopy];
        ZSLStates[key] = state;
    }
    state[@"lastSeen"] = @(NSDate.date.timeIntervalSince1970);
    [ZSLStateOrder removeObject:key];
    [ZSLStateOrder addObject:key]; // 当前活动移到最新，绝不被淘汰
    // 超过 64 只淘汰最旧的（跳过当前活动），绝不整表清空（否则已尝试动作会重复执行）
    while (ZSLStates.count > 64) {
        NSString *oldest = nil;
        for (NSString *candidate in ZSLStateOrder)
            if (![candidate isEqualToString:key]) { oldest = candidate; break; }
        if (!oldest) break;
        [ZSLStateOrder removeObject:oldest];
        [ZSLStates removeObjectForKey:oldest];
    }
    return state;
}

static void ZSLScheduleDetail(NSMutableDictionary *state, NSTimeInterval delay) {
    state[@"nextDetail"] = @(NSDate.date.timeIntervalSince1970 + delay);
}

static void ZSLRunSeed(NSDictionary *seed) {
    NSMutableDictionary *state = ZSLStateFor(seed);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if ([state[@"joined"] boolValue] || [state[@"expired"] boolValue]) return;
    if (now < [state[@"nextDetail"] doubleValue]) return;
    ZSLBusy = YES;
    ZSLScheduleDetail(state, 30); // 默认 30s 后再查，动作后改 5s
    ZSLRequest(seed, @"detail", nil, ^(NSDictionary *detail) {
        ZSLBusy = NO;
        if (!DKPrefBool(@"DYKillerLiveSuperLucky") || !ZSLHostCurrent()) return;
        if (!detail) { ZSLScheduleDetail(state, 10); return; }
        NSDictionary *plan = ZSLPlan(detail, seed);
        NSString *action = plan[@"action"];
        NSLog(@"[DYKiller LiveAssist] 超级福袋 %@ 计划=%@", seed[@"activityID"], action);
        if ([action isEqualToString:@"joined"]) { state[@"joined"] = @YES; return; }
        if ([action isEqualToString:@"expired"]) { state[@"expired"] = @YES; return; }
        if ([action isEqualToString:@"skip"]) return;
        NSString *attemptKey = plan[@"taskID"]
            ? [NSString stringWithFormat:@"%@:%@", action, plan[@"taskID"]] : action;
        NSMutableSet *attempts = state[@"attempts"];
        if ([attempts containsObject:attemptKey]) return; // 不重复执行
        [attempts addObject:attemptKey];
        ZSLScheduleDetail(state, 5);
        ZSLBusy = YES;
        void (^afterAction)(BOOL) = ^(BOOL ok) {
            ZSLBusy = NO;
            NSLog(@"[DYKiller LiveAssist] 超级福袋 %@ 动作 %@ %@", seed[@"activityID"], action,
                  ok ? @"已提交，待详情确认" : @"未成功，不重复尝试");
        };
        if ([action isEqualToString:@"shopFans"]) {
            ZSLRequest(seed, @"execute_task",
                @{@"task_id": plan[@"taskID"], @"task_type": @6},
                ^(NSDictionary *r) {
                    long long code = -1;
                    afterAction(r && ZSLInt(r[@"status_code"], &code) && code == 0);
                });
        } else if ([action isEqualToString:@"comment"]) {
            ZSLSendComment(plan[@"comment"], afterAction);
        } else if ([action isEqualToString:@"startWatch"] ||
                   [action isEqualToString:@"participate"]) {
            ZSLRequest(seed, @"participate",
                @{@"task_ids": plan[@"taskIDsCSV"] ?: @"",
                  @"has_participate": plan[@"hasParticipate"] ?: @NO},
                ^(NSDictionary *r) {
                    long long code = -1;
                    afterAction(r && ZSLInt(r[@"status_code"], &code) && code == 0);
                });
        } else if ([action isEqualToString:@"watch"]) {
            BOOL ok = ZSLWatchHandoff(seed, plan[@"taskID"], plan[@"taskActivityID"],
                                      plan[@"watchData"], [plan[@"watchRemaining"] doubleValue]);
            afterAction(ok);
            if (ok) ZSLScheduleDetail(state, MAX(5, [plan[@"watchRemaining"] doubleValue]));
        } else {
            ZSLBusy = NO;
        }
    });
}

#pragma mark - 团购福袋（单一免费评论条件，经官方页面）

static __weak id ZSLGroupFragment;
static NSMutableSet<NSString *> *ZSLGroupHandled;
static BOOL ZSLGroupOpened;

static NSString *ZSLGroupComment(id lottery) {
    id conditions = ZSLGet(lottery, @"conditionsArray");
    if (![conditions isKindOfClass:NSArray.class] || [conditions count] != 1) return nil;
    id c = [conditions firstObject];
    if (![ZSLGet(c, @"type") isEqual:@3]) return nil;
    NSString *text = ZSLStr(ZSLGet(c, @"content"));
    if (!text.length || text.length > 500) return nil;
    for (NSString *key in @[@"giftId", @"giftCount", @"needDiamondCount", @"minFansLevel"]) {
        id v = ZSLGet(c, key);
        if (![v isKindOfClass:NSNumber.class] || [v doubleValue] != 0) return nil;
    }
    for (NSString *key in @[@"description_p", @"remarks", @"giftName", @"bizInfo"]) {
        NSString *meta = [ZSLCompact(ZSLGet(c, key)) stringByReplacingOccurrencesOfString:
                          ZSLCompact(text) withString:@""];
        if (meta.length && ![meta isEqualToString:@"{}"] &&
            ZSLContainsAny(meta, @[@"购买", @"下单", @"支付", @"送礼", @"关注", @"粉丝",
                                   @"会员", @"消费", @"观看", @"订阅", @"等级", @"绑定",
                                   @"收藏", @"分享", @"入团", @"钻"]))
            return nil;
    }
    return text;
}

static BOOL ZSLIsGroupLottery(id lottery) {
    NSDictionary *extra = ZSLDict(ZSLJSON(ZSLGet(lottery, @"extra")));
    NSDictionary *coupon = ZSLDict(ZSLJSON(extra[@"ecommerce_coupon"]));
    id life = coupon[@"is_life_lottery"];
    return [life isEqual:@1] || [life isEqual:@"1"] || [life isEqual:@"true"];
}

static NSString *ZSLPageText(UIView *root) {
    if (!root) return @"";
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger budget = 512;
    while (stack.count && budget--) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        [stack addObjectsFromArray:v.subviews];
        if (v.hidden || v.alpha < 0.01) continue;
        NSString *t = nil;
        if ([v isKindOfClass:UILabel.class]) t = [(UILabel *)v text];
        else if ([v isKindOfClass:UIButton.class]) t = [(UIButton *)v currentTitle];
        else t = v.accessibilityLabel;
        if (!t.length) {
            id renderer = ZSLGet(v, @"textRenderer");
            t = ZSLStr(ZSLGet(renderer, @"attrStr") ?: ZSLGet(renderer, @"textStorage"));
        }
        if (t.length && t.length < 2048) [texts addObject:ZSLCompact(t)];
    }
    return [texts componentsJoinedByString:@""];
}

// 在官方团购页面找唯一「发送评论参与抽奖」类按钮（原生控件优先，Lynx 节点兜底）
static BOOL ZSLGroupClick(UIView *root) {
    NSSet *labels = [NSSet setWithArray:@[@"发送评论参与抽奖", @"发送评论", @"参与抽奖"]];
    NSMutableArray<UIControl *> *controls = [NSMutableArray array];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger budget = 800;
    while (stack.count && budget--) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (v.hidden) continue;
        [stack addObjectsFromArray:v.subviews];
        NSString *t = nil;
        if ([v isKindOfClass:UIButton.class]) t = ZSLCompact([(UIButton *)v currentTitle]);
        else if ([v isKindOfClass:UILabel.class]) t = ZSLCompact([(UILabel *)v text]);
        else t = ZSLCompact(v.accessibilityLabel);
        if (![labels containsObject:t]) continue;
        for (UIView *a = v; a && a != root; a = a.superview) {
            if (![a isKindOfClass:UIControl.class]) continue;
            UIControl *control = (UIControl *)a;
            if (control.enabled && control.userInteractionEnabled &&
                (control.allControlEvents & UIControlEventTouchUpInside) &&
                ![controls containsObject:control])
                [controls addObject:control];
            break;
        }
    }
    if (controls.count == 1) {
        [controls.firstObject sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    }
    return NO;
}

static void ZSLGroupTick(void) {
    id fragment = ZSLGroupFragment;
    if (!fragment || !ZSLHostCurrent()) return;
    id lottery = ZSLGet(ZSLGet(fragment, @"store"), @"currentLottery");
    if (!lottery || !ZSLIsGroupLottery(lottery)) return;
    NSString *lotteryID = ZSLID(ZSLGet(lottery, @"lotteryIdStr")) ?:
                          ZSLID(ZSLGet(lottery, @"lotteryId"));
    NSString *room = ZSLRoomID(lottery);
    if (!lotteryID || (room && ![room isEqualToString:ZSLRoom])) return;
    if (!ZSLGroupHandled) ZSLGroupHandled = [NSMutableSet set];
    if ([ZSLGroupHandled containsObject:lotteryID]) return;
    NSString *comment = ZSLGroupComment(lottery);
    if (!comment) {
        [ZSLGroupHandled addObject:lotteryID];
        NSLog(@"[DYKiller LiveAssist] 团购福袋 %@ 非单一免费评论条件，跳过", lotteryID);
        return;
    }
    if (ZSLCanCall(fragment, @"userHasParticipatedCurrentVote", "Bc", "") &&
        ((BOOL (*)(id, SEL))objc_msgSend)(fragment,
            NSSelectorFromString(@"userHasParticipatedCurrentVote"))) {
        [ZSLGroupHandled addObject:lotteryID];
        return;
    }
    id panel = ZSLGet(fragment, @"hybridLotteryPanel");
    UIView *page = [panel isKindOfClass:UIView.class] ? panel
        : ZSLGet(panel, @"kitView") ?: ZSLGet(panel, @"viewIfLoaded");
    if (![page isKindOfClass:UIView.class] || !page.window) {
        if (!ZSLGroupOpened && ZSLCanCall(fragment, @"lotteryItemClick", "v", "")) {
            ZSLGroupOpened = YES;
            @try {
                ((void (*)(id, SEL))objc_msgSend)(fragment,
                    NSSelectorFromString(@"lotteryItemClick"));
            } @catch (__unused NSException *e) {}
        }
        return;
    }
    NSString *text = ZSLPageText(page);
    if ([text containsString:@"参与成功等待开奖"]) {
        [ZSLGroupHandled addObject:lotteryID];
        return;
    }
    if ([text containsString:ZSLCompact(comment)] &&
        [text containsString:@"参与任务"] &&
        [text containsString:@"发送评论参与抽奖"] &&
        !ZSLPaidText(text)) {
        if (ZSLGroupClick(page)) {
            [ZSLGroupHandled addObject:lotteryID];
            NSLog(@"[DYKiller LiveAssist] 团购福袋 %@ 已点击发送评论参与", lotteryID);
        }
    }
}

#pragma mark - Tick 与 Hooks

static void ZSLInstall(void);
static void ZSLTick(void) {
    ZSLInstall(); // 已有 2 秒 tick 顺带幂等补装（类懒加载时不用等 bundle/前台事件）
    if (!DKPrefBool(@"DYKillerLiveSuperLucky") || ZSLBusy || !ZSLHostCurrent()) return;
    ZSLGroupTick(); // 团购页面本身可能是 presented，先处理
    if (ZSLHost.presentedViewController) return; // 有弹窗/面板时不打扰电商流程
    for (NSDictionary *seed in ZSLDiscoverSeeds()) {
        ZSLRunSeed(seed);
        if (ZSLBusy) break; // 一次只跑一场
    }
}

static IMP ZSLOOrigViewDidAppear, ZSLOOrigRoomActive, ZSLOOrigRoomResign,
           ZSLOOrigLeave, ZSLOOrigSetPanel, ZSLOOrigSetStore;

static void ZSLHookViewDidAppear(id self, SEL cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))ZSLOOrigViewDidAppear)(self, cmd, animated);
    ZSLHost = self;
    NSString *room = ZSLRoomID(self);
    if (room) ZSLRoom = room;
    ZSLGroupOpened = NO;
}
static void ZSLHookRoomActive(id self, SEL cmd, id room) {
    ((void (*)(id, SEL, id))ZSLOOrigRoomActive)(self, cmd, room);
    ZSLHost = self;
    NSString *roomID = ZSLRoomID(room) ?: ZSLRoomID(self);
    if (roomID) ZSLRoom = roomID;
}
static void ZSLHookRoomResign(id self, SEL cmd, id room) {
    ((void (*)(id, SEL, id))ZSLOOrigRoomResign)(self, cmd, room);
}
static void ZSLHookLeave(id self, SEL cmd) {
    ZSLRoom = nil;
    ZSLGroupOpened = NO;
    ((void (*)(id, SEL))ZSLOOrigLeave)(self, cmd);
}
static void ZSLHookSetPanel(id self, SEL cmd, id panel) {
    ((void (*)(id, SEL, id))ZSLOOrigSetPanel)(self, cmd, panel);
    ZSLGroupFragment = self;
}
static void ZSLHookSetStore(id self, SEL cmd, id store) {
    ((void (*)(id, SEL, id))ZSLOOrigSetStore)(self, cmd, store);
    ZSLGroupFragment = self;
}

static void ZSLInstall(void) {
    // 带签名校验安装（编码按各 hook 函数现有假设写：对象参 @、BOOL 参 B）；
    // 类未加载静默等重试，签名不符记日志跳过、不回落类方法。
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", @selector(viewDidAppear:),
                         (IMP)ZSLHookViewDidAppear, &ZSLOOrigViewDidAppear, "v@:B");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"roomDidBecomeActive:"),
                         (IMP)ZSLHookRoomActive, &ZSLOOrigRoomActive, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"roomWillResignActive:"),
                         (IMP)ZSLHookRoomResign, &ZSLOOrigRoomResign, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"onStartLeaveRoomAnimation"),
                         (IMP)ZSLHookLeave, &ZSLOOrigLeave, "v@:");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"setHybridLotteryPanel:"),
                         (IMP)ZSLHookSetPanel, &ZSLOOrigSetPanel, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"setStore:"),
                         (IMP)ZSLHookSetStore, &ZSLOOrigSetStore, "v@:@");
}

__attribute__((constructor)) static void DKSuperLuckyInit(void) {
    for (NSNumber *delay in @[@0.5, @2, @5])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                       (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ ZSLInstall(); });
    // 类懒加载时靠新 bundle 加载/App 回前台幂等补装（另有 2 秒 tick 补装兜底）。
    DKLARetryInstallOnLoad(^{ ZSLInstall(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        static NSTimer *timer;
        timer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES
                                                  block:^(NSTimer *t) { ZSLTick(); }];
    });
}
