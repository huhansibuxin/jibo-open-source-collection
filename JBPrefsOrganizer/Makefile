# 季伯归类 (JBPrefsOrganizer) —— 设置页插件归类 越狱 tweak
#
# 无根 (rootless)：
#   make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
#
# 隐根 (roothide)：
#   make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
#
# 架构：roothide 包打 arm64+arm64e 双切片（arm64e 必须 macOS/Xcode 原生编译）；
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

# ---- tweak 实例：注入 com.apple.Preferences（设置 App）----
TWEAK_NAME = JBPrefsOrganizer

JBPrefsOrganizer_FILES = JBPrefsOrganizer/Tweak.xm \
                         JBPrefsOrganizer/JBCommon.m \
                         JBPrefsOrganizer/JBOrganizer.m \
                         JBPrefsOrganizer/JBControllers.m
JBPrefsOrganizer_FRAMEWORKS = UIKit Foundation CoreFoundation
JBPrefsOrganizer_CFLAGS = -IJBPrefsOrganizer -fobjc-arc -fobjc-exceptions \
                          -Wno-unused-parameter -Wno-deprecated-declarations
JBPrefsOrganizer_LDFLAGS = -undefined dynamic_lookup
JBPrefsOrganizer_CODESIGN_FLAGS = -SJBPrefsOrganizer/JBPrefsOrganizer.entitlements

# ---- preference bundle 实例：设置面板控制器二进制 ----
BUNDLE_NAME = JBPrefsOrganizerPrefs
JBPrefsOrganizerPrefs_FILES = JBPrefsOrganizer/JBPrefsRootListController.m
JBPrefsOrganizerPrefs_INSTALL_PATH = /Library/PreferenceBundles
JBPrefsOrganizerPrefs_FRAMEWORKS = UIKit
JBPrefsOrganizerPrefs_CFLAGS = -IJBPrefsOrganizer -fobjc-arc \
                               -Wno-unused-parameter -Wno-deprecated-declarations
# PSListController 由系统 Preferences 框架在运行时提供，链接期动态查找放行
JBPrefsOrganizerPrefs_LDFLAGS = -undefined dynamic_lookup
JBPrefsOrganizerPrefs_CODESIGN_FLAGS = -SJBPrefsOrganizer/JBPrefsOrganizer.entitlements

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

# 打包后把生成的 deb 复制到工程 packages/ 目录
after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/$(TWEAK_NAME)_*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"
