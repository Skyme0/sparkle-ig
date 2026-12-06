#import "MGStrings.h"
#import "../MGNewBadges.h"
#import "MGNotificationSettingsProvider.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Shared/UI/MGNotificationHistory.h"
#import "../MGNotificationHistoryViewController.h"
#import "../../Utils.h"
#import "../MGPreferenceAvailability.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"
#import "../../Shared/UI/MGFont.h"

// The table header that holds the preview. The pill inside it resizes itself (a
// subtitle, a wrapped line, a larger text size), so the header reports every layout
// pass and the page fits the header around it.
@interface MGNotificationPreviewHeaderView : UIView
@property (nonatomic, copy) void (^layoutHandler)(void);
@end

@implementation MGNotificationPreviewHeaderView
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.layoutHandler)
        self.layoutHandler();
}
@end

// The page carries a live sample of the chosen style above its rows, updated
// whenever a row that changes the look does. Tapping it steps through the kinds of
// notification MartyGram shows.
@interface MGNotificationSettingsViewController : MGSettingsViewController
@property (nonatomic, strong) MGNotificationPreviewHeaderView *previewHeader;
@property (nonatomic, weak) UILabel *previewHint;
@property (nonatomic, assign) BOOL previewHeaderResizeScheduled;
@property (nonatomic, strong) MGNotificationPillView *previewPill;
// What the current pill was built for; anything else is restyled in place.
@property (nonatomic, copy) NSString *previewBuildSignature;
@property (nonatomic, assign) NSUInteger previewToneIndex;
// The download variant runs like a real one: 0 to 100%, a short hold, then again.
@property (nonatomic, strong) NSTimer *previewDownloadTimer;
@property (nonatomic, assign) float previewDownloadProgress;
@property (nonatomic, assign) NSTimeInterval previewDownloadHoldUntil;
@end

@interface MGNotificationSettingsProvider (Preview)
+ (NSArray<NSDictionary *> *)mg_previewConfigs;
@end

@implementation MGNotificationSettingsViewController

- (instancetype)init {
    return [super initWithTitle:MGL(@"INTERFACE_NOTIFICATIONS_HEADER") sections:[MGNotificationSettingsProvider sections] reduceMargin:NO];
}

// The header's height at the standard text size, and the spacing it keeps around the
// pill and the hint when the pill grows past it.
static const CGFloat kMGPreviewHeaderMinHeight = 112.0;
static const CGFloat kMGPreviewPillTop = 14.0;
static const CGFloat kMGPreviewHintGap = 10.0;
static const CGFloat kMGPreviewHintBottom = 6.0;

- (void)viewDidLoad {
    [super viewDidLoad];
    MGNotificationPreviewHeaderView *header =
        [[MGNotificationPreviewHeaderView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(self.tableView.bounds), kMGPreviewHeaderMinHeight)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.isAccessibilityElement = YES;
    header.accessibilityTraits = UIAccessibilityTraitButton;
    header.accessibilityLabel = MGL(@"NOTIFICATION_PREVIEW_ACCESSIBILITY_LABEL");
    header.accessibilityHint = MGL(@"NOTIFICATION_PREVIEW_TAP_HINT");
    [header addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(mg_previewTapped)]];

    UILabel *hint = [UILabel new];
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    hint.text = MGL(@"NOTIFICATION_PREVIEW_TAP_HINT");
    hint.font = [MGFont fontForStyle:MGFontStyleFootnote];
    hint.adjustsFontForContentSizeCategory = YES;
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    [header addSubview:hint];
    [NSLayoutConstraint activateConstraints:@[
        [hint.centerXAnchor constraintEqualToAnchor:header.safeAreaLayoutGuide.centerXAnchor],
        [hint.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-kMGPreviewHintBottom],
        [hint.leadingAnchor constraintGreaterThanOrEqualToAnchor:header.safeAreaLayoutGuide.leadingAnchor constant:16.0],
    ]];

    self.previewHeader = header;
    self.previewHint = hint;
    __weak typeof(self) weakSelf = self;
    header.layoutHandler = ^{
        [weakSelf mg_fitPreviewHeaderToPill];
    };
    self.tableView.tableHeaderView = header;
    [self mg_refreshPreview];
}

