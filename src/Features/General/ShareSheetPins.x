#import <objc/message.h>
#import <objc/runtime.h>
#import "MGStrings.h"
#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../../Shared/UI/MGFont.h"

// Pin people and groups to the top of the share sheet. Holding a person's photo or
// name toggles their pin. Holding a group keeps Instagram's own member preview and
// adds a pin button beneath the members. Pinned recipients move to the first
// recipient slot and carry a small pin badge on their photo.

static NSString *const kMGShareSheetPinsEnabledKey = @"general_share_sheet_pins";
// Per account, most recently pinned first. A person is @{ pk, username }, a group is
// @{ thread, title }. The display names are kept so a future management list can
// render the pins without a network lookup.
static NSString *const kMGShareSheetPinnedKey = @"general_share_sheet_pinned";
static NSString *const kMGShareSheetPinPKKey = @"pk";
static NSString *const kMGShareSheetPinUsernameKey = @"username";
static NSString *const kMGShareSheetPinThreadKey = @"thread";
static NSString *const kMGShareSheetPinTitleKey = @"title";
// Group identities share the pin list with user pks, so they carry a prefix no pk has.
static NSString *const kMGShareSheetGroupIdentityPrefix = @"thread:";

static BOOL MGShareSheetPinsEnabled(void) {
    return [MGUtils getBoolPref:kMGShareSheetPinsEnabledKey];
}

#pragma mark - Storage

static NSString *MGShareSheetIdentityForEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]])
        return nil;
    id pk = entry[kMGShareSheetPinPKKey];
    if ([pk isKindOfClass:[NSString class]] && [pk length] > 0)
        return pk;
    id thread = entry[kMGShareSheetPinThreadKey];
    if ([thread isKindOfClass:[NSString class]] && [thread length] > 0)
        return [kMGShareSheetGroupIdentityPrefix stringByAppendingString:thread];
    return nil;
}

static NSArray<NSDictionary *> *MGShareSheetPinEntries(void) {
    id stored = MGPreferenceObjectForKey(kMGShareSheetPinnedKey);
    if (![stored isKindOfClass:[NSArray class]])
        return @[];
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray arrayWithCapacity:[stored count]];
    for (id entry in (NSArray *)stored) {
        if (MGShareSheetIdentityForEntry(entry))
            [entries addObject:entry];
    }
    return entries;
}

// Cell layout reads the pins on every pass, so they are cached per effective key: the
// key changes with the active account, and a toggle drops the cache.
static NSArray<NSString *> *MGShareSheetCachedPins;
static NSString *MGShareSheetCachedPinsKey;

/// Pinned identities, most recently pinned first.
static NSArray<NSString *> *MGShareSheetPinnedIdentities(void) {
    NSString *effectiveKey = MGEffectivePreferenceKey(kMGShareSheetPinnedKey);
    if (MGShareSheetCachedPins && [MGShareSheetCachedPinsKey isEqualToString:effectiveKey])
        return MGShareSheetCachedPins;
    NSMutableArray<NSString *> *identities = [NSMutableArray array];
    for (NSDictionary *entry in MGShareSheetPinEntries())
        [identities addObject:MGShareSheetIdentityForEntry(entry)];
    MGShareSheetCachedPins = [identities copy];
    MGShareSheetCachedPinsKey = [effectiveKey copy];
    return MGShareSheetCachedPins;
}

static BOOL MGShareSheetIsPinned(NSString *identity) {
    return identity.length > 0 && [MGShareSheetPinnedIdentities() containsObject:identity];
}

#pragma mark - Recipient resolution

/// What a pin is made from: the identity it is stored under, the entry that stores it,
/// and the name the toast shows.
@interface MGShareSheetPinTarget : NSObject
@property (nonatomic, copy) NSString *identity;
@property (nonatomic, copy) NSDictionary *entry;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic) BOOL isGroup;
@end

@implementation MGShareSheetPinTarget
@end

static id MGShareSheetRecipientForObject(id object) {
    if (![object respondsToSelector:@selector(recipient)])
        return nil;
    id recipient = nil;
    @try {
        recipient = ((id (*)(id, SEL))objc_msgSend)(object, @selector(recipient));
    } @catch (__unused NSException *exception) {
        return nil;
    }
    return [recipient respondsToSelector:@selector(users)] ? recipient : nil;
}

