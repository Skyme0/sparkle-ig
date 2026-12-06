#import <objc/runtime.h>
#import <limits.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Networking/MGInstagramAPI.h"
#import "../../Shared/Navigation/MGDestinations.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "../../Shared/Stories/MGStoryOpener.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Shared/UI/MGReplayedLongPressGesture.h"
#import "../../Utils.h"

extern "C" void MGBeginSavedTabRoutingBypass(void);
extern "C" void MGEndSavedTabRoutingBypass(void);
FOUNDATION_EXPORT BOOL MGOpenPostPushMediaURL(NSURL *url,
                                               UIViewController *presentingVC,
                                               void (^fallback)(void),
                                               void (^onDismiss)(void));

// The one confirmation a clipboard hold gives, once something opened. It is a
// tab hold shortcut, so it follows the shortcut haptics switch like the others.
static void MGFireClipboardHoldHaptic(void) {
    if (![MGUtils getBoolPref:@"tools_shortcut_haptics"])
        return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
}

static NSString *MGStringFromClipboardMediaValue(id value) {
    if ([value isKindOfClass:[NSString class]])
        return [(NSString *)value length] > 0 ? value : nil;
    if ([value isKindOfClass:[NSNumber class]])
        return [(NSNumber *)value stringValue];
    return nil;
}

static NSString *MGClipboardMediaShortcode(NSURL *url) {
    if (!url || ![url.scheme.lowercaseString hasPrefix:@"http"])
        return nil;

    NSArray<NSString *> *components = url.pathComponents;
    for (NSUInteger index = 0; index + 1 < components.count; index++) {
        NSString *component = components[index].lowercaseString;
        if ([component isEqualToString:@"p"] ||
            [component isEqualToString:@"reel"] ||
            [component isEqualToString:@"reels"] ||
            [component isEqualToString:@"tv"]) {
            NSString *shortcode = components[index + 1];
            return shortcode.length > 0 ? shortcode : nil;
        }
    }
    return nil;
}

static NSString *MGClipboardMediaPKFromShortcode(NSString *shortcode) {
    if (shortcode.length == 0)
        return nil;

    static NSString *alphabet = @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    unsigned long long value = 0;
    for (NSUInteger index = 0; index < shortcode.length; index++) {
        NSRange digitRange = [alphabet rangeOfString:[shortcode substringWithRange:NSMakeRange(index, 1)]];
        if (digitRange.location == NSNotFound || value > (ULLONG_MAX - digitRange.location) / 64)
            return nil;
        value = value * 64 + digitRange.location;
    }
    return value > 0 ? [NSString stringWithFormat:@"%llu", value] : nil;
}

