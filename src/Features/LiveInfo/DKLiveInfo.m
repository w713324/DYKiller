// DKLiveInfo.m — 直播真实人数（原地精确显示）+ 已开播时长胶囊（基线抖音 41.7.0）。
// 版本日期: 2026-12-28 20:44:29
//
// 开关（NSUserDefaults，默认关）：
//   DYKillerLiveViewerCount  真实在线人数只在原生人数位原地显示精确值
//                            （如「10万+」→具体数字），不另加浮层/胶囊人数段
//                            （0.7.7.8 Zhu 真机反馈：胶囊里的人数段去掉）。
//   DYKillerLiveDuration     胶囊显示已开播时长（本地计时，实时走字），
//                            与人数开关独立；关掉则无胶囊。
//
// 人数数据来源（类/方法均已在 audit-41.7/classes.json 核实存在），按可信度排序：
//   1. 原生 trueValue（DYYY「直播真实人数」口径）：hook
//      IESLiveUserSeqlistFragment
//      -refreshVerticalUserCount:horizontalUserCount:trueValue:——抖音把已格式化
//      的约数串（如「1.2万」）与真实整数 trueValue 一起传进来、界面只显示约数串；
//      开关开时把两个展示串换成 trueValue 精确值（原生位直接显示真值），同时
//      按房间 ID 记下 trueValue 与 fragment 弱引用（供网络兜底回填原生位）。
//      这是 IM 推送的本房真值，最可信。
//   2. 原生通道兜底/刷新：AWENetworkService +getWithURLString:params:timeout:completion:
//      拉 /webcast/room/info/（host 经 IESLiveHTTPClientWrapper +getCurrentHostURL
//      取并白名单校验），取 data.user_count（或 data.stats.user_count）与
//      data.create_time。只走抖音原生网络层（自带登录态签名），不自建 web 通道、
//      不带 cookie 出境。trueValue 新鲜（10 秒内）时不发人数请求；否则每 5 秒
//      刷新一次（单飞、仅前台可见时）。网络人数拿到后经保存的 fragment 弱引用
//      调原 refresh 方法回填原生人数位——trueValue hook 未触发/推送停滞时
//      原地精确显示仍成立，不加浮层。
//   3. 本地模型人数不再展示（0.7.7.8 起人数只原地显示，本地值可能是进房
//      快照/展示口径，拿它覆盖原生位会显示旧数；模型解析只取房间 ID
//      与开播时间）。
//   时长：本地 startTime/createTime 优先，缺失时用接口 create_time 补，之后本地走字。
//
// 接口事实借鉴 DYYY（MIT）直播真实人数、DY778（MIT）直播信息模块与 ZDY 直播
// 数据模块摸到的字段/路径，本文件为独立精简重写，未移植其代码。
//
// 胶囊回归最初样子（0.7.8）：默认顶部居中、显示「已播 HH:MM:SS」，
// 但可拖动（Zhu 要求）：照倍速浮钮的路子挂宿主 window + pan 手势，
// 全屏（横屏）/非全屏（竖屏）各记一份位置（中心点占 window 的比例），
// 松手落盘、进房/旋转时恢复；tick 只定尺寸与钳制，绝不重置位置
// （此前拖不动的主因就是每秒 layout 把位置写回）。离开直播间即隐藏停表。
// 纯本地显示，无液态玻璃 / iOS 26 API。所有符号 DKLI 前缀防链接冲突。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>
#import "DKKeys.h"
#import "DKUtils.h"

static NSString *const DKLIKeyViewerCount = @"DYKillerLiveViewerCount";
static NSString *const DKLIKeyDuration = @"DYKillerLiveDuration";
// 胶囊位置键见 DKKeys.h 的 DKKeyLiveDurationPosPortrait/Landscape（内部状态，不进备份）。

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

// 原生真实人数状态（DYYY 口径 hook 写入，见文件尾）：一律按
// fragment 身份 + 房间 ID 双绑定，只认同 fragment 同房的值，
// 防上下滑切房 / fragment 复用时串房、错恢复。
static NSString *DKLITrueCount;
static NSString *DKLITrueRoomID;
static NSTimeInterval DKLITrueAt;
static __weak id DKLITrueFragment;
// fragment 弱引用与最近一次原生约数串：网络兜底回填、开关关时恢复都靠它。
static __weak id DKLIFragment;
static NSString *DKLIFragmentRoomID;
static NSString *DKLINativeVertical;
static NSString *DKLINativeHorizontal;
static NSInteger DKLINativeTrueValue;
static NSString *DKLIAppliedCount;   // 已写回原生位的精确值（去重键含 fragment 身份）
static NSString *DKLIAppliedRoomID;
static __weak id DKLIAppliedFragment;

