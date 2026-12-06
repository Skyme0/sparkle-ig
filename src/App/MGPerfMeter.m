#import "MGPerfMeter.h"
#import "MGStrings.h"

#if MG_DEV

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <os/lock.h>
#import <pthread.h>
#import <sys/utsname.h>

#import "../Tweak.h"
#import "../Utils.h"
#import "../Shared/UI/MGFont.h"

NSString *const kMGPerfMeterEnabledKey = @"tools_perf_meter";
NSString *const kMGPerfMeterHUDKey = @"tools_perf_hud";

// One frame at 60Hz. Anything the main thread spends beyond this between two
// pings is time a frame could not be drawn in.
static const CFTimeInterval kMGPerfFrameBudget = 1.0 / 60.0;
// A ping every frame would itself be main-thread work; every other frame is
// enough resolution to catch a stall while staying close to free.
static const CFTimeInterval kMGPerfPingInterval = 0.032;
// Blocked time above this is worth calling out separately: a stall this long is
// a visible freeze rather than a dropped frame.
static const CFTimeInterval kMGPerfLongStall = 0.25;
static const CFTimeInterval kMGPerfRecentWindow = 3.0;

// MARK: - State

// Statistics are only ever mutated on the main thread (the ping block runs
// there), so they need no lock. The counters dictionary is the exception: it is
// written from wherever a caller drops a MGPerfMeterCount().
static CFTimeInterval mgPerfWindowStart = 0;
static CFTimeInterval mgPerfBlocked = 0;
static CFTimeInterval mgPerfWorst = 0;
static NSUInteger mgPerfStalls = 0;
static NSUInteger mgPerfLongStalls = 0;
static NSUInteger mgPerfSamples = 0;

// [timestamp, blockedSeconds] pairs inside the recent window, for the HUD.
static NSMutableArray<NSArray<NSNumber *> *> *mgPerfRecent = nil;

static dispatch_source_t mgPerfTimer = nil;
static volatile BOOL mgPerfPingInFlight = NO;
static BOOL mgPerfEnabled = NO;

static os_unfair_lock mgPerfCounterLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSNumber *> *mgPerfCounters = nil;
// Scope name -> seconds spent inside, and scope name -> times entered. Two flat
// dictionaries rather than one of boxed structs: this is written from layout
// paths and has to stay cheap.
static NSMutableDictionary<NSString *, NSNumber *> *mgPerfScopeTime = nil;
static NSMutableDictionary<NSString *, NSNumber *> *mgPerfScopeCalls = nil;

// The log is far more useful as a timeline than as a single dump, and tapping
// "Log Snapshot" mid-navigation is exactly when the app is least tappable.
static const CFTimeInterval kMGPerfAutoLogInterval = 15.0;
static CFTimeInterval mgPerfLastAutoLog = 0;

static NSArray<NSString *> *MGPerfScopeNamesByCost(NSDictionary *scopeTime);

// MARK: - Stall stack sampling
//
// The scope timers only see hooks someone thought to instrument. This sees
// everything: when a ping has been outstanding long enough to count as a freeze,
// the main thread is suspended just long enough to copy its frame-pointer chain,
// and the resulting stacks are tallied. The stack that shows up under most
// stalls is the cause, instrumented or not.
//
// Nothing between thread_suspend and thread_resume may allocate: the suspended
// thread can be holding the malloc lock, and taking it here would deadlock the
// app. Frames are copied into a fixed buffer and symbolicated after resuming.

// Sample once a ping has been outstanding this long. Below a quarter second a
// stall is a dropped frame, not a freeze worth a stack.
static const CFTimeInterval kMGPerfStallSampleThreshold = 0.25;
#define kMGPerfMaxFrames 40

static thread_t mgPerfMainThread = MACH_PORT_NULL;
static CFTimeInterval mgPerfPingSentAt = 0;
static BOOL mgPerfSampledThisStall = NO;
static NSMutableDictionary<NSString *, NSNumber *> *mgPerfStallStacks = nil;

