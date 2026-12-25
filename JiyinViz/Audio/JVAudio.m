// JVAudio.m — 音频实时分析实现
// 作者：季伯腾
#import "JVAudio.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Accelerate/Accelerate.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <math.h>
#import <string.h>
#include "../Support/fishhook.h"

#define JV_FFT_LOG2   10
#define JV_FFT_SIZE   (1 << JV_FFT_LOG2)   /* 1024 */
#define JV_RING_CAP   16384

extern OSStatus AudioUnitRender(AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags,
                                const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber,
                                UInt32 inNumberFrames, AudioBufferList *ioData);

typedef OSStatus (*JVAudioUnitRenderFn)(AudioUnit, AudioUnitRenderActionFlags *,
                                        const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);
static JVAudioUnitRenderFn gOrigAudioUnitRender = NULL;

@implementation JVAudio {
    os_unfair_lock _lock;

    float *_ring;
    NSUInteger _ringW;
    NSUInteger _ringFilled;

    FFTSetup _setup;
    float *_window;
    float *_re;
    float *_im;
    float *_mag;

    float _bands[JV_AUDIO_BANDS];
    float _bandsTmp[JV_AUDIO_BANDS];

    float _level;
    float _bass;
    CFTimeInterval _lastFeed;
    NSUInteger _feedCount;
    BOOL _wantIdleSilence;
}

+ (instancetype)shared {
    static JVAudio *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JVAudio new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _ring = (float *)calloc(JV_RING_CAP, sizeof(float));
        _setup = vDSP_create_fftsetup(JV_FFT_LOG2, kFFTRadix2);
        _window = (float *)calloc(JV_FFT_SIZE, sizeof(float));
        vDSP_hann_window(_window, JV_FFT_SIZE, vDSP_HANN_NORM);
        _re  = (float *)calloc(JV_FFT_SIZE / 2, sizeof(float));
        _im  = (float *)calloc(JV_FFT_SIZE / 2, sizeof(float));
        _mag = (float *)calloc(JV_FFT_SIZE / 2, sizeof(float));
        _wantIdleSilence = YES;
    }
    return self;
}

- (void)dealloc {
    if (_ring) free(_ring);
    if (_window) free(_window);
    if (_re) free(_re);
    if (_im) free(_im);
    if (_mag) free(_mag);
    if (_setup) vDSP_destroy_fftsetup(_setup);
}

#pragma mark - 喂数

- (void)feedFloat:(const float *)samples count:(NSUInteger)count {
    if (!samples || count == 0) return;
    if (count > JV_RING_CAP) { samples += (count - JV_RING_CAP); count = JV_RING_CAP; }

    os_unfair_lock_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        float v = samples[i];
        if (v != v || v > 4.f || v < -4.f) v = 0.f;
        _ring[_ringW] = v;
        _ringW = (_ringW + 1) % JV_RING_CAP;
        if (_ringFilled < JV_RING_CAP) _ringFilled++;
    }
    _lastFeed = CACurrentMediaTime();
    _feedCount++;
    os_unfair_lock_unlock(&_lock);
}

- (void)feedMeterRMS:(float)rms bass:(float)bass {
    if (rms != rms) rms = 0.f;
    if (bass != bass) bass = rms;
    rms = fminf(fmaxf(rms, 0.f), 1.f);
    bass = fminf(fmaxf(bass, 0.f), 1.f);

    os_unfair_lock_lock(&_lock);
    float up = 0.62f, down = 0.10f;
    _level += (rms - _level) * (rms > _level ? up : down);
    _bass  += (bass - _bass) * (bass > _bass ? up : down);
    for (int i = 0; i < JV_AUDIO_BANDS; i++) {
        float t = (float)i / (float)(JV_AUDIO_BANDS - 1);
        float shape = 1.f - 0.82f * powf(t, 0.70f);
        float v = _level * shape * (0.55f + _bass * 0.85f);
        _bandsTmp[i] = fminf(fmaxf(v, 0.f), 1.f);
    }
    _lastFeed = CACurrentMediaTime();
    _feedCount++;
    os_unfair_lock_unlock(&_lock);
}

#pragma mark - FFT

