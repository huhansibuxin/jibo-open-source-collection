# 红果增强 / JiboPiP

红果短剧（`com.phoenix.video`）小窗增强插件：前台常驻「红果」悬浮球，点一下立刻开关系统画中画小窗，双击切倍速，长按出快捷菜单。

- 版本：0.6.2-test
- 适配：iOS 15.0 – 17.3.1，rootless / roothide 双引擎
- 作者：季伯腾

## 能力

| 能力 | 说明 |
| --- | --- |
| 悬浮球 | 红果前台出现 46pt 圆形球，红底白字「红果」 |
| 单击 | 开 / 关系统画中画（内部按 350ms 重试 4 次） |
| 双击 | 循环倍速 1.0 / 1.25 / 1.5 / 2.0 / 2.5，或切换静音（可设） |
| 长按 | 快捷菜单：开/关小窗、静音、1.0 / 1.5 / 2.0 倍速、悬浮球归位 |
| 外圈进度环 | 跟随当前播放进度，1s 刷新一次 |
| 拖动贴边 | 松手吸附左右边缘，纵向按比例记忆；拖动时自动降透明防误触 |
| 尺寸可调 | 球径 36–76pt、不透明度 0.4–1.0 |
| 小窗比例 | 跟随片源 / 16:9 / 9:16 / 1:1；宽度占屏比例 0.22–0.75 |
| 后台自动 | 可选：退到后台自动开小窗（默认关） |
| 失败反馈 | 无播放器 / 不可开窗时球体抖动并显示「无小窗」 |
| 设置页 | 顶部渐变卡片 + 悬浮球实时预览，四组分类，含使用说明与恢复默认 |
| 诊断 | App 沙盒 `Documents/JiboPiP.log`，256KB 自动轮转 |

## 实现要点

1. **控制器发现**：`%hook AVPictureInPictureController` 的两个 `init`，把实例登记进 `NSHashTable`（弱引用），点击时优先取正在播的那个；兜底递归遍历 `AVPlayerViewController`。
2. **播放器访问**：先从小窗 `contentSource.playerLayer.player` 拿，拿不到再遍历 VC 树的 `AVPlayerViewController.player`。倍速在播放中走 `setRate:`，暂停时写 `defaultRate`，避免误触发播放。
3. **比例下发**：运行时替换 `AVPlayerLayer.videoRect` 与 `AVSampleBufferDisplayLayer.videoRect` 的 IMP（方法不存在就跳过），只在画中画进行中且比例非「跟随片源」时改写；同时向 PiP 内容视图控制器下发 `preferredContentSize`。
4. **手势仲裁**：单击 `requireGestureRecognizerToFail:` 双击，双击判定约 0.3s；长按 0.45s。
5. **不影响 App**：hook 全部 `@try/@catch` 包裹；悬浮球是独立 `UIWindow`（`UIWindowLevelAlert + 800`），不进业务视图树。

## 构建

走 GitHub Actions（macOS + Xcode 工具链），`.github/workflows/build.yml` 出两个包：

```
红果增强-0.6.2-测试-无根.deb
红果增强-0.6.2-测试-隐根.deb
```

## 日志与排查

装好后重启红果，操作一次，然后取 `<红果沙盒>/Documents/JiboPiP.log`，重点看：

- `登记画中画控制器 ...` —— 有没有拿到控制器；一条都没有说明 App 不是用 AVKit 的 PiP。
- `isPictureInPicturePossible = NO，放弃` —— 播放器当前不可开窗。
- `下发小窗尺寸 ...` / `未取到小窗内容视图控制器` —— 尺寸请求是否落地。
- `设置倍速 ...` —— 双击/菜单的倍速是否写进播放器。

## 已知限制

系统画中画窗口的最终几何由 SpringBoard 侧 PIP 服务托管，App 进程只能请求比例与初始尺寸。要做到任意拖拽改尺寸，需要再加一个 SpringBoard 侧插件配合（0.6.2 方向）。
