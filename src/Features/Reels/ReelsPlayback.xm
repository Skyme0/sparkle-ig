#import "MGStrings.h"
#import "../../Utils.h"

%group MGReelsPlaybackHooks

%hook IGSundialPlaybackControlsTestConfiguration
- (id)initWithLauncherSet:(id)set
                     tapToPauseEnabled:(_Bool)tapPauseEnabled
      combineSingleTapPlaybackControls:(_Bool)controls
        isVideoPreviewThumbnailEnabled:(_Bool)previewThumbEnabled
                minScrubberDurationSec:(long long)minSec
         seekResumeScrubberCooldownSec:(double)seekSec
          tapResumeScrubberCooldownSec:(double)tapSec
    persistentScrubberMinVideoDuration:(long long)duration
        isScrubberForShortVideoEnabled:(_Bool)shortScrubberEnabled {
    _Bool userTapPauseEnabled = tapPauseEnabled;
    if ([[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"pause"])
        userTapPauseEnabled = true;
    else if ([[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"mute"])
        userTapPauseEnabled = false;

    long long userMinSec = minSec;
    long long userDuration = duration;
    _Bool userShortScrubberEnabled = shortScrubberEnabled;
    if ([MGUtils getBoolPref:@"reels_show_scrubber"]) {
        userMinSec = 0;
        userDuration = 0;
        userShortScrubberEnabled = true;
    }

    return %orig(set, userTapPauseEnabled, controls, previewThumbEnabled, userMinSec, seekSec, tapSec, userDuration, userShortScrubberEnabled);
}
%end

%hook IGSundialFeedViewController
- (void)_refreshReelsWithParamsForNetworkRequest:(NSInteger)arg1 userDidPullToRefresh:(BOOL)arg2 {
    if ([MGUtils getBoolPref:@"reels_prevent_doom_scroll"] && arg2) {
        IGRefreshControl *_refreshControl = MSHookIvar<IGRefreshControl *>(self, "_refreshControl");
        [_refreshControl finishLoading];
        if ([self respondsToSelector:@selector(finishPullToRefreshLoading)]) {
            [self finishPullToRefreshLoading];
        }

        return;
    }

    if ([MGUtils getBoolPref:@"reels_confirm_refresh"] && arg2) {
        MGLog(@"General", @"[MartyGram] Reel refresh triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig(arg1, arg2);
            }
            cancelHandler:^(void) {
                IGRefreshControl *_refreshControl = MSHookIvar<IGRefreshControl *>(self, "_refreshControl");
                [_refreshControl finishLoading];
                if ([self respondsToSelector:@selector(finishPullToRefreshLoading)]) {
                    [self finishPullToRefreshLoading];
                }
            }
            title:MGL(@"REELS_REELS_PLAYBACK_CONFIRM_REELS_REFRESH_TEXT")
            message:MGL(@"REELS_REELS_PLAYBACK_REFRESH_REELS_FEED_CONFIRMATION_MESSAGE")];
    } else {
        return %orig(arg1, arg2);
    }
}

- (void)triggerRefreshFromTabTap {
    if ([MGUtils getBoolPref:@"reels_confirm_refresh"]) {
        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
               cancelHandler:nil
                       title:MGL(@"REELS_REELS_PLAYBACK_CONFIRM_REELS_REFRESH_TEXT")
                     message:MGL(@"REELS_REELS_PLAYBACK_REFRESH_REELS_FEED_CONFIRMATION_MESSAGE")];
    } else {
        %orig;
    }
}
%end

// * Disable volume/mute button triggering unmutes
%hook IGAudioStatusAnnouncer
- (void)_muteSwitchStateChanged:(id)changed {
    if (![MGUtils getBoolPref:@"reels_disable_auto_unmute"]) {
        %orig(changed);
    }
}
- (void)_didPressVolumeButton:(id)button {
    if (![MGUtils getBoolPref:@"reels_disable_auto_unmute"]) {
        %orig(button);
    }
}
- (void)_didUnplugHeadphones:(id)headphones {
    if (![MGUtils getBoolPref:@"reels_disable_auto_unmute"]) {
        %orig(headphones);
    }
}
%end

%end

extern "C" void MGInstallReelsPlaybackHooksIfNeeded(void) {
    BOOL shouldInstall = ![[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"default"] ||
                         [MGUtils getBoolPref:@"reels_show_scrubber"] ||
                         [MGUtils getBoolPref:@"reels_prevent_doom_scroll"] ||
                         [MGUtils getBoolPref:@"reels_confirm_refresh"] ||
                         [MGUtils getBoolPref:@"reels_disable_auto_unmute"];
    if (!shouldInstall)
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGReelsPlaybackHooks);
    });
}
