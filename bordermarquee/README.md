# 季伯边框跑马灯（BorderMarquee）

屏幕内边缘四周跑马灯带越狱插件（0.4.39）。灯带紧贴屏幕内边缘，圆角跟随屏幕曲率；覆盖层不拦截任何触控。

## 行为（0.4.39 定版）

| 场景 | 显示 | 灯效 |
| --- | --- | --- |
| 主屏（桌面） | 常显 | 七彩追光流星（模式 12：单珠追逐 + 七色循环，每次启动随机起跑位置） |
| 锁屏 | 常显 | 七彩追光流星 |
| 任意前台 App（含分屏 / 浮窗） | 隐藏 | — |
| 来消息（主屏 / 锁屏 / App 内） | 显示 | Siri 边缘流光（模式 11：4 色池同心极光，亮度 + 线宽双通道呼吸，触发爆发包络） |
| 消息停留结束 | 主屏 / 锁屏 → 恢复追光流星；App 内 → 隐藏 | — |
| 停留期间再来消息 | 继续显示 | 重新计时 |

- 所有 App 的通知都算；默认停留 8 秒（设置可调 1–15 秒）。
- Siri 边缘流光：4 个高饱和色池（紫粉 / 玫红 / 橙琥珀 / 青蓝）以低饱和暗色带过渡；三圈同心（外圈柔光 / 中圈色带 / 内圈亮芯）各自旋转并做椭圆漂移；透明度与线宽同周期呼吸（线宽相位滞后 0.12–0.22 秒），叠加 1.7 倍频小起伏；启动瞬间容器整体放大 6% 再指数回落 + 透明度快速涨满，形成「爆发 → 稳态呼吸」。
- 分屏 / 浮窗场景：关掉分屏中的另一个 App 回到原 App 时仍算 App 内，不显示追光流星；前台判定以系统真实前台场景集合（`SBSceneManagerCoordinator.mainDisplaySceneManager.externalForegroundApplicationSceneHandles`）为准，事件仅作触发信号，App 切换瞬间带 0.25 秒确认。
- 全部状态由精确事件驱动，**无定时轮询、无视图树扫描**：
  - 通知：`BBServer _addBulletin:`
  - 锁屏 / 解锁：`SBLockScreenManager _reallySetUILocked:`
  - 前台 App / 切回后台：`SBDeviceApplicationSceneHandle _didUpdateClientSettingsWithDiff:transitionContext:`
  - 回到主屏：`SBHomeScreenViewController viewDidAppear:`
  - 电池 / 偏好 / 测试按钮：系统通知、NSUserDefaults 通知、Darwin 通知
- 叠加层是独立安全窗口（level 10000，`hitTest` 恒返回 `nil`），主屏、锁屏、前台 App 之上都能显示，且不拦截触控。

## 可配置项（设置 → 季伯灯）

| 配置 | 键 | 范围 / 取值 |
| --- | --- | --- |
| 启用跑马灯 | `BMEnabled` | 开 / 关（总开关） |
| 来消息显示 Siri 边缘流光 | `BMNotifyFlash` | 开 / 关 |
| 消息停留时长 | `BMNotifySeconds` | 1 – 15 秒，默认 8 |
| 灯带宽度 | `BMWidth` | 1 – 12 pt（自适应按屏宽换算） |
| 光晕 | `BMGlow` | 0.0 – 1.0 |
| 亮度 | `BMBrightness` | 0.2 – 1.0 |
| 速度 | `BMSpeed` | 0.0（慢）– 1.0（快），同时影响追光速度与渐变换色速度 |
| 方向 | `BMDirection` | 0 顺时针 / 1 逆时针（追光流星） |
| 圆角 | `BMCornerRadius` | 0 = 跟随屏幕曲率，最大 60 pt |
| 刘海屏灯带绕行 | `BMNotchWrap` / `BMNotchWidth` | 开 / 关 + 刘海宽度 25 – 60% |
| 避开刘海 / 灵动岛 | `BMAutoNotch` | 开 / 关（自动下移） |
| 顶部下移 | `BMTopInset` | 0 – 80 pt（手动优先） |
| 夜间熄灭 | `BMNightEnabled` / `BMNightStart` / `BMNightEnd` | 开关 + 起止小时（支持跨零点） |
| 低电量闪红 | `BMLowPowerFlash` | 开 / 关（≤20%，来消息流光期间不覆盖） |
| 灵动岛环 | `BMIslandEnabled` + 大小 / 左右 / 上下微调 | 仅灵动岛机型竖屏生效，显示规则与主灯带一致 |
| 测试按钮 | — | 发 Darwin 通知，立刻验证“切 Siri 边缘流光 → 倒计时恢复” |

已移除无效旧设置项：灯光模式（`BMMode`）、单色（`BMColor` / RGB 自定义）、彩虹渐变（`BMGradRainbow` / 起止色）、流水配色（`BMFlowScheme`）、通知颜色（`BMNotifyColor`）、常态显示（`BMTrigger`）、显示范围（`BMScope`）、全屏隐藏（`BMFullscreenHide`）、状态暂停滚动（`BMPauseOnState`）。

偏好 suite：`com.jiboteng.bordermarquee`。

## 日志与构建

- SpringBoard 侧日志：`/var/mobile/Library/BorderMarquee/debug.log`（roothide 设备读 `/rootfs/var/mobile/Library/BorderMarquee/debug.log`）。
- 注入目标：仅 SpringBoard（`com.apple.springboard`）。系统：iOS 15.0 – 17.3.1。
- CI：仓库根 `.github/workflows/build-bordermarquee.yml` 构建 roothide 包（`bordermarquee/` 子目录，Theos + Xcode 原生 arm64 + arm64e 切片），产物上传 GitHub Actions artifact。
