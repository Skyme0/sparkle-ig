#import "../../InstagramHeaders.h"
#import "../../Utils.h"

#import <objc/runtime.h>
#import <substrate.h>

// Hide resurfaced highlights and suggested-account stories.
//
// Both are injected into the story tray by Instagram and reached from the
// viewer the same way, so they share one filter, each behind its own toggle.
// The rest of this note describes the highlights case; the same three paths
// apply to both.
//
// Once every unseen story has been watched, Instagram refills the story tray
// with stories that accounts you follow have recently added to a highlight.
//
// These entries have to be removed at the tray *data source*, not at the tray
// adapter, because two different consumers read them:
//
//   - IGStoryTrayListAdapterDataSource wraps an id<IGStoryTrayDataSource> and
//     turns allItemsForTrayUsingCachedValue: into the rendered tray objects.
//   - IGStoryViewerViewController holds the same id<IGStoryTrayDataSource> as
//     _trayDataSource and walks it for advancePastLastItemWithNavigationAction:,
//     which is what fires when you tap forward past the last story.
//
// Filtering the adapter only hides the rings: the viewer still reaches the
// highlights on tap, because it never consults the adapter. Filtering the data
// source covers both, and keeps the tray layout consistent (a post-hoc trim of
// the rendered list leaves the tray sizing itself from the unfiltered count,
// which is what leaves the last ring clipped).
//
// Note that IGHighlightsStoryTrayDataSource is deliberately NOT hooked. That is
// the real highlights tray on a profile, and filtering it would empty the
// highlights someone is deliberately trying to open.
//
// A resurfaced highlight is identified by two independent signals, either of
// which is enough:
//
//   - the view model's "type" value is 11. IGStoryTrayViewModel is an
//     IGDevirtualizedValueObject, so "type" is not a real property and has to be
//     read through KVC.
//   - the diffIdentifier is prefixed with "highlightRewind:", which is the
//     identifier namespace Instagram uses for these entries.
//
// Anything ambiguous is kept, so a change upstream degrades into showing the
// highlight rather than eating a real story. Every hook self-gates on the pref
// at call time, so the toggle takes effect without a restart.

static NSString *const kMGHighlightRewindPrefix = @"highlightRewind:";
static NSInteger const kMGHighlightTrayViewModelType = 11;

static BOOL MGHideRecentHighlightsEnabled(void) {
    return [MGUtils getBoolPref:@"stories_hide_recent_highlights"];
}

static BOOL MGHideSuggestedStoriesEnabled(void) {
    return [MGUtils getBoolPref:@"stories_hide_suggested_accounts"];
}

static NSNumber *MGTrayItemType(id obj) {
    @try {
        NSNumber *type = [obj valueForKey:@"type"];
        return [type isKindOfClass:[NSNumber class]] ? type : nil;
    } @catch (__unused NSException *exception) {
        // "type" is resolved dynamically, so an Instagram-side rename throws
        // rather than returning nil.
        return nil;
    }
}

static BOOL MGIsTrayViewModel(id obj) {
    Class trayViewModelClass = objc_getClass("IGStoryTrayViewModel");
    return trayViewModelClass != nil && [obj isKindOfClass:trayViewModelClass];
}

static BOOL MGIsResurfacedHighlightTrayItem(id obj) {
    if (!MGIsTrayViewModel(obj))
        return NO;

    if ([MGTrayItemType(obj) isEqual:@(kMGHighlightTrayViewModelType)])
        return YES;

    @try {
        if (![obj respondsToSelector:@selector(diffIdentifier)])
            return NO;

        NSString *identifier = [[obj diffIdentifier] description];
        if ([identifier isKindOfClass:[NSString class]] &&
            [identifier hasPrefix:kMGHighlightRewindPrefix])
            return YES;
    } @catch (__unused NSException *exception) {
    }

    return NO;
}