// fragment 换人 / 同 fragment 换房 / fragment 已释放时清掉旧绑定，
// 旧房的约数串与已应用标记绝不带进新房。
static void DKLIClearExactState(void) {
    DKLITrueCount = nil; DKLITrueRoomID = nil; DKLITrueAt = 0; DKLITrueFragment = nil;
    DKLIFragmentRoomID = nil;
    DKLINativeVertical = nil; DKLINativeHorizontal = nil; DKLINativeTrueValue = 0;
    DKLIAppliedCount = nil; DKLIAppliedRoomID = nil; DKLIAppliedFragment = nil;
}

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

// 原地精确显示的回填/恢复（实现见文件尾 hook 区）：count 非空且开关开时
// 把精确值写回原生人数位；count 为 nil 表示恢复原生约数串。
static void DKLIApplyExactCount(NSString *roomID, NSString *count);

#pragma mark - 时长胶囊与状态

// 胶囊本体：命中区只小幅外扩（横 8pt / 纵 5pt）好拖又不抢周边按钮，视觉不变。
@interface DKLICapsuleView : UIView
@end
@implementation DKLICapsuleView
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -8, -5), point);
}
@end

@interface DKLILiveInfoState : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, strong) UIView *capsule;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL dragging;
@property(nonatomic) CGPoint panOrigin;
@property(nonatomic) CGSize placedBounds;   // 上次摆放时的 window 尺寸，变了才恢复位置
@property(nonatomic) BOOL placedLandscape;
@property(nonatomic, copy) NSString *roomID;
@property(nonatomic, weak) id model;
// 网络兜底人数（trueValue 停滞时回填原生位）。
@property(nonatomic, copy) NSString *netCount;
@property(nonatomic) NSTimeInterval netCountAt;
@property(nonatomic) NSTimeInterval startTime;      // 已确定开播时刻，0=未知
@property(nonatomic) BOOL fetching;
@property(nonatomic) NSUInteger invisibleRetries;
@property(nonatomic) NSTimeInterval lastFetchAt;
@property(nonatomic) NSUInteger generation;
- (void)activate;
- (void)deactivate;
- (void)tick;
- (void)layoutCapsule;
@end

@implementation DKLILiveInfoState

- (void)dealloc {
    [_timer invalidate];
    [_capsule removeFromSuperview];
}

- (void)hideCapsule {
    self.capsule.hidden = YES;
}

- (void)resetRoom {
    self.generation++;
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

- (void)stopTimer {
    [self.timer invalidate]; self.timer = nil;
}

- (void)deactivate {
    self.active = NO;
    self.invisibleRetries = 0;
    [self stopTimer];
    // 直接移除胶囊，不留隐藏残留挂在 window 上；下次进房 ensureCapsule
    // 重建并按记录位置摆放。拖动中离开一并复位拖动态。
    self.dragging = NO;
    [self.capsule removeFromSuperview];
    self.capsule = nil;
    self.label = nil;
    self.placedBounds = CGSizeZero;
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
    UIView *capsule = [DKLICapsuleView new];
    capsule.userInteractionEnabled = YES;
    capsule.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.30];
    capsule.layer.cornerCurve = kCACornerCurveContinuous;
    capsule.layer.masksToBounds = YES;
    capsule.isAccessibilityElement = YES;

    UILabel *label = [UILabel new];
    label.userInteractionEnabled = NO;
    label.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.88];
    label.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 1;
    [capsule addSubview:label];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = YES;
    pan.delaysTouchesBegan = NO;
    [capsule addGestureRecognizer:pan];

    self.capsule = capsule;
    self.label = label;
}

// 只与直播分页/滚动类 pan 同时识别（拖胶囊不被它们抢走、也不挡它们）；
// tap / 长按等其余手势不放行，避免胶囊拖动与点击类手势互相串扰。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return [other isKindOfClass:UIPanGestureRecognizer.class] &&
           other.view != self.capsule;
}

