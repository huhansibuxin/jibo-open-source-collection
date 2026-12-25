TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

# 架构策略（真机实测结论，别"顺手"改回 arm64e 主 dylib）：
#
#   主 dylib：两种环境都只出 arm64。
#     - rootless：arm64e 设备向下兼容加载 arm64。
#     - roothide：ellekit / TweakInject 接受 arm64；而用 Linux clang11 旧 ABI
#       编出来的 arm64e 切片会在加载期 readClass 自有类时 SIGBUS。
#
#   设置页二进制：两种环境都必须 arm64 + arm64e 双切片。
#     Preferences 进程 dlopen 只接受 arm64e，arm64 单切片会报
#     "have 'arm64', need 'arm64e'"；而 A11 及更早机型只有 arm64。
#     原生 arm64e 需 macOS Xcode 工具链，CI 已固定 macos-15-intel。
ARCHS = arm64
FengNiaoPrefs_ARCHS = arm64 arm64e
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
TARGET_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.fengniao.overspeed
FengNiaoPrefs_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.fengniao.overspeed.prefs
endif

include $(THEOS)/makefiles/common.mk

$(info [FengNiao] scheme=$(THEOS_PACKAGE_SCHEME) ARCHS=$(ARCHS) TARGET=$(TARGET))

TWEAK_NAME = Jibofengniao
Jibofengniao_FILES = src/FNSTweak.m src/FNSConfig.m src/FNSNet.m
Jibofengniao_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations
Jibofengniao_OBJCFLAGS = -fobjc-arc -fblocks
Jibofengniao_FRAMEWORKS = Foundation CoreFoundation CoreLocation UIKit
Jibofengniao_LDFLAGS = -Wl,-install_name,Jibofengniao.dylib

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
Jibofengniao_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk

# 设置 bundle。不设 PRIVATE_FRAMEWORKS = Preferences：
# RootHide Theos 没有 Preferences.framework 的 stub，链接会报
# `ld: framework 'Preferences' not found`。PSListController 运行时在
# Preferences 进程内，动态查找即可解析，故用 dynamic_lookup。
BUNDLE_NAME = FengNiaoPrefs
FengNiaoPrefs_FILES = prefs/FNSRootListController.m src/FNSConfig.m
FengNiaoPrefs_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations
FengNiaoPrefs_OBJCFLAGS = -fobjc-arc -fblocks
FengNiaoPrefs_FRAMEWORKS = Foundation UIKit CoreFoundation CoreLocation
FengNiaoPrefs_INSTALL_PATH = /Library/PreferenceBundles
FengNiaoPrefs_RESOURCE_DIRS = prefs/Resources
FengNiaoPrefs_LDFLAGS = -Wl,-install_name,FengNiaoPrefs -Wl,-undefined,dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
FengNiaoPrefs_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/bundle.mk

before-all::
	python3 resources.py