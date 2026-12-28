// DKLuckyBag.m — 福袋助手（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:21:22
// 接口（类名/字段/官方打开方式）借鉴社区同类开源插件（MIT），本文件代码为独立重写。
// 策略：开关 DYKillerLiveLuckyBag 默认关；免费福袋自动参与——无条件、
// 关注主播（type=2）、评论口令（type=3，自动发送口令）都参与；粉丝团
// 条件（type=1）当前接口无明确「已是成员」证明，一律跳过（无证明参与
// 可能被扣钻入团，花钱福袋绝不参与）；送礼、付费、加入粉丝团（含 1 钻
// 入团）、等级门槛、未知条件全部跳过。
// 执行借官方福袋面板完成：先用原生接口同步完整条件复核，再打开面板找唯一参与按钮点击；
// 面板文案再兜底否决付费信号（加入粉丝团/支付/送礼/需钻等）。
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
static NSString *ZLBRoomIDInner(id obj, NSUInteger depth, NSHashTable *seen) {
    if (!obj || depth > 8 || [seen containsObject:obj]) return nil;
    [seen addObject:obj];
    NSString *room = ZLBID(ZLBGet(obj, @"roomID")) ?: ZLBID(ZLBGet(obj, @"roomIdStr")) ?:
                     ZLBID(ZLBGet(obj, @"roomId"));
    if (!room) {
        id model = ZLBGet(obj, @"roomModel");
        if (model && model != obj) room = ZLBRoomIDInner(model, depth + 1, seen);
    }
    return room;
}
static NSString *ZLBRoomID(id obj) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    return ZLBRoomIDInner(obj, 0, seen);
}
static UIViewController *ZLBTopVC(void) {
    UIWindow *win = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) if (w.isKeyWindow) win = w;
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - 福袋条件判定（无条件/关注/口令放行，粉丝团无成员证明跳过）

static NSString *ZLBLotteryID(id lottery) {
    return ZLBID(ZLBGet(lottery, @"lotteryIdStr")) ?: ZLBID(ZLBGet(lottery, @"lotteryId"));
}

// 付费字段：礼物/钻石/等级任一非零，或礼物名/bizInfo 非空 = 花钱/门槛，跳过。
static BOOL ZLBConditionPaid(id condition) {
    for (NSString *key in @[@"giftId", @"giftCount", @"needDiamondCount", @"minFansLevel"]) {
        id v = ZLBGet(condition, key);
        if (v && (![v isKindOfClass:NSNumber.class] || [v doubleValue] != 0)) return YES;
    }
    for (NSString *key in @[@"giftName", @"bizInfo"]) {
        NSString *t = ZLBCompact(ZLBGet(condition, key));
        if (t.length && ![t isEqualToString:@"{}"]) return YES;
    }
    return NO;
}
static NSString *ZLBConditionText(id condition) {
    NSMutableString *text = [NSMutableString string];
    for (NSString *key in @[@"content", @"description_p", @"remarks"]) {
        NSString *t = ZLBCompact(ZLBGet(condition, key));
        if (t.length) [text appendString:t];
    }
    return text;
}
static BOOL ZLBTextPaid(NSString *text) {
    return ZLBContainsAny(text, @[@"送礼", @"赠送", @"支付", @"付费", @"购买", @"充值",
                                  @"订阅", @"开通", @"升级", @"续灯", @"分享", @"钻", @"抖币"]);
}

