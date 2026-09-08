#import <objc/runtime.h>
#import <substrate.h>

#import "../../InstagramHeaders.h"
#import "../../Settings/MGSettingsViewController.h"
#import "../../Shared/Gallery/MGGalleryViewController.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"

static const void *kMGHomeTabSettingsLongPressAssocKey = &kMGHomeTabSettingsLongPressAssocKey;
static const void *kMGGalleryTabLongPressAssocKey = &kMGGalleryTabLongPressAssocKey;
static const void *kMGProfileMoreSettingsLongPressAssocKey = &kMGProfileMoreSettingsLongPressAssocKey;
static const NSTimeInterval kMGHomeTabLongPressDuration = 0.5;
static const NSTimeInterval kMGGalleryTabLongPressDuration = 0.65;
static const NSTimeInterval kMGProfileMoreSettingsLongPressDuration = 0.5;
static NSInteger const kMGProfileMoreShortcutMaxInstallAttempts = 6;
static NSString *const kMGGalleryQuickAccessDisabledValue = @"none";

@interface IGTabBarButton (MGQuickActions)
- (void)mg_addLongPressWithAction:(SEL)action marker:(const void *)marker minimumDuration:(NSTimeInterval)minimumDuration;
- (void)mg_removeProfileAccountPickerLongPressIfNeeded;
- (void)mg_removeGalleryLongPressIfNeeded;
- (void)mg_removeSettingsLongPressIfNeeded;
- (void)handleHomeTabLongPress:(UILongPressGestureRecognizer *)sender;
- (void)handleDirectInboxTabLongPress:(UILongPressGestureRecognizer *)sender;
@end

@interface MGSettingsShortcutTarget : NSObject
+ (instancetype)sharedTarget;
- (void)handleProfileMoreLongPress:(UILongPressGestureRecognizer *)sender;
@end

// Light confirmation tap fired when a tab-bar shortcut activates. The global
// UIImpactFeedbackGenerator hook (DisableHaptics.x) already respects
// general_disable_haptics, so this stays silent when the user disabled haptics.
static void MGFireShortcutHaptic(void) {
    if (![MGUtils getBoolPref:@"tools_shortcut_haptics"])
        return;
    UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [generator prepare];
    [generator impactOccurred];
}

@implementation MGSettingsShortcutTarget
+ (instancetype)sharedTarget {
    static MGSettingsShortcutTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [MGSettingsShortcutTarget new];
    });
    return target;
}

- (void)handleProfileMoreLongPress:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan)
        return;

    MGLog(@"General", @"[MartyGram] Tweak settings gesture activated");
    MGFireShortcutHaptic();
    [MGUtils showSettingsVC:sender.view.window];
}
@end

static BOOL MGIsProfileMoreButton(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:@"profile-more-button"];
}

