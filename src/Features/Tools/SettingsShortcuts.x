#import <objc/runtime.h>
#import <substrate.h>

#import "../../InstagramHeaders.h"
#import "../../Settings/MGSettingsViewController.h"
#import "../../App/MGStabilityGuard.h"
#import "../../Shared/Navigation/MGDestinations.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "../../Shared/i18n/MGStrings.h"

static const void *kMGTabHoldAssocKey = &kMGTabHoldAssocKey;
static const void *kMGTabHoldDisabledInstagramHoldKey = &kMGTabHoldDisabledInstagramHoldKey;
static const void *kMGProfileMoreSettingsLongPressAssocKey = &kMGProfileMoreSettingsLongPressAssocKey;
static const NSTimeInterval kMGTabHoldDuration = 0.5;
static const NSTimeInterval kMGProfileMoreSettingsLongPressDuration = 0.5;
static NSInteger const kMGProfileMoreShortcutMaxInstallAttempts = 6;

@interface IGTabBarButton (MGTabHolds)
- (void)mg_setInstagramHoldsEnabled:(BOOL)enabled;
- (void)mg_addTabHold;
- (void)mg_removeTabHold;
- (void)mg_handleTabHold:(UILongPressGestureRecognizer *)sender;
@end

@interface MGSettingsShortcutTarget : NSObject
+ (instancetype)sharedTarget;
- (void)handleProfileMoreLongPress:(UILongPressGestureRecognizer *)sender;
@end

// Light confirmation tap fired when a tab-bar shortcut activates. The global
// UIImpactFeedbackGenerator hook (DisableHaptics.x) already respects
// general_disable_haptics, so this stays silent when the user disabled haptics.
static void MGFireShortcutHaptic(void) {
    if (![MGUtils getBoolPref:@"tools_shortcut_haptics"])
        return;
    UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [generator prepare];
    [generator impactOccurred];
}

@implementation MGSettingsShortcutTarget
+ (instancetype)sharedTarget {
    static MGSettingsShortcutTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [MGSettingsShortcutTarget new];
    });
    return target;
}

- (void)handleProfileMoreLongPress:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan)
        return;

    MGLog(@"General", @"[MartyGram] Tweak settings gesture activated");
    MGFireShortcutHaptic();
    [MGUtils showSettingsVC:sender.view.window];
}
@end

static BOOL MGIsProfileMoreButton(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:@"profile-more-button"];
}

static void MGAddProfileSettingsLongPressToView(UIView *view) {
    if (!view)
        return;
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
            continue;
        if (objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
            return;
        }
    }

    MGLog(@"General", @"[MartyGram] Adding tweak settings long press gesture recognizer to %@ id=%@ label=%@",
           NSStringFromClass(view.class),
           view.accessibilityIdentifier,
           view.accessibilityLabel);

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[MGSettingsShortcutTarget sharedTarget]
                                                                                            action:@selector(handleProfileMoreLongPress:)];
    longPress.minimumPressDuration = kMGProfileMoreSettingsLongPressDuration;
    longPress.cancelsTouchesInView = YES;
    longPress.delaysTouchesBegan = YES;
    longPress.delaysTouchesEnded = YES;

    for (UIGestureRecognizer *existing in view.gestureRecognizers) {
        [existing requireGestureRecognizerToFail:longPress];
    }

    [view addGestureRecognizer:longPress];
    objc_setAssociatedObject(longPress, kMGProfileMoreSettingsLongPressAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void (*orig_mgProfileMoreDidMoveToWindow)(id, SEL);
static void MGHookedProfileMoreDidMoveToWindow(id self, SEL _cmd) {
    if (orig_mgProfileMoreDidMoveToWindow)
        orig_mgProfileMoreDidMoveToWindow(self, _cmd);
    if ([self isKindOfClass:[UIView class]] && MGIsProfileMoreButton((UIView *)self)) {
        MGAddProfileSettingsLongPressToView((UIView *)self);
    }
}

static void (*orig_mgProfileMoreLayoutSubviews)(id, SEL);
static void MGHookedProfileMoreLayoutSubviews(id self, SEL _cmd) {
    if (orig_mgProfileMoreLayoutSubviews)
        orig_mgProfileMoreLayoutSubviews(self, _cmd);
    if ([self isKindOfClass:[UIView class]] && MGIsProfileMoreButton((UIView *)self)) {
        MGAddProfileSettingsLongPressToView((UIView *)self);
    }
}

static BOOL MGProfileMoreShortcutHooksInstalled = NO;
static BOOL MGProfileMoreShortcutRetryScheduled = NO;
static NSInteger MGProfileMoreShortcutInstallAttempts = 0;

static void MGInstallProfileMoreShortcutHooks(void) {
    if (MGProfileMoreShortcutHooksInstalled)
        return;

    MGProfileMoreShortcutInstallAttempts += 1;
    Class buttonClass = objc_getClass("IGProfileNavigation.IGBadgedNavigationButton");
    if (!buttonClass)
        buttonClass = objc_getClass("_TtC19IGProfileNavigation24IGBadgedNavigationButton");
    if (!buttonClass)
        buttonClass = objc_getClass("IGBadgedNavigationButton");
    if (!buttonClass) {
        MGLog(@"General", @"[MartyGram] Profile more settings shortcut hook target unavailable attempt=%ld",
               (long)MGProfileMoreShortcutInstallAttempts);
        if (!MGProfileMoreShortcutRetryScheduled &&
            MGProfileMoreShortcutInstallAttempts < kMGProfileMoreShortcutMaxInstallAttempts) {
            MGProfileMoreShortcutRetryScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MGProfileMoreShortcutRetryScheduled = NO;
                MGInstallProfileMoreShortcutHooks();
            });
        }
        return;
    }

    MSHookMessageEx(buttonClass, @selector(didMoveToWindow), (IMP)MGHookedProfileMoreDidMoveToWindow, (IMP *)&orig_mgProfileMoreDidMoveToWindow);
    MSHookMessageEx(buttonClass, @selector(layoutSubviews), (IMP)MGHookedProfileMoreLayoutSubviews, (IMP *)&orig_mgProfileMoreLayoutSubviews);
    MGProfileMoreShortcutHooksInstalled = YES;
    MGLog(@"General", @"[MartyGram] Profile more settings shortcut hooks class=%@", NSStringFromClass(buttonClass));
}

// MARK: - Tab holds

static NSString *MGMartyGramTabIdentifierForAccessibilityIdentifier(NSString *identifier) {
    if (identifier.length == 0)
        return nil;
    if ([identifier isEqualToString:@"mainfeed-tab"]) return MGTabIdentifierFeed;
    if ([identifier isEqualToString:@"reels-tab"]) return MGTabIdentifierClips;
    if ([identifier isEqualToString:@"direct-inbox-tab"]) return MGTabIdentifierDirect;
    if ([identifier isEqualToString:@"camera-tab"]) return MGTabIdentifierCreate;
    if ([identifier isEqualToString:@"explore-tab"]) return MGTabIdentifierSearch;
    if ([identifier isEqualToString:@"profile-tab"]) return MGTabIdentifierProfile;
    // Identifiers Instagram has used for the same tabs on other builds. Only the
    // identifier is compared: the accessibility label is localized.
    NSString *lowercase = identifier.lowercaseString;
    if ([lowercase containsString:@"mainfeed"] || [lowercase containsString:@"home"]) return MGTabIdentifierFeed;
    if ([lowercase containsString:@"clips"] || [lowercase containsString:@"reels"]) return MGTabIdentifierClips;
    if ([lowercase containsString:@"direct"] || [lowercase containsString:@"inbox"]) return MGTabIdentifierDirect;
    if ([lowercase containsString:@"camera"] || [lowercase containsString:@"create"]) return MGTabIdentifierCreate;
    if ([lowercase containsString:@"explore"] || [lowercase containsString:@"search"]) return MGTabIdentifierSearch;
    if ([lowercase containsString:@"profile"]) return MGTabIdentifierProfile;
    return nil;
}

