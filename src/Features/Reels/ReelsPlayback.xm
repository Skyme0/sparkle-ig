#import "MGStrings.h"
#import "../../Utils.h"
#import <objc/message.h>
#import <objc/runtime.h>

// IGAudioStatusAnnouncer keeps one global sticky sound state: 0 unset, 1 user
// muted, 2 user unmuted. Reels follow it once it is set, but while it is unset
// they pick sound on or off by themselves, inconsistently. Starting muted means
// writing 1 whenever the state is unset; a tap still writes 2 as usual.
static const long long kMGStickySoundStateUnset = 0;
static const long long kMGStickySoundStateMuted = 1;
static const long long kMGStickySoundStateReason = 5; // what IG's own mute toggle passes

// The first activation after launch is where IG restores the previous session's
// state, so that one is overridden even when set; later ones only fill an unset state.
static BOOL sMGReelsDidOverrideLaunchSoundState = NO;

static long long *MGReelsStickySoundStateSlot(id announcer) {
    Ivar ivar = announcer ? class_getInstanceVariable([announcer class], "_stickySoundState") : NULL;
    if (!ivar)
        return NULL;
    return (long long *)((uint8_t *)(__bridge void *)announcer + ivar_getOffset(ivar));
}

static void MGReelsWriteMutedSoundState(id announcer) {
    SEL setter = @selector(setStickySoundState:forReason:);
    if ([announcer respondsToSelector:setter]) {
        ((void (*)(id, SEL, long long, long long))objc_msgSend)(announcer,
                                                                setter,
                                                                kMGStickySoundStateMuted,
                                                                kMGStickySoundStateReason);
        return;
    }

    // 410 has no setter: write the state and notify listeners the way the setter does.
    long long *slot = MGReelsStickySoundStateSlot(announcer);
    if (!slot)
        return;
    *slot = kMGStickySoundStateMuted;
    Ivar enabledIvar = class_getInstanceVariable([announcer class], "_audioEnabled");
    if (enabledIvar)
        *((BOOL *)((uint8_t *)(__bridge void *)announcer + ivar_getOffset(enabledIvar))) = NO;

    SEL notify = @selector(audioStatusDidChangeIsAudioEnabled:forReason:);
    id listeners = [MGUtils getIvarForObj:announcer name:"_announcerForDefaultBehaviors"];
    if ([listeners respondsToSelector:notify])
        ((void (*)(id, SEL, BOOL, long long))objc_msgSend)(listeners, notify, NO, kMGStickySoundStateReason);
}

static void MGReelsApplyStartMuted(id announcer) {
    if (![MGUtils getBoolPref:@"reels_disable_auto_unmute"])
        return;
    long long *slot = MGReelsStickySoundStateSlot(announcer);
    if (!slot)
        return;

    BOOL launch = !sMGReelsDidOverrideLaunchSoundState;
    sMGReelsDidOverrideLaunchSoundState = YES;
    if (*slot == kMGStickySoundStateMuted || (!launch && *slot != kMGStickySoundStateUnset))
        return;
    MGReelsWriteMutedSoundState(announcer);
}

// * Reels refresh gate (Prevent Doom Scrolling, Confirm Reels Refresh)
// One pull reaches the controller through several runtime-dispatched calls whose
// order and role differ by IG version and iOS: the control's ValueChanged action,
// its release delegate callback, and up to 449 the network refresh itself. On 450
// the network refresh is Swift and called directly, and on iOS 26+ the control is
// already loading when the finger lifts, so it never reports the release. The one
// call every build shares is the control sending ValueChanged as it starts loading,
// before any target hears of it, so that is the gate. Calls arriving while the
// prompt is up wait for the answer, and calls made while a confirmed refresh runs
// pass straight through, so a pull asks exactly once.
static BOOL sMGReelsRunningConfirmedRefresh = NO;
static __weak IGSundialFeedViewController *sMGReelsTabTapController = nil;
static BOOL sMGReelsRefreshPromptPending = NO;
static NSMutableArray<dispatch_block_t> *sMGReelsDeferredRefreshCalls = nil;

