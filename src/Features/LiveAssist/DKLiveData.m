// DKLiveData.m — 直播间数据（基线抖音 41.7.0）
// 版本日期: 2026-12-28 18:00:00
// 接口借鉴社区同类插件（MIT）的直播数据模块：
// 原生通道 AWENetworkService + webcast 接口路径/参数；本文件为独立重写，未复制其代码。
// 开关：DYKillerLiveData（默认关）。进直播间后右侧出现「数据」入口，点开面板拉取：
// 房间详情 / 本房人气排名 / 观众贡献榜 Top20 / 粉丝团人数 / 人气 TOP 榜（节选）。
// 只走抖音原生网络层（自带登录态签名），不自建 web 通道、不带 cookie 出境。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 小工具（本文件私有）

static id ZLDGet(id obj, NSString *key) {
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

static NSString *ZLDText(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v stringValue];
    return @"";
}

// 纯数字串（可带负号），否则返回 @""。拒绝 BOOL/浮点 NSNumber。
static NSString *ZLDDigits(id v, BOOL allowNegative) {
    if ([v isKindOfClass:NSNumber.class]) {
        NSNumber *n = v;
        if ([n class] == [@YES class] || strchr("fd", [n objCType][0])) return @"";
    }
    NSString *s = ZLDText(v);
    NSUInteger start = (allowNegative && [s hasPrefix:@"-"]) ? 1 : 0;
    if (s.length <= start || s.length > 20) return @"";
    for (NSUInteger i = start; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return @"";
    }
    return s;
}

static NSString *ZLDIdentifier(id v) {
    NSString *s = ZLDDigits(v, NO);
    for (NSUInteger i = 0; i < s.length; i++)
        if ([s characterAtIndex:i] != '0') return s;
    return nil;
}

static NSDictionary *ZLDDict(id v) { return [v isKindOfClass:NSDictionary.class] ? v : @{}; }
static NSArray *ZLDArray(id v) { return [v isKindOfClass:NSArray.class] ? v : @[]; }

static NSString *ZLDGrouped(NSString *digits) {
    if (!digits.length) return @"—";
    BOOL neg = [digits hasPrefix:@"-"];
    NSString *body = neg ? [digits substringFromIndex:1] : digits;
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < body.length; i++) {
        if (i && (body.length - i) % 3 == 0) [out appendString:@","];
        [out appendFormat:@"%C", [body characterAtIndex:i]];
    }
    return neg ? [@"-" stringByAppendingString:out] : out;
}

static NSString *ZLDNum(id v) {
    NSString *d = ZLDDigits(v, YES);
    return d.length ? ZLDGrouped(d) : @"—";
}

#pragma mark - 房间 / 主播提取

static NSString *ZLDResolveRoom(id obj, NSUInteger depth, NSHashTable *seen, NSUInteger *budget) {
    if (!obj || depth > 5 || !*budget || [seen containsObject:obj]) return nil;
    (*budget)--; [seen addObject:obj];
    NSString *n = ZLDIdentifier(obj);
    if (n) return n;
    for (NSString *key in @[@"roomID", @"roomIdStr", @"roomId", @"room_id_str", @"room_id",
                            @"idStr", @"id_str", @"identifier"]) {
        n = ZLDIdentifier(ZLDGet(obj, key));
        if (n) return n;
    }
    for (NSString *key in @[@"roomModel", @"roomGuarder", @"room", @"currentRoom", @"roomConfig",
                            @"enterProcess", @"rawRoom", @"rawHTSLiveRoomModel", @"liveRoom",
                            @"roomAisle", @"originRoom"]) {
        id child = ZLDGet(obj, key);
        if (child && child != obj && (n = ZLDResolveRoom(child, depth + 1, seen, budget))) return n;
    }
    return nil;
}

static NSString *ZLDRoomID(id obj) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSUInteger budget = 64;
    return ZLDResolveRoom(obj, 0, seen, &budget);
}

