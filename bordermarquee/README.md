# 季伯边框跑马灯（BorderMarquee）

屏幕内边缘四周跑马灯带越狱插件（0.4.44）。灯带紧贴屏幕内边缘，圆角跟随屏幕曲率；覆盖层不拦截任何触控。

## 行为（0.4.44 定版）

| 场景 | 显示 | 灯效 |
| --- | --- | --- |
| 主屏（桌面） | 常显 | 七彩追光流星（模式 12：单珠追逐 + 七色循环，每次启动随机起跑位置） |
| 锁屏 | 常显 | 七彩追光流星 |
| 任意前台 App（含分屏 / 浮窗） | 隐藏 | — |
| 来消息（主屏 / 锁屏 / App 内） | 显示 | Siri 跑马灯（模式 11：底圈柔光 + 三段亮弧沿边框跑动，亮度 / 线宽双通道呼吸，触发爆发包络） |
| 消息停留结束 | 主屏 / 锁屏 → 恢复追光流星；App 内 → 隐藏 | — |
| 停留期间再来消息 | 继续显示 | 重新计时 |

- 所有 App 的通知都算；默认停留 8 秒（设置可调 1–15 秒）。
- Siri 跑马灯：底圈柔光铺底（整圈 12 色圆锥渐变，色板向白混合 18%，慢转 + 椭圆漂移 + 呼吸）；三段亮弧由遮罩 `lineDashPattern` 只露出指定周长比例的弧段，`lineDashPhase` 匀速滚动实现沿边框跑动——主弧 38% 周长顺时针 3.2s 一圈、副弧 28% 逆时针 4.4s 一圈、细弧 20% 顺时针 2.3s 一圈，各段随机起始相位、弧内由圆锥渐变展开色相；叠加亮度 + 线宽双通道呼吸（线宽滞后 0.08–0.20 秒，叠 1.7 倍频小起伏）；来消息瞬间整体放大 6% 再指数回落，形成「爆发 → 稳态呼吸」。色板对齐 Apple Intelligence 边缘光实际主色，扩为 12 色环（#BC82F3 紫 / #8D9FFF 蓝紫 / #5B9DFF 亮蓝 / #4FD8FF 青蓝 / #8CF5E0 薄荷青 / #FFE27A 柠檬黄 / #FFB86B 琥珀橙 / #FF8A6B 珊瑚橙 / #FF6778 玫红 / #FF9ED6 粉红 / #F5B9EA 浅粉 / #C686FF 亮紫）。光带柔化只在边缘带内生效：每圈只用 **1 条亮芯描边**（底圈 6pt / 亮弧 4.6·4.0·3.4pt，贴边）+ 该描边沿形状自动模糊的高斯阴影（半径 12 / 10 / 9 / 7.5pt）形成向内连续衰减的朦胧光晕，**无同心多档描边**（多档半透明叠放会在交界处露出「一层一层」硬边）；阴影**不设 shadowPath**（否则按边框填充路径投影等于整屏蒙层），屏幕中央保持透明。阴影半径随线宽呼吸同步脉动。
- 分屏 / 浮窗场景：关掉分屏中的另一个 App 回到原 App 时仍算 App 内，不显示追光流星；前台判定以系统真实前台场景集合（`SBSceneManagerCoordinator.mainDisplaySceneManager.externalForegroundApplicationSceneHandles`）为准，事件仅作触发信号，App 切换瞬间带 0.25 秒确认。
- 全部状态由精确事件驱动，**无定时轮询、无视图树扫描**：
  - 通知：`BBServer _addBulletin:`
  - 锁屏 / 解锁：`SBLockScreenManager _reallySetUILocked:`
  - 前台 App / 切回后台：`SBDeviceApplicationSceneHandle _didUpdateClientSettingsWithDiff:transitionContext:`
  - 回到主屏：`SBHomeScreenViewController viewDidAppear:`
  - 电池 / 偏好 / 测试按钮：系统通知、NSUserDefaults 通知、Darwin 通知
- 叠加层是独立安全窗口（level 10000），主屏、锁屏、前台 App 之上都能显示，且不拦截触控：`_ignoresHitTest` 返回 YES（窗口服务层直接跳过命中，跨进程触摸照常落到下方 App，避免 SpringBoard 顶层窗吞掉事件导致整个屏幕点不动）+ `hitTest` 恒返回 `nil` + `pointInside` 恒返回 `NO` + window / rootVC.view / 内容视图全部 `userInteractionEnabled = NO`。

## 可配置项（设置 → 季伯灯）

| 配置 | 键 | 范围 / 取值 |
| --- | --- | --- |
| 启用跑马灯 | `BMEnabled` | 开 / 关（总开关） |
| 来消息显示 Siri 跑马灯 | `BMNotifyFlash` | 开 / 关 |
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
| 测试按钮 | — | 发 Darwin 通知，立刻验证“切 Siri 跑马灯 → 倒计时恢复” |

已移除无效旧设置项：灯光模式（`BMMode`）、单色（`BMColor` / RGB 自定义）、彩虹渐变（`BMGradRainbow` / 起止色）、流水配色（`BMFlowScheme`）、通知颜色（`BMNotifyColor`）、常态显示（`BMTrigger`）、显示范围（`BMScope`）、全屏隐藏（`BMFullscreenHide`）、状态暂停滚动（`BMPauseOnState`）。

偏好 suite：`com.jiboteng.bordermarquee`。

## 日志与构建

- SpringBoard 侧日志：`/var/mobile/Library/BorderMarquee/debug.log`（roothide 设备读 `/rootfs/var/mobile/Library/BorderMarquee/debug.log`）。
- 注入目标：仅 SpringBoard（`com.apple.springboard`）。系统：iOS 15.0 – 17.3.1。
- CI：仓库根 `.github/workflows/build-bordermarquee.yml` 构建 roothide 包（`bordermarquee/` 子目录，Theos + Xcode 原生 arm64 + arm64e 切片），产物上传 GitHub Actions artifact。
