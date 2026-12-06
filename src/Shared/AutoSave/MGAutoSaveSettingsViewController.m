#import "MGStrings.h"
#import "MGAutoSaveSettingsViewController.h"

#import "../../Settings/MGSetting.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../../Utils.h"
#import "../Instants/MGInstantsAutoSave.h"
#import "../MediaDownload/MGMediaFFmpeg.h"
#import "../Messages/MGDirectAutoSave.h"
#import "../Stories/MGStoryAutoSave.h"
#import "MGAutoSave.h"
#import "MGAutoSaveStoriesSettingsViewController.h"

@implementation MGAutoSaveSettingsViewController

+ (NSDictionary *)destinationSection {
    BOOL toPhotos = MGAutoSaveDestination() == MGDownloadDestinationPhotos;
    MGSetting *destination = [MGSetting menuCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_SAVE_TITLE")
                                                       icon:MGSettingsIcon(toPhotos ? @"photo_gallery" : @"martygram_gallery")
                                                       menu:MGAutoSaveDestinationMenu()];

    destination.helpText = MGL(@"AUTO_SAVE_DESTINATION_HELP");

    return MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_DESTINATION_HEADER"), @[ destination ], nil);
}

+ (NSDictionary *)qualitySection {
    BOOL ffmpegAvailable = [MGMediaFFmpeg isAvailable];

    MGSetting *videoQuality = [MGSetting menuCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_VIDEO_QUALITY_TITLE")
                                                    subtitle:(ffmpegAvailable ? @"" : MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_REQUIRES_FFMPEGKIT_TEXT"))
                                                        icon:MGSettingsIcon(@"video")
                                                        menu:MGAutoSaveVideoQualityMenu()];
    videoQuality.userInfo = @{@"enabled" : @(ffmpegAvailable)};
    videoQuality.helpText = MGL(@"AUTO_SAVE_VIDEO_QUALITY_HELP");

    return MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_QUALITY_HEADER"), @[
        [MGSetting menuCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_PHOTO_QUALITY_TITLE")
                                  icon:MGSettingsIcon(@"photo")
                                  menu:MGAutoSavePhotoQualityMenu()],
        videoQuality,
    ],
                           nil);
}

+ (NSDictionary *)feedbackSection {
    return MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_HISTORY_HEADER"), @[
        MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_KEEP_DOWNLOAD_HISTORY_TITLE")
                                       icon:MGSettingsIcon(@"history")
                                defaultsKey:kMGAutoSaveKeepHistoryKey],
                           MGL(@"AUTO_SAVE_KEEP_HISTORY_HELP")),
    ],
                           nil);
}

+ (MGSetting *)surfaceRowWithTitle:(NSString *)title
                               icon:(NSString *)icon
                            summary:(NSString *)summary
                     surfaceClass:(Class)surfaceClass {
    MGSetting *row = [MGSetting navigationCellWithTitle:title
                                                 subtitle:@""
                                                     icon:MGSettingsIcon(icon)
                                           viewController:[[surfaceClass alloc] init]];
    row.userInfo = @{@"accessoryText" : summary};
    row.searchSectionsProvider = ^NSArray * {
        return [surfaceClass searchSections];
    };
    row.helpText = MGL(@"AUTO_SAVE_SURFACE_ROW_HELP");
    return row;
}

+ (NSDictionary *)surfacesSection {
    return MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_SURFACES_HEADER"), @[
        [self surfaceRowWithTitle:MGL(@"STORIES_OTHER_STORIES_TITLE")
                             icon:@"story"
                          summary:MGStoryAutoSaveSettingsSummary()
                     surfaceClass:[MGAutoSaveStoriesSettingsViewController class]],
        [self surfaceRowWithTitle:MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE")
                             icon:@"messages"
                          summary:MGDirectAutoSaveSettingsSummary()
                     surfaceClass:[MGAutoSaveMessagesSettingsViewController class]],
        [self surfaceRowWithTitle:MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE")
                             icon:@"instants"
                          summary:MGInstantsAutoSaveSettingsSummary()
                     surfaceClass:[MGAutoSaveInstantsSettingsViewController class]],
    ],
                           nil);
}

+ (NSArray *)contentSections {
    return @[
        [self surfacesSection],
        [self destinationSection],
        [self qualitySection],
        [self feedbackSection],
    ];
}

+ (NSArray *)searchSections {
    return [self contentSections];
}

- (instancetype)init {
    return [super initWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_AUTO_SAVE_HEADER") sections:[[self class] contentSections] reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Refresh the per-surface summary accessory after editing a surface page.
    [self replaceSections:[[self class] contentSections]];
}

- (void)menuChanged:(UICommand *)command {
    [super menuChanged:command];
    // The Save To row's icon reflects the destination, so the row has to be rebuilt --
    // the built-in path only full-rebuilds pages that have hiddenProvider rows.
    if ([command.propertyList[@"defaultsKey"] isEqualToString:kMGAutoSaveDestinationKey])
        [self replaceSections:[[self class] contentSections]];
}

@end
