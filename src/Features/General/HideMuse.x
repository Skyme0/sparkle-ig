#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../Utils.h"
#import "ExternalShareOptionHiding.h"
#import "HideMuse.h"

// Muse is Instagram's AI app (internally "Hatch"). It is region gated and its
// surfaces are Swift classes, so every hook here binds by runtime class name and
// does nothing on builds (410) or regions without it. Toggles are read at call
// time, so they apply without a restart.

static NSString *const kMGHideMuseShareSheetKey = @"general_hide_muse_share_sheet";
static NSString *const kMGHideMuseProfileButtonKey = @"general_hide_muse_profile_button";

static Class MGHideMuseShareGridTargetClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGExternalShareOptions.IGExternalShareHatchGridTarget", nil);
    });
    return cls;
}

static Class MGHideMuseShareOptionsViewClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGExternalShareOptions.IGExternalShareOptionsView", nil);
    });
    return cls;
}

static Class MGHideMuseProfileItemsControllerClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGProfileNavigation.IGProfileNavigationItemsController", nil);
    });
    return cls;
}

static Class MGHideMuseBadgedButtonClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGProfileNavigation.IGBadgedNavigationButton", nil);
    });
    return cls;
}

BOOL MGHideMuseShareSheetIsAvailable(void) {
    return MGHideMuseShareGridTargetClass() != Nil;
}

BOOL MGHideMuseProfileButtonIsAvailable(void) {
    return MGHideMuseProfileItemsControllerClass() != Nil &&
           [MGHideMuseProfileItemsControllerClass() instancesRespondToSelector:NSSelectorFromString(@"onMuseButtonTapped")];
}

static BOOL MGHideMuseShareSheetEnabled(void) {
    return [MGUtils getBoolPref:kMGHideMuseShareSheetKey];
}

static BOOL MGHideMuseProfileButtonEnabled(void) {
    return [MGUtils getBoolPref:kMGHideMuseProfileButtonKey];
}

#pragma mark - Share sheet

// The share sheet's Muse destination. The sheet hosts it as a custom grid target
// through an ObjC protocol, so the recipient list asks it whether it belongs in
// the default list and whether it matches a search.
static BOOL (*orig_museGridTargetIsHidden)(id, SEL) = NULL;
static BOOL replaced_museGridTargetIsHidden(id self, SEL _cmd) {
    if (MGHideMuseShareSheetEnabled()) {
        static dispatch_once_t logToken;
        dispatch_once(&logToken, ^{
            MGLog(@"General", @"[MartyGram] Hiding muse: share sheet grid target");
        });
        return YES;
    }
    return orig_museGridTargetIsHidden(self, _cmd);
}

static BOOL (*orig_museGridTargetMatchesSearch)(id, SEL, id) = NULL;
static BOOL replaced_museGridTargetMatchesSearch(id self, SEL _cmd, id query) {
    if (MGHideMuseShareSheetEnabled())
        return NO;
    return orig_museGridTargetMatchesSearch(self, _cmd, query);
}

// The external share row (Add to story, Muse, WhatsApp, ...). Destinations are
// matched by the analytics name Instagram logs for them, never by the label.
static BOOL MGHideMuseIsMuseShareOption(NSString *loggingName) {
    return [loggingName isEqualToString:@"muse"] || [loggingName isEqualToString:@"hatch"] ||
           [loggingName hasPrefix:@"muse_"] || [loggingName hasPrefix:@"hatch_"];
}

static void (*orig_shareOptionsViewLayoutSubviews)(UIView *, SEL) = NULL;
static void replaced_shareOptionsViewLayoutSubviews(UIView *self, SEL _cmd) {
    orig_shareOptionsViewLayoutSubviews(self, _cmd);
    if (!MGHideMuseShareSheetEnabled())
        return;
    NSUInteger hidden = MGExternalShareOptionsViewCollapseMatching(self, ^BOOL(NSString *loggingName) {
        return MGHideMuseIsMuseShareOption(loggingName);
    });
    static dispatch_once_t logToken;
    dispatch_once(&logToken, ^{
        // One line per launch with every destination name, so a report from a
        // region with Muse shows what the row actually holds.
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        SEL optionsSelector = NSSelectorFromString(@"shareOptions");
        NSArray *options = [self respondsToSelector:optionsSelector] ? ((id (*)(id, SEL))objc_msgSend)(self, optionsSelector) : nil;
        if ([options isKindOfClass:NSArray.class]) {
            for (id option in options) {
                NSString *name = MGExternalShareOptionLoggingName(option);
                [names addObject:[NSString stringWithFormat:@"%@=%@", option, name ?: @"?"]];
            }
        }
        MGLog(@"General", @"[MartyGram] Hiding muse: share row options [%@], hid %lu",
               [names componentsJoinedByString:@", "], (unsigned long)hidden);
    });
}

#pragma mark - Profile navigation bar

static BOOL MGHideMuseControlTargetsMuse(UIControl *control) {
    for (id target in control.allTargets) {
        NSArray<NSString *> *actions = [control actionsForTarget:target forControlEvent:control.allControlEvents];
        for (NSString *action in actions) {
            if ([action isEqualToString:@"onMuseButtonTapped"])
                return YES;
        }
    }
    return NO;
}

