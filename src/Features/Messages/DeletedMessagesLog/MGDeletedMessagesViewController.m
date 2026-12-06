#import "MGStrings.h"
#import "MGDeletedMessagesViewController.h"

#import "../../../AssetUtils.h"
#import "../../../Shared/Avatars/MGAvatarCache.h"
#import "../../../Shared/UI/MGIGAlertPresenter.h"
#import "../../../Shared/UI/MGMediaChrome.h"
#import "../../../Utils.h"
#import "MGDeletedMessagesChipBar.h"
#import "MGDeletedMessagesDate.h"
#import "MGDeletedMessagesFilter.h"
#import "MGDeletedMessagesSenderCell.h"
#import "MGDeletedMessagesStorage.h"
#import "MGDeletedMessagesStorageViewController.h"
#import "MGDeletedMessagesUserDetailViewController.h"

#import <objc/runtime.h>
#import "../../../Shared/UI/MGNotificationCenter.h"
#import "../../../Shared/UI/MGFont.h"

static NSString *MGDMCurrentUserPK(void) {
    @try {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            id session = nil;
            @try {
                session = [window valueForKey:@"userSession"];
            } @catch (__unused id e) {
            }
            id user = nil;
            @try {
                user = [session valueForKey:@"user"];
            } @catch (__unused id e) {
            }
            for (NSString *key in @[ @"pk", @"instagramUserID", @"instagramUserId", @"userID", @"userId" ]) {
                id value = nil;
                @try {
                    value = [user valueForKey:key];
                } @catch (__unused id e) {
                }
                if ([value isKindOfClass:NSString.class] && [value length])
                    return value;
                if ([value isKindOfClass:NSNumber.class])
                    return [value stringValue];
            }
        }
    } @catch (__unused id e) {
    }
    NSArray<NSString *> *owners = [MGDeletedMessagesStorage allOwnerPKs];
    return owners.firstObject ?: @"anon";
}

@interface MGDeletedMessagesViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, MGDeletedMessagesChipBarDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) MGDeletedMessagesChipBar *chipBar;
@property (nonatomic, strong) NSLayoutConstraint *chipBarHeight;
@property (nonatomic, strong) UIView *emptyStateView;
@property (nonatomic, strong) UIImageView *emptyStateIcon;
@property (nonatomic, strong) UILabel *emptyStateTitle;
@property (nonatomic, strong) UILabel *emptyStateSubtitle;
@property (nonatomic, strong) MGDeletedMessagesFilter *filter;
@property (nonatomic, copy) NSString *ownerPK;
@property (nonatomic, copy) NSArray<MGDeletedMessageGroup *> *groups;
@property (nonatomic, copy) NSArray<MGDeletedMessageGroup *> *visibleGroups;
@end

@implementation MGDeletedMessagesViewController

// Chip filter columns. Multi-select; an empty selection means "show all", so
// there's no dedicated "All" chip. Index maps to an explicit kind so chip order
// is decoupled from the enum's numeric values.
static NSArray<NSString *> *MGDMChipTitles(void) {
    return @[ MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_TEXT"), MGL(@"COMMON_MEDIA_TYPE_PHOTO"), MGL(@"COMMON_MEDIA_TYPE_VIDEO"), MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_VOICE_TEXT"), MGL(@"COMMON_MEDIA_TYPE_GIF"), MGL(@"COMMON_MEDIA_TYPE_STICKER"), MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_SHARES_TEXT"), MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_LINK_TEXT"), MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_REACTION_ACTION") ];
}
static NSArray<NSString *> *MGDMChipSymbols(void) {
    return @[ @"message", @"photo", @"video", @"voice", @"gif", @"sticker", @"shares", @"link", @"reactions" ];
}
// Filled variants used when a chip is selected.
static NSArray<NSString *> *MGDMChipSelectedSymbols(void) {
    return @[ @"message", @"photo_filled", @"video_filled", @"voice_filled", @"gif_filled", @"sticker_filled", @"shares_filled", @"link", @"reactions" ];
}
static MGDeletedMessageKind MGDMChipKindForIndex(NSInteger index) {
    switch (index) {
    case 0:
        return MGDeletedMessageKindText;
    case 1:
        return MGDeletedMessageKindPhoto;
    case 2:
        return MGDeletedMessageKindVideo;
    case 3:
        return MGDeletedMessageKindVoice;
    case 4:
        return MGDeletedMessageKindGif;
    case 5:
        return MGDeletedMessageKindSticker;
    case 6:
        return MGDeletedMessageKindShare;
    case 7:
        return MGDeletedMessageKindLink;
    case 8:
        return MGDeletedMessageKindReaction;
    default:
        return MGDeletedMessageKindUnknown;
    }
}

