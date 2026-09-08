#import "../../InstagramHeaders.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Tweak.h"
#import "../../Utils.h"

static inline BOOL MGShouldBlockStoryAutoAdvance(void) {
    return [MGUtils getBoolPref:@"stories_stop_auto_advance"] && !MGForceStoryAutoAdvance;
}

%group MGDisableStorySeenHooks

%hook IGStoryViewerViewController
- (void)fullscreenSectionController:(id)arg1 didMarkItemAsSeen:(id)arg2 {
    (void)arg1;
    BOOL forcedStoryMatches = MGForceMarkStoryAsSeen;
    if (forcedStoryMatches && MGForcedStorySeenMediaPK.length > 0) {
        NSString *mediaPK = MGStoryMediaIdentifier(arg2);
        forcedStoryMatches = [mediaPK isEqualToString:MGForcedStorySeenMediaPK];
    }

    BOOL shouldBlockSeen = MGStoryManualSeenAppliesToContext(MGStoryContextFromMedia(arg2));
    if (shouldBlockSeen && !forcedStoryMatches) {
        MGLog(@"General", @"[MartyGram] Prevented automatic story seen marking");
        return;
    }

    %orig;
}
%end

%hook IGStoryFullscreenSectionController
- (void)storyPlayerMediaViewDidPlayToEnd:(id)arg1 {
    if (MGShouldBlockStoryAutoAdvance()) {
        return;
    }

    %orig;
}

- (void)advanceToNextReelForAutoScroll {
    if (MGShouldBlockStoryAutoAdvance()) {
        return;
    }

    %orig;
}
%end

%end

void MGInstallDisableStorySeenHooksIfNeeded(void) {
    if (![MGUtils getBoolPref:@"stories_manual_seen"] &&
        MGStoryManualSeenUserList(NO).count == 0 &&
        ![MGUtils getBoolPref:@"stories_stop_auto_advance"]) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableStorySeenHooks);
    });
}
