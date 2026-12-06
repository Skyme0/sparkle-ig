#import <UIKit/UIKit.h>

#import "../../Settings/MGSettingsViewController.h"

NS_ASSUME_NONNULL_BEGIN

/// Settings → Downloads → File Names: custom names for files saved to Photos or
/// shared, with a live preview. See MGExportFileNaming.
@interface MGFileNamesSettingsViewController : MGSettingsViewController

/// The Downloads page row that opens this page.
+ (MGSetting *)navigationSetting;

/// Sections used for settings search indexing.
+ (NSArray *)searchSections;

@end

NS_ASSUME_NONNULL_END