// Grows the header so the pill never covers the hint under it, and shrinks it back
// (never below its standard height) when the pill does. A table header's height only
// takes when the header is assigned again, which can't happen inside its own layout
// pass, so the resize runs right after it.
- (void)mg_fitPreviewHeaderToPill {
    UIView *header = self.previewHeader;
    MGNotificationPillView *pill = self.previewPill;
    if (!header || !pill || self.previewHeaderResizeScheduled)
        return;
    CGFloat hintHeight = ceil(self.previewHint.intrinsicContentSize.height);
    CGFloat needed = MAX(kMGPreviewHeaderMinHeight,
                         ceil(kMGPreviewPillTop + CGRectGetHeight(pill.bounds) + kMGPreviewHintGap + hintHeight + kMGPreviewHintBottom));
    if (fabs(needed - CGRectGetHeight(header.frame)) < 0.5)
        return;
    self.previewHeaderResizeScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.previewHeaderResizeScheduled = NO;
        if (self.tableView.tableHeaderView != header)
            return;
        CGRect frame = header.frame;
        frame.size.height = needed;
        [UIView animateWithDuration:0.3
                              delay:0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
                             header.frame = frame;
                             self.tableView.tableHeaderView = header;
                             [self.tableView layoutIfNeeded];
                         }
                         completion:nil];
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self mg_refreshPreview];
    [self mg_updatePreviewDownloadTimer];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.previewDownloadTimer invalidate];
    self.previewDownloadTimer = nil;
}

#pragma mark - Simulated download

static const int64_t kMGPreviewDownloadBytes = 10500000;
static const NSTimeInterval kMGPreviewDownloadDuration = 4.0;
static const NSTimeInterval kMGPreviewDownloadHold = 1.0;
static const NSTimeInterval kMGPreviewDownloadTick = 1.0 / 20.0;

- (BOOL)mg_previewShowsDownload {
    return [[self mg_currentPreviewConfig][@"kind"] isEqualToString:@"progress"];
}

// Runs only while the download variant is on screen.
- (void)mg_updatePreviewDownloadTimer {
    BOOL wanted = [self mg_previewShowsDownload] && self.view.window != nil;
    if (!wanted) {
        [self.previewDownloadTimer invalidate];
        self.previewDownloadTimer = nil;
        return;
    }
    if (self.previewDownloadTimer)
        return;
    __weak typeof(self) weakSelf = self;
    self.previewDownloadTimer = [NSTimer scheduledTimerWithTimeInterval:kMGPreviewDownloadTick
                                                                repeats:YES
                                                                  block:^(__unused NSTimer *timer) {
                                                                      [weakSelf mg_previewDownloadTick];
                                                                  }];
    // Keeps ticking while the table scrolls.
    [NSRunLoop.mainRunLoop addTimer:self.previewDownloadTimer forMode:NSRunLoopCommonModes];
}

- (void)mg_previewDownloadTick {
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (self.previewDownloadHoldUntil > 0.0) {
        if (now < self.previewDownloadHoldUntil)
            return;
        self.previewDownloadHoldUntil = 0.0;
        self.previewDownloadProgress = 0.0f;
    } else {
        // A little uneven, like a real transfer.
        float step = (float)(kMGPreviewDownloadTick / kMGPreviewDownloadDuration) * (0.6f + 0.8f * (float)arc4random_uniform(1000) / 1000.0f);
        self.previewDownloadProgress = MIN(1.0f, self.previewDownloadProgress + step);
        if (self.previewDownloadProgress >= 1.0f)
            self.previewDownloadHoldUntil = now + kMGPreviewDownloadHold;
    }
    [self mg_applyPreviewDownloadProgressAnimated:self.previewDownloadProgress > 0.0f];
}

- (void)mg_applyPreviewDownloadProgressAnimated:(BOOL)animated {
    float progress = self.previewDownloadProgress;
    [self.previewPill setProgress:progress
                     bytesWritten:(int64_t)(progress * kMGPreviewDownloadBytes)
               totalBytesExpected:kMGPreviewDownloadBytes
                         animated:animated];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection])
        [self mg_refreshPreview];
}

- (void)menuChanged:(UICommand *)command {
    [super menuChanged:command];
    NSDictionary *plist = [command.propertyList isKindOfClass:NSDictionary.class] ? command.propertyList : nil;
    // Show what Download Progress changes rather than leaving it to be found.
    if ([plist[@"defaultsKey"] isEqualToString:kMGNotificationProgressSubtitleStyleKey])
        [self mg_showPreviewAtIndex:[self mg_previewIndexOfKind:@"progress"]];
    [self mg_refreshPreview];
}

