// DKRedEnvelope.m — 红包助手（基线抖音 41.7.0）
// 版本日期: 2026-12-28 20:21:22
// 接口（类名/字段/官方打开方式）借鉴社区同类开源插件（MIT），本文件代码为独立重写。
// 策略：开关 DYKillerLiveRedEnvelope 默认关；只抢「明确免费 + 无条件」的普通红包。
// 付费（含 1 钻/人气票）、粉丝团、关注、任务、口令、非普通红包（惊喜礼物/券）一律跳过。
// 执行借官方红包面板完成：打开面板 -> 复核文案无付费/条件 -> 唯一「抢」目标才点击，不自发抢包请求。
#import "DKLiveAssistCore.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
// 不直接引用 WKWebView 符号（Makefile 未链接 WebKit），运行时按类名识别
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

#pragma mark - 基础工具（本文件自包含，不依赖 DKLiveAssistCore 之外的约定）

static id ZREGet(id obj, NSString *key) {
    if (!obj || obj == NSNull.null || !key.length) return nil;
    @try {
        id v = [obj isKindOfClass:NSDictionary.class] ? [obj objectForKey:key] : [obj valueForKey:key];
        return v == NSNull.null ? nil : v;
    } @catch (__unused NSException *e) { return nil; }
}
static NSString *ZREStr(id v) {
    if ([v isKindOfClass:NSAttributedString.class]) v = [(NSAttributedString *)v string];
    if ([v isKindOfClass:NSNumber.class]) v = [(NSNumber *)v stringValue];
    return [v isKindOfClass:NSString.class] ? v : nil;
}
static NSString *ZRECompact(id v) { // 去空白，便于文案比对
    NSString *s = ZREStr(v);
    if (!s) return @"";
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            componentsJoinedByString:@""];
}
static NSNumber *ZRENum(id obj, NSString *key) {
    id v = ZREGet(obj, key);
    return [v isKindOfClass:NSNumber.class] ? v : nil;
}
static BOOL ZREContainsAny(NSString *text, NSArray<NSString *> *words) {
    for (NSString *w in words) if ([text containsString:w]) return YES;
    return NO;
}
static BOOL ZRECanCall(id obj, NSString *selName, const char *ret, const char *args) {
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
static UIViewController *ZRETopVC(void) {
    UIWindow *win = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) if (w.isKeyWindow) win = w;
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - 红包模型判定

static NSString *ZREBoxID(id model) {
    NSString *a = ZREStr(ZREGet(model, @"boxIdStr"));
    NSString *b = ZREStr(ZREGet(model, @"boxId"));
    if (a.length && b.length && ![a isEqualToString:b]) return nil; // 两路 ID 不一致不采信
    NSString *box = a.length ? a : b;
    return (box.length && box.length <= 96 && ![box isEqualToString:@"0"]) ? box : nil;
}

// 文案是否带付费/条件信号（命中即否决）
static BOOL ZRETextVeto(NSString *compact) {
    if (!compact.length) return NO;
    // 付费信号否决（花钱不参与）；「免费参与/免费领取」不含下列词，不误伤
    if (ZREContainsAny(compact, @[@"付费", @"付费参与", @"支付", @"充值", @"送礼", @"送出",
                                  @"小心心", @"人气票", @"1钻", @"一钻", @"钻石", @"抖币",
                                  @"打赏", @"赠送", @"消耗", @"扣除", @"购买", @"花费", @"开通",
                                  @"粉丝团", @"灯牌", @"关注后", @"需关注", @"任务", @"口令",
                                  @"分享后", @"评论后", @"观看满", @"邀请", @"等级", @"门槛",
                                  @"非免费", @"不免费"]))
        return YES;
    if ([compact containsString:@"需"] &&
        ZREContainsAny(compact, @[@"钻", @"抖币", @"人气票", @"条件", @"登录", @"验证"]))
        return YES;
    return NO;
}

// 模型层资格：普通红包 + rushCondition 明确为 0 + 未抢/未超时/未消费 + 文案无否决信号。
// 「免费」证明留到官方面板复核（面板文案/按钮），模型层只做否决，不单独放行。
static BOOL ZREModelEligible(id model) {
    if (!ZREBoxID(model)) return NO;
    id info = ZREGet(model, @"info");
    if (!info) return NO;
    for (NSString *key in @[@"isSurpriseGift", @"isCaijingVoucher"]) {
        NSNumber *flag = ZRENum(info, key);
        if (!flag || flag.boolValue) return NO; // 未知或非普通红包都跳过
    }
    if (ZREGet(info, @"giftGuide") ||
        ZRECompact(ZREGet(info, @"giftName")).length ||
        ZRECompact(ZREGet(info, @"voucherName")).length) return NO;
    for (NSString *key in @[@"isGrabed", @"isTimeOut", @"isConsumed"]) {
        NSNumber *flag = ZRENum(info, key);
        if (flag && flag.boolValue) return NO;
    }
    NSNumber *condition = ZRENum(model, @"rushCondition");
    if (!condition || condition.doubleValue != 0) return NO; // 有抢条件/未知一律跳过
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (id obj in @[model, info, ZREGet(model, @"meta") ?: NSNull.null])
        for (NSString *key in @[@"title", @"text", @"titleDesc", @"beforeUnpackDesc"]) {
            NSString *t = ZRECompact(ZREGet(obj, key));
            if (t.length) [texts addObject:t];
        }
    id descs = ZREGet(model, @"descriptionListArray");
    if (descs && ![descs isKindOfClass:NSArray.class]) return NO;
    if ([descs isKindOfClass:NSArray.class]) {
        if ([descs count] > 64) return NO;
        for (id d in descs) {
            NSString *t = ZRECompact([d isKindOfClass:NSString.class] ? d : ZREGet(d, @"text"));
            if (t.length) [texts addObject:t];
        }
    }
    for (NSString *t in texts) if (ZRETextVeto(t)) return NO;
    return YES;
}

// 剩余秒数（sendTime + delayTime - serverTimeStamp）；未知返回 NAN
static double ZRERemaining(id model) {
    NSNumber *sent = ZRENum(model, @"sendTime");
    NSNumber *delay = ZRENum(model, @"delayTime");
    NSNumber *now = ZRENum(model, @"serverTimeStamp");
    if (!sent || !delay || !now || sent.longLongValue <= 0 ||
        delay.longLongValue <= 0 || now.longLongValue <= 0) return NAN;
    double remain = delay.doubleValue - (now.doubleValue - sent.doubleValue) / 1000.0;
    return (remain >= 0 && remain <= 86400) ? remain : (remain < 0 ? 0 : NAN);
}

#pragma mark - 官方面板扫描（原生控件 / Lynx 节点 / Web 页）

@interface ZRETarget : NSObject
@property(nonatomic, strong) UIControl *control;
@property(nonatomic, strong) id lynxUI;
@property(nonatomic, copy) NSString *eventName;
@property(nonatomic) UIControlEvents controlEvent;
@end
@implementation ZRETarget
@end

static NSString *ZREViewText(UIView *view) {
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)view;
        return ZRECompact(b.currentTitle ?: b.currentAttributedTitle.string ?: b.accessibilityLabel);
    }
    if ([view isKindOfClass:UILabel.class]) return ZRECompact([(UILabel *)view text]);
    if (view.accessibilityLabel.length) return ZRECompact(view.accessibilityLabel);
    id renderer = ZREGet(view, @"textRenderer");
    return ZRECompact(ZREGet(renderer, @"attrStr") ?: ZREGet(renderer, @"textStorage"));
}
static NSString *ZRELynxText(id ui) {
    NSString *t = ZRECompact(ZREGet(ui, @"accessibilityText"));
    if (!t.length) t = ZRECompact(ZREGet(ui, @"lynxAccessibilityLabel"));
    if (!t.length) {
        id renderer = ZREGet(ui, @"renderer");
        t = ZRECompact(ZREGet(renderer, @"attrStr") ?: ZREGet(renderer, @"textStorage"));
    }
    if (!t.length) {
        id view = ZREGet(ui, @"view");
        if ([view isKindOfClass:UIView.class]) t = ZREViewText(view);
    }
    return t;
}
static NSString *ZRELynxEvent(id ui) {
    id events = ZREGet(ui, @"eventSet");
    if (![events isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *name in @[@"tap", @"click"]) if ([events objectForKey:name]) return name;
    return nil;
}
static BOOL ZRELynxEnabled(id ui) {
    id props = ZREGet(ui, @"lynxProps");
    if ([props isKindOfClass:NSDictionary.class])
        for (NSString *key in @[@"disabled", @"aria-disabled", @"ariaDisabled"]) {
            id v = [props objectForKey:key];
            if ([v isKindOfClass:NSNumber.class] && [v boolValue]) return NO;
            if ([v isKindOfClass:NSString.class] &&
                [@[@"true", @"1", @"disabled"] containsObject:[v lowercaseString]]) return NO;
        }
    if ([ZREStr(ZREGet(ui, @"lynxAccessibilityStatus")) isEqualToString:@"disabled"]) return NO;
    id view = ZREGet(ui, @"view");
    return ![view isKindOfClass:UIControl.class] || [(UIControl *)view isEnabled];
}
static BOOL ZREVisible(UIView *view, UIView *root) {
    if (!view || !view.window || CGRectIsEmpty(view.bounds)) return NO;
    for (UIView *p = view; p; p = p.superview) {
        if (p.hidden) return NO;
        if (p == root) break;
        if (p.alpha < 0.01) return NO; // root 本身允许被我们压到近透明
    }
    return YES;
}

static NSSet<NSString *> *ZREClaimLabels(void) {
    return [NSSet setWithArray:@[@"抢", @"抢红包", @"立即抢", @"领取", @"立即领取",
                                @"领取红包", @"免费领取", @"免费无条件领取"]];
}

// 扫描面板：收集唯一抢目标；veto=出现付费/条件文案；freeProof=出现明确免费文案；
// submitted=已抢/已结束。任一扫描超预算返回 nil（不猜）。
static NSArray<ZRETarget *> *ZREScanPanel(UIView *root, BOOL *veto, BOOL *freeProof, BOOL *submitted) {
    *veto = NO; *freeProof = NO; *submitted = NO;
    NSMutableArray<ZRETarget *> *targets = [NSMutableArray array];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSMutableArray<UIView *> *lynxViews = [NSMutableArray array];
    Class lynxClass = NSClassFromString(@"LynxView");
    NSUInteger budget = 800;
    void (^noteText)(NSString *) = ^(NSString *text) {
        if (!text.length) return;
        if (ZRETextVeto(text)) *veto = YES;
        if (ZREContainsAny(text, @[@"免费领取", @"免费无条件", @"免费红包", @"无需条件", @"无条件领取"]))
            *freeProof = YES;
        if (ZREContainsAny(text, @[@"已抢到", @"已领取", @"已参与", @"红包已抢完", @"已结束", @"来晚了"]))
            *submitted = YES;
    };
    while (stack.count) {
        if (!budget--) return nil;
        UIView *view = stack.lastObject; [stack removeLastObject];
        if (!ZREVisible(view, root)) continue;
        Class webClass = NSClassFromString(@"WKWebView");
        if (webClass && [view isKindOfClass:webClass]) continue; // Web 页单独走 JS
        if (lynxClass && [view isKindOfClass:lynxClass]) { [lynxViews addObject:view]; continue; }
        [stack addObjectsFromArray:view.subviews];
        NSString *text = ZREViewText(view);
        noteText(text);
        if (![ZREClaimLabels() containsObject:text]) continue;
        if ([text containsString:@"免费"]) *freeProof = YES;
        for (UIView *a = view; a && a != root; a = a.superview) {
            if (![a isKindOfClass:UIControl.class]) continue;
            UIControl *control = (UIControl *)a;
            UIControlEvents events = control.allControlEvents;
            UIControlEvents action = (events & UIControlEventTouchUpInside) ? UIControlEventTouchUpInside
                : (events & UIControlEventPrimaryActionTriggered) ? UIControlEventPrimaryActionTriggered : 0;
            if (!action || [seen containsObject:control]) break;
            if (!control.enabled || !control.userInteractionEnabled) break;
            [seen addObject:control];
            ZRETarget *t = [ZRETarget new];
            t.control = control; t.controlEvent = action;
            [targets addObject:t];
            break;
        }
    }
    for (UIView *lynx in lynxViews) {
        id owner = ZREGet(ZREGet(lynx, @"templateRender"), @"uiOwner");
        id rootUI = ZREGet(owner, @"rootUI") ?:
            ZREGet(ZREGet(ZREGet(lynx, @"rendererContext"), @"uiContext"), @"rootUI");
        if (!rootUI) return nil;
        NSMutableArray *pending = [NSMutableArray arrayWithObject:rootUI];
        NSUInteger lynxBudget = 1000;
        while (pending.count) {
            if (!lynxBudget--) return nil;
            id ui = pending.lastObject; [pending removeLastObject];
            id children = ZREGet(ui, @"children");
            if ([children isKindOfClass:NSArray.class]) [pending addObjectsFromArray:children];
            NSString *text = ZRELynxText(ui);
            noteText(text);
            if (![ZREClaimLabels() containsObject:text]) continue;
            if ([text containsString:@"免费"]) *freeProof = YES;
            id candidate = ui;
            for (NSUInteger depth = 0; candidate && candidate != rootUI && depth < 5;
                 depth++, candidate = ZREGet(candidate, @"parent")) {
                NSString *event = ZRELynxEvent(candidate);
                if (!event.length) continue;
                UIView *view = ZREGet(candidate, @"view");
                if (!ZREVisible(view, root) || [seen containsObject:candidate]) break;
                if (!ZRELynxEnabled(candidate)) break;
                [seen addObject:candidate];
                ZRETarget *t = [ZRETarget new];
                t.lynxUI = candidate; t.eventName = event;
                [targets addObject:t];
                break;
            }
        }
    }
    return targets;
}

@protocol ZRETouchInit <NSObject>
- (instancetype)initWithName:(NSString *)name targetTag:(long long)tag;
@end

static BOOL ZREActivate(ZRETarget *target) {
    if (target.control) {
        if (!target.control.enabled || !target.control.userInteractionEnabled) return NO;
        [target.control sendActionsForControlEvents:target.controlEvent];
        return YES;
    }
    id ui = target.lynxUI;
    id context = ZREGet(ui, @"context");
    id emitter = ZREGet(context, @"eventEmitter") ?:
        ZREGet(ZREGet(context, @"eventHandler"), @"eventEmitter");
    Class eventClass = NSClassFromString(@"LynxTouchEvent");
    if (!eventClass || !ZRELynxEnabled(ui) ||
        ![ZRELynxEvent(ui) isEqualToString:target.eventName] ||
        !ZRECanCall(ui, @"signature", "qQ", "") ||
        !ZRECanCall(emitter, @"dispatchTouchEvent:", "Bc", "@")) return NO;
    long long tag = ((long long (*)(id, SEL))objc_msgSend)(ui, NSSelectorFromString(@"signature"));
    id event = [(id<ZRETouchInit>)[eventClass alloc] initWithName:target.eventName targetTag:tag];
    if (!event) return NO;
    @try {
        [event setValue:ui forKey:@"eventTarget"];
        [event setValue:@(NSDate.date.timeIntervalSince1970 * 1000) forKey:@"timestamp"];
    } @catch (__unused NSException *e) {}
    ((BOOL (*)(id, SEL, id))objc_msgSend)(emitter, NSSelectorFromString(@"dispatchTouchEvent:"), event);
    return YES;
}

// Web 面板：JS 内做同样的文案否决 + 唯一按钮点击，返回状态字符串
static void ZREWebClaim(UIView *root, void (^done)(NSString *state)) {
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
        "var veto=['付费','付费参与','支付','充值','送礼','送出','小心心','人气票','1钻','一钻',"
        "'钻石','抖币','打赏','赠送','消耗','扣除','购买','花费','开通','粉丝团','灯牌',"
        "'需关注','关注后','任务','口令','分享后','评论后','观看满','邀请','等级','门槛','非免费','不免费'];"
        "for(var i=0;i<veto.length;i++)if(body.indexOf(veto[i])>=0)return 'veto';"
        "if(body.indexOf('需')>=0&&(body.indexOf('钻')>=0||body.indexOf('抖币')>=0))return 'veto';"
        "if(body.indexOf('已领取')>=0||body.indexOf('已抢到')>=0||body.indexOf('已抢完')>=0)return 'submitted';"
        "var free=body.indexOf('免费')>=0||body.indexOf('无需条件')>=0;"
        "var labels=['抢','抢红包','立即抢','领取','立即领取','领取红包','免费领取','免费无条件领取'];"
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
        "if(!free)return 'nofree';"
        "uniq[0].click();return 'clicked';})()";
    if (!ZRECanCall(web, @"evaluateJavaScript:completionHandler:", "v", "@@")) {
        done(@"error"); return;
    }
    ((void (*)(id, SEL, id, id))objc_msgSend)(web,
        NSSelectorFromString(@"evaluateJavaScript:completionHandler:"), js,
        ^(id result, NSError *error) {
            done([result isKindOfClass:NSString.class] ? result : @"error");
        });
}

#pragma mark - 状态与驱动

static __weak id ZREStore, ZREFragment, ZREManager;
static NSArray *ZREQueue;
static NSMutableOrderedSet<NSString *> *ZREHandled; // 本会话已尝试/已跳过的 boxId（插入序，淘汰最旧），防重复点击
static BOOL ZREBusy;
static NSTimeInterval ZRELastDrive;
static BOOL ZREDriveTrailing; // 节流/busy 时已排了一次 trailing drive（合并防丢工作）

static void ZREDrive(void);
static void ZREInstall(void);
static void ZREScheduleDrive(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ZREInstall(); ZREDrive(); });
}

