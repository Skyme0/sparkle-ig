#import <objc/runtime.h>

#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

static NSInteger const kMGDirectActionButtonTag = 921344;
static const void *kMGDirectActionBottomConstraintAssocKey = &kMGDirectActionBottomConstraintAssocKey;
static const void *kMGDirectActionTrailingConstraintAssocKey = &kMGDirectActionTrailingConstraintAssocKey;
static const void *kMGDirectActionWidthConstraintAssocKey = &kMGDirectActionWidthConstraintAssocKey;
static const void *kMGDirectActionHeightConstraintAssocKey = &kMGDirectActionHeightConstraintAssocKey;
static const void *kMGDirectActionButtonMediaKey = &kMGDirectActionButtonMediaKey;

static UIView *MGDirectOverlayView(UIViewController *controller) {
    if (!controller)
        return nil;
    id viewerContainer = [MGUtils getIvarForObj:controller name:"_viewerContainerView"];
    if (!viewerContainer)
        viewerContainer = MGKVCObject(controller, @"viewerContainerView");
    id overlay = MGObjectForSelector(viewerContainer, @"overlayView");
    return [overlay isKindOfClass:[UIView class]] ? (UIView *)overlay : nil;
}

static CGFloat MGHeightFromFrameLikeObject(id object) {
    if (!object)
        return 0.0;
    if ([object isKindOfClass:[UIView class]])
        return ((UIView *)object).frame.size.height;

    @try {
        id frameValue = [object valueForKey:@"frame"];
        if ([frameValue isKindOfClass:[NSValue class]])
            return ((NSValue *)frameValue).CGRectValue.size.height;
    } @catch (__unused NSException *exception) {
    }

    return 0.0;
}

static CGFloat MGDirectBottomOffset(UIViewController *controller) {
    id inputView = [MGUtils getIvarForObj:controller name:"_inputView"];
    CGFloat offset = controller.view.safeAreaInsets.bottom + 12.0;
    if (inputView)
        offset += MGHeightFromFrameLikeObject(inputView);
    return offset;
}

static NSArray *MGDirectVisualMessageItemsFromController(UIViewController *controller) {
    if (!controller)
        return nil;
    id dataSource = [MGUtils getIvarForObj:controller name:"_dataSource"];
    if (!dataSource)
        dataSource = MGKVCObject(controller, @"dataSource");
    if (!dataSource)
        return nil;

    for (NSString *key in @[ @"visualMessages", @"messages", @"items", @"visualMessageItems", @"viewerItems" ]) {
        id value = MGObjectForSelector(dataSource, key) ?: MGKVCObject(dataSource, key);
        if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSSet class]]) {
            NSArray *arr = MGArrayFromCollection(value);
            if (arr.count > 0)
                return arr;
        }
    }

    for (Class cls = [dataSource class]; cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        unsigned int ivarCount = 0;
        Ivar *ivars = class_copyIvarList(cls, &ivarCount);
        for (unsigned int i = 0; i < ivarCount; i++) {
            const char *typeEncoding = ivar_getTypeEncoding(ivars[i]);
            if (typeEncoding && typeEncoding[0] == '@') {
                const char *name = ivar_getName(ivars[i]);
                id value = [MGUtils getIvarForObj:dataSource name:name];
                if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSSet class]]) {
                    NSArray *arr = MGArrayFromCollection(value);
                    if (arr.count > 1) {
                        free(ivars);
                        return arr;
                    }
                }
            }
        }
        free(ivars);
    }

    return nil;
}

static MGActionButtonContext *MGMessagesActionContext(UIViewController *controller) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceDirect;
    context.controller = controller;
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceDirect);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceDirect);
    context.mediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGDirectResolvedMediaFromController(resolvedContext.controller);
    };
    context.bulkMediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGDirectVisualMessageItemsFromController(resolvedContext.controller) ?: MGDirectResolvedMediaFromController(resolvedContext.controller);
    };
    context.currentIndexResolver = ^NSInteger(MGActionButtonContext *resolvedContext) {
        return MGDirectCurrentIndexFromController(resolvedContext.controller);
    };
    return context;
}

static BOOL MGDirectConstraintMatches(NSLayoutConstraint *constraint, CGFloat constant) {
    return constraint && constraint.active && ABS(constraint.constant - constant) < 0.5;
}

