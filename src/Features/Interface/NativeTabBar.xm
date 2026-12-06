#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../App/MGStabilityGuard.h"
#import "../../InstagramHeaders.h"
#import "../../Settings/MGPreferenceAvailability.h"
#import "../../Settings/MGPreferences.h"
#import "MGNativeTabBar.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "../../Shared/UI/MGReplayedLongPressGesture.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"

// Instagram 451+ ships a second tab bar implementation: a real UITabBarController
// (UITab based, system Liquid Glass) driven by IGNativeTabBarControllerCoordinator.
// -[IGTabBarController initWithUserSession:accountSwitcherPresenter:initMode:]
// only turns it on for foldables on new systems (454.1: iOS 27.1+, isFoldable and
// isSafeAreaAwareResponderGeometryReady), so every other iPhone gets the custom
// bar. When it does turn it on, init asks the controller for its regular and
// compact tab orders, validates them, stores them, and then never creates the
// swipe coordinator. Everything after init reads _usesNativeTabBarController at
// call time.
//
// This repeats that branch through Instagram's own ordering and validation
// methods instead of spoofing the device checks: the foldable answer is used by
// other layout code too, and is cached for the whole process. It has to land
// before -_initializeViewControllers, which init itself calls for the normal
// launch mode and which builds either the custom bar or the native one from
// the flag. Doing it after init leaves the custom bar and its swipe container
// already built.

static NSString *const kMGNativeTabBarLogCategory = @"NativeTabBar";

static Ivar MGNativeTabBarIvar(id object, const char *name) {
    return object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
}

static BOOL MGNativeTabBarIvarIsBool(Ivar ivar) {
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return type && (type[0] == 'B' || type[0] == 'c');
}

BOOL MGNativeTabBarIsActive(id controller) {
    Ivar ivar = MGNativeTabBarIvar(controller, "_usesNativeTabBarController");
    if (!MGNativeTabBarIvarIsBool(ivar))
        return NO;
    return *((uint8_t *)(__bridge void *)controller + ivar_getOffset(ivar)) != 0;
}

