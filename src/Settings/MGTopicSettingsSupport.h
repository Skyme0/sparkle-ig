#import <UIKit/UIKit.h>

#import "../Shared/ActionButton/ActionButtonCore.h"
#import "../Shared/ActionButton/MGActionMenuSection.h"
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
MGSetting *MGSettingApplyIconTint(MGSetting *setting, UIColor *_Nullable tintColor);
/// Attaches `helpText` to a row built inline inside a section's row array.
MGSetting *MGSettingWithHelp(MGSetting *setting, NSString *helpText);
MGSetting *MGSettingApplySelectedMenuIcon(MGSetting *setting, UIImage *_Nullable fallbackIcon);
MGSetting *MGTopicNavigationSetting(NSString *title, NSString *iconName, CGFloat iconSize, NSArray *sections);
MGSetting *MGActionButtonDefaultActionNavigationSetting(MGActionButtonSource source);
MGSetting *MGActionButtonConfigurationNavigationSetting(MGActionButtonSource source, NSString *topicTitle, NSArray<NSString *> *supportedActions, NSArray<MGActionMenuSection *> *defaultSections);
UIMenu *MGReelsTapControlMenu(void);
UIMenu *MGMainFeedModeMenu(void);
UIMenu *MGSeenButtonPositionMenu(void);
UIMenu *MGLastActiveFormatMenu(void);
UIMenu *MGLiquidGlassTabBarStateMenu(void);
UIMenu *MGSwipeCloseCommentsDirectionMenu(void);
UIMenu *MGCacheAutoClearMenu(void);
UIMenu *MGNotificationProgressSubtitleStyleMenu(void);
UIMenu *MGNotificationPillPositionMenu(void);
UIMenu *MGMediaVideoQualityMenu(void);
UIMenu *MGMediaPhotoQualityMenu(void);
UIMenu *MGAutoSaveDestinationMenu(void);
UIMenu *MGAutoSaveVideoQualityMenu(void);
UIMenu *MGAutoSavePhotoQualityMenu(void);
UIMenu *MGAutoSaveFilterModeMenu(NSString *filterModeKey, NSString *subjectPlural);
UIMenu *MGStoryAutoSaveFilterModeMenu(void);
UIMenu *MGGalleryShortcutTargetMenu(void);
MGSetting *MGFeedHeaderButtonDefaultActionNavigationSetting(void);

NS_ASSUME_NONNULL_END
