// DKProfileCleanTabs.xm — 个人主页的分页移除。
// 旧路径：tabArray 懒构建后按 profileTabType 过滤并回写 _tabArray / _numOfTab（全移时保留原数组）。
// 41.7 组装路径：显示数据源是 primaryTabInfos（AWEProfileTabStructModel，身份 tabId），
// 过滤时同步 assembledTabInfos/Providers/Titles 三组平行缓存，否则标题与分页 VC 错位；
// 设置改动走 updateUser:shouldRefreshTab:YES（清组装缓存）与 p_updateTabView 重载。

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKProfileClean.h"
#import "DKProfileSettingsEntry.h"
#import "DKProfileTabCatalog.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 弱表（分页编排组件），只在主线程读写。
static NSHashTable *gDKProfileTabComponents;
static NSString *gDKProfileTabLastFilter;

// 分页身份：结构体模型 tabId，旧模型 profileTabType，同一类型空间；取不到返回 NO。
static BOOL DKProfileTabTypeOf(id tab, NSInteger *outType) {
    if ([tab respondsToSelector:@selector(tabId)]) {
        *outType = [(AWEProfileTabStructModel *)tab tabId];
        return YES;
    }
    if ([tab respondsToSelector:@selector(profileTabType)]) {
        *outType = [(AWEUserProfileTabModel *)tab profileTabType];
        return YES;
    }
    return NO;
}

static BOOL DKProfileTabRemoved(id tab) {
    NSInteger type;
    if (!DKProfileTabTypeOf(tab, &type)) return NO;
    return DKPrefBool(DKProfileTabRemoveKey(type));
}

static BOOL DKProfileTabHelperMine(AWEUserProfileTabHelper *helper) {
    return [helper respondsToSelector:@selector(p_isCurrentUser)] && [helper p_isCurrentUser];
}

static NSString *DKProfileTabTypes(NSArray *tabs) {
    NSMutableArray<NSString *> *types = [NSMutableArray arrayWithCapacity:tabs.count];
    for (id tab in tabs) {
        NSInteger type;
        [types addObject:DKProfileTabTypeOf(tab, &type)
            ? [NSString stringWithFormat:@"%ld", (long)type] : @"?"];
    }
    return [types componentsJoinedByString:@","];
}

static void DKProfileTabNoteFilter(NSArray *tabs, NSArray *kept) {
    if (!NSThread.isMainThread) return;
    gDKProfileTabLastFilter = [NSString stringWithFormat:@"[%@] → [%@]%@",
        DKProfileTabTypes(tabs), DKProfileTabTypes(kept),
        kept.count ? @"" : @"（全部移除，保留原数组）"];
}

// 把过滤后的数组写回 _tabArray，分页数量写回 _numOfTab；ivar 不存在或类型不符时不写。
static void DKProfileTabStore(AWEUserProfileTabHelper *helper, NSArray *tabs) {
    Class cls = object_getClass(helper);
    Ivar array = class_getInstanceVariable(cls, "_tabArray");
    Ivar count = class_getInstanceVariable(cls, "_numOfTab");
    if (!array || !count) return;
    const char *arrayType = ivar_getTypeEncoding(array), *countType = ivar_getTypeEncoding(count);
    if (!arrayType || arrayType[0] != '@' || !countType || strcmp(countType, @encode(NSInteger)) != 0) return;
    object_setIvarWithStrongDefault(helper, array, tabs);
    *(NSInteger *)((uint8_t *)(__bridge void *)helper + ivar_getOffset(count)) = (NSInteger)tabs.count;
}

static NSArray *DKProfileTabFilter(AWEUserProfileTabHelper *helper, NSArray *tabs) {
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:tabs.count];
    for (id tab in tabs) {
        if (!DKProfileTabRemoved(tab)) [kept addObject:tab];
    }
    if (kept.count == tabs.count) return tabs;
    DKProfileTabNoteFilter(tabs, kept);
    if (!kept.count) return tabs;
    NSArray *filtered = [kept copy];
    DKProfileTabStore(helper, filtered);
    return filtered;
}

