# 季伯（xiaohuoche1）开源合集镜像

本仓库是 GitHub 用户 [xiaohuoche1](https://github.com/xiaohuoche1)（季伯腾）公开越狱插件与工具的源码镜像，共收录 32 个仓库，便于集中检索、研究与功能借鉴。

- 镜像方式：git clone --depth 1 后去除各自 .git，作为普通源码目录提交；每个目录保留上游克隆时的完整工作树。
- 上游与提交：下表 commit 为克隆时的上游 HEAD（短 SHA），上游链接为 https://github.com/xiaohuoche1/<目录名>。
- 明确**未收录**：jibo-repo（APT 软件源仓库，非软件本体）、Touch-Viz（与本仓库体系重叠的触摸可视化项目）、JiboTouchViz（季伯触影，基于 Touch-Viz 二次开发）。上游共 35 个公开仓库，35 - 3 = 32。
- 说明：- 是上游真实仓库名（时间卡片旧仓 / WeatherClock 旧版）；yetai 上游为空仓库（无提交），yetaiboli 仅有 README。JiboTrail 等仓库内含较大 zip 归档（单文件最大约 59MB），系上游原样内容。

## 仓库清单

| 目录 | 功能说明（上游 description） | 上游 commit |
| --- | --- | --- |
| -（目录名为短横线） | 时间卡片旧仓，内容标题「时间卡片」（WeatherClock 旧版） | `deb6d5b` |
| [bordermarquee](bordermarquee) | 季伯灯 BorderMarquee tweak | `7215126` |
| [camreplace](camreplace) | 拍照替换 —— 用相册素材替换摄像头画面（iOS 15.0–17.3.1 越狱插件） | `2375bd0` |
| [clearbanner-tweak](clearbanner-tweak) | （无描述） | `823da62` |
| [deepal-ui-android-builder](deepal-ui-android-builder) | Private build workspace for local Deepal-style single-page Android interface | `0ce22bd` |
| [hongguopip](hongguopip) | 红果小窗 JiboPiP —— 红果短剧悬浮球一键小窗 | `5f65b9e` |
| [JBPrefsOrganizer](JBPrefsOrganizer) | 季伯归类 — 设置页归类越狱插件（rootless / roothide） | `3f64b60` |
| [JBPrefsOrganizer2](JBPrefsOrganizer2) | 季伯归类 1.0.0-test (PO2 skeleton + bundle path classification) | `bce5211` |
| [jibobatteryicon](jibobatteryicon) | 季伯电池图标 local.jibo.batteryicon — iOS 越狱电池图标插件（rootless/roothide 双引擎，iOS15-17.3.1），GitHub Actions 构建 | `0c66be4` |
| [JiboCleaner](JiboCleaner) | 季伯清道夫 — 扫描全部 ipa / deb / App 缓存 / 系统缓存 / 日志 / 临时文件，分组多版本，一键清理。TrollStore 直接安装。 | `c76c74b` |
| [JiboDancer](JiboDancer) | 季伯桌面舞者 JiboDancer — 桌面上乱蹦的人形跳舞插件（骨架动画 / 4 舞风 / 拖动 / 设置页），iOS 15.0–17.3.1 rootless + roothide | `b2b7a37` |
| [jibodao](jibodao) | （无描述） | `548c3f2` |
| [JiboDeb](JiboDeb) | 季伯导出 — 把已安装的插件反向打成 .deb（SwiftUI + CI 真 SDK 编译） | `f4e1838` |
| [JiboDeskDancer](JiboDeskDancer) | 季伯桌面舞者 — SpringBoard 桌面上跳舞的小人 | `be3f981` |
| [jibofamily](jibofamily) | 季伯全家桶 prefs bundle | `c0663ec` |
| [Jibofengniao](Jibofengniao) | 蜂鸟超速屏蔽 — 蜂鸟众包 GPS 超速判定与上报拦截（rootless + roothide） | `ef0ad96` |
| [JiboMonitor](JiboMonitor) | 季伯监控 - 逐应用/逐插件查看发热、内存、存储、耗电、流量，支持一键扫描与进程保护 | `5829b4e` |
| [JiboQuick](JiboQuick) | 季伯快捷 — 桌面边缘短柄 + 环形快捷菜单（扫码/付款码/乘车码/剪贴板/截屏），rootless + roothide | `2e57a72` |
| [JiboSensor](JiboSensor) | 季伯传感器 — iOS 15.0–17.3.1 陀螺仪/传感器进程级开关（rootless + roothide） | `4be225a` |
| [JiboSileoTranslate](JiboSileoTranslate) | 季伯 sileo 翻译 — experimental one-tap Chinese reader for Sileo package depictions, iOS 15.0–17.3.1 target; rootless / RootHide | `a14e643` |
| [JiboSplit](JiboSplit) | 季伯分屏 | `f18d62f` |
| [JiboSplit2](JiboSplit2) | 季伯分屏 2 — 边缘短柄呼出，上下分屏 / 悬浮小窗 / 全屏三种模式（rootless + roothide） | `e53aec1` |
| [JiboTrail](JiboTrail) | 季伯轨迹 触摸轨迹指示器 tweak | `6e55af9` |
| [JiyinViz](JiyinViz) | 季音 频谱 — 抖音实时 3D 方块频谱可视化（TrollFools 注入 · iOS 15.0–17.3.1 · 超清 GLES2 解析抗锯齿） | `9ec808e` |
| [liquidass](liquidass) | 季伯液态 ios 27（原公开 fork 转私有源码库） | `dd4319f` |
| [LockClear](LockClear) | 季伯一键清通知 · 季伯腾 · iOS 15.0–17.3.1 · Theos Rootless / RootHide | `ba4a599` |
| [WeatherClock](WeatherClock) | 季伯 时间卡片 WeatherClock 2.4.0 — 接入苹果系统天气同源 (WeatherKit) · rootless + roothide · iOS 15.0–17.3.1 | `74dd194` |
| [wechat-liquid-glass-8081](wechat-liquid-glass-8081) | Experimental iOS 27 Liquid Glass visual tweak for WeChat 8.0.81, with rootless and roothide builds. | `9617f0b` |
| [WeChat_LiquidGlass](WeChat_LiquidGlass) | 微信液态玻璃主题（原公开 fork 转私有源码库） | `ee4be77` |
| [WeChatLiquidTheme](WeChatLiquidTheme) | 微信液态主题 - iOS 27 风格液态玻璃微信主题（作者 季伯腾） | `7a14c90` |
| [yetai](yetai) | （无描述） | `-` |
| [yetaiboli](yetaiboli) | （无描述） | `3f00c56` |

## 备注

- 各子目录为该插件/工具自己的完整项目（可能是 Theos 工程、SwiftUI 工程或脚本集合），源码结构与上游一致，未做改动、未做编译验证。
- 本仓库仅作研究与二次开发参考；各项目版权与许可归原作者所有，上游多数仓库未声明 License，转载或商用前请自行确认授权。
