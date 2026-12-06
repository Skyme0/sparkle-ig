#import "MGLiquidGlassGatesViewController.h"

#if MG_DEV

#import "MGLiquidGlassBisect.h"
#import "MGLiquidGlassGates.h"
#import "../../Settings/MGSettingsViewController.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"
#import "../../Shared/UI/MGFont.h"

static NSString *const kMGLiquidGlassGatesRevealKey = @"tools_liquid_glass_gates";
static NSString *const kMGLiquidGlassGatesCellIdentifier = @"gate";

typedef NS_ENUM(NSInteger, MGGateStatus) {
    MGGateStatusUnavailable,
    MGGateStatusNotRead,
    MGGateStatusChanged,
    MGGateStatusSame,
    MGGateStatusWritten,
    MGGateStatusLeftToInstagram,
};

// Readable names, keyed by the registry's symbol. A stored value and the getter
// Instagram reads it back through share a name: the section says which is which.
NSString *MGLiquidGlassGateDisplayName(NSString *symbol) {
    static NSDictionary<NSString *, NSString *> *names;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *master = MGL(@"DEV_LG_GATES_NAME_MASTER_SWITCH");
        NSString *buttons = MGL(@"DEV_LG_GATES_NAME_GLASS_BUTTONS");
        NSString *navigation = MGL(@"DEV_LG_GATES_NAME_GLASS_NAVIGATION");
        NSString *rendering = MGL(@"DEV_LG_GATES_NAME_RENDERING_OPTIMIZATION");
        NSString *legibility = MGL(@"DEV_LG_GATES_NAME_LEGIBILITY_BLUR");
        NSString *profileTabs = MGL(@"DEV_LG_GATES_NAME_PROFILE_TABS_NO_GLASS");
        NSString *browser = MGL(@"DEV_LG_GATES_NAME_BROWSER_GLASS");
        NSString *headerHeight = MGL(@"DEV_LG_GATES_NAME_PROFILE_HEADER_HEIGHT");
        names = @{
            @"IGLiquidGlass.isEnabled (static)" : master,
            @"SwizzleToggle setIsEnabled:" : buttons,
            @"Nav overrideIsEnabled:" : navigation,
            @"Nav overrideIsGlassRenderingOptimizationEnabled:" : rendering,
            @"Nav overrideIsLegibilityBlurEnabled:" : legibility,
            @"Nav overrideIsProfileSegmentedTabsGlassDisabled:" : profileTabs,
            @"Nav overrideIsBrowserChromeGlassDisabled:" : browser,
            @"Nav overrideIsProfileOtherNavBarHeightMatchSelf:" : headerHeight,
            @"SwizzleToggle isEnabled" : buttons,
            @"Nav isEnabled" : navigation,
            @"Nav isHomeFeedHeaderEnabled" : MGL(@"DEV_LG_GATES_NAME_HOME_HEADER"),
            @"Nav isGlassRenderingOptimizationEnabled" : rendering,
            @"Nav isLegibilityBlurEnabled" : legibility,
            @"Nav isBrowserChromeGlassEnabled" : browser,
            @"Nav isProfileSegmentedTabsGlassDisabled" : profileTabs,
            @"Nav isProfileOtherNavBarHeightMatchSelf" : headerHeight,
            @"isLiquidGlassNavigationContentStylePinningEnabled" : MGL(@"DEV_LG_GATES_NAME_CONTENT_STYLE_PINNING"),
            @"isLiquidGlassEaseInOutBlurEnabled" : MGL(@"DEV_LG_GATES_NAME_EASE_IN_OUT_BLUR"),
            @"isLiquidGlassCGContextBlurEnabled" : MGL(@"DEV_LG_GATES_NAME_DRAWN_BLUR"),
            @"isSystemDefaultGlassEnabled" : MGL(@"DEV_LG_GATES_NAME_SYSTEM_GLASS"),
            @"+IGLiquidGlass isEnabled" : master,
            @"IGUnifiedVideoBackButton _isLiquidGlassEnabled" : MGL(@"DEV_LG_GATES_NAME_VIDEO_BACK_BUTTON"),
            @"IGUnifiedVideoCameraEntryPointButton _isLiquidGlassEnabled" : MGL(@"DEV_LG_GATES_NAME_VIDEO_CAMERA_BUTTON"),
            @"+IGDSAlertDialogLiquidGlass isEnabled" : MGL(@"DEV_LG_GATES_NAME_ALERT_GLASS"),
            @"IGDSAlertDialogActionButton enableLiquidGlass" : MGL(@"DEV_LG_GATES_NAME_ALERT_BUTTONS"),
            @"IGFloatingTabBarEnabled" : MGL(@"DEV_LG_GATES_NAME_FLOATING_TAB_BAR"),
            @"IGTabBarDynamicSizingEnabled" : MGL(@"DEV_LG_GATES_NAME_TAB_BAR_SIZING"),
            @"IGTabBarEnhancedDynamicSizingEnabled" : MGL(@"DEV_LG_GATES_NAME_TAB_BAR_ENHANCED_SIZING"),
            @"IGTabBarViewPointFixEnabled" : MGL(@"DEV_LG_GATES_NAME_TAB_BAR_VIEWPOINT_FIX"),
            @"IGTabBarStyleForLauncherSet" : MGL(@"DEV_LG_GATES_NAME_TAB_BAR_STYLE"),
        };
    });
    return names[symbol] ?: symbol;
}

