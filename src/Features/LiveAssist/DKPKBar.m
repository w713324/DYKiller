// DKPKBar.m — PK 进度条（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:22:16
// 接口借鉴社区同类插件（MIT）的 PK 条模块：
// 原生 IM 推送 method/字段号、官方 PK 条无障碍标签与红蓝轨道几何；本文件为独立重写。
// 开关：DYKillerLivePKBar（默认关）。独立工作：自己 hook 原生 IM 分发取比分，
// 自己扫描官方 PK 条定位；取不到比分或找不到官方条时静默隐藏，不弹任何提示。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <zlib.h>

#pragma mark - 小工具（本文件私有）

static id ZPKGet(id obj, NSString *key) {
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

static NSString *ZPKText(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v stringValue];
    return @"";
}

static NSString *ZPKDigits(id v, BOOL allowNegative) {
    if ([v isKindOfClass:NSNumber.class] &&
        ([v class] == [@YES class] || strchr("fd", [(NSNumber *)v objCType][0]))) return @"";
    NSString *s = ZPKText(v);
    NSUInteger start = (allowNegative && [s hasPrefix:@"-"]) ? 1 : 0;
    if (s.length <= start || s.length > 20) return @"";
    for (NSUInteger i = start; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return @"";
    }
    return s;
}

static NSString *ZPKIdentifier(id v) {
    NSString *s = ZPKDigits(v, NO);
    for (NSUInteger i = 0; i < s.length; i++)
        if ([s characterAtIndex:i] != '0') return s;
    return nil;
}

// 比分串转 long long 并限幅：数字串可长达 20 位，直接 longLongValue
// 会溢出；幅值钳到 4e18，两边作差仍在 int64 范围内不溢出。
static long long ZPKClampedScore(NSString *digits) {
    const long long cap = 4000000000000000000LL;
    if (!digits.length) return 0;
    BOOL neg = [digits hasPrefix:@"-"];
    long long value = 0;
    for (NSUInteger i = neg ? 1 : 0; i < digits.length; i++) {
        unichar c = [digits characterAtIndex:i];
        if (c < '0' || c > '9') break;
        long long digit = c - '0';
        if (value > (cap - digit) / 10) { value = cap; break; }
        value = value * 10 + digit;
    }
    return neg ? -value : value;
}

static NSString *ZPKGrouped(NSString *digits) {
    if (!digits.length) return @"";
    BOOL neg = [digits hasPrefix:@"-"];
    NSString *body = neg ? [digits substringFromIndex:1] : digits;
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < body.length; i++) {
        if (i && (body.length - i) % 3 == 0) [out appendString:@","];
        [out appendFormat:@"%C", [body characterAtIndex:i]];
    }
    return neg ? [@"-" stringByAppendingString:out] : out;
}

#pragma mark - 房间 / 主播提取

static NSString *ZPKResolveRoom(id obj, NSUInteger depth, NSHashTable *seen, NSUInteger *budget) {
    if (!obj || depth > 5 || !*budget || [seen containsObject:obj]) return nil;
    (*budget)--; [seen addObject:obj];
    NSString *n = ZPKIdentifier(obj);
    if (n) return n;
    for (NSString *key in @[@"roomID", @"roomIdStr", @"roomId", @"room_id_str", @"room_id",
                            @"idStr", @"id_str", @"identifier"]) {
        n = ZPKIdentifier(ZPKGet(obj, key));
        if (n) return n;
    }
    for (NSString *key in @[@"roomModel", @"roomGuarder", @"room", @"currentRoom", @"roomConfig",
                            @"enterProcess", @"rawRoom", @"rawHTSLiveRoomModel", @"liveRoom",
                            @"roomAisle", @"originRoom"]) {
        id child = ZPKGet(obj, key);
        if (child && child != obj && (n = ZPKResolveRoom(child, depth + 1, seen, budget))) return n;
    }
    return nil;
}

static NSString *ZPKRoomID(id obj) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSUInteger budget = 64;
    return ZPKResolveRoom(obj, 0, seen, &budget);
}

static NSString *ZPKAnchorUID(UIViewController *host, NSString *room) {
    for (UIViewController *vc = host; vc; vc = vc.parentViewController) {
        for (NSString *key in @[@"roomModel", @"room", @"currentRoom", @"liveRoom", @"roomInfo"]) {
            id model = ZPKGet(vc, key);
            if (!model || ![ZPKRoomID(model) isEqual:room]) continue;
            id owner = ZPKGet(model, @"owner") ?: ZPKGet(model, @"ownerUser");
            for (NSString *k in @[@"id_str", @"idStr", @"id_p", @"userID", @"userId", @"uid", @"id"]) {
                NSString *uid = ZPKIdentifier(ZPKGet(owner, k));
                if (uid) return uid;
            }
            NSString *uid = ZPKIdentifier(ZPKGet(model, @"ownerUserID")) ?:
                            ZPKIdentifier(ZPKGet(model, @"owner_user_id"));
            if (uid) return uid;
        }
    }
    return nil;
}

#pragma mark - Protobuf 极简解析（字段号 -> 值数组，varint 为 NSNumber，bytes 为 NSData）

static BOOL ZPKVarint(const uint8_t *b, NSUInteger n, NSUInteger *i, uint64_t *out) {
    uint64_t x = 0;
    for (unsigned s = 0; s < 70; s += 7) {
        if (*i >= n) return NO;
        uint8_t c = b[(*i)++];
        if (s == 63 && (c & 254)) return NO;
        x |= (uint64_t)(c & 127) << s;
        if (!(c & 128)) { *out = x; return YES; }
    }
    return NO;
}

static NSDictionary *ZPKProto(NSData *data) {
    if (![data isKindOfClass:NSData.class] || data.length > 4 * 1024 * 1024) return nil;
    const uint8_t *b = data.bytes;
    NSUInteger i = 0, count = 0;
    NSMutableDictionary *m = [NSMutableDictionary new];
    while (i < data.length) {
        uint64_t tag = 0, v = 0;
        if (++count > 20000 || !ZPKVarint(b, data.length, &i, &tag) ||
            !(tag >> 3) || (tag >> 3) > 0x1fffffff) return nil;
        id item = nil;
        unsigned wire = tag & 7;
        if (wire == 0) {
            if (!ZPKVarint(b, data.length, &i, &v)) return nil;
            item = @(v);
        } else if (wire == 2) {
            if (!ZPKVarint(b, data.length, &i, &v) || v > data.length - i) return nil;
            item = [data subdataWithRange:NSMakeRange(i, (NSUInteger)v)];
            i += (NSUInteger)v;
        } else if (wire == 1 || wire == 5) {
            NSUInteger len = wire == 1 ? 8 : 4;
            if (len > data.length - i) return nil;
            i += len;
            continue;
        } else return nil;
        NSNumber *key = @(tag >> 3);
        if (!m[key]) m[key] = [NSMutableArray new];
        [m[key] addObject:item];
    }
    return m;
}

