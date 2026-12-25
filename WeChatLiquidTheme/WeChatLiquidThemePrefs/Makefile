ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = WeChatLiquidThemePrefs

WeChatLiquidThemePrefs_FILES = WXRootListController.m
WeChatLiquidThemePrefs_INSTALL_PATH = /Library/PreferenceBundles
WeChatLiquidThemePrefs_FRAMEWORKS = UIKit QuartzCore
WeChatLiquidThemePrefs_PRIVATE_FRAMEWORKS = Preferences
WeChatLiquidThemePrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
WeChatLiquidThemePrefs_CFLAGS += -F$(THEOS)/lib/iphone/rootless
WeChatLiquidThemePrefs_LDFLAGS += -F$(THEOS)/lib/iphone/rootless -Wl,-rpath,@loader_path/../../Frameworks
WeChatLiquidThemePrefs_LIBRARIES += roothide
endif
WeChatLiquidThemePrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk
