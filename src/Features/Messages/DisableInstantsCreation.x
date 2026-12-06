#import "MGStrings.h"
// Instants (QuickSnap) creation controls.
//
// Three user-facing behaviours:
//   - Disable Instants Creation  -> hard-block capture (photo AND video). The
//                                    shutter is darkened, the whole
//                                    IGCameraCaptureButtonDelegate surface is
//                                    swallowed (so press-and-hold can't record),
//                                    and the hardware Camera Control is disabled.
//   - Confirm Instant Videos      -> let video finalization finish, then hold
//                                    only Instagram's send continuation while
//                                    asking for confirmation.
//   - Skip Camera After Instants  -> skip the camera IG auto-opens after the last
//                                    received Instant is viewed.
//
// Why gate the continuation, not the shutter: video finalization supplies a
// completion block after its asset writer has finished. Holding that block does
// not alter when recording starts or which frames enter the finished clip.

#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <substrate.h>

#import "../../Settings/MGPreferences.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Shared/Instants/MGInstantsVideoConfirmation.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"

static NSString *const kMGQuickSnapDisableCreationPref = @"instants_disable_creation";
static NSString *const kMGQuickSnapConfirmCapturePref = @"instants_confirm_capture";
static NSString *const kMGQuickSnapDisableCameraControlPref = @"instants_disable_camera_control";
static NSString *const kMGQuickSnapSkipCameraAfterViewingPref = @"instants_skip_camera_after_viewing";
NSNotificationName const MGInstantsVideoSendConfirmedNotification = @"MGInstantsVideoSendConfirmedNotification";

typedef void (*MGQuickSnapVoidIMP)(id, SEL);
typedef void (*MGQuickSnapVoidOneArgIMP)(id, SEL, id);
typedef void (*MGQuickSnapVoidLongLongIMP)(id, SEL, long long);
typedef void (*MGQuickSnapViewAppearIMP)(id, SEL, _Bool);
typedef void (*MGQuickSnapLayoutIMP)(id, SEL);

// IGCameraCaptureButtonDelegate surface (QuickSnap camera control view) — used to
// hard-block capture in "Disable Creation" mode only.
static MGQuickSnapVoidIMP orig_captureButtonDidTouchDown = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidBeginExpanding = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidEndExpanding = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidReleaseBeforeExpandingFinished = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidReleaseAfterExpandingFinished = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidReleaseFromInterruption = NULL;
static MGQuickSnapVoidIMP orig_captureButtonDidConfirm = NULL;
static MGQuickSnapLayoutIMP orig_cameraControlViewLayoutSubviews = NULL;

static MGQuickSnapVoidOneArgIMP orig_quickSnapPeekViewDidSelectCamera = NULL;
static MGQuickSnapVoidOneArgIMP orig_cornerStackDidSelectCamera = NULL;
static MGQuickSnapVoidLongLongIMP orig_didTapCameraButtonWithCameraEntryPoint = NULL;
static MGQuickSnapVoidIMP orig_headerDidTapCameraButton = NULL;
static MGQuickSnapViewAppearIMP orig_consumptionViewDidAppear = NULL;
static MGQuickSnapViewAppearIMP orig_consumptionViewDidDisappear = NULL;
static MGQuickSnapViewAppearIMP orig_creationViewWillAppear = NULL;

// Skip-camera state. We arm a flag when the consumption (viewing) controller is
// the last thing the user saw, and consume it when the creation camera tries to
// appear — instead of relying on a fragile time window. Explicit camera entry
// (tapping the camera button) clears the flag so we never skip a camera the
// user actually asked for.
static BOOL sMGQuickSnapConsumptionWasVisible = NO;
static BOOL sMGQuickSnapSkipNextCreation = NO;
static BOOL sMGQuickSnapExplicitCameraEntry = NO;

static BOOL sMGQuickSnapSendConfirmVisible = NO;
static NSUInteger sMGQuickSnapSendConfirmGeneration = 0;

// The writer may finish off the main thread. Protect the narrow recording flag
// independently; all alert and camera-control state remains main-thread-owned.
static os_unfair_lock sMGQuickSnapVideoStateLock = OS_UNFAIR_LOCK_INIT;
static BOOL sMGQuickSnapVideoCaptureArmed = NO;
static NSUInteger sMGQuickSnapVideoCaptureGeneration = 0;

