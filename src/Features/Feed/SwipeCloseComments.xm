#import "../../Utils.h"

#import <objc/message.h>
#import <objc/runtime.h>

// Horizontal swipe to close the comments sheet, driven through Instagram's own
// interactive dismissal so the drag, dimming, commit threshold and spring are
// exactly those of a vertical drag.
//
// How the sheet works: IGDSDefaultPartialModalSheetViewController is its own
// transitioning delegate and interaction controller. Its vertical pan
// (_verticalPanGesture, an IGDirectionalPanGestureRecognizer) targets _didPan:,
// which starts an interactive dismissal on began and scrubs it from per-frame
// translation deltas (translationInView: then setTranslation:(0,0)),
// velocityInView: and state. startInteractiveTransition: only stays interactive
// while _verticalPanGesture is active; for any other gesture it runs a plain
// animated close straight away.
//
// So the swipe gesture is a runtime subclass of IG's directional pan that
// activates horizontally but reports its horizontal travel as a downward drag,
// and it stands in as _verticalPanGesture for the length of one swipe.
//
// A swipe that starts on an Expanded sheet can close it completely: the
// sheet's own skip-partial flag is raised for that swipe, with a dismiss from
// Partial as the fallback when the sheet still settles there.

static char kMGSwipeCloseCommentsInstalledKey;
static char kMGSwipeCloseCommentsControllerKey;
static char kMGSwipeCloseCommentsSignKey;
static char kMGSwipeCloseCommentsConsumedKey;
static char kMGSwipeCloseCommentsActiveKey;

static NSString *const kMGSwipeCloseCommentsDirectionKey = @"general_comments_swipe_close_direction";
static NSString *const kMGSwipeCloseCommentsDirectionLeft = @"left";
static NSString *const kMGSwipeCloseCommentsDirectionRight = @"right";
static NSString *const kMGSwipeCloseCommentsDirectionBoth = @"both";
static NSString *const kMGSwipeCloseCommentsFullyKey = @"general_comments_swipe_close_fully";

typedef NS_OPTIONS(NSUInteger, MGSwipeCloseCommentsDirection) {
    MGSwipeCloseCommentsDirectionLeft = 1 << 0,
    MGSwipeCloseCommentsDirectionRight = 1 << 1,
};

// IGDirectionalPanGestureRecognizer activation directions. The sheet's own pan
// allows up|down (12) and reports down (8) while dragging toward closed.
static unsigned long long const kMGDirectionalPanLeft = 1;
static unsigned long long const kMGDirectionalPanRight = 2;
static unsigned long long const kMGDirectionalPanDown = 8;

static MGSwipeCloseCommentsDirection MGSwipeCloseCommentsDirectionFromPref(void) {
    NSString *value = [MGUtils getStringPref:kMGSwipeCloseCommentsDirectionKey];
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionLeft]) {
        return MGSwipeCloseCommentsDirectionLeft;
    }
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionRight]) {
        return MGSwipeCloseCommentsDirectionRight;
    }
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionBoth]) {
        return MGSwipeCloseCommentsDirectionLeft | MGSwipeCloseCommentsDirectionRight;
    }
    return MGSwipeCloseCommentsDirectionLeft | MGSwipeCloseCommentsDirectionRight;
}

static NSString *MGCommentsSwipeDescribe(id object) {
    if (!object)
        return @"nil";
    return [NSString stringWithFormat:@"%@<%p>", NSStringFromClass([object class]), object];
}

#pragma mark - Sheet detection

