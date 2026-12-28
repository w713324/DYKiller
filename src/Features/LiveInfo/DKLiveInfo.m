// DKLiveInfo.m — 直播间浮层：真实在线人数 + 已开播时长（基线抖音 41.7.0）。
//
// 开关（NSUserDefaults，默认关，设置界面由主代理集成）：
//   DYKillerLiveViewerCount  显示真实在线人数（精确值，非约数）：胶囊显示 +
//                            原生右上角人数位同步换成精确值（见下 DYYY 口径）
//   DYKillerLiveDuration     显示已开播时长（本地计时，实时走字）
// 两开关独立控制各自文案段，都关不显示胶囊。
//
// 人数数据来源（类/方法均已在 audit-41.7/classes.json 核实存在），按可信度排序：
//   1. 原生 trueValue（DYYY「直播真实人数」口径）：hook
//      IESLiveUserSeqlistFragment
//      -refreshVerticalUserCount:horizontalUserCount:trueValue:——抖音把已格式化
//      的约数串（如「1.2万」）与真实整数 trueValue 一起传进来、界面只显示约数串；
//      开关开时把两个展示串换成 trueValue 精确值（原生位直接显示真值），同时
//      按房间 ID 记下 trueValue 供胶囊用。这是 IM 推送的本房真值，最可信。
//   2. 原生通道兜底/刷新：AWENetworkService +getWithURLString:params:timeout:completion:
//      拉 /webcast/room/info/（host 经 IESLiveHTTPClientWrapper +getCurrentHostURL
//      取并白名单校验），取 data.user_count（或 data.stats.user_count）与
//      data.create_time。只走抖音原生网络层（自带登录态签名），不自建 web 通道、
//      不带 cookie 出境。trueValue 新鲜（10 秒内）时不发人数请求；否则每 5 秒
//      刷新一次（单飞、仅前台可见时）。
//   3. 本地模型（仅进房首帧/网络失败时垫底，永不覆盖 1/2）：
//      IESLiveAudienceViewController.roomModel（AWELiveRoomModel）按 DY778
//      在线人数优先序取 onlineCountByIM（rawRoom 上）> userCount > user_count；
//      stats.userCountStr 是约数文案（「1.2万」），故意不用。本地 userCount 可能
//      是进房快照甚至展示口径，故不与网络/trueValue 比新旧——旧版按变化时刻
//      仲裁会让被推送更新的本地约数长期压过网络真值，已改掉。
//   时长：本地 startTime/createTime 优先，缺失时用接口 create_time 补，之后本地走字。
//
// 接口事实借鉴 DYYY（MIT）直播真实人数、DY778（MIT）直播信息模块与 ZDY 直播
// 数据模块摸到的字段/路径，本文件为独立精简重写，未移植其代码。
//
// 胶囊可拖动，位置按比例持久化；离开直播间（消失/切房/退后台/关房）即隐藏并停表。
// 纯本地显示，无液态玻璃 / iOS 26 API。所有符号 DKLI 前缀防链接冲突。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>
#import "DKUtils.h"

static NSString *const DKLIKeyViewerCount = @"DYKillerLiveViewerCount";
static NSString *const DKLIKeyDuration = @"DYKillerLiveDuration";
static NSString *const DKLIKeyPosX = @"DYKillerLiveInfoPosX";
static NSString *const DKLIKeyPosY = @"DYKillerLiveInfoPosY";

#pragma mark - 安全读取小工具

// KVC / 字典统一安全读，异常与 NSNull 一律 nil。
static id DKLIGet(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    if ([obj isKindOfClass:NSDictionary.class]) {
        id v = [(NSDictionary *)obj objectForKey:key];
        return v == NSNull.null ? nil : v;
    }
    if ([obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSNumber.class] ||
        [obj isKindOfClass:NSArray.class] || [obj isKindOfClass:NSData.class]) return nil;
    @try {
        id v = [obj valueForKey:key];
        return v == NSNull.null ? nil : v;
    } @catch (__unused NSException *e) { return nil; }
}

// 纯数字串（拒绝 BOOL / 浮点 NSNumber），否则 nil。人数、房间 ID 共用。
static NSString *DKLIDigits(id v) {
    if ([v isKindOfClass:NSNumber.class]) {
        NSNumber *n = v;
        if ([n class] == [@YES class] || strchr("fd", [n objCType][0])) return nil;
        v = n.stringValue;
    }
    if (![v isKindOfClass:NSString.class]) return nil;
    NSString *s = v;
    if (!s.length || s.length > 20) return nil;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    return s;
}

