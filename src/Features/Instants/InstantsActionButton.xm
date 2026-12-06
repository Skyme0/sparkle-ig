#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../App/MGPerfMeter.h"
#import "../../Utils.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../AssetUtils.h"
#import "InstantsHeaderItems.h"
#import "InstantsManualSeen.h"
#import "InstantsModeViews.h"
#import "InstantsResolver.h"
#import <objc/runtime.h>
#import <substrate.h>

static NSInteger const kMGInstantsActionButtonTag = 921399;
static NSInteger const kMGInstantsMarkSeenButtonTag = 921400;

// MARK: - Anchor Helpers

static UIView *MGInstantsHeaderOwnedView(UIView *header, NSString *key) {
    if (!header || key.length == 0)
        return nil;
    id view = nil;
    @try {
        view = MGKVCObject(header, key);
    } @catch (__unused NSException *e) {
    }
    if (![view isKindOfClass:UIView.class]) {
        Ivar ivar = class_getInstanceVariable(header.class, key.UTF8String);
        if (ivar)
            @try {
                view = object_getIvar(header, ivar);
            } @catch (__unused NSException *e) {
            }
    }
    return [view isKindOfClass:UIView.class] ? (UIView *)view : nil;
}

static UIView *MGInstantsHeaderArchiveButton(UIView *header) {
    UIView *btn = MGInstantsHeaderOwnedView(header, @"archiveButton");
    if (btn && btn.superview == header && !btn.hidden && btn.alpha >= 0.01)
        return btn;
    return nil;
}

static UIView *MGInstantsFallbackRightAnchor(UIView *header, UIView *button) {
    CGFloat halfWidth = header.bounds.size.width / 2.0;
    UIView *anchor = nil;
    CGFloat minX = CGFLOAT_MAX;
    for (UIView *sub in header.subviews) {
        if (sub == button || sub.hidden || sub.alpha < 0.01)
            continue;
        if (sub.bounds.size.width < 4.0 || sub.bounds.size.height < 4.0)
            continue;
        if (CGRectGetMidX(sub.frame) < halfWidth)
            continue;
        if (CGRectGetMinX(sub.frame) < minX) {
            anchor = sub;
            minX = CGRectGetMinX(sub.frame);
        }
    }
    return anchor;
}

// MARK: - Header Visibility

static BOOL MGInstantsHeaderIsVisible(UIView *header) {
    if (!header || header.hidden || header.alpha < 0.01 || !header.window)
        return NO;
    if (header.bounds.size.width < 10.0 || header.bounds.size.height < 10.0)
        return NO;
    return CGRectIntersectsRect([header convertRect:header.bounds toView:header.window], header.window.bounds);
}

/// YES when a snap is actually being consumed (viewed). The action button belongs only
/// on the consumption header, not on the creation/camera header (which hosts the gallery
/// upload button at the same anchor).
static BOOL MGInstantsHeaderIsConsumption(UIView *header) {
    return MGInstantsWindowIsConsuming(header.window);
}

// MARK: - Action Context

static MGActionButtonContext *MGInstantsActionContext(UIView *header, UIButton *button) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceInstants;
    context.view = button ?: header;
    context.controller = [MGUtils viewControllerForAncestralView:header] ?: topMostController();
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceInstants);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceInstants);
    __weak UIView *weakHeader = header;
    __block MGInstantsResolverResult *resolvedResult = nil;
    __block BOOL clearScheduled = NO;
    void (^scheduleClear)(void) = ^{
        if (clearScheduled)
            return;
        clearScheduled = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            resolvedResult = nil;
            clearScheduled = NO;
        });
    };
    MGInstantsResolverResult * (^resolve)(NSString *) = ^MGInstantsResolverResult *(NSString *reason) {
        if (!resolvedResult) {
            resolvedResult = MGInstantsResolveForHeader(weakHeader, reason);
            scheduleClear();
        }
        return resolvedResult;
    };
    context.mediaResolver = ^id(__unused MGActionButtonContext *ctx) {
        MGInstantsResolverResult *r = resolve(@"media");
        if (!r)
            return nil;
        // Prefer the directly-resolved active snap (always the on-screen item).
        if (r.activeSnap)
            return r.activeSnap;
        if (r.snaps.count == 0)
            return nil;
        NSInteger idx = r.activeIndex;
        return (idx >= 0 && idx < (NSInteger)r.snaps.count) ? r.snaps[idx] : nil;
    };
    context.bulkMediaResolver = ^id(__unused MGActionButtonContext *ctx) {
        return resolve(@"bulk").snaps ?: @[];
    };
    context.currentIndexResolver = ^NSInteger(__unused MGActionButtonContext *ctx) {
        MGInstantsResolverResult *r = resolve(@"index");
        return r ? r.activeIndex : 0;
    };
    return context;
}

/// Sits one slot left of the action button, in the same header and behind the same
/// eligibility checks, so it can never outlive the viewer or appear over the creation page.
/// It is a plain button rather than a menu row because releasing one Instant is a single
/// deliberate act, and the menu is built once per button lifecycle: a row there could not
/// track the snap currently on screen.
@interface MGInstantsMarkSeenButtonTarget : NSObject
@end

@implementation MGInstantsMarkSeenButtonTarget

+ (instancetype)shared {
    static MGInstantsMarkSeenButtonTarget *sShared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sShared = [[MGInstantsMarkSeenButtonTarget alloc] init];
    });
    return sShared;
}

- (void)buttonTapped:(UIButton *)sender {
    // Any view in the window works as the anchor: the resolver only needs the window.
    MGExecuteActionIdentifier(kMGActionInstantsMarkSeen,
                              MGInstantsActionContext(sender.superview ?: sender, sender), NO);
}

@end

// MARK: - Shared Builders

BOOL MGInstantsWindowIsConsuming(UIWindow *window) {
    // Creation wins the slot: when the camera page is up, the gallery-upload button owns
    // it, so the action button must stand down even if a snap view lingers.
    return MGInstantsWindowShowsSnapView(window) && !MGInstantsWindowShowsCreationView(window);
}

UIButton *MGInstantsNewActionButton(void) {
    MGActionMenuButton *button = [[MGActionMenuButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:44.0];
    button.tag = kMGInstantsActionButtonTag;
    button.adjustsImageWhenHighlighted = YES;
    button.showsMenuAsPrimaryAction = NO;
    button.clipsToBounds = NO;
    MGApplyButtonStyle(button, MGActionButtonSourceInstants);
    return button;
}

void MGInstantsConfigureActionButtonIfNeeded(UIButton *button, UIView *anchor) {
    // Configure the menu only once per button lifecycle (when created or when the menu is
    // still nil from a prior failed resolve). Do NOT reconfigure on count changes.
    if (!button || button.menu != nil)
        return;
    MGConfigureActionButton(button, MGInstantsActionContext(anchor, button));
    if (button.menu)
        return;

    // No menu yet (the resolver returned nil because the stack view isn't populated
    // yet): retry once after a short delay.
    __weak UIView *weakAnchor = anchor;
    __weak UIButton *weakButton = button;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongAnchor = weakAnchor;
        UIButton *retryButton = weakButton;
        if (!strongAnchor.window || !retryButton || retryButton.menu)
            return;
        MGConfigureActionButton(retryButton, MGInstantsActionContext(strongAnchor, retryButton));
        retryButton.alpha = 1.0;
    });
}

UIButton *MGInstantsNewMarkSeenButton(void) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = kMGInstantsMarkSeenButtonTag;
    button.tintColor = UIColor.whiteColor;
    button.adjustsImageWhenHighlighted = YES;
    button.accessibilityLabel = MGL(@"INSTANTS_MARK_SEEN_TITLE");
    [button setImage:[MGAssetUtils instagramIconNamed:@"eye"
                                            pointSize:24.0
                                        renderingMode:UIImageRenderingModeAlwaysTemplate]
            forState:UIControlStateNormal];
    [button addTarget:[MGInstantsMarkSeenButtonTarget shared]
                  action:@selector(buttonTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    MGApplyButtonStyle(button, MGActionButtonSourceInstants);
    return button;
}

// MARK: - Button Placement

/// Frame match used only for deciding whether to reposition. Does NOT consider
/// hidden/alpha — during the iOS 26 menu morph UIKit hides the real button and animates
/// a snapshot, and we must not treat that transient state as "needs replacing".
static BOOL MGInstantsActionFrameMatches(UIButton *button, CGRect frame) {
    if (![button isKindOfClass:[UIButton class]] || !button.superview)
        return NO;
    return ABS(CGRectGetMinX(button.frame) - CGRectGetMinX(frame)) < 0.5 &&
           ABS(CGRectGetMinY(button.frame) - CGRectGetMinY(frame)) < 0.5 &&
           ABS(CGRectGetWidth(button.frame) - CGRectGetWidth(frame)) < 0.5 &&
           ABS(CGRectGetHeight(button.frame) - CGRectGetHeight(frame)) < 0.5;
}

static CGRect MGInstantsButtonFrame(UIView *header, UIButton *button) {
    CGFloat side = 44.0;
    UIView *anchor = MGInstantsHeaderArchiveButton(header) ?: MGInstantsFallbackRightAnchor(header, button);
    if (anchor) {
        return CGRectMake(CGRectGetMinX(anchor.frame) - side,
                          CGRectGetMidY(anchor.frame) - side / 2.0, side, side);
    }
    return CGRectMake(header.bounds.size.width - side - 12.0,
                      (header.bounds.size.height - side) / 2.0, side, side);
}

static void MGInstantsPlaceButton(UIView *header) {
    MG_PERF_SCOPE(@"InstantsActionButton.placeButton");
    if (!header)
        return;

    UIButton *existing = (UIButton *)[header viewWithTag:kMGInstantsActionButtonTag];

    // Eligibility is checked BEFORE the menu-morph early-return below. These decide whether
    // the button belongs on this header at all, and an already-placed button used to take
    // the early-return forever — so when the header switched from consumption to the
    // creation ("New instant") page, it was never removed and sat on top of the
    // gallery-upload button, which owns that slot during creation.
    if (![MGUtils getBoolPref:@"instants_action_btn"]) {
        [existing removeFromSuperview];
        return;
    }
    if (!MGInstantsHeaderIsVisible(header)) {
        [existing removeFromSuperview];
        return;
    }

    // The action button should appear whenever we're in the consumption viewer.
    // Even if the service cache is empty (all snaps "seen"), the view fallback in
    // the resolver will extract media from the live stack view.
    // Only skip if we're not actually consuming (e.g. creation/camera header).
    if (!MGInstantsHeaderIsConsumption(header)) {
        [existing removeFromSuperview];
        return;
    }

    // CRITICAL (iOS 26 menu morph): if the button already exists, has a menu, is in the
    // header, and is correctly positioned, return immediately and touch NOTHING. During the
    // menu open/close animation UIKit temporarily hides the real button and animates a
    // snapshot; any frame/hidden/alpha write here fights that animation and makes the button
    // flash or disappear. Every other action button (Feed/Profile/Stories/Reels/Audio) uses
    // this same early-return. We must NOT gate this on button.hidden/alpha — those belong to
    // the animation, not us.
    //
    // Safe to run after the eligibility checks above: a menu morph only happens while the
    // snap viewer is up, where those checks all pass anyway.
    if (existing && existing.menu != nil && existing.superview == header) {
        CGRect expectedFrame = MGInstantsButtonFrame(header, existing);
        if (MGInstantsActionFrameMatches(existing, expectedFrame)) {
            return; // Placed and configured — leave it entirely alone.
        }
    }

    UIButton *button = existing;
    BOOL isNew = (button == nil);
    if (isNew) {
        button = MGActionButtonWithTag(header, kMGInstantsActionButtonTag);
        button.translatesAutoresizingMaskIntoConstraints = YES;
        [header addSubview:button];
        MGApplyButtonStyle(button, MGActionButtonSourceInstants);
    }

    MGInstantsConfigureActionButtonIfNeeded(button, header);

    CGRect expectedFrame = MGInstantsButtonFrame(header, button);
    if (!MGInstantsActionFrameMatches(button, expectedFrame))
        button.frame = expectedFrame;
    button.hidden = NO;
    button.alpha = 1.0;
    [header bringSubviewToFront:button];
}

// MARK: - Mark as Seen Button


static CGRect MGInstantsMarkSeenButtonFrame(UIView *header, UIView *button) {
    CGFloat side = 44.0;
    // Measured from the action button's live frame, which the same layout pass has already
    // set, so the two stay adjacent whatever anchor the header turns out to offer. Reading
    // the placed frame also keeps the fallback anchor search from picking the action button
    // itself and pushing this one a slot too far left.
    UIButton *actionButton = (UIButton *)[header viewWithTag:kMGInstantsActionButtonTag];
    if (![actionButton isKindOfClass:UIButton.class] || actionButton.superview != header) {
        // No action button on this header, so take its slot rather than leaving a gap.
        return MGInstantsButtonFrame(header, (UIButton *)button);
    }
    CGRect actionFrame = actionButton.frame;
    return CGRectMake(CGRectGetMinX(actionFrame) - side, CGRectGetMinY(actionFrame),
                      side, CGRectGetHeight(actionFrame));
}

static void MGInstantsPlaceMarkSeenButton(UIView *header) {
    if (!header)
        return;

    UIButton *existing = (UIButton *)[header viewWithTag:kMGInstantsMarkSeenButtonTag];
    if (!MGInstantsHeaderIsVisible(header) || !MGInstantsHeaderIsConsumption(header)) {
        [existing removeFromSuperview];
        return;
    }
    MGInstantsManualSeenRegisterEyeButtonHost(header);
    // Cached per displayed Instant, so only authors being held get the button.
    if (!MGInstantsManualSeenShouldShowEyeButton()) {
        [existing removeFromSuperview];
        return;
    }

    UIButton *button = existing;
    if (!button) {
        button = MGInstantsNewMarkSeenButton();
        button.translatesAutoresizingMaskIntoConstraints = YES;
        [header addSubview:button];
    }

    CGRect expectedFrame = MGInstantsMarkSeenButtonFrame(header, button);
    if (!MGInstantsActionFrameMatches(button, expectedFrame))
        button.frame = expectedFrame;
    button.hidden = NO;
    button.alpha = 1.0;
    [header bringSubviewToFront:button];
}

// MARK: - Hook

typedef void (*MGInstantsHeaderLayoutIMP)(id, SEL);
static MGInstantsHeaderLayoutIMP orig_instantsHeaderLayoutSubviews = NULL;

static void replaced_instantsHeaderLayoutSubviews(id self, SEL _cmd) {
    MG_PERF_SCOPE(@"InstantsActionButton.headerLayout");
    if (orig_instantsHeaderLayoutSubviews)
        orig_instantsHeaderLayoutSubviews(self, _cmd);
    MGInstantsPlaceButton((UIView *)self);
    MGInstantsPlaceMarkSeenButton((UIView *)self);
}

static void MGHookInstanceMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!cls || !method) {
        MGLog(@"Instants", @"[MartyGram] Missing hook target %s %@", className, NSStringFromSelector(selector));
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

// MARK: - Retry & Installation

static BOOL sMGInstantsActionButtonHooksInstalled = NO;
static BOOL sMGInstantsActionButtonRetryScheduled = NO;

static void MGInstallInstantsActionButtonHooksAttempt(NSUInteger attempt) {
    if (sMGInstantsActionButtonHooksInstalled)
        return;

    Class headerClass = objc_getClass("_TtC45IGQuickSnapNavigationV3HeaderButtonController39IGQuickSnapNavigationV3HeaderButtonView");
    if (!headerClass) {
        if (attempt == 0 || attempt == 5 || attempt == 15 || attempt == 30) {
            MGLog(@"Instants", @"QuickSnap header class missing; retry attempt=%lu", (unsigned long)attempt);
        }
        if (attempt >= 60) {
            MGLog(@"Instants", @"QuickSnap header class still missing after retries; Instants action button inactive");
            return;
        }
        if (!sMGInstantsActionButtonRetryScheduled) {
            sMGInstantsActionButtonRetryScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                sMGInstantsActionButtonRetryScheduled = NO;
                MGInstallInstantsActionButtonHooksAttempt(attempt + 1);
            });
        }
        return;
    }

    MGHookInstanceMethod("_TtC45IGQuickSnapNavigationV3HeaderButtonController39IGQuickSnapNavigationV3HeaderButtonView",
                          @selector(layoutSubviews),
                          (IMP)replaced_instantsHeaderLayoutSubviews,
                          (IMP *)&orig_instantsHeaderLayoutSubviews);
    MGInstallInstantsModeViewHooks();
    MGInstallInstantsResolverHooks();
    sMGInstantsActionButtonHooksInstalled = YES;
    MGLog(@"Instants", @"[MartyGram] Instants action button hooks installed");
}

extern "C" void MGInstallInstantsActionButtonHooksIfEnabled(void) {
    MGInstallInstantsActionButtonHooksAttempt(0);
}
