#import <objc/message.h>
#import <objc/runtime.h>

#import "../../App/MGPerfMeter.h"
#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/Playback/MGPlaybackPanel.h"
#import "../../Shared/Stories/MGStoryButtonPlacement.h"
#import "../../Shared/Stories/MGStoryDynamicRange.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"

static NSInteger const kMGStoryPlaybackButtonTag = 926011;
// The Story Audio Button's tag; the playback button sits beside it when shown.
static NSInteger const kMGStoryAudioButtonTag = 926004;
static CGFloat const kMGStoryPlaybackButtonSize = 44.0;
static CGFloat const kMGStoryPlaybackButtonSpacing = 4.0;
static const void *kMGStoryPlaybackSpeedLabelAssocKey = &kMGStoryPlaybackSpeedLabelAssocKey;
static const void *kMGStoryPlaybackFooterObserverAssocKey = &kMGStoryPlaybackFooterObserverAssocKey;
static const void *kMGStoryPlaybackPressPausedAssocKey = &kMGStoryPlaybackPressPausedAssocKey;

// Set while MartyGram itself changes a player's speed, so the setter hook can tell
// its own writes from Instagram resetting the speed to 1x.
static BOOL sMGStoryPlaybackApplyingSpeed = NO;

static BOOL MGStoryPlaybackEnabled(void) {
    return MGPlaybackControlsEnabled(MGPlaybackSurfaceStories);
}