// 在 host 及其父链上找房间模型，读 owner 的 uid/sec/昵称（seed，接口参数用）。
static NSDictionary *ZLDAnchorSeed(UIViewController *host, NSString *room) {
    NSMutableDictionary *seed = [@{@"uid": @"", @"sec": @"", @"name": @""} mutableCopy];
    for (UIViewController *vc = host; vc; vc = vc.parentViewController) {
        for (NSString *key in @[@"roomModel", @"room", @"currentRoom", @"liveRoom", @"roomInfo"]) {
            id model = ZLDGet(vc, key);
            if (!model || ![ZLDRoomID(model) isEqual:room]) continue;
            id owner = ZLDGet(model, @"owner") ?: ZLDGet(model, @"ownerUser");
            for (NSString *k in @[@"id_str", @"idStr", @"id_p", @"userID", @"userId", @"uid", @"id"]) {
                NSString *uid = ZLDIdentifier(ZLDGet(owner, k));
                if (uid) { seed[@"uid"] = uid; break; }
            }
            if (![seed[@"uid"] length])
                seed[@"uid"] = ZLDIdentifier(ZLDGet(model, @"ownerUserID")) ?:
                               ZLDIdentifier(ZLDGet(model, @"owner_user_id")) ?: @"";
            for (NSString *k in @[@"sec_uid", @"secUserID", @"secUid", @"secUID"]) {
                NSString *sec = ZLDText(ZLDGet(owner, k));
                if (sec.length) { seed[@"sec"] = sec; break; }
            }
            for (NSString *k in @[@"nickname", @"nickName", @"name"]) {
                NSString *name = ZLDText(ZLDGet(owner, k));
                if (name.length) { seed[@"name"] = name; break; }
            }
            if ([seed[@"uid"] length] || [seed[@"sec"] length]) return seed;
        }
    }
    return seed;
}

static NSString *ZLDSelfSecUID(void) {
    Class cls = NSClassFromString(@"AWEUserService");
    if (!cls || ![cls respondsToSelector:NSSelectorFromString(@"sharedService")]) return @"";
    @try {
        id service = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"sharedService"));
        for (NSString *sel in @[@"currentLoginUser", @"currentUser"]) {
            id user = ZLDGet(service, sel);
            NSString *sec = ZLDText(ZLDGet(user, @"secUserID"));
            if (sec.length) return sec;
        }
    } @catch (__unused NSException *e) {}
    return @"";
}

#pragma mark - 原生请求

static NSString *ZLDOrigin(void) {
    Class cls = NSClassFromString(@"IESLiveHTTPClientWrapper");
    if (cls && [cls respondsToSelector:NSSelectorFromString(@"getCurrentHostURL")]) {
        @try {
            id raw = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"getCurrentHostURL"));
            NSString *text = [raw isKindOfClass:NSURL.class] ? [(NSURL *)raw absoluteString] : ZLDText(raw);
            NSURLComponents *url = [NSURLComponents componentsWithString:text];
            NSString *host = url.host.lowercaseString;
            BOOL known = [host isEqual:@"webcast.amemv.com"] ||
                         ([host hasPrefix:@"webcast"] && [host hasSuffix:@".douyin.com"]);
            if (known && [url.scheme.lowercaseString isEqual:@"https"] && !url.user && !url.password &&
                (!url.port || url.port.integerValue == 443)) {
                url.path = @""; url.query = nil; url.fragment = nil;
                return url.string;
            }
        } @catch (__unused NSException *e) {}
    }
    return @"https://webcast.amemv.com";
}

static NSDictionary *ZLDNormalize(id response) {
    if ([response isKindOfClass:NSData.class]) {
        if ([(NSData *)response length] > 4 * 1024 * 1024) return nil;
        response = [NSJSONSerialization JSONObjectWithData:response options:0 error:NULL];
    } else if ([response isKindOfClass:NSString.class]) {
        if ([(NSString *)response length] > 4 * 1024 * 1024) return nil;
        response = [NSJSONSerialization JSONObjectWithData:[(NSString *)response dataUsingEncoding:NSUTF8StringEncoding]
                                                   options:0 error:NULL];
    }
    if (![response isKindOfClass:NSDictionary.class]) return nil;
    if (![ZLDDigits(response[@"status_code"], NO) isEqual:@"0"]) return nil;
    return response;
}

// AWENetworkService +getWithURLString:params:timeout:completion:（@( @,@,d,@ )）
// completion 为 (id response, NSError *error)。签名不符/类缺失时回调 nil，静默失败。
static void ZLDRequest(NSString *path, NSDictionary *params, void (^reply)(NSDictionary *)) {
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
    if (!ok) { if (reply) reply(nil); return; }
    __block BOOL finished = NO;
    void (^completion)(id, NSError *) = ^(id response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            if (reply) reply(error ? nil : ZLDNormalize(response));
        });
    };
    NSString *url = [ZLDOrigin() stringByAppendingString:path];
    @try {
        ((id (*)(id, SEL, id, id, double, id))objc_msgSend)(cls, sel, url, params ?: @{}, 8.0, completion);
    } @catch (__unused NSException *e) {
        if (!finished) { finished = YES; if (reply) reply(nil); }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!finished) { finished = YES; if (reply) reply(nil); }
    });
}

