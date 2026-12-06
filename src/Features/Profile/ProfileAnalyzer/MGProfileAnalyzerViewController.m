#import "MGStrings.h"
#import "MGProfileAnalyzerViewController.h"
#import "../../../AssetUtils.h"
#import "../../../Shared/UI/MGIGAlertPresenter.h"
#import "../../../Shared/UI/MGMediaChrome.h"
#import "../../../Shared/UI/MGNotificationCenter.h"
#import "../../../Shared/UI/MGProgressPillButton.h"
#import "../../../Shared/UI/MGSwitch.h"
#import "../../../Utils.h"
#import "../../../Settings/MGNewBadges.h"
#import "../../../Shared/Avatars/MGAvatarView.h"
#import "MGProfileAnalyzerAutoRefresh.h"
#import "MGProfileAnalyzerListViewController.h"
#import "MGProfileAnalyzerModels.h"
#import "MGProfileAnalyzerService.h"
#import "MGProfileAnalyzerStorage.h"
#import "../../../App/MGPerfMeter.h"
#import "../../../Shared/UI/MGFont.h"

#pragma mark - Category descriptor

typedef NS_ENUM(NSInteger, MGPACategory) {
    MGPACategoryMutual,
    MGPACategoryNotFollowingBack,
    MGPACategoryDontFollowBack,
    MGPACategoryNewFollowers,
    MGPACategoryLostFollowers,
    MGPACategoryYouStartedFollowing,
    MGPACategoryYouUnfollowed,
    MGPACategoryProfileUpdates,
};

@interface MGPACategoryRow : NSObject
@property (nonatomic, assign) MGPACategory category;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, assign) NSInteger count;
@property (nonatomic, assign) NSInteger unseenCount; // change rows: unseen "new" badge
@end
@implementation MGPACategoryRow
@end

#pragma mark - Identity header

@interface MGPAIdentityHeader : UIView
@property (nonatomic, strong) MGAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *usernameLabel;
@property (nonatomic, strong) UIStackView *statsRow;
@property (nonatomic, strong) MGProgressPillButton *scanButton;
@end

@implementation MGPAIdentityHeader

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self)
        return self;
    self.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];

    _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_avatarView];

    _nameLabel = [UILabel new];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleTitle3 weight:UIFontWeightBold] to:_nameLabel];
    _nameLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
    _nameLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_nameLabel];

    _usernameLabel = [UILabel new];
    _usernameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline] to:_usernameLabel];
    _usernameLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    _usernameLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_usernameLabel];

    _statsRow = [[UIStackView alloc] init];
    _statsRow.translatesAutoresizingMaskIntoConstraints = NO;
    _statsRow.axis = UILayoutConstraintAxisHorizontal;
    _statsRow.distribution = UIStackViewDistributionFillEqually;
    _statsRow.alignment = UIStackViewAlignmentCenter;
    [self addSubview:_statsRow];

    _scanButton = [[MGProgressPillButton alloc] initWithFrame:CGRectZero];
    _scanButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_scanButton];

    [NSLayoutConstraint activateConstraints:@[
        [_avatarView.topAnchor constraintEqualToAnchor:self.topAnchor
                                              constant:20.0],
        [_avatarView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:88.0],
        [_avatarView.heightAnchor constraintEqualToConstant:88.0],

        [_nameLabel.topAnchor constraintEqualToAnchor:_avatarView.bottomAnchor
                                             constant:10.0],
        [_nameLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                 constant:16.0],
        [_nameLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                  constant:-16.0],

        [_usernameLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor
                                                 constant:2.0],
        [_usernameLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_usernameLabel.trailingAnchor constraintEqualToAnchor:_nameLabel.trailingAnchor],

        [_statsRow.topAnchor constraintEqualToAnchor:_usernameLabel.bottomAnchor
                                            constant:16.0],
        [_statsRow.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                constant:24.0],
        [_statsRow.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                 constant:-24.0],
        // A number over a caption; grows by what the text size adds to both lines.
        [_statsRow.heightAnchor constraintEqualToConstant:44.0 + [MGFont lineGrowthForStyle:MGFontStyleBody] +
                                                          [MGFont lineGrowthForStyle:MGFontStyleCaption1]],

        [_scanButton.topAnchor constraintEqualToAnchor:_statsRow.bottomAnchor
                                              constant:16.0],
        [_scanButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                  constant:16.0],
        [_scanButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                   constant:-16.0],
        [_scanButton.heightAnchor constraintEqualToConstant:48.0],
        [_scanButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor
                                                  constant:-20.0],
    ]];
    return self;
}

- (UIView *)statColumnValue:(NSString *)value caption:(NSString *)caption {
    UIStackView *col = [[UIStackView alloc] init];
    col.axis = UILayoutConstraintAxisVertical;
    col.alignment = UIStackViewAlignmentCenter;
    col.distribution = UIStackViewDistributionFill;
    col.spacing = 1.0;

    UILabel *v = [UILabel new];
    [MGFont apply:[MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightBold] to:v];
    v.textColor = [MGUtils MGColor_InstagramPrimaryText];
    v.textAlignment = NSTextAlignmentCenter;
    v.text = value;
    [col addArrangedSubview:v];

    UILabel *c = [UILabel new];
    [MGFont apply:[MGFont fontForStyle:MGFontStyleCaption1] to:c];
    c.textColor = [MGUtils MGColor_InstagramSecondaryText];
    c.textAlignment = NSTextAlignmentCenter;
    c.text = caption;
    [col addArrangedSubview:c];

    return col;
}

- (void)setStatsPosts:(NSString *)posts followers:(NSString *)followers following:(NSString *)following {
    for (UIView *v in self.statsRow.arrangedSubviews) {
        [self.statsRow removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    [self.statsRow addArrangedSubview:[self statColumnValue:posts caption:MGL(@"PROFILE_PROFILE_ANALYZER_POSTS_TEXT")]];
    [self.statsRow addArrangedSubview:[self statColumnValue:followers caption:MGL(@"PROFILE_PROFILE_ANALYZER_FOLLOWERS_TEXT")]];
    [self.statsRow addArrangedSubview:[self statColumnValue:following caption:MGL(@"PROFILE_PROFILE_ANALYZER_FOLLOWING_TEXT")]];
}

@end

#pragma mark - Main VC

// Registered in MGNewBadgeItemVersions(); the Profile Analyzer settings row points here.
static NSString *const kMGPAAutoRefreshBadgeItem = @"profile_analyzer_auto_refresh";

@interface MGProfileAnalyzerViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic) BOOL autoRefreshBadgeShown;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *headerContainer;
@property (nonatomic, strong) MGPAIdentityHeader *header;
@property (nonatomic, strong) MGProfileAnalyzerReport *report;
@property (nonatomic, strong) NSArray<MGProfileAnalyzerVisit *> *visits;
@property (nonatomic, copy) NSArray<MGProfileAnalyzerChangeEvent *> *changeEvents; // durable change log, newest-first
@property (nonatomic, strong, nullable) NSDate *lastScanDate; // scan boundary: events at/after this belong to the most recent scan
@property (nonatomic, copy) NSArray<MGPACategoryRow *> *currentRows;               // section: current snapshot
@property (nonatomic, copy) NSArray<MGPACategoryRow *> *changeRows;                // section: accumulated changes
@property (nonatomic, copy) NSString *selfPK;
@property (nonatomic, assign) BOOL trackVisits;
@property (nonatomic, copy, nullable) NSString *scanDateText; // "Last scanned …", nil if never
@property (nonatomic, strong, nullable) NSTimer *buttonCycleTimer;
@property (nonatomic, assign) BOOL buttonShowingDate;
@end

@implementation MGProfileAnalyzerViewController

+ (void)presentFromTop {
    UIViewController *root = UIApplication.sharedApplication.keyWindow.rootViewController;
    while (root.presentedViewController)
        root = root.presentedViewController;
    // Bring back an analyzer already on screen rather than stacking a second one.
    if ([MGUtils revealViewControllerMatching:^BOOL(UIViewController *viewController) {
            return [viewController isKindOfClass:[MGProfileAnalyzerViewController class]];
        }])
        return;
    MGProfileAnalyzerViewController *analyzer = [MGProfileAnalyzerViewController new];
    UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:analyzer];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [root presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE");
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.selfPK = [MGUtils currentUserPK];

    if (self.navigationController.viewControllers.firstObject == self) {
        MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(closeTapped)) ]);
    }

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56.0;
    self.tableView.sectionHeaderTopPadding = 0;
    [self.view addSubview:self.tableView];

    [self buildTableHeader];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dataChanged:) name:MGProfileAnalyzerDataDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(progressChanged:) name:MGProfileAnalyzerProgressDidChangeNotification object:nil];

    [self loadCachedData];
    [self paintHeaderIdentity];
}

- (void)dealloc {
    [self stopButtonCycle];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Intentionally NOT cancelling the service — scans run in the background and
    // report completion via the notification pill.
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.trackVisits = [MGUtils getBoolPref:@"profile_analyzer_track_visits"];
    [self loadCachedData];
    [self paintHeaderIdentity];
    [self syncRunningState];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.autoRefreshBadgeShown) {
        self.autoRefreshBadgeShown = NO;
        MGNewBadgesMarkItemsSeen(@[ kMGPAAutoRefreshBadgeItem ], self);
    }
    [self stopButtonCycle]; // don't tick while off-screen (restarts on re-appear)
}

#pragma mark - Header

- (void)buildTableHeader {
    self.headerContainer = [UIView new];
    self.headerContainer.preservesSuperviewLayoutMargins = YES;
    self.header = [[MGPAIdentityHeader alloc] init];
    self.header.translatesAutoresizingMaskIntoConstraints = NO;
    [self.headerContainer addSubview:self.header];
    [self.header.scanButton addTarget:self action:@selector(scanTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.header.scanButton setText:MGL(@"PROFILE_PROFILE_ANALYZER_RUN_ANALYSIS_TEXT")];

    [NSLayoutConstraint activateConstraints:@[
        [self.header.topAnchor constraintEqualToAnchor:self.headerContainer.topAnchor],
        // Line the scan button (16pt inside the header) up with the rows below,
        // which sit on the table's layout margins. Those already absorb a side
        // column's safe-area inset, so the header stays clear of it too.
        [self.header.leadingAnchor constraintEqualToAnchor:self.headerContainer.layoutMarginsGuide.leadingAnchor constant:-16.0],
        [self.header.trailingAnchor constraintEqualToAnchor:self.headerContainer.layoutMarginsGuide.trailingAnchor constant:16.0],
        [self.header.bottomAnchor constraintEqualToAnchor:self.headerContainer.bottomAnchor],
    ]];
}

- (void)viewWillLayoutSubviews {
    MG_PERF_SCOPE(@"MGProfileAnalyzerViewController.viewWillLayoutSubviews");
    [super viewWillLayoutSubviews];
    CGFloat w = self.tableView.bounds.size.width;
    if (w < 1)
        return;
    self.headerContainer.frame = CGRectMake(0, 0, w, 1);
    [self.headerContainer setNeedsLayout];
    [self.headerContainer layoutIfNeeded];
    CGFloat h = [self.headerContainer systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                                    withHorizontalFittingPriority:UILayoutPriorityRequired
                                          verticalFittingPriority:UILayoutPriorityFittingSizeLevel]
                    .height;
    CGRect target = CGRectMake(0, 0, w, h);
    if (!CGRectEqualToRect(self.headerContainer.frame, target) || self.tableView.tableHeaderView != self.headerContainer) {
        self.headerContainer.frame = target;
        self.tableView.tableHeaderView = self.headerContainer;
    }
}

static NSString *MGPACompact(NSInteger n) {
    if (n >= 1000000)
        return [NSString stringWithFormat:@"%.1fM", n / 1000000.0];
    if (n >= 10000)
        return [NSString stringWithFormat:@"%.0fK", n / 1000.0];
    if (n >= 1000)
        return [NSString stringWithFormat:@"%.1fK", n / 1000.0];
    return [NSString stringWithFormat:@"%ld", (long)n];
}

- (void)paintHeaderIdentity {
    NSDictionary *cached = [MGProfileAnalyzerStorage headerInfoForUserPK:self.selfPK];
    MGProfileAnalyzerSnapshot *cur = self.report.current;
    // Live session identity paints the real avatar + @username immediately, even
    // before any analysis has run (no network — read straight off the IGUser).
    NSDictionary *live = [MGUtils currentUserIdentity];

    NSString *username = cached[@"username"] ?: cur.selfUsername ?: live[@"username"];
    NSString *fullName = cached[@"full_name"] ?: cur.selfFullName ?: live[@"full_name"];
    BOOL haveData = (cached != nil) || (cur != nil);
    NSInteger followers = cached[@"follower_count"] ? [cached[@"follower_count"] integerValue] : cur.followerCount;
    NSInteger following = cached[@"following_count"] ? [cached[@"following_count"] integerValue] : cur.followingCount;
    NSInteger posts = cached[@"media_count"] ? [cached[@"media_count"] integerValue] : cur.mediaCount;
    NSString *picURL = cached[@"profile_pic_url"] ?: cur.selfProfilePicURL ?: live[@"profile_pic_url"];

    self.header.nameLabel.text = fullName.length ? fullName : (username.length ? username : MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE"));
    self.header.usernameLabel.text = username.length ? [NSString stringWithFormat:@"@%@", username] : @"";
    [self.header setStatsPosts:haveData ? MGPACompact(posts) : @"—"
                     followers:haveData ? MGPACompact(followers) : @"—"
                     following:haveData ? MGPACompact(following) : @"—"];

    if (cur.scanDate) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.locale = [MGUtils mg_activeFormattingLocale];
        df.dateStyle = NSDateFormatterMediumStyle;
        df.timeStyle = NSDateFormatterShortStyle;
        df.doesRelativeDateFormatting = YES;
        self.scanDateText = [NSString stringWithFormat:MGL(@"PROFILE_PROFILE_ANALYZER_LAST_SCANNED_VALUE_FORMAT"), [df stringFromDate:cur.scanDate]];
    } else {
        self.scanDateText = nil;
    }

    if (picURL.length && self.selfPK.length) {
        [self.header.avatarView configureWithPK:self.selfPK urlString:picURL];
    }

    [self refreshIdleButton];
    [self.view setNeedsLayout];
}

// The idle CTA label. While a scan has run, the button intermittently swaps this
// for the "Last scanned ..." line so we don't need a separate footer.
- (NSString *)idleButtonCTA {
    return self.report.current ? MGL(@"PROFILE_PROFILE_ANALYZER_SCAN_AGAIN_TEXT") : MGL(@"PROFILE_PROFILE_ANALYZER_SCAN_NOW_TEXT");
}

- (void)refreshIdleButton {
    if (self.header.scanButton.isBusy)
        return; // scanning — leave the label to setScanning:
    [self stopButtonCycle];
    self.buttonShowingDate = NO;
    [self.header.scanButton setTextAnimated:[self idleButtonCTA]];
    if (self.scanDateText.length) {
        self.buttonCycleTimer = [NSTimer scheduledTimerWithTimeInterval:3.0
                                                                 target:self
                                                               selector:@selector(cycleButtonTick)
                                                               userInfo:nil
                                                                repeats:YES];
    }
}

- (void)cycleButtonTick {
    if (self.header.scanButton.isBusy || !self.scanDateText.length) {
        [self stopButtonCycle];
        return;
    }
    self.buttonShowingDate = !self.buttonShowingDate;
    [self.header.scanButton setTextAnimated:(self.buttonShowingDate ? self.scanDateText : [self idleButtonCTA])];
}

- (void)stopButtonCycle {
    [self.buttonCycleTimer invalidate];
    self.buttonCycleTimer = nil;
}

#pragma mark - Data

- (void)dataChanged:(NSNotification *)note {
    NSString *pk = note.userInfo[@"user_pk"];
    if (pk.length && self.selfPK.length && ![pk isEqualToString:self.selfPK])
        return;
    [self loadCachedData];
    [self paintHeaderIdentity];
}

- (void)loadCachedData {
    if (!self.selfPK.length)
        self.selfPK = [MGUtils currentUserPK];
    MGProfileAnalyzerSnapshot *cur = [MGProfileAnalyzerStorage currentSnapshotForUserPK:self.selfPK];
    MGProfileAnalyzerSnapshot *prev = [MGProfileAnalyzerStorage previousSnapshotForUserPK:self.selfPK];
    self.report = [MGProfileAnalyzerReport reportFromCurrent:cur previous:prev];
    // The most recent scan stamps its change events with this same date, so it's
    // the boundary that keeps "Latest" pinned to the last scan's results until the
    // next scan runs — independent of what's been viewed/marked seen.
    self.lastScanDate = cur.scanDate;
    self.visits = [MGProfileAnalyzerStorage visitedProfilesForUserPK:self.selfPK];
    self.changeEvents = [MGProfileAnalyzerStorage changeEventsForUserPK:self.selfPK];
    [self rebuildRows];
    [self.tableView reloadData];
}

- (MGPACategoryRow *)row:(MGPACategory)cat title:(NSString *)title icon:(NSString *)icon count:(NSInteger)count {
    MGPACategoryRow *r = [MGPACategoryRow new];
    r.category = cat;
    r.title = title;
    r.iconName = icon;
    r.count = count;
    return r;
}

// Maps a change category to its change-log type. Returns NO for current-state categories.
- (BOOL)changeType:(MGPAChangeType *)outType forCategory:(MGPACategory)cat {
    switch (cat) {
    case MGPACategoryNewFollowers:
        if (outType)
            *outType = MGPAChangeTypeNewFollower;
        return YES;
    case MGPACategoryLostFollowers:
        if (outType)
            *outType = MGPAChangeTypeLostFollower;
        return YES;
    case MGPACategoryYouStartedFollowing:
        if (outType)
            *outType = MGPAChangeTypeStartedFollowing;
        return YES;
    case MGPACategoryYouUnfollowed:
        if (outType)
            *outType = MGPAChangeTypeUnfollowed;
        return YES;
    case MGPACategoryProfileUpdates:
        if (outType)
            *outType = MGPAChangeTypeProfileUpdate;
        return YES;
    default:
        return NO;
    }
}

- (MGPACategoryRow *)changeRow:(MGPACategory)cat title:(NSString *)title icon:(NSString *)icon
                          total:(NSDictionary<NSNumber *, NSNumber *> *)total
                         unseen:(NSDictionary<NSNumber *, NSNumber *> *)unseen {
    MGPAChangeType type = MGPAChangeTypeNewFollower;
    [self changeType:&type forCategory:cat];
    MGPACategoryRow *r = [self row:cat title:title icon:icon count:total[@(type)].integerValue];
    r.unseenCount = unseen[@(type)].integerValue;
    return r;
}

- (void)rebuildRows {
    MGProfileAnalyzerReport *rep = self.report;
    NSMutableArray *current = [NSMutableArray array];
    NSMutableArray *changes = [NSMutableArray array];
    if (rep.current) {
        [current addObject:[self row:MGPACategoryMutual title:MGL(@"PROFILE_PROFILE_ANALYZER_MUTUAL_FOLLOWERS_TEXT") icon:@"user_check" count:rep.mutualFollowers.count]];
        [current addObject:[self row:MGPACategoryNotFollowingBack title:MGL(@"PROFILE_PROFILE_ANALYZER_NOT_FOLLOWING_BACK_TEXT") icon:@"user_unfollow" count:rep.notFollowingYouBack.count]];
        [current addObject:[self row:MGPACategoryDontFollowBack title:MGL(@"PROFILE_PROFILE_ANALYZER_DON_T_FOLLOW_BACK_TEXT") icon:@"user_follow" count:rep.youDontFollowBack.count]];
    }

    // Change rows are driven by the durable change log (accumulated across runs),
    // not the rotating previous snapshot — so re-running never wipes the history.
    // `count` is the cumulative total; `unseenCount` badges what's new.
    NSMutableDictionary<NSNumber *, NSNumber *> *total = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *unseen = [NSMutableDictionary dictionary];
    for (MGProfileAnalyzerChangeEvent *e in self.changeEvents) {
        NSNumber *k = @(e.type);
        total[k] = @(total[k].integerValue + 1);
        if (!e.seen)
            unseen[k] = @(unseen[k].integerValue + 1);
    }
    if (self.changeEvents.count > 0) {
        [changes addObject:[self changeRow:MGPACategoryNewFollowers title:MGL(@"PROFILE_PROFILE_ANALYZER_NEW_FOLLOWERS_TEXT") icon:@"face_happy" total:total unseen:unseen]];
        [changes addObject:[self changeRow:MGPACategoryLostFollowers title:MGL(@"PROFILE_PROFILE_ANALYZER_LOST_FOLLOWERS_TEXT") icon:@"face_sad" total:total unseen:unseen]];
        [changes addObject:[self changeRow:MGPACategoryYouStartedFollowing title:MGL(@"PROFILE_PROFILE_ANALYZER_STARTED_FOLLOWING_TEXT") icon:@"user_follow" total:total unseen:unseen]];
        [changes addObject:[self changeRow:MGPACategoryYouUnfollowed title:MGL(@"PROFILE_PROFILE_ANALYZER_UNFOLLOWED_TEXT") icon:@"user_unfollow" total:total unseen:unseen]];
        [changes addObject:[self changeRow:MGPACategoryProfileUpdates title:MGL(@"PROFILE_PROFILE_ANALYZER_PROFILE_UPDATES_TEXT") icon:@"edit" total:total unseen:unseen]];
    }
    self.currentRows = current;
    self.changeRows = changes;
}

#pragma mark - Scan

- (void)scanTapped {
    MGProfileAnalyzerService *svc = [MGProfileAnalyzerService sharedService];
    if (svc.isRunning)
        return;
    if (!self.selfPK.length)
        self.selfPK = [MGUtils currentUserPK];

    [self setScanning:YES];

    MGNotificationPillView *pill = nil;
    if (MGNotificationIsEnabled(kMGNotificationProfileAnalyzerComplete)) {
        pill = MGNotifyProgress(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_PROFILE_ANALYZER_ANALYZING_PROFILE_TEXT"), ^{
            [[MGProfileAnalyzerService sharedService] cancel];
        });
        [pill setProgress:0.02f animated:NO];
        // Tapping the pill (during the scan or after it completes) jumps into
        // the analyzer.
        pill.onTapWhenProgress = ^{
            [MGProfileAnalyzerViewController presentFromTop];
        };
    }

    __weak typeof(self) weakSelf = self;
    [svc
        runForSelfWithHeaderInfo:^(NSDictionary *userInfo) {
            [weakSelf paintHeaderIdentity];
        }
        progress:^(NSString *status, double fraction) {
            [pill updateProgressTitle:MGL(@"PROFILE_PROFILE_ANALYZER_ANALYZING_PROFILE_TEXT") subtitle:status];
            [pill setProgress:(float)fraction animated:YES];
        }
        completion:^(MGProfileAnalyzerSnapshot *snapshot, NSError *error) {
            [weakSelf setScanning:NO];
            if (error) {
                if (error.code == MGProfileAnalyzerErrorCancelled) {
                    [pill dismiss];
                } else if (pill) {
                    [pill showErrorWithTitle:MGL(@"PROFILE_PROFILE_ANALYZER_ANALYSIS_FAILED_TEXT") subtitle:error.localizedDescription icon:nil];
                    MGNotificationTriggerHaptic(kMGNotificationProfileAnalyzerComplete, MGNotificationToneError);
                } else {
                    // No progress pill to turn red, but a failure still has to be said.
                    MGNotify(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_PROFILE_ANALYZER_ANALYSIS_FAILED_TEXT"), error.localizedDescription,
                              @"error_filled", MGNotificationToneError);
                }
                return;
            }
            [pill setProgress:1.0f animated:YES];
            [pill showSuccessWithTitle:MGL(@"PROFILE_PROFILE_ANALYZER_ANALYSIS_COMPLETE_TEXT") subtitle:MGL(@"PROFILE_PROFILE_ANALYZER_TAP_VIEW_RESULTS_TEXT") icon:nil];
            pill.onTapWhenCompleted = ^{
                [MGProfileAnalyzerViewController presentFromTop];
            };
            MGNotificationTriggerHaptic(kMGNotificationProfileAnalyzerComplete, MGNotificationToneSuccess);
            [weakSelf loadCachedData];
            [weakSelf paintHeaderIdentity];
        }];
}

