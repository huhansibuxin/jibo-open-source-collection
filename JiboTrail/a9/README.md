# 季伯轨迹 · 0.1.0

在屏幕上为每根手指绘制圆点与轨迹连线，方便录屏演示与操作讲解。
目标 iOS 15.0 – 17.3.1 全系列机型，rootless / roothide 双引擎。

## 功能

- **触摸指示器**：按下显示圆点，移动跟随并留下轨迹连线，抬起放大淡出。
- **仅录屏期间显示**：开启后只在屏幕录制（`UIScreen.isCaptured`）期间显示，平时不遮挡操作。
- **外观可调**：填充 / 边框颜色、不透明度、圆点大小、边框宽度、圆角半径。
- **动画可调**：动画时长控制出现与淡出速度，抬起缩放控制松手时圆点放大倍数。
- **轨迹连线效果**：可单独开关。

## 设置项

| 键 | 含义 | 默认 |
|---|---|---|
| `enabled` | 总开关 | 关 |
| `recordOnly` | 仅录屏期间显示 | 关 |
| `trackEffect` | 轨迹连线效果 | 开 |
| `fillHex` | 填充颜色 `#RRGGBB` | `#FF6B9D` |
| `strokeHex` | 边框颜色 `#RRGGBB` | `#FF3B6B` |
| `opacity` | 不透明度 0–1 | 0.5 |
| `fillSize` | 圆点直径 pt | 40 |
| `strokeWidth` | 边框宽度 pt | 3 |
| `cornerRadius` | 圆角半径 pt | 30 |
| `animDuration` | 动画时长 s | 0.3 |
| `liftScale` | 抬起缩放倍数 | 2.0 |

偏好域：`local.jibo.trail`；设置变更发 Darwin 通知 `local.jibo.trail/changed` 即时生效。

## 两种环境

同一包标识，两个环境不能同时安装。

| 包 | 主 dylib | 设置页二进制 | payload |
|---|---|---|---|
| rootless 无根 | arm64 | arm64 + arm64e | `/var/jb/Library/...` |
| roothide 隐根 | arm64 | arm64 + arm64e | 相对越狱根 `Library/...` |

**为什么主 dylib 不出 arm64e**：ellekit / TweakInject 接受 arm64（arm64e 设备向后兼容加载）；
Linux clang11 旧 ABI 编出的 arm64e 切片会在加载期 `readClass` 自有类时 SIGBUS。
**为什么设置页必须双切片**：Preferences 进程 `dlopen` 只接受 arm64e，arm64 单切片报
`have 'arm64', need 'arm64e'`；A11 及更早机型又只有 arm64。原生 arm64e 由 macOS Xcode 工具链（CI）产出。

## 构建

```sh
# 无根
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

图标由 `resources.py` 在 `before-all` 阶段拷入 bundle 与 PreferenceLoader 目录并校验，
必须在 make 之前完成（打包时 bundle 已封印）。

## 验证边界

已完成（CI 实测）：
- 真实 Theos 编译（固定 RootHide Theos commit `8405d315` + Apple iPhoneOS SDK）
- Apple `codesign --verify --strict` 严格验签（主 dylib + 设置页二进制）
- Mach-O：`__TEXT initprot` 含执行位、`execSegLimit` 非 0、arm64/arm64e 与 PAC 指令
- 二进制字符串实证：`sendEvent:`、偏好域、控制器类与动作选择子均在产物内
- 设置页：`NSPrincipalClass`、开关 / 滑块 / 按钮动作、图标尺寸、PreferenceLoader 绑定

**未完成**：真机安装、注入、多指与真实录屏轨迹实测。CI 全绿只代表能编译、结构和签名自洽，
不代表设备上所有手势场景都正常。

## 作者

季伯腾
