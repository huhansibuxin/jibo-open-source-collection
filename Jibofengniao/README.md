# 蜂鸟超速屏蔽 · 0.1.4

屏蔽蜂鸟众包（`me.ele.ios.LPDCrowdsourceAppStore`，饿了么骑手端）的 GPS 超速判定与上报。
目标 iOS 15.0–17.3.1 全系列机型，rootless / roothide 双引擎。

## 先说清楚一件事

**关掉陀螺仪/加速度计对超速没有任何作用。** 蜂鸟的超速判定走 GPS，与 CoreMotion 完全无关。

拆包实证的判定链路（`蜂鸟众包 10.12.2`）：

```
CLLocationManager 回调
  → HBTrafficSafetySpeedDetectionManager -locationDidUpdated:
    → CLLocation.speed / coordinate / speedAccuracy
      → HBTrafficSafetySpeedPointModel setSpeed: / setLatitude: / setLongitude:
        → HBTrafficSafetySpeedDetectionHelper -addOverSpeedPoint:
          → _filterByConditionsSpeedPoints:overSpeedPointModel:baseRecordTime:
            → _uploadOverSpeedInfoWithOverSpeedDetailModel:routesOneMinute:
              → calculationAverageSpeedWithCollectios:     ← 真正的判据
              → asyncXtopRequest（iOverSpeed.uploadOverSpeedInfo）
CVUserSpace -calculateOverSpeedSignal:  ← 阈值比较
```

阈值由服务端下发：`limitSpeed` / `overSpeedMaxSpeed` / `maxSpeedByCity` / `calcPointCount`。

## 三层拦截

| 层 | 做什么 | 目标 |
|---|---|---|
| **A 定位层** | 速度归零 | `CLLocation -speed` / `-speedAccuracy` 恒 0；`HBVehicleSpeedDetectionManager -calculationAverageSpeedWithCollectios:`、`HBTrafficSafetyUtils` 同名类方法恒 0.0 |
| **C 判定层** | 断开信号 | `CVUserSpace -calculateOverSpeedSignal:` 返回 nil；`-addOverSpeedPoint:` 不累积；`_filterByConditionsSpeedPoints:...` 返回空；`HBOverSpeedWarningManager -shouldShowWarningForSpeed:` 恒 NO；`-triggerOverSpeedWarning:` 不处理 |
| **B 上报层** | 拦截请求 | `MtopApiRequest -async` 里按 `getApiName` 命中 `iOverSpeed` / `overspeed` 才取消，其余请求原样放行 |

**A 层为什么要钉「平均速度」而不是只抹 speed：**
`_uploadOverSpeedInfoWithOverSpeedDetailModel:routesOneMinute:` 会用 `subarrayWithRange:` +
`lastObject` + `timestamp` 自己算区间平均速度。只改 `speed` 而不动这个出口，坐标仍能反推出速度。

**B 层为什么不 hook 网络栈本体：**
`-async` 是全 App 公共方法，整段替换一旦判错就是全 App 断网。所以只按 apiName 精确命中，其余放行。

## 不在覆盖范围

- **服务器已经收到的记录不会消失**，本插件只阻止新的判定与上报。
- 服务端若另有独立通道（订单状态、地理围栏 `CVWorkFenceFilter`）交叉验证，本插件不干预。
- 私有底层定位接口、`CLLocationManager` 之外的定位来源不在范围。
- 不保证某些 App 版本更新后方法名不变 —— 设置页「查看最近加载报告」会显示 `missing` / `mismatch` 计数，方法没挂上能看出来。

## 风控提醒（能力边界，不是劝阻）

这个功能属于平台风控。客户端拦截能让本地不弹提示、也能让上报请求发不出去，
但**平台是否通过其他信号判定超速，不在本插件的控制范围内**。

## 两种环境

同一包标识，两个环境不能同时安装。

| 包 | 主 dylib | 设置页二进制 | payload |
|---|---|---|---|
| rootless 无根 | arm64 | arm64 + arm64e | `/var/jb/Library/...` |
| roothide 隐根 | arm64 | arm64 + arm64e | 相对越狱根 `Library/...` |

**为什么主 dylib 不出 arm64e**：ellekit / TweakInject 接受 arm64（arm64e 设备向后兼容加载）；
而 Linux clang11 旧 ABI 编出的 arm64e 切片会在加载期 `readClass` 自有类时 SIGBUS。
**为什么设置页必须双切片**：Preferences 进程 `dlopen` 只接受 arm64e，arm64 单切片报
`have 'arm64', need 'arm64e'`；A11 及更早机型又只有 arm64。原生 arm64e 需 macOS Xcode 工具链（CI 已固定）。

## 0.1.4 改了什么（诊断版）

- 报告改成三条通道并写：cfprefsd / `/var/mobile/Library/Preferences/local.jibo.fengniao.overspeed.report.plist` / 宿主沙盒 `Documents/fns-report.plist`。设置页先读 cfprefsd，读不到再读共享文件，所以「报告为空」不再等于「没注入」。
- 报告内容加 `bundle` / `exec` / `appVer` / 每条规则状态（missingClass / missingSel / mismatch / ok）/ 同名关联类清单，直接区分「没注入」与「注入了但蜂鸟改了名字」。
- 过滤规则临时加 `com.apple.Preferences` 做注入自检：设置页进程自己也会写 SelfReport，能看到这段就说明注入链路通。诊断完的正式版会去掉。
- 诊断弹窗改为同时展示「本设置页进程」与「蜂鸟众包进程」两份报告。

