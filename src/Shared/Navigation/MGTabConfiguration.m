#import "MGStrings.h"
#import "MGTabConfiguration.h"

#import "../../Utils.h"

NSString *const MGTabLayoutDefault = @"default";
NSString *const MGTabLayoutCustom = @"custom";
NSString *const MGTabLayoutClassic = @"classic";

NSString *const MGTabIdentifierFeed = @"feed";
NSString *const MGTabIdentifierClips = @"clips";
NSString *const MGTabIdentifierDirect = @"direct";
NSString *const MGTabIdentifierSearch = @"search";
NSString *const MGTabIdentifierProfile = @"profile";
NSString *const MGTabIdentifierCreate = @"create";
NSString *const MGTabIdentifierSaved = @"saved";

NSString *const MGTabSavedCarrierNone = @"none";

NSString *const MGPrefTabLayout = @"interface_nav_order";
NSString *const MGPrefCustomTabOrder = @"interface_custom_tab_order";
NSString *const MGPrefSavedTabCarrier = @"interface_saved_tab_carrier";
NSString *const MGPrefHideTabBarWhenSingle = @"interface_hide_tab_bar_in_messages_only";
NSString *const MGPrefInboxHeaderShortcut = @"interface_show_header_button_in_messages_only";

NSArray<NSString *> *MGCanonicalTabIdentifiers(void) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = @[ MGTabIdentifierFeed, MGTabIdentifierClips, MGTabIdentifierDirect,
                         MGTabIdentifierSearch, MGTabIdentifierProfile ];
    });
    return identifiers;
}

NSArray<NSString *> *MGTabEditableIdentifiers(void) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = [MGCanonicalTabIdentifiers() arrayByAddingObject:MGTabIdentifierCreate];
    });
    return identifiers;
}

NSArray<NSString *> *MGTabOrderableIdentifiers(void) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = [MGCanonicalTabIdentifiers() arrayByAddingObject:MGTabIdentifierSaved];
    });
    return identifiers;
}

// Custom only: Default and Classic are Instagram's own topologies, which it
// rearranges between releases, so a slot borrowed there has to be re-proved every
// version. Custom is built from MartyGram's own order.
NSArray<NSString *> *MGTabSavedCarrierPreferenceForLayout(NSString *layout) {
    if (![MGNormalizedTabLayout(layout) isEqualToString:MGTabLayoutCustom])
        return @[];

    static NSArray<NSString *> *identifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = @[ MGTabIdentifierClips, MGTabIdentifierSearch, MGTabIdentifierProfile,
                         MGTabIdentifierDirect, MGTabIdentifierFeed ];
    });
    return identifiers;
}

NSArray<NSString *> *MGTabSavedCarrierPreference(void) {
    return MGTabSavedCarrierPreferenceForLayout(MGTabLayoutCustom);
}

BOOL MGTabOccupiesBarSlot(NSString *identifier, NSString *layout) {
    BOOL classic = [MGNormalizedTabLayout(layout) isEqualToString:MGTabLayoutClassic];
    if ([identifier isEqualToString:MGTabIdentifierCreate])
        return classic;
    if ([identifier isEqualToString:MGTabIdentifierDirect])
        return !classic;
    return [MGCanonicalTabIdentifiers() containsObject:identifier] ||
           [identifier isEqualToString:MGTabIdentifierSaved];
}

NSArray<NSString *> *MGNormalizeTabOrder(id value) {
    NSArray *input = [value isKindOfClass:[NSArray class]] ? value : @[];
    NSSet *known = [NSSet setWithArray:MGTabOrderableIdentifiers()];
    NSMutableOrderedSet<NSString *> *normalized = [NSMutableOrderedSet orderedSet];
    for (id candidate in input) {
        if ([candidate isKindOfClass:[NSString class]] && [known containsObject:candidate])
            [normalized addObject:candidate];
    }
    for (NSString *identifier in MGTabOrderableIdentifiers())
        [normalized addObject:identifier];
    return normalized.array;
}

NSString *MGNormalizedTabLayout(id value) {
    if ([value isEqual:MGTabLayoutCustom] || [value isEqual:MGTabLayoutClassic])
        return value;
    return MGTabLayoutDefault;
}

// The carrier is whichever bar slot Saved is currently borrowing, or "none" when
// Saved is off. Every identifier that owns a slot in some layout is valid here;
// whether it owns one in the *current* layout is a separate question that
// MGTabOccupiesBarSlot answers.
NSString *MGNormalizedSavedCarrier(id value) {
    if ([value isKindOfClass:[NSString class]] && [MGTabSavedCarrierPreference() containsObject:value])
        return value;
    return MGTabSavedCarrierNone;
}