static BOOL MGNativeTabBarPreferenceEnabled(void) {
    if (MGStabilityGuardIsSafeStartupMode())
        return NO;
    if (!SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0"))
        return NO;
    return [MGUtils getBoolPref:kMGPrefInterfaceNativeTabBar];
}

static void MGForceNativeTabBar(id controller) {
    if (!controller || MGNativeTabBarIsActive(controller))
        return;

    Ivar flag = MGNativeTabBarIvar(controller, "_usesNativeTabBarController");
    Ivar expandedIvar = MGNativeTabBarIvar(controller, "_tabBarSurfaces");
    Ivar compactIvar = MGNativeTabBarIvar(controller, "_nativeCompactTabBarSurfaces");
    SEL orderedSelector = @selector(_nativeOrderedSurfacesForHorizontalSizeClass:);
    SEL topologySelector = @selector(_nativeTopologyIsSupportedWithExpandedSurfaces:compactSurfaces:);
    if (!MGNativeTabBarIvarIsBool(flag) || !expandedIvar || !compactIvar ||
        ![controller respondsToSelector:orderedSelector] || ![controller respondsToSelector:topologySelector]) {
        MGLog(kMGNativeTabBarLogCategory, @"native path unavailable on this build");
        return;
    }

    NSArray *expanded = nil;
    NSArray *compact = nil;
    BOOL supported = NO;
    @try {
        expanded = ((id (*)(id, SEL, NSInteger))objc_msgSend)(controller, orderedSelector, UIUserInterfaceSizeClassRegular);
        compact = ((id (*)(id, SEL, NSInteger))objc_msgSend)(controller, orderedSelector, UIUserInterfaceSizeClassCompact);
        if ([expanded isKindOfClass:[NSArray class]] && [compact isKindOfClass:[NSArray class]] &&
            expanded.count > 0 && compact.count > 0) {
            supported = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(controller, topologySelector, expanded, compact);
        }
    } @catch (NSException *exception) {
        MGLog(kMGNativeTabBarLogCategory, @"topology query threw %@", exception.reason);
        return;
    }
    if (!supported) {
        MGLog(kMGNativeTabBarLogCategory, @"topology rejected expanded=%lu compact=%lu",
               (unsigned long)expanded.count, (unsigned long)compact.count);
        return;
    }

    object_setIvarWithStrongDefault(controller, expandedIvar, [expanded copy]);
    object_setIvarWithStrongDefault(controller, compactIvar, [compact copy]);
    *((uint8_t *)(__bridge void *)controller + ivar_getOffset(flag)) = 1;

    // The native branch never builds a swipe coordinator or the custom bar's
    // appearance manager. A swipe coordinator left over from the custom-bar
    // branch would install its paging scroll view over the native controller
    // and switch off appearance forwarding.
    for (const char *name : {"_swipeCoordinator", "_appearanceManager"}) {
        Ivar ivar = MGNativeTabBarIvar(controller, name);
        if (ivar)
            object_setIvarWithStrongDefault(controller, ivar, nil);
    }

    MGLog(kMGNativeTabBarLogCategory, @"forced native tab bar expanded=%lu compact=%lu",
           (unsigned long)expanded.count, (unsigned long)compact.count);
}

// Whether Instagram turned the system bar on by itself, read before MartyGram's
// force runs. Whether the bar is in use cannot answer it: a bar MartyGram forced
// keeps running until the restart after the switch is turned off.
static BOOL sMGInstagramChoseSystemTabBar = NO;
static BOOL sMGSystemTabBarChoiceRecorded = NO;
static BOOL sMGSystemTabBarForceInstalled = NO;

BOOL MGSystemTabBarChosenByInstagram(void) {
    if (sMGSystemTabBarChoiceRecorded)
        return sMGInstagramChoseSystemTabBar;
    // MartyGram did not force the bar this launch, so a running one is Instagram's.
    return !sMGSystemTabBarForceInstalled && MGSystemTabBarInUse();
}

static void (*orig_initializeViewControllers)(id, SEL);
static void hook_initializeViewControllers(id self, SEL _cmd) {
    Ivar done = MGNativeTabBarIvar(self, "_didInitializeViewControllers");
    BOOL alreadyInitialized = MGNativeTabBarIvarIsBool(done) && *((uint8_t *)(__bridge void *)self + ivar_getOffset(done)) != 0;
    if (!alreadyInitialized) {
        sMGInstagramChoseSystemTabBar = MGNativeTabBarIsActive(self);
        sMGSystemTabBarChoiceRecorded = YES;
        BOOL force = MGNativeTabBarPreferenceEnabled();
        MGLog(kMGNativeTabBarLogCategory, @"initializing tab bar: instagramChoseSystemBar=%d martygramForce=%d",
               sMGInstagramChoseSystemTabBar, force);
        if (force)
            MGForceNativeTabBar(self);
    }
    orig_initializeViewControllers(self, _cmd);
}

// MARK: - Live answer

// Containment only: the tab bar controller is never inside a presentation, and
// walking presented controllers from every child re-walks the same subtree.
static id MGNativeTabBarFindController(UIViewController *controller, NSUInteger depth) {
    if (!controller || depth > 12)
        return nil;
    if ([controller isKindOfClass:objc_getClass("IGTabBarController")])
        return controller;
    for (UIViewController *child in controller.childViewControllers) {
        id match = MGNativeTabBarFindController(child, depth + 1);
        if (match)
            return match;
    }
    return nil;
}

static id MGNativeTabBarLiveController(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            id controller = MGNativeTabBarFindController(window.rootViewController, 0);
            if (controller)
                return controller;
        }
    }
    return nil;
}

void MGNativeTabBarRebuildTabs(void) {
    IGTabBarController *controller = MGNativeTabBarLiveController();
    if (!MGNativeTabBarIsActive(controller) || ![controller respondsToSelector:@selector(_installOrUpdateNativeTabBarController)])
        return;
    BOOL updated = [controller _installOrUpdateNativeTabBarController];
    MGLog(kMGNativeTabBarLogCategory, @"rebuilt native tabs for new holds: %d", updated);
}

