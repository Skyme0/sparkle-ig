#import "MGStrings.h"
#import "MGChangelogViewController.h"

#import "MGChangelogView.h"
#import "../../Utils.h"

@interface MGChangelogViewController ()
@property (nonatomic, strong) MGChangelogView *changelogView;
@end

@implementation MGChangelogViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"ABOUT_INFORMATION_CHANGELOG_TITLE");
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];

    // The whole history, nothing folded; the page's own title would repeat the navigation bar's.
    self.changelogView = [[MGChangelogView alloc] initWithOptions:MGChangelogOptionHidePageHeader | MGChangelogOptionMarkInstalled];
    self.changelogView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.changelogView];
    [NSLayoutConstraint activateConstraints:@[
        [self.changelogView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.changelogView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.changelogView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.changelogView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    [self.changelogView loadIfNeeded];
}

@end
