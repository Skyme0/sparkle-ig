#import "MGStrings.h"
#import "../MGNewBadges.h"
#import "MGMessagesSettingsProvider.h"

#import "../../Features/Messages/AccurateActiveStatus.h"
#import "../../Features/Messages/DeletedMessagesLog/MGDeletedMessagesViewController.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/Gallery/MGGalleryLockViewController.h"
#import "../../Shared/Location/MGFakeLocationSettingsViewController.h"
#import "../../Shared/Messages/MGDirectHiddenChats.h"
#import "../../Shared/Messages/MGDirectHiddenChatsLockManager.h"
#import "../../Shared/Messages/MGDirectLocalSeen.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Shared/Messages/MGPresenceTracking.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Utils.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"

static NSString *const kMGMessagesActionButtonEnabledKey = @"msgs_action_btn";
static NSString *const kMGMessagesActionButtonChatMediaKey = @"msgs_action_btn_chat_media";
static NSString *const kMGMessagesAudioCallConfirmKey = @"msgs_confirm_audio_call";
static NSString *const kMGMessagesVideoCallConfirmKey = @"msgs_confirm_video_call";

static NSArray *MGMessagesSettingsSections(void);

// Passcode/biometric lock over the reveal gesture and the hidden chat list. Kept in
// its own section because it is the one part of the feature that is not a per account
// preference: the passcode lives in the keychain and covers the device.
static NSArray<MGSetting *> *MGHiddenChatsLockRows(void) {
    MGSetting *lockSwitch = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_TITLE")
                                                        icon:MGSettingsIcon(@"lock")
                                                 defaultsKey:@""];
    lockSwitch.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_HELP");
    lockSwitch.switchValueProvider = ^BOOL {
        return [MGDirectHiddenChatsLockManager sharedManager].isLockEnabled;
    };
    lockSwitch.switchChangeHandler = ^(BOOL enabled) {
        MGDirectHiddenChatsLockManager *manager = [MGDirectHiddenChatsLockManager sharedManager];
        UIViewController *presenter = MGSettingsTopPresenter();
        if (enabled && !manager.isLockEnabled) {
            [MGGalleryLockViewController presentMode:MGGalleryLockModeSetPasscode
                                           forManager:manager
                                   fromViewController:presenter
                                           completion:^(__unused BOOL success) {
                                               MGSettingsReloadPresenter(presenter);
                                           }];
            return;
        }
        if (!enabled && manager.isLockEnabled) {
            [MGIGAlertPresenter presentAlertFromViewController:presenter
                                                          title:MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_DISABLE_TITLE")
                                                        message:MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_DISABLE_MESSAGE")
                                                        actions:@[
                                                            [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                        style:MGIGAlertActionStyleCancel
                                                                                      handler:^{
                                                                                          MGSettingsReloadPresenter(presenter);
                                                                                      }],
                                                            [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DISABLE")
                                                                                        style:MGIGAlertActionStyleDestructive
                                                                                      handler:^{
                                                                                          [manager removePasscode];
                                                                                          MGSettingsReloadPresenter(presenter);
                                                                                      }],
                                                        ]];
        }
    };

    MGSetting *changePasscode = [MGSetting buttonCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_CHANGE_TITLE")
                                                        subtitle:nil
                                                            icon:MGSettingsIcon(@"key")
                                                          action:^{
                                                              [MGGalleryLockViewController presentMode:MGGalleryLockModeChangePasscode
                                                                                             forManager:[MGDirectHiddenChatsLockManager sharedManager]
                                                                                     fromViewController:MGSettingsTopPresenter()
                                                                                             completion:^(__unused BOOL success){
                                                                                             }];
                                                          }];
    changePasscode.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_CHANGE_HELP");
    changePasscode.enabledProvider = ^BOOL {
        return [MGDirectHiddenChatsLockManager sharedManager].isLockEnabled;
    };

    return @[ lockSwitch, changePasscode ];
}


static NSArray *MGHiddenChatsSettingsSections(void);

// Own page rather than two sections on the Messages topic: the feature carries a
// master switch, three behaviour controls, a list and a device-wide lock, which is
// more than the surrounding rows and reads as a feature of its own.
@interface MGHiddenChatsSettingsViewController : MGSettingsViewController
@end

@implementation MGHiddenChatsSettingsViewController
- (instancetype)init {
    return [super initWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_HEADER") sections:MGHiddenChatsSettingsSections() reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGHiddenChatsSettingsSections()];
}

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super switchChanged:sender];
    if ([row.defaultsKey isEqualToString:@"msgs_hidden_chats"])
        [self replaceSections:MGHiddenChatsSettingsSections()];
}
@end