// 单条条件是否免费可自动完成：0/6 无条件伴随、2 关注主播、3 评论口令。
// 1 粉丝团无明确已是成员证明一律不放行（见下方 type==1 分支）。
static BOOL ZLBConditionFree(id condition) {
    id rawType = ZLBGet(condition, @"type");
    if (![rawType isKindOfClass:NSNumber.class]) return NO;
    if (ZLBConditionPaid(condition)) return NO;
    long long type = [rawType longLongValue];
    NSString *text = ZLBConditionText(condition);
    if (type == 0 || type == 6) {
        for (NSString *key in @[@"content", @"description_p", @"remarks"]) {
            NSString *t = ZLBCompact(ZLBGet(condition, key));
            if (!t.length) continue;
            if ([t hasPrefix:@"参与条件："] || [t hasPrefix:@"参与条件:"]) t = [t substringFromIndex:5];
            if ([@[@"参与条件", @"点击参与", @"手动参与", @"参与福袋", @"点击参与福袋",
                   @"无需额外条件", @"开奖时在直播间", @"开奖时需在直播间", @"开奖时需在直播间内",
                   @"已达成", @"未达成", @"已完成", @"未完成"] containsObject:t]) continue;
            return NO;
        }
        return YES;
    }
    if (type == 2) return [text containsString:@"关注"] && !ZLBTextPaid(text) &&
                          ![text containsString:@"粉丝团"];
    if (type == 3) {
        // 口令条件同样走付费否决：付费字段已在上方 ZLBConditionPaid 查过，
        // 这里再查付费文案（口令原文+描述+备注任一含送礼/钻/付费等信号即跳过，花钱不参与）
        if (ZLBTextPaid(text)) return NO;
        NSString *phrase = ZLBStr(ZLBGet(condition, @"content"));
        return phrase.length > 0 && phrase.length <= 500;
    }
    // type=1 粉丝团：条件里没有可信的「已是成员/已满足」证明字段，仅凭
    // 文案含粉丝团/灯牌就点参与，非成员时官方可能直接扣钻入团。无明确
    // 证明一律跳过（铁律：花钱福袋绝不参与）；面板文案否决只是兜底，
    // 不能替代成员证明。将来若接口出现明确成员状态字段再单独放行。
    if (type == 1) return NO;
    return NO; // 8 一钻入团及其它未知条件全部跳过
}

static BOOL ZLBLotteryEligible(id lottery) {
    if (!ZLBLotteryID(lottery)) return NO;
    id conditions = ZLBGet(lottery, @"conditionsArray");
    // 空条件不当免费：摘要未同步全时走完整条件同步等待，完整条件仍为空则拒绝（未知不参与）
    if (![conditions isKindOfClass:NSArray.class] || ![conditions count] ||
        [conditions count] > 32) return NO;
    for (id condition in conditions) if (!ZLBConditionFree(condition)) return NO;
    return YES;
}

