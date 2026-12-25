# 季伯传感器 · 0.1.0

按进程屏蔽 CoreMotion 公共接口的总开关插件。目标 iOS 15.0–17.3.1 全系列机型，rootless / roothide 双引擎。

## 功能范围

| 开关位 | 屏蔽内容 |
| --- | --- |
| 总开关 | 关闭时全部放行，不做任何方法替换 |
| 陀螺仪 | `CMMotionManager` 的 gyro 可用/活跃/数据/启动/停止，`CMGyroData.rotationRate` |
| 加速度计 | accelerometer 全套 + `CMAccelerometerData.acceleration` |
| 磁力计 | magnetometer 全套 + `CMMagnetometerData.magneticField` |
| 设备运动 / 姿态 | deviceMotion 全套（含 `availableAttitudeReferenceFrames`）、`CMDeviceMotion.rotationRate`、`CMHeadphoneMotionManager`（AirPods 头部姿态） |
| 气压计 | `CMAltimeter` 相对/绝对高度可用性与启动停止 |
| 计步 | `CMPedometer` 可用性类方法、启动、停止、区间查询 |
| 运动状态 | `CMMotionActivityManager` 可用性、启动、停止、区间查询 |

另有独立的「同时作用于 SpringBoard」开关，默认关闭，避免屏幕旋转、抬起唤醒等系统行为异常。

> **「总开关」指的是插件层的屏蔽总闸，不是切断传感器硬件供电。** 未注入的进程、私有/底层传感器调用、`WKWebView` 的独立 WebContent 进程、ARKit 等融合路径不在覆盖范围。被屏蔽的 App 若不处理"传感器不可用"，可能出现等待、功能缺失或异常退出。

## 运行机制

1. 注入后逐条检查目标类 / 方法是否存在，再做完整签名校验：参数个数、返回类型编码、每个参数类型编码必须精确匹配。
2. 不匹配就跳过并计数（设置页可选「查看最近加载报告」看到 `missing` / `abi_skipped`），**不猜地址、不按系统版本硬编码偏移**。
3. 屏蔽实现是常量返回值（`NO` / `nil` / 零向量 / 空实现）。没有装任何转发 trampoline，因此不存在"转发类型写错导致 ABI 崩溃"的路径。
4. 原 IMP 在安装时单独保存。取消屏蔽时把原 IMP 装回去；**不信任 `method_setImplementation` 的返回值**，避免反复切换时把屏蔽实现误当原实现。
5. 状态未变化时不做任何替换。改设置后走 Darwin 通知即时生效（毫秒级），另有一条 10 秒兜底轮询防止通知在个别进程丢失。
6. 设置页每次写入都做「写后独立读回校验」，校验失败会明确提示，不把开关的视觉状态当成生效证明。

## 两种环境

同一包标识 `local.jibo.sensor`，两个环境不能同时安装。

| 包 | 包管理架构 | payload 布局 |
| --- | --- | --- |
| rootless 无根 | iphoneos-arm64 | `/var/jb/Library/...` |
| roothide 隐根 | iphoneos-arm64e | 相对越狱根的 `Library/...` |

根目录 `control` 的 `Conflicts` 已声明两者互斥，防止跨环境强装。

## 构建

```sh
# 无根
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

图标由 `resources.py` 在 `before-all` 阶段生成（纯 zlib 写 PNG，无需 Pillow）。
**必须在 make 之前生成**：`FINALPACKAGE=1` 在打包阶段已封印 bundle，之后再塞文件会让签名失效。

## 验证边界（重要）

已完成：
- 云端真实 Theos 编译（固定 RootHide Theos commit `8405d315`，Apple iPhoneOS SDK）
- Apple `codesign --verify --strict` 严格静态验签（主 dylib + 设置 bundle + 设置页二进制）
- Mach-O 结构校验：arm64 / arm64e 双切片、最低版本 15.0、链接 CoreMotion、`LC_DYLD_CHAINED_FIXUPS`、关键字符串真实存在于二进制
- 设置页资源解析校验：`NSPrincipalClass`、9 个开关键、图标尺寸
- 源码级静态契约 42 项

**未完成**：iPhone 真机安装、注入、设置页加载、传感器功能实测、全机型兼容。

CI 全绿只代表"能编译、结构和签名自洽"，不代表设备上不闪退，也不代表某个具体 App 的陀螺仪真的被拦住了。设备上的真实结果需要你自己测。

## 安装后如何测试

1. 保存可回退状态，停用其他同类传感器/注入插件。
2. 按环境选一个包安装，两者不要同时装。
3. 打开设置 → 季伯传感器：先只开总开关，再逐项验证。
4. 用一个明确依赖陀螺仪的功能测：如相机水平仪、赛车类游戏的方向控制、AR 测距。
5. 若功能仍正常，说明该 App 走的不是被覆盖的公共接口（见上文范围）。
6. 出问题：用越狱的禁用插件入口停用本包，再通过包管理器卸载。不要手删系统文件。

## 卸载

包管理器卸载即可。卸载后已运行的 App 需要重启才会恢复原方法实现（进程内的替换随进程结束消失）。