static NSData *ZPKProtoBytes(NSDictionary *m, NSUInteger f) {
    id v = [m[@(f)] firstObject];
    return [v isKindOfClass:NSData.class] ? v : nil;
}
static NSString *ZPKProtoText(NSDictionary *m, NSUInteger f) {
    NSData *d = ZPKProtoBytes(m, f);
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"" : @"";
}
static NSString *ZPKProtoInt(NSDictionary *m, NSUInteger f) {
    id v = [m[@(f)] firstObject];
    return ZPKDigits([v isKindOfClass:NSData.class] ? ZPKProtoText(m, f) : v, NO);
}
static NSString *ZPKProtoSigned(NSDictionary *m, NSUInteger f) {
    id v = [m[@(f)] firstObject];
    if ([v isKindOfClass:NSData.class]) return ZPKDigits(ZPKProtoText(m, f), YES);
    NSString *bits = ZPKDigits(v, NO);
    if (!bits.length) return @"";
    uint64_t raw = strtoull(bits.UTF8String, NULL, 10);
    int64_t score = raw > (uint64_t)INT64_MAX ? -1 - (int64_t)(UINT64_MAX - raw) : (int64_t)raw;
    return [@(score) stringValue];
}

static NSData *ZPKInflate(NSData *data) {
    if (!data.length || data.length > 4 * 1024 * 1024) return nil;
    const uint8_t *p = data.bytes;
    if (data.length < 2 || p[0] != 31 || p[1] != 139) return data;
    z_stream z = {0};
    z.next_in = (Bytef *)data.bytes;
    z.avail_in = (uInt)data.length;
    if (inflateInit2(&z, 31) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData new];
    int rc = Z_OK;
    while (rc == Z_OK) {
        uint8_t buf[16384];
        z.next_out = buf;
        z.avail_out = sizeof(buf);
        rc = inflate(&z, Z_NO_FLUSH);
        [out appendBytes:buf length:sizeof(buf) - z.avail_out];
        if (out.length > 4 * 1024 * 1024) { rc = Z_MEM_ERROR; break; }
    }
    BOOL ok = rc == Z_STREAM_END && !z.avail_in;
    inflateEnd(&z);
    return ok ? out : nil;
}

// 团战消息字段号靠运行时 protobuf descriptor 查（类名/字段名来自 社区同类插件 摸到的接口）。
static NSUInteger ZPKField(NSString *type, NSString *name) {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary new];
    NSString *key = [NSString stringWithFormat:@"%@.%@", type, name];
    NSNumber *cached = cache[key];
    if (cached) return cached.unsignedIntegerValue;
    NSUInteger n = 0;
    Class cls = NSClassFromString(type);
    @try {
        id desc = [cls respondsToSelector:@selector(descriptor)]
            ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(descriptor)) : nil;
        id field = [desc respondsToSelector:@selector(fieldWithName:)]
            ? ((id (*)(id, SEL, id))objc_msgSend)(desc, @selector(fieldWithName:), name) : nil;
        if ([field respondsToSelector:@selector(number)])
            n = ((unsigned int (*)(id, SEL))objc_msgSend)(field, @selector(number));
    } @catch (__unused NSException *e) {}
    if (n) cache[key] = @(n); // field=0 是失败（类/descriptor 未就绪），不永久缓存，允许下次重试
    return n;
}

#pragma mark - 官方 PK 条扫描

@interface DKPKNodes : NSObject
@property(nonatomic, weak) UIView *bar, *mine, *other, *left, *right;
@end
@implementation DKPKNodes
@end

static BOOL ZPKVisible(UIView *view, UIView *host) {
    if (!host.window || !view || ![view isDescendantOfView:host]) return NO;
    for (UIView *v = view; v && v != host; v = v.superview)
        if (v.hidden || v.alpha < 0.02) return NO;
    CGRect rect = [view convertRect:view.bounds toView:host];
    return CGRectIntersectsRect(host.bounds, rect);
}

