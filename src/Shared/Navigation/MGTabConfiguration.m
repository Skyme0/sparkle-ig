#import "MGStrings.h"
#import "MGTabConfiguration.h"
#import "MGDestinations.h"
#import "../../Features/Interface/MGNativeTabBar.h"

#import "../../Utils.h"

#import <objc/message.h>
#import <sys/sysctl.h>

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

// Instagram's own foldable check comes first: it knows the device even where
// the model identifier is new to MartyGram. The identifier is the fallback for
// builds without it.
static BOOL MGDeviceIsFoldable(void) {
    static BOOL foldable = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class presentation = NSClassFromString(@"_TtC22IGAdaptivePresentation22IGAdaptivePresentation");
        SEL isFoldable = NSSelectorFromString(@"isFoldable");
        if (presentation && [presentation respondsToSelector:isFoldable] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(presentation, isFoldable)) {
            foldable = YES;
            return;
        }
        char machine[64] = {0};
        size_t size = sizeof(machine);
        if (sysctlbyname("hw.machine", machine, &size, NULL, 0) == 0)
            foldable = strcmp(machine, "iPhone19,4") == 0;
    });
    return foldable;
}

BOOL MGTabClassicLayoutAvailable(void) {
    return !MGDeviceIsFoldable() && !MGSystemTabBarRunsAsColumn();
}

NSString *MGEffectiveTabLayout(void) {
    NSString *layout = MGNormalizedTabLayout([MGUtils getStringPref:MGPrefTabLayout]);
    if ([layout isEqualToString:MGTabLayoutClassic] && !MGTabClassicLayoutAvailable())
        return MGTabLayoutDefault;
    return layout;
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
    NSString *layout = MGEffectiveTabLayout();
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
    return MGSingleVisibleTabIdentifier(MGEffectiveTabLayout(),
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

NSString *MGEffectiveLaunchTabIdentifierFromPreferences(void) {
    NSString *layout = MGEffectiveTabLayout();
    BOOL custom = [layout isEqualToString:MGTabLayoutCustom];
    NSString *carrier = MGEffectiveSavedCarrier();
    BOOL savedEnabled = ![carrier isEqualToString:MGTabSavedCarrierNone];

    NSArray<NSString *> *order = custom ? MGNormalizeTabOrder(MGPreferenceObjectForKey(MGPrefCustomTabOrder))
                                        : MGCanonicalTabIdentifiers();
    NSMutableArray<NSString *> *visible = [NSMutableArray array];
    for (NSString *identifier in order) {
        if ([identifier isEqualToString:MGTabIdentifierSaved]) {
            if (savedEnabled)
                [visible addObject:identifier];
            continue;
        }
        if (!MGTabOccupiesBarSlot(identifier, layout))
            continue;
        if ([MGUtils getBoolPref:MGTabHidePreferenceKey(identifier)])
            continue;
        [visible addObject:identifier];
    }
    if (visible.count == 0)
        return nil;

    NSString *chosen = MGTabIdentifierForLaunchPreference([MGUtils getStringPref:@"interface_launch_tab"]);
    if (chosen)
        return [visible containsObject:chosen] ? chosen : visible.firstObject;
    if (!custom && [visible containsObject:MGTabIdentifierFeed])
        return MGTabIdentifierFeed;
    return visible.firstObject;
}

NSString *const MGTabHoldInstagramDefault = @"default";
NSString *const MGTabHoldNone = @"none";

NSArray<NSString *> *MGTabHoldableIdentifiers(void) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = @[ MGTabIdentifierFeed, MGTabIdentifierClips, MGTabIdentifierDirect,
                         MGTabIdentifierCreate, MGTabIdentifierSearch, MGTabIdentifierProfile,
                         MGTabIdentifierSaved ];
    });
    return identifiers;
}

NSString *MGTabHoldPreferenceKey(NSString *identifier) {
    if (![MGTabHoldableIdentifiers() containsObject:identifier])
        return @"";
    return [@"interface_tab_hold_" stringByAppendingString:identifier];
}

NSString *MGTabHoldValue(NSString *identifier) {
    NSString *key = MGTabHoldPreferenceKey(identifier);
    if (key.length == 0)
        return MGTabHoldInstagramDefault;
    NSString *value = [MGUtils getStringPref:key];
    if ([value isEqualToString:MGTabHoldNone])
        return MGTabHoldNone;
    MGDestination *destination = MGDestinationForIdentifier(value);
    if (destination && (destination.placements & MGDestinationPlacementHold))
        return destination.identifier;
    return MGTabHoldInstagramDefault;
}

