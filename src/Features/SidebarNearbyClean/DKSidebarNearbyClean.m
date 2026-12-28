// DKSidebarNearbyClean.m — 左侧边栏隐藏「常用小程序」+ 同城隐藏「团购」入口（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:22:24
//
// 研究结论（audit-41.7/classes.json 135314 类 + AwemeCore 属性/方法类型编码
// 实测 + 字符串表；下列类/selector/签名逐一核实存在）：
//
// 1) 常用小程序：左侧边栏是模块化 presenter 架构（AWELeftSideBarManager +
//    AWELeftSideBarBasePresenter 子类）。「常用/最近使用小程序」分区对应
//    AWELeftSideBarRecentVisitAppPresenter（容器
//    AWELeftSideBarRecentVisitAppContainerView，含 header + 小程序格子 +
//    底部 MicroAppBanner；数据 AWELeftSideBarDynamicDataAppModel /
//    AWELeftSideBarDynamicItemAppDataModel，字段 appName/microAppExtra）。
//    它自带三道门：needLoadPresenter（是否加载该模块）、moduleCanShow
//    （模块是否可显示）、cellViewHeight/calculateHeight（分区高度）。
//    开关开时三道门一律关死：模块不加载、不显示、高度为 0，
//    属数据源/模块层移除，不留空位；不碰 RecentVisitUser（常用联系人）。
//    （本节未改动，真机未反馈问题。）
//
// 2) 同城团购 0.7.7.5 真机无效的根因（2026-12-28 复查）：
//    旧版只过滤三条「数组」形态且模型对象只认 data 数组，但 41.7 的真实
//    类型与旧假设多处错位，入口根本没被过滤到：
//    a) 顶部工具入口：AWENearbyC2HeaderToolEntranceResponse.toolData 的
//       属性类型是 AWENearbyC2HeaderToolDataModel（模型，不是数组），
//       入口数组在其 itemList 里；且元素
//       AWENearbyC2HeaderToolItemModel 的跳转标识不在顶层 schema，
//       而在嵌套 action.jumpUrl/jumpTargetUrl。旧过滤对模型只查 data，
//       toolData 直接原样放行 —— 这条是最确定的漏过滤。
//    b) 二级 tab：AWENearbySettingsManager.curSecondTabData 是
//       NSDictionary（不是模型），字典值是 AWENearbySecondaryTabSetting
//       模型（data 数组）时旧字典分支不下探模型值；
//       AWENearbyMultiFeedManager 还有 switchCurSecondTabs: 这条不走
//       setCurSecondTabs: 的写入路径、secondTabDic 无 getter 过滤、
//       getSecondTabInfoWithCity: 无过滤，显示层
//       AWENearbyMultiTabSelectedView -refreshViewWithModel:selectedIndex:
//       也未覆盖。二级 tab 配置另有 JSON 字符串形态
//       AWENearbyInitModel.nearbySecondaryTabSetting（NSString）与接口
//       /aweme/life/nearby/core/get_secondary_tab_config/。
//    c) 金刚区（diamond/transformer）在 41.7 已不只是原生
//       transformerTabs 数组：AWENearbySettingsResponse 还有
//       transformersCardList（卡片列表）、transformerDSLString /
//       transformerCardDSLString / topContainerData（NSString，DSL/JSON）、
//       transformerElement（AWETransformerGroupElement 元素树，子元素
//       childElements，文本在 AWETransformerTextElement.text）、
//       skyLightCardModel.lifeServiceEntries（天窗生活服务入口，元素
//       AWENearbySkyLightLifeServiceModel title/schema）、
//       dualSearchBarSetting（NSDictionary）。字符串表佐证：
//       nearby_diamond#pages/top_life_service_entrance/template.js、
//       top_life_service_entrance、diamond_card_list。旧版这些都没 hook，
//       若账号下发的是 DSL/Lynx 卡片形态，transformerTabs 过滤再对也无效。
//    d) 显示层还有未覆盖的组装点：AWENearbyHeaderSectionController
//       .transformers、AWENearbyC2SearchContainer
//       -updateToolEntranceInfo:、AWENearbyABSettings
//       +getDefaultHeaderToolData（类方法，默认工具数据）、
//       AWENearbyC2TransformerViewController
//       -__configTransformerWithModel:/transformerDataList、卡片数据更新
//       -updateTransformerCardWithCardType:data:msgID:（C2 与 SkyLight
//       两处，返回 BOOL）。
//    e) 标识字段真实取值：AWENearbyTransformerTab 的 cardId/type 是
//       NSInteger（数字，不含 groupon 字样）；AwemeCore 字符串表里没有
//       「团购」字面量（标题为服务端下发），groupon 标识出现在 schema
//       （aweme://groupon/transform、aweme://nearby/main?...is_groupon=1、
//       aweme://land_tab?tabid=homepage_groupon）与 tabId 类字符串
//       （life_groupon_tab_id）。所以识别必须靠标题（可能带后缀，如
//       「抖音团购」）+ 嵌套 schema/jumpUrl 含 groupon，不能只认精确标题
//       与顶层标识。AWENearbyStore/MultiTabStore.transformerTabs 是
//       AWERxReadonlyProperty（其 data 才是数组），旧 getter 过滤靠
//       data/setData: 勉强成立但不通知订阅者，保留作兜底。
//    f) hook 本身与开关不是根因：旧 hook 的期望签名与二进制类型编码逐一
//       对得上（getter @@:、setter v@:@、BOOL 门 B@:、高度 d@:），
//       开关 key 与 DKKeys.h 的 DKKeyNearbyHideGroupBuy 一致，侧边栏同
//       一套安装/补装机制真机可用。故问题在数据形态覆盖与识别字段。
//
// 3) 本次修复：
//    - 深过滤 DKSNFilteredValue：数组/字典/模型/JSON 字符串统一递归
//      （深度与环保护）；模型按白名单字段下探（data/itemList/items/
//      lifeServiceEntries/transformerTabs/transformers/
//      transformersCardList/transformerCardList/curSecondTabs/
//      secondTabDic/curSecondTabData/toolData/skyLightCardModel/
//      settingResponse/dualSearchBarSetting/transformerElement/
//      childElements/children/tabsList/tabLists/bannerList/
//      activityEntranceList/cellModel，及 DSL JSON 字符串字段
//      transformerDSLString/transformerCardDSLString/topContainerData/
//      nearbySecondaryTabSetting），过滤后经 setter 写回；字典值是模型
//      时下探模型；JSON 字符串仅在含「团购/groupon」且能解析为
//      dict/array 时过滤重序列化，解析不了原样返回。
//    - 识别放宽但防误伤：标题含「团购」且不含订单/退款/售后/客服/收藏/
//      足迹/券/核销/评价/商家/入驻即认定（覆盖「抖音团购」等后缀形态，
//      不伤「团购订单/团购券」）；标识字段扩到
//      schema/url/jumpUrl/jumpTargetUrl/jumpURL/eventName/btmDCode/
//      elementId/cardID/containerType/referString/widgetID/pendantID/
//      activityID/tabId 等含 groupon，并下探嵌套 action/clickEvent(s)/
//      switchEntranceConfig。DSL 元素树/JSON 节点：容器自身标识命中，
//      或直接子元素是叶子团购文本（入口容器）时整节点移除；子元素多的
//      行容器不整删、下探逐个过滤，避免误删整行金刚区。
//    - hook 补齐 2b/2c/2d 全部组装点（数据源 setter+getter、显示层
//      更新入口、卡片数据更新、类方法默认数据）；团购页内部的分类
//      segment（AWENearbyGrouponSegment*）与团购页响应
//      （AWENearbyGrouponResponse）不碰。
//    - 显示层兜底：原生入口 view 配置时按模型/标题再判一次
//      （AWENearbyTransformerItemView/V2 -updateWithTransformer:、
//      AWENearbyGrouponToolIconView -updateItemModel: 与
//      -initWithItemModel:pageType:uiStyle:、二级 tab cell
//      AWENearbyMultiTabSelectedCollectionViewCell
//      -configWithCellModel:），命中则 hidden+alpha 0+不可点击，
//      开关关/复用为非团购时按标记还原。显示层只能藏、不能收拢父容器
//      排布（可能留空位），收拢靠数据层移除；这是取舍，日志会记录
//      命中来源便于真机定位实际形态。
//    - 节流诊断日志：每种来源+入口名只打一次（上限 64 条），只记入口
//      标题或去参数截断的标识，不记完整 schema/账号信息。
//
// 4) 0.7.7.6 真机仍失效 + 本次按 DYYY 参考修复（2026-12-28）：
//    上一版 70 个 hook 的类/selector/签名经二进制类型编码逐一核实全部
//    存在且对得上，开关 key 与设置写入一致——不是 hook 装不上，而是
//    同城顶端的团购菜单根本不走那些数据字段：它属于 SkyLight 顶区
//    （Lynx/DSL 渲染，nearby_diamond#pages/top_life_service_entrance），
//    数据经 gecko/DSL 模板下发，字段级过滤（lifeServiceEntries、
//    transformerTabs、DSL JSON 猜结构）绕不过去。DYYY 的「隐藏同城
//    顶端」（副标题：隐藏同城页顶端的团购等菜单）不做数据过滤，直接
//    hook AWENearbyFullScreenViewModel 的 setShowSkyLight:/
//    setHaveSkyLight: 传 nil 关掉整个 SkyLight 顶区；吃喝玩乐胶囊
//    AWENearbySkyLightCapsuleView 在 layoutSubviews 里移除。DY778 无
//    同城团购隐藏实现。本次照 DYYY 落地：SkyLight 门（setter 传 nil +
//    getter 返回 nil + canShowSkyLightInFullScreen 返回 NO，防 ivar
//    直写/直读绕过）+ 胶囊按标题/scheme 命中团购时隐藏。注意语义：
//    SkyLight 顶区是一个整体，关它会连同顶区其他菜单一起隐藏（与
//    DYYY 一致），这是顶区团购唯一可靠的关法；二级 tab/工具入口/
//    原生金刚区仍走下面的数据过滤，只删团购一项。
//    另补三个上一版漏掉的组装点：DSL 解析引擎 AWETransformerEngine
//    （transformerElementWithDSLJSONString:globalParams: 等，入参 JSON
//    与出参元素树双过滤）、AWENearbySkyLightViewModel 的
//    settingResponse（自有属性，上一版只 hook 了 SettingsManager）、
//    AWENearbyFullScreenViewModel 的 settingResponse/setSettings:；
//    识别放宽 snake_case 字段、props/attributes 嵌套、JSON 字符串里
//    的 \u56e2\u8d2d 转义（原文不含「团购」字面量时旧版直接放行）、
//    入口容器改递归判定（文字不在直接子元素时旧版认不出）；
//    设置响应白名单补 bannerResource/pendantModel/ugcActivityPandant/
//    widgetModel/iconRules/geckoConfig/activityModel 与
//    geckoConfigString/transformerGlobalConfig/extraInfo，
//    pendant/widget 本身是团购跳转时整字段置 nil。
//
// 写法：纯 .m 防御式 swizzle（DKSN 前缀）。安装时按期望签名校验
// （B 兼容 BOOL 的 B/c 编码），类未加载/方法不存在/签名不符跳过并在
// bundle 加载、回前台时补装。开关默认关，关时全部走原实现。
// 纯本地：不联网、不上报、不采集 UDID。无液态玻璃 / iOS 26 API。
//
// 开关（设置集成方负责注册，本文件只读）：
//   DYKillerSideBarHideMiniPrograms  左边侧边栏隐藏常用小程序
//   DYKillerNearbyHideGroupBuy       同城页面隐藏团购入口
// 生效时机：侧边栏模块在侧边栏数据组装时判定、同城入口在设置数据下发/
// 读取/显示组装时判定；开关变更后重新进入同城页并下拉刷新最稳（已缓存
// 并已组装到显示层的旧数据要等刷新重新下发才会被过滤；显示层兜底在
// 入口 view 重新配置时生效）。模型字段过滤写回前保存原始值，关掉开关
// 后下次经 getter/setter 读到该模型时自动恢复，不等重新下发；已组装
// 到显示层的旧数据仍要等刷新。setter 写回前校验编码为 v@:@，深过滤
// 带总节点预算（6000）防大模型卡顿，预算耗尽剩余原样放行。

