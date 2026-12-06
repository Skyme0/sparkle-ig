#import "MGStrings.h"
#import "MGProfileAnalyzerListViewController.h"
#import "MGProfileAnalyzerExport.h"
#import "../../../AssetUtils.h"
#import "../../../Networking/MGInstagramAPI.h"
#import "../../../Shared/Avatars/MGAvatarCache.h"
#import "../../../Shared/UI/MGFollowButton.h"
#import "../../../Shared/UI/MGIGAlertPresenter.h"
#import "../../../Shared/UI/MGMediaChrome.h"
#import "../../../Utils.h"
#import "../../../Shared/Avatars/MGAvatarView.h"
#import "../../../Shared/UI/MGNotificationCenter.h"
#import "../../../Shared/UI/MGFont.h"

// IG throttles /friendships/ — batch follow-state lookups (50/request) with a
// short cushion stays inside the limit.
static const NSInteger kMGPABatchCap = 50;
// Batch unfollow is paced like a person tapping through the list: one request
// every few seconds, at most this many per run, stopping at the first refusal.
static const NSInteger kMGPABatchUnfollowLimit = 50;
static const NSTimeInterval kMGPABatchUnfollowMinDelay = 4.0;
static const NSTimeInterval kMGPABatchUnfollowMaxDelay = 8.0;
static const NSTimeInterval kMGPAFriendshipTTL = 10 * 60;
static CGFloat const kMGPAAvatarSize = 52.0;

typedef NS_ENUM(NSInteger, MGPASortMode) {
    MGPASortModeDefault,
    MGPASortModeAZ,
    MGPASortModeZA,
    MGPASortModeRecent,      // visited only
    MGPASortModeMostVisited, // visited only
};

#pragma mark - Follow-state memory cache (process-wide, TTL'd)

@interface MGPAFollowCache : NSObject
/// Boxed MGFollowButtonState, or nil when unknown or expired.
+ (NSNumber *)stateForPK:(NSString *)pk;
+ (void)setState:(MGFollowButtonState)state forPK:(NSString *)pk;
@end

@implementation MGPAFollowCache
+ (NSMutableDictionary *)store {
    static NSMutableDictionary *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = [NSMutableDictionary dictionary];
    });
    return m;
}
+ (NSNumber *)stateForPK:(NSString *)pk {
    if (!pk.length)
        return nil;
    NSDictionary *e = [self store][pk];
    if (!e)
        return nil;
    if (-[e[@"ts"] timeIntervalSinceNow] > kMGPAFriendshipTTL) {
        [[self store] removeObjectForKey:pk];
        return nil;
    }
    return e[@"state"];
}
+ (void)setState:(MGFollowButtonState)state forPK:(NSString *)pk {
    if (!pk.length)
        return;
    [self store][pk] = @{@"state" : @(state), @"ts" : [NSDate date]};
}
@end

#pragma mark - Cell

@interface MGPAUserCell : UITableViewCell
@property (nonatomic, strong) MGAvatarView *avatarView;
@property (nonatomic, strong) UILabel *usernameLabel;
@property (nonatomic, strong) UIImageView *verifiedBadge;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIControl *actionButton;
@property (nonatomic, strong) NSLayoutConstraint *nameTrailingToButton;
@property (nonatomic, strong) NSLayoutConstraint *nameTrailingToEdge;
@property (nonatomic, strong) NSLayoutConstraint *nameTopConstraint;    // active when a subtitle is shown
@property (nonatomic, strong) NSLayoutConstraint *nameCenterConstraint; // active when the name stands alone
@property (nonatomic, copy) NSString *boundPK;
@property (nonatomic, copy) void (^onActionTap)(MGPAUserCell *);
@end

@implementation MGPAUserCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self)
        return self;
    self.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.selectedBackgroundView = [UIView new];
    self.selectedBackgroundView.backgroundColor = [MGUtils MGColor_ListRowPressedOverlay];

    _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_avatarView];

    _usernameLabel = [UILabel new];
    _usernameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold] to:_usernameLabel];
    _usernameLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
    [_usernameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    _verifiedBadge = [UIImageView new];
    _verifiedBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _verifiedBadge.contentMode = UIViewContentModeScaleAspectFit;
    _verifiedBadge.image = [MGAssetUtils instagramIconNamed:@"verified" pointSize:13.0];
    _verifiedBadge.hidden = YES;
    [_verifiedBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *nameRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _usernameLabel, _verifiedBadge ]];
    nameRow.translatesAutoresizingMaskIntoConstraints = NO;
    nameRow.axis = UILayoutConstraintAxisHorizontal;
    nameRow.alignment = UIStackViewAlignmentCenter;
    nameRow.spacing = 4.0;
    [self.contentView addSubview:nameRow];

    _subtitleLabel = [UILabel new];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote] to:_subtitleLabel];
    _subtitleLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    _subtitleLabel.numberOfLines = 1;
    // Shrink before truncating: on the Visited list the line ends in the visit
    // count, which is the part a truncation would drop.
    _subtitleLabel.adjustsFontSizeToFitWidth = YES;
    _subtitleLabel.minimumScaleFactor = 0.75;
    [self.contentView addSubview:_subtitleLabel];

    _actionButton = [MGFollowButton button];
    _actionButton.hidden = YES;
    [_actionButton addTarget:self action:@selector(onAction) forControlEvents:UIControlEventTouchUpInside];
    [_actionButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_actionButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.contentView addSubview:_actionButton];

    _nameTrailingToButton = [nameRow.trailingAnchor constraintLessThanOrEqualToAnchor:_actionButton.leadingAnchor constant:-10.0];
    _nameTrailingToEdge = [nameRow.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor constant:-16.0];
    _nameTopConstraint = [nameRow.topAnchor constraintEqualToAnchor:_avatarView.topAnchor constant:4.0];
    _nameCenterConstraint = [nameRow.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor];

    [NSLayoutConstraint activateConstraints:@[
        [_avatarView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor
                                                  constant:16.0],
        [_avatarView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_avatarView.widthAnchor constraintEqualToConstant:kMGPAAvatarSize],
        [_avatarView.heightAnchor constraintEqualToConstant:kMGPAAvatarSize],

        [nameRow.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor
                                              constant:12.0],

        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:nameRow.leadingAnchor],
        [_subtitleLabel.topAnchor constraintEqualToAnchor:nameRow.bottomAnchor
                                                 constant:3.0],
        [_subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_actionButton.leadingAnchor
                                                                constant:-10.0],

        [_actionButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor
                                                     constant:-16.0],
        [_actionButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
    ]];
    _nameTrailingToButton.active = YES;
    _nameTopConstraint.active = YES;
    return self;
}

