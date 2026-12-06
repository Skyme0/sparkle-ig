#import "../../Utils.h"
#import "MGStrings.h"
#import "../../App/MGStabilityGuard.h"
#import "../../AssetUtils.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "MGNativeTabBar.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "../../App/MGPerfMeter.h"

static const void *kMGSavedTabIntentPendingKey = &kMGSavedTabIntentPendingKey;
static const void *kMGSavedTabFallbackHostKey = &kMGSavedTabFallbackHostKey;
static const void *kMGSavedTabButtonKey = &kMGSavedTabButtonKey;
static const void *kMGSavedTabButtonIdentityKey = &kMGSavedTabButtonIdentityKey;
static const void *kMGSavedTabOriginalImagesKey = &kMGSavedTabOriginalImagesKey;
static const void *kMGSavedTabOriginalLabelKey = &kMGSavedTabOriginalLabelKey;
static const void *kMGSavedTabSuppressedOverlaysKey = &kMGSavedTabSuppressedOverlaysKey;

static NSUInteger mg_savedTabRoutingBypassGeneration = 0;
static NSTimeInterval mg_savedTabRoutingBypassDeadline = 0;

static BOOL MGSavedTabRoutingBypassActive(void) {
    return mg_savedTabRoutingBypassDeadline > NSDate.timeIntervalSinceReferenceDate;
}

extern "C" void MGBeginSavedTabRoutingBypass(void) {
    NSUInteger generation = ++mg_savedTabRoutingBypassGeneration;
    mg_savedTabRoutingBypassDeadline = NSDate.timeIntervalSinceReferenceDate + 2.5;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mg_savedTabRoutingBypassGeneration == generation) {
            mg_savedTabRoutingBypassDeadline = 0;
        }
    });
}

extern "C" void MGEndSavedTabRoutingBypass(void) {
    ++mg_savedTabRoutingBypassGeneration;
    mg_savedTabRoutingBypassDeadline = 0;
}

static NSString *MGSavedCarrierIdentifier(void) {
    if (MGStabilityGuardIsSafeStartupMode())
        return MGTabSavedCarrierNone;
    return MGEffectiveSavedCarrier();
}

// Classic draws Messages in the feed header instead of the bar and the Tab
// Editor does not offer a toggle for it there, so a hide flag left behind by
// another layout must not quietly remove the header link (or the swipe) that is
// then the only way into the inbox.
static BOOL MGMessagesTabHidden(void) {
    if (MGStabilityGuardIsSafeStartupMode())
        return NO;
    NSString *layout = MGEffectiveTabLayout();
    if (!MGTabOccupiesBarSlot(MGTabIdentifierDirect, layout))
        return NO;
    return [MGUtils getBoolPref:MGTabHidePreferenceKey(MGTabIdentifierDirect)];
}