- (void)switchChanged:(UISwitch *)sender {
    [super switchChanged:sender];
    [self mg_refreshPreview];
}

// Style and Liquid Glass are fixed when a pill is made, so only they need a new
// one. Everything else (glow or tint, light or dark) is applied to the pill on screen.
- (NSString *)mg_previewBuildSignature {
    return [NSString stringWithFormat:@"%d-%d", MGNotificationUsesInstagramStyle(),
                                      [MGUtils getBoolPref:kMGNotificationPillLiquidGlassEnabledKey]];
}

- (NSDictionary *)mg_currentPreviewConfig {
    NSArray<NSDictionary *> *configs = [MGNotificationSettingsProvider mg_previewConfigs];
    return configs[self.previewToneIndex % configs.count];
}

- (NSUInteger)mg_previewIndexOfKind:(NSString *)kind {
    NSArray<NSDictionary *> *configs = [MGNotificationSettingsProvider mg_previewConfigs];
    for (NSUInteger index = 0; index < configs.count; index++) {
        if ([configs[index][@"kind"] isEqualToString:kind])
            return index;
    }
    return 0;
}

// Puts `config` on the pill on screen. Every kind can follow every other, so each
// path fully sets its own state. The pill animates the difference itself.
- (void)mg_applyPreviewConfig:(NSDictionary *)config toPill:(MGNotificationPillView *)pill {
    NSString *kind = config[@"kind"];
    if ([kind isEqualToString:@"progress"]) {
        [UIView transitionWithView:pill
                          duration:0.24
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                        animations:^{
                            self.previewDownloadProgress = 0.0f;
                            self.previewDownloadHoldUntil = 0.0;
                            [pill setProgress:0.0f bytesWritten:0 totalBytesExpected:kMGPreviewDownloadBytes animated:NO];
                            [pill updateProgressTitle:config[@"title"] subtitle:nil];
                        }
                        completion:nil];
    } else if ([kind isEqualToString:@"transient"]) {
        [UIView transitionWithView:pill
                          duration:0.24
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                        animations:^{
                            [pill updateProgressTitle:config[@"title"] subtitle:nil];
                            [pill setProgressIndeterminate:YES];
                        }
                        completion:nil];
    } else {
        [pill updateToastWithTitle:config[@"title"]
                          subtitle:config[@"subtitle"]
                              icon:[self mg_previewIconForConfig:config]
                              tone:[config[@"tone"] unsignedIntegerValue]];
    }
}

- (UIImage *)mg_previewIconForConfig:(NSDictionary *)config {
    return MGNotificationIconNamed(config[@"iconResource"], MGNotificationUsesInstagramStyle());
}

- (void)mg_refreshPreview {
    if (!self.previewHeader)
        return;
    NSString *signature = [self mg_previewBuildSignature];
    NSDictionary *config = [self mg_currentPreviewConfig];
    if (self.previewPill && [signature isEqualToString:self.previewBuildSignature]) {
        [self.previewPill refreshVisualStyleAnimated:YES];
        // The download's line re-reads Download Progress on every update.
        if ([config[@"kind"] isEqualToString:@"progress"])
            [self mg_applyPreviewDownloadProgressAnimated:NO];
        return;
    }

    MGNotificationPillView *pill = [MGNotificationPillView toastPillWithTitle:config[@"title"]
                                                                       subtitle:config[@"subtitle"]
                                                                           icon:[self mg_previewIconForConfig:config]
                                                                           tone:[config[@"tone"] unsignedIntegerValue]];
    pill.userInteractionEnabled = NO;
    pill.isAccessibilityElement = NO;
    pill.accessibilityElementsHidden = YES;

    UIView *oldPill = self.previewPill;
    [self.previewHeader addSubview:pill];
    [NSLayoutConstraint activateConstraints:@[
        [pill.centerXAnchor constraintEqualToAnchor:self.previewHeader.safeAreaLayoutGuide.centerXAnchor],
        [pill.topAnchor constraintEqualToAnchor:self.previewHeader.topAnchor constant:kMGPreviewPillTop],
    ]];
    if (![config[@"kind"] isEqualToString:@"toast"]) {
        [UIView performWithoutAnimation:^{
            [self mg_applyPreviewConfig:config toPill:pill];
            [pill layoutIfNeeded];
        }];
    }
    self.previewPill = pill;
    self.previewBuildSignature = signature;
    [self mg_updatePreviewDownloadTimer];
    if (!oldPill)
        return;
    // A different kind of notification: fade one into the other in the same spot.
    pill.alpha = 0.0;
    [UIView animateWithDuration:0.25
        animations:^{
            pill.alpha = 1.0;
            oldPill.alpha = 0.0;
        }
        completion:^(__unused BOOL finished) {
            [oldPill removeFromSuperview];
        }];
}

