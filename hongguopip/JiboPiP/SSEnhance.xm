// SS 增强模块（由用户提供的静态逻辑还原稿改造）
// 统一由一个开关控制：设置里「启用 SS 增强」→ key JBSSEnabled（默认开）
// 关掉后全部走 %orig，回到 App 原生行为。

#import <UIKit/UIKit.h>
#import "JBPrefs.h"

static BOOL SSEnhanceEnabled(void) {
    return [JBPrefs boolKey:"JBSSEnabled" default:YES];
}

%hook SSAudioPlayInspireAdManager
- (BOOL)hasNewUserTime {
    if (!SSEnhanceEnabled()) return %orig;
    return YES;
}
%end

%hook SSAudioPlayRecommendView
- (void)setRecommendItems:(id)items {
    if (!SSEnhanceEnabled()) { %orig; return; }
    (void)items;
}
%end

%hook SSAudioPlayTopicView
- (void)layoutSubviews {
    if (!SSEnhanceEnabled()) { %orig; return; }
}
%end

%hook SSAvatarView
- (id)initWithFrame:(CGRect)frame andAnimation:(BOOL)animation {
    if (!SSEnhanceEnabled()) return %orig;
    (void)frame;
    (void)animation;
    return nil;
}
%end

%hook SSUser
- (BOOL)isVip {
    if (!SSEnhanceEnabled()) return %orig;
    return YES;
}
%end

%hook SSUserCenterLiveShopSectionViewModel
- (void)fetchSectionData {
    if (!SSEnhanceEnabled()) { %orig; return; }
}
%end

%hook SSUserCenterMultipleModel
- (BOOL)isModelDisable {
    if (!SSEnhanceEnabled()) return %orig;
    return YES;
}
%end

%hook SSUserCenterVIPSectionViewModel
- (void)fetchSectionData {
    if (!SSEnhanceEnabled()) { %orig; return; }
}
%end

%hook SSUserVipInfo
- (BOOL)isVip {
    if (!SSEnhanceEnabled()) return %orig;
    return YES;
}
%end

%hook SSWalfareGoldBoxManager
- (BOOL)isEnable {
    if (!SSEnhanceEnabled()) return %orig;
    return NO;
}
%end