#import "DKUtils.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <string.h>

static NSString *const DKSNKeySideBarHideMiniPrograms = @"DYKillerSideBarHideMiniPrograms";
static NSString *const DKSNKeyNearbyHideGroupBuy      = @"DYKillerNearbyHideGroupBuy";

static BOOL DKSNSideBarEnabled(void) { return DKPrefBool(DKSNKeySideBarHideMiniPrograms); }
static BOOL DKSNNearbyEnabled(void)  { return DKPrefBool(DKSNKeyNearbyHideGroupBuy); }

#pragma mark - 动态读字段

// 字典直取；对象确认有 getter 才 valueForKey，异常吞掉返回 nil。
static id DKSNRead(id object, NSString *key) {
    if (!object || object == NSNull.null || !key.length) return nil;
    if ([object isKindOfClass:NSDictionary.class]) {
        id value = ((NSDictionary *)object)[key];
        return value == NSNull.null ? nil : value;
    }
    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSArray.class]) return nil;
    if (![object respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        id result = [object valueForKey:key];
        return result == NSNull.null ? nil : result;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *DKSNString(id object, NSString *key) {
    id value = DKSNRead(object, key);
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

#pragma mark - 深过滤节点预算

// 一次顶层深过滤的总节点额度：过滤遍历、团购识别、子树统计共用，
// 耗尽后剩余部分原样放行（已过滤部分照常隐藏），防超大模型/数组
// 在 getter 热路径上卡顿。显示层单项识别（不在深过滤内）不受额度限。
static __thread long DKSNNodeBudget;
static __thread NSUInteger DKSNFilterDepth;

static BOOL DKSNConsumeNode(void) {
    if (DKSNFilterDepth == 0) return YES;
    if (DKSNNodeBudget <= 0) return NO;
    DKSNNodeBudget--;
    return YES;
}

static BOOL DKSNBudgetExhausted(void) {
    return DKSNFilterDepth > 0 && DKSNNodeBudget <= 0;
}

#pragma mark - 团购入口识别

// 标题含「团购」即认定（覆盖「抖音团购」等带后缀形态），但排除功能入口：
// 团购订单/团购券/退款/售后/客服/收藏/足迹/核销/评价/商家/入驻不算。
static BOOL DKSNIsGroupBuyTitle(NSString *title) {
    if (![title isKindOfClass:NSString.class]) return NO;
    NSString *trimmed = [title stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return NO;
    if ([trimmed caseInsensitiveCompare:@"groupon"] == NSOrderedSame) return YES;
    if ([trimmed rangeOfString:@"团购"].location == NSNotFound) return NO;
    for (NSString *excluded in @[ @"订单", @"券", @"退款", @"售后", @"客服",
                                  @"收藏", @"足迹", @"核销", @"评价", @"商家",
                                  @"入驻" ]) {
        if ([trimmed rangeOfString:excluded].location != NSNotFound) return NO;
    }
    return YES;
}

static BOOL DKSNIsGroupBuyIdentifier(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class] || !identifier.length) return NO;
    return [identifier rangeOfString:@"groupon"
                              options:NSCaseInsensitiveSearch].location != NSNotFound;
}

// 日志用入口名：标题原样（截断）；标识去参数截断，不记完整 schema。
static NSString *DKSNSanitizedName(NSString *name) {
    if (!name.length) return @"(无名)";
    NSString *cut = name;
    NSRange query = [cut rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"?#&"]];
    if (query.location != NSNotFound) cut = [cut substringToIndex:query.location];
    if (cut.length > 48) cut = [cut substringToIndex:48];
    return cut;
}

// 节流诊断日志：来源+入口名只打一次，上限 64 条。
static void DKSNLogHit(NSString *source, NSString *entryName) {
    static NSMutableSet<NSString *> *logged;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
    NSString *name = DKSNSanitizedName(entryName);
    NSString *key = [NSString stringWithFormat:@"%@|%@", source, name];
    @synchronized (logged) {
        if ([logged containsObject:key] || logged.count >= 64) return;
        [logged addObject:key];
    }
    NSLog(@"[DYKiller SidebarNearby] 团购入口过滤命中 来源=%@ 入口=%@", source, name);
}

static BOOL DKSNIsGroupBuyItemInternal(id item, NSUInteger depth, NSString **matchedName) {
    if (!item || item == NSNull.null || depth > 3) return NO;
    if (!DKSNConsumeNode()) return NO;
    if ([item isKindOfClass:NSString.class]) {
        NSString *text = item;
        if (DKSNIsGroupBuyTitle(text) || DKSNIsGroupBuyIdentifier(text)) {
            if (matchedName) *matchedName = text;
            return YES;
        }
        return NO;
    }
    if ([item isKindOfClass:NSArray.class] ||
        [item isKindOfClass:NSNumber.class]) return NO;
    for (NSString *key in @[ @"tabName", @"title", @"showName", @"name",
                             @"tabTitle", @"text", @"label", @"entranceName",
                             @"displayName", @"tab_name", @"show_name",
                             @"entrance_name", @"display_name", @"content",
                             @"value", @"skyLightTitle", @"capsuleTitle" ]) {
        NSString *title = DKSNString(item, key);
        if (title && DKSNIsGroupBuyTitle(title)) {
            if (matchedName) *matchedName = title;
            return YES;
        }
    }
    for (NSString *key in @[ @"tabId", @"tabID", @"schema", @"url", @"jumpUrl",
                             @"jumpTargetUrl", @"jumpURL", @"eventName",
                             @"btmDCode", @"elementId", @"elementID",
                             @"cardID", @"containerType", @"referString",
                             @"widgetID", @"pendantID", @"activityID",
                             @"jump_url", @"jump_target_url", @"schemaUrl",
                             @"schema_url", @"linkUrl", @"link_url",
                             @"actionUrl", @"action_url", @"targetUrl",
                             @"target_url", @"scheme", @"schemeUrl",
                             @"schemeURL", @"currentSchemeURL",
                             @"redirectUrl", @"openUrl", @"deeplink" ]) {
        NSString *identifier = DKSNString(item, key);
        if (identifier && DKSNIsGroupBuyIdentifier(identifier)) {
            if (matchedName) *matchedName = identifier;
            return YES;
        }
    }
    // 嵌套动作对象：顶部工具入口的标识在 action.jumpUrl，DSL 节点在
    // clickEvent(s) 的 schema/url 里，switchEntranceConfig 是嵌套入口模型。
    for (NSString *key in @[ @"action", @"clickEvent", @"switchEntranceConfig",
                             @"props", @"attributes", @"config" ]) {
        id nested = DKSNRead(item, key);
        if (nested && DKSNIsGroupBuyItemInternal(nested, depth + 1, matchedName)) {
            return YES;
        }
    }
    id clickEvents = DKSNRead(item, @"clickEvents");
    if ([clickEvents isKindOfClass:NSArray.class]) {
        for (id event in (NSArray *)clickEvents) {
            if (DKSNBudgetExhausted()) break;
            if (DKSNIsGroupBuyItemInternal(event, depth + 1, matchedName)) return YES;
        }
    }
    return NO;
}

static BOOL DKSNIsGroupBuyItem(id item, NSString **matchedName) {
    return DKSNIsGroupBuyItemInternal(item, 0, matchedName);
}

static NSArray *DKSNChildElements(id item) {
    for (NSString *key in @[ @"childElements", @"children", @"elements",
                             @"subElements", @"nodes", @"items", @"list",
                             @"components" ]) {
        id children = DKSNRead(item, key);
        if ([children isKindOfClass:NSArray.class] && [(NSArray *)children count]) {
            return children;
        }
    }
    return nil;
}

// DSL 入口容器（递归判定）：子树里有团购标题/标识、且带标题的叶子
// 不超过 3 个（如图标+「团购」+副标题，文字可能隔一层 wrapper），
// 整容器移除；标题叶子多的是行容器（美食/酒店/团购…并排），不整删、
// 下探逐个过滤，防误删整行金刚区。
static void DKSNSubtreeTitleStats(id item, NSUInteger depth,
                                  NSUInteger *titleCount,
                                  NSString **grouponName) {
    if (!item || item == NSNull.null || depth > 4 || *titleCount > 3) return;
    if (!DKSNConsumeNode()) return;
    NSString *matchedName = nil;
    if (DKSNIsGroupBuyItem(item, &matchedName)) {
        (*titleCount)++;
        if (!*grouponName) *grouponName = matchedName;
    } else {
        for (NSString *key in @[ @"title", @"text", @"name", @"showName",
                                 @"tabName", @"content" ]) {
            NSString *title = DKSNString(item, key);
            if (title.length) { (*titleCount)++; break; }
        }
    }
    for (id child in DKSNChildElements(item) ?: @[]) {
        if (DKSNBudgetExhausted()) return;
        DKSNSubtreeTitleStats(child, depth + 1, titleCount, grouponName);
        if (*titleCount > 3) return;
    }
}

static BOOL DKSNIsGroupBuyEntryContainer(id item, NSString **matchedName) {
    NSArray *children = DKSNChildElements(item);
    if (!children || children.count > 8) return NO;
    NSUInteger titleCount = 0;
    NSString *grouponName = nil;
    for (id child in children) {
        DKSNSubtreeTitleStats(child, 1, &titleCount, &grouponName);
        if (titleCount > 3) return NO;
    }
    if (!grouponName) return NO;
    if (matchedName) *matchedName = grouponName;
    return YES;
}

#pragma mark - 深过滤

static id DKSNFilteredValueInternal(id value, NSUInteger depth,
                                    NSMutableSet<NSValue *> *stack,
                                    NSString *source);

static id DKSNFilteredJSONString(NSString *string, NSUInteger depth,
                                 NSMutableSet<NSValue *> *stack, NSString *source) {
    // 只处理含团购标记的 JSON 字符串（DSL/配置），其余原样返回。
    // 服务端下发的内层 JSON 可能把「团购」写成 \u56e2\u8d2d 转义，
    // 原文不含字面量，旧版在这里直接放行。
    if ([string rangeOfString:@"团购"].location == NSNotFound &&
        [string rangeOfString:@"\\u56e2"].location == NSNotFound &&
        [string rangeOfString:@"groupon"
                       options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return string;
    }
    NSString *trimmed = [string stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![trimmed hasPrefix:@"{"] && ![trimmed hasPrefix:@"["]) return string;
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return string;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:NSDictionary.class] &&
        ![parsed isKindOfClass:NSArray.class]) return string;
    id filtered = DKSNFilteredValueInternal(parsed, depth + 1, stack, source);
    if (filtered == parsed) return string;
    NSData *outData = [NSJSONSerialization dataWithJSONObject:filtered
                                                      options:0 error:nil];
    if (!outData) return string;
    NSString *outString = [[NSString alloc] initWithData:outData
                                                encoding:NSUTF8StringEncoding];
    return outString ?: string;
}

