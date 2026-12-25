ARCHS = arm64 arm64e
TARGET = iphone:clang:16.0:16.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = JiBoDao
JiBoDao_FILES = JiBoDao/JiBoDaoTweak.x JiBoDao/JBDIslandController.m JiBoDao/JBDIslandView.m JiBoDao/JBDMediaRemote.m JiBoDao/JBDPrefs.m JiBoDao/JBDPrefsClass.m
JiBoDao_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore
JiBoDao_CFLAGS = -IJiBoDao/Headers -fobjc-arc -fno-exceptions -fno-rtti -Wno-unused-parameter -Wno-deprecated-declarations
JiBoDao_LDFLAGS = -Wl,-fixup_chains -Wl,-undefined,dynamic_lookup -Wl,-install_name,@rpath/JiBoDao.dylib \
	-Wl,-rpath,/var/jb/usr/lib -Wl,-rpath,/var/jb/Library/Frameworks \
	-Wl,-rpath,@loader_path/.jbroot/usr/lib -Wl,-rpath,@loader_path/.jbroot/Library/Frameworks

include $(THEOS_MAKE_PATH)/tweak.mk

BUNDLE_NAME = JiBoDaoPrefs
JiBoDaoPrefs_FILES = JiBoDao/JBDPrefListController.m
JiBoDaoPrefs_INSTALL_PATH = /Library/PreferenceBundles
JiBoDaoPrefs_FRAMEWORKS = UIKit
JiBoDaoPrefs_CFLAGS = -IJiBoDao/Headers -fobjc-arc -fno-exceptions -fno-rtti
JiBoDaoPrefs_LDFLAGS = -undefined dynamic_lookup -Wl,-fixup_chains
JiBoDaoPrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk

after-package::
	@mkdir -p packages
	@cp -f $(THEOS_PACKAGE_DIR)/*.deb packages/ 2>/dev/null || true
