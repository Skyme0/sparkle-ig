#import "MGGeneralSettingsProvider.h"
#import "../MGNewBadges.h"
#import "MGStrings.h"

#import <AVKit/AVKit.h>

#import "../../AssetUtils.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/MediaPreview/MGFullScreenImageViewController.h"
#import "../../Utils.h"
#import "../../Features/General/HideMuse.h"
#import "../../Features/General/KeepOtherAudioPlaying.h"
#import "../MGActionSectionIconPickerViewController.h"
#import "../MGAppIconCatalog.h"
#import "../MGAppIconPickerViewController.h"
#import "../MGPreferenceAvailability.h"
#import "../MGSettingsInfoSheetViewController.h"
#import "../MGTopicSettingsSupport.h"

// Media Preview & Menu rows. Built rather than declared inline because the Live Text
// and Picture in Picture toggles are omitted outright where the system can't honor
// them (no VisionKit image analysis, no PiP support): they are not settings the user
// can act on there, so they aren't shown at all.
static NSArray<MGSetting *> *MGGeneralMediaPreviewRows(void) {
    NSMutableArray<MGSetting *> *rows = [NSMutableArray array];
    [rows addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_MEDIA_INFO_TITLE")
                                                                  icon:MGSettingsIcon(@"info")
                                                           defaultsKey:@"general_preview_show_metadata"],
                                       MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_MEDIA_INFO_HELP"))];
    if (MGLiveTextIsSupported()) {
        [rows addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SELECT_TEXT_TITLE")
                                                                      icon:MGSettingsIcon(@"text")
                                                               defaultsKey:@"general_preview_live_text"],
                                           MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SELECT_TEXT_HELP"))];
    }
    if ([AVPictureInPictureController isPictureInPictureSupported]) {
        [rows addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_ALLOW_PIP_TITLE")
                                                                      icon:MGSettingsSystemIcon(@"pip", MGSettingsCellIconPointSize, UIImageSymbolWeightSemibold)
                                                               defaultsKey:@"general_preview_allow_pip"],
                                           MGL(@"GENERAL_MEDIA_PREVIEW_MENU_ALLOW_PIP_HELP"))];
    }
    [rows addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_DATE_MENU_TITLE")
                                                                  icon:MGSettingsIcon(@"calendar")
                                                           defaultsKey:@"general_action_btn_show_date"],
                                       MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_DATE_MENU_HELP"))];
    return rows;
}

// Muse surfaces only exist on newer builds, so the page is left out where
// neither does (410).
static MGSetting *MGHideMuseSetting(void) {
    MGSetting *setting = MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GENERAL_MUSE_TITLE")
                                                                        subtitle:@""
                                                                            icon:MGSettingsIcon(@"muse")
                                                                     navSections:@[
                                                                         MGTopicSection(MGL(@"GENERAL_MUSE_TITLE"), @[
                                                                             MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MUSE_HIDE_SHARE_SHEET_TITLE")
                                                                                                                    defaultsKey:@"general_hide_muse_share_sheet"],
                                                                                                MGL(@"GENERAL_MUSE_HIDE_SHARE_SHEET_HELP")),
                                                                             MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MUSE_HIDE_PROFILE_BUTTON_TITLE")
                                                                                                                    defaultsKey:@"general_hide_muse_profile_button"],
                                                                                                MGL(@"GENERAL_MUSE_HIDE_PROFILE_BUTTON_HELP"))
                                                                         ],
                                                                                         nil)
                                                                     ]],
                                             MGL(@"GENERAL_RECOMMENDATIONS_MUSE_HELP"));
    setting.hiddenProvider = ^BOOL {
        return !MGHideMuseShareSheetIsAvailable() && !MGHideMuseProfileButtonIsAvailable();
    };
    return MGSettingMarkedNewWithID(setting, @"v1.7.0", @"general_muse_page");
}