static BOOL MGReelsShouldGateRefresh(void) {
    return [MGUtils getBoolPref:@"reels_prevent_doom_scroll"] || [MGUtils getBoolPref:@"reels_confirm_refresh"];
}

static void MGReelsFinishRefresh(IGSundialFeedViewController *controller, IGRefreshControl *control) {
    IGRefreshControl *refreshControl = control;
    if (!refreshControl && [controller respondsToSelector:@selector(refreshControl)])
        refreshControl = ((id (*)(id, SEL))objc_msgSend)(controller, @selector(refreshControl));
    if (!refreshControl)
        refreshControl = [MGUtils getIvarForObj:controller name:"_refreshControl"];
    if ([refreshControl respondsToSelector:@selector(finishLoading)])
        [refreshControl finishLoading];
    if ([controller respondsToSelector:@selector(finishPullToRefreshLoading)])
        [controller finishPullToRefreshLoading];
}

static void MGReelsRunConfirmedRefresh(dispatch_block_t orig) {
    sMGReelsRunningConfirmedRefresh = YES;
    orig();
    NSArray<dispatch_block_t> *deferred = [sMGReelsDeferredRefreshCalls copy];
    [sMGReelsDeferredRefreshCalls removeAllObjects];
    for (dispatch_block_t call in deferred)
        call();
    sMGReelsRunningConfirmedRefresh = NO;
}

// Returns YES when the call was consumed: it runs later, or never.
static BOOL MGReelsDeferIfGated(dispatch_block_t orig) {
    if (sMGReelsRunningConfirmedRefresh)
        return NO;
    if (sMGReelsRefreshPromptPending) {
        if (!sMGReelsDeferredRefreshCalls)
            sMGReelsDeferredRefreshCalls = [NSMutableArray array];
        [sMGReelsDeferredRefreshCalls addObject:[orig copy]];
        return YES;
    }
    return NO;
}

static void MGReelsHandleRefresh(IGSundialFeedViewController *controller, IGRefreshControl *control, BOOL userInitiated, dispatch_block_t orig) {
    if (!userInitiated || MGReelsDeferIfGated(orig) || sMGReelsRunningConfirmedRefresh) {
        if (!userInitiated || sMGReelsRunningConfirmedRefresh)
            orig();
        return;
    }

    if ([MGUtils getBoolPref:@"reels_prevent_doom_scroll"]) {
        MGReelsFinishRefresh(controller, control);
        return;
    }

    if (![MGUtils getBoolPref:@"reels_confirm_refresh"]) {
        orig();
        return;
    }

    sMGReelsRefreshPromptPending = YES;
    [MGUtils
        showConfirmation:^(void) {
            sMGReelsRefreshPromptPending = NO;
            MGReelsRunConfirmedRefresh(orig);
        }
        cancelHandler:^(void) {
            sMGReelsRefreshPromptPending = NO;
            [sMGReelsDeferredRefreshCalls removeAllObjects];
            MGReelsFinishRefresh(controller, control);
        }
        title:MGL(@"REELS_REELS_PLAYBACK_CONFIRM_REELS_REFRESH_TEXT")
        message:MGL(@"REELS_REELS_PLAYBACK_REFRESH_REELS_FEED_CONFIRMATION_MESSAGE")];
}

// The logo refresh spinner (a server-gated test) changes the pull: ValueChanged
// arrives mid-drag and only marks the refresh pending, and the network source
// fetches once the finger lifts. Holding ValueChanged there leaves the release
// with nothing pending, so Confirm never fetches and the logo stalls. With that
// spinner the pull runs untouched and arms the fetch gate below instead, the
// same gate a tab re-tap uses.
static CFTimeInterval const kMGReelsPullArmWindow = 10.0;
static __weak IGSundialFeedViewController *sMGReelsPullController = nil;
static __weak IGRefreshControl *sMGReelsPullControl = nil;
static CFTimeInterval sMGReelsPullArmedUntil = 0;

