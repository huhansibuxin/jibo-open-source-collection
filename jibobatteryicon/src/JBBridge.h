#ifndef JB_BRIDGE_H
#define JB_BRIDGE_H

#include <stddef.h>

/* Preferences 进程内的桥：由 JBSupport.m 实现，供自定义格子控件读偏好 / 写偏好 / 刷新页面 */
#ifdef __cplusplus
extern "C" {
#endif

int JBBridgeReadInt(const char *key, int fallback);
double JBBridgeReadNumber(const char *key, double fallback);
void JBBridgeReadString(const char *key, char *out, size_t outSize, const char *fallback);
void JBBridgeWriteInt(const char *key, int value);
void JBBridgeWriteBool(const char *key, int value);
void JBBridgeWriteNumber(const char *key, double value);
/* 写字符串偏好（通用桥接，供设置页文本类偏好使用）。 */
void JBBridgeWriteString(const char *key, const char *value);
void JBBridgeCommit(void);
void JBBridgeSync(void);
void *JBBridgeControllerRaw(void);
void JBBridgeLog(const char *fmt, ...);

/* hub 分组主页 / 电池·信号子页切换（同一 PSListController 内换 specifiers）。
 * page: 0=分组主页, 1=电池图标, 2=信号图标；3/4=WiFi/蜂窝（后期，当前不切换）。 */
void JBSSwitchPage(int page);

/* cellForRow / willDisplayCell / sweep 渲染钩子把当前 PSListController 回传，
 * 不依赖 viewWillAppear（PSListItemsController 可能重写它，导致 JBSController 为 nil）。 */
void JBSSetControllerRaw(void *controller);

/* cellForRow 钩子调用：系统若延迟/重载主 plist 导致 specifiers 与当前 jbPage 不符，
 * 异步重新筛选应用，保证 hub/电池/信号三页不被完整 45 项覆盖。 */
void JBSEnsureFiltered(void *controller);

#ifdef __cplusplus
}
#endif

#endif