static NSString *MGGateGroupTitle(NSString *group) {
    if ([group isEqualToString:@"Writes"])
        return MGL(@"DEV_LG_GATES_GROUP_STORED_HEADER");
    if ([group isEqualToString:@"Navigation"])
        return MGL(@"DEV_LG_GATES_GROUP_NAVIGATION_HEADER");
    if ([group isEqualToString:@"Launcher config"])
        return MGL(@"DEV_LG_GATES_GROUP_RENDERING_HEADER");
    if ([group isEqualToString:@"Components"])
        return MGL(@"DEV_LG_GATES_GROUP_COMPONENTS_HEADER");
    return MGL(@"DEV_LG_GATES_GROUP_TAB_BAR_HEADER");
}

static NSString *MGGateValueText(NSString *symbol, NSInteger value) {
    if ([symbol isEqualToString:@"IGTabBarStyleForLauncherSet"]) {
        if (value == 0)
            return MGL(@"DEV_LG_GATES_VALUE_CLASSIC");
        if (value == 1)
            return MGL(@"DEV_LG_GATES_VALUE_FLOATING");
        return [NSString stringWithFormat:@"%ld", (long)value];
    }
    return value ? MGL(@"DEV_LG_GATES_VALUE_ON") : MGL(@"DEV_LG_GATES_VALUE_OFF");
}

static MGGateStatus MGGateStatusFor(NSDictionary *gate) {
    if (![gate[MGLiquidGlassGateInstalledKey] boolValue])
        return MGGateStatusUnavailable;
    NSInteger returnedValue = [gate[MGLiquidGlassGateReturnedValueKey] integerValue];
    NSInteger instagramValue = [gate[MGLiquidGlassGateInstagramValueKey] integerValue];
    if (returnedValue < 0)
        return MGGateStatusNotRead;
    if ([gate[MGLiquidGlassGateSkippedThisLaunchKey] boolValue])
        return MGGateStatusLeftToInstagram;
    if (instagramValue < 0)
        return MGGateStatusWritten;
    return instagramValue == returnedValue ? MGGateStatusSame : MGGateStatusChanged;
}

static BOOL MGGateIsPending(NSDictionary *gate) {
    return [gate[MGLiquidGlassGateSkippedNextLaunchKey] boolValue] != [gate[MGLiquidGlassGateSkippedThisLaunchKey] boolValue];
}

@interface MGLiquidGlassGatesViewController ()
@property (nonatomic, copy) NSArray<NSDictionary *> *gates;
// Sections of gates, already filtered.
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *sections;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) NSTimer *refreshTimer;
@end

@implementation MGLiquidGlassGatesViewController