// Posted by the settings toggle so a visible camera refreshes its darken state
// live (no app or Instants restart needed).
static NSString *const kMGQuickSnapCreationPrefChangedNotification = @"MGQuickSnapCreationPrefChangedNotification";

// The currently on-screen camera control view, tracked from its layout pass so a
// live pref change can re-apply the lock state to it immediately.
static __weak UIView *sMGQuickSnapVisibleControlView = nil;

// Tracks whether the QuickSnap camera UI is currently on screen, so the global
// setEnabled: and asset-writer hooks only act in that context (not the main
// Stories/Reels camera).
static BOOL sMGQuickSnapCameraOnScreen = NO;

static BOOL MGQuickSnapCreationDisabled(void) {
    return [MGUtils getBoolPref:kMGQuickSnapDisableCreationPref];
}

static BOOL MGQuickSnapSendConfirmEnabled(void) {
    return [MGUtils getBoolPref:kMGQuickSnapConfirmCapturePref];
}

static BOOL MGQuickSnapDisableCameraControlEnabled(void) {
    return [MGUtils getBoolPref:kMGQuickSnapDisableCameraControlPref] && MGDeviceHasCameraControl();
}

static BOOL MGQuickSnapHardwareCaptureShouldBeDisabled(void) {
    return MGDeviceHasCameraControl() &&
           (MGQuickSnapDisableCameraControlEnabled() || MGQuickSnapSendConfirmEnabled());
}

static BOOL MGQuickSnapSkipCameraAfterViewingEnabled(void) {
    return [MGUtils getBoolPref:kMGQuickSnapSkipCameraAfterViewingPref];
}

// MARK: - Capture confirmation

static UIView *MGQuickSnapFindCaptureButton(UIView *root);

static BOOL MGQuickSnapViewIsModernControlView(UIView *view) {
    Class controlClass = NSClassFromString(@"_TtC34IGQuickSnapCameraControlController28IGQuickSnapCameraControlView");
    if (!controlClass)
        return NO;
    for (UIView *candidate = view; candidate; candidate = candidate.superview) {
        if ([candidate isKindOfClass:controlClass])
            return YES;
    }
    return NO;
}

static void MGQuickSnapSetVideoCaptureArmed(BOOL armed) {
    os_unfair_lock_lock(&sMGQuickSnapVideoStateLock);
    sMGQuickSnapVideoCaptureArmed = armed;
    sMGQuickSnapVideoCaptureGeneration += 1;
    os_unfair_lock_unlock(&sMGQuickSnapVideoStateLock);
}

static NSUInteger MGQuickSnapArmVideoCapture(void) {
    os_unfair_lock_lock(&sMGQuickSnapVideoStateLock);
    sMGQuickSnapVideoCaptureArmed = YES;
    sMGQuickSnapVideoCaptureGeneration += 1;
    NSUInteger generation = sMGQuickSnapVideoCaptureGeneration;
    os_unfair_lock_unlock(&sMGQuickSnapVideoStateLock);
    return generation;
}

static void MGQuickSnapExpireVideoCapture(NSUInteger generation) {
    os_unfair_lock_lock(&sMGQuickSnapVideoStateLock);
    if (generation == sMGQuickSnapVideoCaptureGeneration) {
        sMGQuickSnapVideoCaptureArmed = NO;
        sMGQuickSnapVideoCaptureGeneration += 1;
    }
    os_unfair_lock_unlock(&sMGQuickSnapVideoStateLock);
}

static BOOL MGQuickSnapConsumeVideoCaptureArmed(NSUInteger *generation) {
    os_unfair_lock_lock(&sMGQuickSnapVideoStateLock);
    BOOL armed = sMGQuickSnapVideoCaptureArmed;
    sMGQuickSnapVideoCaptureArmed = NO;
    if (generation)
        *generation = sMGQuickSnapVideoCaptureGeneration;
    os_unfair_lock_unlock(&sMGQuickSnapVideoStateLock);
    return armed;
}