// 口令条件（type=3）的口令原文；无口令返回 nil。
static NSString *ZLBLotteryPhrase(id lottery) {
    id conditions = ZLBGet(lottery, @"conditionsArray");
    if (![conditions isKindOfClass:NSArray.class]) return nil;
    for (id condition in conditions) {
        id rawType = ZLBGet(condition, @"type");
        if ([rawType isKindOfClass:NSNumber.class] && [rawType longLongValue] == 3) {
            NSString *phrase = ZLBStr(ZLBGet(condition, @"content"));
            if (phrase.length && phrase.length <= 500) return phrase;
        }
    }
    return nil;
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

// 面板文案否决：付费/加入粉丝团等花钱信号（关注/口令是免费条件，不否决）。
// 注意奖品文案可能含「钻石」总量，只否决「需…钻/支付/送礼」类参与成本信号。
static BOOL ZLBTextVeto(NSString *text) {
    if (!text.length) return NO;
    // 只否决花钱信号：关注/口令是免费条件放行；加入粉丝团要花钻，否决。
    if (ZLBContainsAny(text, @[@"付费", @"支付", @"送礼", @"赠送礼物", @"充值", @"购买",
                               @"加入粉丝团", @"加入主播粉丝团", @"续灯", @"升级灯牌",
                               @"开通", @"分享后参与", @"观看满", @"等级达到",
                               @"非免费", @"不免费", @"1钻", @"一钻"]))
        return YES;
    if ([text containsString:@"需"] &&
        ZLBContainsAny(text, @[@"钻", @"抖币", @"分享"]))
        return YES;
    return NO;
}

static NSSet<NSString *> *ZLBJoinLabels(void) {
    return [NSSet setWithArray:@[@"参与福袋", @"一键参与福袋", @"立即参与福袋", @"免费参与福袋",
                                @"参与", @"立即参与", @"一键参与", @"免费参与",
                                @"参与抽奖", @"立即参与抽奖", @"免费立即参与抽奖",
                                @"点击参与", @"点击参与福袋",
                                @"报名", @"立即报名", @"报名抽奖", @"报名福袋",
                                @"立即报名抽奖", @"立即报名福袋",
                                @"关注并参与", @"关注主播并参与", @"关注主播立即参与",
                                @"关注并参与福袋", @"发送评论并参与", @"评论并参与",
                                @"发送口令并参与"]];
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
        "var veto=['付费','支付','送礼','加入粉丝团','续灯','升级灯牌','开通','非免费','1钻'];"
        "for(var i=0;i<veto.length;i++)if(body.indexOf(veto[i])>=0)return 'veto';"
        "if(body.indexOf('需')>=0&&(body.indexOf('钻')>=0||body.indexOf('抖币')>=0))return 'veto';"
        "if(body.indexOf('已参与')>=0||body.indexOf('参与成功')>=0)return 'submitted';"
        "var labels=['参与福袋','一键参与福袋','立即参与福袋','免费参与福袋','参与','立即参与',"
        "'一键参与','免费参与','参与抽奖','立即参与抽奖','点击参与','报名','立即报名',"
        "'关注并参与','关注主播并参与','关注主播立即参与','关注并参与福袋','发送评论并参与'];"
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
static __weak UIViewController *ZLBHost;
static NSMutableOrderedSet<NSString *> *ZLBPhraseSent;
static NSMutableOrderedSet<NSString *> *ZLBHandled;   // 已尝试/已跳过的 lotteryId（插入序，淘汰最旧）
static NSMutableDictionary<NSString *, NSNumber *> *ZLBDetailAttempts;
static BOOL ZLBBusy;
static NSTimeInterval ZLBLastDrive;
static BOOL ZLBDriveTrailing; // 节流/busy 时已排了一次 trailing drive（合并防丢工作）

static void ZLBDrive(void);
static void ZLBInstall(void);
static void ZLBScheduleDrive(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ZLBInstall(); ZLBDrive(); });
}
static void ZLBMarkHandled(NSString *lotteryID) {
    if (!ZLBHandled) ZLBHandled = [NSMutableOrderedSet orderedSet];
    [ZLBHandled removeObject:lotteryID]; // 刷新为最新，避免当前场被淘汰后重复处理
    [ZLBHandled addObject:lotteryID];
    // 满了只淘汰最旧一半，绝不整表清空（否则已处理场次会重新参与）
    while (ZLBHandled.count > 256)
        [ZLBHandled removeObjectsInRange:NSMakeRange(0, ZLBHandled.count / 2)];
}
static BOOL ZLBAlreadyParticipated(void) {
    if (!ZLBCanCall(ZLBFragment, @"userHasParticipatedCurrentVote", "Bc", "")) return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(ZLBFragment,
            NSSelectorFromString(@"userHasParticipatedCurrentVote"));
    } @catch (__unused NSException *e) { return NO; }
}

#pragma mark - 口令发送（免费条件，借评论服务）

