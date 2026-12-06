#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

// Profile suggestions ("similar accounts") sit behind a button in the profile
// action bar: action 3 in the action bar view model, on 410 and current builds.
// Instagram also opens the panel on its own, either from the user's
// autoExpandChaining flag or by selecting the button as the profile loads.
//
// Always Show Suggestions Button adds action 3 to every profile, your own included.
// Hide Profile Suggestions keeps the panel closed until that button is tapped.
// With the button off as well, action 3 is removed so nothing is left behind.

static NSString *const kMGProfileSuggestionsButtonKey = @"profile_force_suggestions_button";
static NSString *const kMGProfileSuggestionsHideKey = @"general_hide_suggested_users_profile";

// A tap on the button arrives as a toggle request right after it; anything older
// is Instagram expanding on its own, for example after a follow.
static const CFTimeInterval kMGProfileSuggestionsTapWindow = 1.5;

static CFTimeInterval sMGLastSuggestionsTap = 0;
static const void *kMGProfileSuggestionsRevealedKey = &kMGProfileSuggestionsRevealedKey;
static const void *kMGProfileSuggestionsPanelVisibleKey = &kMGProfileSuggestionsPanelVisibleKey;
static const void *kMGProfileSuggestionsDismissedKey = &kMGProfileSuggestionsDismissedKey;
static const void *kMGProfileSuggestionsAdapterKey = &kMGProfileSuggestionsAdapterKey;
static __weak UIView *sMGLastTappedSuggestionsHeader;

static BOOL MGProfileSuggestionsButtonEnabled(void) {
    return [MGUtils getBoolPref:kMGProfileSuggestionsButtonKey];
}

static BOOL MGProfileSuggestionsHidden(void) {
    return [MGUtils getBoolPref:kMGProfileSuggestionsHideKey];
}

static BOOL MGProfileSuggestionsRecentTap(void) {
    return sMGLastSuggestionsTap > 0 && CACurrentMediaTime() - sMGLastSuggestionsTap < kMGProfileSuggestionsTapWindow;
}

