TARGET := iphone:clang:16.5:15.0
ARCHS := arm64
DEBUG := 0
FINALPACKAGE := 1
THEOS_PACKAGE_DEBUG := 0
include $(THEOS)/makefiles/common.mk
TWEAK_NAME := JiboBatteryIcon JiboBatteryPrefsActions
JiboBatteryIcon_USE_MODULES := 0
JiboBatteryPrefsActions_USE_MODULES := 0
JiboBatteryIcon_FILES := src/JBTweak.m src/JBIconCore.c
JiboBatteryIcon_CFLAGS := -Wall -Wextra -Werror -Wno-deprecated-declarations
JiboBatteryIcon_OBJCFLAGS := -fobjc-arc -fblocks
JiboBatteryIcon_FRAMEWORKS := UIKit Foundation QuartzCore CoreFoundation CoreGraphics IOKit
JiboBatteryIcon_LDFLAGS := -Wl,-fixup_chains -Wl,-no_adhoc_codesign
JiboBatteryPrefsActions_FILES := src/JBSupport.m
JiboBatteryPrefsActions_CFLAGS := -Wall -Wextra -Werror -Wno-deprecated-declarations
JiboBatteryPrefsActions_OBJCFLAGS := -fobjc-arc -fblocks
JiboBatteryPrefsActions_FRAMEWORKS := UIKit Foundation
JiboBatteryPrefsActions_LDFLAGS := -Wl,-fixup_chains -Wl,-no_adhoc_codesign
include $(THEOS_MAKE_PATH)/tweak.mk
# Pure inline PreferenceLoader page; the separate action dylib is Preferences-only.
