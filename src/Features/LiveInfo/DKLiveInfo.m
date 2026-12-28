// DKLiveInfo.m — 直播真实人数（原地精确显示）+ 已开播时长胶囊（基线抖音 41.7.0）。
// 版本日期: 2026-12-28 18:57:20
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
// 胶囊可拖动，位置按比例持久化，且非全屏（竖屏）/全屏（横屏）各记一份、
// 各自固定：旋转进出全屏时切到该模式上次的位置，互不串扰（0.7.7.12 Zhu
// 反馈）；离开直播间（消失/切房/退后台/关房）即隐藏并停表。
// 胶囊挂独立穿透 window（0.7.7.14）：0.7.7.13 挂宿主 window 顶层后
// 非全屏仍拖不动——竖屏直播互动层/分页手势在同 window 内后加的层会
// 盖住胶囊或抢走拖动。独立 window（statusBar+1）只在胶囊区域接收
// 触摸、其余穿透，且拖动走 touches 直接处理（不经手势识别、无祖先
// 手势竞争）；有 sheet 呈现时 tick 隐藏胶囊，不盖评论等弹层。
// 胶囊只显示 HH:MM:SS，不写「已播」。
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
// 非全屏（竖屏）位置沿用旧键（已有拖动位置不丢）；全屏（横屏）单独一份。
static NSString *const DKLIKeyPosX = @"DYKillerLiveInfoPosX";
static NSString *const DKLIKeyPosY = @"DYKillerLiveInfoPosY";
static NSString *const DKLIKeyFullPosX = @"DYKillerLiveInfoFullPosX";
static NSString *const DKLIKeyFullPosY = @"DYKillerLiveInfoFullPosY";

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

// 原生 trueValue 最新一次捕获（DYYY 口径 hook 写入，见文件尾）：
// 按房间 ID 作用域，只认同房的值，防上下滑切房串房。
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

// 原地精确显示的回填/恢复（实现见文件尾 hook 区）：count 非空且开关开时
// 把精确值写回原生人数位；count 为 nil 表示恢复原生约数串。
static void DKLIApplyExactCount(NSString *roomID, NSString *count);

#pragma mark - 时长胶囊与状态

// 胶囊本体只有 28pt 高，触摸区外扩 10pt 好拖（视觉不变）。
// 拖动走 touches 直接回调（window 坐标），不经手势识别：竖屏直播的
// 分页/互动手势曾抢走 pan 导致拖不动（0.7.7.13 真机反馈）。
@interface DKLILiveCapsuleView : UIView
@property(nonatomic, copy) void (^touchBegan)(CGPoint point);
@property(nonatomic, copy) void (^touchMoved)(CGPoint point);
@property(nonatomic, copy) void (^touchEnded)(void);
@end
@implementation DKLILiveCapsuleView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) return nil;
    return CGRectContainsPoint(CGRectInset(self.bounds, -10, -10), point) ? self : nil;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.touchBegan) self.touchBegan([touches.anyObject locationInView:nil]);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.touchMoved) self.touchMoved([touches.anyObject locationInView:nil]);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.touchEnded) self.touchEnded();
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.touchEnded) self.touchEnded();
}
@end

// 独立穿透 window：只在胶囊（外扩 10pt）区域接收触摸，其余全部穿透
// 到抖音自己的 window；层级在状态栏之上、系统弹窗之下。
@interface DKLIPassthroughWindow : UIWindow
@property(nonatomic, weak) UIView *target;
@end
@implementation DKLIPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *target = self.target;
    if (!target || target.hidden || target.alpha <= 0.01 ||
        !target.userInteractionEnabled) return nil;
    return CGRectContainsPoint(CGRectInset(target.frame, -10, -10), point)
               ? target : nil;
}
@end

