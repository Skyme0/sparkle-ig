#import "MGStrings.h"
#import <UIKit/UIKit.h>

#import "../../Utils.h"
#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"

static NSString *const kMGInstantsConfirmReactionPref = @"instants_confirm_reaction";

static BOOL MGInstantsConfirmReactionEnabled(void) {
    return [MGUtils getBoolPref:kMGInstantsConfirmReactionPref];
}

static BOOL MGInstantsResponderChainContainsQuickSnap(UIResponder *responder) {
    UIResponder *current = responder;
    while (current) {
        if ([NSStringFromClass(current.class) containsString:@"QuickSnap"])
            return YES;
        current = current.nextResponder;
    }
    return NO;
}

static NSString *MGInstantsControlText(UIControl *control) {
    if (!control)
        return nil;
    id text = nil;
    @try {
        text = MGKVCObject(control, @"text");
    } @catch (__unused NSException *exception) {
    }
    if ([text isKindOfClass:NSString.class])
        return text;
    return control.accessibilityLabel;
}

static BOOL MGInstantsLooksLikeEmojiText(NSString *text) {
    if (text.length == 0 || text.length > 16)
        return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') ||
            (c >= 'A' && c <= 'Z') ||
            (c >= '0' && c <= '9')) {
            return NO;
        }
    }
    return YES;
}

%group MGInstantsReactionConfirmHooks

%hook IGBouncyTextButton
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    if (!sel_isEqual(action, @selector(didTapToReact:)) ||
        !MGInstantsConfirmReactionEnabled() ||
        !MGInstantsResponderChainContainsQuickSnap((UIResponder *)self) ||
        !MGInstantsLooksLikeEmojiText(MGInstantsControlText((UIControl *)self))) {
        %orig;
        return;
    }

    [MGUtils
        showConfirmation:^{
            %orig;
        }
                   title:MGL(@"INSTANTS_CONFIRMATION_CONFIRM_INSTANT_REACTION_TITLE")
                 message:MGL(@"INSTANTS_INSTANTS_REACTION_CONFIRM_REACT_INSTANT_CONFIRMATION_MESSAGE")];
}
%end

%end

extern "C" void MGInstallInstantsReactionConfirmHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGInstantsReactionConfirmHooks);
        MGLog(@"Instants", @"[MartyGram] Instants reaction confirm hooks installed");
    });
}
