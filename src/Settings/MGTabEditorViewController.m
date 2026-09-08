#import "MGStrings.h"
#import "MGTabEditorViewController.h"

#import "../AssetUtils.h"
#import "../Shared/Navigation/MGTabConfiguration.h"
#import "../Shared/UI/MGChipBar.h"
#import "../Shared/UI/MGChipGlass.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Shared/UI/MGMediaChrome.h"
#import "../Shared/UI/MGSwitch.h"
#import "../Utils.h"

static CGFloat const MGTabEditorGlyphSize = 24.0;

typedef NS_ENUM(NSInteger, MGTabEditorSection) {
    MGTabEditorSectionTabs,
    MGTabEditorSectionBehavior,
    MGTabEditorSectionSingleTab,
    MGTabEditorSectionDiscard,
    MGTabEditorSectionReset,
    MGTabEditorSectionCount,
};

static UIImage *MGTabEditorGlyph(NSString *iconName) {
    UIImage *image = [MGAssetUtils instagramIconNamed:iconName pointSize:MGTabEditorGlyphSize];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - Preview

// A miniature, non-interactive tab bar. It is the whole point of this screen:
// every staged change is visible here before anything is written, so the user
// never has to restart Instagram to find out what a layout actually looks like.
@interface MGTabBarPreviewView : UIView
@property (nonatomic, strong) UIStackView *barStack;
@property (nonatomic, strong) UIView *headerStrip;
@property (nonatomic, strong) UIImageView *headerMessagesView;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation MGTabBarPreviewView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self)
        return nil;

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    card.layer.cornerRadius = 20.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:card];

    // Classic keeps Messages in the feed header rather than the bar, so the
    // preview grows a header strip to show where it lands.
    _headerStrip = [[UIView alloc] init];
    _headerStrip.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:_headerStrip];

    UIView *headerRule = [[UIView alloc] init];
    headerRule.backgroundColor = [MGUtils MGColor_InstagramSeparator];
    headerRule.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerStrip addSubview:headerRule];

    UIView *wordmark = [[UIView alloc] init];
    wordmark.backgroundColor = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.35];
    wordmark.layer.cornerRadius = 4.0;
    wordmark.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerStrip addSubview:wordmark];

    _headerMessagesView = [[UIImageView alloc] initWithImage:MGTabEditorGlyph(@"messages")];
    _headerMessagesView.contentMode = UIViewContentModeScaleAspectFit;
    _headerMessagesView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    _headerMessagesView.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerStrip addSubview:_headerMessagesView];

    _barStack = [[UIStackView alloc] init];
    _barStack.axis = UILayoutConstraintAxisHorizontal;
    _barStack.distribution = UIStackViewDistributionFillEqually;
    _barStack.alignment = UIStackViewAlignmentCenter;
    _barStack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:_barStack];

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = MGL(@"SETTINGS_TAB_EDITOR_NO_VISIBLE_TABS_TEXT");
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _emptyLabel.textColor = [MGUtils MGColor_InstagramTertiaryText];
    _emptyLabel.hidden = YES;
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:_emptyLabel];

    // The home indicator sells the illusion: without it the icon row reads as a
    // toolbar rather than the bottom of a phone screen.
    UIView *homeIndicator = [[UIView alloc] init];
    homeIndicator.backgroundColor = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.4];
    homeIndicator.layer.cornerRadius = 2.5;
    homeIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:homeIndicator];

    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.0],
        [card.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16.0],
        [card.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [card.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],

        [_headerStrip.topAnchor constraintEqualToAnchor:card.topAnchor],
        [_headerStrip.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [_headerStrip.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [_headerStrip.heightAnchor constraintEqualToConstant:44.0],

        [headerRule.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
        [headerRule.leadingAnchor constraintEqualToAnchor:_headerStrip.leadingAnchor],
        [headerRule.trailingAnchor constraintEqualToAnchor:_headerStrip.trailingAnchor],
        [headerRule.bottomAnchor constraintEqualToAnchor:_headerStrip.bottomAnchor],

        [wordmark.leadingAnchor constraintEqualToAnchor:_headerStrip.leadingAnchor constant:16.0],
        [wordmark.centerYAnchor constraintEqualToAnchor:_headerStrip.centerYAnchor constant:-2.0],
        [wordmark.widthAnchor constraintEqualToConstant:64.0],
        [wordmark.heightAnchor constraintEqualToConstant:8.0],

        [_headerMessagesView.trailingAnchor constraintEqualToAnchor:_headerStrip.trailingAnchor constant:-16.0],
        [_headerMessagesView.centerYAnchor constraintEqualToAnchor:wordmark.centerYAnchor],
        [_headerMessagesView.widthAnchor constraintEqualToConstant:MGTabEditorGlyphSize],
        [_headerMessagesView.heightAnchor constraintEqualToConstant:MGTabEditorGlyphSize],

        [_barStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:8.0],
        [_barStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-8.0],
        [_barStack.bottomAnchor constraintEqualToAnchor:homeIndicator.topAnchor constant:-10.0],
        [_barStack.heightAnchor constraintEqualToConstant:46.0],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:_barStack.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:_barStack.centerYAnchor],

        [homeIndicator.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [homeIndicator.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8.0],
        [homeIndicator.widthAnchor constraintEqualToConstant:110.0],
        [homeIndicator.heightAnchor constraintEqualToConstant:5.0],
    ]];

    return self;
}

- (UIView *)tabItemViewWithIcon:(NSString *)iconName selected:(BOOL)selected {
    UIView *container = [[UIView alloc] init];

    UIImageView *icon = [[UIImageView alloc] initWithImage:MGTabEditorGlyph(iconName)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = selected ? [MGUtils MGColor_InstagramPrimaryText]
                              : [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.55];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:icon];

    UIView *dot = [[UIView alloc] init];
    dot.backgroundColor = [MGUtils MGColor_InstagramBlue];
    dot.layer.cornerRadius = 2.5;
    dot.hidden = !selected;
    dot.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:dot];

    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:container.centerYAnchor constant:-4.0],
        [icon.widthAnchor constraintEqualToConstant:MGTabEditorGlyphSize],
        [icon.heightAnchor constraintEqualToConstant:MGTabEditorGlyphSize],
        [dot.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [dot.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:5.0],
        [dot.widthAnchor constraintEqualToConstant:5.0],
        [dot.heightAnchor constraintEqualToConstant:5.0],
    ]];
    return container;
}

- (void)configureWithItems:(NSArray<NSDictionary *> *)items showsHeaderStrip:(BOOL)showsHeaderStrip {
    self.headerStrip.hidden = !showsHeaderStrip;
    self.emptyLabel.hidden = items.count > 0;

    for (UIView *view in self.barStack.arrangedSubviews)
        [view removeFromSuperview];
    for (NSDictionary *item in items) {
        [self.barStack addArrangedSubview:[self tabItemViewWithIcon:item[@"icon"]
                                                           selected:[item[@"selected"] boolValue]]];
    }
}

@end

#pragma mark - Cell

@interface MGTabEditorCell : UITableViewCell
@property (nonatomic, strong) UIImageView *gripView;
@property (nonatomic, strong) UIButton *visibilityButton;
@property (nonatomic, strong) UIImageView *glyphView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation MGTabEditorCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self)
        return nil;

    self.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    UIView *selection = [[UIView alloc] init];
    selection.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    self.selectedBackgroundView = selection;

    // A plain image, not a control: the drag is owned by the table's drag
    // interaction, which only lifts a row when the gesture starts inside this
    // view's frame. Everything else on the row stays an ordinary tap target.
    _gripView = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"hamburger" pointSize:20.0]];
    _gripView.contentMode = UIViewContentModeCenter;
    _gripView.tintColor = [MGUtils MGColor_InstagramTertiaryText];
    [_gripView.widthAnchor constraintEqualToConstant:24.0].active = YES;

    _glyphView = [[UIImageView alloc] init];
    _glyphView.contentMode = UIViewContentModeScaleAspectFit;
    [_glyphView.widthAnchor constraintEqualToConstant:MGTabEditorGlyphSize].active = YES;
    [_glyphView.heightAnchor constraintEqualToConstant:MGTabEditorGlyphSize].active = YES;

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _titleLabel.adjustsFontForContentSizeCategory = YES;

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _statusLabel.adjustsFontForContentSizeCategory = YES;
    _statusLabel.textAlignment = NSTextAlignmentRight;
    _statusLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    _statusLabel.numberOfLines = 0;

    _visibilityButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _visibilityButton.adjustsImageWhenHighlighted = NO;
    _visibilityButton.userInteractionEnabled = NO; // The row owns the tap.
    [_visibilityButton.widthAnchor constraintEqualToConstant:24.0].active = YES;
    [_visibilityButton.heightAnchor constraintEqualToConstant:24.0].active = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        _gripView, _glyphView, _titleLabel, _statusLabel, _visibilityButton
    ]];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:stack];

    // The tab name never shrinks; a long status ("Replaces Messages tab") wraps
    // instead.
    [_titleLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_titleLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_statusLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_statusLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    for (UIView *view in @[ _gripView, _visibilityButton ]) {
        [view setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    }

    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
        [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11.0],
        [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11.0],
        [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:52.0],
    ]];

    return self;
}

// Generous horizontally, full height: a drag has to be easy to start without the
// grip stealing taps meant for the row.
- (BOOL)mg_pointStartsDrag:(CGPoint)point {
    if (self.gripView.hidden)
        return NO;
    CGRect area = [self convertRect:self.gripView.bounds fromView:self.gripView];
    area = CGRectInset(area, -14.0, -CGRectGetHeight(self.bounds));
    return CGRectContainsPoint(area, point);
}

@end

#pragma mark - Editor

@interface MGTabEditorViewController () <UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate,
                                         UITableViewDropDelegate, MGChipBarDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *headerContainer;
@property (nonatomic, strong) MGChipBar *layoutChipBar;
@property (nonatomic, strong) UILabel *layoutCaption;
@property (nonatomic, strong) MGTabBarPreviewView *previewView;

@property (nonatomic, copy) NSString *layoutMode;
@property (nonatomic, strong) NSMutableArray<NSString *> *order;
@property (nonatomic, strong) NSMutableSet<NSString *> *hidden;
@property (nonatomic, copy) NSString *launchTab;
@property (nonatomic, copy) NSString *swipeMode;
@property (nonatomic, copy) NSString *savedCarrier;
@property (nonatomic) BOOL hidesTabBarWhenSingle;
@property (nonatomic) BOOL showsInboxShortcut;
@property (nonatomic, strong) NSDictionary *persistedSnapshot;
@property (nonatomic) BOOL showsApplyItem;
@end

@implementation MGTabEditorViewController

- (instancetype)init {
    self = [super init];
    if (self)
        self.title = MGL(@"INTERFACE_TABS_TAB_EDITOR_TITLE");
    return self;
}

#pragma mark Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    MGMigrateTabConfigurationIfNeeded();
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    [self loadPersistedValues];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = self.view.backgroundColor;
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.dragDelegate = self;
    self.tableView.dropDelegate = self;
    [self.view addSubview:self.tableView];

    self.headerContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(self.view.bounds), 0)];

    self.layoutChipBar = [[MGChipBar alloc] init];
    self.layoutChipBar.delegate = self;
    self.layoutChipBar.distributesToFit = YES;
    [self.layoutChipBar setItems:@[ MGL(@"MENU_DEFAULT"), MGL(@"TAB_LAYOUT_CUSTOM"), MGL(@"SETTINGS_TAB_EDITOR_CLASSIC_TEXT") ] symbols:nil];
    self.layoutChipBar.selectedIndex = [self usesCustomLayout] ? 1 : ([self usesClassicLayout] ? 2 : 0);
    [self.headerContainer addSubview:self.layoutChipBar];

    self.layoutCaption = [[UILabel alloc] init];
    self.layoutCaption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.layoutCaption.adjustsFontForContentSizeCategory = YES;
    self.layoutCaption.textColor = [MGUtils MGColor_InstagramSecondaryText];
    self.layoutCaption.numberOfLines = 0;
    [self.headerContainer addSubview:self.layoutCaption];

    self.previewView = [[MGTabBarPreviewView alloc] initWithFrame:CGRectZero];
    [self.headerContainer addSubview:self.previewView];
    self.tableView.tableHeaderView = self.headerContainer;

    [self applyEditingState];
    [self refreshStagedUI];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // MGSetting retains its destination controller, so a second visit shows the
    // same object. Staged edits are kept across visits on purpose - leaving is
    // never destructive, so no gesture has to be blocked - but a configuration
    // changed elsewhere (account switch, settings import) wins over a stale one.
    if (self.isMovingToParentViewController && self.tableView) {
        NSDictionary *persisted = self.persistedSnapshot;
        [self loadPersistedValuesKeepingStagedEdits:[self isDirty] &&
                                                    [persisted isEqual:[self persistedValuesSnapshot]]];
        [self.tableView reloadData];
        [self applyEditingState];
        [self refreshStagedUI];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutPreviewHeader];
}

// Hand-laid out: a table header view is sized by its frame, so the height has to
// be known up front.
- (void)layoutPreviewHeader {
    if (!self.headerContainer)
        return;

    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0.0)
        return;

    CGFloat const margin = 20.0;
    CGFloat const chipHeight = 50.0;
    CGFloat captionWidth = width - margin * 2.0;

    self.layoutCaption.text = [self layoutCaptionText];
    CGSize captionSize = [self.layoutCaption sizeThatFits:CGSizeMake(captionWidth, CGFLOAT_MAX)];

    CGFloat y = 4.0;
    self.layoutChipBar.frame = CGRectMake(0, y, width, chipHeight);
    y += chipHeight + 4.0;

    CGFloat previewHeight = [self usesClassicLayout] ? 212.0 : 168.0;
    self.previewView.frame = CGRectMake(0, y, width, previewHeight);
    y += previewHeight;

    self.layoutCaption.frame = CGRectMake(margin, y, captionWidth, captionSize.height);
    y += captionSize.height + 10.0;

    CGRect frame = CGRectMake(0, 0, width, y);
    if (!CGRectEqualToRect(self.headerContainer.frame, frame)) {
        self.headerContainer.frame = frame;
        self.tableView.tableHeaderView = self.headerContainer;
    }
}

- (NSString *)layoutCaptionText {
    if ([self usesCustomLayout])
        return MGL(@"SETTINGS_TAB_EDITOR_ARRANGE_TAB_BAR_YOURSELF_ONLY_LAYOUT_CAN_HOLD_SAVED_TEXT");
    if ([self usesClassicLayout])
        return MGL(@"SETTINGS_TAB_EDITOR_INSTAGRAM_S_LEGACY_LAYOUT_MESSAGES_MOVES_FEED_HEADER_CREATE_MESSAGE");
    return MGL(@"SETTINGS_TAB_EDITOR_INSTAGRAM_DECIDES_ORDER_CAN_STILL_HIDE_TABS_CHOOSE_APP_TEXT");
}

#pragma mark State

- (BOOL)usesCustomLayout { return [self.layoutMode isEqualToString:MGTabLayoutCustom]; }
- (BOOL)usesClassicLayout { return [self.layoutMode isEqualToString:MGTabLayoutClassic]; }

// What is on disk right now, in the same shape as -snapshot, so a staged edit can
// be compared against it without disturbing what is staged.
- (NSDictionary *)persistedValuesSnapshot {
    NSMutableDictionary *hidden = [NSMutableDictionary dictionary];
    for (NSString *identifier in MGTabEditableIdentifiers()) {
        id value = MGPreferenceObjectForKey(MGTabHidePreferenceKey(identifier));
        hidden[identifier] = @([value respondsToSelector:@selector(boolValue)] && [value boolValue]);
    }
    id launch = MGPreferenceObjectForKey(@"interface_launch_tab");
    id swipe = MGPreferenceObjectForKey(@"interface_swipe_tabs");
    return @{
        @"layout" : MGNormalizedTabLayout(MGPreferenceObjectForKey(MGPrefTabLayout)),
        @"order" : MGNormalizeTabOrder(MGPreferenceObjectForKey(MGPrefCustomTabOrder)),
        @"hidden" : hidden,
        @"launch" : [launch isKindOfClass:[NSString class]] ? launch : @"default",
        @"swipe" : [swipe isKindOfClass:[NSString class]] ? swipe : @"default",
        @"saved" : MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier)),
        @"hidesBar" : @([self stagedBoolForKey:MGPrefHideTabBarWhenSingle fallback:NO]),
        @"inboxShortcut" : @([self stagedBoolForKey:MGPrefInboxHeaderShortcut fallback:YES]),
    };
}

- (void)loadPersistedValuesKeepingStagedEdits:(BOOL)keepStaged {
    if (keepStaged)
        return;
    [self loadPersistedValues];
}

- (void)loadPersistedValues {
    self.layoutMode = MGNormalizedTabLayout(MGPreferenceObjectForKey(MGPrefTabLayout));
    self.order = [MGNormalizeTabOrder(MGPreferenceObjectForKey(MGPrefCustomTabOrder)) mutableCopy];
    self.hidden = [NSMutableSet set];
    for (NSString *identifier in MGTabEditableIdentifiers()) {
        id value = MGPreferenceObjectForKey(MGTabHidePreferenceKey(identifier));
        if ([value respondsToSelector:@selector(boolValue)] && [value boolValue])
            [self.hidden addObject:identifier];
    }
    id launch = MGPreferenceObjectForKey(@"interface_launch_tab");
    self.launchTab = [launch isKindOfClass:[NSString class]] ? launch : @"default";
    id swipe = MGPreferenceObjectForKey(@"interface_swipe_tabs");
    self.swipeMode = [swipe isKindOfClass:[NSString class]] ? swipe : @"default";
    self.savedCarrier = MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier));
    self.hidesTabBarWhenSingle = [self stagedBoolForKey:MGPrefHideTabBarWhenSingle fallback:NO];
    self.showsInboxShortcut = [self stagedBoolForKey:MGPrefInboxHeaderShortcut fallback:YES];

    self.persistedSnapshot = [self snapshot];
    // A carrier whose tab was un-hidden elsewhere (or imported inconsistently)
    // no longer has a slot to borrow. Repairing it here is intentionally dirty.
    [self normalizeSavedCarrier];
    // A launch destination that was imported (or left behind) hidden is staged
    // back to Default. That is intentionally dirty: Apply repairs the stored
    // configuration instead of leaving a dead launch target in place.
    [self normalizeLaunchTab];
}

// Deliberately not -getBoolPref:, whose master-disable overlay would report a
// value the user never chose and Apply would then write back as if they had.
- (BOOL)stagedBoolForKey:(NSString *)key fallback:(BOOL)fallback {
    id value = MGPreferenceObjectForKey(key);
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

- (NSDictionary *)snapshot {
    NSMutableDictionary *hidden = [NSMutableDictionary dictionary];
    for (NSString *identifier in MGTabEditableIdentifiers())
        hidden[identifier] = @([self.hidden containsObject:identifier]);
    return @{
        @"layout" : self.layoutMode ?: MGTabLayoutDefault,
        @"order" : [self.order copy] ?: @[],
        @"hidden" : hidden,
        @"launch" : self.launchTab ?: @"default",
        @"swipe" : self.swipeMode ?: @"default",
        @"saved" : self.savedCarrier ?: MGTabSavedCarrierNone,
        @"hidesBar" : @(self.hidesTabBarWhenSingle),
        @"inboxShortcut" : @(self.showsInboxShortcut),
    };
}

- (BOOL)isDirty {
    return ![[self snapshot] isEqual:self.persistedSnapshot];
}

// How many navigable tabs the bar would still show. Only slots that exist in the
// current layout count, so hiding Classic's header-only Messages link never
// looks like it emptied the bar.
- (NSUInteger)visibleDestinationCount {
    NSUInteger count = 0;
    for (NSString *identifier in MGCanonicalTabIdentifiers()) {
        if (![self occupiesBarSlot:identifier])
            continue;
        if (![self.hidden containsObject:identifier])
            count++;
    }
    return count;
}

- (BOOL)occupiesBarSlot:(NSString *)identifier {
    return MGTabOccupiesBarSlot(identifier, self.layoutMode);
}

- (void)normalizeLaunchTab {
    NSString *identifier = MGTabIdentifierForLaunchPreference(self.launchTab);
    if (identifier && [self.hidden containsObject:identifier])
        self.launchTab = @"default";
}

// The rows shown in the Tabs section, in the order the user sees them.
- (NSArray<NSString *> *)rowIdentifiers {
    if ([self usesClassicLayout]) {
        // Classic is Instagram's own legacy topology: its order is fixed and the
        // Create launcher comes back as a tab. Messages is not listed at all -
        // it is the feed header link there, reachable by tapping it or by
        // swiping, so a visibility toggle for it would be a toggle for nothing.
        return @[ MGTabIdentifierFeed, MGTabIdentifierSearch, MGTabIdentifierCreate,
                  MGTabIdentifierClips, MGTabIdentifierProfile ];
    }
    if ([self usesCustomLayout])
        return self.order;
    return MGCanonicalTabIdentifiers();
}

- (BOOL)canReorderIdentifier:(NSString *)identifier {
    return [self usesCustomLayout] && [MGTabOrderableIdentifiers() containsObject:identifier];
}

- (NSString *)displayTitleForIdentifier:(NSString *)identifier {
    return MGTabTitle(identifier);
}

- (NSString *)displayIconForIdentifier:(NSString *)identifier {
    return MGTabIconName(identifier);
}

#pragma mark Saved slot

- (BOOL)savedEnabled {
    return ![self.savedCarrier isEqualToString:MGTabSavedCarrierNone];
}

// Saved has no surface of its own: it borrows a hidden bar slot. The first
// hidden candidate for the current layout is the one it takes, so the user never
// has to understand carriers to use the feature.
- (NSString *)availableSavedCarrier {
    for (NSString *identifier in MGTabSavedCarrierPreferenceForLayout(self.layoutMode)) {
        if ([self.hidden containsObject:identifier])
            return identifier;
    }
    return nil;
}

// Keeps the carrier pointing at a slot that is actually free in this layout.
// Showing a tab that Saved was borrowing (or switching to a layout where that
// tab owns no slot, as Messages does in Classic) silently hands the slot back
// instead of leaving two entries fighting over one surface.
- (void)normalizeSavedCarrier {
    if (![self savedEnabled])
        return;
    if (![self usesCustomLayout]) {
        self.savedCarrier = MGTabSavedCarrierNone;
        return;
    }
    if ([self.hidden containsObject:self.savedCarrier] && [self occupiesBarSlot:self.savedCarrier])
        return;
    self.savedCarrier = [self availableSavedCarrier] ?: MGTabSavedCarrierNone;
}

#pragma mark Chrome

// Apply is a prominent trailing bar item that appears only once something is
// staged, so the screen stays quiet until there is something to write.
- (void)refreshChrome {
    BOOL dirty = [self isDirty];
    if (dirty == self.showsApplyItem)
        return;
    self.showsApplyItem = dirty;

    UIBarButtonItem *apply = MGMediaChromeTopBarButtonItemWithStyle(@"check", self, @selector(applyTapped),
                                                                    UIBarButtonItemStyleDone,
                                                                    [MGUtils MGColor_InstagramBlue],
                                                                    MGL(@"SETTINGS_TAB_EDITOR_APPLY_RESTART_TEXT"));
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, dirty ? @[ apply ] : @[]);
}

- (void)applyEditingState {
    // Reordering is drag and drop anchored to each row's grip, so the table never
    // enters editing mode: rows stay tappable and the grip stays on the leading
    // edge instead of UIKit's fixed trailing reorder control.
    self.tableView.dragInteractionEnabled = [self usesCustomLayout];
}

// Re-renders the preview, the dirty affordances and the back-button override.
- (void)refreshStagedUI {
    self.layoutChipBar.selectedIndex = [self usesCustomLayout] ? 1 : ([self usesClassicLayout] ? 2 : 0);
    [self layoutPreviewHeader];

    BOOL custom = [self usesCustomLayout];
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSString *launchIdentifier = MGTabIdentifierForLaunchPreference(self.launchTab);
    NSString *firstVisible = nil;
    for (NSString *identifier in [self rowIdentifiers]) {
        NSString *icon = nil;
        if ([identifier isEqualToString:MGTabIdentifierSaved]) {
            if (![self savedEnabled] || !custom)
                continue;
            icon = MGTabIconName(MGTabIdentifierSaved);
        } else if ([self isIdentifierHidden:identifier]) {
            continue;
        } else {
            icon = [self displayIconForIdentifier:identifier];
        }
        if ([self usesClassicLayout] && [identifier isEqualToString:MGTabIdentifierDirect])
            continue; // Header, not a bar item.
        if (!firstVisible && ![identifier isEqualToString:MGTabIdentifierCreate])
            firstVisible = identifier;
        [items addObject:@{ @"icon" : icon, @"id" : identifier }];
    }
    // With no explicit launch tab Instagram opens the first destination, which is
    // what the preview should highlight.
    NSString *highlighted = launchIdentifier ?: firstVisible;
    NSMutableArray<NSDictionary *> *decorated = [NSMutableArray array];
    for (NSDictionary *item in items) {
        [decorated addObject:@{ @"icon" : item[@"icon"],
                                @"selected" : @([item[@"id"] isEqualToString:highlighted ?: @""]) }];
    }

    // Classic always keeps Messages in the feed header, so the strip goes with
    // the layout rather than with any toggle.
    BOOL showsHeaderStrip = [self usesClassicLayout];
    [UIView transitionWithView:self.previewView
                      duration:0.22
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{
                        [self.previewView configureWithItems:decorated showsHeaderStrip:showsHeaderStrip];
                    }
                    completion:nil];

    [self refreshChrome];
}

