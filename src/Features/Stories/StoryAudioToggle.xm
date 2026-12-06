#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../App/MGPerfMeter.h"
#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/Stories/MGStoryButtonPlacement.h"
#import "../../Shared/Stories/MGStoryDynamicRange.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"
#import "StoryAudioToggle.h"

NSNotificationName const MGStoryAudioTogglePreferenceDidChangeNotification = @"MGStoryAudioTogglePreferenceDidChangeNotification";

static NSString *const kMGStoryAudioTogglePreferenceKey = @"stories_audio_toggle";
static NSInteger const kMGStoryAudioButtonTag = 926004;
static CGFloat const kMGStoryAudioButtonSize = 44.0;
static void *kMGStoryAudioFooterObserverContext = &kMGStoryAudioFooterObserverContext;
static const void *kMGStoryAudioObservedFooterAssocKey = &kMGStoryAudioObservedFooterAssocKey;
static const void *kMGStoryAudioHasFooterObserverAssocKey = &kMGStoryAudioHasFooterObserverAssocKey;
static const void *kMGStoryAudioLastIconStateAssocKey = &kMGStoryAudioLastIconStateAssocKey;
static const void *kMGStoryAudioAvailabilityAssocKey = &kMGStoryAudioAvailabilityAssocKey;
static void *kMGStoryAudioVolumeObserverContext = &kMGStoryAudioVolumeObserverContext;
static long long const kMGStoryAudioUserToggleReason = 1;
static long long const kMGStoryAudioAnnouncerBroadcastReason = 0;

extern "C" void MSHookMessageEx(Class cls, SEL sel, IMP replacement, IMP *result);

typedef NS_ENUM(NSInteger, MGStoryAudioAvailability) {
    MGStoryAudioAvailabilityUnknown = 0,
    MGStoryAudioAvailabilityUnavailable,
    MGStoryAudioAvailabilityAvailable,
};

typedef NS_ENUM(NSInteger, MGStoryAudioIconState) {
    MGStoryAudioIconStatePlaying = 0,
    MGStoryAudioIconStateMuted,
    MGStoryAudioIconStateNoVolume,
};

static void MGStoryAudioRefreshAllOverlays(void);
static void MGStoryAudioInstallButton(UIView *overlayView);
static BOOL MGStoryAudioSystemVolumeIsZero(void);
static BOOL MGStoryAudioReadEnabled(UIView *overlayView);

static __weak UIViewController *sMGStoryAudioActiveViewer = nil;
static __weak id sMGStoryAudioScopedAnnouncer = nil;
static BOOL sMGStoryAudioHasCapturedGlobalState = NO;
static BOOL sMGStoryAudioCapturedGlobalEnabled = NO;
static BOOL sMGStoryAudioHasCapturedStickyState = NO;
static long long sMGStoryAudioCapturedStickyState = 0;
static BOOL sMGStoryAudioDidOverrideGlobalState = NO;

static BOOL MGStoryAudioReadBoolIvar(id object, const char *name, BOOL *value) {
    Ivar ivar = object ? class_getInstanceVariable([object class], name) : NULL;
    if (!ivar || !value)
        return NO;
    ptrdiff_t offset = ivar_getOffset(ivar);
    *value = *(BOOL *)((uint8_t *)(__bridge void *)object + offset);
    return YES;
}

static BOOL MGStoryAudioWriteBoolIvar(id object, const char *name, BOOL value) {
    Ivar ivar = object ? class_getInstanceVariable([object class], name) : NULL;
    if (!ivar)
        return NO;
    ptrdiff_t offset = ivar_getOffset(ivar);
    *(BOOL *)((uint8_t *)(__bridge void *)object + offset) = value;
    return YES;
}

static BOOL MGStoryAudioReadIntegerIvar(id object, const char *name, long long *value) {
    Ivar ivar = object ? class_getInstanceVariable([object class], name) : NULL;
    if (!ivar || !value)
        return NO;
    ptrdiff_t offset = ivar_getOffset(ivar);
    *value = *(long long *)((uint8_t *)(__bridge void *)object + offset);
    return YES;
}

static BOOL MGStoryAudioWriteIntegerIvar(id object, const char *name, long long value) {
    Ivar ivar = object ? class_getInstanceVariable([object class], name) : NULL;
    if (!ivar)
        return NO;
    ptrdiff_t offset = ivar_getOffset(ivar);
    *(long long *)((uint8_t *)(__bridge void *)object + offset) = value;
    return YES;
}

