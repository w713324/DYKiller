// DKSkipAdChapters.m — 自动跳过视频广告章节（基线抖音 41.7.0）
// 版本日期: 2026-12-28 21:28:00
//
// 设置：功能增强 → 播放 →「自动跳过广告章节」开关
// （DKKeySkipAdChapters，默认关）。
//
// 接口借鉴 DY778 同名功能摸到的原生章节标记，本文件独立重写：
// 作品模型 AWEAwemeModel.chapterList 是 AWEChapterInfo 数组
// （timestamp/endTime 为毫秒 NSNumber、isFake 为虚拟首章标记），
// chapterData（AWECodeGenChapterDataModel）.adChapterIndexArray
// 是被标记为广告的章节下标。播放进度回调
// AWEPlayInteractionViewController.videoPlayPeriodObserver:duration:
// 里逐段核对当前时间，落进确认的广告章节区间时用播放器原生
// setPlayerSeekTime:completion: 跳到该区间末尾；成功后提示
// 「已跳过 N 个广告章节」，弹幕显示中时同步弹幕进度，
// seek 后若停在暂停态则恢复播放。
//
// 安全口径（与 DY778 一致）：
// - 只跳原生明确标记的广告章节；章节结构/时间校验不过整表放弃，
//   未标记或时间无效的章节不处理，不会因为有广告章节跳整条视频。
// - 虚拟首章（isFake）存在时广告下标整体偏移一位再对齐。
// - 只在当前显示、非预加载、未拖进度条/未竖滑、未投屏、
//   未单点暂停、App 前台时动作；模型/上下文/播放器身份与
//   作品 ID 逐项核对，任一对不上取消本次跳转。
// - 同一区间跳过后抑制重复触发，直到播放位置离开该区间；
//   用户手动 seek、暂停、离页、换作品都会取消待确认的跳转。
// - 类/方法不存在或签名不符只记日志跳过，不崩溃。
// 41.7.0 二进制已核实上述类/方法与类型编码均存在。

#import "DKKeys.h"
#import "DKPrompt.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

#pragma mark - 基础工具

static void DKSACLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void DKSACLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[DYKiller SkipAdChapters] %@", message);
}

// 签名归一比较：去掉偏移数字与限定符、去掉 @"Class" 类名部分，
// B/c 等价。expected 写完整形态，如 "v@:dd"、"@@:"、"B@:"。
static BOOL DKSACSignatureMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[128];
    NSUInteger out = 0;
    for (const char *p = encoding; *p && out < sizeof(normalized) - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') {
            while (*++p && *p != '"') {}
            continue;
        }
        normalized[out++] = ch;
    }
    normalized[out] = '\0';
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char a = normalized[i], b = expected[i];
        if (a == b) continue;
        if ((a == 'B' || a == 'c') && (b == 'B' || b == 'c')) continue;
        return NO;
    }
    return YES;
}

static BOOL DKSACMethodMatches(id object, SEL selector, const char *expected) {
    if (!object) return NO;
    return DKSACSignatureMatches(class_getInstanceMethod(object_getClass(object), selector),
                                 expected);
}

// 安全调无参方法：签名先校验，异常吞掉。
static id DKSACCallObject(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!DKSACMethodMatches(object, selector, "@@:")) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL DKSACCallBool(id object, NSString *name, BOOL fallback) {
    SEL selector = NSSelectorFromString(name);
    if (!DKSACMethodMatches(object, selector, "B@:")) return fallback;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return fallback;
    }
}

static double DKSACCallDouble(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!DKSACMethodMatches(object, selector, "d@:")) return NAN;
    @try {
        return ((double (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return NAN;
    }
}

static NSString *DKSACIdentifier(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

#pragma mark - 广告区间计划

@interface DKSACRange : NSObject
@property (nonatomic) double start;
@property (nonatomic) double end;
@property (nonatomic) NSUInteger chapterCount;
@end
@implementation DKSACRange
@end

// 广告下标归一：NSNumber（排除 BOOL 编码）或纯数字字符串，
// 必须是 [0, count) 内的整数，否则丢弃该下标。
static NSNumber *DKSACIndexValue(id value, NSUInteger count) {
    double index = NAN;
    if ([value isKindOfClass:NSNumber.class]) {
        const char *type = [value objCType];
        if (type && type[0] && strchr("BcC", type[0])) return nil;
        index = [value doubleValue];
    } else if ([value isKindOfClass:NSString.class] &&
               [value length] && [value length] <= 10) {
        index = 0;
        for (NSUInteger i = 0; i < [value length]; i++) {
            unichar digit = [value characterAtIndex:i];
            if (digit < '0' || digit > '9') return nil;
            index = index * 10 + (digit - '0');
        }
    }
    if (!isfinite(index) || index < 0 || floor(index) != index ||
        index >= (double)count) return nil;
    return @((NSUInteger)index);
}

// 章节快照：把 AWEChapterInfo 数组拍成可比较的字典数组。
// 任一章 timestamp 不是 NSNumber 即整表无效，返回空数组。
static NSArray<NSDictionary *> *DKSACNormalizeChapters(NSArray *chapters) {
    if (![chapters isKindOfClass:NSArray.class] || chapters.count > 8192) return @[];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:chapters.count];
    for (id chapter in chapters) {
        id start = DKSACCallObject(chapter, @"timestamp");
        if (![start isKindOfClass:NSNumber.class]) return @[];
        NSMutableDictionary *row = [@{ @"timestamp": start,
                                       @"isFake": @(DKSACCallBool(chapter, @"isFake", YES)) }
                                    mutableCopy];
        id end = DKSACCallObject(chapter, @"endTime");
        if (end) row[@"endTime"] = end;
        [rows addObject:row];
    }
    return rows;
}

// 由章节快照 + 广告下标 + 总时长构建广告区间（秒）。
// 结构校验不过（时间越界、非首章 isFake 等）整表放弃返回空。
static NSArray<DKSACRange *> *DKSACBuildRanges(NSArray<NSDictionary *> *chapters,
                                               NSArray *adIndices, double duration) {
    if (!chapters.count || chapters.count > 8192 ||
        ![adIndices isKindOfClass:NSArray.class] || !adIndices.count ||
        adIndices.count > 8192 || !isfinite(duration) || duration <= 0) return @[];

    // 虚拟首章不计入广告下标的计数，存在时下标整体后移一位对齐。
    NSUInteger offset = [chapters.firstObject[@"isFake"] boolValue] ? 1 : 0;
    NSMutableSet<NSNumber *> *ads = [NSMutableSet set];
    for (id value in adIndices) {
        NSNumber *index = DKSACIndexValue(value, chapters.count - offset);
        if (index) [ads addObject:@(index.unsignedIntegerValue + offset)];
    }
    if (!ads.count) return @[];

    NSMutableArray<NSDictionary *> *ordered = [NSMutableArray arrayWithCapacity:chapters.count];
    for (NSUInteger i = 0; i < chapters.count; i++) {
        NSDictionary *chapter = chapters[i];
        double start = [chapter[@"timestamp"] doubleValue] / 1000.0;
        if (!isfinite(start) || start < 0 || start > duration) return @[];
        double end = NAN;
        if (chapter[@"endTime"]) {
            if (![chapter[@"endTime"] isKindOfClass:NSNumber.class]) return @[];
            end = [chapter[@"endTime"] doubleValue] / 1000.0;
            if (!isfinite(end) || end < 0) return @[];
        }
        BOOL fake = [chapter[@"isFake"] boolValue];
        if (fake && i != 0) return @[];
        [ordered addObject:@{ @"start": @(start), @"end": @(end),
                              @"ad": @(!fake && [ads containsObject:@(i)]),
                              @"index": @(i) }];
    }
    [ordered sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult order = [a[@"start"] compare:b[@"start"]];
        return order == NSOrderedSame ? [a[@"index"] compare:b[@"index"]] : order;
    }];

    NSMutableArray<DKSACRange *> *ranges = [NSMutableArray array];
    for (NSUInteger i = 0; i < ordered.count;) {
        double start = [ordered[i][@"start"] doubleValue];
        double end = duration;
        BOOL isAd = YES;
        NSUInteger j = i;
        // 同一开始时间的章节成组判定：组内任一非广告则整组不跳。
        for (; j < ordered.count && [ordered[j][@"start"] doubleValue] == start; j++) {
            if (![ordered[j][@"ad"] boolValue]) isAd = NO;
            double explicitEnd = [ordered[j][@"end"] doubleValue];
            if (isfinite(explicitEnd) && explicitEnd > 0) {
                if (explicitEnd <= start) isAd = NO;
                else end = MIN(end, explicitEnd);
            }
        }
        if (j < ordered.count) end = MIN(end, [ordered[j][@"start"] doubleValue]);
        if (isAd && end > start) {
            DKSACRange *previous = ranges.lastObject;
            if (previous && fabs(previous.end - start) < 0.000001) {
                previous.end = end;
                previous.chapterCount += j - i;
            } else {
                DKSACRange *range = [DKSACRange new];
                range.start = start;
                range.end = end;
                range.chapterCount = j - i;
                [ranges addObject:range];
            }
        }
        i = j;
    }
    return ranges.copy;
}

static DKSACRange *DKSACRangeAtTime(NSArray<DKSACRange *> *ranges, double time) {
    if (!isfinite(time) || time < 0) return nil;
    NSUInteger low = 0, high = ranges.count;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        DKSACRange *range = ranges[middle];
        if (time < range.start) high = middle;
        else if (time >= range.end) low = middle + 1;
        else return range;
    }
    return nil;
}

