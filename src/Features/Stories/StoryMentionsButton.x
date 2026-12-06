#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Stories/MGStoryDynamicRange.h"
#import "../../Shared/Stories/MGStoryMentions.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "MGStrings.h"

#ifdef __cplusplus
extern "C" {
#endif
void MGApplyButtonStyle(UIButton *button, NSInteger source);
#ifdef __cplusplus
}
#endif

static NSString *const kMGStoryMentionsBarIconResource = @"mention";
static NSInteger const kMGActionButtonSourceDirect = 4;
static NSInteger const kMGStoryMentionsButtonTag = 926002;

// Deliberately outside the [921341, 926003] capture-hiding tag range: the badge
// lives inside the button's own redaction canvas, so the generic tag-based
// interception must not also claim it.
static NSInteger const kMGStoryMentionsBadgeTag = 927001;
static NSUInteger const kMGStoryMentionsBadgeMaximum = 99;
static CGFloat const kMGStoryMentionsBadgeHeight = 16.0;
// Pulled in from the button's top-trailing corner so the badge sits on the
// bubble and overlaps the glyph, rather than floating off the circle's edge.
static CGFloat const kMGStoryMentionsBadgeInset = 3.0;

static const void *kMGStoryMentionsBadgeCountKey = &kMGStoryMentionsBadgeCountKey;

extern void MGPresentStoryMentionsSheet(UIView *overlayView);

static inline BOOL MGStoryMentionsButtonEnabled(void) {
    return [MGUtils getBoolPref:@"stories_mentions_btn"];
}

static inline BOOL MGStoryMentionsCountBadgeEnabled(void) {
    return [MGUtils getBoolPref:@"stories_mentions_count_badge"];
}

static void MGPlayButtonTappedHaptic(void) {
    UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
}

static UIButton *MGStorySeenButtonWithTag(UIView *container, NSInteger tag) {
    UIView *existing = [container viewWithTag:tag];
    if ([existing isKindOfClass:MGChromeButton.class]) {
        return (UIButton *)existing;
    }
    [existing removeFromSuperview];

    MGChromeButton *button = [[MGChromeButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:44.0];
    button.tag = tag;
    button.adjustsImageWhenHighlighted = YES;
    button.showsMenuAsPrimaryAction = NO;
    button.clipsToBounds = NO;
    [container addSubview:button];
    return button;
}

static void MGSetSeenButtonImage(UIButton *button, UIImage *image) {
    UIImage *templatedImage = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if ([button isKindOfClass:MGChromeButton.class]) {
        MGChromeButton *chromeButton = (MGChromeButton *)button;
        chromeButton.iconView.image = templatedImage;
        chromeButton.iconTint = UIColor.whiteColor;
        [button setImage:nil forState:UIControlStateNormal];
    } else {
        [button setImage:templatedImage forState:UIControlStateNormal];
    }
}

// MARK: - Count badge

static NSString *MGStoryMentionsLocalizedNumber(NSUInteger value) {
    static NSNumberFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSNumberFormatter alloc] init];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        formatter.usesGroupingSeparator = NO;
        formatter.locale = [NSLocale localeWithLocaleIdentifier:[MGStrings activeLanguage]];
    });
    return [formatter stringFromNumber:@(value)] ?: [NSString stringWithFormat:@"%lu", (unsigned long)value];
}

static NSString *MGStoryMentionsBadgeText(NSUInteger count) {
    NSUInteger displayed = MIN(count, kMGStoryMentionsBadgeMaximum);
    NSString *number = MGStoryMentionsLocalizedNumber(displayed);
    if (count <= kMGStoryMentionsBadgeMaximum)
        return number;
    return [NSString stringWithFormat:MGL(@"STORIES_MENTIONS_COUNT_BADGE_OVERFLOW_FORMAT"), number];
}

/// Places the count badge inside the button's capture canvas so it is redacted
/// with the glyph when "Hide UI on Capture" is on. Runs from the overlay's
/// layout pass, so it exits early whenever the rendered count is unchanged.
static void MGApplyStoryMentionsBadgeDynamicRange(MGChromeButton *button, UILabel *badge) {
    UIColor *accent = [MGUtils MGColor_InstagramBlue];
    UIColor *background = MGStoryDynamicRangeAccentTint(button, accent);
    UIColor *text = button.iconTint ?: UIColor.whiteColor;
    if (![badge.backgroundColor isEqual:background])
        badge.backgroundColor = background;
    if (![badge.textColor isEqual:text])
        badge.textColor = text;
    // The accent comes back unchanged on SDR stories.
    if (background != accent) {
        MGChromeEnableExtendedDynamicRangeContent(badge);
        MGChromeEnableExtendedDynamicRangeContent(badge.superview);
    }
}