#pragma mark - 面板

@interface DKLiveDataPanelVC : UIViewController
@property(nonatomic, copy) NSString *room;
@property(nonatomic, copy) NSDictionary *seed;
@property(nonatomic, strong) UITextView *textView;
@property(nonatomic) NSUInteger generation;
@property(nonatomic, strong) NSTimer *timer;
- (void)refresh;
@end

@implementation DKLiveDataPanelVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"直播间数据";
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(close)];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                      target:self action:@selector(refresh)];
    self.textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textView.editable = NO;
    self.textView.backgroundColor = UIColor.clearColor;
    self.textView.textColor = UIColor.whiteColor;
    self.textView.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
    self.textView.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    [self.view addSubview:self.textView];
    [self refresh];
    __weak typeof(self) weak = self;
    self.timer = [NSTimer timerWithTimeInterval:10 repeats:YES block:^(__unused NSTimer *t) {
        [weak refresh];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)dealloc { [_timer invalidate]; }

- (void)refresh {
    if (!self.room.length) { self.textView.text = @"未取得直播间 ID"; return; }
    NSUInteger gen = ++self.generation;
    NSString *room = self.room;
    NSString *uid = self.seed[@"uid"] ?: @"";
    NSString *sec = self.seed[@"sec"] ?: @"";
    NSMutableDictionary *sections = [NSMutableDictionary new];
    __block NSInteger pending = 0;
    __weak typeof(self) weak = self;

    void (^done)(NSString *, NSString *) = ^(NSString *key, NSString *text) {
        DKLiveDataPanelVC *panel = weak;
        if (!panel || gen != panel.generation) return;
        if (text.length) sections[key] = text;
        if (--pending > 0 && sections.count < 2) return;
        NSMutableString *out = [NSMutableString string];
        for (NSString *k in @[@"room", @"rank", @"audience", @"club", @"hot"])
            if (sections[k]) [out appendFormat:@"%@\n\n", sections[k]];
        if (!out.length) [out appendString:pending > 0 ? @"正在读取…" : @"未取得数据（接口无回执或未登录），点左上角刷新重试"];
        else if (pending > 0) [out appendString:@"（其余数据读取中…）"];
        NSDateFormatter *f = [NSDateFormatter new];
        f.dateFormat = @"HH:mm:ss";
        [out appendFormat:@"\n更新于 %@ · 每 10 秒自动刷新", [f stringFromDate:NSDate.date]];
        panel.textView.text = out;
    };

    // 1) 房间详情
    pending++;
    NSMutableDictionary *roomParams = [@{@"room_id": room} mutableCopy];
    if (uid.length) roomParams[@"anchor_id"] = uid;
    if (sec.length) roomParams[@"sec_anchor_id"] = sec;
    ZLDRequest(@"/webcast/room/info/", roomParams, ^(NSDictionary *resp) {
        NSDictionary *data = ZLDDict(resp[@"data"]);
        if ([data[@"room"] isKindOfClass:NSDictionary.class]) data = data[@"room"];
        else if ([data[@"data"] isKindOfClass:NSArray.class]) data = ZLDDict([data[@"data"] firstObject]);
        if (!data.count) { done(@"room", nil); return; }
        NSDictionary *owner = ZLDDict(data[@"owner"]);
        NSDictionary *stats = ZLDDict(data[@"stats"]);
        NSString *online = ZLDDigits(data[@"user_count"], NO);
        if (!online.length) online = ZLDDigits(stats[@"user_count"], NO);
        NSMutableString *s = [NSMutableString stringWithFormat:@"【房间】%@",
            ZLDText(owner[@"nickname"]).length ? owner[@"nickname"] : (weak.seed[@"name"] ?: @"")];
        if (ZLDText(data[@"title"]).length) [s appendFormat:@"\n标题：%@", data[@"title"]];
        [s appendFormat:@"\n在线：%@　累计观看：%@　点赞：%@",
            ZLDNum(online), ZLDNum(stats[@"total_user"]), ZLDNum(data[@"like_count"])];
        NSString *follow = ZLDDigits(stats[@"follow_count"], NO);
        if (follow.length) [s appendFormat:@"\n本场新增关注：%@", ZLDGrouped(follow)];
        long long start = [ZLDDigits(data[@"create_time"], NO) longLongValue];
        if (start > 0) {
            long long elapsed = (long long)NSDate.date.timeIntervalSince1970 - start;
            if (elapsed >= 0 && elapsed < 7 * 86400)
                [s appendFormat:@"\n已开播：%lld:%02lld:%02lld",
                    elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60];
        }
        // 回填 anchor（seed 没取到时）
        NSString *ownerUID = ZLDIdentifier(owner[@"id_str"]) ?: ZLDIdentifier(owner[@"id"]);
        if (ownerUID && ![weak.seed[@"uid"] length]) {
            NSMutableDictionary *seed = [weak.seed mutableCopy] ?: [NSMutableDictionary new];
            seed[@"uid"] = ownerUID;
            if (ZLDText(owner[@"sec_uid"]).length) seed[@"sec"] = owner[@"sec_uid"];
            weak.seed = seed;
        }
        done(@"room", s);
    });

    // 2) 本房人气排名（hour_detail）
    pending++;
    NSMutableDictionary *rankParams = [@{@"room_id": room, @"ranklist_type": @"3"} mutableCopy];
    if (uid.length) rankParams[@"anchor_id"] = uid;
    if (sec.length) rankParams[@"sec_anchor_id"] = sec;
    NSString *selfSec = ZLDSelfSecUID();
    if (selfSec.length) rankParams[@"sec_user_id"] = selfSec;
    ZLDRequest(@"/webcast/ranklist/hour_detail/", rankParams, ^(NSDictionary *resp) {
        NSArray *ranks = ZLDArray(ZLDDict(resp[@"data"])[@"ranks"]);
        if (!ranks.count) { done(@"rank", nil); return; }
        NSMutableString *s = [NSMutableString stringWithString:@"【人气榜 · 本小时】"];
        NSUInteger shown = 0;
        for (id raw in ranks) {
            NSDictionary *row = ZLDDict(raw);
            NSDictionary *user = ZLDDict(row[@"user"] ?: row[@"simple_user"]);
            NSString *rowUID = ZLDIdentifier(user[@"id_str"]) ?: ZLDIdentifier(user[@"id"]);
            BOOL mine = uid.length && [rowUID isEqual:uid];
            if (!mine && shown >= 10) continue;
            NSString *score = ZLDText(row[@"score_str"]);
            if (!score.length) score = ZLDNum(row[@"score"]);
            NSString *help = ZLDText(row[@"contributor_text"]);
            if (!help.length && ZLDDigits(row[@"contributor_count"], NO).length)
                help = [ZLDNum(row[@"contributor_count"]) stringByAppendingString:@"人助力"];
            [s appendFormat:@"\n%@%@. %@　人气 %@%@",
                mine ? @"▶ " : @"", ZLDNum(row[@"rank"] ?: row[@"index"]),
                ZLDText(user[@"nickname"]).length ? user[@"nickname"] : @"—",
                score, help.length ? [@"　" stringByAppendingString:help] : @""];
            shown++;
            if (shown >= 11) break;
        }
        done(@"rank", s);
    });

    // 3) 观众贡献榜 Top20（rank_type=30）
    pending++;
    NSMutableDictionary *audParams = [@{@"room_id": room, @"rank_type": @"30", @"count": @"20",
                                        @"offset": @"0", @"req_from": @"2"} mutableCopy];
    if (uid.length) audParams[@"anchor_id"] = uid;
    if (sec.length) audParams[@"sec_anchor_id"] = sec;
    ZLDRequest(@"/webcast/ranklist/audience/", audParams, ^(NSDictionary *resp) {
        NSArray *ranks = ZLDArray(ZLDDict(resp[@"data"])[@"ranks"]);
        if (!ranks.count) { done(@"audience", nil); return; }
        NSMutableString *s = [NSMutableString stringWithString:@"【观众贡献榜 Top20】"];
        for (id raw in ranks) {
            NSDictionary *row = ZLDDict(raw);
            NSDictionary *user = ZLDDict(row[@"user"] ?: row[@"simple_user"]);
            BOOL hidden = NO;
            for (NSString *flag in @[@"is_hidden", @"isHidden", @"profile_hidden", @"score_hidden"])
                if ([ZLDText(row[flag]) boolValue] || [ZLDText(user[flag]) boolValue]) hidden = YES;
            NSString *score = ZLDDigits(row[@"score"], NO);
            if (!score.length) score = ZLDDigits(row[@"exactly_score"], NO);
            NSString *desc = ZLDText(row[@"score_description"]);
            [s appendFormat:@"\n%@. %@　%@",
                ZLDNum(row[@"rank"]),
                hidden ? @"隐身用户" : (ZLDText(user[@"nickname"]).length ? user[@"nickname"] : @"—"),
                hidden ? @"未公开" : (score.length ? ZLDGrouped(score) : (desc.length ? desc : @"未公开"))];
        }
        done(@"audience", s);
    });

    // 4) 粉丝团人数
    if (uid.length) {
        pending++;
        NSMutableDictionary *clubParams = [@{@"room_id": room, @"anchor_id": uid,
                                             @"open": @1, @"source": @1} mutableCopy];
        if (sec.length) clubParams[@"sec_anchor_id"] = sec;
        ZLDRequest(@"/webcast/fansclub/homepage/", clubParams, ^(NSDictionary *resp) {
            NSDictionary *club = ZLDDict(ZLDDict(resp[@"data"])[@"club_info"]);
            NSString *count = ZLDDigits(club[@"total_fans_count"], NO);
            done(@"club", count.length
                ? [NSString stringWithFormat:@"【粉丝团】总人数 %@", ZLDGrouped(count)] : nil);
        });
    }

    // 5) 人气 TOP 榜节选
    pending++;
    ZLDRequest(@"/webcast/ranklist/hot", @{@"aid": @"6383"}, ^(NSDictionary *resp) {
        NSArray *ranks = ZLDArray(ZLDDict(resp[@"data"])[@"ranks"]);
        if (!ranks.count) { done(@"hot", nil); return; }
        NSMutableString *s = [NSMutableString stringWithString:@"【人气 TOP10】"];
        NSUInteger i = 0;
        for (id raw in ranks) {
            if (i++ >= 10) break;
            NSDictionary *row = ZLDDict(raw);
            NSDictionary *user = ZLDDict(row[@"user"] ?: row[@"simple_user"]);
            NSDictionary *roomInfo = ZLDDict(row[@"room"]);
            NSString *score = ZLDText(row[@"score_str"]);
            if (!score.length) score = ZLDNum(row[@"score"]);
            [s appendFormat:@"\n%@. %@　人气 %@　在线 %@",
                ZLDNum(row[@"rank"] ?: row[@"index"]),
                ZLDText(user[@"nickname"]).length ? user[@"nickname"] : @"—",
                score, ZLDNum(roomInfo[@"user_count"])];
        }
        done(@"hot", s);
    });

    if (self.textView.text.length == 0) self.textView.text = @"正在读取…";
}

@end

#pragma mark - 入口按钮 / 生命周期

@interface DKLiveDataManager : NSObject
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, copy) NSString *room;
@property(nonatomic, strong) UIButton *entry;
@property(nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)bindHost:(UIViewController *)host room:(NSString *)room;
- (void)unbindHost:(UIViewController *)host;
@end

