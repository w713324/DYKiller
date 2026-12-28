// DKEnhanceSettings.xm — 功能增强新增项设置注册：私信 / 个人主页 / 直播。
// 版本日期: 2026-12-28 17:04:41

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
        @[ DKKeyLiveViewerCount, @"直播实时人数",
           @"直播间内浮层显示真实在线人数。" ],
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
    ];
    for (NSArray<NSString *> *entry in items) {
        NSString *key = entry[0], *title = entry[1], *info = entry[2];
        DKSettingsRegister(key, ^AWESettingItemModel *{
            return DKSettingsWithInfo(DKMakeSwitch(key, title, info), info);
        });
    }
}