static BOOL MGQuickSnapVideoCaptureGenerationIsCurrent(NSUInteger generation) {
    os_unfair_lock_lock(&sMGQuickSnapVideoStateLock);
    BOOL current = generation == sMGQuickSnapVideoCaptureGeneration;
    os_unfair_lock_unlock(&sMGQuickSnapVideoStateLock);
    return current;
}

static void MGQuickSnapRearmCaptureControl(UIView *controlView) {
    UIView *captureButton = MGQuickSnapFindCaptureButton(controlView);
    if (!captureButton)
        return;

    SEL recognizerSelector = @selector(longPressGestureRecognizer);
    UIGestureRecognizer *recognizer = nil;
    if ([captureButton respondsToSelector:recognizerSelector]) {
        recognizer = ((id (*)(id, SEL))objc_msgSend)(captureButton, recognizerSelector);
    }
    UIControl *gestureView = [recognizer.view isKindOfClass:UIControl.class] ? (UIControl *)recognizer.view : nil;
    if (gestureView) {
        gestureView.enabled = NO;
        gestureView.enabled = YES;
    } else if (!recognizer) {
        // The Swift shutter keeps its press recognizer in Swift storage, but it is
        // attached to the button, so cycling it resets an interrupted press.
        for (UIGestureRecognizer *candidate in captureButton.gestureRecognizers) {
            if (![candidate isKindOfClass:UILongPressGestureRecognizer.class] || !candidate.enabled)
                continue;
            candidate.enabled = NO;
            candidate.enabled = YES;
        }
    }

    SEL stateSelector = @selector(setButtonState:);
    if ([captureButton respondsToSelector:stateSelector]) {
        ((void (*)(id, SEL, long long))objc_msgSend)(captureButton, stateSelector, 1);
    }
}

static void MGQuickSnapInvalidateConfirmation(void) {
    sMGQuickSnapSendConfirmGeneration += 1;
    sMGQuickSnapSendConfirmVisible = NO;
    MGQuickSnapSetVideoCaptureArmed(NO);
}

static NSUInteger MGQuickSnapBeginConfirmation(void) {
    if (sMGQuickSnapSendConfirmVisible)
        return 0;
    sMGQuickSnapSendConfirmVisible = YES;
    sMGQuickSnapSendConfirmGeneration += 1;
    return sMGQuickSnapSendConfirmGeneration;
}

static BOOL MGQuickSnapResolveConfirmation(NSUInteger generation) {
    if (!sMGQuickSnapSendConfirmVisible || generation != sMGQuickSnapSendConfirmGeneration)
        return NO;
    sMGQuickSnapSendConfirmVisible = NO;
    return YES;
}

static void MGQuickSnapPresentVideoConfirmation(void (^completion)(void), NSUInteger videoGeneration) {
    if (!MGQuickSnapVideoCaptureGenerationIsCurrent(videoGeneration))
        return;
    UIView *controlView = sMGQuickSnapVisibleControlView;
    if (!controlView.window || !MGQuickSnapSendConfirmEnabled())
        return;

    NSUInteger generation = MGQuickSnapBeginConfirmation();
    if (generation == 0)
        return;
    MGQuickSnapRearmCaptureControl(controlView);
    __weak UIView *weakControlView = controlView;
    [MGUtils
        showConfirmation:^{
            if (!MGQuickSnapResolveConfirmation(generation))
                return;
            if (completion)
                completion();
            [[NSNotificationCenter defaultCenter] postNotificationName:MGInstantsVideoSendConfirmedNotification
                                                                object:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                MGQuickSnapRearmCaptureControl(weakControlView);
            });
        }
        cancelHandler:^{
            if (!MGQuickSnapResolveConfirmation(generation))
                return;
            MGQuickSnapRearmCaptureControl(weakControlView);
        }
        title:MGL(@"INSTANTS_CONFIRMATION_SEND_VIDEO_TITLE")
        message:MGL(@"INSTANTS_CONFIRMATION_SEND_VIDEO_MESSAGE")];
}