static id ZLBCommentService(NSString *roomID) {
    UIViewController *host = ZLBHost;
    Protocol *protocol = NSProtocolFromString(@"IESLiveCommentService");
    if (!host || !protocol) return nil;
    NSMutableArray *containers = [NSMutableArray array];
    for (id source in @[host, ZLBGet(host, @"roomConfig") ?: NSNull.null,
                        ZLBGet(host, @"containerContext") ?: NSNull.null]) {
        id di = ZLBGet(source, @"roomDI");
        if (di && ![containers containsObject:di]) [containers addObject:di];
    }
    id context = ZLBGet(host, @"attachingDIContext");
    Class managerClass = NSClassFromString(@"IESLiveDIManager");
    if (context && ZLBCanCall(managerClass, @"shared", "@", "")) {
        id manager = ((id (*)(id, SEL))objc_msgSend)(managerClass, NSSelectorFromString(@"shared"));
        if (ZLBCanCall(manager, @"aDIForContext:", "@", "@")) {
            id di = ((id (*)(id, SEL, id))objc_msgSend)(manager,
                        NSSelectorFromString(@"aDIForContext:"), context);
            if (di && ![containers containsObject:di]) [containers addObject:di];
        }
    }
    for (id di in containers) {
        id roomService = ZLBGet(di, @"roomService") ?: ZLBGet(di, @"getRoomService");
        if (roomID.length && ![roomID isEqualToString:ZLBRoomID(roomService)]) continue;
        for (NSString *sel in @[@"cacheObjectWithProtocol:", @"objectWithProtocol:"]) {
            if (!ZLBCanCall(di, sel, "@", "@")) continue;
            id service = ((id (*)(id, SEL, id))objc_msgSend)(di, NSSelectorFromString(sel), protocol);
            NSString *ownRoom = ZLBRoomID(ZLBGet(service, @"room"));
            if (service && (!ownRoom.length || !roomID.length || [ownRoom isEqualToString:roomID]))
                return service;
        }
    }
    return nil;
}

static void ZLBSendPhrase(NSString *phrase, NSString *roomID, void (^done)(BOOL ok)) {
    __block BOOL finished = NO;
    void (^finish)(BOOL) = ^(BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            finished = YES;
            done(ok);
        });
    };
    if (!phrase.length || phrase.length > 500) { finish(NO); return; }
    // 正在编辑评论时不抢草稿
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:ZLBHost.viewIfLoaded ?: NSNull.null];
    NSUInteger budget = 300;
    while (stack.count && budget--) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if (![v isKindOfClass:UIView.class]) continue;
        if (([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) &&
            v.isFirstResponder) { finish(NO); return; }
        [stack addObjectsFromArray:v.subviews];
    }
    id service = ZLBCommentService(roomID);
    NSString *selName = @"sendComment:enterSource:requestSource:trackParams:completion:";
    if (!ZLBCanCall(service, selName, "v", "@q@@@")) { finish(NO); return; }
    id injector = ZLBGet(service, @"injector");
    id store = ZLBGet(injector, @"store");
    for (id obj in @[service, injector ?: NSNull.null, store ?: NSNull.null])
        for (NSString *key in @[@"commentForbidden", @"isBanned", @"isForbidden",
                                @"disableComment", @"disableInputComment"])
            if ([ZLBGet(obj, key) boolValue]) { finish(NO); return; }
    NSString *draft = ZLBStr(ZLBGet(ZLBGet(injector, @"commentContext"), @"plainText"));
    if (draft.length && ![draft isEqualToString:phrase]) { finish(NO); return; }
    void (^callback)(BOOL) = ^(BOOL success) { finish(success); };
    @try {
        ((void (*)(id, SEL, id, long long, id, id, id))objc_msgSend)(service,
            NSSelectorFromString(selName), phrase, 42, @"lucky_bag",
            @{@"request_source": @"lucky_bag", @"request_page": @""}, callback);
    } @catch (__unused NSException *e) { finish(NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ finish(NO); });
}

