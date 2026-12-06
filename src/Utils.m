#import "MGStrings.h"
#import "Utils.h"
#import "App/MGCore.h"
#import "App/MGStabilityGuard.h"
#import "AssetUtils.h"
#import "Settings/MGPreferenceAvailability.h"
#import "Settings/MGPreferences.h"
#import "Shared/Account/MGAccountManager.h"
#import "Shared/Gallery/MGGalleryLockViewController.h"
#import "Shared/Gallery/MGGalleryPaths.h"
#import "Shared/MediaPreview/MGMediaCacheManager.h"
#import "Shared/Settings/MGSettingsLockManager.h"
#import "Shared/UI/MGIGAlertPresenter.h"
#import "Shared/Messages/MGDirectUserResolver.h"
#import "Shared/UI/MGMediaChrome.h"
#import "Networking/MGInstagramAPI.h"
#import "Shared/UI/MGNotificationCenter.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const kMGPrefPerAccountSettings = @"general_per_account_settings";
NSNotificationName const MGHideExploreGridPreferenceDidChangeNotification = @"MGHideExploreGridPreferenceDidChangeNotification";

// A full screen modal always slides up from the bottom, which reads as "new
// sheet" rather than "went deeper". This animates it in from the trailing edge
// exactly the way UINavigationController animates a push, so opening a profile
// from a list feels like the push it conceptually is.
//
// The numbers below are not tuned by eye -- they were read off a real IG push by
// logging the CAAnimations UIKit installs (~/dev/frida/nav-push-timing.js).
// UIKit uses a spring, not a timing curve, which is why an eased version always
// felt slower and softer no matter how the duration was adjusted.
// Implemented in OpenPostNativePush.x: keeps the router from resetting the Home
// feed (scroll to top, injected-post reset, refresh) behind a route MartyGram opens.
FOUNDATION_EXPORT void MGOpenPostArmRouterHomeGuard(void);

static const NSTimeInterval kMGProfilePushDuration = 0.3508;
static const CGFloat kMGProfilePushMass = 2.21;
static const CGFloat kMGProfilePushStiffness = 1532.0;
static const CGFloat kMGProfilePushDamping = 500.0;
// Measured but deliberately unused: UIKit slides the outgoing view a fixed 50pt
// (identical at 375pt and 402pt screen widths) and fades a dim over it. We do
// neither, because the surface underneath a presentation is not ours to move --
// see the note in interruptibleAnimatorForTransition:. Kept as a record in case
// the snapshot-based version is ever built.
//   parallax distance: 50.0pt      dim alpha: ~0.12
// The back swipe is NOT edge limited, because IG's is not either. IG installs
// IGTransitionAnimationPanInteractiveDriver on the view controller's own view --
// two IGDirectionalPanGestureRecognizers (permissableActivationDirections 1 and
// 2, left and right) covering the whole screen, no UIScreenEdgePan anywhere. A
// drag activates once it has moved this far, and then only if it is horizontal:
//
//   if (max(|dx|, |dy|) < 10) return;                 // not yet a gesture
//   horizontal = maxDegrees > 0 ? |dx| * tan(maxDegrees) > |dy|
//                               : |dx| > |dy|;        // plain axis dominance
//
// (from -[IGDirectionalPanGestureRecognizer touchesMoved:withEvent:], 440.0.0).
// The degrees variant is opt-in per screen via the navExtras key
// kPushNavigationPanMaxHorizontalDegreesProvider; the default path is the plain
// dominance test, which is what we do. A UIPanGestureRecognizer already waits
// for ~10pt on its own, so only the dominance test has to be reimplemented.
static const CGFloat kMGProfilePanActivationDistance = 10.0;

// Releasing an interactive drag does NOT reuse the push spring. UIKit settles
// with a critically damped one (damping == 2*sqrt(stiffness*mass)) that carries
// the fling velocity, which is why a released swipe feels snappier than a
// tapped back button. Measured off a real interactive pop.
static const CGFloat kMGProfileReleaseMass = 1.0;
static const CGFloat kMGProfileReleaseStiffness = 1082.7113;
static const CGFloat kMGProfileReleaseDamping = 65.8092;

// An empty stack slot below the profile, so the profile can be a real push onto
// a real IGNavigationController rather than a modal root pretending to be one.
//
// It draws nothing at all. The whole host stack is presented over the live
// screen, so what shows through this controller IS the screen you came from,
// still running. An earlier version put a window snapshot here to give IG's
// animator something to parallax; that bought the depth cue at the price of a
// frozen image sitting where a live screen should be, which was the worse trade.
// The surface behind a presentation is not ours to move, so with nothing to
// parallax the push simply slides the profile in over a stationary backdrop.
@interface MGProfilePushHostViewController : UIViewController
@property (nonatomic, assign) BOOL didPush;
/// Runs once the host has torn itself down, i.e. the pushed screen was popped and
/// the screen underneath is live again. The presenter never receives appearance
/// callbacks of its own here, because the host is presented over it rather than in
/// place of it, so this is the only signal that the trip is over.
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@end

@implementation MGProfilePushHostViewController

// IG asks the top view controller this; a bar over a see-through controller
// would be a second bar floating above the real screen's own.
- (BOOL)prefersNavigationBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.view.opaque = NO;
}

// Reached only by popping the profile off, since nothing else can make this the
// top view controller. Leaving without animation is invisible: the live screen
// underneath has been there the whole time.
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.didPush && self.navigationController.viewControllers.count == 1) {
        void (^onDismiss)(void) = self.onDismiss;
        self.onDismiss = nil;
        [self.presentingViewController dismissViewControllerAnimated:NO
                                                          completion:^{
                                                              if (onDismiss)
                                                                  onDismiss();
                                                          }];
    }
}

@end

// IGViewController overrides the modalPresentationStyle GETTER to consult its own
// adaptive presentation context, so assigning a style to an IGNavigationController
// is not reliably honoured. Presenting over the live screen instead of replacing
// it is the entire point here, so the style is pinned in a subclass rather than
// merely requested. Built at runtime because the superclass only exists inside
// the host app.
static Class MGProfilePushNavigationClass(void) {
    static Class navClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class base = objc_getClass("IGNavigationController");
        if (!base)
            return;
        navClass = objc_allocateClassPair(base, "MGProfilePushNavigationController", 0);
        if (!navClass) {
            // Already registered by an earlier load; reuse it.
            navClass = objc_getClass("MGProfilePushNavigationController");
            return;
        }
        IMP style = imp_implementationWithBlock(^NSInteger(id _self) {
            return UIModalPresentationOverFullScreen;
        });
        class_addMethod(navClass, @selector(modalPresentationStyle), style, "q@:");
        objc_registerClassPair(navClass);
    });
    return navClass;
}

@interface MGProfileSlideTransition : NSObject <UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning, UIViewControllerInteractiveTransitioning, UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL presenting;
@property (nonatomic, weak) UINavigationController *host;
@property (nonatomic, assign) BOOL interactive;
@property (nonatomic, strong) id<UIViewControllerContextTransitioning> interactiveContext;
@property (nonatomic, strong) UIViewPropertyAnimator *runningAnimator;
@end

@implementation MGProfileSlideTransition

- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)presented presentingController:(UIViewController *)presenting sourceController:(UIViewController *)source {
    self.presenting = YES;
    return self;
}

- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)dismissed {
    self.presenting = NO;
    return self;
}

// Non-nil only while a finger is down, which is what makes the dismissal track
// the drag instead of playing back after the lift. We drive the interaction
// ourselves rather than using UIPercentDrivenInteractiveTransition, because that
// class finishes on a timing curve and gives no way to settle on the measured
// release spring.
- (id<UIViewControllerInteractiveTransitioning>)interactionControllerForDismissal:(id<UIViewControllerAnimatedTransitioning>)animator {
    return self.interactive ? self : nil;
}

- (void)startInteractiveTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    self.interactiveContext = transitionContext;
    UIViewPropertyAnimator *animator = (UIViewPropertyAnimator *)[self interruptibleAnimatorForTransition:transitionContext];
    // Paused, the animator becomes a scrubbable timeline for the drag.
    [animator pauseAnimation];
    [transitionContext updateInteractiveTransition:0];
}

// UIKit normalises the fling as "remaining distance per second", so a flick that
// would cover the rest of the travel in one second arrives as 1.0.
- (UISpringTimingParameters *)mg_releaseSpringForVelocity:(CGFloat)velocity remainingDistance:(CGFloat)distance {
    CGFloat normalised = distance > 1.0 ? fabs(velocity) / distance : 0.0;
    return [[UISpringTimingParameters alloc] initWithMass:kMGProfileReleaseMass
                                                stiffness:kMGProfileReleaseStiffness
                                                  damping:kMGProfileReleaseDamping
                                          initialVelocity:CGVectorMake(normalised, 0)];
}

// ---------------------------------------------------------------- edge drag

- (void)attachTo:(UINavigationController *)nav {
    if (!nav)
        return;
    self.host = nav;
    // A plain pan rather than UIScreenEdgePanGestureRecognizer, and deliberately
    // not limited to the leading edge -- see kMGProfilePanActivationDistance.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mg_handleBackPan:)];
    pan.maximumNumberOfTouches = 1;
    pan.delegate = self;
    [nav.view addGestureRecognizer:pan];
}

- (void)mg_handleBackPan:(UIPanGestureRecognizer *)gesture {
    UINavigationController *nav = self.host;
    if (!nav)
        return;
    CGFloat width = MAX(nav.view.bounds.size.width, 1.0);
    CGFloat progress = MIN(MAX([gesture translationInView:nav.view].x / width, 0.0), 1.0);

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            // Kick off a real dismissal; startInteractiveTransition: then pauses
            // the animator so the drag can scrub it.
            self.interactive = YES;
            [nav dismissViewControllerAnimated:YES completion:nil];
            break;
        case UIGestureRecognizerStateChanged:
            self.runningAnimator.fractionComplete = progress;
            [self.interactiveContext updateInteractiveTransition:progress];
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            CGFloat velocity = [gesture velocityInView:nav.view].x;
            BOOL commit = (gesture.state == UIGestureRecognizerStateEnded) && (progress > 0.33 || velocity > 800.0);
            UIViewPropertyAnimator *animator = self.runningAnimator;
            id<UIViewControllerContextTransitioning> context = self.interactiveContext;

            // Distance still to travel, so the fling can be normalised the way
            // UIKit does it. Committing runs to the end; cancelling reverses.
            CGFloat remaining = (commit ? (1.0 - progress) : progress) * width;
            UISpringTimingParameters *spring = [self mg_releaseSpringForVelocity:velocity remainingDistance:remaining];

            if (commit)
                [context finishInteractiveTransition];
            else
                [context cancelInteractiveTransition];

            animator.reversed = !commit;
            // durationFactor 0 lets the spring's own settling time decide.
            [animator continueAnimationWithTimingParameters:spring durationFactor:0];

            self.interactive = NO;
            self.interactiveContext = nil;
            break;
        }
        default:
            break;
    }
}

// A horizontal pager under the finger gets to page first, and only hands the
// drag over once it has nothing left to scroll. That is what makes a right swipe
// on the profile's posts/reels/reposts pager change tab on tabs 2 and 3 but go
// back on tab 1, without special casing either.
static BOOL MGPagerWantsRightwardDrag(UIView *root, CGPoint point) {
    UIView *hit = [root hitTest:point withEvent:nil];
    while (hit && hit != root) {
        if ([hit isKindOfClass:[UIScrollView class]]) {
            UIScrollView *scroll = (UIScrollView *)hit;
            BOOL scrollsHorizontally = scroll.contentSize.width > CGRectGetWidth(scroll.bounds) + 1.0;
            // Rightward means moving towards the content's leading edge, so it is
            // only the pager's drag while it still has content to the left.
            CGFloat leading = -scroll.adjustedContentInset.left;
            if (scrollsHorizontally && scroll.contentOffset.x > leading + 1.0)
                return YES;
        }
        hit = hit.superview;
    }
    return NO;
}

// Only drive the dismiss at the root; once IG has pushed something of its own
// the standard interactive pop owns the gesture. Beyond that this is IG's own
// test: anywhere on screen, activate on a drag that is more horizontal than
// vertical and heading right, leaving vertical scrolling alone.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (self.host.viewControllers.count > 1)
        return NO;

    UIView *view = self.host.view;
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]])
        return YES;

    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    CGPoint translation = [pan translationInView:view];
    if (MAX(fabs(translation.x), fabs(translation.y)) < kMGProfilePanActivationDistance)
        return NO;
    if (translation.x <= 0 || fabs(translation.x) <= fabs(translation.y))
        return NO;

    return !MGPagerWantsRightwardDrag(view, [pan locationInView:view]);
}

// Having already yielded to a pager that can still scroll, never fail for one
// that cannot -- otherwise a swipe anywhere over the grid would be swallowed
// instead of going back.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)other {
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return NO;
}

- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)transitionContext {
    return kMGProfilePushDuration;
}

// Only runs for a non-interactive transition: a present, or a dismissal from the
// back button. The measured push spring is the right one here -- the snappier
// release spring is applied in the gesture handler instead.
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    [[self interruptibleAnimatorForTransition:transitionContext] startAnimation];
}

// UIViewPropertyAnimator with UISpringTimingParameters takes UIKit's own
// mass/stiffness/damping, so this reproduces the push curve rather than
// approximating it. Returning an interruptible animator also lets the percent
// driven interaction scrub it; scrubsLinearly (on by default) keeps the drag
// linear while still springing on release.
- (id<UIViewImplicitlyAnimating>)interruptibleAnimatorForTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    if (self.runningAnimator)
        return self.runningAnimator;

    UIView *container = transitionContext.containerView;
    // Views UIKit hands us are ours to move, resize and reparent. Under
    // UIModalPresentationFullScreen it often vends nil for the outgoing side, in
    // which case we fall back to the view controller's view purely to animate it
    // -- never to reframe or reparent it. Doing that to a host we do not own
    // resized the story mentions sheet to full screen and detached it from its
    // own presentation container, leaving an empty dimmed backdrop behind.
    UIView *vendedTo = [transitionContext viewForKey:UITransitionContextToViewKey];
    UIView *vendedFrom = [transitionContext viewForKey:UITransitionContextFromViewKey];
    UIView *toView = vendedTo ?: [transitionContext viewControllerForKey:UITransitionContextToViewControllerKey].view;
    UIView *fromView = vendedFrom ?: [transitionContext viewControllerForKey:UITransitionContextFromViewControllerKey].view;

    CGFloat width = container.bounds.size.width;

    // No parallax, no dim on the surface underneath. UIKit gets to move the
    // outgoing view during a push because both views belong to the same stack
    // and it owns them. Here the surface underneath is a host we do not own --
    // a sheet with its own presentation controller, or a presenting view that
    // UIKit yanks out of the window once the transition completes -- so
    // transforming it fights UIKit's bookkeeping instead of reading as depth.
    // Faking it convincingly would mean animating a snapshot inside the
    // container rather than the live view; until then the incoming slide, which
    // is measured and correct, carries the transition on its own.

    UIView *incoming = self.presenting ? toView : fromView;
    UIView *outgoing = self.presenting ? fromView : toView;
    // YES only when the surface being revealed is one UIKit gave us to place.
    BOOL outgoingIsOurs = self.presenting ? (vendedFrom != nil) : (vendedTo != nil);
    if (!incoming) {
        [transitionContext completeTransition:YES];
        return nil;
    }

    if (self.presenting) {
        toView.frame = container.bounds;
        [container addSubview:toView];
        toView.transform = CGAffineTransformMakeTranslation(width, 0);
    } else if (outgoing && outgoingIsOurs) {
        // Placing a view UIKit vended is required; it has none of the hazards of
        // transforming a host we do not own.
        outgoing.frame = container.bounds;
        [container insertSubview:outgoing belowSubview:incoming];
    }

    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:kMGProfilePushMass
                                                                            stiffness:kMGProfilePushStiffness
                                                                              damping:kMGProfilePushDamping
                                                                      initialVelocity:CGVectorMake(0, 0)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:kMGProfilePushDuration
                                                                       timingParameters:spring];

    // Only the incoming view is animated; the host underneath is left untouched.
    BOOL presenting = self.presenting;
    [animator addAnimations:^{
        incoming.transform = presenting ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(width, 0);
    }];

    __weak typeof(self) weakSelf = self;
    [animator addCompletion:^(UIViewAnimatingPosition finalPosition) {
        // A cancelled interactive dismissal leaves the view mid-slide.
        incoming.transform = CGAffineTransformIdentity;
        [transitionContext completeTransition:!transitionContext.transitionWasCancelled];
        weakSelf.runningAnimator = nil;
    }];

    self.runningAnimator = animator;
    return animator;
}

