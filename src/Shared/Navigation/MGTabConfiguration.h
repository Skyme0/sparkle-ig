#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const MGTabLayoutDefault;
FOUNDATION_EXPORT NSString *const MGTabLayoutCustom;
FOUNDATION_EXPORT NSString *const MGTabLayoutClassic;

FOUNDATION_EXPORT NSString *const MGTabIdentifierFeed;
FOUNDATION_EXPORT NSString *const MGTabIdentifierClips;
FOUNDATION_EXPORT NSString *const MGTabIdentifierDirect;
FOUNDATION_EXPORT NSString *const MGTabIdentifierSearch;
FOUNDATION_EXPORT NSString *const MGTabIdentifierProfile;
/// The Create launcher. It is only a tab in the Classic layout and is never a
/// navigable destination, so it is deliberately outside the canonical order.
FOUNDATION_EXPORT NSString *const MGTabIdentifierCreate;
/// Saved. Instagram has no Saved surface of its own, so this entry is drawn by
/// borrowing a hidden native tab (the "carrier"): the carrier keeps its surface
/// and swipe slot while its icon and destination become Saved. That is why
/// enabling Saved requires hiding one of the five native destinations, and why
/// the bar never exceeds five tabs.
FOUNDATION_EXPORT NSString *const MGTabIdentifierSaved;

FOUNDATION_EXPORT NSString *const MGTabSavedCarrierNone;

FOUNDATION_EXPORT NSString *const MGPrefTabLayout;
FOUNDATION_EXPORT NSString *const MGPrefCustomTabOrder;
FOUNDATION_EXPORT NSString *const MGPrefSavedTabCarrier;
/// Hide the tab bar entirely once the configuration leaves a single tab. The key
/// still carries its original "messages only" name so existing installs keep
/// their setting; the behaviour is no longer limited to Messages.
FOUNDATION_EXPORT NSString *const MGPrefHideTabBarWhenSingle;
/// Show the MartyGram shortcut in the Direct inbox header. Messages-specific by
/// nature: that is the header it lives in.
FOUNDATION_EXPORT NSString *const MGPrefInboxHeaderShortcut;
/// One-shot marker: the legacy "replace Reels with Saved" bar has been expressed
/// as a Saved entry in the order array.

#ifdef __cplusplus
extern "C" {
#endif

/// The five navigable destinations, in Instagram's standard order.
NSArray<NSString *> *MGCanonicalTabIdentifiers(void);
/// Everything with a visibility toggle: the canonical destinations plus Create.
NSArray<NSString *> *MGTabEditableIdentifiers(void);
/// The identifiers an order array may contain: the canonical five plus Saved.
NSArray<NSString *> *MGTabOrderableIdentifiers(void);
/// Which hidden bar slot Saved should borrow for a given layout, most to least
/// preferred. Reels comes first outside Classic: it is the slot Saved has always
/// used. Classic swaps the set because its bar is a different shape - Create is
/// a real bar item there (and the cheapest slot to give up), while Messages is
/// only the feed header link and owns no slot to lend.
NSArray<NSString *> *MGTabSavedCarrierPreferenceForLayout(NSString *layout);
/// The union of every layout's candidates, for validation only.
NSArray<NSString *> *MGTabSavedCarrierPreference(void);
/// Whether the identifier occupies a tab bar slot in this layout. Create is a
/// bar item only in Classic; Messages is a bar item everywhere except Classic.
BOOL MGTabOccupiesBarSlot(NSString *identifier, NSString *layout);
NSArray<NSString *> *MGNormalizeTabOrder(id _Nullable value);
NSString *MGNormalizedTabLayout(id _Nullable value);
NSString *MGNormalizedSavedCarrier(id _Nullable value);

/// The slot Saved is drawing in right now, or `MGTabSavedCarrierNone`. Saved is
/// a Custom-layout entry that borrows a hidden tab's slot, so the stored carrier
/// only counts while that layout is active and that tab is actually hidden.
NSString *MGEffectiveSavedCarrier(void);

/// The identifier of the only destination the tab bar would show, or nil when it
/// would show none or several. Saved counts as a destination (it answers for its
/// carrier), Create does not - it is a launcher, but while it is visible the bar
/// still has a second button, so the bar is not single-tab either.
/// `hidden` holds the identifiers whose hide flag is set.
NSString *_Nullable MGSingleVisibleTabIdentifier(NSString *layout,
                                                  NSSet<NSString *> *hidden,
                                                  NSString *savedCarrier);
/// The same answer for the configuration currently stored in preferences.
NSString *_Nullable MGSingleVisibleTabIdentifierFromPreferences(void);
/// Whether the tab bar may be hidden when only `identifier` remains. Hiding it
/// removes the long-press that opens MartyGram Settings, so it is only offered for
/// tabs that keep another way in: Messages (long-press the composer button) and
/// Feed (the header shortcut button).
BOOL MGSingleTabAllowsHidingTabBar(NSString *_Nullable identifier);

NSString *MGTabTitle(NSString *identifier);
NSString *MGTabIconName(NSString *identifier);
NSString *MGTabHidePreferenceKey(NSString *identifier);
NSString *MGTabLaunchPreferenceValue(NSString *identifier);
NSString *_Nullable MGTabIdentifierForLaunchPreference(NSString *value);

/// Migrates legacy order presets and the old Reels-only Saved toggle, then
/// normalizes persisted custom arrays. Safe to call repeatedly.
void MGMigrateTabConfigurationIfNeeded(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
