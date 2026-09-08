#import "MGMediaChrome.h"
#import "../../AssetUtils.h"
#import "../../Utils.h"
#import <objc/message.h>

CGFloat const MGMediaChromeTopBarContentHeight = 44.0;

static CGFloat const kMGMediaChromeTopIconPointSize = 24.0;
static CGFloat const kMGMediaChromeBottomIconPointSize = 24.0;

// iOS 18 and lower: solid, opaque background used for MartyGram's list/settings
// chrome (navigation bar + bottom toolbar). Matches the settings view's own
// background (the plain view background, not the cell colour) so the bars read
// as a seamless extension of the content instead of the default scroll-driven
// translucent material. The custom full-screen media preview opts out of this
// and keeps its transparent/material behaviour via
// MGMediaChromeSetBarsMaterialActive. No-op on iOS 26+, where Liquid Glass
// manages the bar background itself.
static UIColor *MGMediaChromeSolidBarColor(void) {
    return [MGUtils MGColor_InstagramGroupedBackground];
}

void MGApplyMediaChromeNavigationBar(UINavigationBar *bar) {
    if (!bar) {
        return;
    }

    // Neutral, non-blue bar tint on every OS version (including iOS 26, where the
    // back chevron and any system-tinted items would otherwise use the accent).
    bar.tintColor = [MGUtils MGColor_InstagramPrimaryText];

    // MartyGram's custom back chevron (the same glyph used to back out of a Gallery
    // folder), applied to every navigation state so the system blue chevron with
    // the previous screen's title never shows.
    UIImage *chevron = [MGAssetUtils instagramIconNamed:@"chevron_left"
                                               pointSize:24.0
                                           renderingMode:UIImageRenderingModeAlwaysTemplate];

    if (@available(iOS 26.0, *)) {
        // iOS 26 Liquid Glass manages the bar background (and adapts on scroll) on
        // its own — don't reconfigure it, just swap the chevron on copies of the
        // existing appearances so the glass look is preserved.
        UINavigationBarAppearance *standard = [bar.standardAppearance copy] ?: [[UINavigationBarAppearance alloc] init];
        UINavigationBarAppearance *scrollEdge = [(bar.scrollEdgeAppearance ?: bar.standardAppearance) copy] ?: standard;
        UINavigationBarAppearance *compact = [(bar.compactAppearance ?: bar.standardAppearance) copy] ?: standard;
        if (chevron) {
            [standard setBackIndicatorImage:chevron transitionMaskImage:chevron];
            [scrollEdge setBackIndicatorImage:chevron transitionMaskImage:chevron];
            [compact setBackIndicatorImage:chevron transitionMaskImage:chevron];
        }
        bar.standardAppearance = standard;
        bar.scrollEdgeAppearance = scrollEdge;
        bar.compactAppearance = compact;
        return;
    }

    // iOS 18 and lower: a solid background matching the settings/list view
    // background in every state (standard/compact and at the scroll edge)
    // instead of the default scroll-driven translucent material, so the bar
    // reads as a seamless extension of the content. A neutral non-blue tint and
    // the custom chevron are applied in every state. (The full-screen media
    // preview uses its own plain navigation controller and drives its bars
    // through MGMediaChromeSetBarsMaterialActive, so it is unaffected here.)
    UINavigationBarAppearance *solid = [[UINavigationBarAppearance alloc] init];
    [solid configureWithOpaqueBackground];
    solid.backgroundColor = MGMediaChromeSolidBarColor();
    // Matching hairline separator, shown only once content scrolls behind the
    // bar (standard/compact); hidden at the scroll edge so the bar stays
    // seamless with the content when nothing is behind it.
    solid.shadowColor = [MGUtils MGColor_InstagramSeparator];
    if (chevron) {
        [solid setBackIndicatorImage:chevron transitionMaskImage:chevron];
    }

    UINavigationBarAppearance *solidScrollEdge = [solid copy];
    solidScrollEdge.shadowColor = UIColor.clearColor;

    bar.standardAppearance = solid;
    bar.compactAppearance = solid;
    bar.scrollEdgeAppearance = solidScrollEdge;
}

