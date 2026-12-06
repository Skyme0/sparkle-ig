#import "MGStrings.h"
#import "../MGNewBadges.h"
#import "MGToolsSettingsProvider.h"
#include <UIKit/UIKit.h>

#import "../../App/MGFlexLoader.h"
#import "../../App/MGStabilityGuard.h"
#import "../../AssetUtils.h"
#import "../../Shared/Diagnostics/MGDiagnostics.h"
#import "../../Shared/Gallery/MGGalleryLockViewController.h"
#import "../../Shared/Settings/MGSettingsLockManager.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Utils.h"
#import "../MGOnboardingViewController.h"
#import "../MGWhatsNewViewController.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"
#import "../../Features/Tools/MGNetworkInterceptorViewController.h"
#import "../../Features/Tools/MGNotificationSupportViewController.h"
#if MG_DEV
#import "MGHookBisectSettingsProvider.h"
#import "../../Features/Interface/MGLiquidGlassGatesViewController.h"
#endif
#import "MGInterfaceSettingsProvider.h"

static NSDictionary *MGSettingsLockSection(void) {
    MGSetting *lockSwitch = [MGSetting switchCellWithTitle:MGL(@"TOOLS_GENERAL_SETTINGS_PASSCODE_LOCK_TITLE")
                                                        icon:MGSettingsIcon(@"lock")
                                                 defaultsKey:@""];
    lockSwitch.switchValueProvider = ^BOOL {
        return [MGSettingsLockManager sharedManager].isLockEnabled;
    };
    lockSwitch.switchChangeHandler = ^(BOOL enabled) {
        MGSettingsLockManager *currentManager = [MGSettingsLockManager sharedManager];
        UIViewController *presenter = MGSettingsTopPresenter();
        if (enabled && !currentManager.isLockEnabled) {
            [MGGalleryLockViewController presentMode:MGGalleryLockModeSetPasscode
                                           forManager:currentManager
                                   fromViewController:presenter
                                           completion:^(__unused BOOL success) {
                                               MGSettingsReloadPresenter(presenter);
                                           }];
            return;
        }
        if (!enabled && currentManager.isLockEnabled) {
            [MGIGAlertPresenter presentAlertFromViewController:presenter
                                                          title:MGL(@"SETTINGS_TOOLS_DISABLE_SETTINGS_PASSCODE_TEXT")
                                                        message:MGL(@"SETTINGS_TOOLS_MARTYGRAM_SETTINGS_NO_LONGER_REQUIRE_AUTHENTICATION_OPEN_TEXT")
                                                        actions:@[
                                                            [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                        style:MGIGAlertActionStyleCancel
                                                                                      handler:^{
                                                                                          MGSettingsReloadPresenter(presenter);
                                                                                      }],
                                                            [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DISABLE")
                                                                                        style:MGIGAlertActionStyleDestructive
                                                                                      handler:^{
                                                                                          [currentManager removePasscode];
                                                                                          MGSettingsReloadPresenter(presenter);
                                                                                      }],
                                                        ]];
        }
    };

    lockSwitch.helpText = MGL(@"TOOLS_SETTINGS_LOCK_PASSCODE_HELP");

    MGSetting *changePasscode = [MGSetting buttonCellWithTitle:MGL(@"TOOLS_GENERAL_CHANGE_SETTINGS_PASSCODE_TITLE")
                                                        subtitle:nil
                                                            icon:MGSettingsIcon(@"key")
                                                          action:^{
                                                              [MGGalleryLockViewController presentMode:MGGalleryLockModeChangePasscode
                                                                                             forManager:[MGSettingsLockManager sharedManager]
                                                                                     fromViewController:MGSettingsTopPresenter()
                                                                                             completion:^(__unused BOOL success){
                                                                                             }];
                                                          }];
    changePasscode.enabledProvider = ^BOOL {
        return [MGSettingsLockManager sharedManager].isLockEnabled;
    };

    return MGTopicSection(MGL(@"TOOLS_SETTINGS_LOCK_HEADER"), @[ lockSwitch, changePasscode ], nil);
}