static BOOL MGShareSheetRecipientFlag(id recipient, SEL selector) {
    return [recipient respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(recipient, selector);
}

static NSString *MGShareSheetRecipientString(id recipient, SEL selector) {
    if (![recipient respondsToSelector:selector])
        return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(recipient, selector);
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : nil;
}

/// A person by pk, a group by thread id. Channels are left out: they are not a
/// conversation the user shares into the way a chat is.
static MGShareSheetPinTarget *MGShareSheetPinTargetForObject(id object) {
    id recipient = MGShareSheetRecipientForObject(object);
    if (!recipient || MGShareSheetRecipientFlag(recipient, @selector(isBroadcastChannel)))
        return nil;
    NSArray *users = ((NSArray *(*)(id, SEL))objc_msgSend)(recipient, @selector(users));
    if (![users isKindOfClass:[NSArray class]])
        users = @[];

    MGShareSheetPinTarget *target = [MGShareSheetPinTarget new];
    if (!MGShareSheetRecipientFlag(recipient, @selector(isGroupThread)) && users.count == 1) {
        id user = users.firstObject;
        NSString *pk = [MGUtils pkFromIGUser:user];
        if (pk.length == 0)
            return nil;
        NSString *username = [user respondsToSelector:@selector(username)] ? [(IGUser *)user username] : nil;
        target.identity = pk;
        target.entry = @{kMGShareSheetPinPKKey : pk, kMGShareSheetPinUsernameKey : username ?: @""};
        target.displayName = username.length > 0 ? [@"@" stringByAppendingString:username] : nil;
        return target;
    }

    NSString *threadID = MGShareSheetRecipientString(recipient, @selector(threadID));
    if (threadID.length == 0)
        return nil;
    NSString *title = MGShareSheetRecipientString(recipient, @selector(threadName));
    target.identity = [kMGShareSheetGroupIdentityPrefix stringByAppendingString:threadID];
    target.entry = @{kMGShareSheetPinThreadKey : threadID, kMGShareSheetPinTitleKey : title ?: @""};
    target.displayName = title;
    target.isGroup = YES;
    return target;
}

static NSString *MGShareSheetIdentityForObject(id object) {
    return MGShareSheetPinTargetForObject(object).identity;
}

static id MGShareSheetObjectAtIndexPath(IGDirectRecipientListViewController *controller, NSIndexPath *indexPath) {
    id adapter = controller.listAdapter;
    if (!indexPath || ![adapter respondsToSelector:@selector(objectAtSection:)])
        return nil;
    @try {
        return ((id (*)(id, SEL, NSInteger))objc_msgSend)(adapter, @selector(objectAtSection:), indexPath.section);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

#pragma mark - Ordering

/// Moves each pinned recipient's first appearance to the first recipient slot, leaving
/// whatever Instagram places ahead of the recipients (story targets, headers) alone.
static NSArray *MGShareSheetApplyPins(NSArray *objects) {
    if (!MGShareSheetPinsEnabled() || ![objects isKindOfClass:[NSArray class]] || objects.count < 2)
        return objects;
    NSArray<NSString *> *pins = MGShareSheetPinnedIdentities();
    if (pins.count == 0)
        return objects;

    NSUInteger firstRecipientIndex = NSNotFound;
    NSMutableDictionary<NSString *, id> *pinnedObjects = [NSMutableDictionary dictionary];
    NSMutableArray *rest = [NSMutableArray arrayWithCapacity:objects.count];
    for (id object in objects) {
        if (firstRecipientIndex == NSNotFound && MGShareSheetRecipientForObject(object))
            firstRecipientIndex = rest.count;
        NSString *identity = MGShareSheetIdentityForObject(object);
        if (identity && !pinnedObjects[identity] && [pins containsObject:identity]) {
            pinnedObjects[identity] = object;
            continue;
        }
        [rest addObject:object];
    }
    if (pinnedObjects.count == 0)
        return objects;

    NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:pinnedObjects.count];
    for (NSString *identity in pins) {
        id object = pinnedObjects[identity];
        if (object)
            [ordered addObject:object];
    }
    NSUInteger insertionIndex = firstRecipientIndex == NSNotFound ? 0 : MIN(firstRecipientIndex, rest.count);
    [rest insertObjects:ordered atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(insertionIndex, ordered.count)]];
    return rest;
}

#pragma mark - Pin badge

static const void *kMGShareSheetPinBadgeKey = &kMGShareSheetPinBadgeKey;

static BOOL MGShareSheetViewIsShown(UIView *view, UIView *root) {
    for (UIView *current = view; current && current != root; current = current.superview) {
        if (current.hidden || current.alpha < 0.01)
            return NO;
    }
    return YES;
}

/// The photo that is actually drawn. The cell's core view keeps more than one image
/// view (a direct avatar and a lazily created image view, used for different kinds
/// of recipient), and the one not in use sits elsewhere in the cell, so the photo is
/// picked by what is shown: the largest visible square in the cell.
static UIView *MGShareSheetPhotoViewInCell(UICollectionViewCell *cell, UIView *badge) {
    UIView *best = nil;
    CGFloat bestSide = 0.0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:cell.contentView.subviews];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (view == badge || view.hidden || view.alpha < 0.01)
            continue;
        CGSize size = view.bounds.size;
        if (size.width >= 30.0 && fabs(size.width - size.height) < 1.0 && size.width > bestSide + 0.5 &&
            MGShareSheetViewIsShown(view, cell.contentView)) {
            best = view;
            bestSide = size.width;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return best;
}

// Instagram's selection check on the same photo, as measured on device: a 21pt disc
// in a 27.5pt ring of the sheet colour, centred just outside the 45 degree rim point.
static const CGFloat kMGShareSheetPinDiscSize = 21.0;
static const CGFloat kMGShareSheetPinBadgeSize = 27.5;
static const CGFloat kMGShareSheetPinGlyphSize = 12.0;
static const CGFloat kMGShareSheetPinCentreFraction = 0.765;
static const NSInteger kMGShareSheetPinRingTag = 0x5350524E;
static const NSInteger kMGShareSheetPinDiscTag = 0x53505244;
static const NSInteger kMGShareSheetPinGlyphTag = 0x53505247;

/// The selection check's fill (#455EFE): unlike the text accent it is the same blue
/// in light and dark mode. Instagram 410 fills it with the classic blue instead.
static UIColor *MGShareSheetPinDiscColor(void) {
    if ([MGUtils MGInstagramUsesClassicBlue])
        return [MGUtils MGColor_InstagramBlue];
    return [UIColor colorWithRed:0x45 / 255.0 green:0x5E / 255.0 blue:0xFE / 255.0 alpha:1.0];
}

/// Mirrors Instagram's selection check at the other end of its diagonal: a blue disc
/// with a pin cut through it, ringed in the sheet's background colour so it reads as cut out
/// of the photo. Everything sits in a capture-redacted canvas, ring included, so Hide
/// UI on Capture removes the badge without leaving a hole in the photo.
static UIView *MGShareSheetMakePinBadge(void) {
    UIView *badge = [UIView new];
    badge.userInteractionEnabled = NO;
    badge.isAccessibilityElement = NO;

    MGChromeCanvas *canvas = [MGChromeCanvas new];
    canvas.translatesAutoresizingMaskIntoConstraints = NO;
    canvas.userInteractionEnabled = NO;
    [badge addSubview:canvas];

    UIView *ring = [UIView new];
    ring.tag = kMGShareSheetPinRingTag;
    ring.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *disc = [UIView new];
    disc.tag = kMGShareSheetPinDiscTag;
    disc.translatesAutoresizingMaskIntoConstraints = NO;
    disc.backgroundColor = MGShareSheetPinDiscColor();

    UIImage *glyph = [MGAssetUtils instagramIconNamed:@"pin_filled" pointSize:12.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImageView *glyphView = [[UIImageView alloc] initWithImage:glyph];
    glyphView.translatesAutoresizingMaskIntoConstraints = NO;
    glyphView.tag = kMGShareSheetPinGlyphTag;
    glyphView.contentMode = UIViewContentModeScaleAspectFit;

    // Constrained to the canvas itself: it moves its content into the secure layer
    // once attached, and only constraints to the canvas survive that move.
    [canvas.contentContainer addSubview:ring];
    [canvas.contentContainer addSubview:disc];
    [canvas.contentContainer addSubview:glyphView];
    [NSLayoutConstraint activateConstraints:@[
        [canvas.leadingAnchor constraintEqualToAnchor:badge.leadingAnchor],
        [canvas.trailingAnchor constraintEqualToAnchor:badge.trailingAnchor],
        [canvas.topAnchor constraintEqualToAnchor:badge.topAnchor],
        [canvas.bottomAnchor constraintEqualToAnchor:badge.bottomAnchor],
        [ring.leadingAnchor constraintEqualToAnchor:canvas.leadingAnchor],
        [ring.trailingAnchor constraintEqualToAnchor:canvas.trailingAnchor],
        [ring.topAnchor constraintEqualToAnchor:canvas.topAnchor],
        [ring.bottomAnchor constraintEqualToAnchor:canvas.bottomAnchor],
        [disc.centerXAnchor constraintEqualToAnchor:canvas.centerXAnchor],
        [disc.centerYAnchor constraintEqualToAnchor:canvas.centerYAnchor],
        [disc.widthAnchor constraintEqualToConstant:kMGShareSheetPinDiscSize],
        [disc.heightAnchor constraintEqualToConstant:kMGShareSheetPinDiscSize],
        [glyphView.centerXAnchor constraintEqualToAnchor:disc.centerXAnchor],
        [glyphView.centerYAnchor constraintEqualToAnchor:disc.centerYAnchor],
        [glyphView.widthAnchor constraintEqualToConstant:kMGShareSheetPinGlyphSize],
        [glyphView.heightAnchor constraintEqualToConstant:kMGShareSheetPinGlyphSize],
    ]];
    return badge;
}

/// The colour the photo sits on: the first opaque background above the grid.
static UIColor *MGShareSheetBackdropColor(UIView *view) {
    for (UIView *current = view.superview; current; current = current.superview) {
        UIColor *color = current.backgroundColor;
        CGFloat alpha = 0.0;
        if (color && [color getRed:NULL green:NULL blue:NULL alpha:&alpha] && alpha > 0.95)
            return color;
    }
    return UIColor.systemBackgroundColor;
}

static void MGShareSheetRoundBadgeParts(UIView *badge, UIColor *ringColor) {
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:badge];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        // The glyph takes the ring's colour too, so like the check it reads as cut
        // through the disc to the sheet behind.
        if (view.tag == kMGShareSheetPinRingTag)
            view.backgroundColor = ringColor;
        if (view.tag == kMGShareSheetPinGlyphTag)
            view.tintColor = ringColor;
        if (view.tag == kMGShareSheetPinRingTag || view.tag == kMGShareSheetPinDiscTag)
            view.layer.cornerRadius = CGRectGetWidth(view.bounds) / 2.0;
        [queue addObjectsFromArray:view.subviews];
    }
}

