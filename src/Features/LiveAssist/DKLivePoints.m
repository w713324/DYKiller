// DKLivePoints.m — 直播自动领奖/领积分（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:21:22
// 接口借鉴社区同类插件（MIT）的领积分模块：
// quiz/box 的 enter/refresh/click 接口、三条原生请求通道、账本防重复思路；
// 本文件为独立重写，未复制其代码。
// 开关：DYKillerLivePoints（默认关）。进直播间后每分钟静默检查一轮：
// enter -> refresh -> 对可领档逐个 click -> refresh 核对；当日全领完后停检。
// click 前先写账本 reserve 防重复提交；单请求只走一条通道，失败靠 refresh 对账，
// 不多通道重试 click，避免重复领取。取不到账号（游客/未登录）时不运行。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 小工具（本文件私有）

static id ZLPGet(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    if ([obj isKindOfClass:NSDictionary.class]) {
        id v = [(NSDictionary *)obj objectForKey:key];
        return v == NSNull.null ? nil : v;
    }
    @try {
        id v = [obj valueForKey:key];
        return v == NSNull.null ? nil : v;
    } @catch (__unused NSException *e) { return nil; }
}

static NSString *ZLPText(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v stringValue];
    return @"";
}

static NSNumber *ZLPNumber(id v) {
    if (![v isKindOfClass:NSNumber.class] && ![v isKindOfClass:NSString.class]) return nil;
    if ([v isKindOfClass:[@YES class]]) return nil;
    NSString *s = ZLPText(v);
    if (!s.length || s.length > 19) return nil;
    unsigned long long n = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
        if (n > (ULLONG_MAX - (c - '0')) / 10) return nil;
        n = n * 10 + (c - '0');
    }
    return @(n);
}

static NSString *ZLPIdentifier(id v) {
    NSNumber *n = ZLPNumber(v);
    return n && n.unsignedLongLongValue ? n.stringValue : nil;
}

static NSString *ZLPDay(NSDate *date) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    f.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
    f.dateFormat = @"yyyy-MM-dd";
    return [f stringFromDate:date];
}

static NSString *ZLPRoomResolve(id obj, NSUInteger depth, NSHashTable *seen, NSUInteger *budget) {
    if (!obj || depth > 5 || !*budget || [seen containsObject:obj]) return nil;
    (*budget)--; [seen addObject:obj];
    // 只接受明确的 room 字段：裸数字/字符串、通用 id/idStr/identifier 都不采信
    // （那可能是用户/活动 id，误当 room 会串房领积分）。
    NSString *n = nil;
    for (NSString *key in @[@"roomID", @"roomIdStr", @"roomId", @"room_id_str", @"room_id"]) {
        n = ZLPIdentifier(ZLPGet(obj, key));
        if (n) return n;
    }
    for (NSString *key in @[@"roomModel", @"roomGuarder", @"room", @"currentRoom", @"roomConfig",
                            @"enterProcess", @"rawRoom", @"rawHTSLiveRoomModel", @"liveRoom",
                            @"roomAisle", @"originRoom"]) {
        id child = ZLPGet(obj, key);
        if (child && child != obj && (n = ZLPRoomResolve(child, depth + 1, seen, budget))) return n;
    }
    return nil;
}

static NSString *ZLPRoomID(id obj) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSUInteger budget = 64;
    return ZLPRoomResolve(obj, 0, seen, &budget);
}

