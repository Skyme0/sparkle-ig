#import "MGStrings.h"
#import "MGDataSettingsProvider.h"
#import <UIKit/UIKit.h>

#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../MGSettingsTransferManager.h"
#import "../MGStorageUsageViewController.h"
#import "../MGTopicSettingsSupport.h"

#pragma mark - Export / Import selection

@interface MGSettingsTransferSelectionViewController : MGSettingsViewController
@property (nonatomic, assign) BOOL importMode;
@property (nonatomic, assign) BOOL includeSettings;
@property (nonatomic, assign) BOOL includeGallery;
@property (nonatomic, assign) BOOL includeDeletedMessages;
@property (nonatomic, assign) BOOL includeProfileAnalyzer;
- (instancetype)initWithImportMode:(BOOL)importMode;
@end

@implementation MGSettingsTransferSelectionViewController

- (instancetype)initWithImportMode:(BOOL)importMode {
    if ((self = [super initWithTitle:(importMode ? MGL(@"DATA_BACKUP_TRANSFER_IMPORT_TITLE") : MGL(@"DATA_BACKUP_TRANSFER_EXPORT_TITLE")) sections:@[] reduceMargin:NO])) {
        _importMode = importMode;
        _includeSettings = YES;
        _includeGallery = YES;
        _includeDeletedMessages = YES;
        _includeProfileAnalyzer = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self setupTransferActionItem];
    [self rebuildSections];
    [self updateActionEnabled];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self setupTransferActionItem];
    [self updateActionEnabled];
}

- (void)setupTransferActionItem {
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[MGAssetUtils instagramIconNamed:(self.importMode ? @"arrow_down" : @"arrow_up")]
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(runTransfer)];
    self.navigationItem.rightBarButtonItem.tintColor = [MGUtils MGColor_InstagramPrimaryText];
}

- (void)rebuildSections {
    MGSetting *settingsRow = [MGSetting buttonCellWithTitle:MGL(@"DATA_GENERAL_SETTINGS_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"settings")
                                                       action:^{
                                                           self.includeSettings = !self.includeSettings;
                                                           [self rebuildSections];
                                                           [self updateActionEnabled];
                                                       }];
    settingsRow.userInfo = @{@"checkmarked" : @(self.includeSettings)};

    MGSetting *galleryRow = [MGSetting buttonCellWithTitle:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                                    subtitle:@""
                                                        icon:MGSettingsIcon(@"martygram_gallery")
                                                      action:^{
                                                          self.includeGallery = !self.includeGallery;
                                                          [self rebuildSections];
                                                          [self updateActionEnabled];
                                                      }];
    galleryRow.userInfo = @{@"checkmarked" : @(self.includeGallery)};

    MGSetting *deletedMessagesRow = [MGSetting buttonCellWithTitle:MGL(@"ALERT_ACTION_DELETED_MESSAGES")
                                                            subtitle:@""
                                                                icon:MGSettingsIcon(@"channels")
                                                              action:^{
                                                                  self.includeDeletedMessages = !self.includeDeletedMessages;
                                                                  [self rebuildSections];
                                                                  [self updateActionEnabled];
                                                              }];
    deletedMessagesRow.userInfo = @{@"checkmarked" : @(self.includeDeletedMessages)};

    MGSetting *profileAnalyzerRow = [MGSetting buttonCellWithTitle:MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE")
                                                            subtitle:@""
                                                                icon:MGSettingsIcon(@"profile_analyzer")
                                                              action:^{
                                                                  self.includeProfileAnalyzer = !self.includeProfileAnalyzer;
                                                                  [self rebuildSections];
                                                                  [self updateActionEnabled];
                                                              }];
    profileAnalyzerRow.userInfo = @{@"checkmarked" : @(self.includeProfileAnalyzer)};

    NSString *footer = self.importMode
                           ? MGL(@"SETTINGS_DATA_PREFERENCES_RESTORED_REPLACING_CURRENT_VALUES_IMPORTED_SCOPE_GALLERY_DELETED_TEXT")
                           : nil;
    NSArray *sections = @[ MGTopicSection(@"", @[ settingsRow, galleryRow, deletedMessagesRow, profileAnalyzerRow ], footer) ];
    [self replaceSections:sections];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    MGSetting *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    if (row.userInfo[@"checkmarked"]) {
        BOOL checked = [row.userInfo[@"checkmarked"] boolValue];
        if (checked) {
            UIImageView *checkmarkView = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"circle_check_filled"]];
            checkmarkView.tintColor = [MGUtils MGColor_InstagramBlue];
            cell.accessoryView = checkmarkView;
        } else {
            cell.accessoryView = nil;
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
    }
    return cell;
}

