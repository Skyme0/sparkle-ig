#import "MGStrings.h"
#import "MGStoryContext.h"

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Networking/MGInstagramAPI.h"
#import "../../Shared/UI/MGMediaChrome.h"
#import "../../Shared/UI/MGUserListViewController.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../Privacy/MGProtectedAccounts.h"
#import "../Messages/MGDirectUserResolver.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"

static __weak UIView *MGStoryActiveOverlayView;
static NSString *const kMGStoryManualSeenUserNamesKey = @"stories_manual_seen_user_names";

@implementation MGStoryContext
- (instancetype)init {
    if ((self = [super init])) {
        _currentIndex = 0;
    }
    return self;
}
@end

void MGStorySetActiveOverlay(UIView *overlayView) {
    MGStoryActiveOverlayView = overlayView;
}

UIView *MGStoryActiveOverlay(void) {
    return MGStoryActiveOverlayView;
}

static id MGStoryFirstObjectForSelectors(id target, NSArray<NSString *> *selectors) {
    for (NSString *selectorName in selectors) {
        id value = MGObjectForSelector(target, selectorName);
        if (!value)
            value = MGKVCObject(target, selectorName);
        if (value)
            return value;
    }
    return nil;
}

static NSString *MGStoryMediaID(id media);
static NSString *MGStoryFullNameFromMediaObject(id media);

static UIViewController *MGStoryViewerControllerFromController(UIViewController *controller, Class viewerClass) {
    for (UIViewController *walker = controller; walker; walker = walker.parentViewController) {
        if (!viewerClass || [walker isKindOfClass:viewerClass])
            return walker;
    }
    for (UIViewController *walker = controller.presentingViewController; walker; walker = walker.presentingViewController) {
        if (!viewerClass || [walker isKindOfClass:viewerClass])
            return walker;
    }
    return nil;
}

static UIViewController *MGStoryViewerControllerFromOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    Class viewerClass = NSClassFromString(@"IGStoryViewerViewController");
    for (UIResponder *responder = overlayView; responder; responder = responder.nextResponder) {
        if (viewerClass && [responder isKindOfClass:viewerClass])
            return (UIViewController *)responder;
    }

    id ancestor = MGObjectForSelector(overlayView, @"_viewControllerForAncestor");
    UIViewController *viewer = [ancestor isKindOfClass:[UIViewController class]]
                                   ? MGStoryViewerControllerFromController(ancestor, viewerClass)
                                   : nil;
    if (viewer)
        return viewer;

    UIViewController *nearest = [MGUtils nearestViewControllerForView:overlayView];
    viewer = MGStoryViewerControllerFromController(nearest, viewerClass);
    return viewer ?: nearest;
}

static id MGStorySectionControllerFromOverlay(UIView *overlayView, UIViewController *viewerController) {
    id sectionController = MGStoryFirstObjectForSelectors(viewerController, @[ @"currentlyDisplayedSectionController", @"currentSectionController" ]);
    if (!sectionController)
        sectionController = [MGUtils getIvarForObj:viewerController name:"_currentSectionController"];
    if (sectionController)
        return sectionController;

    if (!overlayView)
        return nil;
    NSArray<NSString *> *delegateSelectors = @[ @"mediaOverlayDelegate", @"retryDelegate", @"tappableOverlayDelegate", @"buttonDelegate" ];
    Class sectionControllerClass = NSClassFromString(@"IGStoryFullscreenSectionController");
    for (NSString *selectorName in delegateSelectors) {
        id delegate = MGObjectForSelector(overlayView, selectorName);
        if (!delegate)
            delegate = MGKVCObject(overlayView, selectorName);
        if (!delegate)
            continue;
        if (!sectionControllerClass || [delegate isKindOfClass:sectionControllerClass])
            return delegate;
    }
    return nil;
}

static id MGStoryMediaFromAnyObject(id object) {
    if (!object)
        return nil;
    id candidate = MGStoryFirstObjectForSelectors(object, @[ @"media", @"mediaItem", @"storyItem", @"item", @"model" ]);
    return candidate ?: object;
}

static NSArray *MGStoryItemsFromCandidate(id candidate) {
    if (!candidate)
        return nil;
    for (NSString *selectorName in @[ @"items", @"storyItems", @"reelItems", @"mediaItems", @"allItems" ]) {
        NSArray *items = MGArrayFromCollection(MGStoryFirstObjectForSelectors(candidate, @[ selectorName ]));
        if (items.count > 0)
            return items;
    }
    SEL cachedSelector = NSSelectorFromString(@"allItemsForTrayUsingCachedValue:");
    if ([candidate respondsToSelector:cachedSelector]) {
        @try {
            NSArray *items = MGArrayFromCollection(((id (*)(id, SEL, BOOL))objc_msgSend)(candidate, cachedSelector, YES));
            if (items.count > 0)
                return items;
        } @catch (__unused NSException *exception) {
        }
    }
    // Dynamic ivar fallback scanning
    for (Class cls = [candidate class]; cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        unsigned int ivarCount = 0;
        Ivar *ivars = class_copyIvarList(cls, &ivarCount);
        for (unsigned int i = 0; i < ivarCount; i++) {
            const char *typeEncoding = ivar_getTypeEncoding(ivars[i]);
            if (typeEncoding && typeEncoding[0] == '@') {
                const char *name = ivar_getName(ivars[i]);
                id value = [MGUtils getIvarForObj:candidate name:name];
                if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSSet class]]) {
                    NSArray *arr = MGArrayFromCollection(value);
                    if (arr.count > 1) {
                        free(ivars);
                        return arr;
                    }
                }
            }
        }
        free(ivars);
    }
    return nil;
}

