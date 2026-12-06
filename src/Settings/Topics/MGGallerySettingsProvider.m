#import "MGStrings.h"
#import "MGGallerySettingsProvider.h"
#import "../MGNewBadges.h"
#import "../MGSetting.h"
#import "../MGTopicSettingsSupport.h"
#import "MGDataSettingsProvider.h"

#import "../../Shared/AutoSave/MGAutoSave.h"
#import "../../Shared/AutoSave/MGAutoSaveSettingsViewController.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryImportViewController.h"
#import "../../Shared/Gallery/MGGalleryManager.h"
#import "../../Shared/Gallery/MGGallerySettingsViewController.h"
#import "../../Shared/Gallery/MGGalleryViewController.h"
#import "../../Shared/Instants/MGInstantsAutoSave.h"
#import "../../Shared/Messages/MGDirectAutoSave.h"
#import "../../Shared/Stories/MGStoryAutoSave.h"
#import "../../Utils.h"

// The page is a generic settings page that reloads its table each time it appears,
// so every live value below is a provider read at cell configuration: the rows
// refresh in place with no section rebuild.

// Shown even while the Gallery is locked: the lock relocks on every exit, so hiding
// them would hide them for good, and Gallery Settings shows the same counts anyway.
static NSString *MGGalleryHomeStatsSubtitle(void) {
    MGGalleryStorageStats *stats = [MGGalleryStorageStats currentStats];
    return [NSString stringWithFormat:MGL(@"GALLERY_HOME_STATS_SUBTITLE_FORMAT"),
                                      MGLP(@"COMMON_FILE_COUNT", stats.totalFiles),
                                      [NSByteCountFormatter stringFromByteCount:stats.totalSize countStyle:NSByteCountFormatterCountStyleFile]];
}

// Which surfaces auto-save, named as the Auto-Save page names them. Read through the
// surfaces' own filter configs, so per-account values resolve like everywhere else.
static NSString *MGGalleryHomeAutoSaveValue(void) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (MGAutoSaveFilterEnabled(MGStoryAutoSaveFilterConfig()))
        [names addObject:MGL(@"STORIES_OTHER_STORIES_TITLE")];
    if (MGAutoSaveFilterEnabled(MGDirectAutoSaveFilterConfig()))
        [names addObject:MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE")];
    if (MGAutoSaveFilterEnabled(MGInstantsAutoSaveFilterConfig()))
        [names addObject:MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE")];

    if (names.count == 0)
        return MGL(@"MENU_OFF");
    // Listing surfaces on a Gallery page would claim they fill the Gallery.
    if (MGAutoSaveDestination() == MGDownloadDestinationPhotos)
        return MGL(@"GALLERY_HOME_AUTO_SAVE_PHOTOS_VALUE");
    if (names.count == 1)
        return names[0];
    if (names.count == 2)
        return [NSString stringWithFormat:MGL(@"GALLERY_HOME_AUTO_SAVE_TWO_SURFACES_FORMAT"), names[0], names[1]];
    return [NSString stringWithFormat:MGL(@"GALLERY_HOME_AUTO_SAVE_THREE_SURFACES_FORMAT"), names[0], names[1], names[2]];
}

@implementation MGGallerySettingsProvider

+ (MGSetting *)rootSetting {
    MGSetting *openGallery = [MGSetting buttonCellWithTitle:MGL(@"ALERT_ACTION_OPEN_GALLERY")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"martygram_gallery")
                                                       action:^(void) {
                                                           [MGGalleryViewController presentGallery];
                                                       }];
    openGallery.subtitleProvider = ^NSString * {
        return MGGalleryHomeStatsSubtitle();
    };
    openGallery.iconProvider = ^UIImage * {
        return MGSettingsIcon([MGGalleryManager sharedManager].isLockEnabled ? @"lock" : @"martygram_gallery");
    };

    // Opens the existing Auto-Save page rather than mirroring it: nothing is
    // duplicated, and its settings stay indexed for search under Downloads only.
    MGSetting *autoSave = [MGSetting navigationCellWithTitle:MGL(@"GALLERY_HOME_AUTO_SAVE_TITLE")
                                                      subtitle:@""
                                                          icon:MGSettingsIcon(@"download")
                                                viewController:[MGAutoSaveSettingsViewController new]];
    autoSave.accessoryTextProvider = ^NSString * {
        return MGGalleryHomeAutoSaveValue();
    };
    MGSettingMarkedNewWithID(autoSave, @"v1.7.0", @"gallery_home_auto_save");

    // A navigation row, so a settings search hit opens it. No folder context here,
    // so it imports to the Gallery root.
    MGSetting *import = MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_IMPORT_MEDIA_TITLE")
                                                                       subtitle:@""
                                                                           icon:MGSettingsIcon(@"media")
                                                                 viewController:[[MGGalleryImportViewController alloc] initWithDestinationFolderPath:nil]],
                                            MGL(@"GALLERY_IMPORT_MEDIA_HELP"));

    MGSetting *backUp = MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GALLERY_HOME_BACK_UP_TITLE")
                                                                       subtitle:@""
                                                                           icon:MGSettingsIcon(@"cloud")
                                                                 viewController:MGDataGalleryExportViewController()],
                                            MGL(@"GALLERY_HOME_BACK_UP_HELP"));
    MGSettingMarkedNewWithID(backUp, @"v1.7.0", @"gallery_home_back_up");

    MGSetting *gallerySettings = [MGSetting navigationCellWithTitle:MGL(@"GALLERY_GENERAL_GALLERY_SETTINGS_TITLE")
                                                             subtitle:@""
                                                                 icon:MGSettingsIcon(@"settings")
                                                       viewController:[[MGGallerySettingsViewController alloc] init]];
    gallerySettings.searchSectionsProvider = ^NSArray * {
        return [MGGallerySettingsViewController searchSections];
    };

    return MGTopicNavigationSetting(MGL(@"GALLERY_TITLE"), @"martygram_gallery", 24.0, @[
        MGTopicSection(@"", @[ openGallery ], MGL(@"GALLERY_HOME_TAB_SHORTCUT_FOOTER")),
        MGTopicSection(MGL(@"GALLERY_HOME_SAVING_HEADER"), @[ autoSave ], MGL(@"GALLERY_HOME_AUTO_SAVE_FOOTER")),
        MGTopicSection(MGL(@"GALLERY_HOME_MANAGE_HEADER"), @[ import, backUp, gallerySettings ], nil)
    ]);
}

@end
