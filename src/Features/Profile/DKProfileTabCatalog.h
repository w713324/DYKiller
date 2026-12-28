// DKProfileTabCatalog.h — 个人主页分页的动态目录：运行时收录遇到的分页类型，设置页按目录生成移除开关。

#ifndef DKProfileTabCatalog_h
#define DKProfileTabCatalog_h

#import <Foundation/Foundation.h>
#import "DKCatalog.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// 分页目录单例（只在主线程读写目录本身）。
DKCatalog *DKProfileTabCatalog(void);

/// 已知分页类型的旧设置键（作品/日常/收藏/喜欢/足迹），未知类型返回 nil。
NSString *DKProfileTabLegacyKey(NSInteger type);

/// 某分页类型的移除开关存值键：已知类型沿用旧键，新类型用目录前缀键。任意线程可调用。
NSString *DKProfileTabRemoveKey(NSInteger type);

/// 收录一批分页（helper 为 AWEUserProfileTabHelper，tabs 为其 tabArray 原始数组）。
/// 标题优先取模型自身的标题字段，其次 helper 的平行标题数组；都没有时已知类型用语义名、
/// 新类型以「分页类型 N」入列，可在设置里改名。非主线程调用时自动转主线程。
void DKProfileTabRecord(id helper, NSArray *tabs);

/// 收录 41.7 primaryTabInfos 路径的一批分页（infos 为 AWEProfileTabStructModel 数组，
/// 身份为 tabId，与 profileTabType 同一类型空间）。标题优先 tabShowName/name，
/// 其次 assembledTabTitles 平行数组。非主线程调用时自动转主线程。
void DKProfileTabRecordInfos(id helper, NSArray *infos);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKProfileTabCatalog_h */