static NSDictionary *MGDiagnosticsSection(void) {
    MGSetting *debugButton = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_TITLE")
                                                                             icon:MGSettingsIcon(@"beaker")
                                                                      defaultsKey:kMGPrefToolsDebugButton],
                                                 MGL(@"TOOLS_DEBUG_BUTTON_HELP"));
    debugButton.switchChangeHandler = ^(BOOL isOn) {
        MGPreferenceSetObject(@(isOn), kMGPrefToolsDebugButton);
        MGDebugButtonRefresh();
    };
    MGSetting *networkInterceptor = [MGSetting navigationCellWithTitle:MGL(@"TOOLS_DIAGNOSTICS_NETWORK_INTERCEPTOR_TITLE")
                                                                subtitle:@""
                                                                    icon:MGSettingsIcon(@"web")
                                                          viewController:[MGNetworkInterceptorViewController new]];
    MGSettingMarkedNewWithID(networkInterceptor, @"v1.7.0", @"tools_network_interceptor_page");
    MGSetting *notificationSupport = [MGSetting navigationCellWithTitle:MGL(@"TOOLS_NOTIFICATION_SUPPORT_TITLE")
                                                                   subtitle:@""
                                                                       icon:MGSettingsIcon(@"notification")
                                                             viewController:[MGNotificationSupportViewController new]];
    MGSettingMarkedNewWithID(notificationSupport, @"v1.7.0", @"tools_notification_support_page");
    NSMutableArray<MGSetting *> *rows = [NSMutableArray arrayWithObjects:debugButton,
                                                                          MGSettingWithHelp(networkInterceptor, MGL(@"TOOLS_DIAGNOSTICS_NETWORK_INTERCEPTOR_HELP")),
                                                                          MGSettingWithHelp(notificationSupport, MGL(@"TOOLS_NOTIFICATION_SUPPORT_HELP")),
                                                                          nil];
#if MG_DEV
    [rows addObject:MGSettingWithHelp([MGHookBisectSettingsProvider rootSetting], MGL(@"TOOLS_DIAGNOSTICS_HOOK_BISECT_HELP"))];
    MGSetting *liquidGlassGates = [MGSetting buttonCellWithTitle:MGL(@"DEV_LG_GATES_TITLE")
                                                          subtitle:@""
                                                              icon:MGSettingsIcon(@"interface")
                                                            action:^{
                                                                [MGLiquidGlassGatesViewController present];
                                                            }];
    [rows addObject:MGSettingWithHelp(liquidGlassGates, MGL(@"DEV_LG_GATES_HELP"))];
#endif
    return MGTopicSection(MGL(@"TOOLS_DIAGNOSTICS_HEADER"), rows, nil);
}

@implementation MGToolsSettingsProvider