## 0.1.3 改了什么

- 换成「限速盾」图标集（`icon/`，29/58/87 三档，SVG 源同目录）。`resources.py` 不再程序自绘，改为拷贝交付物并做 PNG 头 + 边长 + SHA256 三重校验，两处放置（bundle 与 PreferenceLoader）。

## 0.1.2 改了什么

- 设置页新增「关于与支持」：微信赞助码面板（半透明蒙层 + 圆角卡片 + 504×537 收款码，点蒙层或「关闭」收起；图片缺失时提示缺图而不是留白框）、加入 QQ 交流群（`mqqapi://` 群名片深链，失败退回 `qun.qq.com`）。

## 0.1.1 改了什么

- 修正 roothide 包架构：主 dylib 回到 arm64，设置页改 arm64+arm64e 双切片（0.1.0 是全 arm64e，两个进程都不对）。
- 修 `dispatch_source` 定时器没有强引用、出作用域即被释放导致 15 秒兜底轮询静默失效。
- B 层热路径不再每次请求都 `CFPreferencesAppSynchronize`，改成读一次原子快照。
- 拦截计数变化会刷新「最近加载报告」，不再停在装机时的 0。

## 构建

```sh
# 无根
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

图标由 `resources.py` 在 `before-all` 阶段生成，必须在 make 之前（打包时已封印 bundle）。

## 验证边界

已完成（CI 实测）：
- 真实 Theos 编译（固定 RootHide Theos commit `8405d315` + Apple iPhoneOS SDK）
- Apple `codesign --verify --strict` 严格验签（主 dylib + 设置页二进制）
- Mach-O：`__TEXT initprot` 含执行位、`execSegLimit` 非 0、arm64/arm64e 与 PAC 指令
- 二进制字符串实证：三层目标 selector + `iOverSpeed` + `MtopApiRequest` 均在产物内
- 设置页：`NSPrincipalClass`、7 个开关、get/set 绑定、3 个按钮动作、图标尺寸

**未完成**：超速判定实测（注入已确认可用，见下）。

CI 全绿只代表能编译、结构和签名自洽，**不代表设备上真的不判超速**。

## 真机实测记录（2026-12-19）

环境由崩溃日志坐实，不再按口述推断：

| 项 | 实测值 |
|---|---|
| 系统 | iOS **16.5 (20F66)**，非 17.3.1 |
| 机型 | iPhone15,3（iPhone 14 Pro Max，A16） |
| 越狱 | roothide（Dopamine 系），jbroot = `/private/var/containers/Bundle/Application/.jbroot-D9E03881D908EFBE` |
| dylib 落点 | `<jbroot>/usr/lib/TweakInject/Jibofengniao.dylib`（**镜像已加载**） |
| 蜂鸟版本 | 10.12.2（60276381），与逆向目标一致 |

`Jibofengniao.dylib` 出现在 `usedImages` 里 → 注入链路是通的，此前的“报告为空”属于报告通道/代码问题，不是没注入。

崩溃定性：`EXC_CRASH / SIGABRT`，`lastExceptionBacktrace` 走
`__CFExceptionProem → ___forwarding___ → _CF_forwarding_prep_0`，即**未捕获的 unrecognized selector**，
抛出点在蜂鸟自身 `dispatch_once` 初始化链内（启动后约 4 秒）。

**0.1.6 修复**：`_filterByConditionsSpeedPoints:...` 原来返回 `[NSArray array]`（不可变），
调用方拿到后直接 `-addObject:` → `-[__NSArrayI addObject:]: unrecognized selector` → abort。
0.1.6 先改成返回 `[NSMutableArray array]`；但 22:41 又崩在同一偏移（0x3c16e98），
说明调用方要的可能不是“任意可变数组”，而是**它自己那个容器类**。

**0.1.7 改成“原样返回”**：`fns_empty_filter` 先回调原实现拿到它本来要返回的对象，
若是可变数组就地 `removeAllObjects` 后把**同一个对象**返回——运行时类与真机正常路径完全一致。

同时加**命中打点**：每条替换实现头 3 次被调用时往 `fns-boot.txt` 写 `hit:filter` / `hit:signal` /
`hit:noop` / `hit:avg` / `hit:show`。崩前最后一条 hit 就是肇事 hook；若一条 hit 都没有，
说明崩溃与我们的 hook 无关（怀疑其他注入插件）。构造器第一行也带上版本号 `ctor:enter v0.1.7`，
以后看 boot 文件就知道装的是哪版。

## 安装后怎么验证

1. 备份，停用其他注入类插件（尤其别和同类拦截叠加）。
2. 按环境选一个包安装，两者不要同时装。
3. 打开设置 → 蜂鸟超速屏蔽 → 全开三层 → 总开关打开。
4. 点「查看最近加载报告」，确认 `已挂 Hook` 为 9/9；若 `missing`/`mismatch` 非 0 说明版本不匹配。
5. 冷启动蜂鸟众包，跑一段明显超速的路段，看「我的违规 → 超速」是否还新增。
6. 报告里 `已拦截上报` 计数增长，说明 B 层在工作。

出问题：用越狱的禁用插件入口停用本包，再通过包管理器卸载。