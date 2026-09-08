#import "../../InstagramHeaders.h"
#import "../../Utils.h"

// Disable story data source
%group MGHideStoryTrayHooks

%hook IGMainStoryTrayDataSource
- (id)initWithUserSession:(id)arg1 {
    if ([MGUtils getBoolPref:@"feed_hide_stories_tray"]) {
        MGLog(@"General", @"[MartyGram] Hiding story tray");

        return nil;
    }

    return %orig;
}
%end

%end

void MGInstallHideStoryTrayHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_hide_stories_tray"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideStoryTrayHooks,
                       IGMainStoryTrayDataSource = MGResolveIGClass(@"IGMainStoryTrayDataSource.IGMainStoryTrayDataSource", @"IGMainStoryTrayDataSource"));
    });
}