// `currentIndex` is only ever used to index `allMedia`, so locating the displayed item in
// that array beats asking IG for a number: IG's `currentIndex` & friends count the
// viewer's own item list, while `allMedia` is filtered to the current user below, so a
// single foreign item ahead of the displayed one shifts IG's number out of range. Which of
// those four selectors answers at all also varies with the story type, which is what made
// the mismatch look random rather than systematic. The reported index stays as the
// fallback for when the displayed media isn't in the list.
static NSInteger MGStoryCurrentIndexFromControllerOrSection(id sectionController, UIViewController *controller, id currentMedia, NSArray *allMedia) {
    if (currentMedia && allMedia.count > 0) {
        NSUInteger idx = [allMedia indexOfObjectIdenticalTo:currentMedia];
        if (idx != NSNotFound)
            return (NSInteger)idx;
        NSString *currentID = MGStoryMediaID(currentMedia);
        if (currentID.length > 0) {
            for (NSUInteger i = 0; i < allMedia.count; i++) {
                NSString *candidateID = MGStoryMediaID(allMedia[i]);
                if ([candidateID isEqualToString:currentID])
                    return (NSInteger)i;
            }
        }
    }
    for (id target in @[ sectionController ?: (id)NSNull.null, controller ?: (id)NSNull.null ]) {
        if (target == (id)NSNull.null)
            continue;
        for (NSString *selectorName in @[ @"currentIndex", @"currentItemIndex", @"itemIndex", @"currentPage" ]) {
            NSNumber *number = [MGUtils numericValueForObj:target selectorName:selectorName];
            if (number && number.integerValue >= 0)
                return number.integerValue;
            id value = MGKVCObject(target, selectorName);
            if ([value respondsToSelector:@selector(integerValue)] && [value integerValue] >= 0)
                return [value integerValue];
        }
    }
    return 0;
}

static NSString *MGStoryMediaID(id media) {
    for (NSString *selectorName in @[ @"pk", @"id", @"mediaID", @"mediaId", @"mediaIdentifier" ]) {
        NSString *identifier = MGStringFromValue(MGObjectForSelector(media, selectorName));
        if (identifier.length == 0)
            identifier = MGStringFromValue(MGKVCObject(media, selectorName));
        if (identifier.length > 0)
            return [identifier componentsSeparatedByString:@"_"].firstObject ?: identifier;
    }
    return nil;
}

