#import "MGStrings.h"
#import "../MGNewBadges.h"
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
#import "../../Features/Interface/MGNativeTabBar.h"

// Opens the Notifications page with its live preview; search still indexes its rows.
static MGSetting *MGNotificationsNavigationSetting(void) {
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"INTERFACE_NOTIFICATIONS_HEADER")
                                                     subtitle:nil
                                                         icon:MGSettingsIcon(@"notification")
                                               viewController:[MGNotificationSettingsProvider settingsViewController]];
    setting.searchSectionsProvider = ^NSArray * {
        return [MGNotificationSettingsProvider sections];
    };
    return setting;
}

// The Liquid Glass symbol only exists from iOS 27, so iOS 26 falls back to
// Instagram's opacity glyph.
static UIImage *MGLiquidGlassSettingsIcon(void) {
    return MGSettingsSystemIcon(@"capsule.on.rectangle.liquid.glass", MGSettingsCellIconPointSize, UIImageSymbolWeightSemibold)
               ?: MGSettingsIcon(@"liquid_glass");
}

// The Tab Bar page is the staged Tab Editor, which is not built from settings
// rows, so search gets stand-ins: each opens the editor itself.
static NSArray *MGTabBarSearchSections(UIViewController *editor) {
    MGSetting * (^entry)(NSString *, NSString *) = ^MGSetting *(NSString *title, NSString *iconName) {
        return [MGSetting navigationCellWithTitle:title
                                          subtitle:nil
                                              icon:iconName ? MGSettingsIcon(iconName) : nil
                                    viewController:editor];
    };
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        entry(MGL(@"INTERFACE_TABS_HEADER"), @"edit"),
        entry(MGL(@"INTERFACE_TAB_BAR_SHORTCUTS_HEADER"), @"settings"),
        entry(MGL(@"SETTINGS_TAB_EDITOR_LAUNCH_TAB_TEXT"), @"home"),
    ]];
    // Mirrors the page: where Instagram runs the system bar by itself, the
    // swipe and appearance rows are not on it.
    if (MGTabEditorInstagramOwnsSystemTabBar())
        return @[ MGTopicSection(MGL(@"INTERFACE_TAB_BAR_TITLE"), rows, nil) ];
    [rows addObject:entry(MGL(@"SETTINGS_TAB_EDITOR_SWIPE_BETWEEN_TABS_TEXT"), @"left_right")];
    [rows addObject:entry(MGL(@"INTERFACE_TAB_BAR_BEHAVIOR_TITLE"), nil)];
    if (SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0"))
        [rows addObject:entry(MGL(@"INTERFACE_NATIVE_TAB_BAR_TITLE"), nil)];
    else
        [rows addObject:entry(MGL(@"INTERFACE_TAB_BAR_PILL_SHAPED_TITLE"), nil)];
    return @[ MGTopicSection(MGL(@"INTERFACE_TAB_BAR_TITLE"), rows, nil) ];
}

static MGSetting *MGTabBarNavigationSetting(void) {
    MGTabEditorViewController *editor = [[MGTabEditorViewController alloc] init];
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"INTERFACE_TAB_BAR_TITLE")
                                                     subtitle:nil
                                                         icon:MGSettingsIcon(@"layout")
                                               viewController:editor];
    __weak MGTabEditorViewController *weakEditor = editor;
    setting.searchSectionsProvider = ^NSArray * {
        return weakEditor ? MGTabBarSearchSections(weakEditor) : @[];
    };
    setting.addedContentItems = @[ MGTabEditorNewItemHolds, MGTabEditorNewItemSystemTabBar ];
    return MGSettingWithHelp(setting, MGL(@"INTERFACE_TAB_BAR_HELP"));
}

static NSString *MGSystemTabBarBlackGlassFooter(void) {
    if (!MGSystemTabBarInUse() || !MGPrefIsAvailable(@"interface_oled_black_glass") ||
        ![MGUtils getBoolPref:@"interface_oled_dark_mode"])
        return nil;
    return MGL(@"INTERFACE_APPEARANCE_OLED_BLACK_GLASS_SYSTEM_TAB_BAR_FOOTER");
}

@implementation MGInterfaceSettingsProvider

