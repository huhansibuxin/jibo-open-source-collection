// SSAppPicker.m — 自定义应用选择页（自建 UITableView，不用私有 PSSpecifier）
//
// 为什么不用 PSSpecifier 动态生成行：
//  PSSpecifier / PSListController 都是私有类，构造与 cell 复用规则随系统版本变化，
//  上次正是因为依赖它们的内部行为（_specifiers ivar、-bundle）才出现空白页。
//  这里改成完全自控制的 UIViewController + UITableView：
//  行为可预测，出问题也只看自己的代码。
//
// 枚举已安装 App 仍要私有 LSApplicationWorkspace。这里只用两个方法，
// 且只通过对象指针发消息、不访问任何 ivar，所以静态声明接口是安全的
// （不会像 PSListController 那样踩到 ivar 布局错位）。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SSShared.h"

// ---- 私有 LS 接口的最小声明（只声明用到的方法）----
@interface SSLSApplicationProxy : NSObject
- (NSString *)applicationIdentifier;
- (NSString *)localizedName;
@end

@interface SSLSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end

// 返回 @[ @{@"id": bundleID, @"name": 显示名} ]，按显示名排序
NSArray *SSInstalledApps(void);
NSArray *SSInstalledApps(void) {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (wsCls) {
        SSLSApplicationWorkspace *ws = [wsCls defaultWorkspace];
        NSArray *list = [ws allInstalledApplications];
        if ([list isKindOfClass:NSArray.class]) {
            NSMutableArray *out = [NSMutableArray array];
            for (id item in list) {
                if (![item isKindOfClass:NSObject.class]) continue;
                if (![item respondsToSelector:@selector(applicationIdentifier)]) continue;
                NSString *bid = [(SSLSApplicationProxy *)item applicationIdentifier];
                if (![bid isKindOfClass:NSString.class] || bid.length == 0) continue;
                NSString *name = nil;
                if ([item respondsToSelector:@selector(localizedName)])
                    name = [(SSLSApplicationProxy *)item localizedName];
                if (![name isKindOfClass:NSString.class] || name.length == 0) name = bid;
                [out addObject:@{ @"id": bid, @"name": name }];
            }
            return [out sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,
                                                                      NSDictionary *b) {
                return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
            }];
        }
    }
    return @[];
}

@interface SSAppPickerController : UIViewController <UITableViewDataSource,
                                                    UITableViewDelegate,
                                                    UISearchBarDelegate>
@end

@implementation SSAppPickerController {
    UITableView *_table;
    UISearchBar *_search;
    NSArray        *_all;       // 全部 App（未过滤）
    NSArray        *_shown;     // 当前显示
    NSMutableSet   *_picked;    // 勾选的 bundle id
    NSMutableSet   *_baseline;  // 打开时的快照，用于判断是否需要保存
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择生效的应用";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                      target:self
                                                      action:@selector(ss_cancel)];

    _all = SSInstalledApps();
    _shown = _all;
    _picked = [NSMutableSet setWithArray:SSReadAppList()];
    _baseline = [NSMutableSet setWithSet:_picked];

    _search = [[UISearchBar alloc] init];
    _search.placeholder = @"搜索 App 名称或 Bundle ID";
    _search.delegate = self;
    _search.searchBarStyle = UISearchBarStyleMinimal;

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    // 用 frame + autoresizing 而不是 Auto Layout：外部容器未知，这样最不容易错位
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    _search.frame = CGRectMake(0, 0, w, 44);
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _table.frame = CGRectMake(0, 44, w, h - 44);
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_search];
    [self.view addSubview:_table];

    [self ss_refreshSaveButton];
    if (_all.count == 0) {
        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, w - 40, 120)];
        hint.text = @"未能枚举到已安装应用。\n可能是当前越狱环境限制了应用列表访问。\n仍然可以直接在列表里手动判断：本页为空即代表无法选择。";
        hint.numberOfLines = 0;
        hint.textAlignment = NSTextAlignmentCenter;
        hint.textColor = UIColor.secondaryLabelColor;
        hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.view addSubview:hint];
    }
}

- (void)ss_refreshSaveButton {
    BOOL changed = ![_picked isEqualToSet:_baseline];
    if (!changed) {
        self.navigationItem.rightBarButtonItem = nil;
        return;
    }
    UIBarButtonItem *save =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave
                                                     target:self
                                                     action:@selector(ss_save)];
    save.accessibilityLabel = @"保存选择";
    self.navigationItem.rightBarButtonItem = save;
}

- (void)ss_cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)ss_save {
    NSArray *apps = _picked.allObjects;
    BOOL ok = SSWriteAppList(apps);
    if (!ok) {
        UIAlertController *a =
            [UIAlertController alertControllerWithTitle:@"保存失败"
                                                message:@"偏好未能同步。请重试，或退出设置后重新进入。"
                                         preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel
                                             handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    SSNotifyChange();
    [self dismissViewControllerAnimated:YES completion:nil];
}

// ---------------------------------------------------------------- 搜索
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text {
    (void)searchBar;
    if (text.length == 0) {
        _shown = _all;
    } else {
        NSMutableArray *hits = [NSMutableArray array];
        for (NSDictionary *app in _all) {
            if ([app[@"name"] localizedCaseInsensitiveContainsString:text] ||
                [app[@"id"] localizedCaseInsensitiveContainsString:text]) {
                [hits addObject:app];
            }
        }
        _shown = hits;
    }
    [_table reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

// ---------------------------------------------------------------- 表格
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_shown.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"SSAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                            reuseIdentifier:reuse];
    NSDictionary *app = _shown[indexPath.row];
    NSString *bid = app[@"id"];
    cell.textLabel.text = app[@"name"];
    cell.detailTextLabel.text = bid;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
    cell.accessoryType = [_picked containsObject:bid] ? UITableViewCellAccessoryCheckmark
                                                     : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *app = _shown[indexPath.row];
    NSString *bid = app[@"id"];
    if ([_picked containsObject:bid]) {
        [_picked removeObject:bid];
    } else {
        [_picked addObject:bid];
    }
    [tableView reloadRowsAtIndexPaths:@[indexPath]
                     withRowAnimation:UITableViewRowAnimationNone];
    [self ss_refreshSaveButton];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    if (_all.count == 0) return nil;
    return [NSString stringWithFormat:@"已选 %lu 个 / 共 %lu 个",
            (unsigned long)_picked.count, (unsigned long)_all.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return @"只勾选会被屏蔽的 App。没勾选的应用完全不受影响。";
}

@end