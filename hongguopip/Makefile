# 红果增强 / JiboPiP —— 悬浮球 + 画中画小窗控制（注入红果 App 进程）
#
# 无根 (rootless)：
#   make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
# 隐根 (roothide)：
#   make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
#
# 主 dylib 只编 arm64（第三方 App 进程本身是 arm64，不会加载 arm64e 切片）；
# 设置包跟全局架构走，roothide 出 arm64+arm64e 双切片（Preferences 进程要 arm64e）。

TARGET = iphone:clang:16.0:15.0

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
ARCHS = arm64 arm64e
else
ARCHS = arm64
endif

ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

include $(THEOS)/makefiles/common.mk

# ---- tweak 实例：注入 com.phoenix.video ----
TWEAK_NAME = JiboPiP
JiboPiP_FILES = JiboPiP/Tweak.xm JiboPiP/SSEnhance.xm JiboPiP/JBSplash.xm JiboPiP/JBUpdate.xm JiboPiP/JBMute.xm JiboPiP/JBRisk.xm JiboPiP/JBPiP.xm JiboPiP/JBDanmaku.xm JiboPiP/JBPrefs.m
JiboPiP_FRAMEWORKS = UIKit AVKit AVFoundation QuartzCore CoreGraphics CoreFoundation
JiboPiP_CFLAGS = -IJiboPiP -fobjc-arc -Wno-unused-parameter -Wno-deprecated-declarations -Wno-unused-function

# ---- preference bundle 实例：设置面板 ----
BUNDLE_NAME = JiboPiPPrefs
JiboPiPPrefs_FILES = JiboPiP/JBPPrefListController.m JiboPiP/JBPrefs.m
JiboPiPPrefs_INSTALL_PATH = /Library/PreferenceBundles
JiboPiPPrefs_FRAMEWORKS = UIKit QuartzCore
JiboPiPPrefs_CFLAGS = -IJiboPiP -fobjc-arc
# PSListController 由系统 Preferences 框架在运行时提供，链接期动态查找放行
JiboPiPPrefs_LDFLAGS = -undefined dynamic_lookup
JiboPiPPrefs_CODESIGN_FLAGS = -SJiboPiP/JiboPiP.entitlements

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/$(TWEAK_NAME)_*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"
