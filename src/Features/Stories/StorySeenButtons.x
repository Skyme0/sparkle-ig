#import <objc/message.h>
#import "MGStrings.h"
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Shared/Stories/MGStoryButtonPlacement.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Shared/Stories/MGStoryDynamicRange.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#ifdef __cplusplus
extern "C" {
#endif
void MGApplyButtonStyle(UIButton *button, NSInteger source);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
extern "C" {
#endif
void MGUpdateStoryMentionsButton(UIView *overlayView, CGFloat x, CGFloat y, CGFloat size);
void MGRemoveStoryMentionsButton(UIView *overlayView);
#ifdef __cplusplus
}
#endif

static NSString *const kMGSeenMessagesBarIconResource = @"eye";
static NSInteger const kMGActionButtonSourceDirect = 4;
static NSInteger const kMGStorySeenButtonTag = 926001;
static NSInteger const kMGStoryMentionsButtonTag = 926002;
static NSInteger const kMGStoriesActionButtonTag = 921343;
static const void *kMGStoryOverlayObservedFooterAssocKey = &kMGStoryOverlayObservedFooterAssocKey;
static const void *kMGStoryOverlayHasObserverAssocKey = &kMGStoryOverlayHasObserverAssocKey;
static void *kMGStoryOverlayAlphaObserverContext = &kMGStoryOverlayAlphaObserverContext;
static __weak UIView *MGActiveStoryOverlayView = nil;

static id MGObjectForSelector(id target, NSString *selectorName);
void MGMarkStoryAsSeenForViewWithAdvancePref(UIView *view, NSString *advancePrefKey);

static inline BOOL MGManualStorySeenEnabled(void) {
    return [MGUtils getBoolPref:@"stories_manual_seen"];
}
static inline BOOL MGStorySeenHooksNeeded(void) {
    return [MGUtils getBoolPref:@"stories_manual_seen"] ||
           MGStoryManualSeenUserList(NO).count > 0 ||
           [MGUtils getBoolPref:@"stories_mentions_btn"] ||
           [MGUtils getBoolPref:@"stories_mark_seen_on_reply"] ||
           [MGUtils getBoolPref:@"stories_advance_on_reply_seen"];
}
static id MGObjectForSelector(id target, NSString *selectorName) {
    if (!target || selectorName.length == 0)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static void MGPlayButtonTappedHaptic(void) {
    UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
}
static BOOL MGOverlayIsDirectVisualOverlay(UIView *overlayView) {
    static Class directViewerClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        directViewerClass = NSClassFromString(@"IGDirectVisualMessageViewerController");
    });
    if (!directViewerClass)
        return NO;
    UIViewController *nearestVC = [MGUtils nearestViewControllerForView:overlayView];
    return [nearestVC isKindOfClass:directViewerClass];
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

static void MGSetSeenButtonImage(UIButton *button, UIImage *image, NSString *logMessage) {
    UIImage *templatedImage = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if ([button isKindOfClass:MGChromeButton.class]) {
        MGChromeButton *chromeButton = (MGChromeButton *)button;
        chromeButton.iconView.image = templatedImage;
        chromeButton.iconTint = UIColor.whiteColor;
        [button setImage:nil forState:UIControlStateNormal];
    } else {
        [button setImage:templatedImage forState:UIControlStateNormal];
    }

    MGLog(@"Capture", @"%@ tag=%ld button=%@<%p> subviews=%@ imageView=%@<%p> imageSuperview=%@<%p>",
           logMessage,
           (long)button.tag,
           NSStringFromClass(button.class),
           button,
           button.subviews,
           NSStringFromClass(button.imageView.class),
           button.imageView,
           NSStringFromClass(button.imageView.superview.class),
           button.imageView.superview);
}

static void MGApplyStorySeenButtonStyle(UIButton *button) {
    if (!button)
        return;
    MGApplyButtonStyle(button, kMGActionButtonSourceDirect);
    MGStoryApplyDynamicRangeToButton(button);
}

static UIView *MGStoryFooterContainerFromOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    UIView *footerContainer = [MGUtils getIvarForObj:overlayView name:"_footerContainerView"];
    if (![footerContainer isKindOfClass:[UIView class]]) {
        id selectorFooter = MGObjectForSelector(overlayView, @"footerContainerView");
        footerContainer = [selectorFooter isKindOfClass:[UIView class]] ? (UIView *)selectorFooter : nil;
    }
    return footerContainer;
}

