// DKLuckyBag.m — 福袋助手（基线抖音 41.7.0）
// 版本日期: 2026-12-28 18:00:00
// 接口（类名/字段/官方打开方式）借鉴社区同类开源插件（MIT），本文件代码为独立重写。
// 策略：开关 DYKillerLiveLuckyBag 默认关；只参与「免费且无条件」的普通福袋——
// 条件数组为空，或只有 type=6「点击参与/开奖时在直播间」伴随条件。
// 口令、关注、粉丝团（含 1 钻入团）、送礼/付费、等级、未知条件一律跳过，不代发评论、不代关注。
// 执行借官方福袋面板完成：先用原生接口同步完整条件复核，再打开面板找唯一参与按钮点击。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
// 不直接引用 WKWebView 符号（Makefile 未链接 WebKit），运行时按类名识别
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

#pragma mark - 基础工具（本文件自包含）

static id ZLBGet(id obj, NSString *key) {
    if (!obj || obj == NSNull.null || !key.length) return nil;
    @try {
        id v = [obj isKindOfClass:NSDictionary.class] ? [obj objectForKey:key] : [obj valueForKey:key];
        return v == NSNull.null ? nil : v;
    } @catch (__unused NSException *e) { return nil; }
}
static NSString *ZLBStr(id v) {
    if ([v isKindOfClass:NSAttributedString.class]) v = [(NSAttributedString *)v string];
    if ([v isKindOfClass:NSNumber.class]) v = [(NSNumber *)v stringValue];
    return [v isKindOfClass:NSString.class] ? v : nil;
}
static NSString *ZLBCompact(id v) {
    NSString *s = ZLBStr(v);
    if (!s) return @"";
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            componentsJoinedByString:@""];
}
static BOOL ZLBContainsAny(NSString *text, NSArray<NSString *> *words) {
    for (NSString *w in words) if ([text containsString:w]) return YES;
    return NO;
}
static BOOL ZLBCanCall(id obj, NSString *selName, const char *ret, const char *args) {
    if (!obj) return NO;
    @try {
        SEL sel = NSSelectorFromString(selName);
        if (![obj respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != strlen(args) + 2) return NO;
        const char *r = sig.methodReturnType;
        while (r && *r && strchr("rnNoORV", *r)) r++;
        if (!r || !strchr(ret, *r)) return NO;
        for (NSUInteger i = 0; i < strlen(args); i++) {
            const char *a = [sig getArgumentTypeAtIndex:i + 2];
            while (a && *a && strchr("rnNoORV", *a)) a++;
            if (!a || *a != args[i]) return NO;
        }
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}
static NSString *ZLBID(id v) {
    NSString *s = ZLBStr(v);
    if (!s.length || s.length > 32 || [s isEqualToString:@"0"]) return nil;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    return s;
}
static NSString *ZLBRoomID(id obj) {
    NSString *room = ZLBID(ZLBGet(obj, @"roomID")) ?: ZLBID(ZLBGet(obj, @"roomIdStr")) ?:
                     ZLBID(ZLBGet(obj, @"roomId"));
    if (!room) {
        id model = ZLBGet(obj, @"roomModel");
        if (model && model != obj) room = ZLBRoomID(model);
    }
    return room;
}
static UIViewController *ZLBTopVC(void) {
    UIWindow *win = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) if (w.isKeyWindow) win = w;
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - 福袋条件判定（只放行无条件）

static NSString *ZLBLotteryID(id lottery) {
    return ZLBID(ZLBGet(lottery, @"lotteryIdStr")) ?: ZLBID(ZLBGet(lottery, @"lotteryId"));
}

// 单条条件是否「无条件伴随项」：type=6 点击参与/在直播间，或 type=0 说明文案；
// 且所有付费/等级数值字段为 0、礼物名/bizInfo 为空、文案无条件信号。
static BOOL ZLBConditionBenign(id condition) {
    id rawType = ZLBGet(condition, @"type");
    if (![rawType isKindOfClass:NSNumber.class]) return NO;
    long long type = [rawType longLongValue];
    if (type != 6 && type != 0) return NO; // 1粉丝团 2关注 3口令 8一钻入团 及其它全部跳过
    for (NSString *key in @[@"giftId", @"giftCount", @"needDiamondCount", @"minFansLevel"]) {
        id v = ZLBGet(condition, key);
        if (v && (![v isKindOfClass:NSNumber.class] || [v doubleValue] != 0)) return NO;
    }
    for (NSString *key in @[@"giftName", @"bizInfo"]) {
        NSString *t = ZLBCompact(ZLBGet(condition, key));
        if (t.length && ![t isEqualToString:@"{}"]) return NO;
    }
    for (NSString *key in @[@"content", @"description_p", @"remarks"]) {
        NSString *t = ZLBCompact(ZLBGet(condition, key));
        if (!t.length) continue;
        if ([t hasPrefix:@"参与条件："] || [t hasPrefix:@"参与条件:"]) t = [t substringFromIndex:5];
        if ([@[@"参与条件", @"点击参与", @"手动参与", @"参与福袋", @"点击参与福袋",
               @"无需额外条件", @"开奖时在直播间", @"开奖时需在直播间", @"开奖时需在直播间内",
               @"已达成", @"未达成", @"已完成", @"未完成"] containsObject:t]) continue;
        return NO; // 任何其它文案都当未知条件跳过
    }
    return YES;
}

static BOOL ZLBLotteryEligible(id lottery) {
    if (!ZLBLotteryID(lottery)) return NO;
    id conditions = ZLBGet(lottery, @"conditionsArray");
    if (![conditions isKindOfClass:NSArray.class] || [conditions count] > 32) return NO;
    for (id condition in conditions) if (!ZLBConditionBenign(condition)) return NO;
    return YES;
}

#pragma mark - 官方面板扫描（原生控件 / Lynx 节点 / Web 页）

@interface ZLBTarget : NSObject
@property(nonatomic, strong) UIControl *control;
@property(nonatomic, strong) id lynxUI;
@property(nonatomic, copy) NSString *eventName;
@property(nonatomic) UIControlEvents controlEvent;
@end
@implementation ZLBTarget
@end

static NSString *ZLBViewText(UIView *view) {
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)view;
        return ZLBCompact(b.currentTitle ?: b.currentAttributedTitle.string ?: b.accessibilityLabel);
    }
    if ([view isKindOfClass:UILabel.class]) return ZLBCompact([(UILabel *)view text]);
    if (view.accessibilityLabel.length) return ZLBCompact(view.accessibilityLabel);
    id renderer = ZLBGet(view, @"textRenderer");
    return ZLBCompact(ZLBGet(renderer, @"attrStr") ?: ZLBGet(renderer, @"textStorage"));
}
static NSString *ZLBLynxText(id ui) {
    NSString *t = ZLBCompact(ZLBGet(ui, @"accessibilityText"));
    if (!t.length) t = ZLBCompact(ZLBGet(ui, @"lynxAccessibilityLabel"));
    if (!t.length) {
        id renderer = ZLBGet(ui, @"renderer");
        t = ZLBCompact(ZLBGet(renderer, @"attrStr") ?: ZLBGet(renderer, @"textStorage"));
    }
    if (!t.length) {
        id view = ZLBGet(ui, @"view");
        if ([view isKindOfClass:UIView.class]) t = ZLBViewText(view);
    }
    return t;
}
static NSString *ZLBLynxEvent(id ui) {
    id events = ZLBGet(ui, @"eventSet");
    if (![events isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *name in @[@"tap", @"click"]) if ([events objectForKey:name]) return name;
    return nil;
}
static BOOL ZLBLynxEnabled(id ui) {
    id props = ZLBGet(ui, @"lynxProps");
    if ([props isKindOfClass:NSDictionary.class])
        for (NSString *key in @[@"disabled", @"aria-disabled", @"ariaDisabled"]) {
            id v = [props objectForKey:key];
            if ([v isKindOfClass:NSNumber.class] && [v boolValue]) return NO;
            if ([v isKindOfClass:NSString.class] &&
                [@[@"true", @"1", @"disabled"] containsObject:[v lowercaseString]]) return NO;
        }
    if ([ZLBStr(ZLBGet(ui, @"lynxAccessibilityStatus")) isEqualToString:@"disabled"]) return NO;
    id view = ZLBGet(ui, @"view");
    return ![view isKindOfClass:UIControl.class] || [(UIControl *)view isEnabled];
}
static BOOL ZLBVisible(UIView *view, UIView *root) {
    if (!view || !view.window || CGRectIsEmpty(view.bounds)) return NO;
    for (UIView *p = view; p; p = p.superview) {
        if (p.hidden) return NO;
        if (p == root) break;
        if (p.alpha < 0.01) return NO;
    }
    return YES;
}

// 面板文案否决：付费/关注/粉丝团/口令等条件信号。
// 注意奖品文案可能含「钻石」总量，只否决「需…钻/支付/送礼」类参与成本信号。
static BOOL ZLBTextVeto(NSString *text) {
    if (!text.length) return NO;
    if (ZLBContainsAny(text, @[@"付费", @"支付", @"送礼", @"赠送礼物", @"充值", @"购买",
                               @"粉丝团", @"灯牌", @"需关注", @"关注主播后", @"关注并参与",
                               @"发送评论", @"评论口令", @"口令参与", @"分享后参与",
                               @"观看满", @"等级达到", @"非免费", @"不免费"]))
        return YES;
    if ([text containsString:@"需"] &&
        ZLBContainsAny(text, @[@"钻", @"抖币", @"关注", @"评论", @"分享"]))
        return YES;
    return NO;
}

static NSSet<NSString *> *ZLBJoinLabels(void) {
    return [NSSet setWithArray:@[@"参与福袋", @"一键参与福袋", @"立即参与福袋", @"免费参与福袋",
                                @"参与", @"立即参与", @"一键参与", @"免费参与",
                                @"参与抽奖", @"立即参与抽奖", @"免费立即参与抽奖",
                                @"点击参与", @"点击参与福袋",
                                @"报名", @"立即报名", @"报名抽奖", @"报名福袋",
                                @"立即报名抽奖", @"立即报名福袋"]];
}

static NSArray<ZLBTarget *> *ZLBScanPanel(UIView *root, BOOL *veto, BOOL *submitted) {
    *veto = NO; *submitted = NO;
    NSMutableArray<ZLBTarget *> *targets = [NSMutableArray array];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSMutableArray<UIView *> *lynxViews = [NSMutableArray array];
    Class lynxClass = NSClassFromString(@"LynxView");
    NSUInteger budget = 800;
    void (^noteText)(NSString *) = ^(NSString *text) {
        if (!text.length) return;
        if (ZLBTextVeto(text)) *veto = YES;
        if ([@[@"已参与", @"参与成功", @"已参与福袋", @"等待开奖", @"报名成功"] containsObject:text] ||
            ZLBContainsAny(text, @[@"参与成功等待开奖"]))
            *submitted = YES;
    };
    while (stack.count) {
        if (!budget--) return nil;
        UIView *view = stack.lastObject; [stack removeLastObject];
        if (!ZLBVisible(view, root)) continue;
        Class webClass = NSClassFromString(@"WKWebView");
        if (webClass && [view isKindOfClass:webClass]) continue;
        if (lynxClass && [view isKindOfClass:lynxClass]) { [lynxViews addObject:view]; continue; }
        [stack addObjectsFromArray:view.subviews];
        NSString *text = ZLBViewText(view);
        noteText(text);
        if (![ZLBJoinLabels() containsObject:text]) continue;
        for (UIView *a = view; a && a != root; a = a.superview) {
            if (![a isKindOfClass:UIControl.class]) continue;
            UIControl *control = (UIControl *)a;
            UIControlEvents events = control.allControlEvents;
            UIControlEvents action = (events & UIControlEventTouchUpInside) ? UIControlEventTouchUpInside
                : (events & UIControlEventPrimaryActionTriggered) ? UIControlEventPrimaryActionTriggered : 0;
            if (!action || [seen containsObject:control]) break;
            if (!control.enabled || !control.userInteractionEnabled) break;
            [seen addObject:control];
            ZLBTarget *t = [ZLBTarget new];
            t.control = control; t.controlEvent = action;
            [targets addObject:t];
            break;
        }
    }
    for (UIView *lynx in lynxViews) {
        id owner = ZLBGet(ZLBGet(lynx, @"templateRender"), @"uiOwner");
        id rootUI = ZLBGet(owner, @"rootUI") ?:
            ZLBGet(ZLBGet(ZLBGet(lynx, @"rendererContext"), @"uiContext"), @"rootUI");
        if (!rootUI) return nil;
        NSMutableArray *pending = [NSMutableArray arrayWithObject:rootUI];
        NSUInteger lynxBudget = 1000;
        while (pending.count) {
            if (!lynxBudget--) return nil;
            id ui = pending.lastObject; [pending removeLastObject];
            id children = ZLBGet(ui, @"children");
            if ([children isKindOfClass:NSArray.class]) [pending addObjectsFromArray:children];
            NSString *text = ZLBLynxText(ui);
            noteText(text);
            if (![ZLBJoinLabels() containsObject:text]) continue;
            id candidate = ui;
            for (NSUInteger depth = 0; candidate && candidate != rootUI && depth < 5;
                 depth++, candidate = ZLBGet(candidate, @"parent")) {
                NSString *event = ZLBLynxEvent(candidate);
                if (!event.length) continue;
                UIView *view = ZLBGet(candidate, @"view");
                if (!ZLBVisible(view, root) || [seen containsObject:candidate]) break;
                if (!ZLBLynxEnabled(candidate)) break;
                [seen addObject:candidate];
                ZLBTarget *t = [ZLBTarget new];
                t.lynxUI = candidate; t.eventName = event;
                [targets addObject:t];
                break;
            }
        }
    }
    return targets;
}

@protocol ZLBTouchInit <NSObject>
- (instancetype)initWithName:(NSString *)name targetTag:(long long)tag;
@end

static BOOL ZLBActivate(ZLBTarget *target) {
    if (target.control) {
        if (!target.control.enabled || !target.control.userInteractionEnabled) return NO;
        [target.control sendActionsForControlEvents:target.controlEvent];
        return YES;
    }
    id ui = target.lynxUI;
    id context = ZLBGet(ui, @"context");
    id emitter = ZLBGet(context, @"eventEmitter") ?:
        ZLBGet(ZLBGet(context, @"eventHandler"), @"eventEmitter");
    Class eventClass = NSClassFromString(@"LynxTouchEvent");
    if (!eventClass || !ZLBLynxEnabled(ui) ||
        ![ZLBLynxEvent(ui) isEqualToString:target.eventName] ||
        !ZLBCanCall(ui, @"signature", "qQ", "") ||
        !ZLBCanCall(emitter, @"dispatchTouchEvent:", "Bc", "@")) return NO;
    long long tag = ((long long (*)(id, SEL))objc_msgSend)(ui, NSSelectorFromString(@"signature"));
    id event = [(id<ZLBTouchInit>)[eventClass alloc] initWithName:target.eventName targetTag:tag];
    if (!event) return NO;
    @try {
        [event setValue:ui forKey:@"eventTarget"];
        [event setValue:@(NSDate.date.timeIntervalSince1970 * 1000) forKey:@"timestamp"];
    } @catch (__unused NSException *e) {}
    ((BOOL (*)(id, SEL, id))objc_msgSend)(emitter, NSSelectorFromString(@"dispatchTouchEvent:"), event);
    return YES;
}

static void ZLBWebJoin(UIView *root, void (^done)(NSString *state)) {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    UIView *web = nil;
    Class webClass = NSClassFromString(@"WKWebView");
    NSUInteger budget = 400;
    while (stack.count && budget--) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (webClass && [v isKindOfClass:webClass]) { web = v; break; }
        [stack addObjectsFromArray:v.subviews];
    }
    if (!web) { done(@"none"); return; }
    NSString *js = @"(function(){"
        "var body=(document.body?document.body.innerText:'').replace(/\\s+/g,'');"
        "var veto=['付费','支付','送礼','粉丝团','灯牌','需关注','关注并参与','发送评论','评论口令','非免费'];"
        "for(var i=0;i<veto.length;i++)if(body.indexOf(veto[i])>=0)return 'veto';"
        "if(body.indexOf('需')>=0&&(body.indexOf('钻')>=0||body.indexOf('抖币')>=0))return 'veto';"
        "if(body.indexOf('已参与')>=0||body.indexOf('参与成功')>=0)return 'submitted';"
        "var labels=['参与福袋','一键参与福袋','立即参与福袋','免费参与福袋','参与','立即参与',"
        "'一键参与','免费参与','参与抽奖','立即参与抽奖','点击参与','报名','立即报名'];"
        "var found=[];var els=document.querySelectorAll('button,[role=button],div,span,a');"
        "for(var j=0;j<els.length;j++){var el=els[j];"
        "var t=(el.innerText||'').replace(/\\s+/g,'');"
        "if(labels.indexOf(t)<0)continue;"
        "var r=el.getBoundingClientRect();if(r.width<8||r.height<8)continue;"
        "if(el.disabled||el.getAttribute('aria-disabled')==='true')continue;"
        "found.push(el);}"
        "var uniq=[];for(var k=0;k<found.length;k++){var dup=false;"
        "for(var m=0;m<uniq.length;m++)if(uniq[m].contains(found[k])||found[k].contains(uniq[m]))dup=true;"
        "if(!dup)uniq.push(found[k]);}"
        "if(uniq.length!==1)return 'count:'+uniq.length;"
        "uniq[0].click();return 'clicked';})()";
    if (!ZLBCanCall(web, @"evaluateJavaScript:completionHandler:", "v", "@@")) {
        done(@"error"); return;
    }
    ((void (*)(id, SEL, id, id))objc_msgSend)(web,
        NSSelectorFromString(@"evaluateJavaScript:completionHandler:"), js,
        ^(id result, NSError *error) {
            done([result isKindOfClass:NSString.class] ? result : @"error");
        });
}