static NSString *DKLIIdentifier(id v) {
    NSString *s = DKLIDigits(v);
    for (NSUInteger i = 0; i < s.length; i++)
        if ([s characterAtIndex:i] != '0') return s;
    return nil;
}

static NSString *DKLIText(id v) {
    return [v isKindOfClass:NSString.class] ? v : @"";
}

// 时间戳归一：秒 / 毫秒 / 微秒 / 纳秒都收，落在合理区间才算数。
static NSTimeInterval DKLITimestamp(id v) {
    double t = 0;
    if ([v isKindOfClass:NSNumber.class]) {
        if ([(NSNumber *)v class] == [@YES class]) return 0;
        t = [(NSNumber *)v doubleValue];
    } else if ([v isKindOfClass:NSString.class]) {
        NSString *s = DKLIDigits(v);
        if (!s.length) return 0;
        t = s.doubleValue;
    } else return 0;
    if (!isfinite(t) || t <= 0) return 0;
    if (t > 1e17) t /= 1e9;
    else if (t > 1e14) t /= 1e6;
    else if (t > 1e11) t /= 1e3;
    if (t < 1e9) return 0;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    // 允许少量时钟偏差；超过 30 天视为脏数据（误读到别的字段）。
    if (t > now + 300 || now - t > 30 * 86400) return 0;
    return t;
}

static NSString *DKLIGrouped(NSString *digits) {
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < digits.length; i++) {
        if (i && (digits.length - i) % 3 == 0) [out appendString:@","];
        [out appendFormat:@"%C", [digits characterAtIndex:i]];
    }
    return out;
}

#pragma mark - 房间模型解析

// 在对象图里找带房间 ID 的模型（优先同时带人数/时间字段的）。
// 返回模型对象，roomIDOut 回填 ID；找不到返回 nil。
static id DKLIResolveRoom(id obj, NSUInteger depth, NSHashTable *seen, NSUInteger *budget,
                          NSString **roomIDOut, id *fallback, NSString **fallbackID) {
    if (!obj || depth > 5 || !*budget || [seen containsObject:obj]) return nil;
    (*budget)--; [seen addObject:obj];

    NSString *rid = nil;
    for (NSString *key in @[@"roomID", @"roomIdStr", @"roomId", @"room_id_str", @"room_id",
                            @"idStr", @"id_str"]) {
        rid = DKLIIdentifier(DKLIGet(obj, key));
        if (rid) break;
    }
    if (rid) {
        BOOL rich = DKLIDigits(DKLIGet(obj, @"onlineCountByIM")).length ||
                    DKLIDigits(DKLIGet(obj, @"userCount")).length ||
                    DKLIDigits(DKLIGet(obj, @"user_count")).length ||
                    DKLITimestamp(DKLIGet(obj, @"startTime")) > 0 ||
                    DKLITimestamp(DKLIGet(obj, @"createTime")) > 0;
        if (rich) { *roomIDOut = rid; return obj; }
        if (!*fallback) { *fallback = obj; *fallbackID = rid; }
    }
    for (NSString *key in @[@"roomModel", @"room", @"currentRoom", @"rawRoom",
                            @"rawHTSLiveRoomModel", @"liveRoom", @"roomInfo",
                            @"roomGuarder", @"roomAisle", @"roomConfig", @"originRoom",
                            @"store"]) {
        id child = DKLIGet(obj, key);
        if (!child || child == obj) continue;
        id hit = DKLIResolveRoom(child, depth + 1, seen, budget, roomIDOut, fallback, fallbackID);
        if (hit) return hit;
    }
    return nil;
}

static id DKLIRoomModel(UIViewController *host, NSString **roomIDOut) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSUInteger budget = 64;
    id fallback = nil; NSString *fallbackID = nil; NSString *rid = nil;
    id model = DKLIResolveRoom(host, 0, seen, &budget, &rid, &fallback, &fallbackID);
    if (model) { *roomIDOut = rid; return model; }
    if (fallback) { *roomIDOut = fallbackID; return fallback; }
    *roomIDOut = nil;
    return nil;
}

