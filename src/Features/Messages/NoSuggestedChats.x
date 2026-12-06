#import "../../InstagramHeaders.h"
#import "../../Utils.h"

// Channels dms tab (header)
%group MGNoSuggestedChatsHooks

%hook IGDirectInboxHeaderSectionController
- (id)viewModel {
    if ([[%orig title] isEqualToString:@"Suggested"]) {

        if ([MGUtils getBoolPref:@"msgs_hide_suggested_chats"]) {
            MGLog(@"General", @"[MartyGram] Hiding suggested chats (header: channels tab)");

            return nil;
        }
    }

    return %orig;
}
%end

%end

void MGInstallNoSuggestedChatsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_hide_suggested_chats"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGNoSuggestedChatsHooks,
                       IGDirectInboxHeaderSectionController = MGResolveIGClass(@"IGDirectInboxViewControllerSwift.IGDirectInboxHeaderSectionController", @"IGDirectInboxHeaderSectionController"));
    });
}