// Suggested accounts to follow ride in the same tray when there are few real
// stories, each with a follow badge on the ring. Instagram's own tray builder
// (-[IGStoryTrayModelsListBuilder _moveSuggestedUsersBetweenUnseenAndSeenInTray:])
// picks them out by type 8, 9 or 13, so the same set is used here.
static BOOL MGIsSuggestedUserTrayItem(id obj) {
    if (!MGIsTrayViewModel(obj))
        return NO;

    NSNumber *type = MGTrayItemType(obj);
    return [type isEqual:@8] || [type isEqual:@9] || [type isEqual:@13];
}

#pragma mark - Suggested reel memory

// The story viewer carries no suggested-user marker of its own: its view models
// use a different type enum. A viewer reel is matched instead against the reel
// keys of the suggested rings the tray filter has already seen. Keys of rings
// that come back as ordinary stories (the account was followed) are dropped
// again, so a followed account is never filtered from the viewer.

static NSMutableSet<NSString *> *MGSuggestedReelKeys(void) {
    static NSMutableSet<NSString *> *keys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSMutableSet set];
    });
    return keys;
}

static void MGCollectTrayReelKeys(id obj, NSMutableSet<NSString *> *keys) {
    @try {
        id pk = [obj valueForKey:@"pk"];
        if ([pk isKindOfClass:[NSString class]] && [(NSString *)pk length] > 0)
            [keys addObject:pk];
        else if ([pk isKindOfClass:[NSNumber class]])
            [keys addObject:[pk stringValue]];
    } @catch (__unused NSException *exception) {
    }

    @try {
        if ([obj respondsToSelector:@selector(diffIdentifier)]) {
            NSString *identifier = [[obj diffIdentifier] description];
            if ([identifier isKindOfClass:[NSString class]] && identifier.length > 0)
                [keys addObject:identifier];
        }
    } @catch (__unused NSException *exception) {
    }
}

static void MGRememberSuggestedTrayItems(NSArray *objects) {
    NSMutableSet<NSString *> *suggested = [NSMutableSet set];
    NSMutableSet<NSString *> *ordinary = [NSMutableSet set];
    for (id obj in objects) {
        if (!MGIsTrayViewModel(obj))
            continue;
        MGCollectTrayReelKeys(obj, MGIsSuggestedUserTrayItem(obj) ? suggested : ordinary);
    }

    NSMutableSet<NSString *> *keys = MGSuggestedReelKeys();
    @synchronized(keys) {
        [keys minusSet:ordinary];
        [keys unionSet:suggested];
    }
}

static BOOL MGIsRememberedSuggestedReelKey(id value) {
    if (![value isKindOfClass:[NSString class]])
        return NO;

    NSMutableSet<NSString *> *keys = MGSuggestedReelKeys();
    @synchronized(keys) {
        return [keys containsObject:value];
    }
}

static BOOL MGHasRememberedSuggestedReels(void) {
    NSMutableSet<NSString *> *keys = MGSuggestedReelKeys();
    @synchronized(keys) {
        return keys.count > 0;
    }
}

#pragma mark - Tray filtering

static BOOL MGShouldDropTrayItem(id obj, BOOL hideHighlights, BOOL hideSuggested) {
    return (hideHighlights && MGIsResurfacedHighlightTrayItem(obj)) ||
           (hideSuggested && MGIsSuggestedUserTrayItem(obj));
}

