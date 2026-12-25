TARGET = iphone:clang:latest:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME ?= rootless

# 发布构建：FINALPACKAGE=1 才出正式包，否则 Theos 会生成 +debug 后缀。
# 只设 THEOS_PACKAGE_DEBUG=0 不够 —— 这是季音/JiboSplit 都踩过的坑。
ifeq ($(THEOS_PACKAGE_DEBUG),0)
FINALPACKAGE = 1
DEBUG = 0
endif

include $(THEOS)/makefiles/common.mk

# ---- SpringBoard 侧：短柄 + 环形快捷菜单 + 剪贴板历史 ----
TWEAK_NAME = JiboQuick
JiboQuick_FILES = Sources/JBSEntry.m \
                  Sources/JBSQuickController.m \
                  Sources/JBSRingView.m \
                  Sources/JBSActions.m \
                  Sources/JBSCommon.m \
                  Sources/JBSClipStore.m \
                  Sources/JBSClipPanel.m \
                  Sources/JBSRegionShot.m \
                  Sources/JBSLongShotV2.m \
                  Sources/ls/JLSFrame.c \
                  Sources/ls/JLSTrack.c \
                  Sources/ls/JLStitch.c \
                  Sources/ls/JLSFlow.c \
                  Sources/ls/JLSQueue.c \
                  Sources/ls/JLSPng.c \
                  Sources/ls/JLSCapture.m \
                  Sources/ls/JLSStitchCore.c \
                  Sources/JBSLicense.m \
                  Sources/JBScreenRecorder.m \
                  Sources/JBAngel.m \
                  Sources/JBSNotice.m

# sqlite3 是系统库，直接链；不要自己带一份，roothide 下会冲突。
JiboQuick_FRAMEWORKS = Foundation UIKit CoreFoundation QuartzCore ReplayKit CoreMedia IOSurface
JiboQuick_LIBRARIES = sqlite3 z
JiboQuick_CFLAGS = -fobjc-arc -fobjc-arc-exceptions -fobjc-exceptions -ISources/ls \
                   -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
                  
JiboQuick_CODESIGN_FLAGS = -SSources/JiboQuick.entitlements

# ---- App 侧：粘贴助手（只监听一条 Darwin 通知，不 hook 任何类） ----
# 为什么要单独一个注入目标：短柄面板在 SpringBoard 里，跨进程碰不到前台 App
# 的输入框；给 App 注入一个极小的 dylib 是唯一稳的做法（见 Sources/JBSAppPaste.m）。
TWEAK_NAME += JiboPaste
JiboPaste_FILES = Sources/JBSAppPaste.m
JiboPaste_FRAMEWORKS = Foundation UIKit CoreFoundation
JiboPaste_CFLAGS = -fobjc-arc -fobjc-exceptions -Wall -Wextra \
                   -Wno-unused-parameter -Wno-deprecated-declarations

# ---- 微信侧：收款码直达（注入 com.tencent.xin，只听一条通知 + 页内点一次） ----
# 微信没有收款码 scheme，收款码只能进「收付款」页点「收款」。
# 这个 dylib 让那次点击由插件替用户完成，所以必须注入微信进程。
TWEAK_NAME += JiboQuickWX
JiboQuickWX_FILES = Sources/JBSWeChatReceive.m
JiboQuickWX_FRAMEWORKS = Foundation UIKit CoreFoundation
JiboQuickWX_CFLAGS = -fobjc-arc -fobjc-exceptions \
                     -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations

# ---- 设置页：真正的 PreferenceBundle 可执行文件 ----
# 和 JiboSplit 同一套做法：按 tweak 编译，staging 后把 dylib 搬进 bundle
# 改名成 JiboQuickPrefs，并删掉注入副本 —— 设置包里只有一个自包含的 Mach-O。
TWEAK_NAME += JiboQuickPrefs
JiboQuickPrefs_FILES = Prefs/Prefs.m \
                       Sources/JBSLicense.m
JiboQuickPrefs_FRAMEWORKS = Foundation UIKit
# 设置页直接读 clip.db（不再引用主插件的类），所以要自己链 sqlite3
JiboQuickPrefs_LIBRARIES = sqlite3
JiboQuickPrefs_CFLAGS = -fobjc-arc -fobjc-exceptions \
                        -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
                       
JiboQuickPrefs_LDFLAGS = -undefined dynamic_lookup
JiboQuickPrefs_CODESIGN_FLAGS = -SPrefs/JiboQuickPrefs.entitlements

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
JiboQuick_LIBRARIES += roothide
else ifneq ($(THEOS_PACKAGE_SCHEME),rootless)
$(error Select rootless or roothide)
endif

include $(THEOS_MAKE_PATH)/tweak.mk