// Disable feed/reels retap refresh on newer Instagram versions, and disable
// background feed refresh intervals.

#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <substrate.h>

static BOOL mgDisableBgRefresh(void) {
    return [MGUtils getBoolPref:@"feed_disable_bg_refresh"];
}

static BOOL mgDisableHomeRefresh(void) {
    return [MGUtils getBoolPref:@"feed_disable_home_refresh"];
}

static BOOL mgDisableReelsRefresh(void) {
    return [MGUtils getBoolPref:@"reels_disable_tab_refresh"];
}

// Returns a very large interval when disabled, -1 to keep Instagram's value.
static double mgOverrideInterval(void) {
    if (mgDisableBgRefresh())
        return 999999.0;
    return -1.0;
}

// MARK: - Refresh utility class-method overrides
// Newer IG versions recompute these values dynamically.

static double (*orig_wsRefresh)(id, SEL, id, id);
static double new_wsRefresh(id self, SEL _cmd, id config, id store) {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : orig_wsRefresh(self, _cmd, config, store);
}

static double (*orig_wsBgRefresh)(id, SEL, id, id);
static double new_wsBgRefresh(id self, SEL _cmd, id config, id store) {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : orig_wsBgRefresh(self, _cmd, config, store);
}

static double (*orig_peakWsRefresh)(id, SEL, double, id, id);
static double new_peakWsRefresh(id self, SEL _cmd, double interval, id config, id store) {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : orig_peakWsRefresh(self, _cmd, interval, config, store);
}

static double (*orig_peakWsBgRefresh)(id, SEL, id, id);
static double new_peakWsBgRefresh(id self, SEL _cmd, id config, id store) {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : orig_peakWsBgRefresh(self, _cmd, config, store);
}

// IG 448 renamed the launcherSet: argument to mobileConfig: with the same
// shape, so each hook takes whichever of the two names the build ships.
static void MGHookRefreshUtilityMethod(Class metaClass, NSString *legacyName, NSString *currentName, IMP replacement, IMP *original) {
    for (NSString *name in @[ currentName, legacyName ]) {
        SEL sel = NSSelectorFromString(name);
        if (class_getInstanceMethod(metaClass, sel)) {
            MSHookMessageEx(metaClass, sel, replacement, original);
            return;
        }
    }
}

static void MGInstallRefreshUtilityHooks(void) {
    Class refreshUtilityClass = NSClassFromString(@"IGMainFeedViewModelUtility.IGMainFeedRefreshUtility");
    if (refreshUtilityClass) {
        Class metaClass = object_getClass(refreshUtilityClass);

        MGHookRefreshUtilityMethod(metaClass,
                                    @"warmStartRefreshIntervalWithLauncherSet:feedRefreshInstructionsStore:",
                                    @"warmStartRefreshIntervalWithMobileConfig:feedRefreshInstructionsStore:",
                                    (IMP)new_wsRefresh, (IMP *)&orig_wsRefresh);
        MGHookRefreshUtilityMethod(metaClass,
                                    @"warmStartBackgroundRefreshIntervalWithLauncherSet:feedRefreshInstructionsStore:",
                                    @"warmStartBackgroundRefreshIntervalWithMobileConfig:feedRefreshInstructionsStore:",
                                    (IMP)new_wsBgRefresh, (IMP *)&orig_wsBgRefresh);
        MGHookRefreshUtilityMethod(metaClass,
                                    @"onPeakWarmStartRefreshIntervalWithWarmStartFetchInterval:launcherSet:feedRefreshInstructionsStore:",
                                    @"onPeakWarmStartRefreshIntervalWithWarmStartFetchInterval:mobileConfig:feedRefreshInstructionsStore:",
                                    (IMP)new_peakWsRefresh, (IMP *)&orig_peakWsRefresh);
        MGHookRefreshUtilityMethod(metaClass,
                                    @"onPeakWarmStartBackgroundRefreshIntervalWithLauncherSet:feedRefreshInstructionsStore:",
                                    @"onPeakWarmStartBackgroundRefreshIntervalWithMobileConfig:feedRefreshInstructionsStore:",
                                    (IMP)new_peakWsBgRefresh, (IMP *)&orig_peakWsBgRefresh);
    }
}

// MARK: - Background refresh network source hooks
// NOTE: On IG 437+ this initializer and the interval getters are gone (init is
// now initWithPosts:...). Kept for older IG (≤410) compatibility; harmless when
// the selector is absent. The real gate on modern IG is the refresh-utility
// class methods above.

%group MGBackgroundRefreshHooks

%hook IGMainFeedNetworkSource

- (instancetype)initWithDeps:(id)a1
                                       posts:(id)a2
                                   nextMaxID:(id)a3
                     initialPaginationSource:(id)a4
                          contentCoordinator:(id)a5
        dataSourceSupplementaryItemsProvider:(id)a6
                     disableAutomaticRefresh:(BOOL)disable
                        disableSerialization:(BOOL)a8
                                   sessionId:(id)a9
                             analyticsModule:(id)a10
                         serializationSuffix:(id)a11
                         disableFlashFeedTLI:(BOOL)a12
                 disableFlashFeedOnColdStart:(BOOL)a13
                     disableResponseDeferral:(BOOL)a14
                            hidesStoriesTray:(BOOL)a15
                             isSecondaryFeed:(BOOL)a16
       collectionViewBackgroundColorOverride:(id)a17
                   minWarmStartFetchInterval:(double)a18
               peakMinWarmStartFetchInterval:(double)a19
        minimumWarmStartBackgroundedInterval:(double)a20
    peakMinimumWarmStartBackgroundedInterval:(double)a21
              supplementalFeedHoistedMediaID:(id)a22
                         headerTitleOverride:(id)a23
                            isInFollowingTab:(BOOL)a24
          useShimmerLoadingWhenNoStoriesTray:(BOOL)a25 {

    double override = mgOverrideInterval();
    if (mgDisableBgRefresh())
        disable = YES;
    if (override > 0.0) {
        a18 = override;
        a19 = override;
        a20 = override;
        a21 = override;
    }

    return %orig(a1, a2, a3, a4, a5, a6, disable, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17, a18, a19, a20, a21, a22, a23, a24, a25);
}