// 打开官方面板后轮询扫描，唯一参与按钮且无付费否决文案才点击。
// 只认打开后新形成的 presented VC 为自己打开的面板（记录身份）：只扫描
// 它的子树，点击/dismiss/恢复 alpha 前都核对身份；官方面板若不形成新
// presented VC 就放弃点击，绝不退化扫描整房、绝不 dismiss 任意顶层 VC。
static void ZLBOpenPanelAndJoin(NSString *lotteryID, NSString *roomID) {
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
    __block __weak UIViewController *panelVC = nil; // 自己打开的面板身份（弱引用，面板没了即 nil）
    __block __weak UIView *panelRoot = nil;
    __block CGFloat panelAlpha = 1;
    __block BOOL panelAlphaSet = NO;
    __block void (^poll)(void);
    void (^finish)(NSString *) = ^(NSString *why) {
        if (finished) return;
        finished = YES;
        poll = nil; // 断开 poll 自引用
        NSLog(@"[DYKiller LiveAssist] 福袋 %@ %@", lotteryID, why);
        UIViewController *panel = panelVC;
        UIView *root = panelRoot;
        CGFloat alpha = panelAlpha;
        BOOL alphaSet = panelAlphaSet;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            // 只动自己打开的面板：先恢复 alpha；未被别的 VC 盖住才 dismiss 它本身，
            // 顶层是结果页/用户页面时绝不误关。
            if (panel && root && panel.viewIfLoaded == root && alphaSet) root.alpha = alpha;
            if (panel && panel.presentingViewController && ZLBTopVC() == panel)
                [panel dismissViewControllerAnimated:NO completion:nil];
            ZLBBusy = NO;
            ZLBScheduleDrive(); // busy 期间积压的场次 trailing 处理，不丢工作
        });
    };
    // 总超时看门狗：Web JS 回调永不回来/面板卡死也不能永久 busy。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!finished) finish(@"面板总超时，放弃");
    });
    poll = ^{
        if (finished) return;
        if (!DKPrefBool(@"DYKillerLiveLuckyBag") ||
            UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            finish(@"开关已关/切后台，放弃"); return;
        }
        // 点击前持续复核：仍是同一场、未参与
        id lottery = ZLBGet(ZLBStore, @"currentLottery");
        if (![ZLBLotteryID(lottery) isEqualToString:lotteryID]) {
            finish(@"已切换场次，放弃"); return;
        }
        if (ZLBAlreadyParticipated()) { finish(@"已参与"); return; }
        // 认领面板：打开后新出现、且确为 presented 的顶层 VC 才算自己打开的
        if (!panelVC) {
            UIViewController *top = ZLBTopVC();
            if (top && top != before && top.presentingViewController) {
                panelVC = top;
                panelRoot = top.viewIfLoaded;
                if (panelRoot) {
                    panelAlpha = panelRoot.alpha;
                    panelRoot.alpha = 0.02; // 压低自己打开的面板，不打扰当前画面
                    panelAlphaSet = YES;
                }
            }
        }
        if (panelVC && !panelRoot) { // 面板 view 晚加载时补认领根视图与 alpha
            panelRoot = panelVC.viewIfLoaded;
            if (panelRoot && !panelAlphaSet) {
                panelAlpha = panelRoot.alpha;
                panelRoot.alpha = 0.02;
                panelAlphaSet = YES;
            }
        }
        UIViewController *panel = panelVC;
        UIView *root = panelRoot;
        if (panel && panel.presentedViewController) {
            finish(@"面板被其他页面盖住，放弃"); return;
        }
        BOOL ready = panel && root && panel.viewIfLoaded == root && root.window &&
                     ZLBTopVC() == panel;
        if (ready) {
            BOOL veto = NO, submitted = NO;
            NSArray<ZLBTarget *> *targets = ZLBScanPanel(root, &veto, &submitted);
            if (submitted) { finish(@"面板显示已参与"); return; }
            if (veto) { finish(@"面板含付费文案，跳过（花钱不参与）"); return; }
            if (targets.count == 1) {
                // 点击前再核对面板身份仍是自己打开的那个
                if (panelVC != panel || ZLBTopVC() != panel || !root.window) {
                    finish(@"面板身份已变化，放弃"); return;
                }
                finish(ZLBActivate(targets.firstObject) ? @"已点击参与福袋" : @"点击投递失败");
                return;
            }
            if (targets.count > 1) { finish(@"参与目标不唯一，跳过"); return; }
            if (polls >= 10) {
                ZLBWebJoin(root, ^(NSString *state) {
                    if (finished) return;
                    polls++;
                    if ([state isEqualToString:@"clicked"]) finish(@"已点击参与福袋(Web)");
                    else if ([state isEqualToString:@"veto"]) finish(@"Web 面板含付费/条件，跳过");
                    else if ([state isEqualToString:@"submitted"]) finish(@"Web 面板显示已参与");
                    else if (polls >= 14) finish(@"面板未找到唯一参与目标，跳过");
                    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                                        dispatch_get_main_queue(), poll);
                });
                return;
            }
        }
        if (++polls > 14) {
            finish(panel ? @"面板超时未就绪，跳过"
                         : @"官方面板未形成新 presented VC，放弃（不扫整房）");
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), poll);
    };
    (void)roomID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), poll);
}

