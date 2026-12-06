#import "MGStrings.h"
#import "MGDownloadsHistoryViewController.h"

#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../MediaPreview/MGFullScreenMediaPlayer.h"
#import "../MediaPreview/MGMediaItem.h"
#import "../UI/MGChipBar.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "MGDownloadService.h"
#import "MGDownloadHelpers.h"
#import "MGDownloadTypes.h"
#import "MGDownloadsSettingsViewController.h"
#import <AVFoundation/AVFoundation.h>
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGFont.h"
#import "../../Settings/MGNewBadges.h"

#pragma mark - Helpers

static NSString *MGDownloadHistoryDisplayUsername(NSString *username) {
    NSString *trimmed = [username stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 30)
        return nil;
    NSString *lower = trimmed.lowercaseString;
    NSSet<NSString *> *blocked = [NSSet setWithArray:@[
        @"more", @"options", @"menu", @"close", @"done", @"cancel", @"all",
        @"active", @"queued", @"failed", @"completed", @"clipboard", @"download",
        @"save", @"share", @"copy", @"gallery", @"photos", @"instants"
    ]];
    if ([blocked containsObject:lower])
        return nil;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"] invertedSet];
    return [trimmed rangeOfCharacterFromSet:invalid].location == NSNotFound ? trimmed : nil;
}

static NSString *MGDownloadHistoryDateString(NSTimeInterval timestamp) {
    if (timestamp <= 0)
        return @"";
    return [MGUtils mg_formattedDateTime:[NSDate dateWithTimeIntervalSince1970:timestamp]
                              includingYear:NO] ?: @"";
}

#pragma mark - Row model

typedef NS_ENUM(NSUInteger, MGDownloadsHistoryRowKind) {
    MGDownloadsHistoryRowKindJob,
    MGDownloadsHistoryRowKindChild,
};

@interface MGDownloadsHistoryRow : NSObject
@property (nonatomic, assign) MGDownloadsHistoryRowKind kind;
@property (nonatomic, strong) MGDownloadJob *job;
@property (nonatomic, strong, nullable) MGDownloadItem *item;
@property (nonatomic, assign) BOOL expanded;
@end
@implementation MGDownloadsHistoryRow
@end

#pragma mark - Cell

@interface MGDownloadHistoryCell : UITableViewCell
@property (nonatomic, strong) UIImageView *thumbnailView;
@property (nonatomic, strong) UIImageView *statusBadge;
@property (nonatomic, strong) UIImageView *rowTypeIcon;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIView *highlightOverlay;
@property (nonatomic, strong) UIView *separatorLine;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *technicalLabel;
@property (nonatomic, strong) UIView *pillBackground;
@property (nonatomic, strong) UILabel *pillLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UIImageView *compactStatusIcon;
@property (nonatomic, strong) UILabel *compactLabel;
@property (nonatomic, strong) NSLayoutConstraint *thumbLeading;
@property (nonatomic, strong) NSLayoutConstraint *rowTypeIconWidth;
@property (nonatomic, strong) NSLayoutConstraint *separatorLeading;
@property (nonatomic, copy, nullable) NSString *representedID;
@end