static MGSetting *MGKeepOtherAudioPlayingSetting(void) {
    BOOL available = MGKeepOtherAudioPlayingIsAvailable();
    MGSetting *setting = [MGSetting switchCellWithTitle:MGL(@"GENERAL_APP_KEEP_OTHER_AUDIO_PLAYING_TITLE")
                                                     icon:MGSettingsIcon(@"music")
                                              defaultsKey:@"general_keep_other_audio_playing"];
    MGSettingMarkedNew(setting, @"v1.7.0");
    setting.helpText = available ? MGL(@"GENERAL_APP_KEEP_OTHER_AUDIO_PLAYING_HELP")
                                 : MGL(@"GENERAL_APP_KEEP_OTHER_AUDIO_PLAYING_UNAVAILABLE_HELP");
    // Builds without the movie-mode switch never interrupt other audio on launch.
    setting.enabledProvider = ^BOOL {
        return available;
    };
    // Instagram reads the audio mode gate once per launch.
    setting.requiresRestart = YES;
    return setting;
}

static MGSetting *MGTappableTextLinksSetting(void) {
    MGSetting *setting = [MGSetting switchCellWithTitle:MGL(@"GENERAL_TEXT_LINKS_TITLE")
                                                     icon:MGSettingsIcon(@"web")
                                              defaultsKey:@"general_tappable_text_links"];
    setting.requiresRestart = YES;
    return setting;
}

@implementation MGGeneralSettingsProvider

+ (MGSetting *)defaultMenuIconSetting {
    MGActionSectionIconPickerViewController *controller =
        [[MGActionSectionIconPickerViewController alloc] initWithSelectedIconName:MGActionButtonOpenMenuIconName()
                                                                          onSelect:^(NSString *iconName) {
                                                                              MGPreferenceSetObject(iconName.length > 0 ? iconName : @"action", @"general_action_btn_default_menu_icon");
                                                                              [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
                                                                          }];
    controller.title = MGL(@"GENERAL_GENERAL_OPEN_MENU_ICON_TITLE");

    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"GENERAL_GENERAL_OPEN_MENU_ICON_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"action")
                                               viewController:controller];
    // The row's icon mirrors the chosen glyph, so the (cryptic) catalog name is
    // redundant as accessory text — let the adaptive icon convey the selection.
    setting.iconProvider = ^UIImage * {
        return MGSettingsIcon(MGActionButtonOpenMenuIconName());
    };
    setting.helpText = MGL(@"GENERAL_APP_OPEN_MENU_ICON_HELP");
    return setting;
}

+ (MGSetting *)appIconSetting {
    MGAppIconPickerViewController *controller = [[MGAppIconPickerViewController alloc] initWithSelectedIdentifier:[MGAppIconCatalog currentAppIconIdentifier]
                                                                                                           onSelect:nil];
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"GENERAL_GENERAL_APP_ICON_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"app")
                                               viewController:controller];
    setting.accessoryTextProvider = ^NSString * {
        MGAppIconItem *currentIcon = [MGAppIconCatalog currentAppIcon];
        return currentIcon.displayName.length > 0 ? currentIcon.displayName : MGL(@"MENU_DEFAULT");
    };
    setting.helpText = MGL(@"GENERAL_APP_APP_ICON_HELP");
    return setting;
}

+ (MGSetting *)perAccountSetting {
    MGSetting *setting = [MGSetting switchCellWithTitle:MGL(@"GENERAL_GENERAL_PER_ACCOUNT_SETTINGS_TITLE")
                                                     icon:MGSettingsIcon(@"user_circle")
                                              defaultsKey:kMGPrefPerAccountSettings];
    setting.helpText = MGL(@"GENERAL_ACCOUNTS_PER_ACCOUNT_SETTINGS_HELP");
    // Changes which key namespace every feature reads, and most enabled-state is
    // captured at hook install, so a restart applies it cleanly.
    setting.requiresRestart = YES;
    return setting;
}

