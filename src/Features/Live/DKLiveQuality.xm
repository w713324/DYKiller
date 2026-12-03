// DKLiveQuality.xm — 默认直播画质（修订阶段并入 DYYY）：
// 自 DYYY.xm 的 %hook HTSLiveStreamQualityFragment 移植：进直播间 setupStreamQuality: 完成后，
// 按用户选定的画质名在可用画质列表里定位并以手动模式切换过去；没有完全对应的一档时，
// 沿画质排名向低一级逐档找第一个可用的（与 DYYY 设置页文案一致：「无对应画质时会切换到比选择画质低一级的画质」）。
// 画质排名（高→低）：蓝光帧彩 / 蓝光 / 超清 / 高清 / 标清。可用列表本身可能正序或逆序排列，
// 沿用 DYYY 的方向探测与下标换算。与 DYYY 的差异：存值由画质名字符串改 DK 的整数单选下标
// （0 自动＝不干预，与 DYYY 未设置或选「自动」等价）；去掉 DYYY 的 NSLog 调试输出。
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 抖音直播画质组件（DouyinHeaders.h 未声明，这里给最小接口，与 DYYY 的 AwemeHeaders.h 一致）。
@interface HTSLiveStreamQualityFragment : NSObject
@property (nonatomic, strong) NSArray *streamQualityArray;
- (NSArray *)getQualities;
- (void)setResolutionWithIndex:(NSInteger)index
                       isManual:(BOOL)manual
                    beginChange:(void (^)(void))beginChangeBlock
                     completion:(void (^)(void))completionBlock;
@end

static NSArray<NSString *> *DKLiveQualityNames(void) {
    return @[@"自动", @"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清"];
}

static NSArray<NSString *> *DKLiveQualityRank(void) {
    return @[@"蓝光帧彩", @"蓝光", @"超清", @"高清", @"标清"];
}

static NSString *DKLiveQualityPreferredName(void) {
    NSInteger index = DKPrefInteger(DKKeyLiveQuality);
    NSArray<NSString *> *names = DKLiveQualityNames();
    if (index < 0 || index >= (NSInteger)names.count) return @"自动";
    return names[(NSUInteger)index];
}

%group DKLiveQuality

%hook HTSLiveStreamQualityFragment

- (void)setupStreamQuality:(id)arg1 {
    %orig;

    NSString *preferredQuality = DKLiveQualityPreferredName();
    if ([preferredQuality isEqualToString:@"自动"]) {
        return;
    }

    NSArray *qualities = self.streamQualityArray;
    if (!qualities || qualities.count == 0) {
        qualities = [self getQualities];
    }
    if (!qualities || qualities.count == 0) {
        return;
    }

    NSArray<NSString *> *orderedNames = DKLiveQualityRank();

    // 把可用画质名映射到它在 qualities 数组中的下标，并记录排名序列以探测数组方向。
    NSMutableDictionary<NSString *, NSNumber *> *nameToIndex = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber *> *rankArray = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)qualities.count; i++) {
        id q = qualities[(NSUInteger)i];
        NSString *name = nil;
        if ([q respondsToSelector:@selector(name)]) {
            name = [q name];
        } else {
            name = [q valueForKey:@"name"];
        }
        if (name) {
            nameToIndex[name] = @(i);
            NSInteger rank = (NSInteger)[orderedNames indexOfObject:name];
            if (rank != NSNotFound) {
                [rankArray addObject:@(rank)];
            }
        }
    }

    // 方向探测（与 DYYY 一致）：排名序列单调递减时，qualities 数组是逆序的，下标需要翻转。
    BOOL qualityDesc = YES; // 排名非递减
    BOOL qualityAsc = YES;  // 排名非递增
    for (NSInteger i = 1; i < (NSInteger)rankArray.count; i++) {
        NSInteger prev = rankArray[(NSUInteger)(i - 1)].integerValue;
        NSInteger curr = rankArray[(NSUInteger)i].integerValue;
        if (curr < prev) {
            qualityDesc = NO;
        }
        if (curr > prev) {
            qualityAsc = NO;
        }
    }

    NSInteger count = (NSInteger)qualities.count;
    NSInteger (^convertIndex)(NSInteger) = ^NSInteger(NSInteger idx) {
      if (qualityAsc && !qualityDesc) {
          return count - 1 - idx;
      }
      return idx;
    };

    NSNumber *indexToUse = nameToIndex[preferredQuality];
    if (indexToUse) {
        NSInteger finalIdx = convertIndex(indexToUse.integerValue);
        [self setResolutionWithIndex:finalIdx isManual:YES beginChange:nil completion:nil];
        return;
    }

    NSInteger targetPos = (NSInteger)[orderedNames indexOfObject:preferredQuality];
    if (targetPos == NSNotFound) {
        return;
    }

    // 没有完全对应的一档：沿排名向下（更低画质）找第一个可用的。
    for (NSInteger pos = targetPos + 1; pos < (NSInteger)orderedNames.count; pos++) {
        NSString *candidate = orderedNames[(NSUInteger)pos];
        NSNumber *idx = nameToIndex[candidate];
        if (idx) {
            NSInteger finalIdx = convertIndex(idx.integerValue);
            [self setResolutionWithIndex:finalIdx isManual:YES beginChange:nil completion:nil];
            break;
        }
    }
}

%end

%end // DKLiveQuality

%ctor {
    DKSettingsRegister(DKKeyLiveQuality, ^AWESettingItemModel *{
        return DKMakeChoice(DKKeyLiveQuality, @"默认直播画质", DKLiveQualityNames());
    });

    Class fragment = NSClassFromString(@"HTSLiveStreamQualityFragment");
    if (fragment && class_getInstanceMethod(fragment, @selector(setupStreamQuality:))) {
        %init(DKLiveQuality);
    }
}