static NSURL *MGStoryURLForMedia(id media) {
    NSString *username = MGUsernameFromMediaObject(media);
    NSString *identifier = MGStoryMediaID(media);
    if (username.length == 0 || identifier.length == 0)
        return nil;
    NSString *encodedUsername = [username stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSString *encodedIdentifier = [identifier stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    if (encodedUsername.length == 0 || encodedIdentifier.length == 0)
        return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/stories/%@/%@/", encodedUsername, encodedIdentifier]];
}

// Cache the last fully-built context on the overlay, keyed by the resolved
// media object. `IGStoryFullscreenOverlayView -layoutSubviews` fires many
// times per displayed item (and repeatedly during user-to-user transitions),
// but the cheap responder/selector probes below resolve the same `media`
// pointer each time. The expensive part — the O(items) allMedia loop plus
// username/full-name/URL resolution — only needs to run once per item, so we
// memoize it and reuse it while the displayed media is unchanged.
// MGStoryContext.overlayView is weak, so retaining the context as an
// associated object on the overlay does not create a retain cycle.
static const void *kMGStoryContextCacheKey = &kMGStoryContextCacheKey;

MGStoryContext *MGStoryContextFromOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;
    MGStoryContext *context = [[MGStoryContext alloc] init];
    context.overlayView = overlayView;
    context.viewerController = MGStoryViewerControllerFromOverlay(overlayView);
    context.sectionController = MGStorySectionControllerFromOverlay(overlayView, context.viewerController);

    SEL markSelector = NSSelectorFromString(@"fullscreenSectionController:didMarkItemAsSeen:");
    id sectionDelegate = MGObjectForSelector(context.sectionController, @"delegate");
    if ([sectionDelegate respondsToSelector:markSelector]) {
        context.markSeenTarget = sectionDelegate;
    } else if ([context.viewerController respondsToSelector:markSelector]) {
        context.markSeenTarget = context.viewerController;
    } else {
        id ancestor = MGObjectForSelector(overlayView, @"_viewControllerForAncestor");
        if ([ancestor respondsToSelector:markSelector])
            context.markSeenTarget = ancestor;
    }

    if (!context.sectionController && context.markSeenTarget) {
        context.sectionController = MGStoryFirstObjectForSelectors(context.markSeenTarget, @[ @"currentlyDisplayedSectionController", @"currentSectionController" ]) ?: [MGUtils getIvarForObj:context.markSeenTarget name:"_currentSectionController"];
    }

    id media = MGStoryFirstObjectForSelectors(context.sectionController, @[ @"currentStoryItem", @"currentItem", @"item" ]);
    if (!media)
        media = MGStoryFirstObjectForSelectors(context.viewerController, @[ @"currentStoryItem", @"currentItem", @"item" ]);
    id currentViewModel = MGStoryFirstObjectForSelectors(context.viewerController, @[ @"currentViewModel" ]);
    if (!media && currentViewModel) {
        SEL currentItemSelector = NSSelectorFromString(@"currentStoryItemForViewModel:");
        if ([context.viewerController respondsToSelector:currentItemSelector]) {
            @try {
                media = ((id (*)(id, SEL, id))objc_msgSend)(context.viewerController, currentItemSelector, currentViewModel);
            } @catch (__unused NSException *exception) {
            }
        }
    }
    if (!media) {
        id itemContext = MGStoryFirstObjectForSelectors(overlayView, @[ @"currentStoryItemContext", @"_currentStoryItemContext" ]);
        media = MGStoryFirstObjectForSelectors(itemContext, @[ @"storyItem", @"item", @"media" ]);
    }
    if (!media)
        media = MGStoryFirstObjectForSelectors(overlayView, @[ @"currentStoryItem", @"currentItem", @"item" ]);
    if (!media)
        media = MGStoryFirstObjectForSelectors(context.markSeenTarget, @[ @"currentStoryItem", @"currentItem", @"item" ]);
    context.media = MGStoryMediaFromAnyObject(media);

    if (!context.media) {
        objc_setAssociatedObject(overlayView, kMGStoryContextCacheKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }

    // Fast path: same media as last build → reuse the expensive fields and skip
    // the allMedia item loop and username/full-name/URL resolution entirely.
    MGStoryContext *cached = objc_getAssociatedObject(overlayView, kMGStoryContextCacheKey);
    if (cached && cached.media == context.media) {
        context.allMedia = cached.allMedia;
        context.currentIndex = cached.currentIndex;
        context.username = cached.username;
        context.fullName = cached.fullName;
        context.storyURL = cached.storyURL;
        return context;
    }

    NSMutableArray *resolved = [NSMutableArray array];
    NSString *currentUserPK = MGStoryUserPKFromMediaObject(context.media);
    for (id candidate in @[ context.sectionController ?: (id)NSNull.null, currentViewModel ?: (id)NSNull.null, context.viewerController ?: (id)NSNull.null ]) {
        if (candidate == (id)NSNull.null)
            continue;
        NSArray *items = MGStoryItemsFromCandidate(candidate);
        if (items.count == 0)
            continue;
        for (id item in items) {
            id itemMedia = MGStoryMediaFromAnyObject(item);
            if (itemMedia) {
                if (currentUserPK) {
                    NSString *itemUserPK = MGStoryUserPKFromMediaObject(itemMedia);
                    if ([itemUserPK isEqualToString:currentUserPK]) {
                        [resolved addObject:itemMedia];
                    }
                } else {
                    [resolved addObject:itemMedia];
                }
            }
        }
        if (resolved.count > 0)
            break;
    }
    context.allMedia = resolved.count > 0 ? resolved.copy : (context.media ? @[ context.media ] : @[]);
    context.currentIndex = MGStoryCurrentIndexFromControllerOrSection(context.sectionController, context.viewerController, context.media, context.allMedia);
    context.username = MGUsernameFromMediaObject(context.media);
    context.fullName = MGStoryFullNameFromMediaObject(context.media);
    context.storyURL = MGStoryURLForMedia(context.media);
    objc_setAssociatedObject(overlayView, kMGStoryContextCacheKey, context, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return context;
}

MGStoryContext *MGStoryContextFromView(UIView *view) {
    for (UIView *walker = view; walker; walker = walker.superview) {
        if ([NSStringFromClass(walker.class) containsString:@"IGStoryFullscreenOverlayView"]) {
            return MGStoryContextFromOverlay(walker);
        }
    }
    return MGStoryContextFromOverlay(MGStoryActiveOverlay());
}

MGStoryContext *MGStoryContextFromMedia(id media) {
    if (!media)
        return nil;
    MGStoryContext *context = [[MGStoryContext alloc] init];
    context.media = media;
    context.username = MGUsernameFromMediaObject(media);
    context.fullName = MGStoryFullNameFromMediaObject(media);
    context.storyURL = MGStoryURLForMedia(media);
    return context;
}

BOOL MGStoryMarkContextAsSeen(MGStoryContext *context) {
    SEL markSelector = NSSelectorFromString(@"fullscreenSectionController:didMarkItemAsSeen:");
    if (!context.markSeenTarget || !context.sectionController || !context.media || ![context.markSeenTarget respondsToSelector:markSelector]) {
        MGLog(@"Stories",
               @"[MartyGram StorySeen] Unable to mark seen viewer=%@ section=%@ target=%@ media=%@ targetResponds=%d",
               context.viewerController ? NSStringFromClass(context.viewerController.class) : @"nil",
               context.sectionController ? NSStringFromClass([context.sectionController class]) : @"nil",
               context.markSeenTarget ? NSStringFromClass([context.markSeenTarget class]) : @"nil",
               context.media ? NSStringFromClass([context.media class]) : @"nil",
               context.markSeenTarget ? [context.markSeenTarget respondsToSelector:markSelector] : NO);
        return NO;
    }
    MGForcedStorySeenMediaPK = [MGStoryMediaIdentifier(context.media) copy];
    MGForceMarkStoryAsSeen = YES;
    @try {
        ((void (*)(id, SEL, id, id))objc_msgSend)(context.markSeenTarget, markSelector, context.sectionController, context.media);
    } @finally {
        MGForceMarkStoryAsSeen = NO;
        MGForcedStorySeenMediaPK = nil;
    }
    return YES;
}

void MGStoryAdvanceContextIfNeeded(MGStoryContext *context, NSString *advancePrefKey) {
    if (!context || advancePrefKey.length == 0 || ![MGUtils getBoolPref:advancePrefKey])
        return;
    id sectionController = context.sectionController;
    if (!sectionController)
        return;
    MGForceStoryAutoAdvance = YES;
    SEL advanceSelector = NSSelectorFromString(@"advanceToNextItemWithNavigationAction:");
    if ([sectionController respondsToSelector:advanceSelector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(sectionController, advanceSelector, 1);
    } else {
        SEL endSelector = NSSelectorFromString(@"storyPlayerMediaViewDidPlayToEnd:");
        if ([sectionController respondsToSelector:endSelector]) {
            id mediaView = [MGUtils getIvarForObj:sectionController name:"_mediaView"] ?: [MGUtils getIvarForObj:context.overlayView name:"_mediaView"];
            ((void (*)(id, SEL, id))objc_msgSend)(sectionController, endSelector, mediaView);
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        MGForceStoryAutoAdvance = NO;
    });
}

NSString *MGStoryUsernameForContext(MGStoryContext *context) {
    return context.username ?: MGUsernameFromMediaObject(context.media);
}

NSString *MGStoryFullNameForContext(MGStoryContext *context) {
    return context.fullName ?: MGStoryFullNameFromMediaObject(context.media);
}

NSURL *MGStoryURLForContext(MGStoryContext *context) {
    return context.storyURL ?: MGStoryURLForMedia(context.media);
}

NSString *MGStoryMediaIdentifierForContext(MGStoryContext *context) {
    return MGStoryMediaID(context.media);
}

static NSString *MGStoryManualSeenListKey(BOOL manualSeenEnabled) {
    // Separate lists per mode: ON → Excluded (users using default seen),
    // OFF → Included (users requiring manual seen).
    return manualSeenEnabled ? @"stories_manual_seen_excluded" : @"stories_manual_seen_included";
}

static NSString *MGStoryNormalizeUsername(NSString *username);

static NSString *MGStoryCleanDisplayName(NSString *name, NSString *username) {
    NSString *cleanName = [MGStringFromValue(name) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *cleanUsername = MGStoryNormalizeUsername(username);
    if (cleanName.length == 0)
        return nil;
    if ([MGStoryNormalizeUsername(cleanName) isEqualToString:cleanUsername])
        return nil;
    if ([[cleanName stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"@"]] caseInsensitiveCompare:cleanUsername] == NSOrderedSame)
        return nil;
    return cleanName;
}

static NSDictionary<NSString *, NSString *> *MGStoryManualSeenUserNameCache(void) {
    id storedValue = MGPreferenceObjectForKey(kMGStoryManualSeenUserNamesKey);
    NSDictionary *stored = [storedValue isKindOfClass:[NSDictionary class]] ? storedValue : nil;
    return [stored isKindOfClass:[NSDictionary class]] ? stored : @{};
}

static NSString *MGStoryCachedManualSeenUserName(NSString *username) {
    NSString *normalized = MGStoryNormalizeUsername(username);
    if (normalized.length == 0)
        return nil;
    return MGStoryCleanDisplayName(MGStoryManualSeenUserNameCache()[normalized], normalized);
}

static void MGStoryRememberManualSeenUserName(NSString *username, NSString *fullName) {
    NSString *normalized = MGStoryNormalizeUsername(username);
    NSString *cleanName = MGStoryCleanDisplayName(fullName, normalized);
    if (normalized.length == 0 || cleanName.length == 0)
        return;

    NSMutableDictionary *names = [MGStoryManualSeenUserNameCache() mutableCopy];
    names[normalized] = cleanName;
    MGPreferenceSetObject(names.copy, kMGStoryManualSeenUserNamesKey);
}

static void MGStoryResolveAndRememberManualSeenUserName(NSString *username, void (^completion)(void)) {
    NSString *normalized = MGStoryNormalizeUsername(username);
    if (normalized.length == 0) {
        if (completion)
            completion();
        return;
    }
    if (MGStoryCachedManualSeenUserName(normalized).length > 0) {
        if (completion)
            completion();
        return;
    }

    NSString *encodedUsername = [normalized stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    if (encodedUsername.length == 0) {
        if (completion)
            completion();
        return;
    }

    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"users/web_profile_info/?username=%@", encodedUsername]
                                      body:nil
                                completion:^(NSDictionary *response, NSError *error) {
                                    NSDictionary *user = response[@"data"][@"user"];
                                    if (![user isKindOfClass:[NSDictionary class]])
                                        user = response[@"user"];
                                    if ([user isKindOfClass:[NSDictionary class]] && !error) {
                                        NSString *resolvedUsername = MGStringFromValue(user[@"username"]) ?: normalized;
                                        NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]);
                                        MGStoryRememberManualSeenUserName(resolvedUsername, fullName);
                                    } else {
                                        MGLog(@"Stories", @"[MartyGram StorySeen] User display-name lookup failed username=%@ error=%@", normalized, error);
                                    }
                                    if (completion)
                                        completion();
                                }];
}

static NSString *MGStoryFullNameFromUserObject(id user) {
    if (!user)
        return nil;
    for (NSString *selectorName in @[ @"fullName", @"full_name", @"displayName", @"name" ]) {
        NSString *name = MGStringFromValue(MGStoryFirstObjectForSelectors(user, @[ selectorName ]));
        if (name.length > 0)
            return name;
    }
    return nil;
}

static NSString *MGStoryFullNameFromMediaObject(id media) {
    if (!media)
        return nil;

    NSString *name = MGStoryFullNameFromUserObject(media);
    if (name.length > 0)
        return name;

    for (NSString *userSelector in @[ @"user", @"owner", @"author", @"sender", @"fromUser", @"userObject" ]) {
        id user = MGStoryFirstObjectForSelectors(media, @[ userSelector ]);
        name = MGStoryFullNameFromUserObject(user);
        if (name.length > 0)
            return name;
    }

    for (NSString *nestedSelector in @[ @"media", @"item", @"storyItem", @"reelShare", @"currentStoryItem", @"currentItem" ]) {
        id nested = MGStoryFirstObjectForSelectors(media, @[ nestedSelector ]);
        if (!nested || nested == media)
            continue;
        name = MGStoryFullNameFromMediaObject(nested);
        if (name.length > 0)
            return name;
    }

    return nil;
}

static id MGStoryUserFromMediaObject(id media) {
    if (!media)
        return nil;
    Class userClass = NSClassFromString(@"IGUser");
    if (userClass && [media isKindOfClass:userClass]) {
        return media;
    }
    for (NSString *userSelector in @[ @"user", @"owner", @"author", @"sender", @"fromUser", @"userObject" ]) {
        id user = MGStoryFirstObjectForSelectors(media, @[ userSelector ]);
        if (user)
            return user;
    }
    for (NSString *nestedSelector in @[ @"media", @"item", @"storyItem", @"reelShare", @"currentStoryItem", @"currentItem" ]) {
        id nested = MGStoryFirstObjectForSelectors(media, @[ nestedSelector ]);
        if (!nested || nested == media)
            continue;
        id user = MGStoryUserFromMediaObject(nested);
        if (user)
            return user;
    }
    return nil;
}

NSString *MGStoryUserPKFromMediaObject(id media) {
    id user = MGStoryUserFromMediaObject(media);
    return user ? [MGUtils pkFromIGUser:user] : nil;
}

static NSString *MGStoryNormalizeUsername(NSString *username) {
    NSString *trimmed = [[username ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if ([trimmed hasPrefix:@"@"])
        trimmed = [trimmed substringFromIndex:1];
    return trimmed;
}

static NSArray<NSDictionary *> *MGStoryManualSeenUserListFromRawValue(id rawStored) {
    if (![rawStored isKindOfClass:[NSArray class]])
        return @[];

    NSMutableArray<NSDictionary *> *users = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPks = [NSMutableSet set];

    for (id value in (NSArray *)rawStored) {
        if ([value isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)value;
            NSString *pk = MGStringFromValue(dict[@"pk"]);
            NSString *username = MGStoryNormalizeUsername(dict[@"username"]);

            if (pk.length > 0) {
                if ([seenPks containsObject:pk])
                    continue;
                [seenPks addObject:pk];
            } else {
                continue;
            }

            NSMutableDictionary *entry = [dict mutableCopy];
            if (username.length > 0)
                entry[@"username"] = username;
            if (!entry[@"fullName"])
                entry[@"fullName"] = @"";
            [users addObject:entry.copy];
        }
    }
    return users.copy;
}

NSArray *MGStoryManualSeenUserList(BOOL manualSeenEnabled) {
    NSString *key = MGStoryManualSeenListKey(manualSeenEnabled);
    id rawStored = MGPreferenceObjectForKey(key);
    return MGStoryManualSeenUserListFromRawValue(rawStored);
}

void MGStorySetManualSeenUserList(NSArray *users, BOOL manualSeenEnabled) {
    (void)manualSeenEnabled;
    NSArray *normalized = MGStoryManualSeenUserListFromRawValue(users);
    MGPreferenceSetObject(normalized, MGStoryManualSeenListKey(manualSeenEnabled));
}

BOOL MGStoryManualSeenListContainsUser(NSString *pk, BOOL manualSeenEnabled) {
    if (pk.length == 0)
        return NO;
    NSArray<NSDictionary *> *users = MGStoryManualSeenUserList(manualSeenEnabled);
    for (NSDictionary *user in users) {
        NSString *userPk = user[@"pk"];
        if (userPk.length > 0 && [pk isEqualToString:userPk]) {
            return YES;
        }
    }
    return NO;
}

BOOL MGStoryManualSeenAppliesToContext(MGStoryContext *context) {
    NSString *pk = MGStoryUserPKFromMediaObject(context.media);
    MGRegisterProtectedAccountIdentity(pk, MGStoryUsernameForContext(context));
    // A protected account's story always gets marked seen normally — never
    // silently viewed.
    if (MGIsProtectedPK(pk))
        return NO;

    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
    BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
    return manualSeenEnabled ? !listed : listed;
}

static void MGStoryEnrichManualSeenUserEntryIfNeeded(NSDictionary *entry, BOOL manualSeenEnabled) {
    NSString *pk = MGStringFromValue(entry[@"pk"]);
    NSString *username = MGStringFromValue(entry[@"username"]);
    NSString *profilePicUrl = MGStringFromValue(entry[@"profilePicUrl"]);
    if (pk.length == 0 || username.length == 0)
        return;
    if (profilePicUrl.length > 0)
        return; // already fully enriched!

    NSString *encodedUsername = [username stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    if (encodedUsername.length == 0)
        return;

    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"users/web_profile_info/?username=%@", encodedUsername]
                                      body:nil
                                completion:^(NSDictionary *response, NSError *error) {
                                    NSDictionary *resolvedUser = response[@"data"][@"user"];
                                    if (![resolvedUser isKindOfClass:[NSDictionary class]])
                                        resolvedUser = response[@"user"];
                                    if (![resolvedUser isKindOfClass:[NSDictionary class]] || error) {
                                        return;
                                    }

                                    NSString *resolvedUsername = MGStringFromValue(resolvedUser[@"username"]) ?: username;
                                    NSString *fullName = MGStoryCleanDisplayName(MGStringFromValue(resolvedUser[@"full_name"] ?: resolvedUser[@"fullName"]), resolvedUsername) ?: MGStringFromValue(entry[@"fullName"]) ?
                                                                                                                                                                                                                           : @"";
                                    NSString *profilePic = MGStringFromValue(resolvedUser[@"profile_pic_url"] ?: resolvedUser[@"profile_pic_url_hd"]);
                                    if (profilePic.length == 0)
                                        return;

                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        NSArray *users = MGStoryManualSeenUserList(manualSeenEnabled);
                                        NSMutableArray *newUsers = [users mutableCopy];
                                        for (NSUInteger i = 0; i < newUsers.count; i++) {
                                            NSDictionary *u = newUsers[i];
                                            if ([u[@"pk"] isEqualToString:pk]) {
                                                NSMutableDictionary *mutU = [u mutableCopy];
                                                mutU[@"username"] = resolvedUsername;
                                                mutU[@"fullName"] = fullName;
                                                mutU[@"profilePicUrl"] = profilePic;
                                                newUsers[i] = mutU.copy;
                                                break;
                                            }
                                        }
                                        MGStorySetManualSeenUserList(newUsers.copy, manualSeenEnabled);
                                    });
                                }];
}