// 模型白名单字段：容器型（数组/字典/模型）与 DSL JSON 字符串型。
static NSArray<NSString *> *DKSNModelContainerFields(void) {
    static NSArray<NSString *> *fields;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fields = @[ @"data", @"itemList", @"items", @"lifeServiceEntries",
                    @"transformerTabs", @"transformers", @"transformersCardList",
                    @"transformerCardList", @"curSecondTabs", @"secondTabDic",
                    @"curSecondTabData", @"toolData", @"skyLightCardModel",
                    @"settingResponse", @"dualSearchBarSetting",
                    @"transformerElement", @"childElements", @"children",
                    @"tabsList", @"tabLists", @"bannerList",
                    @"activityEntranceList", @"cellModel",
                    @"bannerResource", @"pendantModel",
                    @"ugcActivityPandant", @"widgetModel", @"iconRules",
                    @"geckoConfig", @"activityModel", @"settings" ];
    });
    return fields;
}

static NSArray<NSString *> *DKSNModelJSONStringFields(void) {
    static NSArray<NSString *> *fields;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fields = @[ @"transformerDSLString", @"transformerCardDSLString",
                    @"topContainerData", @"nearbySecondaryTabSetting",
                    @"geckoConfigString", @"transformerGlobalConfig",
                    @"extraInfo" ];
    });
    return fields;
}

// 签名归一（定义在下方 swizzle 一节），setter 编码校验先用。
static void DKSNNormalizeEncoding(const char *encoding, char *out, NSUInteger capacity);

// 写回前校验 setter 编码确为 v@:@（对象参数）：字段名猜的 setter 若实际
// 收 BOOL/整数/结构体，把对象指针传进去会写坏宿主数据，一律不写。
static BOOL DKSNSetterAcceptsObject(id object, NSString *field, SEL *outSetter) {
    if (!object || !field.length) return NO;
    NSString *setterName = [NSString stringWithFormat:@"set%@%@:",
        [field substringToIndex:1].uppercaseString,
        [field substringFromIndex:1]];
    SEL setter = NSSelectorFromString(setterName);
    Method method = class_getInstanceMethod([object class], setter);
    if (!method) return NO;
    char normalized[160];
    DKSNNormalizeEncoding(method_getTypeEncoding(method), normalized, sizeof(normalized));
    if (strcmp(normalized, "v@:@") != 0) return NO;
    if (outSetter) *outSetter = setter;
    return YES;
}

