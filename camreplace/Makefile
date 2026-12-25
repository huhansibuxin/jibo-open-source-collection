# 拍照替换 —— 用相册素材替换摄像头画面（预览 / 录像 / 拍照） 越狱 tweak
#
# 无根 (rootless)：
#   make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
#
# 隐根 (roothide)：
#   make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0
#
# 架构：arm64 + arm64e 双切片（设置包必须带 arm64e，Preferences 进程只收 arm64e；
# 主 dylib 用 macOS/Xcode 工具链编出的原生 arm64e 也可以正常加载）。

TARGET = iphone:clang:16.0:15.0
ARCHS = arm64 arm64e

ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

include $(THEOS)/makefiles/common.mk

# ---- tweak 实例：注入微信 / 相机 / 照片 App ----
TWEAK_NAME = JiboCamReplace

JiboCamReplace_FILES = Tweak.xm JBCamReplace.m
JiboCamReplace_FRAMEWORKS = UIKit AVFoundation CoreMedia CoreVideo QuartzCore CoreImage ImageIO
JiboCamReplace_CFLAGS = -fobjc-arc -fobjc-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations -Wno-unused-function
JiboCamReplace_CODESIGN_FLAGS = -SCamReplace.entitlements
# 不链 libsubstrate：hook 全部用 method_setImplementation / class_addMethod 完成，
# 避免 roothide / ellekit 下 substrate 库路径差异导致 dylib 加载失败。

include $(THEOS_MAKE_PATH)/tweak.mk

# ---- preference bundle 实例：设置页 ----
BUNDLE_NAME = CamReplacePrefs
CamReplacePrefs_FILES = CamReplacePrefs/CamReplacePrefListController.m
CamReplacePrefs_INSTALL_PATH = /Library/PreferenceBundles
CamReplacePrefs_FRAMEWORKS = UIKit QuartzCore AVFoundation CoreMedia CoreVideo
CamReplacePrefs_CFLAGS = -ICamReplacePrefs -fobjc-arc -fobjc-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations
CamReplacePrefs_LDFLAGS = -undefined dynamic_lookup
CamReplacePrefs_CODESIGN_FLAGS = -SCamReplace.entitlements
CamReplacePrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk

after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"