static void MGAddProfileSettingsLongPressToView(UIView *view) {
    if (!view)
        return;
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
            continue;
        if (objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
            return;
        }
    }

    MGLog(@"General", @"[MartyGram] Adding tweak settings long press gesture recognizer to %@ id=%@ label=%@",
           NSStringFromClass(view.class),
           view.accessibilityIdentifier,
           view.accessibilityLabel);

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[MGSettingsShortcutTarget sharedTarget]
                                                                                            action:@selector(handleProfileMoreLongPress:)];
    longPress.minimumPressDuration = kMGProfileMoreSettingsLongPressDuration;
    longPress.cancelsTouchesInView = YES;
    longPress.delaysTouchesBegan = YES;
    longPress.delaysTouchesEnded = YES;

    for (UIGestureRecognizer *existing in view.gestureRecognizers) {
        [existing requireGestureRecognizerToFail:longPress];
    }

    [view addGestureRecognizer:longPress];
    objc_setAssociatedObject(longPress, kMGProfileMoreSettingsLongPressAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void (*orig_mgProfileMoreDidMoveToWindow)(id, SEL);
static void MGHookedProfileMoreDidMoveToWindow(id self, SEL _cmd) {
    if (orig_mgProfileMoreDidMoveToWindow)
        orig_mgProfileMoreDidMoveToWindow(self, _cmd);
    if ([self isKindOfClass:[UIView class]] && MGIsProfileMoreButton((UIView *)self)) {
        MGAddProfileSettingsLongPressToView((UIView *)self);
    }
}

static void (*orig_mgProfileMoreLayoutSubviews)(id, SEL);
static void MGHookedProfileMoreLayoutSubviews(id self, SEL _cmd) {
    if (orig_mgProfileMoreLayoutSubviews)
        orig_mgProfileMoreLayoutSubviews(self, _cmd);
    if ([self isKindOfClass:[UIView class]] && MGIsProfileMoreButton((UIView *)self)) {
        MGAddProfileSettingsLongPressToView((UIView *)self);
    }
}

static BOOL MGProfileMoreShortcutHooksInstalled = NO;
static BOOL MGProfileMoreShortcutRetryScheduled = NO;
static NSInteger MGProfileMoreShortcutInstallAttempts = 0;

static void MGInstallProfileMoreShortcutHooks(void) {
    if (MGProfileMoreShortcutHooksInstalled)
        return;

    MGProfileMoreShortcutInstallAttempts += 1;
    Class buttonClass = objc_getClass("IGProfileNavigation.IGBadgedNavigationButton");
    if (!buttonClass)
        buttonClass = objc_getClass("_TtC19IGProfileNavigation24IGBadgedNavigationButton");
    if (!buttonClass)
        buttonClass = objc_getClass("IGBadgedNavigationButton");
    if (!buttonClass) {
        MGLog(@"General", @"[MartyGram] Profile more settings shortcut hook target unavailable attempt=%ld",
               (long)MGProfileMoreShortcutInstallAttempts);
        if (!MGProfileMoreShortcutRetryScheduled &&
            MGProfileMoreShortcutInstallAttempts < kMGProfileMoreShortcutMaxInstallAttempts) {
            MGProfileMoreShortcutRetryScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MGProfileMoreShortcutRetryScheduled = NO;
                MGInstallProfileMoreShortcutHooks();
            });
        }
        return;
    }

    MSHookMessageEx(buttonClass, @selector(didMoveToWindow), (IMP)MGHookedProfileMoreDidMoveToWindow, (IMP *)&orig_mgProfileMoreDidMoveToWindow);
    MSHookMessageEx(buttonClass, @selector(layoutSubviews), (IMP)MGHookedProfileMoreLayoutSubviews, (IMP *)&orig_mgProfileMoreLayoutSubviews);
    MGProfileMoreShortcutHooksInstalled = YES;
    MGLog(@"General", @"[MartyGram] Profile more settings shortcut hooks class=%@", NSStringFromClass(buttonClass));
}

static NSString *MGGalleryShortcutTabIdentifier(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *identifier = [defaults stringForKey:@"gallery_quick_access_tab"];
    if (identifier.length == 0) {
        identifier = kMGGalleryQuickAccessDisabledValue;
    }
    if ([identifier isEqualToString:kMGGalleryQuickAccessDisabledValue])
        return identifier;

    NSString *target = identifier;
    BOOL usesClassicTabOrdering = [[[NSUserDefaults standardUserDefaults] stringForKey:@"interface_nav_order"] isEqualToString:@"classic"];
    if (usesClassicTabOrdering && [target isEqualToString:@"direct-inbox-tab"])
        return @"camera-tab";
    if (!usesClassicTabOrdering && [target isEqualToString:@"camera-tab"])
        return @"direct-inbox-tab";
    return target;
}

