TARGET = iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = JiboSplit
JiboSplit_FILES = $(wildcard src/*.m) $(wildcard src/Core/*.c) $(wildcard src/SB/*.m) $(wildcard src/App/*.m)
JiboSplit_CFLAGS = -fobjc-arc -Isrc -Isrc/Core -Isrc/SB -Isrc/App \
	-Wno-deprecated-declarations -Wno-unused-function -Wno-nullability-completeness \
	-Wno-objc-method-access -Wno-incompatible-pointer-types
JiboSplit_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore
JiboSplit_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"