#pragma mark - 会话

@interface DKSACSession : NSObject
@property (nonatomic, weak) id owner;
@property (nonatomic, weak) id model;
@property (nonatomic, weak) id player;
@property (nonatomic, weak) id context;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, strong) NSArray *sourceChapters;
@property (nonatomic, strong) NSArray *sourceAdIndices;
@property (nonatomic, strong) NSArray<NSDictionary *> *chapterSnapshot;
@property (nonatomic, strong) NSArray *indexSnapshot;
@property (nonatomic, strong) NSArray<DKSACRange *> *ranges;
@property (nonatomic) NSUInteger chapterCount;
@property (nonatomic) NSUInteger indexCount;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) double duration;
@property (nonatomic) double target;
@property (nonatomic) double beganAt;
@property (nonatomic) double planCheckedAt;
@property (nonatomic, strong) DKSACRange *suppressed;
@property (nonatomic, strong) DKSACRange *pendingRange;
@property (nonatomic) BOOL pending;
@property (nonatomic) BOOL completed;
@property (nonatomic) BOOL danmakuSynced;
@property (nonatomic) BOOL resumeRequested;
@end
@implementation DKSACSession
@end

static char kDKSACSessionKey;
static _Thread_local const void *DKSACIssuingSeek;

static void DKSACCancel(DKSACSession *session) {
    if (!session) return;
    session.generation++;
    session.pending = NO;
    session.completed = NO;
    session.pendingRange = nil;
    session.danmakuSynced = NO;
    session.resumeRequested = NO;
}

