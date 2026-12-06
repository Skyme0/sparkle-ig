// Opening a saved post from the Gallery without losing your place.
//
// Instagram's router builds the single-post page itself: handing it
// instagram://media?id=<mediaPK>_<userPK> makes it push an IGSingleFeedViewController
// onto the feed tab's IGNavigationController, roughly 70-90ms later. That is the
// right page, but it lands on a stack behind the Gallery, so the old behaviour had
// to dismiss the Gallery to reveal it -- and dismissing is what loses your place.
//
// So we let the router do all the construction (nothing here knows how to build a
// feed page, and IG keeps that working across versions), then intercept the push
// and redirect the finished view controller onto the same invisible host stack the
// profile push uses. The result is a page that arrives with IG's own transition and
// pops back to the Gallery exactly where you left it.
//
// The interception window is armed immediately before the router is invoked and
// disarmed on the first capture, so the push hook is inert during normal browsing.

#import "../../Utils.h"

#import <UIKit/UIKit.h>

// How long to wait for the router's push. Measured at 68-88ms on IG 440; this is
// generous enough for a slow launch without leaving the hook live if IG changes
// and no push ever arrives.
static const NSTimeInterval kMGOpenPostCaptureWindow = 2.5;

static void (^mg_openPostOnDismiss)(void) = nil;
static NSDate *mg_openPostWindowExpiry = nil;
static __weak UIViewController *mg_openPostPresenter = nil;
// The page the pending route pushes: the single-post page for instagram://media,
// the audio page for an /reels/audio/<id>/ link.
static Class mg_openPostCaptureClass = Nil;
static void (^mg_openPostFallback)(void) = nil;
// Separate from the expiry: the window closing is what stops the hook acting on a
// stale push, but the fallback has to be able to run *because* the window closed.
static BOOL mg_openPostPending = NO;
// The redirect lives in a feature hook, so the master kill switch (and safe mode)
// leaves it uninstalled. Arming anyway would strand the caller: no hook means no
// capture, so the post would open behind the Gallery and sit there until the
// window lapsed seconds later. Without the hook we must not arm at all.
static BOOL mg_openPostHooksInstalled = NO;

void MGOpenPostArmRouterHomeGuard(void);

static BOOL MGOpenPostWindowIsArmed(void) {
    return mg_openPostPending && mg_openPostWindowExpiry != nil && mg_openPostWindowExpiry.timeIntervalSinceNow > 0;
}

static void MGOpenPostDisarm(void) {
    mg_openPostPending = NO;
    mg_openPostWindowExpiry = nil;
    mg_openPostPresenter = nil;
    mg_openPostCaptureClass = Nil;
    mg_openPostFallback = nil;
    mg_openPostOnDismiss = nil;
}

// Runs the caller's fallback (the legacy "dismiss the Gallery so the post behind it
// is visible") when the router pushed something we did not recognise, or nothing.
static void MGOpenPostFallbackIfStillArmed(void) {
    if (!mg_openPostPending)
        return;
    void (^fallback)(void) = mg_openPostFallback;
    MGLog(@"OpenPost", @"no page push captured within %.1fs, falling back", kMGOpenPostCaptureWindow);
    MGOpenPostDisarm();
    if (fallback)
        fallback();
}

// Only routes that push a page of their own can be caught. A post's web permalink
// resolves through continueUserActivity: into the main feed instead, so it has
// nothing to redirect and keeps the legacy behaviour; the authenticated
// instagram://media route pushes the single-post page. An audio page link
// (/reels/audio/<id>/) pushes the audio page from either route.
static Class MGOpenPostCaptureClassForURL(NSURL *url) {
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    if ([scheme isEqualToString:@"instagram"] && [url.host.lowercaseString isEqualToString:@"media"])
        return objc_getClass("IGSingleFeedViewController");
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
        NSMutableArray<NSString *> *segments = [NSMutableArray array];
        for (NSString *segment in [url.path componentsSeparatedByString:@"/"]) {
            if (segment.length > 0)
                [segments addObject:segment.lowercaseString];
        }
        if (segments.count >= 3 && [segments[0] isEqualToString:@"reels"] && [segments[1] isEqualToString:@"audio"])
            return objc_getClass("IGAudioPageViewController");
    }
    return Nil;
}