void MGStoryToggleUserForCurrentManualSeenMode(NSString *pk, NSString *username, NSString *fullName, NSString *profilePicUrl) {
    if (pk.length == 0)
        return;
    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
    NSString *normalized = MGStoryNormalizeUsername(username);

    NSArray<NSDictionary *> *users = MGStoryManualSeenUserList(manualSeenEnabled);
    NSMutableArray<NSDictionary *> *newUsers = [users mutableCopy];

    NSInteger existingIndex = -1;
    for (NSInteger idx = 0; idx < (NSInteger)newUsers.count; idx++) {
        NSDictionary *user = newUsers[idx];
        NSString *userPk = user[@"pk"];
        if (userPk.length > 0 && [pk isEqualToString:userPk]) {
            existingIndex = idx;
            break;
        }
    }

    if (existingIndex >= 0) {
        [newUsers removeObjectAtIndex:existingIndex];
    } else {
        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        entry[@"pk"] = pk;
        if (username.length > 0)
            entry[@"username"] = normalized;
        entry[@"fullName"] = fullName ?: @"";
        if (profilePicUrl.length > 0)
            entry[@"profilePicUrl"] = profilePicUrl;
        entry[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);
        [newUsers addObject:entry.copy];
        [newUsers sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSString *aName = a[@"username"] ?: @"";
            NSString *bName = b[@"username"] ?: @"";
            return [aName localizedCaseInsensitiveCompare:bName];
        }];
        MGStoryEnrichManualSeenUserEntryIfNeeded(entry.copy, manualSeenEnabled);
    }
    MGStorySetManualSeenUserList(newUsers.copy, manualSeenEnabled);
}

NSString *MGStoryManualSeenListTitle(BOOL manualSeenEnabled) {
    return manualSeenEnabled ? MGL(@"STORIES_STORY_CONTEXT_EXCLUDED_USERS_TEXT") : MGL(@"STORIES_STORY_CONTEXT_INCLUDED_USERS_TEXT");
}

static NSString *MGStoryManualSeenListModeTitle(BOOL manualSeenEnabled) {
    return manualSeenEnabled ? @"Excluded" : @"Included";
}

static NSString *MGStoryManualSeenListHelpText(BOOL manualSeenEnabled) {
    return manualSeenEnabled
               ? MGL(@"STORIES_STORY_CONTEXT_MANUALLY_MARK_SEEN_ENABLED_USERS_LIST_USE_INSTAGRAM_S_TEXT")
               : MGL(@"STORIES_STORY_CONTEXT_MANUALLY_MARK_SEEN_DISABLED_ONLY_USERS_LIST_REQUIRE_EYE_TEXT");
}

#pragma mark - Manual-seen users list

@interface MGStoryManualSeenUsersViewController : MGUserListViewController
@property (nonatomic, assign) BOOL manualSeenEnabled;
@end

@implementation MGStoryManualSeenUsersViewController

- (instancetype)init {
    if ((self = [super init])) {
        _manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
        self.title = MGStoryManualSeenListTitle(_manualSeenEnabled);
        self.showsAddButton = YES;
        self.infoText = MGStoryManualSeenListHelpText(_manualSeenEnabled);
        self.emptyTitle = MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_NO_USERS_YET_TEXT");
        self.emptySubtitle = _manualSeenEnabled
                                 ? MGL(@"STORIES_STORY_CONTEXT_ADD_USERS_WHOSE_STORIES_SHOULD_KEEP_INSTAGRAM_S_NORMAL_TEXT")
                                 : MGL(@"STORIES_STORY_CONTEXT_ADD_USERS_WHOSE_STORIES_REQUIRE_EYE_BUTTON_MARK_SEEN_TEXT");
    }
    return self;
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSArray<NSDictionary *> *users = MGStoryManualSeenUserList(self.manualSeenEnabled);
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in users) {
        NSString *username = entry[@"username"];
        NSString *fullName = entry[@"fullName"];
        if (fullName.length == 0)
            fullName = MGStoryCachedManualSeenUserName(username);

        NSString *pk = [entry[@"pk"] isKindOfClass:[NSString class]] ? entry[@"pk"] : nil;
        NSString *profilePicUrl = entry[@"profilePicUrl"];
        if (profilePicUrl.length == 0 && pk.length)
            profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);

        MGUserListItem *item = [MGUserListItem new];
        item.pk = pk;
        item.title = username.length ? [@"@" stringByAppendingString:username] : MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
        item.subtitle = fullName.length ? fullName : nil;
        item.avatarURLString = profilePicUrl;
        item.representedObject = entry;
        [items addObject:item];
    }
    return items;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    self.title = [NSString stringWithFormat:@"%lu %@", (unsigned long)count, MGStoryManualSeenListModeTitle(self.manualSeenEnabled)];
}

