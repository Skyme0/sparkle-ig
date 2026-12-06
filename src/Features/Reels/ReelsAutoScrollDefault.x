#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "ReelsAutoScrollDefault.h"
#import <objc/runtime.h>

// Puts the reels auto scroll toggle into a chosen state once per controller, so it
// starts on or off every launch while the in-reels toggle keeps working for the
// rest of the session. Re-applies when the setting itself changes.

static const void *kMGAutoScrollAppliedModeKey = &kMGAutoScrollAppliedModeKey;

NSString *MGReelsAutoScrollEffectiveMode(void) {
    if ([MGUtils getBoolPref:@"reels_disable_scrolling"])
        return @"off";
    return [MGUtils getStringPref:@"reels_auto_scroll_default"] ?: @"default";
}

static void MGApplyReelsAutoScrollDefault(id controller) {
    if (!controller)
        return;

    NSString *mode = MGReelsAutoScrollEffectiveMode();
    BOOL enable;
    if ([mode isEqualToString:@"on"]) {
        enable = YES;
    } else if ([mode isEqualToString:@"off"]) {
        enable = NO;
    } else {
        return;
    }

    NSString *applied = objc_getAssociatedObject(controller, kMGAutoScrollAppliedModeKey);
    if ([applied isEqualToString:mode])
        return;
    objc_setAssociatedObject(controller, kMGAutoScrollAppliedModeKey, mode, OBJC_ASSOCIATION_COPY_NONATOMIC);

    if ([controller respondsToSelector:@selector(setUserEnabled:)]) {
        [controller setUserEnabled:enable];
    } else if ([controller respondsToSelector:@selector(setIsEnabled:)]) {
        [controller setIsEnabled:enable];
    } else {
        MGLog(@"Reels", @"Auto scroll controller has no known setter");
        return;
    }
    MGLog(@"Reels", @"Auto scroll default applied: %@", mode);
}

%group MGReelsAutoScrollDefaultHooks

%hook _TtC19IGSundialAutoScroll19IGSundialAutoScroll
- (id)initWith:(id)userDefaults launcherSet:(id)launcherSet {
    id result = %orig;
    MGApplyReelsAutoScrollDefault(result);
    return result;
}
%end

%hook IGUserSession
- (id)autoScrollController {
    id controller = %orig;
    MGApplyReelsAutoScrollDefault(controller);
    return controller;
}
%end

%end

void MGInstallReelsAutoScrollDefaultHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class autoScrollClass = objc_getClass("_TtC19IGSundialAutoScroll19IGSundialAutoScroll");
        if (!autoScrollClass) {
            MGLog(@"Reels", @"Auto scroll controller class missing");
            return;
        }
        %init(MGReelsAutoScrollDefaultHooks, _TtC19IGSundialAutoScroll19IGSundialAutoScroll = autoScrollClass);
    });
}