- (void)setScanning:(BOOL)scanning {
    self.header.scanButton.busy = scanning;
    if (scanning) {
        [self stopButtonCycle]; // the scan owns the label while running
        [self.header.scanButton setTextAnimated:MGL(@"PROFILE_PROFILE_ANALYZER_ANALYZING_TEXT")];
        [self.header.scanButton setProgress:MAX(0.02, [MGProfileAnalyzerService sharedService].currentFraction) animated:NO];
    } else {
        [self refreshIdleButton];
    }
}

- (void)syncRunningState {
    MGProfileAnalyzerService *svc = [MGProfileAnalyzerService sharedService];
    if (svc.isRunning) {
        [self setScanning:YES];
        [self.header.scanButton setProgress:svc.currentFraction animated:NO];
        if (svc.currentStatus.length)
            [self.header.scanButton setText:svc.currentStatus];
    } else {
        [self setScanning:NO];
    }
}

- (void)progressChanged:(NSNotification *)note {
    if (![note.userInfo[@"running"] boolValue]) {
        [self setScanning:NO];
        return;
    }
    if (!self.header.scanButton.isBusy)
        [self setScanning:YES];
    [self.header.scanButton setProgress:[note.userInfo[@"fraction"] doubleValue] animated:YES];
    NSString *status = note.userInfo[@"status"];
    if (status.length)
        [self.header.scanButton setText:status];
}

