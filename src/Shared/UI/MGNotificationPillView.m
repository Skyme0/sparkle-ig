#import "MGStrings.h"
#import "MGNotificationPillView.h"
#import "../../AssetUtils.h"
#import "MGNotificationCenter.h"
#import "../../InstagramHeaders.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreText/CoreText.h>
#import <os/log.h>
#import "MGFont.h"

FOUNDATION_EXPORT void MGLogMessage(NSString *category, os_log_type_t type, NSString *format, ...) NS_FORMAT_FUNCTION(3, 4);

@interface MGUtils : NSObject
+ (UIColor *)MGColor_InstagramBlue;
+ (UIColor *)MGColor_InstagramDestructive;
+ (UIColor *)MGColor_InstagramSuccess;
+ (BOOL)getBoolPref:(NSString *)key;
+ (NSString *)getStringPref:(NSString *)key;
@end

// iOS 26 Liquid Glass for the notification pill. UIGlassEffect is an iOS-26-SDK
// class, so it's resolved at runtime (the build targets the 16.2 SDK). Falls
// back to the material blur when unavailable or the toggle is off.
static BOOL MGNotificationPillGlassActive(void) {
    if (@available(iOS 26.0, *)) {
        if (!NSClassFromString(@"UIGlassEffect"))
            return NO;
        return [MGUtils getBoolPref:@"notifs_pill_liquid_glass"];
    }
    return NO;
}

static UIVisualEffect *MGNotificationPillBackgroundEffect(void) {
    if (MGNotificationPillGlassActive()) {
        Class glassClass = NSClassFromString(@"UIGlassEffect");
        // UIGlassEffect is instantiated with -init (it does NOT implement the
        // +effect convenience constructor that UIBlurEffect offers).
        if (glassClass && [glassClass instancesRespondToSelector:@selector(init)]) {
            UIVisualEffect *glass = [[glassClass alloc] init];
            if ([glass isKindOfClass:[UIVisualEffect class]])
                return glass;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
}

static CGFloat const kPillCorner = 28.0;
static CGFloat const kHorizontalPad = 16.0;
static CGFloat const kDynamicMinWidth = 200.0;
static CGFloat const kDynamicMaxWidth = 360.0;
static CGFloat const kRingLineWidth = 2.5;
static CGFloat const kDynamicPillHeight = 52.0;
static CGFloat const kDynamicTallHeight = 64.0;

// The pill's own heights at the user's text size: the fixed design height plus
// what the text size adds to each line it holds. The Instagram skin keeps the
// fixed constants, since Instagram's toast view sizes itself.
static CGFloat MGPillHeight(void) {
    return kDynamicPillHeight + [MGFont lineGrowthForStyle:MGFontStyleFootnote];
}

static CGFloat MGPillTallHeight(void) {
    return kDynamicTallHeight + [MGFont lineGrowthForStyle:MGFontStyleFootnote] + [MGFont lineGrowthForStyle:MGFontStyleCaption2];
}
static CGFloat const kIconBadgeSize = 28.0;
static CGFloat const kEntranceTranslateY = -24.0;
static CGFloat const kEntranceScale = 0.88;

static CGAffineTransform MGPillEntranceTransform(void) {
    CGAffineTransform translate = CGAffineTransformMakeTranslation(0.0, kEntranceTranslateY);
    CGAffineTransform scale = CGAffineTransformMakeScale(kEntranceScale, kEntranceScale);
    return CGAffineTransformConcat(translate, scale);
}

typedef NS_ENUM(NSUInteger, MGNotificationPillMode) {
    MGNotificationPillModeProgress = 0,
    MGNotificationPillModeToast = 1
};

typedef NS_ENUM(NSUInteger, MGPillVisualTone) {
    MGPillVisualToneSuccess = 0,
    MGPillVisualToneError = 1,
    MGPillVisualToneInfo = 2
};

@interface MGNotificationPillView () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *chromeOverlayView;
@property (nonatomic, strong) CAGradientLayer *chromeGradientLayer;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIStackView *textStack;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIView *progressRowContainer;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIView *iconBadgeView;
@property (nonatomic, strong) CAGradientLayer *iconBadgeGradientLayer;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, assign) float currentProgress;
@property (nonatomic, assign) int64_t currentBytesWritten;
@property (nonatomic, assign) int64_t currentBytesExpected;
@property (nonatomic, assign) BOOL isCompleted;
@property (nonatomic, assign) BOOL usesAutomaticProgressSubtitle;
@property (nonatomic, assign) MGNotificationPillMode mode;
@property (nonatomic, assign) MGPillVisualTone tone;
@property (nonatomic, strong) NSLayoutConstraint *textCenterYConstraint;
@property (nonatomic, strong) NSLayoutConstraint *topConstraint;
@property (nonatomic, strong) NSLayoutConstraint *heightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *textTrailingWithButtonConstraint;
@property (nonatomic, strong) NSLayoutConstraint *textTrailingWithoutButtonConstraint;
@property (nonatomic, strong) NSLayoutConstraint *widthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *progressHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *progressRowHeightConstraint;
@property (nonatomic, assign) BOOL isErrorState;
@property (nonatomic, readwrite) BOOL isDismissing;

// --- Dynamic style properties ---
@property (nonatomic, strong) CAShapeLayer *progressRingTrackLayer;
@property (nonatomic, strong) CAShapeLayer *progressRingLayer;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, assign) CGPoint panOriginCenter;
@property (nonatomic, assign) BOOL indeterminate;

// --- Instagram style: IG's own toast view drawn in place of the pill chrome ---
@property (nonatomic, assign) BOOL instagramSkin;
@property (nonatomic, strong) UIView *instagramToastView;
@property (nonatomic, strong) UIView *instagramProgressRing;
@property (nonatomic, strong) CAShapeLayer *instagramProgressRingTrack;
@property (nonatomic, strong) CAShapeLayer *instagramProgressRingFill;
@property (nonatomic, copy) NSString *instagramConfiguredSignature;
@property (nonatomic, assign) CGSize instagramContentSize;
@property (nonatomic, strong) UIView *instagramTintView;
@property (nonatomic, strong) UIVisualEffect *instagramUntintedEffect;
// The fresh toast's background, hidden by MartyGram while a replaced toast hands over.
@property (nonatomic, weak) UIVisualEffectView *instagramHandoffBackground;
@property (nonatomic, assign) BOOL instagramShowsSubtitle;
@property (nonatomic, strong) UILabel *instagramLiveSubtitleLabel;
@property (nonatomic, copy) NSString *instagramLiveSubtitleText;
@property (nonatomic, assign) BOOL instagramLiveSubtitleNeedsStyle;
@property (nonatomic, assign) CGSize instagramLiveSubtitleStyledSize;
// Parts dropped from the progress line so it fits on one line. Only grows while a
// download runs, so the line never flips between its long and short forms.
@property (nonatomic, assign) NSUInteger instagramProgressLineDrops;
@property (nonatomic, strong) UITapGestureRecognizer *tapGesture;

- (void)applyCurrentVisualStyleAnimated:(BOOL)animated;
- (void)mg_applyProgressModeInfoIcon;
- (void)mg_setPillHeight:(CGFloat)height;
- (CGFloat)mg_subtitleRowLayoutHeight;
- (CGFloat)mg_progressBarHeightMatchingSubtitle;
- (float)sanitizedProgressValue:(float)progress;
// Dynamic style helpers
- (void)mg_updateRingPath;
- (UIColor *)mg_glowColorForTone:(MGPillVisualTone)tone;
- (UIColor *)mg_toneColor:(MGPillVisualTone)tone;
- (void)mg_updateDynamicWidthForTitle:(NSString *)title subtitle:(NSString *)subtitle hasButton:(BOOL)hasButton;
- (CGFloat)mg_dynamicHeightForButton:(BOOL)hasButton;
- (NSString *)mg_progressSubtitleForProgress:(float)progress;
- (NSString *)mg_progressSubtitleForProgress:(float)progress bytesWritten:(int64_t)bytesWritten totalBytesExpected:(int64_t)totalBytesExpected;
- (void)mg_applyAutomaticProgressSubtitleIfNeeded;
- (void)mg_stopIndeterminateSpin;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
- (void)mg_installInstagramSkinIfNeeded;
- (void)mg_syncInstagramSkin;
- (void)mg_layoutInstagramProgressRing;
- (void)mg_applyInstagramToneTint;
- (void)mg_layoutInstagramToastOwnTint;
- (UIVisualEffectView *)mg_instagramToastLiveMaterial;
- (BOOL)mg_instagramRightButtonContainsTap;
@end

@implementation MGNotificationPillView

#pragma mark - Factory

+ (MGNotificationPillView *)detachedPill {
    MGNotificationPillView *pill = [[MGNotificationPillView alloc] init];
    [pill applyCurrentVisualStyleAnimated:NO];
    pill.translatesAutoresizingMaskIntoConstraints = NO;

    pill.heightConstraint = [pill.heightAnchor constraintEqualToConstant:MGPillHeight()];
    pill.widthConstraint = [pill.widthAnchor constraintEqualToConstant:kDynamicMinWidth];
    [NSLayoutConstraint activateConstraints:@[
        pill.widthConstraint,
        pill.heightConstraint
    ]];

    return pill;
}

+ (instancetype)progressPill {
    MGNotificationPillView *pill = [self detachedPill];
    [pill configureForProgressMode];
    return pill;
}

+ (instancetype)toastPillWithTitle:(NSString *)title
                          subtitle:(NSString *)subtitle
                              icon:(UIImage *)icon
                              tone:(MGNotificationTone)tone {
    MGNotificationPillView *pill = [self detachedPill];
    [pill configureForToastModeWithTitle:title subtitle:subtitle icon:icon tone:tone];
    return pill;
}

- (void)setPresentationTopConstraint:(NSLayoutConstraint *)constraint {
    self.topConstraint = constraint;
}

