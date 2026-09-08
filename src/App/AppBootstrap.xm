#import "../InstagramHeaders.h"
#import "../Tweak.h"
#import "../Utils.h"
#import "MGCore.h"
#import "MGFlexLoader.h"
#import "MGPerfMeter.h"
#import "MGStabilityGuard.h"
#import "MGStartupProfiler.h"
#import "../Shared/Navigation/MGTabConfiguration.h"

static BOOL sMGAppDidBecomeActive = NO;
static BOOL sMGStagedHooksFinished = NO;
static BOOL sMGStabilityCompletionScheduled = NO;
static BOOL sMGSafeModeAlertScheduled = NO;

// Safe mode suppresses every feature hook, which is indistinguishable from
// MartyGram being broken unless we say so. Explain it once per launch, and keep
// explaining on later launches until the user turns it off — a missed alert
// otherwise leaves them stuck with a silently inert tweak.
static void MGPresentSafeModeAlertIfNeeded(void) {
    if (sMGSafeModeAlertScheduled || !MGStabilityGuardIsSafeStartupMode()) {
        return;
    }
    sMGSafeModeAlertScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStabilityGuardPresentSafeModeAlertIfNeeded();
    });
}

static void MGMarkLaunchStableIfReady(void) {
    if (!sMGAppDidBecomeActive || !sMGStagedHooksFinished || sMGStabilityCompletionScheduled) {
        return;
    }
    sMGStabilityCompletionScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStabilityGuardMarkHooksFinished();
    });
}

static void MGScheduleHookPhase(NSTimeInterval delay, NSString *name, dispatch_block_t block, BOOL finalPhase) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGStartupMark([NSString stringWithFormat:@"%@ hooks begin", name]);
        if (block)
            block();
        MGStartupMark([NSString stringWithFormat:@"%@ hooks installed", name]);
        if (finalPhase) {
            sMGStagedHooksFinished = YES;
            MGMarkLaunchStableIfReady();
        }
    });
}

static BOOL MGIsMessagesOnlyMode(void) {
    return [MGSingleVisibleTabIdentifierFromPreferences() isEqualToString:MGTabIdentifierDirect];
}

static void MGScheduleStagedFeatureHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BOOL msgOnly = MGIsMessagesOnlyMode();
        
        NSTimeInterval generalDelay = 0.25;
        NSTimeInterval feedDelay = msgOnly ? 0.65 : 0.35;
        NSTimeInterval storiesDelay = msgOnly ? 0.75 : 0.45;
        NSTimeInterval reelsDelay = msgOnly ? 0.85 : 0.55;
        NSTimeInterval messagesDelay = msgOnly ? 0.10 : 0.65;
        NSTimeInterval profileDelay = msgOnly ? 0.95 : 0.75;

        MGScheduleHookPhase(generalDelay, @"general UI", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceGeneralUI);
        },
                             NO);
        MGScheduleHookPhase(feedDelay, @"feed", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceFeed);
        },
                             NO);
        MGScheduleHookPhase(storiesDelay, @"stories", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceStories);
        },
                             NO);
        MGScheduleHookPhase(reelsDelay, @"reels", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceReels);
        },
                             NO);
        MGScheduleHookPhase(messagesDelay, @"messages", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceMessages);
        },
                             NO);
        MGScheduleHookPhase(profileDelay, @"profile", ^{
            MGCoreInstallSurfaceHooks(MGSurfaceProfile);
        },
                             YES);
    });
}

%hook IGInstagramAppDelegate
- (_Bool)application:(UIApplication *)application willFinishLaunchingWithOptions:(id)arg2 {
    MGStartupMark(@"willFinishLaunching begin");
    MGCoreRegisterBootstrapDefaults();
    MGStabilityGuardBeginLaunch();
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    [defaults setBool:[MGUtils mg_isLiquidGlassEffectivelyEnabled]
               forKey:@"instagram.override.project.lucent.navigation"];
    [defaults removeObjectForKey:@"liquid_glass_override_enabled"];
    [defaults removeObjectForKey:@"IGLiquidGlassOverrideEnabled"];
    MGCoreInstallLaunchCriticalHooks();
    MGStartupMark(@"launch critical hooks installed");

    return %orig;
}

- (_Bool)application:(UIApplication *)application didFinishLaunchingWithOptions:(id)arg2 {
    MGStartupMark(@"didFinishLaunching begin");
    BOOL result = %orig;
    MGStartupMark(@"didFinishLaunching orig returned");
    MGScheduleStagedFeatureHooks();
    MGPerfMeterStartIfEnabled();

    double openDelay = [MGUtils getBoolPref:@"tools_open_settings_on_launch"] ? 0.0 : 5.0;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(openDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (MGCoreOnboardingPending() || MGCoreWhatsNewPending() || [MGUtils getBoolPref:@"tools_open_settings_on_launch"]) {
            MGLog(@"Bootstrap", @"Intro sheet pending or launch-open enabled; presenting settings");
            MGCoreShowSettingsIfNeeded([self window]);
        }
    });
    if ([MGUtils getBoolPref:@"tools_flex_app_launch"]) {
        MGFlexShowExplorer(@"launch");
    }

    return result;
}

- (void)applicationDidBecomeActive:(id)arg1 {
    %orig;
    sMGAppDidBecomeActive = YES;
    MGMarkLaunchStableIfReady();
    // The HUD needs a window scene, which is not guaranteed at didFinishLaunching.
    MGPerfMeterStartIfEnabled();
    MGPresentSafeModeAlertIfNeeded();

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [MGUtils evaluateAutomaticCacheClearIfNeeded];
    });

    if ([MGUtils getBoolPref:@"tools_flex_app_start"]) {
        MGFlexShowExplorer(@"focus");
    }
}
%end
