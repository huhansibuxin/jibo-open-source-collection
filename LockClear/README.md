# 季伯一键清通知

- 作者：季伯腾
- 包名：`com.jiboteng.lockclear`
- Beta：`1.1.0~beta2`
- 支持声明：iOS 15.0–17.3.1
- 构建产物：Theos 双架构 arm64/arm64e；rootless 与 roothide 两种 scheme。

轻点锁屏底部配置的手电筒/相机快捷位置，请求系统清除锁屏和通知中心中系统允许清除的通知。不会读取通知正文，也不会删除微信、短信等 App 内的消息。默认替换两侧快捷按钮；可以只替换单侧或关闭插件。锁屏快捷键保留系统玻璃按钮外观，图标改为垃圾桶。

## 偏好设置

设置中提供启用开关、替换位置、触感开关、QQ 群入口和赞助面板。二维码为项目原有微信赞助图；赞助页不自动发起付款。QQ 群号：934601686，优先尝试 QQ 群卡片深链，失败后打开腾讯群官网。

## 构建

在已安装 Theos、roothide 支持和 Apple Xcode/iOS SDK 的 macOS 环境，在仓库根目录运行：

```sh
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

仓库 GitHub Actions 为两种 scheme 分别构建、打包和执行离线验证。应用二进制只在 SpringBoard 进程中加载。

## 注意

Beta 2 的设备范围和越狱环境仍需要对应 iOS 设备实测。CI 编译、签名结构及静态验证通过，不等于已证明私有 CoverSheet 接口在每个 iOS 次版本都能运行。本包不会自动安装、respring 或上传至软件源。