- (void)setActionButtonVisible:(BOOL)visible {
    self.actionButton.hidden = !visible;
    self.nameTrailingToButton.active = visible;
    self.nameTrailingToEdge.active = !visible;
}

// With no subtitle, drop the top-alignment and vertically center the username
// so it doesn't sit high with empty space beneath it.
- (void)setSubtitleShown:(BOOL)shown {
    self.subtitleLabel.hidden = !shown;
    self.nameCenterConstraint.active = !shown;
    self.nameTopConstraint.active = shown;
}

- (void)onAction {
    if (self.onActionTap)
        self.onActionTap(self);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self.avatarView prepareForReuse];
    self.boundPK = nil;
    self.verifiedBadge.hidden = YES;
    self.onActionTap = nil;
    [MGFollowButton setLoading:NO forButton:self.actionButton];
    self.actionButton.hidden = YES;
    self.subtitleLabel.hidden = NO;
    self.nameCenterConstraint.active = NO;
    self.nameTopConstraint.active = YES;
}

@end

#pragma mark - Grouped section

// A titled group of rows (users or profile-change objects) for the Latest /
// Previous split. Only used when `grouped` is set.
@interface MGPAListSection : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray *items; // users or profile-changes, per kind
@end
@implementation MGPAListSection
@end

#pragma mark - List VC

@interface MGProfileAnalyzerListViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating>
@property (nonatomic, assign) MGPAListKind kind;
@property (nonatomic, assign) BOOL grouped;
@property (nonatomic, copy) NSArray<MGPAListSection *> *baseSections;  // unfiltered
@property (nonatomic, copy) NSArray<MGPAListSection *> *shownSections; // filtered + sorted
@property (nonatomic, copy) NSArray<MGProfileAnalyzerUser *> *allUsers;
@property (nonatomic, copy) NSArray<MGProfileAnalyzerProfileChange *> *allUpdates;
@property (nonatomic, copy) NSArray<MGProfileAnalyzerVisit *> *allVisits;

@property (nonatomic, copy) NSArray<MGProfileAnalyzerUser *> *shownUsers;
@property (nonatomic, copy) NSArray<MGProfileAnalyzerProfileChange *> *shownUpdates;
@property (nonatomic, copy) NSArray<MGProfileAnalyzerVisit *> *shownVisits;

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIView *emptyStateView;
@property (nonatomic, strong) UIImageView *emptyStateIcon;
@property (nonatomic, strong) UILabel *emptyStateTitle;
@property (nonatomic, strong) UILabel *emptyStateSubtitle;
@property (nonatomic, assign) MGPASortMode sortMode;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, strong) NSMutableSet<NSString *> *requestedFollowPKs;
@property (nonatomic, strong) NSMutableSet<NSString *> *pendingFollowPKs;
@property (nonatomic, assign) BOOL followFlushScheduled;
@property (nonatomic, assign) BOOL batchUnfollowRunning;
@property (nonatomic, assign) BOOL batchUnfollowCancelled;
@end

@implementation MGProfileAnalyzerListViewController

- (instancetype)initWithTitle:(NSString *)title users:(NSArray<MGProfileAnalyzerUser *> *)users kind:(MGPAListKind)kind {
    if ((self = [super init])) {
        self.title = title;
        _kind = kind;
        _allUsers = [users copy] ?: @[];
        _sortMode = MGPASortModeDefault;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)title profileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)updates {
    if ((self = [super init])) {
        self.title = title;
        _kind = MGPAListKindProfileUpdate;
        _allUpdates = [updates copy] ?: @[];
        _sortMode = MGPASortModeDefault;
    }
    return self;
}

- (NSArray<MGPAListSection *> *)sectionsFromLatest:(NSArray *)latest previous:(NSArray *)previous {
    NSMutableArray<MGPAListSection *> *out = [NSMutableArray array];
    if (latest.count) {
        MGPAListSection *s = [MGPAListSection new];
        s.title = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_LATEST_TEXT");
        s.items = latest;
        [out addObject:s];
    }
    if (previous.count) {
        MGPAListSection *s = [MGPAListSection new];
        s.title = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_PREVIOUS_TEXT");
        s.items = previous;
        [out addObject:s];
    }
    return out;
}

- (instancetype)initWithTitle:(NSString *)title
                  latestUsers:(NSArray<MGProfileAnalyzerUser *> *)latestUsers
                previousUsers:(NSArray<MGProfileAnalyzerUser *> *)previousUsers
                         kind:(MGPAListKind)kind {
    if ((self = [super init])) {
        self.title = title;
        _kind = kind;
        _grouped = YES;
        _baseSections = [self sectionsFromLatest:(latestUsers ?: @[]) previous:(previousUsers ?: @[])];
        _sortMode = MGPASortModeDefault;
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)title
         latestProfileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)latestUpdates
       previousProfileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)previousUpdates {
    if ((self = [super init])) {
        self.title = title;
        _kind = MGPAListKindProfileUpdate;
        _grouped = YES;
        _baseSections = [self sectionsFromLatest:(latestUpdates ?: @[]) previous:(previousUpdates ?: @[])];
        _sortMode = MGPASortModeDefault;
    }
    return self;
}

