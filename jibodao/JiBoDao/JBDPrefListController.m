#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

@interface JBDPrefListController : PSListController
@end

@implementation JBDPrefListController

- (void)openQQGroup {
    NSURL *url = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=qrcode"];
    UIApplication *app = [UIApplication sharedApplication];
    if ([app canOpenURL:url]) {
        [app openURL:url options:@{} completionHandler:nil];
    } else {
        NSURL *web = [NSURL URLWithString:@"https://qm.qq.com/cgi-bin/qm/qr?k=&groupnumber=934601686"];
        [app openURL:web options:@{} completionHandler:nil];
    }
}


- (UIImage *)jbdSponsorQRImage {
    NSString *path = [[NSBundle bundleForClass:[self class]] pathForResource:@"SponsorQR" ofType:@"png"];
    if (!path) {
        NSArray *cands = @[
            @"/var/jb/Library/PreferenceBundles/JiBoDaoPrefs.bundle/SponsorQR.png",
            @"/Library/PreferenceBundles/JiBoDaoPrefs.bundle/SponsorQR.png",
            @"/var/jb/Library/PreferenceBundles/JiBoDaoPrefs.bundle/SponsorQR@2x.png",
            @"/Library/PreferenceBundles/JiBoDaoPrefs.bundle/SponsorQR@2x.png"
        ];
        for (NSString *c in cands) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:c]) { path = c; break; }
        }
    }
    if (!path) return nil;
    return [UIImage imageWithContentsOfFile:path];
}

- (void)showSponsorQR {
    UIImage *qr = [self jbdSponsorQRImage];
    if (!qr) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"没有找到二维码图片"
                                                                  message:@"安装包里的 SponsorQR.png 缺失，请重装插件。"
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor whiteColor];
    vc.modalPresentationStyle = UIModalPresentationFormSheet;
    vc.preferredContentSize = CGSizeMake(320, 470);

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(16, 14, 288, 26)];
    tip.text = @"扫码赞助（微信支付）";
    tip.textAlignment = NSTextAlignmentCenter;
    tip.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    tip.textColor = [UIColor blackColor];
    [vc.view addSubview:tip];

    CGFloat side = 250;
    UIImageView *iv = [[UIImageView alloc] initWithImage:qr];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.frame = CGRectMake((320 - side) / 2, 44, side, side);
    [vc.view addSubview:iv];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 300, 288, 40)];
    sub.text = @"感谢支持，扫码即可赞助作者";
    sub.numberOfLines = 2;
    sub.textAlignment = NSTextAlignmentCenter;
    sub.font = [UIFont systemFontOfSize:13];
    sub.textColor = [UIColor darkGrayColor];
    [vc.view addSubview:sub];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(20, 348, 280, 44);
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(dismissSponsorQR) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:close];

    [self presentViewController:vc animated:YES completion:nil];
}

- (void)dismissSponsorQR {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (id)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

@end