#pragma mark - 状态与驱动

static __weak id ZLBFragment, ZLBStore;
static NSMutableSet<NSString *> *ZLBHandled;   // 已尝试/已跳过的 lotteryId
static NSMutableDictionary<NSString *, NSNumber *> *ZLBDetailAttempts;
static BOOL ZLBBusy;
static NSTimeInterval ZLBLastDrive;

static void ZLBDrive(void);
static void ZLBScheduleDrive(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ZLBDrive(); });
}
static void ZLBMarkHandled(NSString *lotteryID) {
    if (!ZLBHandled) ZLBHandled = [NSMutableSet set];
    if (ZLBHandled.count > 256) [ZLBHandled removeAllObjects];
    [ZLBHandled addObject:lotteryID];
}
static BOOL ZLBAlreadyParticipated(void) {
    if (!ZLBCanCall(ZLBFragment, @"userHasParticipatedCurrentVote", "Bc", "")) return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(ZLBFragment,
            NSSelectorFromString(@"userHasParticipatedCurrentVote"));
    } @catch (__unused NSException *e) { return NO; }
}

// 打开官方面板后轮询扫描，唯一参与按钮且无否决文案才点击
static void ZLBOpenAndJoin(NSString *lotteryID, NSString *roomID) {
    ZLBBusy = YES;
    UIViewController *before = ZLBTopVC();
    BOOL opened = NO;
    @try {
        if (ZLBCanCall(ZLBFragment, @"openLotteryPage", "v", "")) {
            ((void (*)(id, SEL))objc_msgSend)(ZLBFragment, NSSelectorFromString(@"openLotteryPage"));
            opened = YES;
        }
    } @catch (__unused NSException *e) { opened = NO; }
    if (!opened) { ZLBBusy = NO; NSLog(@"[DYKiller LiveAssist] 福袋 %@ 官方面板入口不可用，跳过", lotteryID); return; }

    __block NSUInteger polls = 0;
    __block BOOL finished = NO;
    void (^finish)(NSString *) = ^(NSString *why) {
        if (finished) return;
        finished = YES;
        NSLog(@"[DYKiller LiveAssist] 福袋 %@ %@", lotteryID, why);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIViewController *top = ZLBTopVC();
            if (top && top != before && top.presentingViewController)
                [top dismissViewControllerAnimated:NO completion:nil];
            else if (top && top != before) top.viewIfLoaded.alpha = 1;
            ZLBBusy = NO;
        });
    };
    __block void (^poll)(void);
    __block __weak void (^weakPoll)(void);
    poll = ^{
        if (finished) return;
        if (!DKPrefBool(@"DYKillerLiveLuckyBag") ||
            UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            finish(@"开关已关/切后台，放弃"); return;
        }
        // 点击前持续复核：仍是同一场、仍无条件、未参与
        id lottery = ZLBGet(ZLBStore, @"currentLottery");
        if (![ZLBLotteryID(lottery) isEqualToString:lotteryID]) {
            finish(@"已切换场次，放弃"); return;
        }
        if (ZLBAlreadyParticipated()) { finish(@"已参与"); return; }
        UIViewController *top = ZLBTopVC();
        UIView *root = (top && top != before) ? top.viewIfLoaded : before.viewIfLoaded;
        if (root && top != before) root.alpha = 0.02;
        if (root) {
            BOOL veto = NO, submitted = NO;
            NSArray<ZLBTarget *> *targets = ZLBScanPanel(root, &veto, &submitted);
            if (submitted) { finish(@"面板显示已参与"); return; }
            if (veto) { finish(@"面板含付费/条件文案，跳过"); return; }
            if (targets.count == 1) {
                finish(ZLBActivate(targets.firstObject) ? @"已点击参与福袋" : @"点击投递失败");
                return;
            }
            if (targets.count > 1) { finish(@"参与目标不唯一，跳过"); return; }
            if (polls >= 10) {
                ZLBWebJoin(root, ^(NSString *state) {
                    polls++;
                    if ([state isEqualToString:@"clicked"]) finish(@"已点击参与福袋(Web)");
                    else if ([state isEqualToString:@"veto"]) finish(@"Web 面板含付费/条件，跳过");
                    else if ([state isEqualToString:@"submitted"]) finish(@"Web 面板显示已参与");
                    else if (polls >= 14) finish(@"面板未找到唯一参与目标，跳过");
                    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                                        dispatch_get_main_queue(), weakPoll);
                });
                return;
            }
        }
        if (++polls > 14) { finish(@"面板超时未就绪，跳过"); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), weakPoll);
    };
    (void)roomID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), weakPoll);
}

