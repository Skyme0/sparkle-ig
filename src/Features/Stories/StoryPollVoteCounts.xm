#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Shared/UI/MGChrome.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

// ─── Constants & Types ──────────────────────────────────────────────

static const char kMGCellSectionControllerAssocKey = 0;
static const char kMGOverlayPollViewsAssocKey = 0;

// Register a poll sticker against its enclosing overlay so the overlay's
// layoutSubviews can re-apply vote badges to just that view, instead of
// walking the entire overlay subtree on every layout pass (the overwhelmingly
// common case is a story with no poll at all).
static void MGRegisterPollViewWithOverlay(UIView *pollView) {
    Class overlayClass = NSClassFromString(@"IGStoryFullscreenOverlayView");
    if (!overlayClass)
        return;
    for (UIView *view = pollView.superview; view; view = view.superview) {
        if (![view isKindOfClass:overlayClass])
            continue;
        NSHashTable *pollViews = objc_getAssociatedObject(view, &kMGOverlayPollViewsAssocKey);
        if (!pollViews) {
            pollViews = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(view, &kMGOverlayPollViewsAssocKey, pollViews, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![pollViews containsObject:pollView])
            [pollViews addObject:pollView];
        return;
    }
}

// ─── Customization ──────────────────────────────────────────────────
// Adjust these values to customize the badge position and size.
#define kMGPollBadgePaddingHorizontal 12.0
#define kMGPollBadgePaddingVertical 6.0
#define kMGPollBadgeMarginRight -6.0
// Set to 0.0 to center vertically, or a positive/negative value to offset from the center
#define kMGPollBadgeCenterYOffset -18.0
// Minimum space between the badge's bottom and the top of the percentage digits
#define kMGPollBadgePercentGap 3.0

// ─── Badge View ─────────────────────────────────────────────────────

// The vote badge is MartyGram UI, so it honours "Hide UI on Capture" like every
// other injected overlay: both the pill and its text live inside an
// MGChromeCanvas, whose content is excluded from screenshots and recordings.
// Nothing is drawn on the container itself — that sits outside the secure
// canvas and would survive the redaction.
@interface MGStoryPollVoteBadge : UIView
@property (nonatomic, strong, readonly) UILabel *label;
@property (nonatomic, strong, readonly) UIView *pill;
- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)textColor pillColor:(UIColor *)pillColor;
@end

@implementation MGStoryPollVoteBadge {
    MGChromeCanvas *_canvas;
}

- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)textColor pillColor:(UIColor *)pillColor {
    self = [super initWithFrame:CGRectZero];
    if (!self)
        return nil;

    // Frame-positioned from the outside (the poll sticker lays out by frame);
    // all Auto Layout stays inside the container.
    self.translatesAutoresizingMaskIntoConstraints = YES;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = NO;

    _canvas = [MGChromeCanvas new];
    _canvas.userInteractionEnabled = NO;
    [self addSubview:_canvas];

    // Content goes into the canvas now (before it materialises its secure
    // canvas) but is constrained to `_canvas` itself — its identity is stable,
    // whereas `contentContainer` swaps to the stolen CanvasView once attached,
    // migrating these subviews along with it.
    UIView *host = _canvas.contentContainer;

    _pill = [[UIView alloc] init];
    _pill.translatesAutoresizingMaskIntoConstraints = NO;
    _pill.userInteractionEnabled = NO;
    _pill.backgroundColor = pillColor;
    _pill.layer.masksToBounds = YES;
    [host addSubview:_pill];

    _label = [[UILabel alloc] init];
    _label.translatesAutoresizingMaskIntoConstraints = NO;
    _label.font = font;
    _label.textColor = textColor;
    _label.textAlignment = NSTextAlignmentCenter;
    [host addSubview:_label];

    [NSLayoutConstraint activateConstraints:@[
        [_canvas.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_canvas.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_canvas.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_canvas.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_pill.leadingAnchor constraintEqualToAnchor:_canvas.leadingAnchor],
        [_pill.trailingAnchor constraintEqualToAnchor:_canvas.trailingAnchor],
        [_pill.topAnchor constraintEqualToAnchor:_canvas.topAnchor],
        [_pill.bottomAnchor constraintEqualToAnchor:_canvas.bottomAnchor],
        [_label.centerXAnchor constraintEqualToAnchor:_canvas.centerXAnchor],
        [_label.centerYAnchor constraintEqualToAnchor:_canvas.centerYAnchor],
    ]];

    return self;
}