@interface DKLILiveInfoState : NSObject
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, strong) UIView *capsule;
@property(nonatomic, strong) DKLIPassthroughWindow *overlayWindow;
@property(nonatomic) CGPoint dragStartPoint;
@property(nonatomic) CGPoint dragStartOrigin;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL dragging;
@property(nonatomic, copy) NSString *roomID;
@property(nonatomic, weak) id model;
// 网络兜底人数（trueValue 停滞时回填原生位）。
@property(nonatomic, copy) NSString *netCount;
@property(nonatomic) NSTimeInterval netCountAt;
@property(nonatomic) NSTimeInterval startTime;      // 已确定开播时刻，0=未知
@property(nonatomic) BOOL fetching;
@property(nonatomic) NSTimeInterval lastFetchAt;
@property(nonatomic) NSUInteger generation;
- (void)activate;
- (void)deactivate;
- (void)tick;
- (void)layoutCapsule;
@property(nonatomic, readonly) BOOL isFullscreen;
@end

@implementation DKLILiveInfoState

- (void)dealloc {
    [_timer invalidate];
    _overlayWindow.hidden = YES;
    [_capsule removeFromSuperview];
}

- (void)hideCapsule {
    self.capsule.hidden = YES;
    self.overlayWindow.hidden = YES;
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

- (void)deactivate {
    self.active = NO;
    [self.timer invalidate]; self.timer = nil;
    [self hideCapsule];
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
    UIView *capsule = [DKLILiveCapsuleView new];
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

    self.capsule = capsule;
    self.label = label;

    __weak typeof(self) weak = self;
    ((DKLILiveCapsuleView *)capsule).touchBegan = ^(CGPoint point) {
        DKLILiveInfoState *state = weak;
        if (!state) return;
        state.dragging = YES;
        state.dragStartPoint = point;
        state.dragStartOrigin = state.capsule.frame.origin;
    };
    ((DKLILiveCapsuleView *)capsule).touchMoved = ^(CGPoint point) {
        DKLILiveInfoState *state = weak;
        UIView *root = state.overlayWindow;
        if (!state || !root || !state.dragging) return;
        CGRect frame = state.capsule.frame;
        frame.origin.x = MIN(MAX(6, state.dragStartOrigin.x +
                                        point.x - state.dragStartPoint.x),
                             MAX(6, root.bounds.size.width - frame.size.width - 6));
        frame.origin.y = MIN(MAX(6, state.dragStartOrigin.y +
                                        point.y - state.dragStartPoint.y),
                             MAX(6, root.bounds.size.height - frame.size.height - 6));
        state.capsule.frame = frame;
    };
    ((DKLILiveCapsuleView *)capsule).touchEnded = ^{
        DKLILiveInfoState *state = weak;
        if (!state || !state.dragging) return;
        state.dragging = NO;
        [state savePosition];
    };
}

// 独立穿透 window（与宿主同 scene）；scene 变了就重建。
- (DKLIPassthroughWindow *)ensureOverlayWindow {
    UIWindowScene *scene = self.host.viewIfLoaded.window.windowScene;
    if (!scene) return nil;
    if (self.overlayWindow && self.overlayWindow.windowScene != scene) {
        self.overlayWindow.hidden = YES;
        self.overlayWindow = nil;
    }
    if (!self.overlayWindow) {
        DKLIPassthroughWindow *window =
            [[DKLIPassthroughWindow alloc] initWithWindowScene:scene];
        window.frame = scene.coordinateSpace.bounds;
        window.windowLevel = UIWindowLevelStatusBar + 1;
        window.backgroundColor = UIColor.clearColor;
        window.hidden = YES;
        self.overlayWindow = window;
    }
    return self.overlayWindow;
}

// 有 sheet/弹层呈现时不显示胶囊（独立 window 层级高，会盖住弹层）。
- (BOOL)hasPresentedOverlay {
    for (UIViewController *vc = self.host; vc; vc = vc.parentViewController)
        if (vc.presentedViewController) return YES;
    if (self.host.navigationController.presentedViewController) return YES;
    if (self.host.tabBarController.presentedViewController) return YES;
    return NO;
}

// 全屏判定：直播间横屏即全屏（宿主宽>高）；竖屏为非全屏。
- (BOOL)isFullscreen {
    UIView *root = self.host.viewIfLoaded;
    return root && root.bounds.size.width > root.bounds.size.height;
}

// 按文案定尺寸；位置按全屏/非全屏分别固定：该模式拖过用其持久化比例，
// 没拖过用该模式默认位（顶部居中；竖屏避开主播信息区下移，全屏贴顶）。
- (void)layoutCapsule {
    UIView *root = self.host.viewIfLoaded;
    UIView *container = self.overlayWindow ?: self.capsule.superview;
    if (!root || !container || !self.capsule || self.dragging) return;
    if (self.overlayWindow.windowScene)
        self.overlayWindow.frame =
            self.overlayWindow.windowScene.coordinateSpace.bounds;
    CGSize text = [self.label sizeThatFits:CGSizeMake(container.bounds.size.width - 40, 20)];
    CGSize size = CGSizeMake(ceil(text.width) + 24, 28);
    self.label.frame = CGRectMake(12, 0, size.width - 24, size.height);
    self.capsule.layer.cornerRadius = size.height / 2;

    CGRect bounds = container.bounds;
    CGFloat maxX = MAX(6, bounds.size.width - size.width - 6);
    CGFloat maxY = MAX(6, bounds.size.height - size.height - 6);
    BOOL full = [self isFullscreen];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSNumber *px = [defaults objectForKey:full ? DKLIKeyFullPosX : DKLIKeyPosX];
    NSNumber *py = [defaults objectForKey:full ? DKLIKeyFullPosY : DKLIKeyPosY];
    CGFloat x, y;
    if ([px isKindOfClass:NSNumber.class] && [py isKindOfClass:NSNumber.class]) {
        x = 6 + MIN(1, MAX(0, px.doubleValue)) * (maxX - 6);
        y = 6 + MIN(1, MAX(0, py.doubleValue)) * (maxY - 6);
    } else {
        x = (bounds.size.width - size.width) / 2;
        y = root.window.safeAreaInsets.top + (full ? 12 : 56);
    }
    x = MIN(maxX, MAX(6, x));
    y = MIN(maxY, MAX(6, y));
    self.capsule.frame = CGRectMake(round(x), round(y), size.width, size.height);
}

// 拖到哪只记当前模式（全屏/非全屏各一份），另一模式位置不受影响。
- (void)savePosition {
    UIView *root = self.overlayWindow;
    if (!root || !self.capsule) return;
    CGRect frame = self.capsule.frame;
    CGFloat spanX = MAX(1, root.bounds.size.width - frame.size.width - 12);
    CGFloat spanY = MAX(1, root.bounds.size.height - frame.size.height - 12);
    BOOL full = [self isFullscreen];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setDouble:MIN(1, MAX(0, (frame.origin.x - 6) / spanX))
                 forKey:full ? DKLIKeyFullPosX : DKLIKeyPosX];
    [defaults setDouble:MIN(1, MAX(0, (frame.origin.y - 6) / spanY))
                 forKey:full ? DKLIKeyFullPosY : DKLIKeyPosY];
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
        [self hideCapsule];
        DKLIApplyExactCount(nil, nil); // 人数开关关：原生位恢复约数串
        return;
    }
    if (![self hostVisible]) { [self hideCapsule]; return; }

    // 当前房间（同 VC 上下滑切房会换模型）：ID 变了就清旧房数据。
    NSString *rid = nil;
    id model = DKLIRoomModel(self.host, &rid);
    if (!rid.length) { [self hideCapsule]; return; }
    if (![rid isEqual:self.roomID]) {
        [self resetRoom];
        self.roomID = rid;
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
    if (!showCount) DKLIApplyExactCount(nil, nil);

    // 胶囊只显示时长（人数段 0.7.7.8 已去掉）。
    if (!showDuration) { [self hideCapsule]; return; }
    NSString *text;
    if (self.startTime > 0) {
        long long elapsed = MAX(0, (long long)(now - self.startTime));
        text = [NSString stringWithFormat:@"%02lld:%02lld:%02lld",
                elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60];
    } else {
        text = @"--:--:--";
    }

    if ([self hasPresentedOverlay]) { [self hideCapsule]; return; }
    [self ensureCapsule];
    DKLIPassthroughWindow *window = [self ensureOverlayWindow];
    if (!window) { [self hideCapsule]; return; }
    if (self.capsule.superview != window) [window addSubview:self.capsule];
    window.target = self.capsule;
    if (![self.label.text isEqual:text]) {
        self.label.text = text;
        self.capsule.accessibilityLabel = text;
    }
    self.capsule.hidden = NO;
    window.hidden = NO;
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
// 旋转进出全屏时 bounds 变化即重排胶囊到该模式固定位，不等 1 秒 tick。
static void DKLIViewDidLayoutSubviews(id self_, SEL _cmd) {
    if (DKLIOrigViewDidLayoutSubviews)
        ((void (*)(id, SEL))DKLIOrigViewDidLayoutSubviews)(self_, _cmd);
    DKLILiveInfoState *state = DKLIState(self_, NO);
    if (state.active && !state.capsule.hidden) [state layoutCapsule];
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

// fragment 弱引用与最近一次原生约数串：网络兜底回填、开关关时恢复都靠它。
static __weak id DKLIFragment;
static NSString *DKLIFragmentRoomID;
static NSString *DKLINativeVertical;
static NSString *DKLINativeHorizontal;
static NSInteger DKLINativeTrueValue;
static NSString *DKLIAppliedCount;   // 已写回原生位的精确值（去重）
static NSString *DKLIAppliedRoomID;

static void DKLIApplyExactCount(NSString *roomID, NSString *count) {
    if (!DKLIOrigRefreshUserCount || !DKLIFragment) return;
    if (!count.length || !DKPrefBool(DKLIKeyViewerCount)) {
        // 恢复约数串（开关关时）；没应用过精确值就不打扰原生位。
        if (!DKLIAppliedCount.length) return;
        DKLIAppliedCount = nil;
        DKLIAppliedRoomID = nil;
        if (DKLINativeVertical.length || DKLINativeHorizontal.length)
            ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
                DKLIFragment,
                NSSelectorFromString(
                    @"refreshVerticalUserCount:horizontalUserCount:trueValue:"),
                DKLINativeVertical, DKLINativeHorizontal, DKLINativeTrueValue);
        return;
    }
    // 只回填同房 fragment（fragment 房间未知时放行：它就在当前房层级里，
    // 切房后 hook 会先更新作用域；已知且不同房绝不串房）。
    if (DKLIFragmentRoomID.length && ![DKLIFragmentRoomID isEqual:roomID]) return;
    if ([DKLIAppliedCount isEqual:count] && [DKLIAppliedRoomID isEqual:roomID])
        return;
    DKLIAppliedCount = count;
    DKLIAppliedRoomID = roomID;
    ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
        DKLIFragment,
        NSSelectorFromString(
            @"refreshVerticalUserCount:horizontalUserCount:trueValue:"),
        count, count, (NSInteger)count.longLongValue);
}

