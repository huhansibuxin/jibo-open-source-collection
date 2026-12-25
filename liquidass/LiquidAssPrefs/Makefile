include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = LiquidAssPrefs

LG_PACKAGE_VERSION := $(shell sed -n 's/^Version: //p' ../control | head -n 1)

PREF_LOCAL_FILES := $(wildcard *.m)
PREF_SHARED_FILES := ../Shared/LGSharedSupport.m ../Shared/LGLiveBackdropView.m ../Shared/LGFramework.m
# AltList 以源码内嵌，避免依赖外部 AltList.framework 的运行时路径
PREF_ALTLIST_FILES := $(wildcard ../vendor/AltList/*.m)
LiquidAssPrefs_FILES = $(PREF_LOCAL_FILES) $(PREF_SHARED_FILES) $(PREF_ALTLIST_FILES)
LiquidAssPrefs_FRAMEWORKS = UIKit QuartzCore CoreText CoreGraphics CoreMotion
LiquidAssPrefs_INSTALL_PATH = /Library/PreferenceBundles
LiquidAssPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I../Shared -I../vendor -Wno-tautological-pointer-compare -DLG_PACKAGE_VERSION=@\"$(LG_PACKAGE_VERSION)\"
ifeq ($(THEOS_TARGET_NAME),iphone_simulator)
LiquidAssPrefs_LDFLAGS += -undefined dynamic_lookup
else
LiquidAssPrefs_PRIVATE_FRAMEWORKS = Preferences
	LiquidAssPrefs_FRAMEWORKS += MobileCoreServices
endif
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
LiquidAssPrefs_CFLAGS += -DLG_SCHEME_ROOTHIDE=1
LiquidAssPrefs_CFLAGS += -F$(THEOS)/lib/iphone/rootless
LiquidAssPrefs_LDFLAGS += -F$(THEOS)/lib/iphone/rootless -Wl,-rpath,@loader_path/../../Frameworks
LiquidAssPrefs_LIBRARIES += roothide
else ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
LiquidAssPrefs_CFLAGS += -DLG_SCHEME_ROOTLESS=1
endif
LiquidAssPrefs_RESOURCE_FILES = ../changelogs

include $(THEOS_MAKE_PATH)/bundle.mk

after-stage::
	mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences
	cp Resources/entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/LiquidAssPrefs.plist
	ldid -S $(THEOS_STAGING_DIR)/Library/PreferenceBundles/LiquidAssPrefs.bundle/LiquidAssPrefs
