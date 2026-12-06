#import <UIKit/UIKit.h>

#import "../Shared/ActionButton/ActionButtonCore.h"
#import "../Shared/ActionButton/MGActionMenuSection.h"
#import "../Shared/AutoSave/MGAutoSaveFilter.h"
#import "MGSetting.h"

NS_ASSUME_NONNULL_BEGIN

NSDictionary *MGTopicSection(NSString *header, NSArray *rows, NSString *_Nullable footer);
/// Overrides where a section's help text is shown, for the cases the row count
/// gets wrong. By default a header group with two or more explained rows gets an
/// info button and a group with one keeps a plain footer; pass YES to force the
/// button (the group still needs a header to host it) or NO to force the footer.
NSDictionary *MGTopicSectionWithInfoSheet(NSDictionary *section, BOOL usesInfoSheet);
FOUNDATION_EXPORT CGFloat const MGSettingsCellIconPointSize;
UIImage *MGSettingsIcon(NSString *name);
UIImage *MGSettingsSystemIcon(NSString *name, CGFloat pointSize, UIImageSymbolWeight weight);
/// Playback controls row icon; IG builds without the speed glyph (410) get an SF Symbol.
UIImage *MGSettingsPlaybackIcon(void);
MGSetting *MGSettingApplyIconTint(MGSetting *setting, UIColor *_Nullable tintColor);
/// Attaches `helpText` to a row built inline inside a section's row array.
MGSetting *MGSettingWithHelp(MGSetting *setting, NSString *helpText);
MGSetting *MGSettingApplySelectedMenuIcon(MGSetting *setting, UIImage *_Nullable fallbackIcon);
MGSetting *MGTopicNavigationSetting(NSString *title, NSString *iconName, CGFloat iconSize, NSArray *sections);
MGSetting *MGActionButtonDefaultActionNavigationSetting(MGActionButtonSource source);
MGSetting *MGActionButtonConfigurationNavigationSetting(MGActionButtonSource source, NSString *topicTitle, NSArray<NSString *> *supportedActions, NSArray<MGActionMenuSection *> *defaultSections);
UIMenu *MGReelsTapControlMenu(void);
UIMenu *MGReelsAutoScrollDefaultMenu(void);
UIMenu *MGProfileReelsSortModeMenu(void);
UIMenu *MGProfileGridFilterModeMenu(void);
/// "Keep Speed For" choices for a playback controls scope key (`stories_playback_speed_scope`, ...).
UIMenu *MGPlaybackSpeedScopeMenu(NSString *defaultsKey);
UIMenu *MGMainFeedModeMenu(void);
UIMenu *MGSeenButtonPositionMenu(void);
UIMenu *MGHiddenChatsRevealResetMenu(void);
UIMenu *MGLastActiveFormatMenu(void);
UIMenu *MGLiquidGlassModeMenu(void);
UIMenu *MGLiquidGlassTabBarStateMenu(void);
UIMenu *MGScrollEdgeStyleMenu(void);
UIMenu *MGStoryManualSeenModeMenu(void);
UIMenu *MGSwipeCloseCommentsDirectionMenu(void);
UIMenu *MGLinkOpeningModeMenu(void);
UIMenu *MGCacheAutoClearMenu(void);
/// When NEW pills on settings rows go away: once seen, at the next release, or never shown.
UIMenu *MGSettingsNewBadgesMenu(void);
UIMenu *MGNotificationProgressSubtitleStyleMenu(void);
UIMenu *MGNotificationStyleMenu(void);
UIMenu *MGInstagramToastDesignMenu(void);
UIMenu *MGNotificationPillPositionMenu(void);
/// Banner and Haptic / Banner Only / Haptic Only / Off for a notification group's mode key.
UIMenu *MGNotificationModeMenu(NSString *defaultsKey);
UIMenu *MGMediaVideoQualityMenu(void);
UIMenu *MGMediaPhotoQualityMenu(void);
UIMenu *MGAutoSaveDestinationMenu(void);
UIMenu *MGAutoSaveVideoQualityMenu(void);
UIMenu *MGAutoSavePhotoQualityMenu(void);
UIMenu *MGAutoSaveFilterModeMenu(NSString *filterModeKey, MGAutoSaveFilterSubject subject);
UIMenu *MGStoryAutoSaveFilterModeMenu(void);
MGSetting *MGFeedHeaderButtonDefaultActionNavigationSetting(void);

/// The view controller a settings row should present from: the topmost presented
/// controller, which is normally the navigation controller wrapping the page.
UIViewController *MGSettingsTopPresenter(void);

/// Reloads whichever settings page is on screen behind `presenter`, so rows whose
/// enabled state depends on something outside NSUserDefaults (a keychain-backed lock,
/// for one) redraw after the flow that changed it finishes.
void MGSettingsReloadPresenter(UIViewController *presenter);

NS_ASSUME_NONNULL_END
