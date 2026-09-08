#import "MGStrings.h"
#import "MGGallerySettingsProvider.h"
#import "../MGSetting.h"
#import "../MGTopicSettingsSupport.h"

#import "../../Shared/Gallery/MGGallerySettingsViewController.h"
#import "../../Shared/Gallery/MGGalleryViewController.h"
#import "../../Utils.h"

@implementation MGGallerySettingsProvider

+ (MGSetting *)rootSetting {
    MGSetting *gallerySettings = [MGSetting navigationCellWithTitle:MGL(@"GALLERY_GENERAL_GALLERY_SETTINGS_TITLE")
                                                             subtitle:nil
                                                                 icon:MGSettingsIcon(@"settings")
                                                       viewController:[[MGGallerySettingsViewController alloc] init]];
    gallerySettings.searchSectionsProvider = ^NSArray * {
        return [MGGallerySettingsViewController searchSections];
    };

    return MGTopicNavigationSetting(MGL(@"GALLERY_TITLE"), @"martygram_gallery", 24.0, @[
        MGTopicSection(MGL(@"GALLERY_ACCESS_HEADER"), @[
            [MGSetting buttonCellWithTitle:MGL(@"ALERT_ACTION_OPEN_GALLERY")
                                       subtitle:@""
                                           icon:MGSettingsIcon(@"martygram_gallery")
                                         action:^(void) {
                                             [MGGalleryViewController presentGallery];
                                         }],
            MGSettingWithHelp(MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"GALLERY_ACCESS_QUICK_GALLERY_ACCESS_TITLE") icon:MGSettingsIcon(@"circle_off") menu:MGGalleryShortcutTargetMenu()], MGSettingsIcon(@"circle_off")),
                               MGL(@"GALLERY_ACCESS_QUICK_ACCESS_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"DATA_GENERAL_SETTINGS_TITLE"), @[
            gallerySettings
        ],
                        nil)
    ]);
}

@end
