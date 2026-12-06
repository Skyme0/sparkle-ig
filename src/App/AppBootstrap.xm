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

// The surface Instagram opens on is built within a few hundred milliseconds of
// didFinishLaunching. Any of its hooks still waiting in the stagger by then miss
// the first render and any one-time setup, so that surface is installed ahead of
// the rest. Feed already sits at the front of the normal order. Search has no
// surface of its own (its hooks live in general UI) and Saved has no surface at
// all, so neither moves anything.
static BOOL MGLaunchSurfaceForTab(NSString *identifier, MGSurface *surface) {
    if ([identifier isEqualToString:MGTabIdentifierDirect])
        *surface = MGSurfaceMessages;
    else if ([identifier isEqualToString:MGTabIdentifierClips])
        *surface = MGSurfaceReels;
    else if ([identifier isEqualToString:MGTabIdentifierProfile])
        *surface = MGSurfaceProfile;
    else
        return NO;
    return YES;
}

static NSString *MGHookPhaseName(MGSurface surface) {
    switch (surface) {
    case MGSurfaceGeneralUI: return @"general UI";
    case MGSurfaceFeed: return @"feed";
    case MGSurfaceStories: return @"stories";
    case MGSurfaceReels: return @"reels";
    case MGSurfaceMessages: return @"messages";
    case MGSurfaceProfile: return @"profile";
    }
    return @"unknown";
}

static void MGScheduleStagedFeatureHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSNumber *> *order = [@[
            @(MGSurfaceGeneralUI), @(MGSurfaceFeed), @(MGSurfaceStories),
            @(MGSurfaceReels), @(MGSurfaceMessages), @(MGSurfaceProfile)
        ] mutableCopy];
        NSTimeInterval delay = 0.25;

        MGSurface launchSurface;
        NSString *launchTab = MGEffectiveLaunchTabIdentifierFromPreferences();
        if (MGLaunchSurfaceForTab(launchTab, &launchSurface)) {
            [order removeObject:@(launchSurface)];
            MGScheduleHookPhase(0.10, MGHookPhaseName(launchSurface), ^{
                MGCoreInstallSurfaceHooks(launchSurface);
            },
                                 NO);
        }

        for (NSUInteger i = 0; i < order.count; i++) {
            MGSurface surface = (MGSurface)order[i].unsignedIntegerValue;
            MGScheduleHookPhase(delay, MGHookPhaseName(surface), ^{
                MGCoreInstallSurfaceHooks(surface);
            },
                                 i == order.count - 1);
            delay += 0.10;
        }
    });
}

%hook IGInstagramAppDelegate
- (_Bool)application:(UIApplication *)application willFinishLaunchingWithOptions:(id)arg2 {
    MGStartupMark(@"willFinishLaunching begin");
    MGCoreRegisterBootstrapDefaults();
    MGStabilityGuardBeginLaunch();
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    MGLiquidGlassMode liquidGlassMode = [MGUtils mg_liquidGlassMode];
    if (liquidGlassMode == MGLiquidGlassModeFollow) {
        [defaults removeObjectForKey:@"instagram.override.project.lucent.navigation"];
    } else {
        [defaults setBool:liquidGlassMode == MGLiquidGlassModeOn
                   forKey:@"instagram.override.project.lucent.navigation"];
    }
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