// 本地模型人数（DY778 优先序）：onlineCountByIM（IM 实时真值，在 rawRoom
// 即 HTSLiveRoom 上）> userCount > user_count。stats.userCountStr 是约数
// 文案（「1.2万」），故意不用。仅作垫底，永不覆盖 trueValue / 网络真值。
static NSString *DKLILocalCount(id model) {
    NSString *c = DKLIDigits(DKLIGet(model, @"onlineCountByIM"));
    if (!c.length) c = DKLIDigits(DKLIGet(DKLIGet(model, @"rawRoom"), @"onlineCountByIM"));
    if (!c.length) c = DKLIDigits(DKLIGet(model, @"userCount"));
    if (!c.length) c = DKLIDigits(DKLIGet(model, @"user_count"));
    return c;
}

// 原生 trueValue 最新一次捕获（DYYY 口径 hook 写入，见文件尾）：
// 按房间 ID 作用域，胶囊只认同房的值，防上下滑切房串房。
static NSString *DKLITrueCount;
static NSString *DKLITrueRoomID;
static NSTimeInterval DKLITrueAt;

// 本地开播时间：startTime 优先，其次 liveStartTime / createTime（及下划线版）。
static NSTimeInterval DKLILocalStart(id model) {
    for (NSString *key in @[@"startTime", @"start_time", @"liveStartTime",
                            @"createTime", @"create_time"]) {
        NSTimeInterval t = DKLITimestamp(DKLIGet(model, key));
        if (t > 0) return t;
    }
    return 0;
}

#pragma mark - 原生网络通道（AWENetworkService）

static NSString *DKLIOrigin(void) {
    Class cls = NSClassFromString(@"IESLiveHTTPClientWrapper");
    SEL sel = NSSelectorFromString(@"getCurrentHostURL");
    if (cls && [cls respondsToSelector:sel]) {
        @try {
            id raw = ((id (*)(id, SEL))objc_msgSend)(cls, sel);
            NSString *text = [raw isKindOfClass:NSURL.class] ? [(NSURL *)raw absoluteString]
                                                              : DKLIText(raw);
            NSURLComponents *url = [NSURLComponents componentsWithString:text];
            NSString *host = url.host.lowercaseString;
            BOOL known = [host isEqual:@"webcast.amemv.com"] ||
                         ([host hasPrefix:@"webcast"] && [host hasSuffix:@".douyin.com"]);
            if (known && [url.scheme.lowercaseString isEqual:@"https"] && !url.user &&
                !url.password && (!url.port || url.port.integerValue == 443)) {
                url.path = @""; url.query = nil; url.fragment = nil;
                return url.string;
            }
        } @catch (__unused NSException *e) {}
    }
    return @"https://webcast.amemv.com";
}

// 拉 /webcast/room/info/，回调 (人数数字串或 nil, create_time 或 0)。失败静默。
static void DKLIRequestRoomInfo(NSString *roomID, NSString *anchorID, NSString *secAnchorID,
                                void (^reply)(NSString *count, NSTimeInterval createTime)) {
    Class cls = NSClassFromString(@"AWENetworkService");
    SEL sel = NSSelectorFromString(@"getWithURLString:params:timeout:completion:");
    NSMethodSignature *sig = cls ? [cls methodSignatureForSelector:sel] : nil;
    BOOL ok = sig && sig.numberOfArguments == 6 && sig.methodReturnType[0] == '@';
    if (ok) {
        const char *a2 = [sig getArgumentTypeAtIndex:2];
        const char *a3 = [sig getArgumentTypeAtIndex:3];
        const char *a4 = [sig getArgumentTypeAtIndex:4];
        const char *a5 = [sig getArgumentTypeAtIndex:5];
        ok = a2[0] == '@' && a3[0] == '@' && a4[0] == 'd' && a5[0] == '@' && a5[1] == '?';
    }
    if (!ok) { if (reply) reply(nil, 0); return; }

    NSMutableDictionary *params = [@{@"room_id": roomID} mutableCopy];
    if (anchorID.length) params[@"anchor_id"] = anchorID;
    if (secAnchorID.length) params[@"sec_anchor_id"] = secAnchorID;
    NSString *url = [DKLIOrigin() stringByAppendingString:@"/webcast/room/info/"];

    __block BOOL finished = NO;
    void (^completion)(id, NSError *) = ^(id response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            NSString *count = nil; NSTimeInterval create = 0;
            if (!error) {
                id body = response;
                if ([body isKindOfClass:NSData.class] && [(NSData *)body length] <= 4 * 1024 * 1024)
                    body = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
                else if ([body isKindOfClass:NSString.class] &&
                         [(NSString *)body length] <= 4 * 1024 * 1024)
                    body = [NSJSONSerialization JSONObjectWithData:
                                [(NSString *)body dataUsingEncoding:NSUTF8StringEncoding]
                                                           options:0 error:NULL];
                if ([body isKindOfClass:NSDictionary.class] &&
                    [DKLIDigits(body[@"status_code"]) isEqual:@"0"]) {
                    NSDictionary *data = [body[@"data"] isKindOfClass:NSDictionary.class]
                                             ? body[@"data"] : @{};
                    if ([data[@"room"] isKindOfClass:NSDictionary.class]) data = data[@"room"];
                    else if ([data[@"data"] isKindOfClass:NSArray.class])
                        data = [[data[@"data"] firstObject] isKindOfClass:NSDictionary.class]
                                   ? [data[@"data"] firstObject] : @{};
                    count = DKLIDigits(data[@"user_count"]);
                    if (!count.length) {
                        NSDictionary *stats = [data[@"stats"] isKindOfClass:NSDictionary.class]
                                                  ? data[@"stats"] : @{};
                        count = DKLIDigits(stats[@"user_count"]);
                    }
                    create = DKLITimestamp(data[@"create_time"]);
                }
            }
            if (reply) reply(count, create);
        });
    };
    @try {
        ((id (*)(id, SEL, id, id, double, id))objc_msgSend)(cls, sel, url, params, 8.0, completion);
    } @catch (__unused NSException *e) {
        if (!finished) { finished = YES; if (reply) reply(nil, 0); }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
        if (!finished) { finished = YES; if (reply) reply(nil, 0); }
    });
}

