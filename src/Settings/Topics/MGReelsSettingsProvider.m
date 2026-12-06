#import "MGReelsSettingsProvider.h"
#import "../MGNewBadges.h"
#import "MGStrings.h"

#import "../../Features/Reels/HideReelsHeader.h"
#import "../../Features/Reels/ReelsAutoScrollDefault.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Utils.h"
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
            MGSettingMarkedNew(MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_HOLD_TO_PAUSE_TITLE")
                                           icon:MGSettingsIcon(@"pause")
                                    defaultsKey:@"reels_hold_to_pause"],
                               MGL(@"REELS_BEHAVIOR_HOLD_TO_PAUSE_HELP")), @"v1.7.0"),
            ({
                MGSetting *playbackControls = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_PLAYBACK_CONTROLS_TITLE")
                                                                                             icon:MGSettingsPlaybackIcon()
                                                                                      defaultsKey:@"reels_playback_controls"],
                                                                 MGL(@"REELS_BEHAVIOR_PLAYBACK_CONTROLS_HELP"));
                // Gates the Keep Speed For row below.
                playbackControls.reloadsTableOnSwitchChange = YES;
                playbackControls;
            }),
            ({
                MGSetting *speedScope = [MGSetting menuCellWithTitle:MGL(@"PLAYBACK_PANEL_KEEP_SPEED_TITLE")
                                                                  icon:MGSettingsIcon(@"clock")
                                                                  menu:MGPlaybackSpeedScopeMenu(@"reels_playback_speed_scope")];
                speedScope.defaultsKey = @"reels_playback_speed_scope";
                speedScope.helpText = MGL(@"PLAYBACK_PANEL_KEEP_SPEED_HELP");
                speedScope.enabledProvider = ^BOOL {
                    return [MGUtils getBoolPref:@"reels_playback_controls"];
                };
                speedScope;
            }),
            ({
                MGSetting *autoScroll = MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"REELS_BEHAVIOR_AUTO_SCROLL_DEFAULT_TITLE")
                                                                                     icon:MGSettingsIcon(@"autoscroll")
                                                                                     menu:MGReelsAutoScrollDefaultMenu()],
                                                           MGL(@"REELS_BEHAVIOR_AUTO_SCROLL_DEFAULT_HELP"));
                // Disable Scrolling Reels forces it off.
                autoScroll.enabledProvider = ^BOOL {
                    return ![MGUtils getBoolPref:@"reels_disable_scrolling"];
                };
                autoScroll;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_START_MUTED_TITLE")
                                           icon:MGSettingsIcon(@"volume_off")
                                    defaultsKey:@"reels_disable_auto_unmute"
                                requiresRestart:YES],
                               MGL(@"REELS_BEHAVIOR_START_MUTED_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_BEHAVIOR_DISABLE_REELS_TAB_REFRESH_TITLE")
                                           icon:MGSettingsIcon(@"arrow_cw")
                                    defaultsKey:@"reels_disable_tab_refresh"],
                               MGL(@"REELS_BEHAVIOR_DISABLE_TAB_REFRESH_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"REELS_LIMITS_HEADER"), @[
            ({
                MGSetting *stopLooping = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LIMITS_STOP_LOOPING_TITLE")
                                                                                        icon:MGSettingsIcon(@"loop")
                                                                                 defaultsKey:@"reels_stop_looping"],
                                                            MGL(@"REELS_LIMITS_STOP_LOOPING_HELP"));
                // Auto Scroll in force overrides it.
                stopLooping.enabledProvider = ^BOOL {
                    return ![MGReelsAutoScrollEffectiveMode() isEqualToString:@"on"];
                };
                stopLooping;
            }),
            ({
                MGSetting *disableScrolling = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LIMITS_DISABLE_SCROLLING_REELS_TITLE")
                                                                                             icon:MGSettingsIcon(@"autoscroll_off")
                                                                                      defaultsKey:@"reels_disable_scrolling"
                                                                                  requiresRestart:YES],
                                                                 MGL(@"REELS_LIMITS_DISABLE_SCROLLING_HELP"));
                // Gates the Auto Scroll and Stop Looping rows.
                disableScrolling.reloadsTableOnSwitchChange = YES;
                disableScrolling;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LIMITS_PREVENT_DOOM_SCROLLING_TITLE")
                                           icon:MGSettingsIcon(@"arrow_down")
                                    defaultsKey:@"reels_prevent_doom_scroll"],
                               MGL(@"REELS_LIMITS_PREVENT_DOOM_SCROLLING_HELP")),
            MGSettingWithHelp([MGSetting stepperCellWithTitle:MGL(@"REELS_LIMITS_DOOM_SCROLLING_LIMIT_TITLE")
                                        subtitle:MGL(@"REELS_LIMITS_ONLY_LOADS_SUBTITLE")
                                            icon:MGSettingsIcon(@"circle_off")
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
                               MGL(@"REELS_LAYOUT_HIDE_REPOST_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LAYOUT_HIDE_VISUAL_SEARCH_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"visual_search")
                                    defaultsKey:@"reels_hide_visual_search_btn"],
                               MGL(@"REELS_LAYOUT_HIDE_VISUAL_SEARCH_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"REELS_LAYOUT_SHOW_REPOST_DATE_TITLE")
                                           icon:MGSettingsIcon(@"calendar")
                                    defaultsKey:@"reels_show_repost_date"],
                               MGL(@"REELS_LAYOUT_SHOW_REPOST_DATE_HELP"))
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
