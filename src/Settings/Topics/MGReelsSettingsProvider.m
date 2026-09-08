#import "MGReelsSettingsProvider.h"
#import "MGStrings.h"

#import "../../Features/Reels/HideReelsHeader.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../MGTopicSettingsSupport.h"

static NSString *const kMGReelsActionButtonEnabledKey = @"reels_action_btn";

@implementation MGReelsSettingsProvider

+ (MGSetting *)rootSetting {
    return MGTopicNavigationSetting(MGL(@"REELS_TITLE"), @"reels", 24.0, @[
        MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_ACTION_BUTTON_REELS_ACTION_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"action")
                                    defaultsKey:kMGReelsActionButtonEnabledKey],
                               MGL(@"REELS_ACTION_BUTTON_ENABLED_HELP")),
            MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceReels),
            MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceReels, @"Reels", MGActionButtonSupportedActionsForSource(MGActionButtonSourceReels), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceReels))
        ],
                        nil),
        MGTopicSection(MGL(@"GENERAL_BEHAVIOR_HEADER"), @[
            MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"REELS_BEHAVIOR_TAP_CONTROLS_TITLE")
                                         icon:MGSettingsIcon(@"play")
                                         menu:MGReelsTapControlMenu()],
                               MGL(@"REELS_BEHAVIOR_TAP_CONTROLS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_SHOW_PROGRESS_SCRUBBER_TITLE")
                                           icon:MGSettingsIcon(@"clock")
                                    defaultsKey:@"reels_show_scrubber"],
                               MGL(@"REELS_BEHAVIOR_SHOW_PROGRESS_SCRUBBER_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_DISABLE_AUTO_UNMUTING_REELS_TITLE")
                                           icon:MGSettingsIcon(@"volume_off")
                                    defaultsKey:@"reels_disable_auto_unmute"
                                requiresRestart:YES],
                               MGL(@"REELS_BEHAVIOR_DISABLE_AUTO_UNMUTING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_DISABLE_REELS_TAB_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"reels_disable_tab_refresh"],
                               MGL(@"REELS_BEHAVIOR_DISABLE_TAB_REFRESH_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"REELS_LIMITS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LIMITS_DISABLE_SCROLLING_REELS_TITLE")
                                           icon:MGSettingsIcon(@"autoscroll")
                                    defaultsKey:@"reels_disable_scrolling"
                                requiresRestart:YES],
                               MGL(@"REELS_LIMITS_DISABLE_SCROLLING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LIMITS_PREVENT_DOOM_SCROLLING_TITLE")
                                           icon:MGSettingsIcon(@"arrow_down")
                                    defaultsKey:@"reels_prevent_doom_scroll"],
                               MGL(@"REELS_LIMITS_PREVENT_DOOM_SCROLLING_HELP")),
            MGSettingWithHelp([MGSetting stepperCellWithTitle:MGL(@"REELS_LIMITS_DOOM_SCROLLING_LIMIT_TITLE")
                                        subtitle:MGL(@"REELS_LIMITS_ONLY_LOADS_SUBTITLE")
                                     defaultsKey:@"reels_doom_scroll_limit"
                                             min:1
                                             max:100
                                            step:1
                                           label:@"reels"
                                   singularLabel:@"reel"],
                               MGL(@"REELS_LIMITS_DOOM_SCROLLING_LIMIT_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_LAYOUT_HEADER"), @[
            ({
                // The reels viewer keeps one navigation bar per session, so turning this off has
                // to reach the bar that is already built or it stays hidden until relaunch.
                MGSetting *hideHeader = [MGSetting switchCellWithTitle:MGL(@"REELS_LAYOUT_HIDE_REELS_HEADER_TITLE")
                                                                    icon:MGSettingsIcon(@"reels")
                                                             defaultsKey:@"reels_hide_header"];
                hideHeader.action = ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGHideReelsHeaderDidChangeNotification
                                                                        object:nil];
                };
                hideHeader.helpText = MGL(@"REELS_LAYOUT_HIDE_REELS_HEADER_HELP");
                hideHeader;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LAYOUT_HIDE_VIEWER_COMMENT_BAR_TITLE")
                                           icon:MGSettingsIcon(@"comment")
                                    defaultsKey:@"reels_hide_viewer_comment_bar"
                                requiresRestart:YES],
                               MGL(@"REELS_LAYOUT_HIDE_VIEWER_COMMENT_BAR_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_LAYOUT_HIDE_REPOST_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"reels_hide_repost_btn"
                                requiresRestart:YES],
                               MGL(@"REELS_LAYOUT_HIDE_REPOST_BUTTON_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_METRICS_HEADER"), @[
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_LIKE_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"reels_hide_like_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_COMMENT_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"comment")
                                    defaultsKey:@"reels_hide_comment_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_REPOST_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"reels_hide_repost_count"],
            [MGSetting switchCellWithTitle:MGL(@"FEED_METRICS_HIDE_RESHARE_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"messages")
                                    defaultsKey:@"reels_hide_reshare_count"],
            [MGSetting switchCellWithTitle:MGL(@"REELS_METRICS_HIDE_SAVE_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"save")
                                    defaultsKey:@"reels_hide_save_count"]
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_CONFIRMATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_LIKE_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"reels_confirm_like"],
                               MGL(@"REELS_CONFIRMATION_CONFIRM_LIKE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_DOUBLE_TAP_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"reels_confirm_double_tap_like"],
                               MGL(@"REELS_CONFIRMATION_CONFIRM_DOUBLE_TAP_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_CONFIRMATION_CONFIRM_REEL_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"reels_confirm_refresh"],
                               MGL(@"REELS_CONFIRMATION_CONFIRM_REFRESH_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_REPOST_TITLE")
                                           icon:MGSettingsIcon(@"repost")
                                    defaultsKey:@"reels_confirm_repost"],
                               MGL(@"REELS_CONFIRMATION_CONFIRM_REPOST_HELP"))
        ],
                        nil)
    ]);
}

@end
