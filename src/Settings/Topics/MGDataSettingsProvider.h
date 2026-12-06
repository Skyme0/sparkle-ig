#import <Foundation/Foundation.h>

@class MGSetting;
@class UIViewController;

/// Data > Backup & Transfer > Export with only the Gallery checked, for the Gallery
/// home's Back Up row. The other items stay available to check.
FOUNDATION_EXPORT UIViewController *MGDataGalleryExportViewController(void);

@interface MGDataSettingsProvider : NSObject
+ (MGSetting *)rootSetting;
@end
