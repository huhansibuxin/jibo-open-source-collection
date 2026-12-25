# 季伯 sileo 翻译 · 0.1.0-beta7

实验版本：beta7 是**纯免费版**——只保留两条免密钥通道，删掉了所有需要 AppID / 密钥 / 付费的接口，设置页也不再有任何凭据输入。尚未在目标设备安装、注入或实测；iOS 15.0–17.3.1 / 全系列机型是适配目标，不是已验证兼容性声明。

## 为什么之前翻不出来

beta3 依赖四个无密钥公共接口，实测（中国大陆网络）全部不可用：MyMemory 按出口 IP 返回 429 / `MYMEMORY WARNING`；Google 公共接口 503；LibreTranslate（astian / 德国实例）无法建连或 403。beta4–beta6 一度改成“自带密钥”，能用但要注册，所以 beta7 把它们整条删掉，换成能直连的免费通道。

## 翻译服务（固定顺序，全部免费）

1. **必应翻译**（免密钥）：与网页版同一接口。先用浏览器 UA 取 `cn.bing.com/translator` 页面里的 `IG` 与 `params_AbusePreventionHelper` 令牌（缓存 30 分钟），再 POST `ttranslatev3` 取译文；令牌中途失效（statusCode 205）自动重取一次。实测北京出口可直连。
2. **MyMemory**（免密钥）：按 IP 每日限额，兜底用。

某个服务失败才尝试下一个。免费接口都有频率限制，翻整页长文若偶尔失败，点“重试”即可。

## 已删除（beta7 不再包含）

百度翻译开放平台、OpenAI 兼容接口（含 DeepSeek）以及全部 AppID / 密钥 / 接口地址 / 模型输入项。源码里搜不到 `Baidu`、`OpenAI`、`Authorization`、`fanyi-api.baidu.com`、`api.deepseek.com`，`Tests/test_beta7.py` 会在 CI 里强制这一点。

## 阅读行为

- 在 Sileo 原生详情页价格/获取按钮左侧插入 40pt「译」按钮。
- 点击后读取当前已加载的原生详情或更新日志，打开独立中文阅读面板。
- 面板可切换中文/原文、复制文字、取消和重试；不会改动购买、安装、账号或支付。
- 正文最多 10000 UTF-8 字节。分段按服务上限自适应（必应 900、MyMemory 450 字节），尽量在空白处断开，减少请求次数。
- 网络瞬断会静默重发一次；不支持图片文字、视频、外部网页或尚未加载的正文。

## 隐私

首次使用会明确询问联网同意。只有实际被尝试的免费接口（必应 / MyMemory）会收到正文和你的 IP；没有任何密钥或账号数据可上传。修改开关或撤回同意会使当前阅读面板失效；长按「译」可撤回所有同意。设置页不联网，不读取 Sileo 账号、购买凭据或付款数据。

插件使用临时 NSURLSession、系统 TLS 验证、不携带 Sileo Cookie，只允许同主机 HTTPS 重定向；正文和译文不写入磁盘，缓存只存在当前阅读面板内存。

## 安装目标

- 无根（Dopamine）：`JiboSileoTranslate-0.1.0-beta7-test-rootless.deb`，iphoneos-arm64。
- 隐根（RootHide）：`JiboSileoTranslate-0.1.0-beta7-test-roothide.deb`，iphoneos-arm64e。
- 目标 Bundle ID：`org.coolstar.SileoStore`；依赖 PreferenceLoader 和可加载 tweak 的越狱环境。
- 两个包只能按现有环境选择一个。安装后请完全退出并重新打开 Sileo。
- 如遇冲突或闪退，进入安全模式卸载 `com.jiboteng.sileotranslate`。本项目不提供越狱能力，也没有 rootful 包。

## 构建与验证

公开仓库：<https://github.com/xiaohuoche1/JiboSileoTranslate>

```sh
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

GitHub Actions 使用 macos-15-intel、Apple SDK 和固定 RootHide Theos。构建前执行 Python 静态契约（beta7，含“无密钥通道”断言）、Foundation 离线设置测试、Unicode 分段/必应令牌与响应解析/回退/取消测试及 UBSan；构建后执行 Apple strict 签名、双架构、部署版本、设置资源、路径和重包字节校验。离线测试不等于真机 UI、不同 Sileo 版本或实际网络可用性证明。