#pragma mark - Init

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (!self)
        return nil;

    _cancellable = YES;
    self.layer.cornerRadius = kPillCorner;
    self.clipsToBounds = YES;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 0.65;
    self.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.18] CGColor];

    _blurView = [[UIVisualEffectView alloc] initWithEffect:MGNotificationPillBackgroundEffect()];
    _blurView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_blurView];

    [NSLayoutConstraint activateConstraints:@[
        [_blurView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_blurView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_blurView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_blurView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    ]];

    // Liquid Glass provides automatic content legibility (text/icons adapt to the
    // background luminosity behind the glass) ONLY for content placed inside the
    // effect view's contentView. On glass we therefore host the foreground there;
    // on material (iOS <= 18) we keep the existing parenting on self unchanged.
    UIView *contentHost = MGNotificationPillGlassActive() ? _blurView.contentView : self;

    _chromeOverlayView = [[UIView alloc] init];
    _chromeOverlayView.userInteractionEnabled = NO;
    _chromeOverlayView.translatesAutoresizingMaskIntoConstraints = NO;
    [contentHost addSubview:_chromeOverlayView];

    [NSLayoutConstraint activateConstraints:@[
        [_chromeOverlayView.topAnchor constraintEqualToAnchor:contentHost.topAnchor],
        [_chromeOverlayView.bottomAnchor constraintEqualToAnchor:contentHost.bottomAnchor],
        [_chromeOverlayView.leadingAnchor constraintEqualToAnchor:contentHost.leadingAnchor],
        [_chromeOverlayView.trailingAnchor constraintEqualToAnchor:contentHost.trailingAnchor],
    ]];

    _chromeGradientLayer = [CAGradientLayer layer];
    _chromeGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    _chromeGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    _chromeGradientLayer.opacity = 0.9;
    [_chromeOverlayView.layer addSublayer:_chromeGradientLayer];

    _iconBadgeView = [[UIView alloc] init];
    _iconBadgeView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconBadgeView.layer.cornerCurve = kCACornerCurveContinuous;
    _iconBadgeView.layer.cornerRadius = kIconBadgeSize / 2.0;
    _iconBadgeView.layer.borderWidth = 0.5;
    _iconBadgeView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.24] CGColor];
    _iconBadgeView.clipsToBounds = YES;
    [contentHost addSubview:_iconBadgeView];

    _iconBadgeGradientLayer = [CAGradientLayer layer];
    _iconBadgeGradientLayer.startPoint = CGPointMake(0.0, 0.2);
    _iconBadgeGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    [_iconBadgeView.layer insertSublayer:_iconBadgeGradientLayer atIndex:0];

    UIImage *arrowImage = [MGAssetUtils instagramIconNamed:@"download"
                                                  pointSize:16.0
                                              renderingMode:UIImageRenderingModeAlwaysTemplate];
    _iconView = [[UIImageView alloc] initWithImage:arrowImage];
    _iconView.tintColor = [UIColor colorWithWhite:1.0 alpha:0.96];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [_iconBadgeView addSubview:_iconView];

    [NSLayoutConstraint activateConstraints:@[
        [_iconBadgeView.leadingAnchor constraintEqualToAnchor:contentHost.leadingAnchor
                                                     constant:kHorizontalPad],
        [_iconBadgeView.centerYAnchor constraintEqualToAnchor:contentHost.centerYAnchor],
        [_iconBadgeView.widthAnchor constraintEqualToConstant:kIconBadgeSize],
        [_iconBadgeView.heightAnchor constraintEqualToConstant:kIconBadgeSize],
        [_iconView.centerXAnchor constraintEqualToAnchor:_iconBadgeView.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:_iconBadgeView.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:16.0],
        [_iconView.heightAnchor constraintEqualToConstant:16.0],
    ]];

    _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self applyCancelButtonStyle];
    _closeButton.layer.cornerRadius = 12.0;
    _closeButton.layer.cornerCurve = kCACornerCurveContinuous;
    _closeButton.layer.borderWidth = 0.5;
    _closeButton.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.22] CGColor];
    [_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [contentHost addSubview:_closeButton];

    [NSLayoutConstraint activateConstraints:@[
        [_closeButton.trailingAnchor constraintEqualToAnchor:contentHost.trailingAnchor
                                                    constant:-13.0],
        [_closeButton.centerYAnchor constraintEqualToAnchor:contentHost.centerYAnchor],
        [_closeButton.widthAnchor constraintEqualToConstant:24.0],
        [_closeButton.heightAnchor constraintEqualToConstant:24.0],
    ]];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.text = MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT");
    _titleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.98];
    [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote weight:UIFontWeightSemibold] to:_titleLabel];
    _titleLabel.numberOfLines = 1;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _subtitleLabel = [[UILabel alloc] init];
    _subtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.8];
    [MGFont apply:[MGFont monospacedDigitFontForStyle:MGFontStyleCaption2 weight:UIFontWeightMedium] to:_subtitleLabel];
    _subtitleLabel.numberOfLines = 1;
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitleLabel.hidden = YES;

    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    _progressView.translatesAutoresizingMaskIntoConstraints = NO;
    _progressView.hidden = YES;
    _progressView.progress = 0.0f;
    _progressView.clipsToBounds = YES;
    _progressView.layer.cornerCurve = kCACornerCurveContinuous;
    _progressView.layer.cornerRadius = 0.0;

    _progressRowContainer = [[UIView alloc] init];
    _progressRowContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _progressRowContainer.backgroundColor = [UIColor clearColor];
    _progressRowContainer.hidden = YES;
    [_progressRowContainer addSubview:_progressView];

    _progressHeightConstraint = [_progressView.heightAnchor constraintEqualToConstant:0.0];
    _progressRowHeightConstraint = [_progressRowContainer.heightAnchor constraintEqualToConstant:0.0];
    [NSLayoutConstraint activateConstraints:@[
        [_progressView.leadingAnchor constraintEqualToAnchor:_progressRowContainer.leadingAnchor],
        [_progressView.trailingAnchor constraintEqualToAnchor:_progressRowContainer.trailingAnchor],
        [_progressView.centerYAnchor constraintEqualToAnchor:_progressRowContainer.centerYAnchor],
        _progressHeightConstraint,
        _progressRowHeightConstraint,
    ]];

    _textStack = [[UIStackView alloc] initWithArrangedSubviews:@[ _titleLabel, _subtitleLabel, _progressRowContainer ]];
    _textStack.axis = UILayoutConstraintAxisVertical;
    _textStack.spacing = 2.0;
    _textStack.alignment = UIStackViewAlignmentFill;
    _textStack.distribution = UIStackViewDistributionFill;
    _textStack.translatesAutoresizingMaskIntoConstraints = NO;
    [contentHost addSubview:_textStack];

    _textCenterYConstraint = [_textStack.centerYAnchor constraintEqualToAnchor:contentHost.centerYAnchor];
    _textTrailingWithButtonConstraint = [_textStack.trailingAnchor constraintEqualToAnchor:_closeButton.leadingAnchor constant:-10.0];
    _textTrailingWithoutButtonConstraint = [_textStack.trailingAnchor constraintLessThanOrEqualToAnchor:contentHost.trailingAnchor constant:-kHorizontalPad];

    [NSLayoutConstraint activateConstraints:@[
        [_textStack.leadingAnchor constraintEqualToAnchor:_iconBadgeView.trailingAnchor
                                                 constant:10.0],
        _textCenterYConstraint,
        _textTrailingWithButtonConstraint
    ]];

    [_progressView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [_progressView setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [_progressRowContainer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    tap.delegate = self;
    [self addGestureRecognizer:tap];
    _tapGesture = tap;

    self.tone = MGPillVisualToneInfo;
    [self applyTone:self.tone animated:NO];

    // --- Dynamic style: progress ring on icon badge ---
    _progressRingTrackLayer = [CAShapeLayer layer];
    _progressRingTrackLayer.fillColor = [UIColor clearColor].CGColor;
    _progressRingTrackLayer.strokeColor = [[UIColor whiteColor] colorWithAlphaComponent:0.15].CGColor;
    _progressRingTrackLayer.lineWidth = kRingLineWidth;
    _progressRingTrackLayer.hidden = YES;
    [_iconBadgeView.layer addSublayer:_progressRingTrackLayer];

    _progressRingLayer = [CAShapeLayer layer];
    _progressRingLayer.fillColor = [UIColor clearColor].CGColor;
    _progressRingLayer.strokeColor = [UIColor whiteColor].CGColor;
    _progressRingLayer.lineWidth = kRingLineWidth;
    _progressRingLayer.lineCap = kCALineCapRound;
    _progressRingLayer.strokeStart = 0.0;
    _progressRingLayer.strokeEnd = 0.0;
    _progressRingLayer.hidden = YES;
    [_iconBadgeView.layer addSublayer:_progressRingLayer];

    // --- Dynamic style: pan gesture for swipe-to-dismiss ---
    _panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    _panGesture.enabled = NO;
    [self addGestureRecognizer:_panGesture];

    [self mg_installInstagramSkinIfNeeded];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.chromeGradientLayer.frame = self.chromeOverlayView.bounds;
    self.iconBadgeGradientLayer.frame = self.iconBadgeView.bounds;
    if (!self.progressView.hidden) {
        CGFloat h = CGRectGetHeight(self.progressView.bounds);
        if (h > 0.5) {
            self.progressView.layer.cornerRadius = h * 0.5;
        }
    }
    // Update ring path when icon badge bounds change
    [self mg_updateRingPath];
    [self mg_layoutInstagramToastOwnTint];
    [self mg_layoutInstagramProgressRing];
    [self mg_layoutInstagramLiveSubtitle];

    CGFloat effectiveCorner = CGRectGetHeight(self.bounds) / 2.0;
    self.layer.cornerRadius = effectiveCorner;
    self.blurView.layer.cornerRadius = effectiveCorner;
    self.chromeOverlayView.layer.cornerRadius = effectiveCorner;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                       cornerRadius:effectiveCorner]
                                .CGPath;
}

- (NSArray<UIColor *> *)chromeColorsForTone:(MGPillVisualTone)tone {
    (void)tone;
    return @[
        [UIColor colorWithWhite:0.0
                          alpha:0.0],
        [UIColor colorWithWhite:0.0
                          alpha:0.0]
    ];
}

- (NSArray<UIColor *> *)badgeColorsForTone:(MGPillVisualTone)tone {
    UIColor *color = [self mg_toneColor:tone];
    return @[
        [color colorWithAlphaComponent:0.30],
        [color colorWithAlphaComponent:0.22]
    ];
}

- (NSArray<UIColor *> *)progressColorsForTone:(MGPillVisualTone)tone {
    UIColor *color = [self mg_toneColor:tone];
    return @[ color, color ];
}

- (UIColor *)titleColorForCurrentStyle {
    if (MGNotificationPillGlassActive())
        return [UIColor labelColor];
    return [UIColor colorWithWhite:1.0 alpha:0.98];
}

- (UIColor *)subtitleColorForCurrentStyle {
    if (MGNotificationPillGlassActive())
        return [UIColor secondaryLabelColor];
    return [UIColor colorWithWhite:1.0 alpha:0.82];
}

- (UIColor *)pillBorderColorForCurrentStyle {
    return [UIColor colorWithWhite:1.0 alpha:0.10];
}

- (UIColor *)iconBadgeBorderColorForCurrentStyle {
    return [UIColor colorWithWhite:1.0 alpha:0.12];
}

- (UIColor *)closeButtonBorderColorForCurrentStyle {
    return [UIColor colorWithWhite:1.0 alpha:0.22];
}

- (void)updateProgressViewColorsForTone:(MGPillVisualTone)tone {
    NSArray<UIColor *> *progressColors = [self progressColorsForTone:tone];
    if (progressColors.count > 0) {
        self.progressView.progressTintColor = progressColors[0];
    }
    self.progressView.trackTintColor = [self progressTrackBackgroundColorForCurrentStyle];
}

- (UIColor *)progressTrackBackgroundColorForCurrentStyle {
    return [[UIColor whiteColor] colorWithAlphaComponent:0.18];
}

- (NSArray *)gradientColorsFrom:(NSArray<UIColor *> *)colors {
    NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:colors.count];
    for (UIColor *color in colors) {
        [cgColors addObject:(id)color.CGColor];
    }
    return cgColors;
}

- (UIImage *)defaultIconForTone:(MGPillVisualTone)tone {
    switch (tone) {
    case MGPillVisualToneSuccess:
        return MGNotificationIconNamed(@"circle_check_filled", self.instagramSkin);
    case MGPillVisualToneError:
        return MGNotificationIconNamed(@"error_filled", self.instagramSkin);
    case MGPillVisualToneInfo:
    default:
        return MGNotificationIconNamed(@"info_filled", self.instagramSkin);
    }
}

- (UIColor *)iconTintForTone:(MGPillVisualTone)tone {
    (void)tone;
    if (MGNotificationPillGlassActive())
        return [UIColor labelColor];
    return [UIColor colorWithWhite:1.0 alpha:0.95];
}

- (UIColor *)cancelButtonTintColor {
    if (MGNotificationPillGlassActive())
        return [UIColor labelColor];
    return [UIColor colorWithWhite:1.0 alpha:0.83];
}

- (UIColor *)cancelButtonBackgroundColor {
    return [UIColor colorWithWhite:1.0 alpha:0.14];
}

- (UIColor *)retryButtonTintColor {
    return [UIColor colorWithWhite:1.0 alpha:0.95];
}

- (UIColor *)retryButtonBackgroundColor {
    return [UIColor colorWithRed:0.95 green:0.33 blue:0.44 alpha:0.24];
}

- (void)applyCurrentVisualStyleAnimated:(BOOL)animated {
    // Instagram's toast view draws its own background and shadow, and the pill's own
    // chrome is hidden under it, so there is nothing to restyle. The pill's code calls
    // this on every progress tick, inside an animation.
    if (self.instagramSkin) {
        self.layer.borderWidth = 0.0;
        self.layer.shadowOpacity = 0.0;
        self.panGesture.enabled = YES;
        return;
    }
    void (^applyColors)(void) = ^{
        BOOL glassActive = MGNotificationPillGlassActive();
        // Keep the effect in sync with the toggle, and drop the hand-rolled
        // border that fakes depth on flat material — Liquid Glass renders its
        // own edge/specular, so the manual border fights it.
        self.blurView.effect = MGNotificationPillBackgroundEffect();
        self.layer.borderWidth = glassActive ? 0.0 : 0.65;

        self.layer.borderColor = [self pillBorderColorForCurrentStyle].CGColor;
        self.iconBadgeView.layer.borderColor = [self iconBadgeBorderColorForCurrentStyle].CGColor;
        self.closeButton.layer.borderColor = [self closeButtonBorderColorForCurrentStyle].CGColor;
        self.chromeGradientLayer.colors = [self gradientColorsFrom:[self chromeColorsForTone:self.tone]];
        self.iconBadgeGradientLayer.colors = [self gradientColorsFrom:[self badgeColorsForTone:self.tone]];
        [self updateProgressViewColorsForTone:self.tone];
        self.titleLabel.textColor = [self titleColorForCurrentStyle];
        self.subtitleLabel.textColor = [self subtitleColorForCurrentStyle];

        self.clipsToBounds = NO;

        CGFloat effectiveCorner = CGRectGetHeight(self.bounds) / 2.0;
        if (effectiveCorner < 1.0)
            effectiveCorner = kPillCorner;
        self.layer.cornerRadius = effectiveCorner;
        self.blurView.layer.cornerRadius = effectiveCorner;
        self.blurView.layer.cornerCurve = kCACornerCurveContinuous;
        self.blurView.clipsToBounds = YES;
        self.chromeOverlayView.layer.cornerRadius = effectiveCorner;
        self.chromeOverlayView.layer.cornerCurve = kCACornerCurveContinuous;
        self.chromeOverlayView.clipsToBounds = YES;

        self.chromeGradientLayer.opacity = 0.0;
        BOOL glowEnabled = [MGUtils getBoolPref:@"notifs_pill_glow"];
        UIColor *glowColor = [self mg_glowColorForTone:self.tone];
        self.layer.shadowColor = glowColor.CGColor;
        self.layer.shadowOpacity = glowEnabled ? 0.50 : 0.0;
        self.layer.shadowRadius = glowEnabled ? 20.0 : 0.0;
        self.layer.shadowOffset = CGSizeMake(0.0, glowEnabled ? 4.0 : 0.0);
        self.layer.shadowPath = glowEnabled
                                    ? [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:effectiveCorner].CGPath
                                    : nil;

        NSArray<UIColor *> *progressColors = [self progressColorsForTone:self.tone];
        self.progressRingLayer.strokeColor = (progressColors.count > 0)
                                                 ? progressColors[0].CGColor
                                                 : [UIColor whiteColor].CGColor;

        self.panGesture.enabled = YES;
    };

    if (!animated) {
        applyColors();
        return;
    }

    [UIView animateWithDuration:0.25
                          delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         applyColors();
                     }
                     completion:nil];
}

- (void)applyTone:(MGPillVisualTone)tone animated:(BOOL)animated {
    self.tone = tone;
    [self applyCurrentVisualStyleAnimated:animated];
}

- (CGFloat)mg_subtitleRowLayoutHeight {
    UIFont *font = self.subtitleLabel.font ?: [MGFont monospacedDigitFontForStyle:MGFontStyleCaption2 weight:UIFontWeightMedium];
    return ceil(font.lineHeight);
}