#pragma mark Table data

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MGTabEditorSectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
    case MGTabEditorSectionTabs: return (NSInteger)[self rowIdentifiers].count;
    case MGTabEditorSectionBehavior: return (NSInteger)[self behaviorRowKeys].count;
    case MGTabEditorSectionSingleTab: return (NSInteger)[self singleTabRowKeys].count;
    case MGTabEditorSectionDiscard: return 1;
    case MGTabEditorSectionReset: return 1;
    default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == MGTabEditorSectionTabs) return MGL(@"INTERFACE_TABS_HEADER");
    if (section == MGTabEditorSectionBehavior) return MGL(@"REELS_BEHAVIOR_HEADER");
    if (section == MGTabEditorSectionSingleTab) return MGL(@"SETTINGS_TAB_EDITOR_SINGLE_TAB_MODE_TEXT");
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == MGTabEditorSectionTabs) {
        NSMutableString *text = [NSMutableString stringWithString:MGL(@"TAB_EDITOR_HELP_TAP")];
        if ([self usesCustomLayout])
            [text appendString:MGL(@"TAB_EDITOR_HELP_DRAG")];
        [text appendString:MGL(@"TAB_EDITOR_HELP_LAST_VISIBLE")];
        if ([self usesClassicLayout]) {
            [text appendString:MGL(@"TAB_EDITOR_HELP_MESSAGES_CLASSIC")];
        }
        if ([self usesCustomLayout]) {
            [text appendString:MGL(@"TAB_EDITOR_HELP_SAVED_BORROWS")];
        }
        return text;
    }
    if (section == MGTabEditorSectionSingleTab) {
        NSString *single = [self singleVisibleTab];
        NSMutableString *text = [NSMutableString string];
        if (!single) {
            [text appendString:MGL(@"TAB_EDITOR_SINGLE_TAB_EXPLANATION")];
        } else if (MGSingleTabAllowsHidingTabBar(single)) {
            [text appendFormat:MGL(@"TAB_EDITOR_HELP_ONLY_LEFT"), MGTabTitle(single)];
            [text appendString:[single isEqualToString:MGTabIdentifierDirect]
                                   ? MGL(@"TAB_EDITOR_DIRECT_TAB_ACCESS")
                                   : MGL(@"TAB_EDITOR_FEED_TAB_ACCESS")];
        } else if ([single isEqualToString:MGTabIdentifierFeed]) {
            [text appendString:MGL(@"TAB_EDITOR_FEED_HEADER_REQUIRED")];
        } else {
            [text appendFormat:MGL(@"TAB_EDITOR_CANNOT_HIDE_FORMAT"), MGTabTitle(single)];
        }
        [text appendString:MGL(@"TAB_EDITOR_HEADER_BUTTON_DESC")];
        return text;
    }
    if (section == MGTabEditorSectionDiscard)
        return MGL(@"SETTINGS_TAB_EDITOR_LEAVING_SCREEN_KEEPS_CHANGES_STAGED_SO_CAN_COME_BACK_TEXT");
    if (section == MGTabEditorSectionReset)
        return MGL(@"SETTINGS_TAB_EDITOR_STAGES_INSTAGRAM_S_STOCK_LAYOUT_NOTHING_WRITTEN_UNTIL_APPLY_TEXT");
    return nil;
}

- (UITableViewCell *)baseCellWithStyle:(UITableViewCellStyle)style {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:nil];
    cell.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    cell.tintColor = [MGUtils MGColor_InstagramBlue];
    UIView *selection = [[UIView alloc] init];
    selection.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    cell.selectedBackgroundView = selection;
    cell.textLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
    cell.detailTextLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    return cell;
}

- (UIButton *)menuButtonWithTitle:(NSString *)title menu:(UIMenu *)menu {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.title = title;
    config.contentInsets = NSDirectionalEdgeInsetsMake(8, 8, 8, 8);
    config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 6.0;
    config.preferredSymbolConfigurationForImage =
        [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightBold];
    button.configuration = config;
    button.titleLabel.numberOfLines = 1;
    button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    button.tintColor = [MGUtils MGColor_InstagramSecondaryText];
    button.menu = menu;
    button.showsMenuAsPrimaryAction = YES;
    [button sizeToFit];
    return button;
}

- (void)chipBar:(MGChipBar *)bar didSelectIndex:(NSInteger)index {
    NSString *layout = index == 1 ? MGTabLayoutCustom : index == 2 ? MGTabLayoutClassic : MGTabLayoutDefault;
    if ([layout isEqualToString:self.layoutMode])
        return;
    self.layoutMode = layout;
    // Saved lives in the Custom layout only, and the layouts do not share bar
    // slots, so a carrier that was valid a moment ago may own nothing now.
    [self normalizeSavedCarrier];
    [self applyEditingState];
    [self.tableView reloadData];
    [self refreshStagedUI];
}