// Match iOS 26's title-less back button on iOS 18 and lower (it already does this
// natively on iOS 26). The back button shown on a pushed controller is derived
// from the previous controller's navigation item, so applying it to every
// controller in the stack covers every transition, including back to the root.
static void MGApplyMediaChromeBackButtonDisplayMode(UIViewController *viewController) {
    if (@available(iOS 26.0, *))
        return;
    viewController.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
}

@implementation MGChromeNavigationController

- (void)viewDidLoad {
    [super viewDidLoad];
    MGApplyMediaChromeNavigationBar(self.navigationBar);
    for (UIViewController *viewController in self.viewControllers) {
        MGApplyMediaChromeBackButtonDisplayMode(viewController);
    }
}

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated {
    MGApplyMediaChromeBackButtonDisplayMode(viewController);
    [super pushViewController:viewController animated:animated];
}

- (void)setViewControllers:(NSArray<UIViewController *> *)viewControllers animated:(BOOL)animated {
    for (UIViewController *viewController in viewControllers) {
        MGApplyMediaChromeBackButtonDisplayMode(viewController);
    }
    [super setViewControllers:viewControllers animated:animated];
}

@end

UIImage *MGMediaChromeTopIcon(NSString *resourceName) {
    return [MGAssetUtils instagramIconNamed:(resourceName.length > 0 ? resourceName : @"more")
                                   pointSize:kMGMediaChromeTopIconPointSize];
}

UIImage *MGMediaChromeBottomIcon(NSString *resourceName) {
    return [MGAssetUtils instagramIconNamed:(resourceName.length > 0 ? resourceName : @"more")
                                   pointSize:kMGMediaChromeBottomIconPointSize];
}

static UIImage *MGMediaChromeNormalizedTopIcon(NSString *resourceName) {
    UIImage *source = MGMediaChromeTopIcon(resourceName);
    if (!source) {
        return nil;
    }

    CGSize canvasSize = CGSizeMake(kMGMediaChromeTopIconPointSize, kMGMediaChromeTopIconPointSize);
    CGSize sourceSize = source.size;
    if (sourceSize.width <= 0.0 || sourceSize.height <= 0.0) {
        return [source imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }

    CGFloat scale = MIN(canvasSize.width / sourceSize.width, canvasSize.height / sourceSize.height);
    CGSize drawSize = CGSizeMake(sourceSize.width * scale, sourceSize.height * scale);
    CGRect drawRect = CGRectMake((canvasSize.width - drawSize.width) / 2.0,
                                 (canvasSize.height - drawSize.height) / 2.0,
                                 drawSize.width,
                                 drawSize.height);

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvasSize];
    UIImage *normalized = [renderer imageWithActions:^(UIGraphicsImageRendererContext *_Nonnull context) {
        (void)context;
        [source drawInRect:CGRectIntegral(drawRect)];
    }];
    return [normalized imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

UIImage *MGMediaChromeTopBarIcon(NSString *resourceName) {
    return MGMediaChromeNormalizedTopIcon(resourceName);
}

UIBarButtonItem *MGMediaChromeTopBarButtonItem(NSString *resourceName, id target, SEL action) {
    return MGMediaChromeTopBarButtonItemWithStyle(resourceName,
                                                   target,
                                                   action,
                                                   UIBarButtonItemStylePlain,
                                                   [MGUtils MGColor_InstagramPrimaryText],
                                                   nil);
}

UIBarButtonItem *MGMediaChromeTopBarButtonItemWithTint(NSString *resourceName, id target, SEL action, UIColor *tintColor, NSString *accessibilityLabel) {
    return MGMediaChromeTopBarButtonItemWithStyle(resourceName, target, action, UIBarButtonItemStylePlain, tintColor, accessibilityLabel);
}

UIBarButtonItem *MGMediaChromeTopBarButtonItemWithStyle(NSString *resourceName, id target, SEL action, UIBarButtonItemStyle style, UIColor *tintColor, NSString *accessibilityLabel) {
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:MGMediaChromeTopBarIcon(resourceName)
                                                             style:style
                                                            target:target
                                                            action:action];
    item.tintColor = tintColor ?: [MGUtils MGColor_InstagramPrimaryText];
    item.accessibilityLabel = accessibilityLabel;
    return item;
}

UIBarButtonItem *MGMediaChromeTopBarMenuButtonItem(NSString *resourceName, UIMenu *menu, NSString *accessibilityLabel) {
    return MGMediaChromeTopBarMenuButtonItemWithTint(resourceName, menu, [MGUtils MGColor_InstagramPrimaryText], accessibilityLabel);
}

UIBarButtonItem *MGMediaChromeTopBarMenuButtonItemWithTint(NSString *resourceName, UIMenu *menu, UIColor *tintColor, NSString *accessibilityLabel) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.image = MGMediaChromeTopBarIcon(resourceName);
    config.baseForegroundColor = tintColor ?: [MGUtils MGColor_InstagramPrimaryText];
    config.contentInsets = NSDirectionalEdgeInsetsMake(0.0, 6.0, 0.0, 6.0);
    button.configuration = config;
    button.menu = menu;
    button.showsMenuAsPrimaryAction = YES;
    // Force the menu to keep the order we declare (navigation first, destructive last)
    // instead of iOS reordering by proximity/priority — which on iOS 26 floated the
    // destructive group to the top depending on how the popover opened.
    if (@available(iOS 16.0, *)) {
        button.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
    }
    button.accessibilityLabel = accessibilityLabel;
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:button];
    item.accessibilityLabel = accessibilityLabel;
    return item;
}

