// FNSNet.m — B 层：拦截超速上报请求
//
// 为什么不 hook MtopApiRequest -async 的整段逻辑：
//   -async 是网络栈的公共方法，直接替换成"什么都不发"会波及全 App 所有请求，
//   一旦判错就是整个 App 断网。这里改成精确到"请求名"：
//   命中 iOverSpeed / overspeed 才取消，其余请求原样走原实现。
//
// 实测链路（二进制实证）：_uploadOverSpeedInfoWithOverSpeedDetailModel:routesOneMinute:
//   → ELMPizzaService -asyncXtopRequest: → MtopExtRequest → MtopApiRequest -async
// 相关 apiName：
//   xtop.aiot.lab.beacon.iOverSpeed.uploadOverSpeedInfo
//   xtop.aiot.lab.beacon.iOverSpeed.uploadOverSpeedNotifyRecord
//
// 兜底策略：只拦 iOverSpeed。如果哪天服务端换名，
// 看设置页诊断里的「已拦截上报」计数是否增长，不要整段封掉 mtop 通道。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <syslog.h>
#import "FNSShared.h"

static IMP  g_orig_async = NULL;   // MtopApiRequest -async
static BOOL g_net_installed = NO;
static uint32_t g_blocked = 0;     // 命中计数（诊断用）

uint32_t FNSNetBlockedCount(void);
uint32_t FNSNetBlockedCount(void) { return g_blocked; }

static BOOL fns_net_on(void) {
    // 热路径：只读一次原子快照（tweak 的构造器/通知/15 秒轮询维护它）。
    // 早期版本在这里每次请求都走 FNSReadConfig（CFPreferencesAppSynchronize + 6 次键读取），
    // 蜂鸟请求量大时是白给的卡顿来源。
    return (FNSCurrentMask() & FNS_BLOCK_UPLOAD) != 0;
}

// 判断某个 apiName 是否属于超速上报
static BOOL fns_is_overspeed_api(NSString *api) {
    if (![api isKindOfClass:NSString.class] || api.length == 0) return NO;
    if ([api rangeOfString:@"iOverSpeed" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    if ([api rangeOfString:@"overspeed" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    return NO;
}

// 取出这个 MtopApiRequest 对应的 apiName（尽量多试几个 getter）
static NSString *fns_api_name_of(id req) {
    if (!req) return nil;
    NSString *api = nil;
    SEL nameSel = sel_registerName("getApiName");
    if ([req respondsToSelector:nameSel])
        api = ((id (*)(id, SEL))objc_msgSend)(req, nameSel);
    if ([api isKindOfClass:NSString.class] && api.length > 0) return api;

    SEL altSel = sel_registerName("apiName");
    if ([req respondsToSelector:altSel])
        api = ((id (*)(id, SEL))objc_msgSend)(req, altSel);
    if ([api isKindOfClass:NSString.class] && api.length > 0) return api;
    return nil;
}

// MtopApiRequest -async 的替换实现：命中超速上报就取消，否则走原实现
static void fns_async(id self, SEL _cmd) {
    if (fns_net_on()) {
        NSString *api = nil;
        // MtopApiRequest 自己有 request / mrequest，先取真实请求对象再问它 apiName
        SEL reqSel = sel_registerName("request");
        if ([self respondsToSelector:reqSel]) {
            id req = ((id (*)(id, SEL))objc_msgSend)(self, reqSel);
            api = fns_api_name_of(req);
        }
        if (!api) {
            SEL altReqSel = sel_registerName("mrequest");
            if ([self respondsToSelector:altReqSel]) {
                id req = ((id (*)(id, SEL))objc_msgSend)(self, altReqSel);
                api = fns_api_name_of(req);
            }
        }
        if (fns_is_overspeed_api(api)) {
            __atomic_add_fetch(&g_blocked, 1, __ATOMIC_RELAXED);
            syslog(LOG_NOTICE, "[FengNiao Overspeed] blocked upload api=%s",
                   api.UTF8String ?: "?");
            // 直接返回：不发起请求，也不回调（调用方视为无响应，不会误判成功）
            return;
        }
    }
    if (g_orig_async) ((void (*)(id, SEL))g_orig_async)(self, _cmd);
}

void FNSNetInstall(void);
void FNSNetInstall(void) {
    if (g_net_installed) return;

    Class reqCls = objc_getClass("MtopApiRequest");
    if (!reqCls) return;

    SEL sel = sel_registerName("async");
    Method m = class_getInstanceMethod(reqCls, sel);
    if (!m) return;

    // 必须是 v@: 形态（无额外参数），否则不碰
    const char *t = method_getTypeEncoding(m);
    if (!t || t[0] != 'v') return;

    g_orig_async = method_getImplementation(m);
    method_setImplementation(m, (IMP)fns_async);
    g_net_installed = YES;
    syslog(LOG_NOTICE, "[FengNiao Overspeed] net layer installed");
}