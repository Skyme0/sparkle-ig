#import "../../InstagramHeaders.h"
#import "../../Utils.h"

// Remove suggested threads posts (carousel, under suggested posts in feed)
%group MGHideThreadsHooks

%hook BKBloksViewHelper
- (id)initWithObjectSet:(id)arg1 bloksData:(id)arg2 delegate:(id)arg3 {
    if ([MGUtils getBoolPref:@"feed_hide_suggested_threads"]) {
        MGLog(@"General", @"[MartyGram] Hiding threads posts");

        return nil;
    }

    return %orig;
}
%end

%end

void MGInstallHideThreadsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_hide_suggested_threads"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideThreadsHooks);
    });
}
