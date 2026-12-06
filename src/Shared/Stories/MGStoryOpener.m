#import "MGStrings.h"
#import "MGStoryOpener.h"

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "../UI/MGNotificationCenter.h"

static NSString *const kMGStoryHighlightReelPrefix = @"highlight:";

// The entry point Instagram itself uses when a viewer is launched from a link.
static const long long kMGStoryViewerEntryPointPermalink = 27;

@interface MGStoryLink ()
@property (nonatomic, copy, readwrite, nullable) NSString *reelPK;
@property (nonatomic, copy, readwrite, nullable) NSString *username;
@property (nonatomic, copy, readwrite, nullable) NSString *mediaPK;
@end

static BOOL MGStoryLinkStringIsNumeric(NSString *string) {
    return string.length > 0 &&
           [string rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
}

// The /s/ token is base64, but links in the wild drop the padding and may use
// the URL-safe alphabet.
static NSString *MGStoryLinkDecodedToken(NSString *token) {
    if (token.length == 0)
        return nil;
    NSString *normalized = [[token stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (normalized.length % 4 != 0)
        normalized = [normalized stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:normalized options:0];
    return data.length > 0 ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

@implementation MGStoryLink

+ (instancetype)linkWithURL:(NSURL *)url {
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"])
        return nil;

    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    for (NSString *component in url.pathComponents) {
        if (component.length > 0 && ![component isEqualToString:@"/"])
            [segments addObject:component];
    }
    if (segments.count < 2)
        return nil;

    MGStoryLink *link = [MGStoryLink new];
    NSString *first = segments[0].lowercaseString;
    if ([first isEqualToString:@"s"]) {
        NSString *reelPK = MGStoryLinkDecodedToken(segments[1]);
        if (![reelPK hasPrefix:kMGStoryHighlightReelPrefix] ||
            !MGStoryLinkStringIsNumeric([reelPK substringFromIndex:kMGStoryHighlightReelPrefix.length]))
            return nil;
        link.reelPK = reelPK;
        for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
            if ([item.name.lowercaseString isEqualToString:@"story_media_id"]) {
                NSString *mediaPK = [item.value componentsSeparatedByString:@"_"].firstObject;
                if (MGStoryLinkStringIsNumeric(mediaPK))
                    link.mediaPK = mediaPK;
            }
        }
        return link;
    }

    if (![first isEqualToString:@"stories"])
        return nil;

    if ([segments[1].lowercaseString isEqualToString:@"highlights"]) {
        if (segments.count < 3 || !MGStoryLinkStringIsNumeric(segments[2]))
            return nil;
        link.reelPK = [kMGStoryHighlightReelPrefix stringByAppendingString:segments[2]];
        return link;
    }

    NSString *username = [MGUtils sanitizedInstagramUsername:segments[1]];
    if (username.length == 0)
        return nil;
    link.username = username;
    if (segments.count >= 3 && MGStoryLinkStringIsNumeric(segments[2]))
        link.mediaPK = segments[2];
    return link;
}

- (BOOL)isHighlight {
    return [self.reelPK hasPrefix:kMGStoryHighlightReelPrefix];
}

@end

static id MGStoryOpenerObject(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!target || ![target respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

// Newer builds vend the controller from the session; older ones only have the
// direct initializer.
static id MGStoryOpenerPresentationController(id session) {
    id provider = MGStoryOpenerObject(session, @"storyViewerPresentationControllerProvider");
    SEL make = NSSelectorFromString(@"makeWithEntryPoint:");
    if ([provider respondsToSelector:make])
        return ((id (*)(id, SEL, long long))objc_msgSend)(provider, make, kMGStoryViewerEntryPointPermalink);

    Class controllerClass = NSClassFromString(@"IGStoryViewerPresentationController");
    SEL init = NSSelectorFromString(@"initWithUserSession_DEPRECATED:entryPoint:storyChainingDataController:");
    if (![controllerClass instancesRespondToSelector:init])
        return nil;
    return ((id (*)(id, SEL, id, long long, id))objc_msgSend)([controllerClass alloc], init, session, kMGStoryViewerEntryPointPermalink, nil);
}

// The controller is the viewer's delegate and nothing else owns it, so it has to
// outlive the call that made it. One viewer is up at a time, so one slot does.
static id mg_activeStoryPresentationController;

BOOL MGStoryOpenReel(NSString *reelPK, NSString *mediaPK, UIViewController *source) {
    if (reelPK.length == 0 || !source)
        return NO;

    id session = [MGUtils activeUserSession];
    // The story map returns the canonical reel for a PK, creating an empty one
    // when it was never loaded. Instagram fills it in before presenting.
    id storyMap = MGStoryOpenerObject(session, @"storyMap");
    SEL reelSelector = NSSelectorFromString(@"storyReelWithPK:");
    if (![storyMap respondsToSelector:reelSelector]) {
        MGLog(@"Stories", @"[MartyGram StoryOpen] No story map for reel=%@", reelPK);
        return NO;
    }

    @try {
        id story = ((id (*)(id, SEL, id))objc_msgSend)(storyMap, reelSelector, reelPK);
        id controller = story ? MGStoryOpenerPresentationController(session) : nil;
        if (!controller) {
            MGLog(@"Stories", @"[MartyGram StoryOpen] No %@ for reel=%@", story ? @"presentation controller" : @"reel", reelPK);
            return NO;
        }

        mg_activeStoryPresentationController = controller;

        NSString *focusedMediaPK = [mediaPK componentsSeparatedByString:@"_"].firstObject;
        SEL focused = NSSelectorFromString(@"fetchAndPresentStory:focusedMediaID:sourceViewController:fromViewForAnimation:");
        SEL focusedLegacy = NSSelectorFromString(@"fetchAndPresentStoryViewerForReels:focusedReelPK:sourceViewController:fromViewForAnimation:"
                                                 @"trayDataSource:storyChainingProtocol:highlightsMainGridChainingProtocol:focusedMediaID:");
        SEL plain = NSSelectorFromString(@"fetchAndPresentStory:sourceViewController:storyEntryView:");
        if (focusedMediaPK.length > 0 && [controller respondsToSelector:focused]) {
            ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(controller, focused, story, focusedMediaPK, source, nil);
        } else if (focusedMediaPK.length > 0 && [controller respondsToSelector:focusedLegacy]) {
            ((void (*)(id, SEL, id, id, id, id, id, id, id, id))objc_msgSend)(controller, focusedLegacy, @[ story ], reelPK, source, nil, nil, nil, nil, focusedMediaPK);
        } else if ([controller respondsToSelector:plain]) {
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(controller, plain, story, source, nil);
        } else {
            MGLog(@"Stories", @"[MartyGram StoryOpen] Presentation controller has no known entry point for reel=%@", reelPK);
            return NO;
        }
    } @catch (NSException *exception) {
        MGLog(@"Stories", @"[MartyGram StoryOpen] Opening reel=%@ threw: %@", reelPK, exception.reason);
        return NO;
    }

    MGLog(@"Stories", @"[MartyGram StoryOpen] Requested reel=%@ media=%@ over %@", reelPK, mediaPK, NSStringFromClass(source.class));
    return YES;
}

#pragma mark - Highlight lookup

// The search sends nothing of its own. The profile, once on screen, has made
// Instagram load the account's highlight list into the story map, and Instagram's
// own data controller is asked to load the highlights that are still empty, with
// the same arguments the profile uses for its first three. A loaded reel lists
// the ID of every story in it even though only the first page of full stories
// comes down, so one load per highlight is enough to know what it holds.
static const NSUInteger kMGStoryHighlightSearchLimit = 24;
static const NSUInteger kMGStoryHighlightSearchBatchSize = 3;
static const NSTimeInterval kMGStoryHighlightPollInterval = 0.4;
static const NSUInteger kMGStoryHighlightListPolls = 15;
static const NSUInteger kMGStoryHighlightBatchPolls = 20;
static const NSUInteger kMGStoryHighlightProfileLoadPolls = 3;

// Bumped by every new search and by cancelling one. Each step of a search
// carries the generation it started under and stops once that is no longer the
// current one, so a cancelled search loads nothing further and never completes.
static NSUInteger mg_highlightSearchGeneration;

static BOOL MGStoryHighlightSearchIsCurrent(NSUInteger generation) {
    return generation == mg_highlightSearchGeneration;
}

static NSString *MGStoryBareMediaPK(id value) {
    NSString *string = [value isKindOfClass:NSString.class] ? value : ([value respondsToSelector:@selector(stringValue)] ? [value stringValue] : nil);
    return [string componentsSeparatedByString:@"_"].firstObject;
}

static NSString *MGStoryReelPKOf(id reel) {
    id pk = MGStoryOpenerObject(reel, @"pk");
    return [pk isKindOfClass:NSString.class] ? pk : nil;
}

static NSArray *MGStoryReelMediaIDs(id reel) {
    id mediaIDs = MGStoryOpenerObject(reel, @"mediaIds");
    return [mediaIDs isKindOfClass:NSArray.class] ? mediaIDs : @[];
}

static BOOL MGStoryReelContainsMedia(id reel, NSString *mediaPK) {
    for (id identifier in MGStoryReelMediaIDs(reel)) {
        if ([MGStoryBareMediaPK(identifier) isEqualToString:mediaPK])
            return YES;
    }
    return NO;
}

// The account's highlights as Instagram currently holds them.
static NSArray *MGStoryKnownHighlightsForUser(id storyMap, NSString *userPK) {
    NSMutableArray *highlights = [NSMutableArray array];
    id reels = MGStoryOpenerObject(storyMap, @"allObjects");
    if (![reels isKindOfClass:NSArray.class])
        return highlights;
    for (id reel in reels) {
        if (![MGStoryReelPKOf(reel) hasPrefix:kMGStoryHighlightReelPrefix])
            continue;
        id ownerPK = MGStoryOpenerObject(MGStoryOpenerObject(reel, @"owner"), @"pk");
        if ([ownerPK isKindOfClass:NSString.class] && [ownerPK isEqualToString:userPK])
            [highlights addObject:reel];
    }
    return highlights;
}

// `firstPageOnly` is how the profile loads highlights: every story ID, but only
// the first page of full stories. Without it the whole highlight comes down.
static BOOL MGStoryRequestHighlightLoad(id session, NSArray<NSString *> *reelPKs, BOOL firstPageOnly) {
    id controller = MGStoryOpenerObject(session, @"storyDataController");
    NSString *module = @"profile";
    NSDictionary *params = firstPageOnly ? @{@"initial_story_media_fetch" : @1} : nil;
    const long long reason = 2;
    SEL fetch = NSSelectorFromString(@"fetchItemsForReelsWithReelPKs:containerModule:mediaID:injectMediaAtBeginning:reason:extraParams:sendRequestInBackground:");
    SEL legacyFetch = NSSelectorFromString(@"_fetchStoryMediaWithReelPKs:trimmedReelPKs:containerModule:mediaID:injectMediaAtBeginning:reason:extraParams:");
    @try {
        if ([controller respondsToSelector:fetch]) {
            ((void (*)(id, SEL, id, id, id, BOOL, long long, id, BOOL))objc_msgSend)(controller, fetch, reelPKs, module, nil, NO, reason, params, NO);
            return YES;
        }
        if ([controller respondsToSelector:legacyFetch]) {
            ((void (*)(id, SEL, id, id, id, id, BOOL, long long, id))objc_msgSend)(controller, legacyFetch, reelPKs, [reelPKs mutableCopy], module, nil, NO, reason, params);
            return YES;
        }
    } @catch (NSException *exception) {
        MGLog(@"Stories", @"[MartyGram StoryOpen] Highlight load threw: %@", exception.reason);
    }
    return NO;
}

static void MGStorySearchHighlights(id session, NSArray *highlights, NSString *mediaPK, NSUInteger generation,
                                     void (^completion)(NSString *reelPK, BOOL searched));

// Waits for the reels of one batch to fill in, then looks again.
static void MGStoryAwaitHighlightBatch(id session, NSArray *highlights, NSArray *batch, NSUInteger pollsLeft, NSString *mediaPK,
                                        NSUInteger generation, void (^completion)(NSString *reelPK, BOOL searched)) {
    if (!MGStoryHighlightSearchIsCurrent(generation))
        return;
    NSUInteger loaded = 0;
    for (id reel in batch) {
        if (MGStoryReelMediaIDs(reel).count > 0)
            loaded++;
    }
    if (loaded == batch.count) {
        MGStorySearchHighlights(session, highlights, mediaPK, generation, completion);
        return;
    }
    if (pollsLeft == 0) {
        // A batch that never arrives says nothing about what it holds.
        MGLog(@"Stories", @"[MartyGram StoryOpen] Highlight batch did not load (%lu of %lu)", (unsigned long)loaded, (unsigned long)batch.count);
        completion(nil, NO);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGStoryHighlightPollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStoryAwaitHighlightBatch(session, highlights, batch, pollsLeft - 1, mediaPK, generation, completion);
    });
}

// One round: check everything loaded so far, then load the next few that are
// still empty. What is empty is worked out afresh each round, so a highlight
// Instagram loaded by itself in the meantime is never asked for again.
static void MGStorySearchHighlights(id session, NSArray *highlights, NSString *mediaPK, NSUInteger generation,
                                     void (^completion)(NSString *reelPK, BOOL searched)) {
    if (!MGStoryHighlightSearchIsCurrent(generation))
        return;
    NSMutableArray *batch = [NSMutableArray array];
    NSMutableArray<NSString *> *reelPKs = [NSMutableArray array];
    for (id reel in highlights) {
        if (MGStoryReelContainsMedia(reel, mediaPK)) {
            completion(MGStoryReelPKOf(reel), YES);
            return;
        }
        if (MGStoryReelMediaIDs(reel).count == 0 && batch.count < kMGStoryHighlightSearchBatchSize) {
            [batch addObject:reel];
            [reelPKs addObject:MGStoryReelPKOf(reel)];
        }
    }
    if (batch.count == 0) {
        completion(nil, YES);
        return;
    }
    if (!MGStoryRequestHighlightLoad(session, reelPKs, YES)) {
        completion(nil, NO);
        return;
    }
    MGLog(@"Stories", @"[MartyGram StoryOpen] Loading %lu highlight(s)", (unsigned long)batch.count);
    MGStoryAwaitHighlightBatch(session, highlights, batch, kMGStoryHighlightBatchPolls, mediaPK, generation, completion);
}

// The profile loads its first few highlights by itself right after the list
// arrives. Starting the search before that lands would ask for the same
// highlights a second time, so it gets a short head start.
static void MGStoryAwaitProfileLoad(NSArray *highlights, NSUInteger pollsLeft, NSUInteger generation, void (^ready)(void)) {
    if (!MGStoryHighlightSearchIsCurrent(generation))
        return;
    BOOL anyLoaded = NO;
    for (id reel in highlights) {
        if (MGStoryReelMediaIDs(reel).count > 0) {
            anyLoaded = YES;
            break;
        }
    }
    if (anyLoaded || pollsLeft == 0) {
        ready();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGStoryHighlightPollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStoryAwaitProfileLoad(highlights, pollsLeft - 1, generation, ready);
    });
}

// Implemented by MGStoryHighlightTrays.x.
FOUNDATION_EXPORT NSArray *MGStoryHighlightTraysForUser(NSString *userPK);

static BOOL MGStoryOpenerFlag(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    return [target respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(target, selector);
}

// Resolves the account's highlight list once the open profile has finished
// loading it. `authoritative` is YES when the list is the profile's own, in which
// case an empty list means the account has no highlights. Without a tracked
// profile list (feature hooks off) the story map stands in, and since that can be
// a stale fragment, nothing found there is treated as a real "no".
static void MGStoryAwaitHighlightList(id session, NSString *userPK, NSUInteger pollsLeft, NSInteger previousCount, NSUInteger generation,
                                       void (^ready)(NSArray *highlights, BOOL authoritative)) {
    if (!MGStoryHighlightSearchIsCurrent(generation))
        return;
    NSArray *trays = MGStoryHighlightTraysForUser(userPK);
    NSArray *reels = nil;
    BOOL settled = trays.count > 0;
    for (id tray in trays) {
        if (!MGStoryOpenerFlag(tray, @"hasInitiatedFetch") || MGStoryOpenerFlag(tray, @"isFetching"))
            settled = NO;
        id trayReels = MGStoryOpenerObject(tray, @"reels");
        if ([trayReels isKindOfClass:NSArray.class] && [trayReels count] > reels.count)
            reels = trayReels;
    }

    // Settled and unchanged since the last look: this is the profile's list.
    if (settled && (NSInteger)reels.count == previousCount) {
        ready(reels ?: @[], YES);
        return;
    }
    if (pollsLeft == 0) {
        if (trays.count > 0 && reels.count > 0) {
            ready(reels, YES);
        } else if (trays.count > 0) {
            ready(nil, NO);
        } else {
            ready(MGStoryKnownHighlightsForUser(MGStoryOpenerObject(session, @"storyMap"), userPK), NO);
        }
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGStoryHighlightPollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStoryAwaitHighlightList(session, userPK, pollsLeft - 1, settled ? (NSInteger)reels.count : -1, generation, ready);
    });
}

void MGStoryFindHighlightContainingMedia(NSString *userPK, NSString *mediaPK, void (^completion)(NSString *reelPK, BOOL searched)) {
    if (!completion)
        return;
    NSString *bareMediaPK = MGStoryBareMediaPK(mediaPK);
    id session = [MGUtils activeUserSession];
    if (!session || !MGStoryLinkStringIsNumeric(userPK) || !MGStoryLinkStringIsNumeric(bareMediaPK)) {
        completion(nil, NO);
        return;
    }

    NSUInteger generation = ++mg_highlightSearchGeneration;
    MGStoryAwaitHighlightList(session, userPK, kMGStoryHighlightListPolls, -1, generation, ^(NSArray *highlights, BOOL authoritative) {
        if (highlights.count == 0) {
            // The profile's own empty list is an account without highlights. Any
            // other empty list only means it never arrived.
            MGLog(@"Stories", @"[MartyGram StoryOpen] No highlights %@ for user=%@ (media=%@)", authoritative ? @"on the profile" : @"known", userPK, bareMediaPK);
            completion(nil, authoritative);
            return;
        }

        if (highlights.count > kMGStoryHighlightSearchLimit)
            highlights = [highlights subarrayWithRange:NSMakeRange(0, kMGStoryHighlightSearchLimit)];
        MGStoryAwaitProfileLoad(highlights, kMGStoryHighlightProfileLoadPolls, generation, ^{
            NSUInteger loaded = 0;
            for (id reel in highlights)
                loaded += MGStoryReelMediaIDs(reel).count > 0 ? 1 : 0;
            MGLog(@"Stories", @"[MartyGram StoryOpen] Searching user=%@ for media=%@: %lu highlight(s) %@, %lu already loaded",
                   userPK, bareMediaPK, (unsigned long)highlights.count, authoritative ? @"on the profile" : @"in the story map", (unsigned long)loaded);
            MGStorySearchHighlights(session, highlights, bareMediaPK, generation, ^(NSString *reelPK, BOOL searched) {
                // A fragment of the list cannot prove the story is nowhere.
                searched = searched && (reelPK || authoritative);
                MGLog(@"Stories", @"[MartyGram StoryOpen] media=%@ %@", bareMediaPK,
                       reelPK ? [@"is in " stringByAppendingString:reelPK] : (searched ? @"is in no highlight" : @"search did not finish"));
                completion(reelPK, searched);
            });
        });
    });
}

NSString *MGStoryTitleForReelPK(NSString *reelPK) {
    id storyMap = MGStoryOpenerObject([MGUtils activeUserSession], @"storyMap");
    SEL stored = NSSelectorFromString(@"storedStoryReelWithPK:");
    if (reelPK.length == 0 || ![storyMap respondsToSelector:stored])
        return nil;
    id title = MGStoryOpenerObject(((id (*)(id, SEL, id))objc_msgSend)(storyMap, stored, reelPK), @"title");
    return [title isKindOfClass:NSString.class] && [title length] > 0 ? title : nil;
}

#pragma mark - Expired stories

static BOOL MGStoryReelHasLoadedItem(id reel, NSString *mediaPK) {
    id items = MGStoryOpenerObject(reel, @"sortedItems");
    if (![items isKindOfClass:NSArray.class])
        return NO;
    for (id item in items) {
        if ([MGStoryBareMediaPK(MGStoryOpenerObject(item, @"pk")) isEqualToString:mediaPK])
            return YES;
    }
    return NO;
}

static void MGStoryAwaitLoadedItem(id reel, NSString *mediaPK, NSUInteger pollsLeft, NSUInteger generation, void (^ready)(void)) {
    if (!MGStoryHighlightSearchIsCurrent(generation))
        return;
    if (pollsLeft == 0 || MGStoryReelHasLoadedItem(reel, mediaPK)) {
        ready();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGStoryHighlightPollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStoryAwaitLoadedItem(reel, mediaPK, pollsLeft - 1, generation, ready);
    });
}

// The search leaves a highlight knowing all of its story IDs but holding only its
// first page of stories. The viewer can only start on a story it holds, and it
// does not fetch a reel that already has some, so a story further in would open
// the highlight from the beginning. The rest of that one highlight is loaded
// first when the wanted story is not among the ones in hand.
static void MGStoryEnsureStoryLoaded(NSString *reelPK, NSString *mediaPK, NSUInteger generation, void (^ready)(void)) {
    id session = [MGUtils activeUserSession];
    id storyMap = MGStoryOpenerObject(session, @"storyMap");
    SEL stored = NSSelectorFromString(@"storedStoryReelWithPK:");
    id reel = [storyMap respondsToSelector:stored] ? ((id (*)(id, SEL, id))objc_msgSend)(storyMap, stored, reelPK) : nil;
    NSString *bareMediaPK = MGStoryBareMediaPK(mediaPK);
    if (!reel || bareMediaPK.length == 0 || MGStoryReelHasLoadedItem(reel, bareMediaPK) ||
        !MGStoryRequestHighlightLoad(session, @[ reelPK ], NO)) {
        ready();
        return;
    }
    MGLog(@"Stories", @"[MartyGram StoryOpen] media=%@ is past the first page of %@, loading the rest", bareMediaPK, reelPK);
    MGStoryAwaitLoadedItem(reel, bareMediaPK, kMGStoryHighlightBatchPolls, generation, ready);
}

// Instagram media PKs carry their creation time: the bits above the low 23 are
// milliseconds since this epoch.
static const unsigned long long kMGInstagramMediaEpochMilliseconds = 1314220021721ULL;
static const NSTimeInterval kMGStoryLiveWindow = 24 * 60 * 60;

NSDate *MGStoryPostedDateForMediaPK(NSString *mediaPK) {
    NSString *bare = MGStoryBareMediaPK(mediaPK);
    if (!MGStoryLinkStringIsNumeric(bare))
        return nil;
    unsigned long long value = strtoull(bare.UTF8String, NULL, 10);
    if (value >> 23 == 0)
        return nil;
    return [NSDate dateWithTimeIntervalSince1970:((value >> 23) + kMGInstagramMediaEpochMilliseconds) / 1000.0];
}

BOOL MGStoryMediaIsPastLiveWindow(NSString *mediaPK) {
    NSDate *posted = MGStoryPostedDateForMediaPK(mediaPK);
    return posted && -posted.timeIntervalSinceNow > kMGStoryLiveWindow;
}

// The profile stack MartyGram pushes over a screen is rooted in this host.
static NSString *const kMGStoryProfileHostClassName = @"MGProfilePushHostViewController";

static void MGStoryCollectProfileHosts(UIViewController *controller, NSMutableArray<UINavigationController *> *found, int depth) {
    if (!controller || depth > 30)
        return;
    if ([controller isKindOfClass:UINavigationController.class]) {
        UINavigationController *navigation = (UINavigationController *)controller;
        if ([NSStringFromClass(navigation.viewControllers.firstObject.class) isEqualToString:kMGStoryProfileHostClassName] &&
            navigation.viewControllers.count > 1 && !navigation.isBeingDismissed)
            [found addObject:navigation];
    }
    for (UIViewController *child in controller.childViewControllers)
        MGStoryCollectProfileHosts(child, found, depth + 1);
    MGStoryCollectProfileHosts(controller.presentedViewController, found, depth + 1);
}

UIViewController *MGStoryPresentationSourceOver(UIViewController *presenter) {
    // The pushed profile is looked for by what it is, not by following the
    // presenter's own chain: with a search controller active on the presenter,
    // that chain does not lead to the profile, and a viewer requested from the
    // presenter itself is silently dropped because something is already
    // presented over it.
    NSMutableArray<UINavigationController *> *hosts = [NSMutableArray array];
    MGStoryCollectProfileHosts(presenter.view.window.rootViewController, hosts, 0);
    if (hosts.lastObject.topViewController)
        return hosts.lastObject.topViewController;

    UIViewController *top = presenter;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed)
        top = top.presentedViewController;
    if ([top isKindOfClass:UINavigationController.class])
        top = ((UINavigationController *)top).topViewController ?: top;
    return top;
}

// Stories found in no highlight, by media PK, with the time of the search. A
// story that is not in a highlight today rarely is tomorrow, and every search
// makes Instagram load highlights on the user's account, so a miss cannot be
// retried until it is a week old. Kept per account, since which highlights are
// visible depends on who is looking.
static NSString *const kMGStoryHighlightMissesKey = @"stories_highlight_search_misses";
static const NSTimeInterval kMGStoryHighlightMissLifetime = 7 * 24 * 60 * 60;

static NSDictionary<NSString *, NSNumber *> *MGStoryLiveHighlightMisses(void) {
    NSDictionary *stored = MGPreferenceObjectForKey(kMGStoryHighlightMissesKey);
    if (![stored isKindOfClass:NSDictionary.class])
        return @{};
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSMutableDictionary *live = [NSMutableDictionary dictionary];
    [stored enumerateKeysAndObjectsUsingBlock:^(id key, id value, __unused BOOL *stop) {
        if ([key isKindOfClass:NSString.class] && [value isKindOfClass:NSNumber.class] &&
            now - [value doubleValue] < kMGStoryHighlightMissLifetime)
            live[key] = value;
    }];
    return live;
}

static void MGStoryNotifyNotInHighlight(void) {
    MGNotify(kMGNotificationGalleryOpenOriginal, MGL(@"GALLERY_UNABLE_OPEN_ORIGINAL_STORY_TOAST"),
              MGL(@"STORIES_STORY_OPENER_NOT_IN_HIGHLIGHT_TEXT"), @"error_filled", MGNotificationToneError);
}

void MGStoryOpenExpiredStory(NSString *userPK, NSString *mediaPK, UIViewController *presenter, void (^completion)(NSString *highlightPK)) {
    NSString *missKey = MGStoryBareMediaPK(mediaPK);
    if (missKey.length > 0 && MGStoryLiveHighlightMisses()[missKey]) {
        MGLog(@"Stories", @"[MartyGram StoryOpen] media=%@ was in no highlight within the last week, not searching again", missKey);
        MGStoryNotifyNotInHighlight();
        if (completion)
            completion(nil);
        return;
    }

    // The profile is already on screen and nothing else moves until the search
    // lands, which is a load per three highlights.
    // A pill with a cancel handler leaves dismissing itself to that handler.
    // Cancelling ends the search where it is: nothing more is loaded, no viewer
    // opens, and no miss is remembered.
    [[MGNotificationCenter shared] beginTransientProgressWithTitle:MGL(@"STORIES_STORY_OPENER_SEARCHING_HIGHLIGHTS_TEXT")
                                                           onCancel:^{
                                                               mg_highlightSearchGeneration++;
                                                               MGLog(@"Stories", @"[MartyGram StoryOpen] Highlight search for media=%@ cancelled", missKey);
                                                               [[MGNotificationCenter shared] dismissTransientProgressPill];
                                                           }];
    __weak UIViewController *weakPresenter = presenter;
    MGStoryFindHighlightContainingMedia(userPK, mediaPK, ^(NSString *highlightPK, BOOL searched) {
        if (highlightPK.length > 0) {
            // The pill stays up until the viewer is actually requested.
            MGStoryEnsureStoryLoaded(highlightPK, mediaPK, mg_highlightSearchGeneration, ^{
                [[MGNotificationCenter shared] dismissTransientProgressPill];
                UIViewController *livePresenter = weakPresenter;
                if (livePresenter.view.window)
                    MGStoryOpenReel(highlightPK, mediaPK, MGStoryPresentationSourceOver(livePresenter));
                if (completion)
                    completion(highlightPK);
            });
            return;
        }
        [[MGNotificationCenter shared] dismissTransientProgressPill];
        if (searched) {
            // Only a search that ran to the end is a real "no": one that never
            // finished must not lock the story out for a week.
            NSMutableDictionary *misses = [MGStoryLiveHighlightMisses() mutableCopy];
            misses[missKey] = @(NSDate.date.timeIntervalSince1970);
            MGPreferenceSetObject(misses.copy, kMGStoryHighlightMissesKey);
            MGStoryNotifyNotInHighlight();
        } else {
            MGNotify(kMGNotificationGalleryOpenOriginal, MGL(@"GALLERY_UNABLE_OPEN_ORIGINAL_STORY_TOAST"),
                      MGL(@"COMMON_ORIGINAL_CONTENT_UNAVAILABLE_TOAST"), @"error_filled", MGNotificationToneError);
        }
        if (completion)
            completion(nil);
    });
}