// The tray rebuilds often and most rebuilds contain nothing to strip, so scan
// before allocating and hand back the original array unchanged in that case.
static id MGFilteredTrayItems(id items) {
    if (![items isKindOfClass:[NSArray class]])
        return items;

    BOOL hideHighlights = MGHideRecentHighlightsEnabled();
    BOOL hideSuggested = MGHideSuggestedStoriesEnabled();
    if (!hideHighlights && !hideSuggested)
        return items;

    NSArray *objects = (NSArray *)items;
    if (hideSuggested)
        MGRememberSuggestedTrayItems(objects);

    BOOL hasMatch = NO;
    for (id obj in objects) {
        if (MGShouldDropTrayItem(obj, hideHighlights, hideSuggested)) {
            hasMatch = YES;
            break;
        }
    }
    if (!hasMatch)
        return objects;

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:objects.count];
    for (id obj in objects) {
        if (!MGShouldDropTrayItem(obj, hideHighlights, hideSuggested))
            [filtered addObject:obj];
    }

    MGLog(@"Stories", @"[MartyGram] Removed %lu resurfaced highlights or suggested accounts from the story tray",
           (unsigned long)(objects.count - filtered.count));

    return [filtered copy];
}

%group MGHideRecentHighlightsInFeedHooks

%hook IGInFeedStoryTrayDataSource

- (id)allItemsForTrayUsingCachedValue:(BOOL)cached {
    return MGFilteredTrayItems(%orig(cached));
}

%end

%end // group MGHideRecentHighlightsInFeedHooks

%group MGHideRecentHighlightsMainHooks

// Swift class on modern Instagram, so the runtime name is the mangled _TtC form.
%hook _TtC25IGMainStoryTrayDataSource25IGMainStoryTrayDataSource

- (id)allItemsForTrayUsingCachedValue:(BOOL)cached {
    return MGFilteredTrayItems(%orig(cached));
}

%end

%end // group MGHideRecentHighlightsMainHooks

%group MGHideRecentHighlightsLegacyMainHooks

// Pre-Swift name for the same data source, still present on older Instagram.
%hook IGMainStoryTrayDataSource

- (id)allItemsForTrayUsingCachedValue:(BOOL)cached {
    return MGFilteredTrayItems(%orig(cached));
}

%end

%end // group MGHideRecentHighlightsLegacyMainHooks

%group MGHideRecentHighlightsFollowingHooks

%hook IGFollowingStoryTrayDataSource

- (id)allItemsForTrayUsingCachedValue:(BOOL)cached {
    return MGFilteredTrayItems(%orig(cached));
}

%end

%end // group MGHideRecentHighlightsFollowingHooks

#pragma mark - Story viewer

// The viewer does NOT build its reel list from the tray data source. Device
// traces show the tray handing back 67 items containing a single highlight
// while the viewer's own modelItems held 80 items with 15 highlights appended
// at the end, all present from the first setModelItems: call rather than
// appended later. Filtering the tray therefore removes the ring but leaves the
// tap-forward-past-the-last-story path completely intact, which is what
// advancePastLastItemWithNavigationAction: walks into.
//
// Resurfaced entries are matched on the reelPK prefix alone. "highlightRewind:"
// is specific to this resurfacing feature, so a highlight opened deliberately
// from a profile (a different reelPK namespace) can never match. Matching on
// type == 5 instead would be wrong: that value covers highlights generally.
static NSString *const kMGHighlightRewindReelPrefix = @"highlightRewind:";

static BOOL MGStringHasRewindPrefix(id value) {
    return [value isKindOfClass:[NSString class]] &&
           [(NSString *)value hasPrefix:kMGHighlightRewindReelPrefix];
}

static BOOL MGIsResurfacedHighlightViewModel(id model) {
    @try {
        if ([model respondsToSelector:@selector(reelPK)] &&
            MGStringHasRewindPrefix([model reelPK]))
            return YES;

        // Fallback for older Instagram, where the reel identifier may not be
        // exposed as reelPK. The diffIdentifier carries the same namespace.
        if ([model respondsToSelector:@selector(diffIdentifier)] &&
            MGStringHasRewindPrefix([[model diffIdentifier] description]))
            return YES;
    } @catch (__unused NSException *exception) {
    }

    return NO;
}

static BOOL MGIsSuggestedUserViewModel(id model) {
    @try {
        if ([model respondsToSelector:@selector(reelPK)] &&
            MGIsRememberedSuggestedReelKey([model reelPK]))
            return YES;
    } @catch (__unused NSException *exception) {
    }

    return NO;
}

