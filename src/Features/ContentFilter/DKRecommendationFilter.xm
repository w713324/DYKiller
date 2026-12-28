// DKRecommendationFilter.xm — 推荐网络转换与冷启动缓存的批次入口。
#import "DKContentFilter.h"
#import "DouyinHeaders.h"
#import <string.h>

// 签名门控（受控 ABI 等价）：BOOL 的 B/c 等价、64 位整数 q/Q/l/L 等价；
// 对象 @（含 @"类名"）与 block @? 严格区分，互不冒充。其余类型须精确匹配。
static BOOL DKRecTypeCompat(const char *actual, const char *expected) {
    if (!actual || !expected) return NO;
    while (*actual && strchr("rnNoORV", *actual)) actual++;
    if (!strcmp(expected, "@")) return actual[0] == '@' && actual[1] != '?';
    if (!strcmp(expected, "@?")) return actual[0] == '@' && actual[1] == '?';
    if (!strcmp(expected, "B")) return actual[0] == 'B' || actual[0] == 'c';
    if (!strcmp(expected, "q")) return actual[0] && strchr("qQlL", actual[0]) != NULL;
    return actual[0] == expected[0] && expected[1] == '\0';
}

static BOOL DKRecMethod(Class cls, SEL selector, const char *returnType,
                        NSArray<NSString *> *arguments) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method) return NO;
    NSMethodSignature *signature =
        [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if (signature.numberOfArguments != arguments.count + 2 ||
        !DKRecTypeCompat(signature.methodReturnType, returnType)) return NO;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        if (!DKRecTypeCompat([signature getArgumentTypeAtIndex:i + 2],
                             arguments[i].UTF8String)) return NO;
    }
    return YES;
}

static BOOL DKFilterBatchEnabled(DKFilterConfig config) {
    return config.lowLikes || config.removeLive || config.removeAds || config.removeMusic
        || config.removeCards || config.removeArticles || config.removeMerchantNotes
        || config.timeLimitDays > 0;
}

// 原生转换之后执行的阶段：直播在转换前移除，其余规则看转换后的作品。
static const DKFilterStage kDKFilterPostTransferStages = DKFilterStageAll & ~DKFilterStageLive;

static id DKFilterTransfer(id controller, id array, NSString *entry, id (^native)(id)) {
    return DKFilterWithBatch(^id {
        if (!DKFilterBatchEnabled(DKFilterCurrentConfig())) return native(array);
        DKFilterEntry(entry, controller);
        id input = DKFilterArray(array, controller, DKFilterStageLive);
        id result = native(input);
        return DKFilterArray(result, controller, kDKFilterPostTransferStages);
    });
}

%group DKFilterHotTransfer
%hook AWEHotListDataController
- (id)transferAwemeListIfNeededWithArray:(id)array isInitFetch:(BOOL)initial {
    return DKFilterTransfer(self, array, @"HotList 转换", ^id(id input) {
        return %orig(input, initial);
    });
}
%end
%end

%group DKFilterMultiTransfer
%hook AWEFeedMultiQueueDataController
- (id)transferAwemeListIfNeededWithArray:(id)array isInitFetch:(BOOL)initial {
    return DKFilterTransfer(self, array, @"多队列转换", ^id(id input) {
        return %orig(input, initial);
    });
}
%end
%end

%group DKFilterDefaultTransfer
%hook AWEDCFeedDefaultDataController
- (id)transferAwemeListIfNeededWithArray:(id)array isInitFetch:(BOOL)initial {
    return DKFilterTransfer(self, array, @"默认数据队列转换", ^id(id input) {
        return %orig(input, initial);
    });
}
%end
%end

%group DKFilterHotCache
%hook AWEHotListDataController
- (void)p_handleFeedCacheList:(id)array completion:(id)completion {
    DKFilterWithBatch(^id {
        id input = array;
        if (DKFilterBatchEnabled(DKFilterCurrentConfig())) {
            DKFilterEntry(@"HotList 缓存", self);
            input = DKFilterArray(array, self, DKFilterStageAll);
        }
        %orig(input, completion);
        return nil;
    });
}
%end
%end

// 目标类可能晚加载：每组独立记已装标记，未装上的在 bundle 加载 /
// 回前台 / 延迟重试时补装；签名门控每次重试都重新校验，不符不装。
static BOOL sDKRecHotInstalled, sDKRecMultiInstalled, sDKRecDefaultInstalled, sDKRecCacheInstalled;

static void DKRecInstall(void) {
    Class base = NSClassFromString(@"AWEListDataController");
    SEL transfer = @selector(transferAwemeListIfNeededWithArray:isInitFetch:);
    Class hot = NSClassFromString(@"AWEHotListDataController");
    if (!sDKRecHotInstalled) {
        BOOL install = base && [hot isSubclassOfClass:base] && DKFilterOwnMethod(hot, transfer)
            && DKRecMethod(hot, transfer, "@", @[@"@", @"B"]);
        if (install) { %init(DKFilterHotTransfer); sDKRecHotInstalled = YES; }
        DKFilterRegisterHook(@"HotList 转换", sDKRecHotInstalled, NO);
    }
    if (!sDKRecMultiInstalled) {
        Class multi = NSClassFromString(@"AWEFeedMultiQueueDataController");
        BOOL install = base && [multi isSubclassOfClass:base] && DKFilterOwnMethod(multi, transfer)
            && DKRecMethod(multi, transfer, "@", @[@"@", @"B"]);
        if (install) { %init(DKFilterMultiTransfer); sDKRecMultiInstalled = YES; }
        DKFilterRegisterHook(@"多队列转换", sDKRecMultiInstalled, NO);
    }
    if (!sDKRecDefaultInstalled) {
        Class defaults = NSClassFromString(@"AWEDCFeedDefaultDataController");
        BOOL install = base && [defaults isSubclassOfClass:base]
            && DKFilterOwnMethod(defaults, transfer)
            && DKRecMethod(defaults, transfer, "@", @[@"@", @"B"]);
        if (install) { %init(DKFilterDefaultTransfer); sDKRecDefaultInstalled = YES; }
        DKFilterRegisterHook(@"默认数据队列转换", sDKRecDefaultInstalled, NO);
    }
    if (!sDKRecCacheInstalled) {
        BOOL install = base && [hot isSubclassOfClass:base]
            && DKRecMethod(hot, @selector(p_handleFeedCacheList:completion:), "v", @[@"@", @"@?"]);
        if (install) { %init(DKFilterHotCache); sDKRecCacheInstalled = YES; }
        DKFilterRegisterHook(@"HotList 缓存", sDKRecCacheInstalled, NO);
    }
}

%ctor {
    DKRecInstall();
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKRecInstall(); });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:nil usingBlock:retry];
        for (NSNumber *delay in @[@0.5, @2, @5, @10]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKRecInstall(); });
        }
    });
}