- (void)updateActionEnabled {
    self.navigationItem.rightBarButtonItem.enabled = self.includeSettings || self.includeGallery || self.includeDeletedMessages || self.includeProfileAnalyzer;
}

- (void)runTransfer {
    if (!(self.includeSettings || self.includeGallery || self.includeDeletedMessages || self.includeProfileAnalyzer))
        return;
    UIViewController *presenter = self.navigationController ?: self;
    if (self.importMode) {
        [[MGSettingsTransferManager sharedManager] importFromController:presenter includeSettings:self.includeSettings includeGallery:self.includeGallery includeDeletedMessages:self.includeDeletedMessages includeProfileAnalyzer:self.includeProfileAnalyzer];
    } else {
        [[MGSettingsTransferManager sharedManager] exportFromController:presenter includeSettings:self.includeSettings includeGallery:self.includeGallery includeDeletedMessages:self.includeDeletedMessages includeProfileAnalyzer:self.includeProfileAnalyzer];
    }
}

@end

UIViewController *MGDataGalleryExportViewController(void) {
    MGSettingsTransferSelectionViewController *vc = [[MGSettingsTransferSelectionViewController alloc] initWithImportMode:NO];
    vc.includeSettings = NO;
    vc.includeDeletedMessages = NO;
    vc.includeProfileAnalyzer = NO;
    return vc;
}

#pragma mark - Provider

@implementation MGDataSettingsProvider

+ (MGSetting *)rootSetting {
    MGSetting *resetAllSettings = [MGSetting buttonCellWithTitle:MGL(@"DATA_GENERAL_RESET_ALL_SETTINGS_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"arrow_ccw")
                                                            action:^(void) {
                                                                UIWindowScene *scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
                                                                UIViewController *presenter = scene.windows.firstObject.rootViewController;
                                                                while (presenter.presentedViewController)
                                                                    presenter = presenter.presentedViewController;
                                                                [[MGSettingsTransferManager sharedManager] resetAllSettingsFromController:presenter];
                                                            }];
    resetAllSettings.helpText = MGL(@"DATA_RESET_ALL_SETTINGS_HELP");
    resetAllSettings.tintColor = [MGUtils MGColor_InstagramDestructive];
    resetAllSettings.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    NSArray *sections = @[
        MGTopicSection(MGL(@"ALERT_ACTION_STORAGE"), @[
            [MGSetting navigationCellWithTitle:MGL(@"DATA_STORAGE_STORAGE_USAGE_TITLE")
                                       subtitle:@""
                                           icon:MGSettingsIcon(@"info")
                                 viewController:[MGStorageUsageViewController new]]
        ],
                        nil),
        MGTopicSection(MGL(@"DATA_BACKUP_TRANSFER_HEADER"), @[
            MGSettingWithHelp(MGSettingApplyIconTint([MGSetting navigationCellWithTitle:MGL(@"DATA_BACKUP_TRANSFER_EXPORT_TITLE")
                                                               subtitle:@""
                                                                   icon:MGSettingsIcon(@"arrow_up")
                                                         viewController:[[MGSettingsTransferSelectionViewController alloc] initWithImportMode:NO]],
                                    [MGUtils MGColor_InstagramPrimaryText]),
                               MGL(@"DATA_BACKUP_TRANSFER_EXPORT_HELP")),
            MGSettingWithHelp(MGSettingApplyIconTint([MGSetting navigationCellWithTitle:MGL(@"DATA_BACKUP_TRANSFER_IMPORT_TITLE")
                                                               subtitle:@""
                                                                   icon:MGSettingsIcon(@"arrow_down")
                                                         viewController:[[MGSettingsTransferSelectionViewController alloc] initWithImportMode:YES]],
                                    [MGUtils MGColor_InstagramPrimaryText]),
                               MGL(@"DATA_BACKUP_TRANSFER_IMPORT_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"ALERT_ACTION_RESET"), @[
            resetAllSettings
        ],
                        nil)
    ];

    return MGTopicNavigationSetting(MGL(@"DATA_TITLE"), @"cloud", 24.0, sections);
}

@end