#pragma mark - Section model

// Row identifiers for the non-category list rows.
typedef NS_ENUM(NSInteger, MGPAOptionRow) {
    MGPAOptionAutoRefresh,
    MGPAOptionTrackVisits,
    MGPAOptionVisitedProfiles,
    MGPAOptionAbout,
};

typedef NS_ENUM(NSInteger, MGPASectionKind) {
    MGPASectionCurrent, // mutuals / not-following-back / don't-follow-back
    MGPASectionChanges, // new/lost/started/unfollowed/updates (needs 2 scans)
    MGPASectionOptions, // track visits + visited profiles + about
    MGPASectionReset,   // reset data (destructive)
};

- (NSArray<NSNumber *> *)activeSections {
    NSMutableArray *s = [NSMutableArray array];
    // No dedicated "empty" section: the header (avatar / @username / — stats /
    // Run Analysis / "Not analyzed yet") already reads as the empty state.
    if (self.report.current) {
        [s addObject:@(MGPASectionCurrent)];
        if (self.changeRows.count > 0)
            [s addObject:@(MGPASectionChanges)];
    }
    [s addObject:@(MGPASectionOptions)];
    [s addObject:@(MGPASectionReset)];
    return s;
}

// The option rows present in the Options section (Visited Profiles only shows
// when tracking is enabled).
- (NSArray<NSNumber *> *)optionRows {
    NSMutableArray *rows = [NSMutableArray arrayWithObjects:@(MGPAOptionAutoRefresh), @(MGPAOptionTrackVisits), nil];
    if (self.trackVisits)
        [rows addObject:@(MGPAOptionVisitedProfiles)];
    [rows addObject:@(MGPAOptionAbout)];
    return rows;
}