// Reads the frame-pointer chain of a suspended thread. Async-signal-safe:
// no allocation, no ObjC.
static int MGPerfCaptureFrames(thread_t thread, uintptr_t *frames, int maxFrames) {
#if defined(__arm64__)
    arm_thread_state64_t state;
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&state, &count) != KERN_SUCCESS)
        return 0;

    // The app is built arm64, but strip the top byte anyway so a pointer-signed
    // or tagged frame address cannot walk us off into garbage.
    const uintptr_t mask = 0x0000000fffffffffUL;
    int depth = 0;
    frames[depth++] = (uintptr_t)__darwin_arm_thread_state64_get_pc(state) & mask;
    frames[depth++] = (uintptr_t)__darwin_arm_thread_state64_get_lr(state) & mask;

    uintptr_t fp = (uintptr_t)__darwin_arm_thread_state64_get_fp(state) & mask;
    while (depth < maxFrames && fp > 0x1000 && (fp & 0xf) == 0) {
        uintptr_t next = ((uintptr_t *)fp)[0] & mask;
        uintptr_t ret = ((uintptr_t *)fp)[1] & mask;
        if (ret <= 0x1000 || next <= fp)
            break;
        frames[depth++] = ret;
        fp = next;
    }
    return depth;
#else
    return 0;
#endif
}

// MartyGram's own frames are what we are hunting, so they are kept verbatim;
// everything else collapses to its module name to keep stacks comparable.
static NSString *MGPerfSymbolicate(uintptr_t *frames, int depth) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (int i = 0; i < depth; i++) {
        Dl_info info;
        if (dladdr((const void *)frames[i], &info) == 0 || !info.dli_sname) {
            [parts addObject:@"???"];
            continue;
        }
        NSString *image = info.dli_fname
                              ? [@(info.dli_fname) lastPathComponent]
                              : @"?";
        NSString *symbol = @(info.dli_sname);
        if ([image hasPrefix:@"MartyGram"] || [symbol hasPrefix:@"MG"] ||
            [symbol containsString:@"mg_"] || [symbol containsString:@"logos"]) {
            [parts addObject:[NSString stringWithFormat:@"*%@", symbol]];
        } else {
            [parts addObject:[NSString stringWithFormat:@"%@`%@", image, symbol]];
        }
    }
    return [parts componentsJoinedByString:@" < "];
}

static void MGPerfSampleStalledMainThread(void) {
    if (mgPerfMainThread == MACH_PORT_NULL)
        return;

    uintptr_t frames[kMGPerfMaxFrames];
    int depth = 0;
    if (thread_suspend(mgPerfMainThread) != KERN_SUCCESS)
        return;
    depth = MGPerfCaptureFrames(mgPerfMainThread, frames, kMGPerfMaxFrames);
    thread_resume(mgPerfMainThread);

    if (depth <= 0)
        return;

    NSString *stack = MGPerfSymbolicate(frames, depth);
    os_unfair_lock_lock(&mgPerfCounterLock);
    if (!mgPerfStallStacks)
        mgPerfStallStacks = [NSMutableDictionary dictionary];
    mgPerfStallStacks[stack] = @(mgPerfStallStacks[stack].integerValue + 1);
    os_unfair_lock_unlock(&mgPerfCounterLock);
}

// MARK: - Sampling

static void MGPerfRecordLatency(CFTimeInterval latency) {
    mgPerfSamples++;

    CFTimeInterval sampledAt = CACurrentMediaTime();
    if (sampledAt - mgPerfLastAutoLog >= kMGPerfAutoLogInterval) {
        mgPerfLastAutoLog = sampledAt;
        MGPerfMeterLogSnapshot(@"auto");
    }

    CFTimeInterval blocked = latency - kMGPerfFrameBudget;
    if (blocked <= 0)
        return;

    mgPerfBlocked += blocked;
    mgPerfStalls++;
    if (blocked > kMGPerfLongStall)
        mgPerfLongStalls++;
    if (blocked > mgPerfWorst)
        mgPerfWorst = blocked;

    CFTimeInterval now = CACurrentMediaTime();
    [mgPerfRecent addObject:@[ @(now), @(blocked) ]];
    while (mgPerfRecent.count > 0 &&
           now - mgPerfRecent.firstObject.firstObject.doubleValue > kMGPerfRecentWindow) {
        [mgPerfRecent removeObjectAtIndex:0];
    }
}

static CFTimeInterval MGPerfRecentBlocked(void) {
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval total = 0;
    for (NSArray<NSNumber *> *entry in mgPerfRecent) {
        if (now - entry.firstObject.doubleValue <= kMGPerfRecentWindow)
            total += entry.lastObject.doubleValue;
    }
    return total;
}

// MARK: - Hierarchy probe

static UIWindow *MGPerfKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow)
                return window;
        }
    }
    return UIApplication.sharedApplication.keyWindow;
}

static void MGPerfWalkViews(UIView *view, NSUInteger *views, NSUInteger *recognizers) {
    if (!view)
        return;
    (*views)++;
    *recognizers += view.gestureRecognizers.count;
    for (UIView *subview in view.subviews)
        MGPerfWalkViews(subview, views, recognizers);
}

// Counts every view controller reachable from the window's root, following
// children and presentations. A nav stack that grows without popping - the
// usual cause of "it gets worse the deeper I go" - shows up both in the total
// and in the deepest stack.
//
// Two traps here, both of which produced counts in the tens of thousands for a
// hierarchy holding a few hundred views:
//
//  - -presentedViewController returns the controller presented by the receiver
//    *or by any of its ancestors*, so every controller in the tree reports the
//    same modal and the walk re-enters that subtree once per node. Only follow
//    it from the controller that actually did the presenting.
//  - A controller can be reachable by more than one path (a child that is also
//    a nav-stack member), so nodes have to be de-duplicated by identity.
static void MGPerfWalkControllers(UIViewController *controller,
                                   NSMutableSet<NSValue *> *seen,
                                   NSUInteger *count,
                                   NSUInteger *deepestStack) {
    if (!controller)
        return;
    NSValue *identity = [NSValue valueWithPointer:(__bridge const void *)controller];
    if ([seen containsObject:identity])
        return;
    [seen addObject:identity];

    (*count)++;
    if ([controller isKindOfClass:UINavigationController.class]) {
        NSUInteger depth = ((UINavigationController *)controller).viewControllers.count;
        if (depth > *deepestStack)
            *deepestStack = depth;
    }
    for (UIViewController *child in controller.childViewControllers)
        MGPerfWalkControllers(child, seen, count, deepestStack);

    UIViewController *presented = controller.presentedViewController;
    if (presented.presentingViewController == controller)
        MGPerfWalkControllers(presented, seen, count, deepestStack);
}

// Walking every view in the window is not free, and the HUD ticks twice a
// second. Reuse a recent walk so the instrument stays well below the noise
// floor of what it is measuring.
static const CFTimeInterval kMGPerfHierarchyTTL = 2.0;
static NSDictionary *mgPerfHierarchyCache = nil;
static CFTimeInterval mgPerfHierarchyCachedAt = 0;

static NSDictionary *MGPerfHierarchySnapshot(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (mgPerfHierarchyCache && now - mgPerfHierarchyCachedAt < kMGPerfHierarchyTTL)
        return mgPerfHierarchyCache;

    UIWindow *window = MGPerfKeyWindow();
    NSUInteger views = 0, recognizers = 0, controllers = 0, deepest = 0;
    MGPerfWalkViews(window, &views, &recognizers);
    MGPerfWalkControllers(window.rootViewController,
                           [NSMutableSet set],
                           &controllers,
                           &deepest);
    mgPerfHierarchyCachedAt = now;
    mgPerfHierarchyCache = @{
        @"views" : @(views),
        @"gestureRecognizers" : @(recognizers),
        @"viewControllers" : @(controllers),
        @"deepestNavStack" : @(deepest),
        @"windows" : @(UIApplication.sharedApplication.windows.count),
    };
    return mgPerfHierarchyCache;
}

// MARK: - HUD

// Passes every touch through: the HUD has to be watchable while navigating.
@interface MGPerfHUDWindow : UIWindow
@end

@implementation MGPerfHUDWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}
@end

static MGPerfHUDWindow *mgPerfHUDWindow = nil;
static UILabel *mgPerfHUDLabel = nil;
static NSTimer *mgPerfHUDTimer = nil;