- (void)computeSpectrum {
    float snap[JV_FFT_SIZE];
    BOOL enough = NO;

    os_unfair_lock_lock(&_lock);
    if (_ringFilled >= JV_FFT_SIZE) {
        NSUInteger start = (_ringW + JV_RING_CAP - JV_FFT_SIZE) % JV_RING_CAP;
        for (NSUInteger i = 0; i < JV_FFT_SIZE; i++) snap[i] = _ring[(start + i) % JV_RING_CAP];
        enough = YES;
    }
    os_unfair_lock_unlock(&_lock);

    if (!enough) return;

    vDSP_vmul(snap, 1, _window, 1, snap, 1, JV_FFT_SIZE);

    DSPSplitComplex sp = { _re, _im };
    vDSP_ctoz((const DSPComplex *)snap, 2, &sp, 1, JV_FFT_SIZE / 2);
    vDSP_fft_zrip(_setup, &sp, 1, JV_FFT_LOG2, FFT_FORWARD);
    vDSP_zvabs(&sp, 1, _mag, 1, JV_FFT_SIZE / 2);

    float scale = 1.f / (float)JV_FFT_SIZE;
    vDSP_vsmul(_mag, 1, &scale, _mag, 1, JV_FFT_SIZE / 2);

    const float minF = 40.f, maxF = 14000.f, sr = 44100.f;
    const float binHz = sr / (float)JV_FFT_SIZE;
    const int bins = JV_FFT_SIZE / 2;

    float out[JV_AUDIO_BANDS];
    float total = 0.f;
    for (int b = 0; b < JV_AUDIO_BANDS; b++) {
        float t0 = (float)b / JV_AUDIO_BANDS;
        float t1 = (float)(b + 1) / JV_AUDIO_BANDS;
        float f0 = minF * powf(maxF / minF, t0);
        float f1 = minF * powf(maxF / minF, t1);
        int i0 = (int)floorf(f0 / binHz);
        int i1 = (int)ceilf(f1 / binHz);
        if (i0 < 1) i0 = 1;
        if (i1 <= i0) i1 = i0 + 1;
        if (i1 >= bins) i1 = bins - 1;

        float sum = 0.f;
        for (int i = i0; i <= i1; i++) sum += _mag[i];
        float avg = sum / (float)(i1 - i0 + 1);

        float db = 20.f * log10f(avg + 1e-7f);
        float n = (db + 72.f) / 72.f;
        n = fminf(fmaxf(n, 0.f), 1.f);
        n = powf(n, 0.82f);
        out[b] = n;
        total += n;
    }

    float avgAll = total / (float)JV_AUDIO_BANDS;

    os_unfair_lock_lock(&_lock);
    for (int b = 0; b < JV_AUDIO_BANDS; b++) {
        float prev = _bandsTmp[b];
        float cur = out[b];
        float a = (cur > prev) ? 0.68f : 0.22f;
        _bandsTmp[b] = prev + (cur - prev) * a;
        if (_bandsTmp[b] != _bandsTmp[b]) _bandsTmp[b] = 0.f;
        _bands[b] = _bandsTmp[b];
    }
    _level += (avgAll - _level) * (avgAll > _level ? 0.60f : 0.14f);
    float bs = 0.f;
    for (int i = 0; i < JV_AUDIO_BANDS / 6 + 1; i++) bs = fmaxf(bs, _bands[i]);
    _bass += (bs - _bass) * (bs > _bass ? 0.55f : 0.10f);
    _lastFeed = CACurrentMediaTime();
    _feedCount++;
    os_unfair_lock_unlock(&_lock);
}

#pragma mark - 输出

- (void)copyBands:(float *)out count:(NSUInteger)count {
    if (!out || count == 0) return;
    os_unfair_lock_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        out[i] = _bands[i % JV_AUDIO_BANDS];
    }
    os_unfair_lock_unlock(&_lock);
}

- (float)level {
    os_unfair_lock_lock(&_lock); float v = _level; os_unfair_lock_unlock(&_lock);
    return v;
}

- (float)bass {
    os_unfair_lock_lock(&_lock); float v = _bass; os_unfair_lock_unlock(&_lock);
    return v;
}

- (BOOL)active {
    os_unfair_lock_lock(&_lock);
    BOOL a = (_feedCount > 3) && (CACurrentMediaTime() - _lastFeed < 1.2);
    os_unfair_lock_unlock(&_lock);
    return a;
}

- (void)reset {
    os_unfair_lock_lock(&_lock);
    _ringW = 0; _ringFilled = 0; _level = 0; _bass = 0; _feedCount = 0;
    memset(_bands, 0, sizeof(_bands));
    memset(_bandsTmp, 0, sizeof(_bandsTmp));
    os_unfair_lock_unlock(&_lock);
}

@end

#pragma mark - AudioUnitRender 采集

