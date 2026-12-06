#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>
#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../AssetUtils.h"
#import "MGSearchRows.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../../Shared/UI/MGFont.h"

// Pin people in the main search. Holding a person in search toggles their pin. Pinned
// people get their own section above the recent searches, in the order they were
// pinned, with no limit, and are left out of the recent list so nobody appears twice.
//
// The pins live in MartyGram's own store rather than in Instagram's recents, which are
// capped, expire, sync from the server and are emptied by Clear All. Rows are built by
// Instagram's own search row factory from the person's user model, so a pinned row
// looks and taps exactly like a recent one.

static NSString *const kMGSearchPinsEnabledKey = @"interface_search_pins";
// Per account, most recently pinned first. Each entry keeps enough of the profile to
// draw the row when Instagram has not loaded the person this launch.
static NSString *const kMGSearchPinnedKey = @"interface_search_pinned";
static NSString *const kMGSearchPinPKKey = @"pk";
static NSString *const kMGSearchPinUsernameKey = @"username";
static NSString *const kMGSearchPinFullNameKey = @"full_name";
static NSString *const kMGSearchPinPictureKey = @"profile_pic_url";
static NSString *const kMGSearchPinVerifiedKey = @"is_verified";
static NSString *const kMGSearchPinUpdatedKey = @"updated";
// Per account: whether the pinned section is folded down to its header.
static NSString *const kMGSearchPinsCollapsedKey = @"interface_search_pins_collapsed";

// Profile picture links are signed and expire, so a stored one is only handed to
// Instagram while it is fresh; an older one would replace a working picture with a
// broken one.
static const NSTimeInterval kMGSearchPinPictureMaxAge = 2.0 * 24.0 * 60.0 * 60.0;
// A changed picture link alone is rewritten at most this often, since every fetch
// signs the same picture under a new link.
static const NSTimeInterval kMGSearchPinPictureRefreshInterval = 12.0 * 60.0 * 60.0;

static BOOL MGSearchPinsEnabled(void) {
    return [MGUtils getBoolPref:kMGSearchPinsEnabledKey];
}

static BOOL MGSearchPinsCollapsed(void) {
    id stored = MGPreferenceObjectForKey(kMGSearchPinsCollapsedKey);
    return [stored respondsToSelector:@selector(boolValue)] && [stored boolValue];
}

#pragma mark - Storage

static NSString *MGSearchPinPKForEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]])
        return nil;
    id pk = entry[kMGSearchPinPKKey];
    return [pk isKindOfClass:[NSString class]] && [pk length] > 0 ? pk : nil;
}

static NSArray<NSDictionary *> *MGSearchPinEntries(void) {
    id stored = MGPreferenceObjectForKey(kMGSearchPinnedKey);
    if (![stored isKindOfClass:[NSArray class]])
        return @[];
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray arrayWithCapacity:[stored count]];
    for (id entry in (NSArray *)stored) {
        if (MGSearchPinPKForEntry(entry))
            [entries addObject:entry];
    }
    return entries;
}

// The search list reads the pins on every update, so they are cached per effective
// key: the key changes with the active account, and any write drops the cache.
static NSArray<NSDictionary *> *MGSearchCachedPinEntries;
static NSString *MGSearchCachedPinsKey;

static NSArray<NSDictionary *> *MGSearchCachedEntries(void) {
    NSString *effectiveKey = MGEffectivePreferenceKey(kMGSearchPinnedKey);
    if (MGSearchCachedPinEntries && [MGSearchCachedPinsKey isEqualToString:effectiveKey])
        return MGSearchCachedPinEntries;
    MGSearchCachedPinEntries = [MGSearchPinEntries() copy];
    MGSearchCachedPinsKey = [effectiveKey copy];
    return MGSearchCachedPinEntries;
}

static void MGSearchSaveEntries(NSArray<NSDictionary *> *entries) {
    MGPreferenceSetObject(entries, kMGSearchPinnedKey);
    MGSearchCachedPinEntries = nil;
}

static NSSet<NSString *> *MGSearchPinnedPKs(NSArray<NSDictionary *> *entries) {
    NSMutableSet<NSString *> *pks = [NSMutableSet setWithCapacity:entries.count];
    for (NSDictionary *entry in entries)
        [pks addObject:MGSearchPinPKForEntry(entry)];
    return pks;
}

#pragma mark - Users

static NSString *MGSearchStringValue(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector])
        return nil;
    id value = nil;
    @try {
        value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if ([value isKindOfClass:[NSURL class]])
        value = [(NSURL *)value absoluteString];
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : nil;
}

static BOOL MGSearchBoolValue(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector])
        return NO;
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    const char *type = signature.methodReturnType;
    if (!type || (type[0] != 'B' && type[0] != 'c'))
        return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static id MGSearchUserForViewModel(id viewModel) {
    if (![viewModel respondsToSelector:@selector(searchableItem)])
        return nil;
    id item = nil;
    @try {
        item = ((id (*)(id, SEL))objc_msgSend)(viewModel, @selector(searchableItem));
    } @catch (__unused NSException *exception) {
        return nil;
    }
    Class userClass = objc_getClass("IGUser");
    return userClass && [item isKindOfClass:userClass] ? item : nil;
}

/// The pinned person a recent row stands for: the row's own person, or the person
/// behind an account keyword. Opening a person can leave a keyword recent for them
/// (their name as a search term, opening a results page first), which would bring a
/// pinned person back into Recent under another row type.
static NSString *MGSearchPinnedPKForRecentRow(id row, NSSet<NSString *> *pinnedPKs, NSDictionary<NSString *, NSString *> *pinnedByUsername) {
    NSString *pk = [MGUtils pkFromIGUser:MGSearchUserForViewModel(row)];
    if (pk)
        return [pinnedPKs containsObject:pk] ? pk : nil;

    Class keywordClass = MGResolveIGClass(@"IGSearchModels.IGKeywordSearchModel", @"IGKeywordSearchModel");
    if (!keywordClass || ![row respondsToSelector:@selector(searchableItem)])
        return nil;
    id keyword = nil;
    @try {
        keyword = ((id (*)(id, SEL))objc_msgSend)(row, @selector(searchableItem));
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (![keyword isKindOfClass:keywordClass])
        return nil;
    if ([keyword respondsToSelector:@selector(user)]) {
        id user = ((id (*)(id, SEL))objc_msgSend)(keyword, @selector(user));
        NSString *keywordPK = user ? [MGUtils pkFromIGUser:user] : nil;
        if (keywordPK)
            return [pinnedPKs containsObject:keywordPK] ? keywordPK : nil;
    }
    NSString *name = [MGSearchStringValue(keyword, @"name") lowercaseString];
    return name ? pinnedByUsername[name] : nil;
}

static NSDictionary *MGSearchEntryForUser(id user, NSString *pk) {
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObject:pk forKey:kMGSearchPinPKKey];
    entry[kMGSearchPinUsernameKey] = MGSearchStringValue(user, @"username") ?: @"";
    entry[kMGSearchPinFullNameKey] = MGSearchStringValue(user, @"fullName") ?: @"";
    entry[kMGSearchPinPictureKey] = MGSearchStringValue(user, @"profilePicURL") ?: @"";
    entry[kMGSearchPinVerifiedKey] = @(MGSearchBoolValue(user, @"isVerified"));
    entry[kMGSearchPinUpdatedKey] = @([NSDate date].timeIntervalSince1970);
    return entry;
}

/// The stored entry refreshed from a loaded user, or nil when nothing worth a write
/// has changed.
static NSDictionary *MGSearchRefreshedEntry(NSDictionary *entry, id user) {
    NSDictionary *fresh = MGSearchEntryForUser(user, MGSearchPinPKForEntry(entry));
    BOOL namesChanged = ![fresh[kMGSearchPinUsernameKey] isEqual:entry[kMGSearchPinUsernameKey] ?: @""] ||
                        ![fresh[kMGSearchPinFullNameKey] isEqual:entry[kMGSearchPinFullNameKey] ?: @""] ||
                        ![fresh[kMGSearchPinVerifiedKey] isEqual:entry[kMGSearchPinVerifiedKey] ?: @NO];
    NSTimeInterval updated = [entry[kMGSearchPinUpdatedKey] doubleValue];
    BOOL pictureStale = [fresh[kMGSearchPinPictureKey] length] > 0 &&
                        ![fresh[kMGSearchPinPictureKey] isEqual:entry[kMGSearchPinPictureKey] ?: @""] &&
                        [NSDate date].timeIntervalSince1970 - updated > kMGSearchPinPictureRefreshInterval;
    return namesChanged || pictureStale ? fresh : nil;
}

static id MGSearchUserMap(id session) {
    @try {
        if ([session respondsToSelector:@selector(userMap)])
            return [session valueForKey:@"userMap"];
    } @catch (__unused NSException *exception) {
    }
    return nil;
}