@implementation MGDownloadHistoryCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [MGUtils MGColor_InstagramBackground];
        self.contentView.backgroundColor = [MGUtils MGColor_InstagramBackground];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        // Highlight overlay (manual — avoids separator jump that UIKit selection causes)
        _highlightOverlay = [UIView new];
        _highlightOverlay.translatesAutoresizingMaskIntoConstraints = NO;
        _highlightOverlay.backgroundColor = [MGUtils MGColor_ListRowPressedOverlay];
        _highlightOverlay.hidden = YES;
        [self.contentView addSubview:_highlightOverlay];
        [NSLayoutConstraint activateConstraints:@[
            [_highlightOverlay.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
            [_highlightOverlay.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],
            [_highlightOverlay.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
            [_highlightOverlay.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
        ]];

        // Custom separator line (avoids the jump issue with system separators)
        _separatorLine = [UIView new];
        _separatorLine.translatesAutoresizingMaskIntoConstraints = NO;
        _separatorLine.backgroundColor = [MGUtils MGColor_InstagramSeparator];
        [self.contentView addSubview:_separatorLine];
        _separatorLeading = [_separatorLine.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:80];
        [NSLayoutConstraint activateConstraints:@[
            _separatorLeading,
            [_separatorLine.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
            [_separatorLine.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],
            [_separatorLine.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
        ]];

        // Thumbnail 52x52, rounded
        _thumbnailView = [UIImageView new];
        _thumbnailView.translatesAutoresizingMaskIntoConstraints = NO;
        _thumbnailView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbnailView.clipsToBounds = YES;
        _thumbnailView.layer.cornerRadius = 6;
        _thumbnailView.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
        [self.contentView addSubview:_thumbnailView];

        // Status badge (bottom-right of thumbnail)
        _statusBadge = [UIImageView new];
        _statusBadge.translatesAutoresizingMaskIntoConstraints = NO;
        _statusBadge.contentMode = UIViewContentModeScaleAspectFit;
        _statusBadge.hidden = YES;
        [self.contentView addSubview:_statusBadge];

        // Title
        _titleLabel = [UILabel new];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleCallout weight:UIFontWeightSemibold] to:_titleLabel];
        _titleLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
        _titleLabel.numberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLabel];

        // Media type icon (14x14 in the technical row)
        _rowTypeIcon = [UIImageView new];
        _rowTypeIcon.translatesAutoresizingMaskIntoConstraints = NO;
        _rowTypeIcon.contentMode = UIViewContentModeScaleAspectFit;
        _rowTypeIcon.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        [self.contentView addSubview:_rowTypeIcon];

        // Technical label
        _technicalLabel = [UILabel new];
        _technicalLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleCaption1] to:_technicalLabel];
        _technicalLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
        _technicalLabel.numberOfLines = 1;
        _technicalLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_technicalLabel];

        // Pill
        _pillBackground = [UIView new];
        _pillBackground.translatesAutoresizingMaskIntoConstraints = NO;
        _pillBackground.backgroundColor = [MGUtils MGColor_InstagramTertiaryBackground];
        _pillBackground.layer.cornerRadius = 5;
        _pillBackground.clipsToBounds = YES;
        [self.contentView addSubview:_pillBackground];

        _pillLabel = [UILabel new];
        _pillLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleBadge weight:UIFontWeightSemibold] to:_pillLabel];
        _pillLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
        _pillLabel.numberOfLines = 1;
        [_pillBackground addSubview:_pillLabel];

        // Date label
        _dateLabel = [UILabel new];
        _dateLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleCaption2] to:_dateLabel];
        _dateLabel.textColor = [MGUtils MGColor_InstagramTertiaryText];
        _dateLabel.numberOfLines = 1;
        _dateLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_dateLabel];

        _thumbLeading = [_thumbnailView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16];
        _rowTypeIconWidth = [_rowTypeIcon.widthAnchor constraintEqualToConstant:14];

        [NSLayoutConstraint activateConstraints:@[
            _thumbLeading,
            [_thumbnailView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_thumbnailView.widthAnchor constraintEqualToConstant:52],
            [_thumbnailView.heightAnchor constraintEqualToConstant:52],

            [_statusBadge.trailingAnchor constraintEqualToAnchor:_thumbnailView.trailingAnchor
                                                        constant:3],
            [_statusBadge.bottomAnchor constraintEqualToAnchor:_thumbnailView.bottomAnchor
                                                      constant:3],
            [_statusBadge.widthAnchor constraintEqualToConstant:16],
            [_statusBadge.heightAnchor constraintEqualToConstant:16],

            [_titleLabel.leadingAnchor constraintEqualToAnchor:_thumbnailView.trailingAnchor
                                                      constant:12],
            [_titleLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:9.0],
            [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor
                                                                 constant:-16],

            [_rowTypeIcon.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
            [_rowTypeIcon.centerYAnchor constraintEqualToAnchor:_technicalLabel.centerYAnchor],
            _rowTypeIconWidth,
            [_rowTypeIcon.heightAnchor constraintEqualToConstant:14],

            [_technicalLabel.leadingAnchor constraintEqualToAnchor:_rowTypeIcon.trailingAnchor
                                                          constant:4],
            [_technicalLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor
                                                      constant:3],
            [_technicalLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor
                                                                     constant:-16],
            [_technicalLabel.heightAnchor constraintGreaterThanOrEqualToConstant:14],

            [_pillBackground.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
            [_pillBackground.topAnchor constraintEqualToAnchor:_technicalLabel.bottomAnchor
                                                      constant:4],
            [_pillLabel.leadingAnchor constraintEqualToAnchor:_pillBackground.leadingAnchor
                                                     constant:8],
            [_pillLabel.trailingAnchor constraintEqualToAnchor:_pillBackground.trailingAnchor
                                                      constant:-8],
            [_pillLabel.topAnchor constraintEqualToAnchor:_pillBackground.topAnchor
                                                 constant:3],
            [_pillLabel.bottomAnchor constraintEqualToAnchor:_pillBackground.bottomAnchor
                                                    constant:-3],

            [_dateLabel.leadingAnchor constraintEqualToAnchor:_pillBackground.trailingAnchor
                                                     constant:8],
            [_dateLabel.centerYAnchor constraintEqualToAnchor:_pillBackground.centerYAnchor],
            [_dateLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor
                                                                constant:-36],
        ]];

        // Chevron (custom, not accessoryView — avoids selection color bleed)
        _chevronView = [UIImageView new];
        _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
        _chevronView.contentMode = UIViewContentModeScaleAspectFit;
        _chevronView.tintColor = [MGUtils MGColor_InstagramTertiaryText];
        _chevronView.hidden = YES;
        [self.contentView addSubview:_chevronView];
        [NSLayoutConstraint activateConstraints:@[
            [_chevronView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor
                                                        constant:-16],
            [_chevronView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_chevronView.widthAnchor constraintEqualToConstant:12],
            [_chevronView.heightAnchor constraintEqualToConstant:12],
        ]];

        // Compact child layout: a small status icon + single metadata line, both
        // vertically centered. Independent of the parent layout (which anchors the
        // title to the thumbnail top and breaks at short row heights).
        _compactStatusIcon = [UIImageView new];
        _compactStatusIcon.translatesAutoresizingMaskIntoConstraints = NO;
        _compactStatusIcon.contentMode = UIViewContentModeScaleAspectFit;
        _compactStatusIcon.hidden = YES;
        [self.contentView addSubview:_compactStatusIcon];

        _compactLabel = [UILabel new];
        _compactLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote] to:_compactLabel];
        _compactLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
        _compactLabel.numberOfLines = 1;
        _compactLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _compactLabel.hidden = YES;
        [self.contentView addSubview:_compactLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_compactStatusIcon.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor
                                                             constant:40],
            [_compactStatusIcon.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_compactStatusIcon.widthAnchor constraintEqualToConstant:16],
            [_compactStatusIcon.heightAnchor constraintEqualToConstant:16],

            [_compactLabel.leadingAnchor constraintEqualToAnchor:_compactStatusIcon.trailingAnchor
                                                        constant:10],
            [_compactLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_compactLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor
                                                                   constant:-16],
        ]];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    if (animated) {
        [UIView animateWithDuration:highlighted ? 0.05 : 0.3
                         animations:^{
                             self.highlightOverlay.hidden = !highlighted;
                         }];
    } else {
        self.highlightOverlay.hidden = !highlighted;
    }
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.highlightOverlay.hidden = YES;
    self.thumbnailView.image = nil;
    self.thumbnailView.tintColor = nil;
    self.thumbnailView.contentMode = UIViewContentModeScaleAspectFill;
    self.thumbnailView.hidden = NO;
    self.thumbnailView.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    self.thumbnailView.layer.cornerRadius = 6;
    self.statusBadge.image = nil;
    self.statusBadge.hidden = YES;
    self.rowTypeIcon.image = nil;
    self.rowTypeIcon.hidden = NO;
    self.rowTypeIconWidth.constant = 14;
    self.titleLabel.text = nil;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleCallout weight:UIFontWeightSemibold] to:self.titleLabel];
    self.titleLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
    self.technicalLabel.text = nil;
    self.pillLabel.text = nil;
    self.pillBackground.hidden = NO;
    self.dateLabel.text = nil;
    self.dateLabel.hidden = NO;
    self.thumbLeading.constant = 16;
    self.chevronView.hidden = YES;
    self.chevronView.transform = CGAffineTransformIdentity;
    self.compactStatusIcon.hidden = YES;
    self.compactStatusIcon.image = nil;
    self.compactLabel.hidden = YES;
    self.compactLabel.text = nil;
    self.accessoryType = UITableViewCellAccessoryNone;
    self.representedID = nil;
}

