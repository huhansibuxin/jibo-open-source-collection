# 季伯电池图标 0.1.0-test3

作者：季伯腾。按用户上传的电池造型重绘：左侧双圆头、白色描边、绿色电量填充。

- 这是针对已撤回 test1 的静态修订候选：注入库移除了 `JBLayerSnapshot` 等自定义 Objective-C 类注册；这只降低了同类加载阶段风险，不等于已在设备上证明修复。
- 旧版 test1 已撤回，不要与本候选叠装；安装前确认安全模式已经解除。
- RootHide / 隐根：选文件名含 `roothde隐根` 的包。
- 普通 rootless / 无根：选文件名含 `rootless无根` 的包。
- 两者同一 Package ID，二选一，不要叠装。当前包只放行 iOS 16.x；已知用户设备 iPhone 14 Pro Max / iOS 16.5 / RootHide，应选隐根。
- 先停用其他电池美化插件，再在 Sileo / Zebra 打开对应 DEB 安装，由包管理器重启桌面一次。App 内未刷新时完整退出该 App 再打开。
- 系统「设置 → 季伯电池图标」有启用开关。开关通过 Darwin 通知刷新已识别的电池视图，不要求每次注销。
- 异常或进入安全模式时，用包管理器卸载本插件；不要连续强制重启桌面，也不要手动删除 jbroot 下的文件。

## 功能与边界

- 只替换状态栏电池，不改信号格、4G / 5G、真实电量、充放电或电池策略。
- 直接使用原生电池视图的 `chargePercent`。零电量不填充；未知或无效读数保留原生图标，不伪造默认电量。
- 充电时，绿色电芯整体以约 1.05 秒周期做柔和的“一缩一放”脉冲；拔掉充电后停止动画并恢复 1 倍大小。
- 白边、绿芯固定配色，不显示数字、充电闪电，也不随低电量模式变黄。白色背景上白边对比度较低，这是当前按参考图制作的样式。
- 通过 UIKit/SpringBoard 注入过滤匹配 UI 进程；视图的祖先须为状态栏。原生方法签名、三种基本图层任一不符合预期则不替换。
- 不扫描其他应用文件，不联网，不申请系统隐私权限，不改系统 App 或 TCC。

## 构建

源码提供标准 Theos 入口：

```sh
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

隐根需要支持 roothide scheme 的 Theos 工具链。不可用不支持 arm64e 的 clang/lld 后手改 Mach-O 架构头。

本次实际发布包使用原生 Apple/Swift clang 17、Apple ld64、ldid 构建，`arm64 + arm64e (0x80000002)` 双切片，SDK 16.4，chained fixups、真实 ad-hoc 签名。二进制 minOS 15.0 不代表本包已支持 iOS 15；DEB 的依赖限定为 16.x。

此环境可复跑：

```sh
python3 tools/prepare.py
python3 tools/build.py
python3 tools/verify.py
python3 tools/preview.py
```

默认工具链/SDK缓存路径见 tools/apple_clang.sh、native_run.sh、build.py；可用 `JB_GLIBC/JB_TOOLCHAIN/JB_SWIFT_ROOT/JB_SDK/THEOS/JB_BUILD` 覆盖。工具链二进制与 SDK 不包含在源码 ZIP 内。

## 已完成验证

- `-Wall -Wextra -Werror` 双架构编译；未采用改架构头的方式。
- 最终 DEB 读回：769 项检查，8 个 Mach-O 切片，140 个 SHA-256 代码页；注入动态库的 `__objc_classlist` 为空，未注册本插件自定义类。控制字段、安装路径、加载项、图层资源/偏好入口与源文件一致。另有 4 类畸变反例均被验证器拒绝。
- C 几何测试：普通与 UBSan-trap 各 100000 案例 / 1000097 断言通过。只验证几何，不模拟 UIKit。
- `JiboBatteryPrefs` 是独立设置 bundle，仍包含设置控制器类；它不属于 SpringBoard 注入动态库，不能据此推导注入库完全没有 Objective-C 类。
- 浏览器预览使用实际 C 路径表生成的相同矢量轮廓，是示意图，**不是装机截图**。
- 独立源审查及修订记录在 review/；仅适用于各自记录的 SHA 快照，不等于设备运行签核。

- **尚未安装、注入、重启桌面或进行 iOS 真机验证。** 此版是可安装测试候选，不宣称设备已生效，也不宣称已经证明安全模式崩溃修复。
