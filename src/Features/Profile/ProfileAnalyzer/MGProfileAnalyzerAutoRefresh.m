#import "MGProfileAnalyzerAutoRefresh.h"
#import "MGStrings.h"
#import <UIKit/UIKit.h>

#import "../../../App/MGStabilityGuard.h"
#import "../../../Shared/Account/MGAccountManager.h"
#import "../../../Shared/UI/MGNotificationCenter.h"
#import "../../../Utils.h"
#import "MGProfileAnalyzerModels.h"
#import "MGProfileAnalyzerService.h"
#import "MGProfileAnalyzerStorage.h"
#import "MGProfileAnalyzerViewController.h"

NSString *const kMGPrefProfileAnalyzerAutoRefreshHours = @"profile_analyzer_auto_refresh_hours";

// Internal bookkeeping keyed by account PK, not a preference.
static NSString *const kMGPAAutoAttemptsKey = @"mg_profile_analyzer_auto_refresh_attempts";

static const NSTimeInterval kMGPALaunchStableDelay = 3.0;
static const NSTimeInterval kMGPAForegroundDelay = 3.0;
// An account switch is announced before Instagram swaps the session over.
static const NSTimeInterval kMGPAAccountSwitchDelay = 8.0;
// A failed scan is not retried sooner than this, so reopening the app cannot hammer
// the friendships endpoints.
static const NSTimeInterval kMGPARetryInterval = 60.0 * 60.0;

@implementation MGProfileAnalyzerAutoRefresh

+ (NSArray<NSNumber *> *)intervalChoices {
    return @[ @0, @24, @72, @168, @336 ];
}

+ (NSString *)titleForIntervalHours:(NSInteger)hours {
    switch (hours) {
    case 0:
        return MGL(@"MENU_OFF");
    case 24:
        return MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_EVERY_DAY_TEXT");
    case 72:
        return MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_3_DAYS_TEXT");
    case 168:
        return MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_EVERY_WEEK_TEXT");
    case 336:
        return MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_2_WEEKS_TEXT");
    default:
        return [NSString stringWithFormat:@"%ldh", (long)hours];
    }
}

+ (NSInteger)intervalHours {
    return MAX(0, (NSInteger)[MGUtils getDoublePref:kMGPrefProfileAnalyzerAutoRefreshHours]);
}

+ (void)setIntervalHours:(NSInteger)hours {
    MGPreferenceSetObject(@(MAX(0, hours)), kMGPrefProfileAnalyzerAutoRefreshHours);
    [self checkIfDue];
}

#pragma mark - Attempt bookkeeping

+ (nullable NSDate *)lastAttemptForPK:(NSString *)pk {
    NSDictionary *attempts = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGPAAutoAttemptsKey];
    id value = attempts[pk];
    return [value isKindOfClass:[NSDate class]] ? value : nil;
}

+ (void)recordAttemptForPK:(NSString *)pk {
    NSMutableDictionary *attempts = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGPAAutoAttemptsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    attempts[pk] = [NSDate date];
    [[NSUserDefaults standardUserDefaults] setObject:attempts forKey:kMGPAAutoAttemptsKey];
}

#pragma mark - Scheduling

+ (void)checkAfterDelay:(NSTimeInterval)delay {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkIfDue) object:nil];
    [self performSelector:@selector(checkIfDue) withObject:nil afterDelay:delay];
}

+ (void)appDidBecomeActive:(NSNotification *)note {
    [self checkAfterDelay:kMGPAForegroundDelay];
}

+ (void)launchDidStabilize:(NSNotification *)note {
    [self checkAfterDelay:kMGPALaunchStableDelay];
}

+ (void)accountDidChange:(NSNotification *)note {
    [self checkAfterDelay:kMGPAAccountSwitchDelay];
}