static BOOL DKSNWriteField(id object, NSString *field, id newValue) {
    SEL setter = NULL;
    if (!DKSNSetterAcceptsObject(object, field, &setter)) return NO;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(object, setter, newValue);
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

#pragma mark - 原始值保存/恢复（关开关还原共享模型）

// 深过滤写回共享模型前，把字段原始值存进 associated 字典
// （field -> {o: 原始值, f: 已写回的过滤值}）。关开关后 getter/setter
// 读到该模型时按原始值写回恢复，不再等服务端重新下发；隐藏效果与
// 原先写回过滤一致（已真机确认），只是多了可恢复性。
static char DKSNOriginalFieldsKey;
static char DKSNLastFilteredKey;
// 已保存原始值的字段总数：为 0 时恢复直接跳过，开关从未开过/已全部
// 恢复后 getter 不做遍历。
static long DKSNSavedOriginalCount;

static void DKSNSaveOriginalField(id object, NSString *field, id original, id filtered) {
    NSMutableDictionary *saved = objc_getAssociatedObject(object, &DKSNOriginalFieldsKey);
    if (!saved) {
        saved = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(object, &DKSNOriginalFieldsKey, saved,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSDictionary *entry = saved[field];
    if (!entry) __sync_add_and_fetch(&DKSNSavedOriginalCount, 1);
    id previousFiltered = entry[@"f"];
    BOOL refiltering = entry &&
        ((previousFiltered == NSNull.null && !original) ||
         previousFiltered == original);
    if (refiltering) {
        // 对已过滤值再次过滤：原始值仍是最初那份，只更新过滤值记录。
        saved[field] = @{ @"o": entry[@"o"], @"f": filtered ?: NSNull.null };
    } else {
        saved[field] = @{ @"o": original ?: NSNull.null, @"f": filtered ?: NSNull.null };
    }
}

// 过滤写回：编码校验通过才写，写前保存原始值。
static void DKSNWriteFilteredField(id object, NSString *field, id original, id filtered) {
    if (!DKSNSetterAcceptsObject(object, field, NULL)) return;
    DKSNSaveOriginalField(object, field, original, filtered);
    DKSNWriteField(object, field, filtered);
}

static void DKSNRestoreValueInternal(id value, NSMutableSet<NSValue *> *visited,
                                     NSUInteger *budget) {
    if (!value || value == NSNull.null || !*budget) return;
    if ([value isKindOfClass:NSString.class] ||
        [value isKindOfClass:NSNumber.class]) return;
    (*budget)--;
    NSValue *pointer = [NSValue valueWithPointer:(__bridge void *)value];
    if ([visited containsObject:pointer]) return;
    [visited addObject:pointer];
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) {
            if (!*budget) break;
            DKSNRestoreValueInternal(item, visited, budget);
        }
        return;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        for (id item in [(NSDictionary *)value allValues]) {
            if (!*budget) break;
            DKSNRestoreValueInternal(item, visited, budget);
        }
        return;
    }
    // 模型：先按保存的原始值写回，再下探当前容器字段（嵌套模型可能
    // 只在自己身上存了原始值、父字段指针没变）。
    NSMutableDictionary *saved = objc_getAssociatedObject(value, &DKSNOriginalFieldsKey);
    if (saved.count) {
        NSDictionary *entries = [saved copy];
        objc_setAssociatedObject(value, &DKSNOriginalFieldsKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __sync_sub_and_fetch(&DKSNSavedOriginalCount, (long)entries.count);
        for (NSString *field in entries) {
            id original = entries[field][@"o"];
            DKSNWriteField(value, field, original == NSNull.null ? nil : original);
        }
    }
    objc_setAssociatedObject(value, &DKSNLastFilteredKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSString *field in DKSNModelContainerFields()) {
        if (!*budget) break;
        DKSNRestoreValueInternal(DKSNRead(value, field), visited, budget);
    }
}

// 关开关后读到曾被过滤的共享模型时恢复原始值（带环保护与节点预算；
// 写回触发的嵌套恢复直接跳过，外层遍历会覆盖）。
static void DKSNRestoreValue(id value) {
    if (!value || DKSNSavedOriginalCount <= 0) return;
    static __thread BOOL restoring;
    if (restoring) return;
    restoring = YES;
    NSUInteger budget = 6000;
    DKSNRestoreValueInternal(value, [NSMutableSet set], &budget);
    restoring = NO;
}

static id DKSNFilteredValueInternal(id value, NSUInteger depth,
                                    NSMutableSet<NSValue *> *stack,
                                    NSString *source) {
    if (!value || value == NSNull.null || depth > 12) return value;
    if (!DKSNConsumeNode()) return value; // 预算耗尽：剩余原样放行
    if ([value isKindOfClass:NSString.class]) {
        return DKSNFilteredJSONString(value, depth, stack, source);
    }
    if ([value isKindOfClass:NSNumber.class]) return value;
    // 模型深过滤节流：同一模型 1 秒内只过滤一次，防 getter 高频调用卡顿；
    // 字段经 setter 换新数据时有各自的 setter hook 过滤，不受此影响。
    BOOL isModel = ![value isKindOfClass:NSArray.class] &&
                   ![value isKindOfClass:NSDictionary.class];
    if (isModel) {
        NSNumber *last = objc_getAssociatedObject(value, &DKSNLastFilteredKey);
        NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
        if (last && now - last.doubleValue < 1.0) return value;
    }

    NSValue *pointer = [NSValue valueWithPointer:(__bridge void *)value];
    if ([stack containsObject:pointer]) return value;
    [stack addObject:pointer];
    id result = value;

    if ([value isKindOfClass:NSArray.class]) {
        NSArray *array = value;
        NSMutableArray *kept = nil;
        for (NSUInteger i = 0; i < array.count; i++) {
            if (DKSNBudgetExhausted()) {
                if (kept) {
                    [kept addObjectsFromArray:
                        [array subarrayWithRange:NSMakeRange(i, array.count - i)]];
                }
                break;
            }
            id item = array[i];
            NSString *matchedName = nil;
            if (DKSNIsGroupBuyItem(item, &matchedName) ||
                DKSNIsGroupBuyEntryContainer(item, &matchedName)) {
                DKSNLogHit(source, matchedName);
                if (!kept) kept = [array subarrayWithRange:NSMakeRange(0, i)].mutableCopy;
                continue;
            }
            id filteredItem = DKSNFilteredValueInternal(item, depth + 1, stack, source);
            if (kept) [kept addObject:filteredItem ?: item];
            else if (filteredItem != item) {
                kept = [array subarrayWithRange:NSMakeRange(0, i)].mutableCopy;
                [kept addObject:filteredItem ?: item];
            }
        }
        result = kept ?: value;
    } else if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dictionary = value;
        // 已知字段名作 key 时不删条目（删了只剩空壳），下探其值即可；
        // 其余 key 下挂着团购节点（模型/字典）或 key 本身是 groupon
        // 标识且值是节点时，整条目移除（如 secondTabDic 按 tabId 索引）。
        static NSSet<NSString *> *fieldKeys;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            fieldKeys = [NSSet setWithArray:@[
                @"title", @"text", @"name", @"showName", @"tabName", @"schema",
                @"url", @"jumpUrl", @"jumpTargetUrl", @"action", @"data",
                @"itemList", @"items", @"children", @"childElements",
                @"clickEvents", @"clickEvent", @"tabId", @"type", @"cardId" ]];
        });
        NSMutableDictionary *kept = nil;
        for (id key in dictionary) {
            if (DKSNBudgetExhausted()) break; // kept 已是副本，剩余条目原样保留
            id item = dictionary[key];
            BOOL keyIsField = [key isKindOfClass:NSString.class] &&
                              [fieldKeys containsObject:key];
            BOOL valueIsNode = [item isKindOfClass:NSDictionary.class] ||
                               ([item isKindOfClass:NSObject.class] &&
                                ![item isKindOfClass:NSString.class] &&
                                ![item isKindOfClass:NSNumber.class] &&
                                ![item isKindOfClass:NSArray.class]);
            NSString *matchedName = nil;
            BOOL removeEntry = NO;
            if (!keyIsField && valueIsNode &&
                DKSNIsGroupBuyItem(item, &matchedName)) {
                removeEntry = YES;
            } else if (!keyIsField && valueIsNode &&
                       [key isKindOfClass:NSString.class] &&
                       DKSNIsGroupBuyIdentifier(key)) {
                matchedName = key;
                removeEntry = YES;
            }
            if (removeEntry) {
                DKSNLogHit(source, matchedName);
                if (!kept) kept = dictionary.mutableCopy;
                [kept removeObjectForKey:key];
                continue;
            }
            id filteredItem = DKSNFilteredValueInternal(item, depth + 1, stack, source);
            if (filteredItem != item) {
                if (!kept) kept = dictionary.mutableCopy;
                kept[key] = filteredItem;
            }
        }
        result = kept ?: value;
    } else {
        // 模型对象：按白名单字段下探，过滤后写回（原始值已保存，关开关
        // 可恢复）；返回原对象。
        for (NSString *field in DKSNModelContainerFields()) {
            if (DKSNBudgetExhausted()) break;
            id fieldValue = DKSNRead(value, field);
            if (!fieldValue) continue;
            // 悬浮挂件/小部件本身就是团购跳转（schema/jumpURL 含
            // groupon、无标题）时整字段置 nil，下探过滤删不掉它本身。
            if (([field isEqualToString:@"pendantModel"] ||
                 [field isEqualToString:@"ugcActivityPandant"] ||
                 [field isEqualToString:@"widgetModel"])) {
                NSString *matchedName = nil;
                if (DKSNIsGroupBuyItem(fieldValue, &matchedName)) {
                    DKSNLogHit(source, matchedName);
                    DKSNWriteFilteredField(value, field, fieldValue, nil);
                    continue;
                }
            }
            id filtered = DKSNFilteredValueInternal(fieldValue, depth + 1, stack, source);
            if (filtered != fieldValue) {
                DKSNWriteFilteredField(value, field, fieldValue, filtered);
            }
        }
        for (NSString *field in DKSNModelJSONStringFields()) {
            if (DKSNBudgetExhausted()) break;
            id fieldValue = DKSNRead(value, field);
            if (![fieldValue isKindOfClass:NSString.class]) continue;
            id filtered = DKSNFilteredJSONString(fieldValue, depth + 1, stack, source);
            if (filtered != fieldValue) {
                DKSNWriteFilteredField(value, field, fieldValue, filtered);
            }
        }
        objc_setAssociatedObject(value, &DKSNLastFilteredKey,
                                 @(NSDate.timeIntervalSinceReferenceDate),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        result = value;
    }

    [stack removeObject:pointer];
    return result;
}

