#import <Foundation/Foundation.h>
#import <objc/runtime.h>

/// 在 Preferences 进程里动态造一个 PSListController 子类，
/// 只做一件事：从当前 bundle 的 Root.plist 加载设置项。
/// 这样设置页不再需要任何自签名的可执行文件。
static char kSpecifiersKey;

static id JBDLoadSpecifiers(id self, SEL _cmd) {
    NSArray *cached = objc_getAssociatedObject(self, &kSpecifiersKey);
    if (cached) return cached;
    SEL sel = NSSelectorFromString(@"loadSpecifiersFromPlistName:target:");
    if (![self respondsToSelector:sel]) return nil;
    typedef id (*Fn)(id, SEL, NSString *, id);
    Fn fn = (Fn)[self methodForSelector:sel];
    NSArray *arr = fn(self, sel, @"Root", self);
    if (arr) objc_setAssociatedObject(self, &kSpecifiersKey, arr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return arr;
}

void JBDInstallPrefsClass(void) {
    if (objc_getClass("JBDPrefListController")) return;
    Class base = objc_getClass("PSListController");
    if (!base) return;
    Class cls = objc_allocateClassPair(base, "JBDPrefListController", 0);
    if (!cls) return;
    class_addMethod(cls, @selector(specifiers), (IMP)JBDLoadSpecifiers, "@@:");
    objc_registerClassPair(cls);
}
