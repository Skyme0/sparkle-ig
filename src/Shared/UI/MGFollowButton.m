#import "MGFollowButton.h"

#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "MGStrings.h"

#import <objc/runtime.h>
#import "MGFont.h"

// Instagram's own ordinals, device-verified identical on 410.1.0 and 444.0.0:
// 0 none, 1 loading, 2 follow, 3 following, 4 requested, 5 user not found,
// 6 follow back, 7 unblock. Class-dump output omits enumerations, so re-deriving
// them after an Instagram release means walking buttonState on a throwaway
// control and reading back its titleLabel. A wrong ordinal only mis-renders the
// control, so a shifted ladder shows the wrong label rather than misbehaving.
static long long const kMGNativeStateLoading = 1;
static long long const kMGNativeStateNotFollowing = 2;
static long long const kMGNativeStateFollowing = 3;
static long long const kMGNativeStateRequested = 4;
static long long const kMGNativeStateFollowBack = 6;

static CGFloat const kMGFollowButtonMinimumWidth = 88.0;
static CGFloat const kMGFollowButtonHeight = 32.0;
static CGFloat const kMGFollowButtonCornerRadius = 8.0;

static const void *kMGFollowButtonIsNativeKey = &kMGFollowButtonIsNativeKey;
static const void *kMGFollowButtonStateKey = &kMGFollowButtonStateKey;

// MARK: - MartyGram stand-in

/// Used when Instagram's control cannot be resolved. Owns its spinner so both
/// paths present an in-flight state the same way from the caller's side.
@interface MGFollowButtonFallback : UIButton
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation MGFollowButtonFallback

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote weight:UIFontWeightBold] to:self.titleLabel];
        self.layer.cornerRadius = kMGFollowButtonCornerRadius;
        self.clipsToBounds = YES;

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;
        _spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_spinner];

        [NSLayoutConstraint activateConstraints:@[
            [_spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    // UIButtonTypeCustom does not dim on touch the way the system type does.
    self.alpha = highlighted ? 0.6 : 1.0;
}

- (CGSize)intrinsicContentSize {
    // Carries its own metrics so callers can drop it in wherever Instagram's
    // control goes, including cells that pin no explicit size.
    CGSize size = [super intrinsicContentSize];
    size.width = MAX(size.width + 28.0, kMGFollowButtonMinimumWidth);
    size.height = MAX(size.height + 12.0, kMGFollowButtonHeight);
    return size;
}

@end

// MARK: - Runtime resolution

static Class MGNativeFollowButtonClass(void) {
    static Class buttonClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Plain Objective-C on older builds; a Swift class in its own module on
        // newer ones, where the runtime name is mangled.
        for (NSString *name in @[ @"IGFollowButton", @"_TtC14IGFollowButton14IGFollowButton" ]) {
            Class candidate = NSClassFromString(name);
            if (candidate && [candidate instancesRespondToSelector:@selector(setViewConfiguration:)]) {
                buttonClass = candidate;
                break;
            }
        }
    });
    return buttonClass;
}

static id MGNativeFollowButtonConfiguration(void) {
    Class configurationClass = NSClassFromString(@"IGFollowButtonViewConfiguration");
    if (![configurationClass respondsToSelector:@selector(defaultButtonConfiguration)])
        return nil;
    @try {
        return [configurationClass defaultButtonConfiguration];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

// MARK: - State mapping

static long long MGNativeStateForState(MGFollowButtonState state) {
    switch (state) {
        case MGFollowButtonStateFollowing:
            return kMGNativeStateFollowing;
        case MGFollowButtonStateRequested:
            return kMGNativeStateRequested;
        case MGFollowButtonStateFollowBack:
            return kMGNativeStateFollowBack;
        case MGFollowButtonStateNotFollowing:
            break;
    }
    return kMGNativeStateNotFollowing;
}

static NSString *MGFallbackTitleForState(MGFollowButtonState state) {
    switch (state) {
        case MGFollowButtonStateFollowing:
            return MGL(@"MENU_FOLLOWING");
        case MGFollowButtonStateRequested:
            return MGL(@"COMMON_FOLLOW_BUTTON_REQUESTED");
        case MGFollowButtonStateFollowBack:
            return MGL(@"COMMON_FOLLOW_BUTTON_FOLLOW_BACK");
        case MGFollowButtonStateNotFollowing:
            break;
    }
    return MGL(@"VC_BTN_FOLLOW");
}

// MARK: - Public API

@implementation MGFollowButton

+ (UIControl *)button {
    Class buttonClass = MGNativeFollowButtonClass();
    id configuration = buttonClass ? MGNativeFollowButtonConfiguration() : nil;

    if (buttonClass && configuration) {
        UIControl *native = nil;
        @try {
            native = (UIControl *)[(id<MGIGFollowButtonConforming>)[buttonClass alloc] initWithViewConfiguration:configuration];
        } @catch (__unused NSException *exception) {
            native = nil;
        }

        if ([native isKindOfClass:UIControl.class]) {
            native.translatesAutoresizingMaskIntoConstraints = NO;
            id<MGIGFollowButtonConforming> conforming = (id<MGIGFollowButtonConforming>)native;
            if ([native respondsToSelector:@selector(setMinimumWidth:)])
                conforming.minimumWidth = kMGFollowButtonMinimumWidth;
            objc_setAssociatedObject(native, kMGFollowButtonIsNativeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return native;
        }
    }

    MGFollowButtonFallback *fallback = [[MGFollowButtonFallback alloc] initWithFrame:CGRectZero];
    fallback.translatesAutoresizingMaskIntoConstraints = NO;
    return fallback;
}

+ (BOOL)isNativeButton:(UIControl *)button {
    return [objc_getAssociatedObject(button, kMGFollowButtonIsNativeKey) boolValue];
}

+ (void)applyState:(MGFollowButtonState)state toButton:(UIControl *)button {
    if (!button)
        return;

    objc_setAssociatedObject(button, kMGFollowButtonStateKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if ([self isNativeButton:button]) {
        id<MGIGFollowButtonConforming> native = (id<MGIGFollowButtonConforming>)button;
        native.buttonState = MGNativeStateForState(state);
        return;
    }

    if (![button isKindOfClass:MGFollowButtonFallback.class])
        return;
    MGFollowButtonFallback *fallback = (MGFollowButtonFallback *)button;

    // Following and Requested are both settled relationships, so they take the
    // quiet treatment; the two calls to action stay prominent.
    BOOL prominent = (state == MGFollowButtonStateNotFollowing || state == MGFollowButtonStateFollowBack);
    [fallback setTitle:MGFallbackTitleForState(state) forState:UIControlStateNormal];
    [fallback setTitleColor:prominent ? UIColor.whiteColor : [MGUtils MGColor_InstagramPrimaryText]
                  forState:UIControlStateNormal];
    fallback.backgroundColor = prominent ? ([MGUtils MGColor_InstagramBlue] ?: UIColor.systemBlueColor)
                                         : [MGUtils MGColor_InstagramSecondaryBackground];
    fallback.layer.borderWidth = 0.0;
    [fallback invalidateIntrinsicContentSize];
}

+ (MGFollowButtonState)stateForFriendshipStatus:(NSDictionary *)status {
    if (![status isKindOfClass:NSDictionary.class])
        return MGFollowButtonStateNotFollowing;
    if ([status[@"following"] boolValue])
        return MGFollowButtonStateFollowing;
    if ([status[@"outgoing_request"] boolValue])
        return MGFollowButtonStateRequested;
    if ([status[@"followed_by"] boolValue])
        return MGFollowButtonStateFollowBack;
    return MGFollowButtonStateNotFollowing;
}

+ (BOOL)tapUnfollowsFromState:(MGFollowButtonState)state {
    return state == MGFollowButtonStateFollowing || state == MGFollowButtonStateRequested;
}

+ (void)setLoading:(BOOL)loading forButton:(UIControl *)button {
    if (!button)
        return;

    button.userInteractionEnabled = !loading;

    if (!loading) {
        // Both paths come back the same way: repaint the resting state that
        // applyState: recorded, so nothing has to stash a title of its own.
        if ([button isKindOfClass:MGFollowButtonFallback.class])
            [((MGFollowButtonFallback *)button).spinner stopAnimating];
        NSNumber *resting = objc_getAssociatedObject(button, kMGFollowButtonStateKey);
        [self applyState:(MGFollowButtonState)resting.integerValue toButton:button];
        return;
    }

    if ([self isNativeButton:button]) {
        // Instagram models the in-flight request as a button state of its own, so
        // use that rather than layering a spinner over its title.
        ((id<MGIGFollowButtonConforming>)button).buttonState = kMGNativeStateLoading;
        return;
    }

    if (![button isKindOfClass:MGFollowButtonFallback.class])
        return;
    MGFollowButtonFallback *fallback = (MGFollowButtonFallback *)button;
    [fallback setTitle:@"" forState:UIControlStateNormal];
    [fallback.spinner startAnimating];
}

@end