static BOOL MGTabButtonMatchesTarget(NSString *identifier, NSString *label, NSString *target) {
    if (target.length == 0 || [target isEqualToString:kMGGalleryQuickAccessDisabledValue])
        return NO;

    NSString *candidate = [NSString stringWithFormat:@"%@ %@", identifier ?: @"", label ?: @""].lowercaseString;
    if ([identifier isEqualToString:target])
        return YES;
    if ([target isEqualToString:@"mainfeed-tab"] && ([candidate containsString:@"mainfeed"] || [candidate containsString:@"home"]))
        return YES;
    if ([target isEqualToString:@"reels-tab"] && ([candidate containsString:@"clips"] || [candidate containsString:@"reels"]))
        return YES;
    if ([target isEqualToString:@"camera-tab"] && [candidate containsString:@"create"])
        return YES;
    if ([target isEqualToString:@"explore-tab"] && ([candidate containsString:@"explore"] || [candidate containsString:@"search"]))
        return YES;
    if ([target isEqualToString:@"direct-inbox-tab"] && ([candidate containsString:@"direct"] ||
                                                         [candidate containsString:@"inbox"] ||
                                                         [candidate containsString:@"message"]))
        return YES;
    if ([target isEqualToString:@"profile-tab"] && ([candidate containsString:@"profile"] ||
                                                    [candidate containsString:@"tab_avatar"]))
        return YES;
    return NO;
}

static BOOL MGIsMessagesOnlyMode(void) {
    return [MGSingleVisibleTabIdentifierFromPreferences() isEqualToString:MGTabIdentifierDirect];
}

static NSString *MGMartyGramTabIdentifierForAccessibilityIdentifier(NSString *identifier) {
    if ([identifier isEqualToString:@"mainfeed-tab"]) return MGTabIdentifierFeed;
    if ([identifier isEqualToString:@"reels-tab"]) return MGTabIdentifierClips;
    if ([identifier isEqualToString:@"direct-inbox-tab"]) return MGTabIdentifierDirect;
    if ([identifier isEqualToString:@"camera-tab"]) return MGTabIdentifierCreate;
    if ([identifier isEqualToString:@"explore-tab"]) return MGTabIdentifierSearch;
    if ([identifier isEqualToString:@"profile-tab"]) return MGTabIdentifierProfile;
    return nil;
}

static BOOL MGTabHiddenForIdentifier(NSString *identifier) {
    BOOL usesClassic = [[MGUtils getStringPref:@"interface_nav_order"] isEqualToString:@"classic"];

    // A hidden tab that Saved is borrowing still has its button on the bar, so
    // the shortcut stays on it instead of moving to the next tab along.
    NSString *martygramIdentifier = MGMartyGramTabIdentifierForAccessibilityIdentifier(identifier);
    if (martygramIdentifier && [martygramIdentifier isEqualToString:MGEffectiveSavedCarrier()])
        return NO;

    if ([identifier isEqualToString:@"mainfeed-tab"])
        return [MGUtils getBoolPref:@"interface_hide_feed_tab"];
    if ([identifier isEqualToString:@"reels-tab"])
        return [MGUtils getBoolPref:@"interface_hide_reels_tab"];
    if ([identifier isEqualToString:@"direct-inbox-tab"])
        return usesClassic || [MGUtils getBoolPref:@"interface_hide_msgs_tab"];
    if ([identifier isEqualToString:@"camera-tab"])
        return !usesClassic || [MGUtils getBoolPref:@"interface_hide_create_tab"];
    if ([identifier isEqualToString:@"explore-tab"])
        return [MGUtils getBoolPref:@"interface_hide_explore_tab"];
    if ([identifier isEqualToString:@"profile-tab"])
        return [MGUtils getBoolPref:@"interface_hide_profile_tab"];
    return NO;
}

static NSString *MGResolvedSettingsShortcutTabIdentifier(void) {
    if (![MGUtils getBoolPref:@"tools_settings_shortcut"])
        return nil;

    NSArray<NSString *> *priority = @[ @"mainfeed-tab", @"reels-tab", @"direct-inbox-tab", @"camera-tab", @"explore-tab", @"profile-tab" ];
    for (NSString *identifier in priority) {
        if (MGTabHiddenForIdentifier(identifier))
            continue;
        return identifier;
    }
    return nil;
}

