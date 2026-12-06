#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "ReelsAutoScrollDefault.h"
#import <objc/message.h>
#import <objc/runtime.h>

// * Stop looping reels
// Looping lives in the video player, not the reels cell. The cell's play reaches
// the player synchronously, so a play that starts inside the cell's play belongs
// to a reel and every other video in the app keeps looping. 448 turns looping off
// with the player's isLoopingOverride; 410 has no override, so the wrapped player's
// own looping flag (or a loop controller's max loop count) is lowered instead. With looping off the player stops on the last
// frame and reports completion to the cell, which then shows Instagram's own
// paused state. The next play of an ended reel rewinds it first, whether it comes
// from the play button, a tap, or scrolling back to the reel.

static NSString *const kMGReelsStopLoopingPrefKey = @"reels_stop_looping";

static const void *kMGReelsStopLoopingPlayerAssocKey = &kMGReelsStopLoopingPlayerAssocKey;
static const void *kMGReelsStopLoopingEndedAssocKey = &kMGReelsStopLoopingEndedAssocKey;
static const void *kMGReelsStopLoopingAppliedAssocKey = &kMGReelsStopLoopingAppliedAssocKey;
static const void *kMGReelsStopLoopingMaxLoopAssocKey = &kMGReelsStopLoopingMaxLoopAssocKey;

// Main thread only, like every reels playback call.
static NSInteger sMGReelsStopLoopingCellPlayDepth = 0;
static __weak UIView *sMGReelsStopLoopingPlayingCell = nil;
static BOOL sMGReelsStopLoopingSyntheticTap = NO;
static BOOL sMGReelsStopLoopingInRealTap = NO;
static BOOL sMGReelsStopLoopingTapToggledPlayback = NO;
// -1 unknown, 0 a tap does something else (mute), 1 a tap pauses.
static NSInteger sMGReelsStopLoopingObservedTapPauses = -1;

@interface MGReelsStopLoopingWeakPlayer : NSObject
@property (nonatomic, weak) id player;
@end

@implementation MGReelsStopLoopingWeakPlayer
@end

// Auto Scroll in force wins: an ended reel has to keep going for Instagram to
// advance, so the saved Stop Looping choice is left alone but not acted on.
static BOOL MGReelsStopLoopingEnabled(void) {
    if ([MGReelsAutoScrollEffectiveMode() isEqualToString:@"on"])
        return NO;
    return [MGUtils getBoolPref:kMGReelsStopLoopingPrefKey];
}

static id MGReelsStopLoopingPlayerForCell(UIView *cell) {
    MGReelsStopLoopingWeakPlayer *box = objc_getAssociatedObject(cell, kMGReelsStopLoopingPlayerAssocKey);
    return box.player;
}

static BOOL MGReelsStopLoopingCellEnded(UIView *cell) {
    return [objc_getAssociatedObject(cell, kMGReelsStopLoopingEndedAssocKey) boolValue];
}