static void MGUpdateStoryButtonsAlpha(UIView *overlayView, CGFloat alpha) {
    if (!overlayView)
        return;

    // Our buttons are added directly to the overlay, so a single non-recursive
    // pass over the immediate subviews avoids three full-subtree -viewWithTag:
    // searches. This runs on every cross-fade frame via the footer alpha KVO,
    // so keeping it cheap matters during story-to-story transitions.
    for (UIView *subview in overlayView.subviews) {
        NSInteger tag = subview.tag;
        if (tag == kMGStoriesActionButtonTag || tag == kMGStorySeenButtonTag || tag == kMGStoryMentionsButtonTag) {
            subview.alpha = alpha;
        }
    }
}

static void MGRemoveStoryOverlayAlphaObserverIfNeeded(UIView *overlayView) {
    UIView *observedFooter = objc_getAssociatedObject(overlayView, kMGStoryOverlayObservedFooterAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(overlayView, kMGStoryOverlayHasObserverAssocKey) boolValue];
    if (observedFooter && hasObserver) {
        [observedFooter removeObserver:overlayView forKeyPath:@"alpha" context:kMGStoryOverlayAlphaObserverContext];
    }

    objc_setAssociatedObject(overlayView, kMGStoryOverlayObservedFooterAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(overlayView, kMGStoryOverlayHasObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGEnsureStoryOverlayAlphaObserver(UIView *overlayView) {
    if (!overlayView)
        return;

    UIView *footerContainer = MGStoryFooterContainerFromOverlay(overlayView);
    UIView *observedFooter = objc_getAssociatedObject(overlayView, kMGStoryOverlayObservedFooterAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(overlayView, kMGStoryOverlayHasObserverAssocKey) boolValue];
    if (observedFooter && observedFooter != footerContainer && hasObserver) {
        [observedFooter removeObserver:overlayView forKeyPath:@"alpha" context:kMGStoryOverlayAlphaObserverContext];
        objc_setAssociatedObject(overlayView, kMGStoryOverlayHasObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        hasObserver = NO;
    }

    if (observedFooter != footerContainer) {
        objc_setAssociatedObject(overlayView, kMGStoryOverlayObservedFooterAssocKey, footerContainer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (footerContainer && !hasObserver) {
        [footerContainer addObserver:overlayView
                          forKeyPath:@"alpha"
                             options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                             context:kMGStoryOverlayAlphaObserverContext];
        objc_setAssociatedObject(overlayView, kMGStoryOverlayHasObserverAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static CGRect MGStorySeenBaseFrame(UIView *overlayView) {
    // Match the MGChromeButton diameter (44) and the stories action button size so
    // the seen/mentions buttons keep the same size and trailing anchor whether or not
    // the action button is present.
    return MGStoryFloatingButtonFrame(overlayView, 44.0);
}

// Forward declaration — implemented in StoryMentions.x
extern void MGPresentStoryMentionsSheet(UIView *overlayView);

static void MGMarkCurrentStoryAsSeenFromOverlayWithAdvancePref(UIView *overlayView, NSString *advancePrefKey) {
    if (!overlayView)
        return;

    MGStoryContext *sharedContext = MGStoryContextFromOverlay(overlayView);
    if (!MGStoryMarkContextAsSeen(sharedContext)) {
        MGNotify(kMGNotificationStoryMarkSeen, MGL(@"STORY_ERROR_MARK_SEEN_FAILED"), nil, @"error_filled", MGNotificationToneError);
        return;
    }
    MGStoryAdvanceContextIfNeeded(sharedContext, advancePrefKey);
    MGNotify(kMGNotificationStoryMarkSeen, MGL(@"STORIES_STORY_SEEN_BUTTONS_MARKED_STORY_SEEN_TEXT"), nil, @"circle_check_filled", MGNotificationToneSuccess);
}

static void MGMarkCurrentStoryAsSeenFromOverlay(UIView *overlayView) {
    MGMarkCurrentStoryAsSeenFromOverlayWithAdvancePref(overlayView, @"stories_advance_on_manual_seen");
}

void MGMarkStoryAsSeenForViewWithAdvancePref(UIView *view, NSString *advancePrefKey) {
    UIView *walker = view;
    for (NSInteger depth = 0; walker && depth < 24; depth++, walker = walker.superview) {
        if ([walker isKindOfClass:%c(IGStoryFullscreenOverlayView)]) {
            MGMarkCurrentStoryAsSeenFromOverlayWithAdvancePref(walker, advancePrefKey);
            return;
        }
    }
}

UIView *MGActiveStoryOverlayForInteractions(void) {
    return MGStoryActiveOverlay() ?: MGActiveStoryOverlayView;
}

%group MGStorySeenButtonHooks

%hook IGStoryFullscreenOverlayView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StorySeenButtons.layoutSubviews");

    UIView *overlayView = (UIView *)self;
    MGActiveStoryOverlayView = overlayView;
    MGStorySetActiveOverlay(overlayView);
    MGEnsureStoryOverlayAlphaObserver(overlayView);

    UIButton *seenButton = (UIButton *)[(UIView *)self viewWithTag:kMGStorySeenButtonTag];
    if (MGOverlayIsDirectVisualOverlay((UIView *)self)) {
        [seenButton removeFromSuperview];
        MGRemoveStoryMentionsButton(overlayView);
        UIView *footerContainer = MGStoryFooterContainerFromOverlay(overlayView);
        if (footerContainer) {
            MGUpdateStoryButtonsAlpha(overlayView, footerContainer.alpha);
        }
        return;
    }

    MGStoryContext *storyContext = MGStoryContextFromOverlay(overlayView);
    BOOL showSeenButton = MGStoryManualSeenAppliesToContext(storyContext);
    if (!showSeenButton && MGManualStorySeenEnabled() && MGStoryManualSeenListContainsUser(MGStoryUserPKFromMediaObject(storyContext.media), YES)) {
        static NSMutableSet<NSString *> *autoSeenMarked;
        static dispatch_once_t autoSeenOnceToken;
        dispatch_once(&autoSeenOnceToken, ^{
            autoSeenMarked = [NSMutableSet set];
        });
        NSString *mediaIdentifier = MGStoryMediaIdentifierForContext(storyContext);
        if (mediaIdentifier.length > 0 && ![autoSeenMarked containsObject:mediaIdentifier]) {
            [autoSeenMarked addObject:mediaIdentifier];
            MGStoryMarkContextAsSeen(storyContext);
        }
    }
    if (!showSeenButton) {
        [seenButton removeFromSuperview];
        UIView *footerContainer = MGStoryFooterContainerFromOverlay(overlayView);
        if (footerContainer) {
            MGUpdateStoryButtonsAlpha(overlayView, footerContainer.alpha);
        }
    }

    if (showSeenButton && !seenButton) {
        seenButton = MGStorySeenButtonWithTag((UIView *)self, kMGStorySeenButtonTag);
        [seenButton addTarget:self action:@selector(mg_storySeenButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(mg_storySeenButtonLongPressed:)];
        longPress.minimumPressDuration = 0.5;
        [seenButton addGestureRecognizer:longPress];

        UIImage *seenImage = [MGAssetUtils instagramIconNamed:kMGSeenMessagesBarIconResource pointSize:24.0];
        MGSetSeenButtonImage(seenButton, seenImage, @"Story seen custom icon assigned");
    }
    if (showSeenButton) {
        MGApplyStorySeenButtonStyle(seenButton);
    }

    UIButton *storyActionButton = (UIButton *)[overlayView viewWithTag:kMGStoriesActionButtonTag];
    BOOL actionVisible = [storyActionButton isKindOfClass:[UIButton class]] && !storyActionButton.hidden && storyActionButton.superview == overlayView && CGRectGetWidth(storyActionButton.frame) > 0.0 && CGRectGetHeight(storyActionButton.frame) > 0.0;
    CGRect baseFrame = MGStorySeenBaseFrame(overlayView);
    CGFloat size = CGRectGetWidth(baseFrame);
    if (actionVisible) {
        size = CGRectGetWidth(storyActionButton.frame);
    }
    if (size <= 0.0)
        size = 44.0;

    CGFloat spacingReduction = 2.0;
    CGFloat y = actionVisible ? CGRectGetMinY(storyActionButton.frame) : CGRectGetMinY(baseFrame);
    CGFloat nextX = actionVisible
                        ? (CGRectGetMinX(storyActionButton.frame) - size + spacingReduction)
                        : CGRectGetMinX(baseFrame);

    if (showSeenButton && seenButton) {
        seenButton.frame = CGRectMake(nextX, y, size, size);
        [overlayView bringSubviewToFront:seenButton];
        nextX -= (size - spacingReduction);
    } else if (seenButton) {
        [seenButton removeFromSuperview];
        seenButton = nil;
    }

    MGUpdateStoryMentionsButton(overlayView, nextX, y, size);

    UIView *footerContainer = MGStoryFooterContainerFromOverlay(overlayView);
    if (footerContainer) {
        MGUpdateStoryButtonsAlpha(overlayView, footerContainer.alpha);
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context == kMGStoryOverlayAlphaObserverContext && [keyPath isEqualToString:@"alpha"]) {
        CGFloat alpha = 1.0;
        id newAlphaValue = change[NSKeyValueChangeNewKey];
        if ([newAlphaValue respondsToSelector:@selector(floatValue)]) {
            alpha = [newAlphaValue floatValue];
        } else if ([object isKindOfClass:[UIView class]]) {
            alpha = ((UIView *)object).alpha;
        }
        MGUpdateStoryButtonsAlpha((UIView *)self, alpha);
        return;
    }

    %orig(keyPath, object, change, context);
}

- (void)dealloc {
    MGRemoveStoryOverlayAlphaObserverIfNeeded((UIView *)self);
    if (MGStoryActiveOverlay() == (UIView *)self) {
        MGStorySetActiveOverlay(nil);
    }
    if (MGActiveStoryOverlayView == (UIView *)self) {
        MGActiveStoryOverlayView = nil;
    }
    %orig;
}

%new - (void)mg_storySeenButtonTapped:(UIButton *)sender {
(void)sender;
MGPlayButtonTappedHaptic();
MGMarkCurrentStoryAsSeenFromOverlay((UIView *)self);
}

%new - (void)mg_storySeenButtonLongPressed:(UILongPressGestureRecognizer *)gesture {
if (gesture.state != UIGestureRecognizerStateBegan)
    return;
MGPlayButtonTappedHaptic();
MGStoryContext *context = MGStoryContextFromOverlay((UIView *)self);
NSString *title = MGStoryCurrentUserRuleConfirmationTitle(context);
NSString *message = MGStoryCurrentUserRuleConfirmationMessage(context);
if (title.length == 0 || message.length == 0) {
    MGNotify(kMGNotificationStorySeenUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
    return;
}
[MGUtils
    showConfirmation:^{
        NSString *notificationTitle = nil;
        NSString *notificationSubtitle = nil;
        if (!MGStoryToggleCurrentUserRule(context, &notificationTitle, &notificationSubtitle)) {
            MGNotify(kMGNotificationStorySeenUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return;
        }
        MGNotify(kMGNotificationStorySeenUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
        [(UIView *)self setNeedsLayout];
    }
               title:title
             message:message];
}

%end

void MGInstallStorySeenButtonHooksIfNeeded(void) {
    if (!MGStorySeenHooksNeeded())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGStorySeenButtonHooks);
    });
}