static void MGPerfUpdateHUD(void) {
    if (!mgPerfHUDLabel)
        return;
    NSDictionary *hierarchy = MGPerfHierarchySnapshot();
    CFTimeInterval recent = MGPerfRecentBlocked();
    CFTimeInterval elapsed = MAX(CACurrentMediaTime() - mgPerfWindowStart, 0.001);

    // The two worst scopes, so the culprit can be read off the screen while
    // navigating instead of reconstructed from the log afterwards.
    NSMutableString *worstScopes = [NSMutableString string];
    os_unfair_lock_lock(&mgPerfCounterLock);
    NSDictionary *scopeTime = [mgPerfScopeTime copy];
    NSDictionary *scopeCalls = [mgPerfScopeCalls copy];
    os_unfair_lock_unlock(&mgPerfCounterLock);
    NSArray<NSString *> *ranked = MGPerfScopeNamesByCost(scopeTime);
    for (NSUInteger i = 0; i < MIN((NSUInteger)2, ranked.count); i++) {
        NSString *key = ranked[i];
        [worstScopes appendFormat:@"\n%@ %.0fms x%@",
                                  key,
                                  [scopeTime[key] doubleValue] * 1000.0,
                                  scopeCalls[key]];
    }

    mgPerfHUDLabel.text = [NSString stringWithFormat:
                                         @"stall %.0fms/3s  max %.0fms\n"
                                         @"total %.1fs/%.0fs  %.1f%%\n"
                                         @"vc %@  views %@  gr %@  depth %@%@",
                                         recent * 1000.0,
                                         mgPerfWorst * 1000.0,
                                         mgPerfBlocked,
                                         elapsed,
                                         mgPerfBlocked / elapsed * 100.0,
                                         hierarchy[@"viewControllers"],
                                         hierarchy[@"views"],
                                         hierarchy[@"gestureRecognizers"],
                                         hierarchy[@"deepestNavStack"],
                                         worstScopes];
    // Red once a third of the last three seconds was spent blocked, which is
    // roughly where scrolling stops feeling attached to your finger.
    mgPerfHUDLabel.textColor = recent > kMGPerfRecentWindow / 3.0 ? UIColor.systemRedColor
                                                                    : UIColor.whiteColor;
    [mgPerfHUDLabel sizeToFit];
    CGRect frame = mgPerfHUDLabel.frame;
    frame.size.width += 12;
    frame.size.height += 8;
    mgPerfHUDWindow.frame = CGRectMake(8, 64, frame.size.width, frame.size.height);
    mgPerfHUDLabel.frame = CGRectMake(6, 4, frame.size.width - 12, frame.size.height - 8);
}

static void MGPerfTeardownHUD(void) {
    [mgPerfHUDTimer invalidate];
    mgPerfHUDTimer = nil;
    mgPerfHUDWindow.hidden = YES;
    mgPerfHUDWindow = nil;
    mgPerfHUDLabel = nil;
}

BOOL MGPerfMeterHUDIsVisible(void) {
    return mgPerfHUDWindow != nil;
}

void MGPerfMeterSetHUDVisible(BOOL visible) {
    dispatch_block_t work = ^{
        if (!visible) {
            MGPerfTeardownHUD();
            return;
        }
        if (mgPerfHUDWindow)
            return;
        UIWindowScene *scene = (UIWindowScene *)MGPerfKeyWindow().windowScene;
        if (!scene) {
            MGWarnLog(@"Perf", @"No window scene yet; HUD not shown");
            return;
        }
        mgPerfHUDWindow = [[MGPerfHUDWindow alloc] initWithWindowScene:scene];
        mgPerfHUDWindow.windowLevel = UIWindowLevelAlert + 200.0;
        mgPerfHUDWindow.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        mgPerfHUDWindow.layer.cornerRadius = 8;
        mgPerfHUDWindow.layer.masksToBounds = YES;
        mgPerfHUDWindow.rootViewController = [UIViewController new];

        mgPerfHUDLabel = [UILabel new];
        mgPerfHUDLabel.numberOfLines = 0;
        [MGFont apply:[MGFont monospacedDigitFontForStyle:MGFontStyleBadge weight:UIFontWeightMedium] to:mgPerfHUDLabel];
        mgPerfHUDLabel.textColor = UIColor.whiteColor;
        [mgPerfHUDWindow.rootViewController.view addSubview:mgPerfHUDLabel];
        mgPerfHUDWindow.hidden = NO;

        MGPerfUpdateHUD();
        mgPerfHUDTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                          repeats:YES
                                                            block:^(__unused NSTimer *timer) {
                                                                MGPerfUpdateHUD();
                                                            }];
    };
    if (NSThread.isMainThread)
        work();
    else
        dispatch_async(dispatch_get_main_queue(), work);
}

