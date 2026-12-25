TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

PACKAGE_FORMAT := deb
THEOS_PACKAGE_USE_DM := 1
THEOS_PACKAGE_COMPRESSION_FORMAT := gzip

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME := JiboMonitor

JiboMonitor_FILES := \
    JiboMonitor/main.m \
    JiboMonitor/JMModel.m \
    JiboMonitor/JMCollector.m \
    JiboMonitor/JMInventory.m \
    JiboMonitor/JMAudit.m \
    JiboMonitor/UI/JMTheme.m \
    JiboMonitor/UI/JMAppCell.m \
    JiboMonitor/UI/JMOverviewVC.m \
    JiboMonitor/UI/JMAppsVC.m \
    JiboMonitor/UI/JMTweaksScanVC.m \
    JiboMonitor/UI/JMProtectVC.m

JiboMonitor_FRAMEWORKS := UIKit Foundation CoreGraphics QuartzCore
JiboMonitor_LIBRARIES := sqlite3

# Info.plist 必须一起进 bundle，否则 SpringBoard 不认这个 App（桌面看不到图标）
JiboMonitor_RESOURCE_FILES := $(wildcard $(THEOS_PROJECT_DIR)/JiboMonitor/AppIcon*.png) \
    $(THEOS_PROJECT_DIR)/JiboMonitor/Info.plist

INC := -I$(THEOS_PROJECT_DIR)/include -I$(THEOS_PROJECT_DIR)/JiboMonitor -I$(THEOS_PROJECT_DIR)/JiboMonitor/UI

JiboMonitor_CFLAGS := -fobjc-arc $(INC) \
    -Wno-deprecated-declarations -Wno-unused-variable \
    -Wno-unused-function -Wno-nullability-completeness -Wno-unused-parameter

JiboMonitor_CODESIGN_FLAGS := -S$(THEOS_PROJECT_DIR)/JiboMonitor/JiboMonitor.entitlements
JiboMonitor_INSTALL_PATH := /Applications

include $(THEOS_MAKE_PATH)/application.mk

# TOOL_NAME 不能叫 jmctl：源码目录就叫 jmctl/，产物同名会 EISDIR
TOOL_NAME := jibo-jmctl
jibo-jmctl_FILES := jmctl/main.c
jibo-jmctl_INSTALL_PATH := /usr/bin
jibo-jmctl_CFLAGS := -O2 $(INC)
include $(THEOS_MAKE_PATH)/tool.mk

include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "chmod 4755 /usr/bin/jibo-jmctl || true"
	install.exec "ln -sf /usr/bin/jibo-jmctl /usr/bin/jmctl 2>/dev/null || true"
	install.exec "uicache -p /Applications/JiboMonitor.app || uicache -a || true"