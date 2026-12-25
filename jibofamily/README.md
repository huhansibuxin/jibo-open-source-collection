# 季伯全家桶（JiBo Family）

五个插件合成一个包：设置里只留一个「季伯全家桶」图标，进去是五行模块入口，点哪行进入哪个模块原有的设置页。

## 包含模块

| 行 | 模块 | 包名 | 版本 | 设置页来源 |
|---|---|---|---|---|
| 季伯电池 | 季伯电池图标 | `local.jibo.batteryicon` | 1.1.1 | 纯 plist 页（复制为 `BatteryRoot.plist`） |
| 液态玻璃 | 季伯液态 ios 27 | `com.jiboteng.jiboyetai` | 2.0 | `LiquidAssPrefs.bundle` → `LGPRootListController` |
| 时间卡片 | WeatherClock | `com.jiboteng.weatherclock` | 2.4.6 | `WeatherClockPrefs.bundle` → `WeatherClockPrefListController` |
| 跑马灯 | 季伯灯 | `com.jiboteng.bordermarquee` | 0.4.27 | 纯 plist 页（复制为 `MarqueeRoot.plist`） |
| 灵动岛 | 季伯岛 | `com.jiboteng.jibodao` | 1.0.43 | `JiBoDaoPrefs.bundle` → `JBDPrefListController` |

各模块偏好域与开关 key 完全不变，单独安装时的设置升级后原样保留。

## 原理

`JiBoFamily/JBFamilyRootListController.m`

- 根页面用代码建 specifier：分组标题 + 五个 `PSLinkCell`（带模块图标）+ 关于分组。
- 点击行时分两种处理：
  - 有设置包的模块：`NSBundle bundleWithPath:` 打开同目录的兄弟设置包并 `load`（失败时 `dlopen` 兜底），拿到它的 `PrincipalClass` / 指定类，直接 push，页面代码零改动。
  - 只有 plist 的模块：把原来的 `items` 数组复制进本包（`BatteryRoot.plist` / `MarqueeRoot.plist`），用 `JBPlistPageController` 渲染；按钮动作仍由模块自带的 `*PrefsActions.dylib`（注入 com.apple.Preferences，把方法加到 `PSListController`）处理。

## 目录

```
build.sh                 # 本机双切片编译设置包（arm64 clang-11 + arm64e clang-17 → fat）
pack.sh                  # 用五个已交付 deb 重组，出 无根 / 隐根 两个总包
Makefile                 # theos 工程（可选，CI 用）
layout/                  # 唯一入口 plist
JiBoFamily/              # 设置包源码、子页面 plist、行图标、全家桶图标
tools/make_fat.py        # 双切片合并
packages/                # 产物
```

## 出包

```bash
bash build.sh                        # 编 build/JiBoFamilyPrefs
bash pack.sh rootless                # packages/季伯全家桶-1.0.0-测试-无根.deb
bash pack.sh roothide                # packages/季伯全家桶-1.0.0-测试-隐根.deb
```

`pack.sh` 会：解包五个模块 deb → 删掉它们各自的 `PreferenceLoader/Preferences/*.plist` 和旧图标 → 放入全家桶设置包与唯一入口 → 写 `Conflicts`/`Replaces` 与 postinst（刷 Preferences、把 dylib 铺到各加载器扫描目录）→ 打包。

## 注意

- 设置包必须 `arm64 + arm64e` 双切片（Preferences 进程 dlopen 只认 arm64e，arm64 会报 `have 'arm64', need 'arm64e'`）。`build.sh` 已按此产出，`make_fat.py` 校验 subtype：arm64=0、arm64e=0x80000002。
- 改完设置需注销（respring）生效。
- 以后单独更新某个模块，要么重跑 `pack.sh` 出新的全家桶，要么先卸载全家桶再装模块包。