- (BOOL)isLandscape:(UIWindow *)window {
    return window.bounds.size.width > window.bounds.size.height;
}

- (void)savePosition {
    UIWindow *window = self.capsule.window;
    if (!window || window.bounds.size.width <= 0 || window.bounds.size.height <= 0) return;
    NSString *key = [self isLandscape:window] ? DKKeyLiveDurationPosLandscape : DKKeyLiveDurationPosPortrait;
    NSString *value = [NSString stringWithFormat:@"%.4f,%.4f",
                       self.capsule.center.x / window.bounds.size.width,
                       self.capsule.center.y / window.bounds.size.height];
    [NSUserDefaults.standardUserDefaults setObject:value forKey:key];
}

- (void)panned:(UIPanGestureRecognizer *)gesture {
    UIWindow *window = self.capsule.window;
    if (!window) return;
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            self.dragging = YES;
            self.panOrigin = self.capsule.center;
            [window bringSubviewToFront:self.capsule];
            break;
        case UIGestureRecognizerStateChanged: {
            CGPoint offset = [gesture translationInView:window];
            CGPoint center = CGPointMake(self.panOrigin.x + offset.x,
                                         self.panOrigin.y + offset.y);
            CGSize half = CGSizeMake(self.capsule.bounds.size.width / 2,
                                     self.capsule.bounds.size.height / 2);
            center.x = MIN(MAX(center.x, half.width),
                           MAX(half.width, window.bounds.size.width - half.width));
            center.y = MIN(MAX(center.y, half.height),
                           MAX(half.height, window.bounds.size.height - half.height));
            self.capsule.center = center;
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            self.dragging = NO;
            [self savePosition];
            break;
        default:
            break;
    }
}

// 按文案定尺寸；位置只在首次摆放 / window 尺寸变化（旋转进出全屏）时
// 按该模式记录的比例恢复（无记录则默认顶部居中、安全区下 56pt）。
// 其余时候只钳制在 window 内，绝不重置——tick 每秒调用也不能把
// 用户拖到的位置写回去。
- (void)layoutCapsule {
    UIWindow *window = self.capsule.window;
    if (!window || self.dragging) return;
    CGSize text = [self.label sizeThatFits:CGSizeMake(window.bounds.size.width - 40, 20)];
    CGSize size = CGSizeMake(ceil(text.width) + 24, 28);
    self.label.frame = CGRectMake(12, 0, size.width - 24, size.height);
    self.capsule.layer.cornerRadius = size.height / 2;

    BOOL landscape = [self isLandscape:window];
    BOOL needPlace = !CGSizeEqualToSize(self.placedBounds, window.bounds.size) ||
                     self.placedLandscape != landscape ||
                     CGRectIsEmpty(self.capsule.frame);
    CGPoint center;
    if (needPlace) {
        NSString *stored = [NSUserDefaults.standardUserDefaults
            stringForKey:landscape ? DKKeyLiveDurationPosLandscape : DKKeyLiveDurationPosPortrait];
        NSArray<NSString *> *parts = [stored componentsSeparatedByString:@","];
        if (parts.count == 2 && parts[0].doubleValue > 0 && parts[1].doubleValue > 0) {
            center = CGPointMake(window.bounds.size.width *
                                     MIN(MAX(parts[0].doubleValue, 0.0), 1.0),
                                 window.bounds.size.height *
                                     MIN(MAX(parts[1].doubleValue, 0.0), 1.0));
        } else {
            center = CGPointMake(window.bounds.size.width / 2,
                                 window.safeAreaInsets.top + 56 + size.height / 2);
        }
        self.placedBounds = window.bounds.size;
        self.placedLandscape = landscape;
    } else {
        center = self.capsule.center;
    }
    CGSize half = CGSizeMake(size.width / 2, size.height / 2);
    center.x = MIN(MAX(center.x, half.width),
                   MAX(half.width, window.bounds.size.width - half.width));
    center.y = MIN(MAX(center.y, half.height),
                   MAX(half.height, window.bounds.size.height - half.height));
    self.capsule.bounds = CGRectMake(0, 0, size.width, size.height);
    self.capsule.center = CGPointMake(round(center.x), round(center.y));
}

