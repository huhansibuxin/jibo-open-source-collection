# 季伯归类（JBPrefsOrganizer）

设置 App 根页归类插件：把第三方插件、App Store 应用、系统应用的设置入口分别收进「插件 / 应用 / 系统应用」三个二级页，根页只留一个归类入口。点进二级页里的任意一行，仍然是该插件 / 应用自己的设置页，开关和状态完全不受影响。

适配 iOS 15.0 – 17.3.1，rootless（无根）与 roothide（隐根）双包。

## 实现思路

原版 SettingsRevamp 的做法是：注入设置进程（`com.apple.Preferences`），在系统加载完第三方设置入口之后重排 `PSSpecifier` 数组，再用自建控制器接管分类页。本插件沿用同一套思路，但换了一条更省事的判定线。

1. **挂载时机**：`PSUIPrefsListController` / `PSUIPrefsRootController` 的 `viewWillAppear:`、`reloadSpecifiers`，外加运行时判空后手动挂 `_loadThirdPartySpecifiersWithCompletion:`。第三方入口是异步补进来的，所以延迟 0.15s 和 0.7s 各整理一次，靠 `jboMarker` 标记做幂等，不会重复搬。
2. **分类判定**：只处理 `PSLinkCell` 且带 `detail` 的入口，用 `[NSBundle bundleForClass:detail].bundlePath` 反查来源：
   - 含 `/Library/PreferenceBundles/` → 插件（rootless 的 `/var/jb/…` 同样命中）
   - 含 `/System/Library/` → 系统应用
   - 含 `/Containers/` 或 `/Applications/` → App Store / 用户应用
   没有 `detail` 的老插件，退回读 `bundle` / `bundlePath` / `path` 属性。
3. **搬运**：命中的 specifier 原对象直接搬进分类控制器缓存，不新建入口，所以 `detail` 还在，push 进去就是原设置页；根页插入一个分组 + 最多三行入口，位置按 `JBOPosition` 放 Apple 账户组之后或列表末尾。搬空的分组头会被清掉，不留灰条。
4. **还原**：关掉「启用归类」后不再整理，设置 App 下次重建根页即恢复原样；面板里的「恢复默认设置」会清空全部键并通知重载。

## 可配置项（设置 → 季伯归类）

| 配置 | 键 | 默认 |
| --- | --- | --- |
| 启用归类 | `JBOEnabled` | 开 |
| 插件归类 | `JBOGroupTweaks` | 开 |
| 应用归类 | `JBOGroupApps` | 开 |
| 系统应用归类 | `JBOGroupSystem` | 关 |
| 插件分组标题 | `JBOTweakTitle` | 插件 |
| 应用分组标题 | `JBOAppsTitle` | 应用 |
| 系统应用分组标题 | `JBOSystemTitle` | 系统应用 |
| 入口位置 | `JBOPosition` | 0 最上方 / 1 最下方 |
| 标题显示数量 | `JBOShowCount` | 开 |

偏好 suite：`com.jiboteng.prefsorganizer`；刷新通知：`com.jiboteng.prefsorganizer/reload`。

## 目录结构

```
JBPrefsOrganizerTweak/
├── Makefile                    # rootless=arm64，roothide=arm64+arm64e
├── control                     # com.jiboteng.prefsorganizer
├── JBPrefsOrganizer.plist      # 注入过滤：com.apple.Preferences
├── JBPrefsOrganizer/
│   ├── Tweak.xm                # hook 安装 + 通知监听
│   ├── JBOrganizer.m           # 分类判定与重排
│   ├── JBControllers.m         # 三个分类页控制器
│   ├── JBCommon.m              # 偏好读取 / jbroot 路径
│   ├── JBOPrefsPrivate.h       # Preferences 私有头补充声明
│   ├── JBPrefsRootListController.m
│   └── JBPrefsOrganizer.entitlements
├── Resources/                  # Root.plist、Info.plist、三个分类图标
└── layout/Library/PreferenceLoader/Preferences/   # 设置入口与图标
```

## 出包（GitHub Actions）

推送到 GitHub 仓库后，Actions 里的 `Build 季伯归类 Deb` 会按矩阵各跑一次 macOS runner：

- `rootless` → `季伯归类-0.1.0-测试-无根.deb`
- `roothide` → `季伯归类-0.1.0-测试-隐根.deb`

流程是 clone roothide/theos、链接 Xcode 自带 SDK、`make package ARCHS="arm64 arm64e"`、解包重签（dylib 空签、偏好包二进制带 entitlements、过滤 plist 转二进制）、按中文名重命名，产物在 Actions 运行页的 Artifacts 里下载。

手动触发：仓库 Actions → Build 季伯归类 Deb → Run workflow。

## 已知限制

- 依赖 `PSUIPrefsListController` 等私有类与方法，iOS 大版本改动可能失效；已按 15.0 – 17.3.1 的类名与方法名实现，并对私有方法做了运行时判空。
- 只在设置根页整理，不改「通用」等二级页内部顺序。
- 尚未真机验证；首次安装后如果根页没变化，先杀掉设置 App 重开。
