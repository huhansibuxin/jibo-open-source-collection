TARGET := iphone:clang:16.5:15.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := JiboSplitCore
JiboSplitCore_FILES := $(wildcard src/grace/*.m) src/JiboPanel.m
JiboSplitCore_CFLAGS := -fobjc-arc -Isrc -Isrc/grace -Wno-unused-variable -Wno-unused-but-set-variable \
  -Wno-unused-but-set-global -Wno-unused-function -Wno-unused-parameter -Wno-arc-retain-cycles \
  -Wno-error=arc-performSelector-leaks -Wno-error=deprecated-declarations -Wno-error=incompatible-pointer-types \
  -Wno-error=implicit-function-declaration -Wno-error=nontrivial-memaccess -Wno-error=unused-result \
  -Wno-error=unknown-warning-option -Wno-unknown-warning-option
JiboSplitCore_LDFLAGS := -Wl,-x
JiboSplitCore_FRAMEWORKS := UIKit QuartzCore CoreGraphics CoreImage IOSurface

TWEAK_NAME += JiboSplitProbe
JiboSplitProbe_FILES := src/JBProbe.m
JiboSplitProbe_CFLAGS := -fobjc-arc
JiboSplitProbe_FRAMEWORKS := UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

before-package::
	@if [ -d layout/Library/PreferenceBundles/JiboSplit.bundle ]; then \
	  bash tools/build_prefs.sh; \
	  mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle; \
	  cp -f .build-prefs/JiboSplit $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit; \
	  chmod 755 $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit; \
	  $(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplit; \
	fi
	[ -f tools/objc_isa.py ] && python3 tools/objc_isa.py $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib || true
	[ -f tools/pac.py ] && python3 tools/pac.py $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib || true
	$(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib
	$(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitProbe.dylib
	@# 0.8.5：随包在设置包目录里带一份 dylib + plist 当保底源。
	@# 实测这台隐根机上 dpkg 收包时 Library/MobileSubstrate 那份没有落进 chroot，
	@# postinst 找不到源文件就一直留着旧 dylib；而 PreferenceBundle 目录一定写得进去。
	@if [ -d $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle ]; then \
	  cp -f $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.dylib \
	        $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplitCore.dylib; \
	  cp -f $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/JiboSplitCore.plist \
	        $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplitCore.plist; \
	  chmod 644 $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplitCore.dylib; \
	  chmod 644 $(THEOS_STAGING_DIR)/Library/PreferenceBundles/JiboSplit.bundle/JiboSplitCore.plist; \
	fi
