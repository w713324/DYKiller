// DKABTestHook.xm — ABTest 配置接管（阶段一并入 DYYY 的 DYYYABTestHook.xm）：
// 禁止下发时拦截 AWEABTestManager 的全量/增量更新、拉取与保存，本地固定配置接管；
// 远程模式在启动时自动检查更新。差异见 DKABTestHook.h 注释。
#import "DKABTestHook.h"
#import "DKKeys.h"
#import "DKPrompt.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

static BOOL s_abTestBlockEnabled = NO;
static BOOL s_isApplyingFixedData = NO;
static NSDictionary *s_localABTestData = nil;
static NSString *s_fileMode = nil;

static NSString *const kDKDefaultRemoteConfigURL =
    @"https://github.com/Nathalie-Annis/AWEABTestDataPatch/releases/latest/download/ABTestDataPatch_A.json";

static dispatch_once_t s_loadOnceToken;
static dispatch_queue_t s_abTestHookQueue;
static dispatch_once_t s_queueOnceToken;
static void *s_queueSpecificKey = &s_queueSpecificKey;

static dispatch_queue_t DKABTestQueue(void) {
    dispatch_once(&s_queueOnceToken, ^{
        if (!s_abTestHookQueue) {
            s_abTestHookQueue = dispatch_queue_create("com.dykiller.abtesthook.queue", DISPATCH_QUEUE_SERIAL);
            dispatch_queue_set_specific(s_abTestHookQueue, s_queueSpecificKey, (void *)1, NULL);
        }
    });
    return s_abTestHookQueue;
}

static void DKQueueSync(dispatch_block_t block) {
    dispatch_queue_t queue = DKABTestQueue();
    if (dispatch_get_specific(s_queueSpecificKey)) {
        block();
    } else {
        dispatch_sync(queue, block);
    }
}

static void DKABTestToast(NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        DKPromptContent *content = [DKPromptContent new];
        content.title = text;
        content.tone = DKPromptToneInformation;
        UIWindowScene *scene = nil;
        for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
            if (candidate.activationState == UISceneActivationStateForegroundActive
                && [candidate isKindOfClass:UIWindowScene.class]) {
                scene = (UIWindowScene *)candidate;
                break;
            }
        }
        DKPromptPostResult(content, scene, @"abtest");
    });
}

static NSString *DKABTestConfigFilePath(void) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *folder = [documents stringByAppendingPathComponent:@"DYKiller"];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [folder stringByAppendingPathComponent:@"abtest_data_fixed.json"];
}

@implementation DKABTestHook

+ (BOOL)isPatchMode {
    if (DKPrefInteger(DKKeyABTestMode) == 1) {
        return NO; // 强制替换
    }
    if (s_fileMode) {
        return ![[s_fileMode lowercaseString] isEqualToString:@"DYYY_MODE_REPLACE"];
    }
    return YES;
}

+ (BOOL)isLocalConfigLoaded {
    __block BOOL loaded = NO;
    DKQueueSync(^{
        loaded = (s_localABTestData != nil);
    });
    return loaded;
}

+ (BOOL)isRemoteMode {
    return DKPrefInteger(DKKeyABTestMode) == 2;
}

+ (BOOL)isABTestBlockEnabled {
    __block BOOL enabled = NO;
    DKQueueSync(^{
        enabled = s_abTestBlockEnabled;
    });
    return enabled;
}

+ (void)setABTestBlockEnabled:(BOOL)enabled {
    dispatch_async(DKABTestQueue(), ^{
        s_abTestBlockEnabled = enabled;
    });
}

+ (void)cleanLocalABTestData {
    dispatch_async(DKABTestQueue(), ^{
        s_localABTestData = nil;
        s_loadOnceToken = 0;
        NSLog(@"[DYKiller] 本地ABTest配置已清除");
    });
}

+ (void)loadLocalABTestConfig {
    dispatch_async(DKABTestQueue(), ^{
        dispatch_once(&s_loadOnceToken, ^{
            NSString *jsonFilePath = DKABTestConfigFilePath();

            NSError *error = nil;
            NSData *jsonData = [NSData dataWithContentsOfFile:jsonFilePath options:0 error:&error];

            if (jsonData) {
                NSDictionary *loadedData = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&error];
                if (loadedData && !error) {
                    id modeValue = loadedData[@"mode"];
                    s_fileMode = nil;
                    if ([modeValue isKindOfClass:NSString.class]) {
                        s_fileMode = [modeValue lowercaseString];
                    }
                    NSDictionary *actualData = loadedData[@"data"];
                    if (!actualData) {
                        NSMutableDictionary *tmp = [loadedData mutableCopy];
                        [tmp removeObjectForKey:@"mode"];
                        actualData = [tmp copy];
                    }
                    s_localABTestData = [actualData copy];
                    NSLog(@"[DYKiller] ABTest本地配置已从文件加载成功");
                    return;
                } else {
                    NSLog(@"[DYKiller] ABTest本地配置解析失败: %@", error.localizedDescription);
                }
            } else {
                NSLog(@"[DYKiller] ABTest本地配置文件不存在或无法读取");
            }

            s_localABTestData = nil;
        });
    });
}