- (void)animationEnded:(BOOL)transitionCompleted {
    self.runningAnimator = nil;
}

@end

Class MGReelsVerticalUFIClass(void) {
    // IG 436+ : Swift-mangled name (module + class both "IGSundialViewerVerticalUFI").
    Class cls = objc_getClass("_TtC26IGSundialViewerVerticalUFI26IGSundialViewerVerticalUFI");
    // IG <=435 : class exposed to ObjC under its plain name.
    if (!cls)
        cls = objc_getClass("IGSundialViewerVerticalUFI");
    // Defensive: demangled "Module.Class" form some runtimes report.
    if (!cls)
        cls = objc_getClass("IGSundialViewerVerticalUFI.IGSundialViewerVerticalUFI");
    return cls;
}

Class MGStoryFullscreenSectionControllerClass(void) {
    return MGResolveIGClass(@"IGStoryFullscreenSectionController.IGStoryFullscreenSectionController",
                             @"IGStoryFullscreenSectionController");
}

Class MGStoryViewerItemSeenReporterClass(void) {
    return MGResolveIGClass(@"IGStoryViewerItemSeenReporter.IGStoryViewerItemSeenReporter",
                             @"IGStoryViewerItemSeenReporter");
}

Class MGResolveIGClass(NSString *qualified, NSString *legacy) {
    Class c = Nil;
    if (qualified.length) {
        // NSClassFromString demangles a Swift "Module.Class" spelling (IG 436+).
        c = NSClassFromString(qualified);
        if (!c) {
            // Fall back to building the mangled _TtC<len><Module><len><Class> symbol.
            NSArray<NSString *> *p = [qualified componentsSeparatedByString:@"."];
            if (p.count == 2) {
                NSString *m = p[0], *n = p[1];
                NSString *mangled = [NSString stringWithFormat:@"_TtC%lu%@%lu%@",
                                                               (unsigned long)m.length, m, (unsigned long)n.length, n];
                c = objc_getClass(mangled.UTF8String);
            }
        }
    }
    // IG <=435 : plain ObjC name.
    if (!c && legacy.length)
        c = NSClassFromString(legacy);
    return c;
}

Class MGDirectSwiftInboxClass(void) {
    return MGResolveIGClass(@"IGDirectInboxViewController.IGDirectInboxViewController", nil)
               ?: MGResolveIGClass(@"IGDirectInboxSwiftViewController.IGDirectInboxSwiftViewController", nil);
}

Class MGDirectObjCInboxClass(void) {
    Class objcInbox = objc_getClass("IGDirectInboxViewController");
    return objcInbox == MGDirectSwiftInboxClass() ? Nil : objcInbox;
}

static NSString *MGTrimmedLogBody(NSString *body) {
    return [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *MGNormalizedLogBody(NSString *category, NSString *body, NSString **outCategory) {
    NSString *resolvedCategory = category.length ? category : @"General";
    NSString *resolvedBody = body ?: @"";
    NSArray<NSDictionary<NSString *, NSString *> *> *legacyPrefixes = @[
        @{@"prefix" : @"[MartyGram][startup]", @"category" : @"Startup"},
        @{@"prefix" : @"[MartyGram Gallery]", @"category" : @"Gallery"},
        @{@"prefix" : @"[MartyGram BulkDownload]", @"category" : @"BulkDownload"},
        @{@"prefix" : @"[MartyGram]", @"category" : resolvedCategory},
    ];

    for (NSDictionary<NSString *, NSString *> *entry in legacyPrefixes) {
        NSString *prefix = entry[@"prefix"];
        if ([resolvedBody hasPrefix:prefix]) {
            resolvedCategory = entry[@"category"] ?: resolvedCategory;
            resolvedBody = MGTrimmedLogBody([resolvedBody substringFromIndex:prefix.length]);
            break;
        }
    }

    if (outCategory) {
        *outCategory = resolvedCategory;
    }
    return resolvedBody;
}

void MGLogMessage(NSString *category, os_log_type_t type, NSString *format, ...) {
    NSString *body = @"";
    if (format.length > 0) {
        va_list args;
        va_start(args, format);
        body = [[NSString alloc] initWithFormat:format arguments:args];
        va_end(args);
    }

    NSString *resolvedCategory = nil;
    NSString *resolvedBody = MGNormalizedLogBody(category, body ?: @"", &resolvedCategory);
    NSString *line = [NSString stringWithFormat:@"[MartyGram %@]: %@", resolvedCategory ?: @"General", resolvedBody ?: @""];
    os_log_with_type(OS_LOG_DEFAULT, type, "%{public}s", line.UTF8String);
}

static NSNumber *MGNumericValueForSelector(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    const char *returnType = signature.methodReturnType;
    if (!returnType || !returnType[0])
        return nil;

    switch (returnType[0]) {
    case '@': {
        id value = ((id (*)(id, SEL))objc_msgSend)(target, selector);
        if ([value respondsToSelector:@selector(doubleValue)]) {
            return @([value doubleValue]);
        }
        if ([value respondsToSelector:@selector(integerValue)]) {
            return @(((NSInteger (*)(id, SEL))objc_msgSend)(value, @selector(integerValue)));
        }
        return nil;
    }
    case 'd':
        return @(((double (*)(id, SEL))objc_msgSend)(target, selector));
    case 'f':
        return @((double)((float (*)(id, SEL))objc_msgSend)(target, selector));
    case 'q':
        return @((double)((long long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'Q':
        return @((double)((unsigned long long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'i':
        return @((double)((int (*)(id, SEL))objc_msgSend)(target, selector));
    case 'I':
        return @((double)((unsigned int (*)(id, SEL))objc_msgSend)(target, selector));
    case 'l':
        return @((double)((long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'L':
        return @((double)((unsigned long (*)(id, SEL))objc_msgSend)(target, selector));
    case 's':
        return @((double)((short (*)(id, SEL))objc_msgSend)(target, selector));
    case 'S':
        return @((double)((unsigned short (*)(id, SEL))objc_msgSend)(target, selector));
    case 'c':
        return @((double)((char (*)(id, SEL))objc_msgSend)(target, selector));
    case 'C':
        return @((double)((unsigned char (*)(id, SEL))objc_msgSend)(target, selector));
    case 'B':
        return @((double)((BOOL (*)(id, SEL))objc_msgSend)(target, selector));
    default:
        return nil;
    }
}

static id MGObjectForSelector(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

// Declared here rather than by importing ActionButtonLookupUtils.h, whose other helpers
// share names with this file's private statics.
BOOL MGKVCKeyIsResolvable(id target, NSString *key);

static id MGKVCObject(id target, NSString *key) {
    if (!MGKVCKeyIsResolvable(target, key))
        return nil;

    @try {
        return [target valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSURL *MGURLFromStringOrURL(id value) {
    if (!value)
        return nil;

    if ([value isKindOfClass:[NSURL class]]) {
        return value;
    }

    if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
        return [NSURL URLWithString:(NSString *)value];
    }

    return nil;
}

static double MGDoubleValue(id value) {
    if (!value)
        return 0.0;

    if ([value respondsToSelector:@selector(doubleValue)]) {
        return [value doubleValue];
    }

    return 0.0;
}

static NSInteger MGIntegerValue(id value) {
    if (!value)
        return 0;

    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }

    return 0;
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
        NSMutableArray *items = [NSMutableArray array];
        for (id item in collection) {
            [items addObject:item];
        }
        return items;
    }

    return nil;
}

static NSString *const kMGCacheAutoClearModeKey = @"general_cache_auto_clear";
static NSString *const kMGCacheLastClearedAtKey = @"general_cache_last_cleared_at";

static UIColor *MGDynamicInstagramColor(CGFloat lightRed,
                                         CGFloat lightGreen,
                                         CGFloat lightBlue,
                                         CGFloat darkRed,
                                         CGFloat darkGreen,
                                         CGFloat darkBlue) {
    return [UIColor colorWithDynamicProvider:^UIColor *_Nonnull(UITraitCollection *_Nonnull traitCollection) {
        BOOL dark = traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        CGFloat red = dark ? darkRed : lightRed;
        CGFloat green = dark ? darkGreen : lightGreen;
        CGFloat blue = dark ? darkBlue : lightBlue;
        return [UIColor colorWithRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1.0];
    }];
}

static UIColor *MGInstagramColorFromClassSelector(NSString *className, SEL selector) {
    Class colorClass = NSClassFromString(className);
    if (!colorClass || ![colorClass respondsToSelector:selector])
        return nil;

    id color = ((id (*)(id, SEL))objc_msgSend)(colorClass, selector);
    return [color isKindOfClass:[UIColor class]] ? color : nil;
}

// Instagram 410 still uses the classic blue, one Display P3 value for both
// appearances. Later builds moved to the indigo accent with a dark variant.
static BOOL MGInstagramUsesClassicBlue(void) {
    static BOOL classic;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        NSInteger major = [version integerValue];
        classic = major > 0 && major <= 410;
    });
    return classic;
}

static UIColor *MGInstagramPrimaryAccentColor(void) {
    if (MGInstagramUsesClassicBlue())
        return [UIColor colorWithDisplayP3Red:0.0 green:149.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];

    return [UIColor colorWithDynamicProvider:^UIColor *_Nonnull(UITraitCollection *_Nonnull traitCollection) {
        if (traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithRed:0.408 green:0.557 blue:1.032 alpha:1.0];
        } else {
            return [UIColor colorWithRed:0.270 green:0.367 blue:1.013 alpha:1.0];
        }
    }];
}

static UIColor *MGInstagramDestructiveColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *_Nonnull(UITraitCollection *_Nonnull traitCollection) {
        if (traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithRed:0.957 green:0.357 blue:0.420 alpha:1.0];
        } else {
            return [UIColor colorWithRed:0.867 green:0.082 blue:0.208 alpha:1.0];
        }
    }];
}

static NSArray *MGImageVersionsFromPhoto(IGPhoto *photo) {
    if (!photo)
        return nil;

    NSArray *versions = MGArrayFromCollection(MGObjectForSelector(photo, @"imageVersions"));
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection([MGUtils getIvarForObj:photo name:"_originalImageVersions"]);
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection(MGObjectForSelector(photo, @"imageVersionDictionaries"));
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection([MGUtils getIvarForObj:photo name:"_imageVersions"]);
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection([MGUtils getIvarForObj:photo name:"_imageVersionDictionaries"]);
    return versions.count > 0 ? versions : nil;
}

static NSArray *MGVideoVersionsFromVideo(IGVideo *video) {
    if (!video)
        return nil;

    NSArray *versions = MGArrayFromCollection(MGObjectForSelector(video, @"videoVersions"));
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection(MGObjectForSelector(video, @"videoVersionDictionaries"));
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection([MGUtils getIvarForObj:video name:"_videoVersions"]);
    if (versions.count > 0)
        return versions;

    versions = MGArrayFromCollection([MGUtils getIvarForObj:video name:"_videoVersionDictionaries"]);
    return versions.count > 0 ? versions : nil;
}

static NSArray<NSDictionary *> *MGSortedMediaVariantsFromVersions(NSArray *versions) {
    if (![versions isKindOfClass:[NSArray class]] || versions.count == 0) {
        return @[];
    }

    NSMutableArray<NSDictionary *> *variants = [NSMutableArray array];
    NSMutableSet<NSString *> *seenURLs = [NSMutableSet set];

    for (id version in versions) {
        id rawURL = nil;
        id widthValue = nil;
        id heightValue = nil;
        id bandwidthValue = nil;

        if ([version isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)version;
            rawURL = dict[@"url"] ?: dict[@"urlString"];
            widthValue = dict[@"width"];
            heightValue = dict[@"height"];
            bandwidthValue = dict[@"bandwidth"];
        } else {
            rawURL = MGObjectForSelector(version, @"url");
            if (!rawURL) {
                rawURL = MGObjectForSelector(version, @"urlString");
            }
            widthValue = MGNumericValueForSelector(version, @"width");
            heightValue = MGNumericValueForSelector(version, @"height");
            bandwidthValue = MGNumericValueForSelector(version, @"bandwidth");
        }

        NSURL *url = MGURLFromStringOrURL(rawURL);
        if (!url)
            continue;

        NSString *absolute = url.absoluteString;
        if (absolute.length == 0 || [seenURLs containsObject:absolute]) {
            continue;
        }
        [seenURLs addObject:absolute];

        [variants addObject:@{
            @"url" : url,
            @"width" : @(MGDoubleValue(widthValue)),
            @"height" : @(MGDoubleValue(heightValue)),
            @"bandwidth" : @(MGIntegerValue(bandwidthValue))
        }];
    }

    [variants sortUsingComparator:^NSComparisonResult(NSDictionary *lhs, NSDictionary *rhs) {
        double lhsArea = [lhs[@"width"] doubleValue] * [lhs[@"height"] doubleValue];
        double rhsArea = [rhs[@"width"] doubleValue] * [rhs[@"height"] doubleValue];

        if (lhsArea > rhsArea)
            return NSOrderedAscending;
        if (lhsArea < rhsArea)
            return NSOrderedDescending;

        NSInteger lhsBandwidth = [lhs[@"bandwidth"] integerValue];
        NSInteger rhsBandwidth = [rhs[@"bandwidth"] integerValue];
        if (lhsBandwidth > rhsBandwidth)
            return NSOrderedAscending;
        if (lhsBandwidth < rhsBandwidth)
            return NSOrderedDescending;

        return NSOrderedSame;
    }];

    return variants;
}

static NSURL *MGHighestQualityURLFromVersions(NSArray *versions) {
    NSArray<NSDictionary *> *variants = MGSortedMediaVariantsFromVersions(versions);
    if (variants.count == 0)
        return nil;

    id value = variants.firstObject[@"url"];
    return [value isKindOfClass:[NSURL class]] ? value : nil;
}

static NSURL *MGURLFromVideoURLCollection(id collection) {
    if (!collection)
        return nil;

    NSArray *items = MGArrayFromCollection(collection);

    if (!items) {
        return MGURLFromStringOrURL(collection);
    }

    for (id item in items) {
        NSURL *url = nil;

        if ([item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)item;
            url = MGURLFromStringOrURL(dict[@"url"] ?: dict[@"urlString"]);
        } else {
            url = MGURLFromStringOrURL(item);
        }

        if (url)
            return url;
    }

    return nil;
}

static NSURL *MGProfilePictureURLFromInfo(id info) {
    if (!info)
        return nil;

    NSURL *url = MGURLFromStringOrURL(MGObjectForSelector(info, @"url"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(info, @"urlString"));
    if (url)
        return url;

    if ([info isKindOfClass:[NSDictionary class]]) {
        NSDictionary *infoDictionary = (NSDictionary *)info;
        url = MGURLFromStringOrURL(infoDictionary[@"url"] ?: infoDictionary[@"urlString"]);
        if (url)
            return url;
    }

    return nil;
}

static NSURL *MGHDProfilePicURL(id user) {
    if (!user)
        return nil;

    NSURL *url = MGProfilePictureURLFromInfo(MGObjectForSelector(user, @"hdProfilePicUrlInfo"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"HDProfilePicURL"));
    if (url)
        return url;

    url = MGProfilePictureURLFromInfo(MGObjectForSelector(user, @"_private_hdProfilePicUrlInfo"));
    if (url)
        return url;

    url = MGProfilePictureURLFromInfo(MGObjectForSelector(user, @"HDProfilePicURLInfo"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"profile_pic_url_hd"));
    if (url)
        return url;

    return MGURLFromStringOrURL(MGKVCObject(user, @"profile_pic_url_hd"));
}

static NSURL *MGThumbProfilePicURL(id user) {
    if (!user)
        return nil;

    NSURL *url = MGURLFromStringOrURL(MGObjectForSelector(user, @"derivedProfilePicURL"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"profilePicURLString"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"profilePicURL"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"_private_profilePicURLString"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"_private_profilePicUrl"));
    if (url)
        return url;

    url = MGURLFromStringOrURL(MGObjectForSelector(user, @"profile_pic_url"));
    if (url)
        return url;

    return MGURLFromStringOrURL(MGKVCObject(user, @"profile_pic_url"));
}

static BOOL MGInstagramHostMatchesCanonical(NSString *host) {
    if (host.length == 0)
        return NO;
    NSString *lower = host.lowercaseString;
    return [lower isEqualToString:@"instagram.com"] || [lower isEqualToString:@"www.instagram.com"] || [lower isEqualToString:@"instagr.am"] || [lower hasSuffix:@".instagram.com"];
}

static BOOL MGInstagramPathUsesSharePrefix(NSArray<NSString *> *segments) {
    if (segments.count < 2)
        return NO;
    NSString *candidate = segments[1].lowercaseString;
    return [candidate isEqualToString:@"p"] || [candidate isEqualToString:@"reel"] || [candidate isEqualToString:@"reels"] || [candidate isEqualToString:@"tv"];
}

static NSArray<NSString *> *MGSanitizedInstagramPathSegments(NSArray<NSString *> *segments) {
    if (segments.count >= 3 && MGInstagramPathUsesSharePrefix(segments)) {
        return [segments subarrayWithRange:NSMakeRange(1, segments.count - 1)];
    }
    return segments;
}

// Share links for posts, reels, stories and profiles carry everything they need
// in the path. Instagram mints their tracking parameter names server-side and
// keeps adding new ones, so a blocklist is always one share behind.
static BOOL MGInstagramPathIsShareContent(NSArray<NSString *> *segments) {
    if (segments.count == 0)
        return NO;
    if (segments.count == 1)
        return YES; // profile
    static NSSet<NSString *> *contentPrefixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        contentPrefixes = [NSSet setWithArray:@[ @"p", @"reel", @"reels", @"tv", @"stories", @"s", @"share" ]];
    });
    return [contentPrefixes containsObject:segments[0].lowercaseString] || MGInstagramPathUsesSharePrefix(segments);
}

static NSArray<NSURLQueryItem *> *MGSanitizedInstagramQueryItems(NSArray<NSURLQueryItem *> *items, BOOL shareContent) {
    if (items.count == 0)
        return nil;

    static NSSet<NSString *> *allowedKeys;
    static NSSet<NSString *> *blockedKeys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowedKeys = [NSSet setWithArray:@[ @"img_index", @"story_media_id", @"comment_id", @"hl" ]];
        blockedKeys = [NSSet setWithArray:@[
            @"igsh", @"igshid", @"igsi", @"ig_rid", @"ig_mid",
            @"utm_source", @"utm_medium", @"utm_campaign", @"utm_term", @"utm_content",
            @"fbclid", @"stkn",
            @"rpxt", @"psln", @"srtk", @"vrfl", @"exln", @"xtok"
        ]];
    });

    NSMutableArray<NSURLQueryItem *> *kept = [NSMutableArray array];
    for (NSURLQueryItem *item in items) {
        NSString *name = item.name.lowercaseString;
        // Other Instagram pages (sign-in, help, redirects) keep unknown
        // parameters, since those are usually what makes the link work.
        BOOL keep = shareContent ? [allowedKeys containsObject:name] : ![blockedKeys containsObject:name];
        if (keep) {
            [kept addObject:item];
        }
    }
    return kept.count > 0 ? kept : nil;
}

@interface MGSettingsNavigationController : MGChromeNavigationController
@end

@implementation MGSettingsNavigationController

- (void)viewDidLoad {
    [super viewDidLoad];
    // Measure the cache in the background as soon as Settings opens, so the size
    // is ready by the time the General page's Clear Cache row is on screen.
    [MGUtils cachedFormattedCacheSize];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.presentingViewController == nil) {
        [[MGSettingsLockManager sharedManager] lockSettings];
    }
}

@end

static void MGPresentSettingsAfterUnlock(UIViewController *presenter, dispatch_block_t presentation) {
    MGSettingsLockManager *manager = [MGSettingsLockManager sharedManager];
    if (manager.isLockEnabled && !manager.isUnlocked) {
        [MGGalleryLockViewController presentUnlockForManager:manager
                                           fromViewController:presenter
                                                   completion:^(BOOL success) {
                                                       if (success && presentation)
                                                           presentation();
                                                   }];
        return;
    }
    if (presentation)
        presentation();
}

@implementation MGUtils

// Master kill switch overlay: when "Disable All Settings" is on, runtime
// reads of feature prefs return the registered default instead of the user's
// stored value. The toggles themselves still display the saved state because
// the settings UI reads NSUserDefaults directly (boolForKey:), not these
// accessors.
//
// A handful of keys must bypass the overlay so the kill switch and the
// settings shortcut keep working. They're enumerated here.
static NSSet<NSString *> *MGMasterDisableBypassKeys(void) {
    static NSSet<NSString *> *keys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSSet setWithArray:@[
            @"tools_disable_all",
            // Tab holds: a hold set to Settings must keep working while
            // everything else is off. The hook honors only that one then.
            @"interface_tab_hold_feed",
            @"interface_tab_hold_clips",
            @"interface_tab_hold_direct",
            @"interface_tab_hold_create",
            @"interface_tab_hold_search",
            @"interface_tab_hold_profile",
            @"interface_tab_hold_saved",
            @"tools_open_settings_on_launch",
            @"app_first_run",
        ]];
    });
    return keys;
}