static BOOL MGCommentsSwipeStringLooksCommentRelated(NSString *value) {
    // Messaging nil yields location 0, which would match every untitled sheet.
    return value.length > 0 && [value rangeOfString:@"comment" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL MGCommentsSwipeStringLooksShareRelated(NSString *value) {
    if (value.length == 0)
        return NO;
    // "Shared" is a common module/component word (IGCommentSharedComponents), not a share surface.
    value = [value stringByReplacingOccurrencesOfString:@"shared" withString:@"" options:NSCaseInsensitiveSearch range:NSMakeRange(0, value.length)];
    NSArray<NSString *> *patterns = @[
        @"share",
        @"IGExternalShare",
        @"ShareSheet",
        @"Copy link",
        @"WhatsApp",
        @"Add to story"
    ];
    for (NSString *pattern in patterns) {
        if ([value rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static BOOL MGCommentsSwipeViewTreeMatches(UIView *view, BOOL (*matcher)(NSString *), NSUInteger depth, NSUInteger *visitedCount, NSString **reason) {
    if (!view || depth > 8 || *visitedCount > 180) {
        return NO;
    }
    *visitedCount += 1;

    NSString *className = NSStringFromClass([view class]);
    if (matcher(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view class %@", className];
        return YES;
    }

    NSString *identifier = view.accessibilityIdentifier;
    if (matcher(identifier)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityIdentifier %@", identifier];
        return YES;
    }

    NSString *label = view.accessibilityLabel;
    if (matcher(label)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityLabel %@", label];
        return YES;
    }

    UIResponder *responder = view.nextResponder;
    if (responder && matcher(NSStringFromClass([responder class]))) {
        if (reason)
            *reason = [NSString stringWithFormat:@"nextResponder %@", NSStringFromClass([responder class])];
        return YES;
    }

    for (UIView *subview in view.subviews) {
        if (MGCommentsSwipeViewTreeMatches(subview, matcher, depth + 1, visitedCount, reason)) {
            return YES;
        }
    }

    return NO;
}

static BOOL MGCommentsSwipeControllerTreeMatches(UIViewController *controller, BOOL (*matcher)(NSString *), NSUInteger depth, NSString **reason) {
    if (!controller || depth > 5) {
        return NO;
    }

    NSString *className = NSStringFromClass([controller class]);
    if (matcher(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller class %@", className];
        return YES;
    }

    NSString *title = controller.title;
    if (matcher(title)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller title %@", title];
        return YES;
    }

    for (UIViewController *child in controller.childViewControllers) {
        if (MGCommentsSwipeControllerTreeMatches(child, matcher, depth + 1, reason)) {
            return YES;
        }
    }

    UIViewController *presented = controller.presentedViewController;
    if (presented && presented != controller) {
        if (MGCommentsSwipeControllerTreeMatches(presented, matcher, depth + 1, reason)) {
            return YES;
        }
    }

    return NO;
}

#pragma mark - Swipe gesture class

// IG's directional pan: a Swift class on current builds, plain ObjC on 410.
static Class MGCommentsSwipeDirectionalPanClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = NSClassFromString(@"_TtC12IGGestureKit33IGDirectionalPanGestureRecognizer")
                  ?: NSClassFromString(@"IGGestureKit.IGDirectionalPanGestureRecognizer")
                  ?: NSClassFromString(@"IGDirectionalPanGestureRecognizer");
    });
    return cls;
}

// Remapping applies only once the delegate has accepted a swipe. Before that,
// IG's own activation logic reads translationInView: on this recognizer and
// must see the real horizontal travel, or a swipe can never start.
static BOOL MGCommentsSwipeIsActive(UIPanGestureRecognizer *pan) {
    return [objc_getAssociatedObject(pan, &kMGSwipeCloseCommentsActiveKey) boolValue];
}

static void MGCommentsSwipeSetActive(UIPanGestureRecognizer *pan, BOOL active) {
    objc_setAssociatedObject(pan, &kMGSwipeCloseCommentsActiveKey, active ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGFloat MGCommentsSwipeSign(UIPanGestureRecognizer *pan) {
    NSNumber *sign = objc_getAssociatedObject(pan, &kMGSwipeCloseCommentsSignKey);
    return sign ? sign.doubleValue : 1.0;
}

// Horizontal travel as measured by IG's directional pan itself.
static CGPoint MGCommentsSwipeRawTranslation(UIPanGestureRecognizer *pan, UIView *view) {
    struct objc_super sup = {pan, MGCommentsSwipeDirectionalPanClass()};
    return ((CGPoint(*)(struct objc_super *, SEL, UIView *))objc_msgSendSuper)(&sup, @selector(translationInView:), view);
}

// Distance already handed to the sheet toward closed during this swipe. The
// sheet consumes translation as per-frame deltas, so this is the only record
// of where the drag stands relative to its starting height.
static CGFloat MGCommentsSwipeConsumed(UIPanGestureRecognizer *pan) {
    return [objc_getAssociatedObject(pan, &kMGSwipeCloseCommentsConsumedKey) doubleValue];
}

static void MGCommentsSwipeSetConsumed(UIPanGestureRecognizer *pan, CGFloat consumed) {
    objc_setAssociatedObject(pan, &kMGSwipeCloseCommentsConsumedKey, @(consumed), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// This frame's downward delta, never letting the drag rise above where it
// started. Reversing past the start would otherwise read as an upward drag and
// expand the sheet, which a sideways swipe should never do.
static CGFloat MGCommentsSwipeClampedDelta(UIPanGestureRecognizer *pan, UIView *view) {
    CGFloat delta = MGCommentsSwipeSign(pan) * MGCommentsSwipeRawTranslation(pan, view).x;
    return MAX(delta, -MGCommentsSwipeConsumed(pan));
}

static CGPoint MGCommentsSwipeTranslationInView(UIPanGestureRecognizer *pan, SEL _cmd, UIView *view) {
    if (!MGCommentsSwipeIsActive(pan))
        return MGCommentsSwipeRawTranslation(pan, view);
    return CGPointMake(0.0, MGCommentsSwipeClampedDelta(pan, view));
}

static CGPoint MGCommentsSwipeVelocityInView(UIPanGestureRecognizer *pan, SEL _cmd, UIView *view) {
    struct objc_super sup = {pan, MGCommentsSwipeDirectionalPanClass()};
    CGPoint raw = ((CGPoint(*)(struct objc_super *, SEL, UIView *))objc_msgSendSuper)(&sup, _cmd, view);
    if (!MGCommentsSwipeIsActive(pan))
        return raw;
    CGFloat velocity = MGCommentsSwipeSign(pan) * raw.x;
    // Back at the starting height, an upward velocity would flick the sheet open.
    if (velocity < 0.0 && MGCommentsSwipeConsumed(pan) + MGCommentsSwipeClampedDelta(pan, view) <= 0.5) {
        velocity = 0.0;
    }
    return CGPointMake(0.0, velocity);
}

// The sheet resets translation in its own vertical space after consuming it;
// record what it consumed, then map the reset back onto x.
static void MGCommentsSwipeSetTranslation(UIPanGestureRecognizer *pan, SEL _cmd, CGPoint translation, UIView *view) {
    if (!MGCommentsSwipeIsActive(pan)) {
        struct objc_super sup = {pan, MGCommentsSwipeDirectionalPanClass()};
        ((void (*)(struct objc_super *, SEL, CGPoint, UIView *))objc_msgSendSuper)(&sup, _cmd, translation, view);
        return;
    }
    CGFloat consumed = MGCommentsSwipeConsumed(pan) + MGCommentsSwipeClampedDelta(pan, view) - translation.y;
    MGCommentsSwipeSetConsumed(pan, MAX(consumed, 0.0));

    struct objc_super sup = {pan, MGCommentsSwipeDirectionalPanClass()};
    CGPoint mapped = CGPointMake(MGCommentsSwipeSign(pan) * translation.y, 0.0);
    ((void (*)(struct objc_super *, SEL, CGPoint, UIView *))objc_msgSendSuper)(&sup, _cmd, mapped, view);
}

// Report the activation the sheet expects from its own pan: a downward drag.
static unsigned long long MGCommentsSwipeActivatedDirection(UIPanGestureRecognizer *pan, SEL _cmd) {
    Class superclass = MGCommentsSwipeDirectionalPanClass();
    if (class_respondsToSelector(superclass, _cmd)) {
        struct objc_super sup = {pan, superclass};
        unsigned long long real = ((unsigned long long (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
        if (!MGCommentsSwipeIsActive(pan))
            return real;
        return real ? kMGDirectionalPanDown : 0;
    }
    UIGestureRecognizerState state = pan.state;
    BOOL dragging = state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged;
    return (MGCommentsSwipeIsActive(pan) && dragging) ? kMGDirectionalPanDown : 0;
}

static Class MGCommentsSwipePanClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class superclass = MGCommentsSwipeDirectionalPanClass();
        if (!superclass) {
            MGWarnLog(@"General", @"[MartyGram CommentsSwipe] IGDirectionalPanGestureRecognizer not found");
            return;
        }
        Class subclass = objc_allocateClassPair(superclass, "MGCommentsSwipePanGestureRecognizer", 0);
        if (!subclass) {
            cls = NSClassFromString(@"MGCommentsSwipePanGestureRecognizer");
            return;
        }
        class_addMethod(subclass, @selector(translationInView:), (IMP)MGCommentsSwipeTranslationInView, "{CGPoint=dd}@:@");
        class_addMethod(subclass, @selector(velocityInView:), (IMP)MGCommentsSwipeVelocityInView, "{CGPoint=dd}@:@");
        class_addMethod(subclass, @selector(setTranslation:inView:), (IMP)MGCommentsSwipeSetTranslation, "v@:{CGPoint=dd}@");
        class_addMethod(subclass, @selector(activatedDirection), (IMP)MGCommentsSwipeActivatedDirection, "Q@:");
        objc_registerClassPair(subclass);
        cls = subclass;
    });
    return cls;
}

static void MGCommentsSwipeSetActivationDirections(UIPanGestureRecognizer *pan, unsigned long long directions) {
    SEL setter = NSSelectorFromString(@"setPermissableActivationDirections:");
    if ([pan respondsToSelector:setter]) {
        ((void (*)(id, SEL, unsigned long long))objc_msgSend)(pan, setter, directions);
        return;
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(pan), "_permissableActivationDirections");
    if (ivar) {
        *(unsigned long long *)((uint8_t *)(__bridge void *)pan + ivar_getOffset(ivar)) = directions;
    }
}

#pragma mark - Touch filtering

static BOOL MGCommentsSwipeViewIsInsideCommentCell(UIView *view, UIView *stopView) {
    for (UIView *current = view; current && current != stopView; current = current.superview) {
        if ([current isKindOfClass:[UICollectionViewCell class]] || [current isKindOfClass:[UITableViewCell class]]) {
            return MGCommentsSwipeStringLooksCommentRelated(NSStringFromClass([current class]));
        }
    }
    return NO;
}

// Views whose own interaction a sideways swipe would break.
static BOOL MGCommentsSwipeViewKeepsTouch(UIView *view) {
    if ([view isKindOfClass:[UITextField class]] || [view isKindOfClass:[UISlider class]] || [view isKindOfClass:[UISwitch class]] ||
        [view isKindOfClass:[UIStepper class]] || [view isKindOfClass:[UISegmentedControl class]] || [view isKindOfClass:[UIDatePicker class]]) {
        return YES;
    }
    return [view isKindOfClass:[UITextView class]] && ((UITextView *)view).isEditable;
}

#pragma mark - Sheet state

// IGDSPartialModalSheetViewController sheet states.
static unsigned long long const kMGCommentsSheetStatePartial = 1;
static unsigned long long const kMGCommentsSheetStateExpanded = 2;
static unsigned long long const kMGCommentsSheetStateUnknown = NSUIntegerMax;

static unsigned long long MGCommentsSheetTargetState(UIViewController *sheet) {
    if ([sheet respondsToSelector:@selector(targetSheetState)]) {
        return ((IGDSDefaultPartialModalSheetViewController *)sheet).targetSheetState;
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(sheet), "_targetSheetState");
    return ivar ? *(unsigned long long *)((uint8_t *)(__bridge void *)sheet + ivar_getOffset(ivar)) : kMGCommentsSheetStateUnknown;
}

// The sheet's own "skip partial on pan" switch makes a released drag from
// Expanded settle at Closed instead of Partial. The ivar is written directly
// because 410 has no setter.
static _Bool *MGCommentsSheetSkipPartialFlag(UIViewController *sheet) {
    Ivar ivar = sheet ? class_getInstanceVariable(object_getClass(sheet), "_skipPartialStateOnPan") : NULL;
    return ivar ? (_Bool *)((uint8_t *)(__bridge void *)sheet + ivar_getOffset(ivar)) : NULL;
}

#pragma mark - Controller

@interface MGSwipeCloseCommentsController : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *sheet;
@property (nonatomic, strong) UIPanGestureRecognizer *swappedOutPan;
// Set for a swipe that starts on an Expanded sheet with Close Fully on.
@property (nonatomic) BOOL closingFully;
@property (nonatomic) BOOL savedSkipPartial;
@end

@implementation MGSwipeCloseCommentsController

- (Ivar)verticalPanIvar {
    UIViewController *sheet = self.sheet;
    return sheet ? class_getInstanceVariable(object_getClass(sheet), "_verticalPanGesture") : NULL;
}

// Stand in as the sheet's own pan so startInteractiveTransition: keeps the
// dismissal interactive. The real pan is held here and put back afterwards.
- (void)swapInPan:(UIPanGestureRecognizer *)pan {
    Ivar ivar = [self verticalPanIvar];
    if (!ivar || self.swappedOutPan)
        return;
    UIPanGestureRecognizer *original = object_getIvar(self.sheet, ivar);
    if (!original || original == pan)
        return;
    self.swappedOutPan = original;
    object_setIvar(self.sheet, ivar, pan);
}

- (void)restoreOriginalPan {
    UIPanGestureRecognizer *original = self.swappedOutPan;
    if (!original)
        return;
    Ivar ivar = [self verticalPanIvar];
    if (ivar)
        object_setIvar(self.sheet, ivar, original);
    self.swappedOutPan = nil;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    IGDSDefaultPartialModalSheetViewController *sheet = (IGDSDefaultPartialModalSheetViewController *)self.sheet;
    if (!sheet) {
        [self restoreOriginalPan];
        MGCommentsSwipeSetActive(pan, NO);
        return;
    }

    UIGestureRecognizerState state = pan.state;
    if (state == UIGestureRecognizerStateBegan) {
        [self swapInPan:pan];
        [self beginClosingFullyIfNeeded];
    }

    [sheet _didPan:pan];

    if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        [self restoreOriginalPan];
        MGCommentsSwipeSetActive(pan, NO);
        [self finishClosingFullyAfterRelease:state == UIGestureRecognizerStateEnded];
    }
}

- (void)beginClosingFullyIfNeeded {
    UIViewController *sheet = self.sheet;
    self.closingFully = NO;
    if (![MGUtils getBoolPref:kMGSwipeCloseCommentsFullyKey] || MGCommentsSheetTargetState(sheet) != kMGCommentsSheetStateExpanded) {
        return;
    }
    self.closingFully = YES;
    _Bool *skipPartial = MGCommentsSheetSkipPartialFlag(sheet);
    if (skipPartial) {
        self.savedSkipPartial = *skipPartial;
        *skipPartial = true;
    }
}

// The sheet settles a release on the next turns of the run loop, so the
// outcome is read after it. If it still chose Partial (no skip flag on this
// build, or the flag ignored for this sheet), close it from there.
- (void)finishClosingFullyAfterRelease:(BOOL)released {
    if (!self.closingFully)
        return;
    self.closingFully = NO;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MGSwipeCloseCommentsController *strongSelf = weakSelf;
        UIViewController *sheet = strongSelf.sheet;
        if (!strongSelf || !sheet)
            return;
        _Bool *skipPartial = MGCommentsSheetSkipPartialFlag(sheet);
        if (skipPartial) {
            *skipPartial = strongSelf.savedSkipPartial;
        }
        if (released && MGCommentsSheetTargetState(sheet) == kMGCommentsSheetStatePartial && sheet.presentingViewController &&
            !sheet.isBeingDismissed) {
            MGLog(@"General", @"[MartyGram CommentsSwipe] Expanded release settled at Partial; closing");
            [sheet dismissViewControllerAnimated:YES completion:nil];
        }
    });
}

// Comment rows put their buttons (like, reply, view replies) across most of
// the row, the like column right at the edge a swipe starts from. A swipe may
// start over those: the pan only begins once the finger travels sideways, and
// beginning cancels the button's touch, so a tap still works and a swipe never
// also triggers the button. Controls outside comment rows (composer, header)
// and controls that track a horizontal drag or take text keep their touches.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *hostView = gestureRecognizer.view;
    for (UIView *view = touch.view; view; view = view.superview) {
        if (MGCommentsSwipeViewKeepsTouch(view)) {
            return NO;
        }
        if ([view isKindOfClass:[UIControl class]] && !MGCommentsSwipeViewIsInsideCommentCell(view, hostView)) {
            return NO;
        }
    }
    return YES;
}

// Comment cells have their own horizontal swipe actions, which claim a swipe
// that starts on a row before ours can begin. Those wait for the close swipe to
// fail instead. It fails straight away for a direction the preference excludes,
// so row actions still work there. Other scroll views (lists, emoji and GIF
// rows) keep priority so scrolling them never closes the sheet.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    UIView *hostView = gestureRecognizer.view;
    UIView *otherView = otherGestureRecognizer.view;
    if (![otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] || !otherView || otherView == hostView ||
        ![otherView isDescendantOfView:hostView]) {
        return NO;
    }
    if ([otherView isKindOfClass:[UIScrollView class]] && otherGestureRecognizer == ((UIScrollView *)otherView).panGestureRecognizer) {
        return MGCommentsSwipeViewIsInsideCommentCell(otherView, hostView);
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] || ![MGUtils getBoolPref:@"general_comments_swipe_close"]) {
        return NO;
    }

    IGDSDefaultPartialModalSheetViewController *sheet = (IGDSDefaultPartialModalSheetViewController *)self.sheet;
    if (!sheet || self.swappedOutPan) {
        return NO;
    }
    if (([sheet respondsToSelector:@selector(disablePanToClose)] && sheet.disablePanToClose) ||
        ([sheet respondsToSelector:@selector(disableVerticalPan)] && sheet.disableVerticalPan)) {
        return NO;
    }

    // IG's pan already enforces a horizontal activation; this only applies the
    // direction preference and fixes which way counts as "down" for this swipe.
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    CGFloat dx = MGCommentsSwipeRawTranslation(pan, pan.view).x;
    if (dx == 0.0) {
        struct objc_super sup = {pan, MGCommentsSwipeDirectionalPanClass()};
        dx = ((CGPoint(*)(struct objc_super *, SEL, UIView *))objc_msgSendSuper)(&sup, @selector(velocityInView:), pan.view).x;
    }
    if (dx == 0.0) {
        return NO;
    }

    MGSwipeCloseCommentsDirection allowed = MGSwipeCloseCommentsDirectionFromPref();
    BOOL leftward = dx < 0.0;
    BOOL directionAllowed = leftward ? (allowed & MGSwipeCloseCommentsDirectionLeft) != 0 : (allowed & MGSwipeCloseCommentsDirectionRight) != 0;
    if (!directionAllowed) {
        return NO;
    }

    objc_setAssociatedObject(pan, &kMGSwipeCloseCommentsSignKey, @(leftward ? -1.0 : 1.0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGCommentsSwipeSetConsumed(pan, 0.0);
    MGCommentsSwipeSetActive(pan, YES);
    return YES;
}

@end

#pragma mark - Install

static void MGInstallSwipeCloseCommentsGesture(UIViewController *controller) {
    if (![MGUtils getBoolPref:@"general_comments_swipe_close"]) {
        return;
    }
    if (![controller respondsToSelector:@selector(_didPan:)]) {
        MGWarnLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@: no _didPan:", MGCommentsSwipeDescribe(controller));
        return;
    }

    Ivar verticalPanIvar = class_getInstanceVariable(object_getClass(controller), "_verticalPanGesture");
    UIPanGestureRecognizer *verticalPan = verticalPanIvar ? object_getIvar(controller, verticalPanIvar) : nil;
    UIView *hostView = verticalPan.view;
    if (!hostView) {
        return; // not laid out yet; the delayed retry installs it
    }

    if ([objc_getAssociatedObject(hostView, &kMGSwipeCloseCommentsInstalledKey) boolValue]) {
        return;
    }

    // Controller classes are the strong signal; the view scan is only a fallback
    // when no controller names the surface, since a comments sheet's view tree
    // can hold share-looking controls (a share button, shared components).
    NSString *reason = nil;
    if (MGCommentsSwipeControllerTreeMatches(controller, MGCommentsSwipeStringLooksShareRelated, 0, &reason)) {
        MGLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@: share sheet (%@)", MGCommentsSwipeDescribe(controller), reason);
        return;
    }
    if (!MGCommentsSwipeControllerTreeMatches(controller, MGCommentsSwipeStringLooksCommentRelated, 0, &reason)) {
        NSUInteger visitedCount = 0;
        if (MGCommentsSwipeViewTreeMatches(hostView, MGCommentsSwipeStringLooksShareRelated, 0, &visitedCount, &reason)) {
            MGLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@: share sheet (%@)", MGCommentsSwipeDescribe(controller), reason);
            return;
        }
        visitedCount = 0;
        if (!MGCommentsSwipeViewTreeMatches(hostView, MGCommentsSwipeStringLooksCommentRelated, 0, &visitedCount, &reason)) {
            return;
        }
    }

    Class panClass = MGCommentsSwipePanClass();
    if (!panClass) {
        return;
    }

    MGSwipeCloseCommentsController *swipeController = [[MGSwipeCloseCommentsController alloc] init];
    swipeController.sheet = controller;

    UIPanGestureRecognizer *pan = [[panClass alloc] initWithTarget:swipeController action:@selector(handlePan:)];
    MGCommentsSwipeSetActivationDirections(pan, kMGDirectionalPanLeft | kMGDirectionalPanRight);
    pan.maximumNumberOfTouches = 1;
    pan.delegate = swipeController;
    [hostView addGestureRecognizer:pan];

    // Gesture targets and delegates are weak; the host view keeps the controller alive.
    objc_setAssociatedObject(hostView, &kMGSwipeCloseCommentsControllerKey, swipeController, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(hostView, &kMGSwipeCloseCommentsInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    MGLog(@"General", @"[MartyGram CommentsSwipe] Installed on %@ host=%@ reason=%@",
           MGCommentsSwipeDescribe(controller),
           MGCommentsSwipeDescribe(hostView),
           reason ?: @"unknown");
}

%group MGSwipeCloseCommentsHooks

%hook IGDSDefaultPartialModalSheetViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGInstallSwipeCloseCommentsGesture((UIViewController *)self);

    __weak UIViewController *weakController = (UIViewController *)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakController;
        if (controller) {
            MGInstallSwipeCloseCommentsGesture(controller);
        }
    });
}

%end

%end

extern "C" void MGInstallSwipeCloseCommentsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"general_comments_swipe_close"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGLog(@"General", @"[MartyGram CommentsSwipe] Installing hooks");
        %init(MGSwipeCloseCommentsHooks);
    });
}