+ (MGSetting *)rootSetting {
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        MGTopicSection(MGL(@"INTERFACE_NOTIFICATIONS_HEADER"), @[
            MGSettingWithHelp(MGNotificationsNavigationSetting(), MGL(@"INTERFACE_NOTIFICATIONS_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_TAB_BAR_HEADER"), @[
            MGTabBarNavigationSetting(),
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
            ({
                MGSetting *oled = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_APPEARANCE_OLED_DARK_MODE_TITLE")
                                                                                 icon:MGSettingsIcon(@"moon")
                                                                          defaultsKey:@"interface_oled_dark_mode"
                                                                      requiresRestart:YES],
                                                      MGL(@"INTERFACE_APPEARANCE_OLED_DARK_MODE_HELP"));
                oled.reloadsTableOnSwitchChange = YES;
                oled;
            }),
            ({
                MGSetting *blackGlass = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_APPEARANCE_OLED_BLACK_GLASS_TITLE")
                                                                                       icon:MGSettingsIcon(@"moon_filled")
                                                                                defaultsKey:@"interface_oled_black_glass"
                                                                            requiresRestart:YES],
                                                            MGL(@"INTERFACE_APPEARANCE_OLED_BLACK_GLASS_HELP"));
                blackGlass.hiddenProvider = ^BOOL {
                    return !MGPrefIsAvailable(@"interface_oled_black_glass") || ![MGUtils getBoolPref:@"interface_oled_dark_mode"];
                };
                blackGlass;
            }),
            ({
                // Full Liquid Glass: real glass material and progressive blur.
                // Hidden below iOS 26, where only the tab bar's pill shape is
                // offered (on the Tab Bar page).
                MGSetting *liquidGlass = [MGSetting menuCellWithTitle:MGL(@"INTERFACE_CAPTURE_LIQUID_GLASS_TITLE")
                                                                   icon:MGLiquidGlassSettingsIcon()
                                                                   menu:MGLiquidGlassModeMenu()];
                liquidGlass.defaultsKey = kMGPrefInterfaceLiquidGlassMode;
                liquidGlass.helpText = MGL(@"INTERFACE_LIQUID_GLASS_HELP");
                liquidGlass.hiddenProvider = ^BOOL {
                    return !SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0");
                };
                liquidGlass;
            }),
            ({
                MGSetting *scrollEdgeStyle = [MGSetting menuCellWithTitle:MGL(@"INTERFACE_SCROLL_EDGE_EFFECT_TITLE")
                                                                       icon:MGSettingsSystemIcon(@"square.topthird.inset.filled", MGSettingsCellIconPointSize, UIImageSymbolWeightRegular)
                                                                       menu:MGScrollEdgeStyleMenu()];
                scrollEdgeStyle.defaultsKey = kMGPrefInterfaceScrollEdgeStyle;
                scrollEdgeStyle.helpText = MGL(@"INTERFACE_SCROLL_EDGE_EFFECT_HELP");
                scrollEdgeStyle.hiddenProvider = ^BOOL {
                    return !SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0");
                };
                scrollEdgeStyle;
            }),
        ],
                        MGSystemTabBarBlackGlassFooter()),
        MGTopicSection(MGL(@"INTERFACE_EXPLORE_SEARCH_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_EXPLORE_POSTS_GRID_TITLE")
                                                           icon:MGSettingsIcon(@"grid_tall")
                                                    defaultsKey:@"interface_hide_explore_grid"];
                s.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), @"interface_hide_explore_grid");
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGHideExploreGridPreferenceDidChangeNotification object:nil];
                };
                s.helpText = MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_EXPLORE_GRID_HELP");
                s;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_SQUARE_GRID_TITLE")
                                                          icon:MGSettingsIcon(@"grid_square")
                                                   defaultsKey:@"interface_explore_square_grid"],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_SQUARE_GRID_HELP")),
        ],
                        nil),

        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_TRENDING_SEARCHES_TITLE")
                                                          icon:MGSettingsIcon(@"trending")
                                                   defaultsKey:@"interface_hide_trending_searches"
                                               requiresRestart:YES],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_TRENDING_SEARCHES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_RECENT_SEARCHES_TITLE")
                                                          icon:MGSettingsIcon(@"search")
                                                   defaultsKey:@"general_hide_recent_searches"
                                               requiresRestart:YES],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_HIDE_RECENT_SEARCHES_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_TITLE")
                                                          icon:MGSettingsIcon(@"pin")
                                                   defaultsKey:@"interface_search_pins"],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_PIN_PEOPLE_HELP")),
            MGSettingMarkedNew(MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INTERFACE_EXPLORE_SEARCH_RESTORE_ACCOUNT_SEARCH_TITLE")
                                                          icon:MGSettingsIcon(@"user_circle")
                                                   defaultsKey:@"interface_restore_account_search"],
                               MGL(@"INTERFACE_EXPLORE_SEARCH_RESTORE_ACCOUNT_SEARCH_HELP")), @"v1.7.0"),
        ],
                        nil),
        MGTopicSection(MGL(@"INTERFACE_CAPTURE_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INTERFACE_CAPTURE_HIDE_UI_CAPTURE_TITLE")
                                                           icon:MGSettingsSystemIcon(@"rays", MGSettingsCellIconPointSize, UIImageSymbolWeightSemibold)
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

    return MGTopicNavigationSetting(MGL(@"INTERFACE_TITLE"), @"interface", 24.0, sections);
}

@end