- (void)maybeFetch {
    if (self.fetching || !self.roomID.length) return;
    // 本房 trueValue 10 秒内有更新时人数已是真值，不发网络请求（DYYY 零网络口径）；
    // hook 未触发（类/方法变化）或推送停滞时，网络通道自动接管兜底。
    BOOL trueFresh = DKLITrueCount.length && [DKLITrueRoomID isEqual:self.roomID] &&
                     DKLIFragment && DKLITrueFragment == DKLIFragment &&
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
            DKLIApplyExactCount(rid, count);
        }
        if (state.startTime <= 0 && create > 0) state.startTime = create;
        [state tick];
    });
}

- (void)tick {
    if (!self.active) return;
    BOOL showCount = DKPrefBool(DKLIKeyViewerCount);
    BOOL showDuration = DKPrefBool(DKLIKeyDuration);
    if (!showCount && !showDuration) {
        // 两开关全关：停 timer（回房/布局时按开关状态恢复，见 layout 钩子）。
        // 恢复约数串前先解析当前房，Apply 内部核对房间绑定才写。
        NSString *current = nil;
        DKLIRoomModel(self.host, &current);
        [self hideCapsule];
        DKLIApplyExactCount(current, nil);
        [self stopTimer];
        return;
    }
    if (![self hostVisible]) {
        // 不可见（后台/被盖/上下滑未落定）：停 timer。落定未必触发
        // layout，故有界延迟重试几次（非空转）；仍不可见则等生命周期/
        // layout 钩子恢复。
        [self hideCapsule];
        [self stopTimer];
        if (self.invisibleRetries < 5) {
            self.invisibleRetries++;
            __weak typeof(self) weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                DKLILiveInfoState *state = weak;
                if (state.active && !state.timer &&
                    (DKPrefBool(DKLIKeyViewerCount) || DKPrefBool(DKLIKeyDuration)))
                    [state activate];
            });
        }
        return;
    }
    self.invisibleRetries = 0;

    // 当前房间（同 VC 上下滑切房会换模型）：ID 变了就清旧房数据。
    NSString *rid = nil;
    id model = DKLIRoomModel(self.host, &rid);
    if (!rid.length) { [self hideCapsule]; return; }
    if (![rid isEqual:self.roomID]) {
        [self resetRoom];
        self.roomID = rid;
        // 已应用精确值属于旧房：只清标记，不往新房原生位写任何东西。
        if (DKLIAppliedRoomID.length && ![DKLIAppliedRoomID isEqual:rid]) {
            DKLIAppliedCount = nil; DKLIAppliedRoomID = nil; DKLIAppliedFragment = nil;
        }
    }
    self.model = model;

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (self.startTime <= 0) self.startTime = DKLILocalStart(model);

    [self maybeFetch];

    // 人数只原地显示：trueValue 停滞且网络值更新时，把网络值回填原生位
    // （fetch 回调已回填一次，这里兜 fragment 晚出现/开关刚打开的情况；
    // DKLIApplyExactCount 内部按已应用值去重，不会每秒重复刷新原生位）。
    if (showCount && self.netCount.length &&
        (![DKLITrueRoomID isEqual:rid] || self.netCountAt > DKLITrueAt))
        DKLIApplyExactCount(rid, self.netCount);
    if (!showCount) DKLIApplyExactCount(rid, nil);

    // 胶囊只显示时长（人数段 0.7.7.8 已去掉）。
    if (!showDuration) { [self hideCapsule]; return; }
    NSString *text;
    if (self.startTime > 0) {
        long long elapsed = MAX(0, (long long)(now - self.startTime));
        text = [NSString stringWithFormat:@"已播 %02lld:%02lld:%02lld",
                elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60];
    } else {
        text = @"已播 --:--:--";
    }

    [self ensureCapsule];
    // 照倍速浮钮挂宿主 window 顶层：竖屏直播的分页/互动层在宿主 view
    // 之上，挂宿主 view 里拖动手势会被盖住抢走。
    UIWindow *window = self.host.viewIfLoaded.window;
    if (!window) { [self hideCapsule]; return; }
    if (self.capsule.superview != window) {
        [window addSubview:self.capsule];
        self.placedBounds = CGSizeZero;   // 换 window 重新按记录摆放
    }
    if (![self.label.text isEqual:text]) {
        self.label.text = text;
        self.capsule.accessibilityLabel = text;
    }
    self.capsule.hidden = NO;
    if (!self.dragging) [window bringSubviewToFront:self.capsule];
    [self layoutCapsule];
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
static IMP DKLIOrigViewDidLayoutSubviews;
static IMP DKLIOrigRoomDidBecomeActive, DKLIOrigRoomWillResignActive;
static IMP DKLIOrigRoomWillEnterForeground, DKLIOrigRoomDidEnterBackground;
static IMP DKLIOrigOnStartLeave, DKLIOrigDidCloseRoom;

