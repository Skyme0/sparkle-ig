#import "../../Utils.h"

%group MGVisualMsgModifierHooks

%hook IGDirectVisualMessage
- (NSInteger)viewMode {
    NSInteger mode = %orig;

    // * Modes *
    // 0 - View Once
    // 1 - Replayable

    if ([MGUtils getBoolPref:@"msgs_disable_view_once"]) {
        if (mode == 0) {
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