// One entry of the per-account explainer: a settings page and the settings on
// it that every account shares. An entry with no title is a plain note.
static MGSetting *MGPerAccountSharedEntry(NSString *title, UIImage *icon, NSString *help) {
    MGSetting *entry = [MGSetting buttonCellWithTitle:title subtitle:nil icon:icon action:^{}];
    entry.helpText = help;
    return entry;
}

+ (MGSetting *)perAccountInfoSetting {
    return MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"ALERT_ACTION_HOW_WORKS")
                                                     subtitle:nil
                                                         icon:MGSettingsIcon(@"info")
                                                       action:^{
                                                           // Mirrors the shared keys in MGPrefIsGlobalKey (Utils.m). Keep the
                                                           // two in step; install-wide internals and dev tools are left out.
                                                           NSArray<MGSetting *> *entries = @[
                                                               MGPerAccountSharedEntry(@"", nil, MGL(@"GENERAL_ACCOUNTS_SHARED_INTRO_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"GENERAL_GENERAL_APP_ICON_TITLE"), MGSettingsIcon(@"app"), MGL(@"GENERAL_ACCOUNTS_SHARED_APP_ICON_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"INTERFACE_TITLE"), MGSettingsIcon(@"interface"), MGL(@"GENERAL_ACCOUNTS_SHARED_INTERFACE_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"INTERFACE_TAB_BAR_TITLE"), MGSettingsIcon(@"layout"), MGL(@"GENERAL_ACCOUNTS_SHARED_TAB_BAR_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"FEED_TITLE"), MGSettingsIcon(@"feed"), MGL(@"GENERAL_ACCOUNTS_SHARED_FEED_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"REELS_TITLE"), MGSettingsIcon(@"reels"), MGL(@"GENERAL_ACCOUNTS_SHARED_REELS_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"DOWNLOADS_DOWNLOADS_SETTINGS_ENCODING_SETTINGS_TITLE"), MGSettingsIcon(@"settings"), MGL(@"GENERAL_ACCOUNTS_SHARED_ENCODING_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"GALLERY_TITLE"), MGSettingsIcon(@"martygram_gallery"), MGL(@"GENERAL_ACCOUNTS_SHARED_GALLERY_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"MESSAGES_FAKE_LOCATION_TITLE"), MGSettingsIcon(@"location"), MGL(@"GENERAL_ACCOUNTS_SHARED_FAKE_LOCATION_TEXT")),
                                                               MGPerAccountSharedEntry(MGL(@"TOOLS_TITLE"), MGSettingsIcon(@"toolbox"), MGL(@"GENERAL_ACCOUNTS_SHARED_TOOLS_TEXT")),
                                                           ];
                                                           [MGSettingsInfoSheetViewController presentFromViewController:topMostController()
                                                                                                                   title:MGL(@"GENERAL_GENERAL_PER_ACCOUNT_SETTINGS_TITLE")
                                                                                                                    rows:entries];
                                                       }],
                              MGL(@"GENERAL_ACCOUNTS_HOW_IT_WORKS_HELP"));
}

