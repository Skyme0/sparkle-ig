#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../Utils.h"

%group MGVisualMsgModifierHooks

%hook IGDirectVisualMessage
- (NSInteger)viewMode {
    NSInteger mode = %orig;

    // * Modes *
    // 0 - View Once
    // 1 - Replayable

    if ([MGUtils getBoolPref:@"msgs_disable_view_once"]) {
        // A protected account's view-once media stays view-once — never upgrade
        // theirs to replayable, so their single-view intent is respected.
        if (mode == 0 && !MGIsProtectedUsername(MGUsernameFromMediaObject(self))) {
            mode = 1;

            MGLog(@"General", @"[MartyGram] Modifying visual message from read-once to replayable");
        }
    }

    return mode;
}
%end

%end

void MGInstallVisualMsgModifierHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_disable_view_once"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGVisualMsgModifierHooks);
    });
}