static void MGUpdateStoryMentionsBadge(UIButton *button, NSUInteger count) {
    if (![button isKindOfClass:MGChromeButton.class])
        return;
    MGChromeButton *chromeButton = (MGChromeButton *)button;

    BOOL showBadge = MGStoryMentionsCountBadgeEnabled() && count > 0;
    UILabel *badge = (UILabel *)[chromeButton viewWithTag:kMGStoryMentionsBadgeTag];

    if (!showBadge) {
        if (badge) {
            [badge removeFromSuperview];
            objc_setAssociatedObject(chromeButton, kMGStoryMentionsBadgeCountKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    // The button style re-resolves SDR/EDR on every layout, so the badge
    // colours follow it each pass; only creation and the text are cached.
    if (badge)
        MGApplyStoryMentionsBadgeDynamicRange(chromeButton, badge);

    NSNumber *rendered = objc_getAssociatedObject(chromeButton, kMGStoryMentionsBadgeCountKey);
    if (badge && rendered && rendered.unsignedIntegerValue == count)
        return;

    if (!badge) {
        badge = [UILabel new];
        badge.tag = kMGStoryMentionsBadgeTag;
        badge.translatesAutoresizingMaskIntoConstraints = NO;
        badge.textAlignment = NSTextAlignmentCenter;
        badge.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightBold]; // mg-font-fixed: count inside a fixed-height badge
        badge.textColor = UIColor.whiteColor;
        badge.backgroundColor = [MGUtils MGColor_InstagramBlue];
        badge.layer.cornerRadius = kMGStoryMentionsBadgeHeight / 2.0;
        badge.layer.masksToBounds = YES;
        badge.adjustsFontSizeToFitWidth = YES;
        badge.minimumScaleFactor = 0.7;
        badge.userInteractionEnabled = NO;
        badge.isAccessibilityElement = NO;

        [chromeButton addChromeSubview:badge];

        // Pinned to the stable anchor rather than the resulting superview: the
        // canvas re-parents its children once the secure layer materialises.
        UIView *anchor = chromeButton.chromeAnchorView;
        [NSLayoutConstraint activateConstraints:@[
            [badge.topAnchor constraintEqualToAnchor:anchor.topAnchor constant:kMGStoryMentionsBadgeInset],
            [badge.trailingAnchor constraintEqualToAnchor:anchor.trailingAnchor constant:-kMGStoryMentionsBadgeInset],
            [badge.widthAnchor constraintGreaterThanOrEqualToConstant:kMGStoryMentionsBadgeHeight],
            [badge.heightAnchor constraintEqualToConstant:kMGStoryMentionsBadgeHeight]
        ]];
    }

    MGApplyStoryMentionsBadgeDynamicRange(chromeButton, badge);
    badge.text = MGStoryMentionsBadgeText(count);
    objc_setAssociatedObject(chromeButton, kMGStoryMentionsBadgeCountKey, @(count), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// MARK: - Button

static void MGApplyStoryMentionsButtonStyle(UIButton *button) {
    if (!button)
        return;
    MGApplyButtonStyle(button, kMGActionButtonSourceDirect);
    MGStoryApplyDynamicRangeToButton(button);
}

void MGRemoveStoryMentionsButton(UIView *overlayView) {
    UIButton *mentionsButton = (UIButton *)[overlayView viewWithTag:kMGStoryMentionsButtonTag];
    [mentionsButton removeFromSuperview];
}

void MGUpdateStoryMentionsButton(UIView *overlayView, CGFloat x, CGFloat y, CGFloat size) {
    NSUInteger mentionCount = MGStoryMentionCountForOverlay(overlayView);
    BOOL showMentionsButton = MGStoryMentionsButtonEnabled() && mentionCount > 0;
    UIButton *mentionsButton = (UIButton *)[overlayView viewWithTag:kMGStoryMentionsButtonTag];

    if (showMentionsButton && !mentionsButton) {
        mentionsButton = MGStorySeenButtonWithTag(overlayView, kMGStoryMentionsButtonTag);
        [mentionsButton addTarget:overlayView action:@selector(mg_storyMentionsButtonTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIImage *mentionsImage = [MGAssetUtils instagramIconNamed:kMGStoryMentionsBarIconResource pointSize:24.0];
        MGSetSeenButtonImage(mentionsButton, mentionsImage);
    } else if (!showMentionsButton && mentionsButton) {
        [mentionsButton removeFromSuperview];
        mentionsButton = nil;
    }

    if (!showMentionsButton || !mentionsButton)
        return;
    MGApplyStoryMentionsButtonStyle(mentionsButton);
    MGUpdateStoryMentionsBadge(mentionsButton, mentionCount);

    // The badge itself is hidden from assistive tech; the count reaches VoiceOver
    // as the button's value instead, which reads uncapped and without the badge's
    // overflow marker.
    mentionsButton.isAccessibilityElement = YES;
    mentionsButton.accessibilityLabel = MGL(@"STORIES_STORY_MENTIONS_MENTIONS_TEXT");
    mentionsButton.accessibilityValue = MGStoryMentionsLocalizedNumber(mentionCount);

    mentionsButton.frame = CGRectMake(x, y, size, size);
    [overlayView bringSubviewToFront:mentionsButton];
}

%group MGStoryMentionsButtonHooks

%hook IGStoryFullscreenOverlayView
%new - (void)mg_storyMentionsButtonTapped:(UIButton *)sender {
(void)sender;
MGPlayButtonTappedHaptic();
MGPresentStoryMentionsSheet((UIView *)self);
}
%end

%end

void MGInstallStoryMentionsButtonHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGStoryMentionsButtonHooks);
    });
}