+ (void)applyFixedABTestData {
    dispatch_async(DKABTestQueue(), ^{
        if (!s_abTestBlockEnabled || !s_localABTestData) {
            NSLog(@"[DYKiller] 不满足应用本地配置的条件 (禁止下发=%@, 数据是否为空=%@)",
                  s_abTestBlockEnabled ? @"开启" : @"关闭", s_localABTestData ? @"否" : @"是");
            s_isApplyingFixedData = NO;
            return;
        }

        AWEABTestManager *manager = (AWEABTestManager *)[%c(AWEABTestManager) sharedManager];
        if (!manager) {
            NSLog(@"[DYKiller] 无法应用本地配置：AWEABTestManager 实例不可用");
            s_isApplyingFixedData = NO;
            return;
        }

        NSDictionary *dataToApply = nil;
        if ([self isPatchMode]) {
            // 覆写模式：本地配置合并现有配置。
            NSMutableDictionary *mergedData = [NSMutableDictionary dictionaryWithDictionary:[manager abTestData] ?: @{}];
            [mergedData addEntriesFromDictionary:s_localABTestData];
            dataToApply = [mergedData copy];
        } else {
            // 替换模式：直接使用本地配置。
            dataToApply = [s_localABTestData copy];
        }

        // 置标志：接下来对 setAbTestData: 的调用来自本地应用逻辑，Hook 放行。
        s_isApplyingFixedData = YES;
        [manager setAbTestData:dataToApply];
        s_isApplyingFixedData = NO;

        NSLog(@"[DYKiller] ABTest本地配置已应用");
    });
}

+ (NSDictionary *)getCurrentABTestData {
    AWEABTestManager *manager = (AWEABTestManager *)[%c(AWEABTestManager) sharedManager];
    return manager ? [manager abTestData] : nil;
}

+ (void)checkForRemoteConfigUpdate:(BOOL)notify {
    dispatch_async(DKABTestQueue(), ^{
        NSString *urlString = [[NSUserDefaults standardUserDefaults] stringForKey:DKKeyABTestRemoteURL];
        if (urlString.length == 0) {
            urlString = kDKDefaultRemoteConfigURL;
        }
        NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
        NSString *scheme = components.scheme.lowercaseString;
        BOOL invalidURL = !components || components.host.length == 0 || ![scheme isEqualToString:@"https"];
        NSURL *url = components.URL;
        if (invalidURL || !url) {
            if (notify) DKABTestToast(@"配置地址无效");
            return;
        }
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                BOOL updated = NO;
                NSError *validationError = nil;
                if (data && !error) {
                    id jsonObject = [NSJSONSerialization JSONObjectWithData:data options:0 error:&validationError];
                    if (validationError || ![jsonObject isKindOfClass:NSDictionary.class]) {
                        if (!validationError) {
                            validationError = [NSError errorWithDomain:@"com.dykiller.remoteconfig" code:-1
                                                                userInfo:@{NSLocalizedDescriptionKey : @"配置格式错误"}];
                        }
                    } else {
                        NSString *jsonFilePath = DKABTestConfigFilePath();
                        NSData *existingData = [NSData dataWithContentsOfFile:jsonFilePath];
                        if (!existingData || ![existingData isEqualToData:data]) {
                            [data writeToFile:jsonFilePath atomically:YES];
                            updated = YES;
                        }
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (error || !data) {
                        if (notify) DKABTestToast(@"配置更新失败");
                    } else if (validationError) {
                        if (notify) DKABTestToast(@"配置解析失败");
                    } else if (updated) {
                        if (notify) DKABTestToast(@"配置已更新");
                        [DKABTestHook cleanLocalABTestData];
                        [DKABTestHook loadLocalABTestConfig];
                        [DKABTestHook applyFixedABTestData];
                    } else {
                        if (notify) DKABTestToast(@"已是最新配置");
                    }
                });
            }];
        [task resume];
    });
}

@end

#pragma mark - Hook

%group DKABTest

%hook AWEABTestManager

- (void)setAbTestData:(id)data {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        if (s_abTestBlockEnabled && !s_isApplyingFixedData) {
            shouldBlock = YES;
        }
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止ABTest数据更新 (启用了禁止下发配置且非本地应用)");
        return;
    }
    %orig(data);
}

