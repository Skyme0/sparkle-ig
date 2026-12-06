#import "MGStrings.h"
#import "MGTabEditorViewController.h"
#import "MGPreferenceAvailability.h"
#import "MGPreferences.h"

#import "../AssetUtils.h"
#import "../Shared/Navigation/MGDestinations.h"
#import "../Shared/Navigation/MGTabConfiguration.h"
#import "MGNewBadges.h"
#import "../Shared/UI/MGChipBar.h"
#import "../Shared/UI/MGChipGlass.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Shared/UI/MGMediaChrome.h"
#import "../Shared/UI/MGSwitch.h"
#import "../Utils.h"
#import "../Features/Interface/MGNativeTabBar.h"
#import "../Shared/UI/MGFont.h"

static CGFloat const MGTabEditorGlyphSize = 24.0;

FOUNDATION_EXPORT BOOL MGLiquidGlassInstagramEnabled(void);
FOUNDATION_EXPORT void MGRefreshTabHolds(void);

NSString *const MGTabEditorNewItemHolds = @"tab_bar_hold_shortcuts";
// The interface_native_tab_bar defaults key, the seen identity the switch had
// as a settings row, so a user who already saw it there does not see it again.
NSString *const MGTabEditorNewItemSystemTabBar = @"interface_native_tab_bar";

typedef NS_ENUM(NSInteger, MGTabEditorSection) {
    MGTabEditorSectionTabs,
    MGTabEditorSectionHolds,
    MGTabEditorSectionBehavior,
    MGTabEditorSectionAppearance,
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
    [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote] to:_emptyLabel];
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

// The stored layout as the tab bar can build it: Classic reads as Default where
// it is not available, so opening the editor there stages no change by itself.
static NSString *MGTabEditorStoredLayout(void) {
    NSString *layout = MGNormalizedTabLayout(MGPreferenceObjectForKey(MGPrefTabLayout));
    if ([layout isEqualToString:MGTabLayoutClassic] && !MGTabClassicLayoutAvailable())
        return MGTabLayoutDefault;
    return layout;
}

#pragma mark - Column preview

// The system tab bar where it stands as a column on the trailing edge (a side
// vertical bar, as on a foldable): the status area on top, the feed header's
// create and notifications buttons that move into the column, the slot MartyGram's
// feed header button docks into under them, and the tab platter at the bottom
// with the selection lens. Tabs Instagram adds in wide layouts (Activity,
// Create) wear a dashed ring, matching the legend.
static CGFloat const MGColumnPreviewItemHeight = 34.0;
static CGFloat const MGColumnPreviewPlatterWidth = 46.0;
static CGFloat const MGColumnPreviewColumnWidth = 60.0;

@interface MGTabBarColumnPreviewView : UIView
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIView *column;
@property (nonatomic, strong) UIView *platter;
@property (nonatomic, strong) UIStackView *platterStack;
@property (nonatomic, strong) UIView *headerGroup;
@property (nonatomic, strong) UIView *headerCreateItem;
@property (nonatomic, strong) NSLayoutConstraint *headerItemsHeight;
@property (nonatomic, strong) NSLayoutConstraint *headerSlotBelowGroup;
@property (nonatomic, strong) NSLayoutConstraint *headerSlotBelowStatus;
@property (nonatomic, strong) UIView *headerSlot;
@property (nonatomic, strong) CAShapeLayer *headerSlotRing;
@property (nonatomic, strong) UIImageView *headerMessagesView;
@property (nonatomic, strong) UIStackView *legend;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation MGTabBarColumnPreviewView