// MARK: - Lifecycle

BOOL MGPerfMeterIsEnabled(void) {
    return mgPerfEnabled;
}

void MGPerfMeterSetEnabled(BOOL enabled) {
    if (enabled == mgPerfEnabled)
        return;
    mgPerfEnabled = enabled;

    if (!enabled) {
        if (mgPerfTimer)
            dispatch_source_cancel(mgPerfTimer);
        mgPerfTimer = nil;
        MGPerfMeterSetHUDVisible(NO);
        MGLog(@"Perf", @"Meter stopped. %@", MGPerfMeterSummary());
        return;
    }

    MGPerfMeterReset();

    // Hold a send right to the main thread so stalls can be sampled from the
    // timer queue. Taken once; the meter outlives the app's main thread only at
    // termination.
    if (mgPerfMainThread == MACH_PORT_NULL) {
        dispatch_block_t capture = ^{
            mgPerfMainThread = mach_thread_self();
        };
        if (NSThread.isMainThread)
            capture();
        else
            dispatch_sync(dispatch_get_main_queue(), capture);
    }

    dispatch_queue_t queue = dispatch_queue_create("com.martygram.perfmeter", DISPATCH_QUEUE_SERIAL);
    mgPerfTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(mgPerfTimer,
                              dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(kMGPerfPingInterval * NSEC_PER_SEC),
                              (uint64_t)(0.004 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(mgPerfTimer, ^{
        // Only one ping in flight: while the main thread is blocked the timer
        // keeps firing, and queueing more pings would count the same stall
        // several times over.
        if (mgPerfPingInFlight) {
            // The ping is overdue, so the main thread is stuck right now - the
            // one moment its stack is worth reading. Once per stall.
            if (!mgPerfSampledThisStall &&
                CACurrentMediaTime() - mgPerfPingSentAt > kMGPerfStallSampleThreshold) {
                mgPerfSampledThisStall = YES;
                MGPerfSampleStalledMainThread();
            }
            return;
        }
        mgPerfPingInFlight = YES;
        mgPerfSampledThisStall = NO;
        CFTimeInterval sentAt = CACurrentMediaTime();
        mgPerfPingSentAt = sentAt;
        dispatch_async(dispatch_get_main_queue(), ^{
            MGPerfRecordLatency(CACurrentMediaTime() - sentAt);
            mgPerfPingInFlight = NO;
        });
    });
    dispatch_resume(mgPerfTimer);
    MGLog(@"Perf", @"Meter started");
}

void MGPerfMeterStartIfEnabled(void) {
    if (![MGUtils getBoolPref:kMGPerfMeterEnabledKey])
        return;
    MGPerfMeterSetEnabled(YES);
    if ([MGUtils getBoolPref:kMGPerfMeterHUDKey])
        MGPerfMeterSetHUDVisible(YES);
}

void MGPerfMeterReset(void) {
    dispatch_block_t work = ^{
        mgPerfWindowStart = CACurrentMediaTime();
        mgPerfBlocked = 0;
        mgPerfWorst = 0;
        mgPerfStalls = 0;
        mgPerfLongStalls = 0;
        mgPerfSamples = 0;
        mgPerfRecent = [NSMutableArray array];
        mgPerfLastAutoLog = mgPerfWindowStart;
        os_unfair_lock_lock(&mgPerfCounterLock);
        mgPerfCounters = [NSMutableDictionary dictionary];
        mgPerfScopeTime = [NSMutableDictionary dictionary];
        mgPerfScopeCalls = [NSMutableDictionary dictionary];
        mgPerfStallStacks = [NSMutableDictionary dictionary];
        os_unfair_lock_unlock(&mgPerfCounterLock);
    };
    if (NSThread.isMainThread)
        work();
    else
        dispatch_sync(dispatch_get_main_queue(), work);
}

// MARK: - Reporting

NSDictionary *MGPerfMeterSnapshot(void) {
    CFTimeInterval elapsed = MAX(CACurrentMediaTime() - mgPerfWindowStart, 0.001);
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithDictionary:@{
        @"elapsed" : @(elapsed),
        @"blockedMs" : @(mgPerfBlocked * 1000.0),
        @"blockedPercent" : @(mgPerfBlocked / elapsed * 100.0),
        @"worstMs" : @(mgPerfWorst * 1000.0),
        @"stalls" : @(mgPerfStalls),
        @"longStalls" : @(mgPerfLongStalls),
        @"samples" : @(mgPerfSamples),
    }];
    [snapshot addEntriesFromDictionary:MGPerfHierarchySnapshot()];

    os_unfair_lock_lock(&mgPerfCounterLock);
    snapshot[@"counters"] = [mgPerfCounters copy] ?: @{};
    snapshot[@"scopeTime"] = [mgPerfScopeTime copy] ?: @{};
    snapshot[@"scopeCalls"] = [mgPerfScopeCalls copy] ?: @{};
    os_unfair_lock_unlock(&mgPerfCounterLock);
    return snapshot;
}

// Scope names ordered by total time spent inside them, worst first.
static NSArray<NSString *> *MGPerfScopeNamesByCost(NSDictionary *scopeTime) {
    return [scopeTime keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [b compare:a];
    }];
}

