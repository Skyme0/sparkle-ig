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
static void (^mg_openPostFallback)(void) = nil;
// Separate from the expiry: the window closing is what stops the hook acting on a
// stale push, but the fallback has to be able to run *because* the window closed.
static BOOL mg_openPostPending = NO;
// The redirect lives in a feature hook, so the master kill switch (and safe mode)
// leaves it uninstalled. Arming anyway would strand the caller: no hook means no
// capture, so the post would open behind the Gallery and sit there until the
// window lapsed seconds later. Without the hook we must not arm at all.
static BOOL mg_openPostHooksInstalled = NO;

static BOOL MGOpenPostWindowIsArmed(void) {
    return mg_openPostPending && mg_openPostWindowExpiry != nil && mg_openPostWindowExpiry.timeIntervalSinceNow > 0;
}

static void MGOpenPostDisarm(void) {
    mg_openPostPending = NO;
    mg_openPostWindowExpiry = nil;
    mg_openPostPresenter = nil;
    mg_openPostFallback = nil;
    mg_openPostOnDismiss = nil;
}

// Runs the caller's fallback (the legacy "dismiss the Gallery so the post behind it
// is visible") when the router pushed something we did not recognise, or nothing.
static void MGOpenPostFallbackIfStillArmed(void) {
    if (!mg_openPostPending)
        return;
    void (^fallback)(void) = mg_openPostFallback;
    MGLog(@"OpenPost", @"no single-feed push captured within %.1fs, falling back", kMGOpenPostCaptureWindow);
    MGOpenPostDisarm();
    if (fallback)
        fallback();
}

BOOL MGOpenPostPushMediaURL(NSURL *url, UIViewController *presentingVC, void (^fallback)(void), void (^onDismiss)(void)) {
    if (!url || !presentingVC) {
        return NO;
    }
    // Only the authenticated in-app route pushes a page we can catch. A web
    // permalink resolves through continueUserActivity: into the main feed instead,
    // so it has nothing to redirect and must keep the legacy behaviour.
    if (![url.scheme.lowercaseString isEqualToString:@"instagram"] ||
        ![url.host.lowercaseString isEqualToString:@"media"]) {
        return NO;
    }
    if (!objc_getClass("IGSingleFeedViewController")) {
        return NO;
    }
    if (!mg_openPostHooksInstalled) {
        return NO;
    }
    mg_openPostPresenter = presentingVC;
    mg_openPostFallback = [fallback copy];
    mg_openPostOnDismiss = [onDismiss copy];
    mg_openPostWindowExpiry = [NSDate dateWithTimeIntervalSinceNow:kMGOpenPostCaptureWindow];
    mg_openPostPending = YES;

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
    if (![viewController isKindOfClass:objc_getClass("IGSingleFeedViewController")]) {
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

void MGInstallOpenPostNativePushHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (objc_getClass("IGNavigationController")) {
            %init(MGOpenPostNativePush);
            mg_openPostHooksInstalled = YES;
        } else {
            MGLog(@"OpenPost", @"IGNavigationController missing, open post keeps the legacy route");
        }
    });
}
