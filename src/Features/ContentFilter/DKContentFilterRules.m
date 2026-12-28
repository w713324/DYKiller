// DKContentFilterRules.m — 内容类型判据、精确点赞解析与保持数组契约的稳定筛选。
#import "DKContentFilter.h"
#import <CoreFoundation/CoreFoundation.h>
#import <limits.h>
#import <math.h>

BOOL DKFilterParseInteger(NSString *text, long long *value) {
    if (![text isKindOfClass:NSString.class]) return NO;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return NO;
    unsigned long long number = 0;
    for (NSUInteger i = 0; i < trimmed.length; i++) {
        unichar digit = [trimmed characterAtIndex:i];
        if (digit < '0' || digit > '9') return NO;
        unsigned int n = digit - '0';
        if (number > ((unsigned long long)LLONG_MAX - n) / 10) return NO;
        number = number * 10 + n;
    }
    if (value) *value = (long long)number;
    return YES;
}

BOOL DKFilterLikeCount(id raw, long long *value) {
    if ([raw isKindOfClass:NSString.class]) return DKFilterParseInteger(raw, value);
    if (![raw isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)raw) == CFBooleanGetTypeID()) return NO;
    @try {
        NSDecimal decimal = [raw decimalValue];
        if (NSDecimalIsNotANumber(&decimal)) return NO;
        NSDecimal zero = NSDecimalNumber.zero.decimalValue;
        NSDecimal maximum = [NSDecimalNumber decimalNumberWithString:@"9223372036854775807"].decimalValue;
        if (NSDecimalCompare(&decimal, &zero) == NSOrderedAscending
            || NSDecimalCompare(&decimal, &maximum) == NSOrderedDescending) return NO;
        NSDecimal rounded;
        NSDecimalRound(&rounded, &decimal, 0, NSRoundDown);
        if (NSDecimalCompare(&decimal, &rounded) != NSOrderedSame) return NO;
        if (value) *value = [[NSDecimalNumber decimalNumberWithDecimal:decimal] longLongValue];
        return YES;
    } @catch (__unused NSException *exception) { return NO; }
}

BOOL DKFilterIsLive(id model) {
    return DKFilterIsClass(model, @"AWEAwemeModel")
        && (DKFilterBool(model, @selector(isLive)) || DKFilterObject(model, @selector(cellRoom)) != nil);
}

BOOL DKFilterSpecialCard(id model, DKFilterCardKind *kind) {
    if (!DKFilterIsClass(model, @"AWEAwemeModel")) return NO;
    // 原生与 Lynx 特殊卡共用该卡模型，过滤按业务号分类。
    id card = DKFilterObject(model, @selector(hotSpotLynxCardModel));
    if (card) {
        if (kind) *kind = DKFilterCardKindForBusiness(DKFilterObject(card, @selector(businessID)));
        return YES;
    }
    // POI 动态卡片（团购/门店卡）没有 hotSpotLynxCardModel，按 dCardModel 归电商。
    if (DKFilterObject(model, @selector(dCardModel))) {
        if (kind) *kind = DKFilterCardEcommerce;
        return YES;
    }
    return NO;
}

BOOL DKFilterIsArticle(id model) {
    return DKFilterIsClass(model, @"AWEAwemeModel") && DKFilterObject(model, @selector(articleInfo)) != nil;
}

// 商家笔记由 POI 富内容的目标链接确认。
BOOL DKFilterIsMerchantNote(id model) {
    if (!DKFilterIsClass(model, @"AWEAwemeModel")) return NO;
    id rich = DKFilterObject(model, @selector(specialRichAwemeModel));
    if (!rich) return NO;
    id scheme = DKFilterObject(rich, @selector(detailScheme));
    BOOL poiScheme = [scheme isKindOfClass:NSString.class] && [scheme hasPrefix:@"aweme://poi/"];
    return poiScheme;
}

static BOOL DKFilterIsRecommended(id model, DKFilterSource source, DKFilterCounts *counts) {
    if (source == DKFilterSourceOther || source == DKFilterSourceConflict) return NO;
    id refer = DKFilterObject(model, @selector(referString));
    // 模型的明确非推荐来源优先，阻止主动插入的其他页面内容进入推荐规则。
    if ([refer isKindOfClass:NSString.class] && [refer length]) return [refer isEqualToString:@"homepage_hot"];
    if (source == DKFilterSourceRecommended) return YES;
    counts->unknownSource++;
    return NO;
}

// 客户端插入的特殊卡没有页面批次来源，只按模型来源确认首页推荐。按业务号所属类别的开关判定；
// 业务号不是字符串时交给宿主。
DKFilterInsertDecision DKFilterSpecialCardInsert(id businessID, id model, DKFilterConfig config) {
    if (![businessID isKindOfClass:NSString.class]) return DKFilterInsertKeep;
    if (!(config.removeCards & DKFilterCardBit(DKFilterCardKindForBusiness(businessID)))) return DKFilterInsertKeep;
    id refer = DKFilterObject(model, @selector(referString));
    if (![refer isKindOfClass:NSString.class] || ![refer length]) return DKFilterInsertUnknownSource;
    return [refer isEqualToString:@"homepage_hot"] ? DKFilterInsertCancel : DKFilterInsertKeep;
}