// 有口令先自动发送口令（每场只发一次），再打开面板参与；发送失败也开面板
// （面板「发送评论并参与」按钮可能由官方完成）。
static void ZLBOpenAndJoin(NSString *lotteryID, NSString *roomID, NSString *phrase) {
    if (!phrase.length) { ZLBOpenPanelAndJoin(lotteryID, roomID); return; }
    if (!ZLBPhraseSent) ZLBPhraseSent = [NSMutableOrderedSet orderedSet];
    if ([ZLBPhraseSent containsObject:lotteryID]) {
        ZLBOpenPanelAndJoin(lotteryID, roomID);
        return;
    }
    [ZLBPhraseSent addObject:lotteryID];
    while (ZLBPhraseSent.count > 256)
        [ZLBPhraseSent removeObjectsInRange:NSMakeRange(0, ZLBPhraseSent.count / 2)];
    ZLBBusy = YES;
    ZLBSendPhrase(phrase, roomID, ^(BOOL ok) {
        ZLBBusy = NO;
        NSLog(@"[DYKiller LiveAssist] 福袋 %@ 口令发送%@", lotteryID, ok ? @"成功" : @"未确认");
        if (!DKPrefBool(@"DYKillerLiveLuckyBag")) return;
        id current = ZLBGet(ZLBStore, @"currentLottery");
        if (![ZLBLotteryID(current) isEqualToString:lotteryID]) { ZLBScheduleDrive(); return; }
        ZLBOpenPanelAndJoin(lotteryID, roomID);
    });
}