static void DKLIRefreshUserCount(id self_, SEL _cmd, id vertical, id horizontal,
                                 NSInteger trueValue) {
    // 记下 fragment 与原生约数串（开关关时恢复、网络兜底回填都要用）。
    DKLIFragment = self_;
    if ([vertical isKindOfClass:NSString.class]) DKLINativeVertical = vertical;
    if ([horizontal isKindOfClass:NSString.class]) DKLINativeHorizontal = horizontal;
    DKLINativeTrueValue = trueValue;
    NSString *rid = nil;
    DKLIRoomModel((UIViewController *)self_, &rid);
    if (rid.length) DKLIFragmentRoomID = rid;
    if (trueValue > 0 && DKPrefBool(DKLIKeyViewerCount)) {
        NSString *real = [NSString stringWithFormat:@"%ld", (long)trueValue];
        if (rid.length) {
            DKLITrueCount = real;
            DKLITrueRoomID = rid;
            DKLITrueAt = NSDate.date.timeIntervalSince1970;
            DKLIAppliedCount = real;
            DKLIAppliedRoomID = rid;
        }
        if (DKLIOrigRefreshUserCount)
            ((void (*)(id, SEL, id, id, NSInteger))DKLIOrigRefreshUserCount)(
                self_, _cmd, real, real, trueValue);
        return;
    }
    DKLIAppliedCount = nil;
    DKLIAppliedRoomID = nil;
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
        // 直播框架可能晚加载：每次回前台重试，未装上的补装（已装的直接跳过）。
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification *note) { DKLIInstall(); }];
    });
}