static id MGStoryAudioGlobalAnnouncer(void) {
    Class announcerClass = NSClassFromString(@"IGAudioStatusAnnouncer");
    SEL sharedSelector = @selector(sharedInstance);
    if (![announcerClass respondsToSelector:sharedSelector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(announcerClass, sharedSelector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL MGStoryAudioGlobalEnabled(id announcer, BOOL *enabled) {
    // Snapshot the same backing state that the scoped override mutates. The
    // sound-behavior query can report a computed default that differs from the
    // currently mounted feed/story players, which would restore the wrong state.
    if (MGStoryAudioReadBoolIvar(announcer, "_audioEnabled", enabled))
        return YES;

    SEL selector = @selector(isAudioEnabledForSoundBehavior:);
    if ([announcer respondsToSelector:selector]) {
        @try {
            *enabled = ((BOOL (*)(id, SEL, long long))objc_msgSend)(announcer, selector, 1);
            return YES;
        } @catch (__unused NSException *exception) {
        }
    }
    return NO;
}

static void MGStoryAudioBroadcastGlobalState(id announcer, BOOL enabled) {
    SEL selector = @selector(audioStatusDidChangeIsAudioEnabled:forReason:);
    for (const char *ivarName : { "_announcerForDefaultBehaviors", "_announcerForIgnoreUserPreferenceAndMatchDeviceState" }) {
        id subAnnouncer = [MGUtils getIvarForObj:announcer name:ivarName];
        if (![subAnnouncer respondsToSelector:selector])
            continue;
        @try {
            ((void (*)(id, SEL, BOOL, long long))objc_msgSend)(subAnnouncer,
                                                              selector,
                                                              enabled,
                                                              kMGStoryAudioAnnouncerBroadcastReason);
        } @catch (__unused NSException *exception) {
        }
    }
}

static void MGStoryAudioEndScopedSession(UIViewController *viewerController);

static void MGStoryAudioBeginScopedSession(UIViewController *viewerController) {
    if (!viewerController || ![MGUtils getBoolPref:kMGStoryAudioTogglePreferenceKey])
        return;
    if (sMGStoryAudioHasCapturedGlobalState && sMGStoryAudioActiveViewer == viewerController)
        return;
    if (sMGStoryAudioHasCapturedGlobalState)
        MGStoryAudioEndScopedSession(sMGStoryAudioActiveViewer);

    id announcer = MGStoryAudioGlobalAnnouncer();
    BOOL enabled = NO;
    if (!announcer || !MGStoryAudioGlobalEnabled(announcer, &enabled))
        return;

    sMGStoryAudioActiveViewer = viewerController;
    sMGStoryAudioScopedAnnouncer = announcer;
    sMGStoryAudioHasCapturedGlobalState = YES;
    sMGStoryAudioCapturedGlobalEnabled = enabled;
    sMGStoryAudioHasCapturedStickyState = MGStoryAudioReadIntegerIvar(announcer,
                                                                        "_stickySoundState",
                                                                        &sMGStoryAudioCapturedStickyState);
    sMGStoryAudioDidOverrideGlobalState = NO;
}

static BOOL MGStoryAudioSetScopedGlobalState(UIView *overlayView, BOOL enabled) {
    if (!sMGStoryAudioHasCapturedGlobalState) {
        UIViewController *viewerController = [MGUtils nearestViewControllerForView:overlayView];
        MGStoryAudioBeginScopedSession(viewerController);
    }
    if (!sMGStoryAudioHasCapturedGlobalState)
        return NO;

    id announcer = sMGStoryAudioScopedAnnouncer;
    if (!announcer || !MGStoryAudioWriteBoolIvar(announcer, "_audioEnabled", enabled))
        return NO;

    MGStoryAudioWriteIntegerIvar(announcer, "_stickySoundState", enabled ? 2 : 1);
    sMGStoryAudioDidOverrideGlobalState = YES;
    MGStoryAudioBroadcastGlobalState(announcer, enabled);
    return MGStoryAudioReadEnabled(overlayView) == enabled;
}

static void MGStoryAudioEndScopedSession(UIViewController *viewerController) {
    if (!sMGStoryAudioHasCapturedGlobalState ||
        (viewerController && sMGStoryAudioActiveViewer && viewerController != sMGStoryAudioActiveViewer)) {
        return;
    }

    id announcer = sMGStoryAudioScopedAnnouncer;
    if (sMGStoryAudioDidOverrideGlobalState && announcer) {
        BOOL wroteEnabled = MGStoryAudioWriteBoolIvar(announcer,
                                                       "_audioEnabled",
                                                       sMGStoryAudioCapturedGlobalEnabled);
        if (sMGStoryAudioHasCapturedStickyState) {
            MGStoryAudioWriteIntegerIvar(announcer,
                                          "_stickySoundState",
                                          sMGStoryAudioCapturedStickyState);
        }
        if (wroteEnabled)
            MGStoryAudioBroadcastGlobalState(announcer, sMGStoryAudioCapturedGlobalEnabled);
    }

    sMGStoryAudioActiveViewer = nil;
    sMGStoryAudioScopedAnnouncer = nil;
    sMGStoryAudioHasCapturedGlobalState = NO;
    sMGStoryAudioHasCapturedStickyState = NO;
    sMGStoryAudioDidOverrideGlobalState = NO;
}

static void MGStoryAudioUpdateCapturedGlobalStateForExternalChange(id announcer) {
    if (!sMGStoryAudioHasCapturedGlobalState || !sMGStoryAudioDidOverrideGlobalState ||
        !announcer || announcer != sMGStoryAudioScopedAnnouncer) {
        return;
    }

    BOOL enabled = NO;
    if (!MGStoryAudioGlobalEnabled(announcer, &enabled))
        return;
    sMGStoryAudioCapturedGlobalEnabled = enabled;
    sMGStoryAudioHasCapturedStickyState = MGStoryAudioReadIntegerIvar(announcer,
                                                                        "_stickySoundState",
                                                                        &sMGStoryAudioCapturedStickyState);
}

static NSHashTable<UIView *> *MGStoryAudioLiveOverlays(void) {
    static NSHashTable<UIView *> *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

static id MGStoryAudioObjectForSelector(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSNumber *MGStoryAudioBoolForSelector(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    const char *returnType = signature.methodReturnType;
    if (!returnType || !returnType[0])
        return nil;

    @try {
        switch (returnType[0]) {
            case '@': {
                id value = ((id (*)(id, SEL))objc_msgSend)(target, selector);
                if (!value)
                    return nil;
                if ([value respondsToSelector:@selector(boolValue)])
                    return @([value boolValue]);

                id number = MGStoryAudioObjectForSelector(value, @"asNumber");
                if ([number respondsToSelector:@selector(boolValue)])
                    return @([number boolValue]);
                return nil;
            }
            case 'B':
            case 'c':
                return @(((BOOL (*)(id, SEL))objc_msgSend)(target, selector));
            case 'C':
                return @(((unsigned char (*)(id, SEL))objc_msgSend)(target, selector) != 0);
            default:
                return nil;
        }
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static UIView *MGStoryAudioActiveMediaView(UIView *overlayView) {
    if (!overlayView)
        return nil;

    id mediaView = [MGUtils getIvarForObj:overlayView name:"_mediaView"];
    if ([mediaView isKindOfClass:[UIView class]])
        return (UIView *)mediaView;

    id sectionController = MGStoryAudioObjectForSelector(overlayView, @"mediaOverlayDelegate");
    mediaView = MGStoryAudioObjectForSelector(sectionController, @"mediaView");
    return [mediaView isKindOfClass:[UIView class]] ? (UIView *)mediaView : nil;
}

static id MGStoryAudioSectionContextForOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    id context = MGStoryAudioObjectForSelector(overlayView, @"currentSectionContext");
    if (!context)
        context = MGStoryAudioObjectForSelector(overlayView, @"sectionContext");
    return context;
}

static id MGStoryAudioSectionControllerForOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    id sectionController = MGStoryAudioObjectForSelector(overlayView, @"mediaOverlayDelegate");
    if ([sectionController respondsToSelector:@selector(audioEnabled)] ||
        [sectionController respondsToSelector:@selector(setAudioEnabled:reason:)]) {
        return sectionController;
    }

    id context = MGStoryAudioSectionContextForOverlay(overlayView);
    id mediaController = MGStoryAudioObjectForSelector(context, @"mediaController");
    if ([mediaController respondsToSelector:@selector(audioEnabled)] ||
        [mediaController respondsToSelector:@selector(setAudioEnabled:reason:)]) {
        return mediaController;
    }

    return nil;
}

static id MGStoryAudioCoordinatorForOverlay(UIView *overlayView) {
    id context = MGStoryAudioSectionContextForOverlay(overlayView);
    id coordinator = MGStoryAudioObjectForSelector(context, @"audioCoordinator");
    if ([coordinator respondsToSelector:@selector(audioEnabled)] ||
        [coordinator respondsToSelector:@selector(setAudioEnabled:reason:mediaView:)]) {
        return coordinator;
    }
    return nil;
}

static id MGStoryAudioViewerAudioStateForOverlay(UIView *overlayView) {
    id context = MGStoryAudioSectionContextForOverlay(overlayView);
    id viewerContext = MGStoryAudioObjectForSelector(context, @"viewerContext");
    id audioState = MGStoryAudioObjectForSelector(viewerContext, @"audioState");
    return [audioState respondsToSelector:@selector(audioEnabled)] ? audioState : nil;
}

static MGStoryAudioAvailability MGStoryAudioAvailabilityForMediaView(UIView *mediaView, NSUInteger depth) {
    if (!mediaView)
        return MGStoryAudioAvailabilityUnknown;

    NSNumber *audioAvailable = MGStoryAudioBoolForSelector(mediaView, @"isAudioAvailable");
    if (audioAvailable)
        return audioAvailable.boolValue ? MGStoryAudioAvailabilityAvailable : MGStoryAudioAvailabilityUnavailable;

    NSString *className = NSStringFromClass(mediaView.class);
    if ([className containsString:@"PhotoWithMusic"])
        return MGStoryAudioAvailabilityAvailable;
    if ([className containsString:@"StoryPhotoView"])
        return MGStoryAudioAvailabilityUnavailable;

    if (depth < 3) {
        for (UIView *subview in mediaView.subviews) {
            MGStoryAudioAvailability availability = MGStoryAudioAvailabilityForMediaView(subview, depth + 1);
            if (availability != MGStoryAudioAvailabilityUnknown)
                return availability;
        }
    }

    return MGStoryAudioAvailabilityUnknown;
}

static id MGStoryAudioCurrentStoryItem(UIView *overlayView, UIView *mediaView) {
    id storyItem = MGStoryAudioObjectForSelector(overlayView, @"currentStoryItem");
    if (storyItem)
        return storyItem;

    id itemContext = MGStoryAudioObjectForSelector(overlayView, @"currentStoryItemContext");
    storyItem = MGStoryAudioObjectForSelector(itemContext, @"storyItem");
    if (storyItem)
        return storyItem;

    id sectionController = MGStoryAudioObjectForSelector(overlayView, @"mediaOverlayDelegate");
    storyItem = MGStoryAudioObjectForSelector(sectionController, @"currentStoryItem");
    if (storyItem)
        return storyItem;

    return MGStoryAudioObjectForSelector(mediaView, @"item");
}

static MGStoryAudioAvailability MGStoryAudioAvailabilityForStoryItem(id storyItem) {
    if (!storyItem)
        return MGStoryAudioAvailabilityUnknown;

    id media = MGStoryAudioObjectForSelector(storyItem, @"media");
    NSArray *candidates = media && media != storyItem ? @[ storyItem, media ] : @[ storyItem ];
    for (id candidate in candidates) {
        NSNumber *hasAudio = MGStoryAudioBoolForSelector(candidate, @"hasAudio");
        if (hasAudio)
            return hasAudio.boolValue ? MGStoryAudioAvailabilityAvailable : MGStoryAudioAvailabilityUnavailable;

        id video = MGStoryAudioObjectForSelector(candidate, @"video");
        hasAudio = MGStoryAudioBoolForSelector(video, @"hasAudio");
        if (!hasAudio)
            hasAudio = MGStoryAudioBoolForSelector(video, @"audioDetected");
        if (!hasAudio)
            hasAudio = MGStoryAudioBoolForSelector(candidate, @"audioDetected");
        if (hasAudio)
            return hasAudio.boolValue ? MGStoryAudioAvailabilityAvailable : MGStoryAudioAvailabilityUnavailable;

        id photo = MGStoryAudioObjectForSelector(candidate, @"photo");
        if (photo) {
            for (NSString *selectorName in @[ @"audio", @"sundialMusicAsset", @"sundialOriginalAudioAsset", @"musicMetadata" ]) {
                if (MGStoryAudioObjectForSelector(candidate, selectorName))
                    return MGStoryAudioAvailabilityAvailable;
            }
            return MGStoryAudioAvailabilityUnavailable;
        }
    }

    return MGStoryAudioAvailabilityUnknown;
}

static BOOL MGStoryAudioShouldHideForOverlay(UIView *overlayView) {
    NSNumber *nativeAvailability = objc_getAssociatedObject(overlayView, kMGStoryAudioAvailabilityAssocKey);
    if (nativeAvailability)
        return !nativeAvailability.boolValue;

    id coordinator = MGStoryAudioCoordinatorForOverlay(overlayView);
    NSNumber *forceMuted = MGStoryAudioBoolForSelector(coordinator, @"isForceMuted");
    if (forceMuted.boolValue)
        return YES;

    UIView *mediaView = MGStoryAudioActiveMediaView(overlayView);
    MGStoryAudioAvailability availability = MGStoryAudioAvailabilityForMediaView(mediaView, 0);
    if (availability == MGStoryAudioAvailabilityUnavailable)
        return YES;
    if (availability == MGStoryAudioAvailabilityAvailable)
        return NO;

    availability = MGStoryAudioAvailabilityForStoryItem(MGStoryAudioCurrentStoryItem(overlayView, mediaView));
    return availability != MGStoryAudioAvailabilityAvailable;
}

static BOOL MGStoryAudioReadEnabled(UIView *overlayView) {
    id coordinator = MGStoryAudioCoordinatorForOverlay(overlayView);
    NSNumber *enabled = MGStoryAudioBoolForSelector(coordinator, @"audioEnabled");
    if (enabled)
        return enabled.boolValue;

    id sectionController = MGStoryAudioSectionControllerForOverlay(overlayView);
    enabled = MGStoryAudioBoolForSelector(sectionController, @"audioEnabled");
    if (enabled)
        return enabled.boolValue;

    id viewerAudioState = MGStoryAudioViewerAudioStateForOverlay(overlayView);
    enabled = MGStoryAudioBoolForSelector(viewerAudioState, @"audioEnabled");
    if (enabled)
        return enabled.boolValue;

    UIView *mediaView = MGStoryAudioActiveMediaView(overlayView);
    enabled = MGStoryAudioBoolForSelector(mediaView, @"audioEnabled");
    return enabled.boolValue;
}

static void MGStoryAudioSetViewerAudioState(UIView *overlayView, BOOL enabled) {
    id viewerAudioState = MGStoryAudioViewerAudioStateForOverlay(overlayView);
    SEL setter = @selector(setAudioEnabled:);
    if (![viewerAudioState respondsToSelector:setter])
        return;

    @try {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(viewerAudioState, setter, enabled);
    } @catch (__unused NSException *exception) {
    }
}

static BOOL MGStoryAudioWriteEnabled(UIView *overlayView, BOOL enabled) {
    if (!overlayView)
        return NO;

    id coordinator = MGStoryAudioCoordinatorForOverlay(overlayView);
    UIView *mediaView = MGStoryAudioActiveMediaView(overlayView);
    SEL coordinatorSetter = @selector(setAudioEnabled:reason:mediaView:);
    if ([coordinator respondsToSelector:coordinatorSetter]) {
        @try {
            ((BOOL (*)(id, SEL, BOOL, long long, id))objc_msgSend)(coordinator,
                                                                  coordinatorSetter,
                                                                  enabled,
                                                                  kMGStoryAudioUserToggleReason,
                                                                  mediaView);
            BOOL resolvedAfter = MGStoryAudioReadEnabled(overlayView);
            BOOL applied = resolvedAfter == enabled;
            if (applied)
                MGStoryAudioSetViewerAudioState(overlayView, enabled);

            // Every Story section builds its own audio coordinator and seeds it
            // from the global announcer state, so a coordinator-only write is
            // forgotten on the next snap. Mirror both directions into the scoped
            // global state so the rest of the viewer session inherits the choice.
            // The viewer restores the captured value on close, so Feed and Reels
            // stay isolated either way.
            BOOL mirrored = MGStoryAudioSetScopedGlobalState(overlayView, enabled);
            return applied ?: mirrored;
        } @catch (__unused NSException *exception) {
        }
    }

    id softMuteController = [MGUtils getIvarForObj:overlayView name:"_softMuteController"];
    SEL softMuteSelector = NSSelectorFromString(@"_didTapSoftMuteButton");
    if ([softMuteController respondsToSelector:softMuteSelector]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(softMuteController, softMuteSelector);
            return YES;
        } @catch (__unused NSException *exception) {
        }
    }

    id sectionController = MGStoryAudioSectionControllerForOverlay(overlayView);
    SEL sectionSetter = @selector(setAudioEnabled:reason:);
    if ([sectionController respondsToSelector:sectionSetter]) {
        BOOL usesLegacyAudioPath = coordinator == nil;
        @try {
            ((void (*)(id, SEL, BOOL, long long))objc_msgSend)(sectionController,
                                                               sectionSetter,
                                                               enabled,
                                                               kMGStoryAudioUserToggleReason);
            MGStoryAudioSetViewerAudioState(overlayView, enabled);

            // Legacy Story playback has no section audio coordinator. Its
            // section setter can update the Story model without updating the
            // active player/device-audio path while the ringer is silent.
            if (usesLegacyAudioPath && [mediaView respondsToSelector:sectionSetter]) {
                ((void (*)(id, SEL, BOOL, long long))objc_msgSend)(mediaView,
                                                                   sectionSetter,
                                                                   enabled,
                                                                   kMGStoryAudioUserToggleReason);
            }

            if (usesLegacyAudioPath)
                MGStoryAudioSetScopedGlobalState(overlayView, enabled);

            BOOL resolvedAfter = MGStoryAudioReadEnabled(overlayView);
            return resolvedAfter == enabled;
        } @catch (__unused NSException *exception) {
        }
    }

    SEL mediaSetter = @selector(setAudioEnabled:reason:);
    if ([mediaView respondsToSelector:mediaSetter]) {
        @try {
            ((void (*)(id, SEL, BOOL, long long))objc_msgSend)(mediaView,
                                                               mediaSetter,
                                                               enabled,
                                                               kMGStoryAudioUserToggleReason);
            MGStoryAudioSetViewerAudioState(overlayView, enabled);
            return YES;
        } @catch (__unused NSException *exception) {
        }
    }

    return NO;
}

static BOOL MGStoryAudioSystemVolumeIsZero(void) {
    return [AVAudioSession sharedInstance].outputVolume <= 0.0f;
}

static MGStoryAudioIconState MGStoryAudioCurrentIconState(UIView *overlayView) {
    if (MGStoryAudioSystemVolumeIsZero())
        return MGStoryAudioIconStateNoVolume;
    return MGStoryAudioReadEnabled(overlayView) ? MGStoryAudioIconStatePlaying : MGStoryAudioIconStateMuted;
}

static UIView *MGStoryAudioFooterContainer(UIView *overlayView) {
    UIView *footerContainer = [MGUtils getIvarForObj:overlayView name:"_footerContainerView"];
    return [footerContainer isKindOfClass:[UIView class]] ? footerContainer : nil;
}

static void MGStoryAudioUpdateButtonAlpha(UIView *overlayView, CGFloat alpha) {
    for (UIView *subview in overlayView.subviews) {
        if (subview.tag == kMGStoryAudioButtonTag) {
            subview.alpha = alpha;
            return;
        }
    }
}

static void MGStoryAudioRemoveFooterObserver(UIView *overlayView) {
    UIView *footerContainer = objc_getAssociatedObject(overlayView, kMGStoryAudioObservedFooterAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(overlayView, kMGStoryAudioHasFooterObserverAssocKey) boolValue];
    if (footerContainer && hasObserver) {
        @try {
            [footerContainer removeObserver:overlayView forKeyPath:@"alpha" context:kMGStoryAudioFooterObserverContext];
        } @catch (__unused NSException *exception) {
        }
    }

    objc_setAssociatedObject(overlayView, kMGStoryAudioObservedFooterAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(overlayView, kMGStoryAudioHasFooterObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGStoryAudioEnsureFooterObserver(UIView *overlayView) {
    UIView *footerContainer = MGStoryAudioFooterContainer(overlayView);
    UIView *observedFooter = objc_getAssociatedObject(overlayView, kMGStoryAudioObservedFooterAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(overlayView, kMGStoryAudioHasFooterObserverAssocKey) boolValue];

    if (observedFooter && observedFooter != footerContainer && hasObserver) {
        @try {
            [observedFooter removeObserver:overlayView forKeyPath:@"alpha" context:kMGStoryAudioFooterObserverContext];
        } @catch (__unused NSException *exception) {
        }
        hasObserver = NO;
        objc_setAssociatedObject(overlayView, kMGStoryAudioHasFooterObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (observedFooter != footerContainer) {
        objc_setAssociatedObject(overlayView, kMGStoryAudioObservedFooterAssocKey, footerContainer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (footerContainer && !hasObserver) {
        @try {
            [footerContainer addObserver:overlayView
                              forKeyPath:@"alpha"
                                 options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                                 context:kMGStoryAudioFooterObserverContext];
            objc_setAssociatedObject(overlayView, kMGStoryAudioHasFooterObserverAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } @catch (__unused NSException *exception) {
        }
    }
}

static CGRect MGStoryAudioButtonFrame(UIView *overlayView) {
    CGRect trailingFrame = MGStoryFloatingButtonFrame(overlayView, kMGStoryAudioButtonSize);
    if (CGRectGetWidth(trailingFrame) <= 0.0 || CGRectGetHeight(trailingFrame) <= 0.0)
        return CGRectZero;

    CGFloat leadingInset = MAX(6.0, overlayView.safeAreaInsets.left + 6.0);
    return CGRectMake(leadingInset, CGRectGetMinY(trailingFrame), kMGStoryAudioButtonSize, kMGStoryAudioButtonSize);
}

static void MGStoryAudioRemoveButton(UIView *overlayView) {
    [[overlayView viewWithTag:kMGStoryAudioButtonTag] removeFromSuperview];
    MGStoryAudioRemoveFooterObserver(overlayView);
}

static NSString *MGStoryAudioIconResourceName(MGStoryAudioIconState state) {
    switch (state) {
        case MGStoryAudioIconStateNoVolume:
            return @"volume_none";
        case MGStoryAudioIconStateMuted:
            return @"volume_off";
        case MGStoryAudioIconStatePlaying:
        default:
            return @"volume";
    }
}

static void MGStoryAudioSetButtonIcon(MGChromeButton *button, MGStoryAudioIconState state) {
    if (!button)
        return;

    NSString *resourceName = MGStoryAudioIconResourceName(state);
    NSNumber *lastIconState = objc_getAssociatedObject(button, kMGStoryAudioLastIconStateAssocKey);
    BOOL shouldAnimate = lastIconState && lastIconState.integerValue != state;
    objc_setAssociatedObject(button, kMGStoryAudioLastIconStateAssocKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!shouldAnimate || !button.iconView) {
        [button setIconResource:resourceName pointSize:24.0];
        return;
    }

    UIImageView *iconView = button.iconView;
    iconView.transform = CGAffineTransformMakeScale(0.78, 0.78);
    iconView.alpha = 0.65;
    [UIView transitionWithView:iconView
                      duration:0.16
                       options:UIViewAnimationOptionTransitionCrossDissolve |
                               UIViewAnimationOptionBeginFromCurrentState |
                               UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
                        [button setIconResource:resourceName pointSize:24.0];
                    }
                    completion:nil];
    [UIView animateWithDuration:0.34
                          delay:0.0
         usingSpringWithDamping:0.70
          initialSpringVelocity:0.55
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         iconView.transform = CGAffineTransformIdentity;
                         iconView.alpha = 1.0;
                     }
                     completion:nil];
}

static void MGStoryAudioAnimateUnavailableTap(MGChromeButton *button) {
    CALayer *iconLayer = button.iconView.layer;
    if (!iconLayer)
        return;

    NSArray<NSNumber *> *keyTimes = @[ @(0), @(0.18), @(0.38), @(0.58), @(0.78), @(1) ];

    CAKeyframeAnimation *wobble = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    wobble.keyTimes = keyTimes;
    wobble.values = @[ @(0), @(-5.0), @(5.0), @(-2.5), @(2.5), @(0) ];

    CAAnimationGroup *animation = [CAAnimationGroup animation];
    animation.animations = @[ wobble ];
    animation.duration = 0.34;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [iconLayer removeAnimationForKey:@"mg_storyAudioUnavailable"];
    [iconLayer addAnimation:animation forKey:@"mg_storyAudioUnavailable"];
}

static void MGStoryAudioInstallButton(UIView *overlayView) {
    if (!overlayView)
        return;

    [MGStoryAudioLiveOverlays() addObject:overlayView];
    MGChromeButton *button = (MGChromeButton *)[overlayView viewWithTag:kMGStoryAudioButtonTag];
    BOOL directVisual = MGIsDirectVisualViewerAncestor(overlayView);
    if (![MGUtils getBoolPref:kMGStoryAudioTogglePreferenceKey] || directVisual || MGStoryAudioShouldHideForOverlay(overlayView)) {
        MGStoryAudioRemoveButton(overlayView);
        return;
    }

    CGRect frame = MGStoryAudioButtonFrame(overlayView);
    if (CGRectIsEmpty(frame))
        return;

    if (![button isKindOfClass:[MGChromeButton class]]) {
        [button removeFromSuperview];
        button = [[MGChromeButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:kMGStoryAudioButtonSize];
        button.tag = kMGStoryAudioButtonTag;
        button.adjustsImageWhenHighlighted = YES;
        button.showsMenuAsPrimaryAction = NO;
        button.clipsToBounds = NO;
        button.accessibilityLabel = MGL(@"STORIES_PLAYBACK_AUDIO_TOGGLE_ACCESSIBILITY_LABEL");
        [button addTarget:overlayView action:@selector(mg_storyAudioButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [overlayView addSubview:button];
    }

    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.frame = frame;
    MGStoryAudioSetButtonIcon(button, MGStoryAudioCurrentIconState(overlayView));
    button.accessibilityLabel = MGL(@"STORIES_PLAYBACK_AUDIO_TOGGLE_ACCESSIBILITY_LABEL");
    MGApplyButtonStyle(button, MGActionButtonSourceDirect);
    MGStoryApplyDynamicRangeToButton(button);
    [overlayView bringSubviewToFront:button];

    MGStoryAudioEnsureFooterObserver(overlayView);
    UIView *footerContainer = MGStoryAudioFooterContainer(overlayView);
    MGStoryAudioUpdateButtonAlpha(overlayView, footerContainer ? footerContainer.alpha : 1.0);
}

static void MGStoryAudioRefreshSectionOverlay(id sectionController) {
    UIView *overlayView = (UIView *)MGStoryAudioObjectForSelector(sectionController, @"overlayView");
    if (![overlayView isKindOfClass:[UIView class]])
        return;

    dispatch_async(dispatch_get_main_queue(), ^{
        MGStoryAudioInstallButton(overlayView);
        [overlayView setNeedsLayout];
    });
}

static void MGStoryAudioRefreshAllOverlays(void) {
    void (^refresh)(void) = ^{
        for (UIView *overlayView in MGStoryAudioLiveOverlays().allObjects) {
            if (!overlayView)
                continue;
            MGStoryAudioInstallButton(overlayView);
            [overlayView setNeedsLayout];
        }
    };

    if ([NSThread isMainThread]) {
        refresh();
    } else {
        dispatch_async(dispatch_get_main_queue(), refresh);
    }
}

@interface MGStoryAudioSystemVolumeObserver : NSObject
@end

@implementation MGStoryAudioSystemVolumeObserver
- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    (void)object;
    (void)change;
    if (context == kMGStoryAudioVolumeObserverContext && [keyPath isEqualToString:@"outputVolume"]) {
        MGStoryAudioRefreshAllOverlays();
    }
}
@end

static MGStoryAudioSystemVolumeObserver *sMGStoryAudioSystemVolumeObserver = nil;

static void MGStoryAudioRingerStateDidChange(CFNotificationCenterRef center,
                                               void *observer,
                                               CFNotificationName name,
                                               const void *object,
                                               CFDictionaryRef userInfo) {
    (void)center;
    (void)observer;
    (void)name;
    (void)object;
    (void)userInfo;
    MGStoryAudioRefreshAllOverlays();
}

static void MGStoryAudioRegisterSystemAudioObservers(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMGStoryAudioSystemVolumeObserver = [MGStoryAudioSystemVolumeObserver new];
        @try {
            [[AVAudioSession sharedInstance] addObserver:sMGStoryAudioSystemVolumeObserver
                                              forKeyPath:@"outputVolume"
                                                 options:NSKeyValueObservingOptionNew
                                                 context:kMGStoryAudioVolumeObserverContext];
        } @catch (__unused NSException *exception) {
        }

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                         NULL,
                                         MGStoryAudioRingerStateDidChange,
                                         CFSTR("com.apple.springboard.ringerstate"),
                                         NULL,
                                         CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}

static void (*orig_MGStoryAudioUpdateMuteButton)(id, SEL, BOOL, BOOL) = NULL;
static void MGStoryAudioUpdateMuteButton(id self, SEL selector, BOOL assetHasAudio, BOOL forceMuted) {
    if (orig_MGStoryAudioUpdateMuteButton)
        orig_MGStoryAudioUpdateMuteButton(self, selector, assetHasAudio, forceMuted);

    UIView *overlayView = [self isKindOfClass:[UIView class]] ? (UIView *)self : nil;
    if (!overlayView)
        return;

    objc_setAssociatedObject(overlayView,
                             kMGStoryAudioAvailabilityAssocKey,
                             @(assetHasAudio && !forceMuted),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGStoryAudioInstallButton(overlayView);
}

static void MGStoryAudioInstallNativeAvailabilityHook(void) {
    Class overlayClass = NSClassFromString(@"IGStoryFullscreenOverlayView");
    SEL selector = NSSelectorFromString(@"updateMuteButtonForPlayerAssetHasAudio:isForceMuted:");
    if (!overlayClass || !class_getInstanceMethod(overlayClass, selector)) {
        return;
    }

    MSHookMessageEx(overlayClass,
                    selector,
                    (IMP)MGStoryAudioUpdateMuteButton,
                    (IMP *)&orig_MGStoryAudioUpdateMuteButton);
}

%group MGStoryAudioToggleHooks

%hook IGAudioStatusAnnouncer
- (void)_announceForDeviceStateChangesIfNeededForAudioEnabled:(BOOL)enabled reason:(long long)reason {
    %orig(enabled, reason);
    MGStoryAudioUpdateCapturedGlobalStateForExternalChange(self);
}
%end

%hook IGStoryViewerViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    MGStoryAudioBeginScopedSession((UIViewController *)self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig(animated);
    MGStoryAudioEndScopedSession((UIViewController *)self);
}
%end

%hook IGStoryFullscreenOverlayView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoryAudioToggle.layoutSubviews");
    MGStoryAudioInstallButton((UIView *)self);
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context == kMGStoryAudioFooterObserverContext && [keyPath isEqualToString:@"alpha"]) {
        CGFloat alpha = 1.0;
        id newAlphaValue = change[NSKeyValueChangeNewKey];
        if ([newAlphaValue respondsToSelector:@selector(floatValue)])
            alpha = [newAlphaValue floatValue];
        else if ([object isKindOfClass:[UIView class]])
            alpha = ((UIView *)object).alpha;
        MGStoryAudioUpdateButtonAlpha((UIView *)self, alpha);
        return;
    }

    %orig(keyPath, object, change, context);
}

- (void)dealloc {
    MGStoryAudioRemoveFooterObserver((UIView *)self);
    %orig;
}

%new - (void)mg_storyAudioButtonTapped:(UIButton *)sender {
    if (![MGUtils getBoolPref:kMGStoryAudioTogglePreferenceKey])
        return;

    UIView *overlayView = (UIView *)self;
    if (MGStoryAudioSystemVolumeIsZero()) {
        if ([sender isKindOfClass:[MGChromeButton class]])
            MGStoryAudioAnimateUnavailableTap((MGChromeButton *)sender);
        UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
        [feedback selectionChanged];
        return;
    }

    BOOL storyAudioEnabled = MGStoryAudioReadEnabled(overlayView);
    BOOL wanted = !storyAudioEnabled;
    BOOL applied = MGStoryAudioWriteEnabled(overlayView, wanted);
    MGStoryAudioRefreshAllOverlays();
    if (!applied)
        return;

    UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
}
%end

%hook IGStoryFullscreenSectionController
- (void)setAudioEnabled:(BOOL)enabled reason:(long long)reason {
    %orig(enabled, reason);
    MGStoryAudioRefreshSectionOverlay(self);
}

- (void)didUpdateToObject:(id)object {
    UIView *overlayView = (UIView *)MGStoryAudioObjectForSelector(self, @"overlayView");
    objc_setAssociatedObject(overlayView, kMGStoryAudioAvailabilityAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(object);
    MGStoryAudioRefreshSectionOverlay(self);
}

- (void)didSelectItemAtIndex:(long long)index {
    UIView *overlayView = (UIView *)MGStoryAudioObjectForSelector(self, @"overlayView");
    objc_setAssociatedObject(overlayView, kMGStoryAudioAvailabilityAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(index);
    MGStoryAudioRefreshSectionOverlay(self);
}
%end

%end

void MGInstallStoryAudioToggleHooksIfEnabled(void) {
    // Install independently of the preference because Stories preferences may
    // be account-scoped and can be toggled while an overlay is already alive.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGStoryAudioRegisterSystemAudioObservers();
        MGStoryAudioInstallNativeAvailabilityHook();
        [[NSNotificationCenter defaultCenter] addObserverForName:MGStoryAudioTogglePreferenceDidChangeNotification
                                                            object:nil
                                                             queue:[NSOperationQueue mainQueue]
                                                        usingBlock:^(__unused NSNotification *notification) {
                                                            if (![MGUtils getBoolPref:kMGStoryAudioTogglePreferenceKey])
                                                                MGStoryAudioEndScopedSession(nil);
                                                            MGStoryAudioRefreshAllOverlays();
                                                        }];
        %init(MGStoryAudioToggleHooks, IGStoryFullscreenSectionController = MGStoryFullscreenSectionControllerClass());
    });
}
