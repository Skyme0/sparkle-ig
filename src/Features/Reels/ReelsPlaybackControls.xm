#import <objc/message.h>
#import <objc/runtime.h>

#import "../../App/MGPerfMeter.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/Playback/MGPlaybackPanel.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"

static NSString *const kMGReelsMoreButtonIdentifier = @"more-options-button";
static NSInteger const kMGReelsSpeedBadgeTag = 926012;
// MartyGram's Reels action button; the speed text sits above it when present.
static NSInteger const kMGReelsActionButtonTag = 921342;
static const void *kMGReelsMoreLongPressAssocKey = &kMGReelsMoreLongPressAssocKey;
static const void *kMGReelsSpeedLabelAssocKey = &kMGReelsSpeedLabelAssocKey;

// Set while MartyGram drives the cell, so the hooks below can tell its own calls
// from Instagram's.
static BOOL sMGReelsPlaybackApplyingSpeed = NO;
static BOOL sMGReelsPlaybackTogglingPlayback = NO;

// Instagram's playback reason codes are an unexported enum that differs between
// versions. Reusing the codes Instagram itself last passed to the cell keeps a
// MartyGram pause/play indistinguishable from the app's own.
static long long sMGReelsLastPauseReason = 0;
static long long sMGReelsLastPlayReason = 0;
static const void *kMGReelsPausedByPanelAssocKey = &kMGReelsPausedByPanelAssocKey;

static BOOL MGReelsPlaybackEnabled(void) {
    return MGPlaybackControlsEnabled(MGPlaybackSurfaceReels);
}

