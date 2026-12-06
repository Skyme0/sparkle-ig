#import <objc/message.h>
#import "MGStrings.h"
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#import "DirectSeenReceiptGuard.h"
#ifdef __cplusplus
extern "C" {
#endif
void MGApplyButtonStyle(UIButton *button, NSInteger source);
#ifdef __cplusplus
}
#endif

static NSString *const kMGSeenMessagesBarIconResource = @"eye";
static NSInteger const kMGActionButtonSourceDirect = 4;
static NSInteger const kMGDirectActionButtonTag = 921344;
static NSInteger const kMGDirectSeenButtonTag = 921345;
static const void *kMGDirectSeenBottomConstraintAssocKey = &kMGDirectSeenBottomConstraintAssocKey;
static const void *kMGDirectSeenTrailingOverlayConstraintAssocKey = &kMGDirectSeenTrailingOverlayConstraintAssocKey;
static const void *kMGDirectSeenTrailingActionConstraintAssocKey = &kMGDirectSeenTrailingActionConstraintAssocKey;
static const void *kMGDirectSeenCenterYActionConstraintAssocKey = &kMGDirectSeenCenterYActionConstraintAssocKey;
static const void *kMGDirectSeenWidthConstraintAssocKey = &kMGDirectSeenWidthConstraintAssocKey;
static const void *kMGDirectSeenHeightConstraintAssocKey = &kMGDirectSeenHeightConstraintAssocKey;
static const void *kMGDirectSeenAnchoredActionButtonAssocKey = &kMGDirectSeenAnchoredActionButtonAssocKey;
static const void *kMGDirectVisualObservedInputViewAssocKey = &kMGDirectVisualObservedInputViewAssocKey;
static const void *kMGDirectVisualHasInputObserverAssocKey = &kMGDirectVisualHasInputObserverAssocKey;
static void *kMGDirectVisualInputAlphaObserverContext = &kMGDirectVisualInputAlphaObserverContext;

static id MGKVCObject(id target, NSString *key);

static inline BOOL MGDirectManualSeenRulesEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_manual_seen"] || MGDirectManualSeenThreadCount(NO) > 0;
}

static inline BOOL MGDirectSeenHooksNeeded(void) {
    return MGDirectManualSeenRulesEnabled() ||
           [MGUtils getBoolPref:@"msgs_manual_visual_seen"] ||
           [MGUtils getBoolPref:@"msgs_advance_visual_on_seen"];
}
static NSArray *MGArrayFromCollection(id collection) {
    if (!collection ||
        [collection isKindOfClass:[NSDictionary class]] ||
        [collection isKindOfClass:[NSString class]] ||
        [collection isKindOfClass:[NSURL class]]) {
        return nil;
    }

    if ([collection isKindOfClass:[NSArray class]]) {
        return collection;
    }

    if ([collection isKindOfClass:[NSOrderedSet class]]) {
        return [(NSOrderedSet *)collection array];
    }

    if ([collection isKindOfClass:[NSSet class]]) {
        return [(NSSet *)collection allObjects];
    }

    if ([collection conformsToProtocol:@protocol(NSFastEnumeration)]) {
        NSMutableArray *array = [NSMutableArray array];
        for (id item in collection) {
            [array addObject:item];
        }
        return array;
    }

    return nil;
}