@end

#pragma mark - View Controller

@interface MGDownloadsHistoryViewController () <UITableViewDelegate, UITableViewDataSource, MGChipBarDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) MGChipBar *chipBar;
@property (nonatomic, copy) NSArray<MGDownloadsHistoryRow *> *rows;
@property (nonatomic, strong) NSMutableSet<NSString *> *expandedJobIDs;
@property (nonatomic, assign) BOOL swipeInProgress;

@property (nonatomic, strong) UIView *emptyStateView;
@property (nonatomic, strong) UIImageView *emptyStateIcon;
@property (nonatomic, strong) UILabel *emptyStateTitle;
@property (nonatomic, strong) UILabel *emptyStateSubtitle;

@property (nonatomic, assign) BOOL lastHasHiddenPill;
@property (nonatomic, assign) BOOL lastHasActiveJobs;
/// Whether the settings behind the gear have NEW rows; measured once per appearance.
@property (nonatomic, assign) BOOL settingsHasNew;
@property (nonatomic, assign) BOOL lastSettingsHasNew;
@property (nonatomic, assign) BOOL hasSetInitialTopBarStates;
@end

@implementation MGDownloadsHistoryViewController

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    // Row heights follow the text size, so a text size change needs new heights.
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory])
        [self.tableView reloadData];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE");
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.expandedJobIDs = [NSMutableSet set];

    // Chrome
    [self updateTopBarItems];
    if (self.navigationController.viewControllers.firstObject == self) {
        MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(close)) ]);
    }

    // Chip bar
    self.chipBar = [[MGChipBar alloc] initWithFrame:CGRectZero];
    self.chipBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.chipBar.delegate = self;
    [self.chipBar setItems:@[ @"All", MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_ACTIVE_TEXT"), MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_QUEUED_TEXT"), MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_FAILED_TEXT"), MGL(@"MESSAGES_DELETED_MESSAGES_RECENT_TEXT") ]
                   symbols:@[ @"download", @"play", @"clock", @"error", @"circle_check" ]
           selectedSymbols:@[ @"download_filled", @"play_filled", @"clock_filled", @"error_filled", @"circle_check_filled" ]];
    self.chipBar.selectedIndex = 0;
    [self.view addSubview:self.chipBar];

    // Table
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.tableView registerClass:[MGDownloadHistoryCell class] forCellReuseIdentifier:@"cell"];
    [self.view addSubview:self.tableView];

    [self setupEmptyState];

    [NSLayoutConstraint activateConstraints:@[
        [self.chipBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.chipBar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [self.chipBar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [self.chipBar.heightAnchor constraintEqualToConstant:50],

        [self.tableView.topAnchor constraintEqualToAnchor:self.chipBar.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(serviceDidChange) name:MGDownloadServiceDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:MGAccountDidChangeNotification object:nil];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.navigationController) {
        self.navigationController.navigationBar.prefersLargeTitles = NO;
        MGApplyMediaChromeNavigationBar(self.navigationController.navigationBar);
    }
    // Catch an in-app account switch that didn't fire while this view was up.
    [[MGAccountManager shared] refreshCurrentAccount];
    self.settingsHasNew = MGNewBadgeSectionsContainNew([MGDownloadsSettingsViewController searchSections]);
    [self reload];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Reload (swipe-safe)

- (void)serviceDidChange {
    // Skip full reloads while the user is swiping a row — this prevents
    // the swipe action from snapping back during an active download.
    if (self.swipeInProgress)
        return;
    [self reload];
}

- (void)reload {
    MGDownloadHistoryFilter filter = [self currentFilter];
    NSArray<MGDownloadJob *> *jobs = [[MGDownloadService shared] jobsMatchingFilter:filter];

    // Per-account scope: when per-account settings are on, show only the current
    // account's downloads (plus legacy/unstamped jobs so existing history isn't
    // hidden). A job keeps the account that started it, regardless of switches.
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kMGPrefPerAccountSettings]) {
        NSString *pk = [MGAccountManager currentAccountPK];
        if (pk.length > 0) {
            jobs = [jobs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MGDownloadJob *job, NSDictionary *bindings) {
                             return job.ownerAccountPK.length == 0 || [job.ownerAccountPK isEqualToString:pk];
                         }]];
        }
    }

    NSMutableArray *rows = [NSMutableArray array];
    for (MGDownloadJob *job in jobs) {
        MGDownloadsHistoryRow *parent = [MGDownloadsHistoryRow new];
        parent.kind = MGDownloadsHistoryRowKindJob;
        parent.job = job;
        parent.expanded = [self.expandedJobIDs containsObject:job.jobID];
        [rows addObject:parent];
        if (job.items.count > 1 && parent.expanded) {
            for (MGDownloadItem *item in job.items) {
                MGDownloadsHistoryRow *child = [MGDownloadsHistoryRow new];
                child.kind = MGDownloadsHistoryRowKindChild;
                child.job = job;
                child.item = item;
                [rows addObject:child];
            }
        }
    }
    self.rows = rows;
    [self.tableView reloadData];
    [self updateEmptyState];
    [self updateTopBarItems];
}