NSString *MGPerfMeterSummary(void) {
    if (!mgPerfEnabled)
        return MGL(@"MENU_OFF");
    NSDictionary *snapshot = MGPerfMeterSnapshot();
    return [NSString stringWithFormat:@"%.1fs blocked over %.0fs (%.1f%%), worst %.0fms",
                                      [snapshot[@"blockedMs"] doubleValue] / 1000.0,
                                      [snapshot[@"elapsed"] doubleValue],
                                      [snapshot[@"blockedPercent"] doubleValue],
                                      [snapshot[@"worstMs"] doubleValue]];
}

NSString *MGPerfMeterWorstScopeSummary(void) {
    os_unfair_lock_lock(&mgPerfCounterLock);
    NSDictionary *scopeTime = [mgPerfScopeTime copy];
    NSDictionary *scopeCalls = [mgPerfScopeCalls copy];
    os_unfair_lock_unlock(&mgPerfCounterLock);

    NSString *worst = MGPerfScopeNamesByCost(scopeTime).firstObject;
    if (!worst)
        return mgPerfEnabled ? @"Nothing recorded yet" : @"Off";
    return [NSString stringWithFormat:@"%@ - %.1fs over %@ calls",
                                      worst,
                                      [scopeTime[worst] doubleValue],
                                      scopeCalls[worst]];
}

static NSString *MGPerfDeviceMachine(void) {
    struct utsname systemInfo;
    if (uname(&systemInfo) != 0)
        return UIDevice.currentDevice.model ?: @"unknown";
    return [NSString stringWithUTF8String:systemInfo.machine] ?: UIDevice.currentDevice.model ?: @"unknown";
}

static NSString *MGPerfReportTimestamp(void) {
    NSISO8601DateFormatter *formatter = [[NSISO8601DateFormatter alloc] init];
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime |
                              NSISO8601DateFormatWithFractionalSeconds;
    return [formatter stringFromDate:[NSDate date]] ?: @"unknown";
}

