TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless
INSTALL_TARGET_PROCESSES = SpringBoard

ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = JiboDancer
JiboDancer_FILES = src/JBDEntry.m src/JBDConfig.m src/JBDChoreo.m src/JBDFigure.m src/JBDWindow.m
JiboDancer_FRAMEWORKS = Foundation UIKit QuartzCore CoreGraphics
JiboDancer_CFLAGS = -fobjc-arc -fobjc-exceptions -Wall -Wextra -Wno-unused-parameter -Wno-unused-variable -Wno-deprecated-declarations -Wno-objc-missing-super-calls
JiboDancer_LDFLAGS = -undefined dynamic_lookup

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JiboDancer_LIBRARIES += roothide
else ifneq ($(THEOS_PACKAGE_SCHEME),rootless)
$(error Select rootless or roothide)
endif

BUNDLE_NAME = JiboDancerSettings
JiboDancerSettings_FILES = src/JBDSettings.m src/JBDConfig.m
JiboDancerSettings_FRAMEWORKS = Foundation UIKit
JiboDancerSettings_CFLAGS = -fobjc-arc -fobjc-exceptions -Wall -Wextra -Wno-unused-parameter -Wno-unused-variable -Wno-deprecated-declarations
JiboDancerSettings_LDFLAGS = -undefined dynamic_lookup
JiboDancerSettings_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk