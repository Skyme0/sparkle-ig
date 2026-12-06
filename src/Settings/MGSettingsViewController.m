#import "MGStrings.h"
#import "MGSettingsViewController.h"
#import "MGPreferences.h"
#import "../App/MGStartupHooks.h"
#import "../AssetUtils.h"
#import "../Features/Messages/MessageSeenButtons.h"
#import "../Features/Profile/FollowIndicator.h"
#import "../Shared/ActionButton/ActionButtonCore.h"
#import "../Shared/Avatars/MGAvatarCache.h"
#import "../Shared/Avatars/MGAvatarView.h"
#import "../Networking/MGInstagramAPI.h"
#import "../Shared/Privacy/MGProtectedAccounts.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Shared/UI/MGMediaChrome.h"
#import "../Shared/UI/MGSwitch.h"
#import "../Shared/MGResourceBundle.h"
#import "../App/MGCore.h"
#import "MGOnboardingViewController.h"
#import "MGLanguagePicker.h"
#import "MGNewBadges.h"
#import "MGPreferenceAvailability.h"
#import "MGSettingsInfoSheetViewController.h"
#import "MGWhatsNewViewController.h"
#import "../Shared/UI/MGFont.h"

static char rowStaticRef[] = "row";
static CGFloat const kMGSettingsRemoteImageSize = 45.0;

static NSCache<NSString *, UIImage *> *MGSettingsRemoteImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new];
        cache.countLimit = 64;
    });
    return cache;
}

static double MGNormalizedStepperValue(MGSetting *row, double value) {
    if (!row)
        return value;

    if (row.max >= row.min) {
        value = MIN(row.max, MAX(row.min, value));
    }

    if (row.step > 0.0) {
        double origin = row.min;
        double stepCount = round((value - origin) / row.step);
        value = origin + (stepCount * row.step);
        if (row.max >= row.min) {
            value = MIN(row.max, MAX(row.min, value));
        }
    }

    double nearestInteger = round(value);
    if (fabs(value - nearestInteger) < 0.0000001) {
        value = nearestInteger;
    }

    return value;
}

@interface MGSettingsViewController () <UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate, UISearchResultsUpdating, UITextFieldDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray *sections;
@property (nonatomic, strong) NSArray *originalSections;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIBarButtonItem *applyRestartItem;
@property (nonatomic) BOOL reduceMargin;
@property (nonatomic) BOOL defersRestartPrompt;
@property (nonatomic, strong, nullable) NSMapTable *pendingEnabledStates;
@property (nonatomic) BOOL hasPendingRestartChanges;
@property (nonatomic) BOOL didAttemptOnboarding;
@property (nonatomic) BOOL showsLanguageSelector;
/// NEW-badged rows displayed during this visit, marked seen when the page goes away
/// so the pill stays put while the user is still looking at it.
@property (nonatomic, strong) NSMutableArray<MGSetting *> *displayedNewRows;

@end

///

static NSMutableArray *MGMutableSectionsCopy(NSArray *sections) {
    NSMutableArray *mutableSections = [NSMutableArray array];
    for (NSDictionary *section in sections) {
        NSMutableDictionary *mutableSection = [section mutableCopy];
        NSArray *rows = section[@"rows"];
        mutableSection[@"rows"] = rows ? [rows mutableCopy] : [NSMutableArray array];
        [mutableSections addObject:mutableSection];
    }
    return mutableSections;
}

// Mutable copy with rows whose `hiddenProvider` returns YES dropped. Used to
// derive the displayed `sections` from the full `originalSections`, so a row can
// disappear/reappear live in response to another control (e.g. a passcode row
// that only exists while a lock switch is on) without restructuring the tree.
static NSMutableArray *MGVisibleSectionsCopy(NSArray *sections) {
    NSMutableArray *mutableSections = MGMutableSectionsCopy(sections);
    for (NSMutableDictionary *section in mutableSections) {
        NSMutableArray *rows = section[@"rows"];
        if (![rows isKindOfClass:[NSArray class]])
            continue;
        NSMutableArray *visibleRows = [NSMutableArray arrayWithCapacity:rows.count];
        for (id row in rows) {
            if ([row isKindOfClass:[MGSetting class]] && ((MGSetting *)row).hiddenProvider && ((MGSetting *)row).hiddenProvider())
                continue;
            [visibleRows addObject:row];
        }
        section[@"rows"] = visibleRows;
    }
    return mutableSections;
}

static UIImage *MGSettingsSizedRemoteImage(UIImage *image, BOOL circular) {
    if (!image)
        return nil;

    CGSize targetSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = UIScreen.mainScreen.scale;

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:targetSize format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *_Nonnull context) {
        CGRect bounds = (CGRect){.origin = CGPointZero, .size = targetSize};
        if (circular) {
            [[UIBezierPath bezierPathWithOvalInRect:bounds] addClip];
        }

        CGFloat scale = MAX(targetSize.width / image.size.width, targetSize.height / image.size.height);
        CGSize drawSize = CGSizeMake(image.size.width * scale, image.size.height * scale);
        CGRect drawRect = CGRectMake((targetSize.width - drawSize.width) / 2.0,
                                     (targetSize.height - drawSize.height) / 2.0,
                                     drawSize.width,
                                     drawSize.height);
        [image drawInRect:drawRect];
    }];
}

static NSString *MGSettingsNormalizedQuery(NSString *query) {
    return [[query ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] localizedLowercaseString];
}

static NSString *MGSettingsAccessoryText(MGSetting *row) {
    NSString *providedText = row.accessoryTextProvider ? row.accessoryTextProvider() : nil;
    if ([providedText isKindOfClass:[NSString class]])
        return providedText;

    NSString *staticText = [row.userInfo[@"accessoryText"] isKindOfClass:[NSString class]] ? row.userInfo[@"accessoryText"] : nil;
    return staticText;
}

/// The accessory for a button row that also has a subtitle (which the side-by-side
/// accessory text would otherwise replace), or whose accessory is prominent.
static UIView *MGSettingsAccessoryLabelView(NSString *text, BOOL prominent) {
    UIFont *font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
    if (!prominent) {
        UILabel *label = [UILabel new];
        label.text = text;
        label.font = font;
        label.textColor = [MGUtils MGColor_InstagramSecondaryText];
        [label sizeToFit];
        return label;
    }
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    configuration.baseBackgroundColor = [MGUtils MGColor_InstagramBlue];
    configuration.baseForegroundColor = UIColor.whiteColor;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(5.0, 12.0, 5.0, 12.0);
    UIFont *badgeFont = [MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold];
    configuration.attributedTitle = [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName : badgeFont}];
    UIButton *badge = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    // Decoration only: the row's own tap runs the action.
    badge.userInteractionEnabled = NO;
    [badge sizeToFit];
    return badge;
}

static NSArray<NSString *> *MGSettingsSearchTokens(NSString *query) {
    NSString *normalized = MGSettingsNormalizedQuery(query);
    if (normalized.length == 0)
        return @[];

    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    NSCharacterSet *separators = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    for (NSString *token in [normalized componentsSeparatedByCharactersInSet:separators]) {
        if (token.length > 0) {
            [tokens addObject:token];
        }
    }
    return tokens;
}

static void MGSettingsAppendSearchString(NSMutableArray<NSString *> *strings, id value) {
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
        [strings addObject:value];
    } else if ([value respondsToSelector:@selector(stringValue)]) {
        NSString *stringValue = [value stringValue];
        if (stringValue.length > 0)
            [strings addObject:stringValue];
    }
}

static void MGSettingsCollectMenuSearchStrings(UIMenu *menu, NSMutableArray<NSString *> *strings) {
    if (![menu isKindOfClass:[UIMenu class]])
        return;
    MGSettingsAppendSearchString(strings, menu.title);

    for (UIMenuElement *element in menu.children ?: @[]) {
        if ([element isKindOfClass:[UIMenu class]]) {
            MGSettingsCollectMenuSearchStrings((UIMenu *)element, strings);
            continue;
        }

        MGSettingsAppendSearchString(strings, element.title);
        if ([element isKindOfClass:[UICommand class]]) {
            NSDictionary *propertyList = ((UICommand *)element).propertyList;
            MGSettingsAppendSearchString(strings, propertyList[@"defaultsKey"]);
            MGSettingsAppendSearchString(strings, propertyList[@"value"]);
            MGSettingsAppendSearchString(strings, propertyList[@"iconName"]);
        }
    }
}

static NSString *MGSettingsRowSearchHaystack(MGSetting *row, NSString *path, NSString *sectionTitle, NSString *sectionFooter) {
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    MGSettingsAppendSearchString(strings, row.title);
    MGSettingsAppendSearchString(strings, row.subtitle);
    MGSettingsAppendSearchString(strings, row.defaultsKey);
    MGSettingsAppendSearchString(strings, row.placeholder);
    MGSettingsAppendSearchString(strings, row.label);
    MGSettingsAppendSearchString(strings, row.singularLabel);
    MGSettingsAppendSearchString(strings, row.searchKeywords);
    MGSettingsAppendSearchString(strings, row.helpText);
    MGSettingsAppendSearchString(strings, path);
    MGSettingsAppendSearchString(strings, sectionTitle);
    MGSettingsAppendSearchString(strings, sectionFooter);

    NSString *accessoryText = [row.userInfo[@"accessoryText"] isKindOfClass:[NSString class]] ? row.userInfo[@"accessoryText"] : nil;
    MGSettingsAppendSearchString(strings, accessoryText);
    MGSettingsCollectMenuSearchStrings(row.baseMenu, strings);
    return MGSettingsNormalizedQuery([strings componentsJoinedByString:@" "]);
}

static BOOL MGSettingsRowMatchesTokens(MGSetting *row, NSArray<NSString *> *tokens, NSString *path, NSString *sectionTitle, NSString *sectionFooter) {
    if (![row isKindOfClass:[MGSetting class]])
        return NO;
    if (tokens.count == 0)
        return YES;

    NSString *haystack = MGSettingsRowSearchHaystack(row, path, sectionTitle, sectionFooter);
    for (NSString *token in tokens) {
        if ([haystack rangeOfString:token].location == NSNotFound) {
            return NO;
        }
    }
    return YES;
}

static NSArray<NSString *> *MGSettingsPathComponentsByAppending(NSArray<NSString *> *components, NSString *component) {
    if (component.length == 0)
        return components ?: @[];
    NSMutableArray<NSString *> *result = [NSMutableArray arrayWithArray:components ?: @[]];
    [result addObject:component];
    return [result copy];
}

static NSString *MGSettingsBreadcrumbText(NSArray<NSString *> *components) {
    return [components componentsJoinedByString:@" \u203a "];
}

static UIImage *MGSettingsBreadcrumbChevronImage(void) {
    UIImage *image = [MGAssetUtils instagramIconNamed:@"chevron_right"
                                             pointSize:12.0
                                         renderingMode:UIImageRenderingModeAlwaysTemplate];
    if (!image) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightSemibold];
        image = [[UIImage systemImageNamed:@"chevron.right" withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    return image;
}

// MARK: - Section header info button

static CGFloat const kMGSectionInfoIconSize = 18.0;
static CGFloat const kMGSectionInfoTouchSize = 40.0;
static NSInteger const kMGSectionInfoButtonTag = 0x5C1F0;
static CGFloat const kMGSectionHeaderTextBottomInset = 7.0;

static UIImage *MGSettingsInfoGlyph(void) {
    UIImage *icon = [MGAssetUtils instagramIconNamed:@"info"
                                            pointSize:kMGSectionInfoIconSize
                                        renderingMode:UIImageRenderingModeAlwaysTemplate];
    if (!icon) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:kMGSectionInfoIconSize
                                                                                            weight:UIImageSymbolWeightRegular];
        icon = [[UIImage systemImageNamed:@"info.circle" withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    return icon;
}

/// Vertical centre of a stock grouped header's text, measured from the bottom
/// of the header box: the title sits on the box's bottom edge with a small pad
/// under it. Measuring the box (rather than constraining to UIKit's own label,
/// which is not in the view tree yet when a header is about to be displayed)
/// keeps the glyph on the title's line without touching private views.
static CGFloat MGSettingsHeaderTextCenterOffsetFromBottom(void) {
    UIListContentConfiguration *reference = [UIListContentConfiguration groupedHeaderConfiguration];
    UIFont *font = reference.textProperties.font ?: [MGFont fontForStyle:MGFontStyleFootnote];
    return kMGSectionHeaderTextBottomInset + (font.lineHeight / 2.0);
}

@implementation MGSettingsViewController

- (UIView *)selectionBackgroundView {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    return view;
}

- (instancetype)initWithTitle:(NSString *)title sections:(NSArray *)sections reduceMargin:(BOOL)reduceMargin {
    self = [super init];

    if (self) {
        self.title = title;
        self.reduceMargin = reduceMargin;

        // Exclude development cells from release builds
        NSMutableArray *mutableSections = MGMutableSectionsCopy(sections);

        [mutableSections enumerateObjectsWithOptions:NSEnumerationReverse
                                          usingBlock:^(NSDictionary *section, NSUInteger index, BOOL *stop) {
                                              if ([section[@"header"] hasPrefix:@"_"] && [section[@"footer"] hasPrefix:@"_"]) {
                                                  if (![[MGUtils IGVersionString] isEqualToString:@"0.0.0"]) {
                                                      [mutableSections removeObjectAtIndex:index];
                                                  }
                                              }

                                              else if ([section[@"header"] isEqualToString:@"Experimental"]) {
                                                  if (![[MGUtils IGVersionString] hasSuffix:@"-dev"]) {
                                                      [mutableSections removeObjectAtIndex:index];
                                                  }
                                              }
                                          }];

        self.originalSections = [mutableSections copy];
        self.sections = MGVisibleSectionsCopy(mutableSections);
    }

    return self;
}

- (instancetype)init {
    self = [self initWithTitle:[MGTweakSettings title] sections:[MGTweakSettings sections] reduceMargin:YES];
    if (self) {
        self.searchesAllSettings = YES;
        self.showsLanguageSelector = YES;
    }
    return self;
}

- (UITableViewStyle)preferredTableViewStyle {
    return UITableViewStyleInsetGrouped;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.navigationController.navigationBar.prefersLargeTitles = NO;

    UITableViewStyle style = [self preferredTableViewStyle];
    UIColor *backgroundColor = (style == UITableViewStylePlain)
                                   ? [MGUtils MGColor_InstagramBackground]
                                   : [MGUtils MGColor_InstagramGroupedBackground];
    self.view.backgroundColor = backgroundColor;

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:style];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.dragInteractionEnabled = [self pageAllowsReordering];
    self.tableView.dragDelegate = self;
    self.tableView.dropDelegate = self;
    self.tableView.backgroundColor = backgroundColor;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];

    // Number pads (used by some text-field rows) have no return key; tap
    // elsewhere to dismiss the keyboard.
    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(mg_dismissKeyboard)];
    dismissTap.cancelsTouchesInView = NO;
    [self.tableView addGestureRecognizer:dismissTap];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72.0;
    // Disable header/footer height estimation. The grouped footers are multi-line
    // self-sizing labels; with a non-zero estimate UIKit lays them out short, then
    // corrects to the real (taller) height as they scroll into view, which shifts
    // the content offset and reads as the table "jumping" (most visible on pages
    // with long footers like Storage). Computing the real heights up front removes it.
    self.tableView.estimatedSectionHeaderHeight = 0.0;
    self.tableView.estimatedSectionFooterHeight = 0.0;

    [self.view addSubview:self.tableView];
    [self setupNavigationItems];
    [self setupSearchController];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_accessoryTextDidChange:)
                                                 name:MGSettingAccessoryTextDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_newBadgesDidChange:)
                                                 name:MGNewBadgesDidChangeNotification
                                               object:nil];
}

// Another page marked rows seen: drop this page's dots that pointed at them. The
// page that marked them keeps its pills until it is next shown.
- (void)mg_newBadgesDidChange:(NSNotification *)notification {
    if (notification.object == self || !self.isViewLoaded)
        return;
    [self.tableView reloadData];
}

- (void)mg_accessoryTextDidChange:(NSNotification *)notification {
    // No window check: the first measurement usually lands while the page is still
    // being pushed, before it has a window, and skipping it then left the row blank
    // until the next reload.
    if (!self.isViewLoaded)
        return;

    NSMutableArray<NSIndexPath *> *paths = [NSMutableArray array];
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        if (indexPath.section >= (NSInteger)self.sections.count)
            continue;
        NSArray *rows = self.sections[indexPath.section][@"rows"];
        MGSetting *row = indexPath.row < (NSInteger)rows.count ? rows[indexPath.row] : nil;
        if ([row isKindOfClass:[MGSetting class]] && row.accessoryTextProvider)
            [paths addObject:indexPath];
    }
    if (paths.count > 0)
        [self.tableView reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self setupNavigationItems];
    [self.tableView reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self presentIntroSheetsIfNeeded];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Pushing a page, popping this one or closing settings all count as leaving it.
    // Runs before the page underneath reloads in its viewWillAppear on a pop.
    if (self.displayedNewRows.count) {
        NSArray<MGSetting *> *rows = [self.displayedNewRows copy];
        [self.displayedNewRows removeAllObjects];
        MGNewBadgesMarkSeen(rows, self);
    }
}

// Intro sheets shown when the user opens MartyGram settings. Only the root settings
// page presents them (sub-topic pages are also MGSettingsViewControllers pushed
// onto the same stack), and at most one flow per process:
//   - First-ever run (`app_first_run` never stamped) → onboarding only. On finish
//     it stamps both keys so a fresh install doesn't also get What's New.
//   - Otherwise, already onboarded but a new version's notes are unseen (including
//     upgraders who predate the feature) → What's New only.
// Gating predicates live in MGCore so the launch-time auto-open agrees. The Tools
// "Show Onboarding" / "Show What's New" buttons replay each directly without
// touching this state (onFinish is nil).
- (void)presentIntroSheetsIfNeeded {
    if (self.didAttemptOnboarding)
        return;
    if (self.navigationController.viewControllers.firstObject != self)
        return;
    if (self.presentedViewController)
        return;

    self.didAttemptOnboarding = YES;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    if (MGCoreOnboardingPending()) {
        [MGOnboardingViewController presentFromViewController:self onFinish:^{
            [defaults setValue:MGVersionString forKey:@"app_first_run"];
            [defaults setValue:MGVersionString forKey:@"app_last_whatsnew_version"];
        }];
        return;
    }

    if (MGCoreWhatsNewPending()) {
        [MGWhatsNewViewController presentFromViewController:self onFinish:^{
            [defaults setValue:MGVersionString forKey:@"app_last_whatsnew_version"];
        }];
    }
}

- (void)setupNavigationItems {
    BOOL isModalRoot = self.navigationController.presentingViewController &&
                       self.navigationController.viewControllers.firstObject == self;
    NSArray<UIBarButtonItem *> *leadingItems = isModalRoot
                                                   ? @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(closeTapped)) ]
                                                   : @[];
    MGMediaChromeSetLeadingTopBarItems(self.navigationItem, leadingItems);

    NSMutableArray<UIBarButtonItem *> *trailingItems = [NSMutableArray array];
    if (self.showsLanguageSelector) {
        [trailingItems addObject:MGMediaChromeTopBarButtonItemWithTint(@"translate",
                                                                        self,
                                                                        @selector(showLanguagePicker),
                                                                        [MGUtils MGColor_InstagramPrimaryText],
                                                                        MGL(@"LANGUAGE_TITLE"))];
    }
    if (self.defersRestartPrompt) {
        UIBarButtonItem *applyItem = MGMediaChromeTopBarButtonItemWithStyle(@"check",
                                                                             self,
                                                                             @selector(applyRestartChanges),
                                                                             UIBarButtonItemStyleDone,
                                                                             [MGUtils MGColor_InstagramPrimaryText],
                                                                             MGL(@"SETTINGS_SETTINGS_APPLY_LIQUID_GLASS_CHANGES_TEXT"));
        applyItem.enabled = self.hasPendingRestartChanges;
        self.applyRestartItem = applyItem;
        [trailingItems addObject:applyItem];
    } else {
        self.applyRestartItem = nil;
    }
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, trailingItems);

    // Only the root settings page (identified the same way the language
    // selector is gated) shows the brand logo next to the title.
    if (self.showsLanguageSelector && !self.navigationItem.titleView) {
        self.navigationItem.titleView = [self mg_rootTitleView];
    }
}

- (UIView *)mg_rootTitleView {
    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = self.title;
    titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    titleLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
    titleLabel.textAlignment = NSTextAlignmentCenter;

    UILabel *creditLabel = [[UILabel alloc] init];
    creditLabel.text = @"@_martil._"; // MG_I18N_IGNORE: Instagram handle, not prose
    creditLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
    creditLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];

    // Small circular avatar beside the credit. It renders a neutral placeholder
    // until the async username→pk→pic resolution below fills it in, and simply
    // keeps the placeholder if that ever fails — so it can never break the bar.
    MGAvatarView *creditAvatar = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    creditAvatar.translatesAutoresizingMaskIntoConstraints = NO;
    [creditAvatar.widthAnchor constraintEqualToConstant:14.0].active = YES;
    [creditAvatar.heightAnchor constraintEqualToConstant:14.0].active = YES;
    [creditAvatar configureWithPK:nil urlString:nil];
    [self mg_loadRootTitleCreditAvatar:creditAvatar];

    UIStackView *creditRow = [[UIStackView alloc] initWithArrangedSubviews:@[ creditAvatar, creditLabel ]];
    creditRow.axis = UILayoutConstraintAxisHorizontal;
    creditRow.alignment = UIStackViewAlignmentCenter;
    creditRow.spacing = 4.0;
    creditRow.userInteractionEnabled = YES;
    [creditRow addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(mg_openRootTitleCreditProfile)]];

    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[ titleLabel, creditRow ]];
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.alignment = UIStackViewAlignmentCenter;
    textStack.spacing = 1.0;

    UIImage *logo = [UIImage imageWithContentsOfFile:MGResourcePath(@"martygram-logo.png")];
    if (!logo)
        return textStack;

    UIImageView *logoView = [[UIImageView alloc] initWithImage:logo];
    logoView.contentMode = UIViewContentModeScaleAspectFit;
    logoView.layer.cornerRadius = 6.0;
    logoView.clipsToBounds = YES;
    logoView.translatesAutoresizingMaskIntoConstraints = NO;
    [logoView.widthAnchor constraintEqualToConstant:24.0].active = YES;
    [logoView.heightAnchor constraintEqualToConstant:24.0].active = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ logoView, textStack ]];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 6.0;
    return stack;
}

- (void)mg_openRootTitleCreditProfile {
    [MGUtils openInstagramProfileForUsername:@"_martil._" fromViewController:self];
}

- (void)mg_loadRootTitleCreditAvatar:(MGAvatarView *)avatar {
    __weak MGAvatarView *weakAvatar = avatar;
    [MGInstagramAPI resolveUserForUsername:@"_martil._"
                                completion:^(NSDictionary *userDict, NSError *error) {
        MGAvatarView *strongAvatar = weakAvatar;
        if (!strongAvatar || ![userDict isKindOfClass:NSDictionary.class])
            return;
        NSString *pk = [userDict[@"pk"] isKindOfClass:NSString.class] ? userDict[@"pk"] : nil;
        NSString *pic = [userDict[@"profile_pic_url"] isKindOfClass:NSString.class] ? userDict[@"profile_pic_url"] : nil;
        // Teach the protection layer this account's pk while we're here, so the
        // pk-only privacy gates recognize it without needing a DM opened first.
        MGRegisterProtectedAccountIdentity(pk, @"_martil._");
        if (pk.length)
            [strongAvatar configureWithPK:pk urlString:pic];
    }];
}

- (void)showLanguagePicker {
    MGPresentLanguagePicker(self);
}

- (void)setupSearchController {
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.hidesNavigationBarDuringPresentation = NO;
    [self.searchController.searchBar setImage:[MGAssetUtils instagramIconNamed:@"search" pointSize:18.0]
                             forSearchBarIcon:UISearchBarIconSearch
                                        state:UIControlStateNormal];
    self.searchController.searchBar.placeholder = self.searchesAllSettings ? MGL(@"SETTINGS_SETTINGS_SEARCH_SETTINGS_TEXT") : [NSString stringWithFormat:MGL(@"SETTINGS_SETTINGS_SEARCH_VALUE_FORMAT"), self.title ?: @"settings"];
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = YES;
    self.definesPresentationContext = YES;
}

- (void)closeTapped {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

// MARK: - UITableViewDataSource

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGSetting *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    if (!row)
        return nil;

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *cellContentConfig = cell.defaultContentConfiguration;
    // Plain (flat) pages use the page background so rows sit edge-to-edge with no
    // grouped-card tint; inset-grouped pages keep the elevated secondary color.
    cell.backgroundColor = ([self preferredTableViewStyle] == UITableViewStylePlain)
                               ? [MGUtils MGColor_InstagramBackground]
                               : [MGUtils MGColor_InstagramSecondaryBackground];
    cell.tintColor = [MGUtils MGColor_InstagramBlue];
    cell.selectedBackgroundView = [self selectionBackgroundView];
    cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramPrimaryText];
    cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramSecondaryText];
    cellContentConfig.textProperties.numberOfLines = 0;
    cellContentConfig.secondaryTextProperties.numberOfLines = 0;
    cellContentConfig.secondaryTextProperties.lineBreakMode = NSLineBreakByWordWrapping;
    BOOL rowEnabled = (row.userInfo[@"enabled"] ? [row.userInfo[@"enabled"] boolValue] : YES) &&
                      (!row.enabledProvider || row.enabledProvider()) &&
                      MGPrefIsAvailable(row.defaultsKey);

    cellContentConfig.text = row.title;

    // Subtitle
    NSString *subtitle = row.subtitleProvider ? row.subtitleProvider() : row.subtitle;
    if (subtitle.length) {
        cellContentConfig.secondaryText = subtitle;
        cellContentConfig.textToSecondaryTextVerticalPadding = 4.5;
    }

    // Icon
    UIImage *rowIcon = row.iconProvider ? row.iconProvider() : row.icon;
    if (rowIcon != nil) {
        cellContentConfig.image = rowIcon;
        if ([row.userInfo[@"avatarIcon"] boolValue]) {
            // Pre-rendered circular avatar image: apply the same sizing as remote imageUrl.
            cellContentConfig.imageProperties.tintColor = nil;
            cellContentConfig.imageProperties.maximumSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
            cellContentConfig.imageProperties.reservedLayoutSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
            cellContentConfig.imageToTextPadding = 14;
        } else {
            cellContentConfig.imageProperties.tintColor = row.iconTintColor ?: [MGUtils MGColor_InstagramPrimaryText];
        }
    }

    // Self-healing avatar (MGAvatarCache, keyed by PK)
    if (row.avatarPK.length > 0) {
        UIImage *warm = [[MGAvatarCache shared] cachedImageForPK:row.avatarPK];
        if (warm) {
            cellContentConfig.image = MGSettingsSizedRemoteImage(warm, YES);
            cellContentConfig.imageProperties.tintColor = nil;
        } else {
            // Crisp native-size glyph placeholder (the asset is 24px — don't upscale).
            NSString *glyphName = row.avatarIsGroup ? @"group" : @"user_circle";
            UIImage *placeholder = [MGAssetUtils instagramIconNamed:glyphName pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate]
                                       ?: [MGAssetUtils instagramIconNamed:@"user_circle" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
            cellContentConfig.image = placeholder;
            cellContentConfig.imageProperties.tintColor = [MGUtils MGColor_InstagramSecondaryText];
            [self loadAvatarForPK:row.avatarPK urlString:row.avatarURLString atIndexPath:indexPath forTableView:tableView];
        }
        cellContentConfig.imageProperties.maximumSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
        cellContentConfig.imageProperties.reservedLayoutSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
        cellContentConfig.imageToTextPadding = 14;
    }

    // Image url
    if (row.avatarPK.length == 0 && row.imageUrl != nil) {
        BOOL circular = ![row.userInfo[@"remoteImageCircular"] isEqual:@NO];
        NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", row.imageUrl.absoluteString, circular ? @"circle" : @"square"];
        UIImage *cachedImage = [MGSettingsRemoteImageCache() objectForKey:cacheKey];
        if (cachedImage) {
            cellContentConfig.image = cachedImage;
            cellContentConfig.imageProperties.maximumSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
            cellContentConfig.imageProperties.reservedLayoutSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
        } else {
            [self loadImageFromURL:row.imageUrl atIndexPath:indexPath forTableView:tableView circular:circular];
        }

        cellContentConfig.imageToTextPadding = 14;
    }

    // Custom Tint Color
    if (row.tintColor != nil && rowEnabled) {
        cellContentConfig.textProperties.color = row.tintColor;
    }

    switch (row.type) {
    case MGTableCellStatic: {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }

    case MGTableCellLink: {
        cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramBlue];
        UIFont *linkFont = [row.userInfo[@"titleFont"] isKindOfClass:[UIFont class]]
                               ? row.userInfo[@"titleFont"]
                               : [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
        cellContentConfig.textProperties.font = linkFont;

        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

        UIImageView *imageView = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"compass" pointSize:20.0]];
        imageView.tintColor = [MGUtils MGColor_InstagramTertiaryText];
        cell.accessoryView = imageView;

        break;
    }

    case MGTableCellSwitch: {
        MGSwitch *toggle = [MGSwitch new];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        if (row.switchValueProvider) {
            toggle.on = row.switchValueProvider();
        } else if (!MGPrefIsAvailable(row.defaultsKey)) {
            toggle.on = NO;
        } else {
            NSString *effectiveKey = MGEffectivePreferenceKey(row.defaultsKey);
            id storedValue = [defaults objectForKey:effectiveKey] ?: [defaults objectForKey:row.defaultsKey];
            NSNumber *defaultValue = row.userInfo[@"defaultValue"];
            toggle.on = storedValue ? [storedValue boolValue] : defaultValue.boolValue;
        }
        if (!row.switchValueProvider && row.mutuallyExclusiveDefaultsKey.length) {
            BOOL otherOn = [MGUtils getBoolPref:row.mutuallyExclusiveDefaultsKey];
            toggle.enabled = toggle.isOn || !otherOn;
        }
        toggle.enabled = toggle.enabled && rowEnabled;
        if (!rowEnabled) {
            cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramTertiaryText];
        }

        objc_setAssociatedObject(toggle, rowStaticRef, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        [toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];

        cell.accessoryView = toggle;
        cell.editingAccessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }

    case MGTableCellStepper: {
        UIStepper *stepper = [UIStepper new];
        stepper.minimumValue = row.min;
        stepper.maximumValue = row.max;
        stepper.stepValue = row.step;
        stepper.value = MGNormalizedStepperValue(row, [MGUtils getDoublePref:row.defaultsKey]);

        objc_setAssociatedObject(stepper, rowStaticRef, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        [stepper addTarget:self
                      action:@selector(stepperChanged:)
            forControlEvents:UIControlEventValueChanged];

        // Template subtitle
        if (row.subtitle.length) {
            cellContentConfig.secondaryText = [self formatString:row.subtitle withValue:stepper.value step:row.step label:row.label singularLabel:row.singularLabel];
        }

        cell.accessoryView = stepper;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }

    case MGTableCellButton: {
        NSString *accessoryText = MGSettingsAccessoryText(row);
        BOOL prominentAccessory = row.accessoryTextProminentProvider && row.accessoryTextProminentProvider();
        if (rowEnabled && accessoryText.length > 0 && (subtitle.length > 0 || prominentAccessory)) {
            cell.accessoryView = MGSettingsAccessoryLabelView(accessoryText, prominentAccessory);
            break;
        }
        if (rowEnabled && accessoryText.length > 0) {
            cellContentConfig.secondaryText = accessoryText;
            cellContentConfig.prefersSideBySideTextAndSecondaryText = YES;
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
        }
        // Avatar rows read as flat list entries (like Profile Analyzer), not
        // settings nav rows — no disclosure chevron.
        BOOL hidesChevron = row.avatarPK.length > 0 || [row.userInfo[@"hidesDisclosure"] boolValue];
        cell.accessoryType = (rowEnabled && !hidesChevron) ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        if (!rowEnabled) {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramTertiaryText];
        }
        break;
    }

    case MGTableCellMenu: {
        UIButton *menuButton = [self menuButtonForRow:row enabled:rowEnabled];
        if (!rowEnabled) {
            cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramTertiaryText];
        }

        cell.accessoryView = menuButton;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }

    case MGTableCellNavigation: {
        NSString *accessoryText = MGSettingsAccessoryText(row);
        if (rowEnabled && accessoryText.length > 0) {
            cellContentConfig.secondaryText = accessoryText;
            cellContentConfig.prefersSideBySideTextAndSecondaryText = YES;
            cellContentConfig.secondaryTextProperties.numberOfLines = 1;
            cellContentConfig.secondaryTextProperties.lineBreakMode = NSLineBreakByTruncatingTail;
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
        }
        cell.accessoryType = rowEnabled ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        if (!rowEnabled) {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramSecondaryText];
            cellContentConfig.secondaryTextProperties.color = [MGUtils MGColor_InstagramTertiaryText];
        }
        break;
    }

    case MGTableCellTextField: {
        UITextField *textField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 150, 34)];
        textField.textAlignment = NSTextAlignmentRight;
        textField.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
        textField.textColor = rowEnabled ? [MGUtils MGColor_InstagramPrimaryText] : [MGUtils MGColor_InstagramTertiaryText];
        textField.placeholder = row.placeholder;
        textField.keyboardType = row.keyboardType;
        textField.text = [MGUtils getStringPref:row.defaultsKey];
        textField.enabled = rowEnabled;
        textField.returnKeyType = UIReturnKeyDone;
        textField.delegate = self;

        if (!rowEnabled) {
            cellContentConfig.textProperties.color = [MGUtils MGColor_InstagramSecondaryText];
        }

        objc_setAssociatedObject(textField, rowStaticRef, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [textField addTarget:self action:@selector(textFieldChanged:) forControlEvents:UIControlEventEditingDidEnd];

        cell.accessoryView = textField;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }

    case MGTableCellValue: {
        cellContentConfig.secondaryText = row.subtitle;
        cellContentConfig.prefersSideBySideTextAndSecondaryText = YES;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        break;
    }
    }

    MGNewBadgeState badgeState = MGNewBadgeStateForSetting(row);
    if (badgeState != MGNewBadgeStateNone && row.title.length) {
        UIFont *titleFont = cellContentConfig.textProperties.font ?: [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightRegular];
        UIColor *titleColor = cellContentConfig.textProperties.color ?: [MGUtils MGColor_InstagramPrimaryText];
        cellContentConfig.attributedText = MGNewBadgeAttributedTitle(row.title, titleFont, titleColor, badgeState, tableView.traitCollection);
        NSMutableArray<NSString *> *spoken = [NSMutableArray arrayWithObjects:row.title, MGNewBadgeAccessibilityText(badgeState), nil];
        if (cellContentConfig.secondaryText.length)
            [spoken addObject:cellContentConfig.secondaryText];
        cell.accessibilityLabel = [spoken componentsJoinedByString:@", "];
    }

    cell.contentConfiguration = cellContentConfig;
    cell.showsReorderControl = NO;
    cell.shouldIndentWhileEditing = NO;

    return cell;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.sections[section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self isSearching] && [self.sections[section][@"breadcrumbComponents"] isKindOfClass:[NSArray class]]) {
        return nil;
    }
    return self.sections[section][@"header"];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSArray<NSString *> *components = self.sections[section][@"breadcrumbComponents"];
    if (![self isSearching] || ![components isKindOfClass:[NSArray class]] || components.count == 0) {
        return nil;
    }

    UITableViewHeaderFooterView *header = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:nil];
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 5.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIFont *font = [MGFont fontForStyle:MGFontStyleFootnote];
    UIColor *textColor = [MGUtils MGColor_InstagramSecondaryText];
    UIColor *chevronColor = [MGUtils MGColor_InstagramTertiaryText];
    UIImage *chevron = MGSettingsBreadcrumbChevronImage();

    for (NSUInteger index = 0; index < components.count; index++) {
        if (index > 0) {
            if (chevron) {
                UIImageView *imageView = [[UIImageView alloc] initWithImage:chevron];
                imageView.tintColor = chevronColor;
                imageView.contentMode = UIViewContentModeScaleAspectFit;
                [imageView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [stack addArrangedSubview:imageView];
            } else {
                UILabel *separator = [UILabel new];
                separator.text = @"\u203a";
                separator.font = font;
                separator.textColor = chevronColor;
                [separator setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [stack addArrangedSubview:separator];
            }
        }

        UILabel *label = [UILabel new];
        label.text = components[index];
        label.font = font;
        label.textColor = textColor;
        label.numberOfLines = 1;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [stack addArrangedSubview:label];
    }

    [header.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:header.contentView.layoutMarginsGuide.leadingAnchor],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:header.contentView.layoutMarginsGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:header.contentView.topAnchor
                                        constant:8.0],
        [stack.bottomAnchor constraintEqualToAnchor:header.contentView.bottomAnchor
                                           constant:-4.0]
    ]];
    header.accessibilityLabel = MGSettingsBreadcrumbText(components);
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if ([self isSearching] && [self.sections[section][@"breadcrumbComponents"] isKindOfClass:[NSArray class]] && [self.sections[section][@"breadcrumbComponents"] count] > 0) {
        return 34.0;
    }
    // Flat pages: collapse the empty section header so rows meet the nav bar with
    // no grey plain-header strip.
    NSString *header = self.sections[section][@"header"];
    if ([self preferredTableViewStyle] == UITableViewStylePlain && header.length == 0) {
        return CGFLOAT_MIN;
    }
    return UITableViewAutomaticDimension;
}

// MARK: - Section info sheets

// A named section plus the unnamed sections that continue it form one group:
// they are split apart purely to break a long list into visual blocks, so their
// rows are explained together under the one header the reader sees.
- (NSArray<NSDictionary *> *)mg_infoSheetSourceSections {
    return [self isSearching] ? self.sections : self.originalSections;
}

/// Index of the section whose header hosts `section`'s info button, or
/// NSNotFound while searching, when no row in the group carries help text, or
/// when the group has no header to hang the button on (a page's leading unnamed
/// section keeps its plain text footer).
- (NSInteger)mg_infoSheetAnchorForSection:(NSInteger)section {
    if ([self isSearching])
        return NSNotFound;

    NSArray<NSDictionary *> *sections = [self mg_infoSheetSourceSections];
    if (section < 0 || (NSUInteger)section >= sections.count)
        return NSNotFound;

    NSInteger anchor = section;
    while (anchor >= 0 && [sections[anchor][@"header"] length] == 0) {
        anchor--;
    }
    if (anchor < 0)
        return NSNotFound;

    NSUInteger helpRowCount = [self mg_infoSheetRowsForAnchor:anchor].count;
    if (helpRowCount == 0)
        return NSNotFound;

    // A section can say outright which treatment it wants; otherwise one
    // explained row is not worth a sheet, since a lone sentence about a lone
    // control reads better sitting under it as a footer.
    id override = sections[anchor][MGTopicSectionInfoSheetKey];
    if ([override isKindOfClass:[NSNumber class]])
        return [override boolValue] ? anchor : NSNotFound;

    return helpRowCount > 1 ? anchor : NSNotFound;
}

- (NSArray<MGSetting *> *)mg_infoSheetRowsForAnchor:(NSInteger)anchor {
    NSArray<NSDictionary *> *sections = [self mg_infoSheetSourceSections];
    if (anchor < 0 || (NSUInteger)anchor >= sections.count)
        return @[];

    NSMutableArray<MGSetting *> *rows = [NSMutableArray array];
    for (NSInteger index = anchor; (NSUInteger)index < sections.count; index++) {
        if (index > anchor && [sections[index][@"header"] length] > 0)
            break;
        [rows addObjectsFromArray:MGSettingsHelpRowsInSection(sections[index])];
    }
    return [rows copy];
}

- (void)mg_presentInfoSheetForAnchor:(NSInteger)anchor {
    NSArray<NSDictionary *> *sections = [self mg_infoSheetSourceSections];
    if (anchor < 0 || (NSUInteger)anchor >= sections.count)
        return;

    // An untitled group borrows the page title.
    NSString *header = sections[anchor][@"header"];
    [MGSettingsInfoSheetViewController presentFromViewController:self
                                                            title:header.length > 0 ? header : self.title
                                                             rows:[self mg_infoSheetRowsForAnchor:anchor]];
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]])
        return;

    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    // Header views are reused, so an inherited button has to go before this
    // section decides whether it wants one.
    [[header.contentView viewWithTag:kMGSectionInfoButtonTag] removeFromSuperview];

    if ([self mg_infoSheetAnchorForSection:section] != section)
        return;

    __weak typeof(self) weakSelf = self;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = kMGSectionInfoButtonTag;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setImage:MGSettingsInfoGlyph() forState:UIControlStateNormal];
    button.tintColor = [MGUtils MGColor_InstagramSecondaryText];
    button.accessibilityLabel = MGL(@"SETTINGS_SECTION_INFO_ACCESSIBILITY_LABEL");
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                 [weakSelf mg_presentInfoSheetForAnchor:section];
             }]
     forControlEvents:UIControlEventTouchUpInside];
    [header.contentView addSubview:button];

    // The button is a full-size touch target with the glyph centred inside it,
    // so it overhangs the text margin by half its padding to leave the glyph
    // itself flush with the rows above and below.
    CGFloat overhang = (kMGSectionInfoTouchSize - kMGSectionInfoIconSize) / 2.0;
    [NSLayoutConstraint activateConstraints:@[
        [button.trailingAnchor constraintEqualToAnchor:header.contentView.layoutMarginsGuide.trailingAnchor constant:overhang],
        [button.widthAnchor constraintEqualToConstant:kMGSectionInfoTouchSize],
        [button.heightAnchor constraintEqualToConstant:kMGSectionInfoTouchSize],
        [button.centerYAnchor constraintEqualToAnchor:header.contentView.bottomAnchor
                                             constant:-MGSettingsHeaderTextCenterOffsetFromBottom()]
    ]];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (![self isSearching]) {
        // The group has an info button, so its explanations live in the sheet.
        // A footer the section states itself (a notice about its current
        // state, not help) still shows.
        if ([self mg_infoSheetAnchorForSection:section] != NSNotFound)
            return self.sections[section][@"footer"];

        // Too small for a sheet, or with no header to hang a button on: the
        // help text stays where it has always been, under the rows.
        NSArray<MGSetting *> *helpRows = MGSettingsHelpRowsInSection(self.sections[section]);
        if (helpRows.count > 0) {
            NSMutableArray<NSString *> *paragraphs = [NSMutableArray arrayWithCapacity:helpRows.count];
            for (MGSetting *row in helpRows) {
                [paragraphs addObject:row.helpText];
            }
            return [paragraphs componentsJoinedByString:@"\n\n"];
        }
    }
    return self.sections[section][@"footer"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

// MARK: - UITableViewDelegate

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)self.sections.count)
        return;
    NSArray *rows = self.sections[indexPath.section][@"rows"];
    MGSetting *row = indexPath.row < (NSInteger)rows.count ? rows[indexPath.row] : nil;
    if (![row isKindOfClass:[MGSetting class]] || row.addedInVersion.length == 0)
        return;
    if (MGNewBadgeStateForSetting(row) != MGNewBadgeStateRow)
        return;
    if (!self.displayedNewRows)
        self.displayedNewRows = [NSMutableArray array];
    if (![self.displayedNewRows containsObject:row])
        [self.displayedNewRows addObject:row];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    MGSetting *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    if (!row)
        return;
    BOOL rowEnabled = (row.userInfo[@"enabled"] ? [row.userInfo[@"enabled"] boolValue] : YES) &&
                      (!row.enabledProvider || row.enabledProvider()) &&
                      MGPrefIsAvailable(row.defaultsKey);
    if (!rowEnabled) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        return;
    }

    if (row.type == MGTableCellLink) {
        // A link row with an action opens the link itself (e.g. in an in-app browser).
        if (row.action)
            row.action();
        else
            [[UIApplication sharedApplication] openURL:row.url options:@{} completionHandler:nil];
    } else if (row.type == MGTableCellButton) {
        if (row.action != nil) {
            row.action();
            [tableView reloadData];
        }
    } else if (row.type == MGTableCellNavigation) {
        __weak __typeof(self) weakSelf = self;
        void (^push)(void) = ^{
            __strong __typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf)
                return;
            if (row.navSections.count > 0) {
                UIViewController *vc = [[MGSettingsViewController alloc] initWithTitle:row.title sections:row.navSections reduceMargin:NO];
                ((MGSettingsViewController *)vc).defersRestartPrompt = [row.userInfo[@"deferRestartPrompt"] boolValue];
                vc.title = row.title;
                [strongSelf.navigationController pushViewController:vc animated:YES];
            } else if (row.navViewController) {
                [strongSelf.navigationController pushViewController:row.navViewController animated:YES];
            }
        };
        if (row.navigationGate)
            row.navigationGate(push);
        else
            push();
    }

    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isSearching])
        return NO;
    return [self.sections[indexPath.section][@"allowsReordering"] boolValue];
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath toProposedIndexPath:(NSIndexPath *)proposedDestinationIndexPath {
    if (sourceIndexPath.section != proposedDestinationIndexPath.section) {
        NSInteger rowCount = [self.sections[sourceIndexPath.section][@"rows"] count];
        NSInteger targetRow = MIN(MAX(0, proposedDestinationIndexPath.row), MAX(0, rowCount - 1));
        return [NSIndexPath indexPathForRow:targetRow inSection:sourceIndexPath.section];
    }
    return proposedDestinationIndexPath;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSMutableArray *rows = self.sections[sourceIndexPath.section][@"rows"];
    if (![rows isKindOfClass:[NSMutableArray class]])
        return;

    MGSetting *row = rows[sourceIndexPath.row];
    [rows removeObjectAtIndex:sourceIndexPath.row];
    [rows insertObject:row atIndex:destinationIndexPath.row];

    NSString *reorderDefaultsKey = self.sections[sourceIndexPath.section][@"reorderDefaultsKey"];
    if (reorderDefaultsKey.length > 0) {
        NSMutableArray<NSString *> *order = [NSMutableArray array];
        for (MGSetting *candidate in rows) {
            NSString *identifier = candidate.userInfo[@"actionIdentifier"];
            if (identifier.length > 0)
                [order addObject:identifier];
        }
        [[NSUserDefaults standardUserDefaults] setObject:[order copy] forKey:MGEffectivePreferenceKey(reorderDefaultsKey)];
    }
    self.originalSections = [self.sections copy];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)indexPath {
    if (![self tableView:tableView canMoveRowAtIndexPath:indexPath]) {
        return @[];
    }

    MGSetting *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    NSString *identifier = row.userInfo[@"actionIdentifier"] ?: row.title ?
                                                                          : @"action";
    NSItemProvider *provider = [[NSItemProvider alloc] initWithObject:identifier];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:provider];
    item.localObject = row;
    return @[ item ];
}

- (BOOL)tableView:(UITableView *)tableView dragSessionAllowsMoveOperation:(id<UIDragSession>)session {
    return YES;
}

- (BOOL)tableView:(UITableView *)tableView dragSessionIsRestrictedToDraggingApplication:(id<UIDragSession>)session {
    return YES;
}

- (UITableViewDropProposal *)tableView:(UITableView *)tableView dropSessionDidUpdate:(id<UIDropSession>)session withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
    if (session.localDragSession == nil || destinationIndexPath == nil) {
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
    }
    if (![self.sections[destinationIndexPath.section][@"allowsReordering"] boolValue]) {
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
    }
    return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}

- (void)tableView:(UITableView *)tableView performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    NSIndexPath *destinationIndexPath = coordinator.destinationIndexPath;
    if (destinationIndexPath == nil)
        return;

    id<UITableViewDropItem> dropItem = coordinator.items.firstObject;
    NSIndexPath *sourceIndexPath = dropItem.sourceIndexPath;
    if (sourceIndexPath == nil || sourceIndexPath.section != destinationIndexPath.section)
        return;
    if (![self tableView:tableView canMoveRowAtIndexPath:sourceIndexPath])
        return;

    NSInteger rowCount = [self.sections[sourceIndexPath.section][@"rows"] count];
    NSInteger destinationRow = MIN(MAX(0, destinationIndexPath.row), MAX(0, rowCount - 1));
    NSIndexPath *clampedDestination = [NSIndexPath indexPathForRow:destinationRow inSection:destinationIndexPath.section];

    [tableView
        performBatchUpdates:^{
            [self tableView:tableView moveRowAtIndexPath:sourceIndexPath toIndexPath:clampedDestination];
            [tableView moveRowAtIndexPath:sourceIndexPath toIndexPath:clampedDestination];
        }
                 completion:nil];

    [coordinator dropItem:dropItem.dragItem toRowAtIndexPath:clampedDestination];
}

// MARK: - Search

- (BOOL)isSearching {
    return self.searchController.isActive && self.searchController.searchBar.text.length > 0;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = MGSettingsNormalizedQuery(searchController.searchBar.text);
    if (query.length == 0) {
        self.sections = MGVisibleSectionsCopy(self.originalSections);
    } else if (self.searchesAllSettings) {
        self.sections = [self searchAllSettingsForQuery:query];
    } else {
        self.sections = [self filterCurrentSettingsForQuery:query];
    }
    self.tableView.dragInteractionEnabled = ![self isSearching] && [self pageAllowsReordering];
    [self.tableView reloadData];
}

- (NSMutableArray *)filterCurrentSettingsForQuery:(NSString *)query {
    NSArray<NSString *> *tokens = MGSettingsSearchTokens(query);
    NSMutableArray *filteredSections = [NSMutableArray array];
    for (NSDictionary *section in self.originalSections) {
        NSArray *rows = section[@"rows"];
        NSMutableArray *matchedRows = [NSMutableArray array];
        NSString *sectionTitle = section[@"header"];
        NSString *sectionFooter = section[@"footer"];
        for (MGSetting *row in rows) {
            if (row.hiddenProvider && row.hiddenProvider())
                continue;
            if (MGSettingsRowMatchesTokens(row, tokens, self.title, sectionTitle, sectionFooter)) {
                [matchedRows addObject:row];
            }
        }
        if (matchedRows.count == 0)
            continue;

        NSMutableDictionary *filteredSection = [section mutableCopy];
        filteredSection[@"rows"] = matchedRows;
        filteredSection[@"allowsReordering"] = @NO;
        [filteredSections addObject:filteredSection];
    }
    return filteredSections;
}

- (NSMutableArray *)searchAllSettingsForQuery:(NSString *)query {
    NSMutableDictionary<NSString *, NSMutableArray<MGSetting *> *> *rowsByPath = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *componentsByPath = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *orderedPaths = [NSMutableArray array];
    NSArray<NSString *> *tokens = MGSettingsSearchTokens(query);
    [self collectSearchRowsFromSections:self.originalSections
                         pathComponents:@[]
                                 tokens:tokens
                             rowsByPath:rowsByPath
                       componentsByPath:componentsByPath
                           orderedPaths:orderedPaths];

    NSMutableArray *sections = [NSMutableArray array];
    for (NSString *path in orderedPaths) {
        NSArray *rows = rowsByPath[path];
        if (rows.count == 0)
            continue;
        [sections addObject:[@{
                      @"header" : path,
                      @"breadcrumbComponents" : componentsByPath[path] ?: @[],
                      @"rows" : [rows mutableCopy],
                      @"allowsReordering" : @NO
                  } mutableCopy]];
    }
    return sections;
}

- (void)collectSearchRowsFromSections:(NSArray *)sections
                       pathComponents:(NSArray<NSString *> *)pathComponents
                               tokens:(NSArray<NSString *> *)tokens
                           rowsByPath:(NSMutableDictionary<NSString *, NSMutableArray<MGSetting *> *> *)rowsByPath
                     componentsByPath:(NSMutableDictionary<NSString *, NSArray<NSString *> *> *)componentsByPath
                         orderedPaths:(NSMutableArray<NSString *> *)orderedPaths {
    for (NSDictionary *section in sections) {
        NSString *sectionTitle = section[@"header"];
        NSString *sectionFooter = section[@"footer"];
        NSArray<NSString *> *sectionPathComponents = MGSettingsPathComponentsByAppending(pathComponents, sectionTitle);
        for (MGSetting *row in section[@"rows"]) {
            if (![row isKindOfClass:[MGSetting class]])
                continue;
            if (row.hiddenProvider && row.hiddenProvider())
                continue;

            NSArray<NSString *> *rowPathComponents = sectionPathComponents.count > 0 ? sectionPathComponents : MGSettingsPathComponentsByAppending(pathComponents, row.title);
            NSString *rowPath = MGSettingsBreadcrumbText(rowPathComponents);
            if (MGSettingsRowMatchesTokens(row, tokens, rowPath, sectionTitle, sectionFooter)) {
                NSString *resultPath = rowPath.length > 0 ? rowPath : (row.title ?: @"");
                NSMutableArray *rows = rowsByPath[resultPath];
                if (!rows) {
                    rows = [NSMutableArray array];
                    rowsByPath[resultPath] = rows;
                    componentsByPath[resultPath] = rowPathComponents;
                    [orderedPaths addObject:resultPath];
                }
                [rows addObject:row];
            }

            NSArray *childSections = row.navSections.count > 0 ? row.navSections : (row.searchSectionsProvider ? row.searchSectionsProvider() : nil);
            if (childSections.count > 0) {
                NSArray<NSString *> *childPathComponents = MGSettingsPathComponentsByAppending(pathComponents, row.title);
                [self collectSearchRowsFromSections:childSections
                                     pathComponents:childPathComponents
                                             tokens:tokens
                                         rowsByPath:rowsByPath
                                   componentsByPath:componentsByPath
                                       orderedPaths:orderedPaths];
            }
        }
    }
}

// MARK: - Actions

- (MGSetting *)settingForSender:(id)sender {
    return objc_getAssociatedObject(sender, rowStaticRef);
}

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = objc_getAssociatedObject(sender, rowStaticRef);
    if (!row)
        return;
    if (!MGPrefIsAvailable(row.defaultsKey)) {
        sender.on = NO;
        return;
    }
    // Taken before the write so the refresh can tell which rows changed.
    self.pendingEnabledStates = row.reloadsTableOnSwitchChange ? [self dependentRowEnabledStates] : nil;

    if (row.switchChangeHandler) {
        row.switchChangeHandler(sender.isOn);
        if (row.action) {
            row.action();
        }
        // Avoid reloading by default: rebuilding the cell swaps in a fresh
        // switch set non-animated, which cuts the native (Liquid Glass) toggle
        // animation short. Handlers that need a table refresh either set
        // reloadsTableOnSwitchChange or reload themselves (e.g. rebuildSections).
        if (row.reloadsTableOnSwitchChange) {
            [self refreshDependentRowsAfterSwitchChange:sender];
        }
        return;
    }

    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:MGEffectivePreferenceKey(row.defaultsKey)];
    if (sender.isOn && row.mutuallyExclusiveDefaultsKey.length) {
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:MGEffectivePreferenceKey(row.mutuallyExclusiveDefaultsKey)];
    }

    MGLog(@"General", @"Switch changed: %@", sender.isOn ? @"ON" : @"OFF");
    if (sender.isOn && !row.requiresRestart) {
        MGInstallEnabledFeatureHooks();
    }

    if (row.mutuallyExclusiveDefaultsKey.length) {
        [self.tableView reloadData];
    }

    if (row.requiresRestart) {
        // A restart action may terminate the process before defaults flush on
        // their own. Persist the new state before presenting that action.
        [[NSUserDefaults standardUserDefaults] synchronize];
        if (self.defersRestartPrompt) {
            self.hasPendingRestartChanges = YES;
            self.applyRestartItem.enabled = YES;
        } else {
            [MGUtils showRestartConfirmation];
        }
    }

    if (row.action) {
        row.action();
    }

    // Same contract as the switchChangeHandler branch above: a plain pref-backed switch
    // that gates other rows still has to refresh them, or their enabledProvider state is
    // stale until the page is left and re-entered.
    if (row.reloadsTableOnSwitchChange) {
        [self refreshDependentRowsAfterSwitchChange:sender];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)mg_dismissKeyboard {
    [self.view endEditing:YES];
}

- (void)textFieldChanged:(UITextField *)sender {
    MGSetting *row = objc_getAssociatedObject(sender, rowStaticRef);
    if (!row)
        return;

    NSString *value = [sender.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [[NSUserDefaults standardUserDefaults] setObject:value ?: @"" forKey:MGEffectivePreferenceKey(row.defaultsKey)];
}

- (void)applyRestartChanges {
    [MGUtils showRestartConfirmation];
}

- (void)stepperChanged:(UIStepper *)sender {
    MGSetting *row = objc_getAssociatedObject(sender, rowStaticRef);
    double normalizedValue = MGNormalizedStepperValue(row, sender.value);
    sender.value = normalizedValue;
    [[NSUserDefaults standardUserDefaults] setDouble:normalizedValue forKey:MGEffectivePreferenceKey(row.defaultsKey)];

    MGLog(@"General", @"Stepper changed: %f", normalizedValue);

    [self reloadCellForView:sender];
}

- (void)menuChanged:(UICommand *)command {
    NSDictionary *properties = command.propertyList;
    NSMapTable<MGSetting *, NSNumber *> *enabledBefore = [self dependentRowEnabledStates];

    NSString *defaultsKey = properties[@"defaultsKey"];
    NSString *writeKey = MGEffectivePreferenceKey(defaultsKey);
    [[NSUserDefaults standardUserDefaults] setValue:properties[@"value"] forKey:writeKey];
    // Flush immediately: a requiresRestart change may kill the app before the
    // automatic NSUserDefaults sync, losing the just-written value.
    [[NSUserDefaults standardUserDefaults] synchronize];
    if ([defaultsKey containsString:@"_action_btn"]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
    }
    if ([defaultsKey hasPrefix:@"profile_follow_indicator"]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:MGFollowIndicatorDidChangeNotification object:nil];
    }
    if ([defaultsKey isEqualToString:kMGPrefInterfaceScrollEdgeStyle]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:MGScrollEdgeStyleDidChangeNotification object:nil];
    }
    if ([defaultsKey isEqualToString:@"msgs_seen_button_position"]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:MGMessageSeenButtonPositionDidChangeNotification object:nil];
    }

    MGLog(@"General", @"Menu changed: %@ = %@", writeKey, properties[@"value"]);

    [self refreshAfterMenuChangeFromSender:command.sender enabledBefore:enabledBefore];

    if (properties[@"requiresRestart"]) {
        [MGUtils showRestartConfirmation];
    }
}

// MARK: - Helper

// Builds a menu row's trailing button. Also used to replace the button after a
// menu pick, so the new value is laid out exactly as on a freshly drawn row.
- (UIButton *)menuButtonForRow:(MGSetting *)row enabled:(BOOL)rowEnabled {
    UIButton *menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [menuButton setTitle:@"•••" forState:UIControlStateNormal];
    menuButton.menu = [row menuForButton:menuButton];
    menuButton.showsMenuAsPrimaryAction = YES;
    objc_setAssociatedObject(menuButton, rowStaticRef, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    menuButton.enabled = rowEnabled;
    menuButton.titleLabel.font = [MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightMedium];
    menuButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [menuButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [menuButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIButtonConfiguration *config = menuButton.configuration ?: [UIButtonConfiguration plainButtonConfiguration];
    config.contentInsets = NSDirectionalEdgeInsetsMake(8, 8, 8, 8);
    config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 6.0;
    config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightBold];

    menuButton.configuration = config;
    // Must be set AFTER assigning the configuration: UIButtonConfiguration
    // re-manages titleLabel and defaults it to multi-line, so a long selected
    // value wraps onto a second line inside the accessory. Clamp it to one line
    // (truncating) here so the value stays on the row like every other picker.
    menuButton.titleLabel.numberOfLines = 1;
    menuButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    menuButton.tintColor = rowEnabled ? [MGUtils MGColor_InstagramSecondaryText] : [MGUtils MGColor_InstagramTertiaryText];

    [menuButton sizeToFit];
    return menuButton;
}

// A menu pick changes the picked row's value and, on some pages, whether other
// rows are enabled or shown. Reloading a row builds a new cell and makes the
// self-sized table re-estimate heights, which scrolls the page under the
// closing menu. So the picked row's menu button is updated in place (its menu
// rebuild also sets its title and checkmark), only rows whose enabled state
// actually changed are reloaded, and a full reload is left for when rows
// appear or disappear.
static BOOL MGSettingsRowEnabled(MGSetting *row) {
    return (row.userInfo[@"enabled"] ? [row.userInfo[@"enabled"] boolValue] : YES) &&
           (!row.enabledProvider || row.enabledProvider()) &&
           MGPrefIsAvailable(row.defaultsKey);
}

- (NSMapTable<MGSetting *, NSNumber *> *)dependentRowEnabledStates {
    NSMapTable *states = [NSMapTable strongToStrongObjectsMapTable];
    for (NSDictionary *section in self.sections) {
        for (id row in section[@"rows"]) {
            if ([row isKindOfClass:[MGSetting class]] && ((MGSetting *)row).enabledProvider)
                [states setObject:@(MGSettingsRowEnabled(row)) forKey:row];
        }
    }
    return states;
}

- (void)restoreContentOffset:(CGPoint)offset {
    [self.tableView layoutIfNeeded];
    UIEdgeInsets inset = self.tableView.adjustedContentInset;
    CGFloat maxY = MAX(-inset.top, self.tableView.contentSize.height + inset.bottom - CGRectGetHeight(self.tableView.bounds));
    offset.y = MIN(MAX(offset.y, -inset.top), maxY);
    [self.tableView setContentOffset:offset animated:NO];
}

- (void)updateMenuButtonInPlace:(id)sender {
    UIButton *button = [sender isKindOfClass:[UIButton class]] ? sender : nil;
    MGSetting *row = button ? [self settingForSender:button] : nil;
    UIView *cell = button.superview;
    while (cell && ![cell isKindOfClass:[UITableViewCell class]])
        cell = cell.superview;
    if (!row || ((UITableViewCell *)cell).accessoryView != button) {
        [self reloadCellForView:sender animated:NO];
        return;
    }
    [UIView performWithoutAnimation:^{
        UITableViewCell *tableCell = (UITableViewCell *)cell;
        tableCell.accessoryView = [self menuButtonForRow:row enabled:button.enabled];
        // A row whose icon follows its selection draws it only when the cell is
        // configured, so swap it here too.
        UIImage *icon = row.iconProvider ? row.iconProvider() : nil;
        if (icon && [tableCell.contentConfiguration isKindOfClass:[UIListContentConfiguration class]]) {
            UIListContentConfiguration *config = [(UIListContentConfiguration *)tableCell.contentConfiguration copy];
            config.image = icon;
            tableCell.contentConfiguration = config;
        }
        [cell layoutIfNeeded];
    }];
}

// Brings the table in line with the rows' hidden and enabled providers after a
// control changed a preference, without reloading what did not change: rows
// that appeared or disappeared are inserted or removed with a fade, and rows
// whose enabled state flipped are reloaded without animation. The row that made
// the change is left alone so its own control keeps animating. Reloading every
// row instead re-estimates self-sized heights mid-animation, which made rows
// grow and the page jump.
- (void)applyDependentRowChangesWithEnabledBefore:(NSMapTable<MGSetting *, NSNumber *> *)enabledBefore skippingRow:(MGSetting *)skippedRow {
    NSArray *oldSections = self.sections;
    NSMutableArray *newSections = MGVisibleSectionsCopy(self.originalSections);
    CGPoint offset = self.tableView.contentOffset;
    if (oldSections.count != newSections.count) {
        self.sections = newSections;
        [UIView performWithoutAnimation:^{
            [self.tableView reloadData];
            [self restoreContentOffset:offset];
        }];
        return;
    }

    NSMutableArray<NSIndexPath *> *deletions = [NSMutableArray array];
    NSMutableArray<NSIndexPath *> *insertions = [NSMutableArray array];
    for (NSInteger section = 0; section < (NSInteger)newSections.count; section++) {
        NSArray *oldRows = oldSections[section][@"rows"];
        NSArray *newRows = newSections[section][@"rows"];
        for (NSInteger index = 0; index < (NSInteger)oldRows.count; index++) {
            if ([newRows indexOfObjectIdenticalTo:oldRows[index]] == NSNotFound)
                [deletions addObject:[NSIndexPath indexPathForRow:index inSection:section]];
        }
        for (NSInteger index = 0; index < (NSInteger)newRows.count; index++) {
            if ([oldRows indexOfObjectIdenticalTo:newRows[index]] == NSNotFound)
                [insertions addObject:[NSIndexPath indexPathForRow:index inSection:section]];
        }
    }

    self.sections = newSections;
    if (deletions.count || insertions.count) {
        [self.tableView performBatchUpdates:^{
            [self.tableView deleteRowsAtIndexPaths:deletions withRowAnimation:UITableViewRowAnimationFade];
            [self.tableView insertRowsAtIndexPaths:insertions withRowAnimation:UITableViewRowAnimationFade];
        } completion:nil];
    }

    NSMutableArray<NSIndexPath *> *changed = [NSMutableArray array];
    for (NSInteger section = 0; section < (NSInteger)newSections.count; section++) {
        NSArray *rows = newSections[section][@"rows"];
        for (NSInteger index = 0; index < (NSInteger)rows.count; index++) {
            MGSetting *row = rows[index];
            if (![row isKindOfClass:[MGSetting class]] || row == skippedRow)
                continue;
            NSNumber *before = [enabledBefore objectForKey:row];
            if (before && before.boolValue != MGSettingsRowEnabled(row))
                [changed addObject:[NSIndexPath indexPathForRow:index inSection:section]];
        }
    }
    if (changed.count == 0)
        return;
    offset = self.tableView.contentOffset;
    [UIView performWithoutAnimation:^{
        [self.tableView reloadRowsAtIndexPaths:changed withRowAnimation:UITableViewRowAnimationNone];
        [self restoreContentOffset:offset];
    }];
}

- (void)refreshAfterMenuChangeFromSender:(id)sender enabledBefore:(NSMapTable<MGSetting *, NSNumber *> *)enabledBefore {
    BOOL hasDependentRows = NO;
    for (NSDictionary *section in self.originalSections) {
        for (id row in section[@"rows"]) {
            if ([row isKindOfClass:[MGSetting class]] && (((MGSetting *)row).hiddenProvider || ((MGSetting *)row).enabledProvider)) {
                hasDependentRows = YES;
                break;
            }
        }
        if (hasDependentRows)
            break;
    }
    if (!hasDependentRows || [self isSearching]) {
        [self updateMenuButtonInPlace:sender];
        return;
    }

    [self updateMenuButtonInPlace:sender];
    MGSetting *menuRow = [sender isKindOfClass:[UIButton class]] ? [self settingForSender:sender] : nil;
    [self applyDependentRowChangesWithEnabledBefore:enabledBefore skippingRow:menuRow];
}

- (void)replaceSections:(NSArray *)sections {
    self.originalSections = [sections copy] ?: @[];
    self.sections = MGVisibleSectionsCopy(self.originalSections);
    self.tableView.dragInteractionEnabled = ![self isSearching] && [self pageAllowsReordering];
    [self.tableView reloadData];
}

// Re-evaluate every row's `hiddenProvider` against the full `originalSections`
// and reload. Call after a control changes state that another row's visibility
// depends on. No-op while searching (search maintains its own filtered set).
- (void)rebuildVisibleSections {
    if ([self isSearching])
        return;
    self.sections = MGVisibleSectionsCopy(self.originalSections);
    [self.tableView reloadData];
}

// Like rebuildVisibleSections, but reloads every row *except* the one holding
// `sender`, so a toggled switch keeps its native slide animation while dependent
// rows refresh their enabled/greyed state. Falls back to a full reload if the
// visible row layout changed (a row appeared/disappeared), where a targeted
// reload would desync the table.
- (void)refreshDependentRowsAfterSwitchChange:(UISwitch *)sender {
    MGSetting *row = objc_getAssociatedObject(sender, rowStaticRef);
    NSMapTable *enabledBefore = self.pendingEnabledStates ?: [NSMapTable strongToStrongObjectsMapTable];
    self.pendingEnabledStates = nil;
    if ([self isSearching]) {
        [self.tableView reloadData];
        return;
    }
    [self applyDependentRowChangesWithEnabledBefore:enabledBefore skippingRow:row];
}

- (NSString *)formatString:(NSString *)template withValue:(double)value step:(double)step label:(NSString *)label singularLabel:(NSString *)singularLabel {
    // Singular or plural labels
    NSString *applicableLabel = fabs(value - 1.0) < 0.00001 ? singularLabel : label;

    // Force value to 0 to prevent it being -0
    if (fabs(value) < 0.00001) {
        value = 0.0;
    }

    // Get correct decimal value based on step value
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    formatter.minimumFractionDigits = 0;
    formatter.maximumFractionDigits = step > 0.0 ? [MGUtils decimalPlacesInDouble:step] : [MGUtils decimalPlacesInDouble:value];

    NSString *stringValue = [formatter stringFromNumber:@(value)];

    return [NSString stringWithFormat:template, stringValue, applicableLabel];
}

- (void)reloadCellForView:(UIView *)view animated:(BOOL)animated {
    UITableViewCell *cell = (UITableViewCell *)view.superview;
    while (cell && ![cell isKindOfClass:[UITableViewCell class]]) {
        cell = (UITableViewCell *)cell.superview;
    }
    if (!cell)
        return;

    NSIndexPath *indexPath = [self.tableView indexPathForCell:cell];
    if (!indexPath)
        return;

    [self.tableView reloadRowsAtIndexPaths:@[ indexPath ]
                          withRowAnimation:animated ? UITableViewRowAnimationAutomatic : UITableViewRowAnimationNone];
}
- (void)reloadCellForView:(UIView *)view {
    [self reloadCellForView:view animated:NO];
}

- (BOOL)pageAllowsReordering {
    if ([self isSearching])
        return NO;
    for (NSDictionary *section in self.sections) {
        if ([section[@"allowsReordering"] boolValue]) {
            return YES;
        }
    }
    return NO;
}

- (void)loadAvatarForPK:(NSString *)pk urlString:(NSString *)urlString atIndexPath:(NSIndexPath *)indexPath forTableView:(UITableView *)tableView {
    if (pk.length == 0)
        return;
    // MGAvatarCache self-heals: tries the stored URL, then re-resolves a fresh one
    // for numeric user PKs when it has expired. Completion is on the main queue.
    [[MGAvatarCache shared] avatarForPK:pk
                               urlString:urlString
                              completion:^(UIImage *image) {
                                  if (!image)
                                      return;
                                  UIImage *circular = MGSettingsSizedRemoteImage(image, YES);
                                  if (!circular)
                                      return;

                                  UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
                                  if (![cell.contentConfiguration isKindOfClass:UIListContentConfiguration.class])
                                      return;
                                  UIListContentConfiguration *config = (UIListContentConfiguration *)cell.contentConfiguration;
                                  config.image = circular;
                                  config.imageProperties.tintColor = nil;
                                  config.imageProperties.maximumSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
                                  config.imageProperties.reservedLayoutSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
                                  cell.contentConfiguration = config;
                              }];
}

- (void)loadImageFromURL:(NSURL *)url atIndexPath:(NSIndexPath *)indexPath forTableView:(UITableView *)tableView circular:(BOOL)circular {
    if (!url)
        return;

    NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", url.absoluteString, circular ? @"circle" : @"square"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                                                                 if (!data || error)
                                                                     return;

                                                                 UIImage *image = MGSettingsSizedRemoteImage([UIImage imageWithData:data], circular);
                                                                 if (!image)
                                                                     return;
                                                                 [MGSettingsRemoteImageCache() setObject:image forKey:cacheKey];

                                                                 dispatch_async(dispatch_get_main_queue(), ^{
                                                                     UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
                                                                     if (!cell)
                                                                         return;

                                                                     UIListContentConfiguration *config = (UIListContentConfiguration *)cell.contentConfiguration;
                                                                     config.image = image;
                                                                     config.imageProperties.maximumSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
                                                                     config.imageProperties.reservedLayoutSize = CGSizeMake(kMGSettingsRemoteImageSize, kMGSettingsRemoteImageSize);
                                                                     cell.contentConfiguration = config;
                                                                 });
                                                             }];

    [task resume];
}

@end