NSString *MGPerfMeterTextReport(void) {
    NSDictionary *snapshot = MGPerfMeterSnapshot();
    NSDictionary *scopeTime = snapshot[@"scopeTime"] ?: @{};
    NSDictionary *scopeCalls = snapshot[@"scopeCalls"] ?: @{};
    NSDictionary *counters = snapshot[@"counters"] ?: @{};

    os_unfair_lock_lock(&mgPerfCounterLock);
    NSDictionary *stacks = [mgPerfStallStacks copy] ?: @{};
    os_unfair_lock_unlock(&mgPerfCounterLock);

    NSDictionary *appInfo = NSBundle.mainBundle.infoDictionary ?: @{};
    NSString *instagramVersion = [MGUtils IGVersionString] ?: @"unknown";
    NSString *instagramBuild = [appInfo[@"CFBundleVersion"] description] ?: @"unknown";
    UIDevice *device = UIDevice.currentDevice;

    NSMutableString *report = [NSMutableString string];
    [report appendString:@"MartyGram Performance Report\n"];
    [report appendFormat:@"Generated: %@\n", MGPerfReportTimestamp()];
    [report appendFormat:@"MartyGram: %@ (developer diagnostics)\n", MGVersionString ?: @"unknown"];
    [report appendFormat:@"Instagram: %@ (%@)\n", instagramVersion, instagramBuild];
    [report appendFormat:@"OS: %@ %@\n", device.systemName ?: @"iOS", device.systemVersion ?: @"unknown"];
    [report appendFormat:@"Device: %@\n", MGPerfDeviceMachine()];
    [report appendString:@"Privacy: no usernames, account identifiers, or media URLs are included.\n\n"];

    [report appendString:@"Measurement\n"];
    [report appendFormat:@"Elapsed: %.3fs\n", [snapshot[@"elapsed"] doubleValue]];
    [report appendFormat:@"Blocked: %.3fs (%.2f%%)\n",
                         [snapshot[@"blockedMs"] doubleValue] / 1000.0,
                         [snapshot[@"blockedPercent"] doubleValue]];
    [report appendFormat:@"Worst stall: %.0fms\n", [snapshot[@"worstMs"] doubleValue]];
    [report appendFormat:@"Stalls: %@\n", snapshot[@"stalls"] ?: @0];
    [report appendFormat:@"Long stalls: %@\n", snapshot[@"longStalls"] ?: @0];
    [report appendFormat:@"Samples: %@\n\n", snapshot[@"samples"] ?: @0];

    [report appendString:@"UI hierarchy\n"];
    [report appendFormat:@"Windows: %@\n", snapshot[@"windows"] ?: @0];
    [report appendFormat:@"View controllers: %@\n", snapshot[@"viewControllers"] ?: @0];
    [report appendFormat:@"Views: %@\n", snapshot[@"views"] ?: @0];
    [report appendFormat:@"Gesture recognizers: %@\n", snapshot[@"gestureRecognizers"] ?: @0];
    [report appendFormat:@"Deepest navigation stack: %@\n\n", snapshot[@"deepestNavStack"] ?: @0];

    [report appendString:@"Timed scopes\n"];
    NSArray<NSString *> *rankedScopes = MGPerfScopeNamesByCost(scopeTime);
    if (rankedScopes.count == 0) {
        [report appendString:@"(none)\n"];
    } else {
        for (NSString *key in rankedScopes) {
            double seconds = [scopeTime[key] doubleValue];
            NSInteger calls = [scopeCalls[key] integerValue];
            [report appendFormat:@"%@ | %.3fs total | %ld calls | %.3fms average\n",
                                 key,
                                 seconds,
                                 (long)calls,
                                 calls > 0 ? seconds * 1000.0 / calls : 0.0];
        }
    }

    [report appendString:@"\nCounters\n"];
    NSArray<NSString *> *rankedCounters =
        [counters keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [b compare:a];
        }];
    if (rankedCounters.count == 0) {
        [report appendString:@"(none)\n"];
    } else {
        for (NSString *key in rankedCounters)
            [report appendFormat:@"%@ = %@\n", key, counters[key]];
    }

    [report appendString:@"\nSampled main-thread freeze stacks\n"];
    NSArray<NSString *> *rankedStacks =
        [stacks keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [b compare:a];
        }];
    if (rankedStacks.count == 0) {
        [report appendString:@"(none captured)\n"];
    } else {
        NSUInteger shown = 0;
        for (NSString *stack in rankedStacks) {
            if (shown++ >= 5)
                break;
            [report appendFormat:@"x%@ %@\n", stacks[stack], stack];
        }
    }
    return report;
}

