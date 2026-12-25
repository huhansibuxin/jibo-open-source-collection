# 微信液态玻璃 · WeChat 8.0.81

面向 iOS 27、微信 8.0.81 的实验性 UIKit 外观 tweak 工程，输出 rootless 与 roothide 两种 `.deb`。仅改 UI 外观，不读写聊天记录、账号、支付或微信数据。

## 当前实现

- **聊天页**：对候选聊天控制器的标准导航栏，以及可识别的 UIKit 文本输入容器应用系统玻璃效果。
- **底部 Tab**：对微信进程内标准 `UITabBar` 应用玻璃背景和蓝色选中态；微信若使用自绘底栏，不会被这段实现改动。
- **个人页**：对候选个人资料控制器的导航栏、可见标准表格单元应用玻璃背景。
- **系统适配**：iOS 26 及更新版本优先调用 UIKit `UIGlassEffect`；启用“降低透明度”时退回实底样式。包最低系统版本按 iOS 27 设定。
- **注入限制**：只筛选 `com.tencent.xin`。页面识别根据公开 UIKit 控制器类名进行有限匹配，不调用微信私有选择器。

## 构建

需要装有 iOS 27 SDK 的 macOS/Xcode、`ldid` 和 `dpkg-deb`。电脑本地执行：

```sh
brew install ldid dpkg
python3 scripts/build_packages.py
```

GitHub Actions 在 `main` / `master` 推送、PR 或手动触发时构建两个包，并将 `.deb` 作为 14 天的 Actions artifact 提供下载。当前工作区是 iPhone 环境，没有 Xcode、iOS SDK 或 dpkg-deb，因此这里无法编译 `.deb`；工作流已配置，可在推送后自动运行 Actions。

## 重要：尚未完成的设备验收

工程已按 **微信版本号 8.0.81** 和 `com.tencent.xin` 目标编写，但本项目没有微信 8.0.81 的运行进程、私有 UI 类名清单或 iOS 27 越狱设备可供回归。因此不能声称三个页面已经在该版本真机验证；未匹配到的页面需要按实际控制器类名迭代。rootless / roothide 的包路径也须分别在对应 Bootstrap 上安装验证。

当前 DSH Go 诊断显示本机 iOS 16.5，低于此工程的 iOS 27 目标，不能在这台当前运行环境上安装或测试。本工程尚未在 iOS 27 越狱设备和微信 8.0.81 上完成适配回归。

**安装前请备份设备与微信数据，并先在测试设备验证；出现启动异常时先停用或卸载 tweak。** Actions 编译成功仅代表构建完成，不代表微信兼容性或安全性已通过真机验证。