- (UITableViewCell *)tabCellForIdentifier:(NSString *)identifier {
    MGTabEditorCell *cell = [[MGTabEditorCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    BOOL isHidden = [self isIdentifierHidden:identifier];
    BOOL locked = [self isVisibilityLockedForIdentifier:identifier];

    UIImage *symbol = [MGAssetUtils instagramIconNamed:(isHidden ? @"circle" : @"circle_check_filled")
                                              pointSize:22.0];
    [cell.visibilityButton setImage:symbol forState:UIControlStateNormal];
    cell.visibilityButton.tintColor = (isHidden || locked) ? [MGUtils MGColor_InstagramTertiaryText]
                                                           : [MGUtils MGColor_InstagramBlue];
    cell.visibilityButton.accessibilityLabel = isHidden ? MGL(@"SETTINGS_TAB_EDITOR_SHOW_TAB_TEXT") : MGL(@"SETTINGS_TAB_EDITOR_HIDE_TAB_TEXT");

    cell.gripView.hidden = ![self canReorderIdentifier:identifier];
    cell.glyphView.image = MGTabEditorGlyph([self displayIconForIdentifier:identifier]);
    cell.glyphView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    cell.titleLabel.text = [self displayTitleForIdentifier:identifier];
    cell.titleLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];

    cell.statusLabel.text = [self statusTextForIdentifier:identifier];
    cell.glyphView.alpha = isHidden ? 0.4 : 1.0;
    cell.titleLabel.alpha = isHidden ? 0.4 : 1.0;
    return cell;
}

- (NSString *)statusTextForIdentifier:(NSString *)identifier {
    if ([identifier isEqualToString:MGTabIdentifierSaved]) {
        if (![self savedEnabled])
            return [self availableSavedCarrier] ? nil : MGL(@"SETTINGS_TAB_EDITOR_HIDE_TAB_FIRST_TEXT");
        return [NSString stringWithFormat:MGL(@"SETTINGS_TAB_EDITOR_REPLACES_VALUE_TAB_FORMAT"), MGTabTitle(self.savedCarrier)];
    }
    if ([self.hidden containsObject:identifier])
        return nil;
    if ([self usesClassicLayout] && [identifier isEqualToString:MGTabIdentifierDirect])
        return MGL(@"SETTINGS_TAB_EDITOR_FEED_HEADER_LINK_HEADER");
    if ([identifier isEqualToString:MGTabIdentifierCreate])
        return MGL(@"SETTINGS_TAB_EDITOR_OPENS_CAMERA_TEXT");
    NSString *launchIdentifier = MGTabIdentifierForLaunchPreference(self.launchTab);
    if (launchIdentifier && [launchIdentifier isEqualToString:identifier])
        return MGL(@"SETTINGS_TAB_EDITOR_OPENS_LAUNCH_TEXT");
    return nil;
}

// The single-tab rows only exist while the staged configuration actually leaves
// one tab, so they appear and disappear as the bar above them is edited.
- (NSString *)singleVisibleTab {
    return MGSingleVisibleTabIdentifier(self.layoutMode, self.hidden, self.savedCarrier);
}

- (NSArray<NSString *> *)behaviorRowKeys {
    return @[ @"launch", @"swipe" ];
}

// Always listed and disabled rather than removed: a row that vanishes while the
// bar above it is edited cannot be found again.
- (NSArray<NSString *> *)singleTabRowKeys {
    return @[ @"hideBar", @"inboxShortcut" ];
}

- (BOOL)isSingleTabRowEnabled:(NSString *)key {
    NSString *single = [self singleVisibleTab];
    if ([key isEqualToString:@"hideBar"])
        return single != nil && MGSingleTabAllowsHidingTabBar(single);
    return [single isEqualToString:MGTabIdentifierDirect];
}

- (UITableViewCell *)behaviorCellForRow:(NSInteger)row {
    UITableViewCell *cell = [self baseCellWithStyle:UITableViewCellStyleDefault];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray<NSString *> *keys = [self behaviorRowKeys];
    NSString *key = row < (NSInteger)keys.count ? keys[row] : nil;

    if ([key isEqualToString:@"launch"]) {
        NSString *identifier = MGTabIdentifierForLaunchPreference(self.launchTab);
        cell.textLabel.text = MGL(@"SETTINGS_TAB_EDITOR_LAUNCH_TAB_TEXT");
        cell.imageView.image = MGTabEditorGlyph(identifier ? [self displayIconForIdentifier:identifier] : @"home");
        cell.imageView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
        cell.accessoryView = [self menuButtonWithTitle:(identifier ? [self displayTitleForIdentifier:identifier] : MGL(@"MENU_DEFAULT"))
                                                  menu:[self launchMenu]];
    } else if ([key isEqualToString:@"swipe"]) {
        cell.textLabel.text = MGL(@"SETTINGS_TAB_EDITOR_SWIPE_BETWEEN_TABS_TEXT");
        cell.imageView.image = MGTabEditorGlyph(@"left_right");
        cell.imageView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
        NSString *title = [self.swipeMode isEqualToString:@"enabled"] ? @"On"
                        : [self.swipeMode isEqualToString:@"disabled"] ? @"Off" : @"Default";
        cell.accessoryView = [self menuButtonWithTitle:title menu:[self swipeMenu]];
    }
    return cell;
}

- (UITableViewCell *)singleTabCellForRow:(NSInteger)row {
    UITableViewCell *cell = [self baseCellWithStyle:UITableViewCellStyleDefault];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray<NSString *> *keys = [self singleTabRowKeys];
    NSString *key = row < (NSInteger)keys.count ? keys[row] : nil;
    if (!key)
        return cell;

    BOOL enabled = [self isSingleTabRowEnabled:key];
    BOOL hidesBar = [key isEqualToString:@"hideBar"];
    cell.textLabel.text = hidesBar ? MGL(@"SETTINGS_TAB_EDITOR_HIDE_TAB_BAR_TEXT") : MGL(@"SETTINGS_TAB_EDITOR_MESSAGES_HEADER_SHORTCUT_HEADER");
    cell.textLabel.textColor = enabled ? [MGUtils MGColor_InstagramPrimaryText]
                                       : [MGUtils MGColor_InstagramSecondaryText];
    cell.accessoryView = [self switchWithValue:(hidesBar ? self.hidesTabBarWhenSingle : self.showsInboxShortcut)
                                        action:(hidesBar ? @selector(hideTabBarSwitchChanged:)
                                                         : @selector(inboxShortcutSwitchChanged:))
                                       enabled:enabled];
    return cell;
}

- (UISwitch *)switchWithValue:(BOOL)value action:(SEL)action enabled:(BOOL)enabled {
    MGSwitch *toggle = [[MGSwitch alloc] init];
    toggle.on = value;
    toggle.enabled = enabled;
    [toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    return toggle;
}

- (void)hideTabBarSwitchChanged:(UISwitch *)toggle {
    self.hidesTabBarWhenSingle = toggle.isOn;
    [self refreshStagedUI];
}

- (void)inboxShortcutSwitchChanged:(UISwitch *)toggle {
    self.showsInboxShortcut = toggle.isOn;
    [self refreshStagedUI];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    switch (indexPath.section) {
    case MGTabEditorSectionTabs: {
        NSArray<NSString *> *identifiers = [self rowIdentifiers];
        if (indexPath.row >= (NSInteger)identifiers.count)
            return [self baseCellWithStyle:UITableViewCellStyleDefault];
        return [self tabCellForIdentifier:identifiers[indexPath.row]];
    }
    case MGTabEditorSectionBehavior:
        return [self behaviorCellForRow:indexPath.row];
    case MGTabEditorSectionSingleTab:
        return [self singleTabCellForRow:indexPath.row];
    default: {
        UITableViewCell *cell = [self baseCellWithStyle:UITableViewCellStyleDefault];
        BOOL discard = indexPath.section == MGTabEditorSectionDiscard;
        BOOL dirty = [self isDirty];
        cell.textLabel.text = discard ? MGL(@"SETTINGS_TAB_EDITOR_DISCARD_CHANGES_TEXT") : MGL(@"SETTINGS_TAB_EDITOR_RESET_INSTAGRAM_DEFAULT_TEXT");
        cell.textLabel.textColor = (discard && !dirty) ? [MGUtils MGColor_InstagramTertiaryText]
                                                       : [MGUtils MGColor_InstagramDestructive];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.selectionStyle = (discard && !dirty) ? UITableViewCellSelectionStyleNone
                                                  : UITableViewCellSelectionStyleDefault;
        return cell;
    }
    }
}

#pragma mark Table interaction

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == MGTabEditorSectionTabs) {
        NSArray<NSString *> *identifiers = [self rowIdentifiers];
        if (indexPath.row < (NSInteger)identifiers.count)
            [self toggleVisibilityForIdentifier:identifiers[indexPath.row]];
    } else if (indexPath.section == MGTabEditorSectionDiscard) {
        [self discardTapped];
    } else if (indexPath.section == MGTabEditorSectionReset) {
        [self stageDefaults];
    }
}