- (MGPASectionKind)kindForSection:(NSInteger)section {
    return (MGPASectionKind)[[self activeSections][section] integerValue];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self activeSections].count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ([self kindForSection:section]) {
    case MGPASectionCurrent:
        return self.currentRows.count;
    case MGPASectionChanges:
        return self.changeRows.count;
    case MGPASectionOptions:
        return [self optionRows].count;
    case MGPASectionReset:
        return 1;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ([self kindForSection:section]) {
    case MGPASectionCurrent:
        return MGL(@"PROFILE_PROFILE_ANALYZER_SCAN_TEXT");
    case MGPASectionChanges:
        return MGL(@"PROFILE_PROFILE_ANALYZER_CHANGES_TEXT");
    case MGPASectionOptions:
        return MGL(@"PROFILE_PROFILE_ANALYZER_OPTIONS_TEXT");
    case MGPASectionReset:
        return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self kindForSection:section] != MGPASectionOptions)
        return nil;
    return MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_FOOTER_TEXT");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGPASectionKind kind = [self kindForSection:indexPath.section];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    cell.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    cell.tintColor = [MGUtils MGColor_InstagramBlue];
    UIView *selected = [UIView new];
    selected.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    cell.selectedBackgroundView = selected;
    content.textProperties.color = [MGUtils MGColor_InstagramPrimaryText];
    content.secondaryTextProperties.color = [MGUtils MGColor_InstagramSecondaryText];

    if (kind == MGPASectionReset) {
        content.text = MGL(@"PROFILE_PROFILE_ANALYZER_RESET_PROFILE_ANALYZER_DATA_TEXT");
        content.textProperties.color = [MGUtils MGColor_InstagramDestructive];
        content.image = [MGAssetUtils instagramIconNamed:@"trash" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
        content.imageProperties.tintColor = [MGUtils MGColor_InstagramDestructive];
        cell.contentConfiguration = content;
        return cell;
    }

    if (kind == MGPASectionOptions) {
        MGPAOptionRow opt = (MGPAOptionRow)[[self optionRows][indexPath.row] integerValue];
        if (opt == MGPAOptionAutoRefresh) {
            content.text = MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_TEXT");
            if (MGNewBadgeItemIsNew(kMGPAAutoRefreshBadgeItem)) {
                UIFont *font = content.textProperties.font ?: [MGFont fontForStyle:MGFontStyleBody];
                content.attributedText = MGNewBadgeAttributedTitle(content.text, font, content.textProperties.color, MGNewBadgeStateRow, tableView.traitCollection);
                cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_TEXT"), MGNewBadgeAccessibilityText(MGNewBadgeStateRow)];
                // Seen once shown; the pill stays until the dashboard is left.
                self.autoRefreshBadgeShown = YES;
            }
            content.image = [MGAssetUtils instagramIconNamed:@"arrow_cw" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
            content.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];
            cell.accessoryView = [self autoRefreshMenuButton];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (opt == MGPAOptionTrackVisits) {
            content.text = MGL(@"PROFILE_PROFILE_ANALYZER_TRACK_VISITED_PROFILES_TEXT");
            content.image = [MGAssetUtils instagramIconNamed:@"eye" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
            content.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];
            MGSwitch *toggle = [MGSwitch new];
            toggle.on = self.trackVisits;
            [toggle addTarget:self action:@selector(trackVisitsToggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (opt == MGPAOptionVisitedProfiles) {
            content.text = MGL(@"PROFILE_PROFILE_ANALYZER_VISITED_PROFILES_TEXT");
            content.image = [MGAssetUtils instagramIconNamed:@"history" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
            content.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];
            content.secondaryText = [NSString stringWithFormat:@"%lu", (unsigned long)self.visits.count];
            content.prefersSideBySideTextAndSecondaryText = YES;
            content.secondaryTextProperties.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else { // About
            content.text = MGL(@"PROFILE_PROFILE_ANALYZER_ABOUT_PROFILE_ANALYZER_TEXT");
            content.image = [MGAssetUtils instagramIconNamed:@"info" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
            content.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        cell.contentConfiguration = content;
        return cell;
    }

    MGPACategoryRow *r = (kind == MGPASectionCurrent) ? self.currentRows[indexPath.row] : self.changeRows[indexPath.row];
    content.text = r.title;
    content.image = [MGAssetUtils instagramIconNamed:r.iconName pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
    content.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];

    content.prefersSideBySideTextAndSecondaryText = YES;
    content.secondaryTextProperties.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];

    // With unseen changes the count is badged (blue pill) and shows how many are
    // NEW; opening the category marks them seen and the number reverts to the plain
    // cumulative total.
    if (r.unseenCount > 0) {
        content.secondaryText = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.accessoryView = [self badgeAccessoryWithCount:r.unseenCount];
    } else {
        content.secondaryText = [NSString stringWithFormat:@"%ld", (long)r.count];
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    cell.contentConfiguration = content;
    return cell;
}

// A blue badge showing the (unseen) count, followed by a disclosure chevron.
- (UIView *)badgeAccessoryWithCount:(NSInteger)count {
    UILabel *pill = [UILabel new];
    pill.text = [NSString stringWithFormat:@"%ld", (long)count];
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold] to:pill];
    pill.textColor = [UIColor whiteColor];
    pill.textAlignment = NSTextAlignmentCenter;
    pill.backgroundColor = [MGUtils MGColor_InstagramBlue] ?: [UIColor systemBlueColor];
    pill.layer.cornerRadius = 11.0;
    pill.layer.masksToBounds = YES;
    CGFloat pillW = MAX(22.0, [pill sizeThatFits:CGSizeMake(CGFLOAT_MAX, 22.0)].width + 14.0);
    pill.frame = CGRectMake(0.0, 0.0, pillW, 22.0);

    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [MGUtils MGColor_InstagramTertiaryText];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.frame = CGRectMake(pillW + 8.0, 3.0, 8.0, 16.0);

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, pillW + 8.0 + 8.0, 22.0)];
    [container addSubview:pill];
    [container addSubview:chevron];
    return container;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGPASectionKind kind = [self kindForSection:indexPath.section];

    if (kind == MGPASectionReset) {
        [self confirmReset];
        return;
    }

    if (kind == MGPASectionOptions) {
        MGPAOptionRow opt = (MGPAOptionRow)[[self optionRows][indexPath.row] integerValue];
        if (opt == MGPAOptionVisitedProfiles)
            [self openVisitedList];
        else if (opt == MGPAOptionAbout)
            [self showAbout];
        return;
    }

    MGPACategoryRow *r = (kind == MGPASectionCurrent) ? self.currentRows[indexPath.row] : self.changeRows[indexPath.row];
    [self openCategory:r.category title:r.title];
}

#pragma mark - Options actions

- (UIButton *)autoRefreshMenuButton {
    NSInteger selected = [MGProfileAnalyzerAutoRefresh intervalHours];
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *choice in [MGProfileAnalyzerAutoRefresh intervalChoices]) {
        NSInteger hours = choice.integerValue;
        UIAction *action = [UIAction actionWithTitle:[MGProfileAnalyzerAutoRefresh titleForIntervalHours:hours]
                                               image:nil
                                          identifier:nil
                                             handler:^(__unused UIAction *a) {
                                                 [weakSelf autoRefreshPicked:hours];
                                             }];
        action.state = (hours == selected) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }

    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.title = [MGProfileAnalyzerAutoRefresh titleForIntervalHours:selected];
    config.contentInsets = NSDirectionalEdgeInsetsMake(8, 8, 8, 0);
    config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 6.0;
    config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightBold];
    UIFont *font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
    config.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
        NSMutableDictionary *updated = [attributes mutableCopy];
        updated[NSFontAttributeName] = font;
        return updated;
    };

    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.menu = [UIMenu menuWithTitle:@"" children:actions];
    button.showsMenuAsPrimaryAction = YES;
    button.tintColor = [MGUtils MGColor_InstagramSecondaryText];
    [button sizeToFit];
    return button;
}

