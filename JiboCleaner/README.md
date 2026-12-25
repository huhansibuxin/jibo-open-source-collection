# 季伯清道夫 JiboCleaner

扫一遍整个设备，把能删的东西都列出来。

## 扫什么

| 类别 | 内容 |
|---|---|
| **IPA 安装包** | 全盘 `.ipa`，解析 `Payload/*.app/Info.plist` 读出 BundleId + 版本，同包多版本会自动归组 |
| **DEB 插件包** | 全盘 `.deb`，解 ar + tar 读 control 的 `Package` / `Version` / `Architecture`，按「包名 + 环境 + 架构」归组 |
| **App 缓存** | 各 App 容器里的 `Library/Caches`、`tmp`、`CodeCache`、`Kingfisher` 等，用容器元数据反查 App 名 |
| **系统缓存** | `/var/mobile/Library/Caches`、`Logs`、`Saved Application State`、`/tmp`、`/var/tmp` |
| **日志 / 崩溃** | `.ips` `.crash` `.diag` `.log` `core.*` |
| **临时文件** | `.tmp` `.part` `.crdownload` `*~` |
| **垃圾文件** | `.DS_Store` `.pyc` `.o` `.d` `.orig` `.rej` `.swp` 等 |
| **空文件** | 0 字节 |

## 安全设计

- **ipa / deb 默认不勾选** —— 成品安装包只列出来给你看，要删得自己点
- **App 缓存 / 系统缓存默认不勾选** —— 删了能重建，但也意味着 App 会短暂变慢
- **智能勾选** 只勾临时文件、垃圾文件、空文件（日志默认不勾，删了没法回溯）
- **受保护路径一律跳过**：`/var/jb/`、`/Library/MobileSubstrate/`、`/usr/lib/`、`/System/`、`/bin/`、`/sbin/`、`/var/minis/shared/jibo_repo/live`、`live-files/`、`pending/`

## 界面

- 概览卡：可清理总量、项数、已选量
- 分类列表：每类显示项数与体积，点左侧圆圈整类勾选，点行进入明细
- 明细页：搜路径或包名，可按体积 / 时间排序，可全选 / 全不选，点右侧图标复制完整路径
- 同包多版本：标出最新版，旧版可「全选旧版」一键勾
- 底部：智能勾选 / 清理（红色，带二次确认）

## 安装

TrollStore 直接装 `JiboCleaner_1.0.1.tipa`。

App 内置 entitlements：

```
platform-application
com.apple.private.security.no-sandbox
com.apple.private.security.container-required = false
run-unsigned-code
get-task-allow
```

前三条是能读写整机路径的关键，TrollStore 安装时会保留。

> 非 TrollStore 环境（普通签名）只能看到自己沙盒内的文件，扫不出全盘。

## 构建

GitHub Actions · macOS-15 · Xcode 自动选择

```
xcodebuild -project JiboCleaner.xcodeproj -scheme JiboCleaner \
  -configuration Release -sdk iphoneos \
  ARCHS="arm64 arm64e" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

编译后 adhoc 签名 + entitlements，再打成 ipa（顶层 `Payload/`）。

图标由 `tools/gen_icon_ci.py` 现场生成（依赖 Pillow + 系统中文字体），
所以仓库里不需要存 PNG，避免二进制损坏。

## 调试

打开 App 后 Console 里能看到：

```
[JiboCleaner] probe /var/mobile/Containers/Data/Application exists=1 dir=1
```

如果 `exists=0`，说明沙盒没放开，检查 entitlements 是否被签名保留。

## 1.0.1 修了什么

- **版本号打通**：`Info.plist` 改用 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`，工程 `MARKETING_VERSION = 1.0.1`。此前写死 `1.0.0`，而 control 与 `tools/verify_theos.py` 都按 1.0.1 校验，门禁必挂。
- **停止不再丢结果**：`cancel()` 不再 `generation += 1`，已扫到的内容照常落地并标「结果不完整」；「重扫」才作废旧扫描。
- **缓存总量不再虚高**：`makeCacheItem` 只收用户可写区里的目录，`/System`、`/usr`、App 包内同名 `Caches/tmp` 不再进列表。
- **隐根能注册图标**：`postinst` / `prerm` 不再写死 `/var/jb/Applications`，rootless 与 roothide 两套前缀都探测。
- **明细页跟着清理刷新**：`ItemListView` 改为从 `vm.result` 实时取数，删完不留死行。

## 未验证

- 未在真机安装运行
- 全盘遍历耗时随文件数增长，大设备上首次扫描可能 1–3 分钟
- 目录大小统计有 30000 项上限（`dirSize(budget:)`），超大缓存目录会**低于**真实值（保守）