#pragma mark - 胶囊浮层与状态

@interface DKLILiveInfoState : NSObject
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, strong) UIView *capsule;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL dragging;
@property(nonatomic, copy) NSString *roomID;
@property(nonatomic, weak) id model;
// 人数：本地值/网络值各带时刻，显示较新者。
@property(nonatomic, copy) NSString *localCount;
@property(nonatomic) NSTimeInterval localCountAt;
@property(nonatomic, copy) NSString *netCount;
@property(nonatomic) NSTimeInterval netCountAt;
@property(nonatomic) NSTimeInterval startTime;      // 已确定开播时刻，0=未知
@property(nonatomic) BOOL fetching;
@property(nonatomic) NSTimeInterval lastFetchAt;
@property(nonatomic) NSUInteger generation;
- (void)activate;
- (void)deactivate;
- (void)tick;
@end

@implementation DKLILiveInfoState

- (void)dealloc {
    [_timer invalidate];
    [_capsule removeFromSuperview];
}

- (void)resetRoom {
    self.generation++;
    self.localCount = nil; self.localCountAt = 0;
    self.netCount = nil; self.netCountAt = 0;
    self.startTime = 0;
    self.fetching = NO; self.lastFetchAt = 0;
}

- (void)activate {
    self.active = YES;
    if (!self.timer) {
        __weak typeof(self) weak = self;
        self.timer = [NSTimer timerWithTimeInterval:1.0 repeats:YES
                                              block:^(__unused NSTimer *t) { [weak tick]; }];
        self.timer.tolerance = 0.1;
        [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    }
    [self tick];
}

- (void)deactivate {
    self.active = NO;
    [self.timer invalidate]; self.timer = nil;
    self.capsule.hidden = YES;
    self.dragging = NO;
}

- (BOOL)hostVisible {
    UIView *view = self.host.viewIfLoaded;
    if (!view || !view.window || view.hidden || view.alpha <= 0.01) return NO;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    // 上下滑切房时相邻房间的 VC 也可能在 window 里：要求大半屏可见才算当前房。
    CGRect frame = [view convertRect:view.bounds toView:view.window];
    CGRect inter = CGRectIntersection(frame, view.window.bounds);
    if (CGRectIsNull(inter)) return NO;
    CGFloat area = frame.size.width * frame.size.height;
    return area > 0 && inter.size.width * inter.size.height >= area * 0.6;
}

- (void)ensureCapsule {
    if (self.capsule) return;
    UIView *capsule = [UIView new];
    capsule.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.55];
    capsule.layer.cornerCurve = kCACornerCurveContinuous;
    capsule.layer.masksToBounds = YES;
    capsule.isAccessibilityElement = YES;

    UILabel *label = [UILabel new];
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightSemibold];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 1;
    [capsule addSubview:label];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(dkliDrag:)];
    pan.maximumNumberOfTouches = 1;
    [capsule addGestureRecognizer:pan];

    self.capsule = capsule;
    self.label = label;
}