/// Hosted inside the photo view rather than the cell. Instagram moves the photo
/// within a recycled cell after the cell's own layout pass (its inset depends on the
/// grid column), so a position copied from it goes stale; as the photo's own subview
/// the badge moves with it, and its place in the photo's bounds never changes.
static void MGShareSheetLayoutPinBadge(UICollectionViewCell *cell) {
    UIView *badge = objc_getAssociatedObject(cell, kMGShareSheetPinBadgeKey);
    BOOL pinned = NO;
    if (MGShareSheetPinsEnabled()) {
        id viewModel = [MGUtils getIvarForObj:cell name:"recipientCellViewModel"];
        pinned = MGShareSheetIsPinned(MGShareSheetIdentityForObject(viewModel));
    }
    if (!pinned) {
        badge.hidden = YES;
        return;
    }
    [cell.contentView layoutIfNeeded];
    UIView *photo = MGShareSheetPhotoViewInCell(cell, badge);
    if (!photo) {
        badge.hidden = YES;
        return;
    }
    if (!badge) {
        badge = MGShareSheetMakePinBadge();
        objc_setAssociatedObject(cell, kMGShareSheetPinBadgeKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (badge.superview != photo)
        [photo addSubview:badge];

    CGFloat side = CGRectGetWidth(photo.bounds);
    CGFloat offset = side / 2.0 * kMGShareSheetPinCentreFraction;
    badge.bounds = CGRectMake(0, 0, kMGShareSheetPinBadgeSize, kMGShareSheetPinBadgeSize);
    badge.center = CGPointMake(CGRectGetMidX(photo.bounds) - offset, CGRectGetMidY(photo.bounds) - offset);
    badge.hidden = NO;
    [photo bringSubviewToFront:badge];
    [badge layoutIfNeeded];
    MGShareSheetRoundBadgeParts(badge, MGShareSheetBackdropColor(cell));
}

static const void *kMGShareSheetPinBadgePendingKey = &kMGShareSheetPinBadgePendingKey;

/// Instagram binds a recipient to a cell and sizes its photo after the cell's first
/// layout pass, and nothing lays the cell out again until the next interaction, so
/// a freshly shown pinned cell is checked once more on the next turn of the run
/// loop. Layout passes within one turn share that check.
static void MGShareSheetSchedulePinBadge(UICollectionViewCell *cell) {
    MGShareSheetLayoutPinBadge(cell);
    if (objc_getAssociatedObject(cell, kMGShareSheetPinBadgePendingKey))
        return;
    objc_setAssociatedObject(cell, kMGShareSheetPinBadgePendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionViewCell *weakCell = cell;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionViewCell *strongCell = weakCell;
        if (!strongCell)
            return;
        objc_setAssociatedObject(strongCell, kMGShareSheetPinBadgePendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        MGShareSheetLayoutPinBadge(strongCell);
    });
}

#pragma mark - Toggling

static __weak IGDirectRecipientListViewController *MGShareSheetActiveList;

static void MGShareSheetReloadList(IGDirectRecipientListViewController *controller) {
    id adapter = controller.listAdapter;
    SEL performUpdates = @selector(performUpdatesAnimated:completion:);
    if ([adapter respondsToSelector:performUpdates])
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(adapter, performUpdates, YES, nil);
    for (UICollectionViewCell *cell in controller.collectionView.visibleCells)
        [cell setNeedsLayout];
}

static void MGShareSheetTogglePin(MGShareSheetPinTarget *target, IGDirectRecipientListViewController *controller) {
    if (target.identity.length == 0)
        return;
    NSMutableArray<NSDictionary *> *entries = [MGShareSheetPinEntries() mutableCopy];
    NSUInteger existing = [entries indexOfObjectPassingTest:^BOOL(NSDictionary *entry, __unused NSUInteger idx, __unused BOOL *stop) {
        return [MGShareSheetIdentityForEntry(entry) isEqualToString:target.identity];
    }];
    BOOL pinned = existing == NSNotFound;
    if (pinned)
        [entries insertObject:target.entry atIndex:0];
    else
        [entries removeObjectAtIndex:existing];
    MGPreferenceSetObject(entries, kMGShareSheetPinnedKey);
    MGShareSheetCachedPins = nil;

    MGLog(@"Messages", @"[MartyGram ShareSheetPins] %@ %@", pinned ? @"pinned" : @"unpinned", target.identity);
    MGNotify(kMGNotificationShareSheetPin,
              pinned ? MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_TOAST_PINNED") : MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_TOAST_UNPINNED"),
              target.displayName,
              pinned ? @"pin_filled" : @"pin_off",
              MGNotificationToneInfo);
    MGShareSheetReloadList(controller);
}

#pragma mark - Group member preview

// The group whose member preview is about to open. Recorded when the hold begins,
// since the preview is handed only Instagram's member view models.
static MGShareSheetPinTarget *MGShareSheetPendingGroup;
static CFAbsoluteTime MGShareSheetPendingGroupTime;

static void MGShareSheetNoteHeldObject(id object) {
    MGShareSheetPinTarget *target = MGShareSheetPinTargetForObject(object);
    if (!target.isGroup)
        return;
    MGShareSheetPendingGroup = target;
    MGShareSheetPendingGroupTime = CFAbsoluteTimeGetCurrent();
}

static MGShareSheetPinTarget *MGShareSheetConsumePendingGroup(void) {
    MGShareSheetPinTarget *target = MGShareSheetPendingGroup;
    MGShareSheetPendingGroup = nil;
    // A preview opening long after the hold came from somewhere else.
    if (CFAbsoluteTimeGetCurrent() - MGShareSheetPendingGroupTime > 3.0)
        return nil;
    return target;
}

static const void *kMGShareSheetGroupTargetKey = &kMGShareSheetGroupTargetKey;
static const void *kMGShareSheetGroupButtonKey = &kMGShareSheetGroupButtonKey;
static const void *kMGShareSheetGroupHandlerKey = &kMGShareSheetGroupHandlerKey;

@interface MGShareSheetGroupPinButtonTarget : NSObject
@property (nonatomic, weak) UIViewController *preview;
@end

@implementation MGShareSheetGroupPinButtonTarget

- (void)buttonTapped {
    UIViewController *preview = self.preview;
    MGShareSheetPinTarget *target = preview ? objc_getAssociatedObject(preview, kMGShareSheetGroupTargetKey) : nil;
    if (!target)
        return;
    MGShareSheetTogglePin(target, MGShareSheetActiveList);
    // Closed through Instagram's own outside-tap handler, so its dismissal and
    // bookkeeping run exactly as they would for a tap on the backdrop.
    SEL dismiss = NSSelectorFromString(@"handleTapGesture");
    if ([preview respondsToSelector:dismiss])
        ((void (*)(id, SEL))objc_msgSend)(preview, dismiss);
    else
        [preview dismissViewControllerAnimated:YES completion:nil];
}

@end

static UIButton *MGShareSheetMakeGroupPinButton(MGShareSheetPinTarget *target, UIViewController *preview) {
    BOOL pinned = MGShareSheetIsPinned(target.identity);
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.title = pinned ? MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_GROUP_UNPIN_ACTION") : MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_GROUP_PIN_ACTION");
    configuration.image = [MGAssetUtils instagramIconNamed:pinned ? @"pin_off" : @"pin_filled"
                                                  pointSize:18.0
                                              renderingMode:UIImageRenderingModeAlwaysTemplate];
    configuration.imagePadding = 8.0;
    configuration.baseBackgroundColor = [MGUtils MGColor_InstagramBackground];
    configuration.baseForegroundColor = [MGUtils MGColor_InstagramPrimaryText];
    configuration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    configuration.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
        NSMutableDictionary *updated = [attributes mutableCopy];
        updated[NSFontAttributeName] = [MGFont fontForStyle:MGFontStyleCallout weight:UIFontWeightSemibold];
        return updated;
    };

    MGShareSheetGroupPinButtonTarget *handler = [MGShareSheetGroupPinButtonTarget new];
    handler.preview = preview;
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button addTarget:handler action:@selector(buttonTapped) forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(button, kMGShareSheetGroupHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return button;
}