- (void)updateTopBarItems {
    BOOL hasHiddenPill = [[MGDownloadService shared] hasActiveJobWithHiddenPill];

    BOOL hasActiveJobs = NO;
    for (MGDownloadJob *job in [[MGDownloadService shared] jobsMatchingFilter:MGDownloadHistoryFilterAll]) {
        if (job.state == MGDownloadStateRunning || job.state == MGDownloadStateQueued || job.state == MGDownloadStatePending) {
            hasActiveJobs = YES;
            break;
        }
    }

    if (self.hasSetInitialTopBarStates &&
        hasHiddenPill == self.lastHasHiddenPill &&
        hasActiveJobs == self.lastHasActiveJobs &&
        self.settingsHasNew == self.lastSettingsHasNew) {
        return;
    }

    self.lastHasHiddenPill = hasHiddenPill;
    self.lastHasActiveJobs = hasActiveJobs;
    self.lastSettingsHasNew = self.settingsHasNew;
    self.hasSetInitialTopBarStates = YES;

    UIMenu *menu = [self moreMenu];
    UIBarButtonItem *moreItem = MGMediaChromeTopBarMenuButtonItem(@"more", menu, MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT"));
    UIBarButtonItem *settingsItem = MGMediaChromeTopBarButtonItem(@"settings", self, @selector(pushSettings));
    if (self.settingsHasNew) {
        settingsItem.image = MGNewBadgeIconWithDot(settingsItem.image, [MGUtils MGColor_InstagramPrimaryText], self.traitCollection);
        settingsItem.accessibilityValue = MGNewBadgeAccessibilityText(MGNewBadgeStateContainsNew);
    }
    if (hasHiddenPill) {
        UIBarButtonItem *showProgressItem = MGMediaChromeTopBarButtonItem(@"play_filled", self, @selector(showProgressTapped));
        MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ showProgressItem, settingsItem, moreItem ]);
    } else {
        MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ settingsItem, moreItem ]);
    }
}

- (void)pushSettings {
    MGDownloadsSettingsViewController *vc = [MGDownloadsSettingsViewController new];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)showProgressTapped {
    [[MGDownloadService shared] reshowProgressPill];
    [self reload];
}

- (MGDownloadHistoryFilter)currentFilter {
    switch (self.chipBar.selectedIndex) {
    case 1:
        return MGDownloadHistoryFilterActive;
    case 2:
        return MGDownloadHistoryFilterQueued;
    case 3:
        return MGDownloadHistoryFilterFailed;
    case 4:
        return MGDownloadHistoryFilterRecent;
    default:
        return MGDownloadHistoryFilterAll;
    }
}

#pragma mark - Empty state

- (void)setupEmptyState {
    self.emptyStateView = [UIView new];
    self.emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyStateView.hidden = YES;
    [self.view addSubview:self.emptyStateView];

    self.emptyStateIcon = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"empty" pointSize:96 renderingMode:UIImageRenderingModeAlwaysTemplate]];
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
                                                          constant:-30],
        [self.emptyStateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor
                                                                       constant:40],
        [self.emptyStateView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor
                                                                     constant:-40],

        [self.emptyStateIcon.topAnchor constraintEqualToAnchor:self.emptyStateView.topAnchor],
        [self.emptyStateIcon.centerXAnchor constraintEqualToAnchor:self.emptyStateView.centerXAnchor],
        [self.emptyStateIcon.widthAnchor constraintEqualToConstant:96],
        [self.emptyStateIcon.heightAnchor constraintEqualToConstant:96],

        [self.emptyStateTitle.topAnchor constraintEqualToAnchor:self.emptyStateIcon.bottomAnchor
                                                       constant:18],
        [self.emptyStateTitle.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyStateTitle.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],

        [self.emptyStateSubtitle.topAnchor constraintEqualToAnchor:self.emptyStateTitle.bottomAnchor
                                                          constant:6],
        [self.emptyStateSubtitle.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyStateSubtitle.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],
        [self.emptyStateSubtitle.bottomAnchor constraintEqualToAnchor:self.emptyStateView.bottomAnchor],
    ]];
}

- (void)updateEmptyState {
    BOOL empty = (self.rows.count == 0);
    self.emptyStateView.hidden = !empty;
    self.tableView.hidden = empty;
    if (!empty)
        return;

    self.emptyStateIcon.image = [MGAssetUtils instagramIconNamed:@"empty" pointSize:96 renderingMode:UIImageRenderingModeAlwaysTemplate];
    switch ([self currentFilter]) {
    case MGDownloadHistoryFilterFailed:
        self.emptyStateTitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_NO_FAILED_DOWNLOADS_TEXT");
        self.emptyStateSubtitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_ANY_DOWNLOAD_JOBS_FAIL_SHOW_UP_HERE_TEXT");
        break;
    case MGDownloadHistoryFilterActive:
        self.emptyStateTitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_NO_ACTIVE_DOWNLOADS_TEXT");
        self.emptyStateSubtitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_CURRENTLY_RUNNING_DOWNLOAD_TASKS_APPEAR_HERE_TEXT");
        break;
    case MGDownloadHistoryFilterQueued:
        self.emptyStateTitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_NOTHING_QUEUED_TEXT");
        self.emptyStateSubtitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_DOWNLOADS_WAITING_QUEUE_LISTED_HERE_TEXT");
        break;
    case MGDownloadHistoryFilterRecent:
        self.emptyStateTitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_NO_RECENT_DOWNLOADS_TEXT");
        self.emptyStateSubtitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_RECENTLY_FINISHED_CANCELLED_DOWNLOADS_SHOW_HERE_TEXT");
        break;
    default:
        self.emptyStateTitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_NO_DOWNLOADS_YET_TEXT");
        self.emptyStateSubtitle.text = MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_START_DOWNLOADING_MEDIA_FEEDS_REELS_STORIES_BUILD_HISTORY_TEXT");
        break;
    }
}