- (void)didDeleteItem:(MGUserListItem *)item {
    NSDictionary *entry = item.representedObject;
    NSString *pk = [entry[@"pk"] isKindOfClass:[NSString class]] ? entry[@"pk"] : nil;
    if (pk.length == 0)
        return;
    NSString *username = entry[@"username"];

    NSMutableArray<NSDictionary *> *users = [MGStoryManualSeenUserList(self.manualSeenEnabled) mutableCopy];
    for (NSUInteger idx = 0; idx < users.count; idx++) {
        if ([users[idx][@"pk"] isEqualToString:pk]) {
            [users removeObjectAtIndex:idx];
            break;
        }
    }
    MGStorySetManualSeenUserList(users, self.manualSeenEnabled);
    MGNotify(kMGNotificationStorySeenUserRule,
              [NSString stringWithFormat:MGL(@"STORIES_STORY_CONTEXT_REMOVED_VALUE_FORMAT"), username],
              MGStoryManualSeenListTitle(self.manualSeenEnabled),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

- (void)presentError:(NSString *)message {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_UNABLE_ADD_USER_TEXT")
                                                message:message
                                                actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleCancel handler:nil] ]];
}

- (void)didTapAdd {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentTextInputAlertFromViewController:self
                                                           title:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADD_USER_TEXT")
                                                         message:MGL(@"STORIES_STORY_CONTEXT_ENTER_INSTAGRAM_USERNAME_ADD_TEXT")
                                                     placeholder:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USERNAME_TEXT")
                                                     initialText:nil
                                                 autocapitalized:NO
                                                    confirmTitle:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_SEARCH_TEXT")
                                                     cancelTitle:MGL(@"VC_BTN_CANCEL")
                                                    confirmStyle:MGIGAlertActionStyleDefault
                                                    confirmBlock:^(NSString *text) {
                                                        [weakSelf lookupUsername:text];
                                                    }
                                                     cancelBlock:nil];
}