// 按文案定尺寸；未拖动过用默认位（顶部居中、避开主播信息区），拖过用持久化比例。
- (void)layoutCapsule {
    UIView *root = self.host.viewIfLoaded;
    if (!root || !self.capsule || self.dragging) return;
    CGSize text = [self.label sizeThatFits:CGSizeMake(root.bounds.size.width - 40, 20)];
    CGSize size = CGSizeMake(ceil(text.width) + 24, 28);
    self.label.frame = CGRectMake(12, 0, size.width - 24, size.height);
    self.capsule.layer.cornerRadius = size.height / 2;

    CGRect bounds = root.bounds;
    CGFloat maxX = MAX(6, bounds.size.width - size.width - 6);
    CGFloat maxY = MAX(6, bounds.size.height - size.height - 6);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSNumber *px = [defaults objectForKey:DKLIKeyPosX];
    NSNumber *py = [defaults objectForKey:DKLIKeyPosY];
    CGFloat x, y;
    if ([px isKindOfClass:NSNumber.class] && [py isKindOfClass:NSNumber.class]) {
        x = 6 + MIN(1, MAX(0, px.doubleValue)) * (maxX - 6);
        y = 6 + MIN(1, MAX(0, py.doubleValue)) * (maxY - 6);
    } else {
        x = (bounds.size.width - size.width) / 2;
        y = root.safeAreaInsets.top + 56;
    }
    x = MIN(maxX, MAX(6, x));
    y = MIN(maxY, MAX(6, y));
    self.capsule.frame = CGRectMake(round(x), round(y), size.width, size.height);
}

- (void)dkliDrag:(UIPanGestureRecognizer *)pan {
    UIView *root = self.host.viewIfLoaded;
    if (!root || !self.capsule) return;
    if (pan.state == UIGestureRecognizerStateBegan) self.dragging = YES;
    CGPoint move = [pan translationInView:root];
    CGRect frame = self.capsule.frame;
    frame.origin.x = MIN(MAX(6, frame.origin.x + move.x),
                         MAX(6, root.bounds.size.width - frame.size.width - 6));
    frame.origin.y = MIN(MAX(6, frame.origin.y + move.y),
                         MAX(6, root.bounds.size.height - frame.size.height - 6));
    self.capsule.frame = frame;
    [pan setTranslation:CGPointZero inView:root];
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        self.dragging = NO;
        CGFloat spanX = MAX(1, root.bounds.size.width - frame.size.width - 12);
        CGFloat spanY = MAX(1, root.bounds.size.height - frame.size.height - 12);
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setDouble:MIN(1, MAX(0, (frame.origin.x - 6) / spanX)) forKey:DKLIKeyPosX];
        [defaults setDouble:MIN(1, MAX(0, (frame.origin.y - 6) / spanY)) forKey:DKLIKeyPosY];
    }
}

- (void)maybeFetch {
    if (self.fetching || !self.roomID.length) return;
    // 本房 trueValue 10 秒内有更新时人数已是真值，不发网络请求（DYYY 零网络口径）；
    // hook 未触发（类/方法变化）或推送停滞时，网络通道自动接管兜底。
    BOOL trueFresh = DKLITrueCount.length && [DKLITrueRoomID isEqual:self.roomID] &&
                     NSDate.date.timeIntervalSince1970 - DKLITrueAt < 10;
    BOOL wantCount = DKPrefBool(DKLIKeyViewerCount) && !trueFresh;
    BOOL wantStart = DKPrefBool(DKLIKeyDuration) && self.startTime <= 0;
    if (!wantCount && !wantStart) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    // 人数 5 秒一刷；只补时长时放宽到 10 秒，避免无谓请求。
    if (now - self.lastFetchAt < (wantCount ? 5 : 10)) return;
    self.fetching = YES;
    self.lastFetchAt = now;

    NSString *anchorID = nil, *secAnchorID = nil;
    id owner = DKLIGet(self.model, @"owner") ?: DKLIGet(self.model, @"ownerUser");
    anchorID = DKLIIdentifier(DKLIGet(owner, @"id_str")) ?:
               DKLIIdentifier(DKLIGet(owner, @"id")) ?:
               DKLIIdentifier(DKLIGet(self.model, @"ownerUserID"));
    for (NSString *key in @[@"sec_uid", @"secUserID", @"secUid", @"secUID"]) {
        NSString *sec = DKLIText(DKLIGet(owner, key));
        if (sec.length) { secAnchorID = sec; break; }
    }

    NSUInteger gen = self.generation;
    NSString *rid = self.roomID;
    __weak typeof(self) weak = self;
    DKLIRequestRoomInfo(rid, anchorID, secAnchorID,
                        ^(NSString *count, NSTimeInterval create) {
        DKLILiveInfoState *state = weak;
        if (!state || state.generation != gen || ![state.roomID isEqual:rid]) return;
        state.fetching = NO;
        if (count.length) {
            state.netCount = count;
            state.netCountAt = NSDate.date.timeIntervalSince1970;
        }
        if (state.startTime <= 0 && create > 0) state.startTime = create;
        [state tick];
    });
}