static NSString *MGResolvedGalleryShortcutTabIdentifier(void) {
    NSString *preferred = MGGalleryShortcutTabIdentifier();
    if (preferred.length == 0 || [preferred isEqualToString:kMGGalleryQuickAccessDisabledValue])
        return nil;

    NSString *settingsHost = MGResolvedSettingsShortcutTabIdentifier();
    if (![preferred isEqualToString:settingsHost]) {
        return preferred;
    }

    // Clash! Settings wins on the preferred tab.
    // Gallery falls back to the next available visible tab that isn't settingsHost.
    NSArray<NSString *> *priority = @[ @"mainfeed-tab", @"reels-tab", @"direct-inbox-tab", @"camera-tab", @"explore-tab", @"profile-tab" ];
    for (NSString *identifier in priority) {
        if (MGTabHiddenForIdentifier(identifier))
            continue;
        if ([identifier isEqualToString:settingsHost])
            continue;
        return identifier;
    }

    return nil;
}

static BOOL MGTabIdentifierMatchesGalleryShortcut(NSString *identifier, NSString *label) {
    return MGTabButtonMatchesTarget(identifier, label, MGResolvedGalleryShortcutTabIdentifier());
}

// The accessibility label is localized, so it can never be compared against an
// English string. Identity comes from the identifier match alone.
static BOOL MGShouldReplaceProfileTabLongPress(NSString *identifier, NSString *label) {
    return [MGResolvedGalleryShortcutTabIdentifier() isEqualToString:@"profile-tab"] &&
           MGTabButtonMatchesTarget(identifier, label, @"profile-tab");
}

// Show MartyGram tweak settings by holding on the settings/more icon under profile for ~1 second
%group MGSettingsShortcutsHooks

// Quick access to tweak settings by holding on home tab button
%hook IGTabBarButton

- (void)setAccessibilityIdentifier:(NSString *)identifier {
    %orig;
    [self setNeedsLayout];
}

- (void)setAccessibilityLabel:(NSString *)label {
    %orig;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"SettingsShortcuts.layoutSubviews");

    NSString *identifier = self.accessibilityIdentifier ?: @"";
    NSString *label = self.accessibilityLabel ?: @"";

    NSString *settingsHost = MGResolvedSettingsShortcutTabIdentifier();
    BOOL hostsSettings = settingsHost && MGTabButtonMatchesTarget(identifier, label, settingsHost);
    BOOL matchesGallery = MGTabIdentifierMatchesGalleryShortcut(identifier, label);

    if (hostsSettings) {
        [self mg_removeGalleryLongPressIfNeeded];
        [self mg_addLongPressWithAction:@selector(handleHomeTabLongPress:) marker:kMGHomeTabSettingsLongPressAssocKey minimumDuration:kMGHomeTabLongPressDuration];

        // Remove Instagram's native long press(es) that compete with ours.
        // Both have 0.5s duration, and requireGestureRecognizerToFail is
        // unreliable when durations match — sometimes IG's fires instead.
        for (UIGestureRecognizer *g in [self.gestureRecognizers copy]) {
            if (![g isKindOfClass:[UILongPressGestureRecognizer class]])
                continue;
            if (objc_getAssociatedObject(g, kMGHomeTabSettingsLongPressAssocKey))
                continue;
            if (objc_getAssociatedObject(g, kMGGalleryTabLongPressAssocKey))
                continue;
            [self removeGestureRecognizer:g];
        }
    } else {
        [self mg_removeSettingsLongPressIfNeeded];
    }

    if (matchesGallery && !hostsSettings) {
        if (MGShouldReplaceProfileTabLongPress(identifier, label)) {
            [self mg_removeProfileAccountPickerLongPressIfNeeded];
        }
        [self mg_addLongPressWithAction:@selector(handleDirectInboxTabLongPress:) marker:kMGGalleryTabLongPressAssocKey minimumDuration:kMGGalleryTabLongPressDuration];
    } else {
        [self mg_removeGalleryLongPressIfNeeded];
    }
}

%new - (void)mg_addLongPressWithAction:(SEL)action marker:(const void *)marker minimumDuration:(NSTimeInterval)minimumDuration {
for (UIGestureRecognizer *gesture in self.gestureRecognizers) {
    if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
        continue;
    if (objc_getAssociatedObject(gesture, marker)) {
        return;
    }
}

UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:action];
longPress.minimumPressDuration = minimumDuration;
BOOL shouldCancel = (marker == kMGGalleryTabLongPressAssocKey || marker == kMGHomeTabSettingsLongPressAssocKey);
longPress.cancelsTouchesInView = shouldCancel;
longPress.delaysTouchesBegan = shouldCancel;
longPress.delaysTouchesEnded = shouldCancel;