static void DKLIViewDidAppear(id self_, SEL _cmd, BOOL animated) {
    if (DKLIOrigViewDidAppear) ((void (*)(id, SEL, BOOL))DKLIOrigViewDidAppear)(self_, _cmd, animated);
    [DKLIState(self_, YES) activate];
}
// 旋转时 bounds 变化即把胶囊重排回记录位置，不等 1 秒 tick；
// timer 因不可见/全关停掉后，布局恢复且任一开关开时在此重新 activate
// （tick 内仍会复核可见性，不可见会再次停表，不会空转）。
static void DKLIViewDidLayoutSubviews(id self_, SEL _cmd) {
    if (DKLIOrigViewDidLayoutSubviews)
        ((void (*)(id, SEL))DKLIOrigViewDidLayoutSubviews)(self_, _cmd);
    DKLILiveInfoState *state = DKLIState(self_, NO);
    if (!state.active) return;
    if (!state.timer &&
        (DKPrefBool(DKLIKeyViewerCount) || DKPrefBool(DKLIKeyDuration))) {
        [state activate];
        return;
    }
    if (state.capsule && !state.capsule.hidden) [state layoutCapsule];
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
        if (arg[0] == '@' && arg[1] == '?') return NO; // 对象不接受 block 编码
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

// roomID 为调用方当前房：恢复原生约数串前必须核对当前房 == 已应用房
// == fragment 绑定房（fragment 房未知时至少当前房 == 已应用房且
// 已应用 fragment 就是当前 fragment），对不上只清标记、绝不往
// 别的房间的原生位写旧约数串。
static void DKLIApplyExactCount(NSString *roomID, NSString *count) {
    if (!DKLIOrigRefreshUserCount) return;
    if (!DKLIFragment) { DKLIClearExactState(); return; }
    if (!count.length || !DKPrefBool(DKLIKeyViewerCount)) {
        if (!DKLIAppliedCount.length) return;
        BOOL sameBinding = DKLIAppliedFragment == DKLIFragment &&
                           roomID.length && [DKLIAppliedRoomID isEqual:roomID] &&
                           (!DKLIFragmentRoomID.length ||
                            [DKLIFragmentRoomID isEqual:roomID]);
        NSString *vertical = DKLINativeVertical, *horizontal = DKLINativeHorizontal;
        NSInteger nativeTrue = DKLINativeTrueValue;
        DKLIAppliedCount = nil; DKLIAppliedRoomID = nil; DKLIAppliedFragment = nil;
        if (sameBinding && (vertical.length || horizontal.length))
            ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
                DKLIFragment,
                NSSelectorFromString(
                    @"refreshVerticalUserCount:horizontalUserCount:trueValue:"),
                vertical, horizontal, nativeTrue);
        return;
    }
    if (!roomID.length) return;
    // 只回填同房 fragment；fragment 房未知时以调用方当前房绑定
    // （调用方是当前可见房状态），之后不同房绝不串房。
    if (DKLIFragmentRoomID.length && ![DKLIFragmentRoomID isEqual:roomID]) return;
    if (DKLIAppliedFragment == DKLIFragment &&
        [DKLIAppliedCount isEqual:count] && [DKLIAppliedRoomID isEqual:roomID])
        return;
    if (!DKLIFragmentRoomID.length) DKLIFragmentRoomID = roomID;
    DKLIAppliedCount = count;
    DKLIAppliedRoomID = roomID;
    DKLIAppliedFragment = DKLIFragment;
    ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
        DKLIFragment,
        NSSelectorFromString(
            @"refreshVerticalUserCount:horizontalUserCount:trueValue:"),
        count, count, (NSInteger)count.longLongValue);
}

