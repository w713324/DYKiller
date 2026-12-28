// DKInteractionIconRules.m — 互动图标的槽位识别：把抖音的图标资源名映射到设置槽位。

#import "DKInteractionIconRules.h"
#import "DKKeys.h"

static BOOL DKIconNameInFamily(NSString *name, NSString *family) {
    return [name isEqualToString:family] || [name hasPrefix:[family stringByAppendingString:@"_"]];
}

DKInteractionIconSlot DKInteractionIconSlotForName(NSString *name) {
    if (![name isKindOfClass:NSString.class]) return DKInteractionIconUnknown;
    // 收藏两态按 DYYY 的旧名取族：icon_home_unfavorite / icon_home_favorite，
    // 前缀匹配同时覆盖 _v2、_active、_imactive、_legou 等后缀变体。
    NSArray *families = @[ @"icon_home_like_before", @"icon_home_like_after", @"icon_home_comment",
        @"icon_home_unfavorite", @"icon_home_favorite", @"iconHomeShareRight" ];
    for (NSInteger slot = 0; slot < (NSInteger)families.count; slot++) {
        if (DKIconNameInFamily(name, families[slot])) return (DKInteractionIconSlot)slot;
    }
    // 图文卡片的 mask 图标族分别映射到点赞、收藏和分享槽位。
    static NSDictionary<NSString *, NSNumber *> *masks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        masks = @{ @"img_like_mask": @(DKInteractionIconLikeBefore),
                   @"img_collect_mask": @(DKInteractionIconFavoriteBefore),
                   @"img_share_mask": @(DKInteractionIconShare) };
    });
    for (NSString *family in masks) {
        if (DKIconNameInFamily(name, family)) return (DKInteractionIconSlot)masks[family].integerValue;
    }
    if (DKIconNameInFamily(name, @"icon_home_share_v2")) return DKInteractionIconShare;
    // 41.7 新样式的驼峰 v2 命名（iconHomeLikeBefore_v2 等一整套），旧族一个都匹配不上。
    // 已点赞/已收藏的 After 族与 Before/通用族互不覆盖（族匹配只认
    // 本名或本名加下划线后缀），必须单列，否则已点赞/已收藏图标漏映射。
    if (DKIconNameInFamily(name, @"iconHomeLikeBefore")) return DKInteractionIconLikeBefore;
    if (DKIconNameInFamily(name, @"iconHomeLikeAfter")) return DKInteractionIconLikeAfter;
    if (DKIconNameInFamily(name, @"iconHomeComment")) return DKInteractionIconComment;
    if (DKIconNameInFamily(name, @"iconHomeCollectBefore")) return DKInteractionIconFavoriteBefore;
    if (DKIconNameInFamily(name, @"iconHomeCollectAfter")) return DKInteractionIconFavoriteAfter;
    if (DKIconNameInFamily(name, @"iconHomeUnfavorite")) return DKInteractionIconFavoriteBefore;
    if (DKIconNameInFamily(name, @"iconHomeFavoriteBefore")) return DKInteractionIconFavoriteBefore;
    if (DKIconNameInFamily(name, @"iconHomeFavoriteAfter")) return DKInteractionIconFavoriteAfter;
    if (DKIconNameInFamily(name, @"iconHomeFavorite")) return DKInteractionIconFavoriteAfter;
    if (DKIconNameInFamily(name, @"iconHomeCollect")) return DKInteractionIconFavoriteBefore;
    if (DKIconNameInFamily(name, @"iconHomeShare")) return DKInteractionIconShare;
    return DKInteractionIconUnknown;
}

NSString *DKInteractionIconStyleKey(DKInteractionIconSlot slot) {
    switch (slot) {
        case DKInteractionIconLikeBefore: case DKInteractionIconLikeAfter: return DKKeyInteractionLikeStyle;
        case DKInteractionIconComment: return DKKeyInteractionCommentStyle;
        case DKInteractionIconFavoriteBefore: case DKInteractionIconFavoriteAfter: return DKKeyInteractionFavoriteStyle;
        case DKInteractionIconShare: return DKKeyInteractionShareStyle;
        default: return nil;
    }
}

NSString *DKInteractionIconAssetKey(DKInteractionIconSlot slot) {
    NSArray *keys = @[ DKKeyInteractionLikeBeforeIcon, DKKeyInteractionLikeAfterIcon, DKKeyInteractionCommentIcon,
        DKKeyInteractionFavoriteBeforeIcon, DKKeyInteractionFavoriteAfterIcon, DKKeyInteractionShareIcon ];
    return slot >= 0 && slot < (NSInteger)keys.count ? keys[slot] : nil;
}

NSString *DKInteractionIconTitle(DKInteractionIconSlot slot) {
    NSArray *titles = @[ @"未点赞", @"已点赞", @"评论", @"未收藏", @"已收藏", @"分享" ];
    return slot >= 0 && slot < (NSInteger)titles.count ? titles[slot] : nil;
}

NSArray<NSString *> *DKInteractionIconOptions(DKInteractionIconSlot slot) {
    switch (slot) {
        case DKInteractionIconLikeBefore: case DKInteractionIconLikeAfter: return @[ @"默认", @"小爱心", @"大拇指", @"自定义" ];
        case DKInteractionIconComment: return @[ @"默认", @"文字气泡", @"消息气泡", @"自定义" ];
        case DKInteractionIconFavoriteBefore: case DKInteractionIconFavoriteAfter: return @[ @"默认", @"星星", @"书签", @"自定义" ];
        case DKInteractionIconShare: return @[ @"默认", @"小箭头", @"纸飞机", @"自定义" ];
        default: return @[];
    }
}

BOOL DKInteractionIconIsActive(DKInteractionIconSlot slot) {
    return slot == DKInteractionIconLikeAfter || slot == DKInteractionIconFavoriteAfter;
}