+ (MGSetting *)rootSetting {
    BOOL flexInstalled = MGFlexIsBundled();
    NSString *flexFooter = flexInstalled ? nil : MGL(@"FLEX_SETTINGS_NOT_INSTALLED_FOOTER");
    MGSetting *flexGesture = [MGSetting switchCellWithTitle:MGL(@"TOOLS_SETTINGS_LOCK_THREE_FINGER_HOLD_TITLE") defaultsKey:@"tools_flex_instagram"];
    MGSetting *flexLaunch = [MGSetting switchCellWithTitle:MGL(@"TOOLS_SETTINGS_LOCK_OPEN_APP_LAUNCH_TITLE") defaultsKey:@"tools_flex_app_launch"];
    MGSetting *flexFocus = [MGSetting switchCellWithTitle:MGL(@"TOOLS_SETTINGS_LOCK_OPEN_APP_FOCUS_TITLE") defaultsKey:@"tools_flex_app_start"];
    MGSetting *flexOpen = [MGSetting buttonCellWithTitle:MGL(@"TOOLS_SETTINGS_LOCK_OPEN_FLEX_NOW_TITLE")
                                                  subtitle:@""
                                                      icon:nil
                                                    action:^(void) {
                                                        MGFlexShowExplorer(@"settings");
                                                    }];
    if (flexInstalled) {
        flexOpen.helpText = MGL(@"TOOLS_FLEX_OPEN_NOW_HELP");
        flexGesture.helpText = MGL(@"TOOLS_FLEX_THREE_FINGER_HOLD_HELP");
        flexLaunch.helpText = MGL(@"TOOLS_FLEX_OPEN_APP_LAUNCH_HELP");
        flexFocus.helpText = MGL(@"TOOLS_FLEX_OPEN_APP_FOCUS_HELP");
    }
    if (!flexInstalled) {
        flexGesture.userInfo = @{@"enabled" : @NO};
        flexLaunch.userInfo = @{@"enabled" : @NO};
        flexFocus.userInfo = @{@"enabled" : @NO};
        flexOpen.userInfo = @{@"enabled" : @NO};
    }
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        MGTopicSection(MGL(@"TOOLS_FLEX_HEADER"), @[ flexOpen, flexGesture, flexLaunch, flexFocus ], flexFooter),
        MGTopicSection(MGL(@"TOOLS_TWEAK_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_TWEAK_SHORTCUT_HAPTICS_TITLE")
                                    defaultsKey:@"tools_shortcut_haptics"],
                               MGL(@"TOOLS_TWEAK_SHORTCUT_HAPTICS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_TWEAK_SHOW_SETTINGS_APP_LAUNCH_TITLE")
                                    defaultsKey:@"tools_open_settings_on_launch"],
                               MGL(@"TOOLS_TWEAK_SHOW_SETTINGS_APP_LAUNCH_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_TWEAK_DISABLE_ALL_SETTINGS_TITLE")
                                    defaultsKey:@"tools_disable_all"
                                requiresRestart:YES],
                               MGL(@"TOOLS_TWEAK_DISABLE_ALL_SETTINGS_HELP")),
            MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"TOOLS_TWEAK_SHOW_ONBOARDING_TITLE")
                                       subtitle:@""
                                           icon:nil
                                         action:^(void) {
                                             [MGOnboardingViewController presentFromViewController:nil onFinish:nil];
                                         }],
                               MGL(@"TOOLS_TWEAK_SHOW_ONBOARDING_HELP")),
            MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"TOOLS_TWEAK_SHOW_WHAT_S_NEW_TITLE")
                                       subtitle:@""
                                           icon:nil
                                         action:^(void) {
                                             [MGWhatsNewViewController presentFromViewController:nil onFinish:nil];
                                         }],
                               MGL(@"TOOLS_TWEAK_SHOW_WHATS_NEW_HELP")),
            MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"TOOLS_TWEAK_NEW_BADGES_TITLE")
                                                    subtitle:@""
                                                        menu:MGSettingsNewBadgesMenu()],
                               MGL(@"TOOLS_TWEAK_NEW_BADGES_HELP")),
        ],
                        nil),

        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting buttonCellWithTitle:MGL(@"TOOLS_TWEAK_RESET_SAFE_STARTUP_MODE_TITLE")
                                       subtitle:@""
                                           icon:nil
                                         action:^(void) {
                                             MGStabilityGuardReset();
                                             [MGUtils showRestartConfirmation];
                                         }],
                               MGL(@"TOOLS_TWEAK_RESET_SAFE_STARTUP_MODE_HELP")),
#if MG_DEV
            // Dev builds only: wipe the intro-sheet state so the onboarding /
            // What's New gating fires from scratch on the next launch.
            [MGSetting buttonCellWithTitle:MGL(@"TOOLS_TWEAK_DEV_RESET_INTRO_STATE_TITLE")
                                   subtitle:@""
                                       icon:nil
                                     action:^(void) {
                                         NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                                         [defaults removeObjectForKey:@"app_first_run"];
                                         [defaults removeObjectForKey:@"app_last_whatsnew_version"];
                                         [MGUtils showRestartConfirmation];
                                     }],
#endif
        ], nil),
        MGDiagnosticsSection(),
        MGSettingsLockSection(),
    ]];

    // The TestFlight/Beta popup suppression is always active on release builds.
    // On dev builds, we keep a toggle to allow disabling it for testing.
    NSMutableArray *instagramCells = [NSMutableArray array];
#if MG_DEV
    [instagramCells addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_DIAGNOSTICS_DEV_HIDE_TESTFLIGHT_POPUP_TITLE")
                                                      defaultsKey:@"tools_hide_testflight_popup"
                                                  requiresRestart:YES],
                                                 MGL(@"TOOLS_INSTAGRAM_HIDE_TESTFLIGHT_POPUP_HELP"))];
#endif
    [instagramCells addObject:MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"TOOLS_DIAGNOSTICS_FIX_DUPLICATE_NOTIFICATIONS_TITLE")
                                                      defaultsKey:@"tools_fix_duplicate_notifications"],
                                                 MGL(@"TOOLS_INSTAGRAM_FIX_DUPLICATE_NOTIFICATIONS_HELP"))];

    [sections addObject:MGTopicSection(MGL(@"ABOUT_INFORMATION_INSTAGRAM_TITLE"), instagramCells, nil)];

    return MGTopicNavigationSetting(MGL(@"TOOLS_TITLE"), @"toolbox", 24.0, sections);
}

@end
