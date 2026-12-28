// DKPlatformVersionShim.m — 本地 iPhoneOS 16.5 SDK 链接垫片（无液态玻璃版）。
//
// 本地 iPhoneOS16.5.sdk 的 libSystem.tbd 不导出 __isPlatformVersionAtLeast，
// 且本机无 libclang_rt.ios，链接时所有 @available 检查都会缺这个符号。
// 这里按官方语义实现：platform 1=iOS、6=Mac Catalyst 时与系统版本比较，其余平台返回 false。
// 真机上本 dylib 内的定义优先于（缺失的）系统实现，行为等价。

#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <Availability.h>

#if __IPHONE_OS_VERSION_MAX_ALLOWED < 170000

bool __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t subminor) {
    if (platform != 1 && platform != 6) return false;
    NSOperatingSystemVersion version = [[NSProcessInfo processInfo] operatingSystemVersion];
    if (version.majorVersion != (NSInteger)major) return version.majorVersion > (NSInteger)major;
    if (version.minorVersion != (NSInteger)minor) return version.minorVersion > (NSInteger)minor;
    return version.patchVersion >= (NSInteger)subminor;
}
#endif