static BOOL MGShouldDropViewerModel(id model, BOOL hideHighlights, BOOL hideSuggested) {
    return (hideHighlights && MGIsResurfacedHighlightViewModel(model)) ||
           (hideSuggested && MGIsSuggestedUserViewModel(model));
}

// `logging` is off for the getter: it is read constantly, and one line per read
// would bury everything else in the log.
static id MGViewerItemsWithoutHighlightsLogging(id items, BOOL logging) {
    if (![items isKindOfClass:[NSArray class]])
        return items;

    BOOL hideHighlights = MGHideRecentHighlightsEnabled();
    BOOL hideSuggested = MGHideSuggestedStoriesEnabled() && MGHasRememberedSuggestedReels();
    if (!hideHighlights && !hideSuggested)
        return items;

    NSArray *models = (NSArray *)items;

    BOOL hasMatch = NO;
    for (id model in models) {
        if (MGShouldDropViewerModel(model, hideHighlights, hideSuggested)) {
            hasMatch = YES;
            break;
        }
    }
    if (!hasMatch)
        return models;

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:models.count];
    for (id model in models) {
        if (!MGShouldDropViewerModel(model, hideHighlights, hideSuggested))
            [filtered addObject:model];
    }

    // Never hand the viewer an empty list. If every reel matched, this is a
    // session that was opened on one of them deliberately (a profile ring, for
    // example), so leave it alone rather than presenting an empty viewer.
    if (filtered.count == 0) {
        if (logging)
            MGLog(@"Stories",
                   @"[MartyGram] All reels are filtered reels, leaving viewer intact");
        return models;
    }

    if (logging)
        MGLog(@"Stories", @"[MartyGram] Removed %lu resurfaced highlights or suggested accounts from the story viewer",
               (unsigned long)(models.count - filtered.count));

    return [filtered copy];
}

static id MGViewerItemsWithoutHighlights(id items) {
    return MGViewerItemsWithoutHighlightsLogging(items, YES);
}

%group MGHideRecentHighlightsViewerHooks

%hook IGStoryViewerViewController

- (void)applyModelItems:(id)items animated:(BOOL)animated completion:(id)completion {
    %orig(MGViewerItemsWithoutHighlights(items), animated, completion);
}

%end

%end // group MGHideRecentHighlightsViewerHooks

#pragma mark - Viewer paging store

// There are two ways to leave the current person's story: tapping forward past
// the last item, and swiping horizontally to the next person. They do not read
// the same list.
//
// Tap-forward walks the view controller's own modelItems, which is what the
// accessor hooks below cover. Horizontal paging is driven by the list adapter,
// whose sections come from IGStoryAndLiveViewerDataSource -objectsForListAdapter:,
// and that data source keeps its reels in a separate IGStoryViewerDataStore.
// Filtering only the view controller therefore leaves the swipe path intact, and
// worse, leaves the two lists disagreeing: the adapter still builds a page for a
// resurfaced highlight while the reel behind it can no longer be resolved, so the
// swipe lands on a blank story from a blank author that spins forever.
//
// Filtering the store makes both sides agree. The store is a plain Objective-C
// class with the same name and shape on 442 and 410 (the maxCount variant is
// newer, so it is bound only where it exists), and every read goes through
// -modelItems, so the adapter, the section controllers and the dedupe set all see
// the same trimmed list.

%group MGHideRecentHighlightsViewerStoreHooks

%hook IGStoryViewerDataStore

- (void)replaceModelItems:(id)items {
    %orig(MGViewerItemsWithoutHighlights(items));
}

- (id)modelItems {
    return MGViewerItemsWithoutHighlightsLogging(%orig, NO);
}

%end

%end // group MGHideRecentHighlightsViewerStoreHooks