static BOOL MGDirectActionButtonLayoutIsCurrent(UIButton *button, CGFloat bottomOffset) {
    if (![button isKindOfClass:[UIButton class]] || button.hidden || !button.superview)
        return NO;

    NSLayoutConstraint *bottomConstraint = objc_getAssociatedObject(button, kMGDirectActionBottomConstraintAssocKey);
    NSLayoutConstraint *trailingConstraint = objc_getAssociatedObject(button, kMGDirectActionTrailingConstraintAssocKey);
    NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(button, kMGDirectActionWidthConstraintAssocKey);
    NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(button, kMGDirectActionHeightConstraintAssocKey);

    return MGDirectConstraintMatches(trailingConstraint, -10.0) &&
           MGDirectConstraintMatches(bottomConstraint, -bottomOffset) &&
           MGDirectConstraintMatches(widthConstraint, 44.0) &&
           MGDirectConstraintMatches(heightConstraint, 44.0);
}

static void MGInstallDirectActionButton(UIViewController *controller) {
    UIView *overlay = MGDirectOverlayView(controller);
    if (!overlay)
        return;

    UIButton *button = (UIButton *)[overlay viewWithTag:kMGDirectActionButtonTag];
    if (![MGUtils getBoolPref:@"msgs_action_btn"]) {
        [button removeFromSuperview];
        return;
    }

    CGFloat bottomOffset = MGDirectBottomOffset(controller);

    // Layer 1 fix: detect media change to force reconfiguration even when layout is unchanged
    id currentMedia = MGDirectResolvedMediaFromController(controller);
    id lastMedia = button ? objc_getAssociatedObject(button, kMGDirectActionButtonMediaKey) : nil;
    BOOL mediaChanged = (lastMedia != currentMedia);

    if (MGDirectActionButtonLayoutIsCurrent(button, bottomOffset) && !mediaChanged)
        return;

    button = MGActionButtonWithTag(overlay, kMGDirectActionButtonTag);
    MGConfigureActionButton(button, MGMessagesActionContext(controller));

    // Store the resolved media pointer for change detection on next call
    objc_setAssociatedObject(button, kMGDirectActionButtonMediaKey, currentMedia, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (button.hidden)
        return;

    CGFloat size = 44.0;
    button.translatesAutoresizingMaskIntoConstraints = NO;

    NSLayoutConstraint *bottomConstraint = objc_getAssociatedObject(button, kMGDirectActionBottomConstraintAssocKey);
    NSLayoutConstraint *trailingConstraint = objc_getAssociatedObject(button, kMGDirectActionTrailingConstraintAssocKey);
    NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(button, kMGDirectActionWidthConstraintAssocKey);
    NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(button, kMGDirectActionHeightConstraintAssocKey);

    if (!bottomConstraint || !trailingConstraint || !widthConstraint || !heightConstraint) {
        trailingConstraint = [button.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-10.0];
        bottomConstraint = [button.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor constant:-bottomOffset];
        widthConstraint = [button.widthAnchor constraintEqualToConstant:size];
        heightConstraint = [button.heightAnchor constraintEqualToConstant:size];
        [NSLayoutConstraint activateConstraints:@[ trailingConstraint, bottomConstraint, widthConstraint, heightConstraint ]];

        objc_setAssociatedObject(button, kMGDirectActionBottomConstraintAssocKey, bottomConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGDirectActionTrailingConstraintAssocKey, trailingConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGDirectActionWidthConstraintAssocKey, widthConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGDirectActionHeightConstraintAssocKey, heightConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    trailingConstraint.constant = -10.0;
    bottomConstraint.constant = -bottomOffset;
    widthConstraint.constant = size;
    heightConstraint.constant = size;

    MGApplyButtonStyle(button, MGActionButtonSourceDirect);
    [overlay bringSubviewToFront:button];
}

// Reinstall now and once more on the next runloop, so the action button picks up
// the new item after `_currentVisualMessageIndex` has settled.
static void MGDirectReinstallActionButtonSoon(UIViewController *controller) {
    if (!controller)
        return;
    MGInstallDirectActionButton(controller);
    __weak UIViewController *weakController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongController = weakController;
        if (strongController)
            MGInstallDirectActionButton(strongController);
    });
}

%group MGMessagesActionButtonHooks

%hook IGDirectVisualMessageViewerController
- (void)viewDidLayoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"MessagesActionButton.viewDidLayoutSubviews");
    MGDirectReinstallActionButtonSoon((UIViewController *)self);
}

// Swiping between visual messages doesn't relayout the controller's view, so the
// layout hook above won't fire. The controller is the story-player media delegate,
// so these callbacks fire on every item change — reconfigure for the new item.
- (void)storyPlayerMediaViewDidLoad:(id)load loadSource:(id)source networkRequestSummary:(id)summary {
    %orig;
    MGDirectReinstallActionButtonSoon((UIViewController *)self);
}

- (void)storyPlayerMediaViewDidBeginPlayback:(id)playback {
    %orig;
    MGDirectReinstallActionButtonSoon((UIViewController *)self);
}
%end

%end

extern "C" void MGInstallMessagesActionButtonHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_action_btn"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGMessagesActionButtonHooks);
    });
}
