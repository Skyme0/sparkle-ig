#import "MGStrings.h"
#import "MGInterfaceSettingsProvider.h"
#import "../../Shared/Fonts/MGFontManager.h"
#import "../../Shared/UI/MGChrome.h"
#import "../MGFontPickerViewController.h"
#import "../../Utils.h"
#import "../MGPreferenceAvailability.h"
#import "../MGPreferences.h"
#import "../MGTopicSettingsSupport.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "../MGTabEditorViewController.h"
#import "MGNotificationSettingsProvider.h"

@implementation MGInterfaceSettingsProvider

+ (MGSetting *)rootSetting {
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        MGTopicSection(MGL(@"INTERFACE_NOTIFICATIONS_HEADER"), @[
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"INTERFACE_NOTIFICATIONS_HEADER")
                                           subtitle:nil
                                               icon:MGSettingsIcon(@"notification")
                                        navSections:[MGNotificationSettingsProvider sections]],
                               MGL(@"INTERFACE_NOTIFICATIONS_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_TABS_HEADER"), @[
            MGSettingWithHelp([MGSetting navigationCellWithTitle:MGL(@"INTERFACE_TABS_TAB_EDITOR_TITLE")
                                           subtitle:nil
                                               icon:MGSettingsIcon(@"edit")
                                     viewController:[[MGTabEditorViewController alloc] init]],
                               MGL(@"INTERFACE_TABS_TAB_EDITOR_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_APPEARANCE_HEADER"), @[
            ({
                MGSetting *appFont = [MGSetting navigationCellWithTitle:MGL(@"FONT_APP_FONT_TITLE")
                                                                 subtitle:nil
                                                                     icon:MGSettingsIcon(@"text")
                                                           viewController:[[MGFontPickerViewController alloc] init]];
                appFont.accessoryTextProvider = ^NSString * {
                    return [MGFontManager selectedFamilyName] ?: MGL(@"FONT_DEFAULT_ROW_TITLE");
                };
                appFont.helpText = MGL(@"INTERFACE_APPEARANCE_APP_FONT_HELP");
                appFont;
            }),
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_EXPLORE_SEARCH_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_EXPLORE_POSTS_GRID_TITLE")
                                                           icon:MGSettingsIcon(@"explore_grid")
                                                    defaultsKey:@"interface_hide_explore_grid"];
                s.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), @"interface_hide_explore_grid");
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGHideExploreGridPreferenceDidChangeNotification object:nil];
                };
                s.helpText = MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_EXPLORE_GRID_HELP");
                s;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_TRENDING_SEARCHES_TITLE")
                                           icon:MGSettingsIcon(@"trending")
                                    defaultsKey:@"interface_hide_trending_searches"
                                requiresRestart:YES],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_TRENDING_SEARCHES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_OPEN_CLIPBOARD_LINK_TITLE")
                                           icon:MGSettingsIcon(@"link")
                                    defaultsKey:@"interface_open_clipboard_link"],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_OPEN_CLIPBOARD_LINK_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_CAPTURE_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_HIDE_UI_CAPTURE_TITLE")
                                                           icon:nil
                                                    defaultsKey:@"interface_hide_ui_on_capture"];
                s.switchChangeHandler = ^(BOOL isOn) {
                    [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:@"interface_hide_ui_on_capture"];
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGHideUIOnCapturePreferenceDidChangeNotification object:nil];
                };
                s.helpText = MGL(@"INTERFACE_CAPTURE_HIDE_UI_CAPTURE_HELP");
                s;
            })
        ],
                        nil)
    ]];

    {
        // Tab Bar Behavior is shared by both presentations: it configures the
        // scroll behavior of the (pill/glass) tab bar and is enabled whenever
        // the Liquid Glass pref is on.
        MGSetting *(^tabBarBehaviorCell)(void) = ^MGSetting * {
            MGSetting *tabBarBehavior = [MGSetting menuCellWithTitle:MGL(@"INTERFACE_CAPTURE_TAB_BAR_BEHAVIOR_TITLE")
                                                                  icon:nil
                                                                  menu:MGLiquidGlassTabBarStateMenu()];
            tabBarBehavior.defaultsKey = kMGPrefInterfaceLiquidGlassTabBarMode;
            tabBarBehavior.enabledProvider = ^BOOL {
                return [MGUtils getBoolPref:kMGPrefInterfaceLiquidGlass];
            };
            tabBarBehavior.helpText = MGL(@"INTERFACE_TAB_BAR_BEHAVIOR_HELP");
            return tabBarBehavior;
        };

        if (SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0")) {
            // Full Liquid Glass: real glass material, progressive blur, tab bar.
            MGSetting *liquidGlass = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_LIQUID_GLASS_TITLE")
                                                          defaultsKey:kMGPrefInterfaceLiquidGlass
                                                      requiresRestart:YES];
            liquidGlass.switchValueProvider = ^BOOL {
                return [MGUtils getBoolPref:kMGPrefInterfaceLiquidGlass];
            };
            liquidGlass.helpText = MGL(@"INTERFACE_LIQUID_GLASS_HELP");
            liquidGlass.switchChangeHandler = ^(BOOL isOn) {
                [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:kMGPrefInterfaceLiquidGlass];
                [MGUtils showRestartConfirmation];
            };
            MGSetting *progressiveBlur = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_PROGRESSIVE_BLUR_TITLE")
                                                             defaultsKey:kMGPrefInterfaceProgressiveBlur
                                                          requiresRestart:YES];
            progressiveBlur.helpText = MGL(@"INTERFACE_PROGRESSIVE_BLUR_HELP");

            [sections addObject:MGTopicSection(MGL(@"INTERFACE_LIQUID_GLASS_BLUR_HEADER"), @[
                          liquidGlass,
                          progressiveBlur,
                          tabBarBehaviorCell(),
                      ],
                                                nil)];
        } else {
            // Pre-iOS 26 can't render the glass material, but the same tab bar
            // experiment gates still reshape the bar into the floating pill.
            // Expose that as a focused toggle sharing the Liquid Glass pref.
            MGSetting *pillTabBar = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_LIQUID_GLASS_BLUR_PILL_SHAPED_TAB_BAR_TITLE")
                                                        defaultsKey:kMGPrefInterfaceLiquidGlass
                                                    requiresRestart:YES];
            pillTabBar.switchValueProvider = ^BOOL {
                return [MGUtils getBoolPref:kMGPrefInterfaceLiquidGlass];
            };
            pillTabBar.helpText = MGL(@"INTERFACE_PILL_TAB_BAR_HELP");
            pillTabBar.switchChangeHandler = ^(BOOL isOn) {
                [[NSUserDefaults standardUserDefaults] setBool:isOn forKey:kMGPrefInterfaceLiquidGlass];
                [MGUtils showRestartConfirmation];
            };

            [sections addObject:MGTopicSection(MGL(@"INTERFACE_TAB_BAR_HEADER"), @[
                          pillTabBar,
                          tabBarBehaviorCell(),
                      ],
                                                nil)];
        }
    }

    return MGTopicNavigationSetting(MGL(@"INTERFACE_TITLE"), @"interface", 24.0, sections);
}

@end
