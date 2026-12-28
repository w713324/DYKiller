// DKProfileTabCatalog.m — 个人主页分页目录：身份为 profileTabType/tabId，旧五项沿用原开关键。
// 41.7 起主页分页走 primaryTabInfos 组装路径（AWEProfileTabStructModel，身份 tabId），
// tabArray 不再是显示数据源；两条路径都收录，身份空间一致。

#import "DKProfileTabCatalog.h"
#import "DKKeys.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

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

static NSString *DKProfileTabCleanTitle(id value) {
    if ([value isKindOfClass:NSArray.class]) {
        // 平行标题元素可能是 [标题, 选中标题] 一类数组，取首个字符串。
        for (id item in (NSArray *)value) {
            NSString *title = DKProfileTabCleanTitle(item);
            if (title) return title;
        }
        return nil;
    }
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *title = [(NSString *)value stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return title.length ? title : nil;
}

static NSString *DKProfileTabString(id object, NSString *key) {
    return DKProfileTabCleanTitle(DKProfileTabValue(object, key));
}

// 模型自身的标题字段名随版本可能变化，按常见字段顺序探。
// tabShowName/name 是结构体模型的服务端原名，不带数量装饰，优先于平行标题。
static NSString *DKProfileTabModelTitle(id tab) {
    for (NSString *key in @[ @"tabShowName", @"name", @"title", @"tabTitle", @"displayTitle", @"text" ]) {
        NSString *title = DKProfileTabString(tab, key);
        if (title) return title;
    }
    return nil;
}

// 直接读 ivar，避免 valueForKey:@"tabTitles" 触发 tabTitles 方法
// （41.7 该方法会转 primaryTabInfos，与收录互相递归）。
static NSArray *DKProfileTabIvarArray(id object, const char *name) {
    if (!object) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    if (!ivar) return nil;
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:NSArray.class] ? value : nil;
}

// helper 的平行标题数组：assembledTabTitles（41.7 组装路径）优先，其次 _tabTitles ivar。
static NSArray *DKProfileTabParallelTitles(id helper, NSUInteger count) {
    NSArray *titles = nil;
    if ([helper respondsToSelector:@selector(assembledTabTitles)]) {
        id value = DKProfileTabValue(helper, @"assembledTabTitles");
        if ([value isKindOfClass:NSArray.class]) titles = value;
    }
    if (!titles) titles = DKProfileTabIvarArray(helper, "_tabTitles");
    // assembledTabTitles 是 [标题, 选中标题, 备份标题] 三组子数组，取第一组；
    // _tabTitles 同样是三组结构。元素是字符串时才是平行数组本身。
    if (titles.count && [titles.firstObject isKindOfClass:NSArray.class]) {
        titles = titles.firstObject;
    }
    return titles.count == count ? titles : nil;
}

static void DKProfileTabRecordOne(DKCatalog *catalog, NSInteger type, NSString *title) {
    NSString *identifier = [NSString stringWithFormat:@"%ld", (long)type];
    if ([catalog containsIdentifier:identifier]) return;
    NSString *legacy = DKProfileTabLegacyKey(type);
    NSString *raw = [catalog rawTitleWithTitle:title detail:nil identifier:identifier];
    if (!raw.length && !legacy) {
        // 拿不到标题的新分页也入列，名称可改，避免新分页永远没开关。
        raw = [NSString stringWithFormat:@"分页类型 %ld", (long)type];
    }
    [catalog recordIdentifier:identifier raw:raw legacy:legacy group:0 admit:nil];
}

void DKProfileTabRecord(id helper, NSArray *tabs) {
    if (![tabs isKindOfClass:NSArray.class] || !tabs.count) return;
    if (!NSThread.isMainThread) {
        NSArray *snapshot = [tabs copy];
        dispatch_async(dispatch_get_main_queue(), ^{ DKProfileTabRecord(helper, snapshot); });
        return;
    }
    NSArray *tabTitles = DKProfileTabParallelTitles(helper, tabs.count);
    DKCatalog *catalog = DKProfileTabCatalog();
    [tabs enumerateObjectsUsingBlock:^(id tab, NSUInteger index, __unused BOOL *stop) {
        if (![tab respondsToSelector:@selector(profileTabType)]) return;
        NSInteger type = [(AWEUserProfileTabModel *)tab profileTabType];
        NSString *title = DKProfileTabModelTitle(tab)
            ?: DKProfileTabCleanTitle(tabTitles ? tabTitles[index] : nil);
        DKProfileTabRecordOne(catalog, type, title);
    }];
}

void DKProfileTabRecordInfos(id helper, NSArray *infos) {
    if (![infos isKindOfClass:NSArray.class] || !infos.count) return;
    if (!NSThread.isMainThread) {
        NSArray *snapshot = [infos copy];
        dispatch_async(dispatch_get_main_queue(), ^{ DKProfileTabRecordInfos(helper, snapshot); });
        return;
    }
    NSArray *tabTitles = DKProfileTabParallelTitles(helper, infos.count);
    DKCatalog *catalog = DKProfileTabCatalog();
    [infos enumerateObjectsUsingBlock:^(id info, NSUInteger index, __unused BOOL *stop) {
        NSInteger type;
        if ([info respondsToSelector:@selector(tabId)]) {
            type = [(AWEProfileTabStructModel *)info tabId];
        } else if ([info respondsToSelector:@selector(profileTabType)]) {
            type = [(AWEUserProfileTabModel *)info profileTabType];
        } else {
            return;
        }
        NSString *title = DKProfileTabModelTitle(info)
            ?: DKProfileTabCleanTitle(tabTitles ? tabTitles[index] : nil);
        DKProfileTabRecordOne(catalog, type, title);
    }];
}