void MGMediaChromeSetLeadingTopBarItems(UINavigationItem *navigationItem, NSArray<UIBarButtonItem *> *items) {
    if (!navigationItem) {
        return;
    }
    if (@available(iOS 16.0, *)) {
        navigationItem.leftBarButtonItems = nil;
        navigationItem.leftBarButtonItem = nil;
        navigationItem.leadingItemGroups = items.count > 0
                                               ? @[ [UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:items] ]
                                               : @[];
        return;
    }
    // `leftBarButtonItem` and `leftBarButtonItems` share the same backing storage
    // (the singular is a convenience for the first element), so clear the singular
    // *before* assigning the plural — doing it after would wipe what we just set,
    // leaving iOS 15 with no leading items. (The iOS 16 branch above already nils
    // both before setting the groups, which is why only iOS 15 was affected.)
    navigationItem.leftBarButtonItem = nil;
    navigationItem.leftBarButtonItems = items.count > 0 ? items : nil;
}

void MGMediaChromeSetTrailingTopBarItems(UINavigationItem *navigationItem, NSArray<UIBarButtonItem *> *items) {
    if (!navigationItem) {
        return;
    }
    if (@available(iOS 16.0, *)) {
        navigationItem.rightBarButtonItems = nil;
        navigationItem.rightBarButtonItem = nil;
        navigationItem.trailingItemGroups = items.count > 0
                                                ? @[ [UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:items] ]
                                                : @[];
        return;
    }
    // See MGMediaChromeSetLeadingTopBarItems: clear the singular before the plural
    // so the assignment isn't wiped on iOS 15.
    navigationItem.rightBarButtonItem = nil;
    navigationItem.rightBarButtonItems = items.count > 0 ? items : nil;
}

