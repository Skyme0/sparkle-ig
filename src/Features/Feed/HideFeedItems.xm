#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, MGFeedFilterSurface) {
    MGFeedFilterSurfaceFeed,
    MGFeedFilterSurfaceReels,
    MGFeedFilterSurfaceExplore,
    MGFeedFilterSurfaceOther,
};

static BOOL MGShouldHideAdsForSurface(MGFeedFilterSurface surface) {
    switch (surface) {
    case MGFeedFilterSurfaceFeed:
    case MGFeedFilterSurfaceOther:
        return [MGUtils getBoolPref:@"general_hide_ads_feed"];
    case MGFeedFilterSurfaceReels:
        return [MGUtils getBoolPref:@"general_hide_ads_reels"];
    case MGFeedFilterSurfaceExplore:
        return [MGUtils getBoolPref:@"general_hide_ads_explore"];
    }
    return NO;
}

static BOOL MGShouldHideSuggestedAccountsForSurface(MGFeedFilterSurface surface) {
    switch (surface) {
    case MGFeedFilterSurfaceFeed:
        return [MGUtils getBoolPref:@"general_hide_suggested_users_feed"];
    case MGFeedFilterSurfaceReels:
        return [MGUtils getBoolPref:@"general_hide_suggested_users_reels"];
    case MGFeedFilterSurfaceExplore:
    case MGFeedFilterSurfaceOther:
        return NO;
    }
    return NO;
}

static BOOL MGShouldHideStoryAds(void) {
    return [MGUtils getBoolPref:@"general_hide_ads_stories"];
}

// IG 436+ moved this model into the IGInFeedStories Swift module (mangled runtime
// name), so a bare %c() resolves to nil. Resolve across versions, cached.
static Class MGInFeedStoriesTrayModelClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = MGResolveIGClass(@"IGInFeedStories.IGInFeedStoriesTrayModel", @"IGInFeedStoriesTrayModel");
    });
    return cls;
}

// Swift class on every supported version; its runtime name is mangled, so a
// plain objc_getClass() on the dotted spelling can miss it.
static Class MGThreadsInFeedModelClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = MGResolveIGClass(@"IGThreadsInFeedModels.IGThreadsInFeedModel", nil);
    });
    return cls;
}

static void MGStoryAdBlockingLogClassAvailability(void) {
    for (NSString *className in @[
             @"IGStoryAdPool",
             @"IGStoryAdsManager",
             @"IGStoryAdsFetcher",
             @"IGStoryAdsResponseParser",
             @"IGStoryAdsOptInTextView"
         ]) {
        MGLog(@"Ads", @"Story ad hook target %@ %@", className, NSClassFromString(className) ? @"available" : @"missing");
    }
}