static id MGStoryPlaybackSend(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!target || ![target respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSHashTable<UIView *> *MGStoryPlaybackLiveOverlays(void) {
    static NSHashTable<UIView *> *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

// MARK: - Player access

/// Story video views (IGStoryVideoView, and IGStoryModernVideoView on older
/// Instagram) share one playback surface; photo views have a speed setter but no
/// clock, so the clock selectors are what identify a video.
static BOOL MGStoryPlaybackIsVideoView(id view) {
    return [view isKindOfClass:[UIView class]] &&
           [view respondsToSelector:@selector(currentTime)] &&
           [view respondsToSelector:@selector(duration)] &&
           [view respondsToSelector:@selector(seekToTime:)] &&
           [view respondsToSelector:NSSelectorFromString(@"setPlaybackSpeed:")];
}

static UIView *MGStoryPlaybackFindVideoView(UIView *root, NSUInteger depth) {
    if (!root)
        return nil;
    if (MGStoryPlaybackIsVideoView(root))
        return root;
    if (depth >= 3)
        return nil;
    for (UIView *subview in root.subviews) {
        UIView *found = MGStoryPlaybackFindVideoView(subview, depth + 1);
        if (found)
            return found;
    }
    return nil;
}

static UIView *MGStoryPlaybackVideoViewForOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    id mediaView = [MGUtils getIvarForObj:overlayView name:"_mediaView"];
    if (![mediaView isKindOfClass:[UIView class]]) {
        id sectionController = MGStoryPlaybackSend(overlayView, @"mediaOverlayDelegate");
        mediaView = MGStoryPlaybackSend(sectionController, @"mediaView");
    }
    return [mediaView isKindOfClass:[UIView class]] ? MGStoryPlaybackFindVideoView(mediaView, 0) : nil;
}

static id MGStoryPlaybackItem(UIView *videoView) {
    return MGStoryPlaybackSend(videoView, @"item");
}

static double MGStoryPlaybackReadDouble(id target, SEL selector) {
    if (!target || ![target respondsToSelector:selector])
        return 0.0;
    @try {
        return ((double (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return 0.0;
    }
}

static BOOL MGStoryPlaybackIsPlaying(UIView *videoView) {
    SEL selector = @selector(isPlaying);
    if (![videoView respondsToSelector:selector])
        return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(videoView, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL MGStoryPlaybackReachedEnd(UIView *videoView) {
    double duration = MGStoryPlaybackReadDouble(videoView, @selector(duration));
    double current = MGStoryPlaybackReadDouble(videoView, @selector(currentTime));
    // Players can still report playing for a beat after the last frame.
    return duration > 0.0 && current >= duration - 0.15;
}

static void MGStoryPlaybackApplySpeed(UIView *videoView, double speed) {
    SEL selector = NSSelectorFromString(@"setPlaybackSpeed:");
    if (![videoView respondsToSelector:selector])
        return;
    sMGStoryPlaybackApplyingSpeed = YES;
    @try {
        ((void (*)(id, SEL, double))objc_msgSend)(videoView, selector, speed);
    } @catch (__unused NSException *exception) {
    }
    sMGStoryPlaybackApplyingSpeed = NO;
}

static void MGStoryPlaybackSyncSpeed(UIView *videoView) {
    if (!MGStoryPlaybackEnabled() || !MGStoryPlaybackIsVideoView(videoView))
        return;
    double wanted = MGPlaybackSpeedEffective(MGPlaybackSurfaceStories, MGStoryPlaybackItem(videoView));
    double current = MGStoryPlaybackReadDouble(videoView, NSSelectorFromString(@"playbackSpeed"));
    if (current <= 0.0 || fabs(current - wanted) > 0.001)
        MGStoryPlaybackApplySpeed(videoView, wanted);
}

static id MGStoryPlaybackSectionContext(UIView *overlayView) {
    return MGStoryPlaybackSend(overlayView, @"currentSectionContext") ?: MGStoryPlaybackSend(overlayView, @"sectionContext");
}

/// Instagram's story gesture executor, the class that turns a press on the story
/// into a pause and its release into a resume. Newer versions pick it per section
/// (ads use their own); older ones have a single executor class.
static Class MGStoryPlaybackGestureExecutor(id sectionContext) {
    id executor = MGStoryPlaybackSend(sectionContext, @"gestureExecutor");
    if (executor && object_isClass(executor))
        return (Class)executor;
    return MGResolveIGClass(@"IGStoryGestureHandlerExecutor.IGStoryGestureHandlerExecutor", nil);
}

/// Pauses or resumes a story through the same executor calls a finger press
/// makes, so the progress bar, auto-advance timer and player all stay in step.
/// The viewer's own pause toggle is an empty stub on current versions.
static BOOL MGStoryPlaybackSetPressedPause(UIView *overlayView, BOOL paused) {
    id sectionContext = MGStoryPlaybackSectionContext(overlayView);
    Class executor = MGStoryPlaybackGestureExecutor(sectionContext);
    if (!sectionContext || !executor)
        return NO;

    // Pausing goes through the long-press path, which on some Instagram builds
    // also fades the story chrome. The overlay hooks keep it visible while set.
    objc_setAssociatedObject(overlayView, kMGStoryPlaybackPressPausedAssocKey, paused ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        if (paused) {
            SEL selector = NSSelectorFromString(@"performBeginPressing:region:gesture:tapPoint:");
            if (![executor respondsToSelector:selector])
                return NO;
            // The executor expects a live recognizer; a detached one satisfies it
            // without claiming any touch.
            UILongPressGestureRecognizer *gesture = [UILongPressGestureRecognizer new];
            CGPoint center = CGPointMake(CGRectGetMidX(overlayView.bounds), CGRectGetMidY(overlayView.bounds));
            ((void (*)(id, SEL, id, long long, id, CGPoint))objc_msgSend)(executor, selector, sectionContext, 0, gesture, center);
        } else {
            SEL selector = NSSelectorFromString(@"performDidEndPressing:");
            if (![executor respondsToSelector:selector])
                return NO;
            ((void (*)(id, SEL, id))objc_msgSend)(executor, selector, sectionContext);
        }
    } @catch (NSException *exception) {
        MGLog(@"StoryPlayback", @"Executor %@ failed: %@", paused ? @"pause" : @"resume", exception);
        return NO;
    }
    return YES;
}

/// True while the panel holds the story paused. A pause released some other way
/// (a tap on the story, a story change) leaves the video playing, which clears it.
static BOOL MGStoryPlaybackPressPauseActive(UIView *overlayView) {
    if (!objc_getAssociatedObject(overlayView, kMGStoryPlaybackPressPausedAssocKey))
        return NO;
    UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlayView);
    if (videoView && MGStoryPlaybackIsPlaying(videoView)) {
        objc_setAssociatedObject(overlayView, kMGStoryPlaybackPressPausedAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    return YES;
}

static void MGStoryPlaybackWaitForSeek(UIView *videoView, double time, NSUInteger attempt, void (^completion)(void)) {
    __weak UIView *weakVideoView = videoView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongVideoView = weakVideoView;
        double current = MGStoryPlaybackReadDouble(strongVideoView, @selector(currentTime));
        if (!strongVideoView || fabs(current - time) < 0.5 || attempt >= 15) {
            completion();
            return;
        }
        MGStoryPlaybackWaitForSeek(strongVideoView, time, attempt + 1, completion);
    });
}

static MGPlaybackTarget *MGStoryPlaybackTargetForOverlay(UIView *overlayView) {
    __weak UIView *weakOverlay = overlayView;
    MGPlaybackTarget *target = [MGPlaybackTarget new];
    target.isAvailable = ^BOOL {
        UIView *overlay = weakOverlay;
        return overlay.window && MGStoryPlaybackEnabled() && MGStoryPlaybackVideoViewForOverlay(overlay) != nil;
    };
    target.currentTime = ^double {
        return MGStoryPlaybackReadDouble(MGStoryPlaybackVideoViewForOverlay(weakOverlay), @selector(currentTime));
    };
    target.duration = ^double {
        return MGStoryPlaybackReadDouble(MGStoryPlaybackVideoViewForOverlay(weakOverlay), @selector(duration));
    };
    target.isPlaying = ^BOOL {
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(weakOverlay);
        return MGStoryPlaybackIsPlaying(videoView) && !MGStoryPlaybackReachedEnd(videoView);
    };
    target.seek = ^(double time, void (^completion)(void)) {
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(weakOverlay);
        SEL precise = @selector(seekToTime:shouldUsePreciseTime:trigger:);
        @try {
            if ([videoView respondsToSelector:precise]) {
                ((void (*)(id, SEL, double, BOOL, long long))objc_msgSend)(videoView, precise, time, YES, 0);
            } else if ([videoView respondsToSelector:@selector(seekToTime:)]) {
                ((void (*)(id, SEL, double))objc_msgSend)(videoView, @selector(seekToTime:), time);
            }
        } @catch (__unused NSException *exception) {
        }
        // The story view offers no seek callback, so watch the clock reach the target.
        MGStoryPlaybackWaitForSeek(videoView, time, 0, completion);
    };
    target.togglePlayback = ^{
        UIView *overlay = weakOverlay;
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlay);
        if (MGStoryPlaybackReachedEnd(videoView)) {
            // A finished story (auto-advance off) replays from the start.
            MGStoryPlaybackSetPressedPause(overlay, NO);
            @try {
                if ([videoView respondsToSelector:@selector(seekToBeginning)])
                    ((void (*)(id, SEL))objc_msgSend)(videoView, @selector(seekToBeginning));
                if ([videoView respondsToSelector:@selector(play)])
                    ((void (*)(id, SEL))objc_msgSend)(videoView, @selector(play));
            } @catch (__unused NSException *exception) {
            }
            return;
        }
        BOOL playing = MGStoryPlaybackIsPlaying(videoView);
        if (!MGStoryPlaybackSetPressedPause(overlay, playing))
            MGLog(@"StoryPlayback", @"No gesture executor for %@", NSStringFromClass([MGStoryPlaybackSectionContext(overlay) class]));
    };
    target.resumeAfterSeek = ^{
        UIView *overlay = weakOverlay;
        // A pause the panel holds is intentional; only a stalled player is restarted.
        if (objc_getAssociatedObject(overlay, kMGStoryPlaybackPressPausedAssocKey))
            return;
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlay);
        if (MGStoryPlaybackReachedEnd(videoView) || ![videoView respondsToSelector:@selector(play)])
            return;
        MGLog(@"StoryPlayback", @"Restarting playback stalled after seek");
        @try {
            ((void (*)(id, SEL))objc_msgSend)(videoView, @selector(play));
        } @catch (__unused NSException *exception) {
        }
    };
    target.speedItem = ^id {
        return MGStoryPlaybackItem(MGStoryPlaybackVideoViewForOverlay(weakOverlay));
    };
    target.applySpeed = ^(double speed) {
        MGStoryPlaybackApplySpeed(MGStoryPlaybackVideoViewForOverlay(weakOverlay), speed);
    };
    return target;
}

// MARK: - Button

@interface MGStoryPlaybackFooterObserver : NSObject
@property (nonatomic, weak) UIView *overlayView;
@property (nonatomic, weak) UIView *footerView;
@end

@implementation MGStoryPlaybackFooterObserver
- (void)observeFooter:(UIView *)footerView {
    if (self.footerView == footerView)
        return;
    [self stopObserving];
    if (!footerView)
        return;
    self.footerView = footerView;
    [footerView addObserver:self forKeyPath:@"alpha" options:NSKeyValueObservingOptionNew context:NULL];
}

- (void)stopObserving {
    UIView *footerView = self.footerView;
    if (!footerView)
        return;
    @try {
        [footerView removeObserver:self forKeyPath:@"alpha"];
    } @catch (__unused NSException *exception) {
    }
    self.footerView = nil;
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    UIView *button = [self.overlayView viewWithTag:kMGStoryPlaybackButtonTag];
    if (button && [object isKindOfClass:[UIView class]])
        button.alpha = ((UIView *)object).alpha;
}

- (void)dealloc {
    [self stopObserving];
}
@end

static UIImage *MGStoryPlaybackGlyph(void) {
    return [MGAssetUtils resolvedImageNamed:@"playback"
                          fallbackSystemName:@"speedometer"
                                   pointSize:24.0
                                      weight:UIImageSymbolWeightRegular
                                      source:MGResolvedImageSourceInstagramIcon
                               renderingMode:UIImageRenderingModeAlwaysTemplate];
}

static void MGStoryPlaybackUpdateButtonContent(MGChromeButton *button, UIView *videoView) {
    double speed = MGPlaybackSpeedEffective(MGPlaybackSurfaceStories, MGStoryPlaybackItem(videoView));
    BOOL normal = MGPlaybackSpeedIsNormal(speed);

    UILabel *label = objc_getAssociatedObject(button, kMGStoryPlaybackSpeedLabelAssocKey);
    if (!label) {
        label = [UILabel new];
        // Sized to sit with the neighbouring 24pt glyphs; longer values like
        // "1.25×" shrink to fit the 44pt button.
        label.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold]; // mg-font-fixed: stands in for a 24pt glyph in a 44pt button
        label.textAlignment = NSTextAlignmentCenter;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [button addChromeSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.centerXAnchor constraintEqualToAnchor:button.chromeAnchorView.centerXAnchor],
            [label.centerYAnchor constraintEqualToAnchor:button.chromeAnchorView.centerYAnchor],
            [label.widthAnchor constraintLessThanOrEqualToAnchor:button.chromeAnchorView.widthAnchor constant:-4.0],
        ]];
        objc_setAssociatedObject(button, kMGStoryPlaybackSpeedLabelAssocKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (!button.iconView.image)
        button.iconView.image = MGStoryPlaybackGlyph();
    button.iconView.hidden = !normal;
    label.hidden = normal;
    label.text = normal ? nil : MGPlaybackSpeedLabel(speed);
    // Same tint as the glyph, EDR-lifted on HDR stories; the label's layer has to
    // opt in too or the extended-range white clamps to SDR.
    label.textColor = button.iconTint ?: UIColor.whiteColor;
    MGChromeEnableExtendedDynamicRangeContent(label);
    // Mirror the glyph's drop shadow so the text stays legible over bright
    // stories and matches the neighbouring controls.
    CALayer *glyphLayer = button.iconView.layer;
    label.layer.shadowColor = glyphLayer.shadowColor;
    label.layer.shadowOpacity = glyphLayer.shadowOpacity;
    label.layer.shadowRadius = glyphLayer.shadowRadius;
    label.layer.shadowOffset = glyphLayer.shadowOffset;
    label.layer.masksToBounds = NO;
    button.accessibilityValue = MGPlaybackSpeedLabel(speed);
}

static void MGStoryPlaybackRemoveButton(UIView *overlayView) {
    UIView *button = [overlayView viewWithTag:kMGStoryPlaybackButtonTag];
    if (!button)
        return;
    if (MGPlaybackPanelIsPresentedForAnchor(button))
        MGPlaybackPanelDismiss(YES);
    [button removeFromSuperview];
}

static CGRect MGStoryPlaybackButtonFrame(UIView *overlayView) {
    CGRect floatingFrame = MGStoryFloatingButtonFrame(overlayView, kMGStoryPlaybackButtonSize);
    if (CGRectIsEmpty(floatingFrame))
        return CGRectZero;

    CGFloat x = MAX(6.0, overlayView.safeAreaInsets.left + 6.0);
    UIView *audioButton = [overlayView viewWithTag:kMGStoryAudioButtonTag];
    if (audioButton && !audioButton.hidden && audioButton.superview == overlayView)
        x = CGRectGetMaxX(audioButton.frame) + kMGStoryPlaybackButtonSpacing;
    return CGRectMake(x, CGRectGetMinY(floatingFrame), kMGStoryPlaybackButtonSize, kMGStoryPlaybackButtonSize);
}

static void MGStoryPlaybackInstallButton(UIView *overlayView) {
    if (!overlayView)
        return;

    [MGStoryPlaybackLiveOverlays() addObject:overlayView];
    UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlayView);
    if (!MGStoryPlaybackEnabled() || !videoView || MGIsDirectVisualViewerAncestor(overlayView)) {
        MGStoryPlaybackRemoveButton(overlayView);
        return;
    }

    CGRect frame = MGStoryPlaybackButtonFrame(overlayView);
    if (CGRectIsEmpty(frame))
        return;

    MGChromeButton *button = (MGChromeButton *)[overlayView viewWithTag:kMGStoryPlaybackButtonTag];
    if (![button isKindOfClass:[MGChromeButton class]]) {
        [button removeFromSuperview];
        button = [[MGChromeButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:kMGStoryPlaybackButtonSize];
        button.tag = kMGStoryPlaybackButtonTag;
        button.adjustsImageWhenHighlighted = YES;
        button.showsMenuAsPrimaryAction = NO;
        button.clipsToBounds = NO;
        button.iconView.image = MGStoryPlaybackGlyph();
        [button addTarget:overlayView action:@selector(mg_storyPlaybackButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [overlayView addSubview:button];
    }

    button.accessibilityLabel = MGL(@"PLAYBACK_PANEL_OPEN_ACCESSIBILITY_LABEL");
    button.translatesAutoresizingMaskIntoConstraints = YES;
    if (!CGRectEqualToRect(button.frame, frame))
        button.frame = frame;
    MGApplyButtonStyle(button, MGActionButtonSourceDirect);
    MGStoryApplyDynamicRangeToButton(button);
    MGStoryPlaybackUpdateButtonContent(button, videoView);
    [overlayView bringSubviewToFront:button];

    MGStoryPlaybackFooterObserver *observer = objc_getAssociatedObject(overlayView, kMGStoryPlaybackFooterObserverAssocKey);
    if (!observer) {
        observer = [MGStoryPlaybackFooterObserver new];
        observer.overlayView = overlayView;
        objc_setAssociatedObject(overlayView, kMGStoryPlaybackFooterObserverAssocKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *footer = [MGUtils getIvarForObj:overlayView name:"_footerContainerView"];
    footer = [footer isKindOfClass:[UIView class]] ? footer : nil;
    [observer observeFooter:footer];
    button.alpha = footer ? footer.alpha : 1.0;
}

static void MGStoryPlaybackRefreshAllOverlays(void) {
    for (UIView *overlayView in MGStoryPlaybackLiveOverlays().allObjects) {
        MGStoryPlaybackInstallButton(overlayView);
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlayView);
        if (videoView)
            MGStoryPlaybackSyncSpeed(videoView);
    }
}

static void MGStoryPlaybackRefreshSectionOverlay(id sectionController) {
    UIView *overlayView = MGStoryPlaybackSend(sectionController, @"overlayView");
    if (![overlayView isKindOfClass:[UIView class]])
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        MGStoryPlaybackInstallButton(overlayView);
        UIView *videoView = MGStoryPlaybackVideoViewForOverlay(overlayView);
        if (videoView)
            MGStoryPlaybackSyncSpeed(videoView);
    });
}

// MARK: - Hooks

static void MGStoryPlaybackFilterIncomingSpeed(id videoView, double *speed) {
    // Instagram drops the player back to 1x when its hold-to-fast-forward ends
    // and when it reconfigures a reused view. Keep the chosen speed instead;
    // any other speed (its own 2x fast-forward) passes through untouched.
    if (sMGStoryPlaybackApplyingSpeed || !MGPlaybackSpeedIsNormal(*speed) || !MGStoryPlaybackEnabled())
        return;
    double wanted = MGPlaybackSpeedEffective(MGPlaybackSurfaceStories, MGStoryPlaybackItem(videoView));
    if (!MGPlaybackSpeedIsNormal(wanted))
        *speed = wanted;
}

%group MGStoryVideoViewSpeedHooks

%hook IGStoryVideoView
- (void)setPlaybackSpeed:(double)speed {
    MGStoryPlaybackFilterIncomingSpeed(self, &speed);
    %orig(speed);
}

- (void)play {
    %orig;
    MGStoryPlaybackSyncSpeed((UIView *)self);
}
%end

%end

// Older Instagram versions render some stories with a separate modern video view
// class that is not a subclass of IGStoryVideoView.
%group MGStoryModernVideoViewSpeedHooks

%hook IGStoryModernVideoView
- (void)setPlaybackSpeed:(double)speed {
    MGStoryPlaybackFilterIncomingSpeed(self, &speed);
    %orig(speed);
}

- (void)play {
    %orig;
    MGStoryPlaybackSyncSpeed((UIView *)self);
}
%end

%end

%group MGStoryPlaybackControlsHooks

%hook IGStoryFullscreenOverlayView
- (void)setChromeHidden:(BOOL)hidden {
    if (hidden && MGStoryPlaybackPressPauseActive((UIView *)self)) {
        MGLog(@"StoryPlayback", @"Kept chrome visible during panel pause");
        return;
    }
    %orig(hidden);
}

- (void)hideOverlaysExcludingSponsoredStory:(BOOL)excludingSponsoredStory {
    if (MGStoryPlaybackPressPauseActive((UIView *)self)) {
        MGLog(@"StoryPlayback", @"Kept overlays visible during panel pause");
        return;
    }
    %orig(excludingSponsoredStory);
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoryPlaybackControls.layoutSubviews");
    MGStoryPlaybackInstallButton((UIView *)self);
}

%new - (void)mg_storyPlaybackButtonTapped:(UIButton *)sender {
    UIView *overlayView = (UIView *)self;
    if (!MGStoryPlaybackEnabled() || !MGStoryPlaybackVideoViewForOverlay(overlayView))
        return;

    if (MGPlaybackPanelIsPresentedForAnchor(sender)) {
        MGPlaybackPanelDismiss(YES);
        return;
    }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    MGPlaybackPanelPresent(sender, MGPlaybackSurfaceStories, MGStoryPlaybackTargetForOverlay(overlayView));
}
%end

%hook IGStoryFullscreenSectionController
- (void)didUpdateToObject:(id)object {
    %orig(object);
    MGStoryPlaybackRefreshSectionOverlay(self);
}

- (void)didSelectItemAtIndex:(long long)index {
    %orig(index);
    MGStoryPlaybackRefreshSectionOverlay(self);
}
%end

%hook IGStoryViewerViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig(animated);
    UIViewController *controller = (UIViewController *)self;
    UIViewController *container = controller.navigationController ?: controller.parentViewController;
    // Only a real close ends the session; covering the viewer with a sheet or
    // pushing a profile over it does not.
    if (controller.isBeingDismissed || controller.isMovingFromParentViewController ||
        container.isBeingDismissed || container.isMovingFromParentViewController) {
        MGPlaybackPanelDismiss(NO);
        if (MGPlaybackSpeedCurrentScope(MGPlaybackSurfaceStories) != MGPlaybackSpeedScopeAlways)
            MGPlaybackSpeedEndSession(MGPlaybackSurfaceStories);
    }
}
%end

%end

extern "C" void MGInstallStoryPlaybackControlsHooksIfEnabled(void) {
    // Installed regardless of the preference: Stories preferences can be
    // account-scoped and toggled while a viewer is already on screen, and every
    // hook re-checks the preference at call time.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:MGPlaybackSpeedDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *notification) {
                                                          if ([notification.object integerValue] == MGPlaybackSurfaceStories)
                                                              MGStoryPlaybackRefreshAllOverlays();
                                                      }];
        if (NSClassFromString(@"IGStoryVideoView")) {
            %init(MGStoryVideoViewSpeedHooks);
        }
        if (NSClassFromString(@"IGStoryModernVideoView")) {
            %init(MGStoryModernVideoViewSpeedHooks);
        }
        %init(MGStoryPlaybackControlsHooks, IGStoryFullscreenSectionController = MGStoryFullscreenSectionControllerClass());
    });
}