static NSArray *MGHiddenChatsSettingsSections(void) {
    // Hidden chats. The list row doubles as the recovery path: if a future IG build
    // moves the inbox title the reveal gesture hangs off, the chats are still
    // reachable and un-hideable from here.
    MGSetting *hiddenChats = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_TITLE")
                                                         icon:MGSettingsIcon(@"messages_off")
                                                  defaultsKey:@"msgs_hidden_chats"];
    hiddenChats.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_HELP");

    MGSetting *hiddenChatsRevealReset = MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_REVEAL_RESET_TITLE")
                                                                                                  icon:MGSettingsIcon(@"clock")
                                                                                                  menu:MGHiddenChatsRevealResetMenu()],
                                                                         MGSettingsIcon(@"clock"));
    hiddenChatsRevealReset.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_REVEAL_RESET_HELP");
    hiddenChatsRevealReset.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_hidden_chats"];
    };

    MGSetting *hiddenChatsMuteNotifications = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_MUTE_NOTIFICATIONS_TITLE")
                                                                          icon:MGSettingsIcon(@"notification_off")
                                                                   defaultsKey:@"msgs_hidden_chats_mute_notifications"];
    hiddenChatsMuteNotifications.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_MUTE_NOTIFICATIONS_HELP");
    // Runs after the preference is written, so chats hidden before the switch was
    // touched end up in the same state as ones hidden after it.
    hiddenChatsMuteNotifications.action = ^{
        MGDirectHiddenChatsSyncNativeMute([MGUtils getBoolPref:@"msgs_hidden_chats_mute_notifications"]);
    };
    hiddenChatsMuteNotifications.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_hidden_chats"];
    };

    MGSetting *hiddenChatsExcludeBadge = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_EXCLUDE_BADGE_TITLE")
                                                                     icon:MGSettingsSystemIcon(@"app.badge", MGSettingsCellIconPointSize, UIImageSymbolWeightSemibold)
                                                              defaultsKey:@"msgs_hidden_chats_exclude_badge"];
    hiddenChatsExcludeBadge.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_EXCLUDE_BADGE_HELP");
    hiddenChatsExcludeBadge.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_hidden_chats"];
    };

    MGSetting *hiddenChatsShareSheet = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_SHARE_SHEET_TITLE")
                                                                   icon:MGSettingsIcon(@"messages")
                                                            defaultsKey:@"msgs_hidden_chats_hide_in_share_sheet"];
    hiddenChatsShareSheet.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_SHARE_SHEET_HELP");
    hiddenChatsShareSheet.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_hidden_chats"];
    };

    MGSetting *hiddenChatsList = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_LIST_TITLE")
                                                             subtitle:@""
                                                                 icon:MGSettingsIcon(@"users")
                                                       viewController:MGDirectHiddenChatsListViewController()];
    // The count is withheld while the lock is armed: how many chats are hidden is
    // part of what the lock is protecting.
    hiddenChatsList.userInfo = @{
        @"accessoryText" : [[MGDirectHiddenChatsLockManager sharedManager] requiresAuthentication]
            ? @""
            : [NSString stringWithFormat:@"%lu", (unsigned long)MGDirectHiddenChatCount()]
    };
    hiddenChatsList.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_LIST_HELP");
    // Authenticated on the way in rather than once the list is already open: a prompt
    // over a screen the user has reached reads as an afterthought, and the row's own
    // count stays withheld until it clears either way.
    hiddenChatsList.navigationGate = ^(void (^allow)(void)) {
        MGDirectHiddenChatsAuthenticate(MGSettingsTopPresenter(), ^(BOOL granted) {
            if (granted)
                allow();
        });
    };
    hiddenChatsList.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_hidden_chats"];
    };

    return @[
        MGTopicSection(@"", @[
            hiddenChats,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_HIDDEN_CHATS_BEHAVIOR_HEADER"), @[
            hiddenChatsRevealReset,
            hiddenChatsMuteNotifications,
            hiddenChatsExcludeBadge,
            hiddenChatsShareSheet,
        ],
                        MGL(@"MESSAGES_HIDDEN_CHATS_BEHAVIOR_FOOTER")),
        MGTopicSection(@"", @[
            hiddenChatsList,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_HEADER"),
                        MGHiddenChatsLockRows(),
                        MGL(@"MESSAGES_HIDDEN_CHATS_LOCK_FOOTER"))
    ];
}

