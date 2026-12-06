#import "MGActionButtonDefaultActionPickerViewController.h"
#import "MGStrings.h"

#import "../AssetUtils.h"
#import "../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../Shared/ActionButton/MGActionDescriptor.h"
#import "../Utils.h"
#import "MGPreferences.h"
#import "MGTopicSettingsSupport.h"

static NSString *const kMGActionDefaultPickerCellIdentifier = @"MGActionDefaultPickerCell";

static NSString *MGActionButtonDefaultActionKeyForSource(MGActionButtonSource source) {
    return MGPrefActionButtonDefaultActionKey(MGActionButtonTopicKeyForSource(source));
}

static NSDictionary<NSString *, NSString *> *MGProfileLegacyDefaultActionMap(void) {
    return @{
        @"copy_info" : kMGActionProfileCopyInfo,
        @"view_picture" : kMGActionExpand,
        @"share_picture" : kMGActionDownloadShare,
        @"save_picture_gallery" : kMGActionDownloadGallery,
        @"profile_settings" : kMGActionOpenTopicSettings
    };
}

NSString *MGActionButtonDefaultActionIdentifierForSource(MGActionButtonSource source) {
    NSArray<NSString *> *supportedActions = MGActionButtonSupportedActionsForSource(source);
    id savedValue = MGPreferenceObjectForKey(MGActionButtonDefaultActionKeyForSource(source));
    NSString *saved = [savedValue isKindOfClass:[NSString class]] ? savedValue : nil;
    if (source == MGActionButtonSourceProfile && saved.length > 0) {
        saved = MGProfileLegacyDefaultActionMap()[saved] ?: saved;
    }

    if ([saved isEqualToString:kMGActionNone])
        return kMGActionNone;
    if ([supportedActions containsObject:saved])
        return saved;
    if (saved.length > 0 || source == MGActionButtonSourceProfile)
        return kMGActionNone;
    if ([supportedActions containsObject:kMGActionDownloadLibrary])
        return kMGActionDownloadLibrary;
    return supportedActions.firstObject ?: kMGActionNone;
}

NSString *MGActionButtonDefaultActionTitleForSource(MGActionButtonSource source) {
    NSString *identifier = MGActionButtonDefaultActionIdentifierForSource(source);
    if ([identifier isEqualToString:kMGActionNone])
        return MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT");
    return MGActionDescriptorDisplayTitle(identifier, MGActionButtonTopicTitleForSource(source));
}

NSString *MGActionButtonDefaultActionIconNameForSource(MGActionButtonSource source) {
    NSString *identifier = MGActionButtonDefaultActionIdentifierForSource(source);
    return [identifier isEqualToString:kMGActionNone] ? @"action" : MGActionDescriptorIconName(identifier);
}

static NSArray<NSDictionary *> *MGActionButtonDefaultActionSections(MGActionButtonSource source) {
    NSArray<NSString *> *supportedActions = MGActionButtonSupportedActionsForSource(source);
    NSArray<NSDictionary *> *groups = @[
        @{@"title" : MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE"),
          @"actions" : @[ kMGActionDownloadLibrary, kMGActionDownloadShare, kMGActionDownloadGallery ]},
        @{@"title" : MGL(@"FEED_MEDIA_HEADER"),
          @"actions" : @[ kMGActionExpand, kMGActionViewThumbnail, kMGActionTrimSave, kMGActionEditSave ]},
        @{@"title" : MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT"),
          @"actions" : @[ kMGActionCopyDownloadLink, kMGActionCopyMedia, kMGActionCopyCaption, kMGActionCopyLink, kMGActionProfileCopyInfo ]},
        @{@"title" : MGL(@"COMMON_MEDIA_TYPE_AUDIO"),
          @"actions" : @[ kMGActionDownloadAudio, kMGActionDownloadAudioShare, kMGActionDownloadAudioGallery, kMGActionPlayAudio, kMGActionCopyAudioURL ]},
        @{@"title" : MGL(@"STORIES_OTHER_HEADER"),
          @"actions" : @[ kMGActionOpenTopicSettings, kMGActionRepost, kMGActionStoryMentionsSheet, kMGActionToggleStorySeenUserRule, kMGActionDeletedMessagesLog, kMGActionNone ]}
    ];

    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];
    for (NSDictionary *group in groups) {
        NSMutableArray<NSString *> *actions = [NSMutableArray array];
        for (NSString *identifier in group[@"actions"]) {
            if ([identifier isEqualToString:kMGActionNone] || [supportedActions containsObject:identifier]) {
                [actions addObject:identifier];
            }
        }
        if (actions.count > 0) {
            [sections addObject:@{@"title" : group[@"title"], @"actions" : [actions copy]}];
        }
    }
    return [sections copy];
}

@interface MGActionButtonDefaultActionPickerViewController () <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, assign) MGActionButtonSource source;
@property (nonatomic, copy) NSArray<NSDictionary *> *sections;

@end

@implementation MGActionButtonDefaultActionPickerViewController

- (UIView *)selectionBackgroundView {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    return view;
}

- (instancetype)initWithSource:(MGActionButtonSource)source {
    self = [super init];
    if (self) {
        _source = source;
        _sections = MGActionButtonDefaultActionSections(source);
        self.title = MGL(@"MGTOPICSETTINGSSUPPORT_GENERAL_DEFAULT_TAP_ACTION_TITLE");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:kMGActionDefaultPickerCellIdentifier];
    [self.view addSubview:self.tableView];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.sections[section][@"actions"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[section][@"title"];
}

- (NSString *)identifierAtIndexPath:(NSIndexPath *)indexPath {
    return self.sections[indexPath.section][@"actions"][indexPath.row];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kMGActionDefaultPickerCellIdentifier forIndexPath:indexPath];
    UIListContentConfiguration *config = cell.defaultContentConfiguration;
    NSString *identifier = [self identifierAtIndexPath:indexPath];
    BOOL isNone = [identifier isEqualToString:kMGActionNone];

    cell.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    cell.tintColor = [MGUtils MGColor_InstagramBlue];
    cell.selectedBackgroundView = [self selectionBackgroundView];
    config.text = isNone ? MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT") : MGActionDescriptorDisplayTitle(identifier, MGActionButtonTopicTitleForSource(self.source));
    config.textProperties.color = [MGUtils MGColor_InstagramPrimaryText];
    config.image = MGSettingsIcon(isNone ? @"action" : MGActionDescriptorIconName(identifier));
    config.imageProperties.tintColor = [MGUtils MGColor_InstagramPrimaryText];

    if ([identifier isEqualToString:MGActionButtonDefaultActionIdentifierForSource(self.source)]) {
        UIImageView *checkmarkView = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"circle_check_filled"]];
        checkmarkView.tintColor = [MGUtils MGColor_InstagramBlue];
        cell.accessoryView = checkmarkView;
    } else {
        cell.accessoryView = nil;
    }

    cell.contentConfiguration = config;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *identifier = [self identifierAtIndexPath:indexPath];
    MGPreferenceSetObject(identifier, MGActionButtonDefaultActionKeyForSource(self.source));
    [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.navigationController popViewControllerAnimated:YES];
}

@end