// 作品发布时间（createTime，秒/毫秒/微秒都归一到秒）；缺失或脏数据返回 NO，调用方保留作品。
static BOOL DKFilterCreateTime(id model, NSTimeInterval *value) {
    id raw = DKFilterObject(model, @selector(createTime));
    double seconds = 0;
    if ([raw isKindOfClass:NSDate.class]) seconds = [raw timeIntervalSince1970];
    else if ([raw isKindOfClass:NSNumber.class]
             && CFGetTypeID((__bridge CFTypeRef)raw) != CFBooleanGetTypeID()) seconds = [raw doubleValue];
    else if ([raw isKindOfClass:NSString.class]) {
        NSScanner *scanner = [NSScanner scannerWithString:raw];
        if (![scanner scanDouble:&seconds] || !scanner.isAtEnd) return NO;
    } else return NO;
    if (!isfinite(seconds) || seconds <= 0) return NO;
    for (unsigned i = 0; i < 3 && seconds > 4102444800.0; i++) seconds /= 1000.0; // 毫秒/微秒转秒
    if (seconds < 978307200.0) return NO; // 2001 年前视为脏数据
    if (seconds > NSDate.date.timeIntervalSince1970 + 86400) return NO; // 未来时间保留
    if (value) *value = seconds;
    return YES;
}

id DKFilterApplyArray(id array, DKFilterConfig config, DKFilterSource source,
                     DKFilterStage stage, DKFilterCounts *result) {
    DKFilterCounts counts = {0};
    if (![array isKindOfClass:NSArray.class]) { if (result) *result = counts; return array; }
    NSArray *original = array;
    counts.input = counts.output = original.count;
    BOOL ads = config.removeAds && (stage & DKFilterStageAds);
    BOOL live = config.removeLive && (stage & DKFilterStageLive);
    BOOL music = config.removeMusic && (stage & DKFilterStageMusic);
    NSUInteger cards = (stage & DKFilterStageCards) ? config.removeCards : 0;
    BOOL article = config.removeArticles && (stage & DKFilterStageArticle);
    BOOL notes = config.removeMerchantNotes && (stage & DKFilterStageMerchantNote);
    BOOL likes = config.lowLikes && config.minimumLikes > 0 && (stage & DKFilterStageLikes);
    BOOL timeLimit = config.timeLimitDays > 0 && (stage & DKFilterStageTimeLimit);
    BOOL recommended = live || music || cards || article || notes || likes || timeLimit;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval timeLimitSeconds = (NSTimeInterval)config.timeLimitDays * 86400.0;
    if (!ads && !recommended) { if (result) *result = counts; return array; }

    NSMutableIndexSet *removed = [NSMutableIndexSet indexSet];
    NSUInteger index = 0;
    DKFilterCardKind kind = DKFilterCardOther;
    for (id model in original) {
        DKFilterAdReason reason = DKFilterAdModel(model);
        if (reason && ads) {
            [removed addIndex:index]; counts.ads++; counts.adReasons |= reason;
        } else if (DKFilterIsClass(model, @"AWEAwemeModel") && recommended
                   && DKFilterIsRecommended(model, source, &counts)) {
            BOOL isLive = DKFilterIsLive(model);
            // 直播模型只受「移除直播」管：移除直播关时整段跳过时限/低赞
            // （与设置文案「直播与广告不受影响」一致，广告仍由上面的
            // reason 分支与 !reason 门控）；音乐/卡片/图文/商家笔记同样
            // 只管非直播模型。
            if (isLive && live) {
                [removed addIndex:index]; counts.live++;
            } else if (!isLive && music && DKFilterObject(model, @selector(musicCard))) {
                [removed addIndex:index]; counts.music++;
            } else if (!isLive && cards && DKFilterSpecialCard(model, &kind) && (cards & DKFilterCardBit(kind))) {
                [removed addIndex:index]; counts.cards[kind]++;
            } else if (!isLive && article && DKFilterIsArticle(model)) {
                [removed addIndex:index]; counts.articles++;
            } else if (!isLive && notes && DKFilterIsMerchantNote(model)) {
                [removed addIndex:index]; counts.merchantNotes++;
            } else if (!isLive && !reason && (timeLimit || likes)) {
                // 时限与低赞顺序判定：超时先移除，未超时再看点赞（广告不走这两项）。
                BOOL removedByTime = NO;
                if (timeLimit) {
                    NSTimeInterval created = 0;
                    if (!DKFilterCreateTime(model, &created)) counts.unknownTime++;
                    else if (now - created > timeLimitSeconds) {
                        [removed addIndex:index]; counts.timeLimit++; removedByTime = YES;
                    }
                }
                if (!removedByTime && likes) {
                    id statistics = DKFilterObject(model, @selector(statistics));
                    long long count = 0;
                    if (!DKFilterLikeCount(DKFilterObject(statistics, @selector(diggCount)), &count)) counts.unknownLikes++;
                    else if (count < config.minimumLikes) { [removed addIndex:index]; counts.likes++; }
                }
            }
        }
        index++;
    }
    counts.output -= removed.count;
    if (result) *result = counts;
    if (!removed.count) return array;
    NSMutableArray *filtered = [original mutableCopy];
    [filtered removeObjectsAtIndexes:removed];
    return [array isKindOfClass:NSMutableArray.class] ? filtered : [filtered copy];
}