/// Sits under the member card, matching its width, the way a context menu's actions sit
/// under its preview.
static void MGShareSheetLayoutGroupPinButton(UIViewController *preview) {
    UIButton *button = objc_getAssociatedObject(preview, kMGShareSheetGroupButtonKey);
    if (!button)
        return;
    UICollectionView *members = nil;
    for (UIView *subview in preview.view.subviews) {
        if ([subview isKindOfClass:[UICollectionView class]]) {
            members = (UICollectionView *)subview;
            break;
        }
    }
    if (!members) {
        button.hidden = YES;
        return;
    }
    if (button.superview != preview.view)
        [preview.view addSubview:button];
    CGFloat height = 50.0;
    CGFloat maxY = CGRectGetHeight(preview.view.bounds) - preview.view.safeAreaInsets.bottom - 12.0;
    CGFloat y = MIN(CGRectGetMaxY(members.frame) + 12.0, maxY - height);
    button.frame = CGRectMake(CGRectGetMinX(members.frame), y, CGRectGetWidth(members.frame), height);
    button.hidden = NO;
    [preview.view bringSubviewToFront:button];
}

#pragma mark - Long press

static const void *kMGShareSheetPinGestureKey = &kMGShareSheetPinGestureKey;

@interface MGShareSheetPinGestureTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) IGDirectRecipientListViewController *controller;
@end