static id MGKVCObject(id target, NSString *key) {
    if (!target || key.length == 0)
        return nil;

    @try {
        return [target valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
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
}

static UIView *MGDirectOverlayViewFromController(UIViewController *controller) {
    if (!controller)
        return nil;

    id viewerContainer = [MGUtils getIvarForObj:controller name:"_viewerContainerView"];
    if (!viewerContainer)
        viewerContainer = MGKVCObject(controller, @"viewerContainerView");

    SEL overlaySelector = NSSelectorFromString(@"overlayView");
    if (![viewerContainer respondsToSelector:overlaySelector])
        return nil;
    id overlay = ((id (*)(id, SEL))objc_msgSend)(viewerContainer, overlaySelector);
    return [overlay isKindOfClass:[UIView class]] ? (UIView *)overlay : nil;
}

static id MGDirectCurrentMessageFromController(UIViewController *controller) {
    if (!controller)
        return nil;

    id dataSource = [MGUtils getIvarForObj:controller name:"_dataSource"];
    if (!dataSource)
        dataSource = MGKVCObject(controller, @"dataSource");

    id message = [MGUtils getIvarForObj:dataSource name:"_currentMessage"];
    if (!message)
        message = MGKVCObject(dataSource, @"currentMessage");
    return message;
}

static NSInteger MGDirectCurrentIndexFromController(UIViewController *controller) {
    if (!controller)
        return 0;

    id dataSource = [MGUtils getIvarForObj:controller name:"_dataSource"];
    if (!dataSource)
        dataSource = MGKVCObject(controller, @"dataSource");

    for (NSString *selectorName in @[ @"currentItemIndex", @"currentIndex", @"itemIndex" ]) {
        NSNumber *index = [MGUtils numericValueForObj:dataSource selectorName:selectorName];
        if (index && index.integerValue >= 0)
            return index.integerValue;
    }

    for (NSString *key in @[ @"currentItemIndex", @"currentIndex", @"itemIndex" ]) {
        id value = MGKVCObject(dataSource, key);
        if ([value respondsToSelector:@selector(integerValue)] && [value integerValue] >= 0) {
            return [value integerValue];
        }
    }

    return 0;
}

static CGFloat MGHeightFromFrameLikeObject(id object) {
    if (!object)
        return 0.0;

    if ([object isKindOfClass:[UIView class]]) {
        return ((UIView *)object).frame.size.height;
    }

    @try {
        id frameValue = [object valueForKey:@"frame"];
        if ([frameValue isKindOfClass:[NSValue class]]) {
            return ((NSValue *)frameValue).CGRectValue.size.height;
        }
    } @catch (__unused NSException *exception) {
    }

    return 0.0;
}

static CGFloat MGDirectBottomOffset(UIViewController *controller) {
    if (!controller)
        return 12.0;

    id inputView = [MGUtils getIvarForObj:controller name:"_inputView"];
    CGFloat offset = controller.view.safeAreaInsets.bottom + 12.0;
    if (inputView) {
        offset += MGHeightFromFrameLikeObject(inputView);
    }

    return offset;
}

static UIView *MGDirectInputViewFromController(UIViewController *controller) {
    if (!controller)
        return nil;

    id inputView = [MGUtils getIvarForObj:controller name:"_inputView"];
    if (![inputView isKindOfClass:[UIView class]]) {
        inputView = MGKVCObject(controller, @"inputView");
    }
    return [inputView isKindOfClass:[UIView class]] ? (UIView *)inputView : nil;
}

static void MGUpdateDirectVisualButtonsAlpha(UIViewController *controller, CGFloat alpha) {
    if (!controller)
        return;
    UIView *overlay = MGDirectOverlayViewFromController(controller);
    if (!overlay)
        return;

    UIButton *actionButton = (UIButton *)[overlay viewWithTag:kMGDirectActionButtonTag];
    if ([actionButton isKindOfClass:[UIButton class]]) {
        actionButton.alpha = alpha;
    }

    UIButton *seenButton = (UIButton *)[overlay viewWithTag:kMGDirectSeenButtonTag];
    if ([seenButton isKindOfClass:[UIButton class]]) {
        seenButton.alpha = alpha;
    }
}

static void MGRemoveDirectVisualInputAlphaObserverIfNeeded(UIViewController *controller) {
    UIView *observedInputView = objc_getAssociatedObject(controller, kMGDirectVisualObservedInputViewAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(controller, kMGDirectVisualHasInputObserverAssocKey) boolValue];
    if (observedInputView && hasObserver) {
        [observedInputView removeObserver:controller forKeyPath:@"alpha" context:kMGDirectVisualInputAlphaObserverContext];
    }

    objc_setAssociatedObject(controller, kMGDirectVisualObservedInputViewAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(controller, kMGDirectVisualHasInputObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MGEnsureDirectVisualInputAlphaObserver(UIViewController *controller) {
    if (!controller)
        return;

    UIView *inputView = MGDirectInputViewFromController(controller);
    UIView *observedInputView = objc_getAssociatedObject(controller, kMGDirectVisualObservedInputViewAssocKey);
    BOOL hasObserver = [objc_getAssociatedObject(controller, kMGDirectVisualHasInputObserverAssocKey) boolValue];
    if (observedInputView && observedInputView != inputView && hasObserver) {
        [observedInputView removeObserver:controller forKeyPath:@"alpha" context:kMGDirectVisualInputAlphaObserverContext];
        objc_setAssociatedObject(controller, kMGDirectVisualHasInputObserverAssocKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        hasObserver = NO;
    }

    if (observedInputView != inputView) {
        objc_setAssociatedObject(controller, kMGDirectVisualObservedInputViewAssocKey, inputView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (inputView && !hasObserver) {
        [inputView addObserver:controller
                    forKeyPath:@"alpha"
                       options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                       context:kMGDirectVisualInputAlphaObserverContext];
        objc_setAssociatedObject(controller, kMGDirectVisualHasInputObserverAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static inline BOOL MGShouldShowDirectVisualSeenButton(void) {
    return [MGUtils getBoolPref:@"msgs_manual_seen"] || [MGUtils getBoolPref:@"msgs_manual_visual_seen"];
}

static BOOL MGDirectInvokeNoArgSelector(id object, SEL selector) {
    if (!object || !selector || ![object respondsToSelector:selector])
        return NO;
    ((void (*)(id, SEL))objc_msgSend)(object, selector);
    return YES;
}

static BOOL MGDirectInvokeObjectArgSelector(id object, SEL selector, id argument) {
    if (!object || !selector || ![object respondsToSelector:selector])
        return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(object, selector, argument);
    return YES;
}

static BOOL MGDirectInvokeIntegerArgSelector(id object, SEL selector, NSInteger argument) {
    if (!object || !selector || ![object respondsToSelector:selector])
        return NO;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(object, selector, argument);
    return YES;
}

static BOOL MGDirectInvokeDismissShowNextSelector(id object) {
    SEL selector = NSSelectorFromString(@"dismissWithShowNext:completion:");
    if (!object || ![object respondsToSelector:selector])
        return NO;
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(object, selector, YES, nil);
    return YES;
}

static NSArray *MGDirectVisualAdvanceTargets(UIViewController *controller) {
    if (!controller)
        return @[];

    NSMutableArray *targets = [NSMutableArray array];
    NSArray<NSString *> *keys = @[
        @"_presentationManager",
        @"presentationManager",
        @"_viewerPresentationManager",
        @"viewerPresentationManager",
        @"_viewerContainerView",
        @"viewerContainerView",
        @"_viewerContainer",
        @"viewerContainer",
        @"_dataSource",
        @"dataSource",
        @"_delegate",
        @"delegate",
        @"_viewModel",
        @"viewModel"
    ];

    for (NSString *key in keys) {
        id target = [key hasPrefix:@"_"] ? [MGUtils getIvarForObj:controller name:key.UTF8String] : MGKVCObject(controller, key);
        if (target && ![targets containsObject:target]) {
            [targets addObject:target];
        }
    }

    if (![targets containsObject:controller]) {
        [targets addObject:controller];
    }

    return targets;
}

static BOOL MGDirectAdvanceVisualViewer(UIViewController *controller) {
    if (!controller)
        return NO;

    SEL overlayTapSelector = NSSelectorFromString(@"fullscreenOverlay:didTapInRegion:");
    if ([controller respondsToSelector:overlayTapSelector]) {
        ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(controller, overlayTapSelector, nil, 3);
        return YES;
    }

    NSArray *targets = MGDirectVisualAdvanceTargets(controller);

    for (id target in targets) {
        if (MGDirectInvokeDismissShowNextSelector(target))
            return YES;
    }

    NSArray<NSString *> *integerSelectors = @[
        @"advanceToNextItemWithNavigationAction:",
        @"advanceToNextItemWithNavigationType:",
        @"advanceToNextItemForNavigationAction:",
        @"moveToNextItemWithNavigationAction:",
        @"navigateToNextItemWithNavigationAction:"
    ];
    for (id target in targets) {
        for (NSString *selectorName in integerSelectors) {
            if (MGDirectInvokeIntegerArgSelector(target, NSSelectorFromString(selectorName), 1))
                return YES;
        }
    }

    NSArray<NSString *> *noArgSelectors = @[
        @"_advanceToNextItem",
        @"advanceToNextItem",
        @"moveToNextItem",
        @"navigateToNextItem",
        @"displayNextItem",
        @"showNextItem",
        @"goToNextItem"
    ];
    for (id target in targets) {
        for (NSString *selectorName in noArgSelectors) {
            if (MGDirectInvokeNoArgSelector(target, NSSelectorFromString(selectorName)))
                return YES;
        }
    }

    overlayTapSelector = NSSelectorFromString(@"expandOverlay:didTapInRegion:");
    if ([controller respondsToSelector:overlayTapSelector]) {
        ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(controller, overlayTapSelector, nil, 3);
        return YES;
    }

    return MGDirectInvokeObjectArgSelector(controller, NSSelectorFromString(@"_didTapHeaderViewDismissButton:"), nil);
}

static void MGMarkDirectVisualMessageAsSeen(UIViewController *controller) {
    if (!controller)
        return;

    id message = MGDirectCurrentMessageFromController(controller);
    if (!message) {
        MGNotify(kMGNotificationDirectVisualMarkSeen, MGL(@"MESSAGES_DIRECT_VISUAL_SEEN_BUTTONS_MESSAGE_NOT_FOUND_MESSAGE"), nil, @"error_filled", MGNotificationToneError);
        return;
    }

    id responders = [MGUtils getIvarForObj:controller name:"_eventResponders"];
    if (!responders)
        responders = MGKVCObject(controller, @"eventResponders");

    SEL beginPlaybackSelector = NSSelectorFromString(@"visualMessageViewerController:didBeginPlaybackForVisualMessage:atIndex:");
    Class eventHandlerClass = NSClassFromString(@"IGDirectVisualMessageViewerEventHandler");
    NSArray *responderCollection = MGArrayFromCollection(responders);
    NSMutableArray *orderedResponders = [NSMutableArray array];
    for (id responder in responderCollection ?: (responders ? @[ responders ] : @[])) {
        if (eventHandlerClass && [responder isKindOfClass:eventHandlerClass]) {
            [orderedResponders addObject:responder];
        }
    }
    for (id responder in responderCollection ?: (responders ? @[ responders ] : @[])) {
        if (![orderedResponders containsObject:responder]) {
            [orderedResponders addObject:responder];
        }
    }

    BOOL dispatched = NO;

    // Marking a visual message seen sends a read receipt for its chat, which the
    // receipt guard drops unless MartyGram announces it first. A nil chat id still
    // lets the receipt through.
    MGDirectSeenReceiptGuardAllow(MGDirectThreadContextFromSource(controller).threadId);
    MGPendingDirectVisualMessageToMarkSeen = message;
    @try {
        for (id responder in orderedResponders) {
            if ([responder respondsToSelector:beginPlaybackSelector]) {
                dispatched = YES;
                ((void (*)(id, SEL, id, id, NSInteger))objc_msgSend)(responder, beginPlaybackSelector, controller, message, 0);
            }
        }
    } @finally {
        MGPendingDirectVisualMessageToMarkSeen = nil;
    }
    if (!dispatched) {
        MGNotify(kMGNotificationDirectVisualMarkSeen, MGL(@"MESSAGE_ERROR_MARK_SEEN_FAILED"), nil, @"error_filled", MGNotificationToneError);
        return;
    }

    if ([MGUtils getBoolPref:@"msgs_advance_visual_on_seen"]) {
        __weak UIViewController *weakController = controller;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MGDirectAdvanceVisualViewer(weakController);
        });
    }

    MGNotify(kMGNotificationDirectVisualMarkSeen, MGL(@"MESSAGES_DIRECT_VISUAL_SEEN_BUTTONS_MARKED_SEEN_TEXT"), nil, @"circle_check_filled", MGNotificationToneSuccess);
}

static void MGInstallDirectSeenButton(UIViewController *controller) {
    UIView *overlay = MGDirectOverlayViewFromController(controller);
    if (!overlay)
        return;

    UIButton *seenButton = (UIButton *)[overlay viewWithTag:kMGDirectSeenButtonTag];
    if (!MGShouldShowDirectVisualSeenButton() ||
        MGProtectedAccountAppliesToDirectSource(MGDirectCurrentMessageFromController(controller), controller)) {
        [seenButton removeFromSuperview];
        return;
    }

    if (![seenButton isKindOfClass:MGChromeButton.class]) {
        [seenButton removeFromSuperview];
        seenButton = MGStorySeenButtonWithTag(overlay, kMGDirectSeenButtonTag);
        seenButton.tag = kMGDirectSeenButtonTag;
        seenButton.adjustsImageWhenHighlighted = YES;
        UIImage *seenImage = [MGAssetUtils instagramIconNamed:kMGSeenMessagesBarIconResource pointSize:24.0];
        MGSetSeenButtonImage(seenButton, seenImage, @"Direct seen custom icon assigned");
        [seenButton addTarget:controller action:@selector(mg_didTapDirectSeenButton:) forControlEvents:UIControlEventTouchUpInside];
    }

    seenButton.translatesAutoresizingMaskIntoConstraints = NO;
    MGApplyStorySeenButtonStyle(seenButton);

    CGFloat size = 44.0;
    CGFloat bottomOffset = MGDirectBottomOffset(controller);
    UIButton *actionButton = (UIButton *)[overlay viewWithTag:kMGDirectActionButtonTag];
    BOOL actionVisible = [actionButton isKindOfClass:[UIButton class]] && !actionButton.hidden && actionButton.superview == overlay && CGRectGetWidth(actionButton.bounds) > 0.0 && CGRectGetHeight(actionButton.bounds) > 0.0;

    NSLayoutConstraint *bottomConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenBottomConstraintAssocKey);
    NSLayoutConstraint *trailingOverlayConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenTrailingOverlayConstraintAssocKey);
    NSLayoutConstraint *trailingActionConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenTrailingActionConstraintAssocKey);
    NSLayoutConstraint *centerYActionConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenCenterYActionConstraintAssocKey);
    NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenWidthConstraintAssocKey);
    NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(seenButton, kMGDirectSeenHeightConstraintAssocKey);
    UIButton *anchoredActionButton = objc_getAssociatedObject(seenButton, kMGDirectSeenAnchoredActionButtonAssocKey);

    if (!bottomConstraint || !trailingOverlayConstraint || !widthConstraint || !heightConstraint) {
        bottomConstraint = [seenButton.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor constant:-bottomOffset];
        trailingOverlayConstraint = [seenButton.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-10.0];
        widthConstraint = [seenButton.widthAnchor constraintEqualToConstant:size];
        heightConstraint = [seenButton.heightAnchor constraintEqualToConstant:size];

        [NSLayoutConstraint activateConstraints:@[
            bottomConstraint,
            trailingOverlayConstraint,
            widthConstraint,
            heightConstraint
        ]];

        objc_setAssociatedObject(seenButton, kMGDirectSeenBottomConstraintAssocKey, bottomConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(seenButton, kMGDirectSeenTrailingOverlayConstraintAssocKey, trailingOverlayConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(seenButton, kMGDirectSeenWidthConstraintAssocKey, widthConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(seenButton, kMGDirectSeenHeightConstraintAssocKey, heightConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (actionVisible && (!trailingActionConstraint || anchoredActionButton != actionButton)) {
        if (trailingActionConstraint) {
            trailingActionConstraint.active = NO;
        }
        trailingActionConstraint = [seenButton.trailingAnchor constraintEqualToAnchor:actionButton.leadingAnchor constant:-5.0];
        objc_setAssociatedObject(seenButton, kMGDirectSeenTrailingActionConstraintAssocKey, trailingActionConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(seenButton, kMGDirectSeenAnchoredActionButtonAssocKey, actionButton, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (actionVisible && (!centerYActionConstraint || anchoredActionButton != actionButton)) {
        if (centerYActionConstraint) {
            centerYActionConstraint.active = NO;
        }
        centerYActionConstraint = [seenButton.centerYAnchor constraintEqualToAnchor:actionButton.centerYAnchor];
        objc_setAssociatedObject(seenButton, kMGDirectSeenCenterYActionConstraintAssocKey, centerYActionConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    bottomConstraint.constant = -bottomOffset;
    trailingOverlayConstraint.constant = -10.0;
    widthConstraint.constant = size;
    heightConstraint.constant = size;

    if (actionVisible && trailingActionConstraint) {
        bottomConstraint.active = NO;
        trailingOverlayConstraint.active = NO;
        trailingActionConstraint.active = YES;
        if (centerYActionConstraint)
            centerYActionConstraint.active = YES;
    } else {
        if (centerYActionConstraint)
            centerYActionConstraint.active = NO;
        if (trailingActionConstraint)
            trailingActionConstraint.active = NO;
        trailingOverlayConstraint.active = YES;
        bottomConstraint.active = YES;
    }

    [overlay bringSubviewToFront:seenButton];
}

%group MGDirectVisualSeenButtonHooks

%hook IGDirectVisualMessageViewerController
- (void)viewDidLayoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"DirectVisualSeenButtons.viewDidLayoutSubviews");
    if (!MGDirectSeenHooksNeeded())
        return;
    UIView *inputView = MGDirectInputViewFromController((UIViewController *)self);
    MGEnsureDirectVisualInputAlphaObserver((UIViewController *)self);
    MGInstallDirectSeenButton((UIViewController *)self);
    MGUpdateDirectVisualButtonsAlpha((UIViewController *)self, inputView ? inputView.alpha : 1.0);
    __weak UIViewController *weakController = (UIViewController *)self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongController = weakController;
        if (!strongController)
            return;
        UIView *strongInputView = MGDirectInputViewFromController(strongController);
        MGInstallDirectSeenButton(strongController);
        MGUpdateDirectVisualButtonsAlpha(strongController, strongInputView ? strongInputView.alpha : 1.0);
    });
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (!MGDirectSeenHooksNeeded()) {
        %orig(keyPath, object, change, context);
        return;
    }
    if (context == kMGDirectVisualInputAlphaObserverContext && [keyPath isEqualToString:@"alpha"]) {
        CGFloat alpha = 1.0;
        id newAlphaValue = change[NSKeyValueChangeNewKey];
        if ([newAlphaValue respondsToSelector:@selector(floatValue)]) {
            alpha = [newAlphaValue floatValue];
        } else if ([object isKindOfClass:[UIView class]]) {
            alpha = ((UIView *)object).alpha;
        }
        MGUpdateDirectVisualButtonsAlpha((UIViewController *)self, alpha);
        return;
    }

    %orig(keyPath, object, change, context);
}

- (void)dealloc {
    MGRemoveDirectVisualInputAlphaObserverIfNeeded((UIViewController *)self);
    %orig;
}

%new - (void)mg_didTapDirectSeenButton:(UIButton *)sender {
(void)sender;
MGPlayButtonTappedHaptic();
MGMarkDirectVisualMessageAsSeen((UIViewController *)self);
}
%end

%end

void MGInstallDirectVisualSeenButtonHooksIfNeeded(void) {
    if (!MGDirectSeenHooksNeeded())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDirectVisualSeenButtonHooks);
    });
}