static NSString *ZLPCurrentAccount(void) {
    Class cls = NSClassFromString(@"AWEUserService");
    if (!cls || ![cls respondsToSelector:NSSelectorFromString(@"sharedService")]) return nil;
    @try {
        id service = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"sharedService"));
        for (NSString *sel in @[@"currentLoginUser", @"currentUser"]) {
            id user = ZLPGet(service, sel);
            for (NSString *k in @[@"userID", @"userId", @"uid", @"id_str", @"idStr"]) {
                NSString *uid = ZLPIdentifier(ZLPGet(user, k));
                if (uid) return uid;
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

#pragma mark - 响应解析

static NSDictionary *ZLPNormalize(id response) {
    if ([response isKindOfClass:NSData.class]) {
        if ([(NSData *)response length] > 2 * 1024 * 1024) return nil;
        response = [NSJSONSerialization JSONObjectWithData:response options:0 error:NULL];
    } else if ([response isKindOfClass:NSString.class]) {
        if ([(NSString *)response length] > 2 * 1024 * 1024) return nil;
        response = [NSJSONSerialization JSONObjectWithData:
            [(NSString *)response dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    }
    if ([response isKindOfClass:NSArray.class]) {
        if ([(NSArray *)response count] != 1) return nil;
        response = [(NSArray *)response firstObject];
    }
    return [response isKindOfClass:NSDictionary.class] ? response : nil;
}

static NSDictionary *ZLPBody(id response) {
    NSDictionary *dict = ZLPNormalize(response);
    if (!dict || ![ZLPNumber(dict[@"status_code"]) isEqual:@0]) return nil;
    return [dict[@"data"] isKindOfClass:NSDictionary.class] ? dict[@"data"] : nil;
}

// 返回 {ready:[box...], states:{box:status}, done:BOOL, total?:NSNumber}，格式不对返回 nil。
// status 2=可领取 3=已领取；8 档全 3 才算当日完成；出现 box 0 时须齐 0-7。
static NSDictionary *ZLPParse(id response) {
    NSDictionary *data = ZLPBody(response);
    id raw = data[@"boxs"];
    if (![raw isKindOfClass:NSArray.class] || ![raw count] || [raw count] > 64) return nil;
    NSMutableArray *ready = [NSMutableArray new];
    NSMutableDictionary *states = [NSMutableDictionary new];
    BOOL done = [raw count] == 8;
    for (id row in raw) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        NSNumber *box = ZLPNumber(row[@"box_id"]), *status = ZLPNumber(row[@"status"]);
        // 箱子 ID 严格 0-7：越界说明响应结构已变/串数据，整轮不采信
        if (!box || !status || box.longLongValue < 0 || box.longLongValue > 7 ||
            states[box.stringValue]) return nil;
        states[box.stringValue] = status;
        if (status.longLongValue == 2) [ready addObject:box.stringValue];
        if (status.longLongValue != 3) done = NO;
    }
    if (states[@"0"]) {
        if ([raw count] != 8) return nil;
        for (NSUInteger i = 1; i < 8; i++)
            if (!states[@(i).stringValue]) return nil;
    }
    NSMutableDictionary *state = [@{@"ready": ready, @"states": states, @"done": @(done)} mutableCopy];
    if (data[@"total_score"]) {
        NSNumber *total = ZLPNumber(data[@"total_score"]);
        if (total) state[@"total"] = total;
        else if (!done) return nil;
    }
    return state;
}

static NSNumber *ZLPReceipt(id response, NSString *box) {
    NSDictionary *state = ZLPParse(response);
    NSNumber *score = ZLPNumber(ZLPBody(response)[@"score"]);
    if (!score || score.longLongValue > 1000000 ||
        [state[@"states"][box] integerValue] != 3) return nil;
    return score;
}

#pragma mark - 原生请求通道（单请求只走一条，签名逐个校验）

typedef void (^ZLPReply)(NSDictionary *body, NSError *error);

static NSError *ZLPError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"DYKiller.LivePoints" code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

static BOOL ZLPHasMethod(id target, NSString *name, const char *ret, const char *args) {
    if (!target) return NO;
    SEL sel = NSSelectorFromString(name);
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != strlen(args) + 2) return NO;
    if (!strchr(ret, sig.methodReturnType[0])) return NO;
    for (NSUInteger i = 0; i < strlen(args); i++) {
        const char *type = [sig getArgumentTypeAtIndex:i + 2];
        while (*type && strchr("rnNoORV", *type)) type++;
        if (*type != args[i]) return NO;
    }
    return YES;
}

static BOOL ZLPSetField(id obj, NSString *key, id value) {
    if (!obj || !value) return NO;
    @try {
        [obj setValue:value forKey:key];
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}

// 通道 1：TTNetworkManagerChromium requestForJSONWithResponse:params:method:needCommonParams:callback:
static BOOL ZLPStartChromium(NSString *url, NSDictionary *params, ZLPReply reply) {
    Class cls = NSClassFromString(@"TTNetworkManagerChromium");
    if (!ZLPHasMethod(cls, @"shareInstance", "@", "")) return NO;
    id service = nil;
    @try {
        service = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"shareInstance"));
    } @catch (__unused NSException *e) { return NO; }
    NSString *name = @"requestForJSONWithResponse:params:method:needCommonParams:callback:";
    if (!service || (!ZLPHasMethod(service, name, "@", "@@@B@") &&
                     !ZLPHasMethod(service, name, "@", "@@@C@"))) return NO;
    NSMethodSignature *sig = [service methodSignatureForSelector:NSSelectorFromString(name)];
    if (strcmp([sig getArgumentTypeAtIndex:6], "@?") != 0) return NO;
    __block BOOL finished = NO;
    void (^callback)(id, id, id) = ^(id error, id second, id third) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            NSDictionary *body = nil;
            NSNumber *status = nil;
            for (id obj in @[second ?: NSNull.null, third ?: NSNull.null]) {
                if ([obj isKindOfClass:NSDictionary.class]) body = obj;
                else if ([obj isKindOfClass:NSHTTPURLResponse.class] ||
                         [obj isKindOfClass:NSClassFromString(@"TTHttpResponse")])
                    status = ZLPNumber(ZLPGet(obj, @"statusCode"));
                else if (!body) body = ZLPNormalize(obj);
            }
            if (error || !body || !status ||
                status.integerValue < 200 || status.integerValue >= 300) {
                reply(nil, ZLPError(502, @"未取得有效的积分 HTTP 回执"));
                return;
            }
            reply(body, nil);
        });
    };
    @try {
        ((id (*)(id, SEL, id, id, id, BOOL, id))objc_msgSend)(
            service, NSSelectorFromString(name), url, params, @"GET", YES, callback);
    } @catch (__unused NSException *e) {
        if (!finished) { finished = YES; reply(nil, ZLPError(503, @"积分请求入口异常")); }
    }
    return YES;
}

