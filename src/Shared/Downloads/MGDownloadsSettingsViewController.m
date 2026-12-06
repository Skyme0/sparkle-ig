#import "MGStrings.h"
#import "MGDownloadsSettingsViewController.h"

#import "../../App/MGStartupHooks.h"
#import "../../AssetUtils.h"
#import "../../Settings/MGSetting.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../../Utils.h"
#import "../AutoSave/MGAutoSaveSettingsViewController.h"
#import "../MediaDownload/MGMediaFFmpeg.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "MGDownloadBackgroundKeeper.h"
#import "MGDownloadTypes.h"
#import "MGFileNamesSettingsViewController.h"

@implementation MGDownloadsSettingsViewController

+ (UIMenu *)audioPageDefaultActionMenu {
    NSArray<NSDictionary *> *items = @[
        @{@"title" : MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES"), @"value" : @"files", @"icon" : @"audio_download"},
        @{@"title" : MGL(@"ALERT_ACTION_SHARE_AUDIO"), @"value" : @"share", @"icon" : @"share"},
        @{@"title" : MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY"), @"value" : @"gallery", @"icon" : @"martygram_gallery"},
        @{@"title" : MGL(@"ALERT_ACTION_PLAY_AUDIO"), @"value" : @"play", @"icon" : @"play"},
        @{@"title" : MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL"), @"value" : @"copy_url", @"icon" : @"link"},
        @{@"title" : MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT"), @"value" : @"none", @"icon" : @"action"}
    ];
    NSMutableArray<UICommand *> *commands = [NSMutableArray array];
    for (NSDictionary *item in items) {
        [commands addObject:[UICommand commandWithTitle:item[@"title"]
                                                  image:[MGAssetUtils menuIconNamed:item[@"icon"]]
                                                 action:@selector(menuChanged:)
                                           propertyList:@{@"defaultsKey" : @"downloads_audio_page_default_action", @"value" : item[@"value"], @"iconName" : item[@"icon"]}]];
    }
    return [UIMenu menuWithChildren:commands];
}

+ (NSArray *)contentSections {
    BOOL ffmpegAvailable = [MGMediaFFmpeg isAvailable];
    if (!ffmpegAvailable) {
        // No FFmpeg = no DASH merge for ANY account, so this is a hard global
        // constraint, not a per-account choice. Write it globally (direct).
        [[NSUserDefaults standardUserDefaults] setObject:@"high_ignore_dash" forKey:@"downloads_video_quality"];
    }

    MGSetting *videoQualitySetting = [MGSetting menuCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_DEFAULT_VIDEO_QUALITY_TITLE")
                                                           subtitle:(ffmpegAvailable ? @"" : MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_REQUIRES_FFMPEGKIT_TEXT"))
                                                           icon:MGSettingsIcon(@"video")
                                                               menu:MGMediaVideoQualityMenu()];
    videoQualitySetting.userInfo = @{@"enabled" : @(ffmpegAvailable)};
    videoQualitySetting.helpText = MGL(@"DOWNLOADS_QUALITY_DEFAULT_VIDEO_HELP");

    MGSetting *encodingSettings = [MGSetting navigationCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_ENCODING_SETTINGS_TITLE")
                                                              subtitle:(ffmpegAvailable ? @"" : MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_REQUIRES_FFMPEGKIT_TEXT"))
                                                              icon:MGSettingsIcon(@"settings")
                                                        viewController:[MGMediaQualityManager encodingSettingsViewController]];
    encodingSettings.userInfo = @{@"enabled" : @(ffmpegAvailable)};
    encodingSettings.helpText = MGL(@"DOWNLOADS_QUALITY_ENCODING_SETTINGS_HELP");
    encodingSettings.searchSectionsProvider = ^NSArray * {
        return [MGMediaQualityManager encodingSettingsSearchSections];
    };

    MGSetting *encodingLogs = [MGSetting navigationCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_VIEW_ENCODING_LOGS_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"logs")
                                                    viewController:[MGMediaFFmpeg logsViewController]];
    encodingLogs.userInfo = @{@"enabled" : @YES};
    encodingLogs.helpText = MGL(@"DOWNLOADS_QUALITY_ENCODING_LOGS_HELP");

    // Without FFmpeg the section-wide requirement notice is the message that
    // matters, so that one stays a footer.
    NSString *qualityFooter = ffmpegAvailable ? nil : MGL(@"DOWNLOADS_QUALITY_OPTIONS_FOOTER");

    MGSetting *autoSave = [MGSetting navigationCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_AUTO_SAVE_HEADER")
                                                      subtitle:@""
                                                          icon:MGSettingsIcon(@"download")
                                                viewController:[MGAutoSaveSettingsViewController new]];
    autoSave.helpText = MGL(@"DOWNLOADS_AUTO_SAVE_HELP");
    autoSave.searchSectionsProvider = ^NSArray * {
        return [MGAutoSaveSettingsViewController searchSections];
    };

    return @[
        MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_AUTO_SAVE_HEADER"), @[ autoSave ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_BEHAVIOR_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_DETECT_DUPLICATE_DOWNLOADS_TITLE")
                                           icon:MGSettingsIcon(@"duplicate")
                                    defaultsKey:kMGDownloadDetectDuplicatesKey],
                               MGL(@"DOWNLOADS_BEHAVIOR_DETECT_DUPLICATES_HELP")),
            MGSettingWithHelp([MGSetting stepperCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_PARALLEL_DOWNLOADS_TITLE")
                                        subtitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_VALUE_CONCURRENT_VALUE_SUBTITLE")
                                            icon:MGSettingsIcon(@"parallel")
                                     defaultsKey:kMGDownloadMaxConcurrentKey
                                             min:1
                                             max:4
                                            step:1
                                           label:MGL(@"SETTINGS_STORAGE_USAGE_DOWNLOADS_TEXT")
                                   singularLabel:@"download"],
                               MGL(@"DOWNLOADS_BEHAVIOR_PARALLEL_DOWNLOADS_HELP")),
            ({
                MGSetting *background = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_BACKGROUND_DOWNLOADS_TITLE")
                                                                    icon:MGSettingsIcon(@"exit")
                                                             defaultsKey:kMGDownloadBackgroundKey];
                background.reloadsTableOnSwitchChange = YES; // grey out / re-enable the notification row live
                background.helpText = MGL(@"DOWNLOADS_BEHAVIOR_BACKGROUND_DOWNLOADS_HELP");
                background;
            }),
            ({
                MGSetting *notify = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_BACKGROUND_NOTIFICATION_TITLE")
                                                                icon:MGSettingsIcon(@"notification")
                                                         defaultsKey:kMGDownloadBackgroundNotificationKey];
                notify.switchChangeHandler = ^(BOOL isOn) {
                    [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:MGEffectivePreferenceKey(kMGDownloadBackgroundNotificationKey)];
                    // Asked for only on the way on, so simply opening this page
                    // never triggers a system permission prompt.
                    if (isOn)
                        [MGDownloadBackgroundKeeper requestNotificationAuthorization];
                };
                notify.enabledProvider = ^BOOL {
                    return [MGUtils getBoolPref:kMGDownloadBackgroundKey];
                };
                notify.helpText = MGL(@"DOWNLOADS_BEHAVIOR_BACKGROUND_NOTIFICATION_HELP");
                notify;
            }),
        ],
                        nil),
        MGTopicSection(MGL(@"DOWNLOADS_SAVING_HEADER"), @[
            ({
                MGSetting *toggle = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_SAVE_CUSTOM_ALBUM_TITLE")
                                                                icon:MGSettingsIcon(@"photo_gallery")
                                                         defaultsKey:@"downloads_photos_album_enabled"];
                toggle.reloadsTableOnSwitchChange = YES;
                toggle.helpText = MGL(@"DOWNLOADS_BEHAVIOR_CUSTOM_ALBUM_HELP");
                toggle;
            }),
            ({
                MGSetting *album = [MGSetting textFieldCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_ALBUM_NAME_TITLE")
                                                           placeholder:MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE")
                                                          keyboardType:UIKeyboardTypeDefault
                                                           defaultsKey:@"downloads_photos_album"];
                album.icon = MGSettingsIcon(@"folder");
                album.enabledProvider = ^BOOL {
                    return [MGUtils getBoolPref:@"downloads_photos_album_enabled"];
                };
                album.helpText = MGL(@"DOWNLOADS_BEHAVIOR_ALBUM_NAME_HELP");
                album;
            }),
            [MGFileNamesSettingsViewController navigationSetting],
            MGSettingWithHelp([MGSetting stepperCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_HISTORY_LIMIT_TITLE")
                                        subtitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_VALUE_SAVED_VALUE_SUBTITLE")
                                            icon:MGSettingsIcon(@"history")
                                     defaultsKey:kMGDownloadHistoryLimitKey
                                             min:50
                                             max:1000
                                            step:50
                                           label:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_ENTRIES_TEXT")
                                   singularLabel:@"entry"],
                               MGL(@"DOWNLOADS_BEHAVIOR_HISTORY_LIMIT_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"AUTO_SAVE_AUTO_SAVE_SETTINGS_QUALITY_HEADER"), @[
            ({
                MGSetting *toggle = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_FETCH_4K_IMAGES_TITLE")
                                                                icon:MGSettingsIcon(@"web")
                                                         defaultsKey:@"downloads_fetch_4k_images"];
                toggle.switchChangeHandler = ^(BOOL isOn) {
                    [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:MGEffectivePreferenceKey(@"downloads_fetch_4k_images")];
                    if (!isOn) {
                        NSString *qualityKey = MGEffectivePreferenceKey(@"downloads_photo_quality");
                        NSString *quality = [[NSUserDefaults standardUserDefaults] stringForKey:qualityKey];
                        if ([quality isEqualToString:@"max"]) {
                            [[NSUserDefaults standardUserDefaults] setObject:@"high" forKey:qualityKey];
                        }
                    }
                };
                toggle.reloadsTableOnSwitchChange = YES;
                toggle.helpText = MGL(@"DOWNLOADS_QUALITY_FETCH_4K_HELP");
                toggle;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_ENHANCED_MEDIA_RESOLUTION_TITLE")
                                           icon:MGSettingsIcon(@"hd")
                                    defaultsKey:@"downloads_enhanced_media_resolution"],
                               MGL(@"DOWNLOADS_QUALITY_ENHANCED_RESOLUTION_HELP")),
            MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_DEFAULT_PHOTO_QUALITY_TITLE")
                                         icon:MGSettingsIcon(@"photo")
                                         menu:MGMediaPhotoQualityMenu()],
                               MGL(@"DOWNLOADS_QUALITY_DEFAULT_PHOTO_HELP")),
            videoQualitySetting,
            encodingSettings,
            encodingLogs
        ],
                        qualityFooter),
        [self audioSection]
    ];
}