static NSURL *MGClipboardAuthenticatedMediaURL(NSString *fullMediaID) {
    if (fullMediaID.length == 0 || ![fullMediaID containsString:@"_"])
        return nil;
    NSString *encodedID = [fullMediaID stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    return encodedID.length > 0
               ? [NSURL URLWithString:[NSString stringWithFormat:@"instagram://media?id=%@", encodedID]]
               : nil;
}

static NSString *MGClipboardFullMediaIDFromResponse(NSDictionary *response, NSString *mediaPK) {
    NSDictionary *item = nil;
    id items = response[@"items"];
    if ([items isKindOfClass:[NSArray class]] && [items count] > 0 && [items[0] isKindOfClass:[NSDictionary class]])
        item = items[0];
    if (!item && [response[@"item"] isKindOfClass:[NSDictionary class]])
        item = response[@"item"];
    if (!item && [response[@"media"] isKindOfClass:[NSDictionary class]])
        item = response[@"media"];

    NSString *itemID = MGStringFromClipboardMediaValue(item[@"id"]);
    if ([itemID containsString:@"_"])
        return itemID;

    NSDictionary *user = [item[@"user"] isKindOfClass:[NSDictionary class]] ? item[@"user"] : nil;
    NSString *ownerPK = MGStringFromClipboardMediaValue(user[@"pk"] ?: user[@"id"]);
    NSString *resolvedMediaPK = MGStringFromClipboardMediaValue(item[@"pk"]) ?: mediaPK;
    return resolvedMediaPK.length > 0 && ownerPK.length > 0
               ? [NSString stringWithFormat:@"%@_%@", resolvedMediaPK, ownerPK]
               : nil;
}

static BOOL MGOpenClipboardURLWithSavedRoutingBypass(NSURL *url) {
    MGBeginSavedTabRoutingBypass();
    if ([MGUtils openInstagramMediaURL:url])
        return YES;
    MGEndSavedTabRoutingBypass();
    return NO;
}

// Every post link takes this route, not only when Saved borrows a tab slot: the
// web permalink resolves through continueUserActivity:, which newer Instagram
// builds land in the main feed instead of the post's own page.
static BOOL MGOpenClipboardMediaLikeGallery(NSURL *webURL) {
    NSString *shortcode = MGClipboardMediaShortcode(webURL);
    NSString *mediaPK = MGClipboardMediaPKFromShortcode(shortcode);
    if (mediaPK.length == 0)
        return NO;

    __weak UIViewController *presenter = topMostController();
    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"media/%@/info/", mediaPK]
                                      body:nil
                                completion:^(NSDictionary *response, NSError *error) {
        NSString *fullMediaID = MGClipboardFullMediaIDFromResponse(response, mediaPK);
        NSURL *mediaURL = MGClipboardAuthenticatedMediaURL(fullMediaID);
        UIViewController *livePresenter = presenter;
        if (!mediaURL || !livePresenter || !livePresenter.view.window) {
            MGWarnLog(@"Interface", @"[MartyGram] Explore long-press: native media resolution failed for %@ (%@), using permalink", shortcode, error);
            MGOpenClipboardURLWithSavedRoutingBypass(webURL);
            return;
        }

        void (^legacyFallback)(void) = ^{
            MGOpenClipboardURLWithSavedRoutingBypass(webURL);
        };
        MGBeginSavedTabRoutingBypass();
        if (!MGOpenPostPushMediaURL(mediaURL, livePresenter, legacyFallback, nil)) {
            MGEndSavedTabRoutingBypass();
            legacyFallback();
        }
    }];
    return YES;
}

static NSURL *MGNormalizedInstagramClipboardURL(NSString *raw) {
    if (raw.length == 0)
        return nil;

    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0)
        return nil;
    if (![trimmed containsString:@"://"]) {
        // Without a scheme only a host-shaped string counts as a link. A copied
        // handle such as "@instagram" or "instagramfan" is left to the username
        // shortcut instead of being read as a host.
        if ([trimmed hasPrefix:@"@"] || ![trimmed containsString:@"."])
            return nil;
        trimmed = [@"https://" stringByAppendingString:trimmed];
    }

    NSURL *url = [NSURL URLWithString:trimmed];
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if ([scheme isEqualToString:@"instagram"]) {
        return url;
    }
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        return nil;
    }

    NSString *host = url.host.lowercaseString ?: @"";
    if (host.length == 0)
        return nil;

    if ([host isEqualToString:@"instagram.com"] ||
        [host hasSuffix:@".instagram.com"] ||
        [host isEqualToString:@"instagr.am"] ||
        [host isEqualToString:@"ig.me"]) {
        return url;
    }

    if ([host containsString:@"instagram"]) {
        NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        components.scheme = @"https";
        components.host = @"www.instagram.com";
        return components.URL;
    }

    return nil;
}

static BOOL MGCanAttemptOpenInstagramClipboardURL(NSURL *url) {
    if (!url)
        return NO;

    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        return url.host.length > 0;
    }

    if ([scheme isEqualToString:@"instagram"]) {
        UIApplication *application = [UIApplication sharedApplication];
        id<UIApplicationDelegate> delegate = application.delegate;
        return [application canOpenURL:url] || [delegate respondsToSelector:@selector(application:openURL:options:)];
    }

    return NO;
}

// A copied handle, with or without its @: one token Instagram would accept as a
// username. Anything else (sentences, emails, links) is left to search.
static NSString *MGClipboardUsername(NSString *raw) {
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed hasPrefix:@"@"])
        trimmed = [trimmed substringFromIndex:1];
    if (trimmed.length == 0 || [trimmed hasPrefix:@"."] || [trimmed hasSuffix:@"."] || [trimmed containsString:@".."])
        return nil;
    return [MGUtils sanitizedInstagramUsername:trimmed];
}