/// The person Instagram already has in memory, or one rebuilt from the stored entry.
/// Rebuilding goes through the user map, which merges onto the canonical instance
/// for a person it already knows.
static id MGSearchLoadUserForEntry(NSDictionary *entry, id session) {
    NSString *pk = MGSearchPinPKForEntry(entry);
    id userMap = MGSearchUserMap(session);
    if (!pk || !userMap)
        return nil;

    SEL lookup = NSSelectorFromString(@"userWithPK:");
    if ([userMap respondsToSelector:lookup]) {
        @try {
            id user = ((id (*)(id, SEL, id))objc_msgSend)(userMap, lookup, pk);
            if (MGSearchStringValue(user, @"username"))
                return user;
        } @catch (__unused NSException *exception) {
        }
    }

    if (![userMap respondsToSelector:@selector(userWithDict:)])
        return nil;
    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithObject:pk forKey:@"pk"];
    for (NSString *key in @[ kMGSearchPinUsernameKey, kMGSearchPinFullNameKey ]) {
        NSString *value = entry[key];
        if ([value isKindOfClass:[NSString class]] && value.length > 0)
            dict[key] = value;
    }
    if (dict[kMGSearchPinUsernameKey] == nil)
        return nil;
    NSString *picture = entry[kMGSearchPinPictureKey];
    NSTimeInterval age = [NSDate date].timeIntervalSince1970 - [entry[kMGSearchPinUpdatedKey] doubleValue];
    if ([picture isKindOfClass:[NSString class]] && picture.length > 0 && age < kMGSearchPinPictureMaxAge)
        dict[kMGSearchPinPictureKey] = picture;
    if ([entry[kMGSearchPinVerifiedKey] boolValue])
        dict[kMGSearchPinVerifiedKey] = @YES;
    @try {
        return [userMap performSelector:@selector(userWithDict:) withObject:dict];
    } @catch (NSException *exception) {
        MGLog(@"General", @"[MartyGram SearchPins] userWithDict: threw: %@", exception);
        return nil;
    }
}

// The user map hands back its canonical instance, which Instagram keeps current in
// place, so a person resolved once is reused instead of rebuilt on every list update.
// Keyed like the pins, so switching accounts starts over.
static NSMutableDictionary<NSString *, id> *MGSearchResolvedUsers;
static NSString *MGSearchResolvedUsersKey;

static id MGSearchUserForEntry(NSDictionary *entry, id session) {
    NSString *pk = MGSearchPinPKForEntry(entry);
    if (!pk)
        return nil;
    NSString *effectiveKey = MGEffectivePreferenceKey(kMGSearchPinnedKey);
    if (!MGSearchResolvedUsers || ![MGSearchResolvedUsersKey isEqualToString:effectiveKey]) {
        MGSearchResolvedUsers = [NSMutableDictionary dictionary];
        MGSearchResolvedUsersKey = [effectiveKey copy];
    }
    id user = MGSearchResolvedUsers[pk];
    if (!user) {
        user = MGSearchLoadUserForEntry(entry, session);
        if (user)
            MGSearchResolvedUsers[pk] = user;
    }
    return user;
}

#pragma mark - Instagram search models

static Class MGSearchResultViewModelClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGSearchViewModels.IGSearchResultViewModel", @"IGSearchResultViewModel");
    });
    return cls;
}

static Class MGSearchHorizontalRecentsClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = MGResolveIGClass(@"IGSearchViewModels.IGSearchRecentSearchesHorizontalViewModel", nil);
    });
    return cls;
}

static NSString *MGSearchClientSectionType(NSString *selectorName, NSString *fallback) {
    Class cls = MGResolveIGClass(@"IGSearchViewModels.IGSearchResultClientSectionType", @"IGSearchResultClientSectionType");
    SEL selector = NSSelectorFromString(selectorName);
    if (cls && [cls respondsToSelector:selector]) {
        @try {
            id value = ((id (*)(id, SEL))objc_msgSend)(cls, selector);
            if ([value isKindOfClass:[NSString class]])
                return value;
        } @catch (__unused NSException *exception) {
        }
    }
    return fallback;
}

/// The section type Instagram stamps on its recent search rows.
static NSString *MGSearchRecentSectionType(void) {
    static NSString *type;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        type = MGSearchClientSectionType(@"recent", @"RECENT");
    });
    return type;
}

/// The section type pinned rows carry. Not the recent one, so Instagram does not
/// treat them as removable history.
static NSString *MGSearchPinnedSectionType(void) {
    static NSString *type;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        type = MGSearchClientSectionType(@"none", @"");
    });
    return type;
}

static BOOL MGSearchIsResultViewModel(id object) {
    Class cls = MGSearchResultViewModelClass();
    return cls && [object isKindOfClass:cls];
}

static BOOL MGSearchIsRecentRow(id object) {
    if (!MGSearchIsResultViewModel(object) || ![object respondsToSelector:@selector(sectionType)])
        return NO;
    id sectionType = ((id (*)(id, SEL))objc_msgSend)(object, @selector(sectionType));
    return [sectionType isKindOfClass:[NSString class]] && [sectionType caseInsensitiveCompare:MGSearchRecentSectionType()] == NSOrderedSame;
}

static BOOL MGSearchIsHorizontalRecents(id object) {
    Class cls = MGSearchHorizontalRecentsClass();
    return cls && [object isKindOfClass:cls];
}

static NSArray *MGSearchHorizontalItems(id viewModel) {
    if (![viewModel respondsToSelector:@selector(items)])
        return nil;
    id items = ((id (*)(id, SEL))objc_msgSend)(viewModel, @selector(items));
    return [items isKindOfClass:[NSArray class]] ? items : nil;
}

#pragma mark - Pinned header

@interface MGSearchPinsHeaderModel : NSObject
@end

@implementation MGSearchPinsHeaderModel

- (id<NSObject>)diffIdentifier {
    return @"mg_search_pins_header";
}

- (BOOL)isEqualToDiffableObject:(id)object {
    return [object isKindOfClass:[MGSearchPinsHeaderModel class]];
}

@end

@interface MGSearchPinsHeaderCell : UICollectionViewCell <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIButton *reorderButton;
@property (nonatomic) BOOL collapsed;
@property (nonatomic, copy) void (^onReorder)(void);
@property (nonatomic, copy) void (^onToggleCollapsed)(void);
@property (nonatomic, copy) void (^onLeaveWindow)(void);
- (void)setReordering:(BOOL)reordering available:(BOOL)available;
- (void)setCollapsed:(BOOL)collapsed count:(NSUInteger)count animated:(BOOL)animated;
@end

@implementation MGSearchPinsHeaderCell

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _titleLabel = [UILabel new];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleCallout weight:UIFontWeightBold] to:_titleLabel];
        _titleLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
        _titleLabel.text = MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_SECTION_TITLE");
        _titleLabel.accessibilityTraits = UIAccessibilityTraitHeader | UIAccessibilityTraitButton;
        [self.contentView addSubview:_titleLabel];

        UIImage *chevron = [MGAssetUtils instagramIconNamed:@"chevron_right" pointSize:12.0];
        _chevronView = [[UIImageView alloc] initWithImage:chevron.imageFlippedForRightToLeftLayoutDirection];
        _chevronView.translatesAutoresizingMaskIntoConstraints = NO;
        _chevronView.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        _chevronView.contentMode = UIViewContentModeCenter;
        [_chevronView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_chevronView setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_chevronView];

        _reorderButton = [UIButton buttonWithType:UIButtonTypeSystem];
        _reorderButton.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold] to:_reorderButton.titleLabel];
        [_reorderButton setTitleColor:[MGUtils MGColor_InstagramBlue] forState:UIControlStateNormal];
        [_reorderButton addTarget:self action:@selector(reorderTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_reorderButton];

        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [_titleLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_chevronView.leadingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor constant:6.0],
            [_chevronView.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
            [_chevronView.trailingAnchor constraintLessThanOrEqualToAnchor:_reorderButton.leadingAnchor constant:-8.0],
            [_reorderButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
            [_reorderButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        ]];

        // The whole header folds the section, apart from the reorder button.
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(headerTapped)];
        tap.delegate = self;
        [self.contentView addGestureRecognizer:tap];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:self.reorderButton];
}

- (void)headerTapped {
    if (self.onToggleCollapsed)
        self.onToggleCollapsed();
}

/// Points the chevron down while the section is open and toward the trailing edge
/// while it is folded. The title carries the pin count in both states, so folding
/// never changes its width and the chevron stays put.
- (void)setCollapsed:(BOOL)collapsed count:(NSUInteger)count animated:(BOOL)animated {
    self.collapsed = collapsed;
    NSString *number = [NSNumberFormatter localizedStringFromNumber:@(count) numberStyle:NSNumberFormatterDecimalStyle];
    self.titleLabel.text = [NSString stringWithFormat:MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_SECTION_TITLE_FORMAT"), number];
    self.titleLabel.accessibilityValue = collapsed ? MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_SECTION_COLLAPSED_ACCESSIBILITY_VALUE")
                                                   : MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_SECTION_EXPANDED_ACCESSIBILITY_VALUE");
    self.reorderButton.userInteractionEnabled = !collapsed;

    // The glyph points right, mirrored to point left in right-to-left layouts, so
    // opening turns it a quarter toward the bottom either way.
    BOOL rightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGAffineTransform transform = collapsed ? CGAffineTransformIdentity : CGAffineTransformMakeRotation(rightToLeft ? -M_PI_2 : M_PI_2);
    void (^apply)(void) = ^{
        self.chevronView.transform = transform;
        self.reorderButton.alpha = collapsed ? 0.0 : 1.0;
    };
    if (!animated) {
        apply();
        return;
    }
    [UIView animateWithDuration:0.4
                          delay:0.0
         usingSpringWithDamping:0.8
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:apply
                     completion:nil];
}

- (void)setReordering:(BOOL)reordering available:(BOOL)available {
    NSString *title = reordering ? MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_REORDER_DONE_BUTTON")
                                 : MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_REORDER_BUTTON");
    [UIView performWithoutAnimation:^{
        [self.reorderButton setTitle:title forState:UIControlStateNormal];
        [self.reorderButton layoutIfNeeded];
    }];
    self.reorderButton.hidden = !reordering && !available;
}

- (void)reorderTapped {
    if (self.onReorder)
        self.onReorder();
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && self.onLeaveWindow)
        self.onLeaveWindow();
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onReorder = nil;
    self.onToggleCollapsed = nil;
    self.onLeaveWindow = nil;
}