for (UIGestureRecognizer *existing in self.gestureRecognizers) {
    [existing requireGestureRecognizerToFail:longPress];
}

[self addGestureRecognizer:longPress];
objc_setAssociatedObject(longPress, marker, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%new - (void)mg_removeProfileAccountPickerLongPressIfNeeded {
for (UIGestureRecognizer *gesture in [self.gestureRecognizers copy]) {
    if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
        continue;
    if (objc_getAssociatedObject(gesture, kMGGalleryTabLongPressAssocKey))
        continue;

    UILongPressGestureRecognizer *longPress = (UILongPressGestureRecognizer *)gesture;
    if (fabs(longPress.minimumPressDuration - 0.5) > 0.01)
        continue;

    [self removeGestureRecognizer:gesture];
}
}

%new - (void)mg_removeGalleryLongPressIfNeeded {
for (UIGestureRecognizer *gesture in [self.gestureRecognizers copy]) {
    if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
        continue;
    if (objc_getAssociatedObject(gesture, kMGGalleryTabLongPressAssocKey)) {
        [self removeGestureRecognizer:gesture];
    }
}
}

%new - (void)mg_removeSettingsLongPressIfNeeded {
for (UIGestureRecognizer *gesture in [self.gestureRecognizers copy]) {
    if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
        continue;
    if (objc_getAssociatedObject(gesture, kMGHomeTabSettingsLongPressAssocKey)) {
        [self removeGestureRecognizer:gesture];
    }
}
}

%new - (void)handleHomeTabLongPress:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan)
        return;

    MGFireShortcutHaptic();
    [MGUtils showSettingsVC:[self window]];
}

%new - (void)handleDirectInboxTabLongPress:(UILongPressGestureRecognizer *)sender {
if (sender.state != UIGestureRecognizerStateBegan)
    return;

MGFireShortcutHaptic();
[MGGalleryViewController presentGallery];
}
%end

%hook IGDirectInboxNavigationHeaderView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"SettingsShortcuts.layoutSubviews2");

    UIButton *btn = nil;
    if ([self respondsToSelector:@selector(messageButton)]) {
        btn = [self valueForKey:@"messageButton"];
    }
    if (btn) {
        BOOL shouldAdd = MGIsMessagesOnlyMode();
        if (shouldAdd) {
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[MGSettingsShortcutTarget sharedTarget]
                                                                                                     action:@selector(handleProfileMoreLongPress:)];
            longPress.minimumPressDuration = kMGProfileMoreSettingsLongPressDuration;
            longPress.cancelsTouchesInView = YES;
            longPress.delaysTouchesBegan = YES;
            longPress.delaysTouchesEnded = YES;

            for (UIGestureRecognizer *gesture in [btn.gestureRecognizers copy]) {
                if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]] &&
                    objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
                    [btn removeGestureRecognizer:gesture];
                }
            }

            for (UIGestureRecognizer *existing in btn.gestureRecognizers) {
                [existing requireGestureRecognizerToFail:longPress];
            }

            [btn addGestureRecognizer:longPress];
            objc_setAssociatedObject(longPress, kMGProfileMoreSettingsLongPressAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            // Clean up gesture if it shouldn't be here
            for (UIGestureRecognizer *gesture in [btn.gestureRecognizers copy]) {
                if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]] &&
                    objc_getAssociatedObject(gesture, kMGProfileMoreSettingsLongPressAssocKey)) {
                    [btn removeGestureRecognizer:gesture];
                }
            }
        }
    }
}
%end

%end

void MGInstallSettingsShortcutsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGSettingsShortcutsHooks,
              IGDirectInboxNavigationHeaderView = MGResolveIGClass(@"IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView",
                                                                    @"IGDirectInboxNavigationHeaderView"));
        MGInstallProfileMoreShortcutHooks();
    });
}