static BOOL MGMasterDisableActive(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"tools_disable_all"];
}

#pragma mark - Per-account preference namespacing

// Read directly (never through the namespacing accessors) to avoid recursion;
// the toggle itself is global.
static BOOL MGPrefPerAccountEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kMGPrefPerAccountSettings];
}

// Keys that must never be per-account: physically single (app icon), device/app
// wide (master kill switch, safe mode), appearance/Liquid Glass, download
// encoding params, and all gallery view/lock/folder prefs.
static BOOL MGPrefIsGlobalKey(NSString *key) {
    static NSSet<NSString *> *globalExact;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        globalExact = [NSSet setWithArray:@[
            kMGPrefPerAccountSettings,
            @"general_app_icon_identifier",
            @"tools_disable_all",
            // A developer overlay for the whole install. Read whenever a scene
            // activates, including before the account session resolves, so a
            // per-account key could read as off and remove the button.
            @"tools_debug_button",
            @"tools_debug_button_position",
            // Notification delivery is install-wide, not per-account.
            @"tools_fix_duplicate_notifications",
            @"app_first_run",
            @"app_safe_startup",
            @"app_startup_profiling",
            // The app font is resolved by the very first view Instagram builds, from
            // hooks installed in %ctor -- long before any account session exists. A
            // per-account key would read the global default on every cold launch.
            @"interface_custom_font",
            // Read in %ctor, before any account session exists, like the font.
            @"interface_oled_dark_mode",
            @"interface_oled_black_glass",
            @"interface_language",
            // Language packs live in one shared directory, so a pack installed or
            // refreshed under one account is the file every other account reads.
            // Scoping the settings that govern them per account would let one
            // account's preference decide what another account sees on disk.
            @"language_pack_auto_update",
            @"language_pack_provenance",
            @"language_pack_last_update_check",
            @"language_pack_last_update_attempt",
            @"langpack_catalog_url",
            @"interface_liquid_glass_mode",
            @"interface_liquid_glass_tabbar_mode",
            // Read while Instagram builds the tab bar, before the session resolves.
            @"interface_native_tab_bar",
            @"interface_scroll_edge_style",
            @"interface_hide_ui_on_capture",
            @"downloads_adv_encoding",
            // Tab/launch layout is configured once at launch and can't re-apply
            // on a live account switch, so it stays global (maintainer's call).
            @"interface_nav_order",
            @"interface_custom_tab_order",
            @"interface_swipe_tabs",
            @"interface_launch_tab",
            // The rest of the tab bar configuration goes with the layout for the
            // same reason, and it has to: the bar is assembled during early
            // launch, so on the launches where the session has not resolved yet a
            // per-account key silently reads the global value instead. That made
            // hidden tabs come and go between launches and account switches.
            @"interface_hide_feed_tab",
            @"interface_hide_reels_tab",
            @"interface_hide_msgs_tab",
            @"interface_hide_explore_tab",
            @"interface_hide_profile_tab",
            @"interface_hide_create_tab",
            @"interface_hide_tab_bar_in_messages_only",
            @"interface_saved_tab_carrier",
            // Tab holds are attached to tab-bar buttons as they're built during
            // early launch, before the account session resolves, so a
            // per-account key would resolve against the wrong PK. They belong to
            // the bar, which every account shares.
            @"interface_tab_hold_feed",
            @"interface_tab_hold_clips",
            @"interface_tab_hold_direct",
            @"interface_tab_hold_create",
            @"interface_tab_hold_search",
            @"interface_tab_hold_profile",
            @"interface_tab_hold_saved",
            @"interface_tab_holds_migrated",
            @"interface_clipboard_hold_migrated",
            // Suppressing the TestFlight popup runs early in %ctor before the account
            // session resolves, and is inherently an application/install-wide setting.
            @"tools_hide_testflight_popup",
            // Main feed mode (For You / Following) is read during early feed
            // setup before the account resolves, so it stays global.
            @"feed_mode",
            // The feed playback strategy is created during early launch, before
            // the account session resolves (currentUserPK == nil), so a
            // per-account effective key would resolve against the wrong PK and
            // miss the value. Read the plain global key — no session dependency.
            @"feed_disable_autoplay",
            // Reels doom scroll and limits are application-wide behavioral controls,
            // and must resolve early/reliably regardless of account session state.
            @"reels_prevent_doom_scroll",
            @"reels_doom_scroll_limit",
            @"reels_disable_scrolling",
            // Instagram keeps one sound state for the whole app, and the hooks that
            // mute it install once per launch, before an account switch can matter.
            @"reels_disable_auto_unmute",
            // Saved fake locations are a library of places, not a setting: every
            // account picks from the same list, while the active place and the on
            // switch stay per account.
            @"msgs_fake_location_saved_places",
        ]];
    });
    if ([globalExact containsObject:key])
        return YES;
    if ([key hasPrefix:@"downloads_encoding_"])
        return YES;
    // The update check compares the one installed MartyGram with the release feed, so what it found
    // and the version it was told to skip belong to the install, not to whichever account is live.
    if ([key hasPrefix:@"app_update_"])
        return YES;
#if MG_DEV
    // Hook-bisect skip flags: read during hook installation (before the session
    // PK resolves) and meaningless per-account — a bisect must behave the same
    // whichever account is live.
    if ([key hasPrefix:@"tools_bisect_"])
        return YES;
    // Performance meter: a diagnostic instrument, not a per-account preference.
    if ([key hasPrefix:@"tools_perf_"])
        return YES;
#endif
    // Network interceptor: read in the launch-critical stage, and a recording
    // must not stop when the account switches.
    if ([key hasPrefix:@"tools_netlog_"])
        return YES;
    if ([key hasPrefix:@"gallery_"])
        return YES;
    return NO;
}

BOOL MGPerAccountModeActive(void) {
    return MGPrefPerAccountEnabled() && [MGAccountManager currentAccountPK].length > 0;
}

BOOL MGPreferenceKeyIsGlobal(NSString *key) {
    return MGPrefIsGlobalKey(key);
}

NSString *MGEffectivePreferenceKey(NSString *key) {
    if (key.length == 0)
        return key;
    if (!MGPrefPerAccountEnabled())
        return key;
    if (MGPrefIsGlobalKey(key))
        return key;
    // Use the best-effort namespace PK: during the early-launch window the live
    // session isn't resolved yet (currentAccountPK == nil), so this falls back
    // to the last-active account from the roster. Without it, hooks that fire
    // early (e.g. feed autoplay strategy creation) read the global default
    // instead of the per-account value the user actually set.
    NSString *pk = [MGAccountManager preferenceNamespacePK];
    if (pk.length == 0)
        return key; // no known account → use global
    return [NSString stringWithFormat:@"u_%@_%@", pk, key];
}

// Namespaced direct-defaults access for callers that read/write NSUserDefaults
// outside the MGUtils getXPref accessors (action-button config, manual-seen
// list, etc.). Mirrors the accessor's per-account → global inheritance.
id MGPreferenceObjectForKey(NSString *key) {
    if (key.length == 0)
        return nil;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *effectiveKey = MGEffectivePreferenceKey(key);
    if (![effectiveKey isEqualToString:key]) {
        id perAccountValue = [defaults objectForKey:effectiveKey];
        if (perAccountValue != nil)
            return perAccountValue;
    }
    return [defaults objectForKey:key];
}

