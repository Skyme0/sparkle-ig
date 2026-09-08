#import "MGStrings.h"
#import "../../Utils.h"

#ifdef __cplusplus
extern "C" {
#endif
void MGMarkDirectThreadSeenAfterReaction(id source);
#ifdef __cplusplus
}
#endif

#pragma mark - Hook group

%group MGDMInteractionConfirmHooks

// ─── Double-tap like ────────────────────────────────────────────────

%hook IGDirectMessageSectionController

- (void)messageCellDidDoubleTap:(id)cell {
    if (![MGUtils getBoolPref:@"msgs_confirm_double_tap"]) {
        %orig;
        MGMarkDirectThreadSeenAfterReaction(self);
        return;
    }

    [MGUtils
        showConfirmation:^{
            %orig;
            MGMarkDirectThreadSeenAfterReaction(self);
        }
                   title:MGL(@"MESSAGES_DMINTERACTION_CONFIRM_CONFIRM_MESSAGE_DOUBLE_TAP_MESSAGE")
                 message:MGL(@"MESSAGES_DMINTERACTION_CONFIRM_DOUBLE_TAP_MESSAGE_CONFIRMATION_MESSAGE")];
}

%end

// ─── Emoji reaction picker ──────────────────────────────────────────
// When the user long-presses a message and picks an emoji, the call
// chain is:
//
//   IGDirectMessageReactionSelectionViewController
//       -reactionContainerView:didSelectEmojiAtIndex:       ← we hook HERE
//           → internally delegates to IGDirectMessageReactionController
//               -messageReactionSelectionViewController:didToggleEmoji:...
//
// We ONLY hook the picker VC entry point. Hooking the delegate too
// causes a double-prompt because %orig on the picker method cascades
// into the delegate.

%hook IGDirectMessageReactionSelectionViewController

- (void)reactionContainerView:(id)containerView didSelectEmojiAtIndex:(NSInteger)index {
    if (![MGUtils getBoolPref:@"msgs_confirm_reaction"]) {
        %orig;
        MGMarkDirectThreadSeenAfterReaction(self);
        return;
    }

    [MGUtils
        showConfirmation:^{
            %orig;
            MGMarkDirectThreadSeenAfterReaction(self);
        }
                   title:MGL(@"MESSAGES_DMINTERACTION_CONFIRM_CONFIRM_MESSAGE_REACTION_MESSAGE")
                 message:MGL(@"MESSAGES_DMINTERACTION_CONFIRM_REACT_MESSAGE_CONFIRMATION_MESSAGE")];
}

%end

%end // group MGDMInteractionConfirmHooks

#pragma mark - Entry point

extern "C" void MGInstallDMInteractionConfirmHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDMInteractionConfirmHooks);
    });
}