// Instagram's regular-width order includes the Activity (subtype 4) and Create
// (subtype 3) launchers only where its header items cannot move into the side
// column, so this is asked of Instagram's own ordering, never of the OS.
BOOL MGSystemTabBarRegularWidthAddsInstagramTabs(void) {
    id controller = MGNativeTabBarLiveController();
    SEL ordered = NSSelectorFromString(@"_nativeOrderedSurfacesForHorizontalSizeClass:");
    if (!MGNativeTabBarIsActive(controller) || ![controller respondsToSelector:ordered])
        return NO;
    NSArray *surfaces = ((id (*)(id, SEL, NSInteger))objc_msgSend)(controller, ordered, UIUserInterfaceSizeClassRegular);
    if (![surfaces isKindOfClass:[NSArray class]])
        return NO;
    for (id surface in surfaces) {
        @try {
            NSUInteger subtype = [[surface valueForKey:@"_subtype"] unsignedIntegerValue];
            if (subtype == 3 || subtype == 4)
                return YES;
        } @catch (__unused NSException *exception) {
        }
    }
    return NO;
}

// Whether the last tab bar Instagram built was the system one. Instagram picks
// it on its own on some devices, and launch code that runs before the tab bar
// controller exists (the tab ordering read) still needs that answer.
static NSString *const kMGSystemTabBarLastSeenKey = @"mg_system_tab_bar_last_seen";

static void MGRememberSystemTabBarInUse(BOOL inUse) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:kMGSystemTabBarLastSeenKey] != inUse)
        [defaults setBool:inUse forKey:kMGSystemTabBarLastSeenKey];
}

// Whether the system tab bar stands as a column down a side of the window, the
// shape a foldable iPhone gets. Read from the live tab group's proportions;
// before it exists, from the last one seen.
static NSString *const kMGSystemTabBarColumnLastSeenKey = @"mg_system_tab_bar_column_last_seen";

BOOL MGSystemTabBarRunsAsColumn(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    UIViewController *controller = MGNativeTabBarLiveController();
    if (!controller)
        return [defaults boolForKey:kMGSystemTabBarColumnLastSeenKey];
    if (!MGNativeTabBarIsActive(controller)) {
        if ([defaults boolForKey:kMGSystemTabBarColumnLastSeenKey])
            [defaults setBool:NO forKey:kMGSystemTabBarColumnLastSeenKey];
        return NO;
    }
    UIView *platter = nil;
    NSMutableArray<UIView *> *queue = controller.isViewLoaded ? [NSMutableArray arrayWithObject:controller.view] : [NSMutableArray array];
    for (NSUInteger i = 0; i < queue.count && i < 800; i++) {
        if ([NSStringFromClass(queue[i].class) containsString:@"TabBarItemPlatterView"]) {
            platter = queue[i];
            break;
        }
        [queue addObjectsFromArray:queue[i].subviews];
    }
    if (!platter || CGRectIsEmpty(platter.bounds))
        return [defaults boolForKey:kMGSystemTabBarColumnLastSeenKey];
    BOOL column = CGRectGetHeight(platter.bounds) > CGRectGetWidth(platter.bounds) * 2.0;
    if ([defaults boolForKey:kMGSystemTabBarColumnLastSeenKey] != column)
        [defaults setBool:column forKey:kMGSystemTabBarColumnLastSeenKey];
    return column;
}

BOOL MGSystemTabBarInUse(void) {
    id controller = MGNativeTabBarLiveController();
    if (controller) {
        BOOL inUse = MGNativeTabBarIsActive(controller);
        MGRememberSystemTabBarInUse(inUse);
        return inUse;
    }
    if (MGPrefIsAvailable(kMGPrefInterfaceNativeTabBar) && MGNativeTabBarPreferenceEnabled())
        return YES;
    return [NSUserDefaults.standardUserDefaults boolForKey:kMGSystemTabBarLastSeenKey];
}

// MARK: - Surfaces and tabs
//
// The native path builds its UITabs from _tabBarSurfaces (regular width) and
// _nativeCompactTabBarSurfaces (compact width) each time it installs or updates
// the bar, so Navigation filters and orders both lists first, then relabels the
// Saved tab, whose UITab title comes from the surface rather than the button.

extern "C" void MGNavigationPrepareNativeTabBarSurfaces(id controller);
extern "C" void MGNavigationDecorateNativeTabs(id controller);
extern "C" BOOL MGNavigationSingleTabHidesTabBar(void);
extern "C" BOOL MGNavigationProfileTabCarriesSaved(void);

