// Hide Instants in Inbox: keeps the Instants card stack off the Direct inbox,
// the same result as Instagram's own "Hide Instants in inbox" setting, which is
// server-stored and only offered to accounts inside its rollout.
//
// Only selectors Instagram reaches through objc_msgSend are hooked. The peek is
// presented and laid out from the inbox controllers and the inbox camera media
// coordinator; the presentation manager's own configure/visibility methods are
// only ever called from Swift and would never fire.
//
// Every hook reads the pref at call time. Turning it on detaches a card that is
// already mounted in any live inbox straight away (the settings switch posts
// MGInstantsHideInInboxDidChangeNotification); turning it off lets the next peek
// attempt mount it again.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Utils.h"

static NSString *const kMGInstantsHideInInboxPref = @"instants_hide_in_inbox";

static NSString *const kMGInstantsHideInInboxDidChangeNotification = @"MGInstantsHideInInboxDidChangeNotification";

static BOOL MGInstantsHideInInboxEnabled(void) {
    return [MGUtils getBoolPref:kMGInstantsHideInInboxPref];
}

// Inboxes whose peek hooks have fired, so a pref change can reach one that is
// not laying out right now (e.g. sitting under the Settings sheet). Weak, so a
// dismissed inbox drops out on its own. Main thread only.
static NSHashTable<UIViewController *> *MGInstantsSeenInboxes(void) {
    static NSHashTable *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

static void MGInstantsRememberInbox(UIViewController *inbox) {
    if (NSThread.isMainThread && inbox)
        [MGInstantsSeenInboxes() addObject:inbox];
}

// The card is shared with the profile corner stack, so it is only detached when
// it currently sits inside this inbox. Detaching rather than hiding leaves no
// state behind for the next host that mounts it.
static void MGInstantsDetachInboxCard(UIViewController *inbox) {
    if (!inbox.isViewLoaded || ![inbox respondsToSelector:@selector(userSession)])
        return;
    IGUserSession *session = [(id)inbox userSession];
    if (![session respondsToSelector:@selector(quickSnapPresentationManager)])
        return;
    id manager = [session quickSnapPresentationManager];
    if (![manager respondsToSelector:@selector(cardView)])
        return;
    UIView *card = [manager cardView];
    if ([card isKindOfClass:UIView.class] && card.superview && [card isDescendantOfView:inbox.view])
        [card removeFromSuperview];
}

%group MGInstantsHideInInboxObjCHooks
%hook IGDirectInboxViewController
- (void)tryShowQuickSnapPeek {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}

- (void)networkingCoordinator_layoutQuickSnapPeekIfNeeded {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}

- (void)cameraMediaLayoutQuickSnapPeekIfNeeded {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}
%end
%end

%group MGInstantsHideInInboxSwiftHooks
%hook IGDirectInboxSwiftViewController
- (void)tryShowQuickSnapPeek {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}

- (void)networkingCoordinator_layoutQuickSnapPeekIfNeeded {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}

- (void)cameraMediaLayoutQuickSnapPeekIfNeeded {
    MGInstantsRememberInbox(self);
    if (MGInstantsHideInInboxEnabled())
        return MGInstantsDetachInboxCard(self);
    %orig;
}
%end
%end

// The coordinator has no view of its own; its inbox delegate's layout hooks
// above take care of a card that is already mounted.
%group MGInstantsHideInInboxCoordinatorHooks
%hook IGDirectInboxCameraMediaCoordinator
- (void)tryShowQuickSnapPeek {
    if (MGInstantsHideInInboxEnabled())
        return;
    %orig;
}
%end
%end

%group MGInstantsHideInInboxGateHooks
%hook IGQuickSnapExperimentationHelper
+ (BOOL)isQuicksnapEnabledInInbox:(id)session {
    if (MGInstantsHideInInboxEnabled())
        return NO;
    return %orig;
}
%end
%end

static BOOL MGInstantsInboxClassHasPeek(Class cls) {
    return cls && class_getInstanceMethod(cls, @selector(tryShowQuickSnapPeek)) &&
           class_getInstanceMethod(cls, @selector(networkingCoordinator_layoutQuickSnapPeekIfNeeded)) &&
           class_getInstanceMethod(cls, @selector(cameraMediaLayoutQuickSnapPeekIfNeeded));
}

extern "C" void MGInstallInstantsHideInInboxHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Builds without the modern inbox peek (410.1.0 has no Instants) get
        // nothing, so no hook lands on a missing selector.
        Class objcInbox = MGDirectObjCInboxClass();
        if (MGInstantsInboxClassHasPeek(objcInbox))
            %init(MGInstantsHideInInboxObjCHooks, IGDirectInboxViewController = objcInbox);

        Class swiftInbox = MGDirectSwiftInboxClass();
        if (MGInstantsInboxClassHasPeek(swiftInbox))
            %init(MGInstantsHideInInboxSwiftHooks, IGDirectInboxSwiftViewController = swiftInbox);

        Class coordinator = MGResolveIGClass(@"IGDirectInboxViewControllerSwift.IGDirectInboxCameraMediaCoordinator", nil);
        if (coordinator && class_getInstanceMethod(coordinator, @selector(tryShowQuickSnapPeek)))
            %init(MGInstantsHideInInboxCoordinatorHooks, IGDirectInboxCameraMediaCoordinator = coordinator);

        Class helper = MGResolveIGClass(@"IGQuickSnapExperimentation.IGQuickSnapExperimentationHelper", nil);
        if (helper && class_getClassMethod(helper, @selector(isQuicksnapEnabledInInbox:)))
            %init(MGInstantsHideInInboxGateHooks, IGQuickSnapExperimentationHelper = helper);

        [[NSNotificationCenter defaultCenter] addObserverForName:kMGInstantsHideInInboxDidChangeNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          if (!MGInstantsHideInInboxEnabled())
                                                              return;
                                                          for (UIViewController *inbox in MGInstantsSeenInboxes().allObjects)
                                                              MGInstantsDetachInboxCard(inbox);
                                                      }];

        MGLog(@"Instants", @"[MartyGram] Instants hide-in-inbox hooks installed");
    });
}