// 用原生接口同步完整条件后再决定；接口不可用时才退回 store 摘要判定
static void ZLBVerifyThenJoin(id lottery, NSString *lotteryID, NSString *roomID, BOOL summaryEligible) {
    id api = ZLBGet(ZLBStore, @"lotteryApi");
    NSString *selName = @"getLotteryInfoWithRoomID:queryFrom:retry:completion:";
    if (!roomID.length || !ZLBCanCall(api, selName, "v", "@qq@")) {
        // 无完整条件接口时只信已合格的摘要；摘要不合格直接跳过，不打开面板猜
        ZLBMarkHandled(lotteryID);
        if (summaryEligible) ZLBOpenAndJoin(lotteryID, roomID);
        else NSLog(@"[DYKiller LiveAssist] 福袋 %@ 条件不合格且无同步接口，跳过", lotteryID);
        return;
    }
    if (!ZLBDetailAttempts) ZLBDetailAttempts = [NSMutableDictionary dictionary];
    NSUInteger attempts = [ZLBDetailAttempts[lotteryID] unsignedIntegerValue];
    if (attempts >= 3) { ZLBMarkHandled(lotteryID); return; }
    ZLBDetailAttempts[lotteryID] = @(attempts + 1);
    ZLBBusy = YES;
    __block BOOL done = NO;
    void (^complete)(id, id) = ^(id data, id error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) return;
            done = YES;
            ZLBBusy = NO;
            if (!DKPrefBool(@"DYKillerLiveLuckyBag")) return;
            id info = ZLBGet(data, @"lotteryInfo");
            NSString *infoID = ZLBLotteryID(info);
            NSString *infoRoom = ZLBRoomID(info);
            BOOL matched = !error && info &&
                (!infoID.length || [infoID isEqualToString:lotteryID]) &&
                (!infoRoom.length || [infoRoom isEqualToString:roomID]);
            if (!matched) { ZLBScheduleDrive(); return; } // 同步失败稍后重试（有次数上限）
            if (!ZLBLotteryEligible(info)) {
                ZLBMarkHandled(lotteryID);
                NSLog(@"[DYKiller LiveAssist] 福袋 %@ 完整条件含付费/附加条件，跳过", lotteryID);
                return;
            }
            // store 当前仍是同一场才打开（完整条件已复核，面板文案再兜底）
            id current = ZLBGet(ZLBStore, @"currentLottery");
            if (![ZLBLotteryID(current) isEqualToString:lotteryID]) { ZLBScheduleDrive(); return; }
            ZLBMarkHandled(lotteryID);
            ZLBOpenAndJoin(lotteryID, roomID);
        });
    };
    @try {
        ((void (*)(id, SEL, id, long long, long long, id))objc_msgSend)(api,
            NSSelectorFromString(selName), roomID, 1, 0, complete);
    } @catch (__unused NSException *e) {
        ZLBBusy = NO;
        ZLBScheduleDrive();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (done) return;
        done = YES;
        ZLBBusy = NO;
        ZLBScheduleDrive();
    });
    (void)lottery;
}

