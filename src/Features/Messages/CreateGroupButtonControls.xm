#import "MGStrings.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import "../../App/MGPerfMeter.h"

static NSString *const kMGConfirmCreateGroupButtonPref = @"general_confirm_create_group";
static NSString *const kMGHideCreateGroupButtonPref = @"general_hide_create_group";

static const void *kMGGroupButtonBypassConfirmAssocKey = &kMGGroupButtonBypassConfirmAssocKey;
static const void *kMGGroupButtonPendingActionAssocKey = &kMGGroupButtonPendingActionAssocKey;
static const void *kMGGroupButtonPendingTargetAssocKey = &kMGGroupButtonPendingTargetAssocKey;
static const void *kMGCreateGroupButtonRemovedAssocKey = &kMGCreateGroupButtonRemovedAssocKey;

@interface IGShareSheetCreateOrSendToGroupFacepileButton : UIControl
@end

static BOOL MGShouldHideCreateGroupButton(void) {
    return [MGUtils getBoolPref:kMGHideCreateGroupButtonPref];
}

static BOOL MGShouldConfirmCreateGroupButton(void) {
    return !MGShouldHideCreateGroupButton() && [MGUtils getBoolPref:kMGConfirmCreateGroupButtonPref];
}

// IG 451 moved the share sheet's Swift module from IGShareSheet to IGDirectShareSheetUI.
static Class MGResolveCreateGroupButtonClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGDirectShareSheetUI.IGShareSheetCreateOrSendToGroupFacepileButton", @"IGShareSheet.IGShareSheetCreateOrSendToGroupFacepileButton");
    });
    return cls;
}

static Class MGResolveBottomButtonsViewClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGDirectShareSheetUI.IGSharesheetBottomButtonsView", @"IGShareSheet.IGSharesheetBottomButtonsView");
    });
    return cls;
}

static Class MGResolveBottomButtonsContainerClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGDirectShareSheetUI.IGShareSheetBottomButtonsViewContainer", @"IGShareSheet.IGShareSheetBottomButtonsViewContainer");
    });
    return cls;
}

static BOOL MGObjectIsKindOfResolvedClass(id object, Class cls) {
    return (object && cls) ? [object isKindOfClass:cls] : NO;
}

static void MGCollapseConstraintForViewInArray(UIView *view, NSArray<NSLayoutConstraint *> *constraints) {
    for (NSLayoutConstraint *constraint in constraints) {
        BOOL referencesView = (constraint.firstItem == view || constraint.secondItem == view);
        if (!referencesView)
            continue;

        NSLayoutAttribute firstAttribute = constraint.firstAttribute;
        NSLayoutAttribute secondAttribute = constraint.secondAttribute;
        BOOL sizeConstraint = (firstAttribute == NSLayoutAttributeWidth || firstAttribute == NSLayoutAttributeHeight || secondAttribute == NSLayoutAttributeWidth || secondAttribute == NSLayoutAttributeHeight);
        if (!sizeConstraint)
            continue;

        constraint.constant = 0.0;
    }
}

static UIView *MGFindCreateGroupButtonSubview(UIView *view) {
    if (!view)
        return nil;
    if (MGObjectIsKindOfResolvedClass(view, MGResolveCreateGroupButtonClass())) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *match = MGFindCreateGroupButtonSubview(subview);
        if (match)
            return match;
    }
    return nil;
}

static CGFloat MGVisibleSubviewMaxY(UIView *view) {
    CGFloat maxY = 0.0;
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha <= 0.0)
            continue;
        CGFloat candidate = CGRectGetMaxY(subview.frame);
        if (candidate > maxY) {
            maxY = candidate;
        }
    }
    return maxY;
}

static void MGApplyCreateGroupButtonVisibility(UIView *view) {
    if (!view)
        return;

    if (!MGShouldHideCreateGroupButton()) {
        view.hidden = NO;
        view.alpha = 1.0;
        view.userInteractionEnabled = YES;
        return;
    }

    view.hidden = YES;
    view.alpha = 0.0;
    view.userInteractionEnabled = NO;
    view.clipsToBounds = YES;
    [view invalidateIntrinsicContentSize];

    CGRect frame = view.frame;
    frame.size.width = 0.0;
    frame.size.height = 0.0;
    view.frame = frame;

    MGCollapseConstraintForViewInArray(view, view.constraints);
    if (view.superview) {
        MGCollapseConstraintForViewInArray(view, view.superview.constraints);
    }
}

