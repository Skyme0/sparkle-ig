#import "MGFakeLocationSettingsViewController.h"

#import "../../AssetUtils.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../i18n/MGStrings.h"
#import "MGFakeLocationPickerViewController.h"
#import "../UI/MGNotificationCenter.h"

static NSString *const kMGFakeLocationRowPlaceIDKey = @"mgFakeLocationPlaceID";

NSString *MGFakeLocationSettingsSummary(void) {
    if (![MGFakeLocation isActive])
        return MGL(@"MENU_OFF");
    return [MGFakeLocation currentPlace].name ?: MGL(@"MENU_ON");
}

void MGFakeLocationPromptToSavePlace(UIViewController *presenter, MGFakeLocationPlace *place) {
    if (!place)
        return;
    [MGIGAlertPresenter presentTextInputAlertFromViewController:presenter ?: MGSettingsTopPresenter()
                                                           title:MGL(@"MESSAGES_FAKE_LOCATION_NAME_PLACE_TITLE")
                                                         message:[place displaySubtitle]
                                                     placeholder:MGL(@"MESSAGES_FAKE_LOCATION_NAME_PLACEHOLDER")
                                                     initialText:place.name
                                                 autocapitalized:YES
                                                    confirmTitle:MGL(@"GALLERY_GALLERY_FILE_DETAILS_SAVE_TEXT")
                                                     cancelTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                    confirmStyle:MGIGAlertActionStyleDefault
                                                    confirmBlock:^(NSString *text) {
                                                        NSString *name = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                                        MGFakeLocationPlace *saved = [MGFakeLocationPlace placeWithName:name.length ? name : place.name
                                                                                                                   address:place.address
                                                                                                                coordinate:place.coordinate];
                                                        [MGFakeLocation addSavedPlace:saved];
                                                        MGNotify(kMGNotificationFakeLocation, MGL(@"MESSAGES_FAKE_LOCATION_PLACE_SAVED_TOAST"), saved.name, @"location_filled", MGNotificationToneSuccess);
                                                    }
                                                     cancelBlock:nil];
}

static BOOL MGFakeLocationCurrentIsSaved(void) {
    for (MGFakeLocationPlace *place in [MGFakeLocation savedPlaces]) {
        if ([MGFakeLocation savedPlaceMatchesCurrent:place])
            return YES;
    }
    return NO;
}

static MGSetting *MGFakeLocationSavedPlaceRow(MGFakeLocationPlace *place) {
    BOOL current = [MGFakeLocation savedPlaceMatchesCurrent:place];
    MGSetting *row = [MGSetting buttonCellWithTitle:place.name.length ? place.name : [place displaySubtitle]
                                             subtitle:place.name.length ? [place displaySubtitle] : nil
                                                 icon:MGSettingsIcon(current ? @"location_filled" : @"location")
                                               action:^{
                                                   [MGFakeLocation applyPlace:place enable:YES];
                                               }];
    if (current)
        MGSettingApplyIconTint(row, [MGUtils MGColor_InstagramBlue]);
    row.userInfo = @{kMGFakeLocationRowPlaceIDKey : place.identifier};
    return row;
}