void MGMediaChromeSetTrailingTopBarItemGroups(UINavigationItem *navigationItem, NSArray<NSArray<UIBarButtonItem *> *> *groups) {
    if (!navigationItem) {
        return;
    }
    if (@available(iOS 16.0, *)) {
        NSMutableArray<UIBarButtonItemGroup *> *itemGroups = [NSMutableArray arrayWithCapacity:groups.count];
        for (NSArray<UIBarButtonItem *> *items in groups) {
            if (items.count == 0)
                continue;
            // On iOS 26, adjacent UIBarButtonItemGroups are still allowed to
            // share one Liquid Glass background. UIKit's zero-width fixed-space
            // group is the explicit separator that prevents that coalescing.
            // Call it dynamically because MartyGram still builds with the iOS
            // 16.2 SDK for iOS 15 compatibility.
            if (itemGroups.count > 0) {
                SEL fixedSpaceSelector = NSSelectorFromString(@"groupWithFixedSpace");
                if ([UIBarButtonItemGroup respondsToSelector:fixedSpaceSelector]) {
                    UIBarButtonItemGroup *separator = ((UIBarButtonItemGroup *(*)(id, SEL))objc_msgSend)(UIBarButtonItemGroup.class, fixedSpaceSelector);
                    if (separator)
                        [itemGroups addObject:separator];
                }
            }
            [itemGroups addObject:[UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:items]];
        }
        navigationItem.rightBarButtonItems = nil;
        navigationItem.rightBarButtonItem = nil;
        navigationItem.trailingItemGroups = itemGroups;
        return;
    }
    // Pre-16 has no item groups; fall back to one flat list (see the singular/plural
    // ordering note in MGMediaChromeSetLeadingTopBarItems). `rightBarButtonItems`
    // runs trailing-to-leading, the opposite of the visual order the groups are
    // given in, so the flattened list is reversed to keep the same arrangement.
    NSMutableArray<UIBarButtonItem *> *flat = [NSMutableArray array];
    for (NSArray<UIBarButtonItem *> *items in groups) {
        [flat addObjectsFromArray:items];
    }
    flat = [[[flat reverseObjectEnumerator] allObjects] mutableCopy];
    navigationItem.rightBarButtonItem = nil;
    navigationItem.rightBarButtonItems = flat.count > 0 ? flat : nil;
}

#pragma mark - Bottom Toolbar

UIImage *MGMediaChromeBottomBarIcon(NSString *resourceName) {
    UIImage *icon = MGMediaChromeBottomIcon(resourceName);
    return [icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

UIBarButtonItem *MGMediaChromeBottomBarButtonItem(NSString *resourceName, NSString *accessibilityLabel, id target, SEL action) {
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:MGMediaChromeBottomBarIcon(resourceName)
                                                             style:UIBarButtonItemStylePlain
                                                            target:target
                                                            action:action];
    item.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    item.accessibilityLabel = accessibilityLabel;
    return item;
}

static UIBarButtonItem *MGMediaChromeFlexibleSpace(void) {
    return [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
}

static UIBarButtonItem *MGMediaChromeFixedSpace(CGFloat width) {
    UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil];
    space.width = width;
    return space;
}

NSArray<UIBarButtonItem *> *MGMediaChromeBottomToolbarItems(NSArray<UIBarButtonItem *> *contentItems) {
    if (contentItems.count == 0) {
        return @[];
    }

    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray array];

    if (@available(iOS 26.0, *)) {
        // Keep the content items adjacent so they share a single Liquid Glass
        // capsule, and center the capsule with a flexible spacer on each end.
        [items addObject:MGMediaChromeFlexibleSpace()];
        [items addObjectsFromArray:contentItems];
        [items addObject:MGMediaChromeFlexibleSpace()];
        return items;
    }

    // Legacy: distribute evenly across a standard full-width bottom bar.
    [items addObject:MGMediaChromeFlexibleSpace()];
    for (UIBarButtonItem *item in contentItems) {
        [items addObject:item];
        [items addObject:MGMediaChromeFlexibleSpace()];
    }
    return items;
}

