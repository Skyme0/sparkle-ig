#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#import <objc/runtime.h>

static Class gMGModernExploreChipBarClass = Nil;

static BOOL MGIsLegacyExploreSearchPillBar(IGDSSegmentedPillBarView *bar) {
    Class exploreViewControllerClass = NSClassFromString(@"IGExploreViewController");
    return exploreViewControllerClass && [[bar delegate] isKindOfClass:exploreViewControllerClass];
}

static UIView *MGTrendingSearchesBarForExploreController(IGExploreViewController *controller) {
    for (NSString *ivarName in @[ @"_chipBar", @"_nidoPillBar" ]) {
        Ivar ivar = class_getInstanceVariable([controller class], ivarName.UTF8String);
        if (!ivar)
            continue;
        id value = object_getIvar(controller, ivar);
        if ([value isKindOfClass:[UIView class]])
            return value;
    }
    return nil;
}

static void MGHideTrendingSearchesBar(UIView *bar) {
    if (!bar)
        return;

    // Do not remove the bar or mark it hidden. The enabled-only sizeThatFits:
    // hooks collapse its navigation slot, while alpha prevents a stale frame
    // from briefly flashing during layout.
    bar.alpha = 0.0;
    bar.userInteractionEnabled = NO;
}

static void MGApplyTrendingSearchesToExploreController(IGExploreViewController *controller) {
    UIView *bar = MGTrendingSearchesBarForExploreController(controller);
    if (!bar)
        return;

    if ((gMGModernExploreChipBarClass && [bar isKindOfClass:gMGModernExploreChipBarClass]) ||
        [bar isKindOfClass:NSClassFromString(@"IGDSSegmentedPillBarView")]) {
        MGHideTrendingSearchesBar(bar);
    }
}

static void MGFindLiveExploreControllers(UIViewController *controller) {
    if (!controller)
        return;

    Class exploreClass = NSClassFromString(@"IGExploreViewController");
    if (exploreClass && [controller isKindOfClass:exploreClass])
        MGApplyTrendingSearchesToExploreController((IGExploreViewController *)controller);
    if (controller.presentedViewController)
        MGFindLiveExploreControllers(controller.presentedViewController);
    for (UIViewController *child in controller.childViewControllers)
        MGFindLiveExploreControllers(child);
}

%group MGHideTrendingSearchesLegacyHooks

%hook IGDSSegmentedPillBarView

- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"HideTrendingSearches.didMoveToWindow");
    if (MGIsLegacyExploreSearchPillBar(self))
        MGHideTrendingSearchesBar(self);
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize result = %orig;
    if (MGIsLegacyExploreSearchPillBar(self))
        result.height = 0.0;
    return result;
}

- (CGSize)sizeThatFits:(CGSize)size expanded:(BOOL)expanded {
    CGSize result = %orig;
    if (MGIsLegacyExploreSearchPillBar(self))
        result.height = 0.0;
    return result;
}

%end
%end

%group MGHideTrendingSearchesModernHooks

%hook IGExploreChipBarView

- (void)didMoveToWindow {
    %orig;
    if ([(UIView *)self window])
        MGHideTrendingSearchesBar(self);
}

- (void)layoutSubviews {
    %orig;
    MGHideTrendingSearchesBar(self);
}

- (void)configureWith:(id)topics {
    %orig;
    MGHideTrendingSearchesBar(self);
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize result = %orig;
    result.height = 0.0;
    return result;
}

- (CGSize)sizeThatFits:(CGSize)size expanded:(BOOL)expanded {
    CGSize result = %orig;
    result.height = 0.0;
    return result;
}

%end
%end

%group MGHideTrendingSearchesExploreControllerHooks

%hook IGExploreViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    MGApplyTrendingSearchesToExploreController(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    MGApplyTrendingSearchesToExploreController(self);
}

%end
%end

void MGInstallHideTrendingSearchesHooksIfEnabled(void) {
    // This feature is intentionally restart-gated. When disabled, no Explore
    // classes are hooked at all, leaving Instagram's chip-bar creation and
    // measurement path completely stock.
    if (![MGUtils getBoolPref:@"interface_hide_trending_searches"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideTrendingSearchesLegacyHooks);
        %init(MGHideTrendingSearchesExploreControllerHooks);

        gMGModernExploreChipBarClass = MGResolveIGClass(@"IGExploreChipBar.IGExploreChipBarView", nil);
        if (gMGModernExploreChipBarClass) {
            %init(MGHideTrendingSearchesModernHooks,
                  IGExploreChipBarView = gMGModernExploreChipBarClass);
        }

        MGLog(@"General", @"[MartyGram HideTrendingSearches] hooks installed modernChipBar=%@",
               gMGModernExploreChipBarClass ? NSStringFromClass(gMGModernExploreChipBarClass) : @"missing");
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIWindow *window in UIApplication.sharedApplication.windows)
                MGFindLiveExploreControllers(window.rootViewController);
        });
    });
}
