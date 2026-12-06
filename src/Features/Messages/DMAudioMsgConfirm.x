#import "MGStrings.h"
#import <objc/runtime.h>
#import <substrate.h>

#import "../../Utils.h"

static NSString *const kMGDMVoiceMessageConfirmPref = @"msgs_confirm_voice_msg";

typedef void (*MGDMVoiceNoArgIMP)(id, SEL);
typedef void (*MGDMVoiceLegacyRecordedIMP)(id, SEL, id, id, id, double, long long);
typedef void (*MGDMVoiceRecordedIMP)(id, SEL, id, id, id, double, long long, id, id, long long);
typedef void (*MGDMVoicePreviewSendIMP)(id, SEL, id, id, double, long long, id, id);

static MGDMVoiceLegacyRecordedIMP orig_threadViewLegacyRecordedAudioClip = NULL;
static MGDMVoiceRecordedIMP orig_threadViewRecordedAudioClip = NULL;
static MGDMVoiceRecordedIMP orig_voiceControllerRecordedAudioClip = NULL;
static MGDMVoicePreviewSendIMP orig_voiceRecordPreviewDidTapSend = NULL;
static MGDMVoiceNoArgIMP orig_voiceRecordPreviewSendButton = NULL;
static MGDMVoiceNoArgIMP orig_aiVoiceCompactBarDidTapSend = NULL;

static BOOL sMGDMVoiceConfirmBypassing = NO;
static BOOL sMGDMVoiceConfirmVisible = NO;

static BOOL MGDMShouldConfirmVoiceMessage(void) {
    return [MGUtils getBoolPref:kMGDMVoiceMessageConfirmPref];
}

void MGDMConfirmVoiceMessageIfNeeded(void (^confirmBlock)(void), void (^cancelBlock)(void)) {
    if (sMGDMVoiceConfirmBypassing || !MGDMShouldConfirmVoiceMessage()) {
        if (confirmBlock)
            confirmBlock();
        return;
    }

    if (sMGDMVoiceConfirmVisible)
        return;

    sMGDMVoiceConfirmVisible = YES;
    MGLog(@"General", @"[MartyGram] DM audio message confirm triggered");
    [MGUtils
        showConfirmation:^{
            sMGDMVoiceConfirmVisible = NO;
            sMGDMVoiceConfirmBypassing = YES;
            if (confirmBlock)
                confirmBlock();
            sMGDMVoiceConfirmBypassing = NO;
        }
        cancelHandler:^{
            sMGDMVoiceConfirmVisible = NO;
            if (cancelBlock)
                cancelBlock();
        }
        title:MGL(@"MESSAGES_DMAUDIO_MSG_CONFIRM_CONFIRM_SENDING_VOICE_MESSAGE")
        message:MGL(@"MESSAGES_DMAUDIO_MSG_CONFIRM_SEND_VOICE_MESSAGE_CONFIRMATION_MESSAGE")];
}

static void MGDMConfirmVoiceMessage(void (^confirmBlock)(void)) {
    MGDMConfirmVoiceMessageIfNeeded(confirmBlock, nil);
}

static void replaced_threadViewLegacyRecordedAudioClip(id self, SEL _cmd, id controller, id url, id waveform, double duration, long long entryPoint) {
    MGDMConfirmVoiceMessage(^{
        if (orig_threadViewLegacyRecordedAudioClip) {
            orig_threadViewLegacyRecordedAudioClip(self, _cmd, controller, url, waveform, duration, entryPoint);
        }
    });
}

static void replaced_threadViewRecordedAudioClip(id self, SEL _cmd, id controller, id url, id waveform, double duration, long long entryPoint, id aiVoiceEffectApplied, id aiVoiceEffectType, long long sendButtonTypeTapped) {
    MGDMConfirmVoiceMessage(^{
        if (orig_threadViewRecordedAudioClip) {
            orig_threadViewRecordedAudioClip(self, _cmd, controller, url, waveform, duration, entryPoint, aiVoiceEffectApplied, aiVoiceEffectType, sendButtonTypeTapped);
        }
    });
}

