#import "InstantsModeViews.h"
#import "InstantsHeaderItems.h"
#import "../../App/MGPerfMeter.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <substrate.h>

static const char *const kMGInstantsSnapViewClassName = "_TtC40IGQuickSnapImmersiveViewerSingleSnapView40IGQuickSnapImmersiveViewerSingleSnapView";
static const char *const kMGInstantsCreationViewClassName = "_TtC29IGQuickSnapCreationController23IGQuickSnapCreationView";
static const char *const kMGInstantsHeaderViewClassName = "_TtC45IGQuickSnapNavigationV3HeaderButtonController39IGQuickSnapNavigationV3HeaderButtonView";

typedef NS_ENUM(NSInteger, MGInstantsModeViewKind) {
    MGInstantsModeViewKindSnap = 0,
    MGInstantsModeViewKindCreation,
    MGInstantsModeViewKindHeader,
    MGInstantsModeViewKindCount,
};

static Class sKindClasses[MGInstantsModeViewKindCount];
static NSHashTable<UIView *> *sKindViews[MGInstantsModeViewKindCount];
/// Windows whose existing views have been swept once. The hooks only see views that enter a
/// window after they are installed, so each window is walked a single time to pick up anything
/// that was already there.
static NSHashTable<UIWindow *> *sSeededWindows = nil;
/// NO when any of the three classes could not be hooked (a rename in a future build). The
/// registry would then miss views, so queries fall back to walking the window.
static BOOL sRegistryLive = NO;

BOOL MGInstantsModeViewIsVisible(UIView *view) {
    return view && view.window && !view.hidden && view.alpha >= 0.05 &&
           view.bounds.size.width > 1.0 && view.bounds.size.height > 1.0;
}

static void MGInstantsModeViewsRegister(UIView *view) {
    for (NSInteger kind = 0; kind < MGInstantsModeViewKindCount; kind++) {
        if (sKindClasses[kind] && [view isKindOfClass:sKindClasses[kind]]) {
            [sKindViews[kind] addObject:view];
            return;
        }
    }
}

/// Breadth-first walk with an index cursor. Removing from the front of an NSMutableArray is
/// O(n), which made the older walks quadratic in the window's view count.
static void MGInstantsModeViewsWalk(UIWindow *window, BOOL (^visitor)(UIView *view)) {
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    for (NSUInteger idx = 0; idx < queue.count; idx++) {
        UIView *view = queue[idx];
        if (visitor(view))
            return;
        [queue addObjectsFromArray:view.subviews];
    }
}

static void MGInstantsModeViewsSeedWindow(UIWindow *window) {
    if (!window || [sSeededWindows containsObject:window])
        return;
    MG_PERF_SCOPE(@"InstantsModeViews.seedWindow");
    [sSeededWindows addObject:window];
    MGInstantsModeViewsWalk(window, ^BOOL(UIView *view) {
        MGInstantsModeViewsRegister(view);
        return NO;
    });
}

static UIView *MGInstantsModeViewsFindVisible(MGInstantsModeViewKind kind, UIWindow *window) {
    if (!window)
        return nil;
    if (sRegistryLive) {
        MGInstantsModeViewsSeedWindow(window);
        for (UIView *view in sKindViews[kind]) {
            if (view.window == window && MGInstantsModeViewIsVisible(view))
                return view;
        }
        return nil;
    }
    MG_PERF_SCOPE(@"InstantsModeViews.fallbackWalk");
    static NSString *const kFallbackNames[MGInstantsModeViewKindCount] = {
        @"IGQuickSnapImmersiveViewerSingleSnapView",
        @"IGQuickSnapCreationView",
        @"IGQuickSnapNavigationV3HeaderButtonView",
    };
    __block UIView *found = nil;
    MGInstantsModeViewsWalk(window, ^BOOL(UIView *view) {
        if (MGInstantsModeViewIsVisible(view) &&
            [NSStringFromClass(view.class) containsString:kFallbackNames[kind]]) {
            found = view;
            return YES;
        }
        return NO;
    });
    return found;
}

BOOL MGInstantsWindowShowsSnapView(UIWindow *window) {
    return MGInstantsModeViewsFindVisible(MGInstantsModeViewKindSnap, window) != nil;
}

BOOL MGInstantsWindowShowsCreationView(UIWindow *window) {
    return MGInstantsModeViewsFindVisible(MGInstantsModeViewKindCreation, window) != nil;
}

UIView *MGInstantsVisibleHeaderInWindow(UIWindow *window) {
    return MGInstantsModeViewsFindVisible(MGInstantsModeViewKindHeader, window);
}

// MARK: - Hooks

typedef void (*MGInstantsDidMoveToWindowIMP)(id, SEL);
static MGInstantsDidMoveToWindowIMP orig_didMoveToWindow[MGInstantsModeViewKindCount];

static void MGInstantsModeViewDidMoveToWindow(MGInstantsModeViewKind kind, id self, SEL _cmd) {
    if (orig_didMoveToWindow[kind])
        orig_didMoveToWindow[kind](self, _cmd);
    // Recorded whether the view arrived or left. A departed view simply fails the window match
    // at query time, and the table holds it weakly, so nothing needs removing here.
    [sKindViews[kind] addObject:(UIView *)self];
    // A snap or camera page coming or going changes which MartyGram items the navigation
    // bar header shows; the header view variant re-checks in its own layout pass.
    if (kind != MGInstantsModeViewKindHeader)
        MGInstantsNavigationBarItemsSetNeedsUpdate();
}

static void replaced_snapViewDidMoveToWindow(id self, SEL _cmd) {
    MGInstantsModeViewDidMoveToWindow(MGInstantsModeViewKindSnap, self, _cmd);
}

static void replaced_creationViewDidMoveToWindow(id self, SEL _cmd) {
    MGInstantsModeViewDidMoveToWindow(MGInstantsModeViewKindCreation, self, _cmd);
}

static void replaced_headerViewDidMoveToWindow(id self, SEL _cmd) {
    MGInstantsModeViewDidMoveToWindow(MGInstantsModeViewKindHeader, self, _cmd);
}

void MGInstallInstantsModeViewHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *names[MGInstantsModeViewKindCount] = {
            kMGInstantsSnapViewClassName,
            kMGInstantsCreationViewClassName,
            kMGInstantsHeaderViewClassName,
        };
        IMP replacements[MGInstantsModeViewKindCount] = {
            (IMP)replaced_snapViewDidMoveToWindow,
            (IMP)replaced_creationViewDidMoveToWindow,
            (IMP)replaced_headerViewDidMoveToWindow,
        };
        sSeededWindows = [NSHashTable weakObjectsHashTable];
        BOOL allHooked = YES;
        for (NSInteger kind = 0; kind < MGInstantsModeViewKindCount; kind++) {
            sKindViews[kind] = [NSHashTable weakObjectsHashTable];
            Class cls = objc_getClass(names[kind]);
            if (!cls || !class_getInstanceMethod(cls, @selector(didMoveToWindow))) {
                MGLog(@"Instants", @"[MartyGram] Mode view class missing %s; header mode checks will walk the window", names[kind]);
                allHooked = NO;
                continue;
            }
            sKindClasses[kind] = cls;
            MSHookMessageEx(cls, @selector(didMoveToWindow), replacements[kind], (IMP *)&orig_didMoveToWindow[kind]);
        }
        sRegistryLive = allHooked;
    });
}
