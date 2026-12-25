# 季音 频谱 (JiyinViz)

抖音实时 3D 方块频谱可视化。作者 **季伯腾**。

- 目标系统：iOS 15.0–17.3.1 全系列机型
- 架构：arm64 + arm64e
- 打包：Theos，rootless / roothide 双方案
- 渲染：GLES2 程序化几何 + 像素级解析抗锯齿（分辨率无关的超清）

## 打包

```sh
# 无根
make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0

# 隐根
make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
```

## 功能

- 三指轻点屏幕任意处 / 点悬浮图标 → 开关频谱（隐藏时也能呼出）
- 拖动频谱摆位置、双指捏合调大小、轻点或四指长按开设置面板
- 面板：显示开关 / 自动大小 / 位置复位 / 四种配色 / 灵敏度 / 大小 / 固定位置
- 背景完全透明，方块像真的浮在抖音界面上

## 测试

```sh
sh Tests/run.sh
```

> 详细说明见 `README_FULL.md`（构建链路、诊断工具、已知限制）。