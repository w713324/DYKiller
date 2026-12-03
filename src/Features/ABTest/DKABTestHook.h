// DKABTestHook.h — ABTest 配置接管（阶段一并入 DYYY 的 DYYYABTestHook）。
// 与 DYYY 的差异：模式改用整数键 DKKeyABTestMode（0 跟随配置文件 / 1 强制替换 / 2 远程模式），
// 不再用显示文案当存值；本地文件目录 Documents/DYYY 改为 Documents/DYKiller；
// 不移植 DYYY 借 ABTest 注入底栏高度的逻辑（DK 底栏有自己的高度体系，见 FEATURE-DIFF §4.4 注①）。
#import <Foundation/Foundation.h>

// 抖音 ABTest 管理器（DouyinHeaders.h 未声明，这里给最小接口；实例一律经 %c() 运行时取，不直接链接）。
@interface AWEABTestManager : NSObject
+ (instancetype)sharedManager;
- (NSDictionary *)abTestData;
- (void)setAbTestData:(id)data;
@end

@interface DKABTestHook : NSObject

/** 当前是否为覆写（合并）模式：强制替换返回 NO；其余由配置文件 mode 决定，缺省覆写。 */
+ (BOOL)isPatchMode;

/** 本地配置是否已加载。 */
+ (BOOL)isLocalConfigLoaded;

/** 是否禁止服务端下发（运行时缓存状态，由设置开关经 setABTestBlockEnabled: 同步）。 */
+ (BOOL)isABTestBlockEnabled;
+ (void)setABTestBlockEnabled:(BOOL)enabled;

/** 清除已加载的本地配置，为下次 loadLocalABTestConfig 做准备。 */
+ (void)cleanLocalABTestData;

/** 加载本地配置文件 Documents/DYKiller/abtest_data_fixed.json。 */
+ (void)loadLocalABTestConfig;

/** 把本地配置按当前模式应用到 AWEABTestManager（仅在禁止下发开启时生效，与 DYYY 一致）。 */
+ (void)applyFixedABTestData;

/** 当前 AWEABTestManager 里的 ABTest 数据。 */
+ (NSDictionary *)getCurrentABTestData;

/** 当前是否为远程模式（DKKeyABTestMode == 2）。 */
+ (BOOL)isRemoteMode;

/** 检查并下载远程配置；notify 为 YES 时用提示反馈结果。 */
+ (void)checkForRemoteConfigUpdate:(BOOL)notify;

@end