static BOOL ZPKSideLabel(NSString *text, BOOL right) {
    if (!text.length || text.length > 96) return NO;
    NSString *compact = [[[text componentsSeparatedByCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""] uppercaseString];
    NSArray *prefixes = right
        ? @[@"对方PK值", @"对方队伍PK值", @"对方战队PK值", @"对方PK总值"]
        : @[@"己方PK值", @"己方队伍PK值", @"己方战队PK值", @"己方PK总值", @"我方PK值"];
    for (NSString *p in prefixes) if ([compact hasPrefix:p]) return YES;
    return NO;
}

// 无障碍标签里若带纯数字尾巴（如「己方PK值12345」「对方PK值1.2万」）可作兜底比分。
static NSString *ZPKLabelScore(NSString *text, BOOL right) {
    if (!ZPKSideLabel(text, right)) return nil;
    NSString *compact = [[text componentsSeparatedByCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    NSRange r = [compact rangeOfString:@"PK值"];
    if (r.location == NSNotFound) return nil;
    NSString *tail = [compact substringFromIndex:r.location + r.length];
    tail = [tail stringByReplacingOccurrencesOfString:@"," withString:@""];
    double mult = 1;
    if ([tail hasSuffix:@"万"]) { mult = 10000; tail = [tail substringToIndex:tail.length - 1]; }
    else if ([tail hasSuffix:@"亿"]) { mult = 100000000; tail = [tail substringToIndex:tail.length - 1]; }
    if (!tail.length || tail.length > 16) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."];
    if ([tail rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;
    double v = tail.doubleValue * mult;
    if (v < 0 || v > 9e15) return nil;
    return [@((long long)llround(v)) stringValue];
}

static double ZPKSeam(CGRect bounds, CGRect l, CGRect r) {
    CGFloat y = CGRectGetMidY(bounds), h = CGRectGetHeight(bounds), x = CGRectGetMinX(bounds);
    if (fabs(CGRectGetMidY(l) - y) > 2 || fabs(CGRectGetMidY(r) - y) > 2 ||
        fabs(CGRectGetHeight(l) - h) > 2 || fabs(CGRectGetHeight(r) - h) > 2) return NAN;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat left = CGRectGetMinX(l) - x, leftEnd = CGRectGetMaxX(l) - x;
    CGFloat right = CGRectGetMinX(r) - x, rightEnd = CGRectGetMaxX(r) - x;
    if (!(width > 0 && fabs(left) <= 2 && fabs(width - rightEnd) <= 2 &&
          leftEnd > left && rightEnd > right && leftEnd < width && right > 0 &&
          right - leftEnd <= 2 && leftEnd - right <= fmin(40, width * 0.18))) return NAN;
    return (leftEnd + right) * 0.5 + x;
}

static BOOL ZPKTrack(DKPKNodes *nodes, UIView *track, Class lynx, unsigned depth) {
    if (depth > 5 || track.subviews.count > 32) return NO;
    UIView *bar = nodes.bar, *left = nil, *right = nil;
    CGRect bounds = bar.bounds;
    CGRect frame = [track convertRect:track.bounds toView:bar];
    if (fabs(frame.size.width - bounds.size.width) > 2 ||
        fabs(frame.size.height - bounds.size.height) > 2) return NO;
    for (UIView *v in track.subviews) {
        if (![v isKindOfClass:lynx] || v.hidden || v.alpha < 0.02 || CGRectIsEmpty(v.bounds) ||
            [nodes.mine isDescendantOfView:v] || [nodes.other isDescendantOfView:v]) continue;
        CGRect part = [v convertRect:v.bounds toView:bar];
        if (fabs(part.size.height - bounds.size.height) > 2 ||
            fabs(CGRectGetMidY(part) - CGRectGetMidY(bounds)) > 2) continue;
        BOOL start = fabs(CGRectGetMinX(part) - CGRectGetMinX(bounds)) <= 2;
        BOOL end = fabs(CGRectGetMaxX(part) - CGRectGetMaxX(bounds)) <= 2;
        if (start == end) continue;
        if ((start && left) || (end && right)) return NO;
        if (start) left = v; else right = v;
    }
    if (left && right && isfinite(ZPKSeam(bounds,
            [left convertRect:left.bounds toView:bar],
            [right convertRect:right.bounds toView:bar]))) {
        nodes.left = left; nodes.right = right;
        return YES;
    }
    for (UIView *v in track.subviews)
        if ([v isKindOfClass:lynx] && v != nodes.mine && v != nodes.other &&
            !v.hidden && v.alpha >= 0.02 && ZPKTrack(nodes, v, lynx, depth + 1)) return YES;
    return NO;
}

static DKPKNodes *ZPKPair(UIView *mine, UIView *other, UIView *stopAt, Class lynx) {
    UIView *bar = mine.superview;
    while (bar && bar != stopAt && ![other isDescendantOfView:bar]) bar = bar.superview;
    if (!bar || bar == stopAt || bar == other || ![bar isKindOfClass:lynx] ||
        bar.bounds.size.height < 10 || bar.bounds.size.height > 44 ||
        bar.bounds.size.width < bar.bounds.size.height * 5) return nil;
    CGRect l = [mine convertRect:mine.bounds toView:bar];
    CGRect r = [other convertRect:other.bounds toView:bar];
    if (CGRectGetMinX(l) >= CGRectGetMidX(bar.bounds) ||
        CGRectGetMaxX(r) <= CGRectGetMidX(bar.bounds)) return nil;
    DKPKNodes *nodes = [DKPKNodes new];
    nodes.mine = mine; nodes.other = other; nodes.bar = bar;
    return ZPKTrack(nodes, bar, lynx, 0) ? nodes : nil;
}

static DKPKNodes *ZPKFind(UIView *host) {
    if (!host.window) return nil;
    Class card = NSClassFromString(@"AnnieLiveBizAnnieXCardView");
    Class root = NSClassFromString(@"LynxView");
    Class lynx = NSClassFromString(@"UILynxView");
    if (!lynx) return nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:host];
    NSUInteger budget = 2600;
    while (stack.count && budget) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        budget--;
        if (v.hidden || v.alpha < 0.02) continue;
        if (![v isKindOfClass:root] && ![v isKindOfClass:card] && ![v isKindOfClass:lynx]) {
            [stack addObjectsFromArray:v.subviews];
            continue;
        }
        if (!ZPKVisible(v, host)) continue;
        // 在这棵 Lynx 树里找己方/对方标签
        NSMutableArray<UIView *> *parts = [NSMutableArray arrayWithObject:v];
        NSMutableArray *a = [NSMutableArray new], *b = [NSMutableArray new];
        NSUInteger limit = 400;
        while (parts.count && budget && limit) {
            UIView *part = parts.lastObject;
            [parts removeLastObject];
            budget--; limit--;
            if (part.hidden || part.alpha < 0.02) continue;
            if ([part isKindOfClass:lynx]) {
                if (ZPKSideLabel(part.accessibilityLabel, NO) && a.count < 4) [a addObject:part];
                else if (ZPKSideLabel(part.accessibilityLabel, YES) && b.count < 4) [b addObject:part];
            }
            [parts addObjectsFromArray:part.subviews];
        }
        for (UIView *mine in a) for (UIView *other in b) {
            DKPKNodes *nodes = ZPKPair(mine, other, v.superview, lynx);
            if (nodes && ZPKVisible(nodes.bar, host)) return nodes;
        }
    }
    return nil;
}

static double ZPKSeamNow(DKPKNodes *nodes) {
    UIView *bar = nodes.bar, *l = nodes.left, *r = nodes.right;
    if (!l || !r || l.hidden || r.hidden || l.alpha < 0.02 || r.alpha < 0.02 ||
        l.superview != r.superview || ![l isDescendantOfView:bar]) return NAN;
    CALayer *bp = bar.layer.presentationLayer;
    CALayer *lp = l.layer.presentationLayer, *rp = r.layer.presentationLayer;
    if (bp && lp && rp) {
        BOOL inBar = NO;
        for (CALayer *p = lp; p; p = p.superlayer) if (p == bp) { inBar = YES; break; }
        if (inBar) {
            inBar = NO;
            for (CALayer *p = rp; p; p = p.superlayer) if (p == bp) { inBar = YES; break; }
        }
        if (inBar) return ZPKSeam(bp.bounds,
                                  [lp convertRect:lp.bounds toLayer:bp],
                                  [rp convertRect:rp.bounds toLayer:bp]);
    }
    return ZPKSeam(bar.bounds,
                   [l convertRect:l.bounds toView:bar],
                   [r convertRect:r.bounds toView:bar]);
}

#pragma mark - Overlay

@interface DKPKOverlay : UIView
@property(nonatomic, strong) DKPKNodes *nodes;
@property(nonatomic, strong) UILabel *mineLabel, *otherLabel, *gapLabel;
- (void)updateLeft:(NSString *)left right:(NSString *)right gap:(NSString *)gap;
- (void)tick:(CADisplayLink *)link;
@end

@implementation DKPKOverlay

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        for (NSString *name in @[@"mineLabel", @"otherLabel", @"gapLabel"]) {
            UILabel *label = [UILabel new];
            label.userInteractionEnabled = NO;
            label.isAccessibilityElement = NO;
            label.textColor = UIColor.whiteColor;
            label.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.55];
            label.clipsToBounds = YES;
            label.adjustsFontSizeToFitWidth = YES;
            label.minimumScaleFactor = 0.7;
            label.textAlignment = NSTextAlignmentCenter;
            [self setValue:label forKey:name];
            [self addSubview:label];
        }
        self.mineLabel.font = self.otherLabel.font =
            [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
        self.gapLabel.font =
            [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightSemibold];
    }
    return self;
}

- (void)updateLeft:(NSString *)left right:(NSString *)right gap:(NSString *)gap {
    UIView *bar = self.nodes.bar;
    if (!bar) return;
    [UIView performWithoutAnimation:^{
        // 数值行放在 PK 条上方（条顶上方 2pt），不压在进度条上。
        // overlay 挂在 host.view 上，由 tick 按 bar 当前位置逐帧对齐，避免 Lynx 容器裁剪。
        CGFloat h = 16;
        CGFloat w = bar.bounds.size.width;
        CGRect r = self.superview ? [bar convertRect:bar.bounds toView:self.superview] : bar.frame;
        self.frame = CGRectMake(r.origin.x, r.origin.y - h - 2, w, h);
        self.bounds = CGRectMake(0, 0, w, h);
        self.mineLabel.text = ZPKGrouped(left);
        self.otherLabel.text = ZPKGrouped(right);
        self.gapLabel.text = ZPKGrouped(gap);
        CGFloat lw = MIN(ceil([self.mineLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, h)].width) + 8, w * 0.4);
        CGFloat rw = MIN(ceil([self.otherLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, h)].width) + 8, w * 0.4);
        self.mineLabel.frame = CGRectMake(2, 0, lw, h);
        self.otherLabel.frame = CGRectMake(w - rw - 2, 0, rw, h);
        self.mineLabel.layer.cornerRadius = self.otherLabel.layer.cornerRadius = h * 0.5;
        [self tick:nil];
    }];
}