// 当前是否仍是「正在看的这条视频」：身份、作品、显示状态全核对。
static BOOL DKSACScopeValid(DKSACSession *session) {
    id owner = session.owner, model = session.model;
    id player = session.player, context = session.context;
    if (!NSThread.isMainThread || !DKPrefBool(DKKeySkipAdChapters) ||
        !owner || !model || !player || !context ||
        objc_getAssociatedObject(owner, &kDKSACSessionKey) != session ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    if (DKSACCallObject(owner, @"model") != model ||
        DKSACCallObject(player, @"model") != model ||
        DKSACCallObject(owner, @"context") != context ||
        DKSACCallObject(context, @"model") != model ||
        DKSACCallObject(owner, @"videoDelegate") != player ||
        DKSACCallObject(context, @"videoDelegate") != player ||
        ![DKSACIdentifier(DKSACCallObject(model, @"itemID")) isEqualToString:session.itemID])
        return NO;
    if (!DKSACCallBool(owner, @"isDisplaying", NO) ||
        DKSACCallBool(owner, @"isPreload", YES) ||
        DKSACCallBool(owner, @"isSlidingPorgressSlider", YES) ||
        DKSACCallBool(context, @"isSlidingVertically", NO) ||
        DKSACCallBool(context, @"isSlideingProgressbar", NO) ||
        DKSACCallBool(context, @"isScreenCasting", NO) ||
        DKSACCallBool(player, @"pauseBySingleClick", YES)) return NO;
    if (![owner isKindOfClass:UIViewController.class]) return NO;
    UIView *view = ((UIViewController *)owner).viewIfLoaded;
    return view.window && !view.hidden && view.alpha > 0.01;
}

// 弹幕控制器（显示中时 seek 后要同步进度）；对不上返回 nil。
static id DKSACDanmakuController(DKSACSession *session) {
    id dispatcher = DKSACCallObject(session.owner, @"dispatcherManager");
    SEL lookup = NSSelectorFromString(@"controllerByClassName:");
    if (!DKSACMethodMatches(dispatcher, lookup, "@@:@")) return nil;
    id feed = nil;
    @try {
        feed = ((id (*)(id, SEL, id))objc_msgSend)(dispatcher, lookup,
                                                   @"AWEDanmakuFeedController");
    } @catch (__unused NSException *exception) {
        return nil;
    }
    Class feedClass = NSClassFromString(@"AWEDanmakuFeedController");
    if (!feedClass || ![feed isKindOfClass:feedClass]) return nil;
    id danmaku = DKSACCallObject(feed, @"danmakuController");
    if (DKSACCallObject(danmaku, @"model") != session.model ||
        !DKSACMethodMatches(danmaku, NSSelectorFromString(@"onPlayerSeekProgressUpdate:"),
                            "v@:@")) return nil;
    return danmaku;
}

// 刷新计划。返回 YES 表示章节数据变了（已取消待确认跳转、
// 清抑制），调用方本轮不要再按旧计划动作。
static BOOL DKSACRefreshPlan(DKSACSession *session, NSArray *chapters,
                             NSArray *indices, double duration) {
    NSArray<NSDictionary *> *normalized = DKSACNormalizeChapters(chapters);
    NSArray *snapshot = [indices isKindOfClass:NSArray.class] ? [indices copy] : @[];
    BOOL changed = fabs(session.duration - duration) > 0.05 ||
                   ![session.chapterSnapshot isEqualToArray:normalized] ||
                   ![session.indexSnapshot isEqualToArray:snapshot];
    session.sourceChapters = chapters;
    session.sourceAdIndices = indices;
    session.chapterCount = chapters.count;
    session.indexCount = indices.count;
    session.planCheckedAt = NSProcessInfo.processInfo.systemUptime;
    if (changed) {
        DKSACCancel(session);
        session.suppressed = nil;
        session.duration = duration;
        session.chapterSnapshot = normalized;
        session.indexSnapshot = snapshot;
        session.ranges = DKSACBuildRanges(normalized, snapshot, duration);
    }
    return changed;
}

static BOOL DKSACMetadataCurrent(DKSACSession *session) {
    NSArray *chapters = DKSACCallObject(session.model, @"chapterList");
    NSArray *indices = DKSACCallObject(DKSACCallObject(session.model, @"chapterData"),
                                       @"adChapterIndexArray");
    if (![chapters isKindOfClass:NSArray.class] ||
        ![indices isKindOfClass:NSArray.class]) return NO;
    return [session.chapterSnapshot isEqualToArray:DKSACNormalizeChapters(chapters)] &&
           [session.indexSnapshot isEqualToArray:indices];
}

#pragma mark - 跳转与确认

static void DKSACConfirm(DKSACSession *session, NSUInteger generation) {
    if (!session.pending || session.generation != generation || !session.completed) return;
    if (!DKSACScopeValid(session) || !DKSACMetadataCurrent(session) ||
        NSProcessInfo.processInfo.systemUptime - session.beganAt > 4) {
        DKSACCancel(session);
        return;
    }
    id player = session.player;
    double actual = DKSACCallDouble(player, @"currentPlaybackTime");
    DKSACRange *range = session.pendingRange;
    // 广告章直到片尾时 seek 到末尾可能触发原生循环回开头，算成功。
    BOOL nativeLoop = range.end >= session.duration && session.target > 1 &&
                      actual >= 0 && actual < 1 &&
                      DKSACCallBool(player, @"isPlaying", NO);
    if (!isfinite(actual) ||
        (!nativeLoop && (actual < session.target - 0.06 || actual > session.target + 3.0)))
        return;

    if (!session.danmakuSynced) {
        id danmaku = DKSACDanmakuController(session);
        if (DKSACCallBool(session.context, @"isShowingDanmakuView", NO) && !danmaku) {
            DKSACCancel(session);
            return;
        }
        if (danmaku) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(
                    danmaku, NSSelectorFromString(@"onPlayerSeekProgressUpdate:"), @(actual));
            } @catch (__unused NSException *exception) {
            }
        }
        session.danmakuSynced = YES;
    }

    // seek 后若停在暂停态（playState 2）恢复播放。
    SEL playState = NSSelectorFromString(@"playState");
    if (!session.resumeRequested && !DKSACCallBool(player, @"isPlaying", NO) &&
        DKSACMethodMatches(player, playState, "q@:") &&
        ((long long (*)(id, SEL))objc_msgSend)(player, playState) == 2) {
        session.resumeRequested = YES;
        SEL pause = NSSelectorFromString(@"pause:");
        if (DKSACMethodMatches(session.owner, pause, "v@:B")) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(session.owner, pause, NO);
            } @catch (__unused NSException *exception) {
            }
        }
        SEL play = NSSelectorFromString(@"playWithAnimation");
        if (DKSACScopeValid(session) && DKSACMethodMatches(player, play, "v@:")) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(player, play);
            } @catch (__unused NSException *exception) {
            }
        }
    }
    if (!DKSACScopeValid(session) || !session.pending ||
        session.generation != generation ||
        !DKSACCallBool(player, @"isPlaying", NO)) return;

    session.pending = NO;
    session.completed = NO;
    session.pendingRange = nil;
    DKPromptContent *content = [DKPromptContent new];
    content.title = [NSString stringWithFormat:@"已跳过 %lu 个广告章节",
                                               (unsigned long)range.chapterCount];
    content.tone = DKPromptToneSuccess;
    UIView *view = ((UIViewController *)session.owner).viewIfLoaded;
    UIWindowScene *scene = DKPromptSceneForResponder(view);
    DKPromptDismissOwner(@"DYKillerSkipAdChapters", scene);
    DKPromptPostResult(content, scene, @"DYKillerSkipAdChapters");
}