// The "Audio Downloads" master toggle gates every other audio action tweak-wide.
// The dependent cells stay visible (and keep their stored value) but are disabled
// while the master is off.
+ (NSDictionary *)audioSection {
    BOOL (^audioEnabled)(void) = ^BOOL {
        return [MGUtils getBoolPref:@"downloads_audio_enabled"];
    };

    MGSetting *master = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_AUDIO_DOWNLOADS_TITLE") icon:MGSettingsIcon(@"audio_download") defaultsKey:@"downloads_audio_enabled"];
    master.switchChangeHandler = ^(BOOL isOn) {
        [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:MGEffectivePreferenceKey(@"downloads_audio_enabled")];
        if (isOn)
            MGInstallEnabledFeatureHooks();
    };
    master.reloadsTableOnSwitchChange = YES; // grey out / re-enable the dependents live
    master.helpText = MGL(@"DOWNLOADS_AUDIO_MASTER_HELP");

    MGSetting *pageButton = [MGSetting switchCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_AUDIO_PAGE_BUTTON_TITLE") icon:MGSettingsIcon(@"audio_page") defaultsKey:@"downloads_audio_page_button"];
    pageButton.enabledProvider = audioEnabled;

    MGSetting *pageDefault = MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_AUDIO_PAGE_DEFAULT_ACTION_TITLE") icon:MGSettingsIcon(@"action") menu:[self audioPageDefaultActionMenu]], MGSettingsIcon(@"action"));
    pageDefault.helpText = MGL(@"DOWNLOADS_AUDIO_PAGE_DEFAULT_ACTION_HELP");
    pageDefault.enabledProvider = audioEnabled;

    return MGTopicSection(MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE"), @[ master, pageButton, pageDefault ], nil);
}

+ (NSArray *)searchSections {
    return [self contentSections];
}

- (instancetype)init {
    return [super initWithTitle:MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_DOWNLOADS_SETTINGS_TEXT") sections:[[self class] contentSections] reduceMargin:NO];
}

@end
