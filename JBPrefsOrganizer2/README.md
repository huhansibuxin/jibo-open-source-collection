# 季伯归类（JBCategoryPO2）

基于 [kulinichx/PreferenceOrganizer2-RH](https://github.com/kulinichx/PreferenceOrganizer2-RH) 骨架（三个分类控制器 + 设置面板 + hook 位置），
去掉其按 iOS 11 分组序号/identifier 的启发式，改为按设置入口 bundle 路径分类：

- `/System/Library/…` → 系统应用
- `/Library/PreferenceBundles/…`（含 roothide 的 jbroot）→ 插件
- `/Containers/…`、`/Applications/…` → 应用

包名 `com.jiboteng.prefsorganizer`，作者 季伯腾，iOS 15.0–17.3.1，rootless + roothide。