// Surfaces without a tab string are told apart by their subtype.
static BOOL MGSurfaceHasSubtype(IGMainAppSurfaceIntent *surface, NSUInteger subtype) {
    if (!surface)
        return NO;
    @try {
        return [(NSNumber *)[surface valueForKey:@"_subtype"] unsignedIntegerValue] == subtype;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// The Create launcher carries no tab string, so it is identified by its surface
// subtype. Instagram reuses 3 for the camera entry on every supported build.
static BOOL MGIsCreateSurface(IGMainAppSurfaceIntent *surface) {
    return MGSurfaceHasSubtype(surface, 3);
}

// Activity only becomes a tab of its own in regular width (unfolded foldables);
// in compact width it is the heart in the Feed header.
static BOOL MGIsActivitySurface(IGMainAppSurfaceIntent *surface) {
    return MGSurfaceHasSubtype(surface, 4);
}

static BOOL MGHasSavedTabDestination(void) {
    return ![MGSavedCarrierIdentifier() isEqualToString:MGTabSavedCarrierNone];
}

static BOOL MGSavedTabPreferenceMayEnable(void) {
    NSString *baseKey = MGPrefSavedTabCarrier;
    NSDictionary<NSString *, id> *preferences = NSUserDefaults.standardUserDefaults.dictionaryRepresentation;
    for (NSString *key in preferences) {
        if (([key isEqualToString:baseKey] || [key hasSuffix:[@"_" stringByAppendingString:baseKey]]) &&
            ![MGNormalizedSavedCarrier(preferences[key]) isEqualToString:MGTabSavedCarrierNone]) {
            return YES;
        }
    }
    return NO;
}

static NSString *MGTabIdentifierForSurface(IGMainAppSurfaceIntent *surface) {
    if (![surface isKindOfClass:%c(IGMainAppSurfaceIntent)]) return nil;
    NSString *tab = [surface tabStringFromSurfaceIntent];
    if ([tab isEqualToString:@"FEED"]) return MGTabIdentifierFeed;
    if ([tab isEqualToString:@"CLIPS"]) return MGTabIdentifierClips;
    if ([tab isEqualToString:@"DIRECT"]) return MGTabIdentifierDirect;
    if ([tab isEqualToString:@"SEARCH"]) return MGTabIdentifierSearch;
    if ([tab isEqualToString:@"PROFILE"]) return MGTabIdentifierProfile;
    return nil;
}

static BOOL MGIsSavedCarrierSurface(IGMainAppSurfaceIntent *surface) {
    NSString *carrier = MGSavedCarrierIdentifier();
    if ([carrier isEqualToString:MGTabSavedCarrierNone])
        return NO;
    NSString *identifier = MGTabIdentifierForSurface(surface);
    return identifier && [identifier isEqualToString:carrier];
}

static BOOL MGIsSavedViewController(UIViewController *controller) {
    NSString *className = NSStringFromClass(controller.class);
    return [className containsString:@"SavedMediaCollectionsViewController"] ||
           [className containsString:@"IGSavedMediaViewController"];
}

static UINavigationController *MGNativeSavedNavigationController(IGTabBarController *controller) {
    id manager = [MGUtils getIvarForObj:controller name:"_viewControllerManager"];
    SEL selector = NSSelectorFromString(@"savedCollectionsNavigationController");
    if (!manager || ![manager respondsToSelector:selector])
        return nil;

    id candidate = ((id (*)(id, SEL))objc_msgSend)(manager, selector);
    return [candidate isKindOfClass:[UINavigationController class]] ? candidate : nil;
}

// Called from -layoutSubviews of every tab bar button, so the identifier match
// (which allocates a lowercased copy) is resolved once and cached. A button with
// no identifier yet is not cached: the answer is not knowable until Instagram
// sets one, and the tab bar controller tags the real button by ivar anyway.
static NSString *MGTabIdentifierForButton(IGTabBarButton *button) {
    id cachedIdentity = objc_getAssociatedObject(button, kMGSavedTabButtonIdentityKey);
    if ([cachedIdentity isKindOfClass:[NSString class]])
        return cachedIdentity;
    if ([cachedIdentity isKindOfClass:[NSNull class]])
        return nil;

    NSString *identifier = button.accessibilityIdentifier;
    if (identifier.length == 0)
        return nil;

    NSString *normalized = identifier.lowercaseString;
    NSString *resolved = nil;
    if ([normalized containsString:@"reels"] || [normalized containsString:@"clips"])
        resolved = MGTabIdentifierClips;
    else if ([normalized containsString:@"direct"] || [normalized containsString:@"inbox"])
        resolved = MGTabIdentifierDirect;
    else if ([normalized containsString:@"explore"] || [normalized containsString:@"search"])
        resolved = MGTabIdentifierSearch;
    else if ([normalized containsString:@"profile"])
        resolved = MGTabIdentifierProfile;
    else if ([normalized containsString:@"feed"] || [normalized containsString:@"timeline"] ||
             [normalized containsString:@"home"])
        resolved = MGTabIdentifierFeed;
    else if ([normalized containsString:@"camera"] || [normalized containsString:@"create"])
        resolved = MGTabIdentifierCreate;

    // A resolved "none" is cached too: without it every layout pass of the
    // camera/activity buttons re-lowercases their identifier forever.
    objc_setAssociatedObject(button, kMGSavedTabButtonIdentityKey, resolved ?: (id)[NSNull null],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return resolved;
}

static UIImage *MGSavedTabImage(BOOL filledImage) {
    static UIImage *outline;
    static UIImage *filled;
    if (filledImage) {
        if (!filled) {
            filled = [[MGAssetUtils instagramIconNamed:@"save_filled" pointSize:24.0]
                imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        return filled;
    }

    if (!outline) {
        outline = [[MGAssetUtils instagramIconNamed:@"save" pointSize:24.0]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    return outline;
}

static void MGRememberOriginalTabImage(UIButton *button, UIControlState state, UIImage *image) {
    if (!image || image == MGSavedTabImage(NO) || image == MGSavedTabImage(YES))
        return;

    NSMutableDictionary<NSNumber *, UIImage *> *originalImages = objc_getAssociatedObject(button, kMGSavedTabOriginalImagesKey);
    if (!originalImages) {
        originalImages = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(button, kMGSavedTabOriginalImagesKey, originalImages, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    originalImages[@(state)] = image;
}

// The label MartyGram writes is localized, so it can never be compared against the
// English word. Resolved once because the language preference is restart-only,
// which also keeps the bundle lookup off the layout path.
static NSString *MGSavedTabAccessibilityLabel(void) {
    static NSString *label = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ label = MGL(@"TAB_SAVED"); });
    return label;
}

static void MGConfigureSavedTabButtonInstance(UIButton *button) {
    if (![button isKindOfClass:[UIButton class]])
        return;

    NSString *identifier = MGTabIdentifierForButton((IGTabBarButton *)button);
    BOOL shouldDisplaySaved = identifier && [identifier isEqualToString:MGSavedCarrierIdentifier()];

    UIControlState states[] = {
        UIControlStateNormal,
        UIControlStateHighlighted,
        UIControlStateSelected,
        UIControlStateSelected | UIControlStateHighlighted,
    };

    // The profile button draws the account's avatar over the button's own image,
    // so setting that image is not enough to show the Saved glyph: whatever is on
    // top has to go. Instagram uses a couple of different holders for it (a custom
    // button view, an overlay, or a plain image view added as a subview), and it
    // rebuilds them on layout, so every candidate is swept on every pass. The
    // button's own imageView is what draws the Saved glyph and is left alone.
    NSHashTable<UIView *> *suppressed = objc_getAssociatedObject(button, kMGSavedTabSuppressedOverlaysKey);
    if (shouldDisplaySaved) {
        if (!suppressed) {
            suppressed = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(button, kMGSavedTabSuppressedOverlaysKey, suppressed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSMutableArray<UIView *> *candidates = [NSMutableArray array];
        for (NSString *ivar in @[ @"_customView", @"_customOverlayView" ]) {
            UIView *overlay = [MGUtils getIvarForObj:button name:ivar.UTF8String];
            if ([overlay isKindOfClass:[UIView class]])
                [candidates addObject:overlay];
        }
        // The profile slot draws the account's avatar in a view of its own that is
        // not an image view, and on a multi-account install it is the picture, not
        // a glyph, so nothing but the button's own image may remain. Every other
        // slot only ever draws over its glyph with an image view, and its dots and
        // badges are left alone.
        BOOL drawsAvatar = [identifier isEqualToString:MGTabIdentifierProfile];
        for (UIView *subview in button.subviews) {
            if (subview == button.imageView || subview == button.titleLabel)
                continue;
            if (drawsAvatar || [subview isKindOfClass:[UIImageView class]])
                [candidates addObject:subview];
        }
        // Only views this hid are remembered, so a view Instagram had already
        // hidden for its own reasons is never revealed later.
        for (UIView *view in candidates) {
            if (view.hidden)
                continue;
            view.hidden = YES;
            [suppressed addObject:view];
        }
        // A slot that drew everything through a custom view may have had no use
        // for its own image view; it is what carries the Saved glyph now.
        if (button.imageView.hidden)
            button.imageView.hidden = NO;
    } else if (suppressed) {
        for (UIView *view in suppressed.allObjects)
            view.hidden = NO;
        objc_setAssociatedObject(button, kMGSavedTabSuppressedOverlaysKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (!shouldDisplaySaved) {
        NSDictionary<NSNumber *, UIImage *> *originalImages = objc_getAssociatedObject(button, kMGSavedTabOriginalImagesKey);
        for (NSUInteger index = 0; index < sizeof(states) / sizeof(states[0]); index++) {
            UIControlState state = states[index];
            UIImage *originalImage = originalImages[@(state)];
            if (originalImage && [button imageForState:state] != originalImage) {
                [button setImage:originalImage forState:state];
            }
        }
        NSString *originalLabel = objc_getAssociatedObject(button, kMGSavedTabOriginalLabelKey);
        if (originalLabel && [button.accessibilityLabel isEqualToString:MGSavedTabAccessibilityLabel()]) {
            button.accessibilityLabel = originalLabel;
        }
        return;
    }

    objc_setAssociatedObject(button, kMGSavedTabButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, kMGSavedTabButtonIdentityKey, identifier, OBJC_ASSOCIATION_COPY_NONATOMIC);

    if (!objc_getAssociatedObject(button, kMGSavedTabOriginalLabelKey) &&
        button.accessibilityLabel.length > 0 &&
        ![button.accessibilityLabel isEqualToString:MGSavedTabAccessibilityLabel()]) {
        objc_setAssociatedObject(button, kMGSavedTabOriginalLabelKey, button.accessibilityLabel, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }

    for (NSUInteger index = 0; index < sizeof(states) / sizeof(states[0]); index++) {
        UIControlState state = states[index];
        MGRememberOriginalTabImage(button, state, [button imageForState:state]);
    }

    UIImage *outline = MGSavedTabImage(NO);
    UIImage *filled = MGSavedTabImage(YES);

    if (outline && [button imageForState:UIControlStateNormal] != outline) {
        [button setImage:outline forState:UIControlStateNormal];
    }
    if (outline && [button imageForState:UIControlStateHighlighted] != outline) {
        [button setImage:outline forState:UIControlStateHighlighted];
    }
    if (filled && [button imageForState:UIControlStateSelected] != filled) {
        [button setImage:filled forState:UIControlStateSelected];
    }
    if (filled && [button imageForState:UIControlStateSelected | UIControlStateHighlighted] != filled) {
        [button setImage:filled forState:UIControlStateSelected | UIControlStateHighlighted];
    }
    // Writing this unconditionally would loop: the settings-shortcut hook calls
    // -setNeedsLayout from -setAccessibilityLabel:, so every write schedules the
    // pass that writes again.
    if (![button.accessibilityLabel isEqualToString:MGSavedTabAccessibilityLabel()]) {
        button.accessibilityLabel = MGSavedTabAccessibilityLabel();
    }
}

// The button the bar is actually showing for an identifier. Going through
// -_buttonForTabBarSurface: rather than the controller's ivars keeps this
// working when Instagram stores a slot somewhere other than the ivar its name
// suggests, which is the case for the camera slot on current builds.
static UIButton *MGBarButtonForIdentifier(IGTabBarController *controller, NSString *identifier) {
    if (!identifier || [identifier isEqualToString:MGTabSavedCarrierNone] ||
        ![controller respondsToSelector:@selector(_buttonForTabBarSurface:)])
        return nil;
    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    if (![surfaces isKindOfClass:[NSArray class]])
        return nil;
    for (IGMainAppSurfaceIntent *surface in surfaces) {
        if (![identifier isEqualToString:MGTabIdentifierForSurface(surface)])
            continue;
        id button = [controller _buttonForTabBarSurface:surface];
        return [button isKindOfClass:[UIButton class]] ? button : nil;
    }
    return nil;
}

// Stamps every tab bar button the controller owns with its MartyGram identifier.
// The ivars are authoritative: accessibility identifiers are only a fallback for
// buttons reached through -layoutSubviews before the controller is available.
static void MGStampTabButtonIdentities(IGTabBarController *controller) {
    NSDictionary<NSString *, NSString *> *identifiersByIvar = @{
        @"_timelineButton" : MGTabIdentifierFeed,
        @"_discoverVideoButton" : MGTabIdentifierClips,
        @"_directInboxButton" : MGTabIdentifierDirect,
        @"_exploreButton" : MGTabIdentifierSearch,
        @"_profileButton" : MGTabIdentifierProfile,
        @"_cameraButton" : MGTabIdentifierCreate,
    };
    for (NSString *ivar in identifiersByIvar) {
        UIButton *button = [MGUtils getIvarForObj:controller name:ivar.UTF8String];
        if (button)
            objc_setAssociatedObject(button, kMGSavedTabButtonIdentityKey, identifiersByIvar[ivar], OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
}

// Any bar button can be the carrier, so all of them are reconciled: the carrier
// picks up the Saved glyph and every other button gets its original artwork put
// back if it used to be the carrier.
static void MGConfigureSavedTabButton(IGTabBarController *controller) {
    MGStampTabButtonIdentities(controller);
    for (NSString *ivar in @[ @"_timelineButton", @"_discoverVideoButton", @"_directInboxButton",
                              @"_exploreButton", @"_profileButton", @"_cameraButton" ])
        MGConfigureSavedTabButtonInstance([MGUtils getIvarForObj:controller name:ivar.UTF8String]);

    // The ivars do not always hold the button that is actually on the bar, so
    // the surface map is the authority: it is the same lookup the bar itself
    // uses to place buttons.
    NSString *carrier = MGSavedCarrierIdentifier();
    UIButton *carrierButton = MGBarButtonForIdentifier(controller, carrier);
    if (carrierButton) {
        objc_setAssociatedObject(carrierButton, kMGSavedTabButtonIdentityKey, carrier, OBJC_ASSOCIATION_COPY_NONATOMIC);
        MGConfigureSavedTabButtonInstance(carrierButton);
    }
}

// Containment only. -presentedViewController resolves through the ancestor chain,
// so every child would re-walk the same presented subtree and the sweep would cost
// exponential time on a deep hierarchy. The tab bar controller is never inside a
// presentation, so there is nothing down there to find anyway.
static IGTabBarController *MGFindTabBarController(UIViewController *controller) {
    if (!controller)
        return nil;
    if ([controller isKindOfClass:%c(IGTabBarController)])
        return (IGTabBarController *)controller;

    for (UIViewController *child in controller.childViewControllers) {
        IGTabBarController *childMatch = MGFindTabBarController(child);
        if (childMatch)
            return childMatch;
    }
    return nil;
}

static void MGConfigureExistingSavedTabButton(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            IGTabBarController *controller = MGFindTabBarController(window.rootViewController);
            if (controller) {
                MGConfigureSavedTabButton(controller);
                return;
            }
        }
    }

    IGTabBarController *controller = MGFindTabBarController(UIApplication.sharedApplication.keyWindow.rootViewController);
    MGConfigureSavedTabButton(controller);
}

static void MGScheduleSavedTabButtonReconciliation(void) {
    MGConfigureExistingSavedTabButton();
    for (NSNumber *delay in @[ @0.25, @1.0 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            MGConfigureExistingSavedTabButton();
        });
    }
}

static void MGFinishSavedTabIntent(UINavigationController *navigationController, NSUInteger attempt) {
    UIViewController *top = navigationController.topViewController;
    if (MGIsSavedViewController(top)) {
        if (objc_getAssociatedObject(navigationController, kMGSavedTabFallbackHostKey) &&
            navigationController.viewControllers.count != 1) {
            [navigationController setViewControllers:@[ top ] animated:NO];
        }
        objc_setAssociatedObject(navigationController, kMGSavedTabIntentPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (attempt >= 12) {
        MGLog(@"TabBar", @"[MartyGram] Timed out waiting for Instagram's Saved controller");
        objc_setAssociatedObject(navigationController, kMGSavedTabIntentPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGFinishSavedTabIntent(navigationController, attempt + 1);
    });
}

// Instagram's own "open the Saved home" intent. The two-argument initializer is
// the current one; older builds only take the entry module.
static id MGMakeSavedIntentTarget(void) {
    id target = [NSClassFromString(@"IGSaveHomeIntentTarget") alloc];
    SEL currentInitializer = NSSelectorFromString(@"initWithEntryModule:selectedTab:");
    if ([target respondsToSelector:currentInitializer])
        return ((id (*)(id, SEL, id, id))objc_msgSend)(target, currentInitializer, @"tab_bar", nil);
    SEL legacyInitializer = NSSelectorFromString(@"initWithEntryModule:");
    if ([target respondsToSelector:legacyInitializer])
        return ((id (*)(id, SEL, id))objc_msgSend)(target, legacyInitializer, @"tab_bar");
    return nil;
}

static void MGOpenSavedInFallbackNavigationController(IGTabBarController *tabBarController,
                                                        UINavigationController *navigationController) {
    if (!navigationController || MGIsSavedViewController(navigationController.topViewController))
        return;
    if (objc_getAssociatedObject(navigationController, kMGSavedTabIntentPendingKey))
        return;

    // -fb_intentHandler is a stored per-controller association rather than
    // something every controller carries, so it answers nil unless something
    // installed a handler on that exact object. Newer builds set one on the tab's
    // navigation controller; IG 410 sets none anywhere reachable from this stack
    // (its -fb_fallbackIntentHandlingAncestorVC chain and the tab bar controller
    // were both checked on device and came back empty), so the URL route below is
    // the only way in there. That is expected, not a failure worth a line per tap.
    id<FBIntentHandler> handler = [navigationController respondsToSelector:@selector(fb_intentHandler)]
                                      ? [navigationController fb_intentHandler]
                                      : nil;
    if (![handler respondsToSelector:@selector(handleIntent:)]) {
        static dispatch_once_t noticeToken;
        dispatch_once(&noticeToken, ^{
            MGLog(@"TabBar", @"[MartyGram] Saved intent handler unavailable; using instagram://saved for this session");
        });
        id userSession = [MGUtils getIvarForObj:tabBarController name:"_userSession"];
        Class urlHandlerClass = NSClassFromString(@"IGURLHandler");
        SEL openSelector = NSSelectorFromString(@"openInternalURL:presentationConfig:controller:animated:userSession:annotation:");
        if ([urlHandlerClass respondsToSelector:openSelector]) {
            BOOL opened = ((BOOL (*)(id, SEL, id, id, id, BOOL, id, id))objc_msgSend)(urlHandlerClass,
                                                                                       openSelector,
                                                                                       [NSURL URLWithString:@"instagram://saved"],
                                                                                       nil,
                                                                                       navigationController,
                                                                                       NO,
                                                                                       userSession,
                                                                                       nil);
            if (opened) {
                objc_setAssociatedObject(navigationController, kMGSavedTabIntentPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(navigationController, kMGSavedTabFallbackHostKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                MGFinishSavedTabIntent(navigationController, 0);
            }
        }
        return;
    }

    id target = MGMakeSavedIntentTarget();
    if (!target) {
        MGLog(@"TabBar", @"[MartyGram] Unable to construct Instagram's Saved intent target");
        return;
    }

    objc_setAssociatedObject(navigationController, kMGSavedTabIntentPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(navigationController, kMGSavedTabFallbackHostKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id))objc_msgSend)(handler, @selector(handleIntent:), target);
    MGFinishSavedTabIntent(navigationController, 0);
}

static void MGEnsureSavedTabDestination(IGTabBarController *controller) {
    if (!MGHasSavedTabDestination())
        return;

    UINavigationController *nativeSavedNavigationController = MGNativeSavedNavigationController(controller);
    if (nativeSavedNavigationController)
        return;

    UIViewController *selected = controller.selectedViewController;
    UINavigationController *navigationController = [selected isKindOfClass:[UINavigationController class]]
                                                       ? (UINavigationController *)selected
                                                       : nil;
    // Only Reels has a dedicated accessor worth falling back to; for any other
    // carrier the selected controller is the one being redirected.
    if (!navigationController && [MGSavedCarrierIdentifier() isEqualToString:MGTabIdentifierClips])
        navigationController = [controller discoverVideoNavigationController];
    MGOpenSavedInFallbackNavigationController(controller, navigationController);
}

static IGTabBarController *MGLiveTabBarController(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            IGTabBarController *controller = MGFindTabBarController(window.rootViewController);
            if (controller)
                return controller;
        }
    }
    return MGFindTabBarController(UIApplication.sharedApplication.keyWindow.rootViewController);
}

// Pushes Instagram's Saved home onto the tab that is showing, for shortcuts
// (a tab hold, the feed header button). Same route as the Saved tab: the tab's
// own intent handler where one is installed, the internal URL where it is not
// (IG 410). Unlike the tab, the stack is left as it is, so Back returns to
// whatever the tab was showing.
extern "C" BOOL MGOpenInstagramSavedHome(void) {
    IGTabBarController *controller = MGLiveTabBarController();
    UIViewController *selected = controller.selectedViewController;
    UINavigationController *navigationController = [selected isKindOfClass:[UINavigationController class]]
                                                       ? (UINavigationController *)selected
                                                       : selected.navigationController;
    if (!navigationController)
        return NO;
    if (MGIsSavedViewController(navigationController.topViewController))
        return YES;

    id<FBIntentHandler> handler = [navigationController respondsToSelector:@selector(fb_intentHandler)]
                                      ? [navigationController fb_intentHandler]
                                      : nil;
    id target = [handler respondsToSelector:@selector(handleIntent:)] ? MGMakeSavedIntentTarget() : nil;
    if (target) {
        ((void (*)(id, SEL, id))objc_msgSend)(handler, @selector(handleIntent:), target);
        return YES;
    }

    id userSession = [MGUtils getIvarForObj:controller name:"_userSession"];
    Class urlHandlerClass = NSClassFromString(@"IGURLHandler");
    SEL openSelector = NSSelectorFromString(@"openInternalURL:presentationConfig:controller:animated:userSession:annotation:");
    if (![urlHandlerClass respondsToSelector:openSelector])
        return NO;
    // A Saved tab would otherwise take the route over and switch tabs instead.
    // The bypass stays up after a route that opened, which may land after this
    // returns, and lapses on its own; a route that did not open ends it now.
    MGBeginSavedTabRoutingBypass();
    BOOL opened = ((BOOL (*)(id, SEL, id, id, id, BOOL, id, id))objc_msgSend)(urlHandlerClass,
                                                                              openSelector,
                                                                              [NSURL URLWithString:@"instagram://saved"],
                                                                              nil,
                                                                              navigationController,
                                                                              YES,
                                                                              userSession,
                                                                              nil);
    if (!opened)
        MGEndSavedTabRoutingBypass();
    return opened;
}

// Shared bookkeeping for the -_setSelectedTabBarSurface: overloads. The shorter
// one forwards to the longer on newer builds, so the work is keyed to the
// outermost call and runs exactly once per selection.
typedef struct {
    BOOL bypassesSaved;
    BOOL selectsSaved;
    BOOL isOutermost;
} MGSavedTabSelection;

static NSUInteger mg_savedTabSelectionDepth = 0;

static MGSavedTabSelection MGBeginSavedTabSelection(IGMainAppSurfaceIntent *surface) {
    BOOL isSavedCarrier = MGIsSavedCarrierSurface(surface);
    BOOL bypassesSaved = isSavedCarrier && MGSavedTabRoutingBypassActive();
    MGSavedTabSelection selection = {
        .bypassesSaved = bypassesSaved,
        .selectsSaved = isSavedCarrier && !bypassesSaved,
        .isOutermost = (mg_savedTabSelectionDepth == 0),
    };
    mg_savedTabSelectionDepth++;
    return selection;
}

static void MGFinishSavedTabSelection(IGTabBarController *controller, MGSavedTabSelection selection) {
    if (mg_savedTabSelectionDepth > 0) {
        mg_savedTabSelectionDepth--;
    }
    if (!selection.isOutermost)
        return;

    if (selection.bypassesSaved) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            MGEndSavedTabRoutingBypass();
        });
    }
    if (selection.selectsSaved) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MGConfigureSavedTabButton(controller);
            MGEnsureSavedTabDestination(controller);
        });
    }
}

static BOOL MGHandleSavedCarrierButtonPress(IGTabBarController *controller, NSString *identifier) {
    if (!identifier || ![MGSavedCarrierIdentifier() isEqualToString:identifier])
        return NO;
    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    for (IGMainAppSurfaceIntent *surface in surfaces) {
        NSString *surfaceIdentifier = MGTabIdentifierForSurface(surface);
        if (surfaceIdentifier && [surfaceIdentifier isEqualToString:identifier]) {
            [controller setSelectedTabBarSurface:surface animated:YES];
            MGConfigureSavedTabButton(controller);
            dispatch_async(dispatch_get_main_queue(), ^{ MGEnsureSavedTabDestination(controller); });
            return YES;
        }
    }
    return NO;
}

// Set while the launch tab is applied by pressing its tab button, so tab button
// hooks that treat a press on the current tab as a re-tap (Confirm Feed Refresh,
// Disable Home Tab Refresh) let it through.
static BOOL sMGApplyingLaunchTab = NO;

extern "C" BOOL MGNavigationIsApplyingLaunchTab(void) {
    return sMGApplyingLaunchTab;
}

static NSString *MGSelectorForLaunchTabPreference(NSString *preference) {
    if ([preference isEqualToString:@"feed"])
        return @"_timelineButtonPressed";
    if ([preference isEqualToString:@"reels"])
        return @"_discoverVideoButtonPressed";
    if ([preference isEqualToString:@"inbox"])
        return @"_directInboxButtonPressed";
    if ([preference isEqualToString:@"explore"])
        return @"_exploreButtonPressed";
    if ([preference isEqualToString:@"profile"])
        return @"_profileButtonPressed";
    return nil;
}

static NSString *MGSelectorForSurfaceIntent(IGMainAppSurfaceIntent *surface) {
    if (!surface || ![surface isKindOfClass:%c(IGMainAppSurfaceIntent)])
        return nil;
    NSString *tab = [surface tabStringFromSurfaceIntent];
    if ([tab isEqualToString:@"FEED"])
        return @"_timelineButtonPressed";
    if ([tab isEqualToString:@"CLIPS"])
        return @"_discoverVideoButtonPressed";
    if ([tab isEqualToString:@"DIRECT"])
        return @"_directInboxButtonPressed";
    if ([tab isEqualToString:@"SEARCH"])
        return @"_exploreButtonPressed";
    if ([tab isEqualToString:@"PROFILE"])
        return @"_profileButtonPressed";
    return nil;
}

BOOL isSurfaceShown(IGMainAppSurfaceIntent *surface) {
    if (MGStabilityGuardIsSafeStartupMode()) {
        return YES;
    }
    NSString *identifier = MGTabIdentifierForSurface(surface);
    NSString *carrier = MGSavedCarrierIdentifier();
    // The Saved carrier is a hidden slot that MartyGram draws as Saved, so its hide
    // flag must not remove it: hiding it is exactly what freed the slot.
    if (identifier && [identifier isEqualToString:carrier])
        return YES;
    NSString *hideKey = identifier ? MGTabHidePreferenceKey(identifier) : nil;
    if (hideKey.length > 0 && [MGUtils getBoolPref:hideKey])
        return NO;
    if (MGIsCreateSurface(surface) && [MGUtils getBoolPref:@"interface_hide_create_tab"])
        return NO;
    // The Activity tab follows Feed: hiding Feed hides its heart in compact
    // width, so the regular-width tab that replaces the heart goes with it.
    if (MGIsActivitySurface(surface) && [MGUtils getBoolPref:MGTabHidePreferenceKey(MGTabIdentifierFeed)])
        return NO;
    return YES;
}

NSArray *filterSurfacesArray(NSArray *surfaces) {
    if (![surfaces isKindOfClass:[NSArray class]] || MGStabilityGuardIsSafeStartupMode())
        return surfaces ?: @[];

    NSMutableDictionary<NSString *, id> *knownSurfaces = [NSMutableDictionary dictionary];
    NSMutableArray *unknownSurfaces = [NSMutableArray array];
    for (id surface in surfaces) {
        NSString *identifier = MGTabIdentifierForSurface(surface);
        if (identifier.length > 0 && !knownSurfaces[identifier])
            knownSurfaces[identifier] = surface;
        else if (!identifier)
            [unknownSurfaces addObject:surface];
    }

    NSString *layout = MGEffectiveTabLayout();
    if ([layout isEqualToString:MGTabLayoutClassic]) {
        NSMutableArray *classic = [NSMutableArray array];
        for (id surface in surfaces) {
            if (isSurfaceShown(surface)) [classic addObject:surface];
        }
        BOOL hasDestination = NO;
        for (id surface in classic) {
            if (MGTabIdentifierForSurface(surface)) { hasDestination = YES; break; }
        }
        if (!hasDestination) {
            id fallback = knownSurfaces[MGTabIdentifierFeed];
            if (!fallback) {
                for (NSString *identifier in MGCanonicalTabIdentifiers()) {
                    if (knownSurfaces[identifier]) { fallback = knownSurfaces[identifier]; break; }
                }
            }
            if (fallback) [classic insertObject:fallback atIndex:0];
        }
        return classic;
    }

    NSString *savedCarrier = MGSavedCarrierIdentifier();
    BOOL usesCustomOrder = [layout isEqualToString:MGTabLayoutCustom];
    NSArray<NSString *> *order = usesCustomOrder
                                     ? MGNormalizeTabOrder([NSUserDefaults.standardUserDefaults objectForKey:MGPrefCustomTabOrder])
                                     : MGCanonicalTabIdentifiers();
    NSMutableArray *transformed = [NSMutableArray array];
    for (NSString *identifier in order) {
        // Saved has no surface of its own: it is drawn by the carrier, which is
        // why the carrier is skipped where its own identifier appears. Outside a
        // custom order there is no Saved entry, so the carrier keeps its native
        // position and simply renders as Saved.
        BOOL isSavedEntry = [identifier isEqualToString:MGTabIdentifierSaved];
        if (isSavedEntry && !MGHasSavedTabDestination())
            continue;
        if (usesCustomOrder && !isSavedEntry && [identifier isEqualToString:savedCarrier])
            continue;
        id surface = knownSurfaces[isSavedEntry ? savedCarrier : identifier];
        if (surface && isSurfaceShown(surface)) [transformed addObject:surface];
    }
    // Keep Instagram surfaces MartyGram does not know about, so a future app
    // update does not silently delete them. Each keeps the slot Instagram gave
    // it, counted in tabs MartyGram places: in regular width Instagram puts
    // Activity and Create before the last tab, and appending them would move
    // them under Profile even in the Default layout.
    NSUInteger placedUnknowns = 0;
    NSUInteger knownBefore = 0;
    for (id surface in surfaces) {
        if (MGTabIdentifierForSurface(surface)) {
            if (isSurfaceShown(surface))
                knownBefore++;
            continue;
        }
        if (![unknownSurfaces containsObject:surface] || !isSurfaceShown(surface))
            continue;
        NSUInteger knownCount = transformed.count - placedUnknowns;
        NSUInteger slot = MIN(knownBefore, knownCount) + placedUnknowns;
        [transformed insertObject:surface atIndex:MIN(slot, transformed.count)];
        placedUnknowns++;
    }

    BOOL hasDestination = NO;
    for (id surface in transformed) {
        if (MGTabIdentifierForSurface(surface)) { hasDestination = YES; break; }
    }
    if (!hasDestination) {
        id fallback = knownSurfaces[MGTabIdentifierFeed];
        if (!fallback) {
            for (NSString *identifier in MGCanonicalTabIdentifiers()) {
                if (knownSurfaces[identifier]) { fallback = knownSurfaces[identifier]; break; }
            }
        }
        if (fallback) [transformed insertObject:fallback atIndex:0];
    }
    return transformed;
}

// Instagram assembles the tab bar from its own fixed button list and only uses
// the surface array to decide which buttons survive, so reordering
// _tabBarSurfaces changes the index each surface maps to without moving a single
// glyph. The visual order is decided exclusively by the order buttons are handed
// to the bar, which is what this re-applies. Both arrays end up in the same
// order, which is also what keeps the selection indicator on the right button.
static void MGApplyCustomTabButtonOrder(IGTabBarController *controller) {
    if (MGStabilityGuardIsSafeStartupMode())
        return;
    if (![MGEffectiveTabLayout() isEqualToString:MGTabLayoutCustom])
        return;

    id<MGTabBarViewRepresentable> bar = (id<MGTabBarViewRepresentable>)controller.tabBar;
    if (![bar respondsToSelector:@selector(addTabButton:)] ||
        ![bar respondsToSelector:@selector(clearTabButtons)] ||
        ![bar respondsToSelector:@selector(buttons)] ||
        ![controller respondsToSelector:@selector(_buttonForTabBarSurface:)])
        return;

    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    if (![surfaces isKindOfClass:[NSArray class]] || surfaces.count == 0)
        return;

    id selectedSurface = [controller respondsToSelector:@selector(selectedTabBarSurface)]
                             ? [controller selectedTabBarSurface]
                             : nil;
    NSMutableArray<UIView *> *desired = [NSMutableArray array];
    NSInteger selectedIndex = NSNotFound;
    for (id surface in surfaces) {
        id button = [controller _buttonForTabBarSurface:surface];
        if (![button isKindOfClass:[UIView class]])
            continue;
        if (selectedSurface && surface == selectedSurface)
            selectedIndex = (NSInteger)desired.count;
        [desired addObject:button];
    }
    if (desired.count == 0)
        return;

    NSArray *current = bar.buttons;
    if ([current isKindOfClass:[NSArray class]] && [current isEqualToArray:desired])
        return;

    [bar clearTabButtons];
    for (UIView *button in desired)
        [bar addTabButton:button];
    if (selectedIndex != NSNotFound && [bar respondsToSelector:@selector(setSelectedTabBarItemIndex:)])
        [bar setSelectedTabBarItemIndex:selectedIndex];
    [controller.tabBar setNeedsLayout];
}

// Instagram rewrites _tabBarSurfaces with its own unfiltered list whenever it
// repopulates the bar, and derives the selected button index from that ivar. A
// selection made in that window lands on the index the surface has in the full
// list, so with Feed hidden, picking Reels lights up the button after it.
static void MGFilterTabBarSurfacesIvar(IGTabBarController *controller) {
    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    if ([surfaces isKindOfClass:[NSArray class]])
        [MGUtils setIvarForObj:controller name:"_tabBarSurfaces" value:filterSurfacesArray(surfaces)];
}

static void MGSyncTabBarSelectionIndex(IGTabBarController *controller) {
    if (MGStabilityGuardIsSafeStartupMode())
        return;
    id<MGTabBarViewRepresentable> bar = (id<MGTabBarViewRepresentable>)controller.tabBar;
    if (![bar respondsToSelector:@selector(setSelectedTabBarItemIndex:)] ||
        ![controller respondsToSelector:@selector(selectedTabBarSurface)])
        return;
    id selectedSurface = [controller selectedTabBarSurface];
    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    if (!selectedSurface || ![surfaces isKindOfClass:[NSArray class]])
        return;
    NSUInteger index = [surfaces indexOfObject:selectedSurface];
    if (index != NSNotFound)
        [bar setSelectedTabBarItemIndex:(NSInteger)index];
}

// IG 451+ can drive the bar with a native UITabBarController instead of its own
// tab bar view (foldables, or the forced System Tab Bar). That path builds its
// tabs from _tabBarSurfaces (regular width) and _nativeCompactTabBarSurfaces
// (compact width) and never asks _buttonForTabBarSurface:, so NativeTabBar.xm
// has both lists filtered here before it installs or updates. The regular list
// takes the configured order; the compact one keeps only surfaces that are
// still shown, in that same order, and falls back to the first five shown.
extern "C" void MGNavigationPrepareNativeTabBarSurfaces(id controller) {
    if (MGStabilityGuardIsSafeStartupMode() || !MGNativeTabBarIsActive(controller))
        return;

    NSArray *surfaces = [MGUtils getIvarForObj:controller name:"_tabBarSurfaces"];
    if (![surfaces isKindOfClass:[NSArray class]] || surfaces.count == 0)
        return;
    NSArray *filtered = filterSurfacesArray(surfaces);
    if (filtered.count == 0)
        return;
    [MGUtils setIvarForObj:controller name:"_tabBarSurfaces" value:filtered];

    NSArray *compact = [MGUtils getIvarForObj:controller name:"_nativeCompactTabBarSurfaces"];
    NSMutableArray *filteredCompact = [NSMutableArray array];
    if ([compact isKindOfClass:[NSArray class]] && compact.count > 0) {
        for (id surface in filtered) {
            if ([compact containsObject:surface])
                [filteredCompact addObject:surface];
        }
    }
    if (filteredCompact.count == 0)
        [filteredCompact addObjectsFromArray:[filtered subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)5, filtered.count))]];
    if (![compact isKindOfClass:[NSArray class]] || ![compact isEqualToArray:filteredCompact])
        [MGUtils setIvarForObj:controller name:"_nativeCompactTabBarSurfaces" value:[filteredCompact copy]];
}

static UITabBarController *MGNativeSystemTabBarController(UIViewController *controller) {
    for (UIViewController *child in controller.childViewControllers) {
        if ([child isKindOfClass:[UITabBarController class]])
            return (UITabBarController *)child;
    }
    return nil;
}

// The native descriptor takes its artwork from the carrier's button, which
// already draws Saved, but its title from the surface, so the UITab would still
// read as the borrowed tab to VoiceOver and the large-text HUD.
extern "C" void MGNavigationDecorateNativeTabs(id controller) {
    if (MGStabilityGuardIsSafeStartupMode() || !MGNativeTabBarIsActive(controller) || !MGHasSavedTabDestination())
        return;
    SEL identifierSelector = NSSelectorFromString(@"_nativeIdentifierForSurface:");
    UITabBarController *system = MGNativeSystemTabBarController(controller);
    SEL tabsSelector = NSSelectorFromString(@"tabs");
    if (![controller respondsToSelector:identifierSelector] || ![system respondsToSelector:tabsSelector])
        return;

    NSString *carrier = MGSavedCarrierIdentifier();
    id nativeIdentifier = nil;
    for (IGMainAppSurfaceIntent *surface in (NSArray *)[MGUtils getIvarForObj:controller name:"_tabBarSurfaces"]) {
        if ([carrier isEqualToString:MGTabIdentifierForSurface(surface) ?: @""]) {
            nativeIdentifier = ((id (*)(id, SEL, id))objc_msgSend)(controller, identifierSelector, surface);
            break;
        }
    }
    if (!nativeIdentifier)
        return;
    NSArray *tabs = ((NSArray * (*)(id, SEL)) objc_msgSend)(system, tabsSelector);
    id carrierTab = nil;
    BOOL siblingsShowTitles = NO;
    for (id tab in tabs) {
        if (![tab respondsToSelector:@selector(identifier)] || ![tab respondsToSelector:@selector(title)])
            continue;
        if ([[tab identifier] isEqual:nativeIdentifier])
            carrierTab = tab;
        else if ([[tab title] length] > 0)
            siblingsShowTitles = YES;
    }
    if (!carrierTab)
        return;
    NSString *label = MGSavedTabAccessibilityLabel();
    // Instagram leaves its tab titles empty so the bar shows icons only, and
    // UIKit draws any non-empty title under the icon. Only give Saved a title
    // when the other tabs carry one too; otherwise keep the bar icon-only and
    // name the tab through its accessibility label.
    NSString *title = siblingsShowTitles ? label : @"";
    if ([carrierTab respondsToSelector:@selector(setTitle:)] && ![[carrierTab title] ?: @"" isEqualToString:title])
        [carrierTab setTitle:title];
    if ([carrierTab respondsToSelector:@selector(setAccessibilityLabel:)] && ![[carrierTab accessibilityLabel] isEqualToString:label])
        [carrierTab setAccessibilityLabel:label];
}

extern "C" BOOL MGNavigationProfileTabCarriesSaved(void) {
    return [MGSavedCarrierIdentifier() isEqualToString:MGTabIdentifierProfile];
}

// Should the tab bar be taken away entirely? Only when the configuration leaves
// exactly one tab, and only for a tab that keeps a way back into MartyGram
// Settings without the tab bar long-press.
static BOOL MGShouldHideTabBarForSingleTab(void) {
    if (![MGUtils getBoolPref:@"interface_hide_tab_bar_in_messages_only"])
        return NO;
    NSString *single = MGSingleVisibleTabIdentifierFromPreferences();
    return single != nil && MGSingleTabAllowsHidingTabBar(single);
}

extern "C" BOOL MGNavigationSingleTabHidesTabBar(void) {
    return MGShouldHideTabBarForSingleTab();
}

// The native bar is shown and hidden through UIKit's tab bar controller, whose
// floating bar carries the tab on its own, so hiding the bar view is not
// enough. NativeTabBar.xm's visibility hook keeps every later request hidden.
static void MGHideNativeTabBarForSingleTab(IGTabBarController *controller) {
    SEL setter = NSSelectorFromString(@"setTabBarVisibilityHidden:animated:");
    if (!MGNativeTabBarIsActive(controller) || ![controller respondsToSelector:setter])
        return;
    Ivar hiddenIvar = class_getInstanceVariable(object_getClass(controller), "_nativeTabBarHidden");
    if (hiddenIvar && *((uint8_t *)(__bridge void *)controller + ivar_getOffset(hiddenIvar)) != 0)
        return;
    ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(controller, setter, YES, NO);
}

///////////////////////////////////////////////

// Installed separately from the rest of the navigation hooks: this one runs on
// every layout pass of every tab bar button, so users who only reordered or hid
// tabs should not pay for it.
//
// -layoutSubviews is the only re-entry point worth hooking here. The obvious
// alternatives, -setImage:forState: and -setAccessibilityIdentifier:, are
// inherited from UIButton/UIView rather than implemented by IGTabBarButton, and
// hooking a method a class only inherits does not reliably bind. Re-applying the
// icon on the next layout pass covers the same ground: whenever Instagram puts
// its own image back, the pass that follows swaps it out again.
%group MGSavedTabButtonHooks

%hook IGTabBarButton
- (void)layoutSubviews {
    %orig;
    MGConfigureSavedTabButtonInstance(self);
}
%end

%end

%group MGNavigationHooks

%hook IGTabBarControllerSwipeCoordinator
- (id)initWithSurfaces:(id)surfaces parentViewController:(id)controller enableHaptics:(_Bool)haptics launcherSet:(id)set {
    // Removes the surface from the main swipeable app collection view
    NSArray *filtered = filterSurfacesArray(surfaces);
    return %orig(filtered, controller, haptics, set);
}

// Instagram rebuilds its own surface list whenever it repopulates the tab bar
// and, on finding it differs from the filtered one, hands the fresh list to the
// coordinator here. Left unfiltered, hidden tabs come back in the swipe while
// staying out of the bar.
- (void)updateSurfaces:(id)surfaces {
    %orig(filterSurfacesArray(surfaces));
}
%end

%hook IGTabBarController
- (void)viewDidLoad {
    %orig;
    NSArray *surfaces = [MGUtils getIvarForObj:self name:"_tabBarSurfaces"];
    if (surfaces) {
        [MGUtils setIvarForObj:self name:"_tabBarSurfaces" value:filterSurfacesArray(surfaces)];
    }
    MGConfigureSavedTabButton(self);
}

- (void)_createAndConfigureReelsButtonIfNeeded {
    %orig;
    MGConfigureSavedTabButton(self);
}

- (id)navigationViewControllerForAppSurfaceIntent:(IGMainAppSurfaceIntent *)surface {
    if (MGHasSavedTabDestination() &&
        !MGSavedTabRoutingBypassActive() &&
        MGIsSavedCarrierSurface(surface)) {
        UINavigationController *savedNavigationController = MGNativeSavedNavigationController(self);
        if (savedNavigationController)
            return savedNavigationController;
    }
    return %orig;
}

// Each of these runs %orig untouched unless that exact tab is the Saved carrier.
- (void)_timelineButtonPressed {
    if (!MGHandleSavedCarrierButtonPress(self, MGTabIdentifierFeed)) %orig;
}

- (void)_discoverVideoButtonPressed {
    if (!MGHandleSavedCarrierButtonPress(self, MGTabIdentifierClips)) %orig;
}

- (void)_directInboxButtonPressed {
    if (!MGHandleSavedCarrierButtonPress(self, MGTabIdentifierDirect)) %orig;
}

- (void)_exploreButtonPressed {
    if (!MGHandleSavedCarrierButtonPress(self, MGTabIdentifierSearch)) %orig;
}

- (void)_profileButtonPressed {
    if (!MGHandleSavedCarrierButtonPress(self, MGTabIdentifierProfile)) %orig;
}

- (void)_setSelectedTabBarSurface:(IGMainAppSurfaceIntent *)surface
                   isTabBarAction:(BOOL)isTabBarAction
                         animated:(BOOL)animated
                 navigationAction:(NSUInteger)navigationAction
                skipMainFeedFetch:(BOOL)skipMainFeedFetch {
    MGFilterTabBarSurfacesIvar(self);
    MGSavedTabSelection selection = MGBeginSavedTabSelection(surface);
    %orig;
    MGFinishSavedTabSelection(self, selection);
}

// IG added a second overload carrying a trailing animateIndicator:, and call
// sites use whichever they were written against. Both have to do the same
// bookkeeping or the routing bypass is never torn down on the newer path.
- (void)_setSelectedTabBarSurface:(IGMainAppSurfaceIntent *)surface
                   isTabBarAction:(BOOL)isTabBarAction
                         animated:(BOOL)animated
                 navigationAction:(NSUInteger)navigationAction
                skipMainFeedFetch:(BOOL)skipMainFeedFetch
                  animateIndicator:(BOOL)animateIndicator {
    MGFilterTabBarSurfacesIvar(self);
    MGSavedTabSelection selection = MGBeginSavedTabSelection(surface);
    %orig;
    MGFinishSavedTabSelection(self, selection);
}

- (void)viewDidLayoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"Navigation.viewDidLayoutSubviews");
    if (MGStabilityGuardIsSafeStartupMode()) {
        return;
    }
    if (MGShouldHideTabBarForSingleTab()) {
        self.tabBar.hidden = YES;
        MGHideNativeTabBarForSingleTab(self);
    }
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (MGStabilityGuardIsSafeStartupMode())
        return;

    static BOOL appliedLaunchTab = NO;
    if (appliedLaunchTab)
        return;
    appliedLaunchTab = YES;

    NSString *launchPref = [MGUtils getStringPref:@"interface_launch_tab"];
    NSString *selectorName = MGSelectorForLaunchTabPreference(launchPref);

    NSArray *rawSurfaces = [MGUtils getIvarForObj:self name:"_tabBarSurfaces"];
    NSArray *enabledSurfaces = filterSurfacesArray(rawSurfaces);

    BOOL feedHidden = [MGUtils getBoolPref:@"interface_hide_feed_tab"];

    BOOL usesCustomOrder = [MGEffectiveTabLayout()
        isEqualToString:MGTabLayoutCustom];

    if ([launchPref isEqualToString:@"default"]) {
        BOOL feedIsEnabled = NO;
        for (IGMainAppSurfaceIntent *s in enabledSurfaces) {
            if ([[s tabStringFromSurfaceIntent] isEqualToString:@"FEED"]) {
                feedIsEnabled = YES;
                break;
            }
        }
        if (usesCustomOrder && enabledSurfaces.count > 0) {
            // Instagram always opens on Feed regardless of where Feed sits in the
            // bar, which leaves a custom layout showing the feed under a first tab
            // that is drawn selected. "Default" in a custom layout means the first
            // tab the user arranged.
            selectorName = MGSelectorForSurfaceIntent(enabledSurfaces.firstObject);
        } else if ((!feedIsEnabled || feedHidden) && enabledSurfaces.count > 0) {
            selectorName = MGSelectorForSurfaceIntent(enabledSurfaces.firstObject);
        } else if (feedHidden) {
            // Fallback preference check if surface array is unavailable
            if (![MGUtils getBoolPref:@"interface_hide_msgs_tab"]) {
                selectorName = @"_directInboxButtonPressed";
            } else if (![MGUtils getBoolPref:@"interface_hide_reels_tab"]) {
                selectorName = @"_discoverVideoButtonPressed";
            } else if (![MGUtils getBoolPref:@"interface_hide_explore_tab"]) {
                selectorName = @"_exploreButtonPressed";
            } else if (![MGUtils getBoolPref:@"interface_hide_profile_tab"]) {
                selectorName = @"_profileButtonPressed";
            }
        }
    } else if (selectorName.length > 0) {
        BOOL chosenIsEnabled = NO;
        for (IGMainAppSurfaceIntent *s in enabledSurfaces) {
            NSString *sel = MGSelectorForSurfaceIntent(s);
            if ([sel isEqualToString:selectorName]) {
                chosenIsEnabled = YES;
                break;
            }
        }
        if (!chosenIsEnabled && enabledSurfaces.count > 0) {
            selectorName = MGSelectorForSurfaceIntent(enabledSurfaces.firstObject);
        }
    }

    SEL selector = selectorName.length > 0 ? NSSelectorFromString(selectorName) : nil;
    if (selector && [self respondsToSelector:selector]) {
        sMGApplyingLaunchTab = YES;
        ((void (*)(id, SEL))objc_msgSend)(self, selector);
        sMGApplyingLaunchTab = NO;
        MGFilterTabBarSurfacesIvar(self);
        MGSyncTabBarSelectionIndex(self);
    }

    if (!MGStabilityGuardIsSafeStartupMode()) {
        if ([self respondsToSelector:@selector(_updateTabBarVisibilityForController:)] && self.selectedViewController) {
            [self _updateTabBarVisibilityForController:self.selectedViewController];
        }
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGConfigureSavedTabButton(self);
    if (MGStabilityGuardIsSafeStartupMode()) {
        return;
    }
    if (MGShouldHideTabBarForSingleTab()) {
        if ([self respondsToSelector:@selector(_updateTabBarVisibilityForController:)] && self.selectedViewController) {
            [self _updateTabBarVisibilityForController:self.selectedViewController];
        }
    }
}

- (void)_layoutTabBar {
    // Prevents the wrong icon from being shown as selected because of mismatched surface array indexes
    NSArray *_tabBarSurfaces = [MGUtils getIvarForObj:self name:"_tabBarSurfaces"];

    [MGUtils setIvarForObj:self name:"_tabBarSurfaces" value:filterSurfacesArray(_tabBarSurfaces)];

    %orig;
    MGConfigureSavedTabButton(self);
    MGApplyCustomTabButtonOrder(self);
}

- (id)_buttonForTabBarSurface:(id)surface {
    // Prevents the button from being added to the tab bar
    id button = %orig(surface);

    if (!isSurfaceShown(surface)) {
        return nil;
    }

    return button;
}

- (BOOL)_shouldTabBarBeHiddenForController:(id)controller {
    if (MGStabilityGuardIsSafeStartupMode()) {
        return %orig;
    }
    if (MGShouldHideTabBarForSingleTab()) {
        return YES;
    }
    return %orig;
}
%end

// Demangled name: IGNavConfiguration.IGNavConfiguration
%hook _TtC18IGNavConfiguration18IGNavConfiguration
- (NSInteger)tabOrdering {
    if (MGStabilityGuardIsSafeStartupMode())
        return %orig;
    NSString *layout = MGEffectiveTabLayout();
    if ([layout isEqualToString:MGTabLayoutClassic])
        return 0;
    // Both Default and Custom use Instagram's standard five-carrier topology.
    // Custom only changes the shared transformed ordering of those carriers.
    return 1;
}
- (void)setTabOrdering:(NSInteger)arg1 {
    if (MGStabilityGuardIsSafeStartupMode()) {
        %orig;
    }
}

- (BOOL)isTabSwipingEnabled {
    if (MGStabilityGuardIsSafeStartupMode())
        return %orig;

    if ([[MGUtils getStringPref:@"interface_swipe_tabs"] isEqualToString:@"enabled"])
        return YES;
    else if ([[MGUtils getStringPref:@"interface_swipe_tabs"] isEqualToString:@"disabled"])
        return NO;

    return %orig;
}
- (void)setIsTabSwipingEnabled:(BOOL)arg1 {
    if (MGStabilityGuardIsSafeStartupMode() ||
        [[MGUtils getStringPref:@"interface_swipe_tabs"] isEqualToString:@"default"]) {
        %orig;
    }
}
%end

%hook IGHomeFeedHeaderView
- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"Navigation.didMoveToWindow");

    if (MGStabilityGuardIsSafeStartupMode())
        return;

    if (MGMessagesTabHidden()) {
        // IG 436+ is a Swift class: the DM button is the `directButton` @property
        // (KVC-safe). `rightButton` is a bare Swift ivar on 436 (KVC throws) but the
        // KVC key on older ObjC builds — resolve via selector first, guard the rest.
        UIView *msgsButton = nil;
        for (NSString *key in @[ @"directButton", @"rightButton" ]) {
            SEL getter = NSSelectorFromString(key);
            if (![self respondsToSelector:getter])
                continue;
            id candidate = ((id (*)(id, SEL))objc_msgSend)(self, getter);
            if ([candidate isKindOfClass:[UIView class]]) {
                msgsButton = candidate;
                break;
            }
        }
        if (msgsButton) {
            MGLog(@"General", @"[MartyGram] Hiding messages tab (on feed)");

            [msgsButton removeFromSuperview];
        }
    }
}
%end