@implementation DKLiveDataManager

+ (instancetype)shared {
    static DKLiveDataManager *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [DKLiveDataManager new]; });
    return m;
}

- (void)bindHost:(UIViewController *)host room:(NSString *)room {
    if (!host || !room.length) return;
    self.host = host;
    self.room = room;
    [self tick];
    if (!self.timer) {
        __weak typeof(self) weak = self;
        self.timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *t) {
            [weak tick];
        }];
        [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    }
}

- (void)unbindHost:(UIViewController *)host {
    if (self.host != host) return;
    [self.entry removeFromSuperview];
    self.entry = nil;
    self.host = nil;
    self.room = nil;
    [self.timer invalidate];
    self.timer = nil;
}

- (void)tick {
    UIViewController *host = self.host;
    BOOL show = host && DKPrefBool(@"DYKillerLiveData") &&
                UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
                host.viewIfLoaded.window && !host.presentedViewController;
    if (!show) { self.entry.hidden = YES; return; }
    // 房间可能已切换（上下滑换房复用同一 VC），以当前模型为准
    NSString *current = ZLDRoomID(host);
    if (current.length) self.room = current;
    if (!self.entry) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:@"数据" forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.55];
        b.layer.cornerRadius = 18;
        b.frame = CGRectMake(-100, -100, 52, 36);  // 屏外初始位，tick 里再定位到右侧
        [b addTarget:self action:@selector(openPanel) forControlEvents:UIControlEventTouchUpInside];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(drag:)];
        [b addGestureRecognizer:pan];
        self.entry = b;
    }
    if (self.entry.superview != host.view) [host.view addSubview:self.entry];
    if (CGRectIsEmpty(self.entry.frame) || !CGRectIntersectsRect(host.view.bounds, self.entry.frame)) {
        CGFloat w = host.view.bounds.size.width, h = host.view.bounds.size.height;
        self.entry.center = CGPointMake(w - 36, h * 0.62);
    }
    self.entry.hidden = NO;
    [host.view bringSubviewToFront:self.entry];
}

