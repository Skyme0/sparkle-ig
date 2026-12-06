#import "MGStrings.h"
// MGStabilityGuard — a launch failsafe.
//
// Each launch records a start timestamp. If a launch never reaches the "stable"
// mark (set ~5s after the app is active and all staged hooks installed) and the
// next launch starts within kMGStabilityRecentLaunchWindow, it's counted as an
// incomplete launch. After kMGStabilityFailureThreshold consecutive incomplete
// launches the tweak enters *safe startup mode*: feature hooks are suppressed
// (only Settings access remains) and Liquid Glass is disabled, so a hook that
// crashes Instagram on launch can't lock the user out permanently. The user can
// clear this from Tools > "Reset Safe Startup Mode" (MGStabilityGuardReset).
//
// A launch the user leaves before it is marked stable (app switcher, home
// gesture, swiping it away) is not counted: a launch crash never gets far enough
// to resign active, so only launches that end without the user leaving count.
#import "MGStabilityGuard.h"

#import <UIKit/UIKit.h>

#import "../Shared/Links/MGIssueReport.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Utils.h"

static NSString *const kMGStabilityLaunchStartedAtKey = @"app_launch_started_at";
static NSString *const kMGStabilityLaunchCompletedAtKey = @"app_launch_completed_at";
static NSString *const kMGStabilityFailedLaunchCountKey = @"app_failed_launch_count";
static NSString *const kMGStabilityLaunchLeftByUserKey = @"app_launch_left_by_user";
static NSString *const kMGSafeStartupModeKey = @"app_safe_startup";
static NSString *const kMGSafeStartupReasonKey = @"app_safe_startup_reason";

static NSTimeInterval const kMGStabilityRecentLaunchWindow = 300.0;
static NSInteger const kMGStabilityFailureThreshold = 2;

static NSTimeInterval MGNow(void) {
    return [NSDate date].timeIntervalSince1970;
}

void MGStabilityGuardBeginLaunch(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSTimeInterval now = MGNow();
    NSTimeInterval previousStart = [defaults doubleForKey:kMGStabilityLaunchStartedAtKey];
    NSInteger failedLaunches = [defaults integerForKey:kMGStabilityFailedLaunchCountKey];
    BOOL previousLaunchLeftByUser = [defaults boolForKey:kMGStabilityLaunchLeftByUserKey];
    [defaults removeObjectForKey:kMGStabilityLaunchLeftByUserKey];

    if (previousStart > 0.0 && previousLaunchLeftByUser) {
        MGLog(@"Stability", @"Previous launch was left by the user before it finished; not counted");
    } else if (previousStart > 0.0) {
        BOOL recentIncompleteLaunch = (now - previousStart) <= kMGStabilityRecentLaunchWindow;
        failedLaunches = recentIncompleteLaunch ? failedLaunches + 1 : 0;
        [defaults setInteger:failedLaunches forKey:kMGStabilityFailedLaunchCountKey];

        if (recentIncompleteLaunch && failedLaunches >= kMGStabilityFailureThreshold) {
            [defaults setBool:YES forKey:kMGSafeStartupModeKey];
            [defaults setObject:@"Repeated incomplete launches" forKey:kMGSafeStartupReasonKey];
            MGWarnLog(@"Stability", @"Entering safe startup mode after %ld incomplete launches", (long)failedLaunches);
        } else if (recentIncompleteLaunch) {
            MGWarnLog(@"Stability", @"Detected incomplete previous launch; count=%ld", (long)failedLaunches);
        }
    }

    [defaults setDouble:now forKey:kMGStabilityLaunchStartedAtKey];

    if ([defaults boolForKey:kMGSafeStartupModeKey]) {
        NSString *reason = [defaults stringForKey:kMGSafeStartupReasonKey] ?: @"unknown";
        MGWarnLog(@"Stability", @"Safe startup mode active: %@", reason);
    } else {
        MGLog(@"Stability", @"Launch guard armed");
    }
    [defaults synchronize];

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          NSUserDefaults *launchDefaults = [NSUserDefaults standardUserDefaults];
                                                          if ([launchDefaults doubleForKey:kMGStabilityLaunchStartedAtKey] <= 0.0 ||
                                                              [launchDefaults boolForKey:kMGStabilityLaunchLeftByUserKey]) {
                                                              return;
                                                          }
                                                          // The process can be killed straight from the app switcher, so persist now.
                                                          [launchDefaults setBool:YES forKey:kMGStabilityLaunchLeftByUserKey];
                                                          [launchDefaults synchronize];
                                                      }];
    });
}

