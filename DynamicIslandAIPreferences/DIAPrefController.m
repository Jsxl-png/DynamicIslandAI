#import "DIAPrefController.h"
#import <UIKit/UIKit.h>

@implementation DIAPrefController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Header with the same island avatar used in the store and Settings list.
    CGFloat width = self.view.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 196)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    NSString *avatarPath = [[NSBundle bundleForClass:[self class]]
        pathForResource:@"island" ofType:@"png"];
    UIImageView *avatar = [[UIImageView alloc]
        initWithImage:[UIImage imageWithContentsOfFile:avatarPath]];
    avatar.frame = CGRectMake((width - 96) / 2, 24, 96, 96);
    avatar.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                              UIViewAutoresizingFlexibleRightMargin;
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.layer.cornerRadius = 24;
    avatar.layer.masksToBounds = YES;
    [header addSubview:avatar];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 132, width - 32, 28)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = @"灵动岛AI";
    title.font = [UIFont boldSystemFontOfSize:21];
    title.textAlignment = NSTextAlignmentCenter;
    [header addSubview:title];

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectMake(16, 162, width - 32, 20)];
    subtitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subtitle.text = @"作者 Pgg · 长按 Siri，灵动岛里问豆包 / GPT";
    subtitle.font = [UIFont systemFontOfSize:13];
    subtitle.textColor = [UIColor secondaryLabelColor];
    subtitle.textAlignment = NSTextAlignmentCenter;
    [header addSubview:subtitle];

    self.table.tableHeaderView = header;
}

@end
