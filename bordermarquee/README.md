# 季伯边框跑马灯（BorderMarquee）

屏幕内边缘四周跑马灯带越狱插件。灯带紧贴屏幕内边缘，圆角跟随屏幕曲率，沿四周循环滚动；覆盖层不拦截任何触控，不遮挡桌面与 App 的正常操作。

## 效果

- **彩色渐变**：彩虹渐变沿屏幕四边描边，圆点灯珠顺时针循环滚动。
- **呼吸灯**：单色灯珠，透明度缓慢呼吸起伏，可选 11 种预设颜色。
- **追光流星**：单颗高亮灯珠沿边框追逐环绕，带强光晕拖尾。
- **霓虹灯**：连续灯管 + 强辉光，明暗缓慢脉动。
- **氛围灯**：低亮度大范围柔色散晕，极缓慢起伏。
- **爆闪灯**：连续灯条高速硬切通断闪烁。
- **流水灯**：调色板各色灯珠依次环绕流转。
- **长短流水**：长珠、短珠交替排布，沿边框流转，颜色随流水调色板。
- **全屏爆闪**：整圈连续灯环高速硬切通断，强辉光。
- **常亮静止**：整圈连续灯环静态常亮，不滚动、不起伏。

## 可配置项（设置 → 季伯边框跑马灯）

| 配置 | 键 | 范围 / 取值 |
| --- | --- | --- |
| 启用跑马灯 | `BMEnabled` | 开 / 关 |
| 灯光模式 | `BMMode` | 0 彩色渐变，1 呼吸灯，2 追光流星，3 霓虹灯，4 氛围灯，5 爆闪灯，6 流水灯，7 长短流水，8 全屏爆闪，9 常亮静止 |
| 灯带宽度 | `BMWidth` | 1.0 – 12.0 pt |
| 滚动速度 | `BMSpeed` | 0.0（慢）– 1.0（快） |
| 单色 / 流星颜色 | `BMColor` | 0 青蓝 / 1 红 / 2 橙 / 3 黄 / 4 绿 / 5 蓝 / 6 紫 / 7 粉 / 8 青 / 9 白 / 10 玫红 |
| RGB 自定义色 | `BMCustomColor` / `BMColorR` / `BMColorG` / `BMColorB` | 开关 + 三色 0 – 255，开启后覆盖预设颜色 |
| 彩虹渐变 | `BMGradRainbow` | 开 = 彩虹；关 = 起止两色渐变 |
| 渐变起止色 | `BMGradStart` / `BMGradEnd` | 0 青蓝 / 1 红 / 2 橙 / 3 黄 / 4 绿 / 5 蓝 / 6 紫 / 7 粉 / 8 青 / 9 白 / 10 玫红 |
| 整体亮度 | `BMBrightness` | 0.2 – 1.0，容器透明度倍率 |
| 呼吸频率 | `BMBreathSpeed` | 0.0（慢）– 1.0（快），独立于滚动速度 |
| 滚动方向 | `BMDirection` | 0 顺时针，1 逆时针 |
| 光点长度 | `BMBeadSize` | 2.0 – 12.0 pt |
| 灯珠间隙 | `BMBeadGap` | 2.0 – 12.0 pt |
| 离屏边距离 | `BMEdgeInset` | 0.0 – 8.0 pt |
| 顶部避让 | `BMTopInset` | 0.0 – 40.0 pt，顶部额外内缩以避让灵动岛 / 刘海 |
| 边框整体缩放 | `BMScale` | 0.5 – 1.0，围绕屏幕中心等比缩放灯环 |
| 圆角半径 | `BMCornerRadius` | 0 = 跟随屏幕曲率自动，8 – 40 pt 固定 |
| 灵动岛自动避让 | `BMAutoNotch` | 开：识别灵动岛机型并自动顶部内缩；手动内缩优先 |
| 状态暂停滚动 | `BMPauseOnState` | 开：充电 / 通知状态下暂停滚动，保留呼吸或静态 |
| 光晕强度 | `BMGlow` | 0.0 – 1.0 |
| 点亮条件 | `BMTrigger` | 0 常亮，1 仅充电时，2 通知提醒 |
| 通知点亮时长 | `BMNotifySeconds` | 1 – 15 秒 |
| 通知提醒颜色 | `BMNotifyColor` | 0 青蓝 / 1 红 / 2 橙 / 3 黄 / 4 绿 / 5 蓝 / 6 紫 / 7 粉 / 8 青 / 9 白 / 10 玫红 |
| 充电电量进度环 | `BMShowProgress` | 开 / 关（充电时沿边框显示电量环） |
| 显示范围 | `BMScope` | 0 全部界面，1 仅主屏，2 仅锁屏 |
| 全屏 App 自动隐藏 | `BMFullscreenHide` | 开：进入游戏 / 视频等前台 App 时隐藏灯带，回主屏恢复 |
| 夜间定时熄灭 | `BMNightEnabled` | 开 / 关 |
| 夜间降亮保留微光 | `BMNightDim` | 开：夜间时段不熄灭，降为约 0.35 微光；关：夜间全灭 |
| 夜间开始 / 结束 | `BMNightStart` / `BMNightEnd` | 0 – 23 时（支持跨零点） |
| 低电量红色提醒 | `BMLowPowerFlash` | 开 / 关（电量 ≤ 20% 红色快闪） |
| 流水灯配色方案 | `BMFlowScheme` | 0 全彩，1 暖色，2 冷色，3 荧光（仅流水模式） |
| 充电进度环配色 | 内置 | ≤20% 红，≤55% 黄，其余绿 |

