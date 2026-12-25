# 季伯快捷 JiboQuick 1.0.0

桌面边缘一根短柄，点开就是环形快捷菜单。

## 环里的动作

| 动作 | 走什么 | 说明 |
|---|---|---|
| 扫一扫 | `weixin://dl/scan` → `alipayqr://platformapi/startapp?saId=10000007` | 逐个尝试，哪个能开用哪个 |
| 付款码 | `weixin://dl/offlinepay` → 支付宝 `saId=20000056` | |
| 乘车码 | 支付宝 `saId=200011235` | |
| 剪贴板 | 插件自己的历史 | 点一条写回剪贴板 |
| 截屏 | `SBScreenShotter` | 拿不到就静默失败 |
| 手电筒 | `SBFlashlightController` → `AVCaptureDevice` | 默认关 |
| 设置 | `prefs:root=General` | 默认关 |

## 短柄

- 点一下 → 弹出环
- 长按 0.42s → 换到另一边（左右）
- 上下拖 → 调位置，位置记在偏好域里
- 拖动时窗口拉成整条边缘，手指滑出去不丢触摸

## 剪贴板历史

常驻记录纯文本与链接。**不记录**：图片、文件、密码管理器标记的
`org.nspasteboard.ConcealedType`、AirDrop 临时内容、验证码形态的 4–8 位纯数字、
大小写+数字混合且无空格的密码形态文本。

轮询 `UIPasteboard.changeCount`（0.8s），只在值变化时才读 `items`。
读取内容那一次可能触发系统的「允许粘贴」提示，这是系统强制的；
但敏感类型过滤在读内容**之前**，所以敏感内容不会被读出来。

存储 SQLite（`/var/mobile/Library/JiboQuick/clip.db`），WAL 模式，
上限 200 条 / 2MB，超出自动淘汰最老的（固定项不淘汰）。清空会 `VACUUM`。

## 工程结构

纯 C 策略层（`Core/`）全部可离线验证，不依赖 Apple SDK：

- `JBSRingGeometry.h` — 环落点、半张角、夹取、径向命中、ease-out-back
- `JBSClipModel.h` — UTF-8 解码、安全截断、压平、淘汰计算、敏感判定
- `JBSEdgeHandle.h` — 短柄长度/竖向夹取（复用 JiboSplit 0.9.0）

ObjC 层：

- `JBSQuickController` — SpringBoard 侧总控，短柄窗口与环窗口
- `JBSRingView` — 环视图（点选模式 + 拖出模式共用同一套落点）
- `JBSClipStore` / `JBSClipPanel` — 剪贴板存储与面板
- `JBSActions` — URL scheme 逐级回落 + 私有单例判空

## 测试

`sh Tests/run.sh` 本地跑（不需要 Apple SDK）：

| 层 | 项数 | 内容 |
|---|---|---|
| 环几何（优化 + UBSan） | 3056 ×2 | 4.7″–6.7″ / 横竖屏 / 上下分屏穷举，落点不出安全区、命中不串位 |
| 剪贴板（优化 + UBSan） | 2055 ×2 | 畸形 UTF-8、半个 emoji、淘汰边界、误判验证码 |
| 偏好契约 | 113 | Root.plist 每个 key 必有种子、默认值双向一致、按钮 action 有实现 |
| 运行契约 | 59 | 私有类必须判空、窗口必须带 scene、changeCount 必须早返回、敏感类型必须先过滤 |
| 部署契约 | 85 | control / 过滤器 / 入口 / 图标 / cell 白名单 |

后三项是**故意能抓住 bug** 的：改坏 `poll` 的 changeCount 早返回、
把敏感过滤挪到读内容之后，测试都会红。

## 已知边界

- 未真机安装。环的实际手感、边缘手势竞争、粘贴提示频率都未在设备上验证。
- iOS 15.0–17.3.1 是目标，不是已验证兼容。
- 各 App 的 URL scheme 会随版本变化，`weixin://dl/offlinepay` 这类在新版微信上
  可能失效；失效表现是「点了没反应」，不会崩。
- 「允许粘贴」提示无法绕开：系统读 pasteboard 内容就会提示，这是 iOS 16+ 强制的。
  本插件只把频率降到「每次复制一次」。