static void ZREMarkHandled(NSString *box) {
    if (!ZREHandled) ZREHandled = [NSMutableOrderedSet orderedSet];
    [ZREHandled removeObject:box]; // 刷新为最新，避免当前红包被淘汰后重复点击
    [ZREHandled addObject:box];
    // 满了只淘汰最旧一半，绝不整表清空（否则已抢/已跳过的红包会重新处理）
    while (ZREHandled.count > 256)
        [ZREHandled removeObjectsInRange:NSMakeRange(0, ZREHandled.count / 2)];
}

// 打开官方面板后轮询扫描；点击/否决/超时后收起我们打开的面板。
// 只认打开后新形成的 presented VC 为自己打开的面板（记录身份）：只扫描
// 它的子树，点击/dismiss/恢复 alpha 前都核对身份；官方面板若不形成新
// presented VC 就放弃点击，绝不退化扫描整房、绝不 dismiss 任意顶层 VC。
static void ZREOpenAndClaim(id model, NSString *box) {
    ZREBusy = YES;
    UIViewController *before = ZRETopVC();
    BOOL opened = NO;
    @try {
        if (ZRECanCall(ZREFragment, @"showRedEnvelopeViewWith:", "v", "@")) {
            ((void (*)(id, SEL, id))objc_msgSend)(ZREFragment,
                NSSelectorFromString(@"showRedEnvelopeViewWith:"), model);
            opened = YES;
        } else if (ZRECanCall(ZREManager, @"openGrabLuckyBoxView", "v", "")) {
            ((void (*)(id, SEL))objc_msgSend)(ZREManager,
                NSSelectorFromString(@"openGrabLuckyBoxView"));
            opened = YES;
        }
    } @catch (__unused NSException *e) { opened = NO; }
    if (!opened) { ZREBusy = NO; NSLog(@"[DYKiller LiveAssist] 红包 %@ 官方面板入口不可用，跳过", box); return; }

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
        NSLog(@"[DYKiller LiveAssist] 红包 %@ %@", box, why);
        UIViewController *panel = panelVC;
        UIView *root = panelRoot;
        CGFloat alpha = panelAlpha;
        BOOL alphaSet = panelAlphaSet;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            // 只动自己打开的面板：先恢复 alpha；未被别的 VC 盖住才 dismiss 它本身，
            // 顶层是结果页/用户页面时绝不误关。
            if (panel && root && panel.viewIfLoaded == root && alphaSet) root.alpha = alpha;
            if (panel && panel.presentingViewController && ZRETopVC() == panel)
                [panel dismissViewControllerAnimated:NO completion:nil];
            ZREBusy = NO;
            ZREScheduleDrive(); // busy 期间积压的红包 trailing 处理，不丢工作
        });
    };
    // 总超时看门狗：Web JS 回调永不回来/面板卡死也不能永久 busy。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!finished) finish(@"面板总超时，放弃");
    });
    poll = ^{
        if (finished) return;
        if (!DKPrefBool(@"DYKillerLiveRedEnvelope") ||
            UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            finish(@"开关已关/切后台，放弃"); return;
        }
        // 认领面板：打开后新出现、且确为 presented 的顶层 VC 才算自己打开的
        if (!panelVC) {
            UIViewController *top = ZRETopVC();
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
                     ZRETopVC() == panel;
        if (ready) {
            BOOL veto = NO, freeProof = NO, submitted = NO;
            NSArray<ZRETarget *> *targets = ZREScanPanel(root, &veto, &freeProof, &submitted);
            if (submitted) { finish(@"面板显示已抢/已结束"); return; }
            if (veto) { finish(@"面板含付费/条件文案，跳过"); return; }
            if (targets.count == 1) {
                if (!freeProof) { finish(@"面板未明确免费，跳过"); return; }
                // 点击前二次复核：面板身份未变、模型仍在队列且仍合格
                if (panelVC != panel || ZRETopVC() != panel || !root.window) {
                    finish(@"面板身份已变化，放弃"); return;
                }
                BOOL stillThere = NO;
                for (id m in ZREQueue)
                    if ([ZREBoxID(m) isEqualToString:box] && ZREModelEligible(m)) stillThere = YES;
                if (!stillThere) { finish(@"点击前复核不通过，放弃"); return; }
                finish(ZREActivate(targets.firstObject) ? @"已点击抢红包" : @"点击投递失败");
                return;
            }
            if (targets.count > 1) { finish(@"抢目标不唯一，跳过"); return; }
            // 原生/Lynx 无目标时试 Web 面板（只在最后几轮，避免重复 JS 点击）
            if (polls >= 10) {
                ZREWebClaim(root, ^(NSString *state) {
                    if (finished) return;
                    polls++;
                    if ([state isEqualToString:@"clicked"]) finish(@"已点击抢红包(Web)");
                    else if ([state isEqualToString:@"veto"]) finish(@"Web 面板含付费/条件，跳过");
                    else if ([state isEqualToString:@"submitted"]) finish(@"Web 面板显示已抢/已结束");
                    else if (polls >= 14) finish(@"面板未找到唯一免费抢目标，跳过");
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
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), poll);
}

static void ZREDrive(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ ZREDrive(); }); return;
    }
    if (!DKPrefBool(@"DYKillerLiveRedEnvelope")) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (ZREBusy || now - ZRELastDrive < 1.0) {
        // 节流/busy 不丢工作：合并排一次 trailing drive，忙完/间隔到再处理。
        if (!ZREDriveTrailing) {
            ZREDriveTrailing = YES;
            NSTimeInterval delay = ZREBusy ? 1.0 : MAX(0.05, 1.0 - (now - ZRELastDrive));
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                ZREDriveTrailing = NO;
                ZREDrive();
            });
        }
        return;
    }
    ZRELastDrive = now;
    for (id model in ZREQueue) {
        NSString *box = ZREBoxID(model);
        if (!box || [ZREHandled containsObject:box]) continue;
        double remain = ZRERemaining(model);
        if (!isnan(remain) && remain <= 1) { ZREMarkHandled(box); continue; } // 快结束不抢
        if (!ZREModelEligible(model)) continue; // 条件可能后续同步，不永久拉黑
        ZREMarkHandled(box); // 先记账再打开，任何失败都不重复点同一红包
        ZREOpenAndClaim(model, box);
        return;
    }
}