// MARK: - Tab hold feel
//
// Every hold on the native bar goes through one recognizer the coordinator
// owns, and the system bar's own press-and-slide selection competes with it:
// a finger that drifts a little hands the touch to the selection lens and the
// hold never fires. The custom bar avoids that by making every other gesture
// on a tab button wait for its hold to fail. This gives the native bar the
// same feel: the custom bar's hold duration, and the bar's other gestures wait
// for the hold to fail first. A tap still selects the tab, because the hold
// fails the moment the finger lifts.

static const void *kMGNativeTabHoldTunedKey = &kMGNativeTabHoldTunedKey;
static const void *kMGNativeTabHoldWaitsKey = &kMGNativeTabHoldWaitsKey;
static const NSTimeInterval kMGNativeTabHoldDuration = 0.5;

static void MGNativeTabBarCollectGestures(UIView *view, NSMutableArray<UIGestureRecognizer *> *gestures, NSUInteger depth) {
    if (!view || depth > 10)
        return;
    for (UIGestureRecognizer *gesture in view.gestureRecognizers)
        [gestures addObject:gesture];
    for (UIView *subview in view.subviews)
        MGNativeTabBarCollectGestures(subview, gestures, depth + 1);
}

static void MGNativeTabBarTuneHold(id controller) {
    if (!controller || MGStabilityGuardIsSafeStartupMode() || !MGNativeTabBarIsActive(controller))
        return;
    id coordinator = [MGUtils getIvarForObj:controller name:"_nativeTabBarControllerCoordinator"];
    if (!coordinator)
        return;
    id recognizer = [MGUtils getIvarForObj:coordinator name:"longPressRecognizer"];
    if (![recognizer isKindOfClass:[UILongPressGestureRecognizer class]])
        return;
    UILongPressGestureRecognizer *hold = (UILongPressGestureRecognizer *)recognizer;

    if (!objc_getAssociatedObject(hold, kMGNativeTabHoldTunedKey)) {
        MGLog(kMGNativeTabBarLogCategory, @"tab hold: duration %.2f movement %.1f view %@", hold.minimumPressDuration, hold.allowableMovement,
               NSStringFromClass([hold.view class]));
        hold.minimumPressDuration = kMGNativeTabHoldDuration;
        objc_setAssociatedObject(hold, kMGNativeTabHoldTunedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // Only the bar itself: the hold may be attached to the controller's whole
    // view, and content gestures must not wait on it.
    id tabBarController = [MGUtils getIvarForObj:coordinator name:"tabBarController"];
    if (![tabBarController isKindOfClass:[UITabBarController class]])
        return;
    UITabBar *tabBar = ((UITabBarController *)tabBarController).tabBar;
    NSMutableArray<UIGestureRecognizer *> *gestures = [NSMutableArray array];
    MGNativeTabBarCollectGestures(tabBar, gestures, 0);
    for (UIGestureRecognizer *gesture in gestures) {
        if (gesture == hold || objc_getAssociatedObject(gesture, kMGNativeTabHoldWaitsKey) == hold)
            continue;
        // Pointer hover and click never compete with a finger, and a hold that
        // no finger ever touches would keep them waiting.
        if ([gesture isKindOfClass:[UIHoverGestureRecognizer class]] ||
            ![gesture.allowedTouchTypes containsObject:@(UITouchTypeDirect)])
            continue;
        [gesture requireGestureRecognizerToFail:hold];
        objc_setAssociatedObject(gesture, kMGNativeTabHoldWaitsKey, hold, OBJC_ASSOCIATION_ASSIGN);
        MGLog(kMGNativeTabBarLogCategory, @"tab hold: %@ waits for the hold", NSStringFromClass([gesture class]));
    }
}

// The bar builds its tab views lazily, so the pass runs again on the next turn.
static void MGNativeTabBarScheduleHoldTuning(id controller) {
    MGNativeTabBarTuneHold(controller);
    __weak id weakController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        MGNativeTabBarTuneHold(weakController);
    });
}

