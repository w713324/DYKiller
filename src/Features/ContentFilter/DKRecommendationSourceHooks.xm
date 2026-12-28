// DKRecommendationSourceHooks.xm — 页面配置后同步语义来源，不访问视图或改变数据控制器。
#import "DKContentFilter.h"
#import "DouyinHeaders.h"
#import <string.h>

// 签名门控（受控 ABI 等价）：BOOL 的 B/c 等价、64 位整数 q/Q/l/L 等价；
// 对象 @（含 @"类名"）与 block @? 严格区分，互不冒充。其余类型须精确匹配。
static BOOL DKRecSrcTypeCompat(const char *actual, const char *expected) {
    if (!actual || !expected) return NO;
    while (*actual && strchr("rnNoORV", *actual)) actual++;
    if (!strcmp(expected, "@")) return actual[0] == '@' && actual[1] != '?';
    if (!strcmp(expected, "@?")) return actual[0] == '@' && actual[1] == '?';
    if (!strcmp(expected, "B")) return actual[0] == 'B' || actual[0] == 'c';
    if (!strcmp(expected, "q")) return actual[0] && strchr("qQlL", actual[0]) != NULL;
    return actual[0] == expected[0] && expected[1] == '\0';
}

static BOOL DKRecSrcMethod(Class cls, SEL selector, const char *returnType,
                           NSArray<NSString *> *arguments) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method) return NO;
    NSMethodSignature *signature =
        [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if (signature.numberOfArguments != arguments.count + 2 ||
        !DKRecSrcTypeCompat(signature.methodReturnType, returnType)) return NO;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        if (!DKRecSrcTypeCompat([signature getArgumentTypeAtIndex:i + 2],
                                arguments[i].UTF8String)) return NO;
    }
    return YES;
}

static void DKFilterSyncFeedSource(AWEFeedTableViewController *owner, NSString *entry) {
    if (!NSThread.isMainThread) {
        __weak AWEFeedTableViewController *weakOwner = owner;
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakOwner) DKFilterSyncFeedSource(weakOwner, entry); });
        return;
    }
    id data = DKFilterObject(owner, @selector(dataController));
    id source = DKFilterObject(owner, @selector(referString));
    if (![source isKindOfClass:NSString.class] || ![source length]) {
        source = DKFilterObject(owner, @selector(currentReferString));
    }
    DKFilterBindSource(owner, data, source);
    DKFilterEntry(entry, owner);
}

%group DKFilterFeedInit
%hook AWEFeedTableViewController
- (id)initWithType:(long long)type dataController:(id)data {
    id result = %orig;
    if (result) DKFilterSyncFeedSource(result, @"来源:初始化");
    return result;
}
%end
%end

%group DKFilterFeedData
%hook AWEFeedTableViewController
- (void)setDataController:(id)data {
    %orig;
    DKFilterSyncFeedSource(self, @"来源:数据控制器绑定");
}
%end
%end

%group DKFilterFeedRefer
%hook AWEFeedTableViewController
- (void)setReferString:(id)source {
    %orig;
    DKFilterSyncFeedSource(self, @"来源:语义来源绑定");
}
%end
%end

%group DKFilterFeedSetup
%hook AWEFeedTableViewController
- (void)setupFeedContainerWithType:(long long)type dataController:(id)data {
    %orig;
    DKFilterSyncFeedSource(self, @"来源:容器配置");
}
%end
%end

// 目标类可能晚加载：每组独立记已装标记，未装上的在 bundle 加载 /
// 回前台 / 延迟重试时补装；签名门控每次重试都重新校验，不符不装。
static BOOL sDKRecSrcInitInstalled, sDKRecSrcDataInstalled;
static BOOL sDKRecSrcReferInstalled, sDKRecSrcSetupInstalled;

static void DKRecSrcInstall(void) {
    Class cls = NSClassFromString(@"AWEFeedTableViewController");
    BOOL controller = [cls isSubclassOfClass:UIViewController.class];
    if (!sDKRecSrcInitInstalled) {
        BOOL install = controller &&
            DKRecSrcMethod(cls, @selector(initWithType:dataController:), "@", @[@"q", @"@"]);
        if (install) { %init(DKFilterFeedInit); sDKRecSrcInitInstalled = YES; }
        DKFilterRegisterHook(@"来源:初始化", sDKRecSrcInitInstalled, NO);
    }
    if (!sDKRecSrcDataInstalled) {
        BOOL install = controller && DKRecSrcMethod(cls, @selector(setDataController:), "v", @[@"@"]);
        if (install) { %init(DKFilterFeedData); sDKRecSrcDataInstalled = YES; }
        DKFilterRegisterHook(@"来源:数据控制器绑定", sDKRecSrcDataInstalled, NO);
    }
    if (!sDKRecSrcReferInstalled) {
        BOOL install = controller && DKRecSrcMethod(cls, @selector(setReferString:), "v", @[@"@"]);
        if (install) { %init(DKFilterFeedRefer); sDKRecSrcReferInstalled = YES; }
        DKFilterRegisterHook(@"来源:语义来源绑定", sDKRecSrcReferInstalled, NO);
    }
    if (!sDKRecSrcSetupInstalled) {
        BOOL install = controller &&
            DKRecSrcMethod(cls, @selector(setupFeedContainerWithType:dataController:), "v", @[@"q", @"@"]);
        if (install) { %init(DKFilterFeedSetup); sDKRecSrcSetupInstalled = YES; }
        DKFilterRegisterHook(@"来源:容器配置", sDKRecSrcSetupInstalled, NO);
    }
}

%ctor {
    DKRecSrcInstall();
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^retry)(NSNotification *) = ^(__unused NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ DKRecSrcInstall(); });
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                        object:nil queue:nil usingBlock:retry];
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil queue:nil usingBlock:retry];
        for (NSNumber *delay in @[@0.5, @2, @5, @10]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ DKRecSrcInstall(); });
        }
    });
}
