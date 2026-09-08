// Hide story midcards — the interstitial "Recommended for you" / suggested-user
// (SU) and "Add Yours" (AY) promo cards Instagram injects into the stories tray.
//
// IGStoriesMidcardsController fetches these units. We short-circuit the fetch and
// the two eligibility checks so no midcard is ever produced. Hooks are installed
// at dylib load (%ctor) — the first fetch can fire very early with the feed, so a
// staged surface installer risks being too late. Each method re-checks the pref
// at call time, so the toggle takes effect without a restart.
//
// The controller class only exists on modern IG (435+/436+); on 410 the stories
// midcard architecture is different, so the class guard makes this a clean no-op.

#import "../../InstagramHeaders.h"
#import "../../Utils.h"

%group MGHideStoryMidcardsHooks

%hook IGStoriesMidcardsController

- (void)fetchMidcards {
    if ([MGUtils getBoolPref:@"stories_hide_join_trending"])
        return;
    %orig;
}

- (BOOL)_isEligibleForAYPromo {
    if ([MGUtils getBoolPref:@"stories_hide_join_trending"])
        return NO;
    return %orig;
}

- (BOOL)_isEligibleForSUMidcard {
    if ([MGUtils getBoolPref:@"stories_hide_join_trending"])
        return NO;
    return %orig;
}

%end

%end // group MGHideStoryMidcardsHooks

%ctor {
    if (NSClassFromString(@"IGStoriesMidcardsController")) {
        %init(MGHideStoryMidcardsHooks);
    }
}
