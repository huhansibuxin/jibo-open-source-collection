#ifndef JBS_ACTIONS_H
#define JBS_ACTIONS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class JBSQuickAction;

/* 某个 URL scheme 是否至少有应用能处理。
 * SpringBoard 里带 no-sandbox，不受 LSApplicationQueriesSchemes 限制。 */
BOOL JBSSchemeIsAvailable(NSString *scheme);

/* 执行动作：handler 优先，否则按 urlSchemes 顺序逐级尝试。 */
BOOL JBSRunQuickAction(JBSQuickAction *action);

/* 面板展开时在后台把自定义槽的「显示名」解析成 bundle id，
 * 点下去才能直开。主线程不参与。 */
void JBSWarmCustomTargets(void);
/* 注销（按 RespringMode 走软重载 / killall SpringBoard / ldrestart） */
void JBSRespringNow(void);

/* 自定义槽显示 App 真实图标：填了 App（bundle id / 已解析的名字）就返回它的图标，
 * 链接或解析不到返回 nil。只查缓存，不枚举，可在主线程调。 */
UIImage * _Nullable JBSAppIconForCustomSlot(NSString *ident);

/* 默认动作集，受偏好开关过滤。 */
NSArray<JBSQuickAction *> *JBSDefaultQuickActions(void);

/* ---- 面板里的滑条：音量 / 亮度 ----
 * 音量走 AVSystemController 的 "Audio/Video" 通道（和控制中心那根条是同一份
 * 系统状态）；亮度读写 UIScreen.brightness。读不到就返回 NO，行视图据此
 * 决定要不要把滑条画成有值的样子。 */
BOOL JBSVolumeGet(float *out);
BOOL JBSVolumeSet(float v);
float JBSBrightnessGet(void);
void JBSBrightnessSet(float v);

/* 行内实时状态：给手电/静音/录屏那几行在行尾写"开/已静音/录制中"。 */
BOOL JBSTorchIsOn(void);
BOOL JBSSilentIsOn(void);
BOOL JBSRecordingIsOn(void);

NS_ASSUME_NONNULL_END

#endif /* JBS_ACTIONS_H */