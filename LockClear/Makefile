TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless
INSTALL_TARGET_PROCESSES = SpringBoard
ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif
ifneq ($(shell command -v xcrun 2>/dev/null),)
TARGET_CODESIGN = /usr/bin/codesign
TARGET_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier com.jiboteng.lockclear
JBLockClearPrefs_CODESIGN_FLAGS = --force --sign - --timestamp=none --identifier com.jiboteng.lockclear.prefs
endif
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = LockClear
LockClear_FILES = LockClear.m
LockClear_FRAMEWORKS = Foundation UIKit CoreFoundation CoreGraphics QuartzCore
LockClear_CFLAGS = -fobjc-arc -fobjc-arc-exceptions -fobjc-exceptions -Wno-deprecated-declarations -Wno-unused-parameter
BUNDLE_NAME = JBLockClearPrefs
JBLockClearPrefs_FILES = Prefs.m
JBLockClearPrefs_INSTALL_PATH = /Library/PreferenceBundles
JBLockClearPrefs_RESOURCE_DIRS = Resources
JBLockClearPrefs_FRAMEWORKS = Foundation UIKit
JBLockClearPrefs_CFLAGS = -fobjc-arc -fobjc-exceptions -Wno-deprecated-declarations -Wno-unused-parameter
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
LockClear_LIBRARIES += roothide
JBLockClearPrefs_LIBRARIES += roothide
else ifneq ($(THEOS_PACKAGE_SCHEME),rootless)
$(error Select rootless or roothide)
endif
include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

after-stage::
	python3 resources.py "$(THEOS_STAGING_DIR)"