NSString *MGSearchTabClipboardHold(void) {
    // Saved borrowing the Search slot takes its button, and its hold with it.
    if ([MGEffectiveSavedCarrier() isEqualToString:MGTabIdentifierSearch])
        return nil;
    NSString *hold = MGTabHoldValue(MGTabIdentifierSearch);
    if ([hold isEqualToString:MGDestinationClipboardLink] || [hold isEqualToString:MGDestinationClipboardLinkOrUsername])
        return hold;
    return nil;
}

BOOL MGTabHasInstagramHold(NSString *identifier) {
    return [identifier isEqualToString:MGTabIdentifierFeed] ||
           [identifier isEqualToString:MGTabIdentifierSearch] ||
           [identifier isEqualToString:MGTabIdentifierProfile];
}

// The Settings and Gallery shortcuts used to be two settings that each picked a
// tab at runtime: Settings took the first visible tab, Gallery a chosen one
// (moving along when Settings already had it, and swapping Messages for Create
// in Classic). They are now ordinary per-tab holds, so the tabs they resolved to
// under the stored configuration are written out once and nobody's holds move.
static NSString *const MGTabHoldsMigratedKey = @"interface_tab_holds_migrated";

static NSString *MGTabIdentifierForLegacyAccessibilityIdentifier(NSString *identifier) {
    if ([identifier isEqualToString:@"mainfeed-tab"]) return MGTabIdentifierFeed;
    if ([identifier isEqualToString:@"reels-tab"]) return MGTabIdentifierClips;
    if ([identifier isEqualToString:@"direct-inbox-tab"]) return MGTabIdentifierDirect;
    if ([identifier isEqualToString:@"camera-tab"]) return MGTabIdentifierCreate;
    if ([identifier isEqualToString:@"explore-tab"]) return MGTabIdentifierSearch;
    if ([identifier isEqualToString:@"profile-tab"]) return MGTabIdentifierProfile;
    return nil;
}

static void MGMigrateTabHoldsIfNeeded(NSUserDefaults *defaults) {
    if ([defaults boolForKey:MGTabHoldsMigratedKey])
        return;

    NSString *layout = MGNormalizedTabLayout([defaults objectForKey:MGPrefTabLayout]);
    NSString *carrier = MGNormalizedSavedCarrier([defaults objectForKey:MGPrefSavedTabCarrier]);
    if (![layout isEqualToString:MGTabLayoutCustom] || ![defaults boolForKey:MGTabHidePreferenceKey(carrier)])
        carrier = MGTabSavedCarrierNone;

    // The slot a tab's button sits in, keyed by what that slot now shows.
    NSString * (^holdKeyForSlot)(NSString *) = ^NSString *(NSString *identifier) {
        return [identifier isEqualToString:carrier] ? MGTabIdentifierSaved : identifier;
    };
    BOOL (^visible)(NSString *) = ^BOOL(NSString *identifier) {
        if (!MGTabOccupiesBarSlot(identifier, layout))
            return NO;
        if ([identifier isEqualToString:carrier])
            return YES;
        return ![defaults boolForKey:MGTabHidePreferenceKey(identifier)];
    };
    NSArray<NSString *> *priority = @[ MGTabIdentifierFeed, MGTabIdentifierClips, MGTabIdentifierDirect,
                                       MGTabIdentifierCreate, MGTabIdentifierSearch, MGTabIdentifierProfile ];

    NSMutableDictionary<NSString *, NSString *> *holds = [NSMutableDictionary dictionary];
    NSString *settingsHost = nil;
    // The old settings registered their defaults (Settings on, Gallery on
    // Messages), which no longer exist, so an untouched value reads as them.
    id settingsShortcut = [defaults objectForKey:@"tools_settings_shortcut"];
    if (![settingsShortcut respondsToSelector:@selector(boolValue)] || [settingsShortcut boolValue]) {
        for (NSString *identifier in priority) {
            if (visible(identifier)) {
                settingsHost = identifier;
                break;
            }
        }
        if (settingsHost)
            holds[holdKeyForSlot(settingsHost)] = MGDestinationSettings;
    }

    NSString *galleryTab = MGTabIdentifierForLegacyAccessibilityIdentifier([defaults stringForKey:@"gallery_quick_access_tab"] ?: @"direct-inbox-tab");
    if (galleryTab) {
        BOOL messagesOwnsSlot = MGTabOccupiesBarSlot(MGTabIdentifierDirect, layout);
        if (!messagesOwnsSlot && [galleryTab isEqualToString:MGTabIdentifierDirect])
            galleryTab = MGTabIdentifierCreate;
        else if (messagesOwnsSlot && [galleryTab isEqualToString:MGTabIdentifierCreate])
            galleryTab = MGTabIdentifierDirect;
        if (settingsHost && [galleryTab isEqualToString:settingsHost]) {
            galleryTab = nil;
            for (NSString *identifier in priority) {
                if (visible(identifier) && ![identifier isEqualToString:settingsHost]) {
                    galleryTab = identifier;
                    break;
                }
            }
        }
        if (galleryTab && visible(galleryTab)) {
            holds[holdKeyForSlot(galleryTab)] = MGDestinationGallery;
            // Outside Custom, Messages and Create share one slot and the old
            // shortcut followed it, so both get the Gallery and switching
            // between Default and Classic keeps it on the slot.
            NSString *twin = [galleryTab isEqualToString:MGTabIdentifierDirect]   ? MGTabIdentifierCreate
                             : [galleryTab isEqualToString:MGTabIdentifierCreate] ? MGTabIdentifierDirect
                                                                                    : nil;
            if (twin && ![layout isEqualToString:MGTabLayoutCustom] && !holds[twin])
                holds[twin] = MGDestinationGallery;
        }
    }

    // Every tab is written, so a tab left on Instagram's hold stays there even
    // if a later default changes.
    for (NSString *identifier in MGTabHoldableIdentifiers())
        [defaults setObject:holds[identifier] ?: MGTabHoldInstagramDefault forKey:MGTabHoldPreferenceKey(identifier)];
    [defaults removeObjectForKey:@"tools_settings_shortcut"];
    [defaults removeObjectForKey:@"gallery_quick_access_tab"];
    [defaults setBool:YES forKey:MGTabHoldsMigratedKey];
    MGLog(@"TabBar", @"[MartyGram] Migrated tab shortcuts to per-tab holds: %@", holds);
}