void MGPreferenceSetObject(id value, NSString *key) {
    if (key.length == 0)
        return;
    [[NSUserDefaults standardUserDefaults] setObject:value forKey:MGEffectivePreferenceKey(key)];
}

static id MGPrefValueWithMasterOverlay(NSString *key) {
    if (key.length == 0)
        return nil;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (MGMasterDisableActive() && ![MGMasterDisableBypassKeys() containsObject:key]) {
        return MGCoreRegisteredDefaults()[key];
    }
    NSString *effectiveKey = MGEffectivePreferenceKey(key);
    if (![effectiveKey isEqualToString:key]) {
        id perAccountValue = [defaults objectForKey:effectiveKey];
        // Inherit the global value (and its registered default) until this
        // account overrides the key.
        if (perAccountValue != nil)
            return perAccountValue;
    }
    return [defaults objectForKey:key];
}

+ (BOOL)getBoolPref:(NSString *)key {
    if (![key length])
        return NO;
    if (!MGPrefIsAvailable(key))
        return NO;
    id value = MGPrefValueWithMasterOverlay(key);
    if ([value respondsToSelector:@selector(boolValue)])
        return [value boolValue];
    return NO;
}
+ (double)getDoublePref:(NSString *)key {
    if (![key length])
        return 0;
    id value = MGPrefValueWithMasterOverlay(key);
    if ([value respondsToSelector:@selector(doubleValue)])
        return [value doubleValue];
    return 0;
}
+ (NSString *)getStringPref:(NSString *)key {
    if (![key length])
        return @"";
    id value = MGPrefValueWithMasterOverlay(key);
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

// MARK: Misc
+ (NSString *)IGVersionString {
    return [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"];
};

// Resolved once per launch: the mode is restart-required, every gate must agree
// for the whole session, and some gates are read on every frame.
+ (MGLiquidGlassMode)mg_liquidGlassMode {
    static MGLiquidGlassMode resolved;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        resolved = MGLiquidGlassModeFollow;
        if (MGStabilityGuardIsSafeStartupMode())
            return;
        NSString *mode = [MGUtils getStringPref:kMGPrefInterfaceLiquidGlassMode];
        if ([mode isEqualToString:@"on"])
            resolved = MGLiquidGlassModeOn;
        else if ([mode isEqualToString:@"off"])
            resolved = MGLiquidGlassModeOff;
    });
    return resolved;
}

+ (BOOL)mg_liquidGlassGateValueWithOrig:(BOOL)fallback {
    switch ([MGUtils mg_liquidGlassMode]) {
    case MGLiquidGlassModeOn:
        return YES;
    case MGLiquidGlassModeOff:
        return NO;
    case MGLiquidGlassModeFollow:
        return fallback;
    }
    return fallback;
}

// MARK: Session / user
+ (id)activeUserSession {
    @try {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]])
                continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                id session = nil;
                @try {
                    if ([window respondsToSelector:@selector(userSession)]) {
                        session = [window valueForKey:@"userSession"];
                    }
                } @catch (__unused NSException *e) {
                }
                if (session)
                    return session;
            }
        }
    } @catch (__unused NSException *e) {
    }
    return nil;
}

+ (NSString *)pkFromIGUser:(id)user {
    if (!user)
        return nil;
    // Prefer the public accessor — robust even when the backing ivar is renamed
    // or absent (Swift-bridged classes). IGUser exposes `pk` as a readonly
    // property; the raw `_pk` ivar isn't reliable across IG versions.
    @try {
        if ([user respondsToSelector:@selector(pk)]) {
            id pk = ((id (*)(id, SEL))objc_msgSend)(user, @selector(pk));
            if ([pk isKindOfClass:[NSString class]] && [(NSString *)pk length])
                return pk;
            if ([pk respondsToSelector:@selector(stringValue)]) {
                NSString *s = [pk stringValue];
                if (s.length)
                    return s;
            }
            if (pk) {
                NSString *d = [pk description];
                if (d.length)
                    return d;
            }
        }
    } @catch (__unused NSException *e) {
    }

    // Fallback: read the _pk ivar directly.
    Ivar pkIvar = NULL;
    for (Class cls = [user class]; cls && !pkIvar; cls = class_getSuperclass(cls)) {
        pkIvar = class_getInstanceVariable(cls, "_pk");
    }
    if (!pkIvar)
        return nil;
    @try {
        id pk = object_getIvar(user, pkIvar);
        if ([pk isKindOfClass:[NSString class]] && [(NSString *)pk length])
            return pk;
        if (pk)
            return [pk description];
    } @catch (__unused NSException *e) {
    }
    return nil;
}