- (void)tick:(CADisplayLink *)link {
    UIView *bar = self.nodes.bar;
    if (!bar.window || !self.superview || bar.hidden) {
        self.gapLabel.hidden = YES;
        return;
    }
    // 逐帧跟随官方条位置，数值行始终在条上方 2pt
    CGRect r = [bar convertRect:bar.bounds toView:self.superview];
    CGFloat h0 = 16;
    CGRect want = CGRectMake(r.origin.x, r.origin.y - h0 - 2, r.size.width, h0);
    if (!CGRectEqualToRect(self.frame, want)) {
        [UIView performWithoutAnimation:^{
            self.frame = want;
            self.bounds = CGRectMake(0, 0, want.size.width, h0);
        }];
    }
    double x = ZPKSeamNow(self.nodes);
    if (!isfinite(x)) { self.gapLabel.hidden = YES; return; }
    CGFloat h = MIN(self.bounds.size.height,
                    MAX(ceil(self.gapLabel.font.lineHeight), 14));
    CGFloat digits = ceil([self.gapLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, h)].width);
    CGFloat leadingEnd = CGRectGetMaxX(self.mineLabel.frame);
    CGFloat trailingStart = CGRectGetMinX(self.otherLabel.frame);
    CGFloat space = floor(2 * (fmin(x - leadingEnd, trailingStart - x) - 3));
    if (space < ceil(digits * 0.74) + 4) { self.gapLabel.hidden = YES; return; }
    CGFloat w = fmin(space, ceil(digits + 10));
    CGRect frame = CGRectMake(x - w * 0.5, CGRectGetMidY(self.bounds) - h * 0.5, w, h);
    [UIView performWithoutAnimation:^{
        self.gapLabel.hidden = NO;
        self.gapLabel.frame = frame;
        self.gapLabel.layer.cornerRadius = h * 0.5;
    }];
}

@end

#pragma mark - 管理器（推送消费 + 渲染调度）

@interface DKPKBarManager : NSObject
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, copy) NSString *room;
@property(nonatomic, copy) NSString *anchor;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) DKPKNodes *nodes;
@property(nonatomic, strong) DKPKOverlay *overlay;
@property(nonatomic, strong) CADisplayLink *link;
// 推送状态
@property(nonatomic, copy) NSString *battle;
@property(nonatomic, strong) NSMutableSet *battleRefs;
@property(nonatomic, copy) NSArray *seats;       // [{uid, score, side, teamScore}]
@property(nonatomic, copy) NSArray *teamScores;  // [{side, score}]
@property(nonatomic, strong) NSDate *updated;
@property(nonatomic) uint64_t lastClock;
@property(nonatomic) NSTimeInterval lastScanAt;
@property(nonatomic) NSUInteger invisibleRetries;
@property(nonatomic) BOOL finished;
@property(nonatomic, strong) NSMutableOrderedSet *retired;
+ (instancetype)shared;
- (void)bindHost:(UIViewController *)host room:(NSString *)room;
- (void)unbindHost:(UIViewController *)host;
- (void)resumeIfNeededForHost:(UIViewController *)host;
- (void)consumeMethod:(NSString *)method payload:(NSData *)payload;
@end

@implementation DKPKBarManager

+ (instancetype)shared {
    static DKPKBarManager *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [DKPKBarManager new]; });
    return m;
}

- (BOOL)enabled {
    return DKPrefBool(@"DYKillerLivePKBar") &&
           UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

- (void)bindHost:(UIViewController *)host room:(NSString *)room {
    if (!host || !room.length) return;
    if (self.host != host || ![self.room isEqual:room]) {
        [self clearDisplay];
        self.anchor = nil;
        self.battle = nil; self.battleRefs = nil; self.seats = nil; self.teamScores = nil;
        self.updated = nil; self.lastClock = 0; self.lastScanAt = 0; self.finished = NO;
        self.nodes = nil;
    }
    self.host = host;
    self.room = room;
    if (!self.timer) {
        __weak typeof(self) weak = self;
        self.timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *t) {
            [weak tick];
        }];
        [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    }
    [self tick];
}

- (void)clearDisplay {
    [self.link invalidate];
    self.link = nil;
    [self.overlay removeFromSuperview];
    self.overlay = nil;
}

// 关开关 / 无 host / host 不可见时 timer 与 displayLink 一起停，
// 不留后台空转；恢复靠 bindHost（生命周期）、回前台与 layout 钩子。
- (void)stopTimerAndLink {
    [self clearDisplay];
    [self.timer invalidate];
    self.timer = nil;
}