// The hold belongs to what the slot shows, so the tab Saved borrows answers
// with Saved's hold.
static NSString *MGHoldTabIdentifierForButtonIdentifier(NSString *identifier) {
    NSString *tab = MGMartyGramTabIdentifierForAccessibilityIdentifier(identifier);
    if (!tab)
        return nil;
    if ([tab isEqualToString:MGEffectiveSavedCarrier()])
        return MGTabIdentifierSaved;
    return tab;
}

// With Disable All on (or in safe mode) only a Settings hold stays, so the way
// back into MartyGram is never lost. Every tab on the bar that holds Settings
// keeps it. The bar then may not be the one the holds were set for: Disable
// All reads the layout, hidden tabs and Saved as their defaults, so a Settings
// hold kept on Saved or on a tab no longer shown would be out of reach. Only
// then does one tab take it: the slot Saved showed in, else the first tab.
static NSArray<NSString *> *MGBarTabsInOrder(void) {
    return @[ MGTabIdentifierFeed, MGTabIdentifierClips, MGTabIdentifierDirect,
              MGTabIdentifierCreate, MGTabIdentifierSearch, MGTabIdentifierProfile ];
}

static BOOL MGTabShownOnBar(NSString *tab, NSString *layout, NSString *carrier) {
    if (!MGTabOccupiesBarSlot(tab, layout))
        return NO;
    if ([tab isEqualToString:carrier])
        return YES;
    NSString *hideKey = MGTabHidePreferenceKey(tab);
    return hideKey.length == 0 || ![MGUtils getBoolPref:hideKey];
}

static BOOL MGTabHoldsSettings(NSString *tab, NSString *carrier) {
    NSString *holdTab = [tab isEqualToString:carrier] ? MGTabIdentifierSaved : tab;
    return [MGTabHoldValue(holdTab) isEqualToString:MGDestinationSettings];
}

static NSString *MGRestrictedSettingsFallbackTab(NSString *layout, NSString *carrier) {
    BOOL wanted = NO;
    for (NSString *identifier in MGTabHoldableIdentifiers()) {
        if ([MGTabHoldValue(identifier) isEqualToString:MGDestinationSettings]) {
            wanted = YES;
            break;
        }
    }
    if (!wanted)
        return nil;

    NSString *first = nil;
    for (NSString *tab in MGBarTabsInOrder()) {
        if (!MGTabShownOnBar(tab, layout, carrier))
            continue;
        if (MGTabHoldsSettings(tab, carrier))
            return nil;
        if (!first)
            first = tab;
    }
    if ([MGTabHoldValue(MGTabIdentifierSaved) isEqualToString:MGDestinationSettings]) {
        // Disable All reads the carrier as none, so the stored one is read past the overlay.
        NSString *storedCarrier = MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier));
        if (![storedCarrier isEqualToString:MGTabSavedCarrierNone] && MGTabOccupiesBarSlot(storedCarrier, layout))
            return storedCarrier;
    }
    return first;
}

static NSString *MGResolvedHoldForButtonIdentifier(NSString *identifier) {
    if (MGStabilityGuardIsSafeStartupMode() || [MGUtils getBoolPref:@"tools_disable_all"]) {
        NSString *buttonTab = MGMartyGramTabIdentifierForAccessibilityIdentifier(identifier);
        if (!buttonTab)
            return MGTabHoldInstagramDefault;
        NSString *layout = MGEffectiveTabLayout();
        NSString *carrier = MGEffectiveSavedCarrier();
        if (MGTabHoldsSettings(buttonTab, carrier) ||
            [buttonTab isEqualToString:MGRestrictedSettingsFallbackTab(layout, carrier)])
            return MGDestinationSettings;
        return MGTabHoldInstagramDefault;
    }
    NSString *tab = MGHoldTabIdentifierForButtonIdentifier(identifier);
    if (!tab)
        return MGTabHoldInstagramDefault;
    NSString *hold = MGTabHoldValue(tab);
    // The Search tab's clipboard holds ride on Instagram's own search hold
    // (OpenLinkFromClipboard.xm), so a clipboard with nothing to open still
    // opens search there instead of saying there was nothing.
    if ([tab isEqualToString:MGTabIdentifierSearch] && MGSearchTabClipboardHold())
        return MGTabHoldInstagramDefault;
    return hold;
}

