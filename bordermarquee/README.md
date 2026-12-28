# 季伯边框跑马灯（BorderMarquee）

屏幕内边缘四周跑马灯带越狱插件（0.4.54）。灯带紧贴屏幕内边缘，圆角跟随屏幕曲率；覆盖层不拦截任何触控。

## 行为（0.4.54 定版）

| 场景 | 显示 | 灯效 |
| --- | --- | --- |
| 主屏（桌面） | 常显 | 七彩追光流星（模式 12：单珠追逐 + 七色循环，每次启动随机起跑位置） |
| 锁屏 | 常显 | 七彩追光流星 |
| 任意前台 App（含分屏 / 浮窗） | 隐藏 | — |
| 来消息（主屏 / 锁屏 / App 内） | 显示 | Siri 跑马灯（模式 11：底圈 + 三段亮弧沿边框跑动，贴边最浓向内连续淡出的 SDF 渐变光带，呼吸 + 触发爆发包络） |
| 消息停留结束 | 主屏 / 锁屏 → 恢复追光流星；App 内 → 隐藏 | — |
| 停留期间再来消息 | 继续显示 | 重新计时 |

- 所有 App 的通知都算；默认停留 8 秒（设置可调 1–15 秒）。
- Siri 跑马灯：底圈整圈 + 三段亮弧沿边框跑动，12 色圆锥渐变随旋转换色；三段亮弧由门控描边的 `lineDashPattern` 取弧长（主弧 38% 周长顺时针 3.2s 一圈、副弧 28% 逆时针 4.4s 一圈、细弧 20% 顺时针 2.3s 一圈，随机起始相位），`lineDashPhase` 匀速滚动。**边缘渐变**：4 圈共用同一张距离场（SDF）alpha 遮罩——按每像素到屏幕圆角边缘的深度计算，最贴边 alpha = 1（最浓），向内按 `(1 − d/24pt)²` 连续单调淡到 0（24pt 随屏宽缩放），4 圈叠加仍是同一条平滑渐变，物理上不产生台阶与竖条；中央彻底透明。叠加亮度呼吸（1.7 倍频小起伏）与来消息瞬间 6% 爆发回落。色板对齐 Apple Intelligence 边缘光主色，12 色环（#BC82F3 紫 / #8D9FFF 蓝紫 / #5B9DFF 亮蓝 / #4FD8FF 青蓝 / #8CF5E0 薄荷青 / #FFE27A 柠檬黄 / #FFB86B 琥珀橙 / #FF8A6B 珊瑚橙 / #FF6778 玫红 / #FF9ED6 粉红 / #F5B9EA 浅粉 / #C686FF 亮紫）。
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
| Siri 光带宽度 | `BMSiriWidth` | 12 – 48 pt，默认 24（贴边向内淡出的范围） |
| 消息停留时长 | `BMNotifySeconds` | 1 – 15 秒，默认 8 |
| 追光流星宽度 | `BMWidth` | 1 – 12 pt（自适应按屏宽换算） |
| 光晕 | `BMGlow` | 0.0 – 1.0 |
| 亮度 | `BMBrightness` | 0.2 – 1.0 |
| 速度 | `BMSpeed` | 0.0（慢）– 1.0（快），同时影响追光速度与渐变换色速度 |
| 方向 | `BMDirection` | 0 顺时针 / 1 逆时针（追光流星） |
| 灵动岛环 | `BMIslandEnabled` + 大小 / 左右 / 上下微调 | 仅灵动岛机型竖屏生效，显示规则与主灯带一致 |
| 测试按钮 | — | 无弹窗，发 Darwin 通知后立刻显示“切 Siri 跑马灯 → 倒计时恢复” |
| 写入调试日志 | `BMEnableLog` | 开 / 关，默认开；关闭后完全不写 `debug.log` |

已移除无效旧设置项：灯光模式（`BMMode`）、单色（`BMColor` / RGB 自定义）、彩虹渐变（`BMGradRainbow` / 起止色）、流水配色（`BMFlowScheme`）、通知颜色（`BMNotifyColor`）、常态显示（`BMTrigger`）、显示范围（`BMScope`）、全屏隐藏（`BMFullscreenHide`）、状态暂停滚动（`BMPauseOnState`）；0.4.52 起再移除夜间熄灭（`BMNightEnabled` / `BMNightStart` / `BMNightEnd`）、低电量闪红（`BMLowPowerFlash`）、刘海屏灯带绕行（`BMNotchWrap` / `BMNotchWidth`）、避开刘海 / 灵动岛（`BMAutoNotch`）、顶部下移（`BMTopInset`）；0.4.53 起再移除手动圆角（`BMCornerRadius`，始终跟随屏幕真实曲率），删除「形状与位置」分组。