- (void)autoRefreshPicked:(NSInteger)hours {
    [MGProfileAnalyzerAutoRefresh setIntervalHours:hours];
    NSInteger optionsIndex = [[self activeSections] indexOfObject:@(MGPASectionOptions)];
    NSInteger row = [[self optionRows] indexOfObject:@(MGPAOptionAutoRefresh)];
    if (optionsIndex == NSNotFound || row == NSNotFound)
        return;
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:optionsIndex]];
    // Swapped in place: reloading the row re-sizes the table under the closing menu.
    cell.accessoryView = [self autoRefreshMenuButton];
}

- (void)trackVisitsToggled:(MGSwitch *)toggle {
    MGPreferenceSetObject(@(toggle.isOn), @"profile_analyzer_track_visits");
    self.trackVisits = toggle.isOn;
    NSInteger optionsIndex = [[self activeSections] indexOfObject:@(MGPASectionOptions)];
    if (optionsIndex != NSNotFound) {
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:optionsIndex] withRowAnimation:UITableViewRowAnimationAutomatic];
    }
}

- (void)showAbout {
    NSString *message =
        MGL(@"PROFILE_PROFILE_ANALYZER_PROFILE_ANALYZER_FETCHES_FULL_FOLLOWERS_FOLLOWING_LISTS_STORES_DEVICE_TEXT");
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"PROFILE_PROFILE_ANALYZER_ABOUT_PROFILE_ANALYZER_TEXT")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                ]];
}