// The Muse button is built with the controller's onMuseButtonTapped action, so
// it is recognized by that wiring rather than by its icon or label.
static BOOL MGHideMuseViewIsMuseButton(UIView *view, NSUInteger depth) {
    if (!view || depth > 3)
        return NO;
    if ([view isKindOfClass:UIControl.class] && MGHideMuseControlTargetsMuse((UIControl *)view))
        return YES;
    for (UIView *subview in view.subviews) {
        if (MGHideMuseViewIsMuseButton(subview, depth + 1))
            return YES;
    }
    return NO;
}

static BOOL MGHideMuseBarItemIsMuse(id item) {
    if (![item isKindOfClass:UIBarButtonItem.class])
        return NO;
    UIBarButtonItem *barItem = item;
    if (barItem.action && [NSStringFromSelector(barItem.action) isEqualToString:@"onMuseButtonTapped"])
        return YES;
    return MGHideMuseViewIsMuseButton(barItem.customView, 0);
}

static id (*orig_profileNavGenerateBarButtonItems)(id, SEL, id, long long) = NULL;
static id replaced_profileNavGenerateBarButtonItems(id self, SEL _cmd, id items, long long placement) {
    id result = orig_profileNavGenerateBarButtonItems(self, _cmd, items, placement);
    if (!MGHideMuseProfileButtonEnabled() || ![result isKindOfClass:NSArray.class])
        return result;
    NSArray *list = result;
    NSIndexSet *muse = [list indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger idx, BOOL *stop) {
        return MGHideMuseBarItemIsMuse(item);
    }];
    if (muse.count == 0)
        return result;
    MGLog(@"General", @"[MartyGram] Hiding muse: profile nav button (placement %lld)", placement);
    NSMutableArray *filtered = [list mutableCopy];
    [filtered removeObjectsAtIndexes:muse];
    return [filtered copy];
}

// Fallback for a Muse button placed outside generateBarButtonItems:placement:
// (Instagram reveals it after a delay on some accounts): keep it hidden in place.
static const void *kMGHideMuseButtonStateKey = &kMGHideMuseButtonStateKey;

static void (*orig_badgedButtonLayoutSubviews)(UIView *, SEL) = NULL;
static void replaced_badgedButtonLayoutSubviews(UIView *self, SEL _cmd) {
    orig_badgedButtonLayoutSubviews(self, _cmd);
    NSNumber *state = objc_getAssociatedObject(self, kMGHideMuseButtonStateKey);
    if (!MGHideMuseProfileButtonEnabled()) {
        // Turned off while the button was hidden here: give it back.
        if (state.boolValue && self.hidden)
            self.hidden = NO;
        return;
    }
    if (!state) {
        state = @(MGHideMuseViewIsMuseButton(self, 0));
        // Only cache once the button is wired, so an early layout pass before
        // its target is attached does not stick as "not Muse".
        BOOL wired = NO;
        for (UIView *subview in self.subviews) {
            if ([subview isKindOfClass:UIControl.class] && ((UIControl *)subview).allTargets.count > 0)
                wired = YES;
        }
        if (wired || state.boolValue)
            objc_setAssociatedObject(self, kMGHideMuseButtonStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (state.boolValue && !self.hidden) {
        MGLog(@"General", @"[MartyGram] Hiding muse: profile nav button view (fallback)");
        self.hidden = YES;
    }
}

#pragma mark - Install

static void MGHideMuseHook(Class cls, NSString *selectorName, void *replacement, void **original) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls || !class_getInstanceMethod(cls, selector))
        return;
    MSHookMessageEx(cls, selector, (IMP)replacement, (IMP *)original);
}

void MGInstallHideMuseHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class gridTarget = MGHideMuseShareGridTargetClass();
        if (gridTarget) {
            MGHideMuseHook(gridTarget, @"isHiddenFromDefaultList", (void *)replaced_museGridTargetIsHidden, (void **)&orig_museGridTargetIsHidden);
            MGHideMuseHook(gridTarget, @"matchesSearchQuery:", (void *)replaced_museGridTargetMatchesSearch, (void **)&orig_museGridTargetMatchesSearch);
            MGHideMuseHook(MGHideMuseShareOptionsViewClass(), @"layoutSubviews", (void *)replaced_shareOptionsViewLayoutSubviews, (void **)&orig_shareOptionsViewLayoutSubviews);
        }
        if (MGHideMuseProfileButtonIsAvailable()) {
            MGHideMuseHook(MGHideMuseProfileItemsControllerClass(), @"generateBarButtonItems:placement:", (void *)replaced_profileNavGenerateBarButtonItems, (void **)&orig_profileNavGenerateBarButtonItems);
            MGHideMuseHook(MGHideMuseBadgedButtonClass(), @"layoutSubviews", (void *)replaced_badgedButtonLayoutSubviews, (void **)&orig_badgedButtonLayoutSubviews);
        }
    });
}