// Open Clipboard Link and Open Clipboard Username were two switches on the
// Explore & Search page that took over the Search tab's hold. They are now the
// Search tab's hold itself. A Search hold the previous migration already gave
// Settings or Gallery stays: that is where those shortcuts were.
static NSString *const MGClipboardHoldMigratedKey = @"interface_clipboard_hold_migrated";

static id MGStoredAccountPreference(NSUserDefaults *defaults, NSString *key) {
    return [defaults objectForKey:MGEffectivePreferenceKey(key)] ?: [defaults objectForKey:key];
}

static void MGRemovePreferenceInEveryAccount(NSUserDefaults *defaults, NSString *key) {
    NSString *suffix = [@"_" stringByAppendingString:key];
    for (NSString *stored in defaults.dictionaryRepresentation.allKeys) {
        if ([stored isEqualToString:key] || ([stored hasPrefix:@"u_"] && [stored hasSuffix:suffix]))
            [defaults removeObjectForKey:stored];
    }
}

static void MGMigrateClipboardHoldIfNeeded(NSUserDefaults *defaults) {
    if ([defaults boolForKey:MGClipboardHoldMigratedKey])
        return;
    NSString *searchKey = MGTabHoldPreferenceKey(MGTabIdentifierSearch);
    NSString *current = [defaults stringForKey:searchKey];
    if (current.length == 0 || [current isEqualToString:MGTabHoldInstagramDefault]) {
        // The link switch was on out of the box, the username one off.
        id link = MGStoredAccountPreference(defaults, @"interface_open_clipboard_link");
        id username = MGStoredAccountPreference(defaults, @"interface_open_clipboard_username");
        BOOL linkOn = ![link respondsToSelector:@selector(boolValue)] || [link boolValue];
        BOOL usernameOn = [username respondsToSelector:@selector(boolValue)] && [username boolValue];
        NSString *hold = !linkOn ? MGTabHoldInstagramDefault
                       : usernameOn ? MGDestinationClipboardLinkOrUsername : MGDestinationClipboardLink;
        [defaults setObject:hold forKey:searchKey];
        MGLog(@"TabBar", @"[MartyGram] Migrated the clipboard shortcuts to the Search hold: %@", hold);
    }
    MGRemovePreferenceInEveryAccount(defaults, @"interface_open_clipboard_link");
    MGRemovePreferenceInEveryAccount(defaults, @"interface_open_clipboard_username");
    [defaults setBool:YES forKey:MGClipboardHoldMigratedKey];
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

    MGMigrateTabHoldsIfNeeded(defaults);
    MGMigrateClipboardHoldIfNeeded(defaults);
}
