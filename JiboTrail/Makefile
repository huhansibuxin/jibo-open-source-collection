TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

# 架构策略（真机实测结论，别"顺手"改回 arm64e 主 dylib）：
#
#   主 dylib：两种环境都只出 arm64。
#     - rootless：arm64e 设备向下兼容加载 arm64。
#     - roothide：ellekit / TweakInject 接受 arm64；Linux clang11 旧 ABI
#       编出的 arm64e 切片会在加载期 readClass 自有类时 SIGBUS。
#
#   设置页二进制：两种环境都必须 arm64 + arm64e 双切片。
#     Preferences 进程 dlopen 只接受 arm64e，arm64 单切片报
#     "have 'arm64', need 'arm64e'"；A11 及更早机型只有 arm64。
ARCHS = arm64
JiboTrailPrefs_ARCHS = arm64 arm64e
export ARCHS

INSTALL_TARGET_PROCESSES = SpringBoard

ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

-include .local.mk

ADDITIONAL_CFLAGS += -Isrc

ifneq ($(shell command -v xcrun 2>/dev/null),)
TARGET_CODESIGN = /usr/bin/codesign
TARGET_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.trail
JiboTrailPrefs_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.trail.prefs
endif

include $(THEOS)/makefiles/common.mk

$(info [JiboTrail] scheme=$(THEOS_PACKAGE_SCHEME) ARCHS=$(ARCHS) TARGET=$(TARGET))

TWEAK_NAME = JiboTrail
JiboTrail_FILES = src/JBTTrailTweak.m src/JBTConfig.m
JiboTrail_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations
JiboTrail_OBJCFLAGS = -fobjc-arc
JiboTrail_FRAMEWORKS = Foundation CoreFoundation UIKit QuartzCore
JiboTrail_LDFLAGS = -Wl,-install_name,JiboTrail.dylib -Wl,-fixup_chains -Wl,-no_adhoc_codesign

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JiboTrail_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk

# 设置 bundle。不设 PRIVATE_FRAMEWORKS = Preferences：
# RootHide Theos 没有 Preferences.framework 的 stub，链接会报 framework not found。
# PSListController 运行时在 Preferences 进程内动态解析，故用 dynamic_lookup。
BUNDLE_NAME = JiboTrailPrefs
JiboTrailPrefs_FILES = prefs/JBTTrailPrefsController.m src/JBTConfig.m
JiboTrailPrefs_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations
JiboTrailPrefs_OBJCFLAGS = -fobjc-arc
JiboTrailPrefs_FRAMEWORKS = Foundation UIKit CoreFoundation
JiboTrailPrefs_INSTALL_PATH = /Library/PreferenceBundles
JiboTrailPrefs_RESOURCE_DIRS = prefs/Resources
JiboTrailPrefs_LDFLAGS = -Wl,-install_name,JiboTrailPrefs -Wl,-undefined,dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JiboTrailPrefs_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/bundle.mk

before-all::
	python3 resources.py