static void DKSACSeek(DKSACSession *session, DKSACRange *range) {
    if (!DKSACScopeValid(session) ||
        !DKSACCallBool(session.player, @"isPlaying", NO)) return;
    // 跳之前再核对章节数据没变，变了等下一轮按新计划走。
    NSArray *chapters = DKSACCallObject(session.model, @"chapterList");
    NSArray *indices = DKSACCallObject(DKSACCallObject(session.model, @"chapterData"),
                                       @"adChapterIndexArray");
    if (![chapters isKindOfClass:NSArray.class] ||
        ![indices isKindOfClass:NSArray.class] ||
        DKSACRefreshPlan(session, chapters, indices, session.duration)) return;
    SEL seek = NSSelectorFromString(@"setPlayerSeekTime:completion:");
    if (!DKSACMethodMatches(session.player, seek, "v@:d@?")) return;
    if (DKSACCallBool(session.context, @"isShowingDanmakuView", NO) &&
        !DKSACDanmakuController(session)) return;
    double actual = DKSACCallDouble(session.player, @"currentPlaybackTime");
    if (!isfinite(actual) || actual < range.start || actual >= range.end) return;
    double target = MIN(range.end, MAX(0, session.duration - 0.03));
    if (target - actual < 0.15) return;

    session.target = target;
    session.beganAt = NSProcessInfo.processInfo.systemUptime;
    session.pending = YES;
    session.completed = NO;
    session.danmakuSynced = NO;
    session.resumeRequested = NO;
    session.pendingRange = range;
    session.suppressed = range;
    NSUInteger generation = ++session.generation;
    __weak DKSACSession *weakSession = session;
    void (^completion)(BOOL) = ^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKSACSession *current = weakSession;
            if (!current.pending || current.generation != generation) return;
            if (!finished || !DKSACScopeValid(current)) {
                DKSACCancel(current);
                return;
            }
            current.completed = YES;
            @try {
                DKSACConfirm(current, generation);
            } @catch (__unused NSException *exception) {
                DKSACCancel(current);
            }
            for (NSNumber *delay in @[ @0.12, @0.4, @1.0 ]) {
                if (!current.pending) break;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                                   DKSACSession *later = weakSession;
                                   @try {
                                       DKSACConfirm(later, generation);
                                   } @catch (__unused NSException *exception) {
                                       DKSACCancel(later);
                                   }
                               });
            }
        });
    };
    const void *previous = DKSACIssuingSeek;
    DKSACIssuingSeek = (__bridge const void *)session;
    @try {
        ((void (*)(id, SEL, double, id))objc_msgSend)(session.player, seek, target, completion);
    } @catch (__unused NSException *exception) {
        DKSACCancel(session);
        return;
    } @finally {
        DKSACIssuingSeek = previous;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
                       DKSACSession *current = weakSession;
                       if (current.pending && current.generation == generation)
                           DKSACCancel(current);
                   });
}