@end

static MGSearchPinsHeaderModel *MGSearchPinsHeader(void) {
    static MGSearchPinsHeaderModel *header;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        header = [MGSearchPinsHeaderModel new];
        Protocol *diffable = objc_getProtocol("IGListDiffable");
        if (diffable)
            class_addProtocol([MGSearchPinsHeaderModel class], diffable);
    });
    return header;
}

#pragma mark - Pinned rows

// The row context Instagram used for its recent rows, reused for pinned rows so their
// taps are attributed the same way. Kept from the last list that had recents.
static NSString *MGSearchLastModule;
// The recent rows the last null state hid behind a pin, by pk, so an unpinned
// person's row can take its recent look back before the list moves it.
static NSDictionary<NSString *, id> *MGSearchHiddenRecentRows;
static unsigned long long MGSearchLastSourceType;

id MGSearchPersonRow(id user, NSString *sectionType, NSString *module, unsigned long long sourceType, NSString *identifier, id session) {
    Class dataModelClass = MGResolveIGClass(@"IGSearchViewModels.IGSearchResultDataModel", @"IGSearchResultDataModel");
    Class providerClass = MGResolveIGClass(@"IGSearchDataSources.IGSearchTypeaheadSearchResultViewModelDefaultProvider",
                                            @"IGSearchTypeaheadSearchResultViewModelDefaultProvider");
    if (!dataModelClass || !providerClass || !user || !session)
        return nil;

    static id provider;
    if (![provider isKindOfClass:providerClass])
        provider = [providerClass new];

    @try {
        id dataModel = [[dataModelClass alloc] initWithSearchableItem:user sectionType:sectionType ?: @"" subtitle:nil];
        if (!dataModel)
            return nil;
        SEL current = NSSelectorFromString(@"viewModelWithDataModel:sourceType:userSession:analyticsModule:searchText:isPersisting:identifier:rankToken:");
        SEL legacy = NSSelectorFromString(@"viewModelWithDataModel:sourceType:userSession:analyticsModule:searchText:isPersisting:identifier:");
        id row = nil;
        if ([provider respondsToSelector:current])
            row = ((id (*)(id, SEL, id, unsigned long long, id, id, id, BOOL, id, id))objc_msgSend)(provider, current, dataModel, sourceType, session, module, @"", NO, identifier, @"");
        else if ([provider respondsToSelector:legacy])
            row = ((id (*)(id, SEL, id, unsigned long long, id, id, id, BOOL, id))objc_msgSend)(provider, legacy, dataModel, sourceType, session, module, @"", NO, identifier);
        return MGSearchIsResultViewModel(row) ? row : nil;
    } @catch (NSException *exception) {
        MGLog(@"General", @"[MartyGram Search] building the row for %@ threw: %@", identifier, exception);
        return nil;
    }
}

static id MGSearchRowForUser(id user, NSString *pk, id session) {
    NSString *module = MGSearchLastModule.length > 0 ? MGSearchLastModule : @"blended_search";
    return MGSearchPersonRow(user, MGSearchPinnedSectionType(), module, MGSearchLastSourceType,
                              [@"mg_search_pin_" stringByAppendingString:pk], session);
}

#pragma mark - Null state

// The kinds of search whose null state lists people. A null-state source is created
// for one search type; the type is learned from the first null state that shows a
// recent person and kept, so the pinned section stays once the recents are cleared,
// across launches, without hard-coding Instagram's enum values.
static NSString *const kMGSearchPinsListTypesKey = @"interface_search_pins_list_types";

static NSNumber *MGSearchTypeOfNullStateSource(id source) {
    if (!source)
        return nil;
    // Swift stores the Int-backed search type under its property name, the
    // Objective-C class under the underscored ivar; both are eight bytes.
    for (Class cls = [source class]; cls; cls = class_getSuperclass(cls)) {
        Ivar ivar = class_getInstanceVariable(cls, "searchType") ?: class_getInstanceVariable(cls, "_searchType");
        if (ivar) {
            long long value = *(long long *)((char *)(__bridge void *)source + ivar_getOffset(ivar));
            return @(value);
        }
    }
    return nil;
}

static NSArray<NSNumber *> *MGSearchLearnedListTypes(void) {
    id stored = MGPreferenceObjectForKey(kMGSearchPinsListTypesKey);
    return [stored isKindOfClass:[NSArray class]] ? stored : @[];
}

static void MGSearchLearnListType(NSNumber *type) {
    NSArray<NSNumber *> *known = MGSearchLearnedListTypes();
    if (!type || [known containsObject:type])
        return;
    MGPreferenceSetObject([known arrayByAddingObject:type], kMGSearchPinsListTypesKey);
    MGLog(@"General", @"[MartyGram SearchPins] learned people search type %@", type);
}