// Off, or how many chats are hidden. The count is withheld while the lock is armed,
// for the same reason the list row withholds it.
static NSString *MGHiddenChatsSettingsSummary(void) {
    if (![MGUtils getBoolPref:@"msgs_hidden_chats"])
        return MGL(@"MENU_OFF");
    if ([[MGDirectHiddenChatsLockManager sharedManager] requiresAuthentication])
        return @"";
    return [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_SUMMARY_HIDDEN_COUNT"), (unsigned long)MGDirectHiddenChatCount()];
}

static NSArray *MGActivityNotificationsSettingsSections(void);

// A switch cell that stays visible but is disabled while the "Audio Downloads"
// master toggle is off (keeping its stored value).
static MGSetting *MGAudioGatedSwitch(NSString *title, UIImage *icon, NSString *defaultsKey) {
    MGSetting *setting = [MGSetting switchCellWithTitle:title icon:icon defaultsKey:defaultsKey];
    setting.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"downloads_audio_enabled"];
    };
    return setting;
}

@interface MGActivityNotificationsSettingsViewController : MGSettingsViewController
@end

@implementation MGActivityNotificationsSettingsViewController
- (instancetype)init {
    return [super initWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFICATIONS_TITLE") sections:MGActivityNotificationsSettingsSections() reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGActivityNotificationsSettingsSections()];
}

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super switchChanged:sender];
    if ([row.defaultsKey isEqualToString:@"msgs_presence_notifications"]) {
        if (MGPresenceNotificationsEnabled())
            MGPresenceRequestNotificationAuthorization();
        [self replaceSections:MGActivityNotificationsSettingsSections()];
    }
    if ([row.defaultsKey isEqualToString:@"msgs_presence_accurate_status"])
        MGRefreshAccurateActiveStatusScheduler();
}

- (void)stepperChanged:(UIStepper *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super stepperChanged:sender];
    if ([row.defaultsKey isEqualToString:@"msgs_presence_refresh_interval"])
        MGRefreshAccurateActiveStatusScheduler();
}
@end

static NSArray *MGActivityNotificationsSettingsSections(void) {
    BOOL (^masterEnabled)(void) = ^BOOL {
        return MGPresenceNotificationsEnabled();
    };

    MGSetting *notifyOnline = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFY_ONLINE_TITLE") icon:MGSettingsIcon(@"circle_check_filled") defaultsKey:@"msgs_presence_notify_online"];
    MGSetting *notifyOffline = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFY_OFFLINE_TITLE") icon:MGSettingsIcon(@"circle_xmark_filled") defaultsKey:@"msgs_presence_notify_offline"];
    MGSetting *notifyTyping = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFY_TYPING_TITLE") icon:MGSettingsIcon(@"keyboard") defaultsKey:@"msgs_presence_notify_typing"];
    MGSetting *notifyRead = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFY_READ_TITLE") icon:MGSettingsIcon(@"eye") defaultsKey:@"msgs_presence_notify_read"];
    MGSetting *mirrorToNotificationCenter = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFY_OUTSIDE_APP_TITLE")
                                                                       icon:MGSettingsIcon(@"notifications")
                                                                defaultsKey:@"msgs_presence_mirror_notification_center"];
    notifyOnline.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFY_ONLINE_HELP");
    notifyOffline.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFY_OFFLINE_HELP");
    notifyTyping.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFY_TYPING_HELP");
    notifyRead.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFY_READ_HELP");
    mirrorToNotificationCenter.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFY_OUTSIDE_APP_HELP");
    for (MGSetting *setting in @[ notifyOnline, notifyOffline, notifyTyping, notifyRead, mirrorToNotificationCenter ])
        setting.enabledProvider = masterEnabled;

    MGSetting *trackedUsers = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_ACTIVITY_TRACKED_USERS_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"users")
                                                    viewController:MGPresenceListViewController()];
    trackedUsers.userInfo = @{ @"accessoryText" : [NSString stringWithFormat:@"%lu", (unsigned long)MGPresenceUserList().count] };
    trackedUsers.enabledProvider = masterEnabled;
    trackedUsers.helpText = MGL(@"MESSAGES_ACTIVITY_TRACKED_USERS_HELP");

    MGSetting *accurateStatus = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_ACCURATE_STATUS_TITLE")
                                                            icon:MGSettingsIcon(@"check")
                                                     defaultsKey:@"msgs_presence_accurate_status"];
    MGSetting *refreshInterval = [MGSetting stepperCellWithTitle:MGL(@"MESSAGES_ACTIVITY_REFRESH_INTERVAL_TITLE")
                                                          subtitle:MGL(@"MESSAGES_ACTIVITY_REFRESH_INTERVAL_SUBTITLE")
                                                              icon:MGSettingsIcon(@"clock")
                                                       defaultsKey:@"msgs_presence_refresh_interval"
                                                               min:10
                                                               max:300
                                                              step:5
                                                             label:MGL(@"MESSAGES_ACTIVITY_REFRESH_INTERVAL_UNIT_PLURAL")
                                                     singularLabel:MGL(@"MESSAGES_ACTIVITY_REFRESH_INTERVAL_UNIT_SINGULAR")];
    accurateStatus.helpText = MGL(@"MESSAGES_ACTIVITY_ACCURATE_STATUS_HELP");
    refreshInterval.helpText = MGL(@"MESSAGES_ACTIVITY_REFRESH_INTERVAL_HELP");
    refreshInterval.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_presence_accurate_status"];
    };

    return @[
        MGTopicSection(@"", @[
            [MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFICATIONS_TITLE")
                                       icon:MGSettingsIcon(@"activity")
                                defaultsKey:@"msgs_presence_notifications"],
        ],
                        MGL(@"MESSAGES_ACTIVITY_MASTER_SWITCH_FOOTER")),
        MGTopicSection(MGL(@"MESSAGES_ACTIVITY_NOTIFICATIONS_HEADER"), @[
            notifyOnline,
            notifyOffline,
            notifyTyping,
            notifyRead,
        ],
                        nil),
        MGTopicSection(@"", @[
            mirrorToNotificationCenter,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_ACTIVITY_TRACKING_HEADER"), @[
            trackedUsers,
#if MG_DEV
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"MESSAGES_ACTIVITY_DIAGNOSTICS_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"info")
                                                    viewController:MGPresenceDiagnosticsViewController()],
                               MGL(@"MESSAGES_ACTIVITY_DIAGNOSTICS_HELP")),
#endif
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_ACTIVITY_ACCURACY_HEADER"), @[
            accurateStatus,
            refreshInterval,
        ],
                        nil)
    ];
}