NSArray *MGFakeLocationSettingsSections(void) {
    MGFakeLocationPlace *currentPlace = [MGFakeLocation currentPlace];

    MGSetting *enabled = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_ENABLED_TITLE")
                                                     icon:MGSettingsIcon(@"location")
                                              defaultsKey:@""];
    enabled.helpText = MGL(@"MESSAGES_FAKE_LOCATION_ENABLED_HELP");
    enabled.switchValueProvider = ^BOOL {
        return [MGFakeLocation isActive];
    };
    enabled.switchChangeHandler = ^(BOOL isOn) {
        if ([MGFakeLocation setEnabled:isOn])
            return;
        // Nothing to spoof yet: send the user to the picker, and let the switch fall
        // back to off if they leave it without choosing.
        UIViewController *presenter = MGSettingsTopPresenter();
        MGSettingsReloadPresenter(presenter);
        [MGFakeLocationPickerViewController presentFromViewController:presenter
                                                          initialPlace:nil
                                                                 title:MGL(@"MESSAGES_FAKE_LOCATION_PICKER_TITLE")
                                                            completion:^(MGFakeLocationPlace *place) {
                                                                [MGFakeLocation applyPlace:place enable:YES];
                                                            }];
    };

    MGSetting *location = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_LOCATION_TITLE")
                                                  subtitle:currentPlace ? [currentPlace displaySubtitle] : nil
                                                      icon:MGSettingsIcon(@"map_pin")
                                                    action:^{
                                                        [MGFakeLocationPickerViewController presentFromViewController:MGSettingsTopPresenter()
                                                                                                          initialPlace:[MGFakeLocation currentPlace]
                                                                                                                 title:MGL(@"MESSAGES_FAKE_LOCATION_PICKER_TITLE")
                                                                                                            completion:^(MGFakeLocationPlace *place) {
                                                                                                                [MGFakeLocation applyPlace:place enable:NO];
                                                                                                            }];
                                                    }];
    location.userInfo = @{@"accessoryText" : currentPlace.name.length ? currentPlace.name : MGL(@"COMMON_NOT_SET_LABEL")};
    location.helpText = MGL(@"MESSAGES_FAKE_LOCATION_LOCATION_HELP");

    MGSetting *mapButton = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_MAP_BUTTON_TITLE")
                                                       icon:MGSettingsIcon(@"map")
                                                defaultsKey:kMGFakeLocationMapButtonKey];
    mapButton.helpText = MGL(@"MESSAGES_FAKE_LOCATION_MAP_BUTTON_HELP");
    mapButton.action = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGFakeLocationDidChangeNotification object:nil];
    };

    NSMutableArray *savedActions = [NSMutableArray array];
    MGSetting *addPlace = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_ADD_PLACE_TITLE")
                                                  subtitle:nil
                                                      icon:MGSettingsIcon(@"location_add")
                                                    action:^{
                                                        UIViewController *presenter = MGSettingsTopPresenter();
                                                        [MGFakeLocationPickerViewController presentFromViewController:presenter
                                                                                                          initialPlace:[MGFakeLocation currentPlace]
                                                                                                                 title:MGL(@"MESSAGES_FAKE_LOCATION_ADD_PLACE_TITLE")
                                                                                                            completion:^(MGFakeLocationPlace *place) {
                                                                                                                MGFakeLocationPromptToSavePlace(MGSettingsTopPresenter(), place);
                                                                                                            }];
                                                    }];
    [savedActions addObject:addPlace];

    if (currentPlace && !MGFakeLocationCurrentIsSaved()) {
        MGSetting *saveCurrent = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_SAVE_CURRENT_TITLE")
                                                         subtitle:nil
                                                             icon:MGSettingsIcon(@"save")
                                                           action:^{
                                                               MGFakeLocationPromptToSavePlace(MGSettingsTopPresenter(), [MGFakeLocation currentPlace]);
                                                           }];
        [savedActions addObject:saveCurrent];
    }

    NSMutableArray *placeRows = [NSMutableArray array];
    for (MGFakeLocationPlace *place in [MGFakeLocation savedPlaces])
        [placeRows addObject:MGFakeLocationSavedPlaceRow(place)];

    NSMutableArray *sections = [NSMutableArray arrayWithObjects:
                                                   MGTopicSectionWithInfoSheet(MGTopicSection(MGL(@"MESSAGES_FAKE_LOCATION_TITLE"), @[ enabled, location ], nil), YES),
                                                   MGTopicSection(MGL(@"MESSAGES_FAKE_LOCATION_FRIENDS_MAP_HEADER"), @[ mapButton ], nil),
                                                   nil];
    // The places themselves continue the Saved Places section in a block of their
    // own, below the actions that add to it. The footer explains the place rows,
    // so it sits under them when there are any.
    NSString *footer = MGL(@"MESSAGES_FAKE_LOCATION_SAVED_FOOTER");
    [sections addObject:MGTopicSection(MGL(@"MESSAGES_FAKE_LOCATION_SAVED_HEADER"), savedActions, placeRows.count ? nil : footer)];
    if (placeRows.count)
        [sections addObject:MGTopicSection(@"", placeRows, footer)];
    return sections;
}