// Resolved once and reused until a preference changes. This runs from the tab
// bar's -layoutSubviews, where three NSUserDefaults reads per button per pass is
// enough to hold up the main thread on its own.
static NSString *mg_cachedSavedCarrier = nil;

static void MGInvalidateSavedCarrierCache(void) {
    @synchronized (MGTabSavedCarrierNone) {
        mg_cachedSavedCarrier = nil;
    }
}

static NSString *MGResolveSavedCarrier(void) {
    NSString *carrier = MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier));
    if ([carrier isEqualToString:MGTabSavedCarrierNone])
        return carrier;
    NSString *layout = MGNormalizedTabLayout([MGUtils getStringPref:MGPrefTabLayout]);
    if (![layout isEqualToString:MGTabLayoutCustom] || !MGTabOccupiesBarSlot(carrier, layout))
        return MGTabSavedCarrierNone;
    // The carrier's hidden slot is what Saved draws in, so a carrier whose tab is
    // visible again would paint Saved over a tab the user can see.
    NSString *hideKey = MGTabHidePreferenceKey(carrier);
    if (hideKey.length == 0 || ![MGUtils getBoolPref:hideKey])
        return MGTabSavedCarrierNone;
    return carrier;
}

NSString *MGEffectiveSavedCarrier(void) {
    static dispatch_once_t observerOnce;
    dispatch_once(&observerOnce, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *note) {
                                                        MGInvalidateSavedCarrierCache();
                                                    }];
    });

    @synchronized (MGTabSavedCarrierNone) {
        if (mg_cachedSavedCarrier)
            return mg_cachedSavedCarrier;
    }
    NSString *resolved = MGResolveSavedCarrier();
    @synchronized (MGTabSavedCarrierNone) {
        mg_cachedSavedCarrier = resolved;
    }
    return resolved;
}

NSString *MGSingleVisibleTabIdentifier(NSString *layout, NSSet<NSString *> *hidden, NSString *savedCarrier) {
    NSString *carrier = MGNormalizedSavedCarrier(savedCarrier);
    BOOL savedEnabled = ![carrier isEqualToString:MGTabSavedCarrierNone] &&
                        [MGNormalizedTabLayout(layout) isEqualToString:MGTabLayoutCustom] &&
                        MGTabOccupiesBarSlot(carrier, layout);

    // Create draws a button without being anywhere you can navigate, so a bar
    // that still shows it is not down to a single tab even if it is the only
    // other item.
    if (MGTabOccupiesBarSlot(MGTabIdentifierCreate, layout) &&
        ![hidden containsObject:MGTabIdentifierCreate])
        return nil;

    NSString *single = savedEnabled ? MGTabIdentifierSaved : nil;
    for (NSString *identifier in MGCanonicalTabIdentifiers()) {
        if (![hidden containsObject:identifier] && MGTabOccupiesBarSlot(identifier, layout)) {
            if (single)
                return nil;
            single = identifier;
        }
    }
    return single;
}

NSString *MGSingleVisibleTabIdentifierFromPreferences(void) {
    NSMutableSet<NSString *> *hidden = [NSMutableSet set];
    for (NSString *identifier in MGTabEditableIdentifiers()) {
        if ([MGUtils getBoolPref:MGTabHidePreferenceKey(identifier)])
            [hidden addObject:identifier];
    }
    return MGSingleVisibleTabIdentifier(MGNormalizedTabLayout([MGUtils getStringPref:MGPrefTabLayout]),
                                         hidden,
                                         MGNormalizedSavedCarrier(MGPreferenceObjectForKey(MGPrefSavedTabCarrier)));
}

BOOL MGSingleTabAllowsHidingTabBar(NSString *identifier) {
    // Messages always qualifies: MartyGram installs the long-press on the new
    // message button whenever it is the last tab standing.
    if ([identifier isEqualToString:MGTabIdentifierDirect] ||
        [identifier isEqualToString:MGTabIdentifierProfile])
        return YES;
    // Feed only qualifies while its header shortcut button is switched on, since
    // that button is then the only remaining way into MartyGram Settings.
    if ([identifier isEqualToString:MGTabIdentifierFeed])
        return [MGUtils getBoolPref:@"feed_header_button"];
    // Everywhere else the tab bar long-press is the only way in, so taking the
    // bar away would lock the user out of MartyGram entirely.
    return NO;
}