@interface MGMessagesSettingsViewController : MGSettingsViewController
@end

@implementation MGMessagesSettingsViewController
- (instancetype)init {
    return [super initWithTitle:MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE") sections:MGMessagesSettingsSections() reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGMessagesSettingsSections()];
}

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super switchChanged:sender];
    if ([row.defaultsKey isEqualToString:@"msgs_manual_seen"] ||
        [row.defaultsKey isEqualToString:@"msgs_manual_visual_seen"]) {
        [self replaceSections:MGMessagesSettingsSections()];
    }
}
@end

static NSArray *MGMessagesSettingsSections(void) {
    BOOL manualSeen = [MGUtils getBoolPref:@"msgs_manual_seen"];
    MGSetting *manualSeenList = [MGSetting navigationCellWithTitle:MGDirectManualSeenListTitle(manualSeen)
                                                            subtitle:@""
                                                                icon:MGSettingsIcon(@"users")
                                                      viewController:MGDirectManualSeenListViewController()];
    manualSeenList.userInfo = @{@"accessoryText" : [NSString stringWithFormat:@"%lu", (unsigned long)MGDirectManualSeenThreadCount(manualSeen)]};
    // The list flips between an include and an exclude list with the manual-seen
    // switch, so its explanation has to flip with it.
    manualSeenList.helpText = manualSeen ? MGL(@"MESSAGES_MESSAGING_EXCLUDED_CHATS_HELP")
                                         : MGL(@"MESSAGES_MESSAGING_INCLUDED_CHATS_HELP");

    // Auto-seen triggers only act while manual seen is on. Keep their stored value
    // but lock the cells when manual seen is off.
    MGSetting *seenOnSend = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_MARK_SEEN_MESSAGE_SEND_TITLE") icon:MGSettingsIcon(@"messages") defaultsKey:@"msgs_seen_on_send"];
    MGSetting *seenOnReply = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_MARK_SEEN_MESSAGE_REPLY_TITLE") icon:MGSettingsIcon(@"reply") defaultsKey:@"msgs_seen_on_reply"];
    MGSetting *seenOnReaction = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_MARK_SEEN_REACTION_TITLE") icon:MGSettingsIcon(@"reactions") defaultsKey:@"msgs_seen_on_reaction"];
    MGSetting *seenOnTyping = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_MARK_SEEN_TYPING_TITLE") icon:MGSettingsIcon(@"keyboard") defaultsKey:@"msgs_seen_on_typing"];
    seenOnSend.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };
    seenOnReply.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };
    seenOnReaction.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };
    seenOnTyping.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };
    // The four triggers share one page, each explained in its own footer.
    MGSetting *markSeenOn = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_TITLE")
                                                        subtitle:@""
                                                            icon:MGSettingsIcon(@"circle_check")
                                                     navSections:@[
                                                         MGTopicSection(@"", @[ seenOnSend ], MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_SEND_HELP")),
                                                         MGTopicSection(@"", @[ seenOnReply ], MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_REPLY_HELP")),
                                                         MGTopicSection(@"", @[ seenOnReaction ], MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_REACTION_HELP")),
                                                         MGTopicSection(@"", @[ seenOnTyping ], MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_TYPING_HELP")),
                                                     ]];
    markSeenOn.helpText = MGL(@"MESSAGES_MESSAGING_MARK_SEEN_ON_HELP");
    markSeenOn.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };


    // Chooses where the manual-seen eye button lives: the top nav bar, or a
    // draggable bubble above the composer. Only meaningful while manual seen is on.
    // Up/Down arrows mirror the placement on both the menu items and the cell.
    MGSetting *seenButtonPosition = MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"MESSAGES_GENERAL_SEEN_BUTTON_POSITION_TITLE")
                                                                                              icon:MGSettingsIcon(@"arrow_up")
                                                                                              menu:MGSeenButtonPositionMenu()],
                                                                     MGSettingsIcon(@"arrow_up"));
    seenButtonPosition.helpText = MGL(@"MESSAGES_MESSAGING_SEEN_BUTTON_POSITION_HELP");
    seenButtonPosition.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };

    // Only changes how manual seen behaves, so it locks with the other triggers.
    MGSetting *keepSeenLocally = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_KEEP_SEEN_LOCALLY_TITLE") icon:MGSettingsIcon(@"eye_off") defaultsKey:@"msgs_manual_seen_keep_local"];
    keepSeenLocally.helpText = MGL(@"MESSAGES_MESSAGING_KEEP_SEEN_LOCALLY_HELP");
    MGSettingMarkedNew(keepSeenLocally, @"v1.7.0");
    keepSeenLocally.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_seen"];
    };

    // Stays usable after Keep Seen Locally is switched off: chats read while it
    // was on stay read here until they are reset from this list.
    MGSetting *locallySeen = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_MESSAGING_LOCALLY_SEEN_TITLE")
                                                         subtitle:@""
                                                             icon:MGSettingsIcon(@"history")
                                                   viewController:MGDirectLocalSeenListViewController()];
    locallySeen.helpText = MGL(@"MESSAGES_MESSAGING_LOCALLY_SEEN_HELP");
    MGSettingMarkedNewWithID(locallySeen, @"v1.7.0", @"msgs_locally_seen_list");
    locallySeen.accessoryTextProvider = ^NSString * {
        return [NSString stringWithFormat:@"%lu", (unsigned long)MGDirectLocalSeenPendingCount([MGUtils currentUserPK])];
    };

    // Advancing after a manual seen only applies while visual manual seen is on.
    MGSetting *advanceVisual = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_ADVANCE_AFTER_MANUAL_SEEN_TITLE") icon:MGSettingsIcon(@"autoscroll") defaultsKey:@"msgs_advance_visual_on_seen"];
    advanceVisual.helpText = MGL(@"MESSAGES_VISUAL_MESSAGES_ADVANCE_AFTER_SEEN_HELP");
    advanceVisual.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"msgs_manual_visual_seen"];
    };

    // Tri-state control for reformatting the chat-header last-active presence
    // label: Off / Smart / Date & Time.
    MGSetting *lastActiveFormat = MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"MESSAGES_GENERAL_LAST_ACTIVE_TITLE")
                                                                                            icon:MGSettingsIcon(@"clock")
                                                                                            menu:MGLastActiveFormatMenu()],
                                                                   MGSettingsIcon(@"clock"));
    lastActiveFormat.helpText = MGL(@"MESSAGES_INTERFACE_LAST_ACTIVE_HELP");

    // Extends the action button to the full-screen viewer for permanent chat media
    // (camera-roll photos/videos, chat-menu media), replacing IG's native Save.
    // Only meaningful while the master action button toggle is on.
    MGSetting *chatMediaActionButton = [MGSetting switchCellWithTitle:MGL(@"MESSAGES_GENERAL_ALSO_SHOW_CHAT_MEDIA_TITLE")
                                                                  icon:MGSettingsIcon(@"photo")
                                                           defaultsKey:kMGMessagesActionButtonChatMediaKey];
    chatMediaActionButton.helpText = MGL(@"MESSAGES_ACTION_BUTTON_ALSO_SHOW_CHAT_MEDIA_HELP");
    chatMediaActionButton.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:kMGMessagesActionButtonEnabledKey];
    };

    MGSetting *hiddenChatsEntry = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_HIDDEN_CHATS_HEADER")
                                                              subtitle:@""
                                                                  icon:MGSettingsIcon(@"messages_off")
                                                        viewController:[[MGHiddenChatsSettingsViewController alloc] init]];
    hiddenChatsEntry.userInfo = @{ @"accessoryText" : MGHiddenChatsSettingsSummary() };
    hiddenChatsEntry.helpText = MGL(@"MESSAGES_HIDDEN_CHATS_HELP");
    hiddenChatsEntry.searchSectionsProvider = ^NSArray * {
        return MGHiddenChatsSettingsSections();
    };

    MGSetting *fakeLocationEntry = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_FAKE_LOCATION_TITLE")
                                                               subtitle:@""
                                                                   icon:MGSettingsIcon(@"location")
                                                         viewController:[[MGFakeLocationSettingsViewController alloc] init]];
    fakeLocationEntry.userInfo = @{ @"accessoryText" : MGFakeLocationSettingsSummary() };
    fakeLocationEntry.helpText = MGL(@"MESSAGES_FAKE_LOCATION_HELP");
    fakeLocationEntry.searchSectionsProvider = ^NSArray * {
        return MGFakeLocationSettingsSections();
    };

    MGSetting *activityNotifications = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_ACTIVITY_NOTIFICATIONS_TITLE")
                                                                   subtitle:@""
                                                                       icon:MGSettingsIcon(@"activity")
                                                             viewController:[[MGActivityNotificationsSettingsViewController alloc] init]];
    activityNotifications.userInfo = @{ @"accessoryText" : MGPresenceSettingsSummary() };
    activityNotifications.helpText = MGL(@"MESSAGES_ACTIVITY_NOTIFICATIONS_HELP");
    activityNotifications.searchSectionsProvider = ^NSArray * {
        return MGActivityNotificationsSettingsSections();
    };

    return @[
        // Two short explanations, each about one control: they read better as
        // footers under their own rows than behind a shared info button.
        MGTopicSectionWithInfoSheet(MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
                                         MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_ACTION_BUTTON_MESSAGES_ACTION_BUTTON_TITLE")
                                                                        icon:MGSettingsIcon(@"action")
                                                                 defaultsKey:kMGMessagesActionButtonEnabledKey],
                                                            MGL(@"MESSAGES_ACTION_BUTTON_ENABLED_HELP")),
                                         MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceDirect),
                                         MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceDirect, MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE"), MGActionButtonSupportedActionsForSource(MGActionButtonSourceDirect), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceDirect))
                                     ],
                                                            nil),
                                     NO),
        MGTopicSection(@"", @[
            chatMediaActionButton,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_MESSAGING_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_UNLOCK_MESSAGE_PREVIEW_TITLE")
                                           icon:MGSettingsIcon(@"story_preview")
                                    defaultsKey:@"msgs_unlock_preview"],
                               MGL(@"MESSAGES_MESSAGING_UNLOCK_MESSAGE_PREVIEW_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_MANUALLY_MARK_SEEN_TITLE")
                                           icon:MGSettingsIcon(@"eye")
                                    defaultsKey:@"msgs_manual_seen"],
                               MGL(@"MESSAGES_MESSAGING_MANUALLY_MARK_SEEN_HELP")),
            markSeenOn,
            seenButtonPosition,
            manualSeenList,
        ],
                        nil),
        // Unnamed, so its help joins the Messaging info sheet above it.
        MGTopicSection(@"", @[
            keepSeenLocally,
            locallySeen,
        ],
                        nil),
        MGTopicSection(@"", @[
            hiddenChatsEntry,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_ACTIVITY_HEADER"), @[
            activityNotifications,
        ],
                        nil),
        MGTopicSection(MGL(@"ALERT_ACTION_DELETED_MESSAGES"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_KEEP_DELETED_MESSAGES_TITLE")
                                           icon:MGSettingsIcon(@"undo_circle")
                                    defaultsKey:@"msgs_keep_deleted"],
                               MGL(@"MESSAGES_DELETED_MESSAGES_KEEP_DELETED_MESSAGES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_CONFIRM_INBOX_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"msgs_confirm_refresh"],
                               MGL(@"MESSAGES_DELETED_MESSAGES_CONFIRM_INBOX_REFRESH_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_LOG_DELETED_MESSAGES_TITLE")
                                           icon:MGSettingsIcon(@"logs")
                                    defaultsKey:@"msgs_deleted_log"],
                               MGL(@"MESSAGES_DELETED_MESSAGES_LOG_DELETED_MESSAGES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_LOG_REMOVED_REACTIONS_TITLE")
                                           icon:MGSettingsIcon(@"reactions")
                                    defaultsKey:@"msgs_deleted_log_reactions"],
                               MGL(@"MESSAGES_DELETED_MESSAGES_LOG_REMOVED_REACTIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_RESPECT_SEEN_CHAT_LIST_TITLE")
                                           icon:MGSettingsIcon(@"eye")
                                    defaultsKey:@"msgs_deleted_log_respect_seen_list"],
                               MGL(@"MESSAGES_DELETED_MESSAGES_RESPECT_SEEN_CHAT_LIST_HELP")),
            [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_DELETED_MESSAGES_VIEW_DELETED_MESSAGES_TITLE")
                                        subtitle:@""
                                            icon:MGSettingsIcon(@"channels")
                                  viewController:[MGDeletedMessagesViewController new]],
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_TITLE"), @[
            lastActiveFormat,
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_HIDE_TYPING_STATUS_TITLE")
                                           icon:MGSettingsIcon(@"keyboard")
                                    defaultsKey:@"msgs_disable_typing"],
                               MGL(@"MESSAGES_INTERFACE_HIDE_TYPING_STATUS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_HIDE_REELS_BLEND_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"blend")
                                    defaultsKey:@"msgs_hide_reels_blend"],
                               MGL(@"MESSAGES_INTERFACE_HIDE_REELS_BLEND_BUTTON_HELP")),
            [MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_HIDE_AUDIO_CALL_BUTTON_TITLE")
                                       icon:MGSettingsIcon(@"call")
                                defaultsKey:@"msgs_hide_audio_call_btn"],
            [MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_HIDE_VIDEO_CALL_BUTTON_TITLE")
                                       icon:MGSettingsIcon(@"video")
                                defaultsKey:@"msgs_hide_video_call_btn"],
            [MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_HIDE_FLAG_BUTTON_TITLE")
                                       icon:MGSettingsIcon(@"flag")
                                defaultsKey:@"msgs_hide_flag_btn"],
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_INTERFACE_NO_SUGGESTED_CHATS_TITLE")
                                           icon:MGSettingsIcon(@"question")
                                    defaultsKey:@"msgs_hide_suggested_chats"],
                               MGL(@"MESSAGES_INTERFACE_NO_SUGGESTED_CHATS_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_VISUAL_MESSAGES_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_MANUALLY_MARK_SEEN_TITLE")
                                                          icon:MGSettingsIcon(@"eye")
                                                   defaultsKey:@"msgs_manual_visual_seen"],
                               MGL(@"MESSAGES_VISUAL_MESSAGES_MANUALLY_MARK_SEEN_HELP")),
            advanceVisual,
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VISUAL_MESSAGES_STOP_AUTO_ADVANCE_TITLE")
                                           icon:MGSettingsIcon(@"autoscroll_off")
                                    defaultsKey:@"msgs_stop_visual_auto_advance"],
                               MGL(@"MESSAGES_VISUAL_MESSAGES_STOP_AUTO_ADVANCE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VISUAL_MESSAGES_DISABLE_VIEW_ONCE_LIMITATIONS_TITLE")
                                           icon:MGSettingsIcon(@"view_once")
                                    defaultsKey:@"msgs_disable_view_once"],
                               MGL(@"MESSAGES_VISUAL_MESSAGES_DISABLE_VIEW_ONCE_LIMITATIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VANISH_MODE_DISABLE_SCREENSHOT_DETECTION_TITLE")
                                           icon:MGSettingsIcon(@"warning")
                                    defaultsKey:@"msgs_disable_screenshot_detection"],
                               MGL(@"MESSAGES_VISUAL_MESSAGES_SCREEN_CAPTURE_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_VANISH_MODE_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VANISH_MODE_DISABLE_SWIPE_UP_GESTURE_TITLE")
                                           icon:MGSettingsIcon(@"arrow_up")
                                    defaultsKey:@"msgs_disable_vanish_swipe_up"],
                               MGL(@"MESSAGES_VANISH_MODE_DISABLE_SWIPE_UP_GESTURE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VANISH_MODE_DISABLE_SCREENSHOT_DETECTION_TITLE")
                                           icon:MGSettingsIcon(@"warning")
                                    defaultsKey:@"msgs_hide_vanish_screenshot"],
                               MGL(@"MESSAGES_VANISH_MODE_SCREEN_CAPTURE_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_NOTES_LOCATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_NOTES_HIDE_NOTES_TRAY_TITLE")
                                           icon:MGSettingsIcon(@"notes")
                                    defaultsKey:@"msgs_hide_notes_tray"],
                               MGL(@"MESSAGES_NOTES_HIDE_NOTES_TRAY_HELP")),
            MGSettingWithHelp(MGAudioGatedSwitch(MGL(@"SETTINGS_MESSAGES_DOWNLOAD_NOTES_AUDIO_TEXT"), MGSettingsIcon(@"audio"), @"msgs_download_notes_audio"),
                               MGL(@"MESSAGES_NOTES_DOWNLOAD_AUDIO_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_NOTES_COPY_NOTE_TEXT_TITLE")
                                           icon:MGSettingsIcon(@"copy")
                                    defaultsKey:@"msgs_copy_note_text"],
                               MGL(@"MESSAGES_NOTES_COPY_NOTE_TEXT_HELP"))
        ],
                        nil),
        // Continues the section above, so the info button there explains these too.
        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_NOTES_HIDE_FRIENDS_MAP_TITLE")
                                           icon:MGSettingsIcon(@"map")
                                    defaultsKey:@"msgs_hide_friends_map"],
                               MGL(@"MESSAGES_NOTES_HIDE_FRIENDS_MAP_HELP")),
            fakeLocationEntry,
        ],
                        nil),
        MGTopicSection(MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE"), @[
            MGSettingWithHelp(MGAudioGatedSwitch(MGL(@"SETTINGS_MESSAGES_DOWNLOAD_VOICE_MESSAGES_MESSAGE"), MGSettingsIcon(@"audio_download"), @"msgs_download_audio_messages"),
                               MGL(@"MESSAGES_AUDIO_DOWNLOAD_VOICE_MESSAGES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_AUDIO_UPLOAD_AUDIO_TITLE")
                                           icon:MGSettingsIcon(@"audio_upload")
                                    defaultsKey:@"msgs_upload_audio_messages"],
                               MGL(@"MESSAGES_AUDIO_UPLOAD_AUDIO_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_AUDIO_TRIM_BEFORE_SENDING_TITLE")
                                           icon:MGSettingsIcon(@"trim")
                                    defaultsKey:@"msgs_audio_upload_trim"],
                               MGL(@"MESSAGES_AUDIO_TRIM_BEFORE_SENDING_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_MEDIA_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_UPLOAD_PHOTO_GALLERY_TITLE")
                                           icon:MGSettingsIcon(@"photo")
                                    defaultsKey:@"msgs_upload_gallery_media"],
                               MGL(@"MESSAGES_MEDIA_UPLOAD_PHOTO_GALLERY_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_SHOW_GIF_TITLE_TITLE")
                                           icon:MGSettingsIcon(@"gif")
                                    defaultsKey:@"msgs_gif_title"],
                               MGL(@"MESSAGES_MEDIA_SHOW_GIF_TITLE_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_CONFIRMATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_AUDIO_CALL_TITLE")
                                           icon:MGSettingsIcon(@"call")
                                    defaultsKey:kMGMessagesAudioCallConfirmKey],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_AUDIO_CALL_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VIDEO_CALL_TITLE")
                                           icon:MGSettingsIcon(@"video")
                                    defaultsKey:kMGMessagesVideoCallConfirmKey],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VIDEO_CALL_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_DOUBLE_TAP_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"msgs_confirm_double_tap"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_DOUBLE_TAP_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_REACTIONS_TITLE")
                                           icon:MGSettingsIcon(@"reactions")
                                    defaultsKey:@"msgs_confirm_reaction"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_REACTIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_REEL_SEND_TO_THREAD_TITLE")
                                           icon:MGSettingsIcon(@"messages")
                                    defaultsKey:@"msgs_confirm_reel_send_to_thread"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_REEL_SEND_TO_THREAD_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VOICE_MESSAGES_TITLE")
                                           icon:MGSettingsIcon(@"voice")
                                    defaultsKey:@"msgs_confirm_voice_msg"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VOICE_MESSAGES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_FOLLOW_REQUESTS_TITLE")
                                           icon:MGSettingsIcon(@"user_request")
                                    defaultsKey:@"msgs_confirm_follow_request"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_FOLLOW_REQUESTS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VANISH_MODE_TITLE")
                                           icon:MGSettingsIcon(@"vanish")
                                    defaultsKey:@"msgs_confirm_vanish_mode"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_VANISH_MODE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_CONFIRM_CHANGING_THEME_TITLE")
                                           icon:MGSettingsIcon(@"palette")
                                    defaultsKey:@"msgs_confirm_theme_change"],
                               MGL(@"MESSAGES_CONFIRMATION_CONFIRM_CHANGING_THEME_HELP"))
        ],
                        nil)
    ];
}

@implementation MGMessagesSettingsProvider

+ (MGSetting *)rootSetting {
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"messages")
                                               viewController:[[MGMessagesSettingsViewController alloc] init]];
    setting.searchSectionsProvider = ^NSArray * {
        return MGMessagesSettingsSections();
    };
    return MGSettingApplyIconTint(setting, [MGUtils MGColor_InstagramPrimaryText]);
}

@end
