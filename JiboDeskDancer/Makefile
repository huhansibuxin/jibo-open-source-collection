export PACKAGE_VERSION := 1.0.2

TARGET := iphone:clang:latest:15.0
# SpringBoard 侧只编 arm64：Linux clang 出的 arm64e 旧 ABI 切片会在加载期 readClass 崩
ARCHS := arm64
THEOS_PACKAGE_SCHEME ?= rootless
export THEOS_PACKAGE_SCHEME

INSTALL_TARGET_PROCESSES := SpringBoard

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

TWEAK_NAME := jibodeskdancer
jibodeskdancer_FILES := Sources/JiboDancer.m
jibodeskdancer_CFLAGS := -fobjc-arc -fvisibility=hidden \
	-Wno-unused-variable -Wno-unused-function -Wno-unused-parameter \
	-Wno-deprecated-declarations -Wno-incompatible-pointer-types
jibodeskdancer_FRAMEWORKS := UIKit QuartzCore CoreGraphics CoreFoundation
jibodeskdancer_LDFLAGS := -Wl,-x

include $(THEOS_MAKE_PATH)/tweak.mk