- (void)tick {
    if (!self.active) return;
    BOOL showCount = DKPrefBool(DKLIKeyViewerCount);
    BOOL showDuration = DKPrefBool(DKLIKeyDuration);
    if (!showCount && !showDuration) { self.capsule.hidden = YES; return; }
    if (![self hostVisible]) { self.capsule.hidden = YES; return; }

    // 当前房间（同 VC 上下滑切房会换模型）：ID 变了就清旧房数据。
    NSString *rid = nil;
    id model = DKLIRoomModel(self.host, &rid);
    if (!rid.length) { self.capsule.hidden = YES; return; }
    if (![rid isEqual:self.roomID]) {
        [self resetRoom];
        self.roomID = rid;
    }
    self.model = model;

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSString *local = DKLILocalCount(model);
    if (local.length && ![local isEqual:self.localCount]) {
        self.localCount = local;
        self.localCountAt = now;
    }
    if (self.startTime <= 0) self.startTime = DKLILocalStart(model);

    [self maybeFetch];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (showCount) {
        // 可信度仲裁：本房 trueValue > 网络 user_count > 本地模型。
        // trueValue 与网络同为真值，两者比新旧（trueValue 停滞超 20 秒且网络
        // 更新时让网络接管）；本地值可能是快照/展示口径，永不覆盖前两者。
        NSString *count = nil;
        BOOL trueHere = DKLITrueCount.length && [DKLITrueRoomID isEqual:rid];
        if (trueHere && (!self.netCount.length || DKLITrueAt >= self.netCountAt ||
                         now - DKLITrueAt <= 20))
            count = DKLITrueCount;
        else if (self.netCount.length)
            count = self.netCount;
        else if (trueHere)
            count = DKLITrueCount;
        else
            count = self.localCount;
        [parts addObject:count.length
            ? [NSString stringWithFormat:@"在线 %@", DKLIGrouped(count)]
            : @"在线 —"];
    }
    if (showDuration) {
        if (self.startTime > 0) {
            long long elapsed = MAX(0, (long long)(now - self.startTime));
            [parts addObject:[NSString stringWithFormat:@"已播 %02lld:%02lld:%02lld",
                              elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60]];
        } else {
            [parts addObject:@"已播 --:--:--"];
        }
    }

    [self ensureCapsule];
    UIView *root = self.host.viewIfLoaded;
    if (self.capsule.superview != root) [root addSubview:self.capsule];
    NSString *text = [parts componentsJoinedByString:@" · "];
    if (![self.label.text isEqual:text]) {
        self.label.text = text;
        self.capsule.accessibilityLabel = text;
    }
    self.capsule.hidden = NO;
    [self layoutCapsule];
    if (!self.dragging) [root bringSubviewToFront:self.capsule];
}

@end

#pragma mark - Hook 安装（IESLiveAudienceViewController 生命周期）

static char DKLIStateKey;

