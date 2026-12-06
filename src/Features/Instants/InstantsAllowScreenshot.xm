#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "../../App/MGPerfMeter.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../Utils.h"
#import "InstantsResolver.h"

static NSString *const kMGInstantsAllowScreenshotPref = @"instants_allow_screenshot";

static BOOL MGInstantsAllowScreenshotEnabled(void) {
    return [MGUtils getBoolPref:kMGInstantsAllowScreenshotPref];
}

// class_getName + strstr rather than NSStringFromClass + containsString:. This
// runs once per view controller per walk, and the NSString version allocated and
// did a locale-aware search every time.
static inline BOOL MGInstantsClassIsQuickSnap(Class cls) {
    const char *name = cls ? class_getName(cls) : NULL;
    return name && strstr(name, "QuickSnap") != NULL;
}

// -presentedViewController returns the controller presented by the receiver *or
// by any of its ancestors*, so recursing into it from every node re-walks the
// same modal subtree once per node - exponential in nav depth. Follow it only
// from the controller that actually presented it.
static BOOL MGInstantsViewControllerTreeContainsQuickSnap(UIViewController *controller) {
    if (!controller)
        return NO;
    if (MGInstantsClassIsQuickSnap(controller.class))
        return YES;
    for (UIViewController *child in controller.childViewControllers) {
        if (MGInstantsViewControllerTreeContainsQuickSnap(child))
            return YES;
    }
    UIViewController *presented = controller.presentedViewController;
    if (presented.presentingViewController != controller)
        return NO;
    return MGInstantsViewControllerTreeContainsQuickSnap(presented);
}

// The bypass check sits behind hooks on NSNotificationCenter and UIScreen, both
// of which are hit thousands of times a second, so the answer is cached for a
// fraction of a second. An Instant cannot appear and be screenshotted inside that
// window, and the walk touches UIKit - which means it must not run off the main
// thread at all, and notifications are posted from every thread there is.
static const CFTimeInterval kMGInstantsBypassTTL = 0.2;
static BOOL mgInstantsBypassCached = NO;
static CFTimeInterval mgInstantsBypassCachedAt = 0;

static BOOL MGInstantsScreenshotBypassComputeOnMain(void) {
    MG_PERF_SCOPE(@"InstantsAllowScreenshot.treeWalk");
    if (!MGInstantsAllowScreenshotEnabled())
        return NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (MGInstantsViewControllerTreeContainsQuickSnap(window.rootViewController)) {
                // Never bypass Instagram's own screenshot protection (the
                // secure-field blank-out, the capture-cover label, and the
                // "user took a screenshot" notification to the sender) for a
                // protected account's instant — it stays exactly as stock
                // Instagram behaves, regardless of this installer's setting.
                if (MGIsProtectedUsername(MGInstantsResolveCurrentAuthorUsername(window)))
                    return NO;
                return YES;
            }
        }
    }
    return NO;
}

static BOOL MGInstantsScreenshotBypassActive(void) {
    if (!NSThread.isMainThread)
        return mgInstantsBypassCached;

    CFTimeInterval now = CACurrentMediaTime();
    if (now - mgInstantsBypassCachedAt < kMGInstantsBypassTTL)
        return mgInstantsBypassCached;

    mgInstantsBypassCachedAt = now;
    mgInstantsBypassCached = MGInstantsScreenshotBypassComputeOnMain();
    return mgInstantsBypassCached;
}

static BOOL MGInstantsIsScreenshotCoverText(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length == 0)
        return NO;
    NSString *lower = text.lowercaseString;
    return [lower containsString:@"screenshot or record"] ||
           [lower containsString:@"only meant to be viewed once"] ||
           [lower containsString:@"only meant to be replayed once"];
}

static UIView *MGInstantsTopAncestorBelowWindow(UIView *view) {
    UIView *current = view;
    while (current.superview && ![current.superview isKindOfClass:UIWindow.class]) {
        current = current.superview;
    }
    return current.superview ? current : nil;
}

static UITextField *MGInstantsSecureTextFieldAncestor(UIView *view) {
    UIView *parent = view.superview;
    while (parent) {
        if ([parent isKindOfClass:UITextField.class])
            return (UITextField *)parent;
        parent = parent.superview;
    }
    return nil;
}

%group MGInstantsAllowScreenshotHooks

%hook UIScreen
- (BOOL)isCaptured {
    if (MGInstantsScreenshotBypassActive())
        return NO;
    return %orig;
}
%end

%hook NSNotificationCenter

// Name first, always. This hook sees every notification the app posts, and the
// bypass check walks the view-controller tree - testing it first made every
// notification in Instagram pay for a full tree walk, which is quadratic against
// navigation depth and froze the app after a few screens.
- (void)postNotificationName:(NSNotificationName)name object:(id)object userInfo:(NSDictionary *)userInfo {
    if ([name isEqualToString:UIApplicationUserDidTakeScreenshotNotification] &&
        MGInstantsScreenshotBypassActive())
        return;
    %orig;
}

- (void)postNotificationName:(NSNotificationName)name object:(id)object {
    if ([name isEqualToString:UIApplicationUserDidTakeScreenshotNotification] &&
        MGInstantsScreenshotBypassActive())
        return;
    %orig;
}
%end

%hook UITextField
- (void)setSecureTextEntry:(BOOL)secureTextEntry {
    if (secureTextEntry && MGInstantsScreenshotBypassActive() && !MGChromeCanvasOwnsSecureField((UITextField *)self)) {
        %orig(NO);
        return;
    }
    %orig;
}
%end

%hook UILabel
- (void)setText:(NSString *)text {
    %orig;
    // Text check first (cheap string scan, almost always false) — avoids the
    // expensive pref read + VC-tree walk for every label in the app.
    if (!MGInstantsIsScreenshotCoverText(text) || !MGInstantsScreenshotBypassActive())
        return;
    UILabel *label = (UILabel *)self;
    UIView *cover = MGInstantsTopAncestorBelowWindow(label) ?: label.superview ?
                                                                                : label;
    cover.hidden = YES;
    cover.alpha = 0.0;
    label.hidden = YES;
    label.alpha = 0.0;

    UITextField *secureField = MGInstantsSecureTextFieldAncestor(cover);
    if (secureField.secureTextEntry && !MGChromeCanvasOwnsSecureField(secureField)) {
        secureField.secureTextEntry = NO;
    }
}
%end

%end

extern "C" void MGInstallInstantsAllowScreenshotHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGInstantsAllowScreenshotHooks);
        MGLog(@"Instants", @"[MartyGram] Instants allow screenshot hooks installed");
    });
}