static BOOL MGReelsControlUsesLogoSpinner(UIControl *control) {
    SEL sel = NSSelectorFromString(@"customSpinner");
    if (![control respondsToSelector:sel])
        return NO;
    id spinner = ((id (*)(id, SEL))objc_msgSend)(control, sel);
    return spinner && [NSStringFromClass([spinner class]) containsString:@"LogoRefreshSpinner"];
}

static IMP sMGOrigRefreshControlSendActions = NULL;

static void MGReelsRefreshControlSendActions(UIControl *self, SEL _cmd, UIControlEvents events) {
    void (^orig)(void) = ^{
        ((void (*)(id, SEL, UIControlEvents))sMGOrigRefreshControlSendActions)(self, _cmd, events);
    };
    id delegate = [self respondsToSelector:@selector(delegate)] ? ((id (*)(id, SEL))objc_msgSend)(self, @selector(delegate)) : nil;
    Class feedClass = objc_getClass("IGSundialFeedViewController");
    if (!(events & UIControlEventValueChanged) || !feedClass || ![delegate isKindOfClass:feedClass] || !MGReelsShouldGateRefresh()) {
        orig();
        return;
    }
    if (!sMGReelsRunningConfirmedRefresh && !sMGReelsRefreshPromptPending && MGReelsControlUsesLogoSpinner(self)) {
        sMGReelsPullController = delegate;
        sMGReelsPullControl = (IGRefreshControl *)self;
        sMGReelsPullArmedUntil = CACurrentMediaTime() + kMGReelsPullArmWindow;
        orig();
        return;
    }
    MGReelsHandleRefresh(delegate, (IGRefreshControl *)self, YES, orig);
}

// UIControl owns -sendActionsForControlEvents:, so the override is added to
// IGRefreshControl alone rather than swizzling every control in the app.
static void MGReelsInstallRefreshControlGate(void) {
    Class cls = objc_getClass("IGRefreshControl");
    SEL sel = @selector(sendActionsForControlEvents:);
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method)
        return;
    IMP inherited = method_getImplementation(method);
    if (class_addMethod(cls, sel, (IMP)MGReelsRefreshControlSendActions, method_getTypeEncoding(method)))
        sMGOrigRefreshControlSendActions = inherited;
    else
        sMGOrigRefreshControlSendActions = method_setImplementation(method, (IMP)MGReelsRefreshControlSendActions);
}

%group MGReelsPlaybackHooks