+ (CGFloat)preferredHeightForItemCount:(NSUInteger)count showsLegend:(BOOL)showsLegend {
    CGFloat platter = MAX((CGFloat)count, 1.0) * MGColumnPreviewItemHeight + 12.0;
    // Card insets, status area, header group, header slot and the gap above the platter.
    return 4.0 + 16.0 + 12.0 + 34.0 + (2.0 * MGColumnPreviewItemHeight + 12.0 + 8.0) + 40.0 + 14.0 + platter + 12.0 +
           (showsLegend ? 26.0 : 0.0);
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self)
        return nil;

    UIColor *placeholder = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.10];

    _card = [[UIView alloc] init];
    _card.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    _card.layer.cornerRadius = 20.0;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_card];

    // The screen beside the column, sketched: a header line and a post.
    UIView *wordmark = [[UIView alloc] init];
    wordmark.backgroundColor = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.35];
    wordmark.layer.cornerRadius = 4.0;
    wordmark.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:wordmark];

    _headerMessagesView = [[UIImageView alloc] initWithImage:MGTabEditorGlyph(@"messages")];
    _headerMessagesView.contentMode = UIViewContentModeScaleAspectFit;
    _headerMessagesView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    _headerMessagesView.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_headerMessagesView];

    UIView *post = [[UIView alloc] init];
    post.backgroundColor = placeholder;
    post.layer.cornerRadius = 12.0;
    post.layer.cornerCurve = kCACornerCurveContinuous;
    post.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:post];

    _column = [[UIView alloc] init];
    _column.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_column];

    UILabel *clock = [[UILabel alloc] init];
    clock.text = @"9:41";
    clock.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold]; // mg-font-fixed: drawn to the miniature phone preview scale
    clock.textColor = [MGUtils MGColor_InstagramPrimaryText];
    clock.isAccessibilityElement = NO;
    UIImageView *signal = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"wifi"]];
    signal.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    signal.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightSemibold];
    UIStackView *status = [[UIStackView alloc] initWithArrangedSubviews:@[ clock, signal ]];
    status.axis = UILayoutConstraintAxisVertical;
    status.alignment = UIStackViewAlignmentCenter;
    status.spacing = 3.0;
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [_column addSubview:status];

    // Instagram's own header items in the column, one glass group.
    _headerGroup = [[UIView alloc] init];
    _headerGroup.backgroundColor = [[MGUtils MGColor_InstagramPrimaryText] colorWithAlphaComponent:0.07];
    _headerGroup.layer.cornerRadius = MGColumnPreviewPlatterWidth / 2.0;
    _headerGroup.layer.cornerCurve = kCACornerCurveContinuous;
    _headerGroup.translatesAutoresizingMaskIntoConstraints = NO;
    [_column addSubview:_headerGroup];
    _headerCreateItem = [self itemViewWithIcon:MGTabIconName(MGTabIdentifierCreate) selected:NO addedByInstagram:NO];
    UIStackView *headerItems = [[UIStackView alloc] initWithArrangedSubviews:@[
        _headerCreateItem,
        [self itemViewWithIcon:@"heart" selected:NO addedByInstagram:NO],
    ]];
    headerItems.axis = UILayoutConstraintAxisVertical;
    headerItems.distribution = UIStackViewDistributionFillEqually;
    headerItems.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerGroup addSubview:headerItems];

    _headerSlot = [[UIView alloc] init];
    _headerSlot.translatesAutoresizingMaskIntoConstraints = NO;
    _headerSlot.layer.cornerRadius = 17.0;
    _headerSlotRing = [CAShapeLayer layer];
    _headerSlotRing.fillColor = UIColor.clearColor.CGColor;
    _headerSlotRing.lineWidth = 1.0;
    _headerSlotRing.lineDashPattern = @[ @3, @3 ];
    [_headerSlot.layer addSublayer:_headerSlotRing];
    [_column addSubview:_headerSlot];

    _platter = [[UIView alloc] init];
    _platter.backgroundColor = [[MGUtils MGColor_InstagramPrimaryText] colorWithAlphaComponent:0.07];
    _platter.layer.cornerRadius = MGColumnPreviewPlatterWidth / 2.0;
    _platter.layer.cornerCurve = kCACornerCurveContinuous;
    _platter.translatesAutoresizingMaskIntoConstraints = NO;
    [_column addSubview:_platter];

    _platterStack = [[UIStackView alloc] init];
    _platterStack.axis = UILayoutConstraintAxisVertical;
    _platterStack.distribution = UIStackViewDistributionFillEqually;
    _platterStack.alignment = UIStackViewAlignmentFill;
    _platterStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_platter addSubview:_platterStack];

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = MGL(@"SETTINGS_TAB_EDITOR_NO_VISIBLE_TABS_TEXT");
    [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote] to:_emptyLabel];
    _emptyLabel.textColor = [MGUtils MGColor_InstagramTertiaryText];
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.hidden = YES;
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_emptyLabel];

    UIView *legendRing = [self instagramRingView];
    UILabel *legendLabel = [[UILabel alloc] init];
    legendLabel.text = MGL(@"SETTINGS_TAB_EDITOR_PREVIEW_ADDED_BY_INSTAGRAM_LABEL");
    legendLabel.font = [MGFont fontForStyle:MGFontStyleCaption1];
    legendLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    _legend = [[UIStackView alloc] initWithArrangedSubviews:@[ legendRing, legendLabel ]];
    _legend.axis = UILayoutConstraintAxisHorizontal;
    _legend.alignment = UIStackViewAlignmentCenter;
    _legend.spacing = 8.0;
    _legend.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_legend];

    _headerItemsHeight = [headerItems.heightAnchor constraintEqualToConstant:2.0 * MGColumnPreviewItemHeight];
    _headerItemsHeight.active = YES;
    _headerSlotBelowGroup = [_headerSlot.topAnchor constraintEqualToAnchor:_headerGroup.bottomAnchor constant:10.0];
    _headerSlotBelowStatus = [_headerSlot.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:8.0];
    _headerSlotBelowGroup.active = YES;

    [NSLayoutConstraint activateConstraints:@[
        [_card.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.0],
        [_card.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16.0],
        [_card.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [_card.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],

        [_column.topAnchor constraintEqualToAnchor:_card.topAnchor constant:12.0],
        [_column.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-12.0],
        [_column.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-6.0],
        [_column.widthAnchor constraintEqualToConstant:MGColumnPreviewColumnWidth],

        [status.topAnchor constraintEqualToAnchor:_column.topAnchor],
        [status.centerXAnchor constraintEqualToAnchor:_column.centerXAnchor],
        [status.heightAnchor constraintEqualToConstant:30.0],

        [_headerGroup.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:8.0],
        [_headerGroup.centerXAnchor constraintEqualToAnchor:_column.centerXAnchor],
        [_headerGroup.widthAnchor constraintEqualToConstant:MGColumnPreviewPlatterWidth],
        [headerItems.topAnchor constraintEqualToAnchor:_headerGroup.topAnchor constant:6.0],
        [headerItems.bottomAnchor constraintEqualToAnchor:_headerGroup.bottomAnchor constant:-6.0],
        [headerItems.leadingAnchor constraintEqualToAnchor:_headerGroup.leadingAnchor],
        [headerItems.trailingAnchor constraintEqualToAnchor:_headerGroup.trailingAnchor],

        [_headerSlot.centerXAnchor constraintEqualToAnchor:_column.centerXAnchor],
        [_headerSlot.widthAnchor constraintEqualToConstant:34.0],
        [_headerSlot.heightAnchor constraintEqualToConstant:34.0],

        [_platter.bottomAnchor constraintEqualToAnchor:_column.bottomAnchor],
        [_platter.centerXAnchor constraintEqualToAnchor:_column.centerXAnchor],
        [_platter.widthAnchor constraintEqualToConstant:MGColumnPreviewPlatterWidth],
        [_platter.topAnchor constraintGreaterThanOrEqualToAnchor:_headerSlot.bottomAnchor constant:14.0],

        [_platterStack.topAnchor constraintEqualToAnchor:_platter.topAnchor constant:6.0],
        [_platterStack.bottomAnchor constraintEqualToAnchor:_platter.bottomAnchor constant:-6.0],
        [_platterStack.leadingAnchor constraintEqualToAnchor:_platter.leadingAnchor],
        [_platterStack.trailingAnchor constraintEqualToAnchor:_platter.trailingAnchor],

        [wordmark.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:16.0],
        [wordmark.topAnchor constraintEqualToAnchor:_card.topAnchor constant:24.0],
        [wordmark.widthAnchor constraintEqualToConstant:64.0],
        [wordmark.heightAnchor constraintEqualToConstant:8.0],

        [_headerMessagesView.trailingAnchor constraintEqualToAnchor:_column.leadingAnchor constant:-12.0],
        [_headerMessagesView.centerYAnchor constraintEqualToAnchor:wordmark.centerYAnchor],
        [_headerMessagesView.widthAnchor constraintEqualToConstant:MGTabEditorGlyphSize],
        [_headerMessagesView.heightAnchor constraintEqualToConstant:MGTabEditorGlyphSize],

        [post.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:16.0],
        [post.trailingAnchor constraintEqualToAnchor:_column.leadingAnchor constant:-12.0],
        [post.topAnchor constraintEqualToAnchor:wordmark.bottomAnchor constant:22.0],
        [post.bottomAnchor constraintEqualToAnchor:_legend.topAnchor constant:-12.0],

        [_legend.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:16.0],
        [_legend.trailingAnchor constraintLessThanOrEqualToAnchor:_column.leadingAnchor constant:-8.0],
        [_legend.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-14.0],

        [_emptyLabel.centerYAnchor constraintEqualToAnchor:_platter.centerYAnchor],
        [_emptyLabel.trailingAnchor constraintEqualToAnchor:_column.leadingAnchor constant:-8.0],
        [_emptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_card.leadingAnchor constant:16.0],
    ]];
    return self;
}

- (UIView *)instagramRingView {
    UIView *ring = [[UIView alloc] init];
    ring.translatesAutoresizingMaskIntoConstraints = NO;
    [ring.widthAnchor constraintEqualToConstant:14.0].active = YES;
    [ring.heightAnchor constraintEqualToConstant:14.0].active = YES;
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.5, 0.5, 13.0, 13.0)].CGPath;
    shape.fillColor = UIColor.clearColor.CGColor;
    shape.strokeColor = [MGUtils MGColor_InstagramSecondaryText].CGColor;
    shape.lineWidth = 1.0;
    shape.lineDashPattern = @[ @2, @2 ];
    [ring.layer addSublayer:shape];
    return ring;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.headerSlotRing.frame = self.headerSlot.bounds;
    self.headerSlotRing.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(self.headerSlot.bounds, 0.5, 0.5)].CGPath;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    // Layer colors do not follow the appearance by themselves.
    self.headerSlotRing.strokeColor = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.6].CGColor;
}

- (UIView *)itemViewWithIcon:(NSString *)iconName selected:(BOOL)selected addedByInstagram:(BOOL)addedByInstagram {
    UIView *container = [[UIView alloc] init];
    if (selected) {
        // The lens: UIKit's selection on the column platter.
        UIView *lens = [[UIView alloc] init];
        lens.backgroundColor = [[MGUtils MGColor_InstagramPrimaryText] colorWithAlphaComponent:0.12];
        lens.layer.cornerRadius = 17.0;
        lens.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:lens];
        [NSLayoutConstraint activateConstraints:@[
            [lens.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
            [lens.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
            [lens.widthAnchor constraintEqualToConstant:40.0],
            [lens.heightAnchor constraintEqualToConstant:34.0],
        ]];
    }
    if (addedByInstagram) {
        UIView *ring = [[UIView alloc] init];
        ring.translatesAutoresizingMaskIntoConstraints = NO;
        CAShapeLayer *shape = [CAShapeLayer layer];
        shape.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.5, 0.5, 29.0, 29.0)].CGPath;
        shape.fillColor = UIColor.clearColor.CGColor;
        shape.strokeColor = [MGUtils MGColor_InstagramSecondaryText].CGColor;
        shape.lineWidth = 1.0;
        shape.lineDashPattern = @[ @2, @2 ];
        [ring.layer addSublayer:shape];
        [container addSubview:ring];
        [NSLayoutConstraint activateConstraints:@[
            [ring.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
            [ring.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
            [ring.widthAnchor constraintEqualToConstant:30.0],
            [ring.heightAnchor constraintEqualToConstant:30.0],
        ]];
    }
    UIImageView *icon = [[UIImageView alloc] initWithImage:[[MGAssetUtils instagramIconNamed:iconName pointSize:20.0]
                                                               imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = selected ? [MGUtils MGColor_InstagramPrimaryText]
                              : [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:addedByInstagram ? 0.55 : 0.8];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:icon];
    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:20.0],
        [icon.heightAnchor constraintEqualToConstant:20.0],
    ]];
    return container;
}

- (void)configureWithItems:(NSArray<NSDictionary *> *)items
          showsHeaderStrip:(BOOL)showsHeaderStrip
         headerButtonShown:(BOOL)headerButtonShown
       headerItemsInColumn:(BOOL)headerItemsInColumn {
    self.headerMessagesView.hidden = !showsHeaderStrip;
    // Classic puts the create button in the tab bar, leaving the heart here.
    self.headerCreateItem.hidden = showsHeaderStrip;
    self.headerItemsHeight.constant = (showsHeaderStrip ? 1.0 : 2.0) * MGColumnPreviewItemHeight;
    // Where Instagram makes those header items tabs instead, the slot moves up.
    self.headerGroup.hidden = !headerItemsInColumn;
    self.headerSlotBelowGroup.active = NO;
    self.headerSlotBelowStatus.active = NO;
    (headerItemsInColumn ? self.headerSlotBelowGroup : self.headerSlotBelowStatus).active = YES;
    self.emptyLabel.hidden = items.count > 0;
    self.platter.hidden = items.count == 0;
    self.headerSlot.backgroundColor = headerButtonShown ? [[MGUtils MGColor_InstagramPrimaryText] colorWithAlphaComponent:0.12]
                                                        : UIColor.clearColor;
    self.headerSlotRing.strokeColor = [[MGUtils MGColor_InstagramSecondaryText] colorWithAlphaComponent:0.6].CGColor;
    BOOL anyInstagram = NO;
    for (UIView *view in self.platterStack.arrangedSubviews)
        [view removeFromSuperview];
    for (NSDictionary *item in items) {
        BOOL added = [item[@"instagram"] boolValue];
        anyInstagram = anyInstagram || added;
        [self.platterStack addArrangedSubview:[self itemViewWithIcon:item[@"icon"]
                                                            selected:[item[@"selected"] boolValue]
                                                    addedByInstagram:added]];
    }
    for (NSLayoutConstraint *constraint in self.platterStack.constraints) {
        if (constraint.firstAttribute == NSLayoutAttributeHeight && constraint.firstItem == self.platterStack)
            constraint.active = NO;
    }
    [self.platterStack.heightAnchor constraintEqualToConstant:MAX((CGFloat)items.count, 1.0) * MGColumnPreviewItemHeight].active = YES;
    self.legend.hidden = !anyInstagram;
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
    _titleLabel.font = [MGFont fontForStyle:MGFontStyleBody];
    _titleLabel.adjustsFontForContentSizeCategory = YES;

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [MGFont fontForStyle:MGFontStyleSubheadline];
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
@property (nonatomic, strong) MGTabBarColumnPreviewView *columnPreviewView;

@property (nonatomic, copy) NSString *layoutMode;
@property (nonatomic, strong) NSMutableArray<NSString *> *order;
@property (nonatomic, strong) NSMutableSet<NSString *> *hidden;
@property (nonatomic, copy) NSString *launchTab;
@property (nonatomic, copy) NSString *swipeMode;
@property (nonatomic, copy) NSString *savedCarrier;
@property (nonatomic) BOOL hidesTabBarWhenSingle;
@property (nonatomic) BOOL showsInboxShortcut;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *holds;
@property (nonatomic) BOOL nativeTabBar;
/// The edit signature the table was last drawn from, so a change reloads only
/// the sections it actually touched.
@property (nonatomic, copy) NSDictionary *shownSignature;
@property (nonatomic, copy) NSString *tabBarMode;
@property (nonatomic, copy) NSString *glassMode;
@property (nonatomic, strong) NSDictionary *persistedSnapshot;
@property (nonatomic) BOOL showsApplyItem;
@property (nonatomic) NSUInteger previewItemCount;
@property (nonatomic, copy) NSArray *lastPreviewSignature;
@property (nonatomic) BOOL previewShowsLegend;
@end

@implementation MGTabEditorViewController

- (instancetype)init {
    self = [super init];
    if (self)
        self.title = MGL(@"INTERFACE_TAB_BAR_TITLE");
    return self;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    MGNewBadgesMarkItemsSeen(@[ MGTabEditorNewItemHolds, MGTabEditorNewItemSystemTabBar ], self);
}

#pragma mark Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    MGMigrateTabConfigurationIfNeeded();
    MGLog(@"TabBar", @"[MartyGram] Tab editor: systemBarInUse=%d switch=%d instagramChoseSystemBar=%d classicAvailable=%d",
           MGSystemTabBarInUse(), [MGUtils getBoolPref:kMGPrefInterfaceNativeTabBar],
           MGSystemTabBarChosenByInstagram(), MGTabClassicLayoutAvailable());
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
    // Classic is not offered on a foldable (see MGTabClassicLayoutAvailable).
    NSMutableArray<NSString *> *layoutTitles = [@[ MGL(@"MENU_DEFAULT"), MGL(@"TAB_LAYOUT_CUSTOM") ] mutableCopy];
    if (MGTabClassicLayoutAvailable())
        [layoutTitles addObject:MGL(@"SETTINGS_TAB_EDITOR_CLASSIC_TEXT")];
    [self.layoutChipBar setItems:layoutTitles symbols:nil];
    self.layoutChipBar.selectedIndex = [self usesCustomLayout] ? 1 : ([self usesClassicLayout] ? 2 : 0);
    [self.headerContainer addSubview:self.layoutChipBar];

    self.layoutCaption = [[UILabel alloc] init];
    self.layoutCaption.font = [MGFont fontForStyle:MGFontStyleFootnote];
    self.layoutCaption.adjustsFontForContentSizeCategory = YES;
    self.layoutCaption.textColor = [MGUtils MGColor_InstagramSecondaryText];
    self.layoutCaption.numberOfLines = 0;
    [self.headerContainer addSubview:self.layoutCaption];

    self.previewView = [[MGTabBarPreviewView alloc] initWithFrame:CGRectZero];
    [self.headerContainer addSubview:self.previewView];
    self.columnPreviewView = [[MGTabBarColumnPreviewView alloc] initWithFrame:CGRectZero];
    self.columnPreviewView.hidden = YES;
    [self.headerContainer addSubview:self.columnPreviewView];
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
        [self reloadTableData];
        [self applyEditingState];
        [self refreshStagedUI];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutPreviewHeader];
}

// Folding, unfolding or resizing changes which bar the preview has to draw.
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.tableView && previousTraitCollection.horizontalSizeClass != self.traitCollection.horizontalSizeClass) {
        [self reloadTableData];
        [self refreshStagedUI];
    }
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    if (self.tableView && [self previewUsesColumn] != !self.columnPreviewView.hidden)
        [self refreshStagedUI];
}

#pragma mark Bar shape

// The preview draws the bar this screen's own geometry implies, never the
// device model. The system tab bar stands as a column on the trailing edge
// where the window gives that edge a side bar's inset (more than the leading
// one: a landscape iPhone's insets are symmetric); everywhere else it is a
// bottom bar like Instagram's own.
- (BOOL)previewUsesColumn {
    if (!MGSystemTabBarInUse())
        return NO;
    UIEdgeInsets insets = self.view.safeAreaInsets;
    BOOL rightToLeft = self.view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat trailing = rightToLeft ? insets.left : insets.right;
    CGFloat leading = rightToLeft ? insets.right : insets.left;
    return trailing > leading + 20.0;
}

// In regular width the system bar shows Instagram's wide topology: Activity and
// Create become tabs, and Classic stops applying.
- (BOOL)previewIsRegularWidth {
    return MGSystemTabBarInUse() && self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular;
}

// Hand-laid out: a table header view is sized by its frame, so the height has to
// be known up front.
- (void)layoutPreviewHeader {
    if (!self.headerContainer)
        return;

    // The rows sit on the table's layout margins, which already absorb a side
    // column's safe-area inset. The chips and preview card are drawn 16pt
    // inside their frames, so these frames reach 16pt past the margins to line
    // their edges up with the rows.
    UIEdgeInsets margins = self.tableView.layoutMargins;
    CGFloat const contentInset = 16.0;
    CGFloat fullWidth = CGRectGetWidth(self.tableView.bounds);
    CGFloat x = MAX(0.0, margins.left - contentInset);
    CGFloat width = fullWidth - x - MAX(0.0, margins.right - contentInset);
    if (width <= 0.0)
        return;

    CGFloat const margin = 20.0;
    CGFloat const chipHeight = 50.0;
    CGFloat captionWidth = width - margin * 2.0;

    self.layoutCaption.text = [self layoutCaptionText];
    CGSize captionSize = [self.layoutCaption sizeThatFits:CGSizeMake(captionWidth, CGFLOAT_MAX)];

    CGFloat y = 4.0;
    self.layoutChipBar.frame = CGRectMake(x, y, width, chipHeight);
    y += chipHeight + 4.0;

    BOOL column = [self previewUsesColumn];
    self.previewView.hidden = column;
    self.columnPreviewView.hidden = !column;
    CGFloat previewHeight;
    if (column) {
        CGRect frame = [self columnPreviewFrameInAvailableWidth:width];
        self.columnPreviewView.frame = CGRectOffset(frame, x, y);
        previewHeight = CGRectGetHeight(frame);
    } else {
        previewHeight = [self usesClassicLayout] && ![self previewIsRegularWidth] ? 212.0 : 168.0;
        self.previewView.frame = CGRectMake(x, y, width, previewHeight);
    }
    y += previewHeight;

    self.layoutCaption.frame = CGRectMake(x + margin, y, captionWidth, captionSize.height);
    y += captionSize.height + 10.0;

    CGRect frame = CGRectMake(0, 0, fullWidth, y);
    if (!CGRectEqualToRect(self.headerContainer.frame, frame)) {
        self.headerContainer.frame = frame;
        self.tableView.tableHeaderView = self.headerContainer;
    }
}

// The column preview is a miniature of the window it describes, so its card takes
// the window's aspect ratio: portrait when folded, landscape when open. It is
// as tall as its contents need, grows toward the window's shape up to about half
// the window's height so the rows stay in reach, and is centered when that
// leaves it narrower than the table.
- (CGRect)columnPreviewFrameInAvailableWidth:(CGFloat)availableWidth {
    CGFloat const horizontalInset = 32.0; // The card sits 16pt inside the view on each side.
    CGFloat const verticalInset = 20.0;   // 4pt above the card, 16pt below.
    CGFloat contentHeight = [MGTabBarColumnPreviewView preferredHeightForItemCount:MAX(self.previewItemCount, (NSUInteger)1)
                                                                        showsLegend:self.previewShowsLegend];
    CGFloat minCardHeight = contentHeight - verticalInset;
    CGFloat maxCardWidth = availableWidth - horizontalInset;

    CGSize window = self.view.window ? self.view.window.bounds.size : self.view.bounds.size;
    if (maxCardWidth <= 0.0 || window.width <= 0.0 || window.height <= 0.0)
        return CGRectMake(0.0, 0.0, availableWidth, contentHeight);
    CGFloat aspect = window.width / window.height;

    CGFloat cardHeight = MIN(maxCardWidth / aspect, window.height * 0.5);
    cardHeight = MAX(cardHeight, minCardHeight);
    CGFloat cardWidth = MIN(maxCardWidth, round(cardHeight * aspect));
    CGFloat viewWidth = cardWidth + horizontalInset;
    return CGRectMake(round((availableWidth - viewWidth) / 2.0), 0.0, viewWidth, round(cardHeight) + verticalInset);
}

- (NSString *)layoutCaptionText {
    NSString *text;
    if ([self usesCustomLayout])
        text = MGL(@"SETTINGS_TAB_EDITOR_ARRANGE_TAB_BAR_YOURSELF_ONLY_LAYOUT_CAN_HOLD_SAVED_TEXT");
    else if ([self usesClassicLayout])
        text = MGL(@"SETTINGS_TAB_EDITOR_INSTAGRAM_S_LEGACY_LAYOUT_MESSAGES_MOVES_FEED_HEADER_CREATE_MESSAGE");
    else
        text = MGL(@"SETTINGS_TAB_EDITOR_INSTAGRAM_DECIDES_ORDER_CAN_STILL_HIDE_TABS_CHOOSE_APP_TEXT");
    if (!MGTabClassicLayoutAvailable())
        text = [NSString stringWithFormat:@"%@ %@", text, MGL(@"TAB_EDITOR_CLASSIC_FOLDABLE_UNAVAILABLE_TEXT")];
    return text;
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
        @"layout" : MGTabEditorStoredLayout(),
        @"order" : MGNormalizeTabOrder(MGPreferenceObjectForKey(MGPrefCustomTabOrder)),
        @"hidden" : hidden,
        @"launch" : [launch isKindOfClass:[NSString class]] ? launch : @"default",
        @"swipe" : [swipe isKindOfClass:[NSString class]] ? swipe : @"default",
        @"saved" : MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier)),
        @"hidesBar" : @([self stagedBoolForKey:MGPrefHideTabBarWhenSingle fallback:NO]),
        @"inboxShortcut" : @([self stagedBoolForKey:MGPrefInboxHeaderShortcut fallback:YES]),
        @"holds" : [self persistedHolds],
        @"nativeTabBar" : @([self stagedBoolForKey:kMGPrefInterfaceNativeTabBar fallback:NO]),
        @"tabBarMode" : [self stagedStringForKey:kMGPrefInterfaceLiquidGlassTabBarMode fallback:@"default"],
        @"glassMode" : [self stagedStringForKey:kMGPrefInterfaceLiquidGlassMode fallback:@"follow"],
    };
}

// Stored holds, normalized the way the tab bar reads them, so a value the bar
// would ignore shows (and is written back) as Instagram Default.
- (NSDictionary<NSString *, NSString *> *)persistedHolds {
    NSMutableDictionary<NSString *, NSString *> *holds = [NSMutableDictionary dictionary];
    for (NSString *identifier in MGTabHoldableIdentifiers()) {
        id value = MGPreferenceObjectForKey(MGTabHoldPreferenceKey(identifier));
        NSString *hold = MGTabHoldInstagramDefault;
        if ([value isEqual:MGTabHoldNone]) {
            hold = MGTabHoldNone;
        } else if ([value isKindOfClass:[NSString class]]) {
            MGDestination *destination = MGDestinationForIdentifier(value);
            if (destination.placements & MGDestinationPlacementHold)
                hold = destination.identifier;
        }
        holds[identifier] = hold;
    }
    return holds;
}

- (NSString *)stagedStringForKey:(NSString *)key fallback:(NSString *)fallback {
    id value = MGPreferenceObjectForKey(key);
    return [value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0 ? value : fallback;
}

- (void)loadPersistedValuesKeepingStagedEdits:(BOOL)keepStaged {
    if (keepStaged)
        return;
    [self loadPersistedValues];
}

- (void)loadPersistedValues {
    self.layoutMode = MGTabEditorStoredLayout();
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
    self.holds = [[self persistedHolds] mutableCopy];
    self.nativeTabBar = [self stagedBoolForKey:kMGPrefInterfaceNativeTabBar fallback:NO];
    self.tabBarMode = [self stagedStringForKey:kMGPrefInterfaceLiquidGlassTabBarMode fallback:@"default"];
    self.glassMode = [self stagedStringForKey:kMGPrefInterfaceLiquidGlassMode fallback:@"follow"];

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
        @"holds" : [self.holds copy] ?: @{},
        @"nativeTabBar" : @(self.nativeTabBar),
        @"tabBarMode" : self.tabBarMode ?: @"default",
        @"glassMode" : self.glassMode ?: @"follow",
    };
}

- (BOOL)isDirty {
    return ![[self snapshot] isEqual:self.persistedSnapshot];
}

// Holds are read at every press, so a change to them alone needs no restart.
// Everything else on this screen is read while Instagram builds its tab bar.
- (BOOL)stagedChangesNeedRestart {
    NSMutableDictionary *staged = [[self snapshot] mutableCopy];
    NSMutableDictionary *persisted = [self.persistedSnapshot mutableCopy];
    [staged removeObjectForKey:@"holds"];
    [persisted removeObjectForKey:@"holds"];
    return ![staged isEqual:persisted];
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
                                                                    [self stagedChangesNeedRestart] ? MGL(@"SETTINGS_TAB_EDITOR_APPLY_RESTART_TEXT")
                                                                                                    : MGL(@"INTERFACE_TAB_BAR_APPLY_TEXT"));
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, dirty ? @[ apply ] : @[]);
}

- (void)applyEditingState {
    // Reordering is drag and drop anchored to each row's grip, so the table never
    // enters editing mode: rows stay tappable and the grip stays on the leading
    // edge instead of UIKit's fixed trailing reorder control.
    self.tableView.dragInteractionEnabled = [self usesCustomLayout];
}

// The order the bar is built in, as the preview draws it. Classic in regular
// width is not Classic at all: Instagram builds the wide system bar from its
// default topology there, with Messages as a tab.
- (NSArray<NSString *> *)previewIdentifiers {
    if ([self usesClassicLayout] && [self previewIsRegularWidth])
        return MGCanonicalTabIdentifiers();
    return [self rowIdentifiers];
}

// Re-renders the preview, the dirty affordances and the back-button override.
- (void)refreshStagedUI {
    self.layoutChipBar.selectedIndex = [self usesCustomLayout] ? 1 : ([self usesClassicLayout] ? 2 : 0);

    BOOL custom = [self usesCustomLayout];
    BOOL regular = [self previewIsRegularWidth];
    BOOL classicBar = [self usesClassicLayout] && !regular;
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSString *launchIdentifier = MGTabIdentifierForLaunchPreference(self.launchTab);
    NSString *firstVisible = nil;
    // Tabs Instagram places ahead of its wide-layout additions: everything but
    // Profile, counted by the surface a slot shows (Saved shows its carrier's).
    NSUInteger leadingSlots = 0;
    for (NSString *identifier in [self previewIdentifiers]) {
        NSString *icon = nil;
        NSString *surface = identifier;
        if ([identifier isEqualToString:MGTabIdentifierSaved]) {
            if (![self savedEnabled] || !custom)
                continue;
            icon = MGTabIconName(MGTabIdentifierSaved);
            surface = self.savedCarrier;
        } else if ([self isIdentifierHidden:identifier]) {
            continue;
        } else {
            icon = [self displayIconForIdentifier:identifier];
        }
        if (classicBar && [identifier isEqualToString:MGTabIdentifierDirect])
            continue; // Header, not a bar item.
        if (!firstVisible && ![identifier isEqualToString:MGTabIdentifierCreate])
            firstVisible = identifier;
        if (![surface isEqualToString:MGTabIdentifierProfile] && ![surface isEqualToString:MGTabIdentifierCreate])
            leadingSlots++;
        [items addObject:@{ @"icon" : icon, @"id" : identifier }];
    }
    BOOL instagramTabs = regular && MGSystemTabBarRegularWidthAddsInstagramTabs();
    if (instagramTabs) {
        // Activity replaces the Feed header heart, so it goes with Feed; Create
        // follows its own hide flag, as at runtime.
        NSMutableArray<NSDictionary *> *added = [NSMutableArray array];
        if (![self.hidden containsObject:MGTabIdentifierFeed])
            [added addObject:@{ @"icon" : @"heart", @"id" : @"activity", @"instagram" : @YES }];
        if (![self.hidden containsObject:MGTabIdentifierCreate])
            [added addObject:@{ @"icon" : MGTabIconName(MGTabIdentifierCreate), @"id" : MGTabIdentifierCreate, @"instagram" : @YES }];
        NSUInteger index = MIN(leadingSlots, items.count);
        [items insertObjects:added atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(index, added.count)]];
    }
    // With no explicit launch tab Instagram opens the first destination, which is
    // what the preview should highlight.
    NSString *highlighted = launchIdentifier ?: firstVisible;
    NSMutableArray<NSDictionary *> *decorated = [NSMutableArray array];
    BOOL anyInstagram = NO;
    for (NSDictionary *item in items) {
        BOOL added = [item[@"instagram"] boolValue];
        anyInstagram = anyInstagram || added;
        [decorated addObject:@{ @"icon" : item[@"icon"],
                                @"instagram" : @(added),
                                @"selected" : @(!added && [item[@"id"] isEqualToString:highlighted ?: @""]) }];
    }
    self.previewItemCount = decorated.count;
    self.previewShowsLegend = anyInstagram;
    [self layoutPreviewHeader];

    // Classic keeps Messages in the feed header, so the strip goes with the
    // layout rather than with any toggle.
    BOOL showsHeaderStrip = classicBar;
    BOOL headerButton = [MGUtils getBoolPref:@"feed_header_button"];
    BOOL column = [self previewUsesColumn];
    UIView *target = column ? (UIView *)self.columnPreviewView : (UIView *)self.previewView;
    // Cross-fade only when the preview actually changes: a switch or menu that
    // does not touch the bar must not redraw it.
    NSArray *previewSignature = @[ decorated, @(showsHeaderStrip), @(headerButton), @(column), @(instagramTabs) ];
    BOOL previewChanged = ![previewSignature isEqual:self.lastPreviewSignature];
    self.lastPreviewSignature = previewSignature;
    if (previewChanged)
    [UIView transitionWithView:target
                      duration:0.22
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{
                        if (column)
                            [self.columnPreviewView configureWithItems:decorated
                                                      showsHeaderStrip:showsHeaderStrip
                                                     headerButtonShown:headerButton
                                                   headerItemsInColumn:!instagramTabs];
                        else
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
    case MGTabEditorSectionHolds: return (NSInteger)[self holdRowIdentifiers].count;
    case MGTabEditorSectionBehavior: return (NSInteger)[self behaviorRowKeys].count;
    case MGTabEditorSectionAppearance: return (NSInteger)[self appearanceRowKeys].count;
    case MGTabEditorSectionSingleTab: return (NSInteger)[self singleTabRowKeys].count;
    case MGTabEditorSectionDiscard: return 1;
    case MGTabEditorSectionReset: return 1;
    default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == MGTabEditorSectionTabs) return MGL(@"INTERFACE_TABS_HEADER");
    if (section == MGTabEditorSectionHolds) return MGL(@"INTERFACE_TAB_BAR_SHORTCUTS_HEADER");
    if (section == MGTabEditorSectionBehavior) return MGL(@"REELS_BEHAVIOR_HEADER");
    if (section == MGTabEditorSectionAppearance && [self appearanceRowKeys].count > 0) return MGL(@"INTERFACE_TAB_BAR_APPEARANCE_HEADER");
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
        // What the system tab bar does differently, said where it matters.
        if ([self previewIsRegularWidth] && MGSystemTabBarRegularWidthAddsInstagramTabs())
            [text appendFormat:@"\n%@", MGL(@"TAB_EDITOR_HELP_INSTAGRAM_WIDE_TABS")];
        return text;
    }
    if (section == MGTabEditorSectionHolds) {
        NSString *footer = MGL(@"INTERFACE_TAB_BAR_HOLDS_FOOTER");
        if (![self anyHoldOpensSettings])
            footer = [NSString stringWithFormat:@"%@\n\n%@", footer, MGL(@"INTERFACE_TAB_BAR_HOLDS_NO_SETTINGS_FOOTER")];
        return footer;
    }
    if (section == MGTabEditorSectionAppearance)
        return [self appearanceRowKeys].count > 0 ? [self appearanceFooter] : nil;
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

// The hold shortcuts are new, and this page is not built from settings rows, so
// it draws the pill on the section header itself.
// A section left without rows collapses instead of leaving a gap.
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [self tableView:tableView numberOfRowsInSection:section] == 0 ? CGFLOAT_MIN : UITableViewAutomaticDimension;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return [self tableView:tableView numberOfRowsInSection:section] == 0 ? CGFLOAT_MIN : UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if (section != MGTabEditorSectionHolds || ![view isKindOfClass:[UITableViewHeaderFooterView class]])
        return;
    if (!MGNewBadgeItemIsNew(MGTabEditorNewItemHolds))
        return;
    UILabel *label = ((UITableViewHeaderFooterView *)view).textLabel;
    if (label.text.length == 0)
        return;
    label.attributedText = MGNewBadgeAttributedTitle(label.text, label.font, label.textColor,
                                                      MGNewBadgeStateRow, self.traitCollection);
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
    // A long choice (or a long translation) truncates instead of pushing the
    // row's own title out of the cell.
    CGFloat maxWidth = MAX(120.0, floor(CGRectGetWidth(self.tableView.bounds) * 0.5));
    if (CGRectGetWidth(button.frame) > maxWidth) {
        CGRect frame = button.frame;
        frame.size.width = maxWidth;
        button.frame = frame;
    }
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
    [self reloadTableData];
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

// The system tab bar has no swipe between tabs: Instagram only builds its
// swipe container for its own bar. Answered from the running bar, so a
// foldable that picked the system bar by itself greys the row out too.
// Answered from the staged switch (and Instagram's own choice), not from the
// running bar: a bar MartyGram forced keeps running until the restart after the
// switch is turned off, and the page shows what will apply after Apply.
- (BOOL)systemTabBarDisablesSwipe {
    return self.nativeTabBar || MGSystemTabBarChosenByInstagram();
}

// Instagram runs the system tab bar by itself on some devices (the foldable
// iPhone), without the System Tab Bar switch. There the bar cannot be changed,
// so the rows that only reach Instagram's own bar (the appearance section and
// swipe between tabs) are left out instead of greyed out: they never apply.
BOOL MGTabEditorInstagramOwnsSystemTabBar(void) {
    return MGSystemTabBarChosenByInstagram();
}

- (BOOL)instagramOwnsSystemTabBar {
    return MGTabEditorInstagramOwnsSystemTabBar();
}

- (NSArray<NSString *> *)behaviorRowKeys {
    if ([self instagramOwnsSystemTabBar])
        return @[ @"launch" ];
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
        NSString *title = [self.swipeMode isEqualToString:@"enabled"] ? MGL(@"MENU_ON")
                        : [self.swipeMode isEqualToString:@"disabled"] ? MGL(@"MENU_OFF") : MGL(@"MENU_DEFAULT");
        UIButton *button = [self menuButtonWithTitle:title menu:[self swipeMenu]];
        if ([self systemTabBarDisablesSwipe]) {
            button.enabled = NO;
            cell.textLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
        }
        cell.accessoryView = button;
    }
    return cell;
}

#pragma mark Holds

// One row per slot the staged bar shows, in bar order, keyed by what the slot
// shows: Saved has its own hold, Classic's Messages link in the header has none.
- (NSArray<NSString *> *)holdRowIdentifiers {
    BOOL classicBar = [self usesClassicLayout] && ![self previewIsRegularWidth];
    NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
    for (NSString *identifier in [self previewIdentifiers]) {
        if ([identifier isEqualToString:MGTabIdentifierSaved]) {
            if ([self savedEnabled] && [self usesCustomLayout])
                [identifiers addObject:identifier];
            continue;
        }
        if ([self.hidden containsObject:identifier])
            continue;
        if (classicBar && [identifier isEqualToString:MGTabIdentifierDirect])
            continue;
        [identifiers addObject:identifier];
    }
    return identifiers;
}

- (NSString *)holdForIdentifier:(NSString *)identifier {
    return self.holds[identifier] ?: MGTabHoldInstagramDefault;
}

// A tab without a hold of its own has nothing for Instagram Default to keep, so
// it reads as None.
- (NSString *)holdTitleForIdentifier:(NSString *)identifier {
    NSString *hold = [self holdForIdentifier:identifier];
    if ([hold isEqualToString:MGTabHoldInstagramDefault])
        return MGTabHasInstagramHold(identifier) ? MGL(@"INTERFACE_TAB_BAR_HOLD_INSTAGRAM_DEFAULT") : MGL(@"INTERFACE_TAB_BAR_HOLD_NONE");
    if ([hold isEqualToString:MGTabHoldNone])
        return MGL(@"INTERFACE_TAB_BAR_HOLD_NONE");
    return MGDestinationForIdentifier(hold).shortTitle ?: MGL(@"INTERFACE_TAB_BAR_HOLD_NONE");
}

- (BOOL)anyHoldOpensSettings {
    for (NSString *identifier in [self holdRowIdentifiers]) {
        if ([[self holdForIdentifier:identifier] isEqualToString:MGDestinationSettings])
            return YES;
    }
    return NO;
}

- (UIMenu *)holdMenuForIdentifier:(NSString *)identifier {
    __weak typeof(self) weakSelf = self;
    NSString *current = [self holdForIdentifier:identifier];
    UIAction * (^choice)(NSString *, UIImage *, NSString *, BOOL) = ^UIAction *(NSString *title, UIImage *image, NSString *value, BOOL selected) {
        UIAction *action = [UIAction actionWithTitle:title
                                               image:image
                                          identifier:nil
                                             handler:^(__unused UIAction *element) {
                                                 weakSelf.holds[identifier] = value;
                                                 [weakSelf stagedValueChanged];
                                             }];
        action.state = selected ? UIMenuElementStateOn : UIMenuElementStateOff;
        return action;
    };

    NSMutableArray<UIMenuElement *> *builtIn = [NSMutableArray array];
    BOOL instagramHold = MGTabHasInstagramHold(identifier);
    if (instagramHold)
        [builtIn addObject:choice(MGL(@"INTERFACE_TAB_BAR_HOLD_INSTAGRAM_DEFAULT"), [MGAssetUtils menuIconNamed:@"app"],
                                  MGTabHoldInstagramDefault, [current isEqualToString:MGTabHoldInstagramDefault])];
    BOOL noneSelected = [current isEqualToString:MGTabHoldNone] ||
                        (!instagramHold && [current isEqualToString:MGTabHoldInstagramDefault]);
    [builtIn addObject:choice(MGL(@"INTERFACE_TAB_BAR_HOLD_NONE"), [MGAssetUtils menuIconNamed:@"circle_off"],
                              instagramHold ? MGTabHoldNone : MGTabHoldInstagramDefault, noneSelected)];

    NSMutableArray<UIMenuElement *> *groups = [NSMutableArray array];
    [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:builtIn]];
    for (NSNumber *group in @[ @(MGDestinationGroupMartyGram), @(MGDestinationGroupInstagram), @(MGDestinationGroupAction) ]) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (MGDestination *destination in MGDestinationsForPlacement(MGDestinationPlacementHold)) {
            if (destination.group != group.integerValue)
                continue;
            [actions addObject:choice(destination.title, [MGAssetUtils menuIconNamed:destination.iconName],
                                      destination.identifier, [current isEqualToString:destination.identifier])];
        }
        if (actions.count > 0)
            [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:actions]];
    }
    return [UIMenu menuWithTitle:@"" children:groups];
}

- (UITableViewCell *)holdCellForRow:(NSInteger)row {
    UITableViewCell *cell = [self baseCellWithStyle:UITableViewCellStyleDefault];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray<NSString *> *identifiers = [self holdRowIdentifiers];
    if (row >= (NSInteger)identifiers.count)
        return cell;
    NSString *identifier = identifiers[row];
    cell.textLabel.text = [self displayTitleForIdentifier:identifier];
    cell.imageView.image = MGTabEditorGlyph([self displayIconForIdentifier:identifier]);
    cell.imageView.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    cell.accessoryView = [self menuButtonWithTitle:[self holdTitleForIdentifier:identifier]
                                              menu:[self holdMenuForIdentifier:identifier]];
    return cell;
}

#pragma mark Appearance

- (BOOL)supportsSystemTabBar {
    return SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0");
}

// iOS 26 and later: the system tab bar and the floating bar's scroll behavior.
// Earlier: the same glass gates still reshape the bar into the floating pill.
- (NSArray<NSString *> *)appearanceRowKeys {
    if ([self instagramOwnsSystemTabBar])
        return @[];
    if ([self supportsSystemTabBar]) {
        if (MGPrefIsAvailable(kMGPrefInterfaceNativeTabBar))
            return @[ @"systemBar", @"behavior" ];
        return @[ @"behavior" ];
    }
    return @[ @"pill", @"behavior" ];
}

// Whether the glass interface is staged on: the forced mode when one is picked,
// otherwise what Instagram itself gives this account.
- (BOOL)stagedGlassOn {
    if ([self.glassMode isEqualToString:@"on"])
        return YES;
    if ([self.glassMode isEqualToString:@"off"])
        return NO;
    return MGLiquidGlassInstagramEnabled();
}

// Where Instagram runs the system bar by itself, the switch has nothing to
// force or give back.
- (BOOL)systemBarSwitchEnabled {
    return !MGSystemTabBarChosenByInstagram();
}