%group MGHideRecentHighlightsViewerStoreMaxCountHooks

%hook IGStoryViewerDataStore

- (void)replaceModelItems:(id)items maxCount:(long long)count {
    %orig(MGViewerItemsWithoutHighlights(items), count);
}

%end

%end // group MGHideRecentHighlightsViewerStoreMaxCountHooks

#pragma mark - Model item accessor discovery

// The selectors that read and write the viewer's reel list are not stable across
// Instagram versions: modern builds expose setModelItems: (plus
// applyModelItems:animated:completion:), while 410 has neither and uses the
// private _setModelItems: / _getModelItems pair. Rather than keep chasing
// renames, find them on the live class by shape.
//
// Both sides are filtered. Filtering only the setter is not enough: on 410 the
// list is written through the private setter and still navigates into
// highlights, which means something reads the reels back by a route that never
// passed through it. Filtering the getter as well means every reader sees the
// trimmed list no matter how it got there. Doing both is consistent rather than
// redundant - the same predicate runs on the way in and on the way out, so
// indices computed from a read match the list that was stored.

typedef void (*MGModelItemsSetter)(id, SEL, id);
typedef id (*MGModelItemsGetter)(id, SEL);

static NSMutableDictionary<NSString *, NSValue *> *MGModelItemsOriginals(void) {
    static NSMutableDictionary<NSString *, NSValue *> *originals;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        originals = [NSMutableDictionary dictionary];
    });
    return originals;
}

static void MGModelItemsSetterReplacement(id self, SEL _cmd, id items) {
    NSValue *boxed = MGModelItemsOriginals()[NSStringFromSelector(_cmd)];
    MGModelItemsSetter original = (MGModelItemsSetter)[boxed pointerValue];
    if (original == NULL)
        return;

    original(self, _cmd, MGViewerItemsWithoutHighlights(items));
}

static id MGModelItemsGetterReplacement(id self, SEL _cmd) {
    NSValue *boxed = MGModelItemsOriginals()[NSStringFromSelector(_cmd)];
    MGModelItemsGetter original = (MGModelItemsGetter)[boxed pointerValue];
    if (original == NULL)
        return nil;

    return MGViewerItemsWithoutHighlightsLogging(original(self, _cmd), NO);
}