static BOOL (*orig_installOrUpdateNative)(id, SEL);
static BOOL hook_installOrUpdateNative(id self, SEL _cmd) {
    if (MGStabilityGuardIsSafeStartupMode())
        return orig_installOrUpdateNative(self, _cmd);
    MGRememberSystemTabBarInUse(MGNativeTabBarIsActive(self));
    MGNavigationPrepareNativeTabBarSurfaces(self);
    BOOL result = orig_installOrUpdateNative(self, _cmd);
    MGNavigationDecorateNativeTabs(self);
    MGNativeTabBarScheduleHoldTuning(self);
    return result;
}

// The coordinator also rebuilds its UITabs without the controller when the
// width class changes (the compact projection on fold and unfold) and when
// Instagram swaps descriptors, so the Saved title is put back after those too.
static void (*orig_setUsesCompactProjection)(id, SEL, BOOL, id);
static BOOL hook_setUsesCompactProjection(id self, SEL _cmd, BOOL compact, id fallback) {
    BOOL result = ((BOOL (*)(id, SEL, BOOL, id))orig_setUsesCompactProjection)(self, _cmd, compact, fallback);
    if (!MGStabilityGuardIsSafeStartupMode()) {
        MGNavigationDecorateNativeTabs(MGNativeTabBarLiveController());
        MGNativeTabBarScheduleHoldTuning(MGNativeTabBarLiveController());
    }
    return result;
}

static void (*orig_replaceDescriptors)(id, SEL, id, id);
static BOOL hook_replaceDescriptors(id self, SEL _cmd, id descriptors, id fallback) {
    BOOL result = ((BOOL (*)(id, SEL, id, id))orig_replaceDescriptors)(self, _cmd, descriptors, fallback);
    if (!MGStabilityGuardIsSafeStartupMode())
        MGNavigationDecorateNativeTabs(MGNativeTabBarLiveController());
    return result;
}

// The profile tab draws the account photo over its glyph. While that slot
// carries Saved the photo would cover the Saved glyph, so it is not fetched.
static void (*orig_updateNativeProfileTabPhoto)(id, SEL);
static void hook_updateNativeProfileTabPhoto(id self, SEL _cmd) {
    if (!MGStabilityGuardIsSafeStartupMode() && MGNavigationProfileTabCarriesSaved())
        return;
    orig_updateNativeProfileTabPhoto(self, _cmd);
}

// MARK: - Visibility
//
// Two reasons to keep the bar down, both answered here so one hook owns the
// setter. Single-tab mode hides the bar for good: hiding the bar view alone
// leaves UIKit's floating tab up, and Instagram asks to show it again after
// every pop. And chrome helpers on the native style turn their "show the bar"
// state into -setTabBarVisibilityHidden:NO even while the visible screen hides
// the bar (a reel opened from Direct or from a feed post). Instagram drops that
// request itself only behind IGAdaptivePresentation.isEnabled, which only
// foldables turn on, so it is dropped here with Instagram's own predicate.

static BOOL MGNativeTabBarContentHidesBar(id controller) {
    if (![controller respondsToSelector:@selector(selectedViewController)] ||
        ![controller respondsToSelector:@selector(_shouldTabBarBeHiddenForController:)])
        return NO;
    id selected = ((id (*)(id, SEL))objc_msgSend)(controller, @selector(selectedViewController));
    return selected && ((BOOL (*)(id, SEL, id))objc_msgSend)(controller, @selector(_shouldTabBarBeHiddenForController:), selected);
}

static void (*orig_setTabBarVisibilityHidden)(id, SEL, BOOL, BOOL);
static void hook_setTabBarVisibilityHidden(id self, SEL _cmd, BOOL hidden, BOOL animated) {
    if (!hidden && !MGStabilityGuardIsSafeStartupMode()) {
        if (MGNavigationSingleTabHidesTabBar())
            hidden = YES;
        else if (MGNativeTabBarIsActive(self) && MGNativeTabBarContentHidesBar(self))
            return;
    }
    orig_setTabBarVisibilityHidden(self, _cmd, hidden, animated);
}

// MARK: - Tab holds
//
// The native bar draws system tabs, so the gestures MartyGram and Instagram put
// on the custom bar's buttons never see a touch. The coordinator only attaches
// a hold to tabs whose descriptor names a long-press action (Instagram's own:
// Home and Profile), asks the controller whether a tab can be held, and then
// reports the press phases. MartyGram's holds ride on that: a tab's own hold
// setting (a destination, or None to silence Instagram's), which takes
// precedence as it does on the custom bar, and the Explore hold (search, plus
// the Search tab's clipboard holds, which hook the custom bar's Explore
// handler), replayed into that handler with a stand-in recognizer.