static void ZLBDrive(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ ZLBDrive(); }); return;
    }
    if (ZLBBusy || !DKPrefBool(@"DYKillerLiveLuckyBag")) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - ZLBLastDrive < 1.0) return;
    ZLBLastDrive = now;
    id lottery = ZLBGet(ZLBStore, @"currentLottery");
    NSString *lotteryID = ZLBLotteryID(lottery);
    if (!lotteryID || [ZLBHandled containsObject:lotteryID]) return;
    // 电商/团购福袋归超级福袋助手处理，这里不碰
    id extra = ZLBGet(lottery, @"extra");
    if ([extra isKindOfClass:NSString.class] &&
        [(NSString *)extra containsString:@"ecommerce_coupon"]) return;
    if (!ZLBLotteryEligible(lottery)) {
        // 摘要条件可能未同步全：走原生接口同步完整条件再判（有次数上限），
        // 完整条件仍含口令/关注/粉丝团/付费则在回调里跳过。
        NSString *roomID = ZLBRoomID(lottery) ?: ZLBRoomID(ZLBStore) ?:
                           ZLBRoomID(ZLBGet(ZLBFragment, @"room")) ?: ZLBRoomID(ZLBFragment);
        if (!roomID.length) return;
        ZLBVerifyThenJoin(lottery, lotteryID, roomID, NO);
        return;
    }
    if (ZLBAlreadyParticipated()) { ZLBMarkHandled(lotteryID); return; }
    NSString *roomID = ZLBRoomID(lottery) ?: ZLBRoomID(ZLBStore) ?:
                       ZLBRoomID(ZLBGet(ZLBFragment, @"room")) ?:
                       ZLBRoomID(ZLBFragment);
    ZLBVerifyThenJoin(lottery, lotteryID, roomID, YES);
}