// 组装路径过滤：infos 与 assembledProviders/Titles 平行，过滤后三组缓存一并回写；
// 全移时保留原数组。任一已组装的平行组长度与 infos 不一致时整批不滤、
// 原样返回 infos：只滤 infos 会让标题/分页 VC 与 infos 错位，按 removed
// 索引删平行组还会越界。平行组为空（缓存尚未组装）不算不一致，照常过滤。
static NSArray *DKProfileTabFilterInfos(AWEUserProfileTabHelper *helper, NSArray *infos) {
    NSMutableIndexSet *removed = [NSMutableIndexSet indexSet];
    [infos enumerateObjectsUsingBlock:^(id info, NSUInteger index, __unused BOOL *stop) {
        if (DKProfileTabRemoved(info)) [removed addIndex:index];
    }];
    if (!removed.count) return infos;

    NSArray *providers = [helper respondsToSelector:@selector(assembledProviders)]
        ? [helper assembledProviders] : nil;
    if (providers && (![providers isKindOfClass:NSArray.class] ||
                      (providers.count && providers.count != infos.count))) {
        return infos;
    }
    NSArray *titles = [helper respondsToSelector:@selector(assembledTabTitles)]
        ? [helper assembledTabTitles] : nil;
    if (titles && ![titles isKindOfClass:NSArray.class]) return infos;
    // 41.7 assembledTabTitles 不是平行数组，而是 [标题, 选中标题, 备份标题]
    // 三组子数组（p_primaryTabTitlesWithInfos:providers:showNumberInTitle:
    // 返回 count=3），每组与 infos 平行；segment 按它显示，不按组过滤
    // 就会出现 infos 已过滤、标题栏仍全显。元素全是数组时逐组过滤，
    // 元素是字符串且数量平行时按旧平行数组过滤；数组与字符串混杂视为不一致。
    BOOL groupedTitles = titles.count > 0;
    BOOL flatTitles = titles.count > 0;
    for (id group in titles) {
        if ([group isKindOfClass:NSArray.class]) {
            flatTitles = NO;
            if ([group count] && [group count] != infos.count) return infos;
        } else {
            groupedTitles = NO;
        }
    }
    if (!groupedTitles && !flatTitles && titles.count) return infos;
    if (flatTitles && titles.count != infos.count) return infos;

    NSMutableArray *kept = [infos mutableCopy];
    [kept removeObjectsAtIndexes:removed];
    DKProfileTabNoteFilter(infos, kept);
    if (!kept.count) return infos;
    NSArray *filtered = [kept copy];
    if ([helper respondsToSelector:@selector(setAssembledTabInfos:)]) {
        [helper setAssembledTabInfos:filtered];
    }
    if (providers.count && [helper respondsToSelector:@selector(setAssembledProviders:)]) {
        NSMutableArray *keptProviders = [providers mutableCopy];
        [keptProviders removeObjectsAtIndexes:removed];
        [helper setAssembledProviders:[keptProviders copy]];
    }
    if (titles.count && [helper respondsToSelector:@selector(setAssembledTabTitles:)]) {
        if (groupedTitles) {
            NSMutableArray *keptGroups = [NSMutableArray arrayWithCapacity:titles.count];
            for (NSArray *group in titles) {
                if (group.count == infos.count) {
                    NSMutableArray *keptGroup = [group mutableCopy];
                    [keptGroup removeObjectsAtIndexes:removed];
                    [keptGroups addObject:[keptGroup copy]];
                } else {
                    [keptGroups addObject:group]; // 空组：尚未组装，原样保留
                }
            }
            [helper setAssembledTabTitles:[keptGroups copy]];
        } else {
            NSMutableArray *keptTitles = [titles mutableCopy];
            [keptTitles removeObjectsAtIndexes:removed];
            [helper setAssembledTabTitles:[keptTitles copy]];
        }
    }
    return filtered;
}

void DKProfileCleanTabsRefresh(void) {
    for (AWEUIOrchestrationHomeComponent *component in gDKProfileTabComponents.allObjects) {
        AWEUserProfileTabHelper *helper = [component respondsToSelector:@selector(tabHelper)] ? [component tabHelper] : nil;
        if (!DKProfileTabHelperMine(helper) || ![helper respondsToSelector:@selector(user)] ||
            ![helper respondsToSelector:@selector(updateUser:shouldRefreshTab:)] ||
            ![component respondsToSelector:@selector(p_updateTabView)]) continue;
        id user = [helper user];
        if (!user) continue;
        [helper updateUser:user shouldRefreshTab:YES];
        [component p_updateTabView];
    }
}

NSString *DKProfileCleanTabsStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"已见分页编排=%lu 最近一次过滤：%@\n", (unsigned long)gDKProfileTabComponents.allObjects.count,
        gDKProfileTabLastFilter ?: @"未过滤"];
    for (AWEUIOrchestrationHomeComponent *component in gDKProfileTabComponents.allObjects) {
        AWEUserProfileTabHelper *helper = [component respondsToSelector:@selector(tabHelper)] ? [component tabHelper] : nil;
        NSArray *infos = [helper respondsToSelector:@selector(primaryTabInfos)] ? [helper primaryTabInfos] : nil;
        NSArray *tabs = [helper respondsToSelector:@selector(tabArray)] ? [helper tabArray] : nil;
        [out appendFormat:@"  当前分页类型 infos=[%@] tabArray=[%@]\n",
            DKProfileTabTypes(infos), DKProfileTabTypes(tabs)];
    }
    [DKProfileTabCatalog() appendStatusTo:out];
    return out;
}

%hook AWEUserProfileTabHelper

- (NSArray *)tabArray {
    NSArray *tabs = %orig;
    if (![tabs isKindOfClass:NSArray.class] || !tabs.count || !DKProfileTabHelperMine(self)) return tabs;
    DKProfileTabRecord(self, tabs);
    return DKProfileTabFilter(self, tabs);
}

// 41.7 组装路径的显示数据源；旧版本无此方法时 hook 不生效。
- (NSArray *)primaryTabInfos {
    NSArray *infos = %orig;
    if (![infos isKindOfClass:NSArray.class] || !infos.count || !DKProfileTabHelperMine(self)) return infos;
    DKProfileTabRecordInfos(self, infos);
    return DKProfileTabFilterInfos(self, infos);
}

%end

%hook AWEUIOrchestrationHomeComponent

- (void)viewDidAppear {
    %orig;
    AWEUserProfileTabHelper *helper = [self respondsToSelector:@selector(tabHelper)] ? [self tabHelper] : nil;
    if (!DKProfileTabHelperMine(helper)) return;
    DKProfileComposeEntryRefresh();
    if (!gDKProfileTabComponents) gDKProfileTabComponents = [NSHashTable weakObjectsHashTable];
    [gDKProfileTabComponents addObject:self];
    // 打开主页即触发一次收录：组装路径下 tabArray 可能全程不被调用，
    // 只等显示代码调 primaryTabInfos 时机不稳，这里主动拉一次（过滤也在 hook 内完成）。
    if ([helper respondsToSelector:@selector(primaryTabInfos)]) {
        (void)[helper primaryTabInfos];
    }
}

%end
