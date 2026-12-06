#import "MGStrings.h"
#import "MGFeedSettingsProvider.h"

#import "../../Features/Feed/HeaderActionButton.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../MGNewBadges.h"
#import "../MGTopicSettingsSupport.h"

static NSString *const kMGFeedActionButtonEnabledKey = @"feed_action_btn";

// One switch per destination the header button can open, from the list tab
// holds share. Destinations added after the button shipped carry the NEW pill.
static NSArray<MGSetting *> *MGFeedHeaderDestinationSwitches(void) {
    NSSet<NSString *> *original = [NSSet setWithArray:@[ @"gallery", @"analyzer", @"deleted", @"downloads", @"settings" ]];
    NSMutableArray<MGSetting *> *switches = [NSMutableArray array];
    for (MGHeaderDestination *destination in MGHeaderButtonAllDestinations()) {
        MGSetting *row = [MGSetting switchCellWithTitle:destination.title
                                                     icon:MGSettingsIcon(destination.iconName)
                                              defaultsKey:destination.prefKey];
        if (![original containsObject:destination.identifier])
            MGSettingMarkedNew(row, @"v1.7.0");
        [switches addObject:row];
    }
    return switches;
}

@implementation MGFeedSettingsProvider

+ (MGSetting *)rootSetting {
    return MGTopicNavigationSetting(MGL(@"FEED_TITLE"), @"feed", 24.0, @[
        MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_ACTION_BUTTON_FEED_ACTION_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"action")
                                    defaultsKey:kMGFeedActionButtonEnabledKey],
                               MGL(@"FEED_ACTION_BUTTON_ENABLED_HELP")),
            MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceFeed),
            MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceFeed, @"Feed", MGActionButtonSupportedActionsForSource(MGActionButtonSourceFeed), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceFeed))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_HEADER_SHORTCUT_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_HEADER_SHORTCUT_FEED_HEADER_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"action")
                                    defaultsKey:kMGHeaderButtonEnabledKey],
                               MGL(@"FEED_HEADER_SHORTCUT_ENABLED_HELP")),
            MGFeedHeaderButtonDefaultActionNavigationSetting(),
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"FEED_HEADER_SHORTCUT_CONFIGURE_DESTINATIONS_TITLE")
                                           subtitle:@""
                                               icon:MGSettingsIcon(@"sliders")
                                        navSections:@[
                                            MGTopicSection(MGL(@"FEED_DESTINATIONS_HEADER"), MGFeedHeaderDestinationSwitches(), nil)
                                        ]],
                               MGL(@"FEED_HEADER_SHORTCUT_CONFIGURE_DESTINATIONS_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_LAYOUT_HEADER"), @[
            MGSettingWithHelp(MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"FEED_LAYOUT_MAIN_FEED_TITLE") icon:MGSettingsIcon(@"feed") menu:MGMainFeedModeMenu()], MGSettingsIcon(@"feed")),
                               MGL(@"FEED_LAYOUT_MAIN_FEED_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_DISABLE_APP_ICON_GESTURE_TITLE")
                                           icon:MGSettingsIcon(@"app")
                                    defaultsKey:@"feed_disable_appicon_gesture"],
                               MGL(@"FEED_LAYOUT_DISABLE_APP_ICON_GESTURE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_STORIES_TRAY_TITLE")
                                           icon:MGSettingsIcon(@"story")
                                    defaultsKey:@"feed_hide_stories_tray"],
                               MGL(@"FEED_LAYOUT_HIDE_STORIES_TRAY_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_ENTIRE_FEED_TITLE")
                                           icon:MGSettingsIcon(@"feed")
                                    defaultsKey:@"feed_hide_entire_feed"],
                               MGL(@"FEED_LAYOUT_HIDE_ENTIRE_FEED_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_POSTS_TITLE")
                                           icon:MGSettingsIcon(@"carousel")
                                    defaultsKey:@"feed_hide_suggested_posts"],
                               MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_POSTS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_REELS_TITLE")
                                           icon:MGSettingsIcon(@"reels_gallery")
                                    defaultsKey:@"feed_hide_suggested_reels"],
                               MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_REELS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_THREADS_TITLE")
                                           icon:MGSettingsIcon(@"threads")
                                    defaultsKey:@"feed_hide_suggested_threads"],
                               MGL(@"FEED_LAYOUT_HIDE_SUGGESTED_THREADS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_META_PROMOTIONS_TITLE")
                                           icon:MGSettingsIcon(@"ads")
                                    defaultsKey:@"feed_hide_meta_promotions"],
                               MGL(@"FEED_LAYOUT_HIDE_META_PROMOTIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_REPOST_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"feed_hide_repost_btn"
                                requiresRestart:YES],
                               MGL(@"FEED_LAYOUT_HIDE_REPOST_BUTTON_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_METRICS_HEADER"), @[
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_LIKE_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"feed_hide_like_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_COMMENT_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"comment")
                                    defaultsKey:@"feed_hide_comment_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_REPOST_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"feed_hide_repost_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_RESHARE_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"messages")
                                    defaultsKey:@"feed_hide_reshare_count"]
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_MEDIA_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_MEDIA_LONG_PRESS_EXPAND_TITLE")
                                           icon:MGSettingsIcon(@"expand")
                                    defaultsKey:@"feed_long_press_expand"],
                               MGL(@"FEED_MEDIA_LONG_PRESS_EXPAND_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_MEDIA_DISABLE_VIDEO_AUTOPLAY_TITLE")
                                           icon:MGSettingsIcon(@"autoplay_off")
                                    defaultsKey:@"feed_disable_autoplay"
                                requiresRestart:YES],
                               MGL(@"FEED_MEDIA_DISABLE_VIDEO_AUTOPLAY_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_MEDIA_START_EXPANDED_VIDEOS_MUTED_TITLE")
                                           icon:MGSettingsIcon(@"volume_off")
                                    defaultsKey:@"feed_expanded_vid_start_muted"],
                               MGL(@"FEED_MEDIA_START_EXPANDED_VIDEOS_MUTED_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_REFRESH_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_REFRESH_DISABLE_HOME_TAB_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"home")
                                    defaultsKey:@"feed_disable_home_refresh"],
                               MGL(@"FEED_REFRESH_DISABLE_HOME_TAB_REFRESH_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_REFRESH_DISABLE_BACKGROUND_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"feed_disable_bg_refresh"],
                               MGL(@"FEED_REFRESH_DISABLE_BACKGROUND_REFRESH_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_CONFIRMATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_LIKE_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"feed_confirm_post_like"],
                               MGL(@"FEED_CONFIRMATION_CONFIRM_LIKE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_DOUBLE_TAP_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"feed_confirm_double_tap_like"],
                               MGL(@"FEED_CONFIRMATION_CONFIRM_DOUBLE_TAP_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_REPOST_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"feed_confirm_repost"],
                               MGL(@"FEED_CONFIRMATION_CONFIRM_REPOST_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_FEED_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"feed_confirm_refresh"],
                               MGL(@"FEED_CONFIRMATION_CONFIRM_FEED_REFRESH_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_POSTING_COMMENT_TITLE")
                                           icon:MGSettingsIcon(@"comment")
                                    defaultsKey:@"feed_confirm_post_comment"],
                               MGL(@"FEED_CONFIRMATION_CONFIRM_POSTING_COMMENT_HELP"))
        ],
                        nil)
    ]);
}

@end