void MGInstantsVideoConfirmationHandleLongPress(UIView *captureButton, UIGestureRecognizer *gesture) {
    if (!MGQuickSnapViewIsModernControlView(captureButton))
        return;
    switch (gesture.state) {
    case UIGestureRecognizerStateBegan:
        if (MGQuickSnapSendConfirmEnabled() && !MGQuickSnapCreationDisabled()) {
            NSUInteger generation = MGQuickSnapArmVideoCapture();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                               MGQuickSnapExpireVideoCapture(generation);
                           });
        } else {
            MGQuickSnapSetVideoCaptureArmed(NO);
        }
        break;
    case UIGestureRecognizerStateCancelled:
    case UIGestureRecognizerStateFailed:
        MGQuickSnapSetVideoCaptureArmed(NO);
        break;
    default:
        break;
    }
}

// The writer opens its session on the first frame of a video take. Arming here
// covers the Swift shutter (IGQuickSnapCaptureButton, server-gated per account),
// whose press delegate is a Swift-only protocol and whose recognizer begins on
// touch-down, so neither tells a photo from a video. Photos never open a writer
// session, so this arms for videos only.
static void (*orig_assetWriterStartSession)(id, SEL, CMTime) = NULL;
static void replaced_assetWriterStartSession(id self, SEL _cmd, CMTime startTime) {
    if (orig_assetWriterStartSession)
        orig_assetWriterStartSession(self, _cmd, startTime);
    if (!sMGQuickSnapCameraOnScreen || !MGQuickSnapSendConfirmEnabled() || MGQuickSnapCreationDisabled())
        return;
    NSUInteger generation = MGQuickSnapArmVideoCapture();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGQuickSnapExpireVideoCapture(generation);
    });
}

static void (*orig_assetWriterFinishWriting)(id, SEL, void (^)(void)) = NULL;
static void replaced_assetWriterFinishWriting(id self, SEL _cmd, void (^completion)(void)) {
    NSUInteger videoGeneration = 0;
    BOOL shouldConfirm = completion && MGQuickSnapSendConfirmEnabled() &&
                         MGQuickSnapConsumeVideoCaptureArmed(&videoGeneration);
    if (!shouldConfirm || !orig_assetWriterFinishWriting) {
        if (orig_assetWriterFinishWriting)
            orig_assetWriterFinishWriting(self, _cmd, completion);
        return;
    }

    void (^capturedCompletion)(void) = [completion copy];
    orig_assetWriterFinishWriting(self, _cmd, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            MGQuickSnapPresentVideoConfirmation(capturedCompletion, videoGeneration);
        });
    });
}

// MARK: - Capture button delegate gate

static BOOL MGQuickSnapShouldBlockCapture(SEL selector) {
    if (MGQuickSnapCreationDisabled()) {
        MGLog(@"General", @"[MartyGram] Blocking Instant capture (%@)", NSStringFromSelector(selector));
        return YES;
    }
    return NO;
}

static void replaced_captureButtonDidTouchDown(id self, SEL _cmd) {
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidTouchDown)
        orig_captureButtonDidTouchDown(self, _cmd);
}

static void replaced_captureButtonDidBeginExpanding(id self, SEL _cmd) {
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidBeginExpanding)
        orig_captureButtonDidBeginExpanding(self, _cmd);
}

static void replaced_captureButtonDidEndExpanding(id self, SEL _cmd) {
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidEndExpanding)
        orig_captureButtonDidEndExpanding(self, _cmd);
}

static void replaced_captureButtonDidReleaseBeforeExpandingFinished(id self, SEL _cmd) {
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidReleaseBeforeExpandingFinished)
        orig_captureButtonDidReleaseBeforeExpandingFinished(self, _cmd);
}

static void replaced_captureButtonDidReleaseAfterExpandingFinished(id self, SEL _cmd) {
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidReleaseAfterExpandingFinished)
        orig_captureButtonDidReleaseAfterExpandingFinished(self, _cmd);
}

static void replaced_captureButtonDidReleaseFromInterruption(id self, SEL _cmd) {
    MGQuickSnapInvalidateConfirmation();
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidReleaseFromInterruption)
        orig_captureButtonDidReleaseFromInterruption(self, _cmd);
}

static void replaced_captureButtonDidConfirm(id self, SEL _cmd) {
    if (sMGQuickSnapSendConfirmVisible)
        return;
    if (!MGQuickSnapShouldBlockCapture(_cmd) && orig_captureButtonDidConfirm)
        orig_captureButtonDidConfirm(self, _cmd);
}