- (CGFloat)mg_progressBarHeightMatchingSubtitle {
    CGFloat line = [self mg_subtitleRowLayoutHeight];
    CGFloat third = line / 3.0;
    return MAX(2.0, ceil(third));
}

// The pill's own height for its state. Instagram's toast is sized by what Instagram
// measures instead (see -mg_syncInstagramSkin): resetting it here, even when a sync
// put it back a moment later, made the toast bounce on every progress tick.
- (void)mg_setPillHeight:(CGFloat)height {
    if (self.instagramSkin)
        return;
    self.heightConstraint.constant = height;
}

- (void)mg_applyProgressModeInfoIcon {
    self.iconView.image = MGNotificationIconNamed(@"info_filled", self.instagramSkin);
    self.iconView.tintColor = [self iconTintForTone:MGPillVisualToneInfo];
}

// The subtitle is an arranged subview of the text stack, and UIStackView counts every
// hidden = YES made inside an animation: hiding an already hidden subtitle twice then
// takes two shows to bring it back, so the next toasts lost their subtitles. Only a
// real change is applied.
- (void)mg_setSubtitleHidden:(BOOL)hidden {
    if (self.subtitleLabel.hidden != hidden)
        self.subtitleLabel.hidden = hidden;
}

- (void)setProgressVisible:(BOOL)visible {
    self.progressRowContainer.hidden = YES;
    self.progressView.hidden = YES;
    self.progressRowHeightConstraint.constant = 0.0;
    self.progressHeightConstraint.constant = 0.0;
    self.progressRingTrackLayer.hidden = !visible;
    self.progressRingLayer.hidden = !visible;
    if (!visible) {
        self.progressRingLayer.strokeEnd = 0.0;
    }
}

- (void)setCloseButtonVisible:(BOOL)visible {
    self.closeButton.hidden = !visible;
    self.textTrailingWithButtonConstraint.active = visible;
    self.textTrailingWithoutButtonConstraint.active = !visible;
}

- (void)animateIconPulse {
    [UIView animateKeyframesWithDuration:0.32
                                   delay:0
                                 options:UIViewKeyframeAnimationOptionCalculationModeCubic
                              animations:^{
                                  [UIView addKeyframeWithRelativeStartTime:0.0
                                                          relativeDuration:0.55
                                                                animations:^{
                                                                    self.iconBadgeView.transform = CGAffineTransformMakeScale(1.08, 1.08);
                                                                }];
                                  [UIView addKeyframeWithRelativeStartTime:0.55
                                                          relativeDuration:0.45
                                                                animations:^{
                                                                    self.iconBadgeView.transform = CGAffineTransformIdentity;
                                                                }];
                              }
                              completion:nil];
}

- (void)updateToastWidthForTitle:(NSString *)title subtitle:(NSString *)subtitle {
    if (!self.widthConstraint) {
        return;
    }

    [self mg_updateDynamicWidthForTitle:title subtitle:subtitle hasButton:!self.closeButton.hidden];
}

- (void)configureForProgressMode {
    [self mg_stopIndeterminateSpin];
    self.mode = MGNotificationPillModeProgress;
    self.isCompleted = NO;
    self.isErrorState = NO;
    self.usesAutomaticProgressSubtitle = YES;
    self.tone = MGPillVisualToneInfo;
    self.currentProgress = 0.0f;
    self.currentBytesWritten = 0;
    self.currentBytesExpected = 0;
    self.subtitleLabel.text = [self mg_progressSubtitleForProgress:self.currentProgress];
    [self mg_setSubtitleHidden:(self.subtitleLabel.text.length == 0)];
    self.titleLabel.text = MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT");
    self.progressView.progress = 0.0f;

    [self setCloseButtonVisible:self.cancellable];
    [self mg_setPillHeight:[self mg_dynamicHeightForButton:self.cancellable]];
    [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:self.subtitleLabel.text hasButton:self.cancellable];
    self.progressRingLayer.strokeEnd = 0.0;

    [self setProgressVisible:YES];

    [self mg_applyProgressModeInfoIcon];
    [self applyCancelButtonStyle];
    [self applyTone:MGPillVisualToneInfo animated:YES];
    [self mg_syncInstagramSkin];
    [self layoutIfNeeded];
}

- (MGPillVisualTone)visualToneFromPublicTone:(MGNotificationTone)tone {
    switch (tone) {
    case MGNotificationToneError:
        return MGPillVisualToneError;
    case MGNotificationToneSuccess:
        return MGPillVisualToneSuccess;
    case MGNotificationToneInfo:
    default:
        return MGPillVisualToneInfo;
    }
}

- (void)configureForToastModeWithTitle:(NSString *)title
                              subtitle:(NSString *)subtitle
                                  icon:(UIImage *)icon
                                  tone:(MGNotificationTone)tone {
    self.mode = MGNotificationPillModeToast;
    self.isCompleted = NO;
    self.isErrorState = NO;
    self.onCancel = nil;
    self.onRetry = nil;
    self.onTapWhenCompleted = nil;

    self.titleLabel.text = title.length ? title : MGL(@"SETTINGS_WHATS_NEW_DONE_TEXT");
    self.subtitleLabel.text = subtitle;
    [self mg_setSubtitleHidden:(subtitle.length == 0)];
    [self updateToastWidthForTitle:self.titleLabel.text subtitle:subtitle];

    // A toast has no button; the one from a previous progress state is hidden below.
    [self mg_setPillHeight:[self mg_dynamicHeightForButton:NO]];
    [self setProgressVisible:NO];
    [self setCloseButtonVisible:NO];

    MGPillVisualTone visualTone = [self visualToneFromPublicTone:tone];
    UIImage *resolvedIcon = (visualTone == MGPillVisualToneInfo)
                                ? (icon ?: [self defaultIconForTone:visualTone])
                                : [self defaultIconForTone:visualTone];
    self.iconView.image = resolvedIcon;
    self.iconView.tintColor = [self iconTintForTone:visualTone];
    [self applyTone:visualTone animated:YES];

    [UIView animateWithDuration:0.24
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         [self layoutIfNeeded];
                     }
                     completion:nil];
    [self mg_syncInstagramSkin];
    [self animateIconPulse];
}

- (void)refreshVisualStyleAnimated:(BOOL)animated {
    [self applyCurrentVisualStyleAnimated:animated];
    // Instagram's toast takes its tint and appearance from the skin sync instead.
    [self mg_syncInstagramSkin];
}

- (void)updateToastWithTitle:(NSString *)title
                    subtitle:(NSString *)subtitle
                        icon:(UIImage *)icon
                        tone:(MGNotificationTone)tone {
    [UIView transitionWithView:self
                      duration:0.24
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent |
                               UIViewAnimationOptionAllowUserInteraction
                    animations:^{
                        [self mg_stopIndeterminateSpin];
                        [self configureForToastModeWithTitle:title subtitle:subtitle icon:icon tone:tone];
                    }
                    completion:nil];
}

- (void)applyCancelButtonStyle {
    UIImage *closeImage = [MGAssetUtils instagramIconNamed:@"xmark"
                                                  pointSize:12.0
                                              renderingMode:UIImageRenderingModeAlwaysTemplate];
    [self.closeButton setImage:closeImage forState:UIControlStateNormal];
    self.closeButton.tintColor = [self cancelButtonTintColor];
    self.closeButton.backgroundColor = [self cancelButtonBackgroundColor];
}

- (void)applyErrorDismissButtonStyle {
    [self applyCancelButtonStyle];
    self.closeButton.backgroundColor = [self retryButtonBackgroundColor];
    self.closeButton.tintColor = [self retryButtonTintColor];
}

- (NSString *)mg_progressSubtitleForProgress:(float)progress {
    return [self mg_progressSubtitleForProgress:progress
                                    bytesWritten:self.currentBytesWritten
                              totalBytesExpected:self.currentBytesExpected];
}

- (NSString *)mg_byteCountString:(int64_t)bytes {
    if (bytes < 0)
        bytes = 0;
    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleFile;
    formatter.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseMB | NSByteCountFormatterUseGB;
    formatter.includesUnit = YES;
    formatter.includesCount = YES;
    formatter.zeroPadsFractionDigits = NO;
    return [formatter stringFromByteCount:bytes];
}

- (NSString *)mg_progressSubtitleForProgress:(float)progress bytesWritten:(int64_t)bytesWritten totalBytesExpected:(int64_t)totalBytesExpected {
    float sanitized = [self sanitizedProgressValue:progress];
    NSInteger percent = (NSInteger)lroundf(sanitized * 100.0f);
    percent = MAX(0, MIN(100, percent));
    NSString *percentString = [NSString stringWithFormat:@"%3ld%%", (long)percent];

    NSString *style = [MGUtils getStringPref:kMGNotificationProgressSubtitleStyleKey];
    if (style.length == 0)
        style = @"both";
    if ([style isEqualToString:@"off"]) {
        return nil;
    }
    if ([style isEqualToString:@"percent"]) {
        return percentString;
    }

    BOOL hasByteTotals = (bytesWritten > 0 && totalBytesExpected > 0);
    NSString *bytesString = hasByteTotals
                                ? [NSString stringWithFormat:MGL(@"DOWNLOADS_PROGRESS_BYTES_OF_TOTAL_FORMAT"),
                                                             [self mg_byteCountString:bytesWritten],
                                                             [self mg_byteCountString:totalBytesExpected]]
                                : nil;

    if ([style isEqualToString:@"bytes"]) {
        return bytesString.length > 0 ? bytesString : percentString;
    }

    if (bytesString.length > 0) {
        return [NSString stringWithFormat:@"%@ • %@", percentString, bytesString];
    }
    return percentString;
}

- (void)mg_applyAutomaticProgressSubtitleIfNeeded {
    if (self.mode != MGNotificationPillModeProgress ||
        !self.usesAutomaticProgressSubtitle ||
        self.isCompleted ||
        self.isErrorState) {
        return;
    }

    NSString *subtitle = [self mg_progressSubtitleForProgress:self.currentProgress];
    if ([self.subtitleLabel.text isEqualToString:subtitle]) {
        return;
    }

    self.subtitleLabel.text = subtitle;
    [self mg_setSubtitleHidden:(subtitle.length == 0)];
    [self mg_setPillHeight:[self mg_dynamicHeightForButton:!self.closeButton.hidden]];
    [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:subtitle hasButton:!self.closeButton.hidden];
    [self mg_syncInstagramSkin];
}

#pragma mark - Public

- (float)sanitizedProgressValue:(float)progress {
    if (!isfinite(progress)) {
        return self.currentProgress;
    }

    return fminf(1.0f, fmaxf(0.0f, progress));
}

- (void)setProgress:(float)progress animated:(BOOL)animated {
    [self setProgress:progress bytesWritten:self.currentBytesWritten totalBytesExpected:self.currentBytesExpected animated:animated];
}

// Work with no measurable progress (a single API request) has nothing to report as a
// percentage, so the ring spins as a short arc and the subtitle row is dropped
// entirely rather than sitting at a misleading "0%". Any real progress update takes
// the pill straight back to the determinate presentation.
- (void)setProgressIndeterminate:(BOOL)indeterminate {
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }
    if (self.indeterminate == indeterminate)
        return;

    if (!indeterminate) {
        [self mg_stopIndeterminateSpin];
        self.usesAutomaticProgressSubtitle = YES;
        [self mg_applyAutomaticProgressSubtitleIfNeeded];
        [self mg_setPillHeight:[self mg_dynamicHeightForButton:!self.closeButton.hidden]];
        [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:self.subtitleLabel.text hasButton:!self.closeButton.hidden];
        [self mg_syncInstagramSkin];
        [self layoutIfNeeded];
        return;
    }

    self.indeterminate = YES;
    self.usesAutomaticProgressSubtitle = NO;
    self.subtitleLabel.text = nil;
    [self mg_setSubtitleHidden:YES];
    [self mg_setPillHeight:MGPillHeight()];
    [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:nil hasButton:!self.closeButton.hidden];

    [self setProgressVisible:YES];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.progressRingLayer.strokeEnd = 0.28;
    [CATransaction commit];

    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @(0.0);
    spin.toValue = @(2.0 * M_PI);
    spin.duration = 0.9;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [self.progressRingLayer addAnimation:spin forKey:@"mg_indeterminateSpin"];

    [self mg_syncInstagramSkin];
    [self layoutIfNeeded];
}

- (void)mg_stopIndeterminateSpin {
    if (!self.indeterminate)
        return;
    self.indeterminate = NO;
    [self.progressRingLayer removeAnimationForKey:@"mg_indeterminateSpin"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.progressRingLayer.strokeEnd = (CGFloat)self.currentProgress;
    [CATransaction commit];
}

- (void)setProgress:(float)progress
          bytesWritten:(int64_t)bytesWritten
    totalBytesExpected:(int64_t)totalBytesExpected
              animated:(BOOL)animated {
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }
    [self setProgressIndeterminate:NO];

    _currentProgress = [self sanitizedProgressValue:progress];
    self.currentBytesWritten = MAX((int64_t)0, bytesWritten);
    self.currentBytesExpected = MAX((int64_t)0, totalBytesExpected);

    if (self.isErrorState || self.isCompleted) {
        if (self.onReturnedToProgress)
            self.onReturnedToProgress();
        self.isErrorState = NO;
        self.isCompleted = NO;
        self.usesAutomaticProgressSubtitle = YES;
        self.titleLabel.text = MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT");
        self.subtitleLabel.text = [self mg_progressSubtitleForProgress:self.currentProgress];
        [self mg_setSubtitleHidden:(self.subtitleLabel.text.length == 0)];
        [self setCloseButtonVisible:self.cancellable];
        [self mg_setPillHeight:[self mg_dynamicHeightForButton:self.cancellable]];
        [self setProgressVisible:YES];

        [self mg_applyProgressModeInfoIcon];
        [self applyTone:MGPillVisualToneInfo animated:YES];
        [self applyCancelButtonStyle];
    }

    if (!self.isCompleted) {
        [self setProgressVisible:YES];
        [self mg_applyProgressModeInfoIcon];
    }
    [self.progressView setProgress:self.currentProgress animated:animated];
    [self mg_applyAutomaticProgressSubtitleIfNeeded];

    if (animated) {
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.3];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
        self.progressRingLayer.strokeEnd = (CGFloat)self.currentProgress;
        [CATransaction commit];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.progressRingLayer.strokeEnd = (CGFloat)self.currentProgress;
        [CATransaction commit];
    }
    [self mg_syncInstagramSkin];
}