#pragma mark - Hooks（只观察/捕获，不改抖音行为）

static IMP ZREOrigSetQueue, ZREOrigSetResult, ZREOrigSetStore, ZREOrigShow,
           ZREOrigManagerRoom, ZREOrigManagerOpen, ZREOrigViewDidAppear, ZREOrigDidClose;

static void ZREHookSetQueue(id self, SEL cmd, id queue) {
    ((void (*)(id, SEL, id))ZREOrigSetQueue)(self, cmd, queue);
    ZREStore = self;
    ZREQueue = [queue isKindOfClass:NSArray.class] ? [queue copy] : nil;
    if (ZREQueue.count) ZREScheduleDrive();
}
static void ZREHookSetResult(id self, SEL cmd, id results) {
    ((void (*)(id, SEL, id))ZREOrigSetResult)(self, cmd, results);
    ZREStore = self;
    if ([results isKindOfClass:NSArray.class])
        for (id r in results) {
            NSString *box = ZREBoxID(r);
            NSNumber *ok = ZRENum(r, @"succeed");
            if (box && ok) NSLog(@"[DYKiller LiveAssist] 红包 %@ 结果 succeed=%@", box, ok);
        }
}
static void ZREHookSetStore(id self, SEL cmd, id store) {
    ((void (*)(id, SEL, id))ZREOrigSetStore)(self, cmd, store);
    ZREFragment = self;
    if (store) ZREStore = store;
    id queue = ZREGet(store, @"redEnvelopeQueue");
    if ([queue isKindOfClass:NSArray.class]) ZREQueue = [queue copy];
    ZREScheduleDrive();
}
static void ZREHookShow(id self, SEL cmd, id model) {
    ZREFragment = self;
    NSString *box = ZREBoxID(model);
    if (box && !ZREBusy) ZREMarkHandled(box); // 用户手动打开的红包不再自动抢
    ((void (*)(id, SEL, id))ZREOrigShow)(self, cmd, model);
}
static void ZREHookManagerRoom(id self, SEL cmd, id room) {
    ((void (*)(id, SEL, id))ZREOrigManagerRoom)(self, cmd, room);
    ZREManager = self;
    ZREScheduleDrive();
}
static void ZREHookManagerOpen(id self, SEL cmd) {
    ZREManager = self;
    ((void (*)(id, SEL))ZREOrigManagerOpen)(self, cmd);
}
static void ZREHookViewDidAppear(id self, SEL cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))ZREOrigViewDidAppear)(self, cmd, animated);
    ZREScheduleDrive();
}
static void ZREHookDidClose(id self, SEL cmd, id room, long long type) {
    ZREQueue = nil; // 离房清空队列，避免串房
    ((void (*)(id, SEL, id, long long))ZREOrigDidClose)(self, cmd, room, type);
}