static DKLILiveInfoState *DKLIState(UIViewController *host, BOOL create) {
    DKLILiveInfoState *state = objc_getAssociatedObject(host, &DKLIStateKey);
    if (!state && create) {
        state = [DKLILiveInfoState new];
        state.host = host;
        objc_setAssociatedObject(host, &DKLIStateKey, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static IMP DKLIOrigViewDidAppear, DKLIOrigViewWillDisappear, DKLIOrigDidEnterRoom;
static IMP DKLIOrigRoomDidBecomeActive, DKLIOrigRoomWillResignActive;
static IMP DKLIOrigRoomWillEnterForeground, DKLIOrigRoomDidEnterBackground;
static IMP DKLIOrigOnStartLeave, DKLIOrigDidCloseRoom;

static void DKLIViewDidAppear(id self_, SEL _cmd, BOOL animated) {
    if (DKLIOrigViewDidAppear) ((void (*)(id, SEL, BOOL))DKLIOrigViewDidAppear)(self_, _cmd, animated);
    [DKLIState(self_, YES) activate];
}
static void DKLIViewWillDisappear(id self_, SEL _cmd, BOOL animated) {
    [DKLIState(self_, NO) deactivate];
    if (DKLIOrigViewWillDisappear)
        ((void (*)(id, SEL, BOOL))DKLIOrigViewWillDisappear)(self_, _cmd, animated);
}
static void DKLIDidEnterRoom(id self_, SEL _cmd, id room) {
    if (DKLIOrigDidEnterRoom) ((void (*)(id, SEL, id))DKLIOrigDidEnterRoom)(self_, _cmd, room);
    [DKLIState(self_, YES) activate];
}
static void DKLIRoomDidBecomeActive(id self_, SEL _cmd, id room) {
    if (DKLIOrigRoomDidBecomeActive)
        ((void (*)(id, SEL, id))DKLIOrigRoomDidBecomeActive)(self_, _cmd, room);
    [DKLIState(self_, YES) activate];
}
static void DKLIRoomWillResignActive(id self_, SEL _cmd, id room) {
    [DKLIState(self_, NO) deactivate];
    if (DKLIOrigRoomWillResignActive)
        ((void (*)(id, SEL, id))DKLIOrigRoomWillResignActive)(self_, _cmd, room);
}
static void DKLIRoomWillEnterForeground(id self_, SEL _cmd, id room) {
    if (DKLIOrigRoomWillEnterForeground)
        ((void (*)(id, SEL, id))DKLIOrigRoomWillEnterForeground)(self_, _cmd, room);
    [DKLIState(self_, YES) activate];
}
static void DKLIRoomDidEnterBackground(id self_, SEL _cmd, id room) {
    [DKLIState(self_, NO) deactivate];
    if (DKLIOrigRoomDidEnterBackground)
        ((void (*)(id, SEL, id))DKLIOrigRoomDidEnterBackground)(self_, _cmd, room);
}
static void DKLIOnStartLeave(id self_, SEL _cmd) {
    [DKLIState(self_, NO) deactivate];
    if (DKLIOrigOnStartLeave) ((void (*)(id, SEL))DKLIOrigOnStartLeave)(self_, _cmd);
}
static void DKLIDidCloseRoom(id self_, SEL _cmd, id room, unsigned long long type) {
    [DKLIState(self_, NO) deactivate];
    if (DKLIOrigDidCloseRoom)
        ((void (*)(id, SEL, id, unsigned long long))DKLIOrigDidCloseRoom)(self_, _cmd, room, type);
}

// 只在类/方法存在且签名吻合时安装；方法若实为继承实现则 addMethod 到本类，
// 不污染父类。argTypes 为可接受的首参类型字符集（无参传空串）。
static BOOL DKLIInstallOne(Class cls, NSString *selName, IMP imp, IMP *orig,
                           const char *argTypes, NSUInteger argCount) {
    if (*orig) return YES;
    if (!cls) return NO;
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != argCount + 2) return NO;
    char ret[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    if (ret[0] != 'v') return NO;
    if (argCount >= 1) {
        char arg[8] = {0};
        method_getArgumentType(m, 2, arg, sizeof(arg));
        if (!strchr(argTypes, arg[0])) return NO;
    }
    if (argCount == 2) {  // didCloseRoom:closeType: 第二参须为整数型
        char arg[8] = {0};
        method_getArgumentType(m, 3, arg, sizeof(arg));
        if (!strchr("qQiIlL", arg[0])) return NO;
    }
    IMP current = method_getImplementation(m);
    Class superCls = class_getSuperclass(cls);
    Method superM = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
    if (superM && method_getImplementation(superM) == current) {
        // 继承实现：只给本类加覆盖，原 IMP 仍走父类实现。
        if (!class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) return NO;
        *orig = current;
    } else {
        *orig = method_setImplementation(m, imp);
    }
    return *orig != NULL;
}

#pragma mark - 原生真实人数（DYYY 口径：trueValue 替换约数展示串）

static IMP DKLIOrigRefreshUserCount;

static void DKLIRefreshUserCount(id self_, SEL _cmd, id vertical, id horizontal,
                                 NSInteger trueValue) {
    if (trueValue > 0 && DKPrefBool(DKLIKeyViewerCount)) {
        NSString *real = [NSString stringWithFormat:@"%ld", (long)trueValue];
        // 按房间记下真值供胶囊用；解析不到房间 ID 时只换原生展示串，
        // 胶囊不认无作用域的值，防切房串房。
        NSString *rid = nil;
        DKLIRoomModel((UIViewController *)self_, &rid);
        if (rid.length) {
            DKLITrueCount = real;
            DKLITrueRoomID = rid;
            DKLITrueAt = NSDate.date.timeIntervalSince1970;
        }
        if (DKLIOrigRefreshUserCount)
            ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
                self_, _cmd, real, real, trueValue);
        return;
    }
    if (DKLIOrigRefreshUserCount)
        ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
            self_, _cmd, vertical, horizontal, trueValue);
}

// 签名须为 v@:@@q（41.7 转储核实类/方法存在）；不符则不装，
// 人数自动退回网络 /webcast/room/info/ + 本地模型垫底。
static void DKLIInstallRealCount(void) {
    if (DKLIOrigRefreshUserCount) return;
    Class cls = NSClassFromString(@"IESLiveUserSeqlistFragment");
    if (!cls) return;
    SEL sel = NSSelectorFromString(
        @"refreshVerticalUserCount:horizontalUserCount:trueValue:");
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 5) return;
    char type[8] = {0};
    method_getReturnType(m, type, sizeof(type));
    if (type[0] != 'v') return;
    method_getArgumentType(m, 2, type, sizeof(type));
    if (type[0] != '@') return;
    method_getArgumentType(m, 3, type, sizeof(type));
    if (type[0] != '@') return;
    method_getArgumentType(m, 4, type, sizeof(type));
    if (!strchr("qQlL", type[0])) return;
    IMP current = method_getImplementation(m);
    Class superCls = class_getSuperclass(cls);
    Method superM = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
    if (superM && method_getImplementation(superM) == current) {
        if (!class_addMethod(cls, sel, (IMP)DKLIRefreshUserCount,
                             method_getTypeEncoding(m))) return;
        DKLIOrigRefreshUserCount = current;
    } else {
        DKLIOrigRefreshUserCount = method_setImplementation(
            m, (IMP)DKLIRefreshUserCount);
    }
}