static NSArray *removeItemsInList(NSArray *list, MGFeedFilterSurface surface) {
    BOOL isFeed = surface == MGFeedFilterSurfaceFeed;
    NSArray *originalObjs = list;
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        // Remove suggested posts
        if (isFeed && [MGUtils getBoolPref:@"feed_hide_suggested_posts"]) {

            // Posts
            if (
                ([obj isKindOfClass:%c(IGMedia)] && [((IGMedia *)obj).explorePostInFeed isEqual:@YES]) || ([obj isKindOfClass:%c(IGFeedGroupHeaderViewModel)] && [[obj title] isEqualToString:@"Suggested Posts"])) {
                MGLog(@"General", @"[MartyGram] Removing suggested posts");

                continue;
            }

            // Suggested stories (carousel)
            if ([obj isKindOfClass:MGInFeedStoriesTrayModelClass()]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested stories carousel");

                continue;
            }
        }

        // Remove suggested reels
        if (isFeed && [MGUtils getBoolPref:@"feed_hide_suggested_reels"]) {
            // Carousel
            if ([obj isKindOfClass:%c(IGFeedScrollableClipsModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested reels carousel");

                continue;
            }

            // Single reels: newer builds place suggested reels inline as
            // recommended IGMedia items instead of the carousel.
            if ([obj isKindOfClass:%c(IGMedia)] && [((IGMedia *)obj).explorePostInFeed isEqual:@YES] && [obj respondsToSelector:@selector(isClipsMedia)] && [(IGMedia *)obj isClipsMedia]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested reel");

                continue;
            }
        }

        // Remove suggested for you (accounts)
        if (MGShouldHideSuggestedAccountsForSurface(surface)) {

            // Feed
            if (isFeed && [obj isKindOfClass:%c(IGHScrollAYMFModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding accounts suggested for you (feed)");

                continue;
            }

            // Reels
            if ([obj isKindOfClass:%c(IGSuggestedUserInReelsModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding accounts suggested for you (reels)");

                continue;
            }
        }

        // Remove suggested threads posts
        if ([MGUtils getBoolPref:@"feed_hide_suggested_threads"]) {

            // Feed (carousel)
            if (isFeed) {
                if ([obj isKindOfClass:MGThreadsInFeedModelClass()]) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested threads posts (carousel)");

                    continue;
                }
            }

            // Reels
            if ([obj isKindOfClass:%c(IGSundialNetegoItem)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested threads posts (reels)");

                continue;
            }
        }

        // Remove Meta's promotions for its own products (Meta Verified offers,
        // suggested Facebook pages). The server builds these from its own-product
        // ads and lays them out in Bloks, so every unit of this class is one.
        if (isFeed && [MGUtils getBoolPref:@"feed_hide_meta_promotions"]) {
            if ([obj isKindOfClass:%c(IGBloksFeedUnitModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding Meta promotion");

                continue;
            }
        }

        // Remove story tray
        if (isFeed && [MGUtils getBoolPref:@"feed_hide_stories_tray"]) {
            if ([obj isKindOfClass:%c(IGStoryDataController)]) {
                MGLog(@"General", @"[MartyGram] Hiding stories tray");

                continue;
            }
        }

        // Hide entire feed
        if (isFeed && [MGUtils getBoolPref:@"feed_hide_entire_feed"]) {
            if ([obj isKindOfClass:%c(IGPostCreationManager)] || [obj isKindOfClass:%c(IGMedia)] || [obj isKindOfClass:%c(IGEndOfFeedDemarcatorModel)] || [obj isKindOfClass:%c(IGSpinnerLabelViewModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding entire feed");

                continue;
            }
        }

        // Remove ads
        if (MGShouldHideAdsForSurface(surface)) {
            if (
                ([obj isKindOfClass:%c(IGFeedItem)] && ([obj isSponsored] || [obj isSponsoredApp])) || ([obj isKindOfClass:%c(IGDiscoveryGridItem)] && [[obj model] isKindOfClass:%c(IGAdItem)]) || [obj isKindOfClass:%c(IGAdItem)]) {
                MGLog(@"General", @"[MartyGram] Removing ads");

                continue;
            }
        }

        [filteredObjs addObject:obj];
    }

    return [filteredObjs copy];
}

%group MGFeedFilteringHooks

// Suggested posts/reels
%hook IGMainFeedListAdapterDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    // Preserve native loading items even when the feed is initially empty or short.
    return removeItemsInList(%orig, MGFeedFilterSurfaceFeed);
}
%end

// Demangled name: IGMainFeedSwiftHelpers.IGMainFeedListAdapterDataSource_swift (IG 445+).
// Server-gated Swift twin of the main feed data source, paired with
// IGMainFeedViewController_swift; accounts in that group never hit the class above.
%hook _TtC22IGMainFeedSwiftHelpers37IGMainFeedListAdapterDataSource_swift
- (NSArray *)objectsForListAdapter:(id)arg1 {
    return removeItemsInList(%orig, MGFeedFilterSurfaceFeed);
}
%end

%end

%group MGFeedFilteringDeferredHooks

static id MGSundialObjectIvar(id object, const char *name) {
    if (!object || !name)
        return nil;

    for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
        Ivar ivar = class_getInstanceVariable(cls, name);
        if (ivar)
            return object_getIvar(object, ivar);
    }

    return nil;
}

static BOOL MGSundialBoolForSelector(id object, SEL selector) {
    if (!object || !selector || ![object respondsToSelector:selector])
        return NO;

    IMP implementation = [object methodForSelector:selector];
    return implementation ? ((BOOL (*)(id, SEL))implementation)(object, selector) : NO;
}

static BOOL MGSundialIsReelsHomeOrTab(id dataSource) {
    id networkSource = MGSundialObjectIvar(dataSource, "_networkSource");

    if (!networkSource) {
        id context = MGSundialObjectIvar(dataSource, "context");
        if (!context)
            context = MGSundialObjectIvar(dataSource, "_context");

        if ([context respondsToSelector:@selector(networkSource)]) {
            IMP implementation = [context methodForSelector:@selector(networkSource)];
            if (implementation)
                networkSource = ((id (*)(id, SEL))implementation)(context, @selector(networkSource));
        }
    }

    return MGSundialBoolForSelector(networkSource, @selector(isReelsHomeOrTab));
}

static NSArray *mgSundialFilterAndLimit(NSArray *list, id dataSource) {
    NSArray *filteredList = removeItemsInList(list, MGFeedFilterSurfaceReels);

    if ([MGUtils getBoolPref:@"reels_prevent_doom_scroll"] && MGSundialIsReelsHomeOrTab(dataSource)) {
        NSUInteger reelCount = (NSUInteger)[MGUtils getDoublePref:@"reels_doom_scroll_limit"];
        return [filteredList subarrayWithRange:NSMakeRange(0, MIN(reelCount, filteredList.count))];
    }

    return filteredList;
}

%hook IGSundialFeedDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    return mgSundialFilterAndLimit(%orig, self);
}
%end

// Demangled name: IGSundialFeed.IGSundialFeedDataSource (IG <= 433)
%hook _TtC13IGSundialFeed23IGSundialFeedDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    return mgSundialFilterAndLimit(%orig, self);
}
%end

// Demangled name: IGSundialFeedDataSource.IGSundialFeedDataSource (IG 434+, class moved module)
%hook _TtC23IGSundialFeedDataSource23IGSundialFeedDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    return mgSundialFilterAndLimit(%orig, self);
}
%end

%end

%group MGAdBlockingEarlyHooks

%hook IGContextualFeedViewController
- (NSArray *)objectsForListAdapter:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_feed"]) {
        return removeItemsInList(%orig, MGFeedFilterSurfaceOther);
    }

    return %orig;
}
%end
%hook IGVideoFeedViewController
- (NSArray *)objectsForListAdapter:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_feed"]) {
        return removeItemsInList(%orig, MGFeedFilterSurfaceOther);
    }

    return %orig;
}
%end
%hook IGChainingFeedViewController
- (NSArray *)objectsForListAdapter:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_feed"]) {
        return removeItemsInList(%orig, MGFeedFilterSurfaceOther);
    }

    return %orig;
}
%end
%hook IGSundialAdsResponseParser
- (id)parsedObjectFromResponse:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_reels"]) {
        MGLog(@"General", @"[MartyGram] Removing ads");

        return nil;
    }

    return %orig;
}
- (id)initWithMediaStore:(id)arg1 userStore:(id)arg2 {
    if ([MGUtils getBoolPref:@"general_hide_ads_reels"]) {
        MGLog(@"General", @"[MartyGram] Removing ads");

        return nil;
    }

    return %orig;
}
%end
// "Sponsored" posts on discover/search page
%hook IGExploreListKitDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_explore"]) {
        return removeItemsInList(%orig, MGFeedFilterSurfaceExplore);
    }

    return %orig;
}
%end
// Demangled name: IGExploreViewControllerSwift.IGExploreListKitDataSource
%hook _TtC28IGExploreViewControllerSwift26IGExploreListKitDataSource
- (NSArray *)objectsForListAdapter:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_ads_explore"]) {
        return removeItemsInList(%orig, MGFeedFilterSurfaceExplore);
    }

    return %orig;
}
%end

