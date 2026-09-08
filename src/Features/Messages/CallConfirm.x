#import "../../Utils.h"
#import "MGStrings.h"

static NSString *const kMGAudioCallConfirmKey = @"msgs_confirm_audio_call";
static NSString *const kMGVideoCallConfirmKey = @"msgs_confirm_video_call";

static BOOL MGShouldConfirmCall(NSString *key) {
    return [MGUtils getBoolPref:key];
}

%group MGCallConfirmHooks

%hook IGDirectThreadCallButtonsCoordinator
// Voice Call
- (void)_didTapAudioButton {
    if (MGShouldConfirmCall(kMGAudioCallConfirmKey)) {
        MGLog(@"General", @"[MartyGram] Call confirm triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_AUDIO_CALL_TITLE")
                     message:MGL(@"MESSAGES_CALL_CONFIRM_START_AUDIO_CALL_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}

- (void)_didTapAudioButton:(id)arg1 {
    if (MGShouldConfirmCall(kMGAudioCallConfirmKey)) {
        MGLog(@"General", @"[MartyGram] Call confirm triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_AUDIO_CALL_TITLE")
                     message:MGL(@"MESSAGES_CALL_CONFIRM_START_AUDIO_CALL_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}

// Video Call
- (void)_didTapVideoButton {
    if (MGShouldConfirmCall(kMGVideoCallConfirmKey)) {
        MGLog(@"General", @"[MartyGram] Call confirm triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VIDEO_CALL_TITLE")
                     message:MGL(@"MESSAGES_CALL_CONFIRM_START_VIDEO_CALL_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}

- (void)_didTapVideoButton:(id)arg1 {
    if (MGShouldConfirmCall(kMGVideoCallConfirmKey)) {
        MGLog(@"General", @"[MartyGram] Call confirm triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VIDEO_CALL_TITLE")
                     message:MGL(@"MESSAGES_CALL_CONFIRM_START_VIDEO_CALL_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%end

void MGInstallCallConfirmHooksIfEnabled(void) {
    if (!MGShouldConfirmCall(kMGAudioCallConfirmKey) && !MGShouldConfirmCall(kMGVideoCallConfirmKey))
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGCallConfirmHooks);
    });
}