- (BOOL)hostVisible {
    UIViewController *host = self.host;
    UIView *view = host.viewIfLoaded;
    return host && view.window && !view.hidden && view.alpha > 0.01 &&
           !host.presentedViewController;
}

// timer 因开关关/不可见停掉后，host 重新可见（layout/回前台）时恢复；
// 只恢复已绑定的 host，不借 layout 抢绑相邻房间。
- (void)resumeIfNeededForHost:(UIViewController *)host {
    if (!host || self.host != host || !self.room.length || self.timer) return;
    if (![self enabled] || ![self hostVisible]) return;
    [self bindHost:host room:self.room];
}

- (void)unbindHost:(UIViewController *)host {
    if (self.host != host) return;
    self.invisibleRetries = 0;
    [self stopTimerAndLink];
    self.host = nil; self.room = nil; self.anchor = nil;
    self.battle = nil; self.battleRefs = nil; self.seats = nil; self.teamScores = nil; self.updated = nil;
    self.nodes = nil;
}

- (void)tick {
    UIViewController *host = self.host;
    if (!host || ![self enabled] || ![self hostVisible]) {
        [self stopTimerAndLink];
        // 仅「开关开着但 host 暂不可见」时有界延迟重试几次（落定未必
        // 触发 layout/appear）；关开关/无 host 不重试，等 bind/回前台。
        if (host && [self enabled] && self.invisibleRetries < 5) {
            self.invisibleRetries++;
            __weak typeof(self) weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                // 直接 bind 走 tick 复核：仍不可见会停表并续下一次重试。
                if (weak.host && weak.room.length && !weak.timer && [weak enabled])
                    [weak bindHost:weak.host room:weak.room];
            });
        }
        return;
    }
    self.invisibleRetries = 0;
    NSString *current = ZPKRoomID(host);
    if (current.length && ![current isEqual:self.room]) {
        [self bindHost:host room:current];
        return;
    }
    // anchor 解析失败或主播变化：清旧 anchor 及旧对局状态，绝不拿旧
    // anchor 归边显示错边比分（无 anchor 时只剩官方标签兜底，左右
    // 本就是己方/对方，不会错边）。首次解析成功（旧为 nil）不清状态，
    // 推送可能先于 anchor 到达。
    NSString *anchor = ZPKAnchorUID(host, self.room);
    if (![anchor isEqual:self.anchor]) {
        if (self.anchor.length) {
            self.battle = nil; self.battleRefs = nil;
            self.seats = nil; self.teamScores = nil; self.updated = nil;
            self.finished = NO;
            [self clearDisplay];
        }
        self.anchor = anchor;
    }
    // 官方条定位：有 PK 信号（对局数据新鲜）时 1s 扫一次尽快贴条；
    // 无 PK 时降到 5s 扫一次，不每秒遍历视图树。
    if (self.nodes && !ZPKVisible(self.nodes.bar, host.view)) {
        [self clearDisplay];
        self.nodes = nil;
    }
    if (!self.nodes) {
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        BOOL pkSignal = self.updated && self.updated.timeIntervalSinceNow > -30;
        if (now - self.lastScanAt >= (pkSignal ? 1 : 5)) {
            self.lastScanAt = now;
            self.nodes = ZPKFind(host.view);
        }
    }
    [self render];
}

// 按 anchor 归边算 left/right/gap；归不了边返回 nil（静默）。
- (NSDictionary *)scores {
    if (self.finished || !self.updated || self.updated.timeIntervalSinceNow < -30) return nil;
    if (!self.anchor.length || self.seats.count < 2 || self.seats.count > 16) return nil;
    BOOL teams = self.teamScores.count > 0;
    if (teams ? self.teamScores.count != 2 : self.seats.count != 2) return nil;
    NSMutableDictionary *bySide = [NSMutableDictionary new];
    for (NSDictionary *row in self.teamScores) {
        NSString *side = ZPKIdentifier(row[@"side"]);
        NSString *score = ZPKDigits(row[@"score"], YES);
        if (!side || !score.length || bySide[side]) return nil;
        bySide[side] = score;
    }
    NSMutableSet *uids = [NSMutableSet new], *sides = [NSMutableSet new];
    NSString *mine = nil;
    for (NSDictionary *row in self.seats) {
        NSString *uid = ZPKIdentifier(row[@"uid"]);
        NSString *side = ZPKIdentifier(row[@"side"]);
        if (!uid || [uids containsObject:uid]) return nil;
        [uids addObject:uid];
        if (teams) {
            if (!side || !bySide[side]) return nil;
        } else {
            side = uid;
            NSString *score = ZPKDigits(row[@"score"], YES);
            if (!score.length) return nil;
            bySide[side] = score;
        }
        [sides addObject:side];
        if ([self.anchor isEqual:uid]) mine = side;
    }
    if (!mine || sides.count != 2) return nil;
    [sides removeObject:mine];
    NSString *other = sides.anyObject;
    long long a = ZPKClampedScore(bySide[mine]), b = ZPKClampedScore(bySide[other]);
    long long gap = a >= b ? a - b : b - a;
    return @{@"left": bySide[mine], @"right": bySide[other], @"gap": [@(gap) stringValue]};
}