#pragma mark - More menu

- (void)clearFinished {
    BOOL scopedToAccount = MGPerAccountModeActive();
    NSString *message = scopedToAccount
                            ? MGL(@"DOWNLOADS_HISTORY_CLEAR_FINISHED_ACCOUNT_MESSAGE")
                            : MGL(@"DOWNLOADS_HISTORY_CLEAR_FINISHED_ALL_MESSAGE");
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_CLEAR_FINISHED_DOWNLOADS_TEXT")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [[MGDownloadService shared] clearFinishedHistory];
                                                                                  [self reload];
                                                                                  MGNotify(kMGNotificationDownloadHistoryClear, MGL(@"DOWNLOADS_HISTORY_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (UIMenu *)moreMenu {
    return [UIMenu menuWithTitle:@"" children:[self moreMenuElements]];
}

- (NSArray<UIMenuElement *> *)moreMenuElements {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];

    // Navigation actions (top)
    NSMutableArray<UIAction *> *nav = [NSMutableArray array];
    [nav addObject:[UIAction actionWithTitle:MGL(@"ALERT_ACTION_OPEN_GALLERY")
                                       image:[MGAssetUtils menuIconNamed:@"martygram_gallery"]
                                  identifier:nil
                                     handler:^(__unused UIAction *a) {
                                         [MGGalleryViewController presentGallery];
                                     }]];
    [nav addObject:[UIAction actionWithTitle:MGL(@"ALERT_ACTION_OPEN_PHOTOS_APP")
                                       image:[MGAssetUtils menuIconNamed:@"photo_gallery"]
                                  identifier:nil
                                     handler:^(__unused UIAction *a) {
                                         [MGUtils openPhotosApp];
                                     }]];
    [elements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:nav]];

    // Destructive actions (bottom — inline section keeps them visually grouped last)
    NSMutableArray<UIAction *> *destructive = [NSMutableArray array];

    UIAction *clearAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_FINISHED")
                                                image:[MGAssetUtils menuIconNamed:@"trash"]
                                           identifier:nil
                                              handler:^(__unused UIAction *a) {
                                                  [weakSelf clearFinished];
                                              }];
    clearAction.attributes = UIMenuElementAttributesDestructive;
    [destructive addObject:clearAction];

    BOOL hasActive = NO;
    for (MGDownloadJob *job in [[MGDownloadService shared] jobsMatchingFilter:MGDownloadHistoryFilterAll]) {
        if (job.state == MGDownloadStateRunning || job.state == MGDownloadStateQueued || job.state == MGDownloadStatePending) {
            hasActive = YES;
            break;
        }
    }
    if (hasActive) {
        UIAction *cancelAll = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL_ALL_ACTIVE")
                                                  image:[MGAssetUtils menuIconNamed:@"xmark"]
                                             identifier:nil
                                                handler:^(__unused UIAction *a) {
                                                    [MGDownloadService confirmCancelAllActive];
                                                }];
        cancelAll.attributes = UIMenuElementAttributesDestructive;
        [destructive addObject:cancelAll];
    }

    [elements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:destructive]];
    return elements;
}

#pragma mark - MGChipBarDelegate

- (void)chipBar:(MGChipBar *)bar didSelectIndex:(NSInteger)index {
    (void)bar;
    (void)index;
    [self reload];
}

#pragma mark - Cell configuration helpers

/// Returns the icon name reflecting the ACTION that was performed on this job.
/// Batch share/clipboard jobs use CacheOnly destination + finalize flags, so we must
/// check those flags first; otherwise they'd all show the generic download icon.
static NSString *MGActionIconForJob(MGDownloadJob *job) {
    if (job.request.finalizeAsBatchShare)
        return @"share";
    if (job.request.finalizeAsBatchClipboard)
        return @"copy";
    switch (job.request.destination) {
    case MGDownloadDestinationPhotos:
        return @"photo";
    case MGDownloadDestinationGallery:
        return @"martygram_gallery";
    case MGDownloadDestinationShare:
        return @"share";
    case MGDownloadDestinationClipboard:
        return @"copy";
    default:
        return @"download";
    }
}

/// Returns the media-type icon name for the row-type icon.
static NSString *MGMediaIconName(MGDownloadMediaKind kind) {
    switch (kind) {
    case MGDownloadMediaKindVideo:
        return @"video_filled";
    case MGDownloadMediaKindAudio:
        return @"audio";
    default:
        return @"photo_filled";
    }
}

/// YES when a job is an Instants batch whose children span more than one source user.
/// Instants bulk actions can pull snaps from multiple accounts, so the per-child rows
/// need the username to stay unambiguous. Single-user jobs (incl. feed carousels) don't.
static BOOL MGJobIsMultiUserInstants(MGDownloadJob *job) {
    if (job.request.sourceSurface != MGDownloadSourceSurfaceInstants)
        return NO;
    NSMutableSet<NSString *> *users = [NSMutableSet set];
    for (MGDownloadItem *item in job.items) {
        NSString *trimmed = [item.metadata.sourceUsername stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length > 0)
            [users addObject:trimmed.lowercaseString];
        if (users.count > 1)
            return YES;
    }
    return NO;
}