void MGPerfMeterLogSnapshot(NSString *label) {
    NSDictionary *snapshot = MGPerfMeterSnapshot();
    MGLog(@"Perf", @"[%@] %@ | vc=%@ views=%@ gestures=%@ deepestStack=%@ windows=%@ stalls=%@ long=%@",
           label ?: @"snapshot",
           MGPerfMeterSummary(),
           snapshot[@"viewControllers"],
           snapshot[@"views"],
           snapshot[@"gestureRecognizers"],
           snapshot[@"deepestNavStack"],
           snapshot[@"windows"],
           snapshot[@"stalls"],
           snapshot[@"longStalls"]);
    NSDictionary *scopeTime = snapshot[@"scopeTime"];
    NSDictionary *scopeCalls = snapshot[@"scopeCalls"];
    CFTimeInterval elapsed = [snapshot[@"elapsed"] doubleValue];
    for (NSString *key in MGPerfScopeNamesByCost(scopeTime)) {
        double seconds = [scopeTime[key] doubleValue];
        NSInteger calls = [scopeCalls[key] integerValue];
        NSMutableString *paddedKey = [key mutableCopy];
        while (paddedKey.length < 38)
            [paddedKey appendString:@" "];
        MGLog(@"Perf", @"  cost %@ %7.0fms  %6ld calls  %6.3fms avg  %4.1f%% of wall",
               paddedKey,
               seconds * 1000.0,
               (long)calls,
               calls > 0 ? seconds * 1000.0 / calls : 0.0,
               elapsed > 0 ? seconds / elapsed * 100.0 : 0.0);
    }

    NSDictionary *counters = snapshot[@"counters"];
    for (NSString *key in [counters keysSortedByValueUsingSelector:@selector(compare:)].reverseObjectEnumerator)
        MGLog(@"Perf", @"  counter %@ = %@", key, counters[key]);

    // The freeze stacks, most frequent first. Frames prefixed with * are ours.
    os_unfair_lock_lock(&mgPerfCounterLock);
    NSDictionary *stacks = [mgPerfStallStacks copy] ?: @{};
    os_unfair_lock_unlock(&mgPerfCounterLock);
    NSArray<NSString *> *ranked =
        [stacks keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [b compare:a];
        }];
    NSUInteger shown = 0;
    for (NSString *stack in ranked) {
        if (shown++ >= 5)
            break;
        MGLog(@"Perf", @"  stall x%@ %@", stacks[stack], stack);
    }
}

// MARK: - Counters

void MGPerfMeterCountBy(NSString *key, NSInteger amount) {
    if (!mgPerfEnabled || key.length == 0)
        return;
    os_unfair_lock_lock(&mgPerfCounterLock);
    if (!mgPerfCounters)
        mgPerfCounters = [NSMutableDictionary dictionary];
    mgPerfCounters[key] = @(mgPerfCounters[key].integerValue + amount);
    os_unfair_lock_unlock(&mgPerfCounterLock);
}

void MGPerfMeterCount(NSString *key) {
    MGPerfMeterCountBy(key, 1);
}

// MARK: - Scopes

MGPerfScope MGPerfScopeBegin(NSString *key) {
    // A disabled meter must cost a branch and nothing else: these sit in layout
    // paths that run every frame.
    if (!mgPerfEnabled || key.length == 0)
        return (MGPerfScope){.key = nil, .start = 0};
    return (MGPerfScope){.key = key, .start = CACurrentMediaTime()};
}

void MGPerfScopeEnd(MGPerfScope *scope) {
    if (!scope || !scope->key)
        return;
    CFTimeInterval elapsed = CACurrentMediaTime() - scope->start;
    NSString *key = scope->key;
    scope->key = nil;

    os_unfair_lock_lock(&mgPerfCounterLock);
    if (!mgPerfScopeTime) {
        mgPerfScopeTime = [NSMutableDictionary dictionary];
        mgPerfScopeCalls = [NSMutableDictionary dictionary];
    }
    mgPerfScopeTime[key] = @(mgPerfScopeTime[key].doubleValue + elapsed);
    mgPerfScopeCalls[key] = @(mgPerfScopeCalls[key].integerValue + 1);
    os_unfair_lock_unlock(&mgPerfCounterLock);
}

#endif // MG_DEV
