# JiboBatteryIcon test2 — 独立最终静态审计

**状态：PROVISIONAL / PENDING，尚未签核。** 初始记录于 2026-12-02（Asia/Shanghai）；以下哈希已独立读取，源码、双包载荷、Mach-O ABI / ObjC 元数据、代码页签名、过滤器及生命周期审计仍待完成。此文将在审计结束时原位更新为最终结论。

## 固定审计对象

- 源码：`/var/minis/workspace/jibo_battery_icon_010_test2`
- 构建快照：`/tmp/jibo_battery_build_test2`
- `src/JBTweak.m` SHA-256：`04947925e4f27e2e9a4af97a02af168cd76028a81e588c3ff1ff809f5a3991a6`
- `src/JBIconCore.c` SHA-256：`eccff924d2468e3d77ac1309ba2eb8b98f2fa23d51cd6e8fe0142cbb40f179a5`
- `src/JBIconCore.h` SHA-256：`b301b0cf189cea7955b834bae4d0d8edb8089944bb1c707b29255e7d28198daa`
- `JiboBatteryIcon.dylib`：171392 字节；SHA-256 `39d8b1cb1c9b9115e599a4142f271605def30b3c9e64d0b6a4298b26d7dbaf66`
- `JiboBatteryPrefs`：166864 字节；SHA-256 `3f1957b97166551cde05c44ae338f114eb8131065944f54baae46852b7bab287`
- `季伯电池图标_0.1.0-test2_roothde隐根测试版.deb`：27926 字节；SHA-256 `dd7059b6af8d0c44bfe6e9e7c7fdaee0fa369b1fefc7488a65a445b469a81a04`
- `季伯电池图标_0.1.0-test2_rootless无根测试版.deb`：27976 字节；SHA-256 `dbbe994bfe6884f778ff55e9edb184821a9e4c655946331baf09a79d493d8eae`

## 判定边界

仅静态检查，不安装、不注入、不 respring、不访问用户设备、不修改源码或构建产物。既往 test1 崩溃和 UUID 为任务提供背景，不据此推定 test2 已修复。移除注入库自定义类注册不等于移除 ObjC runtime 调用；Preferences bundle 的 `JBBatteryPrefsController` 需要独立评价。**静态签核不等于已证明修复崩溃。**
