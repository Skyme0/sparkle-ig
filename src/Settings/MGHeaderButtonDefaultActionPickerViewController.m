#import "MGStrings.h"
#import "MGHeaderButtonDefaultActionPickerViewController.h"

#import "../AssetUtils.h"
#import "../Features/Feed/HeaderActionButton.h"
#import "../Utils.h"

static NSString *const kMGHeaderPickerCellIdentifier = @"MGHeaderDefaultPickerCell";

// A picker row: an identifier ("menu" or a destination id), a display title, and
// an IG-bundle icon name.
@interface MGHeaderPickerRow : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconName;
@end

@implementation MGHeaderPickerRow
@end

@interface MGHeaderButtonDefaultActionPickerViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, copy) NSArray<MGHeaderPickerRow *> *rows;
@end

@implementation MGHeaderButtonDefaultActionPickerViewController

- (NSArray<MGHeaderPickerRow *> *)buildRows {
    NSMutableArray<MGHeaderPickerRow *> *rows = [NSMutableArray array];

    MGHeaderPickerRow *menuRow = [MGHeaderPickerRow new];
    menuRow.identifier = @"menu";
    menuRow.title = MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT");
    menuRow.iconName = @"action";
    [rows addObject:menuRow];

    for (MGHeaderDestination *destination in MGHeaderButtonEnabledDestinations()) {
        MGHeaderPickerRow *row = [MGHeaderPickerRow new];
        row.identifier = destination.identifier;
        row.title = destination.title;
        row.iconName = destination.iconName;
        [rows addObject:row];
    }
    return rows;
}

- (UIView *)selectionBackgroundView {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    return view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGL(@"MGTOPICSETTINGSSUPPORT_GENERAL_DEFAULT_TAP_ACTION_TITLE");
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.rows = [self buildRows];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:kMGHeaderPickerCellIdentifier];
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Rebuild each time: the enabled-destination set can change between opens, and
    // this VC instance is reused by the settings row.
    self.rows = [self buildRows];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return MGL(@"SETTINGS_HEADER_BUTTON_DEFAULT_ACTION_PICKER_CHOOSE_WHAT_SINGLE_TAP_LONG_PRESS_ALWAYS_OPENS_MENU_TEXT");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kMGHeaderPickerCellIdentifier forIndexPath:indexPath];
    MGHeaderPickerRow *row = self.rows[indexPath.row];

    UIListContentConfiguration *config = cell.defaultContentConfiguration;
    config.text = row.title;
    config.textProperties.color = [MGUtils MGColor_InstagramPrimaryText];
    config.image = [[MGAssetUtils instagramIconNamed:row.iconName pointSize:24.0] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    config.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    cell.contentConfiguration = config;

    cell.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    cell.tintColor = [MGUtils MGColor_InstagramBlue];
    cell.selectedBackgroundView = [self selectionBackgroundView];

    if ([row.identifier isEqualToString:MGHeaderButtonResolvedDefaultActionIdentifier()]) {
        UIImageView *checkmark = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"circle_check_filled"]];
        checkmark.tintColor = [MGUtils MGColor_InstagramBlue];
        cell.accessoryView = checkmark;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    MGHeaderPickerRow *row = self.rows[indexPath.row];
    MGPreferenceSetObject(row.identifier, kMGHeaderButtonDefaultActionKey);
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.navigationController popViewControllerAnimated:YES];
}

@end