// 通道 2：AWENetworkService getWithURLString:params:needCommonParams:completion:
static BOOL ZLPStartAWE(NSString *url, NSDictionary *params, ZLPReply reply) {
    Class cls = NSClassFromString(@"AWENetworkService");
    NSString *name = @"getWithURLString:params:needCommonParams:completion:";
    if (!ZLPHasMethod(cls, name, "@", "@@B@") && !ZLPHasMethod(cls, name, "@", "@@C@")) return NO;
    NSMethodSignature *sig = [cls methodSignatureForSelector:NSSelectorFromString(name)];
    if (strcmp([sig getArgumentTypeAtIndex:5], "@?") != 0) return NO;
    __block BOOL finished = NO;
    void (^callback)(id, id) = ^(id first, id second) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            NSError *error = [first isKindOfClass:NSError.class] ? first
                : ([second isKindOfClass:NSError.class] ? second : nil);
            NSDictionary *body = ZLPNormalize(first) ?: ZLPNormalize(second);
            if (error || !body[@"status_code"]) {
                reply(nil, error ?: ZLPError(502, @"积分请求缺少业务回执"));
                return;
            }
            reply(body, nil);
        });
    };
    NSMutableDictionary *p = [params mutableCopy] ?: [NSMutableDictionary new];
    p[@"request_tag_from"] = @"lynx";
    @try {
        ((id (*)(id, SEL, id, id, BOOL, id))objc_msgSend)(
            cls, NSSelectorFromString(name), url, p, YES, callback);
    } @catch (__unused NSException *e) {
        if (!finished) { finished = YES; reply(nil, ZLPError(503, @"积分请求入口异常")); }
    }
    return YES;
}