// The real recognizer has ended by the time a username lookup comes back, so a
// miss replays a whole press to IG's handler (MGReplayedLongPressGesture): on
// some builds Began only arms a flag on the tab bar controller and Ended is
// what opens search.

// Intercept the clipboard link at the moment IG's own long-press handler fires.
// Returns YES if we consumed the gesture (opened a link), NO to let IG open search.
static BOOL MGOpenClipboardLinkIfPresent(void);

static BOOL MGHandleExploreLongPressClipboard(void) {
    if (!MGSearchTabClipboardHold()) {
        MGLog(@"Interface", @"[MartyGram] Explore long-press: no clipboard hold on Search, falling through to search");
        return NO;
    }
    return MGOpenClipboardLinkIfPresent();
}

// Opens the Instagram link on the clipboard. NO when there is none to open, so
// the caller decides what happens instead.
static BOOL MGOpenClipboardLinkIfPresent(void) {
    NSString *clipboard = UIPasteboard.generalPasteboard.string;
    NSURL *url = MGNormalizedInstagramClipboardURL(clipboard);
    if (!MGCanAttemptOpenInstagramClipboardURL(url)) {
        MGLog(@"Interface", @"[MartyGram] Explore long-press: clipboard (%@) is not an openable Instagram link", clipboard.length ? clipboard : @"<empty>");
        return NO;
    }

    // A highlight link names its reel outright, so the viewer opens directly.
    // The router gets there too, but only after opening the profile and waiting
    // on a second fetch.
    MGStoryLink *storyLink = [MGStoryLink linkWithURL:url];
    if (storyLink.isHighlight && MGStoryOpenReel(storyLink.reelPK, storyLink.mediaPK, topMostController())) {
        MGLog(@"Interface", @"[MartyGram] Explore long-press: opening highlight %@ directly", storyLink.reelPK);
    } else if (storyLink.username.length > 0) {
        // A live-story link names the account, and its reel is keyed by the
        // account's PK, so one lookup stands between the link and the viewer.
        // A story past its 24 hours is no longer on that reel, and opening it
        // gives an empty viewer, so it goes to the account's profile instead and
        // is looked for in the highlights there.
        BOOL expired = MGStoryMediaIsPastLiveWindow(storyLink.mediaPK);
        __weak UIViewController *presenter = topMostController();
        [MGUtils resolvePKForUsername:storyLink.username
                         progressTitle:expired ? MGL(@"GENERAL_UTILS_OPENING_PROFILE_TEXT") : MGL(@"GENERAL_UTILS_OPENING_STORY_TEXT")
                            completion:^(NSString *pk, __unused NSString *fullName) {
                                UIViewController *livePresenter = presenter;
                                if (pk.length == 0 || !livePresenter.view.window) {
                                    MGOpenClipboardURLWithSavedRoutingBypass(url);
                                    return;
                                }
                                if (!expired) {
                                    if (!MGStoryOpenReel(pk, storyLink.mediaPK, livePresenter))
                                        MGOpenClipboardURLWithSavedRoutingBypass(url);
                                    return;
                                }
                                if ([MGUtils openInstagramProfileForUser:nil pk:pk username:storyLink.username fromViewController:livePresenter])
                                    MGStoryOpenExpiredStory(pk, storyLink.mediaPK, livePresenter, nil);
                                else
                                    MGOpenClipboardURLWithSavedRoutingBypass(url);
                            }];
        MGLog(@"Interface", @"[MartyGram] Explore long-press: resolving @%@ to open the %@ story", storyLink.username, expired ? @"expired" : @"live");
    } else if (MGOpenClipboardMediaLikeGallery(url)) {
        MGLog(@"Interface", @"[MartyGram] Explore long-press: resolving clipboard media for native push %@", url);
    } else if (!MGOpenClipboardURLWithSavedRoutingBypass(url)) {
        MGWarnLog(@"Interface", @"[MartyGram] Explore long-press: failed to open %@, falling through to search", url);
        return NO;
    }

    MGLog(@"Interface", @"[MartyGram] Explore long-press: opened clipboard link %@", url);
    MGFireClipboardHoldHaptic();
    return YES;
}