/// Rebuilds Instagram's null state with the pinned section above the recent searches
/// and the pinned people taken out of them. `owner` is the null-state source producing
/// the list, nil when the caller already knows the list is the people search.
static NSArray *MGSearchApplyPins(NSArray *models, id owner, BOOL knownEligible) {
    if (!MGSearchPinsEnabled() || ![models isKindOfClass:[NSArray class]])
        return models;
    if ([models containsObject:MGSearchPinsHeader()])
        return models;
    NSArray<NSDictionary *> *entries = MGSearchCachedEntries();
    NSSet<NSString *> *pinnedPKs = MGSearchPinnedPKs(entries);
    NSMutableDictionary<NSString *, NSString *> *pinnedByUsername = [NSMutableDictionary dictionaryWithCapacity:entries.count];
    for (NSDictionary *entry in entries) {
        id username = entry[kMGSearchPinUsernameKey];
        if ([username isKindOfClass:[NSString class]] && [username length] > 0)
            pinnedByUsername[[username lowercaseString]] = MGSearchPinPKForEntry(entry);
    }

    // Pass one: find the recent section and the pinned people in it.
    NSUInteger firstRecentIndex = NSNotFound;
    NSUInteger recentCount = 0;
    BOOL hasRecentPerson = NO;
    NSMutableDictionary<NSString *, id> *recentUsers = [NSMutableDictionary dictionary];
    for (NSUInteger index = 0; index < models.count; index++) {
        id object = models[index];
        NSArray *rows = nil;
        if (MGSearchIsRecentRow(object))
            rows = @[ object ];
        else if (MGSearchIsHorizontalRecents(object))
            rows = MGSearchHorizontalItems(object);
        if (!rows)
            continue;
        if (firstRecentIndex == NSNotFound)
            firstRecentIndex = index;
        for (id row in rows) {
            recentCount++;
            id user = MGSearchUserForViewModel(row);
            NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
            if (!pk)
                continue;
            hasRecentPerson = YES;
            if ([pinnedPKs containsObject:pk])
                recentUsers[pk] = user;
            if ([row respondsToSelector:@selector(module)]) {
                id module = ((id (*)(id, SEL))objc_msgSend)(row, @selector(module));
                if ([module isKindOfClass:[NSString class]] && [module length] > 0)
                    MGSearchLastModule = [module copy];
            }
            if ([row respondsToSelector:@selector(sourceType)])
                MGSearchLastSourceType = ((unsigned long long (*)(id, SEL))objc_msgSend)(row, @selector(sourceType));
        }
    }

    NSNumber *searchType = MGSearchTypeOfNullStateSource(owner);
    if (hasRecentPerson)
        MGSearchLearnListType(searchType);
    BOOL eligible = knownEligible || hasRecentPerson || (searchType && [MGSearchLearnedListTypes() containsObject:searchType]);
    if (!eligible || entries.count == 0)
        return models;

    // Instagram heads its recent rows with a header, the object right before them.
    NSUInteger recentHeaderIndex = NSNotFound;
    if (firstRecentIndex != NSNotFound && firstRecentIndex > 0) {
        id previous = models[firstRecentIndex - 1];
        if (!MGSearchIsResultViewModel(previous) && !MGSearchIsHorizontalRecents(previous))
            recentHeaderIndex = firstRecentIndex - 1;
    }

    // Pass two: drop the pinned people from the recent rows.
    NSUInteger removedCount = 0;
    NSMutableArray *rest = [NSMutableArray arrayWithCapacity:models.count];
    NSMutableDictionary<NSString *, id> *hiddenRows = [NSMutableDictionary dictionary];
    for (id model in models) {
        id object = model;
        if (MGSearchIsRecentRow(object)) {
            NSString *pk = MGSearchPinnedPKForRecentRow(object, pinnedPKs, pinnedByUsername);
            if (pk) {
                // Only a person row can take its recent look back after an unpin.
                if (MGSearchUserForViewModel(object))
                    hiddenRows[pk] = object;
                removedCount++;
                continue;
            }
        } else if (MGSearchIsHorizontalRecents(object) && [object respondsToSelector:@selector(initWithItems:)]) {
            NSArray *items = MGSearchHorizontalItems(object);
            NSMutableArray *kept = [NSMutableArray arrayWithCapacity:items.count];
            for (id item in items) {
                if (MGSearchPinnedPKForRecentRow(item, pinnedPKs, pinnedByUsername))
                    removedCount++;
                else
                    [kept addObject:item];
            }
            if (kept.count != items.count) {
                if (kept.count == 0)
                    continue;
                id rebuilt = [[[object class] alloc] initWithItems:kept];
                if ([object respondsToSelector:@selector(contentOffsetX)] && [rebuilt respondsToSelector:@selector(setContentOffsetX:)]) {
                    double offset = ((double (*)(id, SEL))objc_msgSend)(object, @selector(contentOffsetX));
                    ((void (*)(id, SEL, double))objc_msgSend)(rebuilt, @selector(setContentOffsetX:), offset);
                }
                object = rebuilt ?: object;
            }
        }
        [rest addObject:object];
    }

    MGSearchHiddenRecentRows = [hiddenRows copy];

    // A recent header left with no rows goes too.
    id recentHeader = recentHeaderIndex != NSNotFound ? models[recentHeaderIndex] : nil;
    if (recentHeader && recentCount > 0 && removedCount == recentCount)
        [rest removeObjectIdenticalTo:recentHeader];

    // The pinned rows, in pin order. A folded section shows its header alone, and the
    // pinned people stay out of the recent rows all the same.
    BOOL collapsed = MGSearchPinsCollapsed();
    id session = [MGUtils activeUserSession];
    NSMutableArray *pinnedRows = [NSMutableArray arrayWithCapacity:entries.count];
    NSMutableArray<NSDictionary *> *refreshedEntries = nil;
    for (NSUInteger index = 0; !collapsed && index < entries.count; index++) {
        NSDictionary *entry = entries[index];
        NSString *pk = MGSearchPinPKForEntry(entry);
        id user = recentUsers[pk] ?: MGSearchUserForEntry(entry, session);
        NSDictionary *refreshed = user ? MGSearchRefreshedEntry(entry, user) : nil;
        if (refreshed) {
            if (!refreshedEntries)
                refreshedEntries = [entries mutableCopy];
            refreshedEntries[index] = refreshed;
        }
        id row = MGSearchRowForUser(user, pk, session);
        if (row)
            [pinnedRows addObject:row];
    }
    if (refreshedEntries)
        MGSearchSaveEntries(refreshedEntries);
    static NSInteger lastLoggedRows = -1;
    if (!collapsed && (NSInteger)pinnedRows.count != lastLoggedRows) {
        lastLoggedRows = pinnedRows.count;
        MGLog(@"General", @"[MartyGram SearchPins] %lu of %lu pinned rows built (%lu recent, %lu hidden, owner %@)",
               (unsigned long)pinnedRows.count, (unsigned long)entries.count, (unsigned long)recentCount,
               (unsigned long)removedCount, NSStringFromClass([owner class]));
    }
    if (!collapsed && pinnedRows.count == 0)
        return rest;

    NSUInteger insertionIndex = 0;
    if (recentHeader && [rest indexOfObjectIdenticalTo:recentHeader] != NSNotFound)
        insertionIndex = [rest indexOfObjectIdenticalTo:recentHeader];
    else if (firstRecentIndex != NSNotFound)
        insertionIndex = MIN(firstRecentIndex - (recentHeaderIndex != NSNotFound ? 1 : 0), rest.count);
    [pinnedRows insertObject:MGSearchPinsHeader() atIndex:0];
    [rest insertObjects:pinnedRows atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(insertionIndex, pinnedRows.count)]];
    return rest;
}

#pragma mark - Toggling

/// The search screens a hold pins from: the main search on current builds, and the
/// typeahead with its results list on older ones.
static BOOL MGSearchIsPinnableController(UIViewController *controller) {
    static NSArray<Class> *hosts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<Class> *classes = [NSMutableArray array];
        Class current = MGResolveIGClass(@"IGSearchTypeahead.IGSearchNewTypeaheadViewController", nil);
        Class legacy = objc_getClass("IGSearchTypeaheadViewController");
        if (current)
            [classes addObject:current];
        if (legacy)
            [classes addObject:legacy];
        hosts = [classes copy];
    });
    for (UIViewController *current = controller; current; current = current.parentViewController) {
        for (Class host in hosts) {
            if ([current isKindOfClass:host])
                return YES;
        }
    }
    return NO;
}

// The visible cell a section controller's next dequeue hands back instead of a new
// one, so a build whose cell has no configure method still binds it in place.
static __weak UICollectionViewCell *MGSearchForcedCell;

/// Configures the visible cell showing a person with another row of theirs.
static void MGSearchRebindVisibleCell(IGListAdapter *adapter, NSString *pk, id row) {
    UICollectionView *collectionView = adapter.collectionView;
    SEL configure = NSSelectorFromString(@"configureWithUserSession:viewModel:options:");
    for (UICollectionViewCell *cell in collectionView.visibleCells) {
        if (![cell respondsToSelector:@selector(viewModel)])
            continue;
        id current = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(viewModel));
        if (![[MGUtils pkFromIGUser:MGSearchUserForViewModel(current)] isEqualToString:pk])
            continue;

        void (^bind)(void) = nil;
        Ivar optionsIvar = class_getInstanceVariable([cell class], "options");
        if ([cell respondsToSelector:configure] && optionsIvar) {
            unsigned long long options = *(unsigned long long *)((uint8_t *)(__bridge void *)cell + ivar_getOffset(optionsIvar));
            id session = [MGUtils activeUserSession];
            bind = ^{
                ((void (*)(id, SEL, id, id, unsigned long long))objc_msgSend)(cell, configure, session, row, options);
            };
        } else {
            // Older builds configure the cell inside the section controller's own
            // cellForItemAtIndex:, so run that against the cell on screen.
            NSIndexPath *indexPath = [collectionView indexPathForCell:cell];
            SEL sectionSelector = NSSelectorFromString(@"sectionControllerForSection:");
            if (!indexPath || ![adapter respondsToSelector:sectionSelector])
                return;
            IGListSectionController *sectionController = ((id (*)(id, SEL, NSInteger))objc_msgSend)(adapter, sectionSelector, indexPath.section);
            if (![sectionController respondsToSelector:@selector(didUpdateToObject:)])
                return;
            bind = ^{
                [(id)sectionController didUpdateToObject:row];
                MGSearchForcedCell = cell;
                @try {
                    [sectionController cellForItemAtIndex:indexPath.item];
                } @finally {
                    MGSearchForcedCell = nil;
                }
            };
        }
        [UIView transitionWithView:cell
                          duration:0.25
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                        animations:^{
                            bind();
                            [cell setNeedsLayout];
                            [cell layoutIfNeeded];
                        }
                        completion:nil];
        return;
    }
}

static void MGSearchTogglePin(id user, id adapter) {
    NSString *pk = [MGUtils pkFromIGUser:user];
    if (pk.length == 0)
        return;
    NSMutableArray<NSDictionary *> *entries = [MGSearchPinEntries() mutableCopy];
    NSUInteger existing = [entries indexOfObjectPassingTest:^BOOL(NSDictionary *entry, __unused NSUInteger idx, __unused BOOL *stop) {
        return [MGSearchPinPKForEntry(entry) isEqualToString:pk];
    }];
    BOOL pinned = existing == NSNotFound;
    if (pinned)
        [entries insertObject:MGSearchEntryForUser(user, pk) atIndex:0];
    else
        [entries removeObjectAtIndex:existing];
    MGSearchSaveEntries(entries);

    NSString *username = MGSearchStringValue(user, @"username");
    MGLog(@"General", @"[MartyGram SearchPins] %@ %@", pinned ? @"pinned" : @"unpinned", pk);
    MGNotify(kMGNotificationSearchPin,
              pinned ? MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_TOAST_PINNED") : MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_TOAST_UNPINNED"),
              username.length > 0 ? [@"@" stringByAppendingString:username] : nil,
              pinned ? @"pin_filled" : @"pin_off",
              MGNotificationToneInfo);

    if (![adapter isKindOfClass:objc_getClass("IGListAdapter")])
        return;
    IGListAdapter *listAdapter = adapter;
    // The header is the same list object whatever the pin count, so the list never
    // rebinds it; show or hide its reorder button directly.
    for (UICollectionViewCell *cell in listAdapter.collectionView.visibleCells) {
        if ([cell isKindOfClass:[MGSearchPinsHeaderCell class]]) {
            [(MGSearchPinsHeaderCell *)cell setReordering:NO available:entries.count > 1];
            [(MGSearchPinsHeaderCell *)cell setCollapsed:MGSearchPinsCollapsed() count:entries.count animated:NO];
        }
    }
    // A row moving between Recent and Pinned keeps its diff identity, so the list
    // slides the same cell over without binding the new row, and the remove-from-
    // history button would keep its old state. Bind the row the cell is about to
    // show now, fading over the slide.
    // A person pinned into a folded section leaves the list instead.
    id row = nil;
    if (!pinned)
        row = MGSearchHiddenRecentRows[pk];
    else if (!MGSearchPinsCollapsed())
        row = MGSearchRowForUser(user, pk, [MGUtils activeUserSession]);
    if (row)
        MGSearchRebindVisibleCell(listAdapter, pk, row);
    [listAdapter performUpdatesAnimated:YES completion:nil];
}

