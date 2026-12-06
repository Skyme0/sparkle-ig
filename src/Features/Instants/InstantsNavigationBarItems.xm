#import "../../App/MGPerfMeter.h"
#import "../../Shared/UI/MGChromeGlassMirror.h"
#import "../../Utils.h"
#import "InstantsHeaderItems.h"
#import "InstantsManualSeen.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

// * Instants navigation bar header
// On accounts with ig_ios_instants_native_header, Instagram builds the Instants
// header as a system navigation bar: a QuickSnap navigation bar controller fills
// the screen's navigation item with bar button items whose custom views are its
// private "chrome host" views (dismiss on the leading side; archive and the
// camera/viewer switcher on the trailing side). There is no header view to add
// subviews to, so MartyGram's buttons become bar button items of their own, placed
// on the leading side of Instagram's trailing items whenever Instagram sets them.
// The controller resets its items as the screen changes state, so the items are
// re-added on every set rather than once. Which of them shows follows the same
// rules as the header view variant, through the item's hidden flag.

static const char *const kMGInstantsChromeHostPrefix = "_TtC46IGQuickSnapNavigationV3NavigationBarController";
static const char *const kMGInstantsChromeButtonHostClass =
    "_TtC46IGQuickSnapNavigationV3NavigationBarControllerP33_BABC63A6A10B0E28950318F5C2BE680639IGQuickSnapNavigationV3ChromeButtonHost";
static const char *const kMGInstantsChromeSwitcherHostClass =
    "_TtC46IGQuickSnapNavigationV3NavigationBarControllerP33_BABC63A6A10B0E28950318F5C2BE680641IGQuickSnapNavigationV3ChromeSwitcherHost";

static const void *kMGInstantsBarItemsKey = &kMGInstantsBarItemsKey;

typedef NS_ENUM(NSUInteger, MGInstantsBarItemSlot) {
    MGInstantsBarItemSlotAction = 0,
    MGInstantsBarItemSlotMarkSeen,
    MGInstantsBarItemSlotGallery,
    MGInstantsBarItemSlotCount,
};

/// Navigation items that currently carry MartyGram items. Weak, so a closed Instants
/// screen drops out on its own.
static NSHashTable<UINavigationItem *> *sTrackedNavigationItems = nil;
/// Set while MartyGram calls back into a setter, so its own write is not augmented again.
static BOOL sApplyingItems = NO;
static BOOL sUpdateScheduled = NO;

// MARK: - Host detection

/// The chrome host views are private Swift classes of Instagram's QuickSnap navigation
/// bar controller module; matching the module prefix survives a renamed host subclass.
static BOOL MGInstantsIsChromeHost(UIView *view) {
    if (!view)
        return NO;
    return strncmp(class_getName(view.class), kMGInstantsChromeHostPrefix, strlen(kMGInstantsChromeHostPrefix)) == 0;
}

static BOOL MGInstantsItemIsChromeHost(UIBarButtonItem *item) {
    return [item isKindOfClass:UIBarButtonItem.class] && MGInstantsIsChromeHost(item.customView);
}

static NSArray<UIBarButtonItem *> *MGInstantsMartyGramItems(UINavigationItem *navigationItem) {
    return objc_getAssociatedObject(navigationItem, kMGInstantsBarItemsKey);
}

static BOOL MGInstantsIsMartyGramItem(UINavigationItem *navigationItem, UIBarButtonItem *item) {
    // Checked for nil first: a message to a nil array returns 0, not NSNotFound.
    NSArray<UIBarButtonItem *> *ours = MGInstantsMartyGramItems(navigationItem);
    return item && ours && [ours indexOfObjectIdenticalTo:item] != NSNotFound;
}

// MARK: - Items

static UIView *MGInstantsSizedBarView(UIView *view) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *width = [view.widthAnchor constraintEqualToConstant:44.0];
    NSLayoutConstraint *height = [view.heightAnchor constraintEqualToConstant:44.0];
    width.priority = UILayoutPriorityRequired - 1;
    height.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[ width, height ]];
    return view;
}

