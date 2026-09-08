#import "MGStrings.h"
#import "MGHookBisectSettingsProvider.h"

#if MG_DEV

#import <UIKit/UIKit.h>

#import "../../App/MGHookBisect.h"
#import "../../App/MGPerfMeter.h"
#import "../../Utils.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"

// The bulk buttons flip many switches at once, so the visible rows have to be
// re-read. Same shape as the settings-lock rows in MGToolsSettingsProvider.
static void MGHookBisectReloadVisibleSettings(void) {
    UIViewController *presenter = UIApplication.sharedApplication.keyWindow.rootViewController;
    while (presenter.presentedViewController)
        presenter = presenter.presentedViewController;

    MGSettingsViewController *settingsVC = nil;
    if ([presenter isKindOfClass:MGSettingsViewController.class]) {
        settingsVC = (MGSettingsViewController *)presenter;
    } else if ([presenter isKindOfClass:UINavigationController.class]) {
        UIViewController *top = ((UINavigationController *)presenter).topViewController;
        if ([top isKindOfClass:MGSettingsViewController.class])
            settingsVC = (MGSettingsViewController *)top;
    }
    [settingsVC.tableView reloadData];
}

static MGSetting *MGHookBisectInstallerRow(NSString *installerName) {
    BOOL essential = MGHookBisectInstallerIsEssential(installerName);
    // ON = installed. Reading "turn the hook off" matches what the user is
    // doing; the underlying pref stores the inverse (skipped).
    MGSetting *row = [MGSetting switchCellWithTitle:MGHookBisectDisplayName(installerName)
                                             subtitle:essential ? MGL(@"SETTINGS_HOOK_BISECT_ALWAYS_INSTALLED_TEXT") : @""
                                          defaultsKey:@""];
    row.requiresRestart = YES;
    row.switchValueProvider = ^BOOL {
        return !MGHookBisectInstallerIsSkipped(installerName);
    };
    row.switchChangeHandler = ^(BOOL isOn) {
        MGHookBisectSetInstaller(installerName, !isOn);
    };
    if (essential) {
        row.enabledProvider = ^BOOL {
            return NO;
        };
    }
    return row;
}

// The meter is what makes a bisect round decidable: "feels smoother" is not a
// result, "180ms blocked instead of 4.2s" is.
static NSArray<MGSetting *> *MGPerfMeterRows(void) {
    MGSetting *meter = [MGSetting switchCellWithTitle:MGL(@"HOOKBISECT_GENERAL_PERFORMANCE_METER_TITLE") defaultsKey:@""];
    meter.switchValueProvider = ^BOOL {
        return MGPerfMeterIsEnabled();
    };
    meter.switchChangeHandler = ^(BOOL isOn) {
        MGPreferenceSetObject(@(isOn), kMGPerfMeterEnabledKey);
        MGPerfMeterSetEnabled(isOn);
        if (isOn && [MGUtils getBoolPref:kMGPerfMeterHUDKey])
            MGPerfMeterSetHUDVisible(YES);
        MGHookBisectReloadVisibleSettings();
    };

    MGSetting *hud = [MGSetting switchCellWithTitle:MGL(@"HOOKBISECT_GENERAL_SCREEN_HUD_TITLE") defaultsKey:@""];
    hud.switchValueProvider = ^BOOL {
        return [MGUtils getBoolPref:kMGPerfMeterHUDKey];
    };
    hud.switchChangeHandler = ^(BOOL isOn) {
        MGPreferenceSetObject(@(isOn), kMGPerfMeterHUDKey);
        MGPerfMeterSetHUDVisible(isOn && MGPerfMeterIsEnabled());
    };
    hud.enabledProvider = ^BOOL {
        return MGPerfMeterIsEnabled();
    };

    MGSetting *summary = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_BLOCKED_TIME_TITLE")
                                                 subtitle:@""
                                                     icon:nil
                                                   action:^{
                                                       MGHookBisectReloadVisibleSettings();
                                                   }];
    summary.accessoryTextProvider = ^NSString * {
        return MGPerfMeterSummary();
    };

    // The whole point of the scope timers: the answer is readable here, without
    // attaching a console.
    MGSetting *worst = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_MOST_EXPENSIVE_HOOK_TITLE")
                                               subtitle:@""
                                                   icon:nil
                                                 action:^{
                                                     MGPerfMeterLogSnapshot(@"worst hook");
                                                     MGHookBisectReloadVisibleSettings();
                                                 }];
    worst.accessoryTextProvider = ^NSString * {
        return MGPerfMeterWorstScopeSummary();
    };

    MGSetting *reset = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_START_NEW_MEASUREMENT_TITLE")
                                               subtitle:@""
                                                   icon:nil
                                                 action:^{
                                                     MGPerfMeterLogSnapshot(@"before reset");
                                                     MGPerfMeterReset();
                                                     MGHookBisectReloadVisibleSettings();
                                                 }];
    reset.enabledProvider = ^BOOL {
        return MGPerfMeterIsEnabled();
    };

    MGSetting *log = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_LOG_SNAPSHOT_TITLE")
                                             subtitle:@""
                                                 icon:nil
                                               action:^{
                                                   MGPerfMeterLogSnapshot(@"manual");
                                               }];
    log.enabledProvider = ^BOOL {
        return MGPerfMeterIsEnabled();
    };

    return @[ meter, hud, summary, worst, reset, log ];
}