static void replaced_voiceControllerRecordedAudioClip(id self, SEL _cmd, id controller, id url, id waveform, double duration, long long entryPoint, id aiVoiceEffectApplied, id aiVoiceEffectType, long long sendButtonTypeTapped) {
    MGDMConfirmVoiceMessage(^{
        if (orig_voiceControllerRecordedAudioClip) {
            orig_voiceControllerRecordedAudioClip(self, _cmd, controller, url, waveform, duration, entryPoint, aiVoiceEffectApplied, aiVoiceEffectType, sendButtonTypeTapped);
        }
    });
}

static void replaced_voiceRecordPreviewDidTapSend(id self, SEL _cmd, id url, id waveform, double duration, long long entryPoint, id aiVoiceEffectApplied, id aiVoiceEffectType) {
    MGDMConfirmVoiceMessage(^{
        if (orig_voiceRecordPreviewDidTapSend) {
            orig_voiceRecordPreviewDidTapSend(self, _cmd, url, waveform, duration, entryPoint, aiVoiceEffectApplied, aiVoiceEffectType);
        }
    });
}

static void replaced_voiceRecordPreviewSendButton(id self, SEL _cmd) {
    MGDMConfirmVoiceMessage(^{
        if (orig_voiceRecordPreviewSendButton) {
            orig_voiceRecordPreviewSendButton(self, _cmd);
        }
    });
}

static void replaced_aiVoiceCompactBarDidTapSend(id self, SEL _cmd) {
    MGDMConfirmVoiceMessage(^{
        if (orig_aiVoiceCompactBarDidTapSend) {
            orig_aiVoiceCompactBarDidTapSend(self, _cmd);
        }
    });
}

static void MGHookDMVoiceInstanceMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    if (!cls || !class_getInstanceMethod(cls, selector))
        return;

    MSHookMessageEx(cls, selector, replacement, original);
}

void MGInstallDMAudioMsgConfirmHooksIfEnabled(void) {
    if (!MGDMShouldConfirmVoiceMessage())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGHookDMVoiceInstanceMethod("IGDirectThreadViewController",
                                     @selector(voiceRecordViewController:didRecordAudioClipWithURL:waveform:duration:entryPoint:),
                                     (IMP)replaced_threadViewLegacyRecordedAudioClip,
                                     (IMP *)&orig_threadViewLegacyRecordedAudioClip);
        MGHookDMVoiceInstanceMethod("IGDirectThreadViewController",
                                     @selector(voiceRecordViewController:didRecordAudioClipWithURL:waveform:duration:entryPoint:aiVoiceEffectApplied:aiVoiceEffectType:sendButtonTypeTapped:),
                                     (IMP)replaced_threadViewRecordedAudioClip,
                                     (IMP *)&orig_threadViewRecordedAudioClip);
        MGHookDMVoiceInstanceMethod("IGDirectThreadViewVoiceController",
                                     @selector(voiceRecordViewController:didRecordAudioClipWithURL:waveform:duration:entryPoint:aiVoiceEffectApplied:aiVoiceEffectType:sendButtonTypeTapped:),
                                     (IMP)replaced_voiceControllerRecordedAudioClip,
                                     (IMP *)&orig_voiceControllerRecordedAudioClip);
        MGHookDMVoiceInstanceMethod("_TtC24IGDirectVoiceRecordingUI33IGDirectVoiceRecordViewController",
                                     @selector(voiceRecordPreviewContentViewControllerDidTapSendWithUrl:waveform:duration:entryPoint:aiVoiceEffectApplied:aiVoiceEffectType:),
                                     (IMP)replaced_voiceRecordPreviewDidTapSend,
                                     (IMP *)&orig_voiceRecordPreviewDidTapSend);
        MGHookDMVoiceInstanceMethod("_TtC29IGDirectVoiceRecordingPreview40IGDirectVoiceRecordPreviewViewController",
                                     @selector(didTapSendButton),
                                     (IMP)replaced_voiceRecordPreviewSendButton,
                                     (IMP *)&orig_voiceRecordPreviewSendButton);
        MGHookDMVoiceInstanceMethod("_TtC20IGDirectAIVoiceUIKitP33_5754F7617E0D924F9A84EFA352BBD29A21CompactBarContentView",
                                     @selector(didTapSend),
                                     (IMP)replaced_aiVoiceCompactBarDidTapSend,
                                     (IMP *)&orig_aiVoiceCompactBarDidTapSend);
    });
}
