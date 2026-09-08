#import "../../InstagramHeaders.h"
#import "MGStrings.h"
#import "../../Utils.h"

%group MGChangeThemeConfirmHooks

%hook IGDirectThreadThemePickerViewController
- (void)themeNewPickerSectionController:(id)arg1 didSelectTheme:(id)arg2 atIndex:(NSInteger)arg3 {
    if ([MGUtils getBoolPref:@"msgs_confirm_theme_change"]) {
        MGLog(@"General", @"[MartyGram] Confirm change direct theme triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_CONFIRM_CHANGE_CHAT_THEME_TEXT")
                     message:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_APPLY_THEME_CHAT_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
- (void)themePickerSectionController:(id)arg1 didSelectThemeId:(id)arg2 {
    if ([MGUtils getBoolPref:@"msgs_confirm_theme_change"]) {
        MGLog(@"General", @"[MartyGram] Confirm change direct theme triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_CONFIRM_CHANGE_CHAT_THEME_TEXT")
                     message:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_APPLY_THEME_CHAT_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%hook IGDirectThreadThemeKitSwift.IGDirectThreadThemePreviewController
- (void)primaryButtonTapped {
    if ([MGUtils getBoolPref:@"msgs_confirm_theme_change"]) {
        MGLog(@"General", @"[MartyGram] Confirm change direct theme triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
            }
                       title:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_CONFIRM_CHANGE_CHAT_THEME_TEXT")
                     message:MGL(@"MESSAGES_CHANGE_THEME_CONFIRM_APPLY_THEME_CHAT_CONFIRMATION_MESSAGE")];
    } else {
        return %orig;
    }
}
%end

%end

void MGInstallChangeThemeConfirmHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_confirm_theme_change"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGChangeThemeConfirmHooks);
    });
}