+ (void)present {
    if ([MGUtils revealViewControllerWithKey:kMGLiquidGlassGatesRevealKey])
        return;
    [MGUtils presentViewControllerInSheet:[[self alloc] initWithStyle:UITableViewStyleInsetGrouped] revealKey:kMGLiquidGlassGatesRevealKey];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"DEV_LG_GATES_TITLE");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                          target:self
                                                                                          action:@selector(close)];
    UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                                              style:UIBarButtonItemStylePlain
                                                             target:self
                                                             action:@selector(shareReport)];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[self bulkMenu]];
    self.navigationItem.rightBarButtonItems = @[ more, share ];

    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:kMGLiquidGlassGatesCellIdentifier];
    self.tableView.tableHeaderView = [self buildHeader];
    [self reloadGates];
    // Default to the interesting rows once there are any.
    self.filterControl.selectedSegmentIndex = [self changedCount] > 0 ? 0 : 1;
    [self rebuildSections];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Values keep arriving while Instagram is used behind the sheet.
    __weak typeof(self) weakSelf = self;
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                        repeats:YES
                                                          block:^(__unused NSTimer *timer) {
                                                              [weakSelf refreshIfChanged];
                                                          }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// MARK: - Data

- (void)reloadGates {
    self.gates = MGLiquidGlassGateSnapshot();
}

- (NSUInteger)changedCount {
    NSUInteger count = 0;
    for (NSDictionary *gate in self.gates) {
        MGGateStatus status = MGGateStatusFor(gate);
        if (status == MGGateStatusChanged || status == MGGateStatusWritten)
            count++;
    }
    return count;
}

- (NSUInteger)pendingCount {
    NSUInteger count = 0;
    for (NSDictionary *gate in self.gates) {
        if (MGGateIsPending(gate))
            count++;
    }
    return count;
}

- (BOOL)showsAll {
    return self.filterControl.selectedSegmentIndex == 1;
}

// The Changed filter keeps whatever is worth acting on: values MartyGram changes,
// values already handed back to Instagram, and switches waiting for a relaunch.
- (BOOL)gateIsInteresting:(NSDictionary *)gate {
    MGGateStatus status = MGGateStatusFor(gate);
    return status == MGGateStatusChanged || status == MGGateStatusWritten || status == MGGateStatusLeftToInstagram || MGGateIsPending(gate);
}

- (void)rebuildSections {
    NSMutableArray<NSArray<NSDictionary *> *> *sections = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *current = nil;
    NSString *group = nil;
    for (NSDictionary *gate in self.gates) {
        if (![self showsAll] && ![self gateIsInteresting:gate])
            continue;
        if (![gate[MGLiquidGlassGateGroupKey] isEqualToString:group]) {
            group = gate[MGLiquidGlassGateGroupKey];
            current = [NSMutableArray array];
            [sections addObject:current];
        }
        [current addObject:gate];
    }
    self.sections = sections;
    [self updateSummary];
    [self.tableView reloadData];
}

// Read counts tick on every frame and are not shown, so they never trigger a
// reload; a reload under a finger would cancel a switch mid-flip.
static NSArray *MGGateVisibleState(NSArray<NSDictionary *> *gates) {
    NSMutableArray *state = [NSMutableArray arrayWithCapacity:gates.count];
    for (NSDictionary *gate in gates) {
        NSMutableDictionary *visible = [gate mutableCopy];
        [visible removeObjectForKey:MGLiquidGlassGateReadsKey];
        [state addObject:visible];
    }
    return state;
}

- (void)refreshIfChanged {
    NSArray *previous = MGGateVisibleState(self.gates);
    [self reloadGates];
    if (![previous isEqualToArray:MGGateVisibleState(self.gates)])
        [self rebuildSections];
}

// MARK: - Header