static NSArray<UIBarButtonItem *> *MGInstantsEnsureMartyGramItems(UINavigationItem *navigationItem) {
    NSArray<UIBarButtonItem *> *items = MGInstantsMartyGramItems(navigationItem);
    if (items.count == MGInstantsBarItemSlotCount)
        return items;

    UIView *views[MGInstantsBarItemSlotCount] = {
        MGInstantsSizedBarView(MGInstantsNewActionButton()),
        MGInstantsSizedBarView(MGInstantsNewMarkSeenButton()),
        MGInstantsSizedBarView(MGInstantsNewGalleryButtonHost()),
    };
    NSMutableArray<UIBarButtonItem *> *built = [NSMutableArray arrayWithCapacity:MGInstantsBarItemSlotCount];
    for (NSUInteger slot = 0; slot < MGInstantsBarItemSlotCount; slot++) {
        UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:views[slot]];
        // Shown by the first update once the screen's state is known.
        if (@available(iOS 16.0, *))
            item.hidden = YES;
        else
            views[slot].hidden = YES;
        [built addObject:item];
    }
    built[MGInstantsBarItemSlotMarkSeen].accessibilityLabel = views[MGInstantsBarItemSlotMarkSeen].accessibilityLabel;
    objc_setAssociatedObject(navigationItem, kMGInstantsBarItemsKey, built, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return built;
}

/// Instagram's trailing items each sit in their own glass capsule or share one; ours
/// follow whichever choice it made for the item they sit next to.
static void MGInstantsMatchSharedBackground(NSArray<UIBarButtonItem *> *ours, UIBarButtonItem *neighbour) {
    SEL getter = NSSelectorFromString(@"hidesSharedBackground");
    SEL setter = NSSelectorFromString(@"setHidesSharedBackground:");
    if (![neighbour respondsToSelector:getter])
        return;
    BOOL hides = ((BOOL (*)(id, SEL))objc_msgSend)(neighbour, getter);
    for (UIBarButtonItem *item in ours) {
        if ([item respondsToSelector:setter])
            ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, hides);
    }
}

// MARK: - Column order

static const void *kMGInstantsInColumnKey = &kMGInstantsInColumnKey;

/// Whether the screen's items stand in a vertical column (a foldable's side bar)
/// rather than a horizontal header, as last measured.
static BOOL MGInstantsItemsInColumn(UINavigationItem *navigationItem) {
    return [objc_getAssociatedObject(navigationItem, kMGInstantsInColumnKey) boolValue];
}

static void MGInstantsCollectHostViews(NSArray<UIBarButtonItem *> *items, NSMutableArray<UIView *> *hosts) {
    for (UIBarButtonItem *item in items) {
        if (MGInstantsItemIsChromeHost(item) && item.customView.window && !item.customView.hidden)
            [hosts addObject:item.customView];
    }
}

/// Measured from Instagram's own items: in a column they share one x and stack,
/// in a header they share one y. Unknown (-1) until two of them are on screen.
static NSInteger MGInstantsMeasureColumn(UINavigationItem *navigationItem) {
    NSMutableArray<UIView *> *hosts = [NSMutableArray array];
    MGInstantsCollectHostViews(navigationItem.leftBarButtonItems, hosts);
    MGInstantsCollectHostViews(navigationItem.rightBarButtonItems, hosts);
    if (@available(iOS 16.0, *)) {
        for (UIBarButtonItemGroup *group in navigationItem.leadingItemGroups)
            MGInstantsCollectHostViews(group.barButtonItems, hosts);
        for (UIBarButtonItemGroup *group in navigationItem.trailingItemGroups)
            MGInstantsCollectHostViews(group.barButtonItems, hosts);
    }
    if (hosts.count < 2)
        return -1;
    UIWindow *window = hosts.firstObject.window;
    CGRect first = [window convertRect:hosts[0].bounds fromView:hosts[0]];
    for (NSUInteger i = 1; i < hosts.count; i++) {
        if (hosts[i].window != window)
            continue;
        CGRect other = [window convertRect:hosts[i].bounds fromView:hosts[i]];
        CGFloat dx = fabs(CGRectGetMidX(other) - CGRectGetMidX(first));
        CGFloat dy = fabs(CGRectGetMidY(other) - CGRectGetMidY(first));
        if (dx < 4.0 && dy > 20.0)
            return 1;
        if (dy < 4.0 && dx > 20.0)
            return 0;
    }
    return -1;
}