设置面板提供「恢复默认设置」按钮，并按当前模式 / 触发场景条件隐藏无关行。

偏好 suite：`com.jiboteng.bordermarquee`。

## 触发与功耗

- **常亮**：解锁且背光亮起时常亮。
- **仅充电时**：接入电源（充电 / 充满）才点亮。
- **通知提醒**：收到新通知横幅后点亮，保持设定时长后自动熄灭。
- 锁屏 / 息屏自动隐藏并停止渲染；渲染由 CAAnimation 驱动（渲染服务合成），不使用 CADisplayLink、不定时器重绘。
- 覆盖层 `userInteractionEnabled = NO`，`hitTest:` 返回 `nil`，触控完全穿透。

## 兼容性

- 系统：iOS 15.0 – 17.3.1（`TARGET 15.0`，control `firmware >= 15.0`、`<< 17.3.2`）。
- 架构：rootless 包单 `arm64`；roothide 包 `arm64 + arm64e` 双切片，arm64e 保持 clang 11 原生子类型（caps 0x2），不伪造能力位。设置包（PreferenceBundle）跟随同一套架构，roothide 下同样带 arm64e 切片，避免 arm64e 设备 Preferences 进程拒绝加载。
- 注入：仅 SpringBoard（`com.apple.springboard`）。

## 本地打包

```bash
export THEOS=~/theos

# 无根 rootless
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根 roothide
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

产物在 `packages/`，命名：

- `季伯边框跑马灯-0.4.5-测试-无根.deb`
- `季伯边框跑马灯-0.4.5-测试-隐根.deb`

## 目录结构

```
BorderMarqueeTweak/
├── Makefile                          # 双引擎打包规则
├── control                           # deb 元信息
├── BorderMarquee.plist               # Substrate 注入过滤（SpringBoard）
├── BorderMarquee/
│   ├── Tweak.xm                      # SpringBoard dylib：灯条渲染 + 状态机
│   ├── BMPrefs.h / BMPrefs.m         # 偏好读取（suite com.jiboteng.bordermarquee）
│   ├── BorderMarqueePrefListController.h/.m
│   └── BorderMarquee.entitlements
├── Resources/                        # 设置 bundle 资源（Root.plist / Info.plist / 图标）
└── layout/Library/PreferenceLoader/Preferences/BorderMarquee.plist
```

## 调试日志

SpringBoard 侧日志写到 `/var/mobile/Library/BorderMarquee/debug.log`。

## 已知兜底说明

- 通知横幅识别按视图层级类名包含 `Banner` / `NotificationBanner` 跨版本匹配；息屏按锁屏状态推断，无可见窗口时直接不附着。
- **启动时序**：dylib 注入后只注册定时器与观察者，延迟 2.5s 等 SpringBoard 完成启动后再首轮轮询；ctor 阶段不触碰任何私有控制器（早期版本过早调用 `SBBacklightController sharedInstance` 会触发 `BLSHBacklightHost` 初始化崩溃，已移除）。
- SpringBoard 侧 dylib 不使用 block、不使用静态 CFString 字面量：选择器 `sel_registerName`，字符串运行时构造，定时器 target/selector，动画走 CAAnimation。

## 暂未纳入（受私有 API / 稳定性限制）

下列方向需要触碰 SpringBoard 私有控制器、音频电平或勿扰状态接口，在启动期过早初始化曾触发过 SIGTRAP 崩溃，因此本版暂不实现，待后续在隔离hook 下单独验证：

- 音乐律动：读取播放音频电平 / 节拍驱动亮度起伏。
- 静音 / 勿扰 / 闹钟 / 计时状态联动变色。
- 按通知来源 App 包名映射不同颜色。
- 无操作闲置超时熄灭（需私有空闲计时器接口）。
- 彩虹色相沿四边循环流转（渐变层色相动画）。
- 灯条首尾淡出衔接（路径两端透明度渐变掩码）。
- 双色交替 / 彗星拖尾新模式（需第二个颜色偏好，方案待定）。
- 深浅色模式自适应灯色（需 traitCollection 真机验证）。
- 分时段多套配色方案。
- 暗光环境自动降亮（需读取私有背光亮度接口）。
- 设置面板英文本地化。
