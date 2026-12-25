# 拍照替换（PhotoReplace）

用相册里的视频或图片替换摄像头画面。真摄像头照常工作，系统权限、指示灯、TCC 全部正常，换掉的只是画面。

| 通路 | 结果 |
|---|---|
| 预览层 | 取景框里播的是素材画面（往 `AVCaptureVideoPreviewLayer` 上插一层 `AVSampleBufferDisplayLayer`，30ms 一帧） |
| 录像 / 扫码 | 动态 hook 业务方 delegate 的 `didOutputSampleBuffer`，把 `sampleBuffer` 换成素材帧 |
| 拍照 | `AVCaptureStillImageOutput` / `AVCapturePhotoOutput` / `AVCapturePhoto` 取数据方法返回素材画面 |

## 设置页

- **基础**：启用拍照替换（总开关）
- **替换素材**：选择视频 / 图片（图片自动转成 5 秒 30fps 视频）、清除素材，组脚注显示当前素材与大小
- **替换内容**：替换拍照结果、替换录像/扫码画面、画面填充（铺满裁切 / 拉伸铺满）、相机空闲时持续灌帧
- **关于**：赞助一下（弹微信收款码）、加入 QQ 交流群 934601686、添加作者源（点一下跳 Sileo 加源）、恢复默认

素材统一放 `/var/mobile/Library/JiboCamReplace/source.<ext>`，隐根下会同时写进每个 `/.jbroot-*` 目录（设置页进程与注入进程看到的 `/var/mobile` 不是同一份）。

## 编译

```sh
export THEOS=~/theos

# 无根
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

本工程一律走 GitHub Actions 出包（`.github/workflows/build.yml`，macos-15 + Xcode 工具链），
产物命名 `PhotoReplace-<版本>-test-rootless.deb` / `PhotoReplace-<版本>-test-roothide.deb`。

## 实现要点

- 不链 `libsubstrate`：hook 全部用 `method_setImplementation` / `class_addMethod` 完成，
  避免 rootless（`/var/jb`）与 roothide（`.jbroot-*`）下 substrate 库路径差异导致 dylib 加载失败。
- 偏好域 `com.jiboteng.camreplace`，逐键读（与设置页 `defaults` 一致）；设置页写盘后
  `CFNotificationCenterPostNotification` 发 `com.jiboteng.camreplace.prefs.changed`，注入侧收到即热重载。
- 设置包打 `arm64 + arm64e` 双切片（Preferences 进程只收 arm64e）。
- 适配 iOS 15.0–17.3.1。
