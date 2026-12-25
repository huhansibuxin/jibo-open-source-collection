# BorderMarquee —— 屏幕内边缘四周跑马灯 越狱 tweak
#
# 无根 (rootless)：
#   make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
#
# 隐根 (roothide)：
#   make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
#
# 架构：roothide 包打 arm64+arm64e 双切片（arm64e 保持 clang 原生子类型）；
# rootless 包保持单 arm64。rootless 前缀 /var/jb，roothide 无前缀 /Library。

TARGET = iphone:clang:16.0:15.0

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
ARCHS = arm64 arm64e
else
ARCHS = arm64
endif

# THEOS_PACKAGE_DEBUG=0 → 发布包模式（无 -N+debug 版本后缀）
ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

include $(THEOS)/makefiles/common.mk

# ---- tweak 实例：注入 SpringBoard ----
TWEAK_NAME = BorderMarquee

BorderMarquee_FILES = BorderMarquee/Tweak.xm BorderMarquee/BMPrefs.m
BorderMarquee_FRAMEWORKS = UIKit QuartzCore CoreFoundation
BorderMarquee_CFLAGS = -fobjc-arc -fno-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations
BorderMarquee_CODESIGN_FLAGS = -SBorderMarquee/BorderMarquee.entitlements

# ---- preference bundle 实例：设置面板控制器二进制 ----
BUNDLE_NAME = BorderMarqueePrefs
BorderMarqueePrefs_FILES = BorderMarquee/BorderMarqueePrefListController.m
# 设置包跟随全局架构：roothide 打 arm64+arm64e（arm64e 设备的 Preferences 进程需 arm64e 切片），rootless 仅 arm64
BorderMarqueePrefs_INSTALL_PATH = /Library/PreferenceBundles
BorderMarqueePrefs_FRAMEWORKS = UIKit QuartzCore
BorderMarqueePrefs_CFLAGS = -IBorderMarquee -fobjc-arc
# PSListController 由系统 Preferences 框架在运行时提供，链接期动态查找放行
BorderMarqueePrefs_LDFLAGS = -undefined dynamic_lookup
BorderMarqueePrefs_CODESIGN_FLAGS = -SBorderMarquee/BorderMarquee.entitlements

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

# 打包后把生成的 deb 复制到工程 packages/ 目录
after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/$(TWEAK_NAME)_*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"