static id DKSNFilteredValue(id value, NSString *source) {
    if (!value) return value;
    if (DKSNFilterDepth == 0) DKSNNodeBudget = 6000; // 顶层统一总节点预算
    DKSNFilterDepth++;
    id result = DKSNFilteredValueInternal(value, 0, [NSMutableSet set], source);
    DKSNFilterDepth--;
    return result;
}

#pragma mark - 防御式 swizzle（原 IMP 注册表）

// key = "类名.selector"，value = 原 IMP。hook 函数按 self 的类层级向上查。
// 类方法 hook 时 owner 是类对象，object_getClass 得到元类，
// class_getName(元类) 仍是类名，与注册 key 对得上（同名 selector 不会
// 同时 hook 实例方法与类方法）。
static NSMutableDictionary<NSString *, NSValue *> *DKSNOriginals(void) {
    static NSMutableDictionary<NSString *, NSValue *> *originals;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ originals = [NSMutableDictionary dictionary]; });
    return originals;
}

static IMP DKSNOriginalFor(id object, SEL selector) {
    NSMutableDictionary *originals = DKSNOriginals();
    @synchronized (originals) {
        for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
            NSString *key = [NSString stringWithFormat:@"%s.%s",
                             class_getName(cls), sel_getName(selector)];
            NSValue *value = originals[key];
            if (value) return (IMP)value.pointerValue;
        }
    }
    return NULL;
}

// 签名归一：去偏移数字与限定符、去 @"ClassName" 的类名部分。
static void DKSNNormalizeEncoding(const char *encoding, char *out, NSUInteger capacity) {
    NSUInteger length = 0;
    for (const char *p = encoding; *p && length < capacity - 1; p++) {
        char ch = *p;
        if ((ch >= '0' && ch <= '9') || strchr("rnNoORV", ch)) continue;
        if (ch == '"') {
            while (*++p && *p != '"') {}
            continue;
        }
        out[length++] = ch;
    }
    out[length] = '\0';
}

// 与期望形态比较；期望 'B' 兼容 BOOL 的 B/c 两种编码。
static BOOL DKSNMethodMatches(Method method, const char *expected) {
    if (!method || !expected) return NO;
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) return NO;
    char normalized[160];
    DKSNNormalizeEncoding(encoding, normalized, sizeof(normalized));
    if (strlen(normalized) != strlen(expected)) return NO;
    for (NSUInteger i = 0; normalized[i]; i++) {
        char actual = normalized[i], want = expected[i];
        if (actual == want) continue;
        if (want == 'B' && (actual == 'B' || actual == 'c')) continue;
        return NO;
    }
    return YES;
}

// 安装 hook：先 class_addMethod 防改到父类，失败（本类已有实现）才
// method_setImplementation。幂等；类未加载/方法不存在/签名不符返回 NO，
// 由补装机制后续重试。失败日志每键只打一次。
static BOOL DKSNHookInternal(NSString *className, NSString *selectorName,
                             IMP replacement, const char *signature,
                             BOOL isClassMethod) {
    Class cls = NSClassFromString(className);
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls || !selector || !replacement) return NO;
    Class targetCls = isClassMethod ? object_getClass(cls) : cls;
    NSMutableDictionary *originals = DKSNOriginals();
    @synchronized (originals) {
        NSString *key = [NSString stringWithFormat:@"%@.%@", className, selectorName];
        if (originals[key]) return YES;
        Method method = class_getInstanceMethod(targetCls, selector);
        if (!DKSNMethodMatches(method, signature)) {
            static NSMutableSet<NSString *> *logged;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
            if (![logged containsObject:key]) {
                [logged addObject:key];
                NSLog(@"[DYKiller SidebarNearby] hook 跳过（类未加载/方法不存在/签名不符）: %@ 期望 %s 实际 %s",
                      key, signature ?: "?",
                      method ? method_getTypeEncoding(method) : "(无方法)");
            }
            return NO;
        }
        IMP previous = method_getImplementation(method);
        if (previous == replacement) return YES;
        originals[key] = [NSValue valueWithPointer:(void *)previous];
        if (!class_addMethod(targetCls, selector, replacement, method_getTypeEncoding(method))) {
            method_setImplementation(class_getInstanceMethod(targetCls, selector), replacement);
        }
        return YES;
    }
}

static BOOL DKSNHook(NSString *className, NSString *selectorName, IMP replacement,
                     const char *signature) {
    return DKSNHookInternal(className, selectorName, replacement, signature, NO);
}

static BOOL DKSNHookClassMethod(NSString *className, NSString *selectorName,
                                IMP replacement, const char *signature) {
    return DKSNHookInternal(className, selectorName, replacement, signature, YES);
}

#pragma mark - Hook 函数（按形态复用，原 IMP 查注册表）

// 侧边栏 BOOL 门：needLoadPresenter / moduleCanShow
static BOOL DKSNSideBarGateHook(id owner, SEL selector) {
    if (DKSNSideBarEnabled()) return NO;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((BOOL (*)(id, SEL))original)(owner, selector) : NO;
}

// 侧边栏高度门：cellViewHeight / calculateHeight（CGFloat，arm64 为 double）
static CGFloat DKSNSideBarHeightHook(id owner, SEL selector) {
    if (DKSNSideBarEnabled()) return 0;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((CGFloat (*)(id, SEL))original)(owner, selector) : 0;
}

static NSString *DKSNSourceName(id owner, SEL selector) {
    return [NSString stringWithFormat:@"%s.%s",
            class_getName(object_getClass(owner)), sel_getName(selector)];
}

// 同城数据 getter：返回前过滤团购入口
static id DKSNNearbyGetterHook(id owner, SEL selector) {
    IMP original = DKSNOriginalFor(owner, selector);
    id value = original ? ((id (*)(id, SEL))original)(owner, selector) : nil;
    if (DKSNNearbyEnabled()) {
        return DKSNFilteredValue(value, DKSNSourceName(owner, selector));
    }
    DKSNRestoreValue(value); // 关开关：共享模型恢复原始值
    return value;
}

// 同城数据 getter（带一个对象参数，如 getSecondTabInfoWithCity:）
static id DKSNNearbyGetterArgHook(id owner, SEL selector, id argument) {
    IMP original = DKSNOriginalFor(owner, selector);
    id value = original ? ((id (*)(id, SEL, id))original)(owner, selector, argument) : nil;
    if (DKSNNearbyEnabled()) {
        return DKSNFilteredValue(value, DKSNSourceName(owner, selector));
    }
    DKSNRestoreValue(value);
    return value;
}

// 同城数据 setter / update 入口：入参先过滤再走原实现
static void DKSNNearbySetterHook(id owner, SEL selector, id value) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return;
    id filtered = value;
    if (DKSNNearbyEnabled()) {
        filtered = DKSNFilteredValue(value, DKSNSourceName(owner, selector));
    } else {
        DKSNRestoreValue(value);
    }
    ((void (*)(id, SEL, id))original)(owner, selector, filtered);
}

// 卡片数据更新（C2/SkyLight）：-updateTransformerCardWithCardType:data:msgID:
static BOOL DKSNCardUpdateHook(id owner, SEL selector, NSInteger cardType,
                               id data, id msgID) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return NO;
    id filtered = data;
    if (DKSNNearbyEnabled()) {
        filtered = DKSNFilteredValue(data, DKSNSourceName(owner, selector));
    } else {
        DKSNRestoreValue(data);
    }
    return ((BOOL (*)(id, SEL, NSInteger, id, id))original)(
        owner, selector, cardType, filtered, msgID);
}