- (instancetype)initVisitedListWithTitle:(NSString *)title visits:(NSArray<MGProfileAnalyzerVisit *> *)visits {
    if ((self = [super init])) {
        self.title = title;
        _kind = MGPAListKindVisited;
        _allVisits = [visits copy] ?: @[];
        _sortMode = MGPASortModeRecent;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.requestedFollowPKs = [NSMutableSet set];
    self.pendingFollowPKs = [NSMutableSet set];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 80.0, 0.0, 0.0);
    self.tableView.rowHeight = 72.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:[MGPAUserCell class] forCellReuseIdentifier:@"u"];
    [self.view addSubview:self.tableView];

    [self setupEmptyState];

    if (self.kind != MGPAListKindProfileUpdate) {
        self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
        self.searchController.searchResultsUpdater = self;
        self.searchController.obscuresBackgroundDuringPresentation = NO;
        self.searchController.searchBar.placeholder = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_SEARCH_TEXT");
        [self.searchController.searchBar setImage:[MGAssetUtils instagramIconNamed:@"search" pointSize:18.0]
                                 forSearchBarIcon:UISearchBarIconSearch
                                            state:UIControlStateNormal];
        self.navigationItem.searchController = self.searchController;
        self.navigationItem.hidesSearchBarWhenScrolling = NO;
        [self installSortItem];
    }

    [self applyFilterAndSort];
}

- (void)setupEmptyState {
    self.emptyStateView = [UIView new];
    self.emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyStateView.hidden = YES;
    [self.view addSubview:self.emptyStateView];

    self.emptyStateIcon = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"promote_empty" pointSize:96.0 renderingMode:UIImageRenderingModeAlwaysTemplate]];
    self.emptyStateIcon.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyStateIcon.contentMode = UIViewContentModeScaleAspectFit;
    self.emptyStateIcon.tintColor = [MGUtils MGColor_InstagramTertiaryText];
    [self.emptyStateView addSubview:self.emptyStateIcon];

    self.emptyStateTitle = [UILabel new];
    self.emptyStateTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightSemibold] to:self.emptyStateTitle];
    self.emptyStateTitle.textColor = [MGUtils MGColor_InstagramPrimaryText];
    self.emptyStateTitle.textAlignment = NSTextAlignmentCenter;
    self.emptyStateTitle.numberOfLines = 0;
    [self.emptyStateView addSubview:self.emptyStateTitle];

    self.emptyStateSubtitle = [UILabel new];
    self.emptyStateSubtitle.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline] to:self.emptyStateSubtitle];
    self.emptyStateSubtitle.textColor = [MGUtils MGColor_InstagramSecondaryText];
    self.emptyStateSubtitle.textAlignment = NSTextAlignmentCenter;
    self.emptyStateSubtitle.numberOfLines = 0;
    [self.emptyStateView addSubview:self.emptyStateSubtitle];

    [NSLayoutConstraint activateConstraints:@[
        [self.emptyStateView.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
        [self.emptyStateView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor
                                                          constant:-30.0],
        [self.emptyStateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor
                                                                       constant:40.0],
        [self.emptyStateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor
                                                                     constant:-40.0],

        [self.emptyStateIcon.topAnchor constraintEqualToAnchor:self.emptyStateView.topAnchor],
        [self.emptyStateIcon.centerXAnchor constraintEqualToAnchor:self.emptyStateView.centerXAnchor],
        [self.emptyStateIcon.widthAnchor constraintEqualToConstant:96.0],
        [self.emptyStateIcon.heightAnchor constraintEqualToConstant:96.0],

        [self.emptyStateTitle.topAnchor constraintEqualToAnchor:self.emptyStateIcon.bottomAnchor
                                                       constant:18.0],
        [self.emptyStateTitle.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyStateTitle.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],

        [self.emptyStateSubtitle.topAnchor constraintEqualToAnchor:self.emptyStateTitle.bottomAnchor
                                                          constant:6.0],
        [self.emptyStateSubtitle.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyStateSubtitle.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],
        [self.emptyStateSubtitle.bottomAnchor constraintEqualToAnchor:self.emptyStateView.bottomAnchor],
    ]];
}

#pragma mark - Sort

- (void)installSortItem {
    UIBarButtonItem *sortItem = MGMediaChromeTopBarMenuButtonItem(@"sort", [self sortMenu], MGL(@"MENU_SORT"));
    UIBarButtonItem *moreItem = MGMediaChromeTopBarMenuButtonItem(@"more", [self moreMenu], MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT"));
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ sortItem, moreItem ]);
}

- (UIMenu *)moreMenu {
    __weak typeof(self) weakSelf = self;
    UIAction *refreshAvatars = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_REFRESH_PROFILE_PICTURES")
                                                   image:[MGAssetUtils menuIconNamed:@"user_circle"]
                                              identifier:nil
                                                 handler:^(__unused UIAction *action) {
                                                     [[MGAvatarCache shared] purge];
                                                     [weakSelf.tableView reloadData];
                                                 }];

    NSMutableArray<UIMenuElement *> *children = [NSMutableArray arrayWithObject:refreshAvatars];

    UIAction *exportCSV = [UIAction actionWithTitle:MGL(@"PROFILE_ANALYZER_EXPORT_CSV_ACTION")
                                              image:[MGAssetUtils menuIconNamed:@"share"]
                                         identifier:nil
                                            handler:^(__unused UIAction *action) {
                                                [weakSelf exportShownList];
                                            }];
    [children addObject:exportCSV];

    if (self.kind == MGPAListKindUnfollow) {
        UIAction *batchUnfollow = [UIAction actionWithTitle:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_ACTION")
                                                      image:[MGAssetUtils menuIconNamed:@"user_circle"]
                                                 identifier:nil
                                                    handler:^(__unused UIAction *action) {
                                                        [weakSelf confirmBatchUnfollow];
                                                    }];
        [children addObject:batchUnfollow];
    }

    // Visited history is the only mutable-in-bulk list; offer a destructive clear.
    if (self.kind == MGPAListKindVisited) {
        UIAction *clearHistory = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_HISTORY")
                                                     image:[MGAssetUtils menuIconNamed:@"trash"]
                                                identifier:nil
                                                   handler:^(__unused UIAction *action) {
                                                       [weakSelf confirmClearHistory];
                                                   }];
        clearHistory.attributes = UIMenuElementAttributesDestructive;
        [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ clearHistory ]]];
    }

    return [UIMenu menuWithTitle:@"" children:children];
}

#pragma mark - Export

