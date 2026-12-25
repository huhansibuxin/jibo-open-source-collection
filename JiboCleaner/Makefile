# JiboCleaner —— Theos 打包外壳（rootless / roothide 双方案）
#
# 真身仍是 Swift/Xcode 工程 JiboCleaner.xcodeproj；这里用 Theos 的
# xcodeproj 实例类型把它纳管，从而复用 THEOS_PACKAGE_SCHEME 的打包能力：
#
#   rootless -> 安装前缀 /var/jb，包 Architecture = iphoneos-arm64
#   roothide -> 无 /var/jb 前缀，包 Architecture = iphoneos-arm64e
#
# 用法（CI 里由 .github/workflows/build-theos.yml 调用）：
#   make clean package THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_DEBUG=0
#   make clean package THEOS_PACKAGE_SCHEME=roothide THEOS_PACKAGE_DEBUG=0

# 版本号只在这一处维护；workflow 会读它去改 control 与产物文件名。
PACKAGE_VERSION = 1.6.0

export ARCHS = arm64

# Theos 自身只认 DEBUG / FINALPACKAGE，不认 THEOS_PACKAGE_DEBUG。
# 这里显式映射，否则 THEOS_PACKAGE_DEBUG=0 会静默走成 Debug 包（不 strip、-O0）。
ifeq ($(THEOS_PACKAGE_DEBUG),0)
override DEBUG := 0
override FINALPACKAGE := 1
endif

# 目标系统 iOS 15.0 – 17.3.1 全系列机型：部署版本取最低的 15.0，
# 产出 arm64 切片（arm64e 设备可直接加载 arm64）。
export TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

XCODEPROJ_NAME = JiboCleaner

JiboCleaner_XCODE_SCHEME = JiboCleaner
JiboCleaner_INSTALL_PATH = /Applications

JiboCleaner_XCODEFLAGS = \
	IPHONEOS_DEPLOYMENT_TARGET=15.0 \
	MARKETING_VERSION=$(PACKAGE_VERSION) \
	CURRENT_PROJECT_VERSION=1 \
	CODE_SIGNING_ALLOWED=NO \
	CODE_SIGNING_REQUIRED=NO \
	ARCHS=arm64 \
	ONLY_ACTIVE_ARCH=NO

# 签名必须带 entitlements：Theos 默认只用 ldid 裸签，缺 platform-application /
# no-sandbox 时装上去是沙盒态，扫不出 /var 全盘。这里把工程里的整份 plist 灌进主二进制。
JiboCleaner_CODESIGN_FLAGS = -S$(THEOS_PROJECT_DIR)/JiboCleaner/JiboCleaner.entitlements

include $(THEOS_MAKE_PATH)/xcodeproj.mk

# 打包前：纠正维护脚本权限（git 不保存可执行位，dpkg 会以 bad permissions 拒绝打包）
before-package::
	@if [ -d "$(THEOS_LAYOUT_DIR)/DEBIAN" ]; then \
		chmod 0755 "$(THEOS_LAYOUT_DIR)/DEBIAN/postinst" 2>/dev/null || true; \
		chmod 0755 "$(THEOS_LAYOUT_DIR)/DEBIAN/prerm" 2>/dev/null || true; \
		chmod 0755 "$(THEOS_LAYOUT_DIR)/DEBIAN/postrm" 2>/dev/null || true; \
		echo "layout/DEBIAN 维护脚本权限已纠正为 0755"; \
	fi

# 打包前：给 staged .app 注入 entitlements（全盘读取所需），并纠正维护脚本权限
before-package::
	@if [ -d "$(THEOS_STAGING_DIR)/Applications/JiboCleaner.app" ]; then \
		ldid -S"$(CURDIR)/JiboCleaner/JiboCleaner.entitlements" \
			"$(THEOS_STAGING_DIR)/Applications/JiboCleaner.app/JiboCleaner"; \
		echo "ldid 注入 entitlements 完成"; \
	else \
		echo "警告：staging 目录里没有 JiboCleaner.app，跳过签名"; \
	fi
	@if [ -d "$(THEOS_LAYOUT_DIR)/DEBIAN" ]; then \
		chmod 0755 "$(THEOS_LAYOUT_DIR)/DEBIAN/postinst" 2>/dev/null || true; \
		chmod 0755 "$(THEOS_LAYOUT_DIR)/DEBIAN/prerm" 2>/dev/null || true; \
		echo "layout/DEBIAN 权限已纠正"; \
	fi