- (double)minWarmStartFetchInterval {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : %orig;
}

- (double)peakMinWarmStartFetchInterval {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : %orig;
}

- (double)minimumWarmStartBackgroundedInterval {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : %orig;
}

- (double)peakMinimumWarmStartBackgroundedInterval {
    double override = mgOverrideInterval();
    return override > 0.0 ? override : %orig;
}

%end

%hook IGMainFeedViewController

- (void)hotStartRefresh {
    if (mgDisableBgRefresh())
        return;
    %orig;
}

%end

// Implemented in FeedRefreshConfirm.x.
BOOL MGFeedConfirmHomeTabRefresh(UIViewController *feedController, dispatch_block_t replay);
// Implemented in Navigation.xm.
BOOL MGNavigationIsApplyingLaunchTab(void);

static UIViewController *mgSelectedTabTopController(id tabBarController) {
    UIViewController *selected = nil;
    if ([tabBarController respondsToSelector:@selector(selectedViewController)])
        selected = [tabBarController valueForKey:@"selectedViewController"];
    return [selected isKindOfClass:[UINavigationController class]]
               ? [(UINavigationController *)selected topViewController]
               : selected;
}

// The feed controller when the Home tab is re-tapped on the feed itself, nil
// when the tap switches tabs or pops a pushed screen. The Home tab's top
// screen is the feed itself, or a container holding it
// (IGHomeFeedContentContainerViewController on foldables), so single-child
// containers are looked through.
static UIViewController *mgHomeTabFeedController(id tabBarController) {
    UIViewController *current = mgSelectedTabTopController(tabBarController);
    for (NSUInteger depth = 0; current && depth < 4; depth++) {
        if ([NSStringFromClass([current class]) containsString:@"MainFeed"])
            return current;
        if (current.childViewControllers.count != 1)
            return nil;
        current = current.childViewControllers.firstObject;
    }
    return nil;
}

static void mgScrollFeedToTop(UIViewController *feedController) {
    NSMutableArray *queue = [NSMutableArray array];
    if (feedController.view)
        [queue addObject:feedController.view];
    NSInteger scanned = 0;
    while (queue.count > 0 && scanned < 40) {
        UIView *current = queue.firstObject;
        [queue removeObjectAtIndex:0];
        scanned++;

        if ([current isKindOfClass:[UICollectionView class]]) {
            UIScrollView *scrollView = (UIScrollView *)current;
            CGPoint topOffset = CGPointMake(0.0, -scrollView.adjustedContentInset.top);
            [scrollView setContentOffset:topOffset animated:YES];
            return;
        }

        [queue addObjectsFromArray:current.subviews];
    }
}

// MARK: - Tab retap handling (newer IG)

%hook IGTabBarController

- (void)_timelineButtonPressed {
    // MartyGram applies the launch tab by pressing its button, which is not a
    // re-tap of the feed, so it runs untouched.
    if (MGNavigationIsApplyingLaunchTab()) {
        %orig;
        return;
    }

    BOOL disableRefresh = mgDisableHomeRefresh();
    if (!disableRefresh && ![MGUtils getBoolPref:@"feed_confirm_refresh"]) {
        %orig;
        return;
    }

    UIViewController *top = mgHomeTabFeedController(self);
    if (!top) {
        %orig;
        return;
    }

    // Confirm Feed Refresh scrolls up, shows the spinner and asks. Without a
    // refresh control to drive it only scrolls up, so nothing refreshes unasked.
    // On the Pull to Tune feed this press runs untouched and the prompt comes
    // after IG starts the logo.
    if (disableRefresh || !MGFeedConfirmHomeTabRefresh(top, ^{
            %orig;
        }))
        mgScrollFeedToTop(top);
}

- (void)_discoverVideoButtonPressed {
    if (!mgDisableReelsRefresh()) {
        %orig;
        return;
    }

    UIViewController *top = mgSelectedTabTopController(self);
    NSString *topClass = top ? NSStringFromClass([top class]) : @"";
    BOOL onReelsTab = [topClass containsString:@"Sundial"] ||
                      [topClass containsString:@"Reels"] ||
                      [topClass containsString:@"DiscoverVideo"];
    if (!onReelsTab) {
        %orig;
        return;
    }
}

%end

%end

// Install everything at dylib load, unconditionally. The old approach gated
// installation behind the current pref state and ran on a post-launch timer, so
// hooks were never installed if all prefs were off at launch (breaking live
// toggling) and could miss early refresh scheduling. The refresh-utility class
// methods are the only surviving gate on modern IG (437+) — the network-source
// init/getter hooks are dead there — and every override re-checks the pref at
// call time, so installing early and unconditionally is both correct and cheap.
%ctor {
    MGInstallRefreshUtilityHooks();
    %init(MGBackgroundRefreshHooks);
}

// Kept for MGStartupHooks.m registry compat — now a no-op since the refresh
// hooks install at %ctor / dylib load.
void MGInstallBackgroundRefreshHooksIfEnabled(void) {
    // Intentionally empty — hooks installed in %ctor above.
}
