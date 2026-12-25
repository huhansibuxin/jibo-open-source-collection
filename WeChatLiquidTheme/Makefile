export TARGET := iphone:clang:16.5:15.0
export ARCHS := arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WeChatLiquidTheme

# 注入侧主 dylib 只编 arm64：真机实测 arm64e 切片在微信进程加载期存在失败风险，
# arm64 单切片在 arm64e 设备上以兼容模式稳定运行（对齐 liquidass 真机可用包）。
# Prefs 设置 bundle 由其自身 Makefile 固定为 arm64+arm64e 双切片。
WeChatLiquidTheme_ARCHS := arm64

WeChatLiquidTheme_FILES = Tweak.x $(wildcard Glass/*.m) $(wildcard Hooks/*.x)
WeChatLiquidTheme_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-function -Wno-unused-but-set-variable
WeChatLiquidTheme_FRAMEWORKS = UIKit QuartzCore CoreGraphics CoreText
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
WeChatLiquidTheme_LIBRARIES += roothide
endif

include $(THEOS)/makefiles/tweak.mk

SUBPROJECTS += WeChatLiquidThemePrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