+ (void)checkIfDue {
    NSInteger hours = [self intervalHours];
    if (hours <= 0)
        return;
    // A scan is heavy network work; keep it out of a launch that may still crash or hang.
    if (!MGStabilityGuardIsLaunchStable())
        return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive)
        return;
    if ([NSProcessInfo processInfo].isLowPowerModeEnabled)
        return;
    MGProfileAnalyzerService *service = [MGProfileAnalyzerService sharedService];
    if (service.isRunning)
        return;

    NSString *pk = [MGUtils currentUserPK];
    if (!pk.length)
        return;

    // The first scan stays a manual choice.
    MGProfileAnalyzerSnapshot *current = [MGProfileAnalyzerStorage currentSnapshotForUserPK:pk];
    if (!current.scanDate)
        return;

    NSTimeInterval interval = (NSTimeInterval)hours * 60.0 * 60.0;
    NSDate *now = [NSDate date];
    if ([now timeIntervalSinceDate:current.scanDate] < interval)
        return;
    NSDate *lastAttempt = [self lastAttemptForPK:pk];
    if (lastAttempt && [now timeIntervalSinceDate:lastAttempt] < MIN(interval, kMGPARetryInterval))
        return;

    [self runForPK:pk];
}

+ (void)runForPK:(NSString *)pk {
    [self recordAttemptForPK:pk];
    MGLog(@"ProfileAnalyzer", @"Auto refresh started for %@", pk);
    MGNotifyTappable(kMGNotificationProfileAnalyzerComplete,
                      MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_STARTED_TEXT"),
                      nil,
                      @"info_filled",
                      MGNotificationToneInfo,
                      ^{
                          [MGProfileAnalyzerViewController presentFromTop];
                      });

    // Covers a short trip to the background; past that the scan fails and the retry interval applies.
    __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
    void (^endTask)(void) = ^{
        if (task == UIBackgroundTaskInvalid)
            return;
        [UIApplication.sharedApplication endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
    };
    task = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"MGProfileAnalyzerAutoRefresh" expirationHandler:endTask];

    [[MGProfileAnalyzerService sharedService]
        runForSelfWithHeaderInfo:nil
                        progress:nil
                      completion:^(MGProfileAnalyzerSnapshot *snapshot, NSError *error) {
                          endTask();
                          if (error || !snapshot) {
                              MGLog(@"ProfileAnalyzer", @"Auto refresh failed: %@", error.localizedDescription);
                              return;
                          }
                          MGLog(@"ProfileAnalyzer", @"Auto refresh finished for %@", snapshot.selfPK);
                          [self announceChangesForPK:snapshot.selfPK];
                      }];
}

+ (void)announceChangesForPK:(NSString *)pk {
    if (!pk.length)
        return;
    MGProfileAnalyzerReport *report =
        [MGProfileAnalyzerReport reportFromCurrent:[MGProfileAnalyzerStorage currentSnapshotForUserPK:pk]
                                           previous:[MGProfileAnalyzerStorage previousSnapshotForUserPK:pk]];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    void (^add)(NSString *, NSUInteger) = ^(NSString *title, NSUInteger count) {
        if (count > 0)
            [parts addObject:[NSString stringWithFormat:@"%@: %lu", title, (unsigned long)count]];
    };
    add(MGL(@"PROFILE_PROFILE_ANALYZER_NEW_FOLLOWERS_TEXT"), report.recentFollowers.count);
    add(MGL(@"PROFILE_PROFILE_ANALYZER_LOST_FOLLOWERS_TEXT"), report.lostFollowers.count);
    add(MGL(@"PROFILE_PROFILE_ANALYZER_PROFILE_UPDATES_TEXT"), report.profileUpdates.count);
    if (!parts.count)
        return;

    MGNotifyTappable(kMGNotificationProfileAnalyzerComplete,
                      MGL(@"PROFILE_PROFILE_ANALYZER_AUTO_REFRESH_FOUND_CHANGES_TEXT"),
                      [parts componentsJoinedByString:@" · "],
                      @"circle_check_filled",
                      MGNotificationToneSuccess,
                      ^{
                          [MGProfileAnalyzerViewController presentFromTop];
                      });
}

@end

void MGInstallProfileAnalyzerAutoRefreshIfNeeded(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Installed whatever the interval: it is per account, so it is only read once the session resolves.
        Class cls = [MGProfileAnalyzerAutoRefresh class];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:cls selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:cls selector:@selector(accountDidChange:) name:MGAccountDidChangeNotification object:nil];
        [center addObserver:cls selector:@selector(launchDidStabilize:) name:MGStabilityGuardLaunchDidStabilizeNotification object:nil];
        if (MGStabilityGuardIsLaunchStable())
            [MGProfileAnalyzerAutoRefresh checkAfterDelay:kMGPALaunchStableDelay];
    });
}