#pragma mark - Hooks（只观察/捕获）

static IMP ZLBOrigSetStore, ZLBOrigMount, ZLBOrigStart, ZLBOrigParticipateChange,
           ZLBOrigEnd, ZLBOrigSetCurrent, ZLBOrigViewDidAppear, ZLBOrigDidClose;

static void ZLBHookSetStore(id self, SEL cmd, id store) {
    ((void (*)(id, SEL, id))ZLBOrigSetStore)(self, cmd, store);
    ZLBFragment = self;
    if (store) ZLBStore = store;
    ZLBScheduleDrive();
}
static void ZLBHookMount(id self, SEL cmd) {
    ((void (*)(id, SEL))ZLBOrigMount)(self, cmd);
    ZLBFragment = self;
    id store = ZLBGet(self, @"store");
    if (store) ZLBStore = store;
    ZLBScheduleDrive();
}
static void ZLBHookStart(id self, SEL cmd) {
    ((void (*)(id, SEL))ZLBOrigStart)(self, cmd);
    ZLBFragment = self;
    ZLBScheduleDrive();
}
static void ZLBHookParticipateChange(id self, SEL cmd) {
    ((void (*)(id, SEL))ZLBOrigParticipateChange)(self, cmd);
    ZLBFragment = self;
    if (ZLBAlreadyParticipated()) {
        NSString *lotteryID = ZLBLotteryID(ZLBGet(ZLBStore, @"currentLottery"));
        if (lotteryID) ZLBMarkHandled(lotteryID);
    }
}
static void ZLBHookEnd(id self, SEL cmd, long long result) {
    ((void (*)(id, SEL, long long))ZLBOrigEnd)(self, cmd, result);
    NSString *lotteryID = ZLBLotteryID(ZLBGet(ZLBStore, @"currentLottery"));
    if (lotteryID) ZLBMarkHandled(lotteryID);
}
static void ZLBHookSetCurrent(id self, SEL cmd, id lottery) {
    ((void (*)(id, SEL, id))ZLBOrigSetCurrent)(self, cmd, lottery);
    ZLBStore = self;
    ZLBScheduleDrive();
}
static void ZLBHookViewDidAppear(id self, SEL cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))ZLBOrigViewDidAppear)(self, cmd, animated);
    ZLBScheduleDrive();
}
static void ZLBHookDidClose(id self, SEL cmd, id room, long long type) {
    ((void (*)(id, SEL, id, long long))ZLBOrigDidClose)(self, cmd, room, type);
}