// 通道 3：IESLiveRequestBridgeMethodImpl callWithParamModel:completionHandler:
static BOOL ZLPStartBridge(NSString *url, NSDictionary *params, ZLPReply reply) {
    Class bridgeCls = NSClassFromString(@"IESLiveRequestBridgeMethodImpl");
    Class modelCls = NSClassFromString(@"IESLiveRequestParamModel");
    if (!bridgeCls || !modelCls) return NO;
    id bridge = [bridgeCls new];
    id model = [modelCls new];
    NSString *name = @"callWithParamModel:completionHandler:";
    if (!bridge || !model || !ZLPHasMethod(bridge, name, "v", "@@")) return NO;
    NSMethodSignature *sig = [bridge methodSignatureForSelector:NSSelectorFromString(name)];
    const char *completionType = sig.numberOfArguments > 3 ? [sig getArgumentTypeAtIndex:3] : "";
    if (sig.numberOfArguments != 4 || completionType[0] != '@' || completionType[1] != '?') return NO;
    BOOL configured = ZLPSetField(model, @"url", url) &&
                      ZLPSetField(model, @"method", @"GET") &&
                      ZLPSetField(model, @"params", params) &&
                      ZLPSetField(model, @"responseType", @"json") &&
                      ZLPSetField(model, @"needCommonParams", @YES);
    if (!configured) return NO;
    __block BOOL finished = NO;
    // bridge/model 需活到回调：静态集合暂存，回调/超时/异常后移除（避免互持成环泄漏）。
    // 集合可能被调用线程与主队列同时访问，一律 @synchronized 保护。
    static NSMutableSet *inflight;
    static dispatch_once_t inflightOnce;
    dispatch_once(&inflightOnce, ^{ inflight = [NSMutableSet new]; });
    NSArray *keepAlive = @[bridge, model];
    @synchronized (inflight) { [inflight addObject:keepAlive]; }
    void (^callback)(id) = ^(id result) {
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized (inflight) { [inflight removeObject:keepAlive]; }
            if (finished) return;
            finished = YES;
            NSNumber *client = ZLPNumber(ZLPGet(result, @"clientCode"));
            NSNumber *http = ZLPNumber(ZLPGet(result, @"httpCode"));
            NSDictionary *body = ZLPNormalize(ZLPGet(result, @"response"));
            if (!client || client.integerValue != 0 || !http ||
                http.integerValue < 200 || http.integerValue >= 300 || !body) {
                reply(nil, ZLPError(502, @"直播业务请求未成功"));
                return;
            }
            reply(body, nil);
        });
    };
    @try {
        ((void (*)(id, SEL, id, id))objc_msgSend)(bridge, NSSelectorFromString(name), model, callback);
    } @catch (__unused NSException *e) {
        @synchronized (inflight) { [inflight removeObject:keepAlive]; }
        if (!finished) { finished = YES; reply(nil, ZLPError(503, @"直播请求适配异常")); }
        return YES;
    }
    // 超时兜底：回调永不回来时移除 inflight 并以失败收尾，不永久占用/泄漏
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @synchronized (inflight) { [inflight removeObject:keepAlive]; }
        if (finished) return;
        finished = YES;
        reply(nil, ZLPError(504, @"直播请求超时"));
    });
    return YES;
}

// 只允许 quiz/box 四个 GET 接口；按 1->2->3 选第一条可用通道发一次。
static void ZLPRequest(NSString *operation, NSDictionary *params, ZLPReply reply) {
    if (![@[@"enter", @"refresh", @"status", @"click"] containsObject:operation]) {
        reply(nil, ZLPError(400, @"积分请求不在已核对的业务范围内"));
        return;
    }
    NSString *url = [@"https://webcast.amemv.com/webcast/quiz/box/"
                     stringByAppendingString:operation];
    if (ZLPStartChromium(url, params, reply)) return;
    if (ZLPStartAWE(url, params, reply)) return;
    if (ZLPStartBridge(url, params, reply)) return;
    reply(nil, ZLPError(503, @"直播请求入口不可用"));
}

#pragma mark - Runner

static NSString *const ZLPLedgerKey = @"zdy.livePoints.ledger";
static const NSTimeInterval ZLPInterval = 60;      // 轮次间隔（秒）
static const NSUInteger ZLPMaxAttempts = 64;

@interface DKLivePointsRunner : NSObject
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, copy) NSString *room;
@property(nonatomic, copy) NSString *account;
@property(nonatomic, copy) NSString *day;
@property(nonatomic, copy) NSString *scope;
@property(nonatomic, copy) NSString *initializedScope;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) BOOL busy;
@property(nonatomic) NSUInteger epoch;
@property(nonatomic) NSUInteger failures;
@property(nonatomic, strong) NSDate *retryAfter;
@property(nonatomic, strong) NSDate *roundEndedAt;
@property(nonatomic, strong) NSDate *requestDeadline;
@property(nonatomic, copy) NSNumber *lastTotal;
@property(nonatomic) long long gained;
@property(nonatomic, strong) NSMutableSet *deferredBoxes;
+ (instancetype)shared;
- (void)bindHost:(UIViewController *)host room:(NSString *)room;
- (void)unbindHost:(UIViewController *)host;
@end

@implementation DKLivePointsRunner