- (void)mg_showPreviewAtIndex:(NSUInteger)index {
    if (index == self.previewToneIndex % [MGNotificationSettingsProvider mg_previewConfigs].count)
        return;
    self.previewToneIndex = index;
    if (self.previewPill)
        [self mg_applyPreviewConfig:[self mg_currentPreviewConfig] toPill:self.previewPill];
    [self mg_updatePreviewDownloadTimer];
}

- (void)mg_previewTapped {
    NSUInteger count = [MGNotificationSettingsProvider mg_previewConfigs].count;
    [self mg_showPreviewAtIndex:(self.previewToneIndex + 1) % count];
}

@end

@implementation MGNotificationSettingsProvider

+ (NSArray<MGSetting *> *)mg_groupRowsOfKind:(NSString *)kind {
    NSMutableArray<MGSetting *> *rows = [NSMutableArray array];
    for (NSDictionary *group in MGNotificationGroups()) {
        if (![group[@"kind"] isEqualToString:kind])
            continue;
        MGSetting *row = [MGSetting menuCellWithTitle:group[@"title"]
                                                   icon:MGSettingsIcon(group[@"iconName"])
                                                   menu:MGNotificationModeMenu(MGNotificationGroupModeKey(group[@"group"]))];
        row.helpText = group[@"footer"];
        [rows addObject:row];
    }
    return [rows copy];
}

// What the preview cycles through: the three toast tones, a running download (whose
// line follows Download Progress) and the spinning pill shown while MartyGram looks
// something up.
+ (NSArray<NSDictionary *> *)mg_previewConfigs {
    return @[
        @{
            @"kind" : @"toast",
            @"title" : MGL(@"SETTINGS_NOTIFICATION_SAVED_GALLERY_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_SUCCESS_TONE_TEXT"),
            @"iconResource" : @"circle_check_filled",
            @"tone" : @(MGNotificationToneSuccess)
        },
        @{
            @"kind" : @"toast",
            @"title" : MGL(@"SETTINGS_NOTIFICATION_SOMETHING_WENT_WRONG_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_ERROR_TONE_TEXT"),
            @"iconResource" : @"error_filled",
            @"tone" : @(MGNotificationToneError)
        },
        @{
            @"kind" : @"toast",
            @"title" : MGL(@"SETTINGS_NOTIFICATION_HEADS_UP_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_INFO_TONE_TEXT"),
            @"iconResource" : @"info_filled",
            @"tone" : @(MGNotificationToneInfo)
        },
        @{
            @"kind" : @"progress",
            @"title" : MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT"),
        },
        @{
            @"kind" : @"transient",
            @"title" : MGL(@"GENERAL_UTILS_OPENING_PROFILE_TEXT"),
        },
    ];
}

+ (UIViewController *)settingsViewController {
    return [[MGNotificationSettingsViewController alloc] init];
}