// The system tab bar is not Instagram's floating bar, so the scroll behavior
// does not reach it. Asked of the running bar: foldables pick it by themselves.
- (BOOL)behaviorRowEnabled {
    if (self.nativeTabBar || MGSystemTabBarChosenByInstagram())
        return NO;
    return [self stagedGlassOn];
}

// The rows here have no help buttons, so what each does is said below them,
// followed by why the system tab bar ignores Tab Bar Behavior when it is in use.
- (NSString *)appearanceFooter {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (![self supportsSystemTabBar]) {
        [lines addObject:MGL(@"INTERFACE_PILL_TAB_BAR_HELP")];
        [lines addObject:MGL(@"INTERFACE_TAB_BAR_BEHAVIOR_HELP")];
        return [lines componentsJoinedByString:@"\n\n"];
    }
    if ([[self appearanceRowKeys] containsObject:@"systemBar"])
        [lines addObject:MGL(@"INTERFACE_NATIVE_TAB_BAR_HELP")];
    [lines addObject:MGL(@"INTERFACE_TAB_BAR_BEHAVIOR_HELP")];
    // Fixed text: a footer that changed with the switch would change height
    // and shift the page under the finger. What no longer applies is shown by
    // greying out its row instead.
    if ([[self appearanceRowKeys] containsObject:@"systemBar"])
        [lines addObject:MGL(@"INTERFACE_TAB_BAR_APPEARANCE_SYSTEM_FOOTER")];
    return [lines componentsJoinedByString:@"\n\n"];
}

- (UIMenu *)stagedMenuWithChoices:(NSArray<NSArray<NSString *> *> *)choices
                          current:(NSString *)current
                            apply:(void (^)(NSString *value))apply {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *fallback = [NSMutableArray array];
    NSMutableArray<UIMenuElement *> *others = [NSMutableArray array];
    [choices enumerateObjectsUsingBlock:^(NSArray<NSString *> *choice, NSUInteger index, __unused BOOL *stop) {
        NSString *value = choice[1];
        UIAction *action = [UIAction actionWithTitle:choice[0]
                                               image:nil
                                          identifier:nil
                                             handler:^(__unused UIAction *element) {
                                                 apply(value);
                                                 [weakSelf stagedValueChanged];
                                             }];
        action.state = [current isEqualToString:value] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [(index == 0 ? fallback : others) addObject:action];
    }];
    return [UIMenu menuWithTitle:@"" children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:fallback],
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:others],
    ]];
}

- (NSString *)titleForValue:(NSString *)value inChoices:(NSArray<NSArray<NSString *> *> *)choices {
    for (NSArray<NSString *> *choice in choices) {
        if ([choice[1] isEqualToString:value])
            return choice[0];
    }
    return choices.firstObject.firstObject;
}

- (UITableViewCell *)appearanceCellForRow:(NSInteger)row {
    UITableViewCell *cell = [self baseCellWithStyle:UITableViewCellStyleDefault];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray<NSString *> *keys = [self appearanceRowKeys];
    NSString *key = row < (NSInteger)keys.count ? keys[row] : nil;
    __weak typeof(self) weakSelf = self;

    if ([key isEqualToString:@"systemBar"]) {
        BOOL enabled = [self systemBarSwitchEnabled];
        cell.textLabel.text = MGL(@"INTERFACE_NATIVE_TAB_BAR_TITLE");
        cell.textLabel.textColor = enabled ? [MGUtils MGColor_InstagramPrimaryText] : [MGUtils MGColor_InstagramSecondaryText];
        if (MGNewBadgeItemIsNew(MGTabEditorNewItemSystemTabBar)) {
            cell.textLabel.attributedText = MGNewBadgeAttributedTitle(cell.textLabel.text, cell.textLabel.font, cell.textLabel.textColor,
                                                                       MGNewBadgeStateRow, self.traitCollection);
            cell.accessibilityValue = MGNewBadgeAccessibilityText(MGNewBadgeStateRow);
        }
        cell.accessoryView = [self switchWithValue:self.nativeTabBar action:@selector(systemTabBarSwitchChanged:) enabled:enabled];
    } else if ([key isEqualToString:@"pill"]) {
        NSArray *choices = @[ @[ MGL(@"MENU_DEFAULT"), @"follow" ], @[ MGL(@"MENU_ON"), @"on" ], @[ MGL(@"MENU_OFF"), @"off" ] ];
        cell.textLabel.text = MGL(@"INTERFACE_TAB_BAR_PILL_SHAPED_TITLE");
        cell.accessoryView = [self menuButtonWithTitle:[self titleForValue:self.glassMode inChoices:choices]
                                                  menu:[self stagedMenuWithChoices:choices
                                                                           current:self.glassMode
                                                                             apply:^(NSString *value) {
                                                                                 weakSelf.glassMode = value;
                                                                             }]];
    } else if ([key isEqualToString:@"behavior"]) {
        NSArray *choices = @[ @[ MGL(@"MENU_DEFAULT"), @"default" ], @[ MGL(@"MENU_FIXED"), @"fixed" ], @[ MGL(@"MENU_HIDE_SCROLL"), @"hide" ] ];
        BOOL enabled = [self behaviorRowEnabled];
        cell.textLabel.text = MGL(@"INTERFACE_TAB_BAR_BEHAVIOR_TITLE");
        cell.textLabel.textColor = enabled ? [MGUtils MGColor_InstagramPrimaryText] : [MGUtils MGColor_InstagramSecondaryText];
        UIButton *button = [self menuButtonWithTitle:[self titleForValue:self.tabBarMode inChoices:choices]
                                                menu:[self stagedMenuWithChoices:choices
                                                                         current:self.tabBarMode
                                                                           apply:^(NSString *value) {
                                                                               weakSelf.tabBarMode = value;
                                                                           }]];
        button.enabled = enabled;
        cell.accessoryView = button;
    }
    return cell;
}