static id MGReelsPlaybackSend(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!target || ![target respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static double MGReelsPlaybackReadDouble(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!target || ![target respondsToSelector:selector])
        return 0.0;
    @try {
        return ((double (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return 0.0;
    }
}

static NSHashTable<UIView *> *MGReelsPlaybackLiveUFIs(void) {
    static NSHashTable<UIView *> *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

// MARK: - Cell access

/// The reel cell that contains `view`, resolved by walking up from the UFI rather
/// than picking the centered cell, which drifts while the feed scrolls.
static UICollectionViewCell *MGReelsPlaybackVideoCellForView(UIView *view) {
    Class videoCellClass = NSClassFromString(@"IGSundialViewerVideoCell");
    if (!videoCellClass)
        return nil;
    UIView *current = view;
    for (NSInteger depth = 0; current && depth < 25; depth++) {
        if ([current isKindOfClass:videoCellClass])
            return (UICollectionViewCell *)current;
        current = current.superview;
    }
    return nil;
}

static id MGReelsPlaybackVideoView(UICollectionViewCell *cell) {
    id videoView = MGReelsPlaybackSend(cell, @"videoView");
    return [videoView respondsToSelector:NSSelectorFromString(@"totalPlaybackTime")] ? videoView : nil;
}

static id MGReelsPlaybackItem(UICollectionViewCell *cell) {
    if (!cell)
        return nil;
    return MGSundialCellMedia(cell) ?: MGReelsPlaybackSend(cell, @"video");
}

static BOOL MGReelsPlaybackCellIsOnScreen(UICollectionViewCell *cell) {
    UIWindow *window = cell.window;
    if (!window || cell.hidden)
        return NO;
    CGRect frame = [cell convertRect:cell.bounds toView:nil];
    CGFloat midY = CGRectGetMidY(frame);
    CGFloat midX = CGRectGetMidX(frame);
    return CGRectContainsPoint(window.bounds, CGPointMake(midX, midY));
}

static void MGReelsPlaybackApplySpeed(UICollectionViewCell *cell, double speed) {
    SEL selector = NSSelectorFromString(@"setPlaybackSpeed:");
    if (![cell respondsToSelector:selector])
        return;
    sMGReelsPlaybackApplyingSpeed = YES;
    @try {
        ((void (*)(id, SEL, float))objc_msgSend)(cell, selector, (float)speed);
    } @catch (__unused NSException *exception) {
    }
    sMGReelsPlaybackApplyingSpeed = NO;
}

static BOOL MGReelsPlaybackIsPlaying(UICollectionViewCell *cell) {
    SEL selector = @selector(isPlaying);
    if (![cell respondsToSelector:selector])
        return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(cell, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static void MGReelsPlaybackSendReason(UICollectionViewCell *cell, NSString *selectorName, long long reason) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![cell respondsToSelector:selector])
        return;
    sMGReelsPlaybackTogglingPlayback = YES;
    @try {
        ((void (*)(id, SEL, long long))objc_msgSend)(cell, selector, reason);
    } @catch (__unused NSException *exception) {
    }
    sMGReelsPlaybackTogglingPlayback = NO;
}

/// The cell's media gesture controller. IG 452 rewrote the cell in Swift and made
/// it a lazy var, so its storage ivar lost the plain `_gestureController` name.
static id MGReelsPlaybackGestureController(UICollectionViewCell *cell) {
    return [MGUtils getIvarForObj:cell name:"_gestureController"]
               ?: [MGUtils getIvarForObj:cell name:"$__lazy_storage_$_gestureController"];
}

/// The cell's own single-tap recognizer, which Instagram's tap handler expects.
static UIGestureRecognizer *MGReelsPlaybackSingleTapRecognizer(id gestureController) {
    // A Swift stored property on current versions, an Objective-C ivar on older ones.
    for (NSString *name in @[ @"singleTapRecognizer", @"_singleTapRecognizer" ]) {
        id recognizer = [MGUtils getIvarForObj:gestureController name:name.UTF8String];
        if ([recognizer isKindOfClass:[UIGestureRecognizer class]])
            return recognizer;
    }
    return nil;
}

/// Toggles playback the way a tap on the reel does when Instagram's tap-to-pause
/// is on. Instagram then owns the pause: its paused overlay, indicator and resume
/// tap all stay in step with the panel. Returns NO when the tap does something
/// else on this version or account (such as muting), or the pieces are missing.
static BOOL MGReelsPlaybackToggleThroughTap(UICollectionViewCell *cell) {
    id sectionController = MGReelsPlaybackSend(cell, @"delegate");
    id configuration = MGReelsPlaybackSend(sectionController, @"playbackControlsTestConfiguration")
                           ?: [MGUtils getIvarForObj:sectionController name:"_playbackControlsTestConfiguration"];
    SEL tapToPauseEnabled = NSSelectorFromString(@"tapToPauseEnabled");
    if (![configuration respondsToSelector:tapToPauseEnabled] ||
        !((BOOL (*)(id, SEL))objc_msgSend)(configuration, tapToPauseEnabled))
        return NO;

    id gestureController = MGReelsPlaybackGestureController(cell);
    UIGestureRecognizer *recognizer = MGReelsPlaybackSingleTapRecognizer(gestureController);
    SEL singleTap = @selector(gestureController:didObserveSingleTap:);
    if (!gestureController || !recognizer || ![cell respondsToSelector:singleTap])
        return NO;
    @try {
        ((void (*)(id, SEL, id, id))objc_msgSend)(cell, singleTap, gestureController, recognizer);
    } @catch (NSException *exception) {
        MGLog(@"ReelsPlayback", @"Tap toggle failed: %@", exception);
        return NO;
    }
    return YES;
}

static MGPlaybackTarget *MGReelsPlaybackTargetForCell(UICollectionViewCell *cell) {
    __weak UICollectionViewCell *weakCell = cell;
    MGPlaybackTarget *target = [MGPlaybackTarget new];
    target.isAvailable = ^BOOL {
        UICollectionViewCell *strongCell = weakCell;
        return MGReelsPlaybackEnabled() && MGReelsPlaybackCellIsOnScreen(strongCell) && MGReelsPlaybackVideoView(strongCell) != nil;
    };
    target.currentTime = ^double {
        return MGReelsPlaybackReadDouble(MGReelsPlaybackVideoView(weakCell), @"currentPlaybackTime");
    };
    target.duration = ^double {
        return MGReelsPlaybackReadDouble(MGReelsPlaybackVideoView(weakCell), @"totalPlaybackTime");
    };
    target.isPlaying = ^BOOL {
        return MGReelsPlaybackIsPlaying(weakCell);
    };
    target.seek = ^(double time, void (^completion)(void)) {
        UICollectionViewCell *strongCell = weakCell;
        SEL cellSeek = NSSelectorFromString(@"seekToTime:preciseTime:trigger:isSeekingOnTap:completionHandler:");
        SEL viewSeek = NSSelectorFromString(@"seekToTime:preciseTime:trigger:completionHandler:");
        // The handler's arguments differ between versions and are not needed.
        id handler = ^{
            completion();
        };
        @try {
            if ([strongCell respondsToSelector:cellSeek]) {
                ((void (*)(id, SEL, double, BOOL, long long, BOOL, id))objc_msgSend)(strongCell, cellSeek, time, YES, 0, NO, handler);
                return;
            }
            id videoView = MGReelsPlaybackVideoView(strongCell);
            if ([videoView respondsToSelector:viewSeek]) {
                ((void (*)(id, SEL, double, BOOL, long long, id))objc_msgSend)(videoView, viewSeek, time, YES, 0, handler);
                return;
            }
        } @catch (__unused NSException *exception) {
        }
        completion();
    };
    target.togglePlayback = ^{
        UICollectionViewCell *strongCell = weakCell;
        BOOL pausing = MGReelsPlaybackIsPlaying(strongCell);
        if (!objc_getAssociatedObject(strongCell, kMGReelsPausedByPanelAssocKey) && MGReelsPlaybackToggleThroughTap(strongCell))
            return;
        if (pausing)
            MGReelsPlaybackSendReason(strongCell, @"pauseWithReason:", sMGReelsLastPauseReason);
        else
            MGReelsPlaybackSendReason(strongCell, @"playWithReason:", sMGReelsLastPlayReason);
        // Instagram's own tap handler doesn't recognise a pause it didn't start,
        // so remember it and let the next tap on the reel resume.
        objc_setAssociatedObject(strongCell, kMGReelsPausedByPanelAssocKey, pausing ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    };
    target.resumeAfterSeek = ^{
        UICollectionViewCell *strongCell = weakCell;
        // A pause the panel holds is intentional; only a stalled player is restarted.
        if (objc_getAssociatedObject(strongCell, kMGReelsPausedByPanelAssocKey))
            return;
        MGLog(@"ReelsPlayback", @"Restarting playback stalled after seek");
        MGReelsPlaybackSendReason(strongCell, @"playWithReason:", sMGReelsLastPlayReason);
    };
    target.speedItem = ^id {
        return MGReelsPlaybackItem(weakCell);
    };
    target.applySpeed = ^(double speed) {
        MGReelsPlaybackApplySpeed(weakCell, speed);
    };
    return target;
}

/// The speed to pass on for a speed Instagram sets on `view` (the reel cell or its
/// video view). Instagram resets reels to 1x after its hold-for-2x gesture, on
/// reuse and when a reel starts; those resets keep the chosen speed instead, while
/// its own 2x passes through untouched.
static float MGReelsPlaybackIncomingSpeed(UIView *view, float speed) {
    if (sMGReelsPlaybackApplyingSpeed || !MGPlaybackSpeedIsNormal(speed) || !MGReelsPlaybackEnabled())
        return speed;
    UICollectionViewCell *cell = MGReelsPlaybackVideoCellForView(view);
    if (!cell)
        return speed;
    double wanted = MGPlaybackSpeedEffective(MGPlaybackSurfaceReels, MGReelsPlaybackItem(cell));
    if (MGPlaybackSpeedIsNormal(wanted))
        return speed;
    MGLog(@"ReelsPlayback", @"Kept %.2fx over a 1x reset on %@", wanted, NSStringFromClass(view.class));
    return (float)wanted;
}

static void MGReelsPlaybackSyncSpeed(UICollectionViewCell *cell) {
    if (!MGReelsPlaybackEnabled() || !cell)
        return;
    double wanted = MGPlaybackSpeedEffective(MGPlaybackSurfaceReels, MGReelsPlaybackItem(cell));
    // The cell reports its speed as a boxed number that can be nil before playback.
    id reported = MGReelsPlaybackSend(cell, @"playbackSpeed");
    double current = [reported respondsToSelector:@selector(doubleValue)] ? [reported doubleValue] : 1.0;
    if (fabs(current - wanted) > 0.001)
        MGReelsPlaybackApplySpeed(cell, wanted);
}

// MARK: - More button + badge

static UIView *MGReelsSearchMoreButton(UIView *root, NSUInteger depth) {
    if (!root)
        return nil;
    if ([root.accessibilityIdentifier hasSuffix:kMGReelsMoreButtonIdentifier])
        return root;
    if (depth >= 5)
        return nil;
    for (UIView *subview in root.subviews) {
        UIView *found = MGReelsSearchMoreButton(subview, depth + 1);
        if (found)
            return found;
    }
    return nil;
}

/// The reel's more button. It is a UIControl (not a UIButton) exposed by the
/// vertical UFI on every supported version; the identifier search is a fallback.
static UIView *MGReelsFindMoreButton(UIView *verticalUFI) {
    id button = MGReelsPlaybackSend(verticalUFI, @"moreOptionsButton");
    if ([button isKindOfClass:[UIView class]])
        return (UIView *)button;
    return MGReelsSearchMoreButton(verticalUFI, 0);
}

@interface MGReelsPlaybackGestureHandler : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer;
- (void)handleBadgeTap:(UIButton *)badge;
@end

static void MGReelsPresentPanel(UIView *anchor, UIView *source) {
    UICollectionViewCell *cell = MGReelsPlaybackVideoCellForView(anchor);
    if (!MGReelsPlaybackEnabled() || !MGReelsPlaybackVideoView(cell)) {
        MGLog(@"ReelsPlayback", @"Panel unavailable: enabled=%d cell=%@ videoView=%@",
               MGReelsPlaybackEnabled(), NSStringFromClass(cell.class),
               NSStringFromClass([MGReelsPlaybackSend(cell, @"videoView") class]));
        return;
    }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    MGPlaybackPanelPresentFromSource(anchor, source, MGPlaybackSurfaceReels, MGReelsPlaybackTargetForCell(cell));
}

@implementation MGReelsPlaybackGestureHandler

+ (instancetype)shared {
    static MGReelsPlaybackGestureHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handler = [MGReelsPlaybackGestureHandler new];
    });
    return handler;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan)
        return;
    MGReelsPresentPanel(recognizer.view, recognizer.view);
}

- (void)handleBadgeTap:(UIButton *)badge {
    // Grow out of the speed text, but tie the panel's lifetime to the more button:
    // the text disappears as soon as the speed returns to 1x, which would take the
    // panel down with it.
    UIView *moreButton = MGReelsFindMoreButton(badge.superview);
    MGReelsPresentPanel(moreButton.window ? moreButton : badge, badge);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return MGReelsPlaybackEnabled();
}

// Win against Instagram's own recognizers on the button and the UFI column (such
// as its hold-for-2x gesture), so a long press opens the panel and nothing else.
// The feed's scroll pan is left alone so a swipe starting on the button still
// scrolls immediately.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return ![otherGestureRecognizer.view isKindOfClass:[UIScrollView class]];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}
@end

/// The speed text inside the indicator. It lives in an MGChromeCanvas rather
/// than being the button's own title, so "Hide UI on Capture" redacts it.
static UILabel *MGReelsSpeedIndicatorLabel(UIButton *indicator) {
    return objc_getAssociatedObject(indicator, kMGReelsSpeedLabelAssocKey);
}

static UIButton *MGReelsSpeedIndicator(UIView *verticalUFI) {
    UIView *existing = [verticalUFI viewWithTag:kMGReelsSpeedBadgeTag];
    if ([existing isKindOfClass:[UIButton class]])
        return (UIButton *)existing;

    // The button stays the tap target; only the visible text is redacted.
    UIButton *indicator = [UIButton buttonWithType:UIButtonTypeCustom];
    indicator.tag = kMGReelsSpeedBadgeTag;
    indicator.adjustsImageWhenHighlighted = NO;
    indicator.accessibilityLabel = MGL(@"PLAYBACK_PANEL_OPEN_ACCESSIBILITY_LABEL");
    [indicator addTarget:[MGReelsPlaybackGestureHandler shared]
                  action:@selector(handleBadgeTap:)
        forControlEvents:UIControlEventTouchUpInside];

    MGChromeCanvas *canvas = [[MGChromeCanvas alloc] init];
    canvas.userInteractionEnabled = NO;
    [indicator addSubview:canvas];

    UILabel *label = [UILabel new];
    label.font = [UIFont monospacedDigitSystemFontOfSize:16.0 weight:UIFontWeightBold]; // mg-font-fixed: sits among Instagram's fixed-size UFI glyphs
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    // Matches the shadow Instagram puts under the UFI glyphs over bright video.
    label.layer.shadowColor = UIColor.blackColor.CGColor;
    label.layer.shadowOpacity = 0.24;
    label.layer.shadowRadius = 1.8;
    label.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    label.layer.masksToBounds = NO;
    [canvas.contentContainer addSubview:label];

    // Pinned to the canvas itself, never to contentContainer: the canvas
    // re-parents its children once the secure layer materialises.
    [NSLayoutConstraint activateConstraints:@[
        [canvas.leadingAnchor constraintEqualToAnchor:indicator.leadingAnchor],
        [canvas.trailingAnchor constraintEqualToAnchor:indicator.trailingAnchor],
        [canvas.topAnchor constraintEqualToAnchor:indicator.topAnchor],
        [canvas.bottomAnchor constraintEqualToAnchor:indicator.bottomAnchor],
        [label.centerXAnchor constraintEqualToAnchor:canvas.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:canvas.centerYAnchor],
    ]];
    objc_setAssociatedObject(indicator, kMGReelsSpeedLabelAssocKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [verticalUFI addSubview:indicator];
    return indicator;
}

/// The Reels UFI glyph tint, which Instagram lifts into extended range on HDR reels.
static UIColor *MGReelsNativeUFITint(UIView *verticalUFI) {
    id likeButton = MGReelsPlaybackSend(verticalUFI, @"ufiLikeButton");
    if (![likeButton isKindOfClass:[UIButton class]])
        return UIColor.whiteColor;
    UIButton *like = (UIButton *)likeButton;
    return like.imageView.tintColor ?: like.tintColor ?: UIColor.whiteColor;
}

/// Copies the action button's glyph shadow, which itself mirrors the UFI's, so
/// the speed text and the button read as one column.
static void MGReelsMirrorShadow(CALayer *source, CALayer *target) {
    if (!source || !target || !source.shadowColor)
        return;
    if (target.shadowOpacity != source.shadowOpacity)
        target.shadowOpacity = source.shadowOpacity;
    if (target.shadowRadius != source.shadowRadius)
        target.shadowRadius = source.shadowRadius;
    if (!CGSizeEqualToSize(target.shadowOffset, source.shadowOffset))
        target.shadowOffset = source.shadowOffset;
    if (!CGColorEqualToColor(target.shadowColor, source.shadowColor))
        target.shadowColor = source.shadowColor;
}

/// The topmost element of the action column the indicator sits above: MartyGram's
/// action button when it is shown, otherwise Instagram's like button.
static UIView *MGReelsIndicatorAnchor(UIView *verticalUFI) {
    // The action button is hosted outside the UFI, in an ancestor a few levels
    // up (beside the overlay's Metal layer view), so search the ancestors'
    // direct children rather than only the UFI's siblings.
    UIView *actionButton = nil;
    UIView *ancestor = verticalUFI.superview;
    for (NSInteger depth = 0; ancestor && !actionButton && depth < 5; depth++) {
        for (UIView *subview in ancestor.subviews) {
            if (subview.tag == kMGReelsActionButtonTag) {
                actionButton = subview;
                break;
            }
        }
        ancestor = ancestor.superview;
    }
    // Alpha is deliberately ignored: the button follows the UFI's fades, and a
    // layout pass at the start of a fade-in would otherwise anchor to the like
    // button and overlap the action button until the next pass.
    if (actionButton && !actionButton.hidden)
        return actionButton;
    id likeButton = MGReelsPlaybackSend(verticalUFI, @"ufiLikeButton");
    return [likeButton isKindOfClass:[UIView class]] ? (UIView *)likeButton : nil;
}

/// Plain speed text over the action column, tinted and EDR-composited like the
/// column's glyphs.
static void MGReelsUpdateSpeedBadge(UIView *verticalUFI, UIView *moreButton) {
    UICollectionViewCell *cell = MGReelsPlaybackVideoCellForView(verticalUFI);
    double speed = cell ? MGPlaybackSpeedEffective(MGPlaybackSurfaceReels, MGReelsPlaybackItem(cell)) : 1.0;
    UIView *existing = [verticalUFI viewWithTag:kMGReelsSpeedBadgeTag];
    UIView *anchor = MGReelsIndicatorAnchor(verticalUFI);
    if (!MGReelsPlaybackEnabled() || !cell || !anchor || MGPlaybackSpeedIsNormal(speed)) {
        [existing removeFromSuperview];
        return;
    }

    UIButton *indicator = MGReelsSpeedIndicator(verticalUFI);
    UILabel *textLabel = MGReelsSpeedIndicatorLabel(indicator);
    NSString *label = MGPlaybackSpeedLabel(speed);
    if (![textLabel.text isEqualToString:label]) {
        [UIView performWithoutAnimation:^{
            textLabel.text = label;
            [indicator layoutIfNeeded];
        }];
    }
    indicator.accessibilityValue = label;

    textLabel.textColor = MGReelsNativeUFITint(verticalUFI);
    if ([anchor isKindOfClass:[MGChromeButton class]])
        MGReelsMirrorShadow(((MGChromeButton *)anchor).iconView.layer, textLabel.layer);
    MGChromeEnableExtendedDynamicRangeContent(indicator);
    MGChromeEnableExtendedDynamicRangeContent(textLabel);
    // The UFI rasterizes. With an EDR sublayer but no EDR on the UFI layer
    // itself, its cache clamps Instagram's HDR glyphs until something redraws it.
    MGChromeEnableExtendedDynamicRangeContent(verticalUFI);

    CGSize size = [textLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, 28.0)];
    size.width = MAX(size.width, 44.0);
    size.height = 28.0;
    CGRect anchorFrame = [anchor convertRect:anchor.bounds toView:verticalUFI];
    CGRect frame = CGRectMake(round(CGRectGetMidX(anchorFrame) - size.width / 2.0),
                              CGRectGetMinY(anchorFrame) - size.height - 2.0,
                              size.width,
                              size.height);
    if (!CGRectEqualToRect(indicator.frame, frame))
        indicator.frame = frame;
    indicator.alpha = moreButton ? moreButton.alpha : 1.0;
    [verticalUFI bringSubviewToFront:indicator];
    if (moreButton)
        MGPlaybackPanelAdoptSource(moreButton, indicator);
}

static void MGReelsInstallPlaybackControls(UIView *verticalUFI) {
    if (!verticalUFI)
        return;

    [MGReelsPlaybackLiveUFIs() addObject:verticalUFI];
    UIView *moreButton = MGReelsFindMoreButton(verticalUFI);
    if (!moreButton && MGReelsPlaybackEnabled())
        MGLog(@"ReelsPlayback", @"No more button in %@", NSStringFromClass(verticalUFI.class));
    if (moreButton && !objc_getAssociatedObject(moreButton, kMGReelsMoreLongPressAssocKey)) {
        MGReelsPlaybackGestureHandler *handler = [MGReelsPlaybackGestureHandler shared];
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:handler
                                                                                                 action:@selector(handleLongPress:)];
        longPress.minimumPressDuration = 0.4;
        longPress.delegate = handler;
        [moreButton addGestureRecognizer:longPress];
        objc_setAssociatedObject(moreButton, kMGReelsMoreLongPressAssocKey, longPress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    verticalUFI.clipsToBounds = NO;
    MGReelsUpdateSpeedBadge(verticalUFI, moreButton);
}

static void MGReelsRefreshAllPlaybackControls(void) {
    for (UIView *verticalUFI in MGReelsPlaybackLiveUFIs().allObjects) {
        MGReelsInstallPlaybackControls(verticalUFI);
        MGReelsPlaybackSyncSpeed(MGReelsPlaybackVideoCellForView(verticalUFI));
    }
}

// MARK: - Hooks

%group MGReelsPlaybackControlsUFIHooks

%hook IGSundialViewerVerticalUFI
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ReelsPlaybackControls.layoutSubviews");
    MGReelsInstallPlaybackControls((UIView *)self);
}
%end

%end

// The speed and play choke points sit on the reel's video view. Every speed and
// play the cell forwards reaches it through an Objective-C protocol, but since
// IG 452 rewrote the cell in Swift, Instagram's own calls into the cell no longer
// pass through the cell's Objective-C methods. One group per video view class.
%group MGReelsPlaybackVideoViewHooks
%hook MGReelsPlaybackVideoViewClass
- (void)setPlaybackSpeed:(float)speed {
    %orig(MGReelsPlaybackIncomingSpeed((UIView *)self, speed));
}

- (void)playWithReason:(long long)reason {
    %orig(reason);
    if (MGReelsPlaybackEnabled())
        MGReelsPlaybackSyncSpeed(MGReelsPlaybackVideoCellForView((UIView *)self));
}
%end
%end

%group MGReelsPlaybackModernVideoViewHooks
%hook MGReelsPlaybackModernVideoViewClass
- (void)setPlaybackSpeed:(float)speed {
    %orig(MGReelsPlaybackIncomingSpeed((UIView *)self, speed));
}

- (void)playWithReason:(long long)reason {
    %orig(reason);
    if (MGReelsPlaybackEnabled())
        MGReelsPlaybackSyncSpeed(MGReelsPlaybackVideoCellForView((UIView *)self));
}
%end
%end

// Fallback when neither video view class resolves.
%group MGReelsPlaybackCellSpeedHooks
%hook IGSundialViewerVideoCell
- (void)setPlaybackSpeed:(float)speed {
    %orig(MGReelsPlaybackIncomingSpeed((UIView *)self, speed));
}
%end
%end

%group MGReelsPlaybackControlsHooks

%hook IGSundialViewerVideoCell
- (void)gestureController:(id)controller didObserveSingleTap:(id)tap {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if ([objc_getAssociatedObject(cell, kMGReelsPausedByPanelAssocKey) boolValue]) {
        objc_setAssociatedObject(cell, kMGReelsPausedByPanelAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!MGReelsPlaybackIsPlaying(cell)) {
            MGReelsPlaybackSendReason(cell, @"playWithReason:", sMGReelsLastPlayReason);
            return;
        }
    }
    %orig(controller, tap);
}

- (void)playWithReason:(long long)reason {
    if (!sMGReelsPlaybackTogglingPlayback) {
        sMGReelsLastPlayReason = reason;
        objc_setAssociatedObject(self, kMGReelsPausedByPanelAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig(reason);
    MGReelsPlaybackSyncSpeed((UICollectionViewCell *)self);
}

- (void)pauseWithReason:(long long)reason {
    if (!sMGReelsPlaybackTogglingPlayback)
        sMGReelsLastPauseReason = reason;
    %orig(reason);
}
%end

%hook IGSundialFeedViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig(animated);
    MGPlaybackPanelDismiss(NO);
    if (MGPlaybackSpeedCurrentScope(MGPlaybackSurfaceReels) != MGPlaybackSpeedScopeAlways)
        MGPlaybackSpeedEndSession(MGPlaybackSurfaceReels);
}
%end

%end

extern "C" void MGInstallReelsPlaybackControlsHooksIfEnabled(void) {
    // IG 436+ registers the Reels UFI under a Swift-mangled name; bail without
    // burning the once token so a later surface pass can retry.
    Class ufiClass = MGReelsVerticalUFIClass();
    if (!ufiClass)
        return;

    // Installed regardless of the preference so it can be toggled while Reels is
    // open; every hook re-checks the preference at call time.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:MGPlaybackSpeedDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *notification) {
                                                          if ([notification.object integerValue] == MGPlaybackSurfaceReels)
                                                              MGReelsRefreshAllPlaybackControls();
                                                      }];
        %init(MGReelsPlaybackControlsUFIHooks, IGSundialViewerVerticalUFI = ufiClass);
        if (!NSClassFromString(@"IGSundialViewerVideoCell"))
            return;
        %init(MGReelsPlaybackControlsHooks);

        Class videoViewClass = MGResolveIGClass(@"IGSundialCommonUIVideoPlayback.IGSundialVideoPlaybackView",
                                                 @"IGSundialVideoPlaybackView");
        Class modernVideoViewClass = MGResolveIGClass(@"IGSundialCommonUIVideoPlayback.IGSundialModernVideoPlaybackView",
                                                       @"IGSundialModernVideoPlaybackView");
        if (videoViewClass) {
            %init(MGReelsPlaybackVideoViewHooks, MGReelsPlaybackVideoViewClass = videoViewClass);
        }
        if (modernVideoViewClass) {
            %init(MGReelsPlaybackModernVideoViewHooks, MGReelsPlaybackModernVideoViewClass = modernVideoViewClass);
        }
        if (!videoViewClass && !modernVideoViewClass) {
            %init(MGReelsPlaybackCellSpeedHooks);
        }
    });
}