static void MGRemoveCreateGroupButtonFromHierarchyIfNeeded(UIView *rootView) {
    if (!MGShouldHideCreateGroupButton() || !rootView)
        return;

    UIView *button = MGFindCreateGroupButtonSubview(rootView);
    if (!button)
        return;
    if ([objc_getAssociatedObject(button, kMGCreateGroupButtonRemovedAssocKey) boolValue])
        return;

    objc_setAssociatedObject(button, kMGCreateGroupButtonRemovedAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button removeFromSuperview];
}

static void MGApplyBottomButtonsCollapse(UIView *view) {
    if (!MGShouldHideCreateGroupButton() || !view)
        return;

    MGRemoveCreateGroupButtonFromHierarchyIfNeeded(view);

    CGFloat maxY = MGVisibleSubviewMaxY(view);
    if (maxY > 0.0) {
        CGRect frame = view.frame;
        frame.size.height = ceil(maxY);
        view.frame = frame;
        MGCollapseConstraintForViewInArray(view, view.constraints);
        if (view.superview) {
            for (NSLayoutConstraint *constraint in view.superview.constraints) {
                if ((constraint.firstItem == view || constraint.secondItem == view) && (constraint.firstAttribute == NSLayoutAttributeHeight || constraint.secondAttribute == NSLayoutAttributeHeight)) {
                    constraint.constant = ceil(maxY);
                }
            }
        }
    }
}

%group MGCreateGroupButtonControls

%hook MGCreateGroupButtonClass

- (void)didMoveToSuperview {
    %orig;
    MGApplyCreateGroupButtonVisibility(self);
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"CreateGroupButtonControls.layoutSubviews");
    if (MGShouldHideCreateGroupButton()) {
        MGApplyCreateGroupButtonVisibility(self);
    }
}

- (CGSize)intrinsicContentSize {
    if (MGShouldHideCreateGroupButton()) {
        return CGSizeZero;
    }
    return %orig;
}

- (CGSize)sizeThatFits:(CGSize)size {
    if (MGShouldHideCreateGroupButton()) {
        return CGSizeZero;
    }
    return %orig(size);
}

- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    if (!MGShouldConfirmCreateGroupButton() || !action || !target) {
        %orig(action, target, event);
        return;
    }

    NSNumber *bypassConfirm = objc_getAssociatedObject(self, kMGGroupButtonBypassConfirmAssocKey);
    if (bypassConfirm.boolValue) {
        objc_setAssociatedObject(self, kMGGroupButtonBypassConfirmAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, kMGGroupButtonPendingActionAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(self, kMGGroupButtonPendingTargetAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(action, target, event);
        return;
    }

    objc_setAssociatedObject(self, kMGGroupButtonPendingActionAssocKey, NSStringFromSelector(action), OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(self, kMGGroupButtonPendingTargetAssocKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    __weak __typeof__(self) weakSelf = self;
    [MGUtils
        showConfirmation:^{
            __strong __typeof__(weakSelf) strongSelf = weakSelf;
            if (!strongSelf)
                return;

            NSString *pendingActionName = objc_getAssociatedObject(strongSelf, kMGGroupButtonPendingActionAssocKey);
            id pendingTarget = objc_getAssociatedObject(strongSelf, kMGGroupButtonPendingTargetAssocKey);
            if (pendingActionName.length == 0 || !pendingTarget) {
                return;
            }

            objc_setAssociatedObject(strongSelf, kMGGroupButtonBypassConfirmAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [strongSelf sendAction:NSSelectorFromString(pendingActionName) to:pendingTarget forEvent:nil];
        }
        cancelHandler:^{
            __strong __typeof__(weakSelf) strongSelf = weakSelf;
            if (!strongSelf)
                return;

            objc_setAssociatedObject(strongSelf, kMGGroupButtonPendingActionAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(strongSelf, kMGGroupButtonPendingTargetAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        title:MGL(@"MESSAGES_CREATE_GROUP_BUTTON_CONTROLS_CONFIRM_GROUP_CREATION_TEXT")
        message:MGL(@"MESSAGES_CREATE_GROUP_BUTTON_CONTROLS_CREATE_SEND_GROUP_SELECTED_RECIPIENTS_CONFIRMATION_MESSAGE")];
}

%end

%hook MGBottomButtonsViewClass

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"CreateGroupButtonControls.layoutSubviews2");
    MGApplyBottomButtonsCollapse(self);
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize original = %orig(size);
    if (!MGShouldHideCreateGroupButton()) {
        return original;
    }
    CGFloat collapsedHeight = MGVisibleSubviewMaxY(self);
    if (collapsedHeight > 0.0 && MGFindCreateGroupButtonSubview(self)) {
        original.height = ceil(collapsedHeight);
    }
    return original;
}

- (CGSize)intrinsicContentSize {
    CGSize original = %orig;
    if (!MGShouldHideCreateGroupButton()) {
        return original;
    }
    CGFloat collapsedHeight = MGVisibleSubviewMaxY(self);
    if (collapsedHeight > 0.0 && MGFindCreateGroupButtonSubview(self)) {
        original.height = ceil(collapsedHeight);
    }
    return original;
}

%end

%hook MGBottomButtonsContainerClass

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"CreateGroupButtonControls.layoutSubviews3");
    if (!MGShouldHideCreateGroupButton())
        return;

    UIView *view = (UIView *)self;
    UIView *bottomButtonsView = MGFindCreateGroupButtonSubview(self) ? self : nil;
    if (!bottomButtonsView) {
        for (UIView *subview in view.subviews) {
            if (MGObjectIsKindOfResolvedClass(subview, MGResolveBottomButtonsViewClass())) {
                bottomButtonsView = subview;
                break;
            }
        }
    }
    if (!bottomButtonsView)
        return;

    MGApplyBottomButtonsCollapse(bottomButtonsView);
    CGFloat height = CGRectGetHeight(bottomButtonsView.frame);
    if (height > 0.0) {
        CGRect frame = view.frame;
        frame.size.height = height;
        view.frame = frame;
        MGCollapseConstraintForViewInArray(view, view.constraints);
        if (view.superview) {
            for (NSLayoutConstraint *constraint in view.superview.constraints) {
                if ((constraint.firstItem == view || constraint.secondItem == view) && (constraint.firstAttribute == NSLayoutAttributeHeight || constraint.secondAttribute == NSLayoutAttributeHeight)) {
                    constraint.constant = height;
                }
            }
        }
    }
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize original = %orig(size);
    if (!MGShouldHideCreateGroupButton()) {
        return original;
    }
    UIView *view = (UIView *)self;
    for (UIView *subview in view.subviews) {
        if (MGObjectIsKindOfResolvedClass(subview, MGResolveBottomButtonsViewClass())) {
            CGFloat height = MGVisibleSubviewMaxY(subview);
            if (height > 0.0) {
                original.height = ceil(height);
            }
            break;
        }
    }
    return original;
}

- (CGSize)intrinsicContentSize {
    CGSize original = %orig;
    if (!MGShouldHideCreateGroupButton()) {
        return original;
    }
    UIView *view = (UIView *)self;
    for (UIView *subview in view.subviews) {
        if (MGObjectIsKindOfResolvedClass(subview, MGResolveBottomButtonsViewClass())) {
            CGFloat height = MGVisibleSubviewMaxY(subview);
            if (height > 0.0) {
                original.height = ceil(height);
            }
            break;
        }
    }
    return original;
}

%end

%end

extern "C" void MGInstallCreateGroupButtonControlHooksIfEnabled(void) {
    if (!MGShouldHideCreateGroupButton() && !MGShouldConfirmCreateGroupButton())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class createGroupButtonClass = MGResolveCreateGroupButtonClass();
        Class bottomButtonsViewClass = MGResolveBottomButtonsViewClass();
        Class bottomButtonsContainerClass = MGResolveBottomButtonsContainerClass();

        if (createGroupButtonClass && bottomButtonsViewClass && bottomButtonsContainerClass) {
            %init(MGCreateGroupButtonControls,
                           MGCreateGroupButtonClass = createGroupButtonClass,
                           MGBottomButtonsViewClass = bottomButtonsViewClass,
                           MGBottomButtonsContainerClass = bottomButtonsContainerClass);
        }
    });
}
