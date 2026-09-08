#import "MGStrings.h"
#import "MGGallerySettingsViewController.h"
#import "../../AssetUtils.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../UI/MGIGAlertPresenter.h"
#import "MGGalleryCoreDataStack.h"
#import "MGGalleryDeleteViewController.h"
#import "MGGalleryFile.h"
#import "MGGalleryGridDensity.h"
#import "MGGalleryHiddenSources.h"
#import "MGGalleryImportViewController.h"
#import "MGGalleryLockViewController.h"
#import "MGGalleryManager.h"

@interface MGGalleryHiddenSourcesViewController : MGSettingsViewController
@end

@implementation MGGalleryHiddenSourcesViewController

- (instancetype)init {
    return [super initWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_HIDDEN_SOURCES_TITLE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self rebuildSections];
}

- (void)rebuildSections {
    NSMutableArray<MGSetting *> *rows = [NSMutableArray array];
    NSArray<NSNumber *> *sources = @[
        @(MGGallerySourceFeed),
        @(MGGallerySourceStories),
        @(MGGallerySourceReels),
        @(MGGallerySourceProfile),
        @(MGGallerySourceDMs),
        @(MGGallerySourceThumbnail),
        @(MGGallerySourceInstants),
        @(MGGallerySourceAudioPage),
        @(MGGallerySourceComments),
        @(MGGallerySourceOther),
    ];
    for (NSNumber *sourceValue in sources) {
        MGGallerySource source = (MGGallerySource)sourceValue.integerValue;
        MGSetting *row = [MGSetting switchCellWithTitle:[MGGalleryFile labelForSource:source]
                                                     icon:MGSettingsIcon([MGGalleryFile symbolNameForSource:source])
                                              defaultsKey:@""];
        row.switchValueProvider = ^BOOL {
            return MGGallerySourceIsHidden(source);
        };
        row.switchChangeHandler = ^(BOOL hidden) {
            MGGallerySetSourceHidden(source, hidden);
        };
        [rows addObject:row];
    }
    // The note is about the list as a whole, so it stays a footer: repeated once
    // per source in an info sheet it would say the same thing eight times.
    [self replaceSections:@[ MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_SOURCES_HEADER"), rows, MGL(@"GALLERY_SOURCES_HIDE_SOURCE_HELP")) ]];
}

@end

static NSString *const kFavoritesAtTopKey = @"gallery_show_favorites_top";
static NSString *const kGalleryLongPressTabKey = @"gallery_quick_access_tab";
static NSString *const kGalleryQuickAccessDisabledValue = @"none";

@interface MGGalleryStorageStats : NSObject
@property (nonatomic, assign) NSInteger totalFiles;
@property (nonatomic, assign) NSInteger imageCount;
@property (nonatomic, assign) NSInteger videoCount;
@property (nonatomic, assign) NSInteger audioCount;
@property (nonatomic, assign) long long totalSize;
@end

@implementation MGGalleryStorageStats
@end

@interface MGGallerySettingsViewController ()
@property (nonatomic, strong) MGGalleryStorageStats *stats;
@end

@implementation MGGallerySettingsViewController

+ (NSArray *)searchSections {
    return @[
        MGTopicSection(MGL(@"ALERT_ACTION_STORAGE"), @[
            [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_TOTAL_TITLE")
                                  subtitle:MGL(@"GALLERY_GALLERY_SETTINGS_GALLERY_STORAGE_FILE_COUNT_SUBTITLE")
                                      icon:MGSettingsIcon(@"info")],
            [MGSetting valueCellWithTitle:MGL(@"GALLERY_GALLERY_FILTER_IMAGES_TITLE")
                                  subtitle:MGL(@"GALLERY_GALLERY_SETTINGS_SAVED_IMAGE_COUNT_SUBTITLE")
                                      icon:MGSettingsIcon(@"photo")],
            [MGSetting valueCellWithTitle:MGL(@"GALLERY_GALLERY_FILTER_VIDEOS_TITLE")
                                  subtitle:MGL(@"GALLERY_GALLERY_SETTINGS_SAVED_VIDEO_COUNT_SUBTITLE")
                                      icon:MGSettingsIcon(@"video")],
            [MGSetting valueCellWithTitle:MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE")
                                  subtitle:MGL(@"GALLERY_GALLERY_SETTINGS_SAVED_AUDIO_COUNT_SUBTITLE")
                                      icon:MGSettingsIcon(@"audio")]
        ],
                        nil),
        MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_BROWSING_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_SHOW_FAVORITES_TOP_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:kFavoritesAtTopKey],
                               MGL(@"GALLERY_BROWSING_SHOW_FAVORITES_TOP_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_SHOW_FILES_SUBFOLDERS_TITLE")
                                           icon:MGSettingsIcon(@"folder")
                                    defaultsKey:kMGGalleryFlatBrowsingKey],
                               MGL(@"GALLERY_BROWSING_SHOW_FILES_SUBFOLDERS_HELP")),
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_HIDDEN_SOURCES_TITLE")
                                           subtitle:@""
                                               icon:MGSettingsIcon(@"eye_off")
                                     viewController:[MGGalleryHiddenSourcesViewController new]],
                               MGL(@"GALLERY_VISIBILITY_HIDDEN_SOURCES_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_EDITING_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_ASK_REPLACE_ORIGINAL_TITLE")
                                           icon:MGSettingsIcon(@"left_right")
                                    defaultsKey:@"trim_gallery_prompt_replace"],
                               MGL(@"GALLERY_EDITING_ASK_REPLACE_ORIGINAL_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"NOTIFICATION_PREVIEW_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_MEDIA_INFO_TITLE")
                                           icon:MGSettingsIcon(@"info")
                                    defaultsKey:@"gallery_preview_show_metadata"],
                               MGL(@"GALLERY_PREVIEW_SHOW_MEDIA_INFO_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_LOCK_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_GALLERY_PASSCODE_LOCK_TITLE")
                                           icon:MGSettingsIcon(@"lock")
                                    defaultsKey:@""],
                               MGL(@"GALLERY_LOCK_PASSCODE_HELP")),
            [MGSetting buttonCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_CHANGE_PASSCODE_TITLE")
                                       subtitle:nil
                                           icon:MGSettingsIcon(@"key")
                                         action:^{
                                         }]
        ],
                        nil),
        MGTopicSection(MGL(@"DATA_BACKUP_TRANSFER_IMPORT_TITLE"), @[
            // A navigation row, not a button: this mirror feeds the settings search index, and a
            // button row's action is what search runs on tap — an empty one silently does nothing.
            // The framework pushes navViewController itself, so the result is actually reachable.
            // No folder context from search, so it imports to the gallery root (nil).
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_IMPORT_MEDIA_TITLE")
                                           subtitle:nil
                                               icon:MGSettingsIcon(@"media")
                                     viewController:[[MGGalleryImportViewController alloc] initWithDestinationFolderPath:nil]],
                               MGL(@"GALLERY_IMPORT_MEDIA_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"ALERT_ACTION_DELETE"), @[
            MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"GALLERY_GALLERY_DELETE_DELETE_FILES_TITLE")
                                       subtitle:nil
                                           icon:MGSettingsIcon(@"trash")
                                         action:^{
                                         }],
                               MGL(@"GALLERY_DELETE_FILES_HELP"))
        ],
                        nil)
    ];
}