- (void)incrementalUpdateData:(id)data unchangedKeyList:(id)keyList {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        shouldBlock = s_abTestBlockEnabled;
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止增量更新ABTest数据 (启用了禁止下发配置)");
        return;
    }
    %orig;
}

- (void)fetchConfigurationWithRetry:(BOOL)retry completion:(id)completion {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        shouldBlock = s_abTestBlockEnabled;
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止从网络获取ABTest配置 (启用了禁止下发配置)");
        if (completion && [completion isKindOfClass:%c(NSBlock)]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                ((void (^)(id))completion)(nil);
            });
        }
        return;
    }
    %orig;
}

- (void)fetchConfiguration:(id)arg1 {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        shouldBlock = s_abTestBlockEnabled;
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止从网络获取ABTest配置 (启用了禁止下发配置)");
        return;
    }
    %orig;
}

- (void)overrideABTestData:(id)data needCleanCache:(BOOL)cleanCache {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        shouldBlock = s_abTestBlockEnabled;
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止重写ABTest数据 (启用了禁止下发配置)");
        return;
    }
    %orig;
}

- (void)_saveABTestData:(id)data {
    __block BOOL shouldBlock = NO;
    DKQueueSync(^{
        shouldBlock = s_abTestBlockEnabled;
    });

    if (shouldBlock) {
        NSLog(@"[DYKiller] 阻止保存ABTest数据 (启用了禁止下发配置)");
        return;
    }
    %orig;
}

%end

%end // DKABTest

#pragma mark - 注册与初始化

%ctor {
    DKSettingsRegister(DKKeyABTestBlockEnabled, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyABTestBlockEnabled, @"阻止 ABTest 配置下发",
            @"开启后服务端 ABTest 的全量/增量更新、拉取与保存都被拦截，改由本地配置文件 Documents/DYKiller/abtest_data_fixed.json 接管（覆写或替换由下方模式决定）。"),
            ^{
                [DKABTestHook setABTestBlockEnabled:DKPrefBool(DKKeyABTestBlockEnabled)];
                [DKABTestHook loadLocalABTestConfig];
                [DKABTestHook applyFixedABTestData];
            });
    });
    DKSettingsRegister(DKKeyABTestMode, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeChoice(DKKeyABTestMode, @"配置应用模式",
            @[ @"跟随配置文件", @"强制替换", @"远程模式" ]),
            ^{
                [DKABTestHook loadLocalABTestConfig];
                [DKABTestHook applyFixedABTestData];
                if ([DKABTestHook isRemoteMode]) {
                    [DKABTestHook checkForRemoteConfigUpdate:NO];
                }
            });
    });
    DKSettingsRegister(DKKeyABTestRemoteURL, ^AWESettingItemModel *{
        return DKMakeTextInput(DKKeyABTestRemoteURL, @"远程配置地址",
                               @"https://github.com/Nathalie-Annis/AWEABTestDataPatch/releases/latest/download/ABTestDataPatch_A.json", 60);
    });
    DKSettingsRegister(DKKeyABTestCheckUpdate, ^AWESettingItemModel *{
        return DKSettingsWithoutBackup(DKMakeAction(DKKeyABTestCheckUpdate, @"立即检查远程更新",
            @"下载远程 ABTest 配置并在有变化时重新应用。",
            ^(AWESettingItemModel *item, UIViewController *presenter) {
                [DKABTestHook checkForRemoteConfigUpdate:YES];
            }));
    });

    // 预初始化队列，避免早期访问为 NULL。
    DKABTestQueue();

    Class manager = NSClassFromString(@"AWEABTestManager");
    if (manager && class_getInstanceMethod(manager, @selector(setAbTestData:))) {
        %init(DKABTest);
    }

    dispatch_async(DKABTestQueue(), ^{
        s_abTestBlockEnabled = DKPrefBool(DKKeyABTestBlockEnabled);

        NSString *currentMode = [DKABTestHook isRemoteMode]
            ? ([DKABTestHook isPatchMode] ? @"远程模式(覆写)" : @"远程模式(替换)")
            : ([DKABTestHook isPatchMode] ? @"覆写模式" : @"替换模式");
        NSLog(@"[DYKiller] ABTest Hook已启动: 禁止下发=%@, 当前模式=%@",
              s_abTestBlockEnabled ? @"开启" : @"关闭", currentMode);

        [DKABTestHook loadLocalABTestConfig];
        [DKABTestHook applyFixedABTestData];
        if ([DKABTestHook isRemoteMode]) {
            [DKABTestHook checkForRemoteConfigUpdate:NO];
        }
    });
}
