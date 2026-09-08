#import "MGStrings.h"
#import "MGNotificationSettingsProvider.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../MGPreferenceAvailability.h"
#import "../MGTopicSettingsSupport.h"

@implementation MGNotificationSettingsProvider

+ (NSArray<NSDictionary *> *)mg_featureSectionsForHaptics:(BOOL)haptics {
    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];

    for (NSDictionary *sectionInfo in MGNotificationPreferenceSections()) {
        NSMutableArray<MGSetting *> *rows = [NSMutableArray array];
        for (NSDictionary *item in sectionInfo[@"items"] ?: @[]) {
            NSString *identifier = item[@"identifier"];
            NSString *title = item[@"title"] ?: MGL(@"SETTINGS_NOTIFICATION_FEATURE_TEXT");
            NSString *iconName = item[@"iconName"] ?: @"info";
            MGSetting *setting = [MGSetting switchCellWithTitle:title
                                                         subtitle:@""
                                                             icon:MGSettingsIcon(iconName)
                                                      defaultsKey:haptics ? MGNotificationHapticDefaultsKey(identifier) : MGNotificationDefaultsKey(identifier)];
            setting.userInfo = @{@"defaultValue" : @YES};
            [rows addObject:setting];
        }

        NSString *sectionTitle = sectionInfo[@"title"] ?: @"";
        [sections addObject:MGTopicSection(sectionTitle, [rows copy], nil)];
    }

    return [sections copy];
}

+ (void)mg_showNextNotificationPreview {
    static NSUInteger toneIndex = 0;

    NSArray<NSDictionary *> *configs = @[
        @{
            @"title" : MGL(@"SETTINGS_NOTIFICATION_SAVED_GALLERY_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_SUCCESS_TONE_TEXT"),
            @"iconResource" : @"circle_check_filled",
            @"tone" : @(MGNotificationToneSuccess)
        },
        @{
            @"title" : MGL(@"SETTINGS_NOTIFICATION_SOMETHING_WENT_WRONG_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_ERROR_TONE_TEXT"),
            @"iconResource" : @"error_filled",
            @"tone" : @(MGNotificationToneError)
        },
        @{
            @"title" : MGL(@"SETTINGS_NOTIFICATION_HEADS_UP_TEXT"),
            @"subtitle" : MGL(@"SETTINGS_NOTIFICATION_NOTIFICATION_PREVIEW_INFO_TONE_TEXT"),
            @"iconResource" : @"info_filled",
            @"tone" : @(MGNotificationToneInfo)
        }
    ];

    NSDictionary *config = configs[toneIndex % configs.count];
    toneIndex++;

    MGNotify(kMGNotificationSettingsClearCache,
              config[@"title"],
              config[@"subtitle"],
              config[@"iconResource"],
              [config[@"tone"] unsignedIntegerValue]);
}

+ (NSArray *)sections {
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        MGTopicSection(MGL(@"NOTIFICATION_APPEARANCE_HEADER"), @[
            [MGSetting switchCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_GLOW_TITLE")
                                   subtitle:MGL(@"NOTIFICATION_APPEARANCE_SHOW_GLOW_EFFECT_AROUND_NOTIFICATIONS_SUBTITLE")
                                defaultsKey:kMGNotificationPillGlowEnabledKey],
            [MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_LIQUID_GLASS_TITLE")
                                   subtitle:(MGPrefIsAvailable(kMGNotificationPillLiquidGlassEnabledKey)
                                                 ? MGL(@"SETTINGS_NOTIFICATION_RENDER_NOTIFICATIONS_IOS_LIQUID_GLASS_TEXT")
                                                 : MGL(@"SETTINGS_NOTIFICATION_REQUIRES_IOS_LATER_TEXT"))
                                   defaultsKey:kMGNotificationPillLiquidGlassEnabledKey],
            [MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_DOWNLOAD_PROGRESS_TITLE")
                                 subtitle:@""
                                     menu:MGNotificationProgressSubtitleStyleMenu()],
            [MGSetting menuCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_POSITION_TITLE")
                                 subtitle:@""
                                     menu:MGNotificationPillPositionMenu()],
            [MGSetting stepperCellWithTitle:MGL(@"NOTIFICATION_APPEARANCE_DURATION_TITLE")
                                    subtitle:MGL(@"NOTIFICATION_APPEARANCE_DISMISS_AFTER_SUBTITLE")
                                 defaultsKey:kMGNotificationPillDurationKey
                                         min:0.5
                                         max:5.0
                                        step:0.25
                                       label:MGL(@"NOTIFICATION_APPEARANCE_DURATION_UNIT")
                               singularLabel:@" second"]
        ],
                        nil),
        MGTopicSection(MGL(@"NOTIFICATION_PREVIEW_HEADER"), @[
            [MGSetting buttonCellWithTitle:MGL(@"NOTIFICATION_PREVIEW_TEST_NOTIFICATION_TITLE")
                                   subtitle:@""
                                       icon:nil
                                     action:^{
                                         [self mg_showNextNotificationPreview];
                                     }]
        ],
                        nil),
        MGTopicSection(@"", @[
            [MGSetting navigationCellWithTitle:MGL(@"NOTIFICATION_PREVIEW_HAPTICS_TITLE")
                                       subtitle:@""
                                           icon:MGSettingsIcon(@"haptics")
                                    navSections:[self mg_featureSectionsForHaptics:YES]]
        ],
                        nil)
    ]];

    [sections addObjectsFromArray:[self mg_featureSectionsForHaptics:NO]];
    return [sections copy];
}

@end