#pragma mark Reordering

// Only a lift that starts on the grip reorders. Anywhere else the touch stays a
// plain tap, which is what makes the rest of the row (and its controls) usable.
- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView
        itemsForBeginningDragSession:(id<UIDragSession>)session
                         atIndexPath:(NSIndexPath *)indexPath {
    if (![self usesCustomLayout] || indexPath.section != MGTabEditorSectionTabs)
        return @[];
    NSArray<NSString *> *identifiers = [self rowIdentifiers];
    if (indexPath.row >= (NSInteger)identifiers.count)
        return @[];
    MGTabEditorCell *cell = (MGTabEditorCell *)[tableView cellForRowAtIndexPath:indexPath];
    if (![cell isKindOfClass:[MGTabEditorCell class]] ||
        ![cell mg_pointStartsDrag:[session locationInView:cell]])
        return @[];

    NSString *identifier = identifiers[indexPath.row];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:identifier]];
    item.localObject = identifier;
    return @[ item ];
}

- (UITableViewDropProposal *)tableView:(UITableView *)tableView
                  dropSessionDidUpdate:(id<UIDropSession>)session
              withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
    if (![self usesCustomLayout] || destinationIndexPath.section != MGTabEditorSectionTabs)
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
    return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove
                                                           intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}

- (void)tableView:(UITableView *)tableView performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    id<UITableViewDropItem> item = coordinator.items.firstObject;
    NSString *identifier = item.dragItem.localObject;
    NSIndexPath *source = item.sourceIndexPath;
    NSIndexPath *destination = coordinator.destinationIndexPath
                                   ?: [NSIndexPath indexPathForRow:MAX((NSInteger)self.order.count - 1, 0)
                                                         inSection:MGTabEditorSectionTabs];
    if (![self usesCustomLayout] || !identifier || !source || destination.section != MGTabEditorSectionTabs)
        return;
    if (![self.order containsObject:identifier])
        return;

    [self.order removeObject:identifier];
    NSUInteger target = MIN((NSUInteger)destination.row, self.order.count);
    [self.order insertObject:identifier atIndex:target];

    [tableView performBatchUpdates:^{
        [tableView deleteRowsAtIndexPaths:@[ source ] withRowAnimation:UITableViewRowAnimationAutomatic];
        [tableView insertRowsAtIndexPaths:@[ destination ] withRowAnimation:UITableViewRowAnimationAutomatic];
    } completion:^(__unused BOOL finished) {
        // Status text ("Opens at launch", the Saved slot) is position-independent
        // but the moved row was rebuilt mid-drag, so refresh the section once.
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:MGTabEditorSectionTabs]
                 withRowAnimation:UITableViewRowAnimationNone];
    }];
    [coordinator dropItem:item.dragItem toRowAtIndexPath:destination];
    [self refreshStagedUI];
}

#pragma mark Actions

- (BOOL)isIdentifierHidden:(NSString *)identifier {
    if ([identifier isEqualToString:MGTabIdentifierSaved])
        return ![self savedEnabled];
    return [self.hidden containsObject:identifier];
}

// A row whose visibility cannot be flipped right now: the last reachable
// destination can never be hidden, and Saved cannot be shown while all five
// native tabs are visible, since it has no slot to borrow.
- (BOOL)isVisibilityLockedForIdentifier:(NSString *)identifier {
    if ([identifier isEqualToString:MGTabIdentifierSaved]) {
        // Turning Saved off is only refused when it is the last thing left: it
        // counts as a destination, so hiding the native tabs down to Saved alone
        // is allowed, and switching it off there would empty the bar.
        if ([self savedEnabled])
            return [self visibleDestinationCount] == 0;
        return ![self availableSavedCarrier];
    }
    if ([identifier isEqualToString:MGTabIdentifierCreate])
        return NO; // Create is a launcher, hiding it can never strand the user.
    if ([self.hidden containsObject:identifier])
        return NO;
    // Hiding the last native tab is still allowed while Saved is on: Saved is
    // itself a reachable destination and keeps the bar usable.
    return [self visibleDestinationCount] <= 1 && ![self savedEnabled];
}

// Reloading a section is what re-reads its footer, and what flickers, so the
// sections below the Tabs list are only reloaded when this changes.
- (NSDictionary *)editSignature {
    NSMutableArray *singleTab = [NSMutableArray array];
    for (NSString *key in [self singleTabRowKeys])
        [singleTab addObject:@([self isSingleTabRowEnabled:key])];
    [singleTab addObject:[self singleVisibleTab] ?: @""];
    NSMutableArray *launchable = [NSMutableArray array];
    for (NSString *identifier in MGCanonicalTabIdentifiers()) {
        if (![self.hidden containsObject:identifier])
            [launchable addObject:identifier];
    }
    return @{
        @(MGTabEditorSectionSingleTab) : singleTab,
        // The launch menu lists the visible tabs, so it goes stale when one is
        // hidden even though the chosen value has not changed.
        @(MGTabEditorSectionBehavior) : @[ self.launchTab ?: @"", self.swipeMode ?: @"", launchable ],
        @(MGTabEditorSectionDiscard) : @([self isDirty]),
    };
}

// A nil signature means the caller already applied its change and cannot say what
// it was, so its sections reload unconditionally.
- (void)reloadAfterEditFromSignature:(NSDictionary *)before {
    NSDictionary *after = [self editSignature];
    NSMutableIndexSet *sections = [NSMutableIndexSet indexSet];
    for (NSNumber *section in after) {
        if (!before || ![before[section] isEqual:after[section]])
            [sections addIndex:(NSUInteger)section.integerValue];
    }

    NSMutableArray<NSIndexPath *> *tabRows = [NSMutableArray array];
    NSUInteger rowCount = [self rowIdentifiers].count;
    for (NSUInteger row = 0; row < rowCount; row++)
        [tabRows addObject:[NSIndexPath indexPathForRow:(NSInteger)row inSection:MGTabEditorSectionTabs]];

    [UIView performWithoutAnimation:^{
        if (tabRows.count == (NSUInteger)[self.tableView numberOfRowsInSection:MGTabEditorSectionTabs])
            [self.tableView reloadRowsAtIndexPaths:tabRows withRowAnimation:UITableViewRowAnimationNone];
        else
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:MGTabEditorSectionTabs]
                          withRowAnimation:UITableViewRowAnimationNone];
        if (sections.count > 0)
            [self.tableView reloadSections:sections withRowAnimation:UITableViewRowAnimationNone];
    }];
}

