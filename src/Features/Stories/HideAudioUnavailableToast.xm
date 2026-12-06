#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Utils.h"

extern "C" void MSHookMessageEx(Class cls, SEL sel, IMP replacement, IMP *result);

static NSString *const kMGHideAudioUnavailableToastPreferenceKey = @"stories_hide_audio_unavailable_toast";
static NSString *const kMGAudioUnavailableToastIdentifier = @"audio-go-dark-toast";

static BOOL MGShouldHideAudioUnavailableToastModel(id model) {
    if (![MGUtils getBoolPref:kMGHideAudioUnavailableToastPreferenceKey] || !model)
        return NO;

    SEL identifierSelector = NSSelectorFromString(@"identifier");
    if (![model respondsToSelector:identifierSelector])
        return NO;

    id identifier = ((id (*)(id, SEL))objc_msgSend)(model, identifierSelector);
    return [identifier isKindOfClass:[NSString class]] && [identifier isEqualToString:kMGAudioUnavailableToastIdentifier];
}

static void (*MGOriginalShowActionableToast)(id, SEL, id, id, BOOL, double, long long, unsigned long long, unsigned long long, id, id, id, id) = NULL;
static void MGShowActionableToast(id self,
                                   SEL selector,
                                   id model,
                                   id presentationContext,
                                   BOOL animated,
                                   double duration,
                                   long long priority,
                                   unsigned long long origin,
                                   unsigned long long toastType,
                                   id tapAction,
                                   id tapToastAction,
                                   id presentedHandler,
                                   id dismissedHandler) {
    if (MGShouldHideAudioUnavailableToastModel(model))
        return;

    if (MGOriginalShowActionableToast) {
        MGOriginalShowActionableToast(self,
                                       selector,
                                       model,
                                       presentationContext,
                                       animated,
                                       duration,
                                       priority,
                                       origin,
                                       toastType,
                                       tapAction,
                                       tapToastAction,
                                       presentedHandler,
                                       dismissedHandler);
    }
}

static void (*MGOriginalShowStoryAudioUnavailableToast)(id, SEL) = NULL;
static void MGShowStoryAudioUnavailableToast(id self, SEL selector) {
    if ([MGUtils getBoolPref:kMGHideAudioUnavailableToastPreferenceKey])
        return;

    if (MGOriginalShowStoryAudioUnavailableToast)
        MGOriginalShowStoryAudioUnavailableToast(self, selector);
}

static void (*MGOriginalPresentAudioUnavailableToast)(id, SEL, id) = NULL;
static void MGPresentAudioUnavailableToast(id self, SEL selector, id media) {
    if ([MGUtils getBoolPref:kMGHideAudioUnavailableToastPreferenceKey])
        return;

    if (MGOriginalPresentAudioUnavailableToast)
        MGOriginalPresentAudioUnavailableToast(self, selector, media);
}

static BOOL MGHookAudioUnavailableToastMethod(const char *className,
                                                SEL selector,
                                                IMP replacement,
                                                IMP *original) {
    Class cls = objc_getClass(className);
    if (!cls || !class_getInstanceMethod(cls, selector))
        return NO;

    MSHookMessageEx(cls, selector, replacement, original);
    return YES;
}

extern "C" void MGInstallHideAudioUnavailableToastHooksIfEnabled(void) {
    // Install independently of the current value because this preference may
    // be account-scoped and is safe to re-check whenever Instagram presents it.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BOOL installedCurrentStory = MGHookAudioUnavailableToastMethod("_TtC30IGStorySectionAudioCoordinator30IGStorySectionAudioCoordinator",
                                                                         NSSelectorFromString(@"showAudioUnavailableToast"),
                                                                         (IMP)MGShowStoryAudioUnavailableToast,
                                                                         (IMP *)&MGOriginalShowStoryAudioUnavailableToast);
        BOOL installedLegacySundial = MGHookAudioUnavailableToastMethod("IGSundialViewerInteractionCoordinator",
                                                                         NSSelectorFromString(@"presentAudioUnavailableToastFor:"),
                                                                         (IMP)MGPresentAudioUnavailableToast,
                                                                         (IMP *)&MGOriginalPresentAudioUnavailableToast);
        // Older Instagram builds funnel actionable toasts through the presenter
        // itself; newer ones delegate to a concrete presenter and leave the
        // original class as a dispatcher without the method. Try both.
        SEL showAlertSelector = NSSelectorFromString(@"_showAlertWithViewModel:presentationContext:isAnimated:animationDuration:presentationPriority:origin:toastType:tapActionBlock:tapToastBlock:presentedHandler:dismissedHandler:");
        BOOL installedActionablePresenter = MGHookAudioUnavailableToastMethod("IGActionableConfirmationToastPresenter",
                                                                               showAlertSelector,
                                                                               (IMP)MGShowActionableToast,
                                                                               (IMP *)&MGOriginalShowActionableToast);
        if (!installedActionablePresenter)
            installedActionablePresenter = MGHookAudioUnavailableToastMethod("IGActionableConfirmationToastConcretePresenter",
                                                                              showAlertSelector,
                                                                              (IMP)MGShowActionableToast,
                                                                              (IMP *)&MGOriginalShowActionableToast);

        MGLog(@"Stories", @"Audio unavailable toast hooks installed currentStory=%@ legacySundial=%@ actionablePresenter=%@",
               installedCurrentStory ? @"YES" : @"NO",
               installedLegacySundial ? @"YES" : @"NO",
               installedActionablePresenter ? @"YES" : @"NO");
    });
}
