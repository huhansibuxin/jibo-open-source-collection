#import "JBSReader.h"
#import "JBSSettings.h"
#import "../Engine/JBSTranslator.h"
@interface JBSReaderController ()
@property(nonatomic,copy) NSString *original;
@property(nonatomic,copy) NSString *translated;
@property(nonatomic,strong) UITextView *textView;
@property(nonatomic,strong) UILabel *statusLabel;
@property(nonatomic,strong) UISegmentedControl *mode;
@property(nonatomic,strong) JBSTranslator *translator;
@property(nonatomic,strong) UIBarButtonItem *retryButton;
@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL disabled;
@property(nonatomic,copy) NSString *disableToken;
@property(nonatomic) JBSTranslationProviderMask allowedProviders;
@end
@implementation JBSReaderController
- (instancetype)initWithText:(NSString *)text providers:(JBSTranslationProviderMask)providers controlToken:(NSString *)token {
    if ((self=[super initWithNibName:nil bundle:nil])) { _original=[text copy]; _translator=[JBSTranslator new]; _disableToken=[token copy]; _allowedProviders=providers; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"季伯 sileo 翻译";
    self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.retryButton=[[UIBarButtonItem alloc] initWithTitle:@"重试" style:UIBarButtonItemStylePlain target:self action:@selector(start)];
    self.navigationItem.rightBarButtonItem=self.retryButton;
    self.mode=[[UISegmentedControl alloc] initWithItems:@[@"中文",@"原文"]];
    self.mode.selectedSegmentIndex=0;
    [self.mode addTarget:self action:@selector(changeMode) forControlEvents:UIControlEventValueChanged];
    self.statusLabel=[UILabel new]; self.statusLabel.font=[UIFont systemFontOfSize:12];
    self.statusLabel.textColor=UIColor.secondaryLabelColor; self.statusLabel.numberOfLines=0;
    self.textView=[UITextView new]; self.textView.editable=NO; self.textView.selectable=YES;
    self.textView.dataDetectorTypes=UIDataDetectorTypeNone;
    self.textView.font=[UIFont systemFontOfSize:17]; self.textView.textColor=UIColor.labelColor;
    self.textView.backgroundColor=UIColor.systemBackgroundColor;
    self.textView.textContainerInset=UIEdgeInsetsMake(8,0,20,0);
    for (UIView *v in @[self.mode,self.statusLabel,self.textView]) { v.translatesAutoresizingMaskIntoConstraints=NO; [self.view addSubview:v]; }
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.mode.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [self.mode.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.mode.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.mode.bottomAnchor constant:10],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.mode.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.mode.trailingAnchor],
        [self.textView.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:8],
        [self.textView.leadingAnchor constraintEqualToAnchor:self.mode.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:self.mode.trailingAnchor],
        [self.textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];
    [self start];
}
- (void)cancelForProviderChange {
    if (!self.busy || self.disabled) return;
    [self.translator cancel];
}
- (void)disableTranslation {
    self.disabled=YES;
    [self.translator cancel];
    self.busy=NO; self.retryButton.enabled=NO;
    self.statusLabel.text=@"翻译已关闭 · 当前请求已取消";
}
- (void)start {
    JBSSettingsReload();
    if (self.disabled || !JBSSettingsEnabled() || self.allowedProviders!=JBSSettingsTranslationProviders() || ![self.disableToken isEqualToString:JBSSettingsDisableToken()]) { [self disableTranslation]; return; }
    if (self.busy) { [self.translator cancel]; return; }
    self.busy=YES; self.retryButton.title=@"取消";
    self.statusLabel.text=@"正在分段翻译… 按设置中的服务顺序自动回退";
    if (self.mode.selectedSegmentIndex==0) self.textView.text=@"翻译中，可随时切换查看原文。";
    __weak typeof(self) weakSelf=self;
    [self.translator translateText:self.original authorizedProviders:self.allowedProviders controlToken:self.disableToken completion:^(NSString *text,NSError *error) {
        JBSReaderController *s=weakSelf; if (!s || s.disabled) return;
        JBSSettingsReload();
        if (!JBSSettingsEnabled() || s.allowedProviders!=JBSSettingsTranslationProviders() || ![s.disableToken isEqualToString:JBSSettingsDisableToken()]) { [s disableTranslation]; return; }
        s.busy=NO; s.retryButton.title=@"重试";
        if (text) {
            s.translated=text;
            s.statusLabel.text=@"机器翻译完成 · 已启用服务按顺序尝试 · 仅供参考，系统版本及兼容说明请核对原文";
        } else {
            BOOL cancelled=[error.domain isEqualToString:NSURLErrorDomain] && error.code==NSURLErrorCancelled;
            s.statusLabel.text=cancelled ? @"已取消 · 原文未修改" : (error.localizedDescription ?: @"翻译失败，请重试");
        }
        [s changeMode];
    }];
}
- (void)changeMode {
    if (self.mode.selectedSegmentIndex==1) self.textView.text=self.original;
    else self.textView.text=self.translated ?: (self.busy ? @"翻译中，可随时切换查看原文。" : @"暂无译文。可点“重试”，或切换查看原文。");
    [self.textView setContentOffset:CGPointZero animated:NO];
}
- (void)close { [self.translator cancel]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    // Also cancel when the page sheet is swiped down, not just when Done is tapped.
    [self.translator cancel];
}
@end