// The Swift shutter reports presses to a Swift-only delegate, so the
// IGCameraCaptureButtonDelegate gate above never sees them. Its press handler is
// a gesture target and therefore @objc, which makes it the one hookable point.
static void (*orig_nativeShutterPress)(id, SEL, id) = NULL;
static void replaced_nativeShutterPress(id self, SEL _cmd, id gesture) {
    UIGestureRecognizerState state = [gesture isKindOfClass:UIGestureRecognizer.class]
                                         ? [(UIGestureRecognizer *)gesture state]
                                         : UIGestureRecognizerStatePossible;
    if (MGQuickSnapShouldBlockCapture(_cmd))
        return;
    if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed)
        MGQuickSnapSetVideoCaptureArmed(NO);
    if (orig_nativeShutterPress)
        orig_nativeShutterPress(self, _cmd, gesture);
}

// MARK: - Hardware Camera Control (iPhone 16/17) — dedicated toggle
//
// The side Camera Control button is routed by the Swift-only
// IGQuickSnapCreationVolumeButtonInteractionController into a system
// AVCaptureEventInteraction whose handler is Swift/AVKit-internal (no ObjC
// selector to hook — verified via a full class-dump). We can't prompt on it, but
// we CAN keep the interaction disabled.
//
// Driven by its own pref (`instants_disable_camera_control`). It is also disabled
// while video confirmation is enabled because that Swift/AVKit path has no
// verified post-capture continuation and must not silently bypass confirmation.


static void (*orig_avCaptureEventInteraction_setEnabled)(id, SEL, BOOL) = NULL;
static void replaced_avCaptureEventInteraction_setEnabled(id self, SEL _cmd, BOOL enabled) {
    if (enabled && sMGQuickSnapCameraOnScreen && MGQuickSnapHardwareCaptureShouldBeDisabled()) {
        enabled = NO;
    }
    if (orig_avCaptureEventInteraction_setEnabled)
        orig_avCaptureEventInteraction_setEnabled(self, _cmd, enabled);
}

static void MGQuickSnapDisableHardwareCaptureInTree(UIView *root) {
    if (!root)
        return;
    Class interactionClass = NSClassFromString(@"AVCaptureEventInteraction");
    if (!interactionClass)
        return;

    BOOL disable = MGQuickSnapHardwareCaptureShouldBeDisabled();

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        for (id<UIInteraction> interaction in view.interactions) {
            if ([interaction isKindOfClass:interactionClass] &&
                [interaction respondsToSelector:@selector(setEnabled:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(interaction, @selector(setEnabled:), !disable);
            }
        }

        for (UIView *subview in view.subviews) {
            [queue addObject:subview];
        }
    }
}

// MARK: - Darkened shutter (Disable Creation only)

static UIView *MGQuickSnapFindCaptureButton(UIView *root) {
    if (!root)
        return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (view.hidden)
            continue;
        NSString *className = NSStringFromClass(view.class);
        if ([className containsString:@"IGCameraCaptureButton"] ||
            [className containsString:@"IGQuickSnapCaptureButton"]) {
            return view;
        }
        for (UIView *subview in view.subviews) {
            [queue addObject:subview];
        }
    }
    return nil;
}

static void MGQuickSnapApplyLockState(UIView *controlView) {
    UIView *captureButton = MGQuickSnapFindCaptureButton(controlView);
    if (!captureButton)
        return;

    if (MGQuickSnapCreationDisabled()) {
        captureButton.userInteractionEnabled = NO;
        captureButton.alpha = 0.4;
    } else {
        captureButton.userInteractionEnabled = YES;
        captureButton.alpha = 1.0;
    }
}

static void replaced_cameraControlViewLayoutSubviews(id self, SEL _cmd) {
    if (orig_cameraControlViewLayoutSubviews)
        orig_cameraControlViewLayoutSubviews(self, _cmd);
    if ([self isKindOfClass:[UIView class]]) {
        UIView *controlView = (UIView *)self;
        sMGQuickSnapVisibleControlView = controlView;
        sMGQuickSnapCameraOnScreen = (controlView.window != nil);
        MGQuickSnapApplyLockState(controlView);
        UIView *scope = controlView.window ?: controlView;
        MGQuickSnapDisableHardwareCaptureInTree(scope);
    }
}