// A clipboard hold on any tab but Search (Search goes through Instagram's own
// search hold below). There is no Instagram behavior to fall back to, so a
// clipboard with nothing to open says so.
extern "C" void MGOpenInstagramLinkFromClipboard(BOOL includeUsername) {
    if (MGOpenClipboardLinkIfPresent())
        return;
    NSString *username = includeUsername ? MGClipboardUsername(UIPasteboard.generalPasteboard.string) : nil;
    if (username.length == 0) {
        MGNotify(kMGNotificationClipboardUsername,
                  MGL(@"INTERFACE_TAB_BAR_HOLD_CLIPBOARD_EMPTY_TOAST"),
                  nil,
                  @"error_filled",
                  MGNotificationToneError);
        return;
    }
    [MGUtils resolvePKForUsername:username
                        completion:^(NSString *pk, __unused NSString *fullName) {
                            if (pk.length > 0 && [MGUtils openInstagramProfileForUser:nil pk:pk username:username fromViewController:topMostController()]) {
                                MGFireClipboardHoldHaptic();
                                return;
                            }
                            MGNotify(kMGNotificationClipboardUsername,
                                      MGL(@"INTERFACE_EXPLORE_SEARCH_OPEN_CLIPBOARD_USERNAME_NOT_FOUND_TOAST"),
                                      [@"@" stringByAppendingString:username],
                                      @"error_filled",
                                      MGNotificationToneError);
                        }];
}

%group MGOpenLinkFromClipboardHooks

%hook IGTabBarController

- (void)_exploreButtonLongPressed:(id)gesture {
    // IG's own long-press recognizer fires here (opening search). Only act on the
    // gesture's initial recognition so we don't re-open on every update callback.
    BOOL began = YES;
    if ([gesture isKindOfClass:[UIGestureRecognizer class]]) {
        began = ([(UIGestureRecognizer *)gesture state] == UIGestureRecognizerStateBegan);
    }

    if (began && MGHandleExploreLongPressClipboard()) {
        return; // consumed: skip IG's search behavior
    }

    // A copied username is looked up before anything opens: a match goes straight
    // to the profile, a miss says so and opens IG's search as if MartyGram had not
    // been asked. Cancelling the lookup pill leaves everything closed.
    NSString *username = nil;
    if (began && [MGSearchTabClipboardHold() isEqualToString:MGDestinationClipboardLinkOrUsername])
        username = MGClipboardUsername(UIPasteboard.generalPasteboard.string);
    if (username.length == 0) {
        %orig;
        return;
    }

    MGLog(@"Interface", @"[MartyGram] Explore long-press: resolving clipboard username @%@", username);
    __weak UIGestureRecognizer *originalGesture = [gesture isKindOfClass:[UIGestureRecognizer class]] ? gesture : nil;
    [MGUtils resolvePKForUsername:username
                        completion:^(NSString *pk, __unused NSString *fullName) {
                            if (pk.length > 0 && [MGUtils openInstagramProfileForUser:nil pk:pk username:username fromViewController:topMostController()]) {
                                MGLog(@"Interface", @"[MartyGram] Explore long-press: opened profile @%@ (%@)", username, pk);
                                MGFireClipboardHoldHaptic();
                                return;
                            }
                            MGLog(@"Interface", @"[MartyGram] Explore long-press: no account for @%@, opening search", username);
                            MGNotify(kMGNotificationClipboardUsername,
                                      MGL(@"INTERFACE_EXPLORE_SEARCH_OPEN_CLIPBOARD_USERNAME_NOT_FOUND_TOAST"),
                                      [@"@" stringByAppendingString:username],
                                      @"error_filled",
                                      MGNotificationToneError);
                            MGReplayedLongPressGesture *replay = [[MGReplayedLongPressGesture alloc] initWithTarget:nil action:NULL];
                            replay.mg_original = originalGesture;
                            replay.mg_state = UIGestureRecognizerStateBegan;
                            %orig(replay);
                            replay.mg_state = UIGestureRecognizerStateEnded;
                            %orig(replay);
                        }];
}

%end

%end

// Always installed: the Search hold is read at the press, so choosing a
// clipboard hold for Search works without a restart.
extern "C" void MGInstallOpenLinkFromClipboardHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGOpenLinkFromClipboardHooks);
    });
}