- (UIView *)buildHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 10)];

    UILabel *summary = [UILabel new];
    summary.numberOfLines = 0;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline] to:summary];
    summary.textColor = UIColor.secondaryLabelColor;
    summary.translatesAutoresizingMaskIntoConstraints = NO;
    self.summaryLabel = summary;

    UISegmentedControl *filter = [[UISegmentedControl alloc] initWithItems:@[ MGL(@"DEV_LG_GATES_FILTER_CHANGED"), MGL(@"DEV_LG_GATES_FILTER_ALL") ]];
    filter.translatesAutoresizingMaskIntoConstraints = NO;
    [filter addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
    self.filterControl = filter;

    [header addSubview:summary];
    [header addSubview:filter];
    UILayoutGuide *margins = header.layoutMarginsGuide;
    header.layoutMargins = UIEdgeInsetsMake(8, 20, 4, 20);
    [NSLayoutConstraint activateConstraints:@[
        [summary.topAnchor constraintEqualToAnchor:margins.topAnchor],
        [summary.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [summary.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [filter.topAnchor constraintEqualToAnchor:summary.bottomAnchor constant:12],
        [filter.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [filter.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [filter.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
    ]];
    return header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // Table header views do not size themselves.
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = self.tableView.bounds.size.width;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                        withHorizontalFittingPriority:UILayoutPriorityRequired
                              verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(header.frame.size.height - size.height) > 0.5 || fabs(header.frame.size.width - width) > 0.5) {
        header.frame = CGRectMake(0, 0, width, size.height);
        self.tableView.tableHeaderView = header;
    }
}

- (void)updateSummary {
    MGLiquidGlassMode mode = [MGUtils mg_liquidGlassMode];
    NSString *text;
    if (mode == MGLiquidGlassModeFollow) {
        text = MGL(@"DEV_LG_GATES_SUMMARY_DEFAULT_MODE");
    } else {
        NSString *modeText = mode == MGLiquidGlassModeOn ? MGL(@"DEV_LG_GATES_VALUE_ON") : MGL(@"DEV_LG_GATES_VALUE_OFF");
        text = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_SUMMARY_FORCED_FORMAT"), modeText, (unsigned long)[self changedCount]];
    }
    if (![self.summaryLabel.text isEqualToString:text]) {
        self.summaryLabel.text = text;
        [self.view setNeedsLayout];
    }
}

- (void)filterChanged {
    [self rebuildSections];
}

// MARK: - Actions

- (UIMenu *)bulkMenu {
    __weak typeof(self) weakSelf = self;
    UIAction *releaseAll = [UIAction actionWithTitle:MGL(@"DEV_LG_GATES_RELEASE_ALL")
                                               image:[UIImage systemImageNamed:@"arrow.uturn.backward"]
                                          identifier:nil
                                             handler:^(__unused UIAction *action) {
                                                 MGLiquidGlassGateSetAllSkippedNextLaunch(YES);
                                                 [weakSelf refreshIfChanged];
                                             }];
    UIAction *forceAll = [UIAction actionWithTitle:MGL(@"DEV_LG_GATES_FORCE_ALL")
                                             image:[UIImage systemImageNamed:@"lock"]
                                        identifier:nil
                                           handler:^(__unused UIAction *action) {
                                               MGLiquidGlassGateSetAllSkippedNextLaunch(NO);
                                               [weakSelf refreshIfChanged];
                                           }];
    UIAction *findProblem = [UIAction actionWithTitle:MGL(@"DEV_LG_TEST_START_ACTION")
                                                image:[UIImage systemImageNamed:@"magnifyingglass"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  [weakSelf dismissViewControllerAnimated:YES
                                                                               completion:^{
                                                                                   MGLiquidGlassBisectStart();
                                                                               }];
                                              }];
    UIMenu *bulk = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ releaseAll, forceAll ]];
    return [UIMenu menuWithChildren:@[ findProblem, bulk ]];
}

- (void)shareReport {
    [MGUtils showShareVC:MGLiquidGlassGateReport()];
}

- (void)relaunch {
    [[NSUserDefaults standardUserDefaults] synchronize];
    [MGUtils showRestartConfirmation];
}

- (void)gateSwitchChanged:(UISwitch *)sender {
    NSString *symbol = sender.accessibilityIdentifier;
    if (symbol.length == 0)
        return;
    // On means MartyGram keeps forcing the value; off hands it back to Instagram.
    MGLiquidGlassGateSetSkippedNextLaunch(symbol, !sender.on);
    [self refreshIfChanged];
}

// MARK: - Table

// The relaunch row sits on top whenever a switch is waiting for one.
- (BOOL)showsRelaunchSection {
    return [self pendingCount] > 0;
}

- (NSInteger)gateSectionOffset {
    return [self showsRelaunchSection] ? 1 : 0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    NSInteger count = (NSInteger)self.sections.count + [self gateSectionOffset];
    return MAX(count, 1);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self showsRelaunchSection] && section == 0)
        return 1;
    NSInteger index = section - [self gateSectionOffset];
    if (index < 0 || index >= (NSInteger)self.sections.count)
        return 0;
    return (NSInteger)self.sections[index].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSInteger index = section - [self gateSectionOffset];
    if (index < 0 || index >= (NSInteger)self.sections.count)
        return nil;
    return MGGateGroupTitle(self.sections[index].firstObject[MGLiquidGlassGateGroupKey]);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self showsRelaunchSection] && section == 0)
        return nil;
    if (self.sections.count == 0)
        return [MGUtils mg_liquidGlassMode] == MGLiquidGlassModeFollow ? nil : MGL(@"DEV_LG_GATES_EMPTY_CHANGED");
    if (section == [self numberOfSectionsInTableView:tableView] - 1)
        return MGL(@"DEV_LG_GATES_LEGEND_FOOTER");
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kMGLiquidGlassGatesCellIdentifier forIndexPath:indexPath];
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if ([self showsRelaunchSection] && indexPath.section == 0) {
        UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
        content.text = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_RELAUNCH_FORMAT"), (unsigned long)[self pendingCount]];
        content.textProperties.color = self.view.tintColor;
        content.image = [UIImage systemImageNamed:@"arrow.clockwise"];
        cell.contentConfiguration = content;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }

    NSDictionary *gate = self.sections[indexPath.section - [self gateSectionOffset]][indexPath.row];
    NSString *symbol = gate[MGLiquidGlassGateNameKey];
    MGGateStatus status = MGGateStatusFor(gate);
    NSInteger instagramValue = [gate[MGLiquidGlassGateInstagramValueKey] integerValue];
    NSInteger returnedValue = [gate[MGLiquidGlassGateReturnedValueKey] integerValue];

    NSString *statusText;
    UIColor *statusColor = UIColor.secondaryLabelColor;
    switch (status) {
    case MGGateStatusUnavailable:
        statusText = MGL(@"DEV_LG_GATES_STATUS_UNAVAILABLE");
        break;
    case MGGateStatusNotRead:
        statusText = MGL(@"DEV_LG_GATES_STATUS_NOT_READ");
        break;
    case MGGateStatusChanged:
        statusText = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_STATUS_CHANGED_FORMAT"),
                                                MGGateValueText(symbol, instagramValue), MGGateValueText(symbol, returnedValue)];
        statusColor = UIColor.systemOrangeColor;
        break;
    case MGGateStatusSame:
        statusText = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_STATUS_SAME_FORMAT"), MGGateValueText(symbol, returnedValue)];
        break;
    case MGGateStatusWritten:
        statusText = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_STATUS_WRITTEN_FORMAT"), MGGateValueText(symbol, returnedValue)];
        statusColor = UIColor.systemOrangeColor;
        break;
    case MGGateStatusLeftToInstagram:
        statusText = [NSString stringWithFormat:MGL(@"DEV_LG_GATES_STATUS_INSTAGRAM_FORMAT"), MGGateValueText(symbol, returnedValue)];
        statusColor = UIColor.systemGreenColor;
        break;
    }
    if (MGGateIsPending(gate)) {
        statusText = [NSString stringWithFormat:@"%@\n%@", statusText, MGL(@"DEV_LG_GATES_STATUS_PENDING")];
    }

    NSMutableAttributedString *secondary = [[NSMutableAttributedString alloc]
        initWithString:statusText
            attributes:@{NSFontAttributeName : [MGFont fontForStyle:MGFontStyleSubheadline], NSForegroundColorAttributeName : statusColor}];
    [secondary appendAttributedString:[[NSAttributedString alloc]
                                          initWithString:[@"\n" stringByAppendingString:symbol]
                                              attributes:@{
                                                  NSFontAttributeName : [MGFont monospacedFontForStyle:MGFontStyleCaption2 weight:UIFontWeightRegular],
                                                  NSForegroundColorAttributeName : UIColor.tertiaryLabelColor
                                              }]];

    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = MGLiquidGlassGateDisplayName(symbol);
    content.textProperties.font = [MGFont fontForStyle:MGFontStyleBody];
    content.secondaryAttributedText = secondary;
    content.textToSecondaryTextVerticalPadding = 3;
    cell.contentConfiguration = content;

    UISwitch *toggle = [UISwitch new];
    toggle.on = ![gate[MGLiquidGlassGateSkippedNextLaunchKey] boolValue];
    toggle.enabled = status != MGGateStatusUnavailable;
    toggle.accessibilityIdentifier = symbol;
    [toggle addTarget:self action:@selector(gateSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self showsRelaunchSection] && indexPath.section == 0)
        [self relaunch];
}

@end

#endif