- (void)lookupUsername:(NSString *)rawUsername {
    NSString *username = [MGUtils sanitizedInstagramUsername:rawUsername];
    if (username.length == 0)
        return;

    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI resolveUserForUsername:username
                                  completion:^(NSDictionary *user, NSError *error) {
                                      __strong typeof(weakSelf) strongSelf = weakSelf;
                                      if (!strongSelf)
                                          return;
                                      if (![user isKindOfClass:[NSDictionary class]] || error) {
                                          [strongSelf presentError:[NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USER_VALUE_NOT_FOUND_FORMAT"), username]];
                                          return;
                                      }
                                      NSString *pk = MGStringFromValue(user[@"pk"] ?: user[@"id"]);
                                      NSString *resolvedUsername = MGStringFromValue(user[@"username"]) ?: username;
                                      NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @"";
                                      NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                      if (pk.length == 0) {
                                          [strongSelf presentError:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_COULD_NOT_RESOLVE_USER_S_INSTAGRAM_ID_TEXT")];
                                          return;
                                      }

                                      NSString *message = fullName.length > 0
                                                              ? [NSString stringWithFormat:@"@%@ (%@)", resolvedUsername, fullName]
                                                              : [@"@" stringByAppendingString:resolvedUsername];

                                      [MGIGAlertPresenter presentAlertFromViewController:strongSelf
                                                                                    title:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADD_LIST_QUESTION")
                                                                                  message:message
                                                                                  actions:@[
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                  style:MGIGAlertActionStyleCancel
                                                                                                                handler:nil],
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                                                  style:MGIGAlertActionStyleDefault
                                                                                                                handler:^{
                                                                                                                    [strongSelf addResolvedUserPK:pk username:resolvedUsername fullName:fullName profilePicUrl:profilePicUrl];
                                                                                                                }],
                                                                                  ]];
                                  }];
}