- (void)drag:(UIPanGestureRecognizer *)pan {
    UIView *v = pan.view;
    CGPoint move = [pan translationInView:v.superview];
    v.center = CGPointMake(v.center.x + move.x, v.center.y + move.y);
    [pan setTranslation:CGPointZero inView:v.superview];
}

- (void)openPanel {
    UIViewController *host = self.host;
    if (!host || host.presentedViewController || !self.room.length) return;
    DKLiveDataPanelVC *panel = [DKLiveDataPanelVC new];
    panel.room = self.room;
    panel.seed = ZLDAnchorSeed(host, self.room);
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [host presentViewController:nav animated:YES completion:nil];
}

@end

#pragma mark - Hook 安装

static IMP ZLDOrigViewDidAppear, ZLDOrigViewDidDisappear, ZLDOrigDidEnterRoom, ZLDOrigRoomDidBecomeActive;

static void ZLDViewDidAppear(id self_, SEL _cmd, BOOL animated) {
    if (ZLDOrigViewDidAppear) ((void (*)(id, SEL, BOOL))ZLDOrigViewDidAppear)(self_, _cmd, animated);
    NSString *room = ZLDRoomID(self_);
    if (room.length) [[DKLiveDataManager shared] bindHost:self_ room:room];
}

static void ZLDViewDidDisappear(id self_, SEL _cmd, BOOL animated) {
    if (ZLDOrigViewDidDisappear) ((void (*)(id, SEL, BOOL))ZLDOrigViewDidDisappear)(self_, _cmd, animated);
    [[DKLiveDataManager shared] unbindHost:self_];
}