// 卡片数据更新：-autoRefreshUpdateCardType:data:
static void DKSNCardAutoRefreshHook(id owner, SEL selector, NSInteger cardType, id data) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return;
    id filtered = data;
    if (DKSNNearbyEnabled()) {
        filtered = DKSNFilteredValue(data, DKSNSourceName(owner, selector));
    } else {
        DKSNRestoreValue(data);
    }
    ((void (*)(id, SEL, NSInteger, id))original)(owner, selector, cardType, filtered);
}

// 二级 tab 显示层：-refreshViewWithModel:selectedIndex:
// 过滤模型数组，并把选中下标按被移除元素数前移，避免错位/越界。
static void DKSNRefreshSelectedHook(id owner, SEL selector, id model,
                                    NSUInteger selectedIndex) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return;
    id filtered = model;
    NSUInteger adjustedIndex = selectedIndex;
    if (DKSNNearbyEnabled()) {
        filtered = DKSNFilteredValue(model, DKSNSourceName(owner, selector));
        if ([model isKindOfClass:NSArray.class] &&
            [filtered isKindOfClass:NSArray.class] && filtered != model) {
            NSUInteger removedBefore = 0;
            NSArray *originalArray = model;
            NSUInteger limit = MIN(selectedIndex, originalArray.count);
            for (NSUInteger i = 0; i < limit; i++) {
                NSString *matchedName = nil;
                if (DKSNIsGroupBuyItem(originalArray[i], &matchedName) ||
                    DKSNIsGroupBuyEntryContainer(originalArray[i], &matchedName)) {
                    removedBefore++;
                }
            }
            adjustedIndex = selectedIndex > removedBefore
                ? selectedIndex - removedBefore : 0;
            NSUInteger count = [(NSArray *)filtered count];
            if (count && adjustedIndex >= count) adjustedIndex = count - 1;
            if (!count) adjustedIndex = 0;
        }
    } else {
        DKSNRestoreValue(model);
    }
    ((void (*)(id, SEL, id, NSUInteger))original)(
        owner, selector, filtered, adjustedIndex);
}

#pragma mark - 显示层兜底

static char DKSNDisplayHiddenKey;

// 按标记隐藏/还原入口 view。只还原自己藏过的，不动抖音原本的隐藏状态。
static void DKSNApplyDisplayHide(id viewObject, BOOL shouldHide,
                                 NSString *source, NSString *entryName) {
    if (![viewObject isKindOfClass:UIView.class]) return;
    UIView *view = viewObject;
    BOOL flagged = objc_getAssociatedObject(view, &DKSNDisplayHiddenKey) != nil;
    if (shouldHide && DKSNNearbyEnabled()) {
        if (!flagged) {
            objc_setAssociatedObject(view, &DKSNDisplayHiddenKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKSNLogHit(source, entryName);
        }
        view.hidden = YES;
        view.alpha = 0;
        view.userInteractionEnabled = NO;
    } else if (flagged) {
        objc_setAssociatedObject(view, &DKSNDisplayHiddenKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = NO;
        view.alpha = 1;
        view.userInteractionEnabled = YES;
    }
}

// 入口 view 是否团购：配置模型命中，或标题 label / showName 是团购标题。
static BOOL DKSNViewIsGroupBuy(id view, id model, NSString **matchedName) {
    if (model && DKSNIsGroupBuyItem(model, matchedName)) return YES;
    id titleLabel = DKSNRead(view, @"titleLabel");
    NSString *labelText = DKSNString(titleLabel, @"text");
    if (labelText && DKSNIsGroupBuyTitle(labelText)) {
        if (matchedName) *matchedName = labelText;
        return YES;
    }
    NSString *showName = DKSNString(view, @"showName");
    if (showName && DKSNIsGroupBuyTitle(showName)) {
        if (matchedName) *matchedName = showName;
        return YES;
    }
    return NO;
}

// 原生入口 view 配置：-updateWithTransformer: / -updateItemModel: /
// -configWithCellModel:，原实现后按模型/标题隐藏团购入口。
static void DKSNDisplayConfigHook(id owner, SEL selector, id model) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (original) ((void (*)(id, SEL, id))original)(owner, selector, model);
    NSString *matchedName = nil;
    BOOL isGroupBuy = DKSNViewIsGroupBuy(owner, model, &matchedName);
    DKSNApplyDisplayHide(owner, isGroupBuy,
                         DKSNSourceName(owner, selector), matchedName);
}

// 顶部工具图标：-initWithItemModel:pageType:uiStyle:
static id DKSNToolIconInitHook(id owner, SEL selector, id model,
                               NSInteger pageType, NSInteger uiStyle) {
    IMP original = DKSNOriginalFor(owner, selector);
    id result = original
        ? ((id (*)(id, SEL, id, NSInteger, NSInteger))original)(
              owner, selector, model, pageType, uiStyle)
        : owner;
    NSString *matchedName = nil;
    BOOL isGroupBuy = DKSNViewIsGroupBuy(result, model, &matchedName);
    DKSNApplyDisplayHide(result, isGroupBuy,
                         DKSNSourceName(result, selector), matchedName);
    return result;
}

#pragma mark - SkyLight 顶区门（DYYY「隐藏同城顶端」同款）

// 同城顶端团购菜单属于 SkyLight 顶区整体（Lynx/DSL 渲染），数据层
// 过滤绕不过去；DYYY 的做法是 setShowSkyLight:/setHaveSkyLight:
// 传 nil 关掉整个顶区。这里再补 getter 与 canShow 门，防 ivar 直写
// 后直读绕过 setter。开关关时全部走原实现。
static void DKSNSkyLightGateSetterHook(id owner, SEL selector, id value) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return;
    if (DKSNNearbyEnabled()) {
        DKSNLogHit(DKSNSourceName(owner, selector), @"SkyLight顶区");
        value = nil;
    }
    ((void (*)(id, SEL, id))original)(owner, selector, value);
}

static id DKSNSkyLightGateGetterHook(id owner, SEL selector) {
    if (DKSNNearbyEnabled()) return nil;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((id (*)(id, SEL))original)(owner, selector) : nil;
}

static BOOL DKSNNearbyBoolGateHook(id owner, SEL selector) {
    if (DKSNNearbyEnabled()) return NO;
    IMP original = DKSNOriginalFor(owner, selector);
    return original ? ((BOOL (*)(id, SEL))original)(owner, selector) : NO;
}

#pragma mark - DSL 解析引擎（入参 JSON + 出参元素树双过滤）

// AWETransformerEngine 是 DSL 字符串变元素树的唯一入口：先过滤入参
// JSON，再过滤出参元素树（childElements 数组删团购入口容器），
// 任一层命中都生效，不依赖上游字段有没有被读到。
static id DKSNEngineElementHook(id owner, SEL selector, id jsonString, id globalParams) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return nil;
    id filteredString = jsonString;
    if (DKSNNearbyEnabled() && [jsonString isKindOfClass:NSString.class]) {
        filteredString = DKSNFilteredValue(jsonString,
                                           DKSNSourceName(owner, selector));
    }
    id element = ((id (*)(id, SEL, id, id))original)(
        owner, selector, filteredString, globalParams);
    if (element) {
        if (DKSNNearbyEnabled()) {
            DKSNFilteredValue(element, DKSNSourceName(owner, selector));
        } else {
            DKSNRestoreValue(element);
        }
    }
    return element;
}

static id DKSNEngineSingleArgHook(id owner, SEL selector, id argument) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (!original) return nil;
    id filteredArgument = argument;
    if (DKSNNearbyEnabled() && [argument isKindOfClass:NSString.class]) {
        filteredArgument = DKSNFilteredValue(argument,
                                             DKSNSourceName(owner, selector));
    }
    id result = ((id (*)(id, SEL, id))original)(owner, selector, filteredArgument);
    if (result) {
        if (DKSNNearbyEnabled()) {
            result = DKSNFilteredValue(result, DKSNSourceName(owner, selector));
        } else {
            DKSNRestoreValue(result);
        }
    }
    return result;
}

#pragma mark - SkyLight 胶囊（吃喝玩乐提示框）

// DYYY 在 layoutSubviews 里 removeFromSuperview；这里只在胶囊标题/
// scheme 命中团购时隐藏（开关关/复用为非团购时按标记还原），
// 不误伤其他胶囊文案。
static BOOL DKSNCapsuleIsGroupBuy(id capsule, NSString *title,
                                  NSString *scheme, NSString **matchedName) {
    if (title && DKSNIsGroupBuyTitle(title)) {
        if (matchedName) *matchedName = title;
        return YES;
    }
    if (scheme && DKSNIsGroupBuyIdentifier(scheme)) {
        if (matchedName) *matchedName = scheme;
        return YES;
    }
    id titleLabel = DKSNRead(capsule, @"titleLabel");
    NSString *labelText = DKSNString(titleLabel, @"text");
    if (labelText && DKSNIsGroupBuyTitle(labelText)) {
        if (matchedName) *matchedName = labelText;
        return YES;
    }
    NSString *currentScheme = DKSNString(capsule, @"currentSchemeURL");
    if (currentScheme && DKSNIsGroupBuyIdentifier(currentScheme)) {
        if (matchedName) *matchedName = currentScheme;
        return YES;
    }
    return NO;
}