+ (instancetype)shared {
    static DKLivePointsRunner *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [DKLivePointsRunner new]; });
    return r;
}

- (NSUserDefaults *)defaults {
    return [[NSUserDefaults alloc] initWithSuiteName:@"com.dykiller.liveassist"];
}

- (BOOL)current {
    if (!DKPrefBool(@"DYKillerLivePoints")) return NO;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    UIViewController *host = self.host;
    if (!host || !self.room.length || !host.viewIfLoaded.window) return NO;
    if (host.presentedViewController) return NO;
    NSString *account = ZLPCurrentAccount();
    if (!account.length || ![account isEqual:self.account]) return NO;
    // 房间解析失败即暂停，绝不沿用旧 room 继续发请求（可能已串房）
    NSString *room = ZLPRoomID(host);
    if (!room.length || ![room isEqual:self.room]) return NO;
    return YES;
}

- (void)bindHost:(UIViewController *)host room:(NSString *)room {
    if (!host || !room.length) return;
    NSString *account = ZLPCurrentAccount();
    if (self.host == host && [self.room isEqual:room] && [self.account isEqual:account]) {
        if (!self.busy && !self.timer) [self tick];
        return;
    }
    [self stop];
    self.host = host;
    self.room = room;
    self.account = account;
    self.roundEndedAt = nil;
    self.deferredBoxes = [NSMutableSet new];
    [self tick];
}

- (void)unbindHost:(UIViewController *)host {
    if (self.host != host) return;
    [self stop];
    self.host = nil;
    self.room = nil;
    self.roundEndedAt = nil;
}

- (void)stop {
    self.epoch++;
    [self.timer invalidate];
    self.timer = nil;
    self.busy = NO;
    self.gained = 0;
}

- (void)schedule:(NSTimeInterval)delay {
    [self.timer invalidate];
    self.timer = nil;
    if (!DKPrefBool(@"DYKillerLivePoints") || !self.host) return;
    __weak typeof(self) weak = self;
    self.timer = [NSTimer timerWithTimeInterval:MAX(2, delay) repeats:NO
                                          block:^(__unused NSTimer *t) {
        weak.timer = nil;
        [weak tick];
    }];
    self.timer.tolerance = 1;
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
}

- (void)toast:(NSString *)text {
    UIView *root = self.host.viewIfLoaded;
    if (!root.window || !text.length) return;
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.7];
    label.textAlignment = NSTextAlignmentCenter;
    label.clipsToBounds = YES;
    label.layer.cornerRadius = 18;
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    // 宽度 clamp：窄屏/小窗时不越界、不负宽，x 也不为负
    CGFloat rootWidth = root.bounds.size.width;
    CGFloat maxLabelWidth = MAX(0, rootWidth - 32);
    CGSize size = [label sizeThatFits:CGSizeMake(MAX(0, maxLabelWidth - 32), 36)];
    CGFloat labelWidth = MIN(maxLabelWidth, MAX(0, size.width) + 32);
    CGFloat labelX = MAX(0, (rootWidth - labelWidth) / 2);
    CGFloat labelY = MIN(MAX(0, root.bounds.size.height * 0.18),
                         MAX(0, root.bounds.size.height - 36));
    label.frame = CGRectMake(labelX, labelY, labelWidth, 36);
    label.alpha = 0;
    [root addSubview:label];
    [UIView animateWithDuration:0.25 animations:^{ label.alpha = 1; } completion:^(__unused BOOL f) {
        [UIView animateWithDuration:0.4 delay:1.8 options:0
                         animations:^{ label.alpha = 0; }
                         completion:^(__unused BOOL f2) { [label removeFromSuperview]; }];
    }];
}

- (void)finishBatch {
    if (self.gained > 0) {
        [self toast:[NSString stringWithFormat:@"本次自动领取 %lld 积分", self.gained]];
        self.gained = 0;
    }
}

#pragma mark 账本

- (NSDictionary *)ledger {
    NSDictionary *d = [[self defaults] dictionaryForKey:ZLPLedgerKey];
    return [d isKindOfClass:NSDictionary.class] ? d : nil;
}

- (NSMutableDictionary *)editableLedger {
    NSDictionary *ledger = [self ledger];
    return [self.day isEqual:ledger[@"day"]] ? [ledger mutableCopy]
                                             : [@{@"day": self.day ?: @""} mutableCopy];
}