@implementation MGShareSheetPinGestureTarget

- (id)objectForRecognizer:(UIGestureRecognizer *)recognizer {
    UICollectionView *collectionView = self.controller.collectionView;
    if (!collectionView)
        return nil;
    NSIndexPath *indexPath = [collectionView indexPathForItemAtPoint:[recognizer locationInView:collectionView]];
    return MGShareSheetObjectAtIndexPath(self.controller, indexPath);
}

// Begins only on a person. A group hold is noted for the member preview it opens and
// then left to Instagram.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (!MGShareSheetPinsEnabled())
        return NO;
    MGShareSheetPinTarget *target = MGShareSheetPinTargetForObject([self objectForRecognizer:recognizer]);
    if (target.isGroup) {
        MGShareSheetPendingGroup = target;
        MGShareSheetPendingGroupTime = CFAbsoluteTimeGetCurrent();
        return NO;
    }
    return target != nil;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    // The grid's own scrolling must keep working; a press that starts moving fails
    // this recogniser on its own movement allowance.
    return YES;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan)
        return;
    MGShareSheetPinTarget *target = MGShareSheetPinTargetForObject([self objectForRecognizer:recognizer]);
    if (!target || target.isGroup)
        return;
    MGShareSheetTogglePin(target, self.controller);
}