// What the list shows right now (search applied), in display order.
- (NSString *)csvForShownList {
    if (self.grouped) {
        NSMutableArray *items = [NSMutableArray array];
        NSMutableArray<NSString *> *groups = [NSMutableArray array];
        for (MGPAListSection *section in self.shownSections) {
            for (id item in section.items) {
                [items addObject:item];
                [groups addObject:section.title ?: @""];
            }
        }
        if (items.count == 0)
            return nil;
        if (self.kind == MGPAListKindProfileUpdate)
            return MGPACSVForProfileChanges(items, groups);
        NSMutableArray<MGProfileAnalyzerUser *> *users = [NSMutableArray array];
        NSMutableArray<NSString *> *userGroups = [NSMutableArray array];
        [items enumerateObjectsUsingBlock:^(id item, NSUInteger idx, __unused BOOL *stop) {
            MGProfileAnalyzerUser *user = [self userForItem:item];
            if (!user)
                return;
            [users addObject:user];
            [userGroups addObject:groups[idx]];
        }];
        return users.count ? MGPACSVForUsers(users, userGroups) : nil;
    }
    if (self.kind == MGPAListKindProfileUpdate)
        return self.shownUpdates.count ? MGPACSVForProfileChanges(self.shownUpdates, nil) : nil;
    if (self.kind == MGPAListKindVisited)
        return self.shownVisits.count ? MGPACSVForVisits(self.shownVisits) : nil;
    return self.shownUsers.count ? MGPACSVForUsers(self.shownUsers, nil) : nil;
}

- (void)exportShownList {
    NSString *csv = [self csvForShownList];
    if (!csv) {
        MGNotify(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_ANALYZER_EXPORT_CSV_EMPTY"), nil, @"error_filled",
                 MGNotificationToneError);
        return;
    }
    NSString *filename = MGPACSVFilename(self.title ?: @"", [NSDate date]);
    NSURL *fileURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
    NSError *error = nil;
    if (![csv writeToURL:fileURL atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        MGNotify(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_ANALYZER_EXPORT_CSV_FAILED"),
                 error.localizedDescription, @"error_filled", MGNotificationToneError);
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ fileURL ]
                                                                        applicationActivities:nil];
    UIBarButtonItem *anchor = self.navigationItem.rightBarButtonItems.firstObject;
    if (anchor) {
        share.popoverPresentationController.barButtonItem = anchor;
    } else {
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    share.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed,
                                         __unused NSArray *returned, __unused NSError *activityError) {
        [NSFileManager.defaultManager removeItemAtURL:fileURL error:nil];
    };
    [self presentViewController:share animated:YES completion:nil];
}

#pragma mark - Batch unfollow

// The accounts shown right now (so a search narrows the run), minus anyone the
// list already knows you no longer follow, in the order shown.
- (NSArray<MGProfileAnalyzerUser *> *)batchUnfollowCandidates {
    NSMutableArray<MGProfileAnalyzerUser *> *candidates = [NSMutableArray array];
    for (MGProfileAnalyzerUser *user in self.shownUsers) {
        if (user.pk.length == 0)
            continue;
        NSNumber *cached = [MGPAFollowCache stateForPK:user.pk];
        if (cached && ![MGFollowButton tapUnfollowsFromState:(MGFollowButtonState)cached.integerValue])
            continue;
        [candidates addObject:user];
        if ((NSInteger)candidates.count >= kMGPABatchUnfollowLimit)
            break;
    }
    return candidates;
}

- (void)confirmBatchUnfollow {
    if (self.batchUnfollowRunning)
        return;
    NSArray<MGProfileAnalyzerUser *> *candidates = [self batchUnfollowCandidates];
    if (candidates.count == 0) {
        [MGIGAlertPresenter presentAlertFromViewController:self
                                                      title:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_NONE_TITLE")
                                                    message:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_NONE_MESSAGE")
                                                    actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK")
                                                                                         style:MGIGAlertActionStyleCancel
                                                                                       handler:nil] ]];
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSString *message = [NSString stringWithFormat:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_CONFIRM_MESSAGE_FORMAT"),
                                                   (long)candidates.count, (long)kMGPABatchUnfollowLimit];
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_CONFIRM_TITLE")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_CONFIRM_ACTION")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [weakSelf startBatchUnfollow:candidates];
                                                                              }],
                                                ]];
}

- (void)startBatchUnfollow:(NSArray<MGProfileAnalyzerUser *> *)users {
    if (self.batchUnfollowRunning || users.count == 0)
        return;
    self.batchUnfollowRunning = YES;
    self.batchUnfollowCancelled = NO;
    __weak typeof(self) weakSelf = self;
    MGNotificationPillView *pill = MGNotifyProgress(kMGNotificationProfileAnalyzerComplete,
                                                      MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_PROGRESS_TITLE"), ^{
                                                          weakSelf.batchUnfollowCancelled = YES;
                                                      });
    [pill setProgress:0.0f animated:NO];
    [self batchUnfollowUsers:users index:0 done:0 pill:pill];
}

// Sequential on purpose: each request waits for the previous answer plus a
// randomized pause, so a run never bursts against /friendships/.
- (void)batchUnfollowUsers:(NSArray<MGProfileAnalyzerUser *> *)users
                     index:(NSUInteger)index
                      done:(NSUInteger)done
                      pill:(MGNotificationPillView *)pill {
    if (self.batchUnfollowCancelled || index >= users.count) {
        [self finishBatchUnfollowWithDone:done total:users.count refused:NO pill:pill];
        return;
    }
    MGProfileAnalyzerUser *user = users[index];
    NSString *subtitle = [NSString stringWithFormat:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_PROGRESS_FORMAT"),
                                                    (long)(index + 1), (long)users.count, user.username ?: @""];
    [pill updateProgressTitle:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_PROGRESS_TITLE") subtitle:subtitle];

    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI unfollowUserPK:user.pk
                        completion:^(NSDictionary *response, NSError *error) {
                            typeof(self) strongSelf = weakSelf;
                            if (!strongSelf)
                                return;
                            BOOL ok = !error && [response[@"status"] isEqual:@"ok"];
                            if (!ok) {
                                MGLog(@"ProfileAnalyzer", @"batch unfollow refused at %lu/%lu error=%@ status=%@",
                                       (unsigned long)(index + 1), (unsigned long)users.count, error, response[@"status"]);
                                [strongSelf finishBatchUnfollowWithDone:done total:users.count refused:YES pill:pill];
                                return;
                            }
                            [MGPAFollowCache setState:MGFollowButtonStateNotFollowing forPK:user.pk];
                            [strongSelf refreshVisibleFollowButtons];
                            NSUInteger newDone = done + 1;
                            [pill setProgress:(float)newDone / (float)users.count animated:YES];
                            if (index + 1 >= users.count) {
                                [strongSelf finishBatchUnfollowWithDone:newDone total:users.count refused:NO pill:pill];
                                return;
                            }
                            NSTimeInterval delay = kMGPABatchUnfollowMinDelay +
                                                   (kMGPABatchUnfollowMaxDelay - kMGPABatchUnfollowMinDelay) * ((double)arc4random_uniform(1000) / 1000.0);
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                [weakSelf batchUnfollowUsers:users index:index + 1 done:newDone pill:pill];
                            });
                        }];
}

