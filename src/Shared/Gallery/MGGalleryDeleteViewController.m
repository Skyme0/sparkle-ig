#import "MGStrings.h"
#import "MGGalleryDeleteViewController.h"
#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../UI/MGIGAlertPresenter.h"
#import "MGGalleryCoreDataStack.h"
#import "MGGalleryFile.h"

typedef NS_ENUM(NSInteger, MGGalleryDeleteSection) {
    MGGalleryDeleteSectionGlobal = 0,
    MGGalleryDeleteSectionType,
    MGGalleryDeleteSectionSource,
    MGGalleryDeleteSectionUser,
    MGGalleryDeleteSectionCount
};

@interface MGGalleryDeleteAction : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, strong, nullable) NSPredicate *predicate;
@property (nonatomic, copy, nullable) NSString *successTitle;
@property (nonatomic, assign) BOOL navigatesToUsers;
@end

@implementation MGGalleryDeleteAction
@end

@interface MGGalleryDeleteUserItem : NSObject
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger count;
@end

@implementation MGGalleryDeleteUserItem
@end

@interface MGGalleryDeleteViewController ()
@property (nonatomic, assign) MGGalleryDeletePageMode mode;
@property (nonatomic, strong) NSArray<NSArray<MGGalleryDeleteAction *> *> *sections;
@property (nonatomic, strong) NSArray<MGGalleryDeleteUserItem *> *users;
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *countCache;
@end

@implementation MGGalleryDeleteViewController

- (UIView *)selectionBackgroundView {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.backgroundColor = [MGUtils MGColor_InstagramPressedBackground];
    return view;
}

- (instancetype)initWithMode:(MGGalleryDeletePageMode)mode {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _mode = mode;
        _countCache = @{};
        _sections = @[];
        _users = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.mode == MGGalleryDeletePageModeRoot ? MGL(@"GALLERY_GALLERY_DELETE_DELETE_FILES_TITLE") : MGL(@"ALERT_ACTION_DELETE_USER");
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    self.tableView.tintColor = [MGUtils MGColor_InstagramBlue];
    [self reloadDataModel];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadDataModel];
    [self.tableView reloadData];
}

- (MGGalleryDeleteAction *)actionWithTitle:(NSString *)title
                                   iconName:(NSString *)iconName
                                  predicate:(nullable NSPredicate *)predicate
                               successTitle:(nullable NSString *)successTitle {
    MGGalleryDeleteAction *action = [MGGalleryDeleteAction new];
    action.title = title;
    action.iconName = iconName;
    action.predicate = predicate;
    action.successTitle = successTitle;
    return action;
}

- (void)reloadDataModel {
    if (self.mode == MGGalleryDeletePageModeUsers) {
        [self reloadUsers];
        return;
    }

    self.sections = @[
        @[ [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_ALL_FILES") iconName:@"trash" predicate:nil successTitle:MGL(@"GALLERY_GALLERY_DELETE_FILES_DELETED_TEXT")] ],
        @[
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_ALL_IMAGES")
                         iconName:@"photo"
                        predicate:[NSPredicate predicateWithFormat:@"mediaType == %d", MGGalleryMediaTypeImage]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_IMAGES_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_ALL_VIDEOS")
                         iconName:@"video"
                        predicate:[NSPredicate predicateWithFormat:@"mediaType == %d", MGGalleryMediaTypeVideo]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_VIDEOS_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_ALL_AUDIO")
                         iconName:@"audio"
                        predicate:[NSPredicate predicateWithFormat:@"mediaType == %d", MGGalleryMediaTypeAudio]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_AUDIO_DELETED_TEXT")]
        ],
        @[
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_FEED_POSTS")
                         iconName:@"feed"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceFeed]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_FEED_POSTS_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_STORIES")
                         iconName:@"story"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceStories]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_STORIES_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_REELS")
                         iconName:@"reels"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceReels]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_REELS_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_THUMBNAILS")
                         iconName:@"photo_gallery"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceThumbnail]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_THUMBNAILS_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_DM_MEDIA")
                         iconName:@"messages"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceDMs]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_DM_MEDIA_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_PROFILE_PICTURES")
                         iconName:@"user_circle"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceProfile]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_PROFILE_PICTURES_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_INSTANTS")
                         iconName:@"instants"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceInstants]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_INSTANTS_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_AUDIO_PAGE_MEDIA")
                         iconName:@"audio_page"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceAudioPage]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_AUDIO_PAGE_MEDIA_DELETED_TEXT")],
            [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_COMMENT_MEDIA")
                         iconName:@"comment"
                        predicate:[NSPredicate predicateWithFormat:@"source == %d", MGGallerySourceComments]
                     successTitle:MGL(@"GALLERY_GALLERY_DELETE_COMMENT_MEDIA_DELETED_TEXT")]
        ],
        @[]
    ];

    MGGalleryDeleteAction *usersAction = [self actionWithTitle:MGL(@"ALERT_ACTION_DELETE_USER") iconName:@"users" predicate:nil successTitle:nil];
    usersAction.navigatesToUsers = YES;
    self.sections = @[
        self.sections[0],
        self.sections[1],
        self.sections[2],
        @[ usersAction ]
    ];

    [self rebuildCountCache];
}