@implementation MGHookBisectSettingsProvider

+ (MGSetting *)rootSetting {
    NSArray<NSDictionary *> *groups = MGHookBisectRegisteredGroups();

    // Button rather than static: the live count comes from accessoryTextProvider,
    // which the table only honours for button and navigation cells. Tapping just
    // re-reads the counters.
    MGSetting *status = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_SKIPPED_INSTALLERS_TITLE")
                                                subtitle:@""
                                                    icon:nil
                                                  action:^{
                                                      MGHookBisectReloadVisibleSettings();
                                                  }];
    status.accessoryTextProvider = ^NSString * {
        return [NSString stringWithFormat:MGL(@"COMMON_PROGRESS_FORMAT"),
                                          (unsigned long)MGHookBisectSkippedCount(),
                                          (unsigned long)MGHookBisectRegisteredInstallerCount()];
    };

    MGSetting *skipHalf = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_SKIP_HALF_REMAINING_TITLE")
                                                  subtitle:@""
                                                      icon:nil
                                                    action:^{
                                                        NSUInteger skipped = MGHookBisectSkipHalfOfRemaining();
                                                        MGHookBisectReloadVisibleSettings();
                                                        if (skipped > 0)
                                                            [MGUtils showRestartConfirmation];
                                                    }];

    MGSetting *skipAll = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_SKIP_ALL_TITLE")
                                                 subtitle:@""
                                                     icon:nil
                                                   action:^{
                                                       MGHookBisectSetAll(YES);
                                                       MGHookBisectReloadVisibleSettings();
                                                       [MGUtils showRestartConfirmation];
                                                   }];

    MGSetting *restoreAll = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_RESTORE_ALL_TITLE")
                                                    subtitle:@""
                                                        icon:nil
                                                      action:^{
                                                          MGHookBisectSetAll(NO);
                                                          MGHookBisectReloadVisibleSettings();
                                                          [MGUtils showRestartConfirmation];
                                                      }];

    // Individual switches use switchChangeHandler, which returns before the
    // table's own requiresRestart prompt, and prompting per row would fight the
    // workflow (a bisect round flips many rows at once). One explicit relaunch.
    MGSetting *relaunch = [MGSetting buttonCellWithTitle:MGL(@"HOOKBISECT_GENERAL_RELAUNCH_INSTAGRAM_TITLE")
                                                  subtitle:@""
                                                      icon:nil
                                                    action:^{
                                                        [MGUtils showRestartConfirmation];
                                                    }];

    NSMutableArray *sections = [NSMutableArray array];
    [sections addObject:MGTopicSection(MGL(@"HOOKBISECT_MEASUREMENT_HEADER"),
                                        MGPerfMeterRows(),
                                        MGL(@"SETTINGS_HOOK_BISECT_MEASURES_LONG_MAIN_THREAD_BLOCKED_WHAT_LAGGY_ACTUALLY_COUNTS_TEXT"))];
    [sections addObject:MGTopicSection(MGL(@"HOOKBISECT_BISECT_HEADER"),
                                        @[ status, skipHalf, skipAll, restoreAll, relaunch ],
                                        MGL(@"SETTINGS_HOOK_BISECT_TURN_INSTALLER_OFF_KEEP_HOOKS_BEING_INSTALLED_NEXT_LAUNCH_TEXT"))];

    for (NSDictionary *group in groups) {
        NSArray<NSString *> *installers = group[@"installers"];
        NSMutableArray *rows = [NSMutableArray array];
        for (NSString *installerName in installers) {
            [rows addObject:MGHookBisectInstallerRow(installerName)];
        }
        if (rows.count > 0)
            [sections addObject:MGTopicSection(group[@"surface"], rows, nil)];
    }

    if (groups.count == 0) {
        [sections addObject:MGTopicSection(@"",
                                            @[ [MGSetting staticCellWithTitle:MGL(@"HOOKBISECT_BISECT_NO_INSTALLERS_RECORDED_YET_TITLE")
                                                                      subtitle:MGL(@"HOOKBISECT_BISECT_REOPEN_PAGE_MOMENT_AFTER_LAUNCH_SUBTITLE")
                                                                          icon:nil] ],
                                            nil)];
    }

    return [MGSetting navigationCellWithTitle:MGL(@"HOOKBISECT_BISECT_HOOK_BISECT_TITLE")
                                      subtitle:@""
                                          icon:MGSettingsIcon(@"beaker")
                                   navSections:sections];
}

@end

#endif // MG_DEV