BOOL MGOpenPostPushMediaURL(NSURL *url, UIViewController *presentingVC, void (^fallback)(void), void (^onDismiss)(void)) {
    if (!url || !presentingVC) {
        return NO;
    }
    Class captureClass = MGOpenPostCaptureClassForURL(url);
    if (!captureClass) {
        return NO;
    }
    if (!mg_openPostHooksInstalled) {
        return NO;
    }
    mg_openPostPresenter = presentingVC;
    mg_openPostCaptureClass = captureClass;
    mg_openPostFallback = [fallback copy];
    mg_openPostOnDismiss = [onDismiss copy];
    mg_openPostWindowExpiry = [NSDate dateWithTimeIntervalSinceNow:kMGOpenPostCaptureWindow];
    mg_openPostPending = YES;
    MGOpenPostArmRouterHomeGuard();

    // Presented UI stays up: the push we are about to intercept never becomes
    // visible, so there is nothing to reveal.
    BOOL routed = [MGUtils openInstagramMediaURL:url dismissingPresentedViewControllers:NO];
    if (!routed) {
        MGOpenPostDisarm();
        return NO;
    }

    // Fires slightly after the window closes. Scheduling it exactly on the expiry
    // raced with the expiry itself: the timer found the window already lapsed, so
    // the fallback silently never ran.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kMGOpenPostCaptureWindow + 0.3) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       MGOpenPostFallbackIfStillArmed();
                   });
    return YES;
}

%group MGOpenPostNativePush

// Hooked on UINavigationController, not IGNavigationController. IGNavigationController
// inherits pushViewController:animated: rather than implementing it, and hooking a
// method a class only inherits does not reliably bind -- an earlier build hooked the
// subclass and the hook never fired once, while the same push showed up immediately
// on the superclass.
%hook UINavigationController

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    if (!MGOpenPostWindowIsArmed()) {
        %orig;
        return;
    }
    if (!mg_openPostCaptureClass || ![viewController isKindOfClass:mg_openPostCaptureClass]) {
        MGLog(@"OpenPost", @"armed, ignoring push of %@", NSStringFromClass(viewController.class));
        %orig;
        return;
    }

    UIViewController *presenter = mg_openPostPresenter;
    void (^onDismiss)(void) = mg_openPostOnDismiss;
    if (!presenter || !presenter.view.window) {
        // The Gallery went away underneath us; let IG have its push so the post
        // is not simply swallowed.
        MGLog(@"OpenPost", @"presenter gone, letting IG push through");
        MGOpenPostDisarm();
        %orig;
        return;
    }

    // Suppressing %orig is the whole point: the page must not land on the feed
    // stack, where it would sit behind the Gallery and strand the back button.
    MGOpenPostDisarm();

    // Out of the router's call stack before presenting. Doing it inline reenters
    // UIKit navigation from inside a push it still believes it is performing.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![MGUtils pushViewControllerOnNativeHost:viewController
                                  fromViewController:presenter
                                           onDismiss:onDismiss]) {
            MGLog(@"OpenPost", @"native host unavailable, presenting captured page directly");
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:viewController];
            nav.modalPresentationStyle = UIModalPresentationFullScreen;
            [presenter presentViewController:nav animated:YES completion:nil];
        }
    });
}

%end

// Instagram's router clears the way before it navigates: ~3ms after the deep link is
// handed over it dismisses whatever is presented, which is our Gallery, and it does
// so from inside Instagram code with no hook of our own involved. That dismissal is
// what used to make the Gallery vanish, and it lands well before the push we want to
// catch (~65ms), so by capture time there was no presenter left to push onto.
//
// While the window is armed we therefore hold our own modal open. The scope is
// deliberately narrow: only inside the window, and only when the thing being
// dismissed belongs to MartyGram. Instagram is dismissing it purely to expose the
// stack it is about to push onto, and we are about to take that push away from it,
// so there is nothing left for the dismissal to accomplish.
// Identity, not class name: the only modal worth holding open is the one the
// pending redirect is going to push onto. Matching on a "MG" prefix would have
// suppressed the dismissal of any MartyGram modal that happened to be up.
//
// Searched downwards through children *and* further presentations, because the
// presenter is not always a direct child of the modal being dismissed: the
// full-screen player sits inside its own navigation controller presented on top of
// the Gallery's, so walking up parentViewController from the player stopped at that
// inner stack and never reached the modal IG was dismissing.
static BOOL MGOpenPostViewControllerContains(UIViewController *root, UIViewController *target) {
    if (!root || !target)
        return NO;
    if (root == target)
        return YES;
    for (UIViewController *child in root.childViewControllers) {
        if (MGOpenPostViewControllerContains(child, target))
            return YES;
    }
    // Only from the actual presenter: -presentedViewController also answers for
    // ancestors, so following it from every node re-walks the same modal subtree
    // once per node.
    UIViewController *presented = root.presentedViewController;
    if (presented.presentingViewController != root)
        return NO;
    return MGOpenPostViewControllerContains(presented, target);
}

static BOOL MGOpenPostPresentsPendingPresenter(UIViewController *presented) {
    return MGOpenPostViewControllerContains(presented, mg_openPostPresenter);
}