- (void)updateProgressTitle:(NSString *)title subtitle:(NSString *)subtitle {
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }

    [self mg_stopIndeterminateSpin];

    if ((self.isCompleted || self.isErrorState) && self.onReturnedToProgress)
        self.onReturnedToProgress();
    self.isCompleted = NO;
    self.isErrorState = NO;
    self.titleLabel.text = title.length > 0 ? title : MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT");
    self.usesAutomaticProgressSubtitle = (subtitle.length == 0);
    self.subtitleLabel.text = self.usesAutomaticProgressSubtitle
                                  ? [self mg_progressSubtitleForProgress:self.currentProgress]
                                  : subtitle;
    [self mg_setSubtitleHidden:(subtitle.length == 0)];
    if (self.usesAutomaticProgressSubtitle) {
        [self mg_setSubtitleHidden:(self.subtitleLabel.text.length == 0)];
    }

    [self setCloseButtonVisible:self.cancellable];
    [self mg_setPillHeight:[self mg_dynamicHeightForButton:self.cancellable]];
    [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:self.subtitleLabel.text hasButton:self.cancellable];

    [self setProgressVisible:YES];
    [self mg_applyProgressModeInfoIcon];
    [self applyTone:MGPillVisualToneInfo animated:YES];
    [self applyCancelButtonStyle];
    [self mg_syncInstagramSkin];

    [UIView animateWithDuration:0.2
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         [self layoutIfNeeded];
                     }
                     completion:nil];
}

- (void)showSuccess {
    [self showSuccessWithTitle:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_COMPLETE_TEXT") subtitle:nil icon:nil];
}

- (void)showSuccessWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(UIImage *)icon {
    [self mg_stopIndeterminateSpin];
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }

    self.isCompleted = YES;
    self.isErrorState = NO;
    self.usesAutomaticProgressSubtitle = NO;
    self.onCancel = nil;
    self.onRetry = nil;
    [self applyCancelButtonStyle];

    if (self.onTonePresented) {
        self.onTonePresented(MGNotificationToneSuccess);
    }

    UIImage *checkImage = [self defaultIconForTone:MGPillVisualToneSuccess];
    [self applyTone:MGPillVisualToneSuccess animated:YES];
    [UIView transitionWithView:self
                      duration:0.32
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
                        self.iconView.image = checkImage;
                        self.iconView.tintColor = [self iconTintForTone:MGPillVisualToneSuccess];
                        self.titleLabel.text = title.length ? title : MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_COMPLETE_TEXT");
                        self.subtitleLabel.text = subtitle;
                        [self mg_setSubtitleHidden:(subtitle.length == 0)];
                        [self updateToastWidthForTitle:self.titleLabel.text subtitle:subtitle];
                        [self setCloseButtonVisible:NO];
                        [self setProgressVisible:NO];
                        [self mg_setPillHeight:[self mg_dynamicHeightForButton:!self.closeButton.hidden]];
                        [self layoutIfNeeded];
                    }
                    completion:nil];
    [self mg_syncInstagramSkin];
    [self animateIconPulse];
}

- (void)showError:(NSString *)message {
    [self showErrorWithTitle:message subtitle:nil icon:nil];
}

- (void)showErrorWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(UIImage *)icon {
    [self mg_stopIndeterminateSpin];
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }

    self.isCompleted = NO;
    self.isErrorState = YES;
    self.usesAutomaticProgressSubtitle = NO;
    self.onTapWhenCompleted = nil;
    self.onTapWhenProgress = nil;
    self.onCancel = nil;
    [self applyErrorDismissButtonStyle];

    NSString *resolvedSubtitle = subtitle;
    if (self.onRetry && resolvedSubtitle.length == 0) {
        resolvedSubtitle = MGL(@"UI_NOTIFICATION_PILL_VIEW_TAP_RETRY_TEXT");
    }

    if (self.onTonePresented) {
        self.onTonePresented(MGNotificationToneError);
    }

    UIImage *errorImage = [self defaultIconForTone:MGPillVisualToneError];
    [self applyTone:MGPillVisualToneError animated:YES];
    [UIView transitionWithView:self
                      duration:0.32
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
                        self.iconView.image = errorImage;
                        self.iconView.tintColor = [self iconTintForTone:MGPillVisualToneError];
                        self.titleLabel.text = title.length ? title : MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_FAILED_TEXT");
                        self.subtitleLabel.text = resolvedSubtitle;
                        [self mg_setSubtitleHidden:(resolvedSubtitle.length == 0)];
                        [self updateToastWidthForTitle:self.titleLabel.text subtitle:resolvedSubtitle];
                        [self setCloseButtonVisible:YES];
                        [self setProgressVisible:NO];
                        [self mg_setPillHeight:[self mg_dynamicHeightForButton:!self.closeButton.hidden]];
                        [self layoutIfNeeded];
                    }
                    completion:nil];
    [self mg_syncInstagramSkin];
    [self animateIconPulse];
}

- (void)showInfoWithTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(UIImage *)icon {
    [self mg_stopIndeterminateSpin];
    if (self.mode != MGNotificationPillModeProgress) {
        [self configureForProgressMode];
    }

    self.isCompleted = YES;
    self.isErrorState = NO;
    self.usesAutomaticProgressSubtitle = NO;
    self.onCancel = nil;
    self.onRetry = nil;
    [self applyCancelButtonStyle];

    if (self.onTonePresented) {
        self.onTonePresented(MGNotificationToneInfo);
    }

    UIImage *infoImage = icon ?: [self defaultIconForTone:MGPillVisualToneInfo];
    [self applyTone:MGPillVisualToneInfo animated:YES];
    [UIView transitionWithView:self
                      duration:0.32
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
                        self.iconView.image = infoImage;
                        self.iconView.tintColor = [self iconTintForTone:MGPillVisualToneInfo];
                        self.titleLabel.text = title.length ? title : MGL(@"GALLERY_GALLERY_FILE_DETAILS_INFO_TEXT");
                        self.subtitleLabel.text = subtitle;
                        [self mg_setSubtitleHidden:(subtitle.length == 0)];
                        [self updateToastWidthForTitle:self.titleLabel.text subtitle:subtitle];
                        [self setCloseButtonVisible:NO];
                        [self setProgressVisible:NO];
                        [self mg_setPillHeight:[self mg_dynamicHeightForButton:!self.closeButton.hidden]];
                        [self layoutIfNeeded];
                    }
                    completion:nil];
    [self mg_syncInstagramSkin];
    [self animateIconPulse];
}

- (void)dismiss {
    [self dismissWithCompletion:nil];
}

- (void)dismissWithCompletion:(void (^)(void))completion {
    if (!self.superview) {
        if (completion)
            completion();
        return;
    }

    self.isDismissing = YES;
    self.isCompleted = NO;
    self.isErrorState = NO;
    self.onTapWhenCompleted = nil;
    self.onCancel = nil;
    self.onRetry = nil;

    self.iconBadgeView.transform = CGAffineTransformIdentity;
    self.closeButton.transform = CGAffineTransformIdentity;

    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    if (self.instagramSkin) {
        [self mg_dismissInstagramToastFromBottom:isBottom completion:completion];
        return;
    }
    if (isBottom) {
        self.topConstraint.constant = self.heightConstraint.constant + 10.0 - self.presentationBottomLift;
    } else {
        self.topConstraint.constant = -(self.heightConstraint.constant + 10.0);
    }
    CGAffineTransform exitTransform = isBottom ? CGAffineTransformConcat(CGAffineTransformMakeTranslation(0.0, 24.0), CGAffineTransformMakeScale(0.88, 0.88)) : MGPillEntranceTransform();

    [UIView animateWithDuration:0.28
        delay:0
        options:UIViewAnimationOptionCurveEaseIn
        animations:^{
            [self.superview layoutIfNeeded];
            self.alpha = 0;
            self.transform = exitTransform;
            self.iconBadgeView.transform = CGAffineTransformMakeScale(0.78, 0.78);
            self.closeButton.transform = CGAffineTransformMakeScale(0.84, 0.84);
        }
        completion:^(BOOL finished) {
            [self removeFromSuperview];
            if (self.onDidDismiss) {
                self.onDidDismiss();
            }
            if (completion)
                completion();
        }];
}

// Instagram's own toast leaves the way it came (measured on 453): a 0.3s ease in and
// out slide past the screen edge, no fade and no scale.
- (void)mg_dismissInstagramToastFromBottom:(BOOL)isBottom completion:(void (^)(void))completion {
    UIView *host = self.superview;
    CGFloat distance = isBottom ? CGRectGetHeight(host.bounds) - CGRectGetMinY(self.frame) : -CGRectGetMaxY(self.frame);
    CGAffineTransform exitTransform = CGAffineTransformTranslate(self.transform, 0.0, distance);
    [UIView animateWithDuration:0.3
        delay:0
        options:UIViewAnimationOptionCurveEaseInOut
        animations:^{
            self.transform = exitTransform;
        }
        completion:^(__unused BOOL finished) {
            [self removeFromSuperview];
            if (self.onDidDismiss)
                self.onDidDismiss();
            if (completion)
                completion();
        }];
}

#pragma mark - Private

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *touchedView = touch.view;
    if ([touchedView isDescendantOfView:self.closeButton]) {
        return NO;
    }

    return YES;
}

// The close button is drawn at 24pt; Apple's minimum touch target is 44pt. A pill
// whose width follows its text can shift the button while a download runs, so the
// target around it is what makes it hittable.
static CGFloat const kMGPillCloseButtonHitSide = 44.0;

- (BOOL)mg_closeButtonTakesTouches {
    UIButton *button = self.closeButton;
    return button && button.superview && !button.hidden && button.alpha > 0.01 && button.userInteractionEnabled && button.enabled;
}

- (CGRect)mg_closeButtonHitRect {
    CGRect frame = [self.closeButton convertRect:self.closeButton.bounds toView:self];
    CGFloat dx = MIN(0.0, (CGRectGetWidth(frame) - kMGPillCloseButtonHitSide) / 2.0);
    CGFloat dy = MIN(0.0, (CGRectGetHeight(frame) - kMGPillCloseButtonHitSide) / 2.0);
    return CGRectInset(frame, dx, dy);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if ([super pointInside:point withEvent:event])
        return YES;
    return [self mg_closeButtonTakesTouches] && CGRectContainsPoint([self mg_closeButtonHitRect], point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.userInteractionEnabled && !self.hidden && self.alpha > 0.01 && [self mg_closeButtonTakesTouches] &&
        CGRectContainsPoint([self mg_closeButtonHitRect], point))
        return self.closeButton;
    return [super hitTest:point withEvent:event];
}

- (void)handleTap {
    if (self.instagramSkin && [self mg_instagramRightButtonContainsTap]) {
        [self closeTapped];
        return;
    }

    if (self.mode == MGNotificationPillModeToast) {
        void (^onCompletedTap)(void) = [self.onTapWhenCompleted copy];
        [self dismissWithCompletion:^{
            if (onCompletedTap)
                onCompletedTap();
        }];
        return;
    }

    if (self.isErrorState && self.onRetry) {
        self.onRetry();
        return;
    }

    if (self.isErrorState && self.onTapWhenCompleted) {
        void (^onCompletedTap)(void) = [self.onTapWhenCompleted copy];
        [self dismissWithCompletion:^{
            if (onCompletedTap)
                onCompletedTap();
        }];
        return;
    }

    // The Instagram style has no separate dismiss button, so a failed pill with nothing
    // to retry or open is dismissed by tapping it.
    if (self.instagramSkin && self.isErrorState) {
        [self dismissWithCompletion:nil];
        return;
    }

    if (self.isCompleted) {
        void (^onCompletedTap)(void) = [self.onTapWhenCompleted copy];
        [self dismissWithCompletion:^{
            if (onCompletedTap) {
                onCompletedTap();
            }
        }];
        return;
    }

    // Body tap while still running: invoke the progress-tap hook without
    // dismissing (used to jump to the originating screen mid-operation).
    if (!self.isCompleted && self.onTapWhenProgress) {
        self.onTapWhenProgress();
    }
}

- (void)closeTapped {
    if (self.mode == MGNotificationPillModeToast) {
        [self dismissWithCompletion:nil];
        return;
    }

    if (self.isErrorState) {
        [self dismissWithCompletion:nil];
        return;
    }

    if (!self.isCompleted && !self.cancellable)
        return;

    if (!self.isCompleted && self.onCancel) {
        self.onCancel();
        return;
    }

    [self dismissWithCompletion:nil];
}

- (void)setCancellable:(BOOL)cancellable {
    if (_cancellable == cancellable)
        return;
    _cancellable = cancellable;
    if (self.mode != MGNotificationPillModeProgress || self.isCompleted || self.isErrorState)
        return;
    [self setCloseButtonVisible:cancellable];
    [self mg_setPillHeight:[self mg_dynamicHeightForButton:cancellable]];
    [self mg_updateDynamicWidthForTitle:self.titleLabel.text subtitle:self.subtitleLabel.hidden ? nil : self.subtitleLabel.text hasButton:cancellable];
    [self mg_syncInstagramSkin];
    [self layoutIfNeeded];
}

