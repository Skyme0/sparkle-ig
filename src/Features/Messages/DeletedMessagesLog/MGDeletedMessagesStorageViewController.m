#import "MGStrings.h"
#import "MGDeletedMessagesStorageViewController.h"

#import "../../../Settings/MGTopicSettingsSupport.h"
#import "../../../Shared/UI/MGIGAlertPresenter.h"
#import "../../../Utils.h"
#import "MGDeletedMessagesModels.h"
#import "MGDeletedMessagesStorage.h"
#import "../../../Shared/UI/MGNotificationCenter.h"

@interface MGDeletedMessagesStorageViewController ()
@property (nonatomic, copy) NSString *ownerPK;
@property (nonatomic, assign) NSUInteger messageCount;
@property (nonatomic, assign) NSUInteger senderCount;
@property (nonatomic, assign) NSUInteger textCount;
@property (nonatomic, assign) NSUInteger mediaCount;
@property (nonatomic, assign) NSUInteger voiceCount;
@property (nonatomic, assign) NSUInteger otherCount;
@property (nonatomic, assign) unsigned long long mediaBytes;
@property (nonatomic, assign) unsigned long long stagedMediaBytes;
@end

@implementation MGDeletedMessagesStorageViewController

static NSString *MGDMStorageOwnerPK(void) {
    @try {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            id session = nil;
            @try {
                session = [window valueForKey:@"userSession"];
            } @catch (__unused id e) {
            }
            id user = nil;
            @try {
                user = [session valueForKey:@"user"];
            } @catch (__unused id e) {
            }
            for (NSString *key in @[ @"pk", @"instagramUserID", @"instagramUserId", @"userID", @"userId" ]) {
                id value = nil;
                @try {
                    value = [user valueForKey:key];
                } @catch (__unused id e) {
                }
                if ([value isKindOfClass:NSString.class] && [value length])
                    return value;
                if ([value isKindOfClass:NSNumber.class])
                    return [value stringValue];
            }
        }
    } @catch (__unused id e) {
    }
    NSArray<NSString *> *owners = [MGDeletedMessagesStorage allOwnerPKs];
    return owners.firstObject ?: @"anon";
}