static void (*orig_cameraControlViewWillMoveToWindow)(id, SEL, id) = NULL;
static void replaced_cameraControlViewWillMoveToWindow(id self, SEL _cmd, id window) {
    if (orig_cameraControlViewWillMoveToWindow)
        orig_cameraControlViewWillMoveToWindow(self, _cmd, window);
    // Track QuickSnap camera presence so the global AVCaptureEventInteraction
    // clamp only applies while the Instants camera is up.
    sMGQuickSnapCameraOnScreen = (window != nil);
    if (!window) {
        if (sMGQuickSnapVisibleControlView == (UIView *)self)
            sMGQuickSnapVisibleControlView = nil;
        MGQuickSnapInvalidateConfirmation();
    }
    if (window && [self isKindOfClass:[UIView class]]) {
        UIView *controlView = (UIView *)self;
        sMGQuickSnapVisibleControlView = controlView;
        MGQuickSnapApplyLockState(controlView);
        MGQuickSnapDisableHardwareCaptureInTree(window);
    }
}

// MARK: - Skip camera after viewing

static void MGDismissQuickSnapCreationController(id controller) {
    if (![controller isKindOfClass:[UIViewController class]])
        return;

    UIViewController *viewController = (UIViewController *)controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        UINavigationController *navigationController = viewController.navigationController;
        if (navigationController && navigationController.viewControllers.count > 1) {
            [navigationController popViewControllerAnimated:NO];
        } else {
            [viewController dismissViewControllerAnimated:NO completion:nil];
        }
    });
}

static void MGMarkQuickSnapExplicitCameraEntry(void) {
    sMGQuickSnapExplicitCameraEntry = YES;
    sMGQuickSnapSkipNextCreation = NO;
}

static void replaced_quickSnapPeekViewDidSelectCamera(id self, SEL _cmd, id arg) {
    MGMarkQuickSnapExplicitCameraEntry();
    if (orig_quickSnapPeekViewDidSelectCamera)
        orig_quickSnapPeekViewDidSelectCamera(self, _cmd, arg);
}

// IG 444 moved the corner-stack camera intent off PresentationManager and onto a
// dedicated router. Keep a separate replacement/original pair in case a transition build
// temporarily exposes the selector on both classes.
static void replaced_cornerStackDidSelectCamera(id self, SEL _cmd, id arg) {
    MGMarkQuickSnapExplicitCameraEntry();
    if (orig_cornerStackDidSelectCamera)
        orig_cornerStackDidSelectCamera(self, _cmd, arg);
}

static void replaced_didTapCameraButtonWithCameraEntryPoint(id self, SEL _cmd, long long point) {
    MGMarkQuickSnapExplicitCameraEntry();
    if (orig_didTapCameraButtonWithCameraEntryPoint)
        orig_didTapCameraButtonWithCameraEntryPoint(self, _cmd, point);
}

// The camera button in the viewer's own navigation bar. It is a *third* entry point, with
// its own zero-argument selector on the header button controller — distinct from the peek
// view's and the history section's. Without marking it, tapping it while the skip flag is
// armed made the creation page open and immediately get dismissed again, which read as
// "the camera button just closes the viewer".
static void replaced_headerDidTapCameraButton(id self, SEL _cmd) {
    MGMarkQuickSnapExplicitCameraEntry();
    if (orig_headerDidTapCameraButton)
        orig_headerDidTapCameraButton(self, _cmd);
}

static void replaced_consumptionViewDidAppear(id self, SEL _cmd, _Bool animated) {
    if (orig_consumptionViewDidAppear)
        orig_consumptionViewDidAppear(self, _cmd, animated);

    if (MGQuickSnapSkipCameraAfterViewingEnabled()) {
        sMGQuickSnapConsumptionWasVisible = YES;
        sMGQuickSnapSkipNextCreation = YES;
        sMGQuickSnapExplicitCameraEntry = NO;
    }
}

static void replaced_consumptionViewDidDisappear(id self, SEL _cmd, _Bool animated) {
    if (orig_consumptionViewDidDisappear)
        orig_consumptionViewDidDisappear(self, _cmd, animated);
    sMGQuickSnapConsumptionWasVisible = NO;
}