static BOOL MGProfileSuggestionsActionBarSelected(id view) {
    @try {
        return [[view valueForKey:@"chainingSelected"] boolValue];
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// The chaining model carries no usable profile identity, so the revealed state
// lives on the profile header view that hosts both the button and the panel.
static UIView *MGProfileSuggestionsHeaderForView(UIView *view) {
    Class headerClass = MGResolveIGClass(@"IGProfileHeader.IGProfileHeaderView", @"IGProfileHeaderView");
    for (UIView *candidate = view; candidate; candidate = candidate.superview) {
        if (headerClass && [candidate isKindOfClass:headerClass])
            return candidate;
    }
    return nil;
}

// Opening marks the header as revealed; closing clears it, so a later automatic
// expansion on the same profile is collapsed again.
static void MGProfileSuggestionsRecordTap(id view) {
    UIView *header = [view isKindOfClass:[UIView class]] ? MGProfileSuggestionsHeaderForView(view) : nil;
    // Instagram can open the panel before an added button exists, leaving the
    // button unselected over an open panel, so its tap would ask to open again.
    // Mark it selected first so the tap closes the panel instead.
    BOOL panelVisible = header && [objc_getAssociatedObject(header, kMGProfileSuggestionsPanelVisibleKey) boolValue];
    if (panelVisible && !MGProfileSuggestionsActionBarSelected(view)) {
        @try {
            [view setValue:@YES forKey:@"chainingSelected"];
        } @catch (__unused NSException *exception) {
        }
    }
    BOOL closing = MGProfileSuggestionsActionBarSelected(view);
    sMGLastSuggestionsTap = closing ? 0 : CACurrentMediaTime();
    sMGLastTappedSuggestionsHeader = header;
    if (header) {
        objc_setAssociatedObject(header, kMGProfileSuggestionsRevealedKey, closing ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!closing)
            objc_setAssociatedObject(header, kMGProfileSuggestionsDismissedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Instagram only closes a panel it opened through its own toggle. A panel that
// arrived already expanded ignores the close request, so it is removed here.
static void MGProfileSuggestionsDismissPanel(UIView *header) {
    if (!header || ![objc_getAssociatedObject(header, kMGProfileSuggestionsPanelVisibleKey) boolValue])
        return;
    objc_setAssociatedObject(header, kMGProfileSuggestionsDismissedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id adapter = objc_getAssociatedObject(header, kMGProfileSuggestionsAdapterKey);
    if ([adapter respondsToSelector:@selector(performUpdatesAnimated:completion:)])
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(adapter, @selector(performUpdatesAnimated:completion:), NO, nil);
}

// Called from the profile header filter, which is where the panel is actually
// kept closed: Instagram builds the chaining model whenever it decides to expand.
FOUNDATION_EXPORT BOOL MGProfileSuggestionsShouldDropChainingModel(id header, id model) {
    if (!MGProfileSuggestionsHidden())
        return NO;
    if (!MGProfileSuggestionsButtonEnabled())
        return YES;

    // Only suggestions opened from the button survive; Instagram's own expansion
    // does not always mark the model as auto-expanded.
    BOOL revealed = header && [objc_getAssociatedObject(header, kMGProfileSuggestionsRevealedKey) boolValue];
    return !revealed && !MGProfileSuggestionsRecentTap();
}

#pragma mark - Panel tracking

static void (*orig_ActionBarController_setChainingSelected)(id, SEL, BOOL, id, long long);

static UIView *MGProfileSuggestionsFindActionBar(UIView *root, Class actionBarClass) {
    if ([root isKindOfClass:actionBarClass])
        return root;
    for (UIView *subview in root.subviews) {
        UIView *found = MGProfileSuggestionsFindActionBar(subview, actionBarClass);
        if (found)
            return found;
    }
    return nil;
}

// A panel that arrives already expanded leaves the button unselected, so its icon
// stays outlined. Select it to match what is on screen. The action bar cell can
// be laid out after the header objects, so one late retry covers that.
static void MGProfileSuggestionsSyncButton(UIView *header, NSInteger attempt) {
    Class actionBarClass = MGResolveIGClass(@"IGProfileActionBar.IGProfileActionBarView", @"IGProfileActionBarView");
    if (!header || !actionBarClass || ![objc_getAssociatedObject(header, kMGProfileSuggestionsPanelVisibleKey) boolValue])
        return;
    UIView *actionBar = MGProfileSuggestionsFindActionBar(header, actionBarClass);
    if (!actionBar) {
        if (attempt == 0) {
            __weak UIView *weakHeader = header;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MGProfileSuggestionsSyncButton(weakHeader, 1);
            });
        }
        return;
    }
    if (MGProfileSuggestionsActionBarSelected(actionBar))
        return;
    // The icon only follows the controller's selection path; setting the view's
    // property stores the state without redrawing it.
    id controller = nil;
    @try {
        controller = [actionBar valueForKey:@"delegate"];
    } @catch (__unused NSException *exception) {
    }
    if (orig_ActionBarController_setChainingSelected && [controller respondsToSelector:@selector(setChainingSelected:forActionBarView:fromUserAction:)])
        orig_ActionBarController_setChainingSelected(controller, @selector(setChainingSelected:forActionBarView:fromUserAction:), YES, actionBar, 6);
}

// Records whether the header is currently showing the suggestions panel. Runs
// outside the hide filter, so it sees what is actually displayed.
static id (*orig_ProfileHeader_objectsForListAdapter)(id, SEL, id);
static id hook_ProfileHeader_objectsForListAdapter(id self, SEL _cmd, id adapter) {
    id objects = orig_ProfileHeader_objectsForListAdapter(self, _cmd, adapter);
    if (adapter)
        objc_setAssociatedObject(self, kMGProfileSuggestionsAdapterKey, adapter, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Class chainingClass = objc_getClass("IGProfileChainingModel");
    BOOL dismissed = [objc_getAssociatedObject(self, kMGProfileSuggestionsDismissedKey) boolValue];
    BOOL visible = NO;
    if (chainingClass && [objects isKindOfClass:[NSArray class]]) {
        NSMutableArray *kept = dismissed ? [NSMutableArray arrayWithCapacity:[objects count]] : nil;
        for (id object in (NSArray *)objects) {
            if ([object isKindOfClass:chainingClass]) {
                if (dismissed)
                    continue;
                visible = YES;
            }
            [kept addObject:object];
        }
        if (dismissed)
            objects = [kept copy];
    }
    BOOL wasVisible = [objc_getAssociatedObject(self, kMGProfileSuggestionsPanelVisibleKey) boolValue];
    objc_setAssociatedObject(self, kMGProfileSuggestionsPanelVisibleKey, visible ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (visible && !wasVisible && [self isKindOfClass:[UIView class]]) {
        __weak UIView *weakHeader = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            MGProfileSuggestionsSyncButton(weakHeader, 0);
        });
    }
    return objects;
}

#pragma mark - User flags

// Builds without the action bar view model edit (410) show the button from
// hasChaining, and treat any set value of these flags as server data, so an unset
// flag has to stay unset unless the button is meant to change.
static id (*orig_IGBaseUser_hasChaining)(id, SEL);
static id hook_IGBaseUser_hasChaining(id self, SEL _cmd) {
    id original = orig_IGBaseUser_hasChaining(self, _cmd);
    if (MGProfileSuggestionsButtonEnabled())
        return @YES;
    if (MGProfileSuggestionsHidden())
        return @NO;
    return original;
}

static id (*orig_IGBaseUser_autoExpandChaining)(id, SEL);
static id hook_IGBaseUser_autoExpandChaining(id self, SEL _cmd) {
    id original = orig_IGBaseUser_autoExpandChaining(self, _cmd);
    if (MGProfileSuggestionsHidden() && [original respondsToSelector:@selector(boolValue)] && [original boolValue])
        return @NO;
    return original;
}

#pragma mark - Button taps

static void (*orig_ActionBarView_didTapSuggestedUsers)(id, SEL);
static void hook_ActionBarView_didTapSuggestedUsers(id self, SEL _cmd) {
    MGProfileSuggestionsRecordTap(self);
    orig_ActionBarView_didTapSuggestedUsers(self, _cmd);
}

static void (*orig_ActionBarView_didTapSuggestedUsersLegacy)(id, SEL, id);
static void hook_ActionBarView_didTapSuggestedUsersLegacy(id self, SEL _cmd, id sender) {
    MGProfileSuggestionsRecordTap(self);
    orig_ActionBarView_didTapSuggestedUsersLegacy(self, _cmd, sender);
}

#pragma mark - Expansion requests

static void hook_ActionBarController_setChainingSelected(id self, SEL _cmd, BOOL selected, id view, long long action) {
    if (selected && MGProfileSuggestionsHidden() && !MGProfileSuggestionsRecentTap()) {
        MGLog(@"ProfileSuggestions", @"Blocked automatic chaining select (action %lld)", action);
        return;
    }
    orig_ActionBarController_setChainingSelected(self, _cmd, selected, view, action);
}

static void (*orig_ProfileVC_wantsToggleUserChaining)(id, SEL, id, BOOL, long long);
static void hook_ProfileVC_wantsToggleUserChaining(id self, SEL _cmd, id controller, BOOL chaining, long long action) {
    if (chaining && MGProfileSuggestionsHidden() && !MGProfileSuggestionsRecentTap()) {
        MGLog(@"ProfileSuggestions", @"Blocked automatic chaining expand (action %lld)", action);
        return;
    }
    orig_ProfileVC_wantsToggleUserChaining(self, _cmd, controller, chaining, action);
    if (!chaining && MGProfileSuggestionsRecentTap() == NO) {
        UIView *header = sMGLastTappedSuggestionsHeader;
        dispatch_async(dispatch_get_main_queue(), ^{
            MGProfileSuggestionsDismissPanel(header);
        });
    }
}

#pragma mark - Action bar

static NSNumber *MGProfileSuggestionsAction(void) {
    return @3;
}

static NSOrderedSet *MGProfileSuggestionsWithoutAction(NSOrderedSet *set) {
    if (![set isKindOfClass:[NSOrderedSet class]] || ![set containsObject:MGProfileSuggestionsAction()])
        return set;
    NSMutableOrderedSet *copy = [set mutableCopy];
    [copy removeObject:MGProfileSuggestionsAction()];
    return [copy copy];
}

static NSOrderedSet *MGProfileSuggestionsWithAction(NSOrderedSet *set) {
    if (![set isKindOfClass:[NSOrderedSet class]] || [set containsObject:MGProfileSuggestionsAction()])
        return set;
    NSMutableOrderedSet *copy = [set mutableCopy];
    [copy addObject:MGProfileSuggestionsAction()];
    return [copy copy];
}

// Rewrites the action bar inputs in place. Instagram lays the suggestions button
// out as a trailing icon, so it is appended to the last row.
static void MGProfileSuggestionsAdjustActions(id *rows, id *all, id *overflow, id user) {
    BOOL show = MGProfileSuggestionsButtonEnabled();
    BOOL removeAll = !show && MGProfileSuggestionsHidden();
    if (!show && !removeAll)
        return;
    if (![*rows isKindOfClass:[NSArray class]] || ![*all isKindOfClass:[NSOrderedSet class]])
        return;

    if (removeAll) {
        NSMutableArray *newRows = [NSMutableArray arrayWithCapacity:[*rows count]];
        for (id row in *rows)
            [newRows addObject:MGProfileSuggestionsWithoutAction(row)];
        *rows = [newRows copy];
        *all = MGProfileSuggestionsWithoutAction(*all);
        *overflow = MGProfileSuggestionsWithoutAction(*overflow);
        return;
    }

    if ([*all containsObject:MGProfileSuggestionsAction()] || [*overflow containsObject:MGProfileSuggestionsAction()])
        return;
    if (![*rows count])
        return;
    NSMutableArray *newRows = [*rows mutableCopy];
    newRows[newRows.count - 1] = MGProfileSuggestionsWithAction(newRows.lastObject);
    *rows = [newRows copy];
    *all = MGProfileSuggestionsWithAction(*all);
}

static id (*orig_ABVM_init454)(id, SEL, id, id, id, id, id, id, id, id, id, id, id, BOOL);
static id hook_ABVM_init454(id self, SEL _cmd, id ident, id rows, id all, id overflow, id badges, id biz, id bizOverflow, id contact, id user, id sponsored, id color, BOOL tools) {
    MGProfileSuggestionsAdjustActions(&rows, &all, &overflow, user);
    return orig_ABVM_init454(self, _cmd, ident, rows, all, overflow, badges, biz, bizOverflow, contact, user, sponsored, color, tools);
}

static id (*orig_ABVM_init453)(id, SEL, id, id, id, id, id, id, id, id, id, id, id, long long);
static id hook_ABVM_init453(id self, SEL _cmd, id ident, id rows, id all, id overflow, id badges, id biz, id bizOverflow, id contact, id user, id sponsored, id color, long long variant) {
    MGProfileSuggestionsAdjustActions(&rows, &all, &overflow, user);
    return orig_ABVM_init453(self, _cmd, ident, rows, all, overflow, badges, biz, bizOverflow, contact, user, sponsored, color, variant);
}

static id (*orig_ABVM_init410)(id, SEL, id, id, id, id, id, id, id, id, id, id, id, id);
static id hook_ABVM_init410(id self, SEL _cmd, id ident, id rows, id all, id overflow, id badges, id biz, id bizOverflow, id contact, id user, id fanClubText, id sponsored, id color) {
    MGProfileSuggestionsAdjustActions(&rows, &all, &overflow, user);
    return orig_ABVM_init410(self, _cmd, ident, rows, all, overflow, badges, biz, bizOverflow, contact, user, fanClubText, sponsored, color);
}

#pragma mark - Install

static void MGProfileSuggestionsHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls || !class_getInstanceMethod(cls, selector)) {
        MGLog(@"ProfileSuggestions", @"Missing -[%@ %@]", cls ? NSStringFromClass(cls) : @"(nil)", NSStringFromSelector(selector));
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

void MGInstallProfileSuggestionsButtonHooksIfEnabled(void) {
    if (!MGProfileSuggestionsButtonEnabled() && !MGProfileSuggestionsHidden())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGProfileSuggestionsHook(objc_getClass("IGBaseUser"), @selector(hasChaining), (IMP)hook_IGBaseUser_hasChaining, (IMP *)&orig_IGBaseUser_hasChaining);
        MGProfileSuggestionsHook(objc_getClass("IGBaseUser"), @selector(autoExpandChaining), (IMP)hook_IGBaseUser_autoExpandChaining, (IMP *)&orig_IGBaseUser_autoExpandChaining);

        MGProfileSuggestionsHook(MGResolveIGClass(@"IGProfileHeader.IGProfileHeaderView", @"IGProfileHeaderView"), @selector(objectsForListAdapter:),
                                  (IMP)hook_ProfileHeader_objectsForListAdapter, (IMP *)&orig_ProfileHeader_objectsForListAdapter);

        Class actionBarView = MGResolveIGClass(@"IGProfileActionBar.IGProfileActionBarView", @"IGProfileActionBarView");
        if (class_getInstanceMethod(actionBarView, @selector(didTapSuggestedUsers)))
            MGProfileSuggestionsHook(actionBarView, @selector(didTapSuggestedUsers), (IMP)hook_ActionBarView_didTapSuggestedUsers, (IMP *)&orig_ActionBarView_didTapSuggestedUsers);
        else
            MGProfileSuggestionsHook(actionBarView, @selector(_didTapSuggestedUsers:), (IMP)hook_ActionBarView_didTapSuggestedUsersLegacy, (IMP *)&orig_ActionBarView_didTapSuggestedUsersLegacy);

        Class actionBarController = MGResolveIGClass(@"IGProfileActionBar.IGProfileActionBarController", @"IGProfileActionBarController");
        MGProfileSuggestionsHook(actionBarController, @selector(setChainingSelected:forActionBarView:fromUserAction:),
                                  (IMP)hook_ActionBarController_setChainingSelected, (IMP *)&orig_ActionBarController_setChainingSelected);

        Class abvm = objc_getClass("IGProfileActionBarViewModel");
        SEL init454 = NSSelectorFromString(@"initWithIdentifier:rows:allActionsToDisplay:overflowActions:actionToBadgeInfoMap:allBusinessActions:overflowBusinessActions:contactSheetActions:user:sponsoredInfoProvider:profileBackgroundColor:isYourToolsEnabled:");
        SEL init453 = NSSelectorFromString(@"initWithIdentifier:rows:allActionsToDisplay:overflowActions:actionToBadgeInfoMap:allBusinessActions:overflowBusinessActions:contactSheetActions:user:sponsoredInfoProvider:profileBackgroundColor:buttonSwapVariant:");
        SEL init410 = NSSelectorFromString(@"initWithIdentifier:rows:allActionsToDisplay:overflowActions:actionToBadgeInfoMap:allBusinessActions:overflowBusinessActions:contactSheetActions:user:fanClubProfileButtonText:sponsoredInfoProvider:profileBackgroundColor:");
        if (class_getInstanceMethod(abvm, init454))
            MGProfileSuggestionsHook(abvm, init454, (IMP)hook_ABVM_init454, (IMP *)&orig_ABVM_init454);
        else if (class_getInstanceMethod(abvm, init453))
            MGProfileSuggestionsHook(abvm, init453, (IMP)hook_ABVM_init453, (IMP *)&orig_ABVM_init453);
        else
            MGProfileSuggestionsHook(abvm, init410, (IMP)hook_ABVM_init410, (IMP *)&orig_ABVM_init410);

        MGProfileSuggestionsHook(objc_getClass("IGProfileViewController"), @selector(profileActionBarController:wantsToggleUserChaining:fromUserAction:),
                                  (IMP)hook_ProfileVC_wantsToggleUserChaining, (IMP *)&orig_ProfileVC_wantsToggleUserChaining);
    });
}