#pragma mark - 进度观察

static void DKSACObserve(id owner, double time, double duration) {
    if (!NSThread.isMainThread || !DKPrefBool(DKKeySkipAdChapters) ||
        !isfinite(time) || !isfinite(duration) || duration <= 0) return;
    DKSACSession *session = objc_getAssociatedObject(owner, &kDKSACSessionKey);
    id model = DKSACCallObject(owner, @"model");
    id player = DKSACCallObject(owner, @"videoDelegate");
    id context = DKSACCallObject(owner, @"context");
    NSString *itemID = DKSACIdentifier(DKSACCallObject(model, @"itemID"));
    if (!model || !player || !context || !itemID.length) {
        DKSACCancel(session);
        return;
    }
    if (!session || session.model != model || session.player != player ||
        session.context != context || ![session.itemID isEqualToString:itemID]) {
        DKSACCancel(session);
        session = [DKSACSession new];
        session.owner = owner;
        session.model = model;
        session.player = player;
        session.context = context;
        session.itemID = itemID;
        objc_setAssociatedObject(owner, &kDKSACSessionKey, session,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(context, &kDKSACSessionKey, session,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(player, &kDKSACSessionKey, session,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!DKSACScopeValid(session)) {
        DKSACCancel(session);
        return;
    }
    NSArray *chapters = DKSACCallObject(model, @"chapterList");
    NSArray *indices = DKSACCallObject(DKSACCallObject(model, @"chapterData"),
                                       @"adChapterIndexArray");
    if (![chapters isKindOfClass:NSArray.class] ||
        ![indices isKindOfClass:NSArray.class]) {
        DKSACCancel(session);
        return;
    }
    if (session.sourceChapters != chapters || session.sourceAdIndices != indices ||
        session.chapterCount != chapters.count || session.indexCount != indices.count ||
        fabs(session.duration - duration) > 0.05 ||
        NSProcessInfo.processInfo.systemUptime - session.planCheckedAt >= 1.0) {
        DKSACRefreshPlan(session, chapters, indices, duration);
    }
    if (session.pending) {
        DKSACConfirm(session, session.generation);
        return;
    }
    DKSACRange *range = DKSACRangeAtTime(session.ranges, time);
    // 抑制只在该区间内有效；整片都是广告章时不解除，避免循环重跳。
    BOOL fullVideo = session.suppressed && session.suppressed.start == 0 &&
                     session.suppressed.end >= session.duration;
    if (session.suppressed && !fullVideo &&
        (time < session.suppressed.start || time >= session.suppressed.end))
        session.suppressed = nil;
    if (!range || range == session.suppressed) return;
    DKSACSeek(session, range);
}

#pragma mark - Hook 安装

static NSMutableSet<NSString *> *DKSACInstalledHooks;

static BOOL DKSACHook(NSString *className, SEL selector, IMP replacement,
                      IMP *original, const char *signature) {
    if (*original) return YES;
    Class cls = NSClassFromString(className);
    if (!cls) return NO; // 类还没加载，等重试
    NSString *key = [NSString stringWithFormat:@"%@.%@", className,
                                               NSStringFromSelector(selector)];
    if ([DKSACInstalledHooks containsObject:key]) return YES;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    if (!DKSACSignatureMatches(method, signature)) {
        DKSACLog(@"hook 跳过（签名不符）: %@ 期望 %s 实际 %s", key, signature,
                 method_getTypeEncoding(method) ?: "(无编码)");
        return NO;
    }
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
    [DKSACInstalledHooks addObject:key];
    return YES;
}

static void (*DKSACOrigPeriodic)(id, SEL, double, double);
static void DKSACPeriodicHook(id owner, SEL selector, double time, double duration) {
    DKSACOrigPeriodic(owner, selector, time, duration);
    @try {
        DKSACObserve(owner, time, duration);
    } @catch (__unused NSException *exception) {
        DKSACCancel(objc_getAssociatedObject(owner, &kDKSACSessionKey));
    }
}

// pause:/viewWillDisappear:/setIsDisplaying: 共用取消逻辑，按选择子区分。
static IMP DKSACOrigOwnerBool[3];
static void DKSACOwnerBoolHook(id owner, SEL selector, BOOL value) {
    NSString *name = NSStringFromSelector(selector);
    BOOL shouldCancel = [name isEqualToString:@"setIsDisplaying:"]
                            ? !value
                            : ([name isEqualToString:@"viewWillDisappear:"] || value);
    if (shouldCancel) DKSACCancel(objc_getAssociatedObject(owner, &kDKSACSessionKey));
    NSUInteger index = [name isEqualToString:@"pause:"]
                           ? 0
                           : ([name isEqualToString:@"viewWillDisappear:"] ? 1 : 2);
    ((void (*)(id, SEL, BOOL))DKSACOrigOwnerBool[index])(owner, selector, value);
}

static void (*DKSACOrigSetModel)(id, SEL, id);
static void DKSACSetModelHook(id owner, SEL selector, id model) {
    DKSACSession *session = objc_getAssociatedObject(owner, &kDKSACSessionKey);
    if (session && session.model != model) {
        DKSACCancel(session);
        objc_setAssociatedObject(owner, &kDKSACSessionKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKSACOrigSetModel(owner, selector, model);
}

static void (*DKSACOrigSeek)(id, SEL, double, id);
static void DKSACSeekHook(id player, SEL selector, double time, id completion) {
    DKSACSession *session = objc_getAssociatedObject(player, &kDKSACSessionKey);
    // 不是我们发出的 seek（用户手动拖动等）取消待确认跳转。
    if (session.pending && DKSACIssuingSeek != (__bridge const void *)session)
        DKSACCancel(session);
    DKSACOrigSeek(player, selector, time, completion);
}

// setIsSlideingProgressbar:/setPauseBySingleClick: 置 YES 时取消。
static IMP DKSACOrigCancelBool[2];
static void DKSACCancelBoolHook(id object, SEL selector, BOOL value) {
    if (value) DKSACCancel(objc_getAssociatedObject(object, &kDKSACSessionKey));
    NSUInteger index = [NSStringFromSelector(selector)
                            isEqualToString:@"setIsSlideingProgressbar:"] ? 0 : 1;
    ((void (*)(id, SEL, BOOL))DKSACOrigCancelBool[index])(object, selector, value);
}

static void DKSACInstall(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DKSACInstalledHooks = [NSMutableSet set];
    });
    DKSACHook(@"AWEPlayInteractionViewController",
              NSSelectorFromString(@"videoPlayPeriodObserver:duration:"),
              (IMP)DKSACPeriodicHook, (IMP *)&DKSACOrigPeriodic, "v@:dd");
    NSArray<NSString *> *ownerBools = @[ @"pause:", @"viewWillDisappear:", @"setIsDisplaying:" ];
    for (NSUInteger i = 0; i < ownerBools.count; i++) {
        DKSACHook(@"AWEPlayInteractionViewController",
                  NSSelectorFromString(ownerBools[i]),
                  (IMP)DKSACOwnerBoolHook, &DKSACOrigOwnerBool[i], "v@:B");
    }
    DKSACHook(@"AWEPlayInteractionViewController", NSSelectorFromString(@"setModel:"),
              (IMP)DKSACSetModelHook, (IMP *)&DKSACOrigSetModel, "v@:@");
    DKSACHook(@"AWEPlayVideoViewController",
              NSSelectorFromString(@"setPlayerSeekTime:completion:"),
              (IMP)DKSACSeekHook, (IMP *)&DKSACOrigSeek, "v@:d@?");
    DKSACHook(@"AWEPlayInteractionContext",
              NSSelectorFromString(@"setIsSlideingProgressbar:"),
              (IMP)DKSACCancelBoolHook, &DKSACOrigCancelBool[0], "v@:B");
    DKSACHook(@"AWEPlayVideoViewController",
              NSSelectorFromString(@"setPauseBySingleClick:"),
              (IMP)DKSACCancelBoolHook, &DKSACOrigCancelBool[1], "v@:B");
}

__attribute__((constructor)) static void DKSkipAdChaptersInit(void) {
    DKSettingsRegister(DKKeySkipAdChapters, ^AWESettingItemModel *{
        NSString *info = @"依据视频进度条的原生广告章节标记，播放到广告章节时"
                         @"自动跳过该段并显示提示，继续播放并同步弹幕。"
                         @"只跳过明确标记的广告章节，未标记或时间无效的章节不处理。";
        return DKSettingsWithInfo(DKMakeSwitch(DKKeySkipAdChapters,
                                               @"自动跳过广告章节", info), info);
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        DKSACInstall();
        // 目标类可能懒加载：新 bundle 加载/回前台/延迟各重试，安装幂等。
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ DKSACInstall(); });
            };
            [NSNotificationCenter.defaultCenter
                addObserverForName:NSBundleDidLoadNotification object:nil
                             queue:nil usingBlock:retry];
            [NSNotificationCenter.defaultCenter
                addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                             queue:nil usingBlock:retry];
        });
        for (NSNumber *delay in @[ @0.5, @2, @5 ]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKSACInstall(); });
        }
    });
}