- (void)rebuildCountCache {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (NSArray<MGGalleryDeleteAction *> *section in self.sections) {
        for (MGGalleryDeleteAction *action in section) {
            if (action.navigatesToUsers) {
                continue;
            }
            NSFetchRequest *req = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
            req.predicate = action.predicate;
            NSInteger count = [ctx countForFetchRequest:req error:nil];
            counts[action.title] = @(MAX(count, 0));
        }
    }

    NSFetchRequest *distinctReq = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    distinctReq.resultType = NSDictionaryResultType;
    distinctReq.propertiesToFetch = @[ @"sourceUsername" ];
    distinctReq.returnsDistinctResults = YES;
    NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:distinctReq error:nil] ?: @[];
    NSInteger userCount = 0;
    for (__unused NSDictionary *row in rows) {
        userCount += 1;
    }
    counts[MGL(@"ALERT_ACTION_DELETE_USER")] = @(userCount);
    self.countCache = counts;
}

- (void)reloadUsers {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSFetchRequest *req = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    NSArray<MGGalleryFile *> *files = [ctx executeFetchRequest:req error:nil] ?: @[];

    NSMutableDictionary<NSString *, MGGalleryDeleteUserItem *> *items = [NSMutableDictionary dictionary];
    for (MGGalleryFile *file in files) {
        NSString *username = [file.sourceUsername stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *key = username.length > 0 ? username : @"__unknown__";
        MGGalleryDeleteUserItem *item = items[key];
        if (!item) {
            item = [MGGalleryDeleteUserItem new];
            item.username = username.length > 0 ? username : nil;
            item.displayName = username.length > 0 ? username : MGL(@"GALLERY_GALLERY_DELETE_UNKNOWN_USER_TEXT");
            items[key] = item;
        }
        item.count += 1;
    }

    self.users = [[items allValues] sortedArrayUsingComparator:^NSComparisonResult(MGGalleryDeleteUserItem *lhs, MGGalleryDeleteUserItem *rhs) {
        return [lhs.displayName localizedCaseInsensitiveCompare:rhs.displayName];
    }];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.mode == MGGalleryDeletePageModeUsers) {
        return nil;
    }
    switch (section) {
    case MGGalleryDeleteSectionGlobal:
        return nil;
    case MGGalleryDeleteSectionType:
        return MGL(@"GALLERY_GALLERY_DELETE_DELETE_TYPE_TEXT");
    case MGGalleryDeleteSectionSource:
        return MGL(@"GALLERY_GALLERY_DELETE_DELETE_SOURCE_TEXT");
    case MGGalleryDeleteSectionUser:
        return MGL(@"ALERT_ACTION_DELETE_USER");
    }
    return nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.mode == MGGalleryDeletePageModeUsers ? 1 : self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.mode == MGGalleryDeletePageModeUsers) {
        return self.users.count;
    }
    return self.sections[section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"cell"];
    }
    cell.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    cell.selectedBackgroundView = [self selectionBackgroundView];
    cell.textLabel.textColor = [MGUtils MGColor_InstagramDestructive];
    cell.detailTextLabel.text = nil;
    cell.detailTextLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.imageView.tintColor = [MGUtils MGColor_InstagramDestructive];

    if (self.mode == MGGalleryDeletePageModeUsers) {
        MGGalleryDeleteUserItem *item = self.users[indexPath.row];
        cell.textLabel.text = item.displayName;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)item.count];
        cell.imageView.image = [MGAssetUtils instagramIconNamed:@"user" pointSize:24.0];
        return cell;
    }

    MGGalleryDeleteAction *action = self.sections[indexPath.section][indexPath.row];
    cell.textLabel.text = action.title;
    NSNumber *count = self.countCache[action.title];
    if (count) {
        cell.detailTextLabel.text = count.integerValue > 0 ? [NSString stringWithFormat:@"%ld", (long)count.integerValue] : nil;
    }
    cell.imageView.image = [MGAssetUtils instagramIconNamed:action.iconName pointSize:24.0];
    cell.accessoryType = action.navigatesToUsers ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (self.mode == MGGalleryDeletePageModeUsers) {
        MGGalleryDeleteUserItem *item = self.users[indexPath.row];
        NSPredicate *predicate = item.username.length > 0
                                     ? [NSPredicate predicateWithFormat:@"sourceUsername == %@", item.username]
                                     : [NSPredicate predicateWithFormat:@"sourceUsername == nil OR sourceUsername == ''"];
        NSString *title = [NSString stringWithFormat:MGL(@"GALLERY_GALLERY_DELETE_DELETE_VALUE_FORMAT"), item.displayName];
        [self confirmDeleteWithTitle:title predicate:predicate successTitle:MGL(@"GALLERY_GALLERY_DELETE_USER_FILES_DELETED_TEXT")];
        return;
    }

    MGGalleryDeleteAction *action = self.sections[indexPath.section][indexPath.row];
    if (action.navigatesToUsers) {
        MGGalleryDeleteViewController *vc = [[MGGalleryDeleteViewController alloc] initWithMode:MGGalleryDeletePageModeUsers];
        vc.onDidDelete = self.onDidDelete;
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }

    [self confirmDeleteWithTitle:action.title predicate:action.predicate successTitle:action.successTitle ?: MGL(@"GALLERY_DELETE_SUCCESS_TITLE")];
}

