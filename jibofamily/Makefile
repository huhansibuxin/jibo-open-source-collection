# 季伯全家桶 —— 设置包（theos 工程，可选）
# 本机已用 build.sh + pack.sh 出包；此 Makefile 供 CI / macOS 工具链重编设置包。

ARCHS = arm64 arm64e
TARGET = iphone:clang:16.0:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = JiBoFamilyPrefs
JiBoFamilyPrefs_FILES = JiBoFamily/JBFamilyRootListController.m
JiBoFamilyPrefs_INSTALL_PATH = /Library/PreferenceBundles
JiBoFamilyPrefs_FRAMEWORKS = UIKit Foundation
JiBoFamilyPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
JiBoFamilyPrefs_LDFLAGS = -undefined dynamic_lookup
JiBoFamilyPrefs_CODESIGN_FLAGS = -SJiBoFamily/JiBoFamily.entitlements

include $(THEOS_MAKE_PATH)/bundle.mk
