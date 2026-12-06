#import "MGStrings.h"
#import "../../Utils.h"

%group MGPostCommentConfirmHooks

%hook IGCommentComposer.IGCommentComposerController
- (void)onSendButtonTap {
    if ([MGUtils getBoolPref:@"feed_confirm_post_comment"]) {
        MGLog(@"General", @"[MartyGram] Confirm post comment triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"FEED_POST_COMMENT_CONFIRM_CONFIRM_COMMENT_POST_TEXT")
                     message:MGL(@"FEED_POST_COMMENT_CONFIRM_POST_COMMENT_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%end

void MGInstallPostCommentConfirmHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_confirm_post_comment"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGPostCommentConfirmHooks);
    });
}