%hook IGSundialPlaybackControlsTestConfiguration
- (id)initWithLauncherSet:(id)set
                     tapToPauseEnabled:(_Bool)tapPauseEnabled
      combineSingleTapPlaybackControls:(_Bool)controls
        isVideoPreviewThumbnailEnabled:(_Bool)previewThumbEnabled
                minScrubberDurationSec:(long long)minSec
         seekResumeScrubberCooldownSec:(double)seekSec
          tapResumeScrubberCooldownSec:(double)tapSec
    persistentScrubberMinVideoDuration:(long long)duration
        isScrubberForShortVideoEnabled:(_Bool)shortScrubberEnabled {
    _Bool userTapPauseEnabled = tapPauseEnabled;
    if ([[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"pause"])
        userTapPauseEnabled = true;
    else if ([[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"mute"])
        userTapPauseEnabled = false;

    return %orig(set, userTapPauseEnabled, controls, previewThumbEnabled, minSec, seekSec, tapSec, duration, shortScrubberEnabled);
}
%end

%hook IGSundialFeedViewController
// Up to 449 the pull lands here after the control's action, so this only waits
// for or follows the gate; called alone it still gates.
- (void)_refreshReelsWithParamsForNetworkRequest:(NSInteger)arg1 userDidPullToRefresh:(BOOL)arg2 {
    MGReelsHandleRefresh(self, nil, arg2, ^{
        %orig(arg1, arg2);
    });
}

- (void)refreshControl:(id)control didReleaseWithRefreshControlState:(long long)state {
    if (MGReelsDeferIfGated(^{
            %orig(control, state);
        }))
        return;
    %orig(control, state);
}

- (void)triggerRefreshFromTabTap {
    if (![MGUtils getBoolPref:@"reels_confirm_refresh"]) {
        %orig;
        return;
    }
    MGReelsHandleRefresh(self, nil, YES, ^{
        %orig;
    });
}

// From 450 on iOS 26+ the re-tap refresh no longer goes through
// -triggerRefreshFromTabTap. A re-tap only sometimes refreshes, and when it does
// it starts the fetch synchronously in here, so the re-tap runs untouched and
// the fetch it makes is what gets confirmed.
- (void)scrollToTopOnTappedTabBar {
    sMGReelsTabTapController = self;
    %orig;
    sMGReelsTabTapController = nil;
}
%end

// * Start reels muted by seeding the global sticky sound state
// Volume presses, the ringer switch and unplugging headphones are left alone:
// they write the sticky state themselves, so blocking them would turn a start
// muted preference into a permanent mute lock and keep sound on after an unplug.
%hook IGAudioStatusAnnouncer
// IG may restore last session's sound state or reset it to unset here.
- (void)_applicationDidBecomeActive {
    %orig;
    MGReelsApplyStartMuted(self);
}
- (void)_applicationDidBecomeActive:(id)notification {
    %orig(notification);
    MGReelsApplyStartMuted(self);
}
%end

%end

%group MGReelsTabTapFetchHooks
%hook IGSundialUnconnectedFeedNetworkSource
- (BOOL)fetchDataWithAdditionalParameters:(id)parameters {
    // A logo-spinner pull armed by its ValueChanged; Prevent Doom Scrolling
    // applies to it as it does to any pull.
    IGSundialFeedViewController *pullController = CACurrentMediaTime() < sMGReelsPullArmedUntil ? sMGReelsPullController : nil;
    if (pullController && !sMGReelsRunningConfirmedRefresh && MGReelsShouldGateRefresh()) {
        IGRefreshControl *control = sMGReelsPullControl;
        sMGReelsPullArmedUntil = 0;
        MGReelsHandleRefresh(pullController, control, YES, ^{
            %orig(parameters);
        });
        return YES;
    }

    IGSundialFeedViewController *controller = sMGReelsTabTapController;
    if (!controller || sMGReelsRunningConfirmedRefresh || ![MGUtils getBoolPref:@"reels_confirm_refresh"])
        return %orig(parameters);

    // The answer comes later, so report the fetch as started; cancel unwinds
    // the loading state the same way a cancelled pull does.
    MGReelsHandleRefresh(controller, nil, YES, ^{
        %orig(parameters);
    });
    return YES;
}
%end
%end

extern "C" void MGInstallReelsPlaybackHooksIfNeeded(void) {
    BOOL shouldInstall = ![[MGUtils getStringPref:@"reels_tap_control"] isEqualToString:@"default"] ||
                         [MGUtils getBoolPref:@"reels_prevent_doom_scroll"] ||
                         [MGUtils getBoolPref:@"reels_confirm_refresh"] ||
                         [MGUtils getBoolPref:@"reels_disable_auto_unmute"];
    if (!shouldInstall)
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGReelsPlaybackHooks);

        MGReelsInstallRefreshControlGate();
        if (objc_getClass("IGSundialUnconnectedFeedNetworkSource")) {
            %init(MGReelsTabTapFetchHooks);
        }

        // Surface hooks install after launch, usually past the first activation.
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive)
            return;
        Class announcerClass = NSClassFromString(@"IGAudioStatusAnnouncer");
        if ([announcerClass respondsToSelector:@selector(sharedInstance)])
            MGReelsApplyStartMuted([announcerClass sharedInstance]);
    });
}