@end

static void MGShareSheetAttachPinGesture(IGDirectRecipientListViewController *controller) {
    UICollectionView *collectionView = controller.collectionView;
    if (![collectionView isKindOfClass:[UICollectionView class]] ||
        objc_getAssociatedObject(collectionView, kMGShareSheetPinGestureKey))
        return;
    MGShareSheetPinGestureTarget *target = [MGShareSheetPinGestureTarget new];
    target.controller = controller;
    UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:target
                                                                                            action:@selector(handleLongPress:)];
    recognizer.delegate = target;
    // Cancels touches so the press that pins never also lands as a tap, which in this
    // grid would select or one-tap send to the person being pinned.
    recognizer.cancelsTouchesInView = YES;
    [collectionView addGestureRecognizer:recognizer];
    // The recogniser holds its target weakly; the collection view keeps both alive.
    objc_setAssociatedObject(collectionView, kMGShareSheetPinGestureKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// Instagram's own hold on a person is swallowed while pinning owns that gesture. A
/// group hold always reaches Instagram, which opens the member preview.
static BOOL MGShareSheetHandleNativeLongPress(id viewModel) {
    if (!MGShareSheetPinsEnabled())
        return NO;
    MGShareSheetPinTarget *target = MGShareSheetPinTargetForObject(viewModel);
    if (target.isGroup) {
        MGShareSheetNoteHeldObject(viewModel);
        return NO;
    }
    return target != nil;
}

#pragma mark - Hooks

%group MGShareSheetPinsHooks

%hook IGDirectRecipientListViewController

- (void)viewDidLoad {
    %orig;
    MGShareSheetAttachPinGesture(self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    // The collection view is not always in place by viewDidLoad.
    MGShareSheetAttachPinGesture(self);
    MGShareSheetActiveList = self;
}

- (id)objectsForListAdapter:(id)adapter {
    return MGShareSheetApplyPins(%orig);
}

- (void)v3RecipientDidLongPress:(id)viewModel {
    MGShareSheetActiveList = self;
    if (MGShareSheetHandleNativeLongPress(viewModel))
        return;
    %orig;
}

- (void)recipientSectionController:(id)controller didLongPressViewModel:(id)viewModel {
    MGShareSheetActiveList = self;
    if (MGShareSheetHandleNativeLongPress(viewModel))
        return;
    %orig;
}

%end

%hook IGDirectSupershareV3Cell

- (void)layoutSubviews {
    %orig;
    MGShareSheetSchedulePinBadge((UICollectionViewCell *)self);
}

- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window)
        MGShareSheetSchedulePinBadge((UICollectionViewCell *)self);
}