+ (MGSetting *)rootSetting {
    MGSetting *clearCacheSetting = [MGSetting buttonCellWithTitle:MGL(@"GENERAL_GENERAL_CLEAR_CACHE_TITLE")
                                                           subtitle:@""
                                                               icon:MGSettingsIcon(@"trash")
                                                             action:^(void) {
                                                                 __block MGNotificationPillView *pill = nil;
                                                                 BOOL started = [MGUtils cleanCacheInBackgroundWithCompletion:^(unsigned long long freedBytes) {
                                                                     NSString *subtitle = freedBytes > 0
                                                                                              ? [NSString stringWithFormat:MGL(@"SETTINGS_GENERAL_CACHE_FREED_TEXT"), [NSByteCountFormatter stringFromByteCount:(long long)freedBytes countStyle:NSByteCountFormatterCountStyleFile]]
                                                                                              : MGL(@"SETTINGS_GENERAL_CACHE_ALREADY_EMPTY_TEXT");
                                                                     [pill showSuccessWithTitle:MGL(@"SETTINGS_GENERAL_CACHE_CLEARED_TEXT") subtitle:subtitle icon:nil];
                                                                 }];
                                                                 if (!started)
                                                                     return;
                                                                 // The clear walks every cached file, so it can take a few seconds:
                                                                 // show it as unmeasurable work until the completion lands.
                                                                 pill = MGNotifyProgress(kMGNotificationSettingsClearCache, MGL(@"SETTINGS_GENERAL_CACHE_CLEARING_PROGRESS"), nil);
                                                                 pill.cancellable = NO;
                                                                 [pill setProgressIndeterminate:YES];
                                                             }];
    clearCacheSetting.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearCacheSetting.iconTintColor = [MGUtils MGColor_InstagramDestructive];
    clearCacheSetting.accessoryTextProvider = ^NSString * {
        return [MGUtils cachedFormattedCacheSize];
    };
    clearCacheSetting.helpText = MGL(@"GENERAL_STORAGE_CLEAR_CACHE_HELP");

    return MGTopicNavigationSetting(MGL(@"GENERAL_TITLE"), @"settings", 24.0, @[
        MGTopicSection(MGL(@"GENERAL_ACCOUNTS_HEADER"), @[
            [self perAccountSetting],
            [self perAccountInfoSetting]
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_BEHAVIOR_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"ALERT_ACTION_COPY_TEXT")
                                                          icon:MGSettingsIcon(@"text")
                                                   defaultsKey:@"general_copy_text"],
                               MGL(@"GENERAL_BEHAVIOR_COPY_TEXT_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_BEHAVIOR_COPY_LINKS_WITHOUT_TRACKING_TITLE")
                                                          icon:MGSettingsIcon(@"user_unfollow")
                                                   defaultsKey:@"general_strip_share_link_tracking"],
                               MGL(@"GENERAL_BEHAVIOR_COPY_LINKS_WITHOUT_TRACKING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_BEHAVIOR_HOLD_SEND_COPY_LINK_TITLE")
                                                          icon:MGSettingsIcon(@"link")
                                                   defaultsKey:@"general_hold_send_copy_link"],
                               MGL(@"GENERAL_BEHAVIOR_HOLD_SEND_COPY_LINK_HELP")),
            MGSettingWithHelp(MGTappableTextLinksSetting(), MGL(@"GENERAL_TEXT_LINKS_HELP")),
            MGSettingWithHelp(MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"GENERAL_BROWSER_LINKS_TITLE")
                                                                                         icon:MGSettingsIcon(@"web")
                                                                                         menu:MGLinkOpeningModeMenu()],
                                                                MGSettingsIcon(@"external_link")),
                                MGL(@"GENERAL_BROWSER_LINKS_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_SHARING_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_SHARING_HIDE_CREATE_GROUP_BUTTON_TITLE")
                                                          icon:MGSettingsIcon(@"group")
                                                   defaultsKey:@"general_hide_create_group"],
                               MGL(@"GENERAL_SHARING_HIDE_CREATE_GROUP_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_SHARING_CONFIRM_CREATE_GROUP_TITLE")
                                                          icon:MGSettingsIcon(@"group")
                                                   defaultsKey:@"general_confirm_create_group"],
                               MGL(@"GENERAL_SHARING_CONFIRM_CREATE_GROUP_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_SHARING_CONFIRM_SENDING_POST_TITLE")
                                                          icon:MGSettingsIcon(@"messages")
                                                   defaultsKey:@"general_confirm_send"],
                               MGL(@"GENERAL_SHARING_CONFIRM_SENDING_POST_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_TITLE")
                                                          icon:MGSettingsIcon(@"pin")
                                                   defaultsKey:@"general_share_sheet_pins"],
                               MGL(@"GENERAL_SHARING_PIN_RECIPIENTS_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_RECOMMENDATIONS_HEADER"), @[
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GENERAL_ADS_HEADER")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"ads")
                                                       navSections:@[
                                                           MGTopicSection(MGL(@"GENERAL_ADS_HEADER"), @[
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_FEED_ADS_TITLE")
                                                                                   defaultsKey:@"general_hide_ads_feed"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_STORY_ADS_TITLE")
                                                                                   defaultsKey:@"general_hide_ads_stories"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_REELS_ADS_TITLE")
                                                                                   defaultsKey:@"general_hide_ads_reels"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_EXPLORE_ADS_TITLE")
                                                                                   defaultsKey:@"general_hide_ads_explore"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_REELS_SHOPPING_CTA_TITLE")
                                                                                   defaultsKey:@"general_hide_reels_shopping_cta"]
                                                           ],
                                                                           nil)
                                                       ]],
                               MGL(@"GENERAL_RECOMMENDATIONS_ADS_HELP")),
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GENERAL_ADS_META_AI_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"meta_ai")
                                                       navSections:@[
                                                           MGTopicSection(@"", @[
                                                               MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_DIRECT_TITLE")
                                                                                                      defaultsKey:@"general_hide_meta_ai_msgs"],
                                                                                  MGL(@"GENERAL_ADS_HIDE_DIRECT_HELP")),
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_EXPLORE_SEARCH_TITLE")
                                                                                   defaultsKey:@"general_hide_meta_ai_explore"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_COMMENTS_TITLE")
                                                                                   defaultsKey:@"general_hide_meta_ai_comments"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_CREATION_TOOLS_TITLE")
                                                                                   defaultsKey:@"general_hide_meta_ai_creation"],
                                                               MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_ADS_HIDE_GLOBAL_AI_CHROME_TITLE")
                                                                                                      defaultsKey:@"general_hide_meta_ai_global"],
                                                                                  MGL(@"GENERAL_ADS_HIDE_GLOBAL_AI_CHROME_HELP"))
                                                           ],
                                                                           nil)
                                                       ]],
                               MGL(@"GENERAL_RECOMMENDATIONS_META_AI_HELP")),
            MGHideMuseSetting(),
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"GENERAL_ADS_SUGGESTED_USERS_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"users")
                                                       navSections:@[
                                                           MGTopicSection(MGL(@"GENERAL_ADS_SUGGESTED_USERS_TITLE"), @[
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_FEED_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_feed"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_REELS_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_reels"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_DIRECT_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_msgs"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_SEARCH_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_search"],
                                                               MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_PROFILE_SUGGESTIONS_TITLE")
                                                                                                      defaultsKey:@"general_hide_suggested_users_profile"],
                                                                                  MGL(@"GENERAL_SUGGESTED_USERS_HIDE_PROFILE_SUGGESTIONS_HELP")),
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_ACTIVITY_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_activity"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_FOLLOW_LIST_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_follow_lists"],
                                                               [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_SUBSCRIPTION_SUGGESTIONS_TITLE")
                                                                                   defaultsKey:@"general_hide_suggested_users_subscriptions"]
                                                           ],
                                                                           nil)
                                                       ]],
                               MGL(@"GENERAL_RECOMMENDATIONS_SUGGESTED_USERS_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_MEDIA_PREVIEW_MENU_HEADER"), MGGeneralMediaPreviewRows(), nil),
        MGTopicSection(MGL(@"GENERAL_COMMENTS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_COPY_COMMENT_TITLE")
                                                          icon:MGSettingsIcon(@"copy")
                                                   defaultsKey:@"general_comments_copy_text"],
                               MGL(@"GENERAL_COMMENTS_COPY_COMMENT_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_COMMENT_MEDIA_ACTIONS_TITLE")
                                                          icon:MGSettingsIcon(@"action")
                                                   defaultsKey:@"general_comments_media_actions"],
                               MGL(@"GENERAL_COMMENTS_COMMENT_MEDIA_ACTIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_SHOW_GIF_TITLE_TITLE")
                                                          icon:MGSettingsIcon(@"gif")
                                                   defaultsKey:@"general_comments_gif_title"],
                               MGL(@"GENERAL_COMMENTS_SHOW_GIF_TITLE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_UPLOAD_PHOTO_GALLERY_TITLE")
                                                          icon:MGSettingsIcon(@"photo")
                                                   defaultsKey:@"general_comments_gallery_upload"],
                               MGL(@"GENERAL_COMMENTS_UPLOAD_PHOTO_GALLERY_HELP"))
        ],
                        nil),
        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_SWIPE_CLOSE_COMMENTS_TITLE")
                                                          icon:MGSettingsIcon(@"left_right")
                                                   defaultsKey:@"general_comments_swipe_close"],
                               MGL(@"GENERAL_COMMENTS_SWIPE_CLOSE_COMMENTS_HELP")),
            MGSettingWithHelp(MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"GENERAL_COMMENTS_SWIPE_DIRECTION_TITLE") icon:MGSettingsIcon(@"left_right") menu:MGSwipeCloseCommentsDirectionMenu()], MGSettingsIcon(@"left_right")),
                               MGL(@"GENERAL_COMMENTS_SWIPE_DIRECTION_HELP")),
            MGSettingMarkedNew(MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_SWIPE_CLOSE_FULLY_TITLE")
                                                          icon:MGSettingsIcon(@"arrow_down")
                                                   defaultsKey:@"general_comments_swipe_close_fully"],
                               MGL(@"GENERAL_COMMENTS_SWIPE_CLOSE_FULLY_HELP")), @"v1.7.0"),
        ],
                        nil),
        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_CONFIRM_COMMENT_LIKE_TITLE")
                                                          icon:MGSettingsIcon(@"heart")
                                                   defaultsKey:@"general_comments_confirm_like"],
                               MGL(@"GENERAL_COMMENTS_CONFIRM_COMMENT_LIKE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_HIDE_COMMENT_SHOPPING_TITLE")
                                                          icon:MGSettingsIcon(@"shopping_bag")
                                                   defaultsKey:@"general_comments_hide_shopping"],
                               MGL(@"GENERAL_COMMENTS_HIDE_COMMENT_SHOPPING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_HIDE_GIFTS_BUTTON_TITLE")
                                                          icon:MGSettingsIcon(@"gift")
                                                   defaultsKey:@"general_comments_hide_gifts_button"],
                               MGL(@"GENERAL_COMMENTS_HIDE_GIFTS_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_COMMENTS_HIDE_EMOJI_BAR_TITLE")
                                                          icon:MGSettingsIcon(@"reactions")
                                                   defaultsKey:@"general_comments_hide_emoji_bar"],
                               MGL(@"GENERAL_COMMENTS_HIDE_EMOJI_BAR_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"ALERT_ACTION_STORAGE"), @[
            clearCacheSetting,
            MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"GENERAL_STORAGE_AUTO_CLEAR_CACHE_TITLE")
                                                        icon:MGSettingsIcon(@"clock")
                                                        menu:MGCacheAutoClearMenu()],
                               MGL(@"GENERAL_STORAGE_AUTO_CLEAR_CACHE_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_APP_HEADER"), @[
            [self appIconSetting],
            [self defaultMenuIconSetting],
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_APP_DISABLE_APP_HAPTICS_TITLE")
                                                          icon:MGSettingsIcon(@"haptics")
                                                   defaultsKey:@"general_disable_haptics"],
                               MGL(@"GENERAL_APP_DISABLE_APP_HAPTICS_HELP")),
            MGKeepOtherAudioPlayingSetting()
        ],
                        nil),
    ]);
}

@end