static BOOL MGHoldOpensDestination(NSString *hold) {
    return ![hold isEqualToString:MGTabHoldInstagramDefault] && ![hold isEqualToString:MGTabHoldNone];
}

static void MGOpenHoldDestination(NSString *hold, UIWindow *window) {
    MGDestination *destination = MGDestinationForIdentifier(hold);
    if (!destination)
        return;
    // The clipboard holds tap once something actually opens, so an empty
    // clipboard does not confirm a press that did nothing.
    if (destination.group != MGDestinationGroupAction)
        MGFireShortcutHaptic();
    [destination openFromWindow:window];
}

static BOOL MGIsMessagesOnlyMode(void) {
    return [MGSingleVisibleTabIdentifierFromPreferences() isEqualToString:MGTabIdentifierDirect];
}

%group MGSettingsShortcutsHooks

%hook IGTabBarButton

- (void)setAccessibilityIdentifier:(NSString *)identifier {
    %orig;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"SettingsShortcuts.layoutSubviews");

    NSString *hold = MGResolvedHoldForButtonIdentifier(self.accessibilityIdentifier);
    // Instagram's own holds (the account switcher on Profile) are switched off
    // rather than removed while MartyGram owns the press, so going back to
    // Instagram Default brings them back. Two holds of the same duration on one
    // button do not reliably defer to each other, so leaving it enabled is not
    // an option.
    [self mg_setInstagramHoldsEnabled:[hold isEqualToString:MGTabHoldInstagramDefault]];
    if (MGHoldOpensDestination(hold))
        [self mg_addTabHold];
    else
        [self mg_removeTabHold];
}

// Only recognizers MartyGram switched off are switched back on, so one Instagram
// (or anything else) disabled on purpose stays disabled.
%new - (void)mg_setInstagramHoldsEnabled:(BOOL)enabled {
    for (UIGestureRecognizer *gesture in self.gestureRecognizers) {
        if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
            continue;
        if (objc_getAssociatedObject(gesture, kMGTabHoldAssocKey))
            continue;
        BOOL disabledByMartyGram = objc_getAssociatedObject(gesture, kMGTabHoldDisabledInstagramHoldKey) != nil;
        if (enabled) {
            if (!disabledByMartyGram)
                continue;
            objc_setAssociatedObject(gesture, kMGTabHoldDisabledInstagramHoldKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!gesture.enabled)
                gesture.enabled = YES;
        } else if (gesture.enabled) {
            gesture.enabled = NO;
            objc_setAssociatedObject(gesture, kMGTabHoldDisabledInstagramHoldKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

%new - (void)mg_addTabHold {
    for (UIGestureRecognizer *gesture in self.gestureRecognizers) {
        if (objc_getAssociatedObject(gesture, kMGTabHoldAssocKey))
            return;
    }

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(mg_handleTabHold:)];
    longPress.minimumPressDuration = kMGTabHoldDuration;
    longPress.cancelsTouchesInView = YES;
    longPress.delaysTouchesBegan = YES;
    longPress.delaysTouchesEnded = YES;
    for (UIGestureRecognizer *existing in self.gestureRecognizers)
        [existing requireGestureRecognizerToFail:longPress];
    [self addGestureRecognizer:longPress];
    objc_setAssociatedObject(longPress, kMGTabHoldAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%new - (void)mg_removeTabHold {
    for (UIGestureRecognizer *gesture in [self.gestureRecognizers copy]) {
        if (objc_getAssociatedObject(gesture, kMGTabHoldAssocKey))
            [self removeGestureRecognizer:gesture];
    }
}

%new - (void)mg_handleTabHold:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan)
        return;
    // Read again at the press: the hold may have changed since the last layout.
    NSString *hold = MGResolvedHoldForButtonIdentifier(self.accessibilityIdentifier);
    MGLog(@"General", @"[MartyGram] Tab hold %@ -> %@", self.accessibilityIdentifier, hold);
    if (MGHoldOpensDestination(hold))
        MGOpenHoldDestination(hold, self.window);
}
%end

%hook IGDirectInboxNavigationHeaderView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"SettingsShortcuts.layoutSubviews2");

    UIButton *btn = nil;
    if ([self respondsToSelector:@selector(messageButton)]) {
        btn = [self valueForKey:@"messageButton"];
    }
    if (btn) {
        BOOL shouldAdd = MGIsMessagesOnlyMode();
        if (shouldAdd) {
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[MGSettingsShortcutTarget sharedTarget]
                                                                                                     action:@selector(handleProfileMoreLongPress:)];
            longPress.minimumPressDuration = kMGProfileMoreSettingsLongPressDuration;
            longPress.cancelsTouchesInView = YES;
            longPress.delaysTouchesBegan = YES;
            longPress.delaysTouchesEnded = YES;

            for (UIGestureRecognizer *gesture in [btn.gestureRecognizers copy]) {
                if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]] &&
                    objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
                    [btn removeGestureRecognizer:gesture];
                }
            }

            for (UIGestureRecognizer *existing in btn.gestureRecognizers) {
                [existing requireGestureRecognizerToFail:longPress];
            }

            [btn addGestureRecognizer:longPress];
            objc_setAssociatedObject(longPress, kMGProfileMoreSettingsLongPressAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            // Clean up gesture if it shouldn't be here
            for (UIGestureRecognizer *gesture in [btn.gestureRecognizers copy]) {
                if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]] &&
                    objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
                    [btn removeGestureRecognizer:gesture];
                }
            }
        }
    }
}
%end