static void DKSNCapsuleLayoutHook(id owner, SEL selector) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (original) ((void (*)(id, SEL))original)(owner, selector);
    NSString *matchedName = nil;
    BOOL isGroupBuy = DKSNCapsuleIsGroupBuy(owner, nil, nil, &matchedName);
    DKSNApplyDisplayHide(owner, isGroupBuy,
                         DKSNSourceName(owner, selector), matchedName);
}

static void DKSNCapsuleUpdateTitleHook(id owner, SEL selector, id title) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (original) ((void (*)(id, SEL, id))original)(owner, selector, title);
    NSString *matchedName = nil;
    BOOL isGroupBuy = DKSNCapsuleIsGroupBuy(
        owner, [title isKindOfClass:NSString.class] ? title : nil, nil,
        &matchedName);
    DKSNApplyDisplayHide(owner, isGroupBuy,
                         DKSNSourceName(owner, selector), matchedName);
}

static void DKSNCapsuleUpdateFullHook(id owner, SEL selector, id title,
                                      id iconURL, id schemeURL) {
    IMP original = DKSNOriginalFor(owner, selector);
    if (original) {
        ((void (*)(id, SEL, id, id, id))original)(
            owner, selector, title, iconURL, schemeURL);
    }
    NSString *matchedName = nil;
    BOOL isGroupBuy = DKSNCapsuleIsGroupBuy(
        owner,
        [title isKindOfClass:NSString.class] ? title : nil,
        [schemeURL isKindOfClass:NSString.class] ? schemeURL : nil,
        &matchedName);
    DKSNApplyDisplayHide(owner, isGroupBuy,
                         DKSNSourceName(owner, selector), matchedName);
}

#pragma mark - 安装

static void DKSNInstall(void) {
    // 1) 常用小程序分区 presenter：不加载、不可显示、高度为 0。
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"needLoadPresenter",
             (IMP)DKSNSideBarGateHook, "B@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"moduleCanShow",
             (IMP)DKSNSideBarGateHook, "B@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"cellViewHeight",
             (IMP)DKSNSideBarHeightHook, "d@:");
    DKSNHook(@"AWELeftSideBarRecentVisitAppPresenter", @"calculateHeight",
             (IMP)DKSNSideBarHeightHook, "d@:");

    // 2a) 金刚区原生入口 transformerTabs：设置数据源 setter+getter、显示层。
    DKSNHook(@"AWENearbySettingsManager", @"setTransformerTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsManager", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"defaultTransformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setTransformerTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyStore", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiTabStore", @"transformerTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyTransformersViewController", @"updateWithTransformers:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyTransformersViewModel", @"setTransformers:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyHeaderSectionController", @"setTransformers:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyHeaderSectionController", @"transformers",
             (IMP)DKSNNearbyGetterHook, "@@:");

    // 2b) 金刚区 DSL/Lynx 卡片形态 + 天窗生活服务入口 + 搜索栏设置：
    //     设置响应整体下发/读取时深过滤，各字段 setter+getter 再兜一层。
    DKSNHook(@"AWENearbySettingsManager", @"setSettingResponse:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsManager", @"settingResponse",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"updateSettingsWithResponse:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"setTransformersCardList:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"transformersCardList",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setSkyLightCardModel:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"skyLightCardModel",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySkyLightCardModel", @"setLifeServiceEntries:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySkyLightCardModel", @"lifeServiceEntries",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setTransformerDSLString:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerDSLString",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setTransformerCardDSLString:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerCardDSLString",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setTopContainerData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"topContainerData",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"setDualSearchBarSetting:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsResponse", @"dualSearchBarSetting",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerDSLTemplate",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"transformerCardInitData",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsResponse", @"cardInitDataInDictionary:",
             (IMP)DKSNNearbyGetterArgHook, "@@:@");
    DKSNHook(@"AWENearbyC2TransformerViewController", @"__configTransformerWithModel:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyC2TransformerViewController", @"transformerDataList",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyC2TransformerViewController",
             @"updateTransformerCardWithCardType:data:msgID:",
             (IMP)DKSNCardUpdateHook, "B@:q@@");
    DKSNHook(@"AWENearbyC2TransformerViewController", @"autoRefreshUpdateCardType:data:",
             (IMP)DKSNCardAutoRefreshHook, "v@:q@");
    DKSNHook(@"AWENearbySkyLightViewController",
             @"updateTransformerCardWithCardType:data:msgID:",
             (IMP)DKSNCardUpdateHook, "B@:q@@");
    DKSNHook(@"AWENearbySkyLightViewController", @"autoRefreshUpdateCardType:data:",
             (IMP)DKSNCardAutoRefreshHook, "v@:q@");
    DKSNHook(@"AWENearbySkyLightViewController", @"setPendingLynxCardData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySkyLightViewController", @"pendingLynxCardData",
             (IMP)DKSNNearbyGetterHook, "@@:");

    // 2c) 同城二级 tab secondTab：数据源 setter+getter、更新入口、显示层。
    DKSNHook(@"AWENearbyMultiFeedManager", @"setCurSecondTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedManager", @"curSecondTabs",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiFeedManager", @"switchCurSecondTabs:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedManager", @"setSecondTabDic:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedManager", @"secondTabDic",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiFeedManager", @"getCurSecondTabInfoDic",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiFeedManager", @"getSecondTabInfoWithCity:",
             (IMP)DKSNNearbyGetterArgHook, "@@:@");
    DKSNHook(@"AWENearbySettingsManager", @"setCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySettingsManager", @"curSecondTabData",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbySettingsManager", @"updateCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiTabStore", @"updateCurSecondTabData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiTabTopView", @"updateSecondTabInfo:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyMultiFeedSkyLightCapsuleView", @"updateSecondTabInfo:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyInitModel", @"setNearbySecondaryTabSetting:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyInitModel", @"nearbySecondaryTabSetting",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyMultiTabSelectedView", @"refreshViewWithModel:selectedIndex:",
             (IMP)DKSNRefreshSelectedHook, "v@:@Q");

    // 2d) 顶部工具入口 toolData（模型 itemList + 嵌套 action.jumpUrl）：
    //     响应 setter+getter、数据模型 itemList、显示组装、默认数据。
    DKSNHook(@"AWENearbyC2HeaderToolEntranceResponse", @"setToolData:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyC2HeaderToolEntranceResponse", @"toolData",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyC2HeaderToolDataModel", @"setItemList:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbyC2HeaderToolDataModel", @"itemList",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyC2SearchContainer", @"updateToolEntranceInfo:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHookClassMethod(@"AWENearbyABSettings", @"getDefaultHeaderToolData",
                        (IMP)DKSNNearbyGetterHook, "@@:");

    // 2e) 显示层兜底：原生入口 view / 工具图标 / 二级 tab cell 配置时隐藏。
    DKSNHook(@"AWENearbyTransformerItemView", @"updateWithTransformer:",
             (IMP)DKSNDisplayConfigHook, "v@:@");
    DKSNHook(@"AWENearbyTransformerItemViewV2", @"updateWithTransformer:",
             (IMP)DKSNDisplayConfigHook, "v@:@");
    DKSNHook(@"AWENearbyGrouponToolIconView", @"updateItemModel:",
             (IMP)DKSNDisplayConfigHook, "v@:@");
    DKSNHook(@"AWENearbyGrouponToolIconView", @"initWithItemModel:pageType:uiStyle:",
             (IMP)DKSNToolIconInitHook, "@@:@qq");
    DKSNHook(@"AWENearbyMultiTabSelectedCollectionViewCell", @"configWithCellModel:",
             (IMP)DKSNDisplayConfigHook, "v@:@");

    // 2f) SkyLight 顶区门（DYYY「隐藏同城顶端」同款，见文件头 4)）：
    //     同城顶端团购菜单在 SkyLight 顶区内，关顶区才关得掉。
    DKSNHook(@"AWENearbyFullScreenViewModel", @"setShowSkyLight:",
             (IMP)DKSNSkyLightGateSetterHook, "v@:@");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"setHaveSkyLight:",
             (IMP)DKSNSkyLightGateSetterHook, "v@:@");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"updateHaveSkyLight:",
             (IMP)DKSNSkyLightGateSetterHook, "v@:@");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"showSkyLight",
             (IMP)DKSNSkyLightGateGetterHook, "@@:");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"haveSkyLight",
             (IMP)DKSNSkyLightGateGetterHook, "@@:");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"canShowSkyLightInFullScreen",
             (IMP)DKSNNearbyBoolGateHook, "B@:");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"settingResponse",
             (IMP)DKSNNearbyGetterHook, "@@:");
    DKSNHook(@"AWENearbyFullScreenViewModel", @"setSettings:",
             (IMP)DKSNNearbySetterHook, "v@:@");

    // 2g) SkyLight 胶囊：标题/scheme 命中团购时隐藏。
    DKSNHook(@"AWENearbySkyLightCapsuleView", @"layoutSubviews",
             (IMP)DKSNCapsuleLayoutHook, "v@:");
    DKSNHook(@"AWENearbySkyLightCapsuleView", @"updateTitle:",
             (IMP)DKSNCapsuleUpdateTitleHook, "v@:@");
    DKSNHook(@"AWENearbySkyLightCapsuleView", @"updateWithTitle:iconURL:schemeURL:",
             (IMP)DKSNCapsuleUpdateFullHook, "v@:@@@");

    // 2h) DSL 解析引擎 + SkyLightViewModel 自有 settingResponse
    //     （上一版漏掉的组装点）。
    DKSNHook(@"AWETransformerEngine", @"transformerElementWithDSLJSONString:globalParams:",
             (IMP)DKSNEngineElementHook, "@@:@@");
    DKSNHook(@"AWETransformerEngine", @"transformerCardElementWithJSONString:",
             (IMP)DKSNEngineSingleArgHook, "@@:@");
    DKSNHook(@"AWETransformerEngine", @"allCardTemplateDictsWithDSLString:",
             (IMP)DKSNEngineSingleArgHook, "@@:@");
    DKSNHook(@"AWENearbySkyLightViewModel", @"setSettingResponse:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySkyLightViewModel", @"updateCurrentSettingResponse:",
             (IMP)DKSNNearbySetterHook, "v@:@");
    DKSNHook(@"AWENearbySkyLightViewModel", @"settingResponse",
             (IMP)DKSNNearbyGetterHook, "@@:");
}

