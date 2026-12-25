#import "JBDMediaRemote.h"
#import "JBDIslandController.h"
#import <dlfcn.h>
#import <CoreFoundation/CoreFoundation.h>

typedef void (*JBDGetInfoFn)(dispatch_queue_t queue, void (^handler)(CFDictionaryRef info));
typedef void (*JBDIsPlayingFn)(dispatch_queue_t queue, void (^handler)(BOOL isPlaying));
typedef void (*JBDRegisterFn)(dispatch_queue_t queue);

static JBDGetInfoFn JBDGetInfo = NULL;
static JBDIsPlayingFn JBDIsPlaying = NULL;
static JBDRegisterFn JBDRegister = NULL;

static void JBDMediaNotifyCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    JBDMediaRemote *self = (__bridge JBDMediaRemote *)observer;
    [self performSelectorOnMainThread:@selector(poll) withObject:nil waitUntilDone:NO];
}

@implementation JBDMediaRemote {
    NSTimer *_timer;
    BOOL _loaded;
    NSString *_lastArtHash;
}

+ (instancetype)shared {
    static JBDMediaRemote *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[JBDMediaRemote alloc] init]; });
    return obj;
}

- (void)start {
    if (_loaded) return;
    _loaded = YES;

    void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (handle) {
        JBDGetInfo  = (JBDGetInfoFn)dlsym(handle, "MRMediaRemoteGetNowPlayingInfo");
        JBDIsPlaying = (JBDIsPlayingFn)dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        JBDRegister = (JBDRegisterFn)dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
        if (JBDRegister) JBDRegister(dispatch_get_main_queue());
    }

    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(),
                                    (__bridge const void *)self,
                                    JBDMediaNotifyCallback,
                                    CFSTR("kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    _timer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(poll) userInfo:nil repeats:YES];
    [_timer setTolerance:0.5];
    [self poll];
}

- (void)dealloc {
    [_timer invalidate];
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetLocalCenter(), (__bridge const void *)self,
                                       CFSTR("kMRMediaRemoteNowPlayingInfoDidChangeNotification"), NULL);
}

- (void)poll {
    if (JBDGetInfo) {
        __weak typeof(self) weakSelf = self;
        JBDGetInfo(dispatch_get_main_queue(), ^(CFDictionaryRef info) {
            [weakSelf handleInfo:info];
        });
    }
    if (JBDIsPlaying) {
        __weak typeof(self) weakSelf = self;
        JBDIsPlaying(dispatch_get_main_queue(), ^(BOOL isPlaying) {
            if (weakSelf.playing != isPlaying) {
                weakSelf.playing = isPlaying;
                [weakSelf notify];
            }
        });
    }
}

- (void)handleInfo:(CFDictionaryRef)info {
    if (!info) {
        if (self.title.length) {
            self.title = nil;
            self.artist = nil;
            self.artwork = nil;
            self.playing = NO;
            [self notify];
        }
        return;
    }

    NSDictionary *dict = (__bridge_transfer NSDictionary *)CFRetain(info);
    NSString *title = dict[@"kMRMediaRemoteNowPlayingInfoTitle"];
    NSString *artist = dict[@"kMRMediaRemoteNowPlayingInfoArtist"];
    if (![artist isKindOfClass:[NSString class]] || artist.length == 0) {
        artist = dict[@"kMRMediaRemoteNowPlayingInfoAlbum"];
    }
    NSNumber *rate = dict[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];

    BOOL changed = NO;
    NSString *newTitle = title.length ? title : nil;
    NSString *newArtist = artist.length ? artist : nil;
    if (![(newTitle ?: @"") isEqualToString:(self.title ?: @"")]) { self.title = newTitle; changed = YES; }
    if (![(newArtist ?: @"") isEqualToString:(self.artist ?: @"")]) { self.artist = newArtist; changed = YES; }
    if (rate && rate.doubleValue > 0.01) {
        if (!self.playing) { self.playing = YES; changed = YES; }
    } else if (rate && rate.doubleValue <= 0.01 && !JBDIsPlaying) {
        if (self.playing) { self.playing = NO; changed = YES; }
    }

    NSData *artData = dict[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if ([artData isKindOfClass:[NSData class]] && artData.length) {
        NSString *hash = [NSString stringWithFormat:@"%lu-%lu", (unsigned long)artData.length, (unsigned long)[artData hash]];
        if (![hash isEqualToString:_lastArtHash ?: @""]) {
            _lastArtHash = hash;
            __weak typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                UIImage *img = [UIImage imageWithData:artData scale:[UIScreen mainScreen].scale];
                dispatch_async(dispatch_get_main_queue(), ^{
                    weakSelf.artwork = img;
                    [weakSelf notify];
                });
            });
        }
    }

    if (changed) [self notify];
}

- (void)notify {
    [[JBDIslandController shared] mediaDidChange];
}

@end