- (instancetype)init {
    return [super initWithTitle:MGL(@"GALLERY_GENERAL_GALLERY_SETTINGS_TITLE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self reloadStats];
    [self rebuildSections];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadStats];
    [self rebuildSections];
}

- (void)reloadStats {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSFetchRequest *req = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    NSArray<MGGalleryFile *> *files = [ctx executeFetchRequest:req error:nil] ?: @[];

    MGGalleryStorageStats *stats = [MGGalleryStorageStats new];
    for (MGGalleryFile *file in files) {
        stats.totalFiles += 1;
        stats.totalSize += file.fileSize;
        if (file.mediaType == MGGalleryMediaTypeAudio) {
            stats.audioCount += 1;
        } else if (file.mediaType == MGGalleryMediaTypeVideo) {
            stats.videoCount += 1;
        } else {
            stats.imageCount += 1;
        }
    }
    self.stats = stats;
}

- (NSString *)formattedSize:(long long)bytes {
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

- (void)rebuildSections {
    NSMutableArray *sections = [NSMutableArray array];

    [sections addObject:MGTopicSection(MGL(@"ALERT_ACTION_STORAGE"), @[
                  [MGSetting valueCellWithTitle:MGL(@"SETTINGS_STORAGE_USAGE_TOTAL_TITLE")
                                        subtitle:[NSString stringWithFormat:MGL(@"GALLERY_GALLERY_SETTINGS_VALUE_FILES_VALUE_FORMAT"), (long)self.stats.totalFiles, [self formattedSize:self.stats.totalSize]]
                                            icon:MGSettingsIcon(@"info")],
                  [MGSetting valueCellWithTitle:MGL(@"GALLERY_GALLERY_FILTER_IMAGES_TITLE")
                                        subtitle:[NSString stringWithFormat:@"%ld", (long)self.stats.imageCount]
                                            icon:MGSettingsIcon(@"photo")],
                  [MGSetting valueCellWithTitle:MGL(@"GALLERY_GALLERY_FILTER_VIDEOS_TITLE")
                                        subtitle:[NSString stringWithFormat:@"%ld", (long)self.stats.videoCount]
                                            icon:MGSettingsIcon(@"video")],
                  [MGSetting valueCellWithTitle:MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE")
                                        subtitle:[NSString stringWithFormat:@"%ld", (long)self.stats.audioCount]
                                            icon:MGSettingsIcon(@"audio")]
              ],
                                        nil)];

    MGSetting *favoritesRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_SHOW_FAVORITES_TOP_TITLE") icon:MGSettingsIcon(@"heart") defaultsKey:kFavoritesAtTopKey],
                                                  MGL(@"GALLERY_BROWSING_SHOW_FAVORITES_TOP_HELP"));
    favoritesRow.action = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MGGalleryFavoritesSortPreferenceChanged" object:nil];
    };
    // Defaults ON; the backing pref stores the *disabled* state, so the switch inverts.
    MGSetting *pinFolderRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_PIN_FOLDER_BAR_TITLE") icon:MGSettingsIcon(@"pin") defaultsKey:@""],
                                                  MGL(@"GALLERY_BROWSING_PIN_FOLDER_BAR_HELP"));
    pinFolderRow.switchValueProvider = ^BOOL {
        return ![[NSUserDefaults standardUserDefaults] boolForKey:kMGGalleryFolderBarPinDisabledKey];
    };
    pinFolderRow.switchChangeHandler = ^(BOOL isOn) {
        [[NSUserDefaults standardUserDefaults] setBool:!isOn forKey:kMGGalleryFolderBarPinDisabledKey];
        [[NSNotificationCenter defaultCenter] postNotificationName:kMGGalleryGridControlsChangedNotification object:nil];
    };
    MGSetting *flatBrowsingRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_SHOW_FILES_SUBFOLDERS_TITLE") icon:MGSettingsIcon(@"folder") defaultsKey:kMGGalleryFlatBrowsingKey],
                                                     MGL(@"GALLERY_BROWSING_SHOW_FILES_SUBFOLDERS_HELP"));
    flatBrowsingRow.action = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kMGGalleryBrowsingScopeChangedNotification object:nil];
    };
    [sections addObject:MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_BROWSING_HEADER"), @[favoritesRow, pinFolderRow, flatBrowsingRow],
                                        nil)];

    [sections addObject:MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_EDITING_HEADER"), @[
                  MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_ASK_REPLACE_ORIGINAL_TITLE")
                                                 icon:MGSettingsIcon(@"left_right")
                                          defaultsKey:@"trim_gallery_prompt_replace"],
                                     MGL(@"GALLERY_EDITING_ASK_REPLACE_ORIGINAL_HELP"))
              ],
                                        nil)];

    MGSetting *accountFilterRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_ACCOUNT_ONLY_TITLE") icon:MGSettingsIcon(@"user_circle") defaultsKey:@"gallery_filter_current_account"],
                                                      MGL(@"GALLERY_VISIBILITY_ACCOUNT_ONLY_HELP"));
    __weak typeof(self) weakAccountSelf = self;
    accountFilterRow.action = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGGalleryHiddenSourcesDidChangeNotification object:nil];
        if ([MGUtils getBoolPref:@"gallery_filter_current_account"]) {
            [weakAccountSelf promptClaimUnassignedFiles];
        }
    };
    [sections addObject:MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_VISIBILITY_HEADER"), @[
                  accountFilterRow,
                  MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_HIDDEN_SOURCES_TITLE")
                                                 subtitle:@""
                                                     icon:MGSettingsIcon(@"eye_off")
                                           viewController:[MGGalleryHiddenSourcesViewController new]],
                                     MGL(@"GALLERY_VISIBILITY_HIDDEN_SOURCES_HELP"))
              ],
                                        nil)];

    // Grid section: pinch-to-zoom toggle. Defaults ON; the backing pref stores
    // the *disabled* state, so the switch inverts.
    MGSetting *pinchRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_PINCH_ZOOM_TITLE") icon:MGSettingsIcon(@"pinch") defaultsKey:@""],
                                              MGL(@"GALLERY_GRID_PINCH_ZOOM_HELP"));
    pinchRow.switchValueProvider = ^BOOL {
        return ![[NSUserDefaults standardUserDefaults] boolForKey:kMGGalleryGridPinchDisabledKey];
    };
    pinchRow.switchChangeHandler = ^(BOOL isOn) {
        [[NSUserDefaults standardUserDefaults] setBool:!isOn forKey:kMGGalleryGridPinchDisabledKey];
        [[NSNotificationCenter defaultCenter] postNotificationName:kMGGalleryGridControlsChangedNotification object:nil];
    };

    MGSetting *sourceUsernameRow = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_SHOW_SOURCE_USERNAME_TITLE") icon:MGSettingsIcon(@"user_circle") defaultsKey:@""],
                                                       MGL(@"GALLERY_GRID_SOURCE_USERNAME_HELP"));
    sourceUsernameRow.switchValueProvider = ^BOOL {
        return ![[NSUserDefaults standardUserDefaults] boolForKey:kMGGalleryGridShowSourceUsernameDisabledKey];
    };
    sourceUsernameRow.switchChangeHandler = ^(BOOL isOn) {
        [[NSUserDefaults standardUserDefaults] setBool:!isOn forKey:kMGGalleryGridShowSourceUsernameDisabledKey];
        [[NSNotificationCenter defaultCenter] postNotificationName:kMGGalleryGridControlsChangedNotification object:nil];
    };

    [sections addObject:MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_GRID_HEADER"), @[ pinchRow, sourceUsernameRow ],
                                        nil)];

    [sections addObject:MGTopicSection(MGL(@"NOTIFICATION_PREVIEW_HEADER"), @[
                  MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_MEDIA_INFO_TITLE")
                                                 icon:MGSettingsIcon(@"info")
                                          defaultsKey:@"gallery_preview_show_metadata"],
                                     MGL(@"GALLERY_PREVIEW_SHOW_MEDIA_INFO_HELP"))
              ],
                                        nil)];

    NSMutableArray *lockRows = [NSMutableArray array];

    __weak typeof(self) weakSelf = self;
    MGSetting *lockSwitch = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_GALLERY_PASSCODE_LOCK_TITLE") icon:MGSettingsIcon(@"lock") defaultsKey:@""],
                                                MGL(@"GALLERY_LOCK_PASSCODE_HELP"));
    lockSwitch.switchValueProvider = ^BOOL {
        return [MGGalleryManager sharedManager].isLockEnabled;
    };
    lockSwitch.switchChangeHandler = ^(BOOL isOn) {
        [weakSelf handleLockToggleEnabled:isOn];
    };
    [lockRows addObject:lockSwitch];

    MGSetting *changePasscode = [MGSetting buttonCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_CHANGE_PASSCODE_TITLE")
                                                            subtitle:nil
                                                                icon:MGSettingsIcon(@"key")
                                                              action:^{
                                                                  [MGGalleryLockViewController presentMode:MGGalleryLockModeChangePasscode
                                                                                         fromViewController:self
                                                                                                 completion:^(BOOL success){
                                                                                                 }];
                                                              }];
    changePasscode.enabledProvider = ^BOOL {
        return [MGGalleryManager sharedManager].isLockEnabled;
    };
    [lockRows addObject:changePasscode];

    [sections addObject:MGTopicSection(MGL(@"GALLERY_GALLERY_SETTINGS_LOCK_HEADER"), lockRows, nil)];

    MGSetting *importRow = MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"GALLERY_GALLERY_SETTINGS_IMPORT_MEDIA_TITLE")
                                                       subtitle:nil
                                                           icon:MGSettingsIcon(@"media")
                                                         action:^{
                                                             MGGalleryImportViewController *vc = [[MGGalleryImportViewController alloc] initWithDestinationFolderPath:self.importDestinationFolderPath];
                                                             [self.navigationController pushViewController:vc animated:YES];
                                                         }],
                                               MGL(@"GALLERY_IMPORT_MEDIA_HELP"));
    [sections addObject:MGTopicSection(MGL(@"DATA_BACKUP_TRANSFER_IMPORT_TITLE"), @[ importRow ],
                                        nil)];

    MGSetting *deleteRow = MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"GALLERY_GALLERY_DELETE_DELETE_FILES_TITLE")
                                                       subtitle:nil
                                                           icon:MGSettingsIcon(@"trash")
                                                         action:^{
                                                             MGGalleryDeleteViewController *vc = [[MGGalleryDeleteViewController alloc] initWithMode:MGGalleryDeletePageModeRoot];
                                                             __weak typeof(self) weakSelf = self;
                                                             vc.onDidDelete = ^{
                                                                 [weakSelf reloadStats];
                                                                 [weakSelf rebuildSections];
                                                                 [[NSNotificationCenter defaultCenter] postNotificationName:@"MGGalleryFavoritesSortPreferenceChanged" object:nil];
                                                             };
                                                             [self.navigationController pushViewController:vc animated:YES];
                                                         }],
                                               MGL(@"GALLERY_DELETE_FILES_HELP"));
    deleteRow.tintColor = [MGUtils MGColor_InstagramDestructive];
    deleteRow.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    [sections addObject:MGTopicSection(MGL(@"ALERT_ACTION_DELETE"), @[ deleteRow ], nil)];

    [self replaceSections:sections];
}

- (void)promptClaimUnassignedFiles {
    NSString *pk = [MGAccountManager currentAccountPK];
    if (pk.length == 0)
        return;
    NSUInteger count = [MGGalleryFile unassignedFileCount];
    if (count == 0)
        return;

    NSString *username = [MGAccountManager currentAccountUsername];
    NSString *who = username.length > 0 ? [@"@" stringByAppendingString:username] : MGL(@"GALLERY_GALLERY_SETTINGS_ACCOUNT_TEXT");
    NSString *message = [NSString stringWithFormat:MGL(@"GALLERY_SETTINGS_ASSIGN_UNASSIGNED_FILES_FORMAT"),
                                                   MGLP(@"COMMON_FILE_COUNT", (NSInteger)count), who];

    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"GALLERY_GALLERY_SETTINGS_CLAIM_EXISTING_FILES_QUESTION")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_NOT_NOW")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ASSIGN")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  [MGGalleryFile claimUnassignedFilesForAccountPK:pk username:username];
                                                                                  [[NSNotificationCenter defaultCenter] postNotificationName:MGGalleryHiddenSourcesDidChangeNotification object:nil];
                                                                              }]
                                                ]];
}

- (void)handleLockToggleEnabled:(BOOL)enabled {
    MGGalleryManager *mgr = [MGGalleryManager sharedManager];
    if (enabled && !mgr.isLockEnabled) {
        __weak typeof(self) weakSelf = self;
        [MGGalleryLockViewController presentMode:MGGalleryLockModeSetPasscode
                               fromViewController:self
                                       completion:^(BOOL success) {
                                           [weakSelf rebuildSections];
                                       }];
        return;
    }

    if (enabled && mgr.isLockEnabled) {
        [self rebuildSections];
        return;
    }

    if (!enabled && !mgr.isLockEnabled) {
        [self rebuildSections];
        return;
    }

    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"GALLERY_GALLERY_SETTINGS_DISABLE_PASSCODE_TEXT")
                                                message:MGL(@"GALLERY_GALLERY_SETTINGS_GALLERY_NO_LONGER_REQUIRE_AUTHENTICATION_OPEN_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:^{
                                                                                  [self rebuildSections];
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DISABLE")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [mgr removePasscode];
                                                                                  [self rebuildSections];
                                                                              }],
                                                ]];
}

@end