__attribute__((constructor)) static void DKSNConstructor(void) {
    DKSNInstall();
    // 目标类可能在 constructor 时还没加载（懒加载 framework）；
    // 新 bundle 加载或 App 回前台时补装（DKSNHook 幂等）。
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKSNInstall(); });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                        object:nil queue:nil usingBlock:retry];
    });
}

// classes.json + 属性/类型编码核实记录（41.7.0，135314 类）：
// AWELeftSideBarRecentVisitAppPresenter -needLoadPresenter ✓ -moduleCanShow ✓
//   -cellViewHeight ✓ -calculateHeight ✓（父类 AWELeftSideBarBasePresenter）
// AWENearbySettingsManager -setTransformerTabs: ✓ -transformerTabs ✓
//   -defaultTransformerTabs ✓ -setCurSecondTabData: ✓ -curSecondTabData ✓
//   （NSDictionary）-updateCurSecondTabData: ✓ -setSettingResponse: ✓
//   -settingResponse ✓（AWENearbySettingsResponse）-updateSettingsWithResponse: ✓
// AWENearbySettingsResponse -setTransformerTabs: ✓ -transformerTabs ✓（NSArray）
//   -setTransformersCardList:/-transformersCardList ✓（NSArray）
//   -setSkyLightCardModel:/-skyLightCardModel ✓（AWENearbySkyLightCardModel）
//   -setTransformerDSLString:/-transformerDSLString ✓（NSString）
//   -setTransformerCardDSLString:/-transformerCardDSLString ✓（NSString）
//   -setTopContainerData:/-topContainerData ✓（NSString）
//   -setDualSearchBarSetting:/-dualSearchBarSetting ✓（NSDictionary）
//   -transformerDSLTemplate ✓ -transformerCardInitData ✓
//   -cardInitDataInDictionary: ✓ -transformerElement ✓
//   （AWETransformerGroupElement，childElements NSArray）
// AWENearbySkyLightCardModel -setLifeServiceEntries:/-lifeServiceEntries ✓（NSArray）
// AWENearbyStore/MultiTabStore -transformerTabs ✓（AWERxReadonlyProperty，
//   其父类 AWERxProperty 有 data/setData:）
// AWENearbyTransformersViewController -updateWithTransformers: ✓
// AWENearbyTransformersViewModel -setTransformers: ✓
// AWENearbyHeaderSectionController -setTransformers:/-transformers ✓（NSArray）
// AWENearbyC2TransformerViewController -__configTransformerWithModel: ✓
//   -transformerDataList ✓ -updateTransformerCardWithCardType:data:msgID: ✓
//   （B40@0:8q16@24@32）-autoRefreshUpdateCardType:data: ✓
// AWENearbySkyLightViewController 同上两卡片更新 ✓
//   -setPendingLynxCardData:/-pendingLynxCardData ✓（NSMutableDictionary）
// AWENearbyMultiFeedManager -setCurSecondTabs:/-curSecondTabs ✓（NSArray）
//   -switchCurSecondTabs: ✓ -setSecondTabDic:/-secondTabDic ✓
//   （NSMutableDictionary）-getCurSecondTabInfoDic ✓ -getSecondTabInfoWithCity: ✓
// AWENearbyMultiTabStore -updateCurSecondTabData: ✓
// AWENearbyMultiTabTopView -updateSecondTabInfo: ✓
// AWENearbyMultiFeedSkyLightCapsuleView -updateSecondTabInfo: ✓
// AWENearbyInitModel -setNearbySecondaryTabSetting:/-nearbySecondaryTabSetting ✓
//   （NSString，JSON 字符串形态）
// AWENearbyMultiTabSelectedView -refreshViewWithModel:selectedIndex: ✓
//   （v32@0:8@16Q24）
// AWENearbyC2HeaderToolEntranceResponse -setToolData:/-toolData ✓
//   （AWENearbyC2HeaderToolDataModel，不是数组）
// AWENearbyC2HeaderToolDataModel -setItemList:/-itemList ✓（NSArray）
// AWENearbyC2SearchContainer -updateToolEntranceInfo: ✓
// AWENearbyABSettings +getDefaultHeaderToolData ✓（类方法）
// AWENearbyTransformerItemView/V2 -updateWithTransformer: ✓
//   （transformer 为 AWENearbyTransformerTab，titleLabel UILabel）
// AWENearbyGrouponToolIconView -updateItemModel: ✓
//   -initWithItemModel:pageType:uiStyle: ✓（@40@0:8@16q24q32，
//   itemModel 为 AWENearbyC2HeaderToolItemModel，showName NSString）
// AWENearbyMultiTabSelectedCollectionViewCell -configWithCellModel: ✓
// 元素模型字段：AWENearbyTransformerTab title/schema/eventName（NSString）、
//   cardId/type（NSInteger）；AWENearbySecondTabInfo tabName/tabId；
//   AWENearbySecondaryTabSetting data（NSArray）/group（NSInteger）/cityCode；
//   AWENearbyC2HeaderToolItemModel title/showName/action
//   （AWENearbyC2HeaderToolItemActionModel jumpUrl/jumpTargetUrl/type）；
//   AWENearbySkyLightLifeServiceModel title/schema。
// 0.7.7.6 后新增核实（41.7.0 二进制属性/类型编码）：
// AWENearbyFullScreenViewModel -setShowSkyLight:/-setHaveSkyLight:/
//   -updateHaveSkyLight: ✓（v24@0:8@16，NSNumber 属性）
//   -showSkyLight/-haveSkyLight ✓（@16@0:8）
//   -canShowSkyLightInFullScreen ✓（B16@0:8）-settingResponse ✓
//   -setSettings: ✓（AWENearbySettingsManager）
// AWENearbySkyLightCapsuleView -updateTitle: ✓（v24@0:8@16）
//   -updateWithTitle:iconURL:schemeURL: ✓（v40@0:8@16@24@32）
//   titleLabel/currentSchemeURL 属性 ✓；layoutSubviews 为 UIView
//   继承方法（v@:），class_addMethod 在子类加覆盖。
// AWETransformerEngine -transformerElementWithDSLJSONString:globalParams:
//   ✓（@32@0:8@16@24）-transformerCardElementWithJSONString: ✓
//   -allCardTemplateDictsWithDSLString: ✓（均 @24@0:8@16）
// AWENearbySkyLightViewModel -setSettingResponse:/
//   -updateCurrentSettingResponse:/-settingResponse ✓
// AWENearbySettingsResponse 另有 bannerResource/pendantModel/
//   ugcActivityPandant/widgetModel/iconRules/geckoConfig/
//   geckoConfigString/activityModel（只读）等字段；
//   AWENearbyPendantModel schema、AWENearbyWidgetModel jumpURL。