NSArray<UIBarButtonItem *> *MGMediaChromeBottomToolbarItemsWithTrailingGroup(NSArray<UIBarButtonItem *> *primaryItems, NSArray<UIBarButtonItem *> *trailingItems) {
    if (trailingItems.count == 0) {
        return MGMediaChromeBottomToolbarItems(primaryItems);
    }
    if (primaryItems.count == 0) {
        return MGMediaChromeBottomToolbarItems(trailingItems);
    }

    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray array];

    if (@available(iOS 26.0, *)) {
        // Both groups stay centered (flexible spacers on the outer ends) while a
        // fixed gap between them splits the glass background into two capsules.
        [items addObject:MGMediaChromeFlexibleSpace()];
        [items addObjectsFromArray:primaryItems];
        [items addObject:MGMediaChromeFixedSpace(8.0)];
        [items addObjectsFromArray:trailingItems];
        [items addObject:MGMediaChromeFlexibleSpace()];
        return items;
    }

    // Legacy: a single evenly-distributed bar containing every item.
    NSMutableArray<UIBarButtonItem *> *combined = [NSMutableArray arrayWithArray:primaryItems];
    [combined addObjectsFromArray:trailingItems];
    return MGMediaChromeBottomToolbarItems(combined);
}

void MGMediaChromeConfigureBottomToolbar(UIToolbar *toolbar) {
    if (!toolbar) {
        return;
    }
    toolbar.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    toolbar.translucent = YES;

    // iOS 26+ Liquid Glass renders its own capsule background; don't touch it.
    if (@available(iOS 26.0, *)) {
        return;
    }

    // iOS 18 and lower: a solid background matching the settings/list view
    // background in every state, mirroring the navigation bar so the top and
    // bottom chrome share one flat colour instead of the default translucent
    // material. The full-screen media preview calls this and then immediately
    // overrides it back to transparent/material via
    // MGMediaChromeSetBarsMaterialActive, so the preview is unaffected.
    UIToolbarAppearance *solid = [[UIToolbarAppearance alloc] init];
    [solid configureWithOpaqueBackground];
    solid.backgroundColor = MGMediaChromeSolidBarColor();
    // Matching hairline separator along the toolbar's top edge, shown only once
    // content scrolls behind it; hidden at the scroll edge so it stays seamless.
    solid.shadowColor = [MGUtils MGColor_InstagramSeparator];

    UIToolbarAppearance *solidScrollEdge = [solid copy];
    solidScrollEdge.shadowColor = UIColor.clearColor;

    toolbar.standardAppearance = solid;
    toolbar.compactAppearance = solid;
    toolbar.scrollEdgeAppearance = solidScrollEdge;
}

void MGMediaChromeSetBarsMaterialActive(UINavigationController *navigationController, BOOL active) {
    if (!navigationController) {
        return;
    }
    // iOS 26+ Liquid Glass adapts on its own; leave the system appearance alone.
    if (@available(iOS 26.0, *)) {
        return;
    }

    UIColor *tint = [MGUtils MGColor_InstagramPrimaryText];

    UINavigationBarAppearance *navAppearance = [[UINavigationBarAppearance alloc] init];
    if (active) {
        [navAppearance configureWithDefaultBackground];
        navAppearance.shadowColor = [MGUtils MGColor_InstagramSeparator];
    } else {
        [navAppearance configureWithTransparentBackground];
    }
    UINavigationBar *navBar = navigationController.navigationBar;
    navBar.standardAppearance = navAppearance;
    navBar.scrollEdgeAppearance = navAppearance;
    navBar.compactAppearance = navAppearance;
    navBar.tintColor = tint;

    UIToolbarAppearance *toolbarAppearance = [[UIToolbarAppearance alloc] init];
    if (active) {
        [toolbarAppearance configureWithDefaultBackground];
        toolbarAppearance.shadowColor = [MGUtils MGColor_InstagramSeparator];
    } else {
        [toolbarAppearance configureWithTransparentBackground];
    }
    UIToolbar *toolbar = navigationController.toolbar;
    toolbar.standardAppearance = toolbarAppearance;
    toolbar.scrollEdgeAppearance = toolbarAppearance;
    toolbar.compactAppearance = toolbarAppearance;
    toolbar.tintColor = tint;
}
