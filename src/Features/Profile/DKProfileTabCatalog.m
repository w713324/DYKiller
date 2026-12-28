// DKProfileTabCatalog.m — 个人主页分页目录：身份为 profileTabType，旧五项沿用原开关键。

#import "DKProfileTabCatalog.h"
#import "DKKeys.h"
#import "DouyinHeaders.h"

DKCatalog *DKProfileTabCatalog(void) {
    static DKCatalog *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        catalog = [[DKCatalog alloc] initWithStorageKey:DKKeyProfileTabCatalog
            modePrefix:DKKeyProfileTabModePrefix namePrefix:DKKeyProfileTabNamePrefix
            legacyTitles:@[
                @[ DKKeyProfileRemovePostTab, @"作品" ],
                @[ DKKeyProfileRemoveDailyTab, @"日常" ],
                @[ DKKeyProfileRemoveFavoriteTab, @"收藏" ],
                @[ DKKeyProfileRemoveLikeTab, @"喜欢" ],
                @[ DKKeyProfileRemoveFootprintTab, @"足迹" ],
            ]
            groups:@[ [DKCatalogGroup groupWithTitle:@"" icon:@"ic_collection_outlined_20"] ]
            genericTitles:nil];
    });
    return catalog;
}

NSString *DKProfileTabLegacyKey(NSInteger type) {
    switch (type) {
        case 0: return DKKeyProfileRemovePostTab;
        case 38: return DKKeyProfileRemoveDailyTab;
        case 16: return DKKeyProfileRemoveFavoriteTab;
        case 2: return DKKeyProfileRemoveLikeTab;
        case 46: return DKKeyProfileRemoveFootprintTab;
        default: return nil;
    }
}

NSString *DKProfileTabRemoveKey(NSInteger type) {
    NSString *identifier = [NSString stringWithFormat:@"%ld", (long)type];
    return [DKProfileTabCatalog() modeKeyForIdentifier:identifier legacy:DKProfileTabLegacyKey(type)];
}

static id DKProfileTabValue(id object, NSString *key) {
    if (!object) return nil;
    @try { return [object valueForKey:key]; }
    @catch (__unused NSException *exception) { return nil; }
}

static NSString *DKProfileTabString(id object, NSString *key) {
    id value = DKProfileTabValue(object, key);
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *title = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return title.length ? title : nil;
}

// 模型自身的标题字段名随版本可能变化，按常见字段顺序探。
static NSString *DKProfileTabModelTitle(id tab) {
    for (NSString *key in @[ @"title", @"tabTitle", @"name", @"displayTitle", @"text" ]) {
        NSString *title = DKProfileTabString(tab, key);
        if (title) return title;
    }
    return nil;
}

void DKProfileTabRecord(id helper, NSArray *tabs) {
    if (![tabs isKindOfClass:NSArray.class] || !tabs.count) return;
    if (!NSThread.isMainThread) {
        NSArray *snapshot = [tabs copy];
        dispatch_async(dispatch_get_main_queue(), ^{ DKProfileTabRecord(helper, snapshot); });
        return;
    }
    // tabTitles 与 tabArray 平行生成，长度一致时按下标取标题最可靠。
    id titles = DKProfileTabValue(helper, @"tabTitles");
    NSArray *tabTitles = [titles isKindOfClass:NSArray.class] && [(NSArray *)titles count] == tabs.count
        ? titles : nil;
    DKCatalog *catalog = DKProfileTabCatalog();
    [tabs enumerateObjectsUsingBlock:^(id tab, NSUInteger index, __unused BOOL *stop) {
        if (![tab respondsToSelector:@selector(profileTabType)]) return;
        NSInteger type = [(AWEUserProfileTabModel *)tab profileTabType];
        NSString *identifier = [NSString stringWithFormat:@"%ld", (long)type];
        if ([catalog containsIdentifier:identifier]) return;
        NSString *legacy = DKProfileTabLegacyKey(type);
        NSString *title = nil;
        id parallel = tabTitles[index];
        if ([parallel isKindOfClass:NSString.class]) {
            title = [(NSString *)parallel stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!title.length) title = nil;
        }
        if (!title) title = DKProfileTabModelTitle(tab);
        NSString *raw = [catalog rawTitleWithTitle:title detail:nil identifier:identifier];
        if (!raw.length && !legacy) {
            // 拿不到标题的新分页也入列，名称可改，避免新分页永远没开关。
            raw = [NSString stringWithFormat:@"分页类型 %ld", (long)type];
        }
        [catalog recordIdentifier:identifier raw:raw legacy:legacy group:0 admit:nil];
    }];
}