偏好 suite：`com.jiboteng.bordermarquee`。

## 日志与构建

- SpringBoard 侧日志：`/var/mobile/Library/BorderMarquee/debug.log`（roothide 设备读 `/rootfs/var/mobile/Library/BorderMarquee/debug.log`）；首行带 `#BM 版本号`，升级新版本首次启动时自动清空上一版本旧日志；设置页「诊断 → 写入调试日志」可关闭。
- 0.4.54：偏好改为内存快照（装载时读一次，之后事件/渲染路径只读静态标量，不再每次走 NSUserDefaults；仅设置页 Darwin 通知或 jbroot plist vnode 事件触发重读一次，与通知常驻岛同款事件驱动）；`BMCountExternalForegroundAppScenes` 首次解析成功后缓存类与 IMP（不再每次反射）；`evaluateVisibility` 增加幂等短路（最终显示状态与通知态未变直接返回，跳过重复挂载/前置/岛环几何/配置比较）；日志开关读取改走快照（`BMPrefsLogEnabled`），`BMDebugLog` 不再每次查偏好。
- 0.4.53：前台复核改为 0.25s 二次确认（第一次集合为空只记标记再等 0.25s，连续两次为空才切回主屏态，过滤 App 切换 / 启动 / 锁屏过渡空窗造成的边框闪现，日志记 `fg verify defer`）；解锁回到 App 时主动 0.25s 内核对前台场景，不等系统延迟数秒的前台事件；移除「形状与位置」分组与「圆角」滑条（`BMCornerRadius`）及对应代码与偏好键，圆角固定跟随屏幕真实曲率。
- 0.4.52：新增「显示七彩追光流星（主屏 / 锁屏）」独立开关（`BMMeteorEnabled` 默认开；关闭后主屏 / 锁屏不再显示小珠转圈，来消息 Siri 跑马灯照常，整窗隐藏不渲染、不建滚动 / 换色动画）；追光流星换色 CGColor 数组缓存复用；日志开关关闭时立即关闭常驻 fd 并确保零写入；SpringBoard 启动 / 重载后 8 秒窗口内忽略 `_addBulletin:` 批量重放（publishDate 过滤挡不住）；删除夜间与提醒、刘海绕行 / 避开刘海 / 顶部下移设置及对应代码与偏好键。
- 0.4.51：回退 0.4.50 的方案 A（高斯柔光裙边）与方案 B（多光心色池），恢复 0.4.49 认可的 4 圈 + `(1-t)^2` 连续浓淡曲线与门控描边 2×band+4，保留物理像素 SDF + 1 像素抗锯齿（四角圆润）；日志版本头跟随版本号（0.4.48 起写死，升级不清旧日志）；通知 hook 按 `publishDate` 过滤 SpringBoard 启动/重载时的历史通知重放。
- 0.4.50：修复 Siri 光带四角锯齿——SDF 遮罩改按屏幕物理像素生成（上限约 420 万像素）+ 边界 1 像素抗锯齿羽化；方案 A 高斯柔光裙边（贴边亮核 (1-t)^3 + 外扩 1.55 倍柔和裙边）；方案 B 多光心色池（新增 2 圈慢速大摆幅漂移色池，共 6 圈）；门控描边同步覆盖裙边范围。
- 0.4.49：测试按钮去掉弹窗直接出灯效；测试按钮上方滑条改为「Siri 光带宽度」（`BMSiriWidth` 12–48pt，隐藏时只记脏、显示时再生 SDF，不拖累滑块拖动）；跨进程偏好变更后重启 NSUserDefaults 缓存（修复改值不生效/旧值滞留）；停留秒数滑条移到测试按钮下方。
- 0.4.48 优化：叠加窗口 / 灯带 / 岛环常驻复用（隐藏只停动画 + `hidden`，不再每次回主屏、锁屏、来消息都销毁重建视图、路径与 SDF 遮罩）；回主屏复核不再被残留前台事件取消或重置；设置页移除原「关于」分组（本版更新内容、恢复默认设置、微信赞助码、QQ 群、添加作者源）。
- 注入目标：仅 SpringBoard（`com.apple.springboard`）。系统：iOS 15.0 – 17.3.1。
- CI：仓库根 `.github/workflows/build-bordermarquee.yml` 构建 roothide 包（`bordermarquee/` 子目录，Theos + Xcode 原生 arm64 + arm64e 切片），产物上传 GitHub Actions artifact。
