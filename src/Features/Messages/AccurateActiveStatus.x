// Makes Instagram's own activity dot update promptly.
//
// Instagram constructs one IGPresencePeriodicScheduler while building the user
// session. Its block performs the native fetch-and-store path used by the inbox,
// so shortening that scheduler preserves Instagram's own response processing.
// The hook must be installed before the app delegate's launch implementation;
// installing it with the delayed Messages surface misses the initializer and
// leaves the preference as a number that nothing reads.

#import "AccurateActiveStatus.h"

#import "../../InstagramHeaders.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Utils.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString *const kMGAccurateStatusKey = @"msgs_presence_accurate_status";
static NSString *const kMGRefreshIntervalKey = @"msgs_presence_refresh_interval";

static const double kMGRefreshIntervalDefault = 20.0;
static const double kMGRefreshIntervalMin = 10.0;
static const double kMGRefreshIntervalMax = 300.0;

static BOOL sMGAccurateHooksInstalled = NO;
static BOOL sMGSchedulerHookInstalled = NO;
static BOOL sMGGraceHookInstalled = NO;
static BOOL sMGGraceCacheHookInstalled = NO;
static NSUInteger sMGSchedulerInterceptions = 0;
static unsigned long long sMGLastOriginalInterval = 0;
static unsigned long long sMGLastEffectiveInterval = 0;
static NSUInteger sMGGraceOverrideReads = 0;
static NSUInteger sMGGraceCacheOverrideReads = 0;
static NSHashTable *sMGSchedulers = nil;
static id sMGForegroundObserver = nil;
static id sMGAccountObserver = nil;
static char kMGSchedulerOriginalIntervalKey;
static char kMGSchedulerStartedKey;

static unsigned long long MGPresenceRefreshInterval(void) {
    double configured = [MGUtils getDoublePref:kMGRefreshIntervalKey];
    if (configured <= 0)
        configured = kMGRefreshIntervalDefault;
    // This drives a repeating network fetch. A floor prevents an accidental
    // battery and rate-limit problem from masquerading as a more accurate dot.
    configured = MAX(kMGRefreshIntervalMin, MIN(kMGRefreshIntervalMax, configured));
    return (unsigned long long)configured;
}

static unsigned long long MGSchedulerStoredInterval(id scheduler) {
    if (!scheduler)
        return 0;
    Ivar intervalIvar = class_getInstanceVariable([scheduler class], "_interval");
    if (!intervalIvar)
        return 0;
    return *(unsigned long long *)((uint8_t *)(__bridge void *)scheduler + ivar_getOffset(intervalIvar));
}

static BOOL MGSchedulerSetStoredInterval(id scheduler, unsigned long long interval) {
    if (!scheduler)
        return NO;
    Ivar intervalIvar = class_getInstanceVariable([scheduler class], "_interval");
    if (!intervalIvar)
        return NO;
    *(unsigned long long *)((uint8_t *)(__bridge void *)scheduler + ivar_getOffset(intervalIvar)) = interval;
    return YES;
}

static unsigned long long MGEffectiveSchedulerInterval(unsigned long long original) {
    if (![MGUtils getBoolPref:kMGAccurateStatusKey])
        return original;
    return MIN(original, MGPresenceRefreshInterval());
}

static void MGTrackScheduler(id scheduler, unsigned long long originalInterval) {
    if (!scheduler)
        return;
    objc_setAssociatedObject(scheduler,
                             &kMGSchedulerOriginalIntervalKey,
                             @(originalInterval),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @synchronized(sMGSchedulers) {
        [sMGSchedulers addObject:scheduler];
    }
}

static void MGApplyConfiguredIntervalToScheduler(id scheduler, BOOL restartIfRunning, NSString *reason) {
    NSNumber *originalNumber = objc_getAssociatedObject(scheduler, &kMGSchedulerOriginalIntervalKey);
    if (!originalNumber)
        return;

    unsigned long long original = originalNumber.unsignedLongLongValue;
    unsigned long long effective = MGEffectiveSchedulerInterval(original);
    unsigned long long current = MGSchedulerStoredInterval(scheduler);
    sMGLastOriginalInterval = original;
    if (current == effective) {
        sMGLastEffectiveInterval = effective;
        return;
    }

    BOOL wasStarted = [objc_getAssociatedObject(scheduler, &kMGSchedulerStartedKey) boolValue];
    if (!MGSchedulerSetStoredInterval(scheduler, effective)) {
        MGLog(@"Presence", @"[MartyGram Presence] scheduler live update unavailable reason=%@", reason ?: @"unknown");
        return;
    }
    sMGLastEffectiveInterval = effective;

    // The current FBTimer was created from the old interval. Recreate it only
    // when this scheduler had already started; otherwise its eventual -start
    // will consume the updated ivar normally.
    if (restartIfRunning && wasStarted) {
        IGPresencePeriodicScheduler *presenceScheduler = (IGPresencePeriodicScheduler *)scheduler;
        [presenceScheduler stop];
        [presenceScheduler start];
    }

    MGLog(@"Presence", @"[MartyGram Presence] scheduler live interval %llus -> %llus reason=%@",
           current,
           effective,
           reason ?: @"unknown");
}

void MGRefreshAccurateActiveStatusScheduler(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MGRefreshAccurateActiveStatusScheduler();
        });
        return;
    }

    NSArray *schedulers = nil;
    @synchronized(sMGSchedulers) {
        schedulers = sMGSchedulers.allObjects;
    }
    for (id scheduler in schedulers)
        MGApplyConfiguredIntervalToScheduler(scheduler, YES, @"settings/account refresh");
}

static void MGAccurateLogGraceOverrideOnce(BOOL cachedGetter) {
    static dispatch_once_t valueOnceToken;
    static dispatch_once_t cacheOnceToken;
    dispatch_once(cachedGetter ? &cacheOnceToken : &valueOnceToken, ^{
        MGLog(@"Presence", @"[MartyGram Presence] accurate status %@ grace override active",
               cachedGetter ? @"cached" : @"direct");
    });
}

%group MGAccurateGrace

%hook IGDirectGatingService

- (long long)activeNowGracePeriod {
    if (![MGUtils getBoolPref:kMGAccurateStatusKey])
        return %orig;
    sMGGraceOverrideReads += 1;
    MGAccurateLogGraceOverrideOnce(NO);
    return 0;
}

%end

%end

%group MGAccurateGraceCache

%hook IGDirectGatingService

- (NSNumber *)activeNowGracePeriodCacheValue {
    if (![MGUtils getBoolPref:kMGAccurateStatusKey])
        return %orig;
    sMGGraceCacheOverrideReads += 1;
    MGAccurateLogGraceOverrideOnce(YES);
    return @0;
}

%end

%end

%group MGAccurateScheduler

%hook IGPresencePeriodicScheduler

- (id)initWithIntervalInSeconds:(unsigned long long)seconds block:(id)block {
    sMGSchedulerInterceptions += 1;
    sMGLastOriginalInterval = seconds;

    if (![MGUtils getBoolPref:kMGAccurateStatusKey]) {
        sMGLastEffectiveInterval = seconds;
        MGLog(@"Presence", @"[MartyGram Presence] presence scheduler intercepted interval=%llus accurate=off", seconds);
        id scheduler = %orig;
        MGTrackScheduler(scheduler, seconds);
        return scheduler;
    }

    unsigned long long configured = MGPresenceRefreshInterval();
    unsigned long long effective = MIN(seconds, configured);
    sMGLastEffectiveInterval = effective;
    if (effective == seconds) {
        MGLog(@"Presence", @"[MartyGram Presence] presence scheduler keeping interval=%llus configured=%llus",
               seconds, configured);
        id scheduler = %orig;
        MGTrackScheduler(scheduler, seconds);
        return scheduler;
    }

    MGLog(@"Presence", @"[MartyGram Presence] presence scheduler interval %llus -> %llus",
           seconds, effective);
    id scheduler = %orig(effective, block);
    MGTrackScheduler(scheduler, seconds);
    return scheduler;
}