- (void)render {
    // 推送回调也会走到这里：开关关 / 无 host / host 不可见时不建
    // overlay 与 displayLink（停表状态不被推送唤醒）。
    if (![self enabled] || ![self hostVisible]) { [self clearDisplay]; return; }
    if (!self.nodes) { if (self.overlay) [self clearDisplay]; return; }
    NSDictionary *scores = [self scores];
    if (!scores) {
        // 推送取不到时用官方条无障碍标签里的数字兜底
        NSString *left = ZPKLabelScore(self.nodes.mine.accessibilityLabel, NO);
        NSString *right = ZPKLabelScore(self.nodes.other.accessibilityLabel, YES);
        if (left && right) {
            long long a = ZPKClampedScore(left), b = ZPKClampedScore(right);
            long long gap = a >= b ? a - b : b - a;
            scores = @{@"left": left, @"right": right, @"gap": [@(gap) stringValue]};
        }
    }
    if (!scores) { if (self.overlay) [self clearDisplay]; return; }
    if (self.overlay && self.overlay.superview != self.host.view) [self clearDisplay];
    if (!self.overlay) {
        DKPKOverlay *overlay = [[DKPKOverlay alloc] initWithFrame:self.nodes.bar.bounds];
        overlay.nodes = self.nodes;
        [self.host.view addSubview:overlay];
        self.overlay = overlay;
        self.link = [CADisplayLink displayLinkWithTarget:overlay selector:@selector(tick:)];
        [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    [self.overlay updateLeft:scores[@"left"] right:scores[@"right"] gap:scores[@"gap"]];
}

#pragma mark 推送解析

- (void)retire:(NSString *)battle {
    if (!battle.length) return;
    if (!self.retired) self.retired = [NSMutableOrderedSet new];
    [self.retired addObject:battle];
    while (self.retired.count > 32) [self.retired removeObjectAtIndex:0];
}

- (NSArray *)teamScoresFromSeats:(NSArray *)seats {
    NSMutableDictionary *bySide = [NSMutableDictionary new];
    NSMutableSet *conflicts = [NSMutableSet new];
    for (NSDictionary *seat in seats) {
        NSString *side = ZPKIdentifier(seat[@"side"]);
        NSString *score = ZPKDigits(seat[@"teamScore"], YES);
        if (!side || !score.length) continue;
        if (bySide[side] && ![bySide[side] isEqual:score]) [conflicts addObject:side];
        else bySide[side] = score;
    }
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *side in bySide)
        if (![conflicts containsObject:side]) [out addObject:@{@"side": side, @"score": bySide[side]}];
    return out;
}

- (void)consumeMethod:(NSString *)method payload:(NSData *)payload {
    if (![self enabled] || !self.room.length || !method.length) return;
    payload = ZPKInflate(payload);
    NSDictionary *fields = ZPKProto(payload);
    NSDictionary *common = ZPKProto(ZPKProtoBytes(fields, 1));
    if (!fields || ![ZPKProtoInt(common, 3) isEqual:self.room]) return;
    NSString *clockText = ZPKProtoInt(common, 4);
    if (!clockText.length) return;
    uint64_t clock = strtoull(clockText.UTF8String, NULL, 10);
    if (clock && clock < 100000000000ULL) clock *= 1000;
    if (!clock || clock < self.lastClock) return;

    BOOL webSeats = [method isEqual:@"LinkMicMethod"] || [method isEqual:@"WebcastLinkMicMethod"];
    BOOL webFinish = [method isEqual:@"WebcastLinkMicBattleFinishMethod"] ||
                     [method isEqual:@"WebcastLinkMicBattleFinish"];
    BOOL teamfight = [method isEqual:@"WebcastLinkmicTeamfightMessage"] ||
                     [method isEqual:@"WebcastLinkmicTeamfightScoreMessage"];
    BOOL status = [method isEqual:@"WebcastBattleStatusMessage"];

    if (webSeats) {
        NSMutableArray *seats = [NSMutableArray new];
        NSMutableSet *seen = [NSMutableSet new];
        for (id raw in (NSArray *)(fields[@17] ?: @[])) {
            NSDictionary *entry = ZPKProto(raw);
            NSString *uid = ZPKIdentifier(ZPKProtoInt(entry, 21)) ?:
                            ZPKIdentifier(ZPKProtoInt(entry, 2));
            NSString *uid2 = ZPKIdentifier(ZPKProtoInt(entry, 2));
            if (uid && uid2 && ![uid isEqual:uid2]) continue;
            if (!uid || [seen containsObject:uid]) continue;
            [seen addObject:uid];
            NSString *score = entry[@1] ? ZPKProtoSigned(entry, 1) : @"0";
            if (entry[@5] && ![ZPKProtoInt(entry, 5) isEqual:@"1"]) score = @"";
            [seats addObject:@{@"uid": uid, @"score": score ?: @"",
                               @"side": ZPKIdentifier(ZPKProtoInt(entry, 12)) ?: @"",
                               @"teamScore": ZPKProtoSigned(entry, 11)}];
            if (seats.count >= 16) break;
        }
        NSMutableOrderedSet *refs = [NSMutableOrderedSet new];
        for (NSNumber *n in @[@8, @104, @114]) {
            NSString *ref = ZPKIdentifier(ZPKProtoInt(fields, n.unsignedIntegerValue));
            if (ref) [refs addObject:ref];
        }
        if (!seats.count || !refs.count) return;
        for (NSString *ref in refs) if ([self.retired containsObject:ref]) return;
        if (self.finished && self.battle && ![refs containsObject:self.battle]) {
            // 新一场
            self.finished = NO;
        } else if (self.finished) return;
        self.battle = refs.firstObject;
        self.battleRefs = [NSMutableSet setWithArray:refs.array];
        if (seats.count == 1 && self.seats.count) {
            NSMutableArray *merged = [seats mutableCopy];
            for (NSDictionary *old in self.seats)
                if (![old[@"uid"] isEqual:seats.firstObject[@"uid"]]) [merged addObject:old];
            seats = merged;
        }
        self.seats = seats;
        self.teamScores = [self teamScoresFromSeats:seats];
        self.updated = NSDate.date;
        self.lastClock = clock;
        [self render];
        return;
    }

    if (webFinish || status) {
        NSString *battle = nil;
        BOOL ended = webFinish;
        if (webFinish) {
            NSDictionary *settings = ZPKProto(ZPKProtoBytes(fields, 2));
            battle = ZPKIdentifier(ZPKProtoInt(settings, 2));
        } else {
            battle = ZPKIdentifier(ZPKProtoInt(fields, 2));
            if (!battle) return; // battle 为 nil 不建集合、不处理（防 setWithObject:nil 崩溃）
            NSString *state = ZPKProtoInt(fields, 4);
            if ([state isEqual:@"1"]) {
                if (![battle isEqual:self.battle] && ![self.battleRefs containsObject:battle]) {
                    self.battle = battle;
                    self.battleRefs = [NSMutableSet setWithObject:battle];
                    self.finished = NO;
                    self.seats = nil; self.teamScores = nil; self.updated = nil;
                }
                self.lastClock = clock;
                return;
            }
            if (![@[@"2", @"3", @"4", @"5"] containsObject:state]) return;
            ended = YES;
        }
        if (!battle) return;
        BOOL known = [battle isEqual:self.battle] || [self.battleRefs containsObject:battle];
        if (self.battle.length && !known && !webFinish) return;
        [self retire:battle];
        if (known || !self.battle.length) {
            self.battle = battle;
            self.finished = ended;
            self.updated = nil;
            [self clearDisplay];
        }
        self.lastClock = clock;
        return;
    }

    if (teamfight) {
        NSString *type = [method containsString:@"Score"]
            ? @"HTSLiveLinkmicTeamfightScoreMessage" : @"HTSLiveLinkmicTeamfightMessage";
        NSUInteger infoField = ZPKField(type, @"teamfightInfo");
        if (!infoField) return;
        NSDictionary *info = ZPKProto(ZPKProtoBytes(fields, infoField));
        NSString *kind = @"HTSLiveLinkmicTeamfightInfo";
        NSString *battle = ZPKIdentifier(ZPKProtoText(info, ZPKField(kind, @"teamfightIdStr"))) ?:
                           ZPKIdentifier(ZPKProtoInt(info, ZPKField(kind, @"teamfightId")));
        NSString *state = ZPKProtoInt(info, ZPKField(kind, @"status"));
        if (!battle || !state.length || [self.retired containsObject:battle]) return;
        BOOL active = [@[@"1", @"2", @"3"] containsObject:state];
        if (!active) {
            if (![@[@"4", @"5"] containsObject:state]) return;
            [self retire:battle];
            if ([battle isEqual:self.battle]) {
                self.finished = YES;
                self.updated = nil;
                [self clearDisplay];
            }
            self.lastClock = clock;
            return;
        }
        NSArray *entries = info[@(ZPKField(kind, @"teamInfosArray"))] ?: @[];
        if (entries.count != 2) return;
        NSString *teamType = @"HTSLiveLinkmicTeamfightTeamInfo";
        NSString *playerType = @"HTSLiveLinkmicTeamfightPlayer";
        NSMutableArray *seats = [NSMutableArray new];
        NSMutableSet *allUsers = [NSMutableSet new];
        for (NSData *bytes in entries) {
            NSDictionary *team = ZPKProto(bytes);
            NSString *owner = ZPKIdentifier(ZPKProtoInt(team, ZPKField(teamType, @"ownerId")));
            NSString *side = ZPKIdentifier(ZPKProtoText(team, ZPKField(teamType, @"teamIdStr"))) ?:
                             ZPKIdentifier(ZPKProtoInt(team, ZPKField(teamType, @"teamId")));
            NSUInteger fuzzy = ZPKField(teamType, @"isScoreFuzzy");
            if (!owner || !side || !fuzzy ||
                (team[@(fuzzy)] && ![ZPKProtoInt(team, fuzzy) isEqual:@"0"])) return;
            NSString *total = ZPKDigits(ZPKProtoText(team, ZPKField(teamType, @"scoreStr")), YES);
            if (!total.length) total = ZPKProtoSigned(team, ZPKField(teamType, @"score"));
            if (!total.length) return;
            if (![allUsers containsObject:owner]) {
                [allUsers addObject:owner];
                [seats addObject:@{@"uid": owner, @"score": @"", @"side": side, @"teamScore": total}];
            }
            for (NSData *playerBytes in (NSArray *)(team[@(ZPKField(teamType, @"playersArray"))] ?: @[])) {
                NSDictionary *player = ZPKProto(playerBytes);
                NSString *user = ZPKIdentifier(ZPKProtoText(player, ZPKField(playerType, @"userIdStr"))) ?:
                                 ZPKIdentifier(ZPKProtoInt(player, ZPKField(playerType, @"userId")));
                if (!user || [allUsers containsObject:user] || allUsers.count >= 16) continue;
                [allUsers addObject:user];
                [seats addObject:@{@"uid": user, @"score": @"", @"side": side, @"teamScore": total}];
            }
        }
        if (seats.count < 2) return;
        self.battle = battle;
        self.battleRefs = [NSMutableSet setWithObject:battle];
        self.finished = NO;
        self.seats = seats;
        self.teamScores = [self teamScoresFromSeats:seats];
        self.updated = NSDate.date;
        self.lastClock = clock;
        [self render];
    }
}

@end

#pragma mark - Hook 安装（生命周期 + 原生 IM 分发）

static IMP ZPKOrigViewDidAppear, ZPKOrigViewDidDisappear, ZPKOrigDidEnterRoom, ZPKOrigRoomDidBecomeActive;
static IMP ZPKOrigViewDidLayoutSubviews;
static IMP ZPKOrigIMNormal, ZPKOrigIMDispatcher, ZPKOrigIMBase;

static void ZPKViewDidAppear(id self_, SEL _cmd, BOOL animated) {
    if (ZPKOrigViewDidAppear) ((void (*)(id, SEL, BOOL))ZPKOrigViewDidAppear)(self_, _cmd, animated);
    NSString *room = ZPKRoomID(self_);
    if (room.length) [[DKPKBarManager shared] bindHost:self_ room:room];
}
static void ZPKViewDidDisappear(id self_, SEL _cmd, BOOL animated) {
    if (ZPKOrigViewDidDisappear) ((void (*)(id, SEL, BOOL))ZPKOrigViewDidDisappear)(self_, _cmd, animated);
    [[DKPKBarManager shared] unbindHost:self_];
}
static void ZPKDidEnterRoom(id self_, SEL _cmd, id room) {
    if (ZPKOrigDidEnterRoom) ((void (*)(id, SEL, id))ZPKOrigDidEnterRoom)(self_, _cmd, room);
    NSString *roomID = ZPKRoomID(room) ?: ZPKRoomID(self_);
    if (roomID.length) [[DKPKBarManager shared] bindHost:self_ room:roomID];
}
static void ZPKRoomDidBecomeActive(id self_, SEL _cmd, id room) {
    if (ZPKOrigRoomDidBecomeActive) ((void (*)(id, SEL, id))ZPKOrigRoomDidBecomeActive)(self_, _cmd, room);
    NSString *roomID = ZPKRoomID(room) ?: ZPKRoomID(self_);
    if (roomID.length) [[DKPKBarManager shared] bindHost:self_ room:roomID];
}
static void ZPKViewDidLayoutSubviews(id self_, SEL _cmd) {
    if (ZPKOrigViewDidLayoutSubviews)
        ((void (*)(id, SEL))ZPKOrigViewDidLayoutSubviews)(self_, _cmd);
    [[DKPKBarManager shared] resumeIfNeededForHost:self_];
}

static NSSet *ZPKMethods(void) {
    static NSSet *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet setWithArray:@[@"LinkMicMethod", @"WebcastLinkMicMethod",
            @"WebcastLinkMicBattleFinishMethod", @"WebcastLinkMicBattleFinish",
            @"WebcastBattleStatusMessage", @"WebcastLinkmicTeamfightMessage",
            @"WebcastLinkmicTeamfightScoreMessage"]];
    });
    return names;
}