#pragma mark - Pin gesture

static const void *kMGSearchPinGestureKey = &kMGSearchPinGestureKey;


// Instagram's search rows have no hold action of their own on current builds: the
// cell reports touches and button taps only. So the hold is recognised on the list.
@interface MGSearchPinGestureTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UICollectionView *collectionView;
@property (nonatomic, weak) id adapter;
/// Reorder mode, entered from the pinned header: a hold drags a pinned row
/// instead of unpinning it.
@property (nonatomic) BOOL reordering;
@property (nonatomic) BOOL dragging;
@property (nonatomic) BOOL scrollWasEnabled;
@property (nonatomic, copy) NSString *dragPK;
@property (nonatomic, strong) UIView *dragSnapshot;
@property (nonatomic) CGFloat dragOffsetY;
/// The pinned rows as they stood when the drag began, as [pk, frame, cell]; the
/// list is left alone until the drop, so these stay true throughout.
@property (nonatomic, copy) NSArray<NSArray *> *dragSlots;
@property (nonatomic) NSUInteger dragFromIndex;
@property (nonatomic) NSUInteger dragToIndex;
@end

/// Whether a list object is one of the pinned rows, not a recent row of a pinned person.
static BOOL MGSearchIsPinnedRow(id object) {
    if (!MGSearchIsResultViewModel(object) || MGSearchIsRecentRow(object))
        return NO;
    NSString *pk = [MGUtils pkFromIGUser:MGSearchUserForViewModel(object)];
    return pk && [MGSearchPinnedPKs(MGSearchCachedEntries()) containsObject:pk];
}

#pragma mark - Reorder grabber

static const void *kMGSearchGrabberKey = &kMGSearchGrabberKey;
static const CGFloat kMGSearchGrabberBoxSize = 32.0;
static const CGFloat kMGSearchGrabberGlyphSize = 12.0;
// The trailing inset of Instagram's remove-from-history button on a recent row,
// measured from one on screen so the grabber takes exactly its place.
static CGFloat MGSearchDismissTrailingInset = -1.0;

static UIView *MGSearchFindDismissButton(UIView *view, UIView *cell) {
    for (UIView *subview in view.subviews) {
        if (!subview.hidden && subview.alpha > 0.01 && [NSStringFromClass([subview class]) containsString:@"TapButton"]) {
            CGRect frame = [subview convertRect:subview.bounds toView:cell];
            if (frame.size.width > 0.0 && frame.size.width <= 44.0 && CGRectGetMinX(frame) > CGRectGetWidth(cell.bounds) / 2.0)
                return subview;
        }
        UIView *found = MGSearchFindDismissButton(subview, cell);
        if (found)
            return found;
    }
    return nil;
}

static void MGSearchMeasureDismissButton(UICollectionViewCell *cell) {
    if (MGSearchDismissTrailingInset >= 0.0)
        return;
    UIView *button = MGSearchFindDismissButton(cell.contentView, cell);
    if (!button)
        return;
    CGRect frame = [button convertRect:button.bounds toView:cell];
    // The grabber's box is centred where the button's is.
    MGSearchDismissTrailingInset = MAX(0.0, CGRectGetWidth(cell.bounds) - CGRectGetMidX(frame) - kMGSearchGrabberBoxSize / 2.0);
}

static void MGSearchSetGrabberShown(UICollectionViewCell *cell, BOOL shown, BOOL animated) {
    UIImageView *grabber = objc_getAssociatedObject(cell, kMGSearchGrabberKey);
    if (!shown && !grabber)
        return;
    if (!grabber) {
        grabber = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"hamburger" pointSize:kMGSearchGrabberGlyphSize]];
        grabber.contentMode = UIViewContentModeCenter;
        grabber.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        grabber.userInteractionEnabled = NO;
        grabber.isAccessibilityElement = NO;
        grabber.alpha = 0.0;
        grabber.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        objc_setAssociatedObject(cell, kMGSearchGrabberKey, grabber, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (shown) {
        CGFloat inset = MGSearchDismissTrailingInset >= 0.0 ? MGSearchDismissTrailingInset : 8.0;
        CGRect bounds = cell.contentView.bounds;
        grabber.frame = CGRectMake(CGRectGetWidth(bounds) - inset - kMGSearchGrabberBoxSize,
                                   (CGRectGetHeight(bounds) - kMGSearchGrabberBoxSize) / 2.0, kMGSearchGrabberBoxSize,
                                   kMGSearchGrabberBoxSize);
        if (grabber.superview != cell.contentView)
            [cell.contentView addSubview:grabber];
        [cell.contentView bringSubviewToFront:grabber];
    }
    // A row being reordered opens nothing when tapped. The drag hold lives on the list,
    // so it still sees touches on the row.
    cell.userInteractionEnabled = !shown;
    CGFloat alpha = shown ? 1.0 : 0.0;
    if (grabber.alpha == alpha)
        return;
    if (animated)
        [UIView animateWithDuration:0.2
                         animations:^{
                             grabber.alpha = alpha;
                         }];
    else
        grabber.alpha = alpha;
}

@implementation MGSearchPinGestureTarget

- (void)setReordering:(BOOL)reordering {
    _reordering = reordering;
    [self updateGrabbersAnimated:YES];
}

/// Shows the grabber on the pinned rows on screen while reordering, and hides it
/// everywhere else.
- (void)updateGrabbersAnimated:(BOOL)animated {
    UICollectionView *collectionView = self.collectionView;
    NSArray<UICollectionViewCell *> *cells = collectionView.visibleCells;
    for (UICollectionViewCell *cell in cells) {
        NSIndexPath *indexPath = [collectionView indexPathForCell:cell];
        if (indexPath && MGSearchIsRecentRow([self objectAtSection:indexPath.section]))
            MGSearchMeasureDismissButton(cell);
    }
    for (UICollectionViewCell *cell in cells) {
        NSIndexPath *indexPath = [collectionView indexPathForCell:cell];
        BOOL shown = self.reordering && indexPath && MGSearchIsPinnedRow([self objectAtSection:indexPath.section]);
        MGSearchSetGrabberShown(cell, shown, animated);
    }
}

