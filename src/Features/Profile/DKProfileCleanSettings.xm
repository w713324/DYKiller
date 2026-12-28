// DKProfileCleanSettings.xm — 个人主页精简的设置项：三档单选与分页移除开关，改值后立即刷新所属部分。

#import "DKProfileClean.h"
#import "DKProfileTabCatalog.h"
#import "DKCatalogSettings.h"
#import "DKUtils.h"
#import "DKKeys.h"
#import "DKSettings.h"

typedef void (*DKProfileCleanRefresher)(void);

static dispatch_block_t DKProfileCleanOnMain(DKProfileCleanRefresher refresh) {
    return ^{
        if (NSThread.isMainThread) refresh();
        else dispatch_async(dispatch_get_main_queue(), ^{ refresh(); });
    };
}

// 胶囊行移除后昵称区高度可能变化，重建组件后再让头部重算分区。
static void DKProfileCleanCapsuleRefresh(void) {
    DKProfileCleanNameAreaRefresh();
    DKProfileCleanHeaderRefresh();
}

static void DKProfileCleanServiceAreaRefresh(void) {
    DKProfileSettingsEntryRefresh();
    DKProfileCleanHeaderRefresh();
}

static DKProfileCleanRefresher DKProfileCleanRefresherForKey(NSString *key) {
    if ([key isEqualToString:DKKeyProfileAddFriendMode] || [key isEqualToString:DKKeyProfileVisitorMode] ||
        [key isEqualToString:DKKeyProfileSearchMode] || [key isEqualToString:DKKeyProfileSideBarMode]) {
        return DKProfileCleanTopBarRefresh;
    }
    if ([key isEqualToString:DKKeyProfileAvatarPlusMode] || [key isEqualToString:DKKeyProfileSwitchAccountMode]) {
        return DKProfileCleanNameAreaRefresh;
    }
    if ([key isEqualToString:DKKeyProfileCapsuleMode]) return DKProfileCleanCapsuleRefresh;
    return DKProfileCleanHeaderRefresh;
}

static AWESettingItemModel *DKProfileCleanChoiceItem(NSString *key, NSString *title, NSString *info) {
    AWESettingItemModel *item = DKMakeChoice(key, title, @[ @"显示", @"隐藏", @"移除" ]);
    DKSettingsOnChange(item, DKProfileCleanOnMain(DKProfileCleanRefresherForKey(key)));
    return DKSettingsWithInfo(item, info);
}

static AWESettingItemModel *DKProfileCleanTabItem(NSString *key, NSString *title, NSString *info) {
    AWESettingItemModel *item = DKMakeSwitch(key, title, info);
    DKSettingsOnChange(item, DKProfileCleanOnMain(DKProfileCleanTabsRefresh));
    return item;
}


// 分页目录页：旧五项常驻，新分页类型在个人主页遇到后自动收录、逐项生成移除开关。
static void DKProfileTabsOpen(UIViewController *presenter) {
    DKCatalog *catalog = DKProfileTabCatalog();
    NSMutableArray<AWESettingItemModel *> *rows = [NSMutableArray array];
    NSMutableSet<NSString *> *shown = [NSMutableSet set];
    NSArray<NSArray<NSString *> *> *legacy = @[
        @[ DKKeyProfileRemovePostTab, @"作品" ], @[ DKKeyProfileRemoveDailyTab, @"日常" ],
        @[ DKKeyProfileRemoveFavoriteTab, @"收藏" ], @[ DKKeyProfileRemoveLikeTab, @"喜欢" ],
        @[ DKKeyProfileRemoveFootprintTab, @"足迹" ],
    ];
    for (NSArray<NSString *> *entry in legacy) {
        [shown addObject:entry[0]];
        [rows addObject:DKProfileCleanTabItem(entry[0],
            [NSString stringWithFormat:@"移除%@", entry[1]],
            [NSString stringWithFormat:@"移除个人主页的「%@」分页，其余分页随之重排。全部分页都移除时保持原样。", entry[1]])];
    }
    for (DKCatalogEntry *entry in catalog.entries) {
        NSString *key = [catalog modeKeyForEntry:entry];
        if ([shown containsObject:key]) continue;
        [shown addObject:key];
        NSString *title = [catalog titleForEntry:entry] ?: entry.identifier;
        [rows addObject:DKProfileCleanTabItem(key,
            [NSString stringWithFormat:@"移除%@", title],
            [NSString stringWithFormat:@"移除个人主页的「%@」分页（自动收录），其余分页随之重排。全部分页都移除时保持原样。", title])];
    }
    NSMutableArray<AWESettingSectionModel *> *sections = [NSMutableArray array];
    [sections addObject:DKSettingsMakeSection(@"已收录分页", nil, rows)];
    if (catalog.entries.count) {
        AWESettingItemModel *rename = DKCatalogRenameItem(DKKeyProfileTabRenamePage, @[ catalog ],
            @"给不直观的分页起一个自己看得懂的名字。",
            @"先打开个人主页，再回来命名。");
        [sections addObject:DKSettingsMakeSection(@"名称", nil, @[ rename ])];
    }
    NSString *note = @"打开个人主页时自动收录遇到的分页，新分页会出现在这里逐项开关；"
        @"作品、日常、收藏、喜欢、足迹沿用原来的开关。";
    DKSettingsPushNotedSections(presenter, @"分页", note, sections);
}

