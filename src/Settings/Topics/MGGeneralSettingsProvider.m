#import "MGStrings.h"
#import "MGGeneralSettingsProvider.h"

#import "../../AssetUtils.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Utils.h"
#import "../MGActionSectionIconPickerViewController.h"
#import "../MGAppIconCatalog.h"
#import "../MGAppIconPickerViewController.h"
#import "../../Shared/MediaPreview/MGFullScreenImageViewController.h"
#import "../MGPreferenceAvailability.h"
#import "../MGTopicSettingsSupport.h"

// Media Preview & Menu rows. Built rather than declared inline because the Live Text
// toggle is omitted outright on systems whose VisionKit can't analyze images: it is
// not a setting the user can act on there, so it isn't shown at all.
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
    [rows addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_DATE_MENU_TITLE")
                                                                  icon:MGSettingsIcon(@"calendar")
                                                           defaultsKey:@"general_action_btn_show_date"],
                                       MGL(@"GENERAL_MEDIA_PREVIEW_MENU_SHOW_DATE_MENU_HELP"))];
    return rows;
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

+ (MGSetting *)perAccountInfoSetting {
    return MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"ALERT_ACTION_HOW_WORKS")
                                  subtitle:nil
                                      icon:MGSettingsIcon(@"info")
                                    action:^{
                                        NSString *message =
                                            MGL(@"SETTINGS_GENERAL_EACH_LOGGED_ACCOUNT_GETS_OWN_MARTYGRAM_SETTINGS_NEWLY_SEEN_TEXT");

                                        [MGIGAlertPresenter presentAlertFromViewController:topMostController()
                                                                                      title:MGL(@"GENERAL_GENERAL_PER_ACCOUNT_SETTINGS_TITLE")
                                                                                    message:message
                                                                                    actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleCancel handler:nil] ]];
                                    }],
                              MGL(@"GENERAL_ACCOUNTS_HOW_IT_WORKS_HELP"));
}

+ (MGSetting *)rootSetting {
    MGSetting *clearCacheSetting = [MGSetting buttonCellWithTitle:MGL(@"GENERAL_GENERAL_CLEAR_CACHE_TITLE")
                                                           subtitle:@""
                                                               icon:MGSettingsIcon(@"trash")
                                                             action:^(void) {
                                                                 unsigned long long freedBytes = [MGUtils cleanCacheReturningFreedBytes];
                                                                 NSString *subtitle = freedBytes > 0
                                                                                          ? [NSString stringWithFormat:@"Freed %@", [NSByteCountFormatter stringFromByteCount:(long long)freedBytes countStyle:NSByteCountFormatterCountStyleFile]]
                                                                                          : MGL(@"SETTINGS_GENERAL_CACHE_ALREADY_EMPTY_TEXT");
                                                                 MGNotify(kMGNotificationSettingsClearCache, MGL(@"SETTINGS_GENERAL_CACHE_CLEARED_TEXT"), subtitle, @"circle_check_filled", MGNotificationToneForIconResource(@"circle_check_filled"));
                                                             }];
    clearCacheSetting.tintColor = [MGUtils MGColor_InstagramDestructive];
    clearCacheSetting.iconTintColor = [MGUtils MGColor_InstagramDestructive];
    clearCacheSetting.accessoryTextProvider = ^NSString * {
        return [MGUtils formattedCacheSize];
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
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_BEHAVIOR_HIDE_RECENT_SEARCHES_TITLE")
                                                          icon:MGSettingsIcon(@"search")
                                                   defaultsKey:@"general_hide_recent_searches"
                                               requiresRestart:YES],
                               MGL(@"GENERAL_BEHAVIOR_HIDE_RECENT_SEARCHES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_BEHAVIOR_COPY_LINKS_WITHOUT_TRACKING_TITLE")
                                                          icon:MGSettingsIcon(@"user_unfollow")
                                                   defaultsKey:@"general_strip_share_link_tracking"],
                               MGL(@"GENERAL_BEHAVIOR_COPY_LINKS_WITHOUT_TRACKING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"GENERAL_BEHAVIOR_HOLD_SEND_COPY_LINK_TITLE")
                                                          icon:MGSettingsIcon(@"link")
                                                   defaultsKey:@"general_hold_send_copy_link"],
                               MGL(@"GENERAL_BEHAVIOR_HOLD_SEND_COPY_LINK_HELP")),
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
                                            [MGSetting switchCellWithTitle:MGL(@"GENERAL_SUGGESTED_USERS_HIDE_PROFILE_SUGGESTIONS_TITLE")
                                                                defaultsKey:@"general_hide_suggested_users_profile"],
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
        MGTopicSection(MGL(@"GENERAL_MEDIA_PREVIEW_MENU_HEADER"),
                        MGGeneralMediaPreviewRows(), nil),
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
                               MGL(@"GENERAL_APP_DISABLE_APP_HAPTICS_HELP"))
        ],
                        nil),
    ]);
}

@end