static OSStatus jv_AudioUnitRender(AudioUnit inUnit, AudioUnitRenderActionFlags *flags,
                                   const AudioTimeStamp *ts, UInt32 bus, UInt32 frames,
                                   AudioBufferList *ioData) {
    OSStatus st = gOrigAudioUnitRender ? gOrigAudioUnitRender(inUnit, flags, ts, bus, frames, ioData)
                                       : noErr;
    if (st != noErr || !ioData || ioData->mNumberBuffers == 0 || frames == 0) return st;

    AudioBuffer *buf = &ioData->mBuffers[0];
    if (!buf->mData || buf->mDataByteSize < 8) return st;

    NSUInteger bytesPerFrame = buf->mDataByteSize / frames;
    if (bytesPerFrame >= 4) {
        NSUInteger n = buf->mDataByteSize / 4;
        if (n > 0 && n <= 65536) {
            const float *f = (const float *)buf->mData;
            [[JVAudio shared] feedFloat:f count:n];
        }
    } else if (bytesPerFrame >= 2) {
        NSUInteger n = buf->mDataByteSize / 2;
        if (n > 0 && n <= 65536) {
            const int16_t *s = (const int16_t *)buf->mData;
            static float tmp[32768];
            NSUInteger m = n < 32768 ? n : 32768;
            for (NSUInteger i = 0; i < m; i++) tmp[i] = (float)s[i] * (1.f / 32768.f);
            [[JVAudio shared] feedFloat:tmp count:m];
        }
    }
    return st;
}

#pragma mark - AVAudioNode tap 采集

static void (*gOrigInstallTap)(id, SEL, AVAudioNodeBus, AVAudioFrameCount, AVAudioFormat *, AVAudioNodeTapBlock);

static void jv_installTap(id self_, SEL _cmd, AVAudioNodeBus bus, AVAudioFrameCount size,
                          AVAudioFormat *fmt, AVAudioNodeTapBlock block) {
    if (!block) { gOrigInstallTap(self_, _cmd, bus, size, fmt, block); return; }
    AVAudioNodeTapBlock wrap = ^(AVAudioPCMBuffer *buf, AVAudioTime *when) {
        block(buf, when);
        if (!buf || buf.frameLength == 0 || !buf.floatChannelData) return;
        float *d = buf.floatChannelData[0];
        if (!d) return;
        [[JVAudio shared] feedFloat:d count:buf.frameLength];
    };
    gOrigInstallTap(self_, _cmd, bus, size, fmt, wrap);
}

#pragma mark - AVAudioPlayer 电平兜底

static void (*gOrigUpdateMeters)(id, SEL);

static void jv_updateMeters(id self_, SEL _cmd) {
    gOrigUpdateMeters(self_, _cmd);
    if (![self_ isKindOfClass:NSClassFromString(@"AVAudioPlayer")]) return;
    AVAudioPlayer *p = (AVAudioPlayer *)self_;
    if (!p.isMeteringEnabled || !p.isPlaying) return;
    [p updateMeters];
    float db = [p averagePowerForChannel:0];
    if (db != db) return;
    float lin = powf(10.f, db / 20.f);
    float rms = powf(fminf(1.f, lin * 2.4f), 0.72f);
    [[JVAudio shared] feedMeterRMS:rms bass:rms];
}

void JVAudioInstall(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;

    struct rebinding rb;
    rb.name = "AudioUnitRender";
    rb.replacement = (void *)jv_AudioUnitRender;
    rb.replaced = (void **)&gOrigAudioUnitRender;
    int rc = rebind_symbols(&rb, 1);

    Class nodeCls = NSClassFromString(@"AVAudioNode");
    SEL tapSel = NSSelectorFromString(@"installTapOnBus:bufferSize:format:block:");
    Method tapM = nodeCls ? class_getInstanceMethod(nodeCls, tapSel) : NULL;
    if (tapM) {
        gOrigInstallTap = (void (*)(id, SEL, AVAudioNodeBus, AVAudioFrameCount, AVAudioFormat *, AVAudioNodeTapBlock))
                          method_getImplementation(tapM);
        method_setImplementation(tapM, (IMP)jv_installTap);
    }

    Class playerCls = NSClassFromString(@"AVAudioPlayer");
    Method meterM = playerCls ? class_getInstanceMethod(playerCls, @selector(updateMeters)) : NULL;
    if (meterM) {
        gOrigUpdateMeters = (void (*)(id, SEL))method_getImplementation(meterM);
        method_setImplementation(meterM, (IMP)jv_updateMeters);
    }

    NSLog(@"[Jiyin] audio installed: rebind=%d tap=%d meter=%d",
          rc, tapM != NULL, meterM != NULL);
}