// Does this method name refer to the viewer's reel list? Covers both the
// "ModelItems" spelling used by the setters and the bare "modelItems" getter.
static BOOL MGNameRefersToModelItems(NSString *name) {
    return [name rangeOfString:@"modelitems"
                       options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL MGIsModelItemsSetter(Method method) {
    if (!MGNameRefersToModelItems(NSStringFromSelector(method_getName(method))))
        return NO;

    // self, _cmd, and exactly one argument.
    if (method_getNumberOfArguments(method) != 3)
        return NO;

    char *returnType = method_copyReturnType(method);
    BOOL returnsVoid = returnType != NULL && strcmp(returnType, @encode(void)) == 0;
    free(returnType);
    if (!returnsVoid)
        return NO;

    char *argumentType = method_copyArgumentType(method, 2);
    BOOL takesObject = argumentType != NULL && strcmp(argumentType, @encode(id)) == 0;
    free(argumentType);

    return takesObject;
}

static BOOL MGIsModelItemsGetter(Method method) {
    if (!MGNameRefersToModelItems(NSStringFromSelector(method_getName(method))))
        return NO;

    // self and _cmd only.
    if (method_getNumberOfArguments(method) != 2)
        return NO;

    char *returnType = method_copyReturnType(method);
    BOOL returnsObject = returnType != NULL && strcmp(returnType, @encode(id)) == 0;
    free(returnType);

    return returnsObject;
}

static void MGInstallModelItemsAccessorHooks(Class viewerClass) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(viewerClass, &count);
    if (methods == NULL)
        return;

    NSUInteger hooked = 0;
    for (unsigned int i = 0; i < count; i++) {
        BOOL isSetter = MGIsModelItemsSetter(methods[i]);
        BOOL isGetter = !isSetter && MGIsModelItemsGetter(methods[i]);
        if (!isSetter && !isGetter)
            continue;

        SEL selector = method_getName(methods[i]);
        NSString *name = NSStringFromSelector(selector);

        IMP replacement = isSetter ? (IMP)MGModelItemsSetterReplacement
                                   : (IMP)MGModelItemsGetterReplacement;
        IMP original = NULL;
        MSHookMessageEx(viewerClass, selector, replacement, &original);

        if (original == NULL) {
            // Log the miss rather than skipping silently: a candidate that
            // matched but failed to bind is exactly the kind of gap that looks
            // like "the fix does nothing" on device.
            MGLog(@"Stories", @"[MartyGram] Failed to hook story viewer -%@", name);
            continue;
        }

        MGModelItemsOriginals()[name] = [NSValue valueWithPointer:original];
        hooked++;
        MGLog(@"Stories", @"[MartyGram] Hooked story viewer list %@ -%@",
               isSetter ? @"setter" : @"getter", name);
    }
    free(methods);

    if (hooked == 0)
        MGLog(@"Stories", @"[MartyGram] Found no story viewer list accessor to hook");
}

void MGInstallHideRecentHighlightsHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BOOL installedAny = NO;

        // Swift class from 448, where only the mangled name is guaranteed.
        Class inFeedDataSource = objc_getClass("IGInFeedStoryTrayDataSource") ?: objc_getClass("_TtC27IGInFeedStoryTrayDataSource27IGInFeedStoryTrayDataSource");
        if (inFeedDataSource != nil) {
            %init(MGHideRecentHighlightsInFeedHooks, IGInFeedStoryTrayDataSource = inFeedDataSource);
            installedAny = YES;
        }
        if (objc_getClass("_TtC25IGMainStoryTrayDataSource25IGMainStoryTrayDataSource") != nil) {
            %init(MGHideRecentHighlightsMainHooks);
            installedAny = YES;
        }
        if (objc_getClass("IGMainStoryTrayDataSource") != nil) {
            %init(MGHideRecentHighlightsLegacyMainHooks);
            installedAny = YES;
        }
        // Swift from 454, where only the mangled name is guaranteed.
        Class followingDataSource = objc_getClass("IGFollowingStoryTrayDataSource") ?: objc_getClass("_TtC30IGFollowingStoryTrayDataSource30IGFollowingStoryTrayDataSource");
        if (followingDataSource != nil) {
            %init(MGHideRecentHighlightsFollowingHooks, IGFollowingStoryTrayDataSource = followingDataSource);
            installedAny = YES;
        }

        if (!installedAny)
            MGLog(@"Stories", @"[MartyGram] No story tray data source found, skipping tray hooks");

        // The paging store is what stops the swipe to the next person.
        Class storeClass = objc_getClass("IGStoryViewerDataStore");
        if (storeClass != nil) {
            %init(MGHideRecentHighlightsViewerStoreHooks);

            if (class_getInstanceMethod(storeClass,
                                        @selector(replaceModelItems:maxCount:)) != NULL)
                %init(MGHideRecentHighlightsViewerStoreMaxCountHooks);
        } else {
            MGLog(@"Stories", @"[MartyGram] No story viewer data store found, skipping swipe hooks");
        }

        // The viewer hooks are the ones that stop the tap-forward.
        Class viewerClass = objc_getClass("IGStoryViewerViewController");
        if (viewerClass != nil) {
            MGInstallModelItemsAccessorHooks(viewerClass);

            // applyModelItems:animated:completion: has a different shape, so it
            // is bound by name and only where it exists.
            if (class_getInstanceMethod(
                    viewerClass, @selector(applyModelItems:animated:completion:)) != NULL)
                %init(MGHideRecentHighlightsViewerHooks);
        }
    });
}