// Hide shopping carousel in reel comments
// Demangled name: IGCommentThreadCommerceCarouselPill.IGCommentThreadCommerceCarousel
%hook _TtC35IGCommentThreadCommerceCarouselPill31IGCommentThreadCommerceCarousel
- (id)initWithFrame:(CGRect)frame pillText:(id)text pillStyle:(NSInteger)style {
    if ([MGUtils getBoolPref:@"general_comments_hide_shopping"]) {
        return nil;
    }

    return %orig(frame, text, style);
}
%end

// Hide suggested search/shopping on reels

// Demangled name: IGShoppableEverythingCommon.IGRapEntrypointResolver
%hook _TtC27IGShoppableEverythingCommon23IGRapEntrypointResolver
- (id)initWithLauncherSet:(id)arg1 {
    if ([MGUtils getBoolPref:@"general_hide_reels_shopping_cta"]) {
        return nil;
    }

    return %orig(arg1);
}
%end
// Demangled name: IGSundialOrganicCTAContainerView.IGSundialOrganicCTAContainerView
%hook _TtC32IGSundialOrganicCTAContainerView32IGSundialOrganicCTAContainerView
- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"HideFeedItems.didMoveToWindow");

    if ([MGUtils getBoolPref:@"general_hide_reels_shopping_cta"]) {
        [self removeFromSuperview];
    }
}
%end

%end

%group MGStoryAdBlockingHooks

%hook IGStoryAdPool
- (id)initWithUserSession:(id)arg1 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdPool initWithUserSession:");
        return nil;
    }

    return %orig;
}
%end

%hook IGStoryAdsManager
- (id)initWithUserSession:(id)arg1 storyViewerLoggingContext:(id)arg2 storyFullscreenSectionLoggingContext:(id)arg3 viewController:(id)arg4 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdsManager initWithUserSession:storyViewerLoggingContext:storyFullscreenSectionLoggingContext:viewController:");
        return nil;
    }

    return %orig;
}
%end