%hook IGMainAppScrollingContainerViewController
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (MGStabilityGuardIsSafeStartupMode())
        return %orig;
    if (![gesture isKindOfClass:[UIPanGestureRecognizer class]])
        return %orig;

    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gesture;
    CGPoint velocity = [pan velocityInView:pan.view];
    CGPoint translation = [pan translationInView:pan.view];
    UIViewController *activeVC = [MGUtils getIvarForObj:self name:"_activeViewController"];

    // Dragging right reveals the camera that sits to the left of the tabs.
    if ([MGUtils getBoolPref:@"interface_hide_feed_tab"] && (velocity.x > 0 || translation.x > 0)) {
        UIViewController *creationVC = [MGUtils getIvarForObj:self name:"_creationViewController"];
        if (activeVC && creationVC && activeVC != creationVC)
            return NO;
    }

    // Dragging left reveals the inbox that sits to the right of them. Without
    // this, hiding the Messages tab would only remove the way in that you can
    // see while the swipe kept working.
    if (MGMessagesTabHidden() && (velocity.x < 0 || translation.x < 0)) {
        UIViewController *inboxVC = [MGUtils getIvarForObj:self name:"_directInboxNavController"];
        if (activeVC && inboxVC && activeVC != inboxVC)
            return NO;
    }
    return %orig;
}
%end

%end

extern "C" void MGInstallNavigationHooksIfNeeded(void) {
    MGMigrateTabConfigurationIfNeeded();

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGNavigationHooks,
                       IGHomeFeedHeaderView = MGResolveIGClass(@"IGHomeFeedHeader.IGHomeFeedHeaderView", @"IGHomeFeedHeaderView"));
        MGInstallNativeTabBarCoordinatorHooks();
        if (MGSavedTabPreferenceMayEnable()) {
            %init(MGSavedTabButtonHooks);
            [[NSNotificationCenter defaultCenter] addObserverForName:MGAccountDidChangeNotification
                                                              object:nil
                                                               queue:NSOperationQueue.mainQueue
                                                          usingBlock:^(__unused NSNotification *notification) {
                MGScheduleSavedTabButtonReconciliation();
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                MGScheduleSavedTabButtonReconciliation();
            });
        }
    });
}