NSString *MGTabTitle(NSString *identifier) {
    if ([identifier isEqualToString:MGTabIdentifierFeed]) return MGL(@"FEED_TITLE");
    if ([identifier isEqualToString:MGTabIdentifierClips]) return MGL(@"REELS_TITLE");
    if ([identifier isEqualToString:MGTabIdentifierDirect]) return MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE");
    if ([identifier isEqualToString:MGTabIdentifierSearch]) return MGL(@"TAB_EXPLORE");
    if ([identifier isEqualToString:MGTabIdentifierProfile]) return MGL(@"PROFILE_TITLE");
    if ([identifier isEqualToString:MGTabIdentifierCreate]) return MGL(@"TAB_CREATE");
    if ([identifier isEqualToString:MGTabIdentifierSaved]) return MGL(@"TAB_SAVED");
    return identifier ?: MGL(@"NAVIGATION_TAB_CONFIGURATION_TAB_TEXT");
}

NSString *MGTabIconName(NSString *identifier) {
    if ([identifier isEqualToString:MGTabIdentifierFeed]) return @"home";
    if ([identifier isEqualToString:MGTabIdentifierClips]) return @"reels";
    if ([identifier isEqualToString:MGTabIdentifierDirect]) return @"messages";
    if ([identifier isEqualToString:MGTabIdentifierSearch]) return @"search";
    if ([identifier isEqualToString:MGTabIdentifierProfile]) return @"user_circle";
    if ([identifier isEqualToString:MGTabIdentifierCreate]) return @"plus";
    if ([identifier isEqualToString:MGTabIdentifierSaved]) return @"save";
    return @"circle";
}

NSString *MGTabHidePreferenceKey(NSString *identifier) {
    if ([identifier isEqualToString:MGTabIdentifierFeed]) return @"interface_hide_feed_tab";
    if ([identifier isEqualToString:MGTabIdentifierClips]) return @"interface_hide_reels_tab";
    if ([identifier isEqualToString:MGTabIdentifierDirect]) return @"interface_hide_msgs_tab";
    if ([identifier isEqualToString:MGTabIdentifierSearch]) return @"interface_hide_explore_tab";
    if ([identifier isEqualToString:MGTabIdentifierProfile]) return @"interface_hide_profile_tab";
    if ([identifier isEqualToString:MGTabIdentifierCreate]) return @"interface_hide_create_tab";
    return @"";
}

NSString *MGTabLaunchPreferenceValue(NSString *identifier) {
    if ([identifier isEqualToString:MGTabIdentifierClips]) return @"reels";
    if ([identifier isEqualToString:MGTabIdentifierDirect]) return @"inbox";
    if ([identifier isEqualToString:MGTabIdentifierSearch]) return @"explore";
    return identifier ?: @"default";
}

NSString *MGTabIdentifierForLaunchPreference(NSString *value) {
    if ([value isEqualToString:@"feed"]) return MGTabIdentifierFeed;
    if ([value isEqualToString:@"reels"]) return MGTabIdentifierClips;
    if ([value isEqualToString:@"inbox"]) return MGTabIdentifierDirect;
    if ([value isEqualToString:@"explore"]) return MGTabIdentifierSearch;
    if ([value isEqualToString:@"profile"]) return MGTabIdentifierProfile;
    return nil;
}

void MGMigrateTabConfigurationIfNeeded(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id storedLayout = [defaults objectForKey:MGPrefTabLayout];
    NSArray *legacyOrder = nil;
    if ([storedLayout isEqual:@"standard"]) {
        legacyOrder = MGCanonicalTabIdentifiers();
    } else if ([storedLayout isEqual:@"alternate"]) {
        legacyOrder = @[ MGTabIdentifierClips, MGTabIdentifierFeed, MGTabIdentifierDirect,
                         MGTabIdentifierSearch, MGTabIdentifierProfile ];
    }
    if (legacyOrder) {
        [defaults setObject:legacyOrder forKey:MGPrefCustomTabOrder];
        [defaults setObject:MGTabLayoutCustom forKey:MGPrefTabLayout];
    } else {
        NSString *layout = MGNormalizedTabLayout(storedLayout);
        if (storedLayout && ![storedLayout isEqual:layout])
            [defaults setObject:layout forKey:MGPrefTabLayout];
    }

    NSArray *normalized = MGNormalizeTabOrder([defaults objectForKey:MGPrefCustomTabOrder]);
    id storedOrder = [defaults objectForKey:MGPrefCustomTabOrder];
    if (![storedOrder isKindOfClass:[NSArray class]] || ![(NSArray *)storedOrder isEqualToArray:normalized])
        [defaults setObject:normalized forKey:MGPrefCustomTabOrder];
}