+ (void)presentFromViewController:(UIViewController *)presenter {
    UIViewController *root = presenter ?: UIApplication.sharedApplication.keyWindow.rootViewController;
    while (root.presentedViewController)
        root = root.presentedViewController;
    UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:[MGDeletedMessagesViewController new]];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [root presentViewController:nav animated:YES completion:nil];
}

+ (void)presentForThreadId:(NSString *)threadId
                  senderPK:(NSString *)senderPK
                senderName:(NSString *)senderName
        fromViewController:(UIViewController *)presenter {
    UIViewController *root = presenter ?: UIApplication.sharedApplication.keyWindow.rootViewController;
    while (root.presentedViewController)
        root = root.presentedViewController;

    MGDeletedMessagesViewController *list = [MGDeletedMessagesViewController new];
    UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:list];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;

    // Prefer threadId (reliable from an open chat); fall back to senderPK.
    NSString *ownerPK = MGDMCurrentUserPK();
    MGDeletedMessageGroup *group = nil;
    if (threadId.length) {
        group = [MGDeletedMessagesStorage groupForThreadId:threadId ownerPK:ownerPK];
    }
    if (!group && senderPK.length) {
        group = [MGDeletedMessagesStorage groupForSenderPK:senderPK ownerPK:ownerPK];
    }

    UIViewController *detail = nil;
    if (group) {
        detail = [[MGDeletedMessagesUserDetailViewController alloc] initWithGroup:group ownerPK:ownerPK];
    }

    [root presentViewController:nav
                       animated:YES
                     completion:^{
                         if (detail) {
                             [list.navigationController pushViewController:detail animated:YES];
                         }
                     }];
}

- (instancetype)init {
    if ((self = [super init])) {
        _filter = [MGDeletedMessagesFilter new];
        _ownerPK = MGDMCurrentUserPK();
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"ALERT_ACTION_DELETED_MESSAGES");
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];

    UIBarButtonItem *moreItem = MGMediaChromeTopBarMenuButtonItem(@"more", [self moreMenu], MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT"));
    UIBarButtonItem *sortItem = MGMediaChromeTopBarMenuButtonItem(@"sort", [self sortMenu], MGL(@"MESSAGES_DELETED_MESSAGES_SORT_FILTER_TEXT"));
    // More button is always rightmost (last in trailing-group order), matching
    // the downloads history convention.
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ sortItem, moreItem ]);
    if (self.navigationController.viewControllers.firstObject == self) {
        MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(close)) ]);
    }

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = MGL(@"MESSAGES_DELETED_MESSAGES_SEARCH_DELETED_MESSAGES_MESSAGE");
    [self.searchController.searchBar setImage:[MGAssetUtils instagramIconNamed:@"search" pointSize:18.0]
                             forSearchBarIcon:UISearchBarIconSearch
                                        state:UIControlStateNormal];
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    self.chipBar = [[MGDeletedMessagesChipBar alloc] initWithFrame:CGRectZero];
    self.chipBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.chipBar.delegate = self;
    [self.chipBar setItems:MGDMChipTitles() symbols:MGDMChipSymbols() selectedSymbols:MGDMChipSelectedSymbols()];
    [self.view addSubview:self.chipBar];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 80.0, 0.0, 0.0);
    self.tableView.rowHeight = 72.0;
    [self.tableView registerClass:[MGDeletedMessagesSenderCell class] forCellReuseIdentifier:MGDeletedMessagesSenderCellReuseID];
    [self.view addSubview:self.tableView];

    [self setupEmptyState];

    self.chipBarHeight = [self.chipBar.heightAnchor constraintEqualToConstant:50.0];
    [NSLayoutConstraint activateConstraints:@[
        [self.chipBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.chipBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.chipBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        self.chipBarHeight,
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.topAnchor constraintEqualToAnchor:self.chipBar.bottomAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:MGDeletedMessagesDidChangeNotification object:nil];
    [self reloadData];
}

- (void)setupEmptyState {
    self.emptyStateView = [UIView new];
    self.emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyStateView.hidden = YES;
    [self.view addSubview:self.emptyStateView];

    self.emptyStateIcon = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"messages_empty" pointSize:96.0 renderingMode:UIImageRenderingModeAlwaysTemplate]];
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

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reloadData {
    self.ownerPK = MGDMCurrentUserPK();
    NSArray<MGDeletedMessageGroup *> *allGroups = [MGDeletedMessagesStorage groupedForOwnerPK:self.ownerPK];
    NSMutableArray<MGDeletedMessageGroup *> *filtered = [NSMutableArray array];
    for (MGDeletedMessageGroup *g in allGroups) {
        // Hide the owner's own 1:1 bucket (self-thread); group threads always show.
        if (!g.isGroup && [g.senderPk isEqualToString:self.ownerPK])
            continue;
        [filtered addObject:g];
    }
    self.groups = [filtered copy];
    [self applyFilter];
    [self rebuildMenus];
}

