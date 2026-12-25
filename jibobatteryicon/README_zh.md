# 季伯电池图标 0.1.4

作者：季伯腾。基于 0.1.1 增加微信赞助二维码展示及 QQ 群入口。

## 本版内容

- 保留电池点击弹出当前真实电量；按用户参考图将「当前电量：100%」放在图案中央格（标注框中心与图案中心对齐），浅深色文字继续使用系统语义色自适应；显示到 100% 自动停止充电脉冲。
- 设置页新增「赞助一下（喝杯饮料）」入口，随包携带用户提供的微信收款二维码原图；点击按钮打开设置内二维码页，并提供加入 QQ 交流群按钮（群号 934601686）。QQ 按钮会调用系统 URL 打开 QQ 群资料，若无法打开会提示安装/打开 QQ 并复制群号。
- 增加仅面向 Preferences 进程的独立双架构动作库；不修改电池主库，实现动态添加两个设置按钮处理器，不替换已有方法，也不新增编译期自定义 Objective-C 类。
- 0.1.4 设置支持库明确把动态库路径转换为 UTF-8 NSString，并进行长度边界检查；点击弹层不再依赖 SpringBoard 私有 window scene 的 activationState，点击目标类及 selector 也使用本版独立名称。修订基于新增崩溃日志与未弹窗反馈的静态排查，仍需真机复测确认。
- 仍使用 PreferenceLoader 纯 plist 页面，不增加 Preferences 控制器 bundle。

## 安装包

- RootHide／隐根：文件名含 `roothde隐根`。
- rootless／无根：文件名含 `rootless无根`。
- 同一 Package ID，只安装一种。版本由 0.1.1 升级至 0.1.4。

## 验收边界

自动验收包括原生双架构编译、DEB 读回、签名页校验、资源与 QR 原图逐字节校验、链接配置静态检查及满电动画核心逻辑测试。未在 iOS 真机打开赞助页、点击 QQ 深链或安装测试；纯 plist 中 URL 的系统行为仍需真机确认。示意预览不是装机截图，manifest 的 runtime_tested 与 independent_final_signoff 均为 false。

复跑：

```sh
python3 tools/prepare.py
python3 tools/resources.py
python3 tools/popup_resources.py
python3 tools/build.py
python3 tools/verify.py
python3 tests/test_verifier.py
```