static void ZPKPublish(id message) {
    if (!DKPrefBool(@"DYKillerLivePKBar")) return;
    NSString *method = ZPKText(ZPKGet(message, @"method"));
    NSData *payload = nil;
    if ([ZPKMethods() containsObject:method]) {
        payload = ZPKGet(message, @"payload");
    } else {
        id common = ZPKGet(message, @"common");
        method = ZPKText(ZPKGet(common, @"method"));
        if ([ZPKMethods() containsObject:method]) payload = ZPKGet(message, @"data");
    }
    if (![ZPKMethods() containsObject:method] ||
        ![payload isKindOfClass:NSData.class] || !payload.length ||
        payload.length > 4 * 1024 * 1024) return;
    NSData *copy = [payload copy];
    NSString *name = [method copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[DKPKBarManager shared] consumeMethod:name payload:copy];
    });
}

static void ZPKObservePacket(id packet) {
    if (!DKPrefBool(@"DYKillerLivePKBar")) return;
    id list = [packet isKindOfClass:NSArray.class] ? packet
        : ZPKGet(ZPKGet(packet, @"object"), @"messagesArray");
    if (![list isKindOfClass:NSArray.class]) list = ZPKGet(packet, @"messages");
    if (![list isKindOfClass:NSArray.class]) return;
    // 三个 IM 入口（Normal/Dispatcher/Base）会同步链式收到同一 packet：
    // 按 packet + 消息列表 + 首尾消息身份在 1 秒内去重，只消费一次。
    // 弱引用防地址复用误判；列表内容变了（首尾/条数不同）不算同一包。
    static __weak id lastPacket, lastList, lastFirst, lastLast;
    static NSUInteger lastCount;
    static NSTimeInterval lastAt;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSArray *messages = list;
    if ((packet == lastPacket || messages == lastList) &&
        messages.count == lastCount &&
        messages.firstObject == lastFirst && messages.lastObject == lastLast &&
        now - lastAt < 1.0)
        return;
    lastPacket = packet; lastList = messages;
    lastFirst = messages.firstObject; lastLast = messages.lastObject;
    lastCount = messages.count; lastAt = now;
    NSUInteger budget = 500;
    for (id message in list) {
        if (!budget--) break;
        ZPKPublish(message);
    }
}