- (void)addResolvedUserPK:(NSString *)pk username:(NSString *)username fullName:(NSString *)fullName profilePicUrl:(NSString *)profilePicUrl {
    NSMutableArray<NSDictionary *> *users = [MGStoryManualSeenUserList(self.manualSeenEnabled) mutableCopy];
    for (NSDictionary *u in users) {
        if ([u[@"pk"] isEqualToString:pk] || [u[@"username"] isEqualToString:username])
            return; // already listed
    }
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"pk"] = pk;
    entry[@"username"] = username;
    entry[@"fullName"] = fullName ?: @"";
    if (profilePicUrl.length > 0)
        entry[@"profilePicUrl"] = profilePicUrl;
    entry[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);
    [users addObject:entry.copy];
    [users sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(a[@"username"] ?: @"") localizedCaseInsensitiveCompare:(b[@"username"] ?: @"")];
    }];
    MGStorySetManualSeenUserList(users, self.manualSeenEnabled);
    MGNotify(kMGNotificationStorySeenUserRule,
              [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADDED_VALUE_FORMAT"), username],
              MGStoryManualSeenListTitle(self.manualSeenEnabled),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end

UIViewController *MGStoryManualSeenListViewController(void) {
    return [[MGStoryManualSeenUsersViewController alloc] init];
}

static BOOL MGStoryCurrentUserRuleState(MGStoryContext *context, NSString **outUsername, NSString **outListTitle, BOOL *outListed, BOOL *outManualSeenEnabled) {
    NSString *username = MGStoryUsernameForContext(context);
    if (username.length == 0)
        return NO;

    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
    NSString *pk = MGStoryUserPKFromMediaObject(context.media);
    BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
    NSString *listTitle = MGStoryManualSeenListTitle(manualSeenEnabled);

    if (outUsername)
        *outUsername = username;
    if (outListTitle)
        *outListTitle = listTitle;
    if (outListed)
        *outListed = listed;
    if (outManualSeenEnabled)
        *outManualSeenEnabled = manualSeenEnabled;
    return YES;
}

NSString *MGStoryCurrentUserRuleActionTitle(MGStoryContext *context) {
    NSString *username = nil;
    if (!MGStoryCurrentUserRuleState(context, &username, NULL, NULL, NULL))
        return nil;
    BOOL applies = MGStoryManualSeenAppliesToContext(context);
    return applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_SEEN_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_SEEN_TEXT");
}

NSString *MGStoryCurrentUserRuleConfirmationTitle(MGStoryContext *context) {
    NSString *username = nil;
    if (!MGStoryCurrentUserRuleState(context, &username, NULL, NULL, NULL))
        return nil;
    BOOL applies = MGStoryManualSeenAppliesToContext(context);
    return applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_SEEN_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_SEEN_TEXT");
}

NSString *MGStoryCurrentUserRuleConfirmationMessage(MGStoryContext *context) {
    NSString *username = nil;
    if (!MGStoryCurrentUserRuleState(context, &username, NULL, NULL, NULL))
        return nil;
    BOOL applies = MGStoryManualSeenAppliesToContext(context);
    return applies
               ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_VALUE_SEEN_FORMAT"), username]
               : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_VALUE_SEEN_FORMAT"), username];
}

void MGStoryToggleUserRuleForPK(NSString *pk, NSString *username, NSString *fullName, NSString *profilePicUrl) {
    if (pk.length == 0)
        return;
    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
    BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
    MGStoryToggleUserForCurrentManualSeenMode(pk, username, fullName, profilePicUrl);
    if (!listed) {
        if (username.length > 0 && fullName.length > 0) {
            MGStoryRememberManualSeenUserName(username, fullName);
        }
        if (username.length > 0 && MGStoryCleanDisplayName(fullName, username).length == 0) {
            MGStoryResolveAndRememberManualSeenUserName(username, nil);
        }
    }
}

BOOL MGStoryToggleCurrentUserRule(MGStoryContext *context, NSString **notificationTitle, NSString **notificationSubtitle) {
    NSString *username = nil;
    NSString *listTitle = nil;
    BOOL listed = NO;
    BOOL manualSeenEnabled = NO;
    if (!MGStoryCurrentUserRuleState(context, &username, &listTitle, &listed, &manualSeenEnabled))
        return NO;

    BOOL applies = MGStoryManualSeenAppliesToContext(context);

    id user = MGStoryUserFromMediaObject(context.media);
    NSString *pk = MGStoryUserPKFromMediaObject(context.media);
    if (pk.length == 0) {
        pk = mgDirectUserResolverPKFromUser(user);
    }
    NSString *fullName = MGStoryFullNameForContext(context);

    NSString *profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);
    if (profilePicUrl.length == 0) {
        profilePicUrl = mgDirectUserResolverProfilePicURLStringFromUser(user);
    }

    MGStoryToggleUserRuleForPK(pk, username, fullName, profilePicUrl);

    if (notificationTitle) {
        *notificationTitle = applies
                                 ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_STORIES_SEEN_ON_FORMAT"), username]
                                 : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_STORIES_SEEN_OFF_FORMAT"), username];
    }
    if (notificationSubtitle)
        *notificationSubtitle = listTitle;
    return YES;
}