static void ZLBInstall(void) {
    if (!ZLBOrigSetStore)
        DKLAHook(@"IESLiveLotteryFragment", NSSelectorFromString(@"setStore:"),
                (IMP)ZLBHookSetStore, &ZLBOrigSetStore);
    if (!ZLBOrigMount)
        DKLAHook(@"IESLiveLotteryFragment", NSSelectorFromString(@"componentMount"),
                (IMP)ZLBHookMount, &ZLBOrigMount);
    if (!ZLBOrigStart)
        DKLAHook(@"IESLiveLotteryFragment", NSSelectorFromString(@"receivedLotteryStart"),
                (IMP)ZLBHookStart, &ZLBOrigStart);
    if (!ZLBOrigParticipateChange)
        DKLAHook(@"IESLiveLotteryFragment", NSSelectorFromString(@"userParticipateStateChange"),
                (IMP)ZLBHookParticipateChange, &ZLBOrigParticipateChange);
    if (!ZLBOrigEnd)
        DKLAHook(@"IESLiveLotteryFragment", NSSelectorFromString(@"receivedLotteryEndForResult:"),
                (IMP)ZLBHookEnd, &ZLBOrigEnd);
    if (!ZLBOrigSetCurrent)
        DKLAHook(@"IESLiveLotteryStore", NSSelectorFromString(@"setCurrentLottery:"),
                (IMP)ZLBHookSetCurrent, &ZLBOrigSetCurrent);
    if (!ZLBOrigViewDidAppear)
        DKLAHook(@"IESLiveAudienceViewController", @selector(viewDidAppear:),
                (IMP)ZLBHookViewDidAppear, &ZLBOrigViewDidAppear);
    if (!ZLBOrigDidClose)
        DKLAHook(@"IESLiveAudienceViewController", NSSelectorFromString(@"didCloseRoom:closeType:"),
                (IMP)ZLBHookDidClose, &ZLBOrigDidClose);
}

__attribute__((constructor)) static void DKLuckyBagInit(void) {
    for (NSNumber *delay in @[@0.5, @2, @5])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                       (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ ZLBInstall(); });
}
