#import "../../InstagramHeaders.h"
#import "../../Utils.h"

// "Message Preview" (peek a DM thread from the inbox without sending read receipts)
// is an Instagram Plus feature. Overriding these classes allows unlocking it.
//
// These classes are Swift; their runtime names are the mangled _TtC form and do
// not exist on IG 410 (iOS 15) where Instagram Plus is absent, so %hook binds
// nothing there.

static inline BOOL MGUnlockMessagePreviewEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_unlock_preview"];
}

%group MGUnlockMessagePreviewHooks

// Demangled: IGConsumerSubsDirectChatPeeks.IGConsumerSubsDirectChatPeekEligibility
%hook _TtC29IGConsumerSubsDirectChatPeeks39IGConsumerSubsDirectChatPeekEligibility

+ (BOOL)isChatPeekFeatureEligibleWithLauncherSet:(id)set consumerSubsService:(id)service {
    if (MGUnlockMessagePreviewEnabled()) {
        return YES;
    }
    return %orig;
}

+ (BOOL)isUpsellEligibleWithLauncherSet:(id)set consumerSubsService:(id)service {
    if (MGUnlockMessagePreviewEnabled()) {
        return NO;
    }
    return %orig;
}

// IG 442 replaced the launcher set and service arguments with a single session argument. Older
// builds do not define this selector, so the hook binds nothing there.
+ (BOOL)isUpsellEligibleWithSession:(id)session {
    if (MGUnlockMessagePreviewEnabled()) {
        return NO;
    }
    return %orig;
}

+ (BOOL)isThreadEligibleForPreview:(id)preview {
    if (MGUnlockMessagePreviewEnabled()) {
        return YES;
    }
    return %orig;
}

%end

// Demangled: IGConsumerSubsDirectChatPeeks.IGConsumerSubsDirectChatPeekNuxHelper
%hook _TtC29IGConsumerSubsDirectChatPeeks37IGConsumerSubsDirectChatPeekNuxHelper

+ (BOOL)shouldShowNuxOnTapWithLauncherSet:(id)set userSession:(id)session {
    if (MGUnlockMessagePreviewEnabled()) {
        return NO;
    }
    return %orig;
}

%end

// Objective-C class managing direct inbox features
%hook IGDirectInboxFeatureManager

- (BOOL)_isChatPeekEligibleForThreadId:(id)threadId {
    if (MGUnlockMessagePreviewEnabled()) {
        return YES;
    }
    return %orig;
}

%end

%end

void MGInstallUnlockMessagePreviewHooksIfEnabled(void) {
    if (!MGUnlockMessagePreviewEnabled())
        return;

    // Check if the eligibility class exists in the current Instagram runtime
    if (NSClassFromString(@"_TtC29IGConsumerSubsDirectChatPeeks39IGConsumerSubsDirectChatPeekEligibility") == nil) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGUnlockMessagePreviewHooks);
    });
}
