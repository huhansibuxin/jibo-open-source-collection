#ifndef JBS_APPLIST_H
#define JBS_APPLIST_H

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, JBSAppCategory) {
    JBSAppCategoryCommon = 0,
    JBSAppCategoryWork   = 1,
    JBSAppCategoryLife   = 2,
    JBSAppCategoryAll    = 3
};

@interface JBSAppItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *category;
@end

@interface JBSAppList : NSObject
+ (NSArray<JBSAppItem *> *)appsForCategory:(JBSAppCategory)cat;
+ (NSArray<JBSAppItem *> *)search:(NSString *)query;
+ (UIImage *)iconForBundle:(NSString *)bid size:(CGFloat)size;
+ (NSArray<NSString *> *)favoriteBundleIDs;
+ (void)setFavorite:(NSString *)bid on:(BOOL)on;
+ (void)noteRecent:(NSString *)bid;
@end

#endif