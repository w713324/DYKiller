// DKSideBarClean.xm — 侧边栏元素隐藏（修订阶段并入 DYYY）：
// 自 DYYY.xm 的 %hook AWELeftSideBarModel 移植：在侧边栏模块数据源 -moduleModels 返回前，
// 按 moduleID 过滤掉「常用小程序」（recently_apps_module）与「常访问的人」（recently_users_module）。
// 与 DYYY 一致的连带行为（原样保留）：任一开关开启时，%new 的 filterModuleItems: 还会把
// top_area 模块的条目裁到只剩天气（weather_time_tip_component）、设置（setting_page_component）
// 与 top_area_vertical_cell ——这是 DYYY 同一 Hook 里写死的行为，没有独立开关。
// DK 已有的侧边栏功能（DKSideBarSwipe 钩 AWELeftSideBarManager、红点键 DKKeySideBarRemoveBadge）
// 与本模块不在同一类/方法上，互不影响。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 抖音左侧边栏数据模型（DouyinHeaders.h 未声明，这里给最小接口，与 DYYY 的 AwemeHeaders.h 一致）。
@interface AWELeftSideBarModel : NSObject
- (NSArray *)moduleModels;
- (id)filterModuleItems:(id)moduleModel;
@end

@interface AWELeftSideBarModuleModel : NSObject
@property (nonatomic, copy) NSString *moduleID;
@property (nonatomic, copy) NSArray *items;
@end

@interface AWELeftSideBarBusinessModel : NSObject
@property (nonatomic, copy) NSString *businessType;
@end

%group DKSideBarClean

%hook AWELeftSideBarModel

- (NSArray *)moduleModels {
    NSArray *originalModels = %orig;

    BOOL shouldHideRecentApps = DKPrefBool(DKKeyHideSidebarRecentApps);
    BOOL shouldHideRecentUsers = DKPrefBool(DKKeyHideSidebarRecentUsers);

    if (!shouldHideRecentApps && !shouldHideRecentUsers) {
        return originalModels;
    }

    NSMutableArray *filteredModels = [NSMutableArray arrayWithCapacity:originalModels.count];

    for (id moduleModel in originalModels) {
        if ([moduleModel respondsToSelector:@selector(moduleID)]) {
            NSString *moduleID = [moduleModel moduleID];

            if (shouldHideRecentApps && [moduleID isEqualToString:@"recently_apps_module"]) {
                continue;
            }

            if (shouldHideRecentUsers && [moduleID isEqualToString:@"recently_users_module"]) {
                continue;
            }
        }

        id filteredModule = [self filterModuleItems:moduleModel];
        if (filteredModule) {
            [filteredModels addObject:filteredModule];
        }
    }

    return [filteredModels copy];
}

%new
- (id)filterModuleItems:(id)moduleModel {
    if (![moduleModel respondsToSelector:@selector(items)] || ![moduleModel respondsToSelector:@selector(moduleID)]) {
        return moduleModel;
    }

    NSString *moduleID = [moduleModel moduleID];
    NSArray *originalItems = [moduleModel items];

    if ([moduleID isEqualToString:@"top_area"]) {
        // 只保留天气、设置、扫一扫（与 DYYY 一致）。
        NSMutableArray *filteredItems = [NSMutableArray array];

        for (AWELeftSideBarBusinessModel *item in originalItems) {
            if ([item respondsToSelector:@selector(businessType)]) {
                NSString *businessType = item.businessType;

                if ([businessType isEqualToString:@"weather_time_tip_component"] ||
                    [businessType isEqualToString:@"setting_page_component"] ||
                    [businessType isEqualToString:@"top_area_vertical_cell"]) {
                    [filteredItems addObject:item];
                }
            }
        }

        // 创建新的模块对象，保持原有属性但更新 items。
        if ([moduleModel respondsToSelector:@selector(copy)]) {
            id newModule = [moduleModel copy];
            if ([newModule respondsToSelector:@selector(setItems:)]) {
                [newModule setItems:[filteredItems copy]];
            }
            return newModule;
        }
    }

    return moduleModel;
}

%end

%end // DKSideBarClean

%ctor {
    DKSettingsRegister(DKKeyHideSidebarRecentApps, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideSidebarRecentApps, @"隐藏常用小程序",
                            @"侧边栏不再显示「常用小程序」模块。");
    });
    DKSettingsRegister(DKKeyHideSidebarRecentUsers, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyHideSidebarRecentUsers, @"隐藏常访问的人",
                            @"侧边栏不再显示「常访问的人」模块。");
    });

    Class model = NSClassFromString(@"AWELeftSideBarModel");
    if (model && class_getInstanceMethod(model, @selector(moduleModels))) {
        %init(DKSideBarClean);
    }
}