+ (NSString *)currentUserPK {
    id session = [self activeUserSession];
    if (!session)
        return nil;
    @try {
        id user = [session valueForKey:@"user"];
        return [self pkFromIGUser:user];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

+ (NSDictionary<NSString *, NSString *> *)currentUserIdentity {
    id session = [self activeUserSession];
    if (!session)
        return nil;
    id user = nil;
    @try {
        user = [session valueForKey:@"user"];
    } @catch (__unused NSException *e) {
    }
    if (!user)
        return nil;

    NSMutableDictionary<NSString *, NSString *> *info = [NSMutableDictionary dictionary];
    NSString *pk = [self pkFromIGUser:user];
    if (pk.length)
        info[@"pk"] = pk;

    id username = MGObjectForSelector(user, @"username");
    if ([username isKindOfClass:[NSString class]] && [(NSString *)username length])
        info[@"username"] = username;

    id fullName = MGObjectForSelector(user, @"fullName");
    if (![fullName isKindOfClass:[NSString class]] || ![(NSString *)fullName length])
        fullName = MGObjectForSelector(user, @"full_name");
    if ([fullName isKindOfClass:[NSString class]] && [(NSString *)fullName length])
        info[@"full_name"] = fullName;

    NSURL *picURL = [self getBestProfilePictureURLForUser:user];
    if (picURL.absoluteString.length)
        info[@"profile_pic_url"] = picURL.absoluteString;

    return info.count ? info : nil;
}

+ (void)cleanCache {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSMutableArray<NSError *> *deletionErrors = [NSMutableArray array];

    // Temp folder
    // * disabled bc app crashed trying to delete certain files inside it
    // todo: remove the above disclaimer if this new code doesn't cause crashing
    NSArray *tempFolderContents = [fileManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:NSTemporaryDirectory()] includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];

    for (NSURL *fileURL in tempFolderContents) {
        NSError *cacheItemDeletionError;
        [fileManager removeItemAtURL:fileURL error:&cacheItemDeletionError];

        if (cacheItemDeletionError)
            [deletionErrors addObject:cacheItemDeletionError];
    }

    // Analytics folder
    NSString *analyticsFolder = [[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"Application Support/com.burbn.instagram/analytics"];
    NSArray *analyticsFolderContents = [fileManager contentsOfDirectoryAtURL:[[NSURL alloc] initFileURLWithPath:analyticsFolder] includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];

    for (NSURL *fileURL in analyticsFolderContents) {
        NSError *cacheItemDeletionError;
        [fileManager removeItemAtURL:fileURL error:&cacheItemDeletionError];

        if (cacheItemDeletionError)
            [deletionErrors addObject:cacheItemDeletionError];
    }

    // Caches folder
    NSString *cachesFolder = [[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"Caches"];
    NSArray *cachesFolderContents = [fileManager contentsOfDirectoryAtURL:[[NSURL alloc] initFileURLWithPath:cachesFolder] includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];

    for (NSURL *fileURL in cachesFolderContents) {
        NSError *cacheItemDeletionError;
        [fileManager removeItemAtURL:fileURL error:&cacheItemDeletionError];

        if (cacheItemDeletionError)
            [deletionErrors addObject:cacheItemDeletionError];
    }

    NSURL *previewCacheURL = [[[MGMediaCacheManager sharedManager] valueForKey:@"cacheRootURL"] copy];
    if (previewCacheURL) {
        NSError *previewCacheDeletionError = nil;
        [fileManager removeItemAtURL:previewCacheURL error:&previewCacheDeletionError];
        if (previewCacheDeletionError)
            [deletionErrors addObject:previewCacheDeletionError];
    }

    // Log errors
    if (deletionErrors.count > 1) {

        for (NSError *error in deletionErrors) {
            MGLog(@"General", @"[MartyGram] File Deletion Error: %@", error);
        }
    }

    [MGUtils markCacheClearedNow];
}

// Cache clears and size walks enumerate every file under tmp, Caches and the
// analytics folder, which takes seconds on a large cache. They all run on this
// one serial queue so they never touch the main thread and never overlap.
static dispatch_queue_t MGCacheWorkQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.martygram.cache-work", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static const NSTimeInterval kMGCacheSizeRefreshInterval = 5.0;

// Main-thread state for the last measured cache size.
static NSString *sMGCachedCacheSizeText;
static CFAbsoluteTime sMGCacheSizeMeasuredAt;
static BOOL sMGCacheSizeRefreshing;
static BOOL sMGCacheClearing;

static void MGPublishCacheSize(unsigned long long bytes) {
    NSString *text = [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
    BOOL changed = ![text isEqualToString:sMGCachedCacheSizeText];
    sMGCachedCacheSizeText = text;
    sMGCacheSizeMeasuredAt = CFAbsoluteTimeGetCurrent();
    if (changed)
        [[NSNotificationCenter defaultCenter] postNotificationName:MGSettingAccessoryTextDidChangeNotification object:nil];
}

+ (void)refreshCacheSize {
    if (sMGCacheSizeRefreshing)
        return;
    sMGCacheSizeRefreshing = YES;
    dispatch_async(MGCacheWorkQueue(), ^{
        unsigned long long bytes = [MGUtils cacheSizeBytes];
        dispatch_async(dispatch_get_main_queue(), ^{
            sMGCacheSizeRefreshing = NO;
            MGPublishCacheSize(bytes);
        });
    });
}

+ (nullable NSString *)cachedFormattedCacheSize {
    NSAssert(NSThread.isMainThread, @"cachedFormattedCacheSize is main-thread only");
    if (!sMGCacheClearing && (!sMGCachedCacheSizeText || CFAbsoluteTimeGetCurrent() - sMGCacheSizeMeasuredAt > kMGCacheSizeRefreshInterval))
        [self refreshCacheSize];
    return sMGCachedCacheSizeText;
}

+ (BOOL)cleanCacheInBackgroundWithCompletion:(void (^)(unsigned long long freedBytes))completion {
    NSAssert(NSThread.isMainThread, @"cleanCacheInBackgroundWithCompletion: is main-thread only");
    if (sMGCacheClearing)
        return NO;
    sMGCacheClearing = YES;
    dispatch_async(MGCacheWorkQueue(), ^{
        unsigned long long bytesBefore = [MGUtils cacheSizeBytes];
        [MGUtils cleanCache];
        unsigned long long bytesAfter = [MGUtils cacheSizeBytes];
        unsigned long long freedBytes = bytesBefore > bytesAfter ? bytesBefore - bytesAfter : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            sMGCacheClearing = NO;
            MGPublishCacheSize(bytesAfter);
            if (completion)
                completion(freedBytes);
        });
    });
    return YES;
}

+ (unsigned long long)cacheSizeBytes {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *libraryFolder = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
    NSArray<NSURL *> *folders = @[
        [NSURL fileURLWithPath:NSTemporaryDirectory()
                   isDirectory:YES],
        [NSURL fileURLWithPath:[libraryFolder stringByAppendingPathComponent:@"Application Support/com.burbn.instagram/analytics"]
                   isDirectory:YES],
        [NSURL fileURLWithPath:[libraryFolder stringByAppendingPathComponent:@"Caches"]
                   isDirectory:YES]
    ];
    NSArray<NSURLResourceKey> *resourceKeys = @[ NSURLIsRegularFileKey, NSURLFileSizeKey ];
    unsigned long long totalBytes = 0;

    for (NSURL *folderURL in folders) {
        NSArray<NSURL *> *folderContents = [fileManager contentsOfDirectoryAtURL:folderURL
                                                      includingPropertiesForKeys:resourceKeys
                                                                         options:NSDirectoryEnumerationSkipsHiddenFiles
                                                                           error:nil];
        for (NSURL *itemURL in folderContents) {
            NSDictionary<NSURLResourceKey, id> *values = [itemURL resourceValuesForKeys:resourceKeys error:nil];
            if ([values[NSURLIsRegularFileKey] boolValue]) {
                totalBytes += [values[NSURLFileSizeKey] unsignedLongLongValue];
            }

            NSDirectoryEnumerator<NSURL *> *enumerator = [fileManager enumeratorAtURL:itemURL
                                                           includingPropertiesForKeys:resourceKeys
                                                                              options:0
                                                                         errorHandler:nil];
            for (NSURL *fileURL in enumerator) {
                values = [fileURL resourceValuesForKeys:resourceKeys error:nil];
                if ([values[NSURLIsRegularFileKey] boolValue]) {
                    totalBytes += [values[NSURLFileSizeKey] unsignedLongLongValue];
                }
            }
        }
    }

    return totalBytes;
}

+ (NSLocale *)mg_activeFormattingLocale {
    NSString *override = [MGStrings languageOverride];
    if (override.length > 0) {
        return [NSLocale localeWithLocaleIdentifier:[MGStrings activeLanguage]];
    }

    NSString *active = [MGStrings activeLanguage];
    NSMutableOrderedSet<NSString *> *preferences = [NSMutableOrderedSet orderedSet];
    [preferences addObjectsFromArray:NSBundle.mainBundle.preferredLocalizations ?: @[]];
    [preferences addObjectsFromArray:NSLocale.preferredLanguages ?: @[]];
    for (NSString *identifier in preferences) {
        NSString *match = [MGStrings matchAvailable:identifier];
        if ([match isEqualToString:active]) {
            return [NSLocale localeWithLocaleIdentifier:identifier];
        }
    }
    return [NSLocale localeWithLocaleIdentifier:active.length > 0 ? active : @"en"];
}

+ (nullable NSString *)mg_stringFromDate:(nullable NSDate *)date template:(NSString *)template {
    if (!date || template.length == 0)
        return nil;
    NSLocale *locale = [self mg_activeFormattingLocale];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = locale;
    formatter.dateFormat = [NSDateFormatter dateFormatFromTemplate:template options:0 locale:locale];
    return [formatter stringFromDate:date];
}

+ (NSString *)mg_timeSkeleton {
    NSString *devicePattern = [NSDateFormatter dateFormatFromTemplate:@"jmm"
                                                              options:0
                                                               locale:NSLocale.currentLocale];
    BOOL uses24HourClock = devicePattern.length == 0 || [devicePattern rangeOfString:@"a"].location == NSNotFound;
    return uses24HourClock ? @"HHmm" : @"hmm";
}

+ (nullable NSString *)mg_formattedTime:(nullable NSDate *)date {
    return [self mg_stringFromDate:date template:[self mg_timeSkeleton]];
}

+ (nullable NSString *)mg_formattedDate:(nullable NSDate *)date includingYear:(BOOL)includeYear {
    return [self mg_stringFromDate:date template:(includeYear ? @"yMMMd" : @"MMMd")];
}

+ (nullable NSString *)mg_formattedDateTime:(nullable NSDate *)date includingYear:(BOOL)includeYear {
    NSString *dateSkeleton = includeYear ? @"yMMMd" : @"MMMd";
    return [self mg_stringFromDate:date
                           template:[dateSkeleton stringByAppendingString:[self mg_timeSkeleton]]];
}

static double MGTimestampFromValue(id value) {
    if (!value || [value isKindOfClass:[NSNull class]])
        return 0.0;
    if ([value isKindOfClass:[NSDate class]])
        return [(NSDate *)value timeIntervalSince1970];

    double raw = 0.0;
    if ([value respondsToSelector:@selector(doubleValue)]) {
        raw = [value doubleValue];
    }
    if (raw <= 0.0)
        return 0.0;
    if (raw > 1e15)
        raw /= 1000000.0;
    else if (raw > 1e12)
        raw /= 1000.0;
    return raw;
}

static NSDate *MGDateFromTimestampValue(id value) {
    NSTimeInterval timestamp = MGTimestampFromValue(value);
    if (timestamp <= 0.0)
        return nil;
    return [NSDate dateWithTimeIntervalSince1970:timestamp];
}

// Guard for the loosely-named keys below (`timestamp`, `sentAt`, ...): those names
// are also used for playback positions, durations and cache ages, which decode into
// absurd dates. Anything outside "Instagram existed and it isn't tomorrow" is not a
// posted date.
static BOOL MGDateIsPlausiblePostedDate(NSDate *date) {
    if (!date)
        return NO;
    NSTimeInterval t = date.timeIntervalSince1970;
    return t > 1262304000.0 /* 2010-01-01 */ && t < [NSDate date].timeIntervalSince1970 + 86400.0;
}

static id MGFieldCacheValue(id target, NSString *key) {
    if (!target || key.length == 0)
        return nil;
    id fieldCache = MGKVCObject(target, @"_fieldCache");
    if ([fieldCache isKindOfClass:[NSDictionary class]]) {
        return fieldCache[key];
    }
    return nil;
}

static NSDate *MGRecursiveDateForKeys(id target, NSArray<NSString *> *keys, NSInteger depth) {
    if (!target || depth > 3)
        return nil;

    for (NSString *key in keys) {
        id value = MGObjectForSelector(target, key);
        if (!value)
            value = MGKVCObject(target, key);
        if (!value)
            value = MGFieldCacheValue(target, key);
        NSDate *date = MGDateFromTimestampValue(value);
        if (MGDateIsPlausiblePostedDate(date))
            return date;
    }

    // `message` / `metadata` / `visualMediaInfo` reach the DM envelope: a direct
    // story reply or view-once visual message (IGDirectVisualMessage) carries no
    // date of its own, only its IGDirectUIMessage envelope does.
    for (NSString *selectorName in @[ @"media", @"item", @"storyItem", @"visualMessage", @"explorePostInFeed", @"rootItem", @"clipsItem", @"clipsMedia", @"post", @"message", @"metadata", @"visualMediaInfo" ]) {
        id nested = MGObjectForSelector(target, selectorName);
        if (!nested)
            nested = MGKVCObject(target, selectorName);
        if (!nested || nested == target)
            continue;
        NSDate *date = MGRecursiveDateForKeys(nested, keys, depth + 1);
        if (date)
            return date;
    }

    return nil;
}

// Does this key name look like it holds a send/post time? Used both to rank the
// known-key list and to drive the last-resort property scan below.
static BOOL MGKeyNameLooksLikePostedDate(NSString *name) {
    if (name.length == 0)
        return NO;
    NSString *lower = name.lowercaseString;
    for (NSString *needle in @[ @"timestamp", @"takenat", @"sentdate", @"senttime", @"sentat", @"senddate", @"createdat", @"createdtime", @"createddate", @"publishtime", @"publishedtime", @"uploadtime" ]) {
        if ([lower containsString:needle])
            return YES;
    }
    return NO;
}

// Last resort for objects whose date field we don't know by name — notably IG's
// devirtualized value objects (IGDirectUIMessage and friends), whose fields are
// generated per build and change names between IG versions. Only object/number
// properties declared by the class itself are read, and every candidate still has
// to pass the plausibility guard, so a stray "timestamp" duration can't win.
static NSDate *MGScanObjectForPostedDate(id target, NSInteger depth) {
    if (!target || depth > 2)
        return nil;

    id fieldCache = MGKVCObject(target, @"_fieldCache");
    if ([fieldCache isKindOfClass:[NSDictionary class]]) {
        for (id key in (NSDictionary *)fieldCache) {
            if (![key isKindOfClass:[NSString class]] || !MGKeyNameLooksLikePostedDate(key))
                continue;
            NSDate *date = MGDateFromTimestampValue(((NSDictionary *)fieldCache)[key]);
            if (MGDateIsPlausiblePostedDate(date))
                return date;
        }
    }

    for (Class cls = object_getClass(target); cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        objc_property_t *properties = class_copyPropertyList(cls, &count);
        NSDate *found = nil;
        for (unsigned int i = 0; i < count && !found; i++) {
            NSString *name = @(property_getName(properties[i]));
            if (!MGKeyNameLooksLikePostedDate(name))
                continue;

            // Object, integer and floating-point properties only: reading a struct
            // or C-pointer getter through KVC/objc_msgSend would misinterpret it.
            char *type = property_copyAttributeValue(properties[i], "T");
            BOOL readable = type && (type[0] == '@' || type[0] == 'q' || type[0] == 'Q' ||
                                     type[0] == 'i' || type[0] == 'I' || type[0] == 'l' ||
                                     type[0] == 'L' || type[0] == 'd' || type[0] == 'f');
            free(type);
            if (!readable)
                continue;

            id value = MGKVCObject(target, name);
            NSDate *date = MGDateFromTimestampValue(value);
            if (MGDateIsPlausiblePostedDate(date))
                found = date;
        }
        free(properties);
        if (found)
            return found;
    }

    // The interesting object is often not the one handed to us: IGDirectUIMessage
    // declares no properties at all, and the date sits on its `metadata`.
    for (NSString *selectorName in @[ @"message", @"metadata", @"visualMediaInfo", @"media", @"item" ]) {
        id nested = MGObjectForSelector(target, selectorName) ?: MGKVCObject(target, selectorName);
        if (!nested || nested == target)
            continue;
        NSDate *date = MGScanObjectForPostedDate(nested, depth + 1);
        if (date)
            return date;
    }

    return nil;
}

+ (nullable NSDate *)postedDateFromMediaObject:(nullable id)media {
    if (!media)
        return nil;

    id backingMedia = MGObjectForSelector(media, @"backingMedia");
    if (!backingMedia)
        backingMedia = MGKVCObject(media, @"backingMedia");
    if (backingMedia && backingMedia != media)
        media = backingMedia;

    NSDate *date = MGRecursiveDateForKeys(media, @[
        @"taken_at", @"takenAt", @"takenAtDate", @"device_timestamp", @"deviceTimestamp",
        @"created_at", @"createdAt", @"upload_time", @"uploadTime", @"published_time", @"publishedTime",
        // DM envelopes: the "posted" date of a story reply / visual message is when it
        // was sent. `sentDate` is the live one on IG 440 — IGDirectVisualMessage.message
        // (IGDirectUIMessage) declares nothing itself, its `.metadata`
        // (IGDirectUIMessageMetadata) holds the NSDate. `timestamp` covers
        // IGDirectAggregatedMedia in the aggregated viewer.
        @"sentDate", @"timestamp", @"timestampInMicroseconds", @"timestampUs", @"timestampMs", @"timestampInMs",
        @"timestampSeconds", @"timestampInSec", @"serverTimestamp", @"sentAt", @"sentTime"
    ],
                                           0);
    if (date)
        return date;

    return MGScanObjectForPostedDate(media, 0);
}

+ (nullable NSString *)mg_formattedDateHeader:(nullable NSDate *)date {
    return [self mg_formattedDateTime:date includingYear:YES];
}


+ (NSString *)cacheAutoClearMode {
    NSString *mode = [MGUtils getStringPref:kMGCacheAutoClearModeKey];
    return mode.length > 0 ? mode : @"never";
}

+ (BOOL)shouldAutomaticallyClearCacheNow {
    NSString *mode = [self cacheAutoClearMode];
    if ([mode isEqualToString:@"never"])
        return NO;
    if ([mode isEqualToString:@"always"])
        return YES;

    NSDate *lastClearedAt = [[NSUserDefaults standardUserDefaults] objectForKey:kMGCacheLastClearedAtKey];
    if (![lastClearedAt isKindOfClass:[NSDate class]])
        return YES;

    NSTimeInterval interval = 0.0;
    if ([mode isEqualToString:@"daily"])
        interval = 24.0 * 60.0 * 60.0;
    else if ([mode isEqualToString:@"weekly"])
        interval = 7.0 * 24.0 * 60.0 * 60.0;
    else if ([mode isEqualToString:@"monthly"])
        interval = 30.0 * 24.0 * 60.0 * 60.0;
    else
        return NO;

    return [[NSDate date] timeIntervalSinceDate:lastClearedAt] >= interval;
}

+ (void)markCacheClearedNow {
    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:kMGCacheLastClearedAtKey];
}

+ (void)evaluateAutomaticCacheClearIfNeeded {
    if (![self shouldAutomaticallyClearCacheNow])
        return;
    dispatch_async(MGCacheWorkQueue(), ^{
        MGLog(@"General", @"[MartyGram] Automatically clearing cache...");
        [MGUtils cleanCache];
    });
}

// MARK: Display View Controllers
+ (void)showShareVC:(id)item {
    UIActivityViewController *acVC = [[UIActivityViewController alloc] initWithActivityItems:@[ item ] applicationActivities:nil];
    if (is_iPad()) {
        acVC.popoverPresentationController.sourceView = topMostController().view;
        acVC.popoverPresentationController.sourceRect = CGRectMake(topMostController().view.bounds.size.width / 2.0, topMostController().view.bounds.size.height / 2.0, 1.0, 1.0);
    }
    [topMostController() presentViewController:acVC animated:true completion:nil];
}
+ (void)showSettingsVC:(UIWindow *)window {
    UIViewController *rootController = [window rootViewController];
    MGPresentSettingsAfterUnlock(rootController, ^{
        MGSettingsViewController *settingsViewController = [MGSettingsViewController new];
        UINavigationController *navigationController = [[MGSettingsNavigationController alloc] initWithRootViewController:settingsViewController];
        navigationController.modalPresentationStyle = UIModalPresentationFullScreen;
        [rootController presentViewController:navigationController animated:YES completion:nil];
    });
}

+ (void)showSettingsForTopicTitle:(NSString *)title {
    NSArray *rootSections = [MGTweakSettings sections];
    MGSetting *matchedRow = nil;
    for (NSDictionary *section in rootSections) {
        NSArray *rows = section[@"rows"];
        for (MGSetting *row in rows) {
            if (![row isKindOfClass:[MGSetting class]])
                continue;
            if ([row.title isEqualToString:title]) {
                matchedRow = row;
                break;
            }
        }
        if (matchedRow)
            break;
    }

    UIViewController *settingsViewController = nil;
    if (matchedRow) {
        if (matchedRow.navViewController) {
            settingsViewController = matchedRow.navViewController;
        } else if (matchedRow.navSections.count > 0) {
            settingsViewController = [[MGSettingsViewController alloc] initWithTitle:title sections:matchedRow.navSections reduceMargin:NO];
            settingsViewController.title = title;
        }
    }

    if (!settingsViewController) {
        settingsViewController = [MGSettingsViewController new];
    }

    UIViewController *presenter = topMostController();
    MGPresentSettingsAfterUnlock(presenter, ^{
        UINavigationController *navigationController = [[MGSettingsNavigationController alloc] initWithRootViewController:settingsViewController];
        navigationController.modalPresentationStyle = UIModalPresentationPageSheet;
        UIUserInterfaceStyle interfaceStyle = presenter.view.window.traitCollection.userInterfaceStyle;
        if (interfaceStyle == UIUserInterfaceStyleUnspecified) {
            interfaceStyle = presenter.traitCollection.userInterfaceStyle;
        }
        if (interfaceStyle != UIUserInterfaceStyleUnspecified) {
            navigationController.overrideUserInterfaceStyle = interfaceStyle;
            settingsViewController.overrideUserInterfaceStyle = interfaceStyle;
        }
        UISheetPresentationController *sheet = navigationController.sheetPresentationController;
        sheet.detents = @[
            [UISheetPresentationControllerDetent mediumDetent],
            [UISheetPresentationControllerDetent largeDetent]
        ];
        sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;

        [presenter presentViewController:navigationController animated:YES completion:nil];
    });
}

static const void *kMGRevealKeyAssociation = &kMGRevealKeyAssociation;

+ (void)setRevealKey:(NSString *)key forViewController:(UIViewController *)viewController {
    if (viewController)
        objc_setAssociatedObject(viewController, kMGRevealKeyAssociation, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

+ (BOOL)revealViewControllerWithKey:(NSString *)key {
    if (key.length == 0)
        return NO;
    return [self revealViewControllerMatching:^BOOL(UIViewController *viewController) {
        return [objc_getAssociatedObject(viewController, kMGRevealKeyAssociation) isEqualToString:key];
    }];
}

+ (BOOL)revealViewControllerMatching:(BOOL (^)(UIViewController *))match {
    if (!match)
        return NO;
    UIViewController *host = UIApplication.sharedApplication.keyWindow.rootViewController;
    for (; host; host = host.presentedViewController) {
        // A screen on its way out can't be revealed; a fresh one is presented instead.
        if (host.isBeingDismissed)
            return NO;
        UINavigationController *nav = [host isKindOfClass:UINavigationController.class] ? (UINavigationController *)host : nil;
        UIViewController *found = match(host) ? host : nil;
        for (UIViewController *child in nav.viewControllers) {
            if (!found && match(child))
                found = child;
        }
        if (!found)
            continue;
        BOOL covered = host.presentedViewController != nil;
        if (nav && found != nav && nav.topViewController != found)
            [nav popToViewController:found animated:!covered];
        if (covered)
            [host dismissViewControllerAnimated:YES completion:nil];
        return YES;
    }
    return NO;
}

+ (void)presentViewControllerInSheet:(UIViewController *)vc revealKey:(NSString *)revealKey {
    if (!vc || [self revealViewControllerWithKey:revealKey])
        return;
    [self setRevealKey:revealKey forViewController:vc];
    [self presentViewControllerInSheet:vc];
}

+ (void)presentViewControllerInSheet:(UIViewController *)vc {
    if (!vc)
        return;
    UIViewController *presenter = topMostController();
    MGPresentSettingsAfterUnlock(presenter, ^{
        UINavigationController *navigationController = [[MGSettingsNavigationController alloc] initWithRootViewController:vc];
        navigationController.modalPresentationStyle = UIModalPresentationPageSheet;
        UIUserInterfaceStyle interfaceStyle = presenter.view.window.traitCollection.userInterfaceStyle;
        if (interfaceStyle == UIUserInterfaceStyleUnspecified) {
            interfaceStyle = presenter.traitCollection.userInterfaceStyle;
        }
        if (interfaceStyle != UIUserInterfaceStyleUnspecified) {
            navigationController.overrideUserInterfaceStyle = interfaceStyle;
            vc.overrideUserInterfaceStyle = interfaceStyle;
        }
        UISheetPresentationController *sheet = navigationController.sheetPresentationController;
        sheet.detents = @[
            [UISheetPresentationControllerDetent mediumDetent],
            [UISheetPresentationControllerDetent largeDetent]
        ];
        sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;

        [presenter presentViewController:navigationController animated:YES completion:nil];
    });
}

// MARK: Colours
+ (UIColor *)MGColor_InstagramBlue {
    return MGInstagramPrimaryAccentColor();
}

+ (BOOL)MGInstagramUsesClassicBlue {
    return MGInstagramUsesClassicBlue();
}

+ (UIColor *)MGColor_InstagramBackground {
    return MGDynamicInstagramColor(255.0, 255.0, 255.0, 11.0, 16.0, 20.0);
}

+ (UIColor *)MGColor_InstagramSecondaryBackground {
    return MGDynamicInstagramColor(240.0, 241.0, 245.0, 42.0, 48.0, 55.0);
}

+ (UIColor *)MGColor_InstagramTertiaryBackground {
    return MGDynamicInstagramColor(232.0, 234.0, 238.0, 58.0, 64.0, 72.0);
}

+ (UIColor *)MGColor_InstagramGroupedBackground {
    return [self MGColor_InstagramBackground];
}

+ (UIColor *)MGColor_InstagramPrimaryText {
    return MGDynamicInstagramColor(15.0, 20.0, 25.0, 244.0, 247.0, 251.0);
}

+ (UIColor *)MGColor_InstagramSecondaryText {
    return MGDynamicInstagramColor(99.0, 108.0, 118.0, 177.0, 185.0, 194.0);
}

+ (UIColor *)MGColor_InstagramTertiaryText {
    return MGDynamicInstagramColor(130.0, 138.0, 147.0, 130.0, 138.0, 147.0);
}

+ (UIColor *)MGColor_InstagramSeparator {
    return MGDynamicInstagramColor(220.0, 223.0, 228.0, 52.0, 59.0, 67.0);
}

+ (UIColor *)MGColor_InstagramFavorite {
    return [UIColor colorWithRed:255.0 / 255.0 green:48.0 / 255.0 blue:64.0 / 255.0 alpha:1.0];
}

+ (UIColor *)MGColor_InstagramDestructive {
    return MGInstagramDestructiveColor();
}

+ (UIColor *)MGColor_InstagramSuccess {
    return [UIColor colorWithRed:28.0 / 255.0 green:209.0 / 255.0 blue:79.0 / 255.0 alpha:1.0];
}

+ (UIColor *)MGColor_InstagramPressedBackground {
    return MGDynamicInstagramColor(232.0, 233.0, 238.0, 51.0, 60.0, 69.0);
}

+ (UIColor *)MGColor_ListRowPressedOverlay {
    // Subtle text-tinted overlay used by the MartyGram Gallery list rows. Shared by
    // the other custom list UIs (deleted messages, profile analyzer, downloads
    // history) so their tap feedback matches the gallery rather than the heavier
    // settings-cell pressed background.
    return [[MGUtils MGColor_InstagramPrimaryText] colorWithAlphaComponent:0.06];
}

+ (UIColor *)MGColor_SettingsSwitchOnTintForTraitCollection:(UITraitCollection *)traitCollection {
    BOOL isDark = traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    return isDark ? UIColor.whiteColor : UIColor.blackColor;
}

+ (UIColor *)MGColor_SettingsSwitchThumbTintForTraitCollection:(UITraitCollection *)traitCollection {
    BOOL isDark = traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    return isDark ? UIColor.blackColor : UIColor.whiteColor;
}

// MARK: Errors
+ (NSError *)errorWithDescription:(NSString *)errorDesc {
    return [self errorWithDescription:errorDesc code:1];
}
+ (NSError *)errorWithDescription:(NSString *)errorDesc code:(NSInteger)errorCode {
    NSError *error = [NSError errorWithDomain:@"com.martygram.martygram" code:errorCode userInfo:@{NSLocalizedDescriptionKey : errorDesc}];
    return error;
}
+ (BOOL)openURL:(NSURL *)url {
    if (!url)
        return NO;
    UIApplication *application = [UIApplication sharedApplication];
    // canOpenURL: answers NO for any scheme the host app has not declared in
    // LSApplicationQueriesSchemes even when openURL: would still succeed, so it
    // is only a safe pre-check for web URLs. Custom schemes go straight through
    // and report their real outcome via the completion handler.
    NSString *scheme = url.scheme.lowercaseString;
    BOOL isWebURL = [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
    if (isWebURL && ![application canOpenURL:url]) {
        MGLog(@"General", @"External URL rejected by UIApplication host=%@", url.host ?: @"(none)");
        return NO;
    }
    [application openURL:url options:@{} completionHandler:^(BOOL success) {
        MGLog(@"General", @"External URL handoff %@ host=%@", success ? @"accepted" : @"failed", url.host ?: @"(none)");
    }];
    return YES;
}

+ (BOOL)openURLThroughApplicationDelegate:(NSURL *)url {
    if (!url)
        return NO;
    UIApplication *application = [UIApplication sharedApplication];
    id<UIApplicationDelegate> delegate = application.delegate;
    if ([delegate respondsToSelector:@selector(application:openURL:options:)]) {
        [delegate application:application openURL:url options:@{}];
        return YES;
    }
    return NO;
}

+ (void)dismissPresentedViewControllers {
    UIViewController *rootVC = nil;
    for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            for (UIWindow *window in scene.windows) {
                if (window.isKeyWindow) {
                    rootVC = window.rootViewController;
                    break;
                }
            }
        }
        if (rootVC)
            break;
    }
    if (!rootVC) {
        rootVC = [UIApplication sharedApplication].keyWindow.rootViewController;
    }
    if (!rootVC)
        return;

    Class galleryManagerClass = NSClassFromString(@"MGGalleryManager");
    if (galleryManagerClass) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id manager = [galleryManagerClass performSelector:@selector(sharedManager)];
#pragma clang diagnostic pop
        if (manager) {
            BOOL isLockEnabled = NO;
            @try {
                isLockEnabled = [[manager valueForKey:@"isLockEnabled"] boolValue];
            } @catch (NSException *exception) {
            }
            if (isLockEnabled) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [manager performSelector:@selector(lockGallery)];
#pragma clang diagnostic pop
            }
        }
    }

    if (rootVC.presentedViewController) {
        [rootVC dismissViewControllerAnimated:YES completion:nil];
    }
}

