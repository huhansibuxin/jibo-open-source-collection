# 最低系统版本 15.0，SDK 用 runner 上可用的最新版本
TARGET = iphone:clang:latest:15.0

# roothide 要求同时包含 arm64 与 arm64e 两个切片
ARCHS = arm64 arm64e

# 让 LC_BUILD_VERSION 的 minos 输出 15.0.0
MINOS = 15.0

# 走 roothide 打包方案（随机根路径，通过 jbroot 解析；本插件无文件访问，无需改源码）
export THEOS_PACKAGE_SCHEME = roothide

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ClearBanner
ClearBanner_FILES = Tweak.xm

# 只 hook SpringBoard；无偏好设置面板、无 PreferenceLoader、无 CFPreferences 依赖
include $(THEOS_MAKE_PATH)/tweak.mk