- (void)start {
    MGApplyConfiguredIntervalToScheduler(self, NO, @"start");
    %orig;
    objc_setAssociatedObject(self, &kMGSchedulerStartedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)stop {
    %orig;
    objc_setAssociatedObject(self, &kMGSchedulerStartedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%end

%end

NSString *MGAccurateActiveStatusDiagnosticsText(void) {
    BOOL enabled = [MGUtils getBoolPref:kMGAccurateStatusKey];
    unsigned long long configured = MGPresenceRefreshInterval();
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObjects:
        [NSString stringWithFormat:@"Accurate Active Status: %@", enabled ? @"ON" : @"OFF"],
        [NSString stringWithFormat:@"Configured refresh: %llus", configured],
        [NSString stringWithFormat:@"Early hooks installed: %@", sMGAccurateHooksInstalled ? @"YES" : @"NO"],
        [NSString stringWithFormat:@"Scheduler hook available: %@", sMGSchedulerHookInstalled ? @"YES" : @"NO"],
        nil];

    if (sMGSchedulerInterceptions > 0) {
        [lines addObject:[NSString stringWithFormat:@"Scheduler intercepted: YES (%llus -> %llus, %lu instance%@)",
                                                   sMGLastOriginalInterval,
                                                   sMGLastEffectiveInterval,
                                                   (unsigned long)sMGSchedulerInterceptions,
                                                   sMGSchedulerInterceptions == 1 ? @"" : @"s"]];
    } else {
        [lines addObject:@"Scheduler intercepted: NO"];
    }

    [lines addObject:[NSString stringWithFormat:@"Grace hook available: %@", sMGGraceHookInstalled ? @"YES" : @"NO"]];
    [lines addObject:[NSString stringWithFormat:@"Grace override used: %@ (%lu direct, %lu cached)",
                                               (sMGGraceOverrideReads + sMGGraceCacheOverrideReads) > 0 ? @"YES" : @"NO",
                                               (unsigned long)sMGGraceOverrideReads,
                                               (unsigned long)sMGGraceCacheOverrideReads]];
    if (!sMGGraceCacheHookInstalled && sMGGraceHookInstalled)
        [lines addObject:@"Cached grace getter: unavailable on this Instagram version"];

    return [lines componentsJoinedByString:@"\n"];
}

void MGInstallAccurateActiveStatusHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class schedulerClass = %c(IGPresencePeriodicScheduler);
        Class gatingClass = %c(IGDirectGatingService);

        if (schedulerClass) {
            sMGSchedulers = [NSHashTable weakObjectsHashTable];
            %init(MGAccurateScheduler);
            sMGSchedulerHookInstalled = YES;

            NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
            sMGForegroundObserver = [center addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
                                                        // Other foreground observers resolve the live session account.
                                                        // Run on the next main-loop turn so this read uses that account,
                                                        // rather than the early-launch roster fallback.
                                                        dispatch_async(dispatch_get_main_queue(), ^{
                                                            [[MGAccountManager shared] refreshCurrentAccount];
                                                            MGRefreshAccurateActiveStatusScheduler();
                                                        });
                                                    }];
            sMGAccountObserver = [center addObserverForName:MGAccountDidChangeNotification
                                                     object:nil
                                                      queue:NSOperationQueue.mainQueue
                                                 usingBlock:^(__unused NSNotification *note) {
                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                         MGRefreshAccurateActiveStatusScheduler();
                                                     });
                                                 }];
        }

        if (gatingClass && [gatingClass instancesRespondToSelector:@selector(activeNowGracePeriod)]) {
            %init(MGAccurateGrace);
            sMGGraceHookInstalled = YES;
        }

        if (gatingClass && [gatingClass instancesRespondToSelector:@selector(activeNowGracePeriodCacheValue)]) {
            %init(MGAccurateGraceCache);
            sMGGraceCacheHookInstalled = YES;
        }

        sMGAccurateHooksInstalled = YES;
        MGLog(@"Presence", @"[MartyGram Presence] accurate status hooks installed enabled=%d configured=%llus scheduler=%d grace=%d cachedGrace=%d",
               [MGUtils getBoolPref:kMGAccurateStatusKey],
               MGPresenceRefreshInterval(),
               sMGSchedulerHookInstalled,
               sMGGraceHookInstalled,
               sMGGraceCacheHookInstalled);
    });
}
