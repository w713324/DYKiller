// DKEnhanceSettings.xm — 功能增强新增项设置注册：私信 / 个人主页 / 直播。
// 版本日期: 2026-12-28 18:15:00

#import "DKKeys.h"
#import "DKSettings.h"

%ctor {
    NSArray<NSArray<NSString *> *> *items = @[
        @[ DKKeyChatRecall, @"消息防撤回",
           @"对方撤回消息后仍显示原文。开启后开始快照收到的消息原文并存在本机，媒体靠原文里的地址由抖音渲染；开启前已撤回的消息无法恢复。" ],
        @[ DKKeyChatOnlineStatus, @"显示在线状态",
           @"聊天页顶部常显对方在线状态。" ],
        @[ DKKeyChatTypingStatus, @"屏蔽输入状态",
           @"对方看不到你正在输入。开启后不再上报自己的输入状态。" ],
        @[ DKKeyChatSwipeQuote, @"左划引用回复",
           @"私信聊天页左划一条消息，引用回复该消息。" ],
        @[ DKKeyProfileVisitNoReport, @"主页访客不上报",
           @"进别人主页时不提交访客记录，对方访客列表里不会新增你。只阻止本机新提交，不删除服务端已有记录。" ],
        @[ DKKeyProfileHidePrivateWorks, @"隐藏私密作品",
           @"自己主页作品页不显示私密（仅自己可见）作品。" ],
        @[ DKKeySideBarHideMiniPrograms, @"隐藏常用小程序",
           @"左边侧边栏不显示常用小程序。" ],
        @[ DKKeyNearbyHideGroupBuy, @"隐藏同城团购",
           @"同城页面不显示团购入口。" ],
        @[ DKKeyChatTimeLabel, @"私聊消息时间",
           @"私信聊天页每条消息气泡旁显示时间标签（发出的在左、收到的在右），系统提示不加。" ],
        @[ DKKeyLiveViewerCount, @"直播实时人数",
           @"直播间右上角人数原地显示真实在线人数（精确值，如 10万+ 显示具体数字），不另加浮层。" ],
        @[ DKKeyLiveDuration, @"直播时长",
           @"直播间内浮层显示已开播时长，实时走字。" ],
        @[ DKKeyLiveHideEnterNotice, @"隐藏进房提示",
           @"直播间内不显示进房、关注等横幅提示。" ],
        @[ DKKeyLiveHideGiftEffect, @"隐藏礼物特效",
           @"直播间内不显示全屏礼物特效动画，礼物飘屏横幅不受影响。" ],
        @[ DKKeyLiveHideDiggAnimation, @"隐藏点赞爱心动画",
           @"直播间内不显示点赞爱心动画，点赞本身不受影响。" ],
        @[ DKKeyLiveHidePublicScreen, @"隐藏聊天公屏",
           @"直播间内不显示左侧聊天公屏。" ],
        @[ DKKeyLiveHideDanmaku, @"隐藏飘屏弹幕",
           @"直播间内不显示横飘弹幕。" ],
        @[ DKKeyLiveHideBottomBar, @"隐藏底部互动栏",
           @"直播间内不显示底部输入框与互动按钮（横屏时为顶部栏），无法在房内打字、送礼。" ],
        @[ DKKeyLiveHideAnchorInfo, @"隐藏顶部主播信息",
           @"直播间内不显示左上角主播信息栏。" ],
        @[ DKKeyLiveHideRankEntrance, @"隐藏直播热榜",
           @"直播间内不显示小时榜/人气榜等热榜入口。" ],
        @[ DKKeyLiveHideWelfareEntrance, @"隐藏红包悬浮",
           @"直播间内不显示红包、福袋等悬浮入口（红包/福袋助手不受影响）。" ],
        @[ DKKeyLiveHideKTVSong, @"隐藏直播点歌",
           @"直播间内不显示点歌指示。" ],
        @[ DKKeyLiveHideGoods, @"隐藏商品推广",
           @"直播间内不显示右下角商品卡片与活动推广横幅。" ],
        @[ DKKeyLiveHideHotMessage, @"隐藏大家在说",
           @"直播间内不显示公屏上方的「大家在说」热词。" ],
        @[ DKKeyLiveHideSticker, @"隐藏文字贴纸",
           @"直播间内不显示主播设置的文字贴纸与预约直播面板。" ],
        @[ DKKeyLiveHideGiftChallenge, @"隐藏礼物挑战",
           @"直播间内不显示礼物挑战列表。" ],
        @[ DKKeyLiveHideEnterEffect, @"隐藏进场特效",
           @"直播间内不显示会员/特殊用户进场动画特效。" ],
        @[ DKKeyLiveHideCellularAlert, @"隐藏流量提醒",
           @"直播间内不显示移动数据流量提醒弹窗。" ],
        @[ DKKeyLiveHideLivePlayground, @"隐藏直播广场",
           @"不显示直播广场入口。" ],
        @[ DKKeyLiveHideLiveDiscovery, @"隐藏直播发现",
           @"不显示直播页发现/回访控件。" ],
        @[ DKKeyLiveHideEnterLiveTip, @"隐藏进入直播提示",
           @"直播卡片上不显示进入直播提示（自动进房另由「禁止自动进入直播」控制）。" ],
        @[ DKKeyLiveHideClearButton, @"隐藏退出清屏",
           @"直播间内不显示退出清屏按钮。" ],
        @[ DKKeyLiveHideMirrorButton, @"隐藏投屏按钮",
           @"直播间内不显示投屏按钮。" ],
        @[ DKKeyLiveHideFullscreenButton, @"隐藏横屏按钮",
           @"直播间内不显示横屏按钮。" ],
        @[ DKKeyLiveHideCloseButton, @"隐藏关闭按钮",
           @"直播间内不显示右上角关闭按钮（退出直播可用手势/返回）。" ],
        @[ DKKeyLiveData, @"直播间数据",
           @"进直播间后右侧出现「数据」入口，点开看房间详情、人气排名、观众贡献榜等。" ],
        @[ DKKeyLivePKBar, @"PK进度条",
           @"PK 时在官方进度条上显示双方精确比分与差值。" ],
        @[ DKKeyLiveRedEnvelope, @"红包助手",
           @"自动抢当前直播间明确免费、无条件的普通红包；付费（含1钻）、粉丝团、关注、口令等一律跳过，不花钻。" ],
        @[ DKKeyLiveLuckyBag, @"福袋助手",
           @"自动参与当前直播间免费无条件的普通福袋；口令、关注、粉丝团、送礼等条件一律跳过，不花钻、不代发评论。" ],
        @[ DKKeyLiveSuperLucky, @"超级福袋助手",
           @"自动参与超级福袋中明确免费的已知任务（观看/指定评论/免费购物粉丝团）；付费与未知任务跳过。" ],
        @[ DKKeyLivePoints, @"直播自动领积分",
           @"在直播间内静默检查并领取已完成的观看积分/奖励，当日领完即停。" ],
        @[ DKKeyLiveDisableAutoEnter, @"禁止自动进入直播",
           @"直播卡片倒计时结束不自动进房，手动点击进入正常。" ],
        @[ DKKeyLiveDisablePCDN, @"禁用直播PCDN",
           @"不启动直播 PCDN（P2P 上行分发），只走普通拉流。" ],
    ];
    for (NSArray<NSString *> *entry in items) {
        NSString *key = entry[0], *title = entry[1], *info = entry[2];
        DKSettingsRegister(key, ^AWESettingItemModel *{
            return DKSettingsWithInfo(DKMakeSwitch(key, title, info), info);
        });
    }
    DKSettingsRegister(DKKeyLiveQuality, ^AWESettingItemModel *{
        NSString *info = @"进直播间默认切到所选画质，该档不存在时向低档回退；自动为不干预。";
        return DKSettingsWithInfo(
            DKMakeChoice(DKKeyLiveQuality, @"默认直播画质",
                         @[ @"自动", @"最高可用", @"原画", @"蓝光帧彩",
                            @"蓝光", @"超清", @"高清", @"标清" ]),
            info);
    });
}