%ctor {
    NSArray<NSArray<NSString *> *> *choices = @[
        // 顶栏
        @[ DKKeyProfileAddFriendMode, @"添加好友",
           @"个人主页顶栏左上角的「添加好友」。隐藏：不显示，原位置仍可点击；移除：不显示、不可点击。" ],
        @[ DKKeyProfileVisitorMode, @"访客",
           @"个人主页顶栏的「新访客」胶囊。隐藏：不显示，原位置仍可点击查看访客；移除：不显示、不可点击。" ],
        @[ DKKeyProfileSearchMode, @"搜索图标",
           @"个人主页顶栏右侧的搜索图标。隐藏：不显示，原位置仍可点击搜索；移除：不显示、不可点击，访客胶囊随之右移。" ],
        @[ DKKeyProfileSideBarMode, @"侧栏图标",
           @"个人主页顶栏右上角的侧栏图标（≡）。隐藏：不显示，原位置仍可点击打开侧栏；移除：不显示、不可点击，左侧图标随之右移。" ],
        // 头像与昵称
        @[ DKKeyProfileAvatarPlusMode, @"头像加号",
           @"头像右下角的加号（发日常）。隐藏：不显示，原位置仍可点击发日常；移除：不显示，点该处等同点头像。两档都不在头像上留加号的缺口。" ],
        @[ DKKeyProfileSwitchAccountMode, @"切换账号箭头",
           @"昵称后的下拉箭头（切换账号）及其未读点。隐藏：不显示，原位置仍可点击切换账号；移除：不显示、不可点击。" ],
        @[ DKKeyProfileCapsuleMode, @"昵称下方胶囊",
           @"抖音号下方的胶囊行（如「创建 AI 形象」），按所在位置识别，内容变化后同样生效。隐藏：不显示，原位置仍可点击；移除：不显示、不可点击，昵称区随之收拢。" ],
        // 数据与按钮
        @[ DKKeyProfileStatsMode, @"获赞与关注数据",
           @"获赞、互关、关注、粉丝整行。隐藏：不显示，原位置仍可点击；移除：不显示、不可点击，编辑主页保持原位；与编辑主页都移除时整行收起。" ],
        @[ DKKeyProfileEditMode, @"编辑主页",
           @"数据右侧的「编辑主页」按钮。隐藏：不显示，原位置仍可点击；移除：不显示、不可点击。" ],
        // 内容
        @[ DKKeyProfileGuideBannerMode, @"发布引导横幅",
           @"功能入口下方的发布引导横幅（如「记录下幸福瞬间」），按所在位置识别，内容变化后同样生效。隐藏：不显示，原位置仍可点击；移除：不显示、不可点击，下方分页栏随之上移。" ],
    ];
    for (NSArray<NSString *> *entry in choices) {
        NSString *key = entry[0], *title = entry[1], *info = entry[2];
        DKSettingsRegister(key, ^AWESettingItemModel *{ return DKProfileCleanChoiceItem(key, title, info); });
    }

    DKSettingsRegister(DKKeyProfileRemoveServiceArea, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyProfileRemoveServiceArea, @"移除主页功能区",
            @"移除个人主页的功能区（观看历史、稍后再看、全部功能等入口所在的一整行），下方内容随之上移，不占位。"
            @"开启后「插件工具」里的 DYKiller 主页入口也不再显示。");
        DKSettingsOnChange(item, DKProfileCleanOnMain(DKProfileCleanServiceAreaRefresh));
        return item;
    });

    DKSettingsRegister(DKKeyProfileTabsPage, ^{
        AWESettingItemModel *item = DKMakeAction(DKKeyProfileTabsPage, @"分页目录", nil,
            ^(__unused AWESettingItemModel *row, UIViewController *presenter) {
                DKProfileTabsOpen(presenter);
            });
        // 分页移除是开关 BOOL 存值（前缀族 + 旧五项），单独按 BOOL 声明落盘值：
        // idSetWithPrefix + boolWithKey。不能借三档目录的 DKCatalogValues
        // （integerMap/integer 声明与 BOOL 存值对不上，备份会丢）；评论/播放
        // 三档目录仍走 DKCatalogValues，不受影响。改名仍走 stringMap，
        // maxWidth 与 DKCatalogSettings 的重命名页一致（24）。
        DKCatalog *tabCatalog = DKProfileTabCatalog();
        NSMutableArray<DKSettingsValue *> *tabValues = [NSMutableArray arrayWithObjects:
            [DKSettingsValue idSetWithPrefix:tabCatalog.modePrefix],
            [DKSettingsValue stringMapWithPrefix:tabCatalog.namePrefix maxWidth:24], nil];
        for (NSString *legacyKey in tabCatalog.legacyKeys) {
            [tabValues addObject:[DKSettingsValue boolWithKey:legacyKey]];
        }
        DKSettingsWithValues(item, tabValues,
            ^NSString *(NSArray *stored, BOOL brief) {
                // 存值依次为：新分页已移除 ID 数组（idSet）、改名前缀族、旧五项开关。
                DKCatalog *catalog = DKProfileTabCatalog();
                NSMutableArray<NSString *> *removed = [NSMutableArray array];
                NSMutableSet<NSString *> *shown = [NSMutableSet set];
                void (^addRemoved)(NSString *) = ^(NSString *title) {
                    if (title.length && ![shown containsObject:title]) {
                        [shown addObject:title];
                        [removed addObject:title];
                    }
                };
                id modes = stored.count ? stored[0] : nil;
                if ([modes isKindOfClass:NSArray.class]) {
                    for (id identifier in (NSArray *)modes) {
                        if (![identifier isKindOfClass:NSString.class]) continue;
                        addRemoved([catalog titleForIdentifier:identifier legacy:nil]
                                   ?: identifier);
                    }
                } else if ([modes isKindOfClass:NSDictionary.class]) {
                    // 旧备份的 integerMap 形态兼容：值为真才算移除。
                    for (NSString *identifier in (NSDictionary *)modes) {
                        if ([modes[identifier] boolValue]) {
                            addRemoved([catalog titleForIdentifier:identifier legacy:nil]
                                       ?: identifier);
                        }
                    }
                }
                [catalog.legacyKeys enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index,
                                                                  __unused BOOL *stop) {
                    NSUInteger at = index + 2;
                    if (at < stored.count && [stored[at] isKindOfClass:NSNumber.class]
                        && [stored[at] boolValue]) {
                        addRemoved([catalog legacyTitleForKey:key] ?: key);
                    }
                }];
                if (!removed.count) return @"未移除分页";
                return brief ? [NSString stringWithFormat:@"移除 %lu 项", (unsigned long)removed.count]
                             : [NSString stringWithFormat:@"移除%@",
                                   [removed componentsJoinedByString:@"、"]];
            });
        return DKSettingsOnChange(item, DKProfileCleanOnMain(DKProfileCleanTabsRefresh));
    });
}
