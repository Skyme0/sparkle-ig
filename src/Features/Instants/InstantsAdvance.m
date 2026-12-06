#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "InstantsAdvance.h"
#import "InstantsModeViews.h"

// MARK: - Replayed Press

/// A recognizer that only exists to be handed to the tap controller. It is never added to a
/// view, so UIKit never drives it; the controller just reads the phase and point set here.
@interface MGInstantsReplayedPress : UILongPressGestureRecognizer
@property (nonatomic, assign) UIGestureRecognizerState mg_state;
@property (nonatomic, weak) UIView *mg_referenceView;
@property (nonatomic, assign) CGPoint mg_point;
@end

@implementation MGInstantsReplayedPress

- (UIGestureRecognizerState)state {
    return self.mg_state;
}

- (CGPoint)locationInView:(UIView *)view {
    UIView *reference = self.mg_referenceView;
    if (!reference)
        return self.mg_point;
    return [reference convertPoint:self.mg_point toView:view];
}

- (CGPoint)locationOfTouch:(NSUInteger)touchIndex inView:(UIView *)view {
    return [self locationInView:view];
}

- (NSUInteger)numberOfTouches {
    return 1;
}

@end

// MARK: - Lookup

static const char *const kMGInstantsAnimatingStackClass =
    "_TtC39IGQuickSnapImmersiveViewerSnapStackView48IGQuickSnapImmersiveViewerAnimatingSnapStackView";

static SEL MGInstantsPressSelector(void) {
    return @selector(didPressWithGestureRecognizer:);
}

static UIView *MGInstantsFindStackViewIn(UIView *root, Class stackClass) {
    if ([root isKindOfClass:stackClass] && MGInstantsModeViewIsVisible(root))
        return root;
    for (UIView *sub in root.subviews) {
        UIView *found = MGInstantsFindStackViewIn(sub, stackClass);
        if (found)
            return found;
    }
    return nil;
}

static UIView *MGInstantsFindStackView(UIView *hint) {
    Class stackClass = objc_getClass(kMGInstantsAnimatingStackClass);
    if (!stackClass)
        return nil;
    UIWindow *hintWindow = hint.window;
    if (hintWindow) {
        UIView *found = MGInstantsFindStackViewIn(hintWindow, stackClass);
        if (found)
            return found;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window == hintWindow)
                continue;
            UIView *found = MGInstantsFindStackViewIn(window, stackClass);
            if (found)
                return found;
        }
    }
    return nil;
}

/// The target of a recognizer whose action is the press selector. The target/action pairs are
/// not public, so this reads `_targets` (an array of objects with `_target` and `_action`).
/// It only runs when the stored property read below comes back empty.
static id MGInstantsPressTargetFromRecognizers(UIView *view) {
    for (UIGestureRecognizer *recognizer in view.gestureRecognizers) {
        Ivar targetsIvar = class_getInstanceVariable(object_getClass(recognizer), "_targets");
        if (!targetsIvar)
            continue;
        id targets = object_getIvar(recognizer, targetsIvar);
        if (![targets isKindOfClass:NSArray.class])
            continue;
        for (id pair in (NSArray *)targets) {
            Ivar actionIvar = class_getInstanceVariable(object_getClass(pair), "_action");
            Ivar targetIvar = class_getInstanceVariable(object_getClass(pair), "_target");
            if (!actionIvar || !targetIvar)
                continue;
            SEL action = *(SEL *)((uint8_t *)(__bridge void *)pair + ivar_getOffset(actionIvar));
            if (action != MGInstantsPressSelector())
                continue;
            id target = object_getIvar(pair, targetIvar);
            if ([target respondsToSelector:MGInstantsPressSelector()])
                return target;
        }
    }
    return nil;
}

static id MGInstantsTapController(UIView *stackView) {
    id controller = [MGUtils getIvarForObj:stackView name:"tapController"];
    if ([controller respondsToSelector:MGInstantsPressSelector()])
        return controller;
    return MGInstantsPressTargetFromRecognizers(stackView);
}

// MARK: - Advance

static void MGInstantsSendPress(id controller, MGInstantsReplayedPress *press, UIGestureRecognizerState state) {
    press.mg_state = state;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, MGInstantsPressSelector(), press);
    } @catch (__unused NSException *e) {
    }
}

BOOL MGInstantsAdvanceViewer(UIView *hint) {
    UIView *stackView = MGInstantsFindStackView(hint);
    if (!stackView) {
        MGLog(@"Instants", @"advance: no visible snap stack");
        return NO;
    }
    id controller = MGInstantsTapController(stackView);
    if (!controller) {
        MGLog(@"Instants", @"advance: tap controller unavailable");
        return NO;
    }

    MGInstantsReplayedPress *press = [[MGInstantsReplayedPress alloc] initWithTarget:nil action:NULL];
    press.mg_referenceView = stackView;
    press.mg_point = CGPointMake(CGRectGetMidX(stackView.bounds), CGRectGetMidY(stackView.bounds));

    // The same shape as a real tap: began, changed, ended. The tap completes on ended, so the
    // phases are kept to about two frames; a hand tap's own 50ms or so of contact time would
    // only add lag here. The controller also keeps a long-press timer, which this stays far
    // inside of.
    MGInstantsSendPress(controller, press, UIGestureRecognizerStateBegan);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.016 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGInstantsSendPress(controller, press, UIGestureRecognizerStateChanged);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.032 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGInstantsSendPress(controller, press, UIGestureRecognizerStateEnded);
    });
    return YES;
}
