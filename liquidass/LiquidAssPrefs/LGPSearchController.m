#import "LGPSearchController.h"
#import "LGPrefsDataSupport.h"
#import "LGPrefsUIHelpers.h"
#import "LGPinyinTable.h"
#import "../Shared/LGSharedSupport.h"

@interface LGPSearchController () <UISearchResultsUpdating, UISearchBarDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *lg_allItems;
@property (nonatomic, strong) UISearchController *lg_searchController;
@end

@implementation LGPSearchController

- (instancetype)init {
    self = [super initWithTitle:LGLocalized(@"prefs.search.title")
                       subtitle:LGLocalized(@"prefs.search.subtitle")
                      tintColor:[UIColor systemTealColor]
                     identifier:@""
                          items:@[]];
    if (self) {
        _lg_allItems = [LGAllConfigurableItems() copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.hidesNavigationBarDuringPresentation = NO;
    search.searchBar.placeholder = LGLocalized(@"prefs.search.placeholder");
    search.searchBar.returnKeyType = UIReturnKeySearch;
    search.searchBar.delegate = self;
    self.lg_searchController = search;
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (@available(iOS 13.0, *)) {
        if (!self.lg_searchController.isActive) {
            [self.lg_searchController.searchBar becomeFirstResponder];
        }
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text ?: @"";
    query = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!query.length) {
        NSArray<NSString *> *recent = LGRecentSearchQueries();
        if (!recent.count) {
            [self setSurfaceItems:@[]];
            return;
        }
        NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
        [rows addObject:LGSectionSetting(LGLocalized(@"prefs.search.recent.title"), nil)];
        for (NSString *saved in recent) {
            NSMutableDictionary *row = [LGNavSetting(saved,
                                                     LGLocalized(@"prefs.search.recent.subtitle"),
                                                     @"applyRecentSearch") mutableCopy];
            row[@"recent_query"] = saved;
            [rows addObject:row.copy];
        }
        [self setSurfaceItems:rows];
        return;
    }

    NSMutableArray<NSDictionary *> *matches = [NSMutableArray array];
    for (NSDictionary *item in self.lg_allItems) {
        NSString *type = item[@"type"];
        if (![type isEqualToString:@"switch"] &&
            ![type isEqualToString:@"slider"] &&
            ![type isEqualToString:@"menu"] &&
            ![type isEqualToString:@"nav"] &&
            ![type isEqualToString:@"quality"]) continue;

        NSString *title = item[@"title"];
        NSString *subtitle = item[@"subtitle"];
        BOOL hit = [self lg_string:title contains:query] ||
                   [self lg_string:subtitle contains:query] ||
                   [self lg_string:LGPinyinJoinedString(title) contains:query] ||
                   [self lg_string:LGPinyinInitialsString(title) contains:query];
        if (hit) [matches addObject:item];
    }

    if (!matches.count) {
        [self setSurfaceItems:@[LGSectionSetting(LGLocalized(@"prefs.search.empty"), nil)]];
        return;
    }
    [self setSurfaceItems:matches];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    LGRememberSearchQuery(searchBar.text);
    [searchBar resignFirstResponder];
}

- (void)applyRecentSearchWithItem:(NSDictionary *)item {
    NSString *query = item[@"recent_query"];
    if (!query.length) return;
    self.lg_searchController.searchBar.text = query;
    [self updateSearchResultsForSearchController:self.lg_searchController];
    LGRememberSearchQuery(query);
}

- (BOOL)lg_string:(NSString *)string contains:(NSString *)query {
    if (!string.length || !query.length) return NO;
    NSRange range = [string rangeOfString:query
                                  options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch |
                                          NSWidthInsensitiveSearch];
    return range.location != NSNotFound;
}

@end

#pragma mark - 拼音匹配

NSString *LGPinyinJoinedString(NSString *string) {
    if (!string.length) return @"";
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar character = [string characterAtIndex:i];
        const char *syllable = LGPinyinSyllable(character);
        if (syllable) {
            [result appendString:[NSString stringWithUTF8String:syllable]];
        } else {
            [result appendFormat:@"%C", character];
        }
    }
    return result;
}

NSString *LGPinyinInitialsString(NSString *string) {
    if (!string.length) return @"";
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar character = [string characterAtIndex:i];
        const char *syllable = LGPinyinSyllable(character);
        if (syllable && syllable[0]) {
            [result appendFormat:@"%c", syllable[0]];
        } else {
            [result appendFormat:@"%C", character];
        }
    }
    return result;
}

#pragma mark - 最近搜索

static NSString * const kLGRecentSearchKey = @"Search.Recent";

NSArray<NSString *> *LGRecentSearchQueries(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain);
    CFPropertyListRef stored = CFPreferencesCopyAppValue((__bridge CFStringRef)kLGRecentSearchKey,
                                                         (__bridge CFStringRef)LGPrefsDomain);
    NSArray *array = (__bridge_transfer id)stored;
    return [array isKindOfClass:[NSArray class]] ? array : @[];
}

void LGRememberSearchQuery(NSString *query) {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return;
    NSMutableArray<NSString *> *queries = [NSMutableArray array];
    [queries addObject:trimmed];
    for (NSString *existing in LGRecentSearchQueries()) {
        if ([existing isEqualToString:trimmed]) continue;
        if (queries.count >= 5) break;
        [queries addObject:existing];
    }
    CFPreferencesSetAppValue((__bridge CFStringRef)kLGRecentSearchKey,
                             (__bridge CFPropertyListRef)queries,
                             (__bridge CFStringRef)LGPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain);
}