- (void)finishBatchUnfollowWithDone:(NSUInteger)done total:(NSUInteger)total refused:(BOOL)refused pill:(MGNotificationPillView *)pill {
    self.batchUnfollowRunning = NO;
    if (refused) {
        NSString *subtitle = [NSString stringWithFormat:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_STOPPED_FORMAT"), (long)done, (long)total];
        if (pill)
            [pill showErrorWithTitle:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_STOPPED_TITLE") subtitle:subtitle icon:nil];
        else
            MGNotify(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_STOPPED_TITLE"), subtitle, @"error_filled", MGNotificationToneError);
        MGNotificationTriggerHaptic(kMGNotificationProfileAnalyzerComplete, MGNotificationToneError);
        return;
    }
    NSString *subtitle = [NSString stringWithFormat:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_DONE_FORMAT"), (long)done, (long)total];
    if (pill)
        [pill showSuccessWithTitle:MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_DONE_TITLE") subtitle:subtitle icon:nil];
    else
        MGNotify(kMGNotificationProfileAnalyzerComplete, MGL(@"PROFILE_ANALYZER_BATCH_UNFOLLOW_DONE_TITLE"), subtitle, @"circle_check_filled", MGNotificationToneSuccess);
    MGNotificationTriggerHaptic(kMGNotificationProfileAnalyzerComplete, MGNotificationToneSuccess);
}

- (void)confirmClearHistory {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_CLEAR_VISITED_HISTORY_TEXT")
                                                message:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_REMOVES_EVERY_PROFILE_VISITED_HISTORY_CANNOT_UNDONE_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_HISTORY")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  typeof(self) strongSelf = weakSelf;
                                                                                  if (!strongSelf)
                                                                                      return;
                                                                                  if (strongSelf.onClearHistory)
                                                                                      strongSelf.onClearHistory();
                                                                                  strongSelf.allVisits = @[];
                                                                                  [strongSelf applyFilterAndSort];
                                                                                  MGNotify(kMGNotificationProfileAnalyzerClear, MGL(@"PROFILE_PROFILE_ANALYZER_VISITED_HISTORY_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (UIMenu *)sortMenu {
    __weak typeof(self) weakSelf = self;
    UIDeferredMenuElement *deferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        completion([weakSelf sortMenuElements]);
    }];
    return [UIMenu menuWithTitle:@"" children:@[ deferred ]];
}

- (NSArray<UIMenuElement *> *)sortMenuElements {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    void (^add)(NSString *, MGPASortMode) = ^(NSString *titleStr, MGPASortMode mode) {
        UIAction *a = [UIAction actionWithTitle:titleStr
                                          image:nil
                                     identifier:nil
                                        handler:^(__unused UIAction *action) {
                                            weakSelf.sortMode = mode;
                                            [weakSelf applyFilterAndSort];
                                        }];
        if (weakSelf.sortMode == mode)
            a.state = UIMenuElementStateOn;
        [actions addObject:a];
    };
    if (self.kind == MGPAListKindVisited) {
        add(MGL(@"PROFILE_PROFILE_ANALYZER_LIST_MOST_RECENT_TEXT"), MGPASortModeRecent);
        add(MGL(@"PROFILE_PROFILE_ANALYZER_LIST_MOST_VISITED_TEXT"), MGPASortModeMostVisited);
        add(@"A–Z", MGPASortModeAZ);
        add(@"Z–A", MGPASortModeZA);
    } else {
        add(MGL(@"MENU_DEFAULT"), MGPASortModeDefault);
        add(@"A–Z", MGPASortModeAZ);
        add(@"Z–A", MGPASortModeZA);
    }
    return @[ [UIMenu menuWithTitle:MGL(@"MENU_SORT") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:actions] ];
}

#pragma mark - Filter + sort

- (NSString *)haystackForUser:(MGProfileAnalyzerUser *)u {
    return [NSString stringWithFormat:@"%@ %@", u.username ?: @"", u.fullName ?: @""].lowercaseString;
}

- (NSArray *)sortUsers:(NSArray<MGProfileAnalyzerUser *> *)users {
    if (self.sortMode == MGPASortModeAZ) {
        return [users sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerUser *a, MGProfileAnalyzerUser *b) {
            return [(a.username ?: @"") caseInsensitiveCompare:(b.username ?: @"")];
        }];
    }
    if (self.sortMode == MGPASortModeZA) {
        return [users sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerUser *a, MGProfileAnalyzerUser *b) {
            return [(b.username ?: @"") caseInsensitiveCompare:(a.username ?: @"")];
        }];
    }
    return users;
}

- (NSArray *)sortVisits:(NSArray<MGProfileAnalyzerVisit *> *)visits {
    switch (self.sortMode) {
    case MGPASortModeMostVisited:
        return [visits sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerVisit *a, MGProfileAnalyzerVisit *b) {
            if (a.visitCount != b.visitCount)
                return a.visitCount > b.visitCount ? NSOrderedAscending : NSOrderedDescending;
            return [b.lastSeen compare:a.lastSeen];
        }];
    case MGPASortModeAZ:
        return [visits sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerVisit *a, MGProfileAnalyzerVisit *b) {
            return [(a.user.username ?: @"") caseInsensitiveCompare:(b.user.username ?: @"")];
        }];
    case MGPASortModeZA:
        return [visits sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerVisit *a, MGProfileAnalyzerVisit *b) {
            return [(b.user.username ?: @"") caseInsensitiveCompare:(a.user.username ?: @"")];
        }];
    default:
        return [visits sortedArrayUsingComparator:^NSComparisonResult(MGProfileAnalyzerVisit *a, MGProfileAnalyzerVisit *b) {
            return [b.lastSeen compare:a.lastSeen];
        }];
    }
}

