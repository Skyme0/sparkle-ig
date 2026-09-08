#import "MGStrings.h"
#import "../../Utils.h"

%group MGFollowRequestConfirmHooks

%hook IGPendingRequestView
- (void)_onApproveButtonTapped {
    if ([MGUtils getBoolPref:@"msgs_confirm_follow_request"]) {
        MGLog(@"General", @"[MartyGram] Confirm follow request triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_FOLLOW_REQUEST_CONFIRM_CONFIRM_ACCEPT_REQUEST_TEXT")
                     message:MGL(@"MESSAGES_FOLLOW_REQUEST_CONFIRM_ACCEPT_FOLLOW_REQUEST_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
- (void)_onIgnoreButtonTapped {
    if ([MGUtils getBoolPref:@"msgs_confirm_follow_request"]) {
        MGLog(@"General", @"[MartyGram] Confirm follow request triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_FOLLOW_REQUEST_CONFIRM_CONFIRM_DECLINE_REQUEST_TEXT")
                     message:MGL(@"MESSAGES_FOLLOW_REQUEST_CONFIRM_DECLINE_FOLLOW_REQUEST_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%end

extern "C" void MGInstallFollowRequestConfirmHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_confirm_follow_request"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGFollowRequestConfirmHooks);
    });
}
