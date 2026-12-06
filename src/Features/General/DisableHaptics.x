#import "../../Utils.h"

%group MGDisableHapticsHooks

%hook UIImpactFeedbackGenerator
- (void)impactOccurred {
    if (![MGUtils getBoolPref:@"general_disable_haptics"])
        %orig;
}
- (void)impactOccurredWithIntensity:(CGFloat)intensity {
    if (![MGUtils getBoolPref:@"general_disable_haptics"])
        %orig(intensity);
}
%end

%hook UINotificationFeedbackGenerator
- (void)notificationOccurred:(UINotificationFeedbackType)notificationType {
    if (![MGUtils getBoolPref:@"general_disable_haptics"])
        %orig(notificationType);
}
%end

%hook UISelectionFeedbackGenerator
- (void)selectionChanged {
    if (![MGUtils getBoolPref:@"general_disable_haptics"])
        %orig;
}
%end

%hook CHHapticEngine
- (BOOL)startAndReturnError:(NSError **)outError {
    if (![MGUtils getBoolPref:@"general_disable_haptics"]) {
        return %orig(outError);
    } else {
        return NO;
    }
}
%end

%end

void MGInstallDisableHapticsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"general_disable_haptics"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableHapticsHooks);
    });
}