- (void)applyFilterAndSort {
    NSString *q = self.searchText.lowercaseString;
    BOOL hasQuery = q.length > 0;

    if (self.grouped) {
        NSMutableArray<MGPAListSection *> *shown = [NSMutableArray array];
        for (MGPAListSection *base in self.baseSections) {
            NSArray *items = base.items;
            if (hasQuery) {
                NSMutableArray *out = [NSMutableArray array];
                for (id item in items) {
                    MGProfileAnalyzerUser *u = [self userForItem:item];
                    if (u && [[self haystackForUser:u] containsString:q])
                        [out addObject:item];
                }
                items = out;
            }
            // Sort only user lists; profile-update groups stay in chronological order.
            if (self.kind != MGPAListKindProfileUpdate)
                items = [self sortUsers:items];
            if (items.count) {
                MGPAListSection *s = [MGPAListSection new];
                s.title = base.title;
                s.items = items;
                [shown addObject:s];
            }
        }
        self.shownSections = shown;
        [self.tableView reloadData];
        [self updateEmptyState];
        return;
    }

    if (self.kind == MGPAListKindProfileUpdate) {
        self.shownUpdates = self.allUpdates;
    } else if (self.kind == MGPAListKindVisited) {
        NSArray *visits = self.allVisits;
        if (hasQuery) {
            NSMutableArray *out = [NSMutableArray array];
            for (MGProfileAnalyzerVisit *v in visits)
                if ([[self haystackForUser:v.user] containsString:q])
                    [out addObject:v];
            visits = out;
        }
        self.shownVisits = [self sortVisits:visits];
    } else {
        NSArray *users = self.allUsers;
        if (hasQuery) {
            NSMutableArray *out = [NSMutableArray array];
            for (MGProfileAnalyzerUser *u in users)
                if ([[self haystackForUser:u] containsString:q])
                    [out addObject:u];
            users = out;
        }
        self.shownUsers = [self sortUsers:users];
    }

    [self.tableView reloadData];
    [self updateEmptyState];
}

- (void)updateEmptyState {
    NSInteger count = 0;
    if (self.grouped) {
        for (MGPAListSection *s in self.shownSections)
            count += s.items.count;
    } else {
        count = [self.tableView numberOfRowsInSection:0];
    }
    BOOL isEmpty = count == 0;
    self.emptyStateView.hidden = !isEmpty;
    self.tableView.hidden = isEmpty;
    if (!isEmpty)
        return;
    if (self.searchText.length) {
        self.emptyStateIcon.image = [MGAssetUtils instagramIconNamed:@"promote_empty" pointSize:96.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
        self.emptyStateTitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_NO_MATCHES_TEXT");
        self.emptyStateSubtitle.text = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_NO_ACCOUNTS_MATCH_SEARCH_TEXT");
    } else {
        self.emptyStateIcon.image = [MGAssetUtils instagramIconNamed:@"promote_empty" pointSize:96.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
        self.emptyStateTitle.text = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_NOTHING_HERE_TEXT");
        self.emptyStateSubtitle.text = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_THERE_NO_ACCOUNTS_LIST_TEXT");
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchText = searchController.searchBar.text;
    [self applyFilterAndSort];
}

#pragma mark - Helpers

static NSString *MGPARelativeDate(NSDate *date) {
    if (!date)
        return @"";
    static NSDateFormatter *df;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [NSDateFormatter new];
        df.locale = [MGUtils mg_activeFormattingLocale];
        df.dateStyle = NSDateFormatterMediumStyle;
        df.timeStyle = NSDateFormatterShortStyle;
        df.doesRelativeDateFormatting = YES;
    });
    return [df stringFromDate:date];
}

// Extracts the displayable user from a section item (a user, or a profile-change's current side).
- (MGProfileAnalyzerUser *)userForItem:(id)item {
    if ([item isKindOfClass:[MGProfileAnalyzerProfileChange class]])
        return ((MGProfileAnalyzerProfileChange *)item).current;
    return [item isKindOfClass:[MGProfileAnalyzerUser class]] ? item : nil;
}

- (id)itemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)self.shownSections.count)
        return nil;
    NSArray *items = self.shownSections[indexPath.section].items;
    return indexPath.row < (NSInteger)items.count ? items[indexPath.row] : nil;
}

- (MGProfileAnalyzerProfileChange *)updateAtIndexPath:(NSIndexPath *)indexPath {
    if (self.grouped) {
        id item = [self itemAtIndexPath:indexPath];
        return [item isKindOfClass:[MGProfileAnalyzerProfileChange class]] ? item : nil;
    }
    return indexPath.row < (NSInteger)self.shownUpdates.count ? self.shownUpdates[indexPath.row] : nil;
}