%end

// The native UITabBarController tab bar (foldables, or System Tab Bar) draws
// system tabs, so the IGTabBarButton gestures above never see a touch.
// Instagram instead routes a held tab through its coordinator delegate, which
// NativeTabBar.xm hooks once for every MartyGram hold. The tab is identified
// through the same IGTabBarButton the native descriptor is built from, so the
// hold resolves exactly as it does on the custom bar.
NSString *MGNativeTabHoldForSurface(id controller, id surface) {
    if (!surface || ![controller respondsToSelector:@selector(_buttonForTabBarSurface:)])
        return MGTabHoldInstagramDefault;
    UIView *button = [(IGTabBarController *)controller _buttonForTabBarSurface:surface];
    if (![button isKindOfClass:[UIView class]])
        return MGTabHoldInstagramDefault;
    return MGResolvedHoldForButtonIdentifier(button.accessibilityIdentifier);
}

// Naming an action is what gives a tab the hold, and it gives VoiceOver a
// named action that does the same thing.
NSString *MGNativeTabHoldActionName(NSString *hold) {
    return MGDestinationForIdentifier(hold).title;
}

void MGPerformNativeTabHold(id controller, NSString *hold) {
    if (MGHoldOpensDestination(hold))
        MGOpenHoldDestination(hold, ((UIViewController *)controller).view.window);
}

// A tab button only takes its hold on its next layout pass, so a hold applied
// in the Tab Bar page would keep the old behavior until Instagram happened to
// lay that button out again. Asking every tab button for a layout makes it
// take the new hold straight away.
void MGRefreshTabHolds(void) {
    Class buttonClass = NSClassFromString(@"IGTabBarButton");
    if (!buttonClass)
        return;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
        for (NSUInteger i = 0; i < queue.count && i < 4000; i++) {
            UIView *view = queue[i];
            if ([view isKindOfClass:buttonClass]) {
                [view setNeedsLayout];
                continue;
            }
            [queue addObjectsFromArray:view.subviews];
        }
    }
}

void MGInstallSettingsShortcutsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGSettingsShortcutsHooks,
              IGDirectInboxNavigationHeaderView = MGResolveIGClass(@"IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView",
                                                                    @"IGDirectInboxNavigationHeaderView"));
        MGInstallProfileMoreShortcutHooks();
    });
}