static void ZREInstall(void) {
    // 带签名校验安装（编码按各 hook 函数现有假设写：对象参 @、BOOL 参 B、
    // long long 参 q）；类未加载静默等重试，签名不符记日志跳过、不回落类方法。
    DKLAHookCheckedNamed(@"HTSRedEnvelopeStore", NSSelectorFromString(@"setRedEnvelopeQueue:"),
                         (IMP)ZREHookSetQueue, &ZREOrigSetQueue, "v@:@");
    DKLAHookCheckedNamed(@"HTSRedEnvelopeStore", NSSelectorFromString(@"setResultArray:"),
                         (IMP)ZREHookSetResult, &ZREOrigSetResult, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveRedEnvelopeFragment", NSSelectorFromString(@"setStore:"),
                         (IMP)ZREHookSetStore, &ZREOrigSetStore, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveRedEnvelopeFragment", NSSelectorFromString(@"showRedEnvelopeViewWith:"),
                         (IMP)ZREHookShow, &ZREOrigShow, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveLuckyBoxServiceManager", NSSelectorFromString(@"setRoomModel:"),
                         (IMP)ZREHookManagerRoom, &ZREOrigManagerRoom, "v@:@");
    DKLAHookCheckedNamed(@"IESLiveLuckyBoxServiceManager", NSSelectorFromString(@"openGrabLuckyBoxView"),
                         (IMP)ZREHookManagerOpen, &ZREOrigManagerOpen, "v@:");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", @selector(viewDidAppear:),
                         (IMP)ZREHookViewDidAppear, &ZREOrigViewDidAppear, "v@:B");
    DKLAHookCheckedNamed(@"IESLiveAudienceViewController", NSSelectorFromString(@"didCloseRoom:closeType:"),
                         (IMP)ZREHookDidClose, &ZREOrigDidClose, "v@:@q");
}

__attribute__((constructor)) static void DKRedEnvelopeInit(void) {
    // 类可能尚未加载，分几次补装；hook 内查开关，关掉即停（不卸载）
    for (NSNumber *delay in @[@0.5, @2, @5])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                       (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ ZREInstall(); });
    // 类懒加载时靠新 bundle 加载/App 回前台幂等补装（不止 constructor 后 5 秒）；
    // 回前台顺带 drive 一次，补上后台期间积压的红包。
    DKLARetryInstallOnLoad(^{ ZREInstall(); });
    [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification"
                                                    object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        ZREScheduleDrive();
    }];
}
