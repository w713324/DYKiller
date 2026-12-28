// DKProfileVisitNoReport.m — 主页访客不上报（基线抖音 41.7.0）
// 版本日期: 2026-12-28 16:08:45
//
// 双层拦截：业务层 AWEProfileRecordHelper / AWEProfileUserDetailComponent
// 直接吞掉访客记录提交；网络层 AWENetworkService 兜底拦
// /aweme/v<数字>/profile/record 路由（异步回调取消错误、不发请求）。
// 只阻止本机新提交，不删除服务端已有记录；不 hook NSURLSession 全家。
//
// 接口核实（audit-41.7/classes.json）：
// - AWEProfileUserDetailComponent -reportUserDetailVisitIfNeeded: 在
// - AWEProfileRecordHelper 四个 +postProfileRecord… 在
// - AWENetworkService +post/getWithURLString:params:completion:、
//   +post/getWithURLString:params:headers:completion:、+requestWithRequest:、
//   +perf_requestWithRequest:、+_requestWithRequest:、
//   +postWithURLStr:parameters:completion: 均在；
//   41.6 参考实现防御挂的 +requestWithURLString:params:method:completion:
//   在 41.7 转储中不存在，故不挂。
// 请求对象的 urlString / completionBlock / completionWithRespBlock 字段
// 转储不含属性类型，运行时 KVC 防御式读取，读不到就不拦（走原实现）。
//
// 开关：DYKillerProfileVisitNoReport（默认关）。关时所有 hook 直接走原实现。

#import "DKChatEnhanceCore.h"
#import "DKUtils.h"

static BOOL DKCEvisitNoReportEnabled(void) { return DKPrefBool(DKCEKeyProfileVisitNoReport); }

#pragma mark - block 签名校验（回调前确认形态，防误调用崩溃）

static BOOL DKCEisBlock(id object) {
    if (!object) return NO;
    for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (!strcmp(name, "NSBlock") || !strcmp(name, "__NSGlobalBlock__") ||
            !strcmp(name, "__NSMallocBlock__") || !strcmp(name, "__NSStackBlock__") ||
            !strcmp(name, "_NSConcreteGlobalBlock") || !strcmp(name, "_NSConcreteMallocBlock") ||
            !strcmp(name, "_NSConcreteStackBlock")) return YES;
    }
    return NO;
}

// 取 block 的 type encoding（无签名返回 NULL）。
static const char *DKCEblockEncoding(id block) {
    if (!DKCEisBlock(block)) return NULL;
    struct DKCEBlockLayout { void *isa; int flags; int reserved; void *invoke; void *descriptor; };
    const struct DKCEBlockLayout *layout = (__bridge const void *)block;
    if (!(layout->flags & (1U << 30)) || !layout->descriptor) return NULL; // 无签名位
    const unsigned char *descriptor = layout->descriptor;
    descriptor += sizeof(unsigned long) * 2;
    if (layout->flags & (1U << 25)) descriptor += sizeof(void *) * 2; // copy/dispose helper
    const char *encoding = *(const char *const *)descriptor;
    return (encoding && strnlen(encoding, 160) < 160) ? encoding : NULL;
}

