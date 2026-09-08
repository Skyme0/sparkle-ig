#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../Tweak.h"
#import "../../Utils.h"

static inline BOOL MGUnlimitedReplayEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_manual_visual_seen"];
}

// A protected account's visual message always marks seen normally: never
// suppress the seen callback for a disappearing photo/video they sent, so they
// get the same "seen" receipt stock Instagram would give them.
static inline BOOL MGVisualMessageFromProtectedAccount(id visualMessage) {
    return MGIsProtectedUsername(MGUsernameFromMediaObject(visualMessage));
}

static inline BOOL MGShouldBlockDMStoryAutoAdvance(void) {
    return [MGUtils getBoolPref:@"msgs_stop_visual_auto_advance"];
}

static inline BOOL MGShouldPassThroughManualDirectSeen(id message) {
    return (message && MGPendingDirectVisualMessageToMarkSeen && message == MGPendingDirectVisualMessageToMarkSeen);
}

%group MGDisableDMStorySeenHooks

%hook IGDirectVisualMessageViewerEventHandler
- (void)visualMessageViewerController:(id)arg1 didBeginPlaybackForVisualMessage:(id)arg2 atIndex:(NSInteger)arg3 {
    if (!MGUnlimitedReplayEnabled() || MGVisualMessageFromProtectedAccount(arg2)) {
        return %orig;
    }

    if (MGShouldPassThroughManualDirectSeen(arg2)) {
        return %orig;
    }
}

- (void)visualMessageViewerController:(id)arg1 didEndPlaybackForVisualMessage:(id)arg2 atIndex:(NSInteger)arg3 mediaCurrentTime:(CGFloat)arg4 forNavType:(NSInteger)arg5 {
    if (!MGUnlimitedReplayEnabled() || MGVisualMessageFromProtectedAccount(arg2)) {
        return %orig;
    }

    if (MGShouldPassThroughManualDirectSeen(arg2)) {
        return %orig;
    }
}
%end

// The DM visual-message viewer shares the story player's playback pipeline, so it
// auto-advances to the next item (or dismisses) when the current media plays to
// end. Blocking that keeps the current visual message on screen; manual taps and
// the eye button still advance normally.
%hook IGDirectVisualMessageViewerController
- (void)storyPlayerMediaViewDidPlayToEnd:(id)arg1 {
    if (MGShouldBlockDMStoryAutoAdvance()) {
        return;
    }

    %orig;
}
%end

%end

void MGInstallDisableDMStorySeenHooksIfNeeded(void) {
    if (![MGUtils getBoolPref:@"msgs_manual_visual_seen"] &&
        ![MGUtils getBoolPref:@"msgs_stop_visual_auto_advance"]) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableDMStorySeenHooks);
    });
}