static void DKLIInstall(void) {
    DKLIInstallRealCount();
    Class cls = NSClassFromString(@"IESLiveAudienceViewController");
    if (!cls) return;
    DKLIInstallOne(cls, @"viewDidAppear:", (IMP)DKLIViewDidAppear,
                   &DKLIOrigViewDidAppear, "Bc", 1);
    DKLIInstallOne(cls, @"viewWillDisappear:", (IMP)DKLIViewWillDisappear,
                   &DKLIOrigViewWillDisappear, "Bc", 1);
    DKLIInstallOne(cls, @"didEnterRoom:", (IMP)DKLIDidEnterRoom,
                   &DKLIOrigDidEnterRoom, "@", 1);
    DKLIInstallOne(cls, @"roomDidBecomeActive:", (IMP)DKLIRoomDidBecomeActive,
                   &DKLIOrigRoomDidBecomeActive, "@", 1);
    DKLIInstallOne(cls, @"roomWillResignActive:", (IMP)DKLIRoomWillResignActive,
                   &DKLIOrigRoomWillResignActive, "@", 1);
    DKLIInstallOne(cls, @"roomWillEnterForeground:", (IMP)DKLIRoomWillEnterForeground,
                   &DKLIOrigRoomWillEnterForeground, "@", 1);
    DKLIInstallOne(cls, @"roomDidEnterBackground:", (IMP)DKLIRoomDidEnterBackground,
                   &DKLIOrigRoomDidEnterBackground, "@", 1);
    DKLIInstallOne(cls, @"onStartLeaveRoomAnimation", (IMP)DKLIOnStartLeave,
                   &DKLIOrigOnStartLeave, "", 0);
    DKLIInstallOne(cls, @"didCloseRoom:closeType:", (IMP)DKLIDidCloseRoom,
                   &DKLIOrigDidCloseRoom, "@", 2);
}

__attribute__((constructor)) static void DKLILiveInfoInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DKLIInstall();
        // 直播框架可能晚加载：每次回前台重试，未装上的补装（已装的直接跳过）。
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification *note) { DKLIInstall(); }];
    });
}