%hook UIViewController

- (void)dismissViewControllerAnimated:(BOOL)animated completion:(void (^)(void))completion {
    if (MGOpenPostWindowIsArmed() && MGOpenPostPresentsPendingPresenter(self.presentedViewController)) {
        // Instagram may sequence the rest of the route off this completion, so it
        // still has to run -- it just runs without the dismissal behind it.
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
        return;
    }
    %orig;
}

%end

%end

// Instagram's router takes you "home" before it navigates to a deep link: it
// focuses the tab bar, which scrolls the feed to the top when Home is the current
// tab, then re-selects Home as a tab bar action, which reaches the feed's home tap
// handler with every argument nil and clears injected posts, scrolls again and
// runs a Home-button refresh. MartyGram's own opens (a post pushed onto a native
// host, a profile link from the clipboard) never show the feed, so that reset
// happens unseen and only shows once you go back. Inside the guard window the
// calls are the router's, not the user's, so they are dropped.
//
// 410 has one feed controller. Newer builds split it into the Home tab's Swift
// wrapper and ObjC/Swift feed twins, each with its own entry point, so every one
// of them is guarded. The window is never armed for a post permalink, the one
// route that lands in the feed and needs the home tap, so inside it every home
// tap is the router's, including one carrying the profile link as its deeplinkURL.

static const NSTimeInterval kMGRouterHomeGuardWindow = 2.0;
static NSDate *mg_routerHomeGuardExpiry = nil;

void MGOpenPostArmRouterHomeGuard(void) {
    mg_routerHomeGuardExpiry = [NSDate dateWithTimeIntervalSinceNow:kMGRouterHomeGuardWindow];
}

static BOOL MGRouterHomeGuardIsArmed(void) {
    if (MGOpenPostWindowIsArmed())
        return YES;
    return mg_routerHomeGuardExpiry != nil && mg_routerHomeGuardExpiry.timeIntervalSinceNow > 0;
}

typedef NS_ENUM(NSUInteger, MGRouterHomeGuardSlot) {
    MGRouterHomeGuardSlotHomeTap,
    MGRouterHomeGuardSlotResetTap,
    MGRouterHomeGuardSlotScrollToTop,
    MGRouterHomeGuardSlotTappedTabBar,
    MGRouterHomeGuardSlotHomeButtonScroll,
    MGRouterHomeGuardSlotRefresh,
    MGRouterHomeGuardSlotCount,
};

static const char *const kMGRouterHomeGuardClassNames[] = {
    "IGMainFeedViewController",
    "IGMainFeedViewController_objc",
    "_TtC15IGMainFeedSwift30IGMainFeedViewController_swift",
    "_TtC14IGHomeMainFeed28IGHomeMainFeedViewController",
};
#define MG_ROUTER_HOME_GUARD_CLASS_COUNT (sizeof(kMGRouterHomeGuardClassNames) / sizeof(kMGRouterHomeGuardClassNames[0]))

static IMP mg_routerHomeGuardOrig[MG_ROUTER_HOME_GUARD_CLASS_COUNT][MGRouterHomeGuardSlotCount];
static Class mg_routerHomeGuardClasses[MG_ROUTER_HOME_GUARD_CLASS_COUNT];

// The hooked class, not the receiver's: a subclass instance must call the
// original of the class whose implementation was replaced.
static IMP MGRouterHomeGuardOrig(id self, MGRouterHomeGuardSlot slot) {
    for (Class cls = object_getClass(self); cls; cls = class_getSuperclass(cls)) {
        for (NSUInteger i = 0; i < MG_ROUTER_HOME_GUARD_CLASS_COUNT; i++) {
            if (mg_routerHomeGuardClasses[i] == cls && mg_routerHomeGuardOrig[i][slot])
                return mg_routerHomeGuardOrig[i][slot];
        }
    }
    return NULL;
}

static void mg_guardHomeTap(id self, SEL _cmd, id mediaID, id shortcode, id url) {
    if (MGRouterHomeGuardIsArmed()) {
        MGLog(@"OpenPost", @"dropping the router's home tab tap on %@", NSStringFromClass([self class]));
        return;
    }
    IMP orig = MGRouterHomeGuardOrig(self, MGRouterHomeGuardSlotHomeTap);
    if (orig)
        ((void (*)(id, SEL, id, id, id))orig)(self, _cmd, mediaID, shortcode, url);
}

static void mg_guardResetTap(id self, SEL _cmd, BOOL reset) {
    if (MGRouterHomeGuardIsArmed()) {
        MGLog(@"OpenPost", @"dropping the router's home tab reset on %@", NSStringFromClass([self class]));
        return;
    }
    IMP orig = MGRouterHomeGuardOrig(self, MGRouterHomeGuardSlotResetTap);
    if (orig)
        ((void (*)(id, SEL, BOOL))orig)(self, _cmd, reset);
}