- (void)confirmReset {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"PROFILE_PROFILE_ANALYZER_RESET_PROFILE_ANALYZER_TEXT")
                                                message:MGL(@"PROFILE_PROFILE_ANALYZER_DELETES_STORED_SNAPSHOTS_CHANGE_HISTORY_VISITED_PROFILE_HISTORY_CANNOT_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_RESET")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [MGProfileAnalyzerStorage resetAll];
                                                                                  [self loadCachedData];
                                                                                  [self paintHeaderIdentity];
                                                                                  MGNotify(kMGNotificationProfileAnalyzerClear, MGL(@"PROFILE_PROFILE_ANALYZER_RESET_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (void)openVisitedList {
    MGProfileAnalyzerListViewController *vc =
        [[MGProfileAnalyzerListViewController alloc] initVisitedListWithTitle:MGL(@"PROFILE_PROFILE_ANALYZER_VISITED_PROFILES_TEXT")
                                                                        visits:self.visits];
    NSString *owner = self.selfPK;
    vc.onRemoveVisit = ^(MGProfileAnalyzerVisit *visit) {
        [MGProfileAnalyzerStorage removeVisitForUserPK:owner visitedPK:visit.user.pk];
    };
    __weak typeof(self) weakSelf = self;
    vc.onClearHistory = ^{
        [MGProfileAnalyzerStorage clearVisitsForUserPK:owner];
        [weakSelf loadCachedData];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

// Follow-button behaviour for each change list, mirroring the current-state lists.
- (MGPAListKind)listKindForChangeType:(MGPAChangeType)type {
    switch (type) {
    case MGPAChangeTypeNewFollower:
        return MGPAListKindFollow; // may not follow them back
    case MGPAChangeTypeStartedFollowing:
        return MGPAListKindUnfollow; // you follow them
    case MGPAChangeTypeUnfollowed:
        return MGPAListKindFollow; // you don't follow them
    case MGPAChangeTypeLostFollower:
        return MGPAListKindFollow; // live-resolved either way
    case MGPAChangeTypeProfileUpdate:
        return MGPAListKindProfileUpdate;
    }
}

- (void)openCategory:(MGPACategory)cat title:(NSString *)title {
    MGPAChangeType type = MGPAChangeTypeNewFollower;
    if ([self changeType:&type forCategory:cat]) {
        [self openChangeCategory:type title:title];
        return;
    }

    // Current-state categories still come straight from the latest snapshot report.
    MGProfileAnalyzerReport *r = self.report;
    NSArray<MGProfileAnalyzerUser *> *users = nil;
    MGPAListKind kind = MGPAListKindPlain;
    switch (cat) {
    case MGPACategoryMutual:
        users = r.mutualFollowers;
        kind = MGPAListKindUnfollow;
        break;
    case MGPACategoryNotFollowingBack:
        users = r.notFollowingYouBack;
        kind = MGPAListKindUnfollow;
        break;
    case MGPACategoryDontFollowBack:
        users = r.youDontFollowBack;
        kind = MGPAListKindFollow;
        break;
    default:
        return;
    }
    MGProfileAnalyzerListViewController *vc =
        [[MGProfileAnalyzerListViewController alloc] initWithTitle:title
                                                              users:users
                                                               kind:kind];
    [self.navigationController pushViewController:vc animated:YES];
}

// An event belongs to "Latest" when it came from the most recent scan (its date
// is not older than the scan boundary). This is deliberately independent of the
// seen flag, so viewing a category doesn't shuffle its items down into Previous —
// only running another scan does. With no boundary yet (never scanned) nothing is
// latest.
- (BOOL)eventIsFromLatestScan:(MGProfileAnalyzerChangeEvent *)event {
    if (!self.lastScanDate || !event.date)
        return NO;
    return [event.date compare:self.lastScanDate] != NSOrderedAscending;
}

// Splits a change category's events into Latest (most recent scan) / Previous
// (earlier scans), pushes a grouped list, then marks the category seen to clear
// its badge — the badge tracks unseen, the grouping tracks scan recency.
- (void)openChangeCategory:(MGPAChangeType)type title:(NSString *)title {
    MGProfileAnalyzerListViewController *vc;
    // The list is handed display objects, not events, so keep the way back for
    // swipe-to-delete: map each row's object to the event that produced it. Keyed by
    // pointer identity — every event deserializes its own user, so two events for the
    // same account stay distinguishable, which an eventID keyed by the row's contents
    // could not guarantee.
    NSMapTable<id, MGProfileAnalyzerChangeEvent *> *eventForItem =
        [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality | NSPointerFunctionsStrongMemory
                             valueOptions:NSPointerFunctionsObjectPersonality | NSPointerFunctionsStrongMemory];

    if (type == MGPAChangeTypeProfileUpdate) {
        NSMutableArray *latest = [NSMutableArray array], *previous = [NSMutableArray array];
        for (MGProfileAnalyzerChangeEvent *e in self.changeEvents) {
            if (e.type != type)
                continue;
            MGProfileAnalyzerProfileChange *ch = e.asProfileChange;
            if (ch) {
                [eventForItem setObject:e forKey:ch];
                [([self eventIsFromLatestScan:e] ? latest : previous) addObject:ch];
            }
        }
        vc = [[MGProfileAnalyzerListViewController alloc] initWithTitle:title
                                                    latestProfileUpdates:latest
                                                  previousProfileUpdates:previous];
    } else {
        NSMutableArray *latest = [NSMutableArray array], *previous = [NSMutableArray array];
        for (MGProfileAnalyzerChangeEvent *e in self.changeEvents) {
            if (e.type != type)
                continue;
            [eventForItem setObject:e forKey:e.user];
            [([self eventIsFromLatestScan:e] ? latest : previous) addObject:e.user];
        }
        vc = [[MGProfileAnalyzerListViewController alloc] initWithTitle:title
                                                             latestUsers:latest
                                                           previousUsers:previous
                                                                    kind:[self listKindForChangeType:type]];
    }

    __weak typeof(self) weakSelf = self;
    vc.onRemoveEntry = ^(id item) {
        MGProfileAnalyzerChangeEvent *event = [eventForItem objectForKey:item];
        typeof(self) strongSelf = weakSelf;
        if (!event || !strongSelf)
            return;
        [MGProfileAnalyzerStorage removeChangeEventsWithIDs:@[ event.eventID ] forUserPK:strongSelf.selfPK];
        [strongSelf loadCachedData];
    };

    [self.navigationController pushViewController:vc animated:YES];
    [MGProfileAnalyzerStorage markChangeEventsSeenForType:type forUserPK:self.selfPK];
}

@end
