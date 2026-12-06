// Opens links that Instagram would load in its own browser in a Safari view
// controller or Safari instead. Neither shares Instagram's web session or its
// injected page scripts, and the l.instagram.com redirect plus click-tracking
// query items are removed before the destination is contacted.
//
// Three layers: IGBrowserController reroutes the tap before Instagram's browser
// is built. The present interception catches a browser container presented by
// any other path before its page loads, and the IGBrowserNavigationController
// fallback covers containers that reach the screen without either.

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/Links/MGWebLinkOpener.h"
#import "../../Utils.h"

static const void *kMGBrowserSessionRoutedKey = &kMGBrowserSessionRoutedKey;
static const void *kMGBrowserNavigationPendingURLKey = &kMGBrowserNavigationPendingURLKey;
static const void *kMGBrowserContainerHandledKey = &kMGBrowserContainerHandledKey;
static const void *kMGBrowserSessionMarkedURLKey = &kMGBrowserSessionMarkedURLKey;

// Bound at install time; lets the present interception below recognise the
// browser containers without paying NSClassFromString on every modal in the app.
static Class gMGBrowserNavigationControllerClass = Nil;
static Class gMGBrowserViewControllerClass = Nil;

// Bypass for the ask -> Instagram replay on the presentBrowser path: the
// replayed %orig must not sheet again. Set only for the duration of that call.
static IGBrowserSession *gMGBrowserReplaySession = nil;

// A session mark is a handoff token for ONE approved presentation, not a
// permanent verdict: IG recycles session objects (hot instances, same-link
// retaps), so a sticky mark would silently skip future prompts. Marks are
// cleared when consumed, when their container is dismissed, and when a tap
// entry point sees a stale one. The marked URL tells a continuing restore
// (same URL) apart from a recycled session carrying a new link.
static NSString *MGBrowserMarkedURL(IGBrowserSession *session) {
    id marked = objc_getAssociatedObject(session, kMGBrowserSessionMarkedURLKey);
    return [marked isKindOfClass:[NSString class]] ? marked : nil;
}

static void MGBrowserMarkSession(IGBrowserSession *session, NSString *urlString) {
    if (!session)
        return;
    objc_setAssociatedObject(session, kMGBrowserSessionRoutedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(session, kMGBrowserSessionMarkedURLKey, urlString, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void MGBrowserClearSessionMark(IGBrowserSession *session) {
    if (!session)
        return;
    objc_setAssociatedObject(session, kMGBrowserSessionRoutedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(session, kMGBrowserSessionMarkedURLKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void MGBrowserClearContainerMark(UIViewController *container) {
    if (!container)
        return;
    objc_setAssociatedObject(container, kMGBrowserContainerHandledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id MGBrowserSessionObject(id session, SEL getter, const char *ivarName) {
    if ([session respondsToSelector:getter])
        return ((id (*)(id, SEL))objc_msgSend)(session, getter);
    Ivar ivar = class_getInstanceVariable([session class], ivarName);
    return ivar ? object_getIvar(session, ivar) : nil;
}

// Raw http(s) URL carried by the session (request first, destination fallback),
// or nil. Pure extraction, no policy checks: callers compare it (recycling
// detection) or feed it into MGBrowserSessionReroutableURL for the decision.
static NSURL *MGBrowserSessionPickedURL(IGBrowserSession *session) {
    if (!session)
        return nil;
    NSURLRequest *request = MGBrowserSessionObject(session, NSSelectorFromString(@"urlRequest"), "_urlRequest");
    NSURL *rawURL = [request isKindOfClass:[NSURLRequest class]] ? request.URL : nil;
    id destination = MGBrowserSessionObject(session, NSSelectorFromString(@"destinationURL"), "_destinationURL");
    NSURL *destinationURL = [destination isKindOfClass:[NSURL class]] ? destination : nil;
    return MGWebLinkIsWebURL(rawURL) ? rawURL : destinationURL;
}

// The cleaned destination to open outside Instagram, or nil when the session has
// to stay in Instagram's browser: sign-in handoffs and lead forms report back to
// the app, Instant Experience pages talk to it through a script bridge, and Meta's
// own pages need the signed-in session.
static NSURL *MGBrowserSessionReroutableURL(IGBrowserSession *session, NSURL *picked) {
    if (!session)
        return nil;
    id webAuth = MGBrowserSessionObject(session, @selector(webAuthenticationRequest), "_webAuthenticationRequest");
    id leadForm = MGBrowserSessionObject(session, @selector(leadGenFormId), "_leadGenFormId");
    id scriptHandler = MGBrowserSessionObject(session, NSSelectorFromString(@"scriptMessageHandler"), "_scriptMessageHandler");
    if (webAuth || leadForm || scriptHandler) {
        MGLog(@"Browser", @"Kept in Instagram's browser: %@", webAuth ? @"sign-in" : (leadForm ? @"lead form" : @"script bridge"));
        return nil;
    }

    if (!MGWebLinkIsWebURL(picked))
        return nil;

    NSURL *cleaned = MGWebLinkCleanedURL(picked);
    if (!MGWebLinkIsWebURL(cleaned) || MGWebLinkIsMetaOwnedURL(cleaned)) {
        MGLog(@"Browser", @"Kept in Instagram's browser: Meta host=%@", cleaned.host ?: @"(none)");
        return nil;
    }
    return cleaned;
}

static UIViewController *MGBrowserLinkPresenter(UIViewController *candidate) {
    UIViewController *presenter = candidate.view.window ? candidate : topMostController();
    for (NSUInteger depth = 0; depth < 8; depth++) {
        UIViewController *presented = presenter.presentedViewController;
        if (!presented || presented.isBeingDismissed)
            break;
        presenter = presented;
    }
    return presenter;
}

static BOOL MGBrowserIsKnownContainer(UIViewController *vc) {
    return (gMGBrowserNavigationControllerClass && [vc isKindOfClass:gMGBrowserNavigationControllerClass]) ||
           (gMGBrowserViewControllerClass && [vc isKindOfClass:gMGBrowserViewControllerClass]);
}

// Shared present decision. Returns the outside URL when `container` needs a
// new decision with a reroutable session, else nil for pass-through. Nothing
// is approved here; the caller's Instagram handler marks the container. A
// marked session presenting the same URL is the approved restore flow and is
// consumed one-shot; anything else decides fresh.
static NSURL *MGBrowserRerouteURL(UIViewController *container, NSString *mode, NSString *tag) {
    if (objc_getAssociatedObject(container, kMGBrowserContainerHandledKey))
        return nil;
    IGBrowserSession *session = nil;
    if ([(id)container respondsToSelector:@selector(browserSession)])
        session = [(id)container browserSession];
    if (!session || [mode isEqualToString:MGWebLinkOpenModeInstagram])
        return nil;
    NSURL *picked = MGBrowserSessionPickedURL(session);
    NSString *marked = MGBrowserMarkedURL(session);
    if (marked.length > 0 && picked && [marked isEqualToString:picked.absoluteString]) {
        MGBrowserClearSessionMark(session);
        objc_setAssociatedObject(container, kMGBrowserContainerHandledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }
    MGBrowserClearSessionMark(session);
    NSURL *url = MGBrowserSessionReroutableURL(session, picked);
    if (url)
        MGLog(@"Browser", @"%@: rerouting host=%@ mode=%@", tag, url.host ?: @"(none)", mode);
    return url;
}

%group MGBrowserLinkRoutingHooks

%hook IGBrowserController
- (void)presentBrowserWithBrowserSession:(IGBrowserSession *)session viewController:(UIViewController *)controller presentingPanGesture:(id)gesture forceFreshLoad:(BOOL)forceFreshLoad {
    NSString *mode = MGBrowserLinkOpeningMode();
    // IGBrowserController looks transient (per-tap): the ask sheet outlives the
    // original call, so the fallback below must keep the controller alive.
    // mgController is referenced inside the block to force a strong capture.
    IGBrowserController *mgController = (IGBrowserController *)self;
    // Approved ask -> Instagram replay: approved synchronously, never sheets again.
    if (session && session == gMGBrowserReplaySession) {
        gMGBrowserReplaySession = nil;
        %orig;
        return;
    }
    // A tap is always a new decision: a stale mark means the session object was
    // recycled, and it must never suppress this tap's prompt.
    MGBrowserClearSessionMark(session);
    if ([mode isEqualToString:MGWebLinkOpenModeInstagram]) {
        %orig;
        return;
    }
    NSURL *picked = MGBrowserSessionPickedURL(session);
    NSURL *url = MGBrowserSessionReroutableURL(session, picked);
    if (!url) {
        %orig;
        return;
    }

    MGLog(@"Browser", @"presentBrowser: rerouting host=%@ mode=%@", url.host ?: @"(none)", mode);
    MGOpenWebLink(url, mode, MGBrowserLinkPresenter(controller), ^{
        (void)mgController;
        // Approve only once the user picked Instagram: the mark lets the
        // container this replay presents pass the present interception.
        MGBrowserMarkSession(session, picked.absoluteString);
        // %orig calls the original IMP directly and never re-enters this hook,
        // so the bypass only matters if IG re-enters presentBrowser itself.
        gMGBrowserReplaySession = session;
        %orig(session, controller, gesture, forceFreshLoad);
        gMGBrowserReplaySession = nil;
    });
}
%end

// Safety net for launch paths that present the browser container without
// going through IGBrowserController: catches it while it is still just a
// presentation request, so the page never loads. Every other modal costs two
// class checks and falls straight through.
%hook UIViewController
- (void)presentViewController:(UIViewController *)viewControllerToPresent
                     animated:(BOOL)animated
                   completion:(void (^)(void))completion {
    if (MGBrowserIsKnownContainer(viewControllerToPresent)) {
        NSString *mode = MGBrowserLinkOpeningMode();
        NSURL *url = MGBrowserRerouteURL(viewControllerToPresent, mode, @"Intercept present");
        if (url) {
            UIViewController *presenter = MGBrowserLinkPresenter((UIViewController *)self);
            MGOpenWebLink(url, mode, presenter, ^{
                // Keeps the nav fallback from rerouting the approved container.
                objc_setAssociatedObject(viewControllerToPresent, kMGBrowserContainerHandledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                %orig(viewControllerToPresent, animated, completion);
            });
            return;
        }
    }
    %orig;
}
%end

// Note: there is deliberately no push interception. IGBrowserViewController
// declares push unsupported, and device logs on both supported IG versions
// never showed a browser container being pushed. If that ever changes, add a
// UINavigationController push hook mirroring the present one.

// Fallback for launch paths that build the browser without going through
// IGBrowserController. The container is hidden before it shows, then dismissed
// once its presentation settles, since dismissing mid-transition is ignored.
%hook IGBrowserNavigationController
- (void)viewWillAppear:(BOOL)animated {
    IGBrowserNavigationController *browser = (IGBrowserNavigationController *)self;
    IGBrowserSession *session = [browser respondsToSelector:@selector(browserSession)] ? browser.browserSession : nil;
    NSString *mode = MGBrowserLinkOpeningMode();
    if (objc_getAssociatedObject(self, kMGBrowserContainerHandledKey) || !browser.isBeingPresented || !session ||
        [mode isEqualToString:MGWebLinkOpenModeInstagram]) {
        %orig;
        return;
    }
    NSURL *picked = MGBrowserSessionPickedURL(session);
    NSString *marked = MGBrowserMarkedURL(session);
    if (marked.length > 0 && picked && [marked isEqualToString:picked.absoluteString]) {
        MGBrowserClearSessionMark(session);
        objc_setAssociatedObject(self, kMGBrowserContainerHandledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig;
        return;
    }
    MGBrowserClearSessionMark(session);
    NSURL *url = MGBrowserSessionReroutableURL(session, picked);
    if (url) {
        MGLog(@"Browser", @"Nav fallback: rerouting host=%@ mode=%@", url.host ?: @"(none)", mode);
        objc_setAssociatedObject(self, kMGBrowserNavigationPendingURLKey, url, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        browser.view.hidden = YES;
    }
    %orig;
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    NSURL *url = objc_getAssociatedObject(self, kMGBrowserNavigationPendingURLKey);
    if (!url)
        return;
    objc_setAssociatedObject(self, kMGBrowserNavigationPendingURLKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UINavigationController *browser = (UINavigationController *)self;
    UIViewController *presenter = browser.presentingViewController;
    NSString *mode = MGBrowserLinkOpeningMode();
    [browser dismissViewControllerAnimated:NO completion:^{
        browser.view.hidden = NO;
        MGOpenWebLink(url, mode, MGBrowserLinkPresenter(presenter), ^{
            // Approve only on this choice, so the restore passes the present
            // interception and this hook. The container mark alone carries it.
            objc_setAssociatedObject(browser, kMGBrowserContainerHandledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [MGBrowserLinkPresenter(presenter) presentViewController:browser animated:YES completion:nil];
        });
    }];
}

// Marks die with the decided presentation: once the user dismisses the
// approved Instagram browser, the session is fresh again and the next tap
// prompts. Covering presentations (share sheets etc.) don't dismiss, so they
// can't clear a live decision early.
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (vc.isBeingDismissed || vc.isMovingFromParentViewController) {
        IGBrowserNavigationController *browser = (IGBrowserNavigationController *)self;
        IGBrowserSession *session = [browser respondsToSelector:@selector(browserSession)] ? browser.browserSession : nil;
        MGBrowserClearSessionMark(session);
        MGBrowserClearContainerMark(self);
    }
}
%end

%end

// Same lifetime rule for the unwrapped browser view controller, in case a path
// presents it without the navigation wrapper. Separate group so a missing class
// only drops this hook.
%group MGBrowserViewControllerHooks

%hook IGBrowserViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (((UIViewController *)self).isBeingDismissed || ((UIViewController *)self).isMovingFromParentViewController) {
        IGBrowserSession *session = [(id)self respondsToSelector:@selector(browserSession)] ? [(id)self browserSession] : nil;
        MGBrowserClearSessionMark(session);
        MGBrowserClearContainerMark((UIViewController *)self);
    }
}
%end

%end

extern "C" void MGInstallBrowserLinkRoutingHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class controllerClass = NSClassFromString(@"IGBrowserController");
        Class navigationClass = NSClassFromString(@"IGBrowserNavigationController");
        Class browserVCClass = NSClassFromString(@"IGBrowserViewController");
        if (!controllerClass || !navigationClass) {
            MGLog(@"Browser", @"Browser classes missing controller=%@ navigation=%@", controllerClass ? @"YES" : @"NO", navigationClass ? @"YES" : @"NO");
            return;
        }
        gMGBrowserNavigationControllerClass = navigationClass;
        gMGBrowserViewControllerClass = browserVCClass;
        %init(MGBrowserLinkRoutingHooks,
              IGBrowserController = controllerClass,
              IGBrowserNavigationController = navigationClass);
        if (browserVCClass)
            %init(MGBrowserViewControllerHooks, IGBrowserViewController = browserVCClass);
        MGLog(@"Browser", @"Browser link routing hooks installed browserVC=%@", browserVCClass ? @"YES" : @"NO");
    });
}