static void mg_guardScrollToTop(id self, SEL _cmd, BOOL animated) {
    if (MGRouterHomeGuardIsArmed()) {
        MGLog(@"OpenPost", @"dropping the router's feed scroll to top on %@", NSStringFromClass([self class]));
        return;
    }
    IMP orig = MGRouterHomeGuardOrig(self, MGRouterHomeGuardSlotScrollToTop);
    if (orig)
        ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
}

// Home-button refresh reason; the other reasons (pull, warm start) are not the router's.
static const long long kMGRouterHomeGuardRefreshReason = 5;

static void mg_guardRefresh(id self, SEL _cmd, long long reason, BOOL animated) {
    if (reason == kMGRouterHomeGuardRefreshReason && MGRouterHomeGuardIsArmed()) {
        MGLog(@"OpenPost", @"dropping the router's home refresh on %@", NSStringFromClass([self class]));
        return;
    }
    IMP orig = MGRouterHomeGuardOrig(self, MGRouterHomeGuardSlotRefresh);
    if (orig)
        ((void (*)(id, SEL, long long, BOOL))orig)(self, _cmd, reason, animated);
}

static void mg_guardVoid(id self, SEL _cmd, MGRouterHomeGuardSlot slot) {
    if (MGRouterHomeGuardIsArmed()) {
        MGLog(@"OpenPost", @"dropping the router's %@ on %@", NSStringFromSelector(_cmd), NSStringFromClass([self class]));
        return;
    }
    IMP orig = MGRouterHomeGuardOrig(self, slot);
    if (orig)
        ((void (*)(id, SEL))orig)(self, _cmd);
}

static void mg_guardTappedTabBar(id self, SEL _cmd) {
    mg_guardVoid(self, _cmd, MGRouterHomeGuardSlotTappedTabBar);
}

static void mg_guardHomeButtonScroll(id self, SEL _cmd) {
    mg_guardVoid(self, _cmd, MGRouterHomeGuardSlotHomeButtonScroll);
}

// Only methods the class implements itself: hooking an inherited one would add
// an override that shadows a guarded superclass for no gain.
static BOOL MGClassImplementsSelector(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count && !found; i++) {
        found = method_getName(methods[i]) == selector;
    }
    free(methods);
    return found;
}

static void MGInstallRouterHomeGuard(void) {
    struct {
        SEL selector;
        IMP replacement;
    } const slots[MGRouterHomeGuardSlotCount] = {
        [MGRouterHomeGuardSlotHomeTap] = {@selector(handleTapOnHomeTabWithHoistedMediaID:hoistedMediaShortcode:deeplinkURL:), (IMP)mg_guardHomeTap},
        [MGRouterHomeGuardSlotResetTap] = {NSSelectorFromString(@"handleTapOnHomeTabWithResetInjectedMedias:"), (IMP)mg_guardResetTap},
        [MGRouterHomeGuardSlotScrollToTop] = {@selector(scrollToTopAnimated:), (IMP)mg_guardScrollToTop},
        [MGRouterHomeGuardSlotTappedTabBar] = {NSSelectorFromString(@"scrollToTopOnTappedTabBar"), (IMP)mg_guardTappedTabBar},
        [MGRouterHomeGuardSlotHomeButtonScroll] = {NSSelectorFromString(@"handleScrollToTopOnHomeButtonOrIconTapWithManualScroll"), (IMP)mg_guardHomeButtonScroll},
        [MGRouterHomeGuardSlotRefresh] = {NSSelectorFromString(@"refreshFeedWithFetchReason:animated:"), (IMP)mg_guardRefresh},
    };
    for (NSUInteger i = 0; i < MG_ROUTER_HOME_GUARD_CLASS_COUNT; i++) {
        Class cls = objc_getClass(kMGRouterHomeGuardClassNames[i]);
        if (!cls)
            continue;
        mg_routerHomeGuardClasses[i] = cls;
        for (NSUInteger slot = 0; slot < MGRouterHomeGuardSlotCount; slot++) {
            if (!MGClassImplementsSelector(cls, slots[slot].selector))
                continue;
            MSHookMessageEx(cls, slots[slot].selector, slots[slot].replacement, &mg_routerHomeGuardOrig[i][slot]);
        }
    }
}

void MGInstallOpenPostNativePushHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (objc_getClass("IGNavigationController")) {
            %init(MGOpenPostNativePush);
            mg_openPostHooksInstalled = YES;
        } else {
            MGLog(@"OpenPost", @"IGNavigationController missing, open post keeps the legacy route");
        }
        MGInstallRouterHomeGuard();
    });
}