@implementation MGFakeLocationSettingsViewController {
    id _changeObserver;
}

- (instancetype)init {
    return [super initWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_TITLE") sections:MGFakeLocationSettingsSections() reduceMargin:NO];
}

- (void)dealloc {
    if (_changeObserver)
        [[NSNotificationCenter defaultCenter] removeObserver:_changeObserver];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Changes also arrive from the Friends Map menu and from the picker, which
    // outlive the row that started them, so the page follows the store instead.
    __weak typeof(self) weakSelf = self;
    _changeObserver = [[NSNotificationCenter defaultCenter] addObserverForName:MGFakeLocationDidChangeNotification
                                                                        object:nil
                                                                         queue:[NSOperationQueue mainQueue]
                                                                    usingBlock:^(__unused NSNotification *note) {
                                                                        [weakSelf mg_reloadIfVisible];
                                                                    }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGFakeLocationSettingsSections()];
}

- (void)mg_reloadIfVisible {
    if (!self.viewIfLoaded.window)
        return;
    // A reload rebuilds the switch cells without animation; let a toggle that
    // triggered this change finish sliding first.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self replaceSections:MGFakeLocationSettingsSections()];
    });
}

- (MGSetting *)mg_rowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= (NSInteger)self.sections.count)
        return nil;
    NSArray *rows = self.sections[indexPath.section][@"rows"];
    return indexPath.row < (NSInteger)rows.count ? rows[indexPath.row] : nil;
}

- (NSString *)mg_placeIdentifierAtIndexPath:(NSIndexPath *)indexPath {
    NSString *identifier = [self mg_rowAtIndexPath:indexPath].userInfo[kMGFakeLocationRowPlaceIDKey];
    return [identifier isKindOfClass:[NSString class]] ? identifier : nil;
}

// The base page reports no editing style for any row, which also withholds swipe
// actions; saved places are the one kind of row here that can be swiped.
- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self mg_placeIdentifierAtIndexPath:indexPath] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGSetting *row = [self mg_rowAtIndexPath:indexPath];
    NSString *identifier = [self mg_placeIdentifierAtIndexPath:indexPath];
    if (!identifier)
        return [UISwipeActionsConfiguration configurationWithActions:@[]];

    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                         title:nil
                                                                       handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completion)(BOOL)) {
                                                                           [MGFakeLocation removeSavedPlaceWithIdentifier:identifier];
                                                                           completion(YES);
                                                                       }];
    UIContextualAction *rename = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                         title:nil
                                                                       handler:^(__unused UIContextualAction *action, __unused UIView *sourceView, void (^completion)(BOOL)) {
                                                                           completion(YES);
                                                                           [MGIGAlertPresenter presentTextInputAlertFromViewController:self
                                                                                                                                  title:MGL(@"MESSAGES_FAKE_LOCATION_RENAME_TITLE")
                                                                                                                                message:nil
                                                                                                                            placeholder:MGL(@"MESSAGES_FAKE_LOCATION_NAME_PLACEHOLDER")
                                                                                                                            initialText:row.title
                                                                                                                        autocapitalized:YES
                                                                                                                           confirmTitle:MGL(@"GALLERY_GALLERY_FILE_DETAILS_SAVE_TEXT")
                                                                                                                            cancelTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                           confirmStyle:MGIGAlertActionStyleDefault
                                                                                                                           confirmBlock:^(NSString *text) {
                                                                                                                               [MGFakeLocation renameSavedPlaceWithIdentifier:identifier toName:text ?: @""];
                                                                                                                           }
                                                                                                                            cancelBlock:nil];
                                                                       }];
    delete.image = [MGAssetUtils menuIconNamed:@"trash"];
    delete.backgroundColor = [MGUtils MGColor_InstagramDestructive];
    delete.accessibilityLabel = MGL(@"ALERT_ACTION_DELETE");
    rename.image = [MGAssetUtils menuIconNamed:@"edit"];
    rename.backgroundColor = [MGUtils MGColor_InstagramBlue];
    rename.accessibilityLabel = MGL(@"GALLERY_GALLERY_RENAME_TEXT");
    return [UISwipeActionsConfiguration configurationWithActions:@[ delete, rename ]];
}

@end