- (void)applyFilter {
    self.visibleGroups = [self.filter applyToGroups:self.groups ?: @[]];
    [self updateChipBarVisibility];
    [self updateEmptyState];
    [self.tableView reloadData];
}

// Distinct message kinds present across all unfiltered groups. Drives whether
// the kind chip bar is worth showing at all.
- (NSUInteger)distinctKindCount {
    NSMutableSet<NSNumber *> *kinds = [NSMutableSet set];
    for (MGDeletedMessageGroup *group in self.groups) {
        for (MGDeletedMessage *message in group.messages) {
            [kinds addObject:@(message.kind)];
        }
    }
    return kinds.count;
}

- (void)updateChipBarVisibility {
    // Show when there's something to filter (2+ kinds), OR when a filter is
    // currently active / hiding everything so the user can change it.
    BOOL hasActiveKindFilter = [self.filter hasKindFilter];
    BOOL show = ([self distinctKindCount] >= 2) || hasActiveKindFilter;
    BOOL hidden = !show;
    if (self.chipBar.hidden != hidden) {
        self.chipBar.hidden = hidden;
        self.chipBarHeight.constant = hidden ? 0.0 : 50.0;
    }
}

- (void)updateEmptyState {
    BOOL loggingEnabled = [MGUtils getBoolPref:@"msgs_deleted_log"];
    BOOL hasAnyData = (self.groups.count > 0);
    BOOL hasFiltersActive = ![self.filter isEmpty];
    BOOL isEmpty = (self.visibleGroups.count == 0);

    self.emptyStateView.hidden = !isEmpty;
    self.tableView.hidden = isEmpty;

    if (!isEmpty)
        return;

    if (!loggingEnabled && !hasAnyData) {
        self.emptyStateIcon.image = [MGAssetUtils instagramIconNamed:@"messages_empty" pointSize:96.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
        self.emptyStateTitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_LOGGING_OFF_TEXT");
        self.emptyStateSubtitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_TURN_LOG_DELETED_MESSAGES_SETTINGS_START_CAPTURING_UNSENT_MESSAGES_MESSAGE");
    } else if (hasAnyData && hasFiltersActive) {
        self.emptyStateTitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_NO_MATCHES_TEXT");
        self.emptyStateSubtitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_NO_DELETED_MESSAGES_MATCH_CURRENT_FILTERS_MESSAGE");
    } else {
        self.emptyStateTitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_NOTHING_HERE_YET_TEXT");
        self.emptyStateSubtitle.text = MGL(@"MESSAGES_DELETED_MESSAGES_MESSAGES_OTHER_PEOPLE_UNSEND_SHOW_UP_HERE_MESSAGE");
    }
}

- (void)rebuildMenus {
    // Menus are deferred (self-refreshing), so nothing to reassign here.
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.filter.searchText = searchController.searchBar.text;
    [self applyFilter];
}

#pragma mark - Chip Bar

- (void)chipBar:(MGDeletedMessagesChipBar *)bar didChangeSelection:(NSSet<NSNumber *> *)selectedIndices {
    [self.filter clearKinds];
    for (NSNumber *index in selectedIndices) {
        MGDeletedMessageKind kind = MGDMChipKindForIndex(index.integerValue);
        if (kind != MGDeletedMessageKindUnknown)
            [self.filter toggleKind:kind];
    }
    [self applyFilter];
}

#pragma mark - Menus

// Both top-bar menus resolve their children fresh each open (via a deferred
// element), so checkmarks / titles always reflect current state without
// reassigning the button's menu.
- (UIMenu *)sortMenu {
    __weak typeof(self) weakSelf = self;
    UIDeferredMenuElement *deferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        completion([weakSelf sortMenuElements]);
    }];
    return [UIMenu menuWithTitle:@"" children:@[ deferred ]];
}