- (NSArray *)boxesForKey:(NSString *)key {
    NSDictionary *ledger = [self ledger];
    id byAccount = ledger[key];
    if (![self.day isEqual:ledger[@"day"]] ||
        ![byAccount isKindOfClass:NSDictionary.class] || !self.account.length) return @[];
    id boxes = byAccount[self.account];
    return [boxes isKindOfClass:NSArray.class] ? boxes : @[];
}

- (BOOL)completedForDay {
    NSDictionary *ledger = [self ledger];
    id accounts = ledger[@"accounts"];
    return [self.day isEqual:ledger[@"day"]] &&
           [accounts isKindOfClass:NSArray.class] && [accounts containsObject:self.account];
}

- (BOOL)reserveBox:(NSString *)box {
    NSArray *submitted = [self boxesForKey:@"submitted"];
    if (submitted.count >= ZLPMaxAttempts || [submitted containsObject:box]) return NO;
    NSMutableDictionary *ledger = [self editableLedger];
    NSMutableDictionary *byAccount = [ledger[@"submitted"] isKindOfClass:NSDictionary.class]
        ? [ledger[@"submitted"] mutableCopy] : [NSMutableDictionary new];
    byAccount[self.account] = [submitted arrayByAddingObject:box];
    ledger[@"submitted"] = byAccount;
    NSUserDefaults *defaults = [self defaults];
    [defaults setObject:ledger forKey:ZLPLedgerKey];
    // 预留记录必须落盘才算 reserve 成功：进程被杀/崩溃后重启也不能重复 click 同一档
    return [defaults synchronize];
}

// refresh 对账：status==3 移入 confirmed；仍为 2 的已提交档在 allowRetry 时放行重试。
- (void)reconcile:(NSDictionary *)state allowRetry:(BOOL)allowRetry {
    NSMutableArray *remaining = [[self boxesForKey:@"submitted"] mutableCopy];
    NSMutableSet *confirmed = [NSMutableSet setWithArray:[self boxesForKey:@"confirmed"]];
    for (NSString *box in state[@"states"])
        if ([state[@"states"][box] integerValue] == 3) [confirmed addObject:box];
    for (NSString *box in [remaining copy]) {
        if ([confirmed containsObject:box]) [remaining removeObject:box];
        else if (allowRetry && [state[@"states"][box] integerValue] == 2)
            [remaining removeObject:box];
    }
    NSMutableDictionary *ledger = [self editableLedger];
    NSMutableDictionary *confirmedBy = [ledger[@"confirmed"] isKindOfClass:NSDictionary.class]
        ? [ledger[@"confirmed"] mutableCopy] : [NSMutableDictionary new];
    confirmedBy[self.account] = confirmed.allObjects;
    ledger[@"confirmed"] = confirmedBy;
    NSMutableDictionary *submittedBy = [ledger[@"submitted"] isKindOfClass:NSDictionary.class]
        ? [ledger[@"submitted"] mutableCopy] : [NSMutableDictionary new];
    submittedBy[self.account] = remaining;
    ledger[@"submitted"] = submittedBy;
    [[self defaults] setObject:ledger forKey:ZLPLedgerKey];
}

- (void)finishDay {
    if (![self completedForDay]) {
        NSMutableDictionary *ledger = [self editableLedger];
        NSArray *accounts = [ledger[@"accounts"] isKindOfClass:NSArray.class]
            ? ledger[@"accounts"] : @[];
        if (![accounts containsObject:self.account])
            ledger[@"accounts"] = [accounts arrayByAddingObject:self.account];
        [[self defaults] setObject:ledger forKey:ZLPLedgerKey];
    }
    [self.timer invalidate];
    self.timer = nil;
    self.roundEndedAt = nil;
    [self finishBatch];
}

#pragma mark 主流程

- (void)failed {
    self.failures = MIN(self.failures + 1, 4);
    NSTimeInterval delay = MIN(900, 60 * (1 << self.failures));
    delay = MAX(delay, ZLPInterval);
    self.retryAfter = [NSDate.date dateByAddingTimeInterval:delay];
    [self finishBatch];
    [self schedule:delay];
}