- (MGProfileAnalyzerUser *)userAtIndexPath:(NSIndexPath *)indexPath {
    if (self.grouped)
        return [self userForItem:[self itemAtIndexPath:indexPath]];
    switch (self.kind) {
    case MGPAListKindVisited:
        return indexPath.row < (NSInteger)self.shownVisits.count ? self.shownVisits[indexPath.row].user : nil;
    case MGPAListKindProfileUpdate:
        return indexPath.row < (NSInteger)self.shownUpdates.count ? self.shownUpdates[indexPath.row].current : nil;
    default:
        return indexPath.row < (NSInteger)self.shownUsers.count ? self.shownUsers[indexPath.row] : nil;
    }
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.grouped ? self.shownSections.count : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.grouped) {
        return section < (NSInteger)self.shownSections.count ? (NSInteger)self.shownSections[section].items.count : 0;
    }
    switch (self.kind) {
    case MGPAListKindVisited:
        return self.shownVisits.count;
    case MGPAListKindProfileUpdate:
        return self.shownUpdates.count;
    default:
        return self.shownUsers.count;
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    // Always label the groups — the same user can appear in both Latest and Previous.
    return (self.grouped && section < (NSInteger)self.shownSections.count) ? 34.0 : 0.0;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (!self.grouped || section >= (NSInteger)self.shownSections.count)
        return nil;
    MGPAListSection *s = self.shownSections[section];

    UIView *container = [UIView new];
    container.backgroundColor = [UIColor clearColor];

    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote weight:UIFontWeightSemibold] to:label];
    label.textColor = [MGUtils MGColor_InstagramSecondaryText];
    label.text = [NSString stringWithFormat:@"%@  ·  %lu", s.title, (unsigned long)s.items.count];
    [container addSubview:label];

    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:container.leadingAnchor
                                            constant:16.0],
        [label.bottomAnchor constraintEqualToAnchor:container.bottomAnchor
                                           constant:-6.0],
    ]];
    return container;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGPAUserCell *cell = [tableView dequeueReusableCellWithIdentifier:@"u" forIndexPath:indexPath];

    MGProfileAnalyzerUser *user = [self userAtIndexPath:indexPath];
    cell.boundPK = user.pk;
    cell.usernameLabel.text = user.username.length ? [@"@" stringByAppendingString:user.username] : MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
    cell.verifiedBadge.hidden = !user.isVerified;

    if (self.kind == MGPAListKindVisited && indexPath.row < (NSInteger)self.shownVisits.count) {
        MGProfileAnalyzerVisit *v = self.shownVisits[indexPath.row];
        NSString *count = v.visitCount > 1 ? [NSString stringWithFormat:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_VALUE_VISITS_FORMAT"), (long)v.visitCount] : @"";
        // The localized count carries its own leading bullet with inconsistent
        // spacing across locales (and none before it), so strip it here and
        // rejoin with a single " • " separator.
        NSString *trimmedCount = [count stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([trimmedCount hasPrefix:@"•"] || [trimmedCount hasPrefix:@"·"]) {
            trimmedCount = [[trimmedCount substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        }
        NSString *dateString = MGPARelativeDate(v.lastSeen);
        cell.subtitleLabel.text = trimmedCount.length ? [NSString stringWithFormat:@"%@ • %@", dateString, trimmedCount] : dateString;
    } else if (self.kind == MGPAListKindProfileUpdate) {
        MGProfileAnalyzerProfileChange *ch = [self updateAtIndexPath:indexPath];
        cell.subtitleLabel.text = ch ? [self changeSummaryForUpdate:ch] : @"";
    } else {
        cell.subtitleLabel.text = user.fullName.length ? user.fullName : @"";
    }
    [cell setSubtitleShown:cell.subtitleLabel.text.length > 0];

    BOOL wantsButton = (self.kind == MGPAListKindFollow || self.kind == MGPAListKindUnfollow);
    [cell setActionButtonVisible:wantsButton];
    if (wantsButton) {
        // Until the batched lookup lands, assume the relationship the list itself
        // implies: an unfollow list is people you follow.
        MGFollowButtonState state = (self.kind == MGPAListKindUnfollow) ? MGFollowButtonStateFollowing
                                                                         : MGFollowButtonStateNotFollowing;
        NSNumber *cached = [MGPAFollowCache stateForPK:user.pk];
        if (cached)
            state = (MGFollowButtonState)cached.integerValue;
        [self styleButton:cell.actionButton state:state];
        __weak typeof(self) weakSelf = self;
        cell.onActionTap = ^(MGPAUserCell *c) {
            [weakSelf toggleFollowForCell:c];
        };
    }

    [cell.avatarView configureWithPK:user.pk urlString:user.profilePicURL];
    return cell;
}

- (NSString *)changeSummaryForUpdate:(MGProfileAnalyzerProfileChange *)ch {
    NSMutableArray *parts = [NSMutableArray array];
    if (ch.usernameChanged)
        [parts addObject:[NSString stringWithFormat:@"@%@ → @%@", ch.previous.username ?: @"", ch.current.username ?: @""]];
    if (ch.fullNameChanged)
        [parts addObject:[NSString stringWithFormat:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_NAME_VALUE_VALUE_FORMAT"), ch.previous.fullName ?: @"—", ch.current.fullName ?: @"—"]];
    if (ch.profilePicChanged)
        [parts addObject:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_CHANGED_PROFILE_PICTURE_TEXT")];
    return [parts componentsJoinedByString:@"  •  "];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGProfileAnalyzerUser *user = [self userAtIndexPath:indexPath];
    // Pass the pk we already hold: a username-only open has to resolve it over
    // the network first, and nothing appears on screen until that lands.
    if (user.pk.length || user.username.length)
        [MGUtils openInstagramProfileForUser:nil pk:user.pk username:user.username fromViewController:self];
}

#pragma mark - Live follow-state resolution (batched)

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.kind != MGPAListKindFollow && self.kind != MGPAListKindUnfollow)
        return;
    MGProfileAnalyzerUser *user = [self userAtIndexPath:indexPath];
    NSString *pk = user.pk;
    if (!pk.length)
        return;
    if ([MGPAFollowCache stateForPK:pk])
        return;
    if ([self.requestedFollowPKs containsObject:pk])
        return;
    [self.requestedFollowPKs addObject:pk];
    [self.pendingFollowPKs addObject:pk];
    [self scheduleFollowBatchFlush];
}

- (void)scheduleFollowBatchFlush {
    if (self.followFlushScheduled)
        return;
    self.followFlushScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        weakSelf.followFlushScheduled = NO;
        [weakSelf flushFollowBatch];
    });
}

- (void)flushFollowBatch {
    if (!self.pendingFollowPKs.count)
        return;
    NSArray *batch = [self.pendingFollowPKs.allObjects subarrayWithRange:NSMakeRange(0, MIN(kMGPABatchCap, self.pendingFollowPKs.count))];
    [self.pendingFollowPKs minusSet:[NSSet setWithArray:batch]];

    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI fetchFriendshipStatusesForPKs:batch
                                        completion:^(NSDictionary *statuses, NSError *error) {
                                            if (!error && statuses.count) {
                                                for (NSString *pk in statuses) {
                                                    id s = statuses[pk];
                                                    if ([s isKindOfClass:[NSDictionary class]])
                                                        [MGPAFollowCache setState:[MGFollowButton stateForFriendshipStatus:s] forPK:pk];
                                                }
                                                [weakSelf refreshVisibleFollowButtons];
                                            }
                                            if (weakSelf.pendingFollowPKs.count)
                                                [weakSelf scheduleFollowBatchFlush];
                                        }];
}

- (void)refreshVisibleFollowButtons {
    for (NSIndexPath *ip in self.tableView.indexPathsForVisibleRows) {
        MGPAUserCell *cell = (MGPAUserCell *)[self.tableView cellForRowAtIndexPath:ip];
        if (![cell isKindOfClass:[MGPAUserCell class]])
            continue;
        NSNumber *cached = [MGPAFollowCache stateForPK:cell.boundPK];
        if (cached && !cell.actionButton.hidden)
            [self styleButton:cell.actionButton state:(MGFollowButtonState)cached.integerValue];
    }
}

#pragma mark - Swipe to delete (visited list, and change lists with an owner)

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    void (^removal)(void) = nil;
    __weak typeof(self) weakSelf = self;

    if (self.kind == MGPAListKindVisited) {
        if (indexPath.row >= (NSInteger)self.shownVisits.count)
            return nil;
        MGProfileAnalyzerVisit *visit = self.shownVisits[indexPath.row];
        removal = ^{
            [weakSelf removeVisit:visit];
        };
    } else if (self.onRemoveEntry) {
        id item = [self entryAtIndexPath:indexPath];
        if (!item)
            return nil;
        removal = ^{
            [weakSelf removeEntry:item];
        };
    }

    if (!removal)
        return nil;

    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                      title:nil
                                                                    handler:^(UIContextualAction *action, UIView *sourceView, void (^done)(BOOL)) {
                                                                        removal();
                                                                        done(YES);
                                                                    }];
    del.image = [MGAssetUtils menuIconNamed:@"trash"];
    del.backgroundColor = [MGUtils MGColor_InstagramDestructive];
    del.accessibilityLabel = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_REMOVE_TEXT");
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}

