#import "MGStrings.h"
#import "MGStorageUsageViewController.h"

#import "../Shared/Avatars/MGAvatarCache.h"
#import "../Shared/MGStoragePaths.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Utils.h"
#import "MGTopicSettingsSupport.h"
#import "../Shared/UI/MGNotificationCenter.h"

@interface MGStorageUsageViewController ()
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *breakdown;
@end

@implementation MGStorageUsageViewController

- (instancetype)init {
    return [super initWithTitle:MGL(@"ALERT_ACTION_STORAGE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self reloadStatsAndRebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadStatsAndRebuild];
}

- (void)reloadStatsAndRebuild {
    self.breakdown = [MGStoragePaths storageBreakdown];
    [self rebuildSections];
}

- (NSString *)formattedKey:(NSString *)key {
    unsigned long long bytes = [self.breakdown[key] unsignedLongLongValue];
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

- (void)rebuildSections {
    NSMutableArray *sections = [NSMutableArray array];

    [sections addObject:MGTopicSection(MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_OVERVIEW_HEADER"), @[
                  [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_TOTAL_TITLE")
                                        subtitle:[self formattedKey:@"total"]
                                            icon:MGSettingsIcon(@"info")],
              ],
                                        MGL(@"SETTINGS_STORAGE_USAGE_DEVICE_STORAGE_USED_MARTYGRAM_DATA_INSTAGRAM_S_OWN_CACHE_FOOTER"))];

    [sections addObject:MGTopicSection(MGL(@"SETTINGS_STORAGE_USAGE_BREAKDOWN_HEADER"), @[
                  [MGSetting valueCellWithTitle:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                        subtitle:[self formattedKey:@"gallery"]
                                            icon:MGSettingsIcon(@"martygram_gallery")],
                  [MGSetting valueCellWithTitle:MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE")
                                        subtitle:[self formattedKey:MGL(@"SETTINGS_STORAGE_USAGE_DOWNLOADS_TEXT")]
                                            icon:MGSettingsIcon(@"download")],
                  [MGSetting valueCellWithTitle:MGL(@"ALERT_ACTION_DELETED_MESSAGES")
                                        subtitle:[self formattedKey:@"deletedMessages"]
                                            icon:MGSettingsIcon(@"channels")],
                  [MGSetting valueCellWithTitle:MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE")
                                        subtitle:[self formattedKey:@"profileAnalyzer"]
                                            icon:MGSettingsIcon(@"profile_analyzer")],
                  [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_PROFILE_PICTURES_TITLE")
                                        subtitle:[self formattedKey:@"avatars"]
                                            icon:MGSettingsIcon(@"user_circle")],
                  [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_FONTS_TITLE")
                                        subtitle:[self formattedKey:@"fonts"]
                                            icon:MGSettingsIcon(@"text")],
                  [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_LANGUAGE_PACKS_TITLE")
                                        subtitle:[self formattedKey:@"languages"]
                                            icon:MGSettingsIcon(@"translate")],
              ],
                                        nil)];

    MGSetting *clearAvatars = [MGSetting buttonCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_CLEAR_CACHED_PROFILE_PICTURES_TITLE")
                                                      subtitle:nil
                                                          icon:MGSettingsIcon(@"user_circle")
                                                        action:^{
                                                            [self confirmClearAvatars];
                                                        }];
    clearAvatars.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearAvatars.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    [sections addObject:MGTopicSection(MGL(@"SETTINGS_STORAGE_USAGE_PROFILE_PICTURES_TITLE"), @[ clearAvatars ],
                                        MGL(@"SETTINGS_STORAGE_USAGE_PROFILE_PICTURES_SHARED_CACHE_REUSED_ACROSS_MARTYGRAM_CLEARING_FREES_FOOTER"))];

    [self replaceSections:sections];
}

- (void)confirmClearAvatars {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"SETTINGS_STORAGE_USAGE_CLEAR_CACHED_PROFILE_PICTURES_QUESTION")
                                                message:MGL(@"SETTINGS_STORAGE_USAGE_REMOVES_DEVICE_PROFILE_PICTURES_THEY_RE_DOWNLOAD_NEXT_SHOWN_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [[MGAvatarCache shared] purge];
                                                                                  [self reloadStatsAndRebuild];
                                                                                  MGNotify(kMGNotificationSettingsClearCache, MGL(@"SETTINGS_STORAGE_USAGE_PROFILE_PICTURES_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

@end