- (void)consume:(NSDictionary *)state {
    self.lastTotal = state[@"total"];
    self.failures = 0;
    self.retryAfter = nil;
    if ([state[@"done"] boolValue]) { [self finishDay]; return; }
    NSArray *submitted = [self boxesForKey:@"submitted"];
    NSArray *confirmed = [self boxesForKey:@"confirmed"];
    for (NSString *box in state[@"ready"]) {
        if ([confirmed containsObject:box]) continue;
        if ([submitted containsObject:box] || [self.deferredBoxes containsObject:box]) continue;
        if (submitted.count >= ZLPMaxAttempts) break;
        [self request:@"click" box:box];
        return;
    }
    self.roundEndedAt = NSDate.date;
    [self finishBatch];
    [self schedule:ZLPInterval];
}

- (void)request:(NSString *)operation box:(NSString *)box {
    if (![self current] || self.busy) return;
    if (![self.day isEqual:ZLPDay(NSDate.date)]) { [self tick]; return; }
    // click 前先 reserve 写账本，防重复提交
    if (box && ![self reserveBox:box]) {
        [self.deferredBoxes addObject:box];
        self.roundEndedAt = NSDate.date;
        [self schedule:ZLPInterval];
        return;
    }
    self.busy = YES;
    self.requestDeadline = [NSDate.date dateByAddingTimeInterval:60];
    NSUInteger epoch = self.epoch;
    NSString *scope = self.scope;
    NSString *day = self.day;
    if ([operation isEqual:@"enter"]) self.initializedScope = scope;
    NSMutableDictionary *params = [@{@"room_id": self.room} mutableCopy];
    if (box) params[@"box_id"] = @([box longLongValue]);
    [self schedule:60];  // 超时兜底 tick
    __weak typeof(self) weak = self;
    ZLPRequest(operation, params, ^(NSDictionary *body, NSError *error) {
        DKLivePointsRunner *runner = weak;
        if (!runner || epoch != runner.epoch || !runner.busy ||
            ![scope isEqual:runner.scope]) return;
        runner.busy = NO;
        if (![runner current]) return;
        if (![day isEqual:ZLPDay(NSDate.date)]) { [runner tick]; return; }
        if ([operation isEqual:@"enter"]) {
            NSDictionary *entered = error ? nil : ZLPParse(body);
            if (entered) {
                runner.lastTotal = entered[@"total"];
                [runner reconcile:entered allowRetry:NO];
                if ([entered[@"done"] boolValue]) { [runner finishDay]; return; }
            }
            [runner request:@"refresh" box:nil];
            return;
        }
        NSDictionary *state = error ? nil : ZLPParse(body);
        if (box) {
            NSNumber *score = state ? ZLPReceipt(body, box) : nil;
            NSNumber *total = state[@"total"];
            BOOL mismatch = score && ((total && total.longLongValue < score.longLongValue) ||
                (runner.lastTotal && (!total ||
                    total.longLongValue - runner.lastTotal.longLongValue != score.longLongValue)));
            if (score && !mismatch) runner.gained += score.longLongValue;
            if (state) {
                runner.lastTotal = total;
                [runner reconcile:state allowRetry:NO];
            }
            [runner.deferredBoxes addObject:box];
            [runner request:@"refresh" box:nil];
            return;
        }
        if (!state) { [runner failed]; return; }
        [runner reconcile:state allowRetry:YES];
        [runner consume:state];
    });
}

- (void)tick {
    if (!DKPrefBool(@"DYKillerLivePoints") || !self.host) return;
    if (![self current]) {
        if (self.busy) [self stop];
        [self schedule:5];
        return;
    }
    NSString *day = ZLPDay(NSDate.date);
    if (self.day && ![day isEqual:self.day]) {
        [self stop];
        self.roundEndedAt = nil;
        self.deferredBoxes = [NSMutableSet new];
        self.initializedScope = nil;
    }
    self.day = day;
    // 系统日期回退时暂停
    id savedDay = [self ledger][@"day"];
    if ([savedDay isKindOfClass:NSString.class] &&
        [day compare:savedDay] == NSOrderedAscending) {
        [self schedule:60];
        return;
    }
    NSString *scope = [NSString stringWithFormat:@"%@/%@/%@", self.account, day, self.room];
    if (![scope isEqual:self.scope]) {
        self.scope = scope;
        self.roundEndedAt = nil;
        self.deferredBoxes = [NSMutableSet new];
    }
    if ([self completedForDay]) { [self finishDay]; return; }
    if (self.busy) {
        NSTimeInterval remaining = [self.requestDeadline timeIntervalSinceDate:NSDate.date];
        if (remaining > 0) { [self schedule:remaining]; return; }
        // 请求超时：作废在途回调，下一轮 refresh 对账
        self.epoch++;
        self.busy = NO;
        [self failed];
        return;
    }
    if (self.retryAfter && self.retryAfter.timeIntervalSinceNow > 0) {
        [self schedule:self.retryAfter.timeIntervalSinceNow];
        return;
    }
    if (self.roundEndedAt) {
        NSTimeInterval wait = ZLPInterval - [NSDate.date timeIntervalSinceDate:self.roundEndedAt];
        if (wait > 0) { [self schedule:wait]; return; }
        self.roundEndedAt = nil;
        [self.deferredBoxes removeAllObjects];
    }
    NSString *operation = ![self.initializedScope isEqual:self.scope] ? @"enter" : @"refresh";
    [self request:operation box:nil];
}