/// Sets the status badge on the cell.
static void MGApplyStatusBadge(MGDownloadHistoryCell *cell, MGDownloadState state) {
    NSString *icon = nil;
    UIColor *color = nil;
    switch (state) {
    case MGDownloadStateSucceeded:
        icon = @"circle_check_filled";
        color = [UIColor systemGreenColor];
        break;
    case MGDownloadStateFailed:
    case MGDownloadStateInterrupted:
        icon = @"error_filled";
        color = [MGUtils MGColor_InstagramDestructive];
        break;
    case MGDownloadStateCancelled:
        icon = @"circle_off";
        color = [MGUtils MGColor_InstagramSecondaryText];
        break;
    case MGDownloadStateRunning:
    case MGDownloadStateFinalizing:
        icon = @"play_filled";
        color = [MGUtils MGColor_InstagramBlue];
        break;
    case MGDownloadStateQueued:
    case MGDownloadStatePending:
    case MGDownloadStateWaitingForPreflight:
        icon = @"clock";
        color = [MGUtils MGColor_InstagramSecondaryText];
        break;
    case MGDownloadStatePartial:
        icon = @"error";
        color = [UIColor systemOrangeColor];
        break;
    default:
        break;
    }
    if (icon) {
        cell.statusBadge.image = [MGAssetUtils instagramIconNamed:icon pointSize:12];
        cell.statusBadge.tintColor = color;
        cell.statusBadge.hidden = NO;
    } else {
        cell.statusBadge.hidden = YES;
    }
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return self.rows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    // Fixed design heights plus whatever the user's text size adds to each line.
    if (self.rows[indexPath.row].kind == MGDownloadsHistoryRowKindChild)
        return 52.0 + [MGFont lineGrowthForStyle:MGFontStyleFootnote];
    return 72.0 + [MGFont lineGrowthForStyle:MGFontStyleCallout] + [MGFont lineGrowthForStyle:MGFontStyleCaption1] +
           [MGFont lineGrowthForStyle:MGFontStyleCaption2];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGDownloadHistoryCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell" forIndexPath:indexPath];
    MGDownloadsHistoryRow *row = self.rows[indexPath.row];
    MGDownloadJob *job = row.job;
    MGDownloadItem *item = row.item;

    if (row.kind == MGDownloadsHistoryRowKindChild && item) {
        [self configureCell:cell withChildItem:item job:job];
    } else {
        [self configureCell:cell withJob:job];
    }
    return cell;
}