- (void)removeVisit:(MGProfileAnalyzerVisit *)visit {
    NSMutableArray *all = [self.allVisits mutableCopy];
    [all removeObject:visit];
    self.allVisits = all;
    if (self.onRemoveVisit)
        self.onRemoveVisit(visit);
    [self applyFilterAndSort];
}

// The row's underlying item, whichever list shape we are in. Grouped lists keep it in a
// section; flat ones in the per-kind array.
- (id)entryAtIndexPath:(NSIndexPath *)indexPath {
    if (self.grouped)
        return [self itemAtIndexPath:indexPath];
    if (self.kind == MGPAListKindProfileUpdate)
        return indexPath.row < (NSInteger)self.shownUpdates.count ? self.shownUpdates[indexPath.row] : nil;
    return indexPath.row < (NSInteger)self.shownUsers.count ? self.shownUsers[indexPath.row] : nil;
}

// Drop the item locally, then let the owner persist it. Removal is by pointer identity
// (`indexOfObjectIdenticalTo:`) rather than equality: neither model class implements
// -isEqual:, and two entries for the same account are legitimately distinct rows.
- (void)removeEntry:(id)item {
    if (!item)
        return;

    if (self.grouped) {
        NSMutableArray<MGPAListSection *> *sections = [NSMutableArray array];
        for (MGPAListSection *base in self.baseSections) {
            NSUInteger idx = [base.items indexOfObjectIdenticalTo:item];
            if (idx == NSNotFound) {
                [sections addObject:base];
                continue;
            }
            NSMutableArray *items = [base.items mutableCopy];
            [items removeObjectAtIndex:idx];
            if (!items.count)
                continue; // an emptied group loses its header too
            MGPAListSection *s = [MGPAListSection new];
            s.title = base.title;
            s.items = items;
            [sections addObject:s];
        }
        self.baseSections = sections;
    } else if (self.kind == MGPAListKindProfileUpdate) {
        NSMutableArray *all = [self.allUpdates mutableCopy];
        NSUInteger idx = [all indexOfObjectIdenticalTo:item];
        if (idx != NSNotFound)
            [all removeObjectAtIndex:idx];
        self.allUpdates = all;
    } else {
        NSMutableArray *all = [self.allUsers mutableCopy];
        NSUInteger idx = [all indexOfObjectIdenticalTo:item];
        if (idx != NSNotFound)
            [all removeObjectAtIndex:idx];
        self.allUsers = all;
    }

    if (self.onRemoveEntry)
        self.onRemoveEntry(item);
    [self applyFilterAndSort];
}

#pragma mark - Follow / unfollow

- (void)styleButton:(UIControl *)button state:(MGFollowButtonState)state {
    [MGFollowButton applyState:state toButton:button];
}

- (void)toggleFollowForCell:(MGPAUserCell *)cell {
    NSString *pk = cell.boundPK;
    if (!pk.length)
        return;

    NSNumber *cached = [MGPAFollowCache stateForPK:pk];
    MGFollowButtonState currentState = cached ? (MGFollowButtonState)cached.integerValue
                                               : (self.kind == MGPAListKindUnfollow ? MGFollowButtonStateFollowing
                                                                                     : MGFollowButtonStateNotFollowing);
    BOOL unfollowing = [MGFollowButton tapUnfollowsFromState:currentState];

    [MGFollowButton setLoading:YES forButton:cell.actionButton];

    void (^finish)(MGFollowButtonState) = ^(MGFollowButtonState newState) {
        [MGPAFollowCache setState:newState forPK:pk];
        // The cell may have been recycled onto another user mid-request; its new
        // row is already configured, so leave the control to it.
        if (![cell.boundPK isEqualToString:pk])
            return;
        [MGFollowButton setLoading:NO forButton:cell.actionButton];
        [self styleButton:cell.actionButton state:newState];
    };

    // Following a private account yields a pending request rather than a follow,
    // so prefer the status Instagram reports back over the one we asked for.
    MGAPICompletion done = ^(NSDictionary *resp, NSError *error) {
        if (error) {
            finish(currentState);
            return;
        }
        NSDictionary *reported = resp[@"friendship_status"];
        if ([reported isKindOfClass:[NSDictionary class]]) {
            finish([MGFollowButton stateForFriendshipStatus:reported]);
            return;
        }
        finish(unfollowing ? MGFollowButtonStateNotFollowing : MGFollowButtonStateFollowing);
    };

    if (unfollowing)
        [MGInstagramAPI unfollowUserPK:pk completion:done];
    else
        [MGInstagramAPI followUserPK:pk completion:done];
}

@end