static void ZPKIMNormal(id self_, SEL _cmd, id packet) {
    ZPKObservePacket(packet);
    if (ZPKOrigIMNormal) ((void (*)(id, SEL, id))ZPKOrigIMNormal)(self_, _cmd, packet);
}
static void ZPKIMDispatcher(id self_, SEL _cmd, id packet) {
    ZPKObservePacket(packet);
    if (ZPKOrigIMDispatcher) ((void (*)(id, SEL, id))ZPKOrigIMDispatcher)(self_, _cmd, packet);
}
static void ZPKIMBase(id self_, SEL _cmd, id packet) {
    ZPKObservePacket(packet);
    if (ZPKOrigIMBase) ((void (*)(id, SEL, id))ZPKOrigIMBase)(self_, _cmd, packet);
}

static BOOL ZPKInstallOne(NSString *clsName, NSString *selName, IMP imp, IMP *orig, const char *argType) {
    if (*orig) return YES;
    Class cls = NSClassFromString(clsName);
    SEL sel = NSSelectorFromString(selName);
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char ret[8] = {0}, arg[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    method_getArgumentType(m, 2, arg, sizeof(arg));
    if (ret[0] != 'v' || !strchr(argType, arg[0])) return NO;
    // 对象参数不接受 block 编码 @?（两者不混同）。
    if (arg[0] == '@' && arg[1] == '?') return NO;
    DKLAHook(clsName, sel, imp, orig);
    return *orig != NULL;
}

// 无参方法（viewDidLayoutSubviews）专用：签名须 v@: 才装。
static BOOL ZPKInstallNoArg(NSString *clsName, NSString *selName, IMP imp, IMP *orig) {
    if (*orig) return YES;
    Class cls = NSClassFromString(clsName);
    SEL sel = NSSelectorFromString(selName);
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    char ret[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    if (ret[0] != 'v') return NO;
    DKLAHook(clsName, sel, imp, orig);
    return *orig != NULL;
}

static void ZPKInstall(void) {
    if (ZPKOrigViewDidAppear && ZPKOrigViewDidDisappear && ZPKOrigDidEnterRoom &&
        ZPKOrigRoomDidBecomeActive && ZPKOrigViewDidLayoutSubviews &&
        ZPKOrigIMNormal && ZPKOrigIMDispatcher && ZPKOrigIMBase)
        return;
    ZPKInstallOne(@"IESLiveAudienceViewController", @"viewDidAppear:",
                  (IMP)ZPKViewDidAppear, &ZPKOrigViewDidAppear, "Bc");
    ZPKInstallNoArg(@"IESLiveAudienceViewController", @"viewDidLayoutSubviews",
                    (IMP)ZPKViewDidLayoutSubviews, &ZPKOrigViewDidLayoutSubviews);
    ZPKInstallOne(@"IESLiveAudienceViewController", @"viewDidDisappear:",
                  (IMP)ZPKViewDidDisappear, &ZPKOrigViewDidDisappear, "Bc");
    ZPKInstallOne(@"IESLiveAudienceViewController", @"didEnterRoom:",
                  (IMP)ZPKDidEnterRoom, &ZPKOrigDidEnterRoom, "@");
    ZPKInstallOne(@"IESLiveAudienceViewController", @"roomDidBecomeActive:",
                  (IMP)ZPKRoomDidBecomeActive, &ZPKOrigRoomDidBecomeActive, "@");
    // 注意官方拼写 didRecieve
    ZPKInstallOne(@"IESLiveIMMessageNormalDispatcher", @"didRecievePacket:",
                  (IMP)ZPKIMNormal, &ZPKOrigIMNormal, "@");
    ZPKInstallOne(@"IESLiveIMMessageDispatcher", @"didRecieveMessages:",
                  (IMP)ZPKIMDispatcher, &ZPKOrigIMDispatcher, "@");
    ZPKInstallOne(@"IESLiveIMBaseDispatcher", @"didRecieveMessages:",
                  (IMP)ZPKIMBase, &ZPKOrigIMBase, "@");
}

__attribute__((constructor)) static void DKPKBarInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        ZPKInstall();
        // 直播/IM 框架可能晚加载：新 bundle 加载 / 回前台 / 延迟数秒
        // 重试补装（ZPKInstall 幂等）；回前台顺带恢复停掉的 timer。
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ ZPKInstall(); });
            };
            [NSNotificationCenter.defaultCenter
                addObserverForName:NSBundleDidLoadNotification
                            object:nil queue:nil usingBlock:retry];
            [NSNotificationCenter.defaultCenter
                addObserverForName:UIApplicationDidBecomeActiveNotification
                            object:nil queue:nil
                        usingBlock:^(__unused NSNotification *note) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                ZPKInstall();
                                DKPKBarManager *manager = [DKPKBarManager shared];
                                [manager resumeIfNeededForHost:manager.host];
                            });
                        }];
            for (NSNumber *delay in @[@0.5, @2, @5, @10]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ ZPKInstall(); });
            }
        });
    });
}