- (void)configureCell:(MGDownloadHistoryCell *)cell withJob:(MGDownloadJob *)job {
    cell.representedID = job.jobID;

    // Title
    NSString *historyTitle = [MGDownloadHelpers historyTitleForRequest:job.request];
    cell.titleLabel.text = job.title ?: historyTitle ?: MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT");

    // Thumbnail: destination action icon, no tint bleed
    NSString *actionIcon = MGActionIconForJob(job);
    cell.thumbnailView.contentMode = UIViewContentModeCenter;
    cell.thumbnailView.image = [MGAssetUtils instagramIconNamed:actionIcon pointSize:24];
    cell.thumbnailView.tintColor = [MGUtils MGColor_InstagramPrimaryText];

    // Status badge
    MGApplyStatusBadge(cell, job.state);

    // Row-type icon (carousel vs media kind)
    cell.rowTypeIcon.hidden = NO;
    cell.rowTypeIconWidth.constant = 14;
    if (job.items.count > 1) {
        cell.rowTypeIcon.image = [MGAssetUtils instagramIconNamed:@"carousel_filled" pointSize:12];
    } else {
        MGDownloadItem *first = job.items.firstObject;
        cell.rowTypeIcon.image = [MGAssetUtils instagramIconNamed:MGMediaIconName(first.mediaKind) pointSize:12];
    }

    // Technical line (gallery-style: size • duration for video/audio, size • items for carousel)
    NSMutableArray *parts = [NSMutableArray array];
    if (job.state == MGDownloadStateRunning || job.state == MGDownloadStateFinalizing) {
        int pct = MIN(100, MAX(0, (int)(job.aggregateProgress * 100)));
        [parts addObject:[NSString stringWithFormat:@"%d%%", pct]];
    }
    if (job.items.count > 1) {
        [parts addObject:[NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_VALUE_ITEMS_FORMAT"), (unsigned long)job.items.count]];
    } else {
        MGDownloadItem *first = job.items.firstObject;
        int64_t size = first.totalBytesExpected > 0 ? first.totalBytesExpected : first.bytesWritten;
        if (size > 0) {
            [parts addObject:[NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile]];
        }
        // Duration for video/audio (like gallery)
        MGGallerySaveMetadata *meta = first.metadata ?: first.request.metadata;
        double duration = meta.durationSeconds;
        if (duration > 0.5 && (first.mediaKind == MGDownloadMediaKindVideo || first.mediaKind == MGDownloadMediaKindAudio)) {
            NSInteger total = (NSInteger)llround(duration);
            if (total >= 3600) {
                [parts addObject:[NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(total / 3600), (long)((total % 3600) / 60), (long)(total % 60)]];
            } else {
                [parts addObject:[NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)]];
            }
        }
    }
    cell.technicalLabel.text = [parts componentsJoinedByString:@" • "];

    // Pill: source surface
    cell.pillBackground.hidden = NO;
    cell.pillLabel.text = MGDownloadSourceSurfaceDisplayName(job.request.sourceSurface);

    // Date
    cell.dateLabel.hidden = NO;
    cell.dateLabel.text = MGDownloadHistoryDateString(job.createdAt);

    // Chevron for carousels (animated rotation on expand/collapse)
    if (job.items.count > 1) {
        cell.chevronView.image = [UIImage systemImageNamed:@"chevron.right" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightMedium]];
        cell.chevronView.hidden = NO;
        BOOL expanded = [self.expandedJobIDs containsObject:job.jobID];
        cell.chevronView.transform = expanded
                                         ? CGAffineTransformMakeRotation(M_PI_2) // 90° = chevron.down
                                         : CGAffineTransformIdentity;            // 0° = chevron.right
    } else {
        cell.chevronView.hidden = YES;
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.thumbLeading.constant = 16;
    cell.separatorLeading.constant = 80;
}

- (void)configureCell:(MGDownloadHistoryCell *)cell withChildItem:(MGDownloadItem *)item job:(MGDownloadJob *)job {
    cell.representedID = item.itemID;

    // Hide ALL parent-layout views; the compact child uses its own centered views.
    cell.thumbnailView.hidden = YES;
    cell.thumbnailView.image = nil;
    cell.statusBadge.hidden = YES;
    cell.rowTypeIcon.hidden = YES;
    cell.rowTypeIconWidth.constant = 0;
    cell.titleLabel.text = nil;
    cell.technicalLabel.text = nil;
    cell.pillBackground.hidden = YES;
    cell.dateLabel.hidden = YES;
    cell.chevronView.hidden = YES;

    // Status icon
    NSString *statusIcon = nil;
    UIColor *statusColor = nil;
    switch (item.state) {
    case MGDownloadStateSucceeded:
        statusIcon = @"circle_check_filled";
        statusColor = [UIColor systemGreenColor];
        break;
    case MGDownloadStateFailed:
    case MGDownloadStateInterrupted:
        statusIcon = @"error_filled";
        statusColor = [MGUtils MGColor_InstagramDestructive];
        break;
    case MGDownloadStateCancelled:
        statusIcon = @"circle_off";
        statusColor = [MGUtils MGColor_InstagramSecondaryText];
        break;
    case MGDownloadStateRunning:
    case MGDownloadStateFinalizing:
        statusIcon = @"play_filled";
        statusColor = [MGUtils MGColor_InstagramBlue];
        break;
    case MGDownloadStateQueued:
    case MGDownloadStatePending:
    case MGDownloadStateWaitingForPreflight:
        statusIcon = @"clock";
        statusColor = [MGUtils MGColor_InstagramSecondaryText];
        break;
    case MGDownloadStatePartial:
        statusIcon = @"error";
        statusColor = [UIColor systemOrangeColor];
        break;
    default:
        break;
    }
    cell.compactStatusIcon.hidden = (statusIcon == nil);
    cell.compactStatusIcon.image = statusIcon ? [MGAssetUtils instagramIconNamed:statusIcon pointSize:14] : nil;
    cell.compactStatusIcon.tintColor = statusColor;

    // Single metadata line
    NSMutableArray *parts = [NSMutableArray array];
    if (MGJobIsMultiUserInstants(job)) {
        NSString *user = [item.metadata.sourceUsername stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (user.length > 0)
            [parts addObject:[@"@" stringByAppendingString:user]];
    }
    switch (item.mediaKind) {
    case MGDownloadMediaKindVideo:
        [parts addObject:MGL(@"COMMON_MEDIA_TYPE_VIDEO")];
        break;
    case MGDownloadMediaKindAudio:
        [parts addObject:MGL(@"COMMON_MEDIA_TYPE_AUDIO")];
        break;
    case MGDownloadMediaKindImage:
        [parts addObject:MGL(@"COMMON_MEDIA_TYPE_PHOTO")];
        break;
    default:
        [parts addObject:[NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_ITEM_VALUE_FORMAT"), (long)(item.index + 1)]];
        break;
    }
    if (item.state == MGDownloadStateRunning || item.state == MGDownloadStateFinalizing) {
        int pct = MIN(100, MAX(0, (int)(item.progress * 100)));
        [parts addObject:[NSString stringWithFormat:@"%d%%", pct]];
    }
    int64_t size = item.totalBytesExpected > 0 ? item.totalBytesExpected : item.bytesWritten;
    if (size > 0) {
        [parts addObject:[NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile]];
    }
    if (item.metadata.durationSeconds > 0.5) {
        NSInteger total = (NSInteger)llround(item.metadata.durationSeconds);
        if (total >= 3600) {
            [parts addObject:[NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(total / 3600), (long)((total % 3600) / 60), (long)(total % 60)]];
        } else {
            [parts addObject:[NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)]];
        }
    }
    cell.compactLabel.hidden = NO;
    cell.compactLabel.text = [parts componentsJoinedByString:@" • "];

    cell.separatorLeading.constant = 56;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGDownloadsHistoryRow *row = self.rows[indexPath.row];

    // Expand/collapse carousel
    if (row.kind == MGDownloadsHistoryRowKindJob && row.job.items.count > 1) {
        BOOL wasExpanded = [self.expandedJobIDs containsObject:row.job.jobID];
        if (wasExpanded)
            [self.expandedJobIDs removeObject:row.job.jobID];
        else
            [self.expandedJobIDs addObject:row.job.jobID];

        // Animate chevron rotation
        MGDownloadHistoryCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        if (cell.chevronView && !cell.chevronView.hidden) {
            [UIView animateWithDuration:0.25
                                  delay:0
                                options:UIViewAnimationOptionCurveEaseInOut
                             animations:^{
                                 cell.chevronView.transform = wasExpanded
                                                                  ? CGAffineTransformIdentity              // collapse: chevron.right
                                                                  : CGAffineTransformMakeRotation(M_PI_2); // expand: chevron.down
                             }
                             completion:nil];
        }
        [self reload];
        return;
    }

    MGDownloadItem *item = row.item ?: row.job.items.firstObject;
    if (!item)
        return;

    // Failed/interrupted → show error alert with Retry + Dismiss
    if (item.state == MGDownloadStateFailed || item.state == MGDownloadStateInterrupted) {
        NSString *title = item.state == MGDownloadStateFailed ? MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_DOWNLOAD_FAILED_TEXT") : MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_DOWNLOAD_INTERRUPTED_TEXT");
        NSString *message = MGDownloadErrorDisplayDescription(item.error) ?: MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_UNKNOWN_ERROR_OCCURRED_TEXT");
        NSString *jobID = row.job.jobID;
        NSString *itemID = item.itemID;
        BOOL isChild = (row.kind == MGDownloadsHistoryRowKindChild);
        [MGIGAlertPresenter presentAlertFromViewController:self
                                                      title:title
                                                    message:message
                                                    actions:@[
                                                        [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DISMISS")
                                                                                    style:MGIGAlertActionStyleCancel
                                                                                  handler:nil],
                                                        [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_RETRY")
                                                                                    style:MGIGAlertActionStyleDefault
                                                                                  handler:^{
                                                                                      if (isChild)
                                                                                          [[MGDownloadService shared] retryItemID:itemID inJobID:jobID];
                                                                                      else
                                                                                          [[MGDownloadService shared] retryJobID:jobID];
                                                                                  }],
                                                    ]];
        return;
    }

    // Completed → preview
    NSString *path = item.finalPath ?: item.stagedPath;
    if (path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        // For carousel children: build all sibling items so the user can swipe between them
        if (row.kind == MGDownloadsHistoryRowKindChild && row.job.items.count > 1) {
            NSMutableArray<MGMediaItem *> *allMedia = [NSMutableArray array];
            NSInteger startIndex = 0;
            for (NSUInteger i = 0; i < row.job.items.count; i++) {
                MGDownloadItem *sibling = row.job.items[i];
                NSString *siblingPath = sibling.finalPath ?: sibling.stagedPath;
                if (siblingPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:siblingPath]) {
                    MGMediaItem *m = [MGMediaItem itemWithFileURL:[NSURL fileURLWithPath:siblingPath]];
                    m.galleryMetadata = sibling.metadata;
                    [allMedia addObject:m];
                    if ([sibling.itemID isEqualToString:item.itemID])
                        startIndex = (NSInteger)allMedia.count - 1;
                }
            }
            if (allMedia.count > 0) {
                [MGFullScreenMediaPlayer showMediaItems:allMedia startingAtIndex:startIndex metadata:item.metadata playbackSource:MGFullScreenPlaybackSourceUnknown sourceView:nil controller:self pausePlayback:nil resumePlayback:nil];
                return;
            }
        }
        // Single item preview
        MGMediaItem *media = [MGMediaItem itemWithFileURL:[NSURL fileURLWithPath:path]];
        [MGFullScreenMediaPlayer showMediaItems:@[ media ] startingAtIndex:0 metadata:item.metadata playbackSource:MGFullScreenPlaybackSourceUnknown sourceView:nil controller:self pausePlayback:nil resumePlayback:nil];
        return;
    }

    if ([row.job.completionAction isEqualToString:@"openGallery"])
        [MGGalleryViewController presentGallery];
    else if ([row.job.completionAction isEqualToString:@"openPhotos"])
        [MGUtils openPhotosApp];
}

#pragma mark - Swipe Actions (swipe-safe)

- (void)tableView:(UITableView *)tableView willBeginEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    self.swipeInProgress = YES;
}

- (void)tableView:(UITableView *)tableView didEndEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    self.swipeInProgress = NO;
    // Catch up on any notifications we skipped
    [self reload];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath API_AVAILABLE(ios(11.0)) {
    (void)tableView;
    if (indexPath.row >= (NSInteger)self.rows.count)
        return nil;
    MGDownloadsHistoryRow *row = self.rows[indexPath.row];
    MGDownloadItem *item = row.item ?: row.job.items.firstObject;
    if (!item)
        return nil;

    NSMutableArray *actions = [NSMutableArray array];

    // Retry (failed / interrupted / cancelled)
    if (item.state == MGDownloadStateFailed || item.state == MGDownloadStateInterrupted || item.state == MGDownloadStateCancelled) {
        UIContextualAction *retry = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                            title:nil
                                                                          handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                                                                              (void)a;
                                                                              (void)v;
                                                                              if (row.kind == MGDownloadsHistoryRowKindChild)
                                                                                  [[MGDownloadService shared] retryItemID:item.itemID inJobID:row.job.jobID];
                                                                              else
                                                                                  [[MGDownloadService shared] retryJobID:row.job.jobID];
                                                                              done(YES);
                                                                          }];
        retry.image = [MGAssetUtils menuIconNamed:@"arrow_cw"];
        retry.backgroundColor = [MGUtils MGColor_InstagramBlue];
        retry.accessibilityLabel = MGL(@"ALERT_ACTION_RETRY");
        [actions addObject:retry];
    }

    // Cancel (active)
    if (!MGDownloadStateIsTerminal(item.state)) {
        UIContextualAction *cancel = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                             title:nil
                                                                           handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                                                                               (void)a;
                                                                               (void)v;
                                                                               if (row.kind == MGDownloadsHistoryRowKindChild)
                                                                                   [[MGDownloadService shared] cancelItemID:item.itemID inJobID:row.job.jobID];
                                                                               else
                                                                                   [[MGDownloadService shared] cancelJobID:row.job.jobID];
                                                                               done(YES);
                                                                           }];
        cancel.image = [MGAssetUtils menuIconNamed:@"xmark"];
        cancel.backgroundColor = [MGUtils MGColor_InstagramDestructive];
        cancel.accessibilityLabel = MGL(@"ALERT_ACTION_CANCEL");
        [actions addObject:cancel];
    }

    // Remove
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                         title:nil
                                                                       handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                                                                           (void)a;
                                                                           (void)v;
                                                                           [[MGDownloadService shared] removeJobID:row.job.jobID];
                                                                           done(YES);
                                                                       }];
    remove.image = [MGAssetUtils menuIconNamed:@"trash"];
    remove.backgroundColor = [MGUtils MGColor_InstagramDestructive];
    remove.accessibilityLabel = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_REMOVE_TEXT");
    [actions addObject:remove];

    // Copy link
    NSString *link = item.linkString ?: item.request.linkString;
    if (link.length > 0) {
        UIContextualAction *copy = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                           title:nil
                                                                         handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                                                                             (void)a;
                                                                             (void)v;
                                                                             UIPasteboard.generalPasteboard.string = link;
                                                                             done(YES);
                                                                         }];
        copy.image = [MGAssetUtils menuIconNamed:@"copy"];
        copy.backgroundColor = [MGUtils MGColor_InstagramSecondaryText];
        copy.accessibilityLabel = MGL(@"ALERT_ACTION_COPY_LINK");
        [actions addObject:copy];
    }

    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:actions];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}

@end
