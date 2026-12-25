#include <notify.h>
#include <unistd.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#import <Foundation/Foundation.h>
#import "JBSCommon.h"

void JBSLogInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:@(JBS_STATE_DIR)
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = @(JBS_LOG_PATH);
        if (![[NSFileManager defaultManager] fileExistsAtPath:path])
            [[NSFileManager defaultManager] createFileAtPath:path contents:[NSData data] attributes:nil];
        /* 日志封顶 512KB，防无限增长 */
        NSDictionary *at = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        if ([at[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            [[NSFileManager defaultManager] createFileAtPath:path contents:[NSData data] attributes:nil];
        }
    });
}

void JBSLog(NSString *fmt, ...) {
    JBSLogInit();
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    static NSDateFormatter *df = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ df = [NSDateFormatter new]; df.dateFormat = @"HH:mm:ss.SSS"; });
    NSString *line = [NSString stringWithFormat:@"[%@][%d] %@\n",
                      [df stringFromDate:[NSDate date]], getpid(), msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:@(JBS_LOG_PATH)];
    if (!fh) return;
    @try { [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile]; }
    @catch (NSException *e) { }
}

BOOL JBSIsSpringBoard(void) {
    static NSString *bid = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ bid = [[NSBundle mainBundle] bundleIdentifier]; });
    return [bid isEqualToString:@"com.apple.springboard"];
}

/* ---------- notify token 缓存 ----------
   notify_register_check 每次调用都会新建/复用 token 条目。
   反复内联调用会在 notifyd 里堆无用注册，必须缓存。 */
static int JBSNotifyToken(const char *name) {
    static const char *names[6] = {NULL};
    static int tokens[6] = {0};
    static int count = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names[0] = JBS_N_HASH;  names[1] = JBS_N_FRAME;
        names[2] = JBS_N_SIZE;  names[3] = JBS_N_MODE;
        names[4] = JBS_N_POST;  names[5] = JBS_N_STOP;
        count = 6;
    });
    @synchronized (@(1)) {
        int slot = -1;
        for (int i = 0; i < count; i++) {
            if (names[i] && strcmp(names[i], name) == 0) { slot = i; break; }
        }
        if (slot < 0) {
            int tok = 0;
            notify_register_check(name, &tok);
            return tok;   /* 非常用名：临时 token */
        }
        if (tokens[slot] == 0) {
            if (notify_register_check(name, &tokens[slot]) != NOTIFY_STATUS_OK) tokens[slot] = -1;
        }
        return tokens[slot];
    }
}

/* FNV-1a，把 bundle id 压成 32 位塞进 state int */
uint32_t JBSBundleHash(NSString *bundleID) {
    if (bundleID.length == 0) return 0;
    const uint8_t *q = (const uint8_t *)bundleID.UTF8String;
    uint32_t h = 2166136261u;
    while (*q) { h ^= (uint32_t)(*q++); h *= 16777619u; }
    return h ? h : 1;
}

void JBSSessionPublish(NSString *bundleID, JBSMode mode, JBSRect frame) {
    uint32_t h = JBSBundleHash(bundleID);
    int tHash = JBSNotifyToken(JBS_N_HASH);
    int tFrame = JBSNotifyToken(JBS_N_FRAME);
    int tSize = JBSNotifyToken(JBS_N_SIZE);
    int tMode = JBSNotifyToken(JBS_N_MODE);

    if (tHash > 0) notify_set_state((uint32_t)tHash, (uint64_t)h);

    /* 坐标定点 1/1000，避免浮点进 state */
    int64_t fx = (int64_t)llround(frame.x * 1000.0);
    int64_t fy = (int64_t)llround(frame.y * 1000.0);
    int64_t fw = (int64_t)llround(frame.w * 1000.0);
    int64_t fh = (int64_t)llround(frame.h * 1000.0);
    uint64_t xy = ((uint64_t)(uint32_t)(int32_t)fx << 32) | (uint64_t)(uint32_t)(int32_t)fy;
    uint64_t wh = ((uint64_t)(uint32_t)(int32_t)fw << 32) | (uint64_t)(uint32_t)(int32_t)fh;

    if (tFrame > 0) notify_set_state((uint32_t)tFrame, xy);
    if (tSize > 0)  notify_set_state((uint32_t)tSize, wh);
    if (tMode > 0)  notify_set_state((uint32_t)tMode, (uint64_t)mode);
    notify_post(JBS_N_POST);
    JBSLOG(@"publish session bid=%@ hash=%u mode=%d frame=%.0f,%.0f,%.0f,%.0f",
           bundleID, h, (int)mode, frame.x, frame.y, frame.w, frame.h);
}

void JBSSessionClear(void) {
    int tHash = JBSNotifyToken(JBS_N_HASH);
    int tMode = JBSNotifyToken(JBS_N_MODE);
    if (tHash > 0) notify_set_state((uint32_t)tHash, 0);
    if (tMode > 0) notify_set_state((uint32_t)tMode, 0);
    notify_post(JBS_N_STOP);
    JBSLOG(@"clear session");
}

BOOL JBSSessionLookup(NSString *bundleID, JBSMode *mode, JBSRect *frame) {
    int tHash = JBSNotifyToken(JBS_N_HASH);
    int tFrame = JBSNotifyToken(JBS_N_FRAME);
    int tSize = JBSNotifyToken(JBS_N_SIZE);
    int tMode = JBSNotifyToken(JBS_N_MODE);
    if (tHash <= 0) return NO;

    uint64_t h = 0, xy = 0, wh = 0, m = 0;
    notify_get_state((uint32_t)tHash, &h);
    if (h == 0 || h != (uint64_t)JBSBundleHash(bundleID)) return NO;
    if (tFrame > 0) notify_get_state((uint32_t)tFrame, &xy);
    if (tSize > 0)  notify_get_state((uint32_t)tSize, &wh);
    if (tMode > 0)  notify_get_state((uint32_t)tMode, &m);

    if (mode) *mode = (JBSMode)m;
    if (frame) {
        int32_t x = (int32_t)(xy >> 32), y = (int32_t)(xy & 0xFFFFFFFFu);
        int32_t w = (int32_t)(wh >> 32), hh = (int32_t)(wh & 0xFFFFFFFFu);
        frame->x = x / 1000.0; frame->y = y / 1000.0;
        frame->w = w / 1000.0; frame->h = hh / 1000.0;
    }
    return YES;
}