- (id)objectAtSection:(NSInteger)section {
    id adapter = self.adapter;
    if (![adapter respondsToSelector:@selector(objectAtSection:)])
        return nil;
    @try {
        return ((id (*)(id, SEL, NSInteger))objc_msgSend)(adapter, @selector(objectAtSection:), section);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

- (NSIndexPath *)pinnedIndexPathForRecognizer:(UIGestureRecognizer *)recognizer {
    UICollectionView *collectionView = self.collectionView;
    NSIndexPath *indexPath = [collectionView indexPathForItemAtPoint:[recognizer locationInView:collectionView]];
    return indexPath && MGSearchIsPinnedRow([self objectAtSection:indexPath.section]) ? indexPath : nil;
}

- (NSString *)pkAtSection:(NSInteger)section {
    id object = [self objectAtSection:section];
    return MGSearchIsPinnedRow(object) ? [MGUtils pkFromIGUser:MGSearchUserForViewModel(object)] : nil;
}

/// The pinned rows in list order, as [pk, frame, cell or NSNull].
- (NSArray<NSArray *> *)pinnedSlots {
    UICollectionView *collectionView = self.collectionView;
    NSMutableArray<NSArray *> *slots = [NSMutableArray array];
    for (NSInteger section = 0; section < collectionView.numberOfSections; section++) {
        NSString *pk = [self pkAtSection:section];
        if (!pk || [collectionView numberOfItemsInSection:section] == 0)
            continue;
        NSIndexPath *indexPath = [NSIndexPath indexPathForItem:0 inSection:section];
        UICollectionViewLayoutAttributes *attributes = [collectionView layoutAttributesForItemAtIndexPath:indexPath];
        if (attributes)
            [slots addObject:@[ pk, [NSValue valueWithCGRect:attributes.frame], [collectionView cellForItemAtIndexPath:indexPath] ?: NSNull.null ]];
    }
    return slots;
}

/// Slides the rows between where the dragged row started and where it would land
/// into the gap it leaves, the way a native reorder previews the drop.
- (void)layoutDragPreview {
    NSArray<NSArray *> *slots = self.dragSlots;
    NSUInteger from = self.dragFromIndex, to = self.dragToIndex;
    [UIView animateWithDuration:0.2
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         for (NSUInteger index = 0; index < slots.count; index++) {
                             UICollectionViewCell *cell = slots[index][2];
                             if (![cell isKindOfClass:[UICollectionViewCell class]] || index == from)
                                 continue;
                             NSInteger neighbour = index;
                             if (from < to && index > from && index <= to)
                                 neighbour = index - 1;
                             else if (from > to && index >= to && index < from)
                                 neighbour = index + 1;
                             CGFloat shift = CGRectGetMinY([slots[neighbour][1] CGRectValue]) - CGRectGetMinY([slots[index][1] CGRectValue]);
                             cell.transform = CGAffineTransformMakeTranslation(0.0, shift);
                         }
                     }
                     completion:nil];
}

/// Puts every cell of the list back to normal, including any the drag touched that
/// have since gone to the reuse pool.
- (void)resetDraggedCells {
    for (UIView *view in self.collectionView.subviews) {
        if (![view isKindOfClass:[UICollectionViewCell class]])
            continue;
        view.transform = CGAffineTransformIdentity;
        view.alpha = 1.0;
    }
}

- (void)finishDragCommitting:(BOOL)commit {
    UICollectionView *collectionView = self.collectionView;
    NSArray<NSArray *> *slots = self.dragSlots;
    NSUInteger from = self.dragFromIndex;
    NSUInteger to = commit ? self.dragToIndex : from;
    UIView *snapshot = self.dragSnapshot;
    NSString *pk = self.dragPK;
    self.dragging = NO;
    self.dragSnapshot = nil;
    self.dragPK = nil;
    self.dragSlots = nil;
    collectionView.scrollEnabled = self.scrollWasEnabled;
    if (!commit) {
        self.dragToIndex = from;
        self.dragSlots = slots;
        [self layoutDragPreview];
        self.dragSlots = nil;
    }

    CGRect landing = to < slots.count ? [slots[to][1] CGRectValue] : snapshot.frame;
    __weak __typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.2
        animations:^{
            snapshot.transform = CGAffineTransformIdentity;
            snapshot.frame = landing;
            snapshot.layer.shadowOpacity = 0.0;
        }
        completion:^(__unused BOOL finished) {
            __strong __typeof(weakSelf) strongSelf = weakSelf;
            if (commit && to != from && to < slots.count)
                [strongSelf savePK:pk beforeOrAfterPK:slots[to][0] movingDown:to > from];
            void (^cleanUp)(void) = ^{
                [UIView performWithoutAnimation:^{
                    [strongSelf resetDraggedCells];
                }];
                [snapshot removeFromSuperview];
            };
            id adapter = strongSelf.adapter;
            if (!commit || to == from || ![adapter isKindOfClass:objc_getClass("IGListAdapter")]) {
                cleanUp();
                return;
            }
            // The saved order already matches what is on screen, so the list update runs
            // without animation, and the drag visuals stay until it has landed so the
            // old order never shows for a frame.
            [(IGListAdapter *)adapter performUpdatesAnimated:NO
                                                  completion:^(__unused BOOL updated) {
                                                      cleanUp();
                                                  }];
        }];
}

/// Moves the dragged pin to the position the pin it was dropped on held.
- (void)savePK:(NSString *)pk beforeOrAfterPK:(NSString *)targetPK movingDown:(BOOL)movingDown {
    NSMutableArray<NSDictionary *> *entries = [MGSearchPinEntries() mutableCopy];
    NSUInteger from = [entries indexOfObjectPassingTest:^BOOL(NSDictionary *entry, __unused NSUInteger idx, __unused BOOL *stop) {
        return [MGSearchPinPKForEntry(entry) isEqualToString:pk];
    }];
    if (from == NSNotFound)
        return;
    NSDictionary *entry = entries[from];
    [entries removeObjectAtIndex:from];
    NSUInteger target = [entries indexOfObjectPassingTest:^BOOL(NSDictionary *candidate, __unused NSUInteger idx, __unused BOOL *stop) {
        return [MGSearchPinPKForEntry(candidate) isEqualToString:targetPK];
    }];
    if (target == NSNotFound)
        return;
    [entries insertObject:entry atIndex:movingDown ? target + 1 : target];
    MGSearchSaveEntries(entries);
    MGLog(@"General", @"[MartyGram SearchPins] reordered pins, %@ moved", pk);
}

