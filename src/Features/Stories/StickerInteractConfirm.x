#import "MGStrings.h"
#import "../../Utils.h"

%group MGStickerInteractConfirmHooks

%hook IGStoryViewerTapTarget
- (void)_didTap:(id)arg1 forEvent:(id)arg2 {
    if ([MGUtils getBoolPref:@"stories_confirm_sticker"]) {
        MGLog(@"General", @"[MartyGram] Confirm sticker interact triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_STICKER_INTERACTION_TITLE")
                     message:MGL(@"STORIES_STICKER_INTERACT_CONFIRM_INTERACT_STORY_STICKER_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%end

void MGInstallStickerInteractConfirmHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"stories_confirm_sticker"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGStickerInteractConfirmHooks);
    });
}