- (NSArray<UIMenuElement *> *)sortMenuElements {
    __weak typeof(self) weakSelf = self;
    NSArray *items = @[
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_RECENT_TEXT"), @(MGDMSortRecent) ],
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_OLDEST_TEXT"), @(MGDMSortOldest) ],
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_MOST_MESSAGES_MESSAGE"), @(MGDMSortCountDesc) ]
    ];
    NSMutableArray<UIAction *> *sortActions = [NSMutableArray array];
    for (NSArray *item in items) {
        MGDMSort sort = [item[1] integerValue];
        UIAction *action = [UIAction actionWithTitle:item[0]
                                               image:nil
                                          identifier:nil
                                             handler:^(__unused UIAction *a) {
                                                 weakSelf.filter.sort = sort;
                                                 [weakSelf applyFilter];
                                             }];
        if (self.filter.sort == sort)
            action.state = UIMenuElementStateOn;
        [sortActions addObject:action];
    }
    UIMenu *sortSection = [UIMenu menuWithTitle:MGL(@"MENU_SORT") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:sortActions];

    NSMutableArray<UIAction *> *dateActions = [NSMutableArray array];
    NSArray *dateItems = @[
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_TIME_TEXT"), @(MGDMDateRangeAll) ],
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_TODAY_TEXT"), @(MGDMDateRangeToday) ],
        @[ MGL(@"MESSAGES_DELETED_FILTER_LAST_SEVEN_DAYS_TITLE"), @(MGDMDateRangeWeek) ],
        @[ MGL(@"MESSAGES_DELETED_MESSAGES_LAST_DAYS_TEXT"), @(MGDMDateRangeMonth) ]
    ];
    for (NSArray *item in dateItems) {
        MGDMDateRange range = [item[1] integerValue];
        UIAction *action = [UIAction actionWithTitle:item[0]
                                               image:nil
                                          identifier:nil
                                             handler:^(__unused UIAction *a) {
                                                 weakSelf.filter.dateRange = range;
                                                 [weakSelf applyFilter];
                                             }];
        if (self.filter.dateRange == range)
            action.state = UIMenuElementStateOn;
        [dateActions addObject:action];
    }
    UIMenu *dateSection = [UIMenu menuWithTitle:MGL(@"MENU_DATE_RANGE") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:dateActions];

    return @[ sortSection, dateSection ];
}

- (UIMenu *)moreMenu {
    __weak typeof(self) weakSelf = self;
    UIDeferredMenuElement *deferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        completion([weakSelf moreMenuElements]);
    }];
    return [UIMenu menuWithTitle:@"" children:@[ deferred ]];
}

- (NSArray<UIMenuElement *> *)moreMenuElements {
    __weak typeof(self) weakSelf = self;

    UIAction *storageAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_STORAGE")
                                                  image:[MGAssetUtils menuIconNamed:@"info"]
                                             identifier:nil
                                                handler:^(__unused UIAction *a) {
                                                    [weakSelf.navigationController pushViewController:[MGDeletedMessagesStorageViewController new] animated:YES];
                                                }];

    UIAction *refreshAvatarsAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_REFRESH_PROFILE_PICTURES")
                                                         image:[MGAssetUtils menuIconNamed:@"user_circle"]
                                                    identifier:nil
                                                       handler:^(__unused UIAction *a) {
                                                           [[MGAvatarCache shared] purge];
                                                           [weakSelf.tableView reloadData];
                                                       }];

    UIAction *clearFiltersAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_FILTERS")
                                                       image:[MGAssetUtils menuIconNamed:@"filter"]
                                                  identifier:nil
                                                     handler:^(__unused UIAction *a) {
                                                         weakSelf.filter = [MGDeletedMessagesFilter new];
                                                         weakSelf.searchController.searchBar.text = nil;
                                                         [weakSelf.chipBar clearSelection];
                                                         [weakSelf applyFilter];
                                                     }];

    UIAction *clearAllAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_ALL_MESSAGES")
                                                   image:[MGAssetUtils menuIconNamed:@"trash"]
                                              identifier:nil
                                                 handler:^(__unused UIAction *a) {
                                                     [weakSelf confirmClearAll];
                                                 }];
    /// TODO: investigate whether native UIMenu destructive tint can be customized. UIMenuElement exposes no supported color API.
    clearAllAction.attributes = UIMenuElementAttributesDestructive;

    UIMenu *destructiveSection = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ clearAllAction ]];

    return @[ storageAction, refreshAvatarsAction, clearFiltersAction, destructiveSection ];
}