- (void)handleDrag:(UILongPressGestureRecognizer *)recognizer {
    UICollectionView *collectionView = self.collectionView;
    CGPoint location = [recognizer locationInView:collectionView];
    switch (recognizer.state) {
        case UIGestureRecognizerStateBegan: {
            NSIndexPath *indexPath = [self pinnedIndexPathForRecognizer:recognizer];
            NSString *pk = indexPath ? [self pkAtSection:indexPath.section] : nil;
            NSArray<NSArray *> *slots = [self pinnedSlots];
            NSUInteger from = [slots indexOfObjectPassingTest:^BOOL(NSArray *slot, __unused NSUInteger idx, __unused BOOL *stop) {
                return [slot[0] isEqualToString:pk];
            }];
            UICollectionViewCell *cell = from != NSNotFound ? slots[from][2] : nil;
            // Rows take no touches while reordering, so the held row is drawn in its own
            // pressed state for the lift, the way a touch used to show it.
            BOOL isCell = [cell isKindOfClass:[UICollectionViewCell class]];
            if (isCell)
                cell.highlighted = YES;
            UIView *snapshot = isCell ? [cell snapshotViewAfterScreenUpdates:YES] : nil;
            if (isCell)
                cell.highlighted = NO;
            if (!snapshot)
                return;
            snapshot.frame = cell.frame;
            self.dragging = YES;
            self.dragPK = pk;
            self.dragSlots = slots;
            self.dragFromIndex = from;
            self.dragToIndex = from;
            self.dragOffsetY = location.y - cell.center.y;
            self.scrollWasEnabled = collectionView.scrollEnabled;
            collectionView.scrollEnabled = NO;

            snapshot.layer.shadowColor = UIColor.blackColor.CGColor;
            snapshot.layer.shadowOpacity = 0.18;
            snapshot.layer.shadowRadius = 10.0;
            snapshot.layer.shadowOffset = CGSizeMake(0.0, 4.0);
            [collectionView addSubview:snapshot];
            self.dragSnapshot = snapshot;
            cell.alpha = 0.0;
            [UIView animateWithDuration:0.2
                             animations:^{
                                 snapshot.transform = CGAffineTransformMakeScale(1.03, 1.03);
                             }];
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            NSArray<NSArray *> *slots = self.dragSlots;
            if (!self.dragging || slots.count == 0)
                return;
            // The snapshot stays between the first and last pinned rows.
            CGFloat minY = CGRectGetMidY([slots.firstObject[1] CGRectValue]);
            CGFloat maxY = CGRectGetMidY([slots.lastObject[1] CGRectValue]);
            CGFloat centerY = MIN(MAX(location.y - self.dragOffsetY, minY), maxY);
            self.dragSnapshot.center = CGPointMake(self.dragSnapshot.center.x, centerY);
            [collectionView bringSubviewToFront:self.dragSnapshot];

            NSUInteger target = self.dragToIndex;
            CGFloat bestDistance = CGFLOAT_MAX;
            for (NSUInteger index = 0; index < slots.count; index++) {
                CGFloat distance = fabs(CGRectGetMidY([slots[index][1] CGRectValue]) - centerY);
                if (distance < bestDistance) {
                    bestDistance = distance;
                    target = index;
                }
            }
            if (target != self.dragToIndex) {
                self.dragToIndex = target;
                [self layoutDragPreview];
                [[UISelectionFeedbackGenerator new] selectionChanged];
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
            if (self.dragging)
                [self finishDragCommitting:YES];
            break;
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            if (self.dragging)
                [self finishDragCommitting:NO];
            break;
        default:
            break;
    }
}

- (id)userForRecognizer:(UIGestureRecognizer *)recognizer {
    UICollectionView *collectionView = self.collectionView;
    NSIndexPath *indexPath = [collectionView indexPathForItemAtPoint:[recognizer locationInView:collectionView]];
    if (!indexPath)
        return nil;
    id object = [self objectAtSection:indexPath.section];
    return MGSearchIsResultViewModel(object) ? MGSearchUserForViewModel(object) : nil;
}

/// Whether a press lands on a part of a row that answers a hold itself, such as
/// the profile picture of someone with a story, which opens a preview. Only views
/// well inside the row count, so a hold handled by the whole row still pins.
- (BOOL)pressHasOwnHoldAction:(UIGestureRecognizer *)recognizer {
    UICollectionView *collectionView = self.collectionView;
    CGPoint location = [recognizer locationInView:collectionView];
    NSIndexPath *indexPath = [collectionView indexPathForItemAtPoint:location];
    UICollectionViewCell *cell = indexPath ? [collectionView cellForItemAtIndexPath:indexPath] : nil;
    if (!cell)
        return NO;
    UIView *hit = [cell hitTest:[cell convertPoint:location fromView:collectionView] withEvent:nil];
    for (UIView *view = hit; view && view != cell; view = view.superview) {
        BOOL holds = NO;
        for (UIGestureRecognizer *other in view.gestureRecognizers) {
            if (other != recognizer && other.enabled && [other isKindOfClass:[UILongPressGestureRecognizer class]])
                holds = YES;
        }
        for (id<UIInteraction> interaction in view.interactions) {
            if ([interaction isKindOfClass:[UIContextMenuInteraction class]])
                holds = YES;
        }
        if (holds && CGRectGetWidth(view.bounds) < CGRectGetWidth(cell.bounds) * 0.5)
            return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (!MGSearchPinsEnabled())
        return NO;
    if (self.reordering)
        return [self pinnedIndexPathForRecognizer:recognizer] != nil;
    return [self userForRecognizer:recognizer] != nil && ![self pressHasOwnHoldAction:recognizer];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    // Scrolling keeps working; a press that starts moving fails on its own allowance.
    // A drag owns the touch.
    return !self.reordering;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (self.reordering || self.dragging) {
        [self handleDrag:recognizer];
        return;
    }
    if (recognizer.state != UIGestureRecognizerStateBegan)
        return;
    id user = [self userForRecognizer:recognizer];
    if (user)
        MGSearchTogglePin(user, self.adapter);
}

@end

/// The pin gesture state of the list a section controller's context drives.
static MGSearchPinGestureTarget *MGSearchPinTargetForContext(id context) {
    if (![context respondsToSelector:@selector(collectionView)])
        return nil;
    UICollectionView *collectionView = ((id (*)(id, SEL))objc_msgSend)(context, @selector(collectionView));
    return collectionView ? objc_getAssociatedObject(collectionView, kMGSearchPinGestureKey) : nil;
}

/// Attaches the pin hold to the list a search list adapter drives. Reached through
/// the adapter rather than the screen, since the screen hosting the main search
/// differs between builds while its list data source does not.
static void MGSearchAttachPinGesture(id adapter) {
    if (![adapter respondsToSelector:@selector(collectionView)])
        return;
    UICollectionView *collectionView = ((id (*)(id, SEL))objc_msgSend)(adapter, @selector(collectionView));
    if (![collectionView isKindOfClass:[UICollectionView class]] || objc_getAssociatedObject(collectionView, kMGSearchPinGestureKey))
        return;
    MGSearchPinGestureTarget *target = [MGSearchPinGestureTarget new];
    target.collectionView = collectionView;
    target.adapter = adapter;
    UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:target
                                                                                            action:@selector(handleLongPress:)];
    recognizer.delegate = target;
    // A little quicker than the system hold, for pinning and dragging alike.
    recognizer.minimumPressDuration = 0.4;
    // The press that pins must not also land as a tap and open the profile.
    recognizer.cancelsTouchesInView = YES;
    [collectionView addGestureRecognizer:recognizer];
    // The recogniser holds its target weakly; the list keeps both alive.
    objc_setAssociatedObject(collectionView, kMGSearchPinGestureKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGLog(@"General", @"[MartyGram SearchPins] pin gesture attached to %@", NSStringFromClass([collectionView class]));
}

#pragma mark - Hooks

@interface MGSearchPinsHeaderSectionController : IGListSectionController
@end

// The list runs one update at a time and plays a second one only after the first
// finishes, so a tap while the rows still move would leave them behind the chevron.
// Taps wait for the rows; the cap keeps the header usable if the list never reports back.
static CFAbsoluteTime MGSearchFoldBusyUntil;
static const CFTimeInterval kMGSearchFoldMaxWait = 1.0;

%subclass MGSearchPinsHeaderSectionController : IGListSectionController

- (NSInteger)numberOfItems {
    return 1;
}

- (CGSize)sizeForItemAtIndex:(NSInteger)index {
    return CGSizeMake(self.collectionContext.containerSize.width, 44.0);
}

- (UICollectionViewCell *)cellForItemAtIndex:(NSInteger)index {
    MGSearchPinsHeaderCell *cell = [self.collectionContext dequeueReusableCellOfClass:[MGSearchPinsHeaderCell class]
                                                                  forSectionController:self
                                                                               atIndex:index];
    MGSearchPinGestureTarget *target = MGSearchPinTargetForContext(self.collectionContext);
    BOOL available = target && MGSearchCachedEntries().count > 1;
    [cell setReordering:target.reordering available:available];
    [cell setCollapsed:MGSearchPinsCollapsed() count:MGSearchCachedEntries().count animated:NO];
    __weak MGSearchPinsHeaderCell *weakCell = cell;
    cell.onReorder = ^{
        target.reordering = !target.reordering;
        [weakCell setReordering:target.reordering available:MGSearchCachedEntries().count > 1];
    };
    id adapter = target.adapter ?: self.collectionContext;
    cell.onToggleCollapsed = ^{
        if (target.dragging || ![adapter isKindOfClass:objc_getClass("IGListAdapter")])
            return;
        if (CFAbsoluteTimeGetCurrent() < MGSearchFoldBusyUntil)
            return;
        MGSearchFoldBusyUntil = CFAbsoluteTimeGetCurrent() + kMGSearchFoldMaxWait;
        BOOL collapsed = !MGSearchPinsCollapsed();
        MGPreferenceSetObject(@(collapsed), kMGSearchPinsCollapsedKey);
        if (collapsed)
            target.reordering = NO;
        NSUInteger count = MGSearchCachedEntries().count;
        [weakCell setReordering:NO available:count > 1];
        [weakCell setCollapsed:collapsed count:count animated:YES];
        [(IGListAdapter *)adapter performUpdatesAnimated:YES
                                              completion:^(__unused BOOL finished) {
                                                  MGSearchFoldBusyUntil = 0;
                                              }];
    };
    // Leaving the screen ends reorder mode, so the next visit starts out normal.
    cell.onLeaveWindow = ^{
        if (!target.dragging)
            target.reordering = NO;
    };
    return cell;
}

- (BOOL)shouldSelectItemAtIndex:(NSInteger)index {
    return NO;
}

%end

// Rows bound while reordering, scrolled in or rebuilt, get the grabber as well.
static id (*orig_resultCellForItem)(id, SEL, NSInteger);
static id replaced_resultCellForItem(id self, SEL _cmd, NSInteger index) {
    UICollectionViewCell *cell = orig_resultCellForItem(self, _cmd, index);
    if (![cell isKindOfClass:[UICollectionViewCell class]] || (!objc_getAssociatedObject(cell, kMGSearchGrabberKey) && !MGSearchPinsEnabled()))
        return cell;
    IGListSectionController *sectionController = self;
    MGSearchPinGestureTarget *target = MGSearchPinTargetForContext(sectionController.collectionContext);
    BOOL shown = NO;
    if (target.reordering && [(id)target.adapter respondsToSelector:@selector(objectForSectionController:)]) {
        id object = ((id (*)(id, SEL, id))objc_msgSend)(target.adapter, @selector(objectForSectionController:), self);
        shown = MGSearchIsPinnedRow(object);
    }
    MGSearchSetGrabberShown(cell, shown, NO);
    return cell;
}

static id MGSearchSectionControllerForObject(id object) {
    if (![object isKindOfClass:[MGSearchPinsHeaderModel class]])
        return nil;
    return [%c(MGSearchPinsHeaderSectionController) new];
}

static id (*orig_listKitSectionControllerForObject)(id, SEL, id, id);
static id replaced_listKitSectionControllerForObject(id self, SEL _cmd, id adapter, id object) {
    if (MGSearchPinsEnabled())
        MGSearchAttachPinGesture(adapter);
    return MGSearchSectionControllerForObject(object) ?: orig_listKitSectionControllerForObject(self, _cmd, adapter, object);
}

static id (*orig_typeaheadSectionControllerForObject)(id, SEL, id, id);
static id replaced_typeaheadSectionControllerForObject(id self, SEL _cmd, id adapter, id object) {
    if (MGSearchPinsEnabled())
        MGSearchAttachPinGesture(adapter);
    return MGSearchSectionControllerForObject(object) ?: orig_typeaheadSectionControllerForObject(self, _cmd, adapter, object);
}

/// Whether a search screen's field is empty, which is when its list is the null state.
static BOOL MGSearchFieldIsEmpty(id controller) {
    if (![controller respondsToSelector:@selector(searchBarWithCancel)])
        return NO;
    IGSearchBarWithCancel *bar = ((id (*)(id, SEL))objc_msgSend)(controller, @selector(searchBarWithCancel));
    NSString *text = [bar respondsToSelector:@selector(searchBar)] ? bar.searchBar.text : nil;
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0;
}

/// Logs once per launch which path first added the pins, since Instagram serves
/// the search list through different paths per account.
static void MGSearchNoteApplyPath(NSString *path) {
    static NSMutableSet<NSString *> *seen;
    if (!seen)
        seen = [NSMutableSet set];
    if ([seen containsObject:path])
        return;
    [seen addObject:path];
    MGLog(@"General", @"[MartyGram SearchPins] null state via %@", path);
}

// Older builds, where the main search's null state comes straight from here.
static id (*orig_nullStateModels)(id, SEL);
static id replaced_nullStateModels(id self, SEL _cmd) {
    if (MGSearchPinsEnabled())
        MGSearchNoteApplyPath(@"nullStateModels");
    return MGSearchApplyPins(orig_nullStateModels(self, _cmd), self, NO);
}

// Current builds call the null-state source natively from Swift, past any hook on it,
// but the list itself asks the search screen through Objective-C. An empty search
// field is the null state.
static id (*orig_typeaheadViewModels)(id, SEL, id);
static id replaced_typeaheadViewModels(id self, SEL _cmd, id dataSource) {
    id models = orig_typeaheadViewModels(self, _cmd, dataSource);
    if (!MGSearchPinsEnabled() || !MGSearchFieldIsEmpty(self))
        return models;
    MGSearchNoteApplyPath(@"viewModelsForSearchListKitDataSource");
    return MGSearchApplyPins(models, nil, YES);
}

// On some accounts the search screen is the list's data source itself and builds
// the null state without going through either path above.
static id (*orig_typeaheadObjects)(id, SEL, id);
static id replaced_typeaheadObjects(id self, SEL _cmd, id adapter) {
    id models = orig_typeaheadObjects(self, _cmd, adapter);
    if (!MGSearchPinsEnabled() || !MGSearchFieldIsEmpty(self))
        return models;
    MGSearchNoteApplyPath(@"objectsForListAdapter");
    return MGSearchApplyPins(models, nil, YES);
}

// Builds that still report a hold on a row through here leave it to the pin gesture,
// so one press never toggles twice.
static void (*orig_searchRowLongPress)(id, SEL, id, id);
static void replaced_searchRowLongPress(id self, SEL _cmd, id cell, id viewModel) {
    if (MGSearchPinsEnabled() && [self isKindOfClass:objc_getClass("IGListSectionController")]) {
        IGListSectionController *sectionController = self;
        if (MGSearchUserForViewModel(viewModel) && MGSearchIsPinnableController(sectionController.viewController))
            return;
    }
    orig_searchRowLongPress(self, _cmd, cell, viewModel);
}

static id (*orig_adapterDequeueCell)(id, SEL, Class, id, NSInteger);
static id replaced_adapterDequeueCell(id self, SEL _cmd, Class cellClass, id sectionController, NSInteger index) {
    UICollectionViewCell *forced = MGSearchForcedCell;
    if (forced && [forced isKindOfClass:cellClass])
        return forced;
    return orig_adapterDequeueCell(self, _cmd, cellClass, sectionController, index);
}

#pragma mark - Recent search clicks

// Opening a person from search reports the click to the server, which then brings
// them back in later recent lists (as the person, or as an account keyword for them).
// The report keeps its request but loses the person, so it still completes through
// its own callbacks and the server has nobody to add. It is caught at the network
// layer because the search screen does not report through any hookable method.

static BOOL MGSearchIsPinnedPK(NSString *pk) {
    // Read straight from the store: requests start on any thread, and the list cache
    // belongs to the main thread.
    return pk.length > 0 && MGSearchPinsEnabled() && [MGSearchPinnedPKs(MGSearchPinEntries()) containsObject:pk];
}

// Without the trailing slash, which -[NSURL path] drops.
static NSString *const kMGSearchRecentClickPath = @"/fbsearch/register_recent_search_click";

static NSData *MGSearchStrippedClickBody(NSData *body) {
    if (body.length == 0 || body.length > 16 * 1024)
        return nil;
    NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    if (text.length == 0)
        return nil;

    NSArray<NSString *> *pairs = [text componentsSeparatedByString:@"&"];
    NSString *entityType = nil, *entityID = nil;
    for (NSString *pair in pairs) {
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location == NSNotFound)
            continue;
        NSString *name = [pair substringToIndex:equals.location];
        NSString *value = [[pair substringFromIndex:NSMaxRange(equals)] stringByRemovingPercentEncoding];
        if ([name isEqualToString:@"entity_type"])
            entityType = value;
        else if ([name isEqualToString:@"entity_id"])
            entityID = value;
    }
    if (![entityType isEqualToString:@"user"] || !MGSearchIsPinnedPK(entityID))
        return nil;

    NSMutableArray<NSString *> *kept = [NSMutableArray arrayWithCapacity:pairs.count];
    for (NSString *pair in pairs) {
        if (![pair hasPrefix:@"entity_"])
            [kept addObject:pair];
    }
    return [[kept componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
}

static id (*orig_networkStartRequest)(id, SEL, id, id, id);
static id replaced_networkStartRequest(id self, SEL _cmd, id request, id policy, id callbacks) {
    @try {
        id url = request ? [request valueForKey:@"URL"] : nil;
        if ([url isKindOfClass:[NSString class]])
            url = [NSURL URLWithString:url];
        if ([url isKindOfClass:[NSURL class]] && [[(NSURL *)url path] hasSuffix:kMGSearchRecentClickPath]) {
            id body = [request valueForKey:@"body"];
            NSData *data = [body respondsToSelector:@selector(dataBodyData)] ? [body valueForKey:@"dataBodyData"] : nil;
            NSData *stripped = [data isKindOfClass:[NSData class]] ? MGSearchStrippedClickBody(data) : nil;
            if (stripped && [body respondsToSelector:@selector(setDataBodyData:)]) {
                [body setValue:stripped forKey:@"dataBodyData"];
                MGLog(@"General", @"[MartyGram SearchPins] kept a pinned person out of the recent searches");
            }
        }
    } @catch (NSException *exception) {
        MGLog(@"General", @"[MartyGram SearchPins] reading a recent search click threw: %@", exception);
    }
    return orig_networkStartRequest(self, _cmd, request, policy, callbacks);
}

static BOOL MGSearchHook(Class cls, NSString *selectorName, IMP replacement, IMP *original) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls || !class_getInstanceMethod(cls, selector))
        return NO;
    MSHookMessageEx(cls, selector, replacement, original);
    return YES;
}

// Installed unconditionally: the toggle and the pins are per account, so both are
// read at call time instead of deciding the install.
void MGInstallSearchPinsHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!objc_getClass("IGListSectionController"))
            return;
        %init;

        Class listKit = MGResolveIGClass(@"IGGenericSearch.IGSearchListKitDataSource", @"IGSearchListKitDataSource");
        Class nullState = MGResolveIGClass(@"IGGenericSearch.IGSearchNullStateDataSource", @"IGSearchNullStateDataSource");
        Class typeahead = MGResolveIGClass(@"IGSearchTypeahead.IGSearchNewTypeaheadViewController", nil);
        Class resultSection = MGResolveIGClass(@"IGSearchViewCells.IGSearchResultSectionController", @"IGSearchResultSectionController");

        BOOL listKitHooked = MGSearchHook(listKit, @"listAdapter:sectionControllerForObject:",
                                           (IMP)replaced_listKitSectionControllerForObject, (IMP *)&orig_listKitSectionControllerForObject);
        BOOL typeaheadSectionsHooked = MGSearchHook(typeahead, @"listAdapter:sectionControllerForObject:",
                                                     (IMP)replaced_typeaheadSectionControllerForObject, (IMP *)&orig_typeaheadSectionControllerForObject);
        // Rows are only added where a section controller can be handed out for the header.
        BOOL nullStateHooked = NO, typeaheadModelsHooked = NO, typeaheadObjectsHooked = NO;
        if (listKitHooked || typeaheadSectionsHooked) {
            nullStateHooked = MGSearchHook(nullState, @"nullStateModels", (IMP)replaced_nullStateModels, (IMP *)&orig_nullStateModels);
            typeaheadModelsHooked = MGSearchHook(typeahead, @"viewModelsForSearchListKitDataSource:",
                                                  (IMP)replaced_typeaheadViewModels, (IMP *)&orig_typeaheadViewModels);
            typeaheadObjectsHooked = MGSearchHook(typeahead, @"objectsForListAdapter:", (IMP)replaced_typeaheadObjects, (IMP *)&orig_typeaheadObjects);
        }
        MGSearchHook(objc_getClass("IGListAdapter"), @"dequeueReusableCellOfClass:forSectionController:atIndex:",
                      (IMP)replaced_adapterDequeueCell, (IMP *)&orig_adapterDequeueCell);
        MGSearchHook(resultSection, @"cellForItemAtIndex:", (IMP)replaced_resultCellForItem, (IMP *)&orig_resultCellForItem);
        BOOL longPressHooked = MGSearchHook(resultSection, @"searchCollectionViewCellDidLongPressCell:viewModel:",
                                             (IMP)replaced_searchRowLongPress, (IMP *)&orig_searchRowLongPress);
        BOOL clickHooked = MGSearchHook(objc_getClass("IGTigonNetworkLayer"), @"startRequest:policy:callbacks:",
                                         (IMP)replaced_networkStartRequest, (IMP *)&orig_networkStartRequest);
        MGLog(@"General", @"[MartyGram SearchPins] recent click filter=%d", clickHooked);

        MGLog(@"General", @"[MartyGram SearchPins] hooks listKit=%d typeaheadSections=%d nullState=%d typeaheadModels=%d typeaheadObjects=%d longPress=%d recentType=%@",
               listKitHooked, typeaheadSectionsHooked, nullStateHooked, typeaheadModelsHooked, typeaheadObjectsHooked, longPressHooked, MGSearchRecentSectionType());
    });
}