@end

#pragma mark - Hook 安装

static IMP ZLPOrigViewDidAppear, ZLPOrigViewDidDisappear, ZLPOrigDidEnterRoom, ZLPOrigRoomDidBecomeActive;

static void ZLPViewDidAppear(id self_, SEL _cmd, BOOL animated) {
    if (ZLPOrigViewDidAppear) ((void (*)(id, SEL, BOOL))ZLPOrigViewDidAppear)(self_, _cmd, animated);
    NSString *room = ZLPRoomID(self_);
    // 解析失败暂停旧绑定，不沿用旧 room
    if (room.length) [[DKLivePointsRunner shared] bindHost:self_ room:room];
    else [[DKLivePointsRunner shared] unbindHost:self_];
}
static void ZLPViewDidDisappear(id self_, SEL _cmd, BOOL animated) {
    if (ZLPOrigViewDidDisappear) ((void (*)(id, SEL, BOOL))ZLPOrigViewDidDisappear)(self_, _cmd, animated);
    [[DKLivePointsRunner shared] unbindHost:self_];
}
static void ZLPDidEnterRoom(id self_, SEL _cmd, id room) {
    if (ZLPOrigDidEnterRoom) ((void (*)(id, SEL, id))ZLPOrigDidEnterRoom)(self_, _cmd, room);
    // 只认 room 参数的明确 room 字段，解析失败暂停旧绑定，不回落 host 旧 room
    NSString *roomID = ZLPRoomID(room);
    if (roomID.length) [[DKLivePointsRunner shared] bindHost:self_ room:roomID];
    else [[DKLivePointsRunner shared] unbindHost:self_];
}
static void ZLPRoomDidBecomeActive(id self_, SEL _cmd, id room) {
    if (ZLPOrigRoomDidBecomeActive) ((void (*)(id, SEL, id))ZLPOrigRoomDidBecomeActive)(self_, _cmd, room);
    NSString *roomID = ZLPRoomID(room);
    if (roomID.length) [[DKLivePointsRunner shared] bindHost:self_ room:roomID];
    else [[DKLivePointsRunner shared] unbindHost:self_];
}

static void ZLPInstall(void) {
    // 带签名校验安装（编码按各 hook 函数现有假设写：对象参 @、BOOL 参 B）；
    // 类未加载静默等重试，签名不符记日志跳过、不回落类方法。
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"viewDidAppear:"),
                         (IMP)ZLPViewDidAppear, &ZLPOrigViewDidAppear, "v@:B");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"viewDidDisappear:"),
                         (IMP)ZLPViewDidDisappear, &ZLPOrigViewDidDisappear, "v@:B");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"didEnterRoom:"),
                         (IMP)ZLPDidEnterRoom, &ZLPOrigDidEnterRoom, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"roomDidBecomeActive:"),
                         (IMP)ZLPRoomDidBecomeActive, &ZLPOrigRoomDidBecomeActive, "v@:@");
}

__attribute__((constructor)) static void DKLivePointsInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        ZLPInstall();
        DKLARetryInstallOnLoad(^{ ZLPInstall(); }); // bundle 加载/回前台幂等补装
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *n) {
            ZLPInstall();
            DKLivePointsRunner *runner = [DKLivePointsRunner shared];
            if (runner.host && runner.room.length)
                [runner bindHost:runner.host room:runner.room];
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                        object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *n) {
            [[DKLivePointsRunner shared] stop];
        }];
    });
}