+ (id)mg_createRefWithTarget:(id)target selector:(SEL)sel argument:(id)arg {
    if (!target || !sel || !arg || ![target respondsToSelector:sel]) return nil;
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig) return nil;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setTarget:target];
        [inv setSelector:sel];
        [inv setArgument:&arg atIndex:2];
        [inv invoke];
        void *rawPtr = NULL;
        [inv getReturnValue:&rawPtr];
        if (!rawPtr) return nil;
        return (__bridge id)rawPtr;
    } @catch (NSException *e) {
        return nil;
    }
}

// IGUserReference is an FB sum type with no ObjC constructor, so the only route
// is ivar injection. _subtype is the case index over the ivar declaration order
// -- _usernameFuture(0), _objectFuture(1), _user(2), _fbidFuture(3) -- so the
// "we have a real IGUser" case is 2. Device-verified on IG 440: at any other
// value -pk / -username / -user all read back nil and IG ends up fetching
// users/null/info/, which is the "User not found" toast.
static const unsigned long long kMGUserReferenceSubtypeUser = 2;

+ (id)mg_userReferenceForUser:(id)user username:(NSString *)username pk:(NSString *)pk {
    Class userRefClass = objc_getClass("IGUserReference");
    if (!userRefClass || !user)
        return nil;

    Ivar userIvar = class_getInstanceVariable(userRefClass, "_user");
    Ivar subtypeIvar = class_getInstanceVariable(userRefClass, "_subtype");
    if (!userIvar || !subtypeIvar) {
        MGLog(@"OpenProfile", @"IGUserReference ivars missing (_user=%p _subtype=%p)", userIvar, subtypeIvar);
        return nil;
    }

    id ref = nil;
    @try {
        ref = [[userRefClass alloc] init];
    } @catch (NSException *e) {
        MGLog(@"OpenProfile", @"IGUserReference init threw: %@", e);
        return nil;
    }
    if (!ref)
        return nil;

    object_setIvar(ref, userIvar, user);
    *(unsigned long long *)((char *)(__bridge void *)ref + ivar_getOffset(subtypeIvar)) = kMGUserReferenceSubtypeUser;

    // The reference is worthless if the case did not take, and handing a blank
    // one to IGProfileConfig is what produces the "Something went wrong" sheet.
    NSString *readBackPK = nil;
    @try {
        if ([ref respondsToSelector:@selector(pk)])
            readBackPK = [ref performSelector:@selector(pk)];
    } @catch (NSException *e) {}
    if (readBackPK.length == 0) {
        MGLog(@"OpenProfile", @"userRef did not take (pk nil after injection) for pk=%@ username=%@", pk, username);
        return nil;
    }

    MGLog(@"OpenProfile", @"userRef ok (subtype %llu) pk=%@ username=%@", kMGUserReferenceSubtypeUser, readBackPK, username);
    return ref;
}

// userWithDict: is an IGUserMap instance method, not an IGUser class method.
// Passing both keys matters: the map merges onto the canonical instance for a
// pk it already knows, but a user IG has never loaded needs the username too.
+ (id)mg_canonicalUserForPK:(NSString *)pk username:(NSString *)username session:(id)session {
    if (pk.length == 0 || !session)
        return nil;

    id userMap = nil;
    @try {
        if ([session respondsToSelector:@selector(userMap)])
            userMap = [session valueForKey:@"userMap"];
        if (!userMap && [session respondsToSelector:@selector(userStore)])
            userMap = [session valueForKey:@"userStore"];
    } @catch (NSException *e) {}
    if (!userMap || ![userMap respondsToSelector:@selector(userWithDict:)])
        return nil;

    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithObject:pk forKey:@"pk"];
    if (username.length > 0)
        dict[@"username"] = username;

    @try {
        return [userMap performSelector:@selector(userWithDict:) withObject:dict];
    } @catch (NSException *e) {
        MGLog(@"OpenProfile", @"userWithDict: threw: %@", e);
        return nil;
    }
}

// IGUserReference -> IGProfileConfig -> IGProfileViewController. Every step is
// guarded: IG moves these between versions, and a nil here just means we fall
// back to the URL handler rather than crash.
+ (UIViewController *)mg_nativeProfileViewControllerForUser:(id)user session:(id)session {
    Class configClass = objc_getClass("IGProfileConfig");
    Class profileVCClass = objc_getClass("IGProfileViewController");
    if (!user || !session || !configClass || !profileVCClass)
        return nil;

    @try {
        id ref = [self mg_userReferenceForUser:user username:nil pk:nil];
        if (!ref)
            return nil;

        id config = nil;
        if ([configClass instancesRespondToSelector:@selector(initWithUserReference:userSession:)])
            config = [[configClass alloc] initWithUserReference:ref userSession:session];
        else if ([configClass instancesRespondToSelector:@selector(initWithUserReference:userSession:previousAnalyticsModule:)])
            config = [[configClass alloc] initWithUserReference:ref userSession:session previousAnalyticsModule:@"profile"];
        if (!config)
            return nil;

        if (![profileVCClass instancesRespondToSelector:@selector(initWithConfiguration:accountSwitcherPresenter:isMainProfileSurface:)])
            return nil;
        id vc = [[profileVCClass alloc] initWithConfiguration:config accountSwitcherPresenter:nil isMainProfileSurface:NO];
        return [vc isKindOfClass:[UIViewController class]] ? vc : nil;
    } @catch (NSException *e) {
        MGLog(@"OpenProfile", @"native profile VC threw: %@", e);
        return nil;
    }
}

// The profile is presented off a thin {pk, username} user, so the header starts
// sparse. Refetching and re-feeding the map updates the same canonical instance
// in place, keeping the network round trip off the critical path.
+ (BOOL)pushViewControllerOnNativeHost:(UIViewController *)viewController
                    fromViewController:(UIViewController *)presentingVC {
    return [self pushViewControllerOnNativeHost:viewController fromViewController:presentingVC onDismiss:nil];
}

+ (BOOL)pushViewControllerOnNativeHost:(UIViewController *)viewController
                    fromViewController:(UIViewController *)presentingVC
                             onDismiss:(void (^)(void))onDismiss {
    if (!viewController || !presentingVC)
        return NO;

    Class igNavClass = MGProfilePushNavigationClass();
    if (!igNavClass || ![igNavClass instancesRespondToSelector:@selector(initWithRootViewController:)])
        return NO;

    MGProfilePushHostViewController *host = [MGProfilePushHostViewController new];
    host.onDismiss = onDismiss;
    UINavigationController *nav = [[igNavClass alloc] initWithRootViewController:host];
    if (!nav)
        return NO;

    // The subclass pins this; assigning it too keeps the intent readable
    // and covers any path that reads the stored value directly.
    nav.modalPresentationStyle = UIModalPresentationOverFullScreen;
    nav.view.backgroundColor = UIColor.clearColor;
    nav.view.opaque = NO;
    // Presented without animation, and invisible when it lands: the host
    // draws nothing and the screen behind is left in place. The push that
    // follows is the whole transition, and it is IG's own.
    [presentingVC presentViewController:nav
                              animated:NO
                            completion:^{
                                host.didPush = YES;
                                [nav pushViewController:viewController animated:YES];
                            }];
    return YES;
}

+ (void)mg_hydrateCanonicalUserForPK:(NSString *)pk session:(id)session {
    if (pk.length == 0 || !session)
        return;
    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"users/%@/info/", pk]
                                      body:nil
                                completion:^(NSDictionary *response, NSError *error) {
                                    NSDictionary *user = [response[@"user"] isKindOfClass:[NSDictionary class]] ? response[@"user"] : nil;
                                    if (!user)
                                        return;
                                    NSMutableDictionary *dict = [user mutableCopy];
                                    dict[@"pk"] = pk;
                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        id userMap = nil;
                                        @try {
                                            if ([session respondsToSelector:@selector(userMap)])
                                                userMap = [session valueForKey:@"userMap"];
                                        } @catch (NSException *e) {}
                                        if (!userMap || ![userMap respondsToSelector:@selector(userWithDict:)])
                                            return;
                                        @try {
                                            [userMap performSelector:@selector(userWithDict:) withObject:dict];
                                        } @catch (NSException *e) {}
                                    });
                                }];
}