#pragma mark - Instagram Style

// Model cases of IGActionableConfirmationToastViewModel follow its ivar groups: text 0,
// photo 1, ..., localImage 5, ..., alert 8 (the last one confirmed live on 447). The
// local image case is the one that takes a plain UIImage icon.
static unsigned long long const kMGInstagramToastLocalImageSubtype = 5;
// Width a notification can use: its host's safe area, so it stays clear of side
// chrome (a status bar or side bar on a foldable). Equal to the screen width on a
// portrait iPhone.
static CGFloat MGNotificationAvailableWidth(UIView *view) {
    UIView *host = view.superview ?: view.window;
    if (!host) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive)
                continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow)
                    host = window;
            }
        }
    }
    if (!host)
        return CGRectGetWidth(UIScreen.mainScreen.bounds);
    return CGRectGetWidth(UIEdgeInsetsInsetRect(host.bounds, host.safeAreaInsets));
}

// Instagram presents its toast 8pt in from each edge of the safe area (measured
// against native toasts on a phone and on an 850pt-wide unfolded screen, with no
// width cap), against the pill's 12pt.
static CGFloat const kMGInstagramToastSideMargin = 8.0;
static CGFloat const kMGInstagramProgressRingWidth = 2.5;

static id MGInstagramToastIvar(id object, const char *name) {
    if (!object)
        return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    return ivar ? object_getIvar(object, ivar) : nil;
}

// The toast lives in MartyGram's own window, which doesn't follow Instagram's in-app
// appearance override, so it copies it from Instagram's window.
static UIUserInterfaceStyle MGInstagramAppInterfaceStyle(UIWindow *excluding) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window != excluding && window.isKeyWindow)
                return window.traitCollection.userInterfaceStyle;
        }
    }
    return UIUserInterfaceStyleUnspecified;
}

// The local image toast pads its content 12pt at the sides and 15pt at the top and
// bottom; Instagram's own confirmations (448, measured from the view hierarchy) pad
// 16pt all round: icon at 16,16 and 24pt, title 12pt after it, 56pt tall. MartyGram's
// toasts use a private subclass that re-pads the content after Instagram lays it out.
static CGFloat const kMGInstagramToastPadding = 16.0;
static CGFloat const kMGInstagramToastLocalImageVerticalPadding = 15.0;

static NSArray<UIView *> *MGInstagramToastContentViews(UIView *toastView) {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (NSString *name in @[ @"_localThumbnailImageView", @"_titleView", @"_subtitleView" ]) {
        Ivar ivar = class_getInstanceVariable(object_getClass(toastView), name.UTF8String);
        id view = ivar ? object_getIvar(toastView, ivar) : nil;
        if ([view isKindOfClass:UIView.class] && !((UIView *)view).hidden && !CGRectIsEmpty(((UIView *)view).frame) &&
            ((UIView *)view).superview)
            [views addObject:view];
    }
    return views;
}

// Where a text line has to end: before the right-hand button, or at the padding.
static CGFloat MGInstagramToastTextLimit(UIView *toastView) {
    CGFloat textLimit = CGRectGetWidth(toastView.bounds) - kMGInstagramToastPadding;
    for (NSString *name in @[ @"_rightButton", @"_rightStyledTextButton" ]) {
        Ivar ivar = class_getInstanceVariable(object_getClass(toastView), name.UTF8String);
        UIView *button = ivar ? object_getIvar(toastView, ivar) : nil;
        if ([button isKindOfClass:UIView.class] && !button.hidden && button.superview && !CGRectIsEmpty(button.frame))
            textLimit = MIN(textLimit, CGRectGetMinX([button.superview convertRect:button.frame toView:toastView]) - 12.0);
    }
    return textLimit;
}

static UIVisualEffectView *MGInstagramToastBackgroundEffectView(UIView *toastView);

// Instagram's toast redesign (gated server-side, read once into _isToastM2Enabled when
// the view is built, 450+) rounds a toast into a pill only up to 60pt tall and gives a
// taller one, any toast with a subtitle, the old 16pt corners. MartyGram's subtitled and
// progress toasts would then turn from pill to rounded rectangle and back as their
// subtitle comes and goes, so with the redesign on every height is a pill. Set inside
// the toast's own layout, so a height change animating in a spring takes the corners
// with it.
static void MGInstagramToastApplyPillCorners(UIView *toastView) {
    Ivar ivar = class_getInstanceVariable(object_getClass(toastView), "_isToastM2Enabled");
    if (!ivar)
        return;
    BOOL redesigned = *((BOOL *)((uint8_t *)(__bridge void *)toastView + ivar_getOffset(ivar)));
    CGFloat height = CGRectGetHeight(toastView.bounds);
    if (!redesigned || height < 1.0)
        return;
    CGFloat radius = height / 2.0;
    if (fabs(toastView.layer.cornerRadius - radius) < 0.01)
        return;
    toastView.layer.cornerRadius = radius;
    MGInstagramToastBackgroundEffectView(toastView).layer.cornerRadius = radius;
    if (toastView.layer.shadowPath)
        toastView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:toastView.bounds cornerRadius:radius].CGPath;
}

static void MGInstagramToastLayoutSubviews(UIView *self, SEL _cmd) {
    struct objc_super superInfo = {self, class_getSuperclass(object_getClass(self))};
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&superInfo, _cmd);
    MGInstagramToastApplyPillCorners(self);

    NSArray<UIView *> *views = MGInstagramToastContentViews(self);
    Ivar iconIvar = class_getInstanceVariable(object_getClass(self), "_localThumbnailImageView");
    UIView *icon = iconIvar ? object_getIvar(self, iconIvar) : nil;
    if (views.count == 0 || ![views containsObject:icon])
        return;

    // Frames in the toast's own space: the content sits inside its effect view.
    CGFloat dx = kMGInstagramToastPadding - [icon.superview convertPoint:icon.frame.origin toView:self].x;
    CGFloat minY = CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    for (UIView *view in views) {
        CGRect frame = [view.superview convertRect:view.frame toView:self];
        minY = MIN(minY, CGRectGetMinY(frame));
        maxY = MAX(maxY, CGRectGetMaxY(frame));
    }
    CGFloat dy = (CGRectGetHeight(self.bounds) - (maxY - minY)) / 2.0 - minY;

    // Text views are sized to their text, so they move whole. Only a line that would
    // now run into the right-hand button gives up the overlap.
    CGFloat textLimit = MGInstagramToastTextLimit(self);
    for (UIView *view in views) {
        CGRect frame = view.frame;
        frame.origin.x += dx;
        frame.origin.y += dy;
        if (view != icon) {
            CGFloat overflow = CGRectGetMaxX([view.superview convertRect:frame toView:self]) - textLimit;
            if (overflow > 0.0)
                frame.size.width = MAX(0.0, frame.size.width - overflow);
        }
        view.frame = frame;
    }
}

static CGSize MGInstagramToastSizeThatFits(UIView *self, SEL _cmd, CGSize fits) {
    struct objc_super superInfo = {self, class_getSuperclass(object_getClass(self))};
    CGSize size = ((CGSize(*)(struct objc_super *, SEL, CGSize))objc_msgSendSuper)(&superInfo, _cmd, fits);
    if (size.height >= 1.0)
        size.height += 2.0 * (kMGInstagramToastPadding - kMGInstagramToastLocalImageVerticalPadding);
    return size;
}

static Class MGInstagramToastViewClass(void) {
    static Class subclass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class base = NSClassFromString(@"IGActionableConfirmationToastView");
        if (!base)
            return;
        subclass = objc_allocateClassPair(base, "MGInstagramToastView", 0);
        if (!subclass) {
            subclass = NSClassFromString(@"MGInstagramToastView") ?: base;
            return;
        }
        class_addMethod(subclass, @selector(layoutSubviews), (IMP)MGInstagramToastLayoutSubviews, "v@:");
        class_addMethod(subclass, @selector(sizeThatFits:), (IMP)MGInstagramToastSizeThatFits,
                        method_getTypeEncoding(class_getInstanceMethod(base, @selector(sizeThatFits:))));
        objc_registerClassPair(subclass);
    });
    return subclass;
}

// The font Instagram rendered the subtitle in, read from its styled text: it follows the
// user's text size, so it is never assumed.
static UIFont *MGInstagramToastSubtitleFont(UIView *toastView, UIColor **color) {
    id subtitleView = MGInstagramToastIvar(toastView, "_subtitleView");
    @try {
        NSAttributedString *styled = [[subtitleView valueForKey:@"styledString"] valueForKey:@"attributedString"];
        if ([styled isKindOfClass:NSAttributedString.class] && styled.length > 0) {
            NSDictionary *attributes = [styled attributesAtIndex:0 effectiveRange:NULL];
            if (color && [attributes[NSForegroundColorAttributeName] isKindOfClass:UIColor.class])
                *color = attributes[NSForegroundColorAttributeName];
            if ([attributes[NSFontAttributeName] isKindOfClass:UIFont.class])
                return attributes[NSFontAttributeName];
        }
    } @catch (__unused NSException *exception) {
    }
    return nil;
}

static UIFont *MGInstagramMonospacedDigitFont(UIFont *font) {
    UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorByAddingAttributes:@{
        UIFontDescriptorFeatureSettingsAttribute : @[ @{
            UIFontFeatureTypeIdentifierKey : @(kNumberSpacingType),
            UIFontFeatureSelectorIdentifierKey : @(kMonospacedNumbersSelector),
        } ],
    }];
    return [UIFont fontWithDescriptor:descriptor size:font.pointSize];
}

// The progress line with `drops` parts taken out. The line is "primary • bytes • queue"
// with the middle and last parts optional: the byte sizes go first, then the queue
// position, and the first part (the percentage, or the sizes on their own) always stays.
static NSString *MGInstagramCompactProgressLine(NSString *line, NSUInteger drops) {
    NSMutableArray<NSString *> *parts = [[line componentsSeparatedByString:@" • "] mutableCopy];
    for (NSUInteger i = 0; i < drops && parts.count > 1; i++)
        [parts removeObjectAtIndex:parts.count >= 3 ? 1 : parts.count - 1];
    return [parts componentsJoinedByString:@" • "];
}

static NSUInteger MGInstagramProgressLinePartCount(NSString *line) {
    return [line componentsSeparatedByString:@" • "].count;
}

- (UIView *)mg_makeInstagramToastView {
    UIView *toastView = [[MGInstagramToastViewClass() alloc] initWithFrame:CGRectZero];
    // Touches stay with the pill (tap, swipe to dismiss, press feedback); the right
    // button is hit-tested in -handleTap.
    toastView.userInteractionEnabled = NO;
    toastView.translatesAutoresizingMaskIntoConstraints = NO;
    return toastView;
}

