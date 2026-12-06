#import "../../Utils.h"
#import <objc/runtime.h>
#import "../../App/MGPerfMeter.h"

static const void *kMGProfileHeaderSavedHiddenKey = &kMGProfileHeaderSavedHiddenKey;
static const void *kMGProfileHeaderSavedAlphaKey = &kMGProfileHeaderSavedAlphaKey;

// Tracks whether we've ever hidden anything, so the disabled/default case can
// skip the subtree walk entirely (and only pays it once to restore after a
// toggle-off).
static BOOL sMGProfileControlsEverApplied = NO;

static BOOL MGProfileViewIsThreadsButton(UIView *view) {
    NSString *identifier = view.accessibilityIdentifier ?: @"";
    if ([identifier isEqualToString:@"profile-app-switch-button"])
        return YES;
    NSString *label = view.accessibilityLabel ?: @"";
    if ([label rangeOfString:@"switch to threads" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    return NO;
}

static BOOL MGProfileViewIsNotesBubble(UIView *view) {
    NSString *className = NSStringFromClass(view.class);
    return [className containsString:@"IGDirectNotesThoughtBubbleView"];
}

static void MGApplyProfileHeaderVisibility(UIView *view, BOOL hideThreads, BOOL hideNotes) {
    if (!view)
        return;
    BOOL shouldHide = (hideThreads && MGProfileViewIsThreadsButton(view)) ||
                      (hideNotes && MGProfileViewIsNotesBubble(view));
    NSNumber *savedHidden = objc_getAssociatedObject(view, kMGProfileHeaderSavedHiddenKey);
    NSNumber *savedAlpha = objc_getAssociatedObject(view, kMGProfileHeaderSavedAlphaKey);

    if (shouldHide) {
        if (!savedHidden) {
            objc_setAssociatedObject(view, kMGProfileHeaderSavedHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, kMGProfileHeaderSavedAlphaKey, @(view.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.hidden = YES;
        view.alpha = 0.0;
        return;
    }

    if (savedHidden || savedAlpha) {
        if (savedHidden)
            view.hidden = savedHidden.boolValue;
        if (savedAlpha)
            view.alpha = savedAlpha.doubleValue;
        objc_setAssociatedObject(view, kMGProfileHeaderSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kMGProfileHeaderSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void MGApplyProfileHeaderControlsInTree(UIView *view, BOOL hideThreads, BOOL hideNotes, NSUInteger depth) {
    if (!view || depth > 40)
        return;
    MGApplyProfileHeaderVisibility(view, hideThreads, hideNotes);
    for (UIView *sub in view.subviews) {
        MGApplyProfileHeaderControlsInTree(sub, hideThreads, hideNotes, depth + 1);
    }
}

// Where the profile's buttons are navigation bar items (a side column beside a
// vertical tab bar), hiding the button view leaves its glass circle behind, so
// the Threads item itself comes out of the navigation item. Kept with its index
// to put it back when the setting is turned off.
static const void *kMGProfileRemovedThreadsItemKey = &kMGProfileRemovedThreadsItemKey;
static const void *kMGProfileRemovedThreadsIndexKey = &kMGProfileRemovedThreadsIndexKey;

static BOOL MGProfileBarItemIsThreads(UIBarButtonItem *item) {
    UIView *custom = item.customView;
    if (!custom)
        return NO;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:custom];
    for (NSUInteger i = 0; i < queue.count && i < 40; i++) {
        if ([queue[i].accessibilityIdentifier isEqualToString:@"profile-app-switch-button"])
            return YES;
        [queue addObjectsFromArray:queue[i].subviews];
    }
    return NO;
}

static void MGApplyProfileThreadsBarItem(UINavigationItem *navigationItem, BOOL hide) {
    if (!navigationItem)
        return;
    NSArray<UIBarButtonItem *> *items = navigationItem.rightBarButtonItems ?: @[];
    if (hide) {
        NSUInteger index = [items indexOfObjectPassingTest:^BOOL(UIBarButtonItem *item, __unused NSUInteger idx, __unused BOOL *stop) {
            return MGProfileBarItemIsThreads(item);
        }];
        if (index == NSNotFound)
            return;
        objc_setAssociatedObject(navigationItem, kMGProfileRemovedThreadsItemKey, items[index], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(navigationItem, kMGProfileRemovedThreadsIndexKey, @(index), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSMutableArray<UIBarButtonItem *> *remaining = [items mutableCopy];
        [remaining removeObjectAtIndex:index];
        navigationItem.rightBarButtonItems = remaining;
        return;
    }
    UIBarButtonItem *removed = objc_getAssociatedObject(navigationItem, kMGProfileRemovedThreadsItemKey);
    if (!removed)
        return;
    NSUInteger index = [objc_getAssociatedObject(navigationItem, kMGProfileRemovedThreadsIndexKey) unsignedIntegerValue];
    objc_setAssociatedObject(navigationItem, kMGProfileRemovedThreadsItemKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(navigationItem, kMGProfileRemovedThreadsIndexKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([items containsObject:removed])
        return;
    NSMutableArray<UIBarButtonItem *> *restored = [items mutableCopy];
    [restored insertObject:removed atIndex:MIN(index, restored.count)];
    navigationItem.rightBarButtonItems = restored;
}

// Applied only when a profile is on screen — never on the per-view, app-wide layout path
static void MGApplyProfileHeaderControls(UIViewController *vc) {
    BOOL hideThreads = [MGUtils getBoolPref:@"profile_hide_threads_btn"];
    BOOL hideNotes = [MGUtils getBoolPref:@"profile_hide_notes_bubble"];
    if (!hideThreads && !hideNotes && !sMGProfileControlsEverApplied)
        return;
    if (hideThreads || hideNotes)
        sMGProfileControlsEverApplied = YES;

    MGApplyProfileThreadsBarItem(vc.navigationItem, hideThreads);
    MGApplyProfileHeaderControlsInTree(vc.view, hideThreads, hideNotes, 0);
    UIView *navBar = vc.navigationController.navigationBar;
    if (navBar)
        MGApplyProfileHeaderControlsInTree(navBar, hideThreads, hideNotes, 0);
}

%group MGProfileHeaderControlsHooks

%hook IGProfileViewController
- (void)viewDidLayoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ProfileHeaderControls.viewDidLayoutSubviews");
    MGApplyProfileHeaderControls((UIViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGApplyProfileHeaderControls((UIViewController *)self);
}
%end

%end

extern "C" void MGInstallProfileHeaderControlsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGProfileHeaderControlsHooks);
    });
}