// Target for the injected back button. The class object is a stable target, so
// nothing has to be kept alive alongside the bar button item.
+ (void)mg_closeProfileSheet:(id)sender {
    UIViewController *top = topMostController();
    [top dismissViewControllerAnimated:YES completion:nil];
}

static NSString *MGValidatedUsername(NSString *clean) {
    if (clean.length == 0 || clean.length > 30)
        return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789._"];
    if ([[clean stringByTrimmingCharactersInSet:allowed] length] > 0)
        return nil;
    return clean;
}

// instagram.com/<name>, instagram.com/_u/<name> and instagram.com/stories/<name>/...,
// with or without a scheme or query. Media and app routes are not usernames.
static NSString *MGUsernameFromProfileLink(NSString *text) {
    NSString *lower = text.lowercaseString;
    if ([lower rangeOfString:@"instagram.com/"].location == NSNotFound && [lower rangeOfString:@"instagr.am/"].location == NSNotFound)
        return nil;
    NSString *urlString = [lower containsString:@"://"] ? text : [@"https://" stringByAppendingString:text];
    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    NSString *host = components.host.lowercaseString;
    if (!([host isEqualToString:@"instagram.com"] || [host hasSuffix:@".instagram.com"] || [host isEqualToString:@"instagr.am"]))
        return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [components.path componentsSeparatedByString:@"/"]) {
        if (part.length > 0)
            [parts addObject:part];
    }
    if (parts.count == 0)
        return nil;
    NSString *first = parts[0].lowercaseString;
    if ([first isEqualToString:@"_u"] || [first isEqualToString:@"stories"])
        return parts.count > 1 ? parts[1] : nil;
    static NSSet<NSString *> *routes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        routes = [NSSet setWithArray:@[ @"p", @"reel", @"reels", @"tv", @"explore", @"direct", @"accounts", @"s", @"share" ]];
    });
    return [routes containsObject:first] ? nil : parts[0];
}

+ (NSString *)sanitizedInstagramUsername:(NSString *)rawUsername {
    if (!rawUsername || ![rawUsername isKindOfClass:[NSString class]])
        return nil;
    NSString *clean = [[rawUsername stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    while ([clean hasPrefix:@"@"]) {
        clean = [clean substringFromIndex:1];
    }
    if (clean.length == 0 || clean.length > 30)
        return nil;

    static NSSet<NSString *> *dummyUsernames;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dummyUsernames = [NSSet setWithArray:@[
            @"audio", @"audio_page", @"thumbnail", @"unknown", @"null", @"nil", @"undefined",
            @"none", @"file details", @"original audio", @"system", @"instagram"
        ]];
    });

    if ([dummyUsernames containsObject:clean])
        return nil;

    return MGValidatedUsername(clean);
}

// Typed or pasted input from an Add User prompt. Unlike the sanitizer above it
// accepts a copied profile link and drops the invisible format characters that
// copied text often carries, and it does not apply the metadata deny-list: a
// person typing "audio" means the account named audio.
+ (NSString *)usernameFromUserInput:(NSString *)input {
    if (![input isKindOfClass:[NSString class]])
        return nil;
    // Cc + Cf: zero-width spaces, bidi marks, BOMs.
    NSString *clean = [[input componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]] componentsJoinedByString:@""];
    clean = [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    NSString *fromLink = MGUsernameFromProfileLink(clean);
    if (fromLink)
        clean = fromLink;

    clean = clean.lowercaseString;
    while ([clean hasPrefix:@"@"])
        clean = [clean substringFromIndex:1];
    return MGValidatedUsername(clean);
}

// Memo of username -> pk for the openInstagramProfile... path. Main thread only,
// which every caller already is by the time it is consulted. Deliberately not
// persisted: it is a within-session shortcut, not a source of truth.
static NSMutableDictionary<NSString *, NSString *> *MGUsernamePKCache(void) {
    static NSMutableDictionary<NSString *, NSString *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    return cache;
}

static NSString *MGResolvedPKForUsername(NSString *username) {
    return username.length ? MGUsernamePKCache()[username.lowercaseString] : nil;
}

static void MGSetResolvedPKForUsername(NSString *username, NSString *pk) {
    if (username.length == 0 || pk.length == 0)
        return;
    MGUsernamePKCache()[username.lowercaseString] = pk;
}

+ (void)resolvePKForUsername:(NSString *)username
                  completion:(void (^)(NSString *_Nullable pk, NSString *_Nullable fullName))completion {
    [self resolvePKForUsername:username progressTitle:MGL(@"GENERAL_UTILS_OPENING_PROFILE_TEXT") completion:completion];
}

+ (void)resolvePKForUsername:(NSString *)username
               progressTitle:(NSString *)progressTitle
                  completion:(void (^)(NSString *_Nullable pk, NSString *_Nullable fullName))completion {
    NSString *clean = [self sanitizedInstagramUsername:username] ?: username;
    if (clean.length == 0) {
        if (completion)
            completion(nil, nil);
        return;
    }

    NSString *memoised = MGResolvedPKForUsername(clean);
    if (memoised.length > 0) {
        if (completion)
            completion(memoised, nil);
        return;
    }

    // Nothing changes on screen until this lands, so say that something is
    // happening. Transient, like the 4K candidate fetch: preparatory work before
    // the real flow, cleared on both outcomes. Cancelling drops the completion,
    // so nothing opens once the answer lands; the answer is still memoised.
    __block BOOL cancelled = NO;
    [[MGNotificationCenter shared] beginTransientProgressWithTitle:progressTitle
                                                           onCancel:^{
                                                               cancelled = YES;
                                                               [[MGNotificationCenter shared] dismissTransientProgressPill];
                                                           }];
    [MGInstagramAPI resolveUserForUsername:clean
                                 completion:^(NSDictionary *userDict, NSError *error) {
                                     NSString *resolvedPK = [userDict[@"pk"] description];
                                     NSString *resolvedName = [userDict[@"full_name"] description];
                                     dispatch_async(dispatch_get_main_queue(), ^{
                                         if (resolvedPK.length > 0)
                                             MGSetResolvedPKForUsername(clean, resolvedPK);
                                         if (cancelled)
                                             return;
                                         [[MGNotificationCenter shared] dismissTransientProgressPill];
                                         if (completion)
                                             completion(resolvedPK.length > 0 ? resolvedPK : nil,
                                                        resolvedName.length > 0 ? resolvedName : nil);
                                     });
                                 }];
}

+ (BOOL)openInstagramProfileForUser:(id)user pk:(NSString *)pk username:(NSString *)username fromViewController:(UIViewController *)presentingVC {
    if (![NSThread isMainThread]) {
        __block BOOL result = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{
            result = [self openInstagramProfileForUser:user pk:pk username:username fromViewController:presentingVC];
        });
        return result;
    }

    username = [self sanitizedInstagramUsername:username];

    if (!user && pk.length == 0 && username.length == 0)
        return NO;

    id session = [self activeUserSession];
    if (!session) {
        MGLog(@"OpenProfile", @"No activeUserSession found!");
        return NO;
    }

    // A pk is mandatory from here on -- everything downstream keys on it, and a
    // user object without one is the shell that makes IG fetch users/null/info/.
    if (pk.length == 0 && user)
        pk = [self pkFromIGUser:user];

    // Username only: resolve to a pk first, then re-enter. The URL handler is
    // the last resort, not a co-equal path, because it re-routes the whole app.
    //
    // Nothing appears on screen until that lookup returns, so a caller holding a
    // pk should always pass it. This memo makes the cost fall on the first open
    // of a given username only; usernames are stable enough for a session, and a
    // stale one resolves to a pk whose profile then 404s the same way the fresh
    // lookup would have.
    if (pk.length == 0 && username.length > 0)
        pk = MGResolvedPKForUsername(username);

    if (pk.length == 0) {
        if (username.length == 0)
            return NO;
        NSString *resolvedUsername = username;
        UIViewController *weakTarget = presentingVC;
        [self resolvePKForUsername:resolvedUsername
                        completion:^(NSString *resolvedPK, __unused NSString *fullName) {
                            if (resolvedPK.length > 0) {
                                [MGUtils openInstagramProfileForUser:nil pk:resolvedPK username:resolvedUsername fromViewController:weakTarget];
                            } else {
                                MGLog(@"OpenProfile", @"could not resolve pk for %@, falling back to URL handler", resolvedUsername);
                                [MGUtils mg_openProfileViaURLHandlerForUsername:resolvedUsername session:session];
                            }
                        }];
        return YES;
    }

    if (!user)
        user = mgDirectUserResolverUserForPK(pk);
    if (!user)
        user = [self mg_canonicalUserForPK:pk username:username session:session];

    UIViewController *targetVC = presentingVC ?: topMostController();
    UIViewController *profileVC = [self mg_nativeProfileViewControllerForUser:user session:session];
    if (!profileVC) {
        MGLog(@"OpenProfile", @"native profile VC unavailable for pk=%@, falling back to URL handler", pk);
        return [self mg_openProfileViaURLHandlerForUsername:username session:session];
    }

    if (!targetVC)
        return NO;

    // Never pushed onto the CALLER's stack: a host like the story mentions sheet
    // is sized to its own content, so a pushed profile inherits a detent-height
    // viewport and is unusable. Instead the profile is pushed onto a stack of our
    // own, presented full screen.
    //
    // That stack is a real IGNavigationController, and the profile is a real
    // push onto it, because IG's navigation feel is not UIKit's and cannot be
    // reproduced from outside: IGNavigationController owns an
    // IGNavigationControllerTransitionHandler which vends
    // IGNavigationControllerInteractiveAnimator (a UIViewPropertyAnimator driven
    // by the server-configured spring in _IGNavigationControllerDefaultExperimentTraits)
    // and installs IGTransitionAnimationPanInteractiveDriver -- the full-screen
    // directional pan that is why IG pops from anywhere, not just the bezel. All
    // of that engages ONLY for a push/pop on the stack. Presenting the profile as
    // the stack's root, as we used to, ran none of it, which is exactly why the
    // hand-rolled imitation never felt right.
    // Resuming falls to the presenter: a player underneath keeps running audio
    // while the profile is up, and gets no appearance callback when it closes.
    void (^onDismiss)(void) = nil;
    if ([targetVC respondsToSelector:@selector(resumeAfterNavigationBack)]) {
        __weak UIViewController *weakTarget = targetVC;
        onDismiss = ^{
            [(id)weakTarget resumeAfterNavigationBack];
        };
    }
    if ([self pushViewControllerOnNativeHost:profileVC fromViewController:targetVC onDismiss:onDismiss]) {
        [self mg_hydrateCanonicalUserForPK:pk session:session];
        MGLog(@"OpenProfile", @"pushed native profile for pk=%@ username=%@ from %@", pk, username, targetVC);
        return YES;
    }

    // Fallback for a build where IGNavigationController is missing or refuses to
    // construct: present the profile as the root of a plain stack and imitate the
    // push with MGProfileSlideTransition. Visibly not the real thing, but it
    // still opens the profile rather than dropping the tap.
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:profileVC];
    if (!nav)
        return NO;

    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    MGProfileSlideTransition *slide = [MGProfileSlideTransition new];
    nav.transitioningDelegate = slide;
    // transitioningDelegate is weak; the nav has to own the animator.
    objc_setAssociatedObject(nav, @selector(transitioningDelegate), slide, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [slide attachTo:nav];

    // No stack below it here, so there is no real back button to inherit.
    if (!profileVC.navigationItem.leftBarButtonItem && profileVC.navigationItem.leftBarButtonItems.count == 0) {
        profileVC.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.backward"]
                                                                                      style:UIBarButtonItemStylePlain
                                                                                     target:[MGUtils class]
                                                                                     action:@selector(mg_closeProfileSheet:)];
    }

    [targetVC presentViewController:nav animated:YES completion:nil];
    [self mg_hydrateCanonicalUserForPK:pk session:session];
    MGLog(@"OpenProfile", @"presented native profile for pk=%@ username=%@ from %@", pk, username, targetVC);
    return YES;
}

// Last-resort route: hand the username to IG's own URL engine, which resolves
// it server side. It re-routes the app rather than presenting over the current
// stack, so it is only used when the native path could not be built.
+ (BOOL)mg_openProfileViaURLHandlerForUsername:(NSString *)username session:(id)session {
    if (username.length == 0)
        return NO;
    MGOpenPostArmRouterHomeGuard();
    NSURL *profileURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://instagram.com/%@", username]];
    Class urlHandlerClass = objc_getClass("IGURLHandler");
    if (!profileURL || !urlHandlerClass)
        return NO;

    if ([urlHandlerClass respondsToSelector:@selector(openInternalURL:presentationConfig:controller:animated:userSession:annotation:)]) {
        typedef BOOL (*OpenURLFunc)(Class, SEL, id, id, id, BOOL, id, id);
        OpenURLFunc fn = (OpenURLFunc)objc_msgSend;
        if (fn(urlHandlerClass, @selector(openInternalURL:presentationConfig:controller:animated:userSession:annotation:), profileURL, nil, topMostController(), YES, session, nil))
            return YES;
    }
    if ([urlHandlerClass respondsToSelector:@selector(openURL:userSession:completionHandler:)]) {
        [urlHandlerClass openURL:profileURL userSession:session completionHandler:nil];
        return YES;
    }
    return NO;
}

+ (BOOL)openInstagramProfileForUsername:(NSString *)username {
    return [self openInstagramProfileForUsername:username fromViewController:nil];
}

+ (BOOL)openInstagramProfileForUsername:(NSString *)username fromViewController:(UIViewController *)presentingVC {
    return [self openInstagramProfileForUser:nil pk:nil username:username fromViewController:presentingVC];
}

+ (BOOL)openInstagramMediaURL:(NSURL *)url {
    return [self openInstagramMediaURL:url dismissingPresentedViewControllers:YES];
}

// A post, reel or IGTV permalink opened through the web route lands in the Home
// feed as a hoisted post, which needs the router's home tap and scroll. Every
// other route opens its own page, so the feed reset behind it is unwanted.
static BOOL MGInstagramRouteLandsInHomeFeed(NSURL *url) {
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"])
        return NO;
    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    for (NSString *segment in [url.path componentsSeparatedByString:@"/"]) {
        if (segment.length > 0)
            [segments addObject:segment.lowercaseString];
    }
    // An audio page (/reels/audio/<id>/) opens its own page, like a profile.
    if (segments.count >= 2 && [segments[0] isEqualToString:@"reels"] && [segments[1] isEqualToString:@"audio"])
        return NO;
    // instagram.com/<username>/p/<code>/ is the same post link with the author in front.
    if (segments.count >= 3 && [@[ @"p", @"reel", @"reels", @"tv" ] containsObject:segments[1]])
        return YES;
    return segments.count >= 2 && [@[ @"p", @"reel", @"reels", @"tv" ] containsObject:segments[0]];
}

