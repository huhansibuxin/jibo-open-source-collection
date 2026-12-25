#import <UIKit/UIKit.h>
#import "JMScreens.h"
#import "JMCollector.h"
#import "JMAudit.h"

@interface JMAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation JMAppDelegate

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [JMTheme bg];

    /* 后台先把数据采一遍，界面一进来就有内容 */
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[JMCollector shared] refreshAll];
    });

    JMRootTBC *root = [JMRootTBC new];
    self.window.rootViewController = root;
    [self.window makeKeyAndVisible];

    /* 首次启动自动体检一次 */
    static BOOL sFirstRun = YES;
    if (sFirstRun) {
        sFirstRun = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[JMProtector shared] reload];
        });
    }
    return YES;
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
    /* 清掉体积缓存，避免占用 */
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([JMAppDelegate class]));
    }
}