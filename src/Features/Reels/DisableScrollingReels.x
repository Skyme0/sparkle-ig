#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

%group MGDisableScrollingReelsHooks

%hook IGUnifiedVideoCollectionView
- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"DisableScrollingReels.didMoveToWindow");

    if ([MGUtils getBoolPref:@"reels_disable_scrolling"]) {
        MGLog(@"General", @"[MartyGram] Disabling scrolling reels");

        self.scrollEnabled = false;
    }
}

- (void)setScrollEnabled:(BOOL)arg1 {
    if ([MGUtils getBoolPref:@"reels_disable_scrolling"]) {
        MGLog(@"General", @"[MartyGram] Disabling scrolling reels");

        return %orig(NO);
    }

    return %orig;
}
%end

// Disable auto-scrolling reels
%hook _TtC19IGSundialAutoScroll19IGSundialAutoScroll
- (void)setIsEnabled:(BOOL)enabled {
    if ([MGUtils getBoolPref:@"reels_disable_scrolling"]) {
        %orig(NO);
    } else {
        %orig(enabled);
    }
}

// 448+ made isEnabled computed; the user's choice goes through this setter.
- (void)setUserEnabled:(BOOL)enabled {
    %orig([MGUtils getBoolPref:@"reels_disable_scrolling"] ? NO : enabled);
}
%end

%end

void MGInstallDisableScrollingReelsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"reels_disable_scrolling"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableScrollingReelsHooks);
    });
}
