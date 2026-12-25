//
//  JBAngel.m
//  季伯录屏 JiboRecord 1.0.0
//

#import "JBAngel.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 私有 API 声明
// 这些类全部在 SpringBoard 进程里已经从 dyld 加载过（ReplayKitModule 静态链接了
// FrontBoardServices），所以 objc_getClass 直接拿得到。

@class BSServiceConnection, BSServiceConnectionEndpoint, BSServiceInterface;

@class BSServiceConnection;

@interface BSServiceConnectionEndpoint : NSObject
+ (id)endpointForMachName:(NSString *)machName
                  service:(NSString *)service
                 instance:(nullable NSString *)instance;
@end

@interface BSServiceInterface : NSObject
+ (instancetype)interfaceWithIdentifier:(NSString *)identifier;
@property (nonatomic, copy) NSSet *clientMessagingInterface;
@property (nonatomic, copy) NSSet *serverMessagingInterface;
@property (nonatomic, copy) NSObject *client;
@property (nonatomic, copy) NSObject *server;
@end

@interface BSServiceConnection : NSObject
+ (id)connectionWithEndpoint:(BSServiceConnectionEndpoint *)endpoint;
- (void)configureConnection:(void (^)(id<NSObject> configuring))block;
- (void)activate;
- (void)invalidate;
@property (nonatomic, readonly, strong) id remoteTarget;
@end

@interface BSServiceConnectionConfiguration : NSObject
@property (nonatomic, copy) id interface;
@property (nonatomic, copy) id serviceQuality;
@property (nonatomic, copy) id invalidationHandler;
@property (nonatomic, copy) id interruptionHandler;
@property (nonatomic) uint64_t activation;
@end

#pragma mark - RPAngelServerProtocol
// 客户端→Angel 方向。方法已经在 RPControlCenterAngelProxy 里逐个 xref 确认过。
@protocol JBRPAngelServer <NSObject>
- (void)startRecordingCountdown;
- (void)setCountdownState:(NSInteger)state;
- (void)cancelRecordingCountdown;
- (void)showRecordingBanner;
- (void)stopRecordingCalled;
- (void)hideAndStopRecordingBanner;
- (void)stopCurrentSession;
- (void)countdownInterruptWithStatus:(BOOL)paused;
@end

void JBSQuickLog(NSString *fmt, ...);
#define JBALog(fmt, ...) JBSQuickLog(@"录屏天使 " fmt, ##__VA_ARGS__)

static NSString *const kJBServiceName  = @"com.apple.ReplayKitAngel.session";
static NSString *const kJBMachName     = @"com.apple.ReplayKitAngel.mach";
static NSString *const kJBCQueueName   = @"com.replaykitangel.angelProxyConnectionQueue";

@interface JBAngel ()
@property (nonatomic, strong, nullable) BSServiceConnection *connection;
@property (nonatomic, strong, nullable) id<JBRPAngelServer> server;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) BOOL connecting;
@end

@implementation JBAngel

+ (instancetype)shared {
    static JBAngel *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JBAngel new]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        _queue = dispatch_queue_create(kJBCQueueName.UTF8String, DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)connected { return self.server != nil; }

#pragma mark - 连接

- (void)connectWithCompletion:(nullable JBAngelResult)completion {
    /* BSService 这套私有类和 KVC 键名都是反推出来的，不同系统版本可能对不上。
     * 这里整段包 @try：连不上最多没有系统红条，绝不能让 SpringBoard 陪葬。 */
    @try {
        [self connectInnerWithCompletion:completion];
    } @catch (id e) {
        self.connecting = NO;
        JBALog(@"连接异常（已忽略）: %@", e);
        if (completion) completion(NO, nil);
    }
}

