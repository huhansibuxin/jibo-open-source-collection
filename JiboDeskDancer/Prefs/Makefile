TARGET := iphone:clang:latest:15.0
# Preferences 进程 dlopen 只接受 arm64e，必须双切片
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := Preferences

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME := JiboDeskDancerPrefs

JiboDeskDancerPrefs_FILES := DDRootListController.m
JiboDeskDancerPrefs_CFLAGS += -fobjc-arc
JiboDeskDancerPrefs_FRAMEWORKS += UIKit
# 不直接链 Preferences.framework（部分 SDK 里没有私有框架桩），
# PSListController 等符号交给 Preferences 进程运行时解析
JiboDeskDancerPrefs_LDFLAGS += -Wl,-undefined,dynamic_lookup
JiboDeskDancerPrefs_INSTALL_PATH += /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