- (void)mg_attachInstagramToastView:(UIView *)toastView {
    [self insertSubview:toastView atIndex:0];
    [NSLayoutConstraint activateConstraints:@[
        [toastView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [toastView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [toastView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [toastView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    ]];
    self.instagramToastView = toastView;
}

// Instagram's toast keeps the previous subtitle when a model without one is
// configured, so dropping the subtitle (a finished download, a download turning into
// a lookup) takes a fresh view. Returns the old one, still attached, for
// -mg_retireInstagramToastView: to hand over without a visible swap.
- (UIView *)mg_replaceInstagramToastView {
    UIView *fresh = [self mg_makeInstagramToastView];
    if (!fresh)
        return nil;
    UIView *old = self.instagramToastView;
    // The old view keeps its tint until it leaves; the fresh one gets its own.
    self.instagramTintView = nil;
    self.instagramUntintedEffect = nil;
    self.instagramConfiguredSignature = nil;
    self.instagramShowsSubtitle = NO;
    [self mg_attachInstagramToastView:fresh];
    return old;
}

// What changes when a toast's content changes: Instagram's icon, title, subtitle and
// button, plus the progress ring and live progress line MartyGram draws over them.
static NSArray<UIView *> *MGInstagramToastFadingViews(UIView *toastView, NSArray<UIView *> *overlays) {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (NSString *name in @[ @"_localThumbnailImageView", @"_titleView", @"_subtitleView", @"_rightButton", @"_rightStyledTextButton" ]) {
        Ivar ivar = class_getInstanceVariable(object_getClass(toastView), name.UTF8String);
        id view = ivar ? object_getIvar(toastView, ivar) : nil;
        if ([view isKindOfClass:UIView.class] && ((UIView *)view).superview)
            [views addObject:view];
    }
    for (UIView *overlay in overlays) {
        if ([overlay isDescendantOfView:toastView])
            [views addObject:overlay];
    }
    return views;
}

// Hands over from a replaced toast so it reads as the same toast changing. The
// fresh one sits on top with its background hidden while the old content fades out
// under it and the fresh content fades in; then the backgrounds, which look the same,
// are swapped. Fading either toast whole would blink: glass doesn't take alpha.
- (void)mg_retireInstagramToastView:(UIView *)old oldTint:(UIView *)oldTint {
    UIView *fresh = self.instagramToastView;
    if (!old || old == fresh)
        return;
    UIVisualEffectView *freshBackground = MGInstagramToastBackgroundEffectView(fresh);
    if (!self.window || !freshBackground || !MGInstagramToastBackgroundEffectView(old)) {
        [oldTint removeFromSuperview];
        [old removeFromSuperview];
        return;
    }

    [self insertSubview:fresh aboveSubview:old];
    NSMutableArray<UIView *> *overlays = [NSMutableArray array];
    if (self.instagramProgressRing)
        [overlays addObject:self.instagramProgressRing];
    if (self.instagramLiveSubtitleLabel)
        [overlays addObject:self.instagramLiveSubtitleLabel];
    // The ring and live line are single views that move into whichever toast is
    // current, so they are never faded out with the old one: a later toast would
    // inherit them invisible. They only fade in with the fresh one.
    NSArray<UIView *> *oldContent = MGInstagramToastFadingViews(old, @[]);
    NSArray<UIView *> *freshContent = MGInstagramToastFadingViews(fresh, overlays);
    NSMutableArray<NSNumber *> *freshAlphas = [NSMutableArray array];
    for (UIView *view in freshContent) {
        [freshAlphas addObject:[overlays containsObject:view] ? @1.0 : @(view.alpha)];
        view.alpha = 0.0;
    }
    freshBackground.hidden = YES;
    self.instagramHandoffBackground = freshBackground;
    [UIView animateWithDuration:0.24
        delay:0
        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
        animations:^{
            for (UIView *view in oldContent)
                view.alpha = 0.0;
            [freshContent enumerateObjectsUsingBlock:^(UIView *view, NSUInteger index, __unused BOOL *stop) {
                view.alpha = freshAlphas[index].doubleValue;
            }];
        }
        completion:^(__unused BOOL finished) {
            freshBackground.hidden = NO;
            if (self.instagramHandoffBackground == freshBackground)
                self.instagramHandoffBackground = nil;
            [oldTint removeFromSuperview];
            [old removeFromSuperview];
        }];
}

- (void)mg_installInstagramSkinIfNeeded {
    Class toastClass = NSClassFromString(@"IGActionableConfirmationToastView");
    if (!MGNotificationUsesInstagramStyle() || !toastClass || !NSClassFromString(@"IGActionableConfirmationToastViewModel") ||
        ![toastClass instancesRespondToSelector:@selector(configureWithViewModel:)])
        return;

    UIView *toastView = [self mg_makeInstagramToastView];
    if (!toastView)
        return;
    self.instagramSkin = YES;

    // The pill keeps its own views as the state the rest of this class reads and
    // writes; they are only hidden. The close button is faded rather than hidden
    // because -setCloseButtonVisible: toggles its hidden flag.
    self.blurView.hidden = YES;
    self.chromeOverlayView.hidden = YES;
    self.iconBadgeView.hidden = YES;
    self.textStack.hidden = YES;
    self.closeButton.alpha = 0.0;
    self.closeButton.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;

    [self mg_attachInstagramToastView:toastView];

    // Progress is a ring in the icon slot: the toast has no room for a bar, and the
    // info glyph says nothing while a download runs.
    UIView *ring = [[UIView alloc] init];
    ring.userInteractionEnabled = NO;
    ring.hidden = YES;
    CAShapeLayer *ringTrack = [CAShapeLayer layer];
    CAShapeLayer *ringFill = [CAShapeLayer layer];
    for (CAShapeLayer *layer in @[ ringTrack, ringFill ]) {
        layer.fillColor = UIColor.clearColor.CGColor;
        layer.lineWidth = kMGInstagramProgressRingWidth;
        layer.lineCap = kCALineCapRound;
        [ring.layer addSublayer:layer];
    }
    ringFill.strokeEnd = 0.0;
    self.instagramProgressRing = ring;
    self.instagramProgressRingTrack = ringTrack;
    self.instagramProgressRingFill = ringFill;
}

// A template glyph redrawn at exactly the width the model reserves: the image view
// doesn't scale it up, so a smaller glyph would sit small in the middle of the slot.
// It's coloured afterwards to match the title (see -mg_colorInstagramIconLikeTitle).
- (UIImage *)mg_instagramIconForCurrentState {
    CGFloat side = kMGNotificationInstagramIconSize;
    // A blank glyph keeps the slot while the progress ring stands in for it.
    if ([self mg_instagramProgressRunning]) {
        static UIImage *blank;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            blank = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)]
                imageWithActions:^(__unused UIGraphicsImageRendererContext *context){
                }];
        });
        return blank;
    }
    UIImage *icon = self.iconView.image;
    if (!icon)
        return nil;
    CGSize source = icon.size;
    if (source.width < 1.0 || source.height < 1.0)
        return [icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    CGFloat scale = MIN(side / source.width, side / source.height);
    CGSize drawn = CGSizeMake(source.width * scale, source.height * scale);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    UIImage *sized = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        [icon drawInRect:CGRectMake((side - drawn.width) / 2.0, (side - drawn.height) / 2.0, drawn.width, drawn.height)];
    }];
    return [sized imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// The tone lives in the toast's tint, so the icon wears the title's colour, read from
// what Instagram actually rendered rather than guessed.
- (void)mg_colorInstagramIconLikeTitle {
    id iconView = MGInstagramToastIvar(self.instagramToastView, "_localThumbnailImageView");
    if ([iconView isKindOfClass:UIImageView.class])
        ((UIImageView *)iconView).tintColor = [self mg_instagramTitleColor];
}

- (UIColor *)mg_instagramTitleColor {
    UIView *toastView = self.instagramToastView;
    UIColor *titleColor = nil;
    id titleView = MGInstagramToastIvar(toastView, "_titleView");
    @try {
        NSAttributedString *text = [[titleView valueForKey:@"styledString"] valueForKey:@"attributedString"];
        if ([text isKindOfClass:NSAttributedString.class] && text.length > 0) {
            id color = [text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
            if ([color isKindOfClass:UIColor.class])
                titleColor = color;
        }
    } @catch (__unused NSException *exception) {
    }
    return titleColor ?: [UIColor.labelColor resolvedColorWithTraitCollection:toastView.traitCollection];
}

- (BOOL)mg_instagramProgressRunning {
    return self.mode == MGNotificationPillModeProgress && !self.isCompleted && !self.isErrorState;
}

static BOOL sMGInstagramToastInvertsAppearance = NO;
static BOOL sMGInstagramToastAppearanceSettled = NO;

static UIUserInterfaceStyle MGInstagramToastStyleForAppStyle(UIUserInterfaceStyle appStyle) {
    if (!sMGInstagramToastInvertsAppearance)
        return appStyle;
    return appStyle == UIUserInterfaceStyleDark ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

// A toast matching the app has light text in dark mode and dark text in light mode.
- (BOOL)mg_instagramToastContrastsWrongWayForAppStyle:(UIUserInterfaceStyle)appStyle {
    id titleView = MGInstagramToastIvar(self.instagramToastView, "_titleView");
    if (![titleView isKindOfClass:UIView.class])
        return NO;
    UIColor *color = [[self mg_instagramTitleColor] resolvedColorWithTraitCollection:((UIView *)titleView).traitCollection];
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        CGFloat white = 0.0;
        if (![color getWhite:&white alpha:&alpha])
            return NO;
        red = green = blue = white;
    }
    BOOL lightText = (0.299 * red + 0.587 * green + 0.114 * blue) > 0.5;
    return lightText != (appStyle == UIUserInterfaceStyleDark);
}

- (void)mg_syncInstagramSkin {
    if (!self.instagramSkin)
        return;

    UIUserInterfaceStyle appStyle = MGInstagramAppInterfaceStyle(self.window);
    if (appStyle == UIUserInterfaceStyleUnspecified)
        appStyle = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    UIUserInterfaceStyle style = MGInstagramToastStyleForAppStyle(appStyle);
    // Only on a real change: a trait update makes Instagram's toast restyle itself.
    if (self.overrideUserInterfaceStyle != style)
        self.overrideUserInterfaceStyle = style;

    BOOL running = [self mg_instagramProgressRunning];
    NSString *title = self.titleLabel.text ?: @"";
    NSString *fullSubtitle = self.subtitleLabel.hidden ? nil : self.subtitleLabel.text;
    // A ticking percent / bytes line would re-lay out and resize the toast on every
    // update, and Instagram's digits aren't fixed width. Instagram lays out a stand-in
    // with the same shape once, and the live numbers are drawn over it.
    BOOL liveLine = running && MGInstagramTextHasDigits(fullSubtitle) && MGInstagramToastIvar(self.instagramToastView, "_subtitleView");
    if (!running)
        self.instagramProgressLineDrops = 0;
    __block NSString *subtitle = fullSubtitle;
    NSString *liveSubtitle = nil;
    if (liveLine) {
        liveSubtitle = MGInstagramCompactProgressLine(fullSubtitle, self.instagramProgressLineDrops);
        subtitle = MGInstagramStableLayoutText(liveSubtitle);
    }
    // Stands in for the pill's close button, which a running pill shows unless
    // its work cannot be cancelled.
    NSString *buttonText = running && self.cancellable ? MGL(@"ALERT_ACTION_CANCEL") : nil;


    NSString *(^signatureForStyle)(UIUserInterfaceStyle) = ^NSString *(UIUserInterfaceStyle forStyle) {
        return [NSString stringWithFormat:@"%@\n%@\n%@\n%lu\n%p\n%ld\n%d",
                                          title, subtitle ?: @"", buttonText ?: @"",
                                          (unsigned long)self.tone, self.iconView.image, (long)forStyle,
                                          [MGUtils getBoolPref:kMGNotificationPillGlowEnabledKey]];
    };
    NSString *signature = signatureForStyle(style);
    UIView *replacedToast = nil;
    UIView *replacedTint = nil;
    if (![signature isEqualToString:self.instagramConfiguredSignature]) {
        if (self.instagramShowsSubtitle && subtitle.length == 0) {
            replacedTint = self.instagramTintView;
            replacedToast = [self mg_replaceInstagramToastView];
            if (!replacedToast)
                replacedTint = nil;
        }
        [self mg_configureInstagramToastWithTitle:title subtitle:subtitle buttonText:buttonText signature:signature];
        // Instagram draws its toast in the opposite appearance to the app's on some
        // builds (a dark toast over a light app). The toast follows the app here, so
        // the first toast checks which way the text Instagram rendered contrasts and
        // settles the appearance for every later one. Settled once, so a toast whose
        // appearance Instagram fixes itself can't flip back and forth.
        if (!sMGInstagramToastAppearanceSettled) {
            sMGInstagramToastAppearanceSettled = YES;
            if ([self mg_instagramToastContrastsWrongWayForAppStyle:appStyle]) {
                sMGInstagramToastInvertsAppearance = YES;
                style = MGInstagramToastStyleForAppStyle(appStyle);
                self.overrideUserInterfaceStyle = style;
                [self mg_configureInstagramToastWithTitle:title subtitle:subtitle buttonText:buttonText signature:signatureForStyle(style)];
                if ([self mg_instagramToastContrastsWrongWayForAppStyle:appStyle]) {
                    sMGInstagramToastInvertsAppearance = NO;
                    style = MGInstagramToastStyleForAppStyle(appStyle);
                    self.overrideUserInterfaceStyle = style;
                    [self mg_configureInstagramToastWithTitle:title subtitle:subtitle buttonText:buttonText signature:signatureForStyle(style)];
                }
            }
        }
        // At larger text sizes the whole progress line runs into the Cancel button.
        // Instagram would wrap it, and the toast would jump between one and two lines
        // as the numbers gain digits, so parts are dropped until it fits on one line.
        while (liveLine && self.instagramProgressLineDrops + 1 < MGInstagramProgressLinePartCount(fullSubtitle) &&
               ![self mg_instagramProgressLineFits:subtitle title:title buttonText:buttonText]) {
            self.instagramProgressLineDrops++;
            liveSubtitle = MGInstagramCompactProgressLine(fullSubtitle, self.instagramProgressLineDrops);
            subtitle = MGInstagramStableLayoutText(liveSubtitle);
            [self mg_configureInstagramToastWithTitle:title subtitle:subtitle buttonText:buttonText signature:signatureForStyle(style)];
        }
    }
    self.instagramLiveSubtitleText = liveSubtitle;
    [self mg_layoutInstagramLiveSubtitle];
    [self mg_layoutInstagramProgressRing];
    if (replacedToast)
        [self mg_retireInstagramToastView:replacedToast oldTint:replacedTint];

    // Re-applied on every sync: the pill's own code resets these to its fixed heights.
    CGFloat width = self.instagramContentSize.width;
    CGFloat height = self.instagramContentSize.height;
    if (fabs(self.widthConstraint.constant - width) < 0.5 && fabs(self.heightConstraint.constant - height) < 0.5)
        return;
    self.widthConstraint.constant = width;
    self.heightConstraint.constant = height;
    if (self.superview) {
        [UIView animateWithDuration:0.4
                              delay:0
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.6
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
                             [self.superview layoutIfNeeded];
                         }
                         completion:nil];
    }
}

static BOOL MGInstagramTextHasDigits(NSString *text) {
    return text.length > 0 && [text rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound;
}


// Every digit becomes the widest one, so the text Instagram measures keeps the live
// text's shape and only changes when a number gains a digit or the wording changes,
// never on a tick. A fixed wide stand-in per number would overstate a line like
// "74% • 1.4 MB of 1.4 MB • 1 of 2" enough to wrap it beside the Cancel button,
// and the toast would then be sized for two lines while showing one.
static NSString *MGInstagramStableLayoutText(NSString *text) {
    static NSRegularExpression *digits;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        digits = [NSRegularExpression regularExpressionWithPattern:@"\\d" options:0 error:NULL];
    });
    return [digits stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"0"];
}

// A toast that is never shown, for asking Instagram's layout how tall a toast would be.
static UIView *MGInstagramMeasuringToast(void) {
    static UIView *toast;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class toastClass = MGInstagramToastViewClass();
        if (toastClass)
            toast = [[toastClass alloc] initWithFrame:CGRectZero];
    });
    return toast;
}