%hook IGStoryAdsFetcher
- (id)initWithUserSession:(id)arg1 delegate:(id)arg2 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdsFetcher initWithUserSession:delegate:");
        return nil;
    }

    return %orig;
}
%end

// IG 148.0
%hook IGStoryAdsResponseParser
- (id)parsedObjectFromResponse:(id)arg1 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdsResponseParser parsedObjectFromResponse:");
        return nil;
    }

    return %orig;
}
- (id)initWithReelStore:(id)arg1 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdsResponseParser initWithReelStore:");
        return nil;
    }

    return %orig;
}
%end

%hook IGStoryAdsOptInTextView
- (id)initWithBrandedContentStyledString:(id)arg1 sponsoredPostLabel:(id)arg2 {
    if (MGShouldHideStoryAds()) {
        MGLog(@"Ads", @"Story ad hook fired: IGStoryAdsOptInTextView initWithBrandedContentStyledString:sponsoredPostLabel:");
        return nil;
    }

    return %orig;
}
%end

%end

%group MGFeedEndDemarcatorHooks

// Hide "suggested for you" text at end of feed
%hook IGEndOfFeedDemarcatorCellTopOfFeed
- (void)configureWithViewConfig:(id)arg1 {
    %orig;

    if ([MGUtils getBoolPref:@"feed_hide_suggested_posts"]) {
        MGLog(@"General", @"[MartyGram] Hiding end of feed message");

        // Hide suggested for you text
        UILabel *_titleLabel = MSHookIvar<UILabel *>(self, "_titleLabel");

        if (_titleLabel != nil) {
            [_titleLabel setText:@""];
        }
    }

    return;
}
%end

%end

static BOOL MGAnyFeedFilteringPrefEnabled(void) {
    for (NSString *key in @[
             @"general_hide_ads_feed",
             @"general_hide_ads_reels",
             @"general_hide_ads_explore",
             @"feed_hide_suggested_posts",
             @"feed_hide_suggested_reels",
             @"general_hide_suggested_users_feed",
             @"general_hide_suggested_users_reels",
             @"feed_hide_suggested_threads",
             @"feed_hide_meta_promotions",
             @"feed_hide_stories_tray",
             @"feed_hide_entire_feed",
             @"reels_prevent_doom_scroll"
         ]) {
        if ([MGUtils getBoolPref:key]) {
            return YES;
        }
    }

    return NO;
}

extern "C" void MGInstallFeedFilteringFeedHooksIfEnabled(void) {
    if (!MGAnyFeedFilteringPrefEnabled()) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGFeedFilteringHooks);
    });
}

extern "C" void MGInstallFeedFilteringHooksIfEnabled(void) {
    if (!MGAnyFeedFilteringPrefEnabled()) {
        return;
    }

    MGInstallFeedFilteringFeedHooksIfEnabled();

    static dispatch_once_t deferredOnceToken;
    dispatch_once(&deferredOnceToken, ^{
        %init(MGFeedFilteringDeferredHooks);
        %init(MGFeedEndDemarcatorHooks);
    });
}

extern "C" void MGInstallAdBlockingEarlyHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"general_hide_ads_feed"] &&
        ![MGUtils getBoolPref:@"general_hide_ads_reels"] &&
        ![MGUtils getBoolPref:@"general_hide_ads_explore"] &&
        ![MGUtils getBoolPref:@"general_comments_hide_shopping"] &&
        ![MGUtils getBoolPref:@"general_hide_reels_shopping_cta"]) {
        return;
    }

    static dispatch_once_t earlyAdsOnceToken;
    dispatch_once(&earlyAdsOnceToken, ^{
        %init(MGAdBlockingEarlyHooks,
                       IGContextualFeedViewController = MGResolveIGClass(@"IGContextualFeedViewController.IGContextualFeedViewController", @"IGContextualFeedViewController"),
                       IGChainingFeedViewController = MGResolveIGClass(@"IGPostChainingFeed.IGChainingFeedViewController", @"IGChainingFeedViewController"));
    });
}

extern "C" void MGInstallStoryAdBlockingHooksIfEnabled(void) {
    if (!MGShouldHideStoryAds()) {
        return;
    }

    MGStoryAdBlockingLogClassAvailability();

    static dispatch_once_t storyAdsOnceToken;
    dispatch_once(&storyAdsOnceToken, ^{
        %init(MGStoryAdBlockingHooks,
                       IGStoryAdsManager = MGResolveIGClass(@"IGStoryAdsManager.IGStoryAdsManager", @"IGStoryAdsManager"),
                       IGStoryAdsOptInTextView = MGResolveIGClass(@"IGStoryAdsUI.IGStoryAdsOptInTextView", @"IGStoryAdsOptInTextView"));
    });
}