%end

%end

%group MGShareSheetGroupPreviewHooks

%hook IGDirectSharesheetRevealGroupMembersViewController

- (void)viewDidLoad {
    %orig;
    if (!MGShareSheetPinsEnabled())
        return;
    MGShareSheetPinTarget *target = MGShareSheetConsumePendingGroup();
    if (!target)
        return;
    UIViewController *preview = (UIViewController *)self;
    objc_setAssociatedObject(preview, kMGShareSheetGroupTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(preview, kMGShareSheetGroupButtonKey, MGShareSheetMakeGroupPinButton(target, preview), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)viewDidLayoutSubviews {
    %orig;
    MGShareSheetLayoutGroupPinButton((UIViewController *)self);
}

%end

%end

// Installed unconditionally: the toggle and the pins are per account, so both are
// read at call time instead of deciding the install.
void MGInstallShareSheetPinsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cell = MGResolveIGClass(@"IGDirectSupershareSwiftV3.IGDirectSupershareV3Cell", nil);
        if (NSClassFromString(@"IGDirectRecipientListViewController") && cell)
            %init(MGShareSheetPinsHooks, IGDirectSupershareV3Cell = cell);
        Class preview = MGResolveIGClass(@"IGDirectSharesheetRevealGroupMembersViewController.IGDirectSharesheetRevealGroupMembersViewController", nil);
        if (preview)
            %init(MGShareSheetGroupPreviewHooks, IGDirectSharesheetRevealGroupMembersViewController = preview);
    });
}
