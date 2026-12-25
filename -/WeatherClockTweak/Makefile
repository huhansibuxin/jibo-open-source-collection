# WeatherClock —— RootHide(roothide) 越狱 tweak
# 在装有 roothide/theos 的环境执行：make clean package THEOS_PACKAGE_SCHEME=roothide

# SpringBoard / 设置 App 都是 arm64e 进程，dylib 与面板二进制都必须带 arm64e 切片
ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:15.0
SDKROOT_PATCH = 1

include $(THEOS)/makefiles/common.mk

# ---- tweak 实例 1：注入 SpringBoard ----
TWEAK_NAME = WeatherClock
WeatherClock_FILES = \
	WeatherClock/Tweak.m \
	WeatherClock/WeatherClockView.m \
	WeatherClock/WeatherManager.m \
	WeatherClock/WeatherClockPrefs.m \
	WeatherClock/SpeedMonitor.m \
	WeatherClock/BatteryInfo.m
WeatherClock_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore IOKit
WeatherClock_LDFLAGS = -Wl,-fixup_chains
WeatherClock_CFLAGS = -fobjc-arc -fno-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/tweak.mk

# ---- tweak 实例 2：全局点按监听（App 内点空白关闭卡片）----
TWEAK_NAME = WCTap
WCTap_FILES = WeatherClock/WCTap.m
WCTap_FRAMEWORKS = CoreFoundation
WCTap_CFLAGS = -fno-objc-arc -Wno-unused-parameter

include $(THEOS_MAKE_PATH)/tweak.mk

# ---- preference bundle 实例：设置面板控制器二进制 ----
BUNDLE_NAME = WeatherClockPrefs
WeatherClockPrefs_FILES = WeatherClock/WeatherClockPrefListController.m
WeatherClockPrefs_INSTALL_PATH = /Library/PreferenceBundles
WeatherClockPrefs_FRAMEWORKS = UIKit
WeatherClockPrefs_CFLAGS = -IWeatherClock/Headers
# PSListController 由系统 Preferences 框架在运行时提供，链接期动态查找放行
WeatherClockPrefs_LDFLAGS = -undefined dynamic_lookup
WeatherClockPrefs_CODESIGN_FLAGS = -SWeatherClock/WeatherClock.entitlements

include $(THEOS_MAKE_PATH)/bundle.mk

# 打包后把生成的 deb 复制到工程 packages/ 目录（两个 tweak 共用同一个 Package）
after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/com.doubao.weatherclock_*.deb packages/ 2>/dev/null || true
	@echo "==> 产物见 packages/ 目录"