static void DKLIRefreshUserCount(id self_, SEL _cmd, id vertical, id horizontal,
                                 NSInteger trueValue) {
    NSString *rid = nil;
    DKLIRoomModel((UIViewController *)self_, &rid);
    // fragment+room 绑定：换 fragment、或同 fragment 明确换房，先清旧绑定
    // 再记新值，旧房约数串/已应用标记不带进新房。
    if (DKLIFragment != self_ ||
        (rid.length && DKLIFragmentRoomID.length &&
         ![DKLIFragmentRoomID isEqual:rid]))
        DKLIClearExactState();
    DKLIFragment = self_;
    if (rid.length) DKLIFragmentRoomID = rid;
    // 记下原生约数串（开关关时恢复、网络兜底回填都要用）。
    if ([vertical isKindOfClass:NSString.class]) DKLINativeVertical = vertical;
    if ([horizontal isKindOfClass:NSString.class]) DKLINativeHorizontal = horizontal;
    DKLINativeTrueValue = trueValue;
    if (trueValue > 0 && DKPrefBool(DKLIKeyViewerCount)) {
        NSString *real = [NSString stringWithFormat:@"%ld", (long)trueValue];
        if (rid.length) {
            DKLITrueCount = real;
            DKLITrueRoomID = rid;
            DKLITrueAt = NSDate.date.timeIntervalSince1970;
            DKLITrueFragment = self_;
            DKLIAppliedCount = real;
            DKLIAppliedRoomID = rid;
            DKLIAppliedFragment = self_;
        } else {
            // 房间未知：只做本次原地替换，不登记绑定（无房可绑）。
            DKLIAppliedCount = nil; DKLIAppliedRoomID = nil; DKLIAppliedFragment = nil;
        }
        if (DKLIOrigRefreshUserCount)
            ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
                self_, _cmd, real, real, trueValue);
        return;
    }
    DKLIAppliedCount = nil; DKLIAppliedRoomID = nil; DKLIAppliedFragment = nil;
    if (DKLIOrigRefreshUserCount)
        ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
            self_, _cmd, vertical, horizontal, trueValue);
}

// 签名须为 v@:@@q（41.7 转储核实类/方法存在）；不符则不装，
// 此时 fragment 弱引用拿不到、网络人数无处回填，原生位保持约数。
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
    if (type[0] != '@' || type[1] == '?') return;
    method_getArgumentType(m, 3, type, sizeof(type));
    if (type[0] != '@' || type[1] == '?') return;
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
    if (DKLIOrigRefreshUserCount && DKLIOrigViewDidAppear && DKLIOrigViewWillDisappear &&
        DKLIOrigViewDidLayoutSubviews && DKLIOrigDidEnterRoom && DKLIOrigRoomDidBecomeActive &&
        DKLIOrigRoomWillResignActive && DKLIOrigRoomWillEnterForeground &&
        DKLIOrigRoomDidEnterBackground && DKLIOrigOnStartLeave && DKLIOrigDidCloseRoom)
        return;
    DKLIInstallRealCount();
    Class cls = NSClassFromString(@"IESLiveAudienceViewController");
    if (!cls) return;
    DKLIInstallOne(cls, @"viewDidAppear:", (IMP)DKLIViewDidAppear,
                   &DKLIOrigViewDidAppear, "Bc", 1);
    DKLIInstallOne(cls, @"viewWillDisappear:", (IMP)DKLIViewWillDisappear,
                   &DKLIOrigViewWillDisappear, "Bc", 1);
    DKLIInstallOne(cls, @"viewDidLayoutSubviews", (IMP)DKLIViewDidLayoutSubviews,
                   &DKLIOrigViewDidLayoutSubviews, "", 0);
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
        // 直播框架可能晚加载：新 bundle 加载 / 回前台 / 延迟数秒重试，
        // 未装上的补装（DKLIInstall 幂等，已装的直接跳过）。
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ DKLIInstall(); });
            };
            [NSNotificationCenter.defaultCenter
                addObserverForName:NSBundleDidLoadNotification
                            object:nil queue:nil usingBlock:retry];
            [NSNotificationCenter.defaultCenter
                addObserverForName:UIApplicationDidBecomeActiveNotification
                            object:nil queue:nil usingBlock:retry];
            for (NSNumber *delay in @[@0.5, @2, @5, @10]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ DKLIInstall(); });
            }
        });
    });
}