static void replaced_creationViewWillAppear(id self, SEL _cmd, _Bool animated) {
    BOOL shouldSkip = MGQuickSnapSkipCameraAfterViewingEnabled() &&
                      sMGQuickSnapSkipNextCreation &&
                      !sMGQuickSnapExplicitCameraEntry;

    sMGQuickSnapSkipNextCreation = NO;

    if (shouldSkip) {
        MGLog(@"General", @"[MartyGram] Skipping Instant camera after viewing");
        MGDismissQuickSnapCreationController(self);
        return;
    }

    if (orig_creationViewWillAppear)
        orig_creationViewWillAppear(self, _cmd, animated);
}

// MARK: - Install

static void MGHookInstanceMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    if (!cls || !class_getInstanceMethod(cls, selector))
        return;

    MSHookMessageEx(cls, selector, replacement, original);
}

void MGInstallDisableInstantsCreationHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *cameraControlView = "_TtC34IGQuickSnapCameraControlController28IGQuickSnapCameraControlView";

        // Install the whole surface unconditionally — each handler decides what to
        // do per-mode at call time by reading the live pref. This lets the toggles
        // take effect without an app restart. The hooks only ever fire while the
        // QuickSnap (Instants) camera is on screen, so they're free otherwise.
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidTouchDown),
                              (IMP)replaced_captureButtonDidTouchDown,
                              (IMP *)&orig_captureButtonDidTouchDown);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidBeginExpanding),
                              (IMP)replaced_captureButtonDidBeginExpanding,
                              (IMP *)&orig_captureButtonDidBeginExpanding);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidEndExpanding),
                              (IMP)replaced_captureButtonDidEndExpanding,
                              (IMP *)&orig_captureButtonDidEndExpanding);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidReleaseBeforeExpandingFinished),
                              (IMP)replaced_captureButtonDidReleaseBeforeExpandingFinished,
                              (IMP *)&orig_captureButtonDidReleaseBeforeExpandingFinished);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidReleaseAfterExpandingFinished),
                              (IMP)replaced_captureButtonDidReleaseAfterExpandingFinished,
                              (IMP *)&orig_captureButtonDidReleaseAfterExpandingFinished);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidReleaseFromInterruption),
                              (IMP)replaced_captureButtonDidReleaseFromInterruption,
                              (IMP *)&orig_captureButtonDidReleaseFromInterruption);
        MGHookInstanceMethod(cameraControlView, @selector(captureButtonDidConfirm),
                              (IMP)replaced_captureButtonDidConfirm,
                              (IMP *)&orig_captureButtonDidConfirm);

        // Darken + hardware-disable are driven from the control view layout;
        // MGQuickSnapApplyLockState no-ops when creation isn't disabled.
        MGHookInstanceMethod(cameraControlView, @selector(layoutSubviews),
                              (IMP)replaced_cameraControlViewLayoutSubviews,
                              (IMP *)&orig_cameraControlViewLayoutSubviews);
        MGHookInstanceMethod(cameraControlView, @selector(willMoveToWindow:),
                              (IMP)replaced_cameraControlViewWillMoveToWindow,
                              (IMP *)&orig_cameraControlViewWillMoveToWindow);

        MGHookInstanceMethod("_TtC24IGQuickSnapCaptureButton24IGQuickSnapCaptureButton",
                              @selector(handlePressGesture:),
                              (IMP)replaced_nativeShutterPress,
                              (IMP *)&orig_nativeShutterPress);

        // Keep the global writer hook out of older Instagram builds where the
        // modern QuickSnap control-view pipeline is absent.
        Class modernControlClass = objc_getClass(cameraControlView);
        if (modernControlClass &&
            class_getInstanceMethod(modernControlClass, @selector(captureButtonDidReleaseBeforeExpandingFinished))) {
            MGHookInstanceMethod("AVAssetWriter",
                                  @selector(startSessionAtSourceTime:),
                                  (IMP)replaced_assetWriterStartSession,
                                  (IMP *)&orig_assetWriterStartSession);
            MGHookInstanceMethod("AVAssetWriter",
                                  @selector(finishWritingWithCompletionHandler:),
                                  (IMP)replaced_assetWriterFinishWriting,
                                  (IMP *)&orig_assetWriterFinishWriting);
        }

        // Robustly keep the hardware Camera Control's AVCaptureEventInteraction
        // disabled while the QuickSnap camera is up and the pref is on — IG may
        // re-enable it after our layout-time pass, so we clamp its setEnabled:.
        Class captureEventInteraction = NSClassFromString(@"AVCaptureEventInteraction");
        if (captureEventInteraction && class_getInstanceMethod(captureEventInteraction, @selector(setEnabled:))) {
            MSHookMessageEx(captureEventInteraction, @selector(setEnabled:),
                            (IMP)replaced_avCaptureEventInteraction_setEnabled,
                            (IMP *)&orig_avCaptureEventInteraction_setEnabled);
        }

        // Live refresh: when the creation pref toggles, re-apply the darken
        // state to the on-screen camera so it updates without leaving Instants.
        [[NSNotificationCenter defaultCenter] addObserverForName:kMGQuickSnapCreationPrefChangedNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          if (MGQuickSnapCreationDisabled() || !MGQuickSnapSendConfirmEnabled())
                                                              MGQuickSnapInvalidateConfirmation();
                                                          UIView *controlView = sMGQuickSnapVisibleControlView;
                                                          if (!controlView.window)
                                                              return;
                                                          MGQuickSnapApplyLockState(controlView);
                                                          UIView *scope = controlView.window ?: controlView;
                                                          MGQuickSnapDisableHardwareCaptureInTree(scope);
                                                          [controlView setNeedsLayout];
                                                      }];
        [[NSNotificationCenter defaultCenter] addObserverForName:MGAccountDidChangeNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          MGQuickSnapInvalidateConfirmation();
                                                      }];

        // Explicit camera entry points (clear the skip flag).
        MGHookInstanceMethod("_TtC30IGQuickSnapPresentationManager30IGQuickSnapPresentationManager",
                              @selector(quickSnapPeekViewDidSelectCamera:),
                              (IMP)replaced_quickSnapPeekViewDidSelectCamera,
                              (IMP *)&orig_quickSnapPeekViewDidSelectCamera);
        MGHookInstanceMethod("_TtC34IGQuickSnapCornerStackIntentRouter34IGQuickSnapCornerStackIntentRouter",
                              @selector(quickSnapPeekViewDidSelectCamera:),
                              (IMP)replaced_cornerStackDidSelectCamera,
                              (IMP *)&orig_cornerStackDidSelectCamera);
        MGHookInstanceMethod("_TtC44IGQuickSnapImmersiveViewerSectionControllers45IGQuickSnapStandaloneHistorySectionController",
                              @selector(didTapCameraButtonWithCameraEntryPoint:),
                              (IMP)replaced_didTapCameraButtonWithCameraEntryPoint,
                              (IMP *)&orig_didTapCameraButtonWithCameraEntryPoint);
        MGHookInstanceMethod("_TtC45IGQuickSnapNavigationV3HeaderButtonController45IGQuickSnapNavigationV3HeaderButtonController",
                              @selector(didTapCameraButton),
                              (IMP)replaced_headerDidTapCameraButton,
                              (IMP *)&orig_headerDidTapCameraButton);

        // Viewing (consumption) lifecycle — arm/disarm the skip flag.
        MGHookInstanceMethod("_TtC26IGQuickSnapConsumptionCore36IGQuickSnapConsumptionViewController",
                              @selector(viewDidAppear:),
                              (IMP)replaced_consumptionViewDidAppear,
                              (IMP *)&orig_consumptionViewDidAppear);
        MGHookInstanceMethod("_TtC26IGQuickSnapConsumptionCore36IGQuickSnapConsumptionViewController",
                              @selector(viewDidDisappear:),
                              (IMP)replaced_consumptionViewDidDisappear,
                              (IMP *)&orig_consumptionViewDidDisappear);

        // Creation camera appearance — consume the skip flag.
        MGHookInstanceMethod("_TtC23IGQuickSnapCreationCore33IGQuickSnapCreationViewController",
                              @selector(viewWillAppear:),
                              (IMP)replaced_creationViewWillAppear,
                              (IMP *)&orig_creationViewWillAppear);
    });
}
