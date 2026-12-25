// JVAudio.h — 音频实时分析（进程内 AudioUnit 采集 → FFT → 64 频带）
//
// 采集优先级：
//   1. AudioUnitRender 符号 hook（抖音播放走 AudioUnit，能拿到真实 PCM）
//   2. AVAudioEngine installTap（若走 AVAudioEngine）
//   3. AVAudioPlayer updateMeters（兜底，只有总音量）
// 三条路都失败也不崩：没有数据时模型自动静默衰减，UI 显示为静止状态。
//
// 作者：季伯腾
#ifndef JV_AUDIO_H
#define JV_AUDIO_H

#import <Foundation/Foundation.h>

#define JV_AUDIO_BANDS 64

@interface JVAudio : NSObject

+ (instancetype)shared;

// 声卡是否在出声
@property (nonatomic, readonly) BOOL active;
// 0..1 总能量
@property (nonatomic, readonly) float level;
// 0..1 低频
@property (nonatomic, readonly) float bass;

// 取 64 个频带（0..1）。线程安全，可在渲染线程调用。
- (void)copyBands:(float *)out count:(NSUInteger)count;

// 采集线程写入（任意线程）
- (void)feedFloat:(const float *)samples count:(NSUInteger)count;
- (void)feedMeterRMS:(float)rms bass:(float)bass;

// 由显示链路以固定节奏驱动 FFT
- (void)computeSpectrum;

- (void)reset;

@end

// 安装 hook。幂等；在进程里只装一次。
void JVAudioInstall(void);

#endif