+ (NSArray *)sections {
    BOOL (^instagramStyle)(void) = ^BOOL {
        return MGNotificationUsesInstagramStyle();
    };

    MGSetting *style = MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_STYLE_TITLE")
                                                                subtitle:@""
                                                                    menu:MGNotificationStyleMenu()],
                                           MGL(@"NOTIFICATION_APPEARANCE_STYLE_HELP"));

    // Glow and Tint by Result are one preference: the pill shows the result's colour
    // as a glow, the Instagram toast as a tint, so each style names it for what it does.
    MGSetting *glow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_GLOW_TITLE")
                                                                 subtitle:@""
                                                              defaultsKey:kMGNotificationPillGlowEnabledKey],
                                          MGL(@"NOTIFICATION_APPEARANCE_GLOW_HELP"));
    glow.hiddenProvider = instagramStyle;
    MGSetting *tint = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_TINT_TITLE")
                                                                 subtitle:@""
                                                              defaultsKey:kMGNotificationPillGlowEnabledKey],
                                          MGL(@"NOTIFICATION_APPEARANCE_TINT_HELP"));
    tint.hiddenProvider = ^BOOL {
        return !instagramStyle();
    };
    MGSetting *liquidGlass = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_LIQUID_GLASS_TITLE")
                                                                        subtitle:@""
                                                                     defaultsKey:kMGNotificationPillLiquidGlassEnabledKey],
                                                 MGL(@"NOTIFICATION_APPEARANCE_LIQUID_GLASS_HELP"));
    liquidGlass.hiddenProvider = ^BOOL {
        return instagramStyle() || !MGPrefIsAvailable(kMGNotificationPillLiquidGlassEnabledKey);
    };

    // Part of the Instagram style: shown, and in force, only while that style is chosen.
    MGSetting *pillToasts = MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_PILL_TOASTS_TITLE")
                                                                     subtitle:@""
                                                                         menu:MGInstagramToastDesignMenu()],
                                                MGL(@"NOTIFICATION_APPEARANCE_PILL_TOASTS_HELP"));
    MGSettingMarkedNewWithID(pillToasts, @"v1.7.0", @"notifs_instagram_toast_design");
    pillToasts.hiddenProvider = ^BOOL {
        return !instagramStyle() || !MGPrefIsAvailable(@"notifs_instagram_toast_design");
    };
    // The Style menu isn't new. It carries the label because the new Pill Toasts row
    // sits behind it, hidden until the Instagram style is chosen; sharing the ID
    // means seeing either clears both. Not where the design can't run at all.
    if (MGPrefIsAvailable(@"notifs_instagram_toast_design"))
        MGSettingMarkedNewWithID(style, @"v1.7.0", @"notifs_instagram_toast_design");

    MGSetting *progress = MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_DOWNLOAD_PROGRESS_TITLE")
                                                                   subtitle:@""
                                                                       menu:MGNotificationProgressSubtitleStyleMenu()],
                                              MGL(@"NOTIFICATION_APPEARANCE_DOWNLOAD_PROGRESS_HELP"));

    MGSetting *historyOpen = [MGSetting navigationCellWithTitle:MGL(@"NOTIFICATION_HISTORY_TITLE")
                                                        subtitle:@""
                                                            icon:MGSettingsIcon(@"notification")
                                                  viewController:[MGNotificationHistoryViewController new]];
    MGSetting *historyKeep = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"NOTIFICATION_HISTORY_KEEP_TITLE")
                                                                        subtitle:@""
                                                                     defaultsKey:kMGNotificationHistoryEnabledKey],
                                                 MGL(@"NOTIFICATION_HISTORY_KEEP_HELP"));

    return @[
        MGTopicSection(MGL(@"NOTIFICATION_STYLE_HEADER"), @[ style ], nil),
        MGTopicSection(MGL(@"NOTIFICATION_APPEARANCE_HEADER"), @[ glow, tint, liquidGlass, pillToasts ], nil),
        MGTopicSection(MGL(@"NOTIFICATION_BEHAVIOR_HEADER"), @[
            [MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_POSITION_TITLE")
                                 subtitle:@""
                                     menu:MGNotificationPillPositionMenu()],
            [MGSetting stepperCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_DURATION_TITLE")
                                    subtitle:MGL(@"NOTIFICATION_APPEARANCE_DISMISS_AFTER_SUBTITLE")
                                 defaultsKey:kMGNotificationPillDurationKey
                                         min:0.5
                                         max:5.0
                                        step:0.25
                                       label:MGL(@"NOTIFICATION_APPEARANCE_DURATION_UNIT")
                               singularLabel:@" second"],
            progress
        ],
                        nil),
        MGTopicSection(MGL(@"NOTIFICATION_CONFIRMATIONS_HEADER"), [self mg_groupRowsOfKind:@"confirmation"], nil),
        MGTopicSection(MGL(@"NOTIFICATION_EVENTS_HEADER"), [self mg_groupRowsOfKind:@"event"], nil),
        MGTopicSection(MGL(@"NOTIFICATION_HISTORY_HEADER"), @[ historyOpen, historyKeep ], MGL(@"NOTIFICATION_HISTORY_FOOTER")),
        MGTopicSection(MGL(@"NOTIFICATION_ERRORS_HEADER"), @[
            [MGSetting switchCellWithTitle:MGL(@"NOTIFICATION_ERRORS_HAPTIC_TITLE")
                                   subtitle:@""
                                defaultsKey:kMGNotificationErrorHapticKey]
        ],
                        MGL(@"NOTIFICATION_ERRORS_FOOTER"))
    ];
}

@end