- (instancetype)init {
    return [super initWithTitle:MGL(@"ALERT_ACTION_STORAGE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadStatsAndRebuild) name:MGDeletedMessagesDidChangeNotification object:nil];
    [self reloadStatsAndRebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadStatsAndRebuild];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadStatsAndRebuild {
    [self reloadStats];
    [self rebuildSections];
}

- (void)reloadStats {
    self.ownerPK = MGDMStorageOwnerPK();
    NSArray<MGDeletedMessage *> *messages = [MGDeletedMessagesStorage allMessagesForOwnerPK:self.ownerPK];
    self.messageCount = messages.count;

    NSMutableSet<NSString *> *senders = [NSMutableSet set];
    NSUInteger text = 0, media = 0, voice = 0, other = 0;
    for (MGDeletedMessage *message in messages) {
        if (message.senderPk.length)
            [senders addObject:message.senderPk];
        switch (message.kind) {
        case MGDeletedMessageKindText:
            text++;
            break;
        case MGDeletedMessageKindPhoto:
        case MGDeletedMessageKindVideo:
        case MGDeletedMessageKindGif:
        case MGDeletedMessageKindSticker:
            media++;
            break;
        case MGDeletedMessageKindVoice:
        case MGDeletedMessageKindAudioShare:
            voice++;
            break;
        default:
            other++;
            break;
        }
    }
    self.senderCount = senders.count;
    self.textCount = text;
    self.mediaCount = media;
    self.voiceCount = voice;
    self.otherCount = other;
    self.mediaBytes = [MGDeletedMessagesStorage mediaSizeBytesForOwnerPK:self.ownerPK];
    self.stagedMediaBytes = [MGDeletedMessagesStorage stagedMediaSizeBytesForOwnerPK:self.ownerPK];
}

- (NSString *)formattedSize:(unsigned long long)bytes {
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

- (void)rebuildSections {
    NSMutableArray *sections = [NSMutableArray array];

    unsigned long long totalDisk = self.mediaBytes + self.stagedMediaBytes;
    NSString *overviewSubtitle = [NSString stringWithFormat:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_VALUE_MESSAGE_VALUE_VALUE_SENDER_VALUE_VALUE_MESSAGE"),
                                                            MGLP(@"COMMON_MESSAGE_COUNT", (NSInteger)self.messageCount),
                                                            MGLP(@"COMMON_SENDER_COUNT", (NSInteger)self.senderCount),
                                                            [self formattedSize:totalDisk]];

    [sections addObject:MGTopicSection(MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_OVERVIEW_HEADER"), @[
                  [MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_LOGGED_TEXT")
                                        subtitle:overviewSubtitle
                                            icon:MGSettingsIcon(@"history")],
              ],
                                        nil)];

    NSMutableArray *breakdown = [NSMutableArray array];
    [breakdown addObject:[MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_TEXT") subtitle:[NSString stringWithFormat:@"%lu", (unsigned long)self.textCount] icon:MGSettingsIcon(@"message")]];
    [breakdown addObject:[MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_PHOTOS_VIDEOS_TEXT") subtitle:[NSString stringWithFormat:@"%lu", (unsigned long)self.mediaCount] icon:MGSettingsIcon(@"photo")]];
    [breakdown addObject:[MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_VOICE_AUDIO_TEXT") subtitle:[NSString stringWithFormat:@"%lu", (unsigned long)self.voiceCount] icon:MGSettingsIcon(@"microphone")]];
    if (self.otherCount > 0) {
        [breakdown addObject:[MGSetting valueCellWithTitle:MGL(@"STORIES_OTHER_HEADER") subtitle:[NSString stringWithFormat:@"%lu", (unsigned long)self.otherCount] icon:MGSettingsIcon(@"messages")]];
    }
    [sections addObject:MGTopicSection(MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE"), breakdown, nil)];

    [sections addObject:MGTopicSection(MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_DISK_USAGE_TEXT"), @[
                  [MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CAPTURED_MEDIA_TEXT")
                                        subtitle:[self formattedSize:self.mediaBytes]
                                            icon:MGSettingsIcon(@"media")],
                  [MGSetting valueCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_MEDIA_RECOVERY_CACHE_TEXT")
                                        subtitle:[self formattedSize:self.stagedMediaBytes]
                                            icon:MGSettingsIcon(@"clock")],
              ],
                                        MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_VIEW_ONCE_VIEW_TWICE_GIF_STICKER_MEDIA_CACHED_DEVICE_TEXT"))];

    __weak typeof(self) weakSelf = self;

    MGSetting *clearMedia = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_CAPTURED_MEDIA_TEXT")
                                                    subtitle:nil
                                                        icon:MGSettingsIcon(@"media")
                                                      action:^{
                                                          [weakSelf confirmClearMedia];
                                                      }];
    clearMedia.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearMedia.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    MGSetting *clearStaged = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_MEDIA_RECOVERY_CACHE_TEXT")
                                                     subtitle:nil
                                                         icon:MGSettingsIcon(@"clock")
                                                       action:^{
                                                           [weakSelf confirmClearStagedMedia];
                                                       }];
    clearStaged.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearStaged.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    MGSetting *clearLog = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_ENTIRE_LOG_TEXT")
                                                  subtitle:nil
                                                      icon:MGSettingsIcon(@"trash")
                                                    action:^{
                                                        [weakSelf confirmClearLog];
                                                    }];
    clearLog.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearLog.iconTintColor = [MGUtils MGColor_InstagramDestructive];

    [sections addObject:MGTopicSection(MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_MAINTENANCE_TEXT"), @[ clearMedia, clearStaged, clearLog ],
                                        MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEARING_MEDIA_RECOVERY_CACHE_KEEPS_LIGHTWEIGHT_MESSAGE_METADATA_BEST_TEXT"))];

    [self replaceSections:sections];
}

#pragma mark - Actions

- (void)confirmClearMedia {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_CAPTURED_MEDIA_QUESTION")
                                                message:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_REMOVES_CAPTURED_MEDIA_PHOTOS_VIDEOS_VOICE_NOTES_BUT_KEEPS_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_MEDIA")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  for (MGDeletedMessage *message in [MGDeletedMessagesStorage allMessagesForOwnerPK:self.ownerPK]) {
                                                                                      NSString *media = [MGDeletedMessagesStorage absolutePathForRelativePath:message.mediaPath ownerPK:self.ownerPK];
                                                                                      NSString *thumb = [MGDeletedMessagesStorage absolutePathForRelativePath:message.thumbnailPath ownerPK:self.ownerPK];
                                                                                      if (media.length)
                                                                                          [NSFileManager.defaultManager removeItemAtPath:media error:nil];
                                                                                      if (thumb.length)
                                                                                          [NSFileManager.defaultManager removeItemAtPath:thumb error:nil];
                                                                                      message.mediaPath = nil;
                                                                                      message.thumbnailPath = nil;
                                                                                      [MGDeletedMessagesStorage saveMessage:message forOwnerPK:self.ownerPK];
                                                                                  }
                                                                                  [self reloadStatsAndRebuild];
                                                                                  MGNotify(kMGNotificationDeletedMessagesClear, MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_MEDIA_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (void)confirmClearLog {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_ENTIRE_LOG_QUESTION")
                                                message:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_REMOVES_EVERY_LOGGED_DELETED_MESSAGE_CAPTURED_MEDIA_ACCOUNT_MESSAGE")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [MGDeletedMessagesStorage resetForOwnerPK:self.ownerPK];
                                                                                  [self reloadStatsAndRebuild];
                                                                                  MGNotify(kMGNotificationDeletedMessagesClear, MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_LOG_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

- (void)confirmClearStagedMedia {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_CLEAR_MEDIA_RECOVERY_CACHE_QUESTION")
                                                message:MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_REMOVES_PRE_CACHED_VIEW_ONCE_VIEW_TWICE_GIF_STICKER_TEXT")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR_MEDIA")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  [MGDeletedMessagesStorage clearStagedMediaForOwnerPK:self.ownerPK];
                                                                                  [self reloadStatsAndRebuild];
                                                                                  MGNotify(kMGNotificationDeletedMessagesClear, MGL(@"MESSAGES_DELETED_MESSAGES_STORAGE_RECOVERY_CACHE_CLEARED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

@end