/// `rightBarButtonItems` runs from the trailing edge inwards, so MartyGram's items go after
/// the last Instagram host: action next to it, then mark seen. The gallery item shares
/// the action item's slot (they never show together), so it goes last.
/// In a column UIKit stacks the items leading to trailing from the top, so there they
/// go before Instagram's instead: under its buttons, the action item above mark seen.
static NSArray<UIBarButtonItem *> *MGInstantsAugmentedRightItems(UINavigationItem *navigationItem,
                                                                  NSArray<UIBarButtonItem *> *items) {
    NSMutableArray<UIBarButtonItem *> *stripped = [NSMutableArray arrayWithCapacity:items.count + 3];
    NSInteger lastHost = -1;
    for (UIBarButtonItem *item in items) {
        if (MGInstantsIsMartyGramItem(navigationItem, item))
            continue;
        if (MGInstantsItemIsChromeHost(item))
            lastHost = (NSInteger)stripped.count;
        [stripped addObject:item];
    }
    if (lastHost < 0)
        return nil;
    NSArray<UIBarButtonItem *> *ours = MGInstantsEnsureMartyGramItems(navigationItem);
    MGInstantsMatchSharedBackground(ours, stripped[lastHost]);
    if (MGInstantsItemsInColumn(navigationItem)) {
        NSInteger firstHost = 0;
        while (firstHost < (NSInteger)stripped.count && !MGInstantsItemIsChromeHost(stripped[firstHost]))
            firstHost++;
        NSArray<UIBarButtonItem *> *columnOrder = @[
            ours[MGInstantsBarItemSlotMarkSeen], ours[MGInstantsBarItemSlotAction], ours[MGInstantsBarItemSlotGallery]
        ];
        [stripped insertObjects:columnOrder atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(firstHost, columnOrder.count)]];
        return stripped;
    }
    [stripped insertObjects:ours atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(lastHost + 1, ours.count)]];
    return stripped;
}

/// `trailingItemGroups` run from the leading edge, so MartyGram's group goes just before
/// the first group holding an Instagram host, with its items in leading-to-trailing order.
API_AVAILABLE(ios(16.0))
static NSArray<UIBarButtonItemGroup *> *MGInstantsAugmentedTrailingGroups(UINavigationItem *navigationItem,
                                                                          NSArray<UIBarButtonItemGroup *> *groups) {
    NSMutableArray<UIBarButtonItemGroup *> *stripped = [NSMutableArray arrayWithCapacity:groups.count + 1];
    NSInteger firstHost = -1;
    NSInteger lastHost = -1;
    UIBarButtonItem *neighbour = nil;
    for (UIBarButtonItemGroup *group in groups) {
        BOOL isOurs = NO;
        for (UIBarButtonItem *item in group.barButtonItems) {
            if (MGInstantsIsMartyGramItem(navigationItem, item)) {
                isOurs = YES;
                break;
            }
        }
        if (isOurs)
            continue;
        for (UIBarButtonItem *item in group.barButtonItems) {
            if (MGInstantsItemIsChromeHost(item)) {
                if (firstHost < 0) {
                    firstHost = (NSInteger)stripped.count;
                    neighbour = item;
                }
                lastHost = (NSInteger)stripped.count;
                break;
            }
        }
        [stripped addObject:group];
    }
    if (firstHost < 0)
        return nil;
    NSArray<UIBarButtonItem *> *ours = MGInstantsEnsureMartyGramItems(navigationItem);
    MGInstantsMatchSharedBackground(ours, neighbour);
    if (MGInstantsItemsInColumn(navigationItem)) {
        // Under Instagram's buttons in a column (see MGInstantsAugmentedRightItems).
        NSArray<UIBarButtonItem *> *columnOrder = @[
            ours[MGInstantsBarItemSlotGallery], ours[MGInstantsBarItemSlotAction], ours[MGInstantsBarItemSlotMarkSeen]
        ];
        [stripped insertObject:[UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:columnOrder]
                       atIndex:(NSUInteger)lastHost + 1];
        return stripped;
    }
    NSArray<UIBarButtonItem *> *leadingToTrailing = [[ours reverseObjectEnumerator] allObjects];
    [stripped insertObject:[UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:leadingToTrailing]
                   atIndex:(NSUInteger)firstHost];
    return stripped;
}