// Whether Instagram lays a progress line's stand-in out on one line. Instagram decides
// where its subtitle wraps from its own metrics, which depend on the title and the
// button as well as the text, so the answer comes from its layout: the toast measured
// with the stand-in against the same toast with a one-character subtitle. A taller one
// means the stand-in wrapped. Measured on a toast that is never shown, so the visible
// one doesn't change while it is asked.
- (BOOL)mg_instagramProgressLineFits:(NSString *)layoutLine title:(NSString *)title buttonText:(NSString *)buttonText {
    UIView *probe = MGInstagramMeasuringToast();
    if (!probe || layoutLine.length == 0)
        return YES;
    probe.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    CGSize fits = CGSizeMake(MGNotificationAvailableWidth(self) - 2.0 * kMGInstagramToastSideMargin, CGFLOAT_MAX);
    [(IGActionableConfirmationToastView *)probe configureWithViewModel:[self mg_instagramToastModelWithTitle:title subtitle:@"0" buttonText:buttonText]];
    CGFloat oneLine = [probe sizeThatFits:fits].height;
    [(IGActionableConfirmationToastView *)probe configureWithViewModel:[self mg_instagramToastModelWithTitle:title subtitle:layoutLine buttonText:buttonText]];
    CGFloat laidOut = [probe sizeThatFits:fits].height;
    return oneLine < 1.0 || laidOut <= oneLine + 0.5;
}

// Draws the live progress line exactly where Instagram placed its stand-in, in the
// same font and colour but with fixed-width digits, and hides the stand-in.
- (void)mg_layoutInstagramLiveSubtitle {
    UIView *toastView = self.instagramToastView;
    id candidate = MGInstagramToastIvar(toastView, "_subtitleView");
    UIView *subtitleView = [candidate isKindOfClass:UIView.class] ? candidate : nil;
    NSString *text = self.instagramLiveSubtitleText;
    UILabel *label = self.instagramLiveSubtitleLabel;

    if (text.length == 0 || !subtitleView || subtitleView.hidden || CGRectIsEmpty(subtitleView.bounds)) {
        label.hidden = YES;
        subtitleView.alpha = 1.0;
        return;
    }

    if (!label) {
        label = [[UILabel alloc] init];
        label.userInteractionEnabled = NO;
        label.numberOfLines = 1;
        label.textAlignment = NSTextAlignmentNatural;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        self.instagramLiveSubtitleLabel = label;
    }
    if (label.superview != toastView)
        [toastView addSubview:label];
    // Ticks only change the text: the font, colour and frame are taken from the stand-in
    // when Instagram has just laid it out.
    if (!label.hidden && label.superview == toastView && !self.instagramLiveSubtitleNeedsStyle &&
        CGSizeEqualToSize(toastView.bounds.size, self.instagramLiveSubtitleStyledSize)) {
        if (![label.text isEqualToString:text])
            label.text = text;
        return;
    }
    self.instagramLiveSubtitleNeedsStyle = NO;
    self.instagramLiveSubtitleStyledSize = toastView.bounds.size;

    // The stand-in's frame is only current once Instagram has laid out its toast.
    [toastView layoutIfNeeded];

    UIColor *color = nil;
    UIFont *font = MGInstagramToastSubtitleFont(toastView, &color) ?: [MGFont fontForStyle:MGFontStyleFootnote];
    label.font = MGInstagramMonospacedDigitFont(font);
    label.textColor = color ?: UIColor.secondaryLabelColor;
    label.text = text;
    label.hidden = NO;
    subtitleView.alpha = 0.0;

    // The stand-in is sized to its own text, which Instagram measures with proportional
    // digits; the live line's fixed-width digits run a little wider. The live line takes
    // the stand-in's position and height but all the room up to the button, so it only
    // truncates when it genuinely runs out of space.
    CGRect frame = [subtitleView convertRect:subtitleView.bounds toView:toastView];
    frame.size.width = MAX(CGRectGetWidth(frame), MGInstagramToastTextLimit(toastView) - CGRectGetMinX(frame));
    label.frame = frame;
    [toastView bringSubviewToFront:label];
}

- (id)mg_instagramToastModelWithTitle:(NSString *)title subtitle:(NSString *)subtitle buttonText:(NSString *)buttonText {
    id model = [NSClassFromString(@"IGActionableConfirmationToastViewModel") new];
    @try {
        [model setValue:@(kMGInstagramToastLocalImageSubtype) forKey:@"subtype"];
        [model setValue:@"mg.notification" forKey:@"localImage_identifier"];
        [model setValue:[self mg_instagramIconForCurrentState] forKey:@"localImage_localImage"];
        [model setValue:@(kMGNotificationInstagramIconSize) forKey:@"localImage_imageWidth"];
        [model setValue:@YES forKey:@"localImage_shouldLayoutImageInMiddleVertically"];
        [model setValue:title forKey:@"localImage_annotatedTitleText"];
        [model setValue:subtitle forKey:@"localImage_annotatedSubtitleText"];
        if (buttonText.length > 0) {
            id button = [NSClassFromString(@"IGActionableConfirmationToastViewRightButtonContent") new];
            [button setValue:buttonText forKey:@"textButton_rightButtonText"];
            [model setValue:button forKey:@"localImage_rightButtonContent"];
        }
    } @catch (NSException *exception) {
        MGLogMessage(@"Notify", OS_LOG_TYPE_DEFAULT, @"Instagram toast model rejected a field: %@", exception.reason);
    }
    return model;
}

- (void)mg_configureInstagramToastWithTitle:(NSString *)title
                                    subtitle:(NSString *)subtitle
                                  buttonText:(NSString *)buttonText
                                   signature:(NSString *)signature {
    BOOL headlineChanged = self.instagramConfiguredSignature != nil &&
                           ![[self.instagramConfiguredSignature componentsSeparatedByString:@"\n"].firstObject isEqualToString:title];
    self.instagramConfiguredSignature = signature;
    self.instagramShowsSubtitle = subtitle.length > 0;
    self.instagramLiveSubtitleNeedsStyle = YES;
    MGLogMessage(@"Notify", OS_LOG_TYPE_DEBUG, @"Instagram toast configured: %@", [signature stringByReplacingOccurrencesOfString:@"\n" withString:@" | "]);

    id model = [self mg_instagramToastModelWithTitle:title subtitle:subtitle buttonText:buttonText];
    UIView *toastView = self.instagramToastView;
    void (^configure)(void) = ^{
        [(IGActionableConfirmationToastView *)toastView configureWithViewModel:model];
        [self mg_colorInstagramIconLikeTitle];
    };
    // Only the title cross-dissolves: a transition snapshots its view, and the glass
    // background can't be snapshotted, so dissolving the whole toast blinks it.
    id titleView = MGInstagramToastIvar(toastView, "_titleView");
    if (headlineChanged && self.superview && [titleView isKindOfClass:UIView.class]) {
        [UIView transitionWithView:titleView
                          duration:0.25
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                        animations:configure
                        completion:nil];
    } else {
        configure();
    }

    [self mg_applyInstagramToneTint];

    CGFloat maxWidth = MGNotificationAvailableWidth(self) - 2.0 * kMGInstagramToastSideMargin;
    CGSize size = [toastView sizeThatFits:CGSizeMake(maxWidth, CGFLOAT_MAX)];
    self.instagramContentSize = CGSizeMake(size.width >= 1.0 ? MIN(size.width, maxWidth) : maxWidth,
                                           size.height >= 1.0 ? size.height : kDynamicTallHeight);
}

static UIVisualEffectView *MGInstagramToastBackgroundEffectView(UIView *toastView) {
    id candidate = MGInstagramToastIvar(toastView, "_blurEffectView");
    if ([candidate isKindOfClass:UIVisualEffectView.class])
        return candidate;
    for (UIView *subview in toastView.subviews) {
        if ([subview isKindOfClass:UIVisualEffectView.class])
            return (UIVisualEffectView *)subview;
    }
    return nil;
}

// The toast's rounding, from the toast or from the full-size view that draws its background.
static CGFloat MGInstagramToastCornerRadius(UIView *toastView) {
    if (toastView.layer.cornerRadius >= 1.0)
        return toastView.layer.cornerRadius;
    CGSize size = toastView.bounds.size;
    for (UIView *subview in toastView.subviews) {
        if (subview.layer.cornerRadius >= 1.0 && fabs(CGRectGetWidth(subview.frame) - size.width) < 1.0 &&
            fabs(CGRectGetHeight(subview.frame) - size.height) < 1.0)
            return subview.layer.cornerRadius;
    }
    return MIN(size.height / 2.0, 16.0);
}

// Puts a tint hosted on the toast itself under its content but above any full-size view
// the toast draws its background with.
static void MGInstagramToastPlaceOwnTint(UIView *toastView, UIView *tintView) {
    UIView *backdrop = nil;
    CGSize size = toastView.bounds.size;
    for (UIView *subview in toastView.subviews) {
        if (subview == tintView || subview.hidden || subview.subviews.count > 0 || ![subview isMemberOfClass:UIView.class])
            continue;
        if (fabs(CGRectGetWidth(subview.frame) - size.width) < 1.0 && fabs(CGRectGetHeight(subview.frame) - size.height) < 1.0)
            backdrop = subview;
    }
    if (tintView.superview != toastView)
        [tintView removeFromSuperview];
    if (backdrop)
        [toastView insertSubview:tintView aboveSubview:backdrop];
    else
        [toastView insertSubview:tintView atIndex:0];
}

// With Glow on, tints Instagram's toast background with the tone colour the pill uses
// for its icon badge: Glow is the pill's tone colouring, and this is the Instagram
// style's. Liquid Glass takes the tint on the effect itself; the older material gets a
// colour layer under the toast's content. Reapplied after every configure, which may
// rebuild the background.
- (void)mg_applyInstagramToneTint {
    UIView *toastView = self.instagramToastView;
    if (!toastView)
        return;
    UIVisualEffectView *background = [self mg_instagramToastLiveMaterial];

    if (![MGUtils getBoolPref:kMGNotificationPillGlowEnabledKey]) {
        [self.instagramTintView removeFromSuperview];
        if (background && self.instagramUntintedEffect) {
            background.effect = self.instagramUntintedEffect;
            self.instagramUntintedEffect = nil;
        }
        return;
    }
    UIColor *tint = [self badgeColorsForTone:self.tone].firstObject;

    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass && [background.effect isKindOfClass:glassClass]) {
        [self.instagramTintView removeFromSuperview];
        UIColor *current = nil;
        @try {
            current = [background.effect valueForKey:@"tintColor"];
        } @catch (__unused NSException *exception) {
        }
        // Reassigning glass re-materialises it, which shows as a flash, so an
        // unchanged tint is left alone.
        if ([current isEqual:tint])
            return;
        // An untinted effect is Instagram's own, put back by a configure: the new base.
        if (!current || !self.instagramUntintedEffect)
            self.instagramUntintedEffect = background.effect;
        // An effect is applied by value, so the tint only takes when a tinted copy is
        // assigned back.
        UIVisualEffect *tinted = [self.instagramUntintedEffect copy];
        @try {
            [tinted setValue:tint forKey:@"tintColor"];
            background.effect = tinted;
        } @catch (NSException *exception) {
            MGLogMessage(@"Notify", OS_LOG_TYPE_DEFAULT, @"Glass effect rejected a tint: %@", exception.reason);
        }
        return;
    }

    UIView *tintView = self.instagramTintView;
    if (!tintView) {
        tintView = [[UIView alloc] init];
        tintView.userInteractionEnabled = NO;
        tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.instagramTintView = tintView;
    }
    UIView *host = background ? background.contentView : toastView;
    if (tintView.superview != host) {
        if (!background)
            MGLogMessage(@"Notify", OS_LOG_TYPE_DEFAULT, @"Instagram toast has no live material, tinting the toast itself");
        [tintView removeFromSuperview];
        tintView.frame = host.bounds;
        if (background)
            [host insertSubview:tintView atIndex:0];
        else
            MGInstagramToastPlaceOwnTint(toastView, tintView);
    }
    if (background) {
        tintView.layer.cornerRadius = 0.0;
        tintView.layer.masksToBounds = NO;
    } else {
        // The toast keeps its own corners unclipped for its shadow, so the tint
        // rounds itself to match.
        tintView.frame = host.bounds;
        tintView.layer.cornerRadius = MGInstagramToastCornerRadius(toastView);
        tintView.layer.cornerCurve = toastView.layer.cornerCurve;
        tintView.layer.masksToBounds = YES;
    }
    tintView.backgroundColor = tint;
}

// The effect view that draws the toast's background, or nil when the toast draws it
// itself. Older builds (410) keep an effect view that is missing, hidden or empty, and
// the visible background is the toast. Liquid Glass is always the live material: a
// fresh toast is configured before its first layout, when the glass is still zero
// sized, and a replaced toast's glass is hidden by the handoff, not by Instagram.
// Emptiness only counts once the toast itself has a size.
- (UIVisualEffectView *)mg_instagramToastLiveMaterial {
    UIView *toastView = self.instagramToastView;
    UIVisualEffectView *background = MGInstagramToastBackgroundEffectView(toastView);
    if (!background || !background.effect)
        return nil;
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass && [background.effect isKindOfClass:glassClass])
        return background;
    if (background.alpha < 0.01 || (background.hidden && background != self.instagramHandoffBackground))
        return nil;
    BOOL toastLaidOut = CGRectGetWidth(toastView.bounds) >= 1.0 && CGRectGetHeight(toastView.bounds) >= 1.0;
    if (toastLaidOut && (CGRectGetWidth(background.bounds) < 1.0 || CGRectGetHeight(background.bounds) < 1.0))
        return nil;
    return background;
}

// A tint hosted on the toast itself follows its size and rounding, which Instagram
// only settles in its own layout. The material is only known for sure once the toast
// has a size, so a tint placed for the wrong one before that is moved here.
- (void)mg_layoutInstagramToastOwnTint {
    UIView *toastView = self.instagramToastView;
    UIView *tintView = self.instagramTintView;
    if (!toastView || !tintView.superview)
        return;
    if (CGRectGetWidth(toastView.bounds) >= 1.0) {
        UIVisualEffectView *background = [self mg_instagramToastLiveMaterial];
        BOOL glass = background && NSClassFromString(@"UIGlassEffect") &&
                     [background.effect isKindOfClass:NSClassFromString(@"UIGlassEffect")];
        UIView *host = glass ? nil : (background ? background.contentView : toastView);
        if (tintView.superview != host) {
            [self mg_applyInstagramToneTint];
            tintView = self.instagramTintView;
        }
    }
    if (tintView.superview != toastView)
        return;
    [toastView layoutIfNeeded];
    tintView.frame = toastView.bounds;
    tintView.layer.cornerRadius = MGInstagramToastCornerRadius(toastView);
    MGInstagramToastPlaceOwnTint(toastView, tintView);
}

- (void)mg_layoutInstagramProgressRing {
    UIView *ring = self.instagramProgressRing;
    UIView *toastView = self.instagramToastView;
    id candidate = MGInstagramToastIvar(toastView, "_localThumbnailImageView");
    UIView *slot = [candidate isKindOfClass:UIView.class] ? candidate : nil;
    if (!ring || !slot || ![self mg_instagramProgressRunning]) {
        ring.hidden = YES;
        [ring.layer removeAnimationForKey:@"mg_indeterminateSpin"];
        return;
    }

    if (ring.superview != toastView)
        [toastView addSubview:ring];
    [toastView layoutIfNeeded];
    CGRect frame = [slot convertRect:slot.bounds toView:toastView];
    CGFloat side = MIN(kMGNotificationInstagramIconSize, MIN(CGRectGetWidth(frame), CGRectGetHeight(frame)));
    if (side < 1.0) {
        ring.hidden = YES;
        return;
    }
    ring.bounds = CGRectMake(0.0, 0.0, side, side);
    ring.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    ring.hidden = NO;
    [toastView bringSubviewToFront:ring];

    CGFloat radius = (side - kMGInstagramProgressRingWidth) / 2.0;
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(side / 2.0, side / 2.0)
                                                        radius:radius
                                                    startAngle:-M_PI_2
                                                      endAngle:-M_PI_2 + 2.0 * M_PI
                                                     clockwise:YES];
    // Same colour rule as the icon it replaces: the title's.
    UIColor *color = [self mg_instagramTitleColor];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAShapeLayer *layer in @[ self.instagramProgressRingTrack, self.instagramProgressRingFill ]) {
        layer.frame = ring.bounds;
        layer.path = path.CGPath;
    }
    self.instagramProgressRingTrack.strokeColor = [color colorWithAlphaComponent:0.22].CGColor;
    self.instagramProgressRingFill.strokeColor = color.CGColor;
    [CATransaction commit];

    if (self.indeterminate) {
        // A short arc spinning, like the pill's ring.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.instagramProgressRingFill.strokeEnd = 0.28;
        [CATransaction commit];
        if (![ring.layer animationForKey:@"mg_indeterminateSpin"]) {
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.fromValue = @(0.0);
            spin.toValue = @(2.0 * M_PI);
            spin.duration = 0.9;
            spin.repeatCount = HUGE_VALF;
            [ring.layer addAnimation:spin forKey:@"mg_indeterminateSpin"];
        }
        return;
    }
    [ring.layer removeAnimationForKey:@"mg_indeterminateSpin"];
    CGFloat progress = (CGFloat)self.currentProgress;
    if (fabs(self.instagramProgressRingFill.strokeEnd - progress) < 0.001)
        return;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.3];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    self.instagramProgressRingFill.strokeEnd = progress;
    [CATransaction commit];
}

- (BOOL)mg_instagramRightButtonContainsTap {
    // 448 renders text buttons through the styled button; 410 through the plain one.
    for (NSString *name in @[ @"_rightButton", @"_rightStyledTextButton" ]) {
        id candidate = MGInstagramToastIvar(self.instagramToastView, name.UTF8String);
        if (![candidate isKindOfClass:UIView.class])
            continue;
        UIView *button = candidate;
        if (!button.window || button.hidden || button.alpha < 0.01 || CGRectIsEmpty(button.bounds))
            continue;
        CGPoint point = [self.tapGesture locationInView:button];
        if (CGRectContainsPoint(CGRectInset(button.bounds, -10.0, -10.0), point))
            return YES;
    }
    return NO;
}

#pragma mark - Dynamic Style Helpers

- (void)mg_updateRingPath {
    CGRect bounds = self.iconBadgeView.bounds;
    if (CGRectIsEmpty(bounds))
        return;

    CGFloat inset = kRingLineWidth / 2.0 + 0.5;
    CGRect ringRect = CGRectInset(bounds, inset, inset);
    CGPoint center = CGPointMake(CGRectGetMidX(ringRect), CGRectGetMidY(ringRect));
    CGFloat radius = MIN(CGRectGetWidth(ringRect), CGRectGetHeight(ringRect)) / 2.0;

    // Start at 12 o'clock (-π/2), draw clockwise
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center
                                                        radius:radius
                                                    startAngle:-M_PI_2
                                                      endAngle:(-M_PI_2 + 2.0 * M_PI)
                                                     clockwise:YES];
    self.progressRingTrackLayer.path = path.CGPath;
    self.progressRingLayer.path = path.CGPath;
    self.progressRingTrackLayer.frame = bounds;
    self.progressRingLayer.frame = bounds;
}

- (UIColor *)mg_glowColorForTone:(MGPillVisualTone)tone {
    return [self mg_toneColor:tone];
}

// Instagram's own colours for each tone, resolved for what the notification sits on:
// the pill's material is always dark, while Liquid Glass and the Instagram style follow
// the appearance. Resolved here because the layers these feed take CGColors.
- (UIColor *)mg_toneColor:(MGPillVisualTone)tone {
    UIColor *color;
    switch (tone) {
    case MGPillVisualToneSuccess:
        color = [MGUtils MGColor_InstagramSuccess];
        break;
    case MGPillVisualToneError:
        color = [MGUtils MGColor_InstagramDestructive];
        break;
    case MGPillVisualToneInfo:
    default:
        color = [MGUtils MGColor_InstagramBlue];
        break;
    }
    UITraitCollection *traits = (self.instagramSkin || MGNotificationPillGlassActive())
                                    ? self.traitCollection
                                    : [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
    return [color resolvedColorWithTraitCollection:traits];
}

// The pill's height for the text it currently holds. A subtitle too long for one
// line at the pill's widest wraps onto a second and the pill grows by that line;
// past two lines it truncates as before. The width follows the text up to its
// cap, so the subtitle only ever wraps once the pill is already at full width.
- (CGFloat)mg_dynamicHeightForButton:(BOOL)hasButton {
    if (self.subtitleLabel.hidden) {
        self.subtitleLabel.numberOfLines = 1;
        return MGPillHeight();
    }
    // The Instagram style is laid out by Instagram's own toast view.
    if (self.instagramSkin) {
        self.subtitleLabel.numberOfLines = 1;
        return kDynamicTallHeight;
    }

    UIFont *font = self.subtitleLabel.font ?: [MGFont monospacedDigitFontForStyle:MGFontStyleCaption2 weight:UIFontWeightMedium];
    CGFloat subtitleWidth = ceil([self.subtitleLabel.text ?: @"" boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, font.lineHeight)
                                                                              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                                           attributes:@{NSFontAttributeName : font}
                                                                              context:nil]
                                     .size.width);
    CGFloat fixedWidth = kHorizontalPad + kIconBadgeSize + 10.0 + kHorizontalPad;
    if (hasButton)
        fixedWidth += 24.0 + 13.0 + 10.0;
    CGFloat screenMaxWidth = MAX(kDynamicMinWidth, MGNotificationAvailableWidth(self) - 24.0);
    CGFloat widestText = MIN(kDynamicMaxWidth, screenMaxWidth) - fixedWidth;

    BOOL wraps = subtitleWidth > widestText + 0.5;
    self.subtitleLabel.numberOfLines = wraps ? 2 : 1;
    return wraps ? MGPillTallHeight() + ceil(font.lineHeight) : MGPillTallHeight();
}

- (void)mg_updateDynamicWidthForTitle:(NSString *)title subtitle:(NSString *)subtitle hasButton:(BOOL)hasButton {
    // The Instagram style takes its size from Instagram's toast view instead.
    if (!self.widthConstraint || self.instagramSkin)
        return;

    UIFont *titleFont = self.titleLabel.font ?: [MGFont fontForStyle:MGFontStyleFootnote weight:UIFontWeightSemibold];
    UIFont *subtitleFont = self.subtitleLabel.font ?: [MGFont monospacedDigitFontForStyle:MGFontStyleCaption2 weight:UIFontWeightMedium];

    CGFloat titleWidth = 0.0;
    if (title.length > 0) {
        titleWidth = ceil([title boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, titleFont.lineHeight)
                                              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                           attributes:@{NSFontAttributeName : titleFont}
                                              context:nil]
                              .size.width);
    }

    CGFloat subtitleWidth = 0.0;
    if (subtitle.length > 0) {
        subtitleWidth = ceil([subtitle boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, subtitleFont.lineHeight)
                                                    options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                 attributes:@{NSFontAttributeName : subtitleFont}
                                                    context:nil]
                                 .size.width);
    }

    CGFloat textWidth = MAX(titleWidth, subtitleWidth);

    // icon padding + icon + gap + text + trailing padding
    CGFloat fixedWidth = kHorizontalPad + kIconBadgeSize + 10.0 + kHorizontalPad;
    if (hasButton) {
        fixedWidth += 24.0 + 13.0 + 10.0; // button width + trailing + gap
    }

    CGFloat targetWidth = ceil(textWidth) + fixedWidth;
    CGFloat screenMaxWidth = MAX(kDynamicMinWidth, MGNotificationAvailableWidth(self) - 24.0);
    targetWidth = MIN(MIN(kDynamicMaxWidth, screenMaxWidth), MAX(kDynamicMinWidth, targetWidth));

    CGFloat newWidth = targetWidth;
    CGFloat currentWidth = self.widthConstraint.constant;

    if (fabs(newWidth - currentWidth) < 1.0)
        return;

    self.widthConstraint.constant = newWidth;

    // Spring-animate the bounds change
    [UIView animateWithDuration:0.4
                          delay:0
         usingSpringWithDamping:0.72
          initialSpringVelocity:0.6
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         [self.superview layoutIfNeeded];
                     }
                     completion:nil];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.superview];
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];

    switch (pan.state) {
    case UIGestureRecognizerStateBegan:
        self.panOriginCenter = self.center;
        break;

    case UIGestureRecognizerStateChanged: {
        CGFloat yDelta = translation.y;
        if (isBottom) {
            // Bottom position: dismiss is down (positive values), rubberband up (negative values)
            if (yDelta < 0) {
                yDelta = yDelta * 0.25;
            }
        } else {
            // Top position: dismiss is up (negative values), rubberband down (positive values)
            if (yDelta > 0) {
                yDelta = yDelta * 0.25;
            }
        }
        self.center = CGPointMake(self.panOriginCenter.x, self.panOriginCenter.y + yDelta);
        // Instagram's toast follows the finger without fading.
        if (self.instagramSkin)
            break;

        // Fade out as it moves towards the dismissal direction
        CGFloat progress = 0.0;
        if (isBottom) {
            progress = MIN(1.0, MAX(0.0, yDelta / 60.0));
        } else {
            progress = MIN(1.0, MAX(0.0, -yDelta / 60.0));
        }
        self.alpha = 1.0 - (progress * 0.5);
        break;
    }

    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
        CGFloat velocity = [pan velocityInView:self.superview].y;
        CGFloat yOffset = self.center.y - self.panOriginCenter.y;

        BOOL shouldDismiss = NO;
        if (isBottom) {
            shouldDismiss = (yOffset > 20.0 || velocity > 300.0);
        } else {
            shouldDismiss = (yOffset < -20.0 || velocity < -300.0);
        }

        if (shouldDismiss) {
            [self dismiss];
        } else {
            // Snap back with spring
            [UIView animateWithDuration:0.4
                                  delay:0
                 usingSpringWithDamping:0.7
                  initialSpringVelocity:0.5
                                options:UIViewAnimationOptionCurveEaseOut
                             animations:^{
                                 self.center = self.panOriginCenter;
                                 self.alpha = 1.0;
                             }
                             completion:nil];
        }
        break;
    }

    default:
        break;
    }
}

#pragma mark - Dynamic Touch Feedback

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // Instagram's toast has no press effect.
    if (self.instagramSkin)
        return;

    [UIView animateWithDuration:0.15
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.transform = CGAffineTransformMakeScale(0.96, 0.96);
                     }
                     completion:nil];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    // Instagram's toast has no press effect.
    if (self.instagramSkin)
        return;

    [UIView animateWithDuration:0.3
                          delay:0
         usingSpringWithDamping:0.6
          initialSpringVelocity:0.8
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.transform = CGAffineTransformIdentity;
                     }
                     completion:nil];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    // Instagram's toast has no press effect.
    if (self.instagramSkin)
        return;

    [UIView animateWithDuration:0.3
                          delay:0
         usingSpringWithDamping:0.6
          initialSpringVelocity:0.8
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.transform = CGAffineTransformIdentity;
                     }
                     completion:nil];
}

@end