static void MGReelsStopLoopingSetCellEnded(UIView *cell, BOOL ended) {
    objc_setAssociatedObject(cell, kMGReelsStopLoopingEndedAssocKey, ended ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static const void *kMGReelsStopLoopingHandlesLoopingAssocKey = &kMGReelsStopLoopingHandlesLoopingAssocKey;

// 410 reels players are built without their own loop controller; the wrapped
// IGFNFVideoPlayer rewinds at the end itself while its _shouldHandleLooping is set.
static id MGReelsStopLoopingInnerPlayer(id player) {
    SEL inner = NSSelectorFromString(@"videoPlayer");
    return [player respondsToSelector:inner] ? ((id (*)(id, SEL))objc_msgSend)(player, inner) : nil;
}

static BOOL *MGReelsStopLoopingHandlesLoopingSlot(id player) {
    id inner = MGReelsStopLoopingInnerPlayer(player);
    Ivar ivar = inner ? class_getInstanceVariable(object_getClass(inner), "_shouldHandleLooping") : NULL;
    if (!ivar)
        return NULL;
    return (BOOL *)((uint8_t *)(__bridge void *)inner + ivar_getOffset(ivar));
}

// Other 410 players: IGStatefulVideoLoopController keeps the limit in a plain ivar.
static long long *MGReelsStopLoopingMaxLoopSlot(id player) {
    id loopController = [MGUtils getIvarForObj:player name:"_loopController"];
    Ivar ivar = loopController ? class_getInstanceVariable(object_getClass(loopController), "_maxLoopCount") : NULL;
    if (!ivar)
        return NULL;
    return (long long *)((uint8_t *)(__bridge void *)loopController + ivar_getOffset(ivar));
}

static void MGReelsStopLoopingApplyToPlayer(id player) {
    SEL overrideSetter = NSSelectorFromString(@"setIsLoopingOverride:");
    if ([player respondsToSelector:overrideSetter]) {
        ((void (*)(id, SEL, id))objc_msgSend)(player, overrideSetter, @NO);
    } else if (MGReelsStopLoopingMaxLoopSlot(player) == NULL && MGReelsStopLoopingHandlesLoopingSlot(player)) {
        BOOL *handlesLooping = MGReelsStopLoopingHandlesLoopingSlot(player);
        if (!objc_getAssociatedObject(player, kMGReelsStopLoopingHandlesLoopingAssocKey))
            objc_setAssociatedObject(player, kMGReelsStopLoopingHandlesLoopingAssocKey, @(*handlesLooping), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        *handlesLooping = NO;
    } else {
        long long *slot = MGReelsStopLoopingMaxLoopSlot(player);
        if (!slot) {
            MGLog(@"StopLooping", @"apply FAILED no loop slot player=%@ loopController=%@ inner=%@", NSStringFromClass([player class]),
                   [MGUtils getIvarForObj:player name:"_loopController"], MGReelsStopLoopingInnerPlayer(player));
            return;
        }
        if (!objc_getAssociatedObject(player, kMGReelsStopLoopingMaxLoopAssocKey))
            objc_setAssociatedObject(player, kMGReelsStopLoopingMaxLoopAssocKey, @(*slot), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        *slot = 1;
    }
    objc_setAssociatedObject(player, kMGReelsStopLoopingAppliedAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGReelsStopLoopingRestorePlayer(id player) {
    SEL overrideSetter = NSSelectorFromString(@"setIsLoopingOverride:");
    if ([player respondsToSelector:overrideSetter]) {
        ((void (*)(id, SEL, id))objc_msgSend)(player, overrideSetter, nil);
    } else if (objc_getAssociatedObject(player, kMGReelsStopLoopingHandlesLoopingAssocKey)) {
        NSNumber *original = objc_getAssociatedObject(player, kMGReelsStopLoopingHandlesLoopingAssocKey);
        BOOL *handlesLooping = MGReelsStopLoopingHandlesLoopingSlot(player);
        if (handlesLooping)
            *handlesLooping = original.boolValue;
        objc_setAssociatedObject(player, kMGReelsStopLoopingHandlesLoopingAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        NSNumber *original = objc_getAssociatedObject(player, kMGReelsStopLoopingMaxLoopAssocKey);
        long long *slot = MGReelsStopLoopingMaxLoopSlot(player);
        if (slot && original)
            *slot = original.longLongValue;
        objc_setAssociatedObject(player, kMGReelsStopLoopingMaxLoopAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(player, kMGReelsStopLoopingAppliedAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGReelsStopLoopingWillPlayPlayer(id player) {
    if (!player)
        return;
    BOOL applied = [objc_getAssociatedObject(player, kMGReelsStopLoopingAppliedAssocKey) boolValue];
    if (!MGReelsStopLoopingEnabled()) {
        if (applied)
            MGReelsStopLoopingRestorePlayer(player);
        return;
    }
    UIView *cell = sMGReelsStopLoopingPlayingCell;
    if (sMGReelsStopLoopingCellPlayDepth <= 0 || !cell)
        return;

    MGReelsStopLoopingApplyToPlayer(player);
    MGReelsStopLoopingWeakPlayer *box = [MGReelsStopLoopingWeakPlayer new];
    box.player = player;
    objc_setAssociatedObject(cell, kMGReelsStopLoopingPlayerAssocKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Only a tap that pauses may be replayed: with tap set to mute it would toggle sound.
static BOOL MGReelsStopLoopingTapPauses(UIView *cell) {
    NSString *tapControl = [MGUtils getStringPref:@"reels_tap_control"];
    if ([tapControl isEqualToString:@"pause"])
        return YES;
    if ([tapControl isEqualToString:@"mute"])
        return NO;

    id sectionController = [cell respondsToSelector:@selector(delegate)] ? ((id (*)(id, SEL))objc_msgSend)(cell, @selector(delegate)) : nil;
    id configuration = nil;
    if (sectionController) {
        configuration = [MGUtils getIvarForObj:sectionController name:"playbackControlsTestConfiguration"]
                            ?: [MGUtils getIvarForObj:sectionController name:"_playbackControlsTestConfiguration"];
    }
    SEL tapToPause = NSSelectorFromString(@"tapToPauseEnabled");
    if ([configuration respondsToSelector:tapToPause])
        return ((BOOL (*)(id, SEL))objc_msgSend)(configuration, tapToPause);
    return sMGReelsStopLoopingObservedTapPauses == 1;
}

// Replays Instagram's own single tap so the reel enters its native paused state,
// play button included, exactly as if the viewer had tapped to pause.
static void MGReelsStopLoopingShowPausedState(UIView *cell) {
    if (!cell.window || !MGReelsStopLoopingCellEnded(cell) || !MGReelsStopLoopingTapPauses(cell))
        return;
    SEL singleTap = @selector(gestureController:didObserveSingleTap:);
    if (![cell respondsToSelector:singleTap])
        return;
    // 452 rewrote the cell in Swift, where the controller is a lazy property kept
    // in a renamed storage ivar. It is created with the cell's gestures, so a cell
    // that has been tapped or played always has it.
    id gestureController = [MGUtils getIvarForObj:cell name:"_gestureController"]
                               ?: [MGUtils getIvarForObj:cell name:"$__lazy_storage_$_gestureController"];
    if (![gestureController isKindOfClass:[NSObject class]])
        return;
    id tap = [MGUtils getIvarForObj:gestureController name:"singleTapRecognizer"]
                 ?: [MGUtils getIvarForObj:gestureController name:"_singleTapRecognizer"];
    if (![tap isKindOfClass:[UIGestureRecognizer class]])
        return;

    sMGReelsStopLoopingSyntheticTap = YES;
    ((void (*)(id, SEL, id, id))objc_msgSend)(cell, singleTap, gestureController, tap);
    sMGReelsStopLoopingSyntheticTap = NO;
}

%group MGReelsStopLoopingCellHooks

%hook IGSundialViewerVideoCell
- (void)playWithReason:(long long)reason {
    if (sMGReelsStopLoopingInRealTap)
        sMGReelsStopLoopingTapToggledPlayback = YES;

    UIView *cell = (UIView *)self;
    if (MGReelsStopLoopingCellEnded(cell)) {
        MGReelsStopLoopingSetCellEnded(cell, NO);
        id player = MGReelsStopLoopingPlayerForCell(cell);
        if (MGReelsStopLoopingEnabled() && [player respondsToSelector:@selector(seekToTime:preciseTime:)])
            [(IGStatefulVideoPlayer *)player seekToTime:0 preciseTime:YES];
    }

    sMGReelsStopLoopingCellPlayDepth++;
    sMGReelsStopLoopingPlayingCell = cell;
    %orig(reason);
    sMGReelsStopLoopingCellPlayDepth--;
}

- (void)pauseWithReason:(long long)reason {
    if (sMGReelsStopLoopingInRealTap)
        sMGReelsStopLoopingTapToggledPlayback = YES;
    %orig(reason);
}

- (void)gestureController:(id)controller didObserveSingleTap:(id)tap {
    if (sMGReelsStopLoopingSyntheticTap) {
        %orig(controller, tap);
        return;
    }
    // Learn what a tap does, for builds where the tap configuration is unreachable.
    sMGReelsStopLoopingInRealTap = YES;
    sMGReelsStopLoopingTapToggledPlayback = NO;
    %orig(controller, tap);
    sMGReelsStopLoopingInRealTap = NO;
    sMGReelsStopLoopingObservedTapPauses = sMGReelsStopLoopingTapToggledPlayback ? 1 : 0;
}

- (void)videoViewDidPlayThroughToCompletion:(id)videoView {
    %orig(videoView);
    UIView *cell = (UIView *)self;
    id player = MGReelsStopLoopingPlayerForCell(cell);
    if (!player || ![objc_getAssociatedObject(player, kMGReelsStopLoopingAppliedAssocKey) boolValue] || !MGReelsStopLoopingEnabled())
        return;

    MGReelsStopLoopingSetCellEnded(cell, YES);
    __weak UIView *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongCell = weakCell;
        if (strongCell)
            MGReelsStopLoopingShowPausedState(strongCell);
    });
}
%end

%end

%group MGReelsStopLoopingSwiftPlayerHooks

%hook _TtC21IGVideoPlayerKitSwift13IGVideoPlayer
- (void)playWithReason:(long long)reason callsiteContext:(id)context {
    MGReelsStopLoopingWillPlayPlayer(self);
    %orig(reason, context);
}
%end

%end

%group MGReelsStopLoopingStatefulPlayerHooks

%hook IGStatefulVideoPlayer
- (void)playWithReason:(long long)reason callsiteContext:(id)context {
    MGReelsStopLoopingWillPlayPlayer(self);
    %orig(reason, context);
}
%end

%end

extern "C" void MGInstallReelsStopLoopingHooksIfNeeded(void) {
    // Installed regardless of the preference so it applies to the next reel when
    // toggled; every hook re-checks the preference at call time.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!NSClassFromString(@"IGSundialViewerVideoCell"))
            return;
        %init(MGReelsStopLoopingCellHooks);
        BOOL swiftPlayer = objc_getClass("_TtC21IGVideoPlayerKitSwift13IGVideoPlayer") != Nil;
        BOOL statefulPlayer = NSClassFromString(@"IGStatefulVideoPlayer") != Nil;
        if (swiftPlayer)
            %init(MGReelsStopLoopingSwiftPlayerHooks);
        if (statefulPlayer)
            %init(MGReelsStopLoopingStatefulPlayerHooks);
        MGLog(@"StopLooping", @"installed swiftPlayer=%d statefulPlayer=%d", swiftPlayer, statefulPlayer);
    });
}
