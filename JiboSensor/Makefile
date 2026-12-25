TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

# 架构按 scheme 显式决定，不依赖外部环境推断：
#   rootless（iphoneos-arm64）  -> arm64（arm64e 设备向后兼容加载）
#   roothide（iphoneos-arm64e） -> arm64e（隐根环境的主力 ABI）
# 注意：用 override 语义，防止命令行/环境里的 ARCHS 把这里覆盖掉。
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
ARCHS = arm64e
else
ARCHS = arm64
endif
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
TARGET_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.sensor
JBSensorPrefs_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier local.jibo.sensor.prefs
endif

include $(THEOS)/makefiles/common.mk

# 先打印实际生效的配置，避免"以为在编 arm64e 其实在编 arm64"
$(info [JiboSensor] scheme=$(THEOS_PACKAGE_SCHEME) ARCHS=$(ARCHS) TARGET=$(TARGET))

TWEAK_NAME = JiboSensor
JiboSensor_FILES = src/SSTweak.m src/SSConfig.m
JiboSensor_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations
JiboSensor_OBJCFLAGS = -fobjc-arc -fblocks
JiboSensor_FRAMEWORKS = Foundation CoreFoundation CoreMotion UIKit
JiboSensor_LDFLAGS = -Wl,-install_name,JiboSensor.dylib

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JiboSensor_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/tweak.mk

# 设置 bundle。注意：不设 PRIVATE_FRAMEWORKS = Preferences。
# RootHide Theos 没有 Preferences.framework 的 stub，链接会报
# `ld: framework 'Preferences' not found`。PSListController 运行时在
# Preferences 进程内，动态查找即可解析，故用 dynamic_lookup。
BUNDLE_NAME = JBSensorPrefs
JBSensorPrefs_FILES = prefs/SSRootListController.m prefs/SSAppPicker.m src/SSConfig.m
JBSensorPrefs_CFLAGS = -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations
JBSensorPrefs_OBJCFLAGS = -fobjc-arc -fblocks
JBSensorPrefs_FRAMEWORKS = Foundation UIKit CoreFoundation CoreMotion
JBSensorPrefs_INSTALL_PATH = /Library/PreferenceBundles
JBSensorPrefs_RESOURCE_DIRS = prefs/Resources
JBSensorPrefs_LDFLAGS = -Wl,-install_name,JBSensorPrefs -Wl,-undefined,dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JBSensorPrefs_LIBRARIES += roothide
endif

include $(THEOS_MAKE_PATH)/bundle.mk

# 图标必须在 make 之前生成（见 resources.py 说明）
before-all::
	python3 resources.py