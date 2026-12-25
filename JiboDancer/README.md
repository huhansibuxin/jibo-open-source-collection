# 季伯桌面舞者 JiboDancer

程序化矢量人形动画 SpringBoard 插件。

## 功能
- **四种舞风**：0 律动 / 1 机器人 / 2 迪斯科 / 3 狂欢（腰部律动 + 肩臂腿全联动 + 节拍压缩）
- **交互**：拖动改位置、单击让舞者起跳一下、双击切换舞风
- **自动乱蹦**：每 5 秒在桌面安全区随机换位（可关）
- **设置页**：启用 / 自动乱位 / 轻点跳跃 / 舞风 / 尺寸 60–360 / BPM 40–220 / 不透明度，改完即时生效

## 构建
GitHub Actions（macOS 15 + Apple iOS SDK + pin 住的 RootHide Theos）分别执行：

```sh
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

产物：仓库 Actions 里 `JiboDancer-<run id>` artifact，或同名 `ci-<run id>` 分支，含
- `JiboDancer_1.0.0_rootless.deb`（iphoneos-arm64）
- `JiboDancer_1.0.0_roothide.deb`（iphoneos-arm64e）
- `JiboDancer_source.zip`、两份 `*-build.log`、`toolchain.txt`、`SHA256SUMS`

## 架构
| 文件 | 作用 |
|---|---|
| `src/JBDEntry.m` | SpringBoard 注入 constructor，延迟 1s 启动 |
| `src/JBDConfig.m` | CFPreferences 读写 + 首启播种默认值 + Darwin 通知广播 |
| `src/JBDChoreo.h/.m` | 纯函数编舞：JBDPose 各关节角度，按 style/时间/BPM 求值 |
| `src/JBDFigure.m` | JBDDancerView：CADisplayLink 逐帧把 pose 画成 CAShapeLayer 骨架 |
| `src/JBDWindow.m` | JBDDancerController：透明高 level UIWindow、手势、乱位定时器、偏好热更新 |
| `src/JBDSettings.m` | PreferenceLoader 设置页 |
| `JiboDancer.plist` | Theos 打包所需的 MobileLoader 过滤（根目录 + layout 内各一份） |

## 状态
**构建候选。** iOS 15.0–17.3.1 全系列机型是目标范围。CI 成功仅代表编译与打包通过；
尚未验证：真机安装、桌面窗口层级与图标遮挡关系、手势与拖动、锁屏/横屏、长时间续航、arm64e 实机表现。