- (void)confirmDeleteWithTitle:(NSString *)title predicate:(nullable NSPredicate *)predicate successTitle:(NSString *)successTitle {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSFetchRequest *req = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    req.predicate = predicate;
    NSArray<MGGalleryFile *> *files = [ctx executeFetchRequest:req error:nil] ?: @[];
    if (files.count == 0) {
        MGNotify(kMGNotificationGalleryBulkDelete, MGL(@"GALLERY_GALLERY_DELETE_NO_FILES_DELETE_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return;
    }

    NSString *message = [NSString stringWithFormat:MGL(@"GALLERY_GALLERY_DELETE_PERMANENTLY_REMOVE_VALUE_FILE_VALUE_FORMAT"), MGLP(@"COMMON_FILE_COUNT", files.count)];
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:title
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DELETE")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  NSFileManager *fm = [NSFileManager defaultManager];
                                                                                  for (MGGalleryFile *file in files) {
                                                                                      NSString *filePath = file.filePath;
                                                                                      if ([fm fileExistsAtPath:filePath]) {
                                                                                          [fm removeItemAtPath:filePath error:nil];
                                                                                      }
                                                                                      NSString *thumbPath = file.thumbnailPath;
                                                                                      if ([fm fileExistsAtPath:thumbPath]) {
                                                                                          [fm removeItemAtPath:thumbPath error:nil];
                                                                                      }
                                                                                      [ctx deleteObject:file];
                                                                                  }
                                                                                  [ctx save:nil];
                                                                                  [self reloadDataModel];
                                                                                  [self.tableView reloadData];
                                                                                  if (self.onDidDelete) {
                                                                                      self.onDidDelete();
                                                                                  }
                                                                                  MGNotify(kMGNotificationGalleryBulkDelete, successTitle, nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

@end
