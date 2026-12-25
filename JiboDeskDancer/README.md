# 季伯桌面舞者（JiboDeskDancer）

桌面上住着一个一直在跳舞的小人。它浮在图标层之上、状态栏之下，**全层不接收触摸**，桌面滑动、点图标、进 App 全都不受影响；锁屏和进 App 时被系统窗口自然盖住，不用额外判断前台是谁。

- 包名：`com.jiboteng.deskdancer`
- 显示名 / 设置名 / control Name：季伯桌面舞者
- 作者 / 维护者：winaviation-tweaks—季伯腾
- 版本：1.0.2
- 适配：iOS 15.0–17.3.1，rootless（无根）与 roothide（隐根）双引擎
- 出包：GitHub Actions（`.github/workflows/build.yml`），产物 `JiboDeskDancer-1.0.2-test-rootless.deb` / `-test-roothide.deb`

## 四种舞步

| 编号 | 舞步 | 动作 |
| --- | --- | --- |
| 0 | 街舞 | 两拍子上下颠、胯部小幅摆、双臂交替上举、双脚交替抬 |
| 1 | 摇摆 | 胯往两边甩、肩反向、双手举起来晃、头跟着歪 |
| 2 | 蹦跳 | 整只弹起、落地压缩、双手随高度上扬、影子缩小 |
| 3 | 太空步 | 整只横着滑、上身反向倾、脚一步步蹭、左右脚交替点地 |

全部是 CoreGraphics 现画的矢量小人（头、躯干、两段手臂、两段腿 + 膝踝反向运动学），没有图片资源，30fps 的 CADisplayLink 推进姿势，进 App / 锁屏时自动停表。

## 设置项

- 显示舞者（总开关）
- 舞步（街舞 / 摇摆 / 蹦跳 / 太空步）
- 配色（樱粉 / 极光青 / 暖金 / 电紫 / 冰白）
- 大小 60–180、不透明度 20–100、地面影子
- 舞步速度 0.3–2.5×
- 左右位置 5–95%、脚下高度 50–98%
- 恢复默认设置

改完立刻生效：SpringBoard 侧每 1 秒读一次偏好域 `com.jiboteng.deskdancer`，不需要注销。

## 结构

```
Makefile                 # 主 tweak（arm64 only，rootless/roothide 双 scheme）
control
jibodeskdancer.plist     # Filter: com.apple.springboard
Sources/JiboDancer.m     # SpringBoard 注入：挂主屏幕窗口 + 矢量舞者 + 偏好轮询
Prefs/                   # 设置包 JiboDeskDancerPrefs（arm64 + arm64e 双切片）
layout/                  # PreferenceLoader 入口 + 图标
tools/make_icon.py       # 包图标与设置行图标生成脚本
.github/workflows/build.yml
```

## 实现要点

- 小人挂在 `*HomeScreen*` 那个 `UIViewController` 的窗口上（不挂 scroll view，翻页不会跟着滑走），每次布局 `bringSubviewToFront:`。
- 触摸：`userInteractionEnabled = NO`，命中测试直接穿过去。
- SpringBoard dylib 只编 arm64（Linux clang 的 arm64e 旧 ABI 切片会在加载期 readClass 崩），设置包必须 arm64 + arm64e 双切片。
- 偏好域只用运行时构造的 CFString（无 `__cfstring` 段）、无 block、无 C++ 异常。
- 日志：`/var/mobile/Library/JiboDeskDancer/trace.log`（会记录挂到了哪个窗口、钩住了哪些类）。