- (void)confirmClearAll {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_DELETED_MESSAGES_CLEAR_DELETED_MESSAGES_MESSAGE")
                                                message:MGL(@"MESSAGES_DELETED_MESSAGES_REMOVES_LOG_CAPTURED_MEDIA_CURRENT_ACCOUNT_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [MGDeletedMessagesStorage resetForOwnerPK:self.ownerPK];
                                                                                  MGNotify(kMGNotificationDeletedMessagesClear, MGL(@"MESSAGES_DELETED_MESSAGES_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (void)confirmDeleteGroup:(MGDeletedMessageGroup *)group {
    BOOL isGroup = group.isGroup;
    if (isGroup ? !group.threadId.length : !group.senderPk.length)
        return;
    NSString *who = isGroup ? group.displayName
                            : (group.senderUsername.length ? [@"@" stringByAppendingString:group.senderUsername] : MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_THIS_SENDER_LABEL"));
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:isGroup ? MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_DELETE_GROUP_LOG_CONFIRMATION_MESSAGE") : MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_DELETE_SENDER_LOG_CONFIRMATION_MESSAGE")
                                                message:[NSString stringWithFormat:MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_REMOVES_LOGGED_MESSAGES_VALUE_MESSAGE"), who]
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DELETE")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  if (isGroup)
                                                                                      [MGDeletedMessagesStorage deleteMessagesForThreadId:group.threadId ownerPK:self.ownerPK];
                                                                                  else
                                                                                      [MGDeletedMessagesStorage deleteMessagesForSenderPK:group.senderPk ownerPK:self.ownerPK];
                                                                                  MGNotify(kMGNotificationDeletedMessagesClear, MGL(@"MESSAGES_DELETED_MESSAGES_LOG_DELETED_TOAST"), who, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleGroups.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGDeletedMessagesSenderCell *cell = [tableView dequeueReusableCellWithIdentifier:MGDeletedMessagesSenderCellReuseID forIndexPath:indexPath];
    [cell configureWithGroup:self.visibleGroups[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGDeletedMessageGroup *group = self.visibleGroups[indexPath.row];
    [self.navigationController pushViewController:[[MGDeletedMessagesUserDetailViewController alloc] initWithGroup:group ownerPK:self.ownerPK] animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGDeletedMessageGroup *group = self.visibleGroups[indexPath.row];
    UIContextualAction *pinAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                            title:nil
                                                                          handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
                                                                              [MGDeletedMessagesStorage setSenderPinned:!group.isPinned senderPK:group.flagKey ownerPK:self.ownerPK];
                                                                              completionHandler(YES);
                                                                          }];
    pinAction.image = [MGAssetUtils menuIconNamed:(group.isPinned ? @"pin_filled" : @"pin")];
    pinAction.backgroundColor = [MGUtils MGColor_InstagramBlue];
    pinAction.accessibilityLabel = group.isPinned ? MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_UNPIN_TEXT") : MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_PIN_TEXT");
    UIContextualAction *blockAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                              title:nil
                                                                            handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
                                                                                [MGDeletedMessagesStorage setSenderBlocked:!group.isBlocked senderPK:group.flagKey ownerPK:self.ownerPK];
                                                                                completionHandler(YES);
                                                                            }];
    blockAction.image = [MGAssetUtils menuIconNamed:(group.isBlocked ? @"circle" : @"circle_off")];
    blockAction.backgroundColor = [MGUtils MGColor_InstagramSecondaryText];
    blockAction.accessibilityLabel = group.isBlocked ? MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_UNBLOCK_TEXT") : MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_BLOCK_TEXT");
    UIContextualAction *deleteAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                               title:nil
                                                                             handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completionHandler)(BOOL)) {
                                                                                 [self confirmDeleteGroup:group];
                                                                                 completionHandler(NO);
                                                                             }];
    deleteAction.image = [MGAssetUtils menuIconNamed:@"trash"];
    deleteAction.backgroundColor = [MGUtils MGColor_InstagramDestructive];
    deleteAction.accessibilityLabel = MGL(@"ALERT_ACTION_DELETE");
    return [UISwipeActionsConfiguration configurationWithActions:@[ deleteAction, blockAction, pinAction ]];
}

@end