// 校验 block 形如 void(^)(对象, 对象, ...)（arity 个对象参数）。
static BOOL DKCEblockTakesObjects(id block, NSUInteger arity) {
    const char *encoding = DKCEblockEncoding(block);
    if (!encoding) return NO;
    @try {
        NSMethodSignature *signature = [NSMethodSignature signatureWithObjCTypes:encoding];
        if (strcmp(signature.methodReturnType, "v") || signature.numberOfArguments != arity + 1) return NO;
        if (strcmp([signature getArgumentTypeAtIndex:0], "@?")) return NO;
        for (NSUInteger i = 1; i <= arity; i++) {
            const char *type = [signature getArgumentTypeAtIndex:i];
            if (type[0] != '@' || type[1] == '?') return NO;
        }
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// 校验 block 形如 void(^)(BOOL)。
static BOOL DKCEblockTakesBool(id block) {
    const char *encoding = DKCEblockEncoding(block);
    if (!encoding) return NO;
    @try {
        NSMethodSignature *signature = [NSMethodSignature signatureWithObjCTypes:encoding];
        if (strcmp(signature.methodReturnType, "v") || signature.numberOfArguments != 2) return NO;
        const char *type = [signature getArgumentTypeAtIndex:1];
        return (type[0] == 'B' || type[0] == 'c') && !type[1];
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

#pragma mark - 业务层拦截

// 开关开时吞掉调用；带 void(^)(BOOL) completion 的异步回调 NO（未上报）。
static BOOL DKCEcancelVisitUpload(id completion) {
    if (!DKCEvisitNoReportEnabled()) return NO;
    if (completion && DKCEblockTakesBool(completion)) {
        void (^finished)(BOOL) = [completion copy];
        dispatch_async(dispatch_get_main_queue(), ^{ finished(NO); });
    }
    return YES;
}

static void (*DKCEorigReportVisit)(id, SEL, id);
static void DKCEreportVisitHook(id owner, SEL selector, id value) {
    if (DKCEcancelVisitUpload(nil)) return;
    DKCEorigReportVisit(owner, selector, value);
}

static void (*DKCEorigPostParams)(id, SEL, id);
static void DKCEpostParamsHook(id owner, SEL selector, id params) {
    if (DKCEcancelVisitUpload(nil)) return;
    DKCEorigPostParams(owner, selector, params);
}

static void (*DKCEorigPostParamsCompletion)(id, SEL, id, id);
static void DKCEpostParamsCompletionHook(id owner, SEL selector, id params, id completion) {
    if (DKCEcancelVisitUpload(completion)) return;
    DKCEorigPostParamsCompletion(owner, selector, params, completion);
}

static void (*DKCEorigPostKeyValue)(id, SEL, id, id);
static void DKCEpostKeyValueHook(id owner, SEL selector, id key, id value) {
    if (DKCEcancelVisitUpload(nil)) return;
    DKCEorigPostKeyValue(owner, selector, key, value);
}

static void (*DKCEorigPostKeyValueCompletion)(id, SEL, id, id, id);
static void DKCEpostKeyValueCompletionHook(id owner, SEL selector, id key, id value, id completion) {
    if (DKCEcancelVisitUpload(completion)) return;
    DKCEorigPostKeyValueCompletion(owner, selector, key, value, completion);
}

#pragma mark - 网络层兜底（AWENetworkService）

// URL path 是否为访客记录路由 /aweme/v<数字>/profile/record（尾斜杠容忍）。
static BOOL DKCEisProfileRecordURL(id raw) {
    NSString *url = [raw isKindOfClass:NSString.class] ? raw
                  : [raw isKindOfClass:NSURL.class] ? [raw absoluteString] : nil;
    if (!url.length || url.length > 8192) return NO;
    NSString *path = [NSURLComponents componentsWithString:url].path;
    while (path.length > 1 && [path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    NSArray<NSString *> *parts = [path componentsSeparatedByString:@"/"];
    if (parts.count != 5 || parts[0].length || ![parts[1] isEqualToString:@"aweme"]) return NO;
    NSString *version = parts[2];
    if (![version hasPrefix:@"v"] || version.length < 2) return NO;
    NSString *digits = [version substringFromIndex:1];
    if ([digits rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location != NSNotFound) return NO;
    return [parts[3] isEqualToString:@"profile"] && [parts[4] isEqualToString:@"record"];
}

static BOOL DKCEshouldBlockURL(id url) {
    return DKCEvisitNoReportEnabled() && DKCEisProfileRecordURL(url);
}

// 网络 completion 形如 void(^)(id, NSError *)：异步回调取消错误，不发请求。
static void DKCEcancelNetworkCompletion(id completion) {
    if (!DKCEblockTakesObjects(completion, 2)) return;
    void (^finished)(id, id) = [completion copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        finished(nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
    });
}

static id (*DKCEorigNetPost)(id, SEL, id, id, id);       // postWithURLString:params:completion:
static id (*DKCEorigNetGet)(id, SEL, id, id, id);        // getWithURLString:params:completion:
static id DKCEgenericNet3Hook(id owner, SEL selector, id url, id params, id completion,
                              id (*original)(id, SEL, id, id, id)) {
    if (DKCEshouldBlockURL(url)) { DKCEcancelNetworkCompletion(completion); return nil; }
    return original(owner, selector, url, params, completion);
}
static id DKCEnetPostHook(id owner, SEL selector, id url, id params, id completion) {
    return DKCEgenericNet3Hook(owner, selector, url, params, completion, DKCEorigNetPost);
}
static id DKCEnetGetHook(id owner, SEL selector, id url, id params, id completion) {
    return DKCEgenericNet3Hook(owner, selector, url, params, completion, DKCEorigNetGet);
}
// postWithURLStr:parameters:completion: 实际签名 v40@0:8@16@24@?32，
// 是 void 返回，不能与上面两个 id 返回的共用 generic hook。
static void (*DKCEorigNetPostStr)(id, SEL, id, id, id);
static void DKCEnetPostStrHook(id owner, SEL selector, id url, id params, id completion) {
    if (DKCEshouldBlockURL(url)) { DKCEcancelNetworkCompletion(completion); return; }
    DKCEorigNetPostStr(owner, selector, url, params, completion);
}

static id (*DKCEorigNetPostHeaders)(id, SEL, id, id, id, id);
static id (*DKCEorigNetGetHeaders)(id, SEL, id, id, id, id);
static id DKCEgenericNet4Hook(id owner, SEL selector, id url, id params, id headers, id completion,
                              id (*original)(id, SEL, id, id, id, id)) {
    if (DKCEshouldBlockURL(url)) { DKCEcancelNetworkCompletion(completion); return nil; }
    return original(owner, selector, url, params, headers, completion);
}
static id DKCEnetPostHeadersHook(id owner, SEL selector, id url, id params, id headers, id completion) {
    return DKCEgenericNet4Hook(owner, selector, url, params, headers, completion, DKCEorigNetPostHeaders);
}
static id DKCEnetGetHeadersHook(id owner, SEL selector, id url, id params, id headers, id completion) {
    return DKCEgenericNet4Hook(owner, selector, url, params, headers, completion, DKCEorigNetGetHeaders);
}

// requestWithRequest: 家族：从 request 对象读 urlString 与 completion 回调。
static void DKCEcancelRequestObject(id request) {
    id withResponse = DKCERead(request, @"completionWithRespBlock");
    if (withResponse) {
        if (DKCEblockTakesObjects(withResponse, 3)) {
            void (^finished)(id, id, id) = [withResponse copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                finished(nil, nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]);
            });
        }
        return;
    }
    DKCEcancelNetworkCompletion(DKCERead(request, @"completionBlock"));
}

static id (*DKCEorigNetRequest)(id, SEL, id);
static id (*DKCEorigNetPerfRequest)(id, SEL, id);
static id (*DKCEorigNetUnderscoreRequest)(id, SEL, id);
static id DKCEgenericRequestHook(id owner, SEL selector, id request,
                                 id (*original)(id, SEL, id)) {
    if (DKCEshouldBlockURL(DKCERead(request, @"urlString"))) { DKCEcancelRequestObject(request); return nil; }
    return original(owner, selector, request);
}
static id DKCEnetRequestHook(id owner, SEL selector, id request) {
    return DKCEgenericRequestHook(owner, selector, request, DKCEorigNetRequest);
}
static id DKCEnetPerfRequestHook(id owner, SEL selector, id request) {
    return DKCEgenericRequestHook(owner, selector, request, DKCEorigNetPerfRequest);
}
static id DKCEnetUnderscoreRequestHook(id owner, SEL selector, id request) {
    return DKCEgenericRequestHook(owner, selector, request, DKCEorigNetUnderscoreRequest);
}

#pragma mark - 安装

static void DKCEinstallVisitNoReport(void) {
    BOOL ok = YES;
    // 业务层
    ok &= DKCEHook(NSClassFromString(@"AWEProfileUserDetailComponent"),
                   NSSelectorFromString(@"reportUserDetailVisitIfNeeded:"),
                   (IMP)DKCEreportVisitHook, (IMP *)&DKCEorigReportVisit, "v@:@");
    Class helper = object_getClass(NSClassFromString(@"AWEProfileRecordHelper"));
    ok &= DKCEHook(helper, NSSelectorFromString(@"postProfileRecordWithParams:"),
                   (IMP)DKCEpostParamsHook, (IMP *)&DKCEorigPostParams, "v@:@");
    ok &= DKCEHook(helper, NSSelectorFromString(@"postProfileRecordWithParams:completionBlock:"),
                   (IMP)DKCEpostParamsCompletionHook, (IMP *)&DKCEorigPostParamsCompletion, "v@:@@?");
    ok &= DKCEHook(helper, NSSelectorFromString(@"postProfileRecordWithKey:valueDic:"),
                   (IMP)DKCEpostKeyValueHook, (IMP *)&DKCEorigPostKeyValue, "v@:@@");
    ok &= DKCEHook(helper, NSSelectorFromString(@"postProfileRecordWithKey:valueDic:completionBlock:"),
                   (IMP)DKCEpostKeyValueCompletionHook, (IMP *)&DKCEorigPostKeyValueCompletion, "v@:@@@?");
    // 网络层兜底
    Class network = object_getClass(NSClassFromString(@"AWENetworkService"));
    ok &= DKCEHook(network, NSSelectorFromString(@"postWithURLString:params:completion:"),
                   (IMP)DKCEnetPostHook, (IMP *)&DKCEorigNetPost, "@@:@@@?");
    ok &= DKCEHook(network, NSSelectorFromString(@"getWithURLString:params:completion:"),
                   (IMP)DKCEnetGetHook, (IMP *)&DKCEorigNetGet, "@@:@@@?");
    ok &= DKCEHook(network, NSSelectorFromString(@"postWithURLStr:parameters:completion:"),
                   (IMP)DKCEnetPostStrHook, (IMP *)&DKCEorigNetPostStr, "v@:@@@?");
    ok &= DKCEHook(network, NSSelectorFromString(@"postWithURLString:params:headers:completion:"),
                   (IMP)DKCEnetPostHeadersHook, (IMP *)&DKCEorigNetPostHeaders, "@@:@@@@?");
    ok &= DKCEHook(network, NSSelectorFromString(@"getWithURLString:params:headers:completion:"),
                   (IMP)DKCEnetGetHeadersHook, (IMP *)&DKCEorigNetGetHeaders, "@@:@@@@?");
    ok &= DKCEHook(network, NSSelectorFromString(@"requestWithRequest:"),
                   (IMP)DKCEnetRequestHook, (IMP *)&DKCEorigNetRequest, "@@:@");
    ok &= DKCEHook(network, NSSelectorFromString(@"perf_requestWithRequest:"),
                   (IMP)DKCEnetPerfRequestHook, (IMP *)&DKCEorigNetPerfRequest, "@@:@");
    ok &= DKCEHook(network, NSSelectorFromString(@"_requestWithRequest:"),
                   (IMP)DKCEnetUnderscoreRequestHook, (IMP *)&DKCEorigNetUnderscoreRequest, "@@:@");
    if (NSClassFromString(@"AWEProfileRecordHelper")) {
        DKCElog(@"visit-no-report hook 安装%@", ok ? @"完成" : @"部分跳过（见上）");
    }
}

__attribute__((constructor)) static void DKCEvisitNoReportConstructor(void) {
    DKCEinstallVisitNoReport();
    DKCERetryInstallOnLoad(^{ DKCEinstallVisitNoReport(); });
}