- (void)systemTabBarSwitchChanged:(UISwitch *)toggle {
    self.nativeTabBar = toggle.isOn;
    [self stagedValueChanged];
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
    case MGTabEditorSectionHolds:
        return [self holdCellForRow:indexPath.row];
    case MGTabEditorSectionBehavior:
        return [self behaviorCellForRow:indexPath.row];
    case MGTabEditorSectionAppearance:
        return [self appearanceCellForRow:indexPath.row];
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

    __weak typeof(self) weakSelf = self;
    [tableView performBatchUpdates:^{
        [tableView deleteRowsAtIndexPaths:@[ source ] withRowAnimation:UITableViewRowAnimationAutomatic];
        [tableView insertRowsAtIndexPaths:@[ destination ] withRowAnimation:UITableViewRowAnimationAutomatic];
    } completion:^(__unused BOOL finished) {
        // The moved row was rebuilt mid-drag and the hold rows are listed in bar
        // order, so both sections refresh once against the pre-drop signature.
        [weakSelf reloadAfterEditFromSignature:nil];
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
    NSArray *hiddenTabs = [self.hidden.allObjects sortedArrayUsingSelector:@selector(compare:)] ?: @[];
    return @{
        // What the tab rows draw: their order, visibility, locks and the launch
        // tab marker.
        @(MGTabEditorSectionTabs) : @[ self.layoutMode ?: @"", [self.order copy] ?: @[], hiddenTabs,
                                         self.savedCarrier ?: @"", self.launchTab ?: @"" ],
        @(MGTabEditorSectionSingleTab) : singleTab,
        // The launch menu lists the visible tabs, so it goes stale when one is
        // hidden even though the chosen value has not changed.
        @(MGTabEditorSectionBehavior) : @[ self.launchTab ?: @"", self.swipeMode ?: @"", launchable,
                                            @([self systemTabBarDisablesSwipe]) ],
        @(MGTabEditorSectionDiscard) : @([self isDirty]),
        // The hold rows follow the visible slots, and the footer whether any of
        // them still opens Settings.
        @(MGTabEditorSectionHolds) : @[ [self holdRowIdentifiers], [self.holds copy] ?: @{} ],
        @(MGTabEditorSectionAppearance) : @[ @(self.nativeTabBar), self.tabBarMode ?: @"", self.glassMode ?: @"" ],
    };
}

- (void)reloadTableData {
    [self.tableView reloadData];
    self.shownSignature = [self editSignature];
}

// Updates the sections whose signature changed since `before` (or since the
// table was last drawn). Rows are updated in place, the way a plain settings
// page updates a switch, so nothing is rebuilt and nothing flashes. Only a
// section whose row count changed is reloaded, and the tab rows (their own
// cell class) are reloaded.
- (void)reloadAfterEditFromSignature:(NSDictionary *)before {
    NSDictionary *shown = before ?: self.shownSignature;
    NSDictionary *after = [self editSignature];
    NSMutableIndexSet *changed = [NSMutableIndexSet indexSet];
    for (NSNumber *section in after) {
        if (!shown || ![shown[section] isEqual:after[section]])
            [changed addIndex:(NSUInteger)section.integerValue];
    }
    self.shownSignature = after;
    if (changed.count == 0)
        return;

    NSMutableIndexSet *reloadSections = [NSMutableIndexSet indexSet];
    NSMutableArray<NSIndexPath *> *reloadRows = [NSMutableArray array];
    NSMutableArray<NSNumber *> *footers = [NSMutableArray array];
    [changed enumerateIndexesUsingBlock:^(NSUInteger index, __unused BOOL *stop) {
        NSInteger section = (NSInteger)index;
        NSInteger count = [self tableView:self.tableView numberOfRowsInSection:section];
        if (count != [self.tableView numberOfRowsInSection:section]) {
            [reloadSections addIndex:index];
            return;
        }
        for (NSInteger row = 0; row < count; row++) {
            NSIndexPath *indexPath = [NSIndexPath indexPathForRow:row inSection:section];
            UITableViewCell *existing = [self.tableView cellForRowAtIndexPath:indexPath];
            if (!existing)
                continue; // Off screen: built fresh when it scrolls in.
            if (![self refreshCellInPlace:existing atIndexPath:indexPath])
                [reloadRows addObject:indexPath];
        }
        [footers addObject:@(section)];
    }];

    if (reloadRows.count > 0 || reloadSections.count > 0) {
        [UIView performWithoutAnimation:^{
            [self.tableView performBatchUpdates:^{
                if (reloadRows.count > 0)
                    [self.tableView reloadRowsAtIndexPaths:reloadRows withRowAnimation:UITableViewRowAnimationNone];
                if (reloadSections.count > 0)
                    [self.tableView reloadSections:reloadSections withRowAnimation:UITableViewRowAnimationNone];
            } completion:nil];
        }];
    }
    BOOL footerChanged = NO;
    for (NSNumber *section in footers)
        footerChanged = [self updateFooterTextForSection:section.integerValue] || footerChanged;
    if (footerChanged)
        [self.tableView performBatchUpdates:nil completion:nil];
}

// Copies a freshly built row onto the one on screen. Only plain rows: the tab
// rows have their own cell class and are reloaded instead.
- (BOOL)refreshCellInPlace:(UITableViewCell *)existing atIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *fresh = [self tableView:self.tableView cellForRowAtIndexPath:indexPath];
    if (existing.class != [UITableViewCell class] || fresh.class != [UITableViewCell class])
        return NO;
    existing.textLabel.text = fresh.textLabel.text;
    existing.textLabel.textColor = fresh.textLabel.textColor;
    existing.detailTextLabel.text = fresh.detailTextLabel.text;
    existing.imageView.image = fresh.imageView.image;
    existing.imageView.tintColor = fresh.imageView.tintColor;
    existing.selectionStyle = fresh.selectionStyle;
    existing.accessoryType = fresh.accessoryType;
    UIView *accessory = fresh.accessoryView;
    if ([existing.accessoryView isKindOfClass:[UISwitch class]] && [accessory isKindOfClass:[UISwitch class]]) {
        // Keep the switch on screen and only carry its state over.
        UISwitch *onScreen = (UISwitch *)existing.accessoryView;
        UISwitch *built = (UISwitch *)accessory;
        if (onScreen.isOn != built.isOn)
            [onScreen setOn:built.isOn animated:YES];
        onScreen.enabled = built.enabled;
    } else {
        existing.accessoryView = accessory;
    }
    [existing setNeedsLayout];
    return YES;
}

- (BOOL)updateFooterTextForSection:(NSInteger)section {
    UITableViewHeaderFooterView *footer = [self.tableView footerViewForSection:section];
    if (!footer)
        return NO;
    NSString *text = [self tableView:self.tableView titleForFooterInSection:section];
    if ([footer.contentConfiguration isKindOfClass:[UIListContentConfiguration class]]) {
        UIListContentConfiguration *configuration = [(UIListContentConfiguration *)footer.contentConfiguration copy];
        if ([configuration.text isEqualToString:text ?: @""] || (configuration.text.length == 0 && text.length == 0))
            return NO;
        configuration.text = text;
        footer.contentConfiguration = configuration;
    } else {
        if ([footer.textLabel.text isEqualToString:text ?: @""])
            return NO;
        footer.textLabel.text = text;
    }
    [footer setNeedsLayout];
    return YES;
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
    // Stock holds: Settings on Home, the Gallery on the Messages slot.
    self.holds = [NSMutableDictionary dictionary];
    for (NSString *identifier in MGTabHoldableIdentifiers())
        self.holds[identifier] = MGTabHoldInstagramDefault;
    self.holds[MGTabIdentifierFeed] = MGDestinationSettings;
    self.holds[MGTabIdentifierDirect] = MGDestinationGallery;
    self.holds[MGTabIdentifierCreate] = MGDestinationGallery;
    // Search's stock hold is the clipboard link, as on a fresh install.
    self.holds[MGTabIdentifierSearch] = MGDestinationClipboardLink;
    // The bar's look and behavior live on this page too, but only the rows it
    // shows are reset: Pill-Shaped is the Liquid Glass mode, which on iOS 26+
    // belongs to the Interface page and must not change from here.
    NSArray<NSString *> *appearance = [self appearanceRowKeys];
    if ([appearance containsObject:@"systemBar"])
        self.nativeTabBar = NO;
    if ([appearance containsObject:@"behavior"])
        self.tabBarMode = @"default";
    if ([appearance containsObject:@"pill"])
        self.glassMode = @"follow";
    [self applyEditingState];
    [self reloadTableData];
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
    for (NSString *identifier in MGTabHoldableIdentifiers())
        MGPreferenceSetObject([self holdForIdentifier:identifier], MGTabHoldPreferenceKey(identifier));
    // The appearance keys are written only when changed: the page shows a value
    // an account may inherit from the global one, and writing it back would pin
    // it to this account. Liquid Glass is not even on the page on iOS 26+.
    NSDictionary *persisted = self.persistedSnapshot;
    if ([self supportsSystemTabBar] && MGPrefIsAvailable(kMGPrefInterfaceNativeTabBar) &&
        ![persisted[@"nativeTabBar"] isEqual:@(self.nativeTabBar)])
        MGPreferenceSetObject(@(self.nativeTabBar), kMGPrefInterfaceNativeTabBar);
    if (![persisted[@"tabBarMode"] isEqual:self.tabBarMode ?: @"default"])
        MGPreferenceSetObject(self.tabBarMode, kMGPrefInterfaceLiquidGlassTabBarMode);
    if (![persisted[@"glassMode"] isEqual:self.glassMode ?: @"follow"])
        MGPreferenceSetObject(self.glassMode, kMGPrefInterfaceLiquidGlassMode);
    BOOL needsRestart = [self stagedChangesNeedRestart];
    BOOL holdsChanged = ![persisted[@"holds"] isEqual:[self snapshot][@"holds"]];
    MGRefreshTabHolds();
    // The system bar decides which tabs can be held when it builds them, so
    // a new hold needs them rebuilt. A restart rebuilds them anyway.
    if (holdsChanged && !needsRestart)
        MGNativeTabBarRebuildTabs();
    // The restart prompt below can terminate the app, so the staged values have
    // to be on disk before it is presented.
    [NSUserDefaults.standardUserDefaults synchronize];

    self.persistedSnapshot = [self snapshot];
    [self reloadTableData];
    [self refreshStagedUI];
    if (needsRestart)
        [MGUtils showRestartConfirmation];
    else
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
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
                                                                                  [weakSelf reloadTableData];
                                                                                  [weakSelf refreshStagedUI];
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_KEEP_EDITING")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                ]];
}

@end