- (void)toggleVisibilityForIdentifier:(NSString *)identifier {
    if ([self isVisibilityLockedForIdentifier:identifier]) {
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
        return;
    }

    NSDictionary *signature = [self editSignature];
    if ([identifier isEqualToString:MGTabIdentifierSaved]) {
        self.savedCarrier = [self savedEnabled] ? MGTabSavedCarrierNone : [self availableSavedCarrier];
    } else if ([self.hidden containsObject:identifier]) {
        [self.hidden removeObject:identifier];
    } else {
        [self.hidden addObject:identifier];
    }

    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self normalizeSavedCarrier];
    [self normalizeLaunchTab];
    [self reloadAfterEditFromSignature:signature];
    [self refreshStagedUI];
}

- (UIMenu *)launchMenu {
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    UIAction *defaultAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_DEFAULT")
                                                  image:nil
                                             identifier:nil
                                                handler:^(__unused UIAction *action) {
                                                    weakSelf.launchTab = @"default";
                                                    [weakSelf stagedValueChanged];
                                                }];
    defaultAction.state = [self.launchTab isEqualToString:@"default"] ? UIMenuElementStateOn : UIMenuElementStateOff;

    for (NSString *identifier in MGCanonicalTabIdentifiers()) {
        if ([self.hidden containsObject:identifier])
            continue;
        NSString *value = MGTabLaunchPreferenceValue(identifier);
        UIAction *action = [UIAction actionWithTitle:[self displayTitleForIdentifier:identifier]
                                               image:[MGAssetUtils menuIconNamed:[self displayIconForIdentifier:identifier]]
                                          identifier:nil
                                             handler:^(__unused UIAction *element) {
                                                 weakSelf.launchTab = value;
                                                 [weakSelf stagedValueChanged];
                                             }];
        action.state = [self.launchTab isEqualToString:value] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    UIMenu *tabs = [UIMenu menuWithTitle:@"" image:nil identifier:nil
                                 options:UIMenuOptionsDisplayInline children:actions];
    UIMenu *fallback = [UIMenu menuWithTitle:@"" image:nil identifier:nil
                                     options:UIMenuOptionsDisplayInline children:@[ defaultAction ]];
    return [UIMenu menuWithTitle:@"" children:@[ fallback, tabs ]];
}

- (UIMenu *)swipeMenu {
    __weak typeof(self) weakSelf = self;
    NSArray<NSArray<NSString *> *> *choices = @[ @[ MGL(@"MENU_DEFAULT"), @"default" ], @[ MGL(@"MENU_ON"), @"enabled" ], @[ MGL(@"MENU_OFF"), @"disabled" ] ];
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    NSMutableArray<UIMenuElement *> *fallback = [NSMutableArray array];
    for (NSArray<NSString *> *choice in choices) {
        NSString *value = choice[1];
        UIAction *action = [UIAction actionWithTitle:choice[0]
                                               image:nil
                                          identifier:nil
                                             handler:^(__unused UIAction *element) {
                                                 weakSelf.swipeMode = value;
                                                 [weakSelf stagedValueChanged];
                                             }];
        action.state = [self.swipeMode isEqualToString:value] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [([value isEqualToString:@"default"] ? fallback : actions) addObject:action];
    }
    UIMenu *choicesMenu = [UIMenu menuWithTitle:@"" image:nil identifier:nil
                                        options:UIMenuOptionsDisplayInline children:actions];
    UIMenu *fallbackMenu = [UIMenu menuWithTitle:@"" image:nil identifier:nil
                                         options:UIMenuOptionsDisplayInline children:fallback];
    return [UIMenu menuWithTitle:@"" children:@[ fallbackMenu, choicesMenu ]];
}

- (void)stagedValueChanged {
    [self normalizeLaunchTab];
    [self reloadAfterEditFromSignature:nil];
    [self refreshStagedUI];
}

- (void)stageDefaults {
    self.layoutMode = MGTabLayoutDefault;
    self.order = [MGNormalizeTabOrder(nil) mutableCopy];
    self.hidden = [NSMutableSet set];
    self.launchTab = @"default";
    self.swipeMode = @"default";
    self.savedCarrier = MGTabSavedCarrierNone;
    self.hidesTabBarWhenSingle = NO;
    self.showsInboxShortcut = YES;
    [self applyEditingState];
    [self.tableView reloadData];
    [self refreshStagedUI];
}

- (void)applyTapped {
    MGPreferenceSetObject(self.layoutMode, MGPrefTabLayout);
    MGPreferenceSetObject(MGNormalizeTabOrder(self.order), MGPrefCustomTabOrder);
    for (NSString *identifier in MGTabEditableIdentifiers())
        MGPreferenceSetObject(@([self.hidden containsObject:identifier]), MGTabHidePreferenceKey(identifier));
    MGPreferenceSetObject(self.launchTab, @"interface_launch_tab");
    MGPreferenceSetObject(self.swipeMode, @"interface_swipe_tabs");
    MGPreferenceSetObject(self.savedCarrier, MGPrefSavedTabCarrier);
    MGPreferenceSetObject(@(self.hidesTabBarWhenSingle), MGPrefHideTabBarWhenSingle);
    MGPreferenceSetObject(@(self.showsInboxShortcut), MGPrefInboxHeaderShortcut);
    // The restart prompt below can terminate the app, so the staged values have
    // to be on disk before it is presented.
    [NSUserDefaults.standardUserDefaults synchronize];

    self.persistedSnapshot = [self snapshot];
    [self refreshStagedUI];
    [MGUtils showRestartConfirmation];
}

- (void)discardTapped {
    if (![self isDirty])
        return;
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"SETTINGS_TAB_EDITOR_DISCARD_CHANGES_QUESTION")
                                                message:MGL(@"SETTINGS_TAB_EDITOR_TAB_LAYOUT_NOT_APPLIED_YET_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DISCARD")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [weakSelf loadPersistedValues];
                                                                                  [weakSelf applyEditingState];
                                                                                  [weakSelf.tableView reloadData];
                                                                                  [weakSelf refreshStagedUI];
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_KEEP_EDITING")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                ]];
}

@end