// 用原生接口同步完整条件后再决定；接口不可用时才退回 store 摘要判定
static void ZLBVerifyThenJoin(id lottery, NSString *lotteryID, NSString *roomID, BOOL summaryEligible) {
    id api = ZLBGet(ZLBStore, @"lotteryApi");
    NSString *selName = @"getLotteryInfoWithRoomID:queryFrom:retry:completion:";
    if (!roomID.length || !ZLBCanCall(api, selName, "v", "@qq@")) {
        // 无完整条件接口时只信已合格的摘要；摘要不合格直接跳过，不打开面板猜
        ZLBMarkHandled(lotteryID);
        if (summaryEligible) ZLBOpenAndJoin(lotteryID, roomID, ZLBLotteryPhrase(lottery));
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
            // 身份必须齐全且与当前场次/房间一致：id 或 room 缺失视为不匹配，
            // 绝不把别场/别房的完整条件当成本场的放行依据。
            BOOL matched = !error && info &&
                [infoID isEqualToString:lotteryID] &&
                [infoRoom isEqualToString:roomID];
            if (!matched) {
                NSLog(@"[DYKiller LiveAssist] 福袋 %@ 完整条件身份缺失/不一致（infoId=%@ infoRoom=%@），不采信",
                      lotteryID, infoID ?: @"(缺失)", infoRoom ?: @"(缺失)");
                ZLBScheduleDrive(); return; // 同步失败稍后重试（有次数上限）
            }
            if (!ZLBLotteryEligible(info)) {
                ZLBMarkHandled(lotteryID);
                NSLog(@"[DYKiller LiveAssist] 福袋 %@ 完整条件含付费/附加条件，跳过", lotteryID);
                return;
            }
            // store 当前仍是同一场才打开（完整条件已复核，面板文案再兜底）
            id current = ZLBGet(ZLBStore, @"currentLottery");
            if (![ZLBLotteryID(current) isEqualToString:lotteryID]) { ZLBScheduleDrive(); return; }
            ZLBMarkHandled(lotteryID);
            ZLBOpenAndJoin(lotteryID, roomID, ZLBLotteryPhrase(info) ?: ZLBLotteryPhrase(lottery));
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
    if (!DKPrefBool(@"DYKillerLiveLuckyBag")) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (ZLBBusy || now - ZLBLastDrive < 1.0) {
        // 节流/busy 不丢工作：合并排一次 trailing drive，忙完/间隔到再处理。
        if (!ZLBDriveTrailing) {
            ZLBDriveTrailing = YES;
            NSTimeInterval delay = ZLBBusy ? 1.0 : MAX(0.05, 1.0 - (now - ZLBLastDrive));
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                ZLBDriveTrailing = NO;
                ZLBDrive();
            });
        }
        return;
    }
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
        // 完整条件含粉丝团（无成员证明）/付费/未知条件则在回调里跳过；
        // 无条件/关注/口令在回调里照常放行。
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
    if ([self isKindOfClass:UIViewController.class]) ZLBHost = self;
    ZLBScheduleDrive();
}
static void ZLBHookDidClose(id self, SEL cmd, id room, long long type) {
    ((void (*)(id, SEL, id, long long))ZLBOrigDidClose)(self, cmd, room, type);
}

static void ZLBInstall(void) {
    // 带签名校验安装（编码按各 hook 函数现有假设写：对象参 @、BOOL 参 B、
    // long long 参 q）；类未加载静默等重试，签名不符记日志跳过、不回落类方法。
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"setStore:"),
                         (IMP)ZLBHookSetStore, &ZLBOrigSetStore, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"componentMount"),
                         (IMP)ZLBHookMount, &ZLBOrigMount, "v@:");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"receivedLotteryStart"),
                         (IMP)ZLBHookStart, &ZLBOrigStart, "v@:");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"userParticipateStateChange"),
                         (IMP)ZLBHookParticipateChange, &ZLBOrigParticipateChange, "v@:");
    DKLAHookCheckedNamed(@"IESLiveLotteryFragment", NSSelectorFromString(@"receivedLotteryEndForResult:"),
                         (IMP)ZLBHookEnd, &ZLBOrigEnd, "v@:q");
    DKLAHookCheckedNamed(@"IESLiveLotteryStore", NSSelectorFromString(@"setCurrentLottery:"),
                         (IMP)ZLBHookSetCurrent, &ZLBOrigSetCurrent, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", @selector(viewDidAppear:),
                         (IMP)ZLBHookViewDidAppear, &ZLBOrigViewDidAppear, "v@:B");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"didCloseRoom:closeType:"),
                         (IMP)ZLBHookDidClose, &ZLBOrigDidClose, "v@:@q");
}

__attribute__((constructor)) static void DKLuckyBagInit(void) {
    for (NSNumber *delay in @[@0.5, @2, @5])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                       (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ ZLBInstall(); });
    // 类懒加载时靠新 bundle 加载/App 回前台幂等补装（不止 constructor 后 5 秒）；
    // 回前台顺带 drive 一次，补上后台期间积压的场次。
    DKLARetryInstallOnLoad(^{ ZLBInstall(); });
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                    object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        ZLBScheduleDrive();
    }];
}