extern "C" NSString *MGNativeTabHoldForSurface(id controller, id surface);
extern "C" NSString *MGNativeTabHoldActionName(NSString *hold);
extern "C" void MGPerformNativeTabHold(id controller, NSString *hold);

static id MGNativeTabBarSurfaceForIdentifier(id controller, id identifier) {
    if (!identifier || ![controller respondsToSelector:@selector(_surfaceForNativeIdentifier:)])
        return nil;
    return [controller _surfaceForNativeIdentifier:identifier];
}

static BOOL MGNativeTabBarSurfaceIsExplore(id controller, id surface) {
    if (!surface || ![controller respondsToSelector:@selector(_buttonForTabBarSurface:)] ||
        ![controller respondsToSelector:@selector(_exploreButtonLongPressed:)])
        return NO;
    id explore = [MGUtils getIvarForObj:controller name:"_exploreButton"];
    return explore && [controller _buttonForTabBarSurface:surface] == explore;
}

// Foldables get the native bar from Instagram itself, with no MartyGram pref
// involved, so the hold is offered whenever something MartyGram owns wants it:
// the forced bar (to keep search on hold) or a clipboard hold on Search.
static BOOL MGNativeTabBarExploreHoldWanted(void) {
    return MGNativeTabBarPreferenceEnabled() || MGSearchTabClipboardHold() != nil;
}

typedef NS_ENUM(NSInteger, MGNativeTabHold) {
    MGNativeTabHoldInstagram = 0,
    MGNativeTabHoldShortcut,
    MGNativeTabHoldExplore,
    MGNativeTabHoldBlocked,
};

static MGNativeTabHold MGNativeTabHoldKindForSurface(id controller, id surface, NSString **shortcut) {
    if (!surface || !MGNativeTabBarIsActive(controller))
        return MGNativeTabHoldInstagram;
    // Safe mode is answered inside: a Settings hold survives it.
    NSString *hold = MGNativeTabHoldForSurface(controller, surface);
    if ([hold isEqualToString:@"none"])
        return MGNativeTabHoldBlocked;
    if (![hold isEqualToString:@"default"]) {
        if (shortcut)
            *shortcut = hold;
        return MGNativeTabHoldShortcut;
    }
    if (MGStabilityGuardIsSafeStartupMode())
        return MGNativeTabHoldInstagram;
    if (MGNativeTabBarExploreHoldWanted() && MGNativeTabBarSurfaceIsExplore(controller, surface))
        return MGNativeTabHoldExplore;
    return MGNativeTabHoldInstagram;
}

// Coordinator long-press phases, as Instagram's own handler reads them.
static UIGestureRecognizerState MGNativeTabBarGestureStateForPhase(NSInteger phase) {
    switch (phase) {
    case 0:
        return UIGestureRecognizerStateBegan;
    case 1:
        return UIGestureRecognizerStateChanged;
    case 2:
        return UIGestureRecognizerStateEnded;
    case 3:
        return UIGestureRecognizerStateCancelled;
    default:
        return UIGestureRecognizerStateFailed;
    }
}

static NSString *(*orig_longPressActionName)(id, SEL, id);
static NSString *hook_longPressActionName(id self, SEL _cmd, id surface) {
    NSString *shortcut = nil;
    switch (MGNativeTabHoldKindForSurface(self, surface, &shortcut)) {
    case MGNativeTabHoldShortcut:
        return MGNativeTabHoldActionName(shortcut);
    case MGNativeTabHoldBlocked:
        return nil;
    case MGNativeTabHoldExplore: {
        NSString *name = orig_longPressActionName(self, _cmd, surface);
        return name.length > 0 ? name : MGL(@"INTERFACE_NATIVE_TAB_BAR_EXPLORE_HOLD_ACCESSIBILITY_ACTION");
    }
    case MGNativeTabHoldInstagram:
        break;
    }
    return orig_longPressActionName(self, _cmd, surface);
}