// MARK: - Glass

static const void *kMGInstantsBarGlassKey = &kMGInstantsBarGlassKey;

/// The glass behind one of Instagram's own header buttons. Its media icon buttons draw
/// their own glass circle rather than relying on the bar's shared background, and only
/// in some configurations (none at all in others), so the live view is the reference.
static UIVisualEffectView *MGInstantsFindHostGlass(UIView *view, NSUInteger depth) {
    static Class glassClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        glassClass = NSClassFromString(@"IGDSMediaButtonGlassBackgroundView");
    });
    if (!glassClass || depth > 4)
        return nil;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:glassClass])
            return (UIVisualEffectView *)subview;
        UIVisualEffectView *found = MGInstantsFindHostGlass(subview, depth + 1);
        if (found)
            return found;
    }
    return nil;
}

/// Gives each MartyGram item the same glass circle Instagram's items have, or none when
/// theirs have none. Placement and the menu-shaping radius come from the shared chrome
/// glass helper (as for the feed and profile header buttons), so a menu opens from the
/// whole circle; the effect instance is Instagram's own, so the look follows theirs.
static void MGInstantsSyncItemGlass(NSArray<UIBarButtonItem *> *items, UIView *host) {
    UIVisualEffectView *reference = MGInstantsFindHostGlass(host, 0);
    UIVisualEffect *effect = (reference && !reference.hidden && reference.alpha > 0.01) ? reference.effect : nil;
    for (UIBarButtonItem *item in items) {
        UIButton *button = MGInstantsGalleryButtonInHost(item.customView);
        if (!button && [item.customView isKindOfClass:UIButton.class])
            button = (UIButton *)item.customView;
        if (!button)
            continue;
        UIVisualEffectView *glass = objc_getAssociatedObject(button, kMGInstantsBarGlassKey);
        if (!effect) {
            if (glass) {
                [glass removeFromSuperview];
                objc_setAssociatedObject(button, kMGInstantsBarGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            continue;
        }
        if (!glass) {
            glass = (UIVisualEffectView *)MGChromeGlassMirrorMakeBubble(@"martygram-instants-bar-glass");
            if (!glass)
                continue;
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            objc_setAssociatedObject(button, kMGInstantsBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        MGChromeGlassMirrorAttach(glass, button);
        // Setting the effect rebuilds the backdrop, so only on a real change.
        if (glass.effect != effect)
            glass.effect = effect;
    }
}

// MARK: - Visibility

static void MGInstantsSetItemShown(UIBarButtonItem *item, BOOL shown) {
    if (@available(iOS 16.0, *)) {
        if (item.hidden == shown)
            item.hidden = !shown;
    } else if (item.customView.hidden == shown) {
        item.customView.hidden = !shown;
    }
}

/// Any of Instagram's host views in this navigation item, for its window.
static UIView *MGInstantsHostViewForNavigationItem(UINavigationItem *navigationItem) {
    for (UIBarButtonItem *item in navigationItem.rightBarButtonItems) {
        if (MGInstantsItemIsChromeHost(item) && item.customView.window)
            return item.customView;
    }
    if (@available(iOS 16.0, *)) {
        for (UIBarButtonItemGroup *group in navigationItem.trailingItemGroups) {
            for (UIBarButtonItem *item in group.barButtonItems) {
                if (MGInstantsItemIsChromeHost(item) && item.customView.window)
                    return item.customView;
            }
        }
    }
    return nil;
}

/// Re-places MartyGram's items when the screen moves between a header and a column
/// (folding or unfolding with Instants open), since the two take opposite orders.
static void MGInstantsSyncColumnOrder(UINavigationItem *navigationItem) {
    NSInteger measured = MGInstantsMeasureColumn(navigationItem);
    if (measured < 0 || (BOOL)measured == MGInstantsItemsInColumn(navigationItem) || sApplyingItems)
        return;
    objc_setAssociatedObject(navigationItem, kMGInstantsInColumnKey, @(measured == 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL wasApplying = sApplyingItems;
    sApplyingItems = YES;
    NSArray *augmented = MGInstantsAugmentedRightItems(navigationItem, navigationItem.rightBarButtonItems);
    if (augmented) {
        [navigationItem setRightBarButtonItems:augmented animated:NO];
    } else if (@available(iOS 16.0, *)) {
        NSArray *groups = MGInstantsAugmentedTrailingGroups(navigationItem, navigationItem.trailingItemGroups);
        if (groups)
            navigationItem.trailingItemGroups = groups;
    }
    sApplyingItems = wasApplying;
    MGLog(@"Instants", @"Navigation bar header: items now in %@ order", measured == 1 ? @"column" : @"header");
}

static void MGInstantsUpdateNavigationItem(UINavigationItem *navigationItem) {
    NSArray<UIBarButtonItem *> *items = MGInstantsMartyGramItems(navigationItem);
    if (items.count != MGInstantsBarItemSlotCount)
        return;
    MGInstantsSyncColumnOrder(navigationItem);
    UIView *host = MGInstantsHostViewForNavigationItem(navigationItem);
    UIWindow *window = host.window;
    if (host)
        MGInstantsSyncItemGlass(items, host);

    BOOL consuming = window && MGInstantsWindowIsConsuming(window);
    BOOL showAction = consuming && [MGUtils getBoolPref:@"instants_action_btn"];
    if (consuming)
        MGInstantsManualSeenRegisterEyeButtonHost(host);
    BOOL showMarkSeen = consuming && MGInstantsManualSeenShouldShowEyeButton();
    BOOL showGallery = window && [MGUtils getBoolPref:@"instants_camera_btn"] &&
                       MGInstantsWindowWantsGalleryButton(window);

    UIBarButtonItem *actionItem = items[MGInstantsBarItemSlotAction];
    UIButton *actionButton = (UIButton *)actionItem.customView;
    if (showAction) {
        MGInstantsConfigureActionButtonIfNeeded(actionButton, host);
    } else if (!consuming && actionButton.menu) {
        // The header view variant drops its button when the viewer closes, so each viewing
        // session starts with a fresh menu; do the same here.
        actionButton.menu = nil;
    }
    MGInstantsSetItemShown(actionItem, showAction);
    MGInstantsSetItemShown(items[MGInstantsBarItemSlotMarkSeen], showMarkSeen);

    UIBarButtonItem *galleryItem = items[MGInstantsBarItemSlotGallery];
    if (showGallery)
        MGInstantsRefreshGalleryButtonHost(galleryItem.customView);
    MGInstantsSetItemShown(galleryItem, showGallery);

    NSUInteger state = (window ? 1 : 0) | (consuming ? 2 : 0) | (showAction ? 4 : 0) | (showMarkSeen ? 8 : 0) |
                       (showGallery ? 16 : 0);
    static const void *kMGInstantsBarStateKey = &kMGInstantsBarStateKey;
    NSNumber *previous = objc_getAssociatedObject(navigationItem, kMGInstantsBarStateKey);
    if (!previous || previous.unsignedIntegerValue != state) {
        objc_setAssociatedObject(navigationItem, kMGInstantsBarStateKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        MGLog(@"Instants", @"Navigation bar header: window=%d consuming=%d action=%d markSeen=%d gallery=%d",
               window != nil, consuming, showAction, showMarkSeen, showGallery);
    }
}

static void MGInstantsUpdateAllNavigationItems(void) {
    MG_PERF_SCOPE(@"InstantsNavigationBarItems.update");
    for (UINavigationItem *navigationItem in sTrackedNavigationItems.allObjects)
        MGInstantsUpdateNavigationItem(navigationItem);
}

void MGInstantsNavigationBarItemsSetNeedsUpdate(void) {
    // Cheap no-op for the header view variant: nothing is ever tracked there.
    if (sTrackedNavigationItems.count == 0 || sUpdateScheduled)
        return;
    sUpdateScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sUpdateScheduled = NO;
        MGInstantsUpdateAllNavigationItems();
    });
}

static void MGInstantsTrack(UINavigationItem *navigationItem, BOOL tracked, NSString *via) {
    if (!sTrackedNavigationItems)
        sTrackedNavigationItems = [NSHashTable weakObjectsHashTable];
    BOOL wasTracked = [sTrackedNavigationItems containsObject:navigationItem];
    if (tracked)
        [sTrackedNavigationItems addObject:navigationItem];
    else
        [sTrackedNavigationItems removeObject:navigationItem];
    if (wasTracked != tracked)
        MGLog(@"Instants", @"Navigation bar header: MartyGram items %@ via %@ (%p)", tracked ? @"added" : @"removed", via,
               navigationItem);
}

// MARK: - Hooks

static void (*orig_setRightBarButtonItemsAnimated)(UINavigationItem *, SEL, NSArray *, BOOL) = NULL;
static void (*orig_setRightBarButtonItems)(UINavigationItem *, SEL, NSArray *) = NULL;
static void (*orig_setRightBarButtonItemAnimated)(UINavigationItem *, SEL, UIBarButtonItem *, BOOL) = NULL;
static void (*orig_setRightBarButtonItem)(UINavigationItem *, SEL, UIBarButtonItem *) = NULL;
static void (*orig_setTrailingItemGroups)(UINavigationItem *, SEL, NSArray *) = NULL;

/// Shared by every right/trailing setter. Returns the array to hand to the original, or
/// nil to pass the caller's value through untouched (not an Instants header).
static NSArray *MGInstantsRewriteRightItems(UINavigationItem *self, NSArray *items) {
    if (sApplyingItems || ![items isKindOfClass:NSArray.class])
        return nil;
    NSArray *augmented = MGInstantsAugmentedRightItems(self, items);
    if (!augmented && MGInstantsMartyGramItems(self)) {
        // Instagram moved off its host items (another screen reusing this item): drop ours.
        NSMutableArray *stripped = [NSMutableArray arrayWithCapacity:items.count];
        for (UIBarButtonItem *item in items) {
            if (!MGInstantsIsMartyGramItem(self, item))
                [stripped addObject:item];
        }
        MGInstantsTrack(self, NO, @"rightBarButtonItems");
        return stripped;
    }
    if (augmented)
        MGInstantsTrack(self, YES, @"rightBarButtonItems");
    return augmented;
}

static void MGInstantsAfterSet(UINavigationItem *self) {
    if ([sTrackedNavigationItems containsObject:self])
        MGInstantsUpdateNavigationItem(self);
}

static void replaced_setRightBarButtonItemsAnimated(UINavigationItem *self, SEL _cmd, NSArray *items, BOOL animated) {
    NSArray *rewritten = MGInstantsRewriteRightItems(self, items);
    BOOL wasApplying = sApplyingItems;
    sApplyingItems = YES;
    orig_setRightBarButtonItemsAnimated(self, _cmd, rewritten ?: items, animated);
    sApplyingItems = wasApplying;
    if (!wasApplying)
        MGInstantsAfterSet(self);
}

static void replaced_setRightBarButtonItems(UINavigationItem *self, SEL _cmd, NSArray *items) {
    NSArray *rewritten = MGInstantsRewriteRightItems(self, items);
    BOOL wasApplying = sApplyingItems;
    sApplyingItems = YES;
    orig_setRightBarButtonItems(self, _cmd, rewritten ?: items);
    sApplyingItems = wasApplying;
    if (!wasApplying)
        MGInstantsAfterSet(self);
}

/// A single host item becomes a list so MartyGram's items can join it.
static void replaced_setRightBarButtonItemAnimated(UINavigationItem *self, SEL _cmd, UIBarButtonItem *item, BOOL animated) {
    if (!sApplyingItems && (MGInstantsItemIsChromeHost(item) || MGInstantsMartyGramItems(self))) {
        [self setRightBarButtonItems:(item ? @[ item ] : @[]) animated:animated];
        return;
    }
    orig_setRightBarButtonItemAnimated(self, _cmd, item, animated);
}

static void replaced_setRightBarButtonItem(UINavigationItem *self, SEL _cmd, UIBarButtonItem *item) {
    if (!sApplyingItems && (MGInstantsItemIsChromeHost(item) || MGInstantsMartyGramItems(self))) {
        [self setRightBarButtonItems:(item ? @[ item ] : @[]) animated:NO];
        return;
    }
    orig_setRightBarButtonItem(self, _cmd, item);
}

API_AVAILABLE(ios(16.0))
static void replaced_setTrailingItemGroups(UINavigationItem *self, SEL _cmd, NSArray *groups) {
    NSArray *rewritten = nil;
    if (!sApplyingItems && [groups isKindOfClass:NSArray.class]) {
        rewritten = MGInstantsAugmentedTrailingGroups(self, groups);
        if (rewritten)
            MGInstantsTrack(self, YES, @"trailingItemGroups");
    }
    BOOL wasApplying = sApplyingItems;
    sApplyingItems = YES;
    orig_setTrailingItemGroups(self, _cmd, rewritten ?: groups);
    sApplyingItems = wasApplying;
    if (!wasApplying)
        MGInstantsAfterSet(self);
}

/// The hosts lay out whenever the bar changes state (the switcher swaps between camera
/// and viewer), which is also when MartyGram's items may need to change.
static void (*orig_buttonHostLayoutSubviews)(UIView *, SEL) = NULL;
static void (*orig_switcherHostLayoutSubviews)(UIView *, SEL) = NULL;

static BOOL MGInstantsArrayHoldsCustomView(NSArray<UIBarButtonItem *> *items, UIView *view) {
    for (UIBarButtonItem *item in items) {
        if ([item isKindOfClass:UIBarButtonItem.class] && item.customView == view)
            return YES;
    }
    return NO;
}

/// Where a navigation item keeps the host, if it does: 1 = right items, 2 = trailing groups.
static NSInteger MGInstantsNavigationItemHoldsHost(UINavigationItem *navigationItem, UIView *host) {
    if (MGInstantsArrayHoldsCustomView(navigationItem.rightBarButtonItems, host))
        return 1;
    if (@available(iOS 16.0, *)) {
        for (UIBarButtonItemGroup *group in navigationItem.trailingItemGroups) {
            if (MGInstantsArrayHoldsCustomView(group.barButtonItems, host))
                return 2;
        }
    }
    return 0;
}

/// Instagram can fill the navigation item before MartyGram's setter hooks exist (the
/// Instants screen is built early) or through a path that skips them, so the hosts'
/// layout pass, which runs whenever the bar does, adopts the item directly: it finds the
/// navigation item holding this host and re-sets its items through the hooked setter when
/// MartyGram's are missing. Instagram replacing its items later is caught the same way.
static void MGInstantsAdoptNavigationItemForHost(UIView *host) {
    if (!host.window || sApplyingItems)
        return;
    UINavigationBar *bar = nil;
    for (UIView *view = host.superview; view; view = view.superview) {
        if ([view isKindOfClass:UINavigationBar.class]) {
            bar = (UINavigationBar *)view;
            break;
        }
    }
    if (!bar)
        return;

    NSMutableArray<UINavigationItem *> *candidates = [NSMutableArray array];
    if (bar.topItem)
        [candidates addObject:bar.topItem];
    for (UINavigationItem *item in bar.items.reverseObjectEnumerator) {
        if (item != bar.topItem)
            [candidates addObject:item];
    }
    for (UINavigationItem *navigationItem in candidates) {
        NSInteger where = MGInstantsNavigationItemHoldsHost(navigationItem, host);
        if (!where)
            continue;
        UIBarButtonItem *actionItem = MGInstantsMartyGramItems(navigationItem).firstObject;
        BOOL present = actionItem && (where == 1 ? MGInstantsArrayHoldsCustomView(navigationItem.rightBarButtonItems,
                                                                                  actionItem.customView)
                                                 : MGInstantsNavigationItemHoldsHost(navigationItem, actionItem.customView) == 2);
        if (present)
            return;
        // Applied directly rather than through the hooked setter: the screen's navigation
        // item can be a subclass that overrides the setters, which a UINavigationItem hook
        // never sees.
        BOOL wasApplying = sApplyingItems;
        sApplyingItems = YES;
        BOOL applied = NO;
        if (where == 1) {
            NSArray *augmented = MGInstantsAugmentedRightItems(navigationItem, navigationItem.rightBarButtonItems);
            if (augmented) {
                [navigationItem setRightBarButtonItems:augmented animated:NO];
                applied = YES;
            }
        } else if (@available(iOS 16.0, *)) {
            NSArray *augmented = MGInstantsAugmentedTrailingGroups(navigationItem, navigationItem.trailingItemGroups);
            if (augmented) {
                navigationItem.trailingItemGroups = augmented;
                applied = YES;
            }
        }
        sApplyingItems = wasApplying;
        MGLog(@"Instants", @"Navigation bar header: adopting %s items from %s layout (%@, applied=%d, now %lu right items)",
               class_getName(navigationItem.class), class_getName(host.class),
               where == 1 ? @"rightBarButtonItems" : @"trailingItemGroups", applied,
               (unsigned long)navigationItem.rightBarButtonItems.count);
        if (applied) {
            MGInstantsTrack(navigationItem, YES, @"layout adoption");
            MGInstantsUpdateNavigationItem(navigationItem);
        }
        return;
    }
}

static void replaced_buttonHostLayoutSubviews(UIView *self, SEL _cmd) {
    orig_buttonHostLayoutSubviews(self, _cmd);
    MGInstantsAdoptNavigationItemForHost(self);
    MGInstantsNavigationBarItemsSetNeedsUpdate();
}

static void replaced_switcherHostLayoutSubviews(UIView *self, SEL _cmd) {
    orig_switcherHostLayoutSubviews(self, _cmd);
    MGInstantsAdoptNavigationItemForHost(self);
    MGInstantsNavigationBarItemsSetNeedsUpdate();
}

static void MGInstantsHookIfPresent(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls || !class_getInstanceMethod(cls, selector)) {
        MGLog(@"Instants", @"[MartyGram] Navigation bar hook target missing %s %@", cls ? class_getName(cls) : "(nil)",
               NSStringFromSelector(selector));
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

extern "C" void MGInstallInstantsNavigationBarItemsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // No navigation bar header in this build (IG 410 and older): nothing to support.
        Class buttonHost = objc_getClass(kMGInstantsChromeButtonHostClass);
        Class switcherHost = objc_getClass(kMGInstantsChromeSwitcherHostClass);
        if (!buttonHost && !switcherHost && !objc_getClass("_TtC46IGQuickSnapNavigationV3NavigationBarController46IGQuickSnapNavigationV3NavigationBarController"))
            return;

        Class navigationItem = UINavigationItem.class;
        MGInstantsHookIfPresent(navigationItem, @selector(setRightBarButtonItems:animated:),
                                 (IMP)replaced_setRightBarButtonItemsAnimated, (IMP *)&orig_setRightBarButtonItemsAnimated);
        MGInstantsHookIfPresent(navigationItem, @selector(setRightBarButtonItems:),
                                 (IMP)replaced_setRightBarButtonItems, (IMP *)&orig_setRightBarButtonItems);
        MGInstantsHookIfPresent(navigationItem, @selector(setRightBarButtonItem:animated:),
                                 (IMP)replaced_setRightBarButtonItemAnimated, (IMP *)&orig_setRightBarButtonItemAnimated);
        MGInstantsHookIfPresent(navigationItem, @selector(setRightBarButtonItem:),
                                 (IMP)replaced_setRightBarButtonItem, (IMP *)&orig_setRightBarButtonItem);
        if (@available(iOS 16.0, *)) {
            MGInstantsHookIfPresent(navigationItem, @selector(setTrailingItemGroups:),
                                     (IMP)replaced_setTrailingItemGroups, (IMP *)&orig_setTrailingItemGroups);
        }
        MGInstantsHookIfPresent(buttonHost, @selector(layoutSubviews), (IMP)replaced_buttonHostLayoutSubviews,
                                 (IMP *)&orig_buttonHostLayoutSubviews);
        MGInstantsHookIfPresent(switcherHost, @selector(layoutSubviews), (IMP)replaced_switcherHostLayoutSubviews,
                                 (IMP *)&orig_switcherHostLayoutSubviews);
        MGLog(@"Instants", @"Navigation bar header hooks installed (button host %d, switcher host %d)",
               buttonHost != Nil, switcherHost != Nil);
    });
}