@end

// ─── Utilities ──────────────────────────────────────────────────────

static id MGCallMaybe(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGKVCMaybe(id object, NSString *key) {
    if (!object || key.length == 0)
        return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGObjectIvar(id object, const char *name) {
    if (!object || !name)
        return nil;
    for (Class cls = [object class]; cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        Ivar ivar = class_getInstanceVariable(cls, name);
        if (!ivar)
            continue;
        @try {
            return object_getIvar(object, ivar);
        } @catch (__unused NSException *exception) {
            return nil;
        }
    }
    return nil;
}

static NSArray *MGArrayIvar(id object, const char *name) {
    id value = MGObjectIvar(object, name);
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

// ─── Percentage Geometry ────────────────────────────────────────────

// Where the top of the percentage digits (and the separate "%" glyph) sits
// in `targetView` space, or NAN when the option has no percentage labels.
//
// Derived from the option's vertical centre and the labels' fonts only, never
// from the labels' current frame, text or visibility. The percentage is
// hidden before voting and fades in when returning to a story; reading the
// live label would put the badge in one spot first and move it once the
// digits appear. Uses the cap height rather than the line box, since the
// line spacing above the digits is free for the badge to overlap.
static CGFloat MGStoryPollPercentGlyphTop(UIView *optionView, CGRect optionFrame, UIView *targetView) {
    CGFloat top = NAN;
    for (const char *contentIvar : {"_contentView", "_filledContentView"}) {
        UIView *contentView = MGObjectIvar(optionView, contentIvar);
        if (![contentView isKindOfClass:[UIView class]])
            continue;
        for (const char *labelIvar : {"_percentageLabel", "_percentSymbolLabel"}) {
            UILabel *label = MGObjectIvar(contentView, labelIvar);
            if (![label isKindOfClass:[UILabel class]] || !label.font)
                continue;
            UIFont *font = label.font;
            // The percentage line is centred on the option; the digits' top is
            // this far above that centre, in the label's own units.
            CGFloat offset = font.ascender - font.capHeight - font.lineHeight / 2.0;
            // Account for any scale between the label and the target (the
            // sticker is displayed with a transform).
            CGPoint origin = [label convertPoint:CGPointZero toView:targetView];
            CGPoint unit = [label convertPoint:CGPointMake(0.0, 1.0) toView:targetView];
            CGFloat scale = hypot(unit.x - origin.x, unit.y - origin.y);
            if (scale <= 0.0 || !isfinite(scale))
                scale = 1.0;
            CGFloat candidate = CGRectGetMidY(optionFrame) + offset * scale;
            top = isnan(top) ? candidate : MIN(top, candidate);
        }
        if (!isnan(top))
            break;
    }
    return top;
}

// ─── Label & String Handling ────────────────────────────────────────

static BOOL MGStoryPollStickerIsEditing(UIView *view) {
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        NSString *className = NSStringFromClass([responder class]);
        if ([className containsString:@"StoryPostCaptureEditing"] ||
            [className containsString:@"StoryMediaCompositionEditing"] ||
            [className containsString:@"StoryStickerTray"]) {
            return YES;
        }
    }
    return NO;
}

// ─── Data Extraction ────────────────────────────────────────────────

static NSInteger MGStoryPollTallyCount(id tally) {
    if ([tally respondsToSelector:@selector(integerValue)])
        return [tally integerValue];
    for (NSString *selectorName in @[ @"totalCount", @"count", @"countValue", @"voteCount", @"pollVotersCount" ]) {
        id value = MGCallMaybe(tally, selectorName) ?: MGKVCMaybe(tally, selectorName);
        if ([value respondsToSelector:@selector(integerValue)]) {
            return [value integerValue];
        }
    }
    return 0;
}

// Returns the IGAPIStoryPollTappableObject -> IGAPIPollSticker -> tallies
static id MGStoryPollAuthoritativeSticker(id media, id viewModel) {
    NSArray *storyPolls = MGCallMaybe(media, @"_private_storyPolls") ?: MGKVCMaybe(media, @"_private_storyPolls");
    if (![storyPolls isKindOfClass:[NSArray class]] || storyPolls.count == 0) {
        storyPolls = MGCallMaybe(media, @"storyPolls") ?: MGKVCMaybe(media, @"storyPolls");
    }
    if (![storyPolls isKindOfClass:[NSArray class]] || storyPolls.count == 0)
        return nil;

    id viewPollValue = MGCallMaybe(viewModel, @"pollId") ?: MGKVCMaybe(viewModel, @"pollId");
    NSString *viewPollID = [viewPollValue description];

    for (id storyPoll in storyPolls) {
        id sticker = MGCallMaybe(storyPoll, @"pollSticker") ?: MGKVCMaybe(storyPoll, @"pollSticker");
        if (!sticker)
            continue;
        if (viewPollID.length == 0)
            return sticker;
        id stickerPollValue = MGCallMaybe(sticker, @"pollId") ?: MGKVCMaybe(sticker, @"pollId");
        NSString *stickerPollID = [stickerPollValue description];
        if ([stickerPollID isEqualToString:viewPollID])
            return sticker;
    }

    id first = storyPolls.firstObject;
    return MGCallMaybe(first, @"pollSticker") ?: MGKVCMaybe(first, @"pollSticker");
}

static id MGFindMediaForPollView(UIView *pollView) {
    // Check if any parent cell has an associated section controller.
    UICollectionViewCell *parentCell = nil;
    UIView *current = pollView;
    while (current != nil) {
        if ([current isKindOfClass:[UICollectionViewCell class]]) {
            parentCell = (UICollectionViewCell *)current;
            break;
        }
        current = current.superview;
    }

    if (parentCell) {
        id sectionController = objc_getAssociatedObject(parentCell, &kMGCellSectionControllerAssocKey);
        if (sectionController) {
            id media = MGCallMaybe(sectionController, @"currentStoryItem") ?: MGCallMaybe(sectionController, @"model");
            if (media)
                return media;
        }
    }

    // 2. Fallback: traverse responder chain
    for (UIResponder *responder = pollView; responder; responder = responder.nextResponder) {
        for (NSString *selectorName in @[ @"media", @"igMedia", @"storyMedia", @"storyItem", @"item", @"feedItem" ]) {
            id media = MGCallMaybe(responder, selectorName) ?: MGKVCMaybe(responder, selectorName);
            if (media && media != responder)
                return media;
        }
    }

    return nil;
}

static void MGApplyStoryPollVoteCounts(UIView *pollView, NSArray<UIView *> *optionViews) {
    if (![MGUtils getBoolPref:@"stories_poll_vote_counts"])
        return;
    if (!pollView.window || MGStoryPollStickerIsEditing(pollView)) {
        for (UIView *subview in pollView.subviews) {
            if (subview.tag >= 998800 && subview.tag < 998900)
                subview.hidden = YES;
        }
        return;
    }

    id media = MGFindMediaForPollView(pollView);
    if (!media)
        return;

    id viewModel = MGCallMaybe(pollView, @"pollSticker") ?: MGCallMaybe(pollView, @"igapiStickerModel") ?
                                                                                                          : MGCallMaybe(pollView, @"exportModel");
    id model = MGStoryPollAuthoritativeSticker(media, viewModel) ?: viewModel;

    NSArray *tallies = MGCallMaybe(model, @"tallies") ?: MGKVCMaybe(model, @"tallies");
    if (![tallies isKindOfClass:[NSArray class]] || tallies.count == 0) {
        for (UIView *subview in pollView.subviews) {
            if (subview.tag >= 998800 && subview.tag < 998900)
                subview.hidden = YES;
        }
        return;
    }

    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;

    NSUInteger count = MIN(optionViews.count, tallies.count);
    for (NSUInteger index = 0; index < count; index++) {
        UIView *optionView = optionViews[index];

        NSInteger votes = MGStoryPollTallyCount(tallies[index]);
        NSString *formattedVotes = [formatter stringFromNumber:@(votes)] ?: [NSString stringWithFormat:@"%td", votes];

        // Use a unique tag for each option view's badge
        NSInteger badgeTag = 998800 + index;
        UIView *existing = [pollView viewWithTag:badgeTag];
        MGStoryPollVoteBadge *badge = [existing isKindOfClass:[MGStoryPollVoteBadge class]] ? (MGStoryPollVoteBadge *)existing : nil;
        if (!badge) {
            [existing removeFromSuperview];
            // Poll stickers always render on a light card, so pin the badge to the
            // dark-mode variant (dark pill + light text) regardless of the user's
            // system appearance — otherwise it's low-contrast in dark mode.
            UITraitCollection *darkTraits = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
            badge = [[MGStoryPollVoteBadge alloc]
                initWithFont:[UIFont boldSystemFontOfSize:12] // mg-font-fixed: drawn on the poll sticker
                   textColor:[[MGUtils MGColor_InstagramPrimaryText] resolvedColorWithTraitCollection:darkTraits]
                   pillColor:[[MGUtils MGColor_InstagramTertiaryBackground] resolvedColorWithTraitCollection:darkTraits]];
            badge.tag = badgeTag;
            [pollView addSubview:badge];
        }

        badge.hidden = NO;
        badge.label.text = formattedVotes;

        CGSize badgeSize = [badge.label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        badgeSize.width = ceil(badgeSize.width) + kMGPollBadgePaddingHorizontal;
        badgeSize.height = ceil(badgeSize.height) + kMGPollBadgePaddingVertical;

        // Enforce perfect circle if the width is smaller than the height (e.g. for single digits)
        badgeSize.width = MAX(badgeSize.width, badgeSize.height);

        // Convert optionView bounds to pollView coordinate space so we aren't clipped by the optionView
        CGRect optionFrame = [optionView convertRect:optionView.bounds toView:pollView];

        CGFloat badgeX = CGRectGetMaxX(optionFrame) - badgeSize.width - kMGPollBadgeMarginRight;
        CGFloat badgeY = CGRectGetMidY(optionFrame) - (badgeSize.height / 2.0) + kMGPollBadgeCenterYOffset;

        // The badge may grow out of the sticker but must never cover the
        // percentage. Shorter, rounder poll options put the digits close to
        // the top edge, so lift the badge until it clears them. Taller
        // options already clear and keep the original position.
        CGFloat percentTop = MGStoryPollPercentGlyphTop(optionView, optionFrame, pollView);
        if (!isnan(percentTop))
            badgeY = MIN(badgeY, percentTop - kMGPollBadgePercentGap - badgeSize.height);

        badge.frame = CGRectMake(badgeX, badgeY, badgeSize.width, badgeSize.height);
        // Rounding goes on the pill INSIDE the secure canvas, never on the
        // container — anything drawn there would outlive "Hide UI on Capture".
        badge.pill.layer.cornerRadius = badgeSize.height / 2.0;

        // Poll stickers are displayed with an upscaling transform, so a label
        // rasterized at the screen scale gets magnified by the parent and looks
        // blurry. Re-rasterize the text at the badge's true on-screen scale
        // (measured through the live transform chain) so it stays crisp.
        UIWindow *window = pollView.window;
        CGFloat onScreenScale = 1.0;
        if (window) {
            CGPoint origin = [pollView convertPoint:CGPointZero toView:window];
            CGPoint unit = [pollView convertPoint:CGPointMake(1.0, 0.0) toView:window];
            onScreenScale = hypot(unit.x - origin.x, unit.y - origin.y);
        }
        CGFloat targetContentsScale = UIScreen.mainScreen.scale * MAX(1.0, onScreenScale);
        if (fabs(badge.label.layer.contentsScale - targetContentsScale) > 0.01) {
            badge.label.layer.contentsScale = targetContentsScale;
            [badge.label setNeedsDisplay];
        }

        [pollView bringSubviewToFront:badge];
    }

    // Hide any phantom badges that were created from previous logic or if options count shrank
    for (UIView *subview in pollView.subviews) {
        if (subview.tag >= 998800 + count && subview.tag < 998900) {
            subview.hidden = YES;
        }
    }
}

// ─── Hooks ──────────────────────────────────────────────────────────

%group MGStoryPollVoteCountsHooks

// Bind section controller to cell so child views can easily access the current story item.
%hook IGStoryFullscreenSectionController
- (id)cellForItemAtIndex:(NSInteger)index {
    UICollectionViewCell *cell = %orig;
    if (cell)
        objc_setAssociatedObject(cell, &kMGCellSectionControllerAssocKey, self, OBJC_ASSOCIATION_ASSIGN);
    return cell;
}
%end

%hook IGStorySectionController
- (id)cellForItemAtIndex:(NSInteger)index {
    UICollectionViewCell *cell = %orig;
    if (cell)
        objc_setAssociatedObject(cell, &kMGCellSectionControllerAssocKey, self, OBJC_ASSOCIATION_ASSIGN);
    return cell;
}
%end

// Modern poll sticker
%hook IGPollStickerV2View
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoryPollVoteCounts.layoutSubviews");
    NSArray *options = MGArrayIvar(self, "_optionViews");
    if (options.count > 0) {
        MGApplyStoryPollVoteCounts((UIView *)self, options);
        MGRegisterPollViewWithOverlay((UIView *)self);
    }
}
%end

// Legacy poll sticker
%hook IGPollStickerView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoryPollVoteCounts.layoutSubviews2");
    NSArray *options = MGArrayIvar(self, "_optionViews") ?: MGArrayIvar(self, "_voteOptionViews") ?
                                                                                                    : MGArrayIvar(self, "_options");
    if (options.count > 0) {
        MGApplyStoryPollVoteCounts((UIView *)self, options);
        MGRegisterPollViewWithOverlay((UIView *)self);
    }
}
%end

// Overlay view constantly lays out (e.g. progress bar), so re-applying here
// guarantees our text isn't overwritten by Instagram's asynchronous poll result
// fetches. We only touch poll stickers the sticker hooks above have registered,
// so a story with no poll (the common case) costs a single associated-object
// lookup rather than a full subtree walk on every layout pass.
%hook IGStoryFullscreenOverlayView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoryPollVoteCounts.layoutSubviews3");
    NSHashTable *pollViews = objc_getAssociatedObject(self, &kMGOverlayPollViewsAssocKey);
    if (pollViews.count == 0)
        return;

    for (UIView *pollView in pollViews.allObjects) {
        if (!pollView.superview)
            continue;
        NSArray *options = MGArrayIvar(pollView, "_optionViews") ?: MGArrayIvar(pollView, "_voteOptionViews") ?
                                                                                                                : MGArrayIvar(pollView, "_options");
        if (options.count > 0)
            MGApplyStoryPollVoteCounts(pollView, options);
    }
}
%end

%end // group MGStoryPollVoteCountsHooks

#pragma mark - Entry Point

extern "C" void MGInstallStoryPollVoteCountsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"stories_poll_vote_counts"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGStoryPollVoteCountsHooks, IGStoryFullscreenSectionController = MGStoryFullscreenSectionControllerClass());
    });
}