NSNotificationName const MGStabilityGuardLaunchDidStabilizeNotification = @"MGStabilityGuardLaunchDidStabilizeNotification";
static BOOL sMGLaunchStable = NO;

BOOL MGStabilityGuardIsLaunchStable(void) {
    return sMGLaunchStable;
}

void MGStabilityGuardMarkHooksFinished(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:kMGStabilityLaunchStartedAtKey];
    [defaults removeObjectForKey:kMGStabilityLaunchLeftByUserKey];
    [defaults setInteger:0 forKey:kMGStabilityFailedLaunchCountKey];
    [defaults setDouble:MGNow() forKey:kMGStabilityLaunchCompletedAtKey];
    [defaults synchronize];
    MGLog(@"Stability", @"Launch marked stable");
    sMGLaunchStable = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:MGStabilityGuardLaunchDidStabilizeNotification object:nil];
}

BOOL MGStabilityGuardIsSafeStartupMode(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kMGSafeStartupModeKey];
}

void MGStabilityGuardPresentSafeModeAlertIfNeeded(void) {
    if (!MGStabilityGuardIsSafeStartupMode()) {
        return;
    }

    NSString *reason = [[NSUserDefaults standardUserDefaults] stringForKey:kMGSafeStartupReasonKey] ?: @"unknown";
    MGLog(@"Stability", @"Presenting safe startup alert (reason: %@)", reason);

    [MGIGAlertPresenter presentAlertFromViewController:nil
                                                 title:MGL(@"APP_STABILITY_GUARD_MARTYGRAM_SAFE_MODE_TEXT")
                                               message:MGL(@"APP_STABILITY_GUARD_INSTAGRAM_CLOSED_BEFORE_FINISHING_LAUNCH_SEVERAL_TIMES_ROW_SO_TEXT")
                                               actions:@[
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_TURN_OFF_SAFE_MODE")
                                                                               style:MGIGAlertActionStyleDefault
                                                                             handler:^{
                                                                                 MGStabilityGuardReset();
                                                                                 [MGUtils showRestartConfirmation];
                                                                             }],
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OPEN_MARTYGRAM_SETTINGS")
                                                                               style:MGIGAlertActionStyleDefault
                                                                             handler:^{
                                                                                 [MGUtils showSettingsForTopicTitle:@"Tools"];
                                                                             }],
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_REPORT_BUG")
                                                                               style:MGIGAlertActionStyleDefault
                                                                             handler:^{
                                                                                 MGIssueReportOpenBugForm();
                                                                             }],
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_NOT_NOW")
                                                                               style:MGIGAlertActionStyleCancel
                                                                             handler:nil],
                                               ]];
}

void MGStabilityGuardReset(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:kMGStabilityLaunchStartedAtKey];
    [defaults removeObjectForKey:kMGStabilityFailedLaunchCountKey];
    [defaults removeObjectForKey:kMGStabilityLaunchLeftByUserKey];
    [defaults removeObjectForKey:kMGSafeStartupModeKey];
    [defaults removeObjectForKey:kMGSafeStartupReasonKey];
    [defaults removeObjectForKey:kMGStabilityLaunchCompletedAtKey];
    [defaults synchronize];
    MGLog(@"Stability", @"Safe startup state reset");
}