+ (BOOL)openInstagramMediaURL:(NSURL *)url dismissingPresentedViewControllers:(BOOL)dismiss {
    if (!url)
        return NO;
    if (!MGInstagramRouteLandsInHomeFeed(url))
        MGOpenPostArmRouterHomeGuard();
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    UIApplication *application = [UIApplication sharedApplication];
    id<UIApplicationDelegate> delegate = application.delegate;

    // Callers that intend to keep their own UI on screen (the Gallery redirecting
    // the router's push onto a native host) pass NO. Everything else clears the
    // way first, because the router pushes onto a tab stack that a modal hides.
    if (dismiss)
        [self dismissPresentedViewControllers];

    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
        activity.webpageURL = url;
        SEL continueSelector = @selector(application:continueUserActivity:restorationHandler:);
        if ([delegate respondsToSelector:continueSelector]) {
            BOOL handled = [delegate application:application
                            continueUserActivity:activity
                              restorationHandler:^(__unused NSArray<id<UIUserActivityRestoring>> *restorableObjects){
                              }];
            if (handled)
                return YES;
        }
        if ([self openURLThroughApplicationDelegate:url])
            return YES;
    } else if ([scheme isEqualToString:@"instagram"]) {
        if ([self openURLThroughApplicationDelegate:url])
            return YES;
    }

    return [self openURL:url];
}

// Returns a cleaned canonical Instagram URL, or `nil` when there is nothing to
// sanitize (the input isn't an http/https Instagram URL). Callers MUST treat
// nil as "leave the original untouched": `+URLWithString:` on iOS 17+ leniently
// percent-encodes arbitrary text (captions, etc.) into a URL, so returning that
// input back would mangle plain-text clipboard writes into %20/%E2%80%A2 noise.
+ (NSURL *)sanitizedInstagramShareURL:(NSURL *)url {
    if (!url)
        return nil;
    if (![url isKindOfClass:[NSURL class]])
        return nil;

    if (![url.scheme.lowercaseString isEqualToString:@"http"] && ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        return nil;
    }
    if (!MGInstagramHostMatchesCanonical(url.host)) {
        return nil;
    }

    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!components) {
        return nil;
    }

    NSArray<NSString *> *rawSegments = [components.path componentsSeparatedByString:@"/"];
    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    for (NSString *segment in rawSegments) {
        if (segment.length > 0) {
            [segments addObject:segment];
        }
    }

    NSArray<NSString *> *sanitizedSegments = MGSanitizedInstagramPathSegments(segments);
    NSString *path = sanitizedSegments.count > 0 ? [@"/" stringByAppendingString:[sanitizedSegments componentsJoinedByString:@"/"]] : @"/";
    if (![path hasSuffix:@"/"]) {
        path = [path stringByAppendingString:@"/"];
    }

    components.scheme = @"https";
    components.host = @"www.instagram.com";
    components.path = path;
    components.queryItems = MGSanitizedInstagramQueryItems(components.queryItems, MGInstagramPathIsShareContent(segments));
    components.fragment = nil;

    return components.URL ?: url;
}

+ (NSString *)appendImgIndex:(NSInteger)imgIndex toURLString:(NSString *)urlString {
    if (urlString.length == 0 || imgIndex <= 0)
        return urlString;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url)
        return urlString;

    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!components)
        return urlString;

    NSMutableArray<NSURLQueryItem *> *queryItems = [components.queryItems mutableCopy] ?: [NSMutableArray array];
    for (NSURLQueryItem *item in [queryItems copy]) {
        if ([item.name isEqualToString:@"img_index"]) {
            [queryItems removeObject:item];
        }
    }
    [queryItems addObject:[NSURLQueryItem queryItemWithName:@"img_index" value:[NSString stringWithFormat:@"%ld", (long)imgIndex]]];
    components.queryItems = queryItems;
    return components.URL.absoluteString ?: urlString;
}

+ (NSString *)instagramShortcodeForMediaPK:(NSString *)mediaPK {
    if (mediaPK.length == 0)
        return nil;

    // Media pk may arrive as "<pk>" or "<pk>_<userpk>"; only the leading id matters.
    NSString *identifier = [mediaPK componentsSeparatedByString:@"_"].firstObject ?: mediaPK;
    if (identifier.length == 0)
        return nil;
    if ([identifier rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound)
        return nil;

    unsigned long long value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:identifier];
    if (![scanner scanUnsignedLongLong:&value] || !scanner.isAtEnd || value == 0)
        return nil;

    static NSString *alphabet = @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    NSMutableString *shortcode = [NSMutableString string];
    while (value > 0) {
        NSUInteger index = (NSUInteger)(value % 64);
        unichar character = [alphabet characterAtIndex:index];
        [shortcode insertString:[NSString stringWithCharacters:&character length:1] atIndex:0];
        value /= 64;
    }
    return shortcode.length > 0 ? shortcode : nil;
}

+ (BOOL)openPhotosApp {
    NSURL *url = [NSURL URLWithString:@"photos-redirect://"];
    if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
        return [self openURL:url];
    }
    return NO;
}

// MARK: Media
+ (NSURL *)getPhotoUrl:(IGPhoto *)photo {
    if (!photo)
        return nil;

    NSURL *photoUrl = MGHighestQualityURLFromVersions(MGImageVersionsFromPhoto(photo));
    if (photoUrl)
        return photoUrl;

    if ([photo respondsToSelector:@selector(imageURLForWidth:)]) {
        photoUrl = [photo imageURLForWidth:100000.00];
        if (photoUrl)
            return photoUrl;
    }

    photoUrl = MGURLFromStringOrURL(MGObjectForSelector(photo, @"thumbnailURL"));

    return photoUrl;
}
+ (NSURL *)getPhotoUrlForMedia:(IGMedia *)media {
    if (!media)
        return nil;

    IGPhoto *photo = MGObjectForSelector(media, @"photo");
    if (!photo)
        return nil;

    return [MGUtils getPhotoUrl:photo];
}
+ (NSURL *)getBestProfilePictureURLForUser:(id)user {
    return MGHDProfilePicURL(user) ?: MGThumbProfilePicURL(user);
}
+ (NSURL *)getVideoUrl:(IGVideo *)video {
    if (!video)
        return nil;

    NSURL *videoURL = MGHighestQualityURLFromVersions(MGVideoVersionsFromVideo(video));
    if (videoURL)
        return videoURL;

    // The past (pre v398)
    if ([video respondsToSelector:@selector(sortedVideoURLsBySize)]) {
        id sorted = [video sortedVideoURLsBySize];
        videoURL = MGURLFromVideoURLCollection(sorted);
        if (videoURL)
            return videoURL;
    }

    // The present (post v398)
    if ([video respondsToSelector:@selector(allVideoURLs)]) {
        videoURL = MGURLFromVideoURLCollection([video allVideoURLs]);
        if (videoURL)
            return videoURL;
    }

    return nil;
}
+ (NSURL *)getVideoUrlForMedia:(IGMedia *)media {
    if (!media)
        return nil;

    IGVideo *video = MGObjectForSelector(media, @"video");
    if (!video)
        return nil;

    return [MGUtils getVideoUrl:video];
}

// MARK: Scroll Views
+ (void)updateScrollingForFittedContent:(UIScrollView *)scrollView {
    if (![scrollView isKindOfClass:[UIScrollView class]])
        return;

    CGFloat viewportHeight = CGRectGetHeight(scrollView.bounds);
    if (viewportHeight <= 0.0)
        return;

    UIEdgeInsets insets = scrollView.adjustedContentInset;
    // A scroll view laid out by its content layout guide reports the old content
    // size until its own layout pass runs, which can be after the caller's. A
    // stale zero must not be read as "everything fits".
    if (scrollView.contentSize.height <= 0.0)
        return;

    // The insets are part of the scrollable extent: a list that fits the sheet
    // but not the bar above it still has somewhere to go.
    CGFloat contentHeight = scrollView.contentSize.height + insets.top + insets.bottom;
    // A point of slack keeps a content size that lands on the viewport height
    // by a rounding error from arming the bounce.
    BOOL overflows = contentHeight > viewportHeight + 1.0;

    if (scrollView.isDragging || scrollView.isDecelerating)
        return;

    if (!overflows && scrollView.contentOffset.y != -insets.top) {
        [scrollView setContentOffset:CGPointMake(scrollView.contentOffset.x, -insets.top) animated:NO];
    }

    // Only the bounce is switched, never `scrollEnabled`. A scroll view whose
    // content fits and cannot bounce is already immovable, and one that stays
    // enabled keeps its pan recognizer in the gesture arbitration: a disabled
    // one hands the first drag to the sheet, which answers by stretching, and
    // the scroll the drag asked for only lands on the second try.
    scrollView.bounces = overflows;
    scrollView.alwaysBounceVertical = overflows;
}

+ (CGFloat)sheetHeightFittingContentOfScrollView:(UIScrollView *)scrollView {
    if (![scrollView isKindOfClass:[UIScrollView class]])
        return 0.0;

    CGFloat contentHeight = scrollView.contentSize.height;
    if (contentHeight <= 0.0)
        return 0.0;

    // A custom detent resolves to a height *within* the sheet's safe area: the
    // presentation adds the bottom inset back on its own. The adjusted inset
    // carries that same bottom inset, so taking it out again leaves the bar
    // above the content and any inset of the caller's own, and nothing else.
    UIEdgeInsets insets = scrollView.adjustedContentInset;
    CGFloat height = contentHeight + insets.top + insets.bottom - scrollView.safeAreaInsets.bottom;
    return ceil(MAX(height, 0.0));
}

// MARK: View Controller Helpers
+ (UIViewController *)viewControllerForView:(UIView *)view {
    NSString *viewDelegate = @"viewDelegate";
    if ([view respondsToSelector:NSSelectorFromString(viewDelegate)]) {
        return [view valueForKey:viewDelegate];
    }

    return nil;
}

+ (UIViewController *)viewControllerForAncestralView:(UIView *)view {
    NSString *_viewControllerForAncestor = @"_viewControllerForAncestor";
    if ([view respondsToSelector:NSSelectorFromString(_viewControllerForAncestor)]) {
        return [view valueForKey:_viewControllerForAncestor];
    }

    return nil;
}

+ (UIViewController *)nearestViewControllerForView:(UIView *)view {
    return [self viewControllerForView:view] ?: [self viewControllerForAncestralView:view];
}

// Functions

// MARK: Alerts
+ (BOOL)showConfirmation:(void (^)(void))okHandler title:(NSString *)title {
    return [self showConfirmation:okHandler cancelHandler:nil title:title message:nil];
};
+ (BOOL)showConfirmation:(void (^)(void))okHandler title:(NSString *)title message:(NSString *)message {
    return [self showConfirmation:okHandler cancelHandler:nil title:title message:message];
};
+ (BOOL)showConfirmation:(void (^)(void))okHandler cancelHandler:(void (^)(void))cancelHandler title:(NSString *)title {
    return [self showConfirmation:okHandler cancelHandler:cancelHandler title:title message:nil];
};
+ (BOOL)showConfirmation:(void (^)(void))okHandler cancelHandler:(void (^)(void))cancelHandler title:(NSString *)title message:(NSString *)message {
    [MGIGAlertPresenter presentAlertFromViewController:topMostController()
                                                  title:title ?: MGL(@"GENERAL_UTILS_CONFIRM_ACTION")
                                                message:message ?: MGL(@"GENERAL_UTILS_CONTINUE_CONFIRMATION_MESSAGE")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:^{
                                                                                  if (cancelHandler)
                                                                                      cancelHandler();
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CONFIRM")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  if (okHandler)
                                                                                      okHandler();
                                                                              }],
                                                ]];
    return YES;
};
+ (BOOL)showConfirmation:(void (^)(void))okHandler {
    return [self showConfirmation:okHandler title:nil];
};
+ (BOOL)showConfirmation:(void (^)(void))okHandler cancelHandler:(void (^)(void))cancelHandler {
    return [self showConfirmation:okHandler cancelHandler:cancelHandler title:nil];
}
+ (void)showRestartConfirmation {
    [MGIGAlertPresenter presentAlertFromViewController:topMostController()
                                                  title:MGL(@"GENERAL_UTILS_RESTART_REQUIRED_TEXT")
                                                message:MGL(@"GENERAL_UTILS_MUST_RESTART_APP_APPLY_CHANGE_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_LATER")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_RESTART")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  exit(0);
                                                                              }],
                                                ]];
};

// MARK: Math
+ (NSUInteger)decimalPlacesInDouble:(double)value {
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    [formatter setNumberStyle:NSNumberFormatterDecimalStyle];
    [formatter setMaximumFractionDigits:15]; // Allow enough digits for double precision
    [formatter setMinimumFractionDigits:0];
    [formatter setDecimalSeparator:@"."]; // Force dot for internal logic, then respect locale for final display if needed

    NSString *stringValue = [formatter stringFromNumber:@(value)];

    // Find decimal separator
    NSRange decimalRange = [stringValue rangeOfString:formatter.decimalSeparator];

    if (decimalRange.location == NSNotFound) {
        return 0;
    } else {
        return stringValue.length - (decimalRange.location + decimalRange.length);
    }
}

// Ivars
+ (NSNumber *)numericValueForObj:(id)obj selectorName:(NSString *)selectorName {
    return MGNumericValueForSelector(obj, selectorName);
}

+ (id)getIvarForObj:(id)obj name:(const char *)name {
    Ivar ivar = class_getInstanceVariable(object_getClass(obj), name);
    if (!ivar)
        return nil;

    return object_getIvar(obj, ivar);
}
+ (void)setIvarForObj:(id)obj name:(const char *)name value:(id)value {
    Ivar ivar = class_getInstanceVariable(object_getClass(obj), name);
    if (!ivar)
        return;

    object_setIvarWithStrongDefault(obj, ivar, value);
}

+ (NSString *)igImageNameForImage:(UIImage *)image {
    if (![image isKindOfClass:UIImage.class])
        return nil;
    // IG tags loaded images with their asset name on the ig_imageName property.
    SEL sel = NSSelectorFromString(@"ig_imageName");
    if (![image respondsToSelector:sel])
        return nil;
    @try {
        id name = [image valueForKey:@"ig_imageName"];
        return [name isKindOfClass:NSString.class] ? name : nil;
    }
    @catch (NSException *exception) {
        return nil;
    }
}

+ (BOOL)control:(UIControl *)control hasTapActionContaining:(NSString *)needle {
    if (![control isKindOfClass:UIControl.class] || needle.length == 0)
        return NO;
    @try {
        for (id target in [control allTargets]) {
            id realTarget = (target == [NSNull null]) ? nil : target;
            NSArray<NSString *> *actions = [control actionsForTarget:realTarget
                                                     forControlEvent:UIControlEventTouchUpInside];
            for (NSString *action in actions) {
                if ([action rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    return YES;
                }
            }
        }
    }
    @catch (NSException *exception) {
    }
    return NO;
}

@end