- (void)connectInnerWithCompletion:(nullable JBAngelResult)completion {
    if (self.server) {
        if (completion) completion(YES, nil);
        return;
    }
    if (self.connecting) {
        if (completion) completion(NO, [NSError errorWithDomain:@"JiboRecord.Angel"
            code:-10 userInfo:@{NSLocalizedDescriptionKey: @"连接进行中"}]);
        return;
    }

    Class epCls = objc_getClass("BSServiceConnectionEndpoint");
    Class ifCls = objc_getClass("BSServiceInterface");
    Class cnCls = objc_getClass("BSServiceConnection");
    BOOL ifOk = (ifCls != nil
                 && [ifCls respondsToSelector:sel_registerName("interfaceWithIdentifier:")]);
    BOOL cnOk = (cnCls != nil
                 && [cnCls respondsToSelector:sel_registerName("connectionWithEndpoint:")]);
    if (!ifOk || !cnOk) {
        self.connecting = NO;
        JBALog(@"BSService 私有类接口不符 if=%d cn=%d", ifOk, cnOk);
        if (completion) completion(NO, nil);
        return;
    }
    if (!epCls || !ifCls || !cnCls) {
        NSError *e = [NSError errorWithDomain:@"JiboRecord.Angel" code:-11
            userInfo:@{NSLocalizedDescriptionKey: @"FrontBoardServices 私有类缺失"}];
        JBALog(@"%@", e.localizedDescription);
        if (completion) completion(NO, e);
        return;
    }

    self.connecting = YES;

    id endpoint = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
        epCls, sel_registerName("endpointForMachName:service:instance:"),
        kJBMachName, kJBServiceName, nil);

    if (!endpoint) {
        self.connecting = NO;
        NSError *e = [NSError errorWithDomain:@"JiboRecord.Angel" code:-12
            userInfo:@{NSLocalizedDescriptionKey: @"endpoint 为 nil"}];
        JBALog(@"endpoint nil, mach=%@ service=%@", kJBMachName, kJBServiceName);
        if (completion) completion(NO, e);
        return;
    }

    BSServiceConnection *conn = ((BSServiceConnection *(*)(id, SEL, id))objc_msgSend)(
        cnCls, sel_registerName("connectionWithEndpoint:"), endpoint);

    __weak typeof(self) weakSelf = self;

    // configureConnection: 的 block 参数是一个遵循 BSServiceConnectionConfiguring 的对象
    void (^configure)(id) = ^(id cfg) {
        __strong typeof(weakSelf) self2 = weakSelf;
        [cfg setValue:kJBCQueueName forKey:@"serviceQuality"]; // 仅示例，下面用真接口覆盖
        (void)self2;
    };
    (void)configure;

    SEL cfgSel = sel_registerName("configureConnection:");
    if (![conn respondsToSelector:cfgSel]) {
        self.connecting = NO;
        if (completion) completion(NO, [NSError errorWithDomain:@"JiboRecord.Angel"
            code:-13 userInfo:@{NSLocalizedDescriptionKey: @"configureConnection: 不存在"}]);
        return;
    }

    ((void (*)(id, SEL, id))objc_msgSend)(conn, cfgSel, ^(id config) {
        // interface：注册客户端/服务端协议
        id iface = ((id (*)(id, SEL, id))objc_msgSend)(
            ifCls, sel_registerName("interfaceWithIdentifier:"), kJBServiceName);

        [config setValue:iface forKey:@"interface"];

        // 服务端协议：我们发出去的消息遵循这个
        Protocol *serverProto = @protocol(JBRPAngelServer);
        Class bsObjcProto = nil;
        {
        Class cls = objc_getClass("BSObjCProtocol");
        if (cls) bsObjcProto = cls;
        }
        if (bsObjcProto) {
            SEL pSel = sel_registerName("protocolForProtocol:");
            if ([bsObjcProto respondsToSelector:pSel]) {
                id proto = ((id (*)(id, SEL, id))objc_msgSend)(bsObjcProto, pSel, serverProto);
                [config setValue:[NSSet setWithObject:proto] forKey:@"serverMessagingInterface"];
            }
        }

        // 质量：user interactive，跟 CC 一致
        Class qualityCls = nil;
        {
        Class cls = objc_getClass("BSServiceQuality");
        if (cls) qualityCls = cls;
        }
        if (qualityCls) {
            SEL qSel = sel_registerName("userInteractive");
            if ([qualityCls respondsToSelector:qSel]) {
                id q = ((id (*)(id, SEL))objc_msgSend)(qualityCls, qSel);
                [config setValue:q forKey:@"serviceQuality"];
            }
        }

        __weak typeof(weakSelf) wself = weakSelf;
        [config setValue:^{
            __strong typeof(wself) s = wself;
            JBALog(@"连接失效");
            if (s) { s.server = nil; s.connection = nil; }
        } forKey:@"invalidationHandler"];

        [config setValue:^{
            JBALog(@"连接中断");
        } forKey:@"interruptionHandler"];
    });

    ((void (*)(id, SEL))objc_msgSend)(conn, sel_registerName("activate"));

    self.connection = conn;
    self.server = [conn remoteTarget];
    self.connecting = NO;

    if (self.server) {
        JBALog(@"已连上 ReplayKitAngel");
        if (completion) completion(YES, nil);
    } else {
        JBALog(@"service 为 nil（权限或服务未起）");
        if (completion) completion(NO, [NSError errorWithDomain:@"JiboRecord.Angel"
            code:-14 userInfo:@{NSLocalizedDescriptionKey: @"remoteTarget 为 nil"}]);
    }
}

- (void)disconnect {
    BSServiceConnection *conn = self.connection;
    if (!conn) return;
    ((void (*)(id, SEL))objc_msgSend)(conn, sel_registerName("invalidate"));
    self.connection = nil;
    self.server = nil;
}

#pragma mark - 转发

- (void)_send:(SEL)sel arg:(nullable id)arg {
  @try {
    id<JBRPAngelServer> s = self.server;
    if (!s) { JBALog(@"未连接，丢弃 %@", NSStringFromSelector(sel)); return; }
    if (![s respondsToSelector:sel]) { JBALog(@"%@ 不支持", NSStringFromSelector(sel)); return; }
    if (arg) {
        ((void (*)(id, SEL, id))objc_msgSend)(s, sel, arg);
    } else {
        ((void (*)(id, SEL))objc_msgSend)(s, sel);
    }
  } @catch (id e) {
    JBALog(@"下发异常（已忽略）: %@", e);
  }
}

- (void)startRecordingCountdown { [self _send:sel_registerName("startRecordingCountdown") arg:nil]; }
- (void)cancelRecordingCountdown { [self _send:sel_registerName("cancelRecordingCountdown") arg:nil]; }
- (void)showRecordingBanner { [self _send:sel_registerName("showRecordingBanner") arg:nil]; }
- (void)hideAndStopRecordingBanner { [self _send:sel_registerName("hideAndStopRecordingBanner") arg:nil]; }
- (void)stopRecordingCalled { [self _send:sel_registerName("stopRecordingCalled") arg:nil]; }
- (void)stopCurrentSession { [self _send:sel_registerName("stopCurrentSession") arg:nil]; }

- (void)setCountdownState:(NSInteger)state {
    id<JBRPAngelServer> s = self.server;
    if (!s) return;
    SEL sel = sel_registerName("setCountdownState:");
    if ([s respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(s, sel, state);
    }
}

- (void)countdownInterruptWithStatus:(BOOL)paused {
    id<JBRPAngelServer> s = self.server;
    if (!s) return;
    SEL sel = sel_registerName("countdownInterruptWithStatus:");
    if ([s respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(s, sel, paused);
    }
}

@end