static BOOL (*orig_canLongPress)(id, SEL, id, id);
static BOOL hook_canLongPress(id self, SEL _cmd, id coordinator, id identifier) {
    switch (MGNativeTabHoldKindForSurface(self, MGNativeTabBarSurfaceForIdentifier(self, identifier), NULL)) {
    case MGNativeTabHoldShortcut:
    case MGNativeTabHoldExplore:
        return YES;
    case MGNativeTabHoldBlocked:
        return NO;
    case MGNativeTabHoldInstagram:
        break;
    }
    return orig_canLongPress(self, _cmd, coordinator, identifier);
}

// UIKit also treats a held tab's release as a tap on it, which the
// coordinator then performs: holding another tab switches to it, and holding
// the selected one pops it to its root. Either way the screen the hold just
// opened is gone (seen on 457 with Instagram Saved). While a MartyGram hold is
// down, and briefly after it lifts, the coordinator's actions are refused.
static NSTimeInterval sMGNativeTabHoldRefusesActionsUntil = 0;

static void (*orig_shouldPerform)(void);
static BOOL hook_shouldPerform(id self, SEL _cmd, id coordinator, id action) {
    if (NSDate.timeIntervalSinceReferenceDate < sMGNativeTabHoldRefusesActionsUntil) {
        MGLog(kMGNativeTabBarLogCategory, @"tab hold: refused the release tap %@", action);
        return NO;
    }
    return ((BOOL (*)(id, SEL, id, id))orig_shouldPerform)(self, _cmd, coordinator, action);
}

static void (*orig_didUpdateLongPress)(id, SEL, id, id, NSInteger);
static void hook_didUpdateLongPress(id self, SEL _cmd, id coordinator, id identifier, NSInteger phase) {
    NSString *shortcut = nil;
    switch (MGNativeTabHoldKindForSurface(self, MGNativeTabBarSurfaceForIdentifier(self, identifier), &shortcut)) {
    case MGNativeTabHoldBlocked:
        return;
    case MGNativeTabHoldShortcut:
        // The press belongs to MartyGram, so the tab's own hold action (the
        // account switcher on Profile) never sees any of its phases. Phase 0 is
        // the press being recognized; the later ones belong to the same press.
        if (phase == 0) {
            sMGNativeTabHoldRefusesActionsUntil = NSDate.timeIntervalSinceReferenceDate + 30;
            MGPerformNativeTabHold(self, shortcut);
        } else if (phase >= 2) {
            sMGNativeTabHoldRefusesActionsUntil = NSDate.timeIntervalSinceReferenceDate + 0.4;
        }
        return;
    case MGNativeTabHoldExplore: {
        MGReplayedLongPressGesture *gesture = [[MGReplayedLongPressGesture alloc] initWithTarget:nil action:NULL];
        gesture.mg_state = MGNativeTabBarGestureStateForPhase(phase);
        [self _exploreButtonLongPressed:gesture];
        return;
    }
    case MGNativeTabHoldInstagram:
        break;
    }
    orig_didUpdateLongPress(self, _cmd, coordinator, identifier, phase);
}

static void (*orig_fallBackToLegacy)(id, SEL);
static void hook_fallBackToLegacy(id self, SEL _cmd) {
    MGLog(kMGNativeTabBarLogCategory, @"native coordinator failed, Instagram fell back to its own tab bar");
    orig_fallBackToLegacy(self, _cmd);
}

// MARK: - Installers

static void MGNativeTabBarHookIfPresent(Class cls, NSString *selectorName, IMP replacement, IMP *original) {
    SEL selector = NSSelectorFromString(selectorName);
    if (class_getInstanceMethod(cls, selector))
        MSHookMessageEx(cls, selector, replacement, original);
}

void MGInstallNativeTabBarCoordinatorHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // IG 410 and every build before the native path stop here: nothing
        // below exists there, and the custom bar's own hooks cover it.
        Class controllerClass = objc_getClass("IGTabBarController");
        if (!controllerClass || !class_getInstanceVariable(controllerClass, "_usesNativeTabBarController"))
            return;

        MGNativeTabBarHookIfPresent(controllerClass, @"_installOrUpdateNativeTabBarController", (IMP)hook_installOrUpdateNative,
                                     (IMP *)&orig_installOrUpdateNative);
        MGNativeTabBarHookIfPresent(controllerClass, @"_updateNativeProfileTabPhoto", (IMP)hook_updateNativeProfileTabPhoto,
                                     (IMP *)&orig_updateNativeProfileTabPhoto);
        MGNativeTabBarHookIfPresent(controllerClass, @"setTabBarVisibilityHidden:animated:", (IMP)hook_setTabBarVisibilityHidden,
                                     (IMP *)&orig_setTabBarVisibilityHidden);
        MGNativeTabBarHookIfPresent(controllerClass, @"_fallBackToLegacyTabBarAfterNativeCoordinatorFailure", (IMP)hook_fallBackToLegacy,
                                     (IMP *)&orig_fallBackToLegacy);

        Class coordinatorClass = objc_getClass("_TtC35IGNativeTabBarControllerCoordinator35IGNativeTabBarControllerCoordinator");
        if (coordinatorClass) {
            MGNativeTabBarHookIfPresent(coordinatorClass, @"setUsesCompactTabProjection:fallbackSelectedIdentifier:",
                                         (IMP)hook_setUsesCompactProjection, (IMP *)&orig_setUsesCompactProjection);
            MGNativeTabBarHookIfPresent(coordinatorClass, @"replaceDescriptors:fallbackSelectedIdentifier:", (IMP)hook_replaceDescriptors,
                                         (IMP *)&orig_replaceDescriptors);
        }

        SEL actionName = @selector(_nativeLongPressAccessibilityActionNameForSurface:);
        SEL canLongPress = @selector(nativeTabBarControllerCoordinator:canLongPressIdentifier:);
        SEL didUpdate = @selector(nativeTabBarControllerCoordinator:didUpdateLongPressIdentifier:phase:);
        if (class_getInstanceMethod(controllerClass, actionName) && class_getInstanceMethod(controllerClass, canLongPress) &&
            class_getInstanceMethod(controllerClass, didUpdate) &&
            class_getInstanceMethod(controllerClass, @selector(_surfaceForNativeIdentifier:))) {
            MSHookMessageEx(controllerClass, actionName, (IMP)hook_longPressActionName, (IMP *)&orig_longPressActionName);
            MSHookMessageEx(controllerClass, canLongPress, (IMP)hook_canLongPress, (IMP *)&orig_canLongPress);
            MSHookMessageEx(controllerClass, didUpdate, (IMP)hook_didUpdateLongPress, (IMP *)&orig_didUpdateLongPress);
            MGNativeTabBarHookIfPresent(controllerClass, @"nativeTabBarControllerCoordinator:shouldPerform:", (IMP)hook_shouldPerform,
                                         (IMP *)&orig_shouldPerform);
        }
    });
}

// iOS 27 UIKit API the native path messages from Objective-C. iOS 26 lacks it,
// and there is nothing to update there, so it answers with a no-op.
static void MGNoOpUpdateVerticalBarConfiguration(__unused id self, __unused SEL _cmd) {}

// System Tab Bar: forces the native bar where Instagram would not pick it.
// The controller is built once during launch, so the choice needs a restart.
extern "C" void MGInstallNativeTabBarHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!MGNativeTabBarPreferenceEnabled())
            return;
        sMGSystemTabBarForceInstalled = YES;
        Class controllerClass = objc_getClass("IGTabBarController");
        SEL initializeSelector = NSSelectorFromString(@"_initializeViewControllers");
        if (!controllerClass || !class_getInstanceMethod(controllerClass, initializeSelector) ||
            !class_getInstanceVariable(controllerClass, "_usesNativeTabBarController")) {
            MGLog(kMGNativeTabBarLogCategory, @"IGTabBarController has no native path");
            return;
        }

        SEL verticalBarSelector = NSSelectorFromString(@"setNeedsUpdateOfVerticalBarConfiguration");
        if (![UIViewController instancesRespondToSelector:verticalBarSelector])
            class_addMethod([UIViewController class], verticalBarSelector, (IMP)MGNoOpUpdateVerticalBarConfiguration, "v@:");

        MSHookMessageEx(controllerClass, initializeSelector, (IMP)hook_initializeViewControllers, (IMP *)&orig_initializeViewControllers);
    });
}