static void ZLDDidEnterRoom(id self_, SEL _cmd, id room) {
    if (ZLDOrigDidEnterRoom) ((void (*)(id, SEL, id))ZLDOrigDidEnterRoom)(self_, _cmd, room);
    NSString *roomID = ZLDRoomID(room) ?: ZLDRoomID(self_);
    if (roomID.length) [[DKLiveDataManager shared] bindHost:self_ room:roomID];
}

static void ZLDRoomDidBecomeActive(id self_, SEL _cmd, id room) {
    if (ZLDOrigRoomDidBecomeActive) ((void (*)(id, SEL, id))ZLDOrigRoomDidBecomeActive)(self_, _cmd, room);
    NSString *roomID = ZLDRoomID(room) ?: ZLDRoomID(self_);
    if (roomID.length) [[DKLiveDataManager shared] bindHost:self_ room:roomID];
}

// 只在类/方法存在且签名吻合时安装；类未加载时等下次 App 变 active 再试。
static BOOL ZLDInstallOne(NSString *selName, IMP imp, IMP *orig, const char *argType) {
    if (*orig) return YES;
    Class cls = NSClassFromString(@"IESLiveAudienceViewController");
    SEL sel = NSSelectorFromString(selName);
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char ret[8] = {0}, arg[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    method_getArgumentType(m, 2, arg, sizeof(arg));
    if (ret[0] != 'v' || !strchr(argType, arg[0])) return NO;
    DKLAHook(@"IESLiveAudienceViewController", sel, imp, orig);
    return *orig != NULL;
}

static void ZLDInstall(void) {
    ZLDInstallOne(@"viewDidAppear:", (IMP)ZLDViewDidAppear, &ZLDOrigViewDidAppear, "Bc");
    ZLDInstallOne(@"viewDidDisappear:", (IMP)ZLDViewDidDisappear, &ZLDOrigViewDidDisappear, "Bc");
    ZLDInstallOne(@"didEnterRoom:", (IMP)ZLDDidEnterRoom, &ZLDOrigDidEnterRoom, "@");
    ZLDInstallOne(@"roomDidBecomeActive:", (IMP)ZLDRoomDidBecomeActive, &ZLDOrigRoomDidBecomeActive, "@");
}

__attribute__((constructor)) static void DKLiveDataInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        ZLDInstall();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *n) { ZLDInstall(); }];
    });
}
