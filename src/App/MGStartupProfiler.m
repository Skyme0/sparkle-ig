#import "MGStartupProfiler.h"
#import "../Utils.h"

#if STARTUP_PROFILING

#import <CoreFoundation/CoreFoundation.h>

static CFAbsoluteTime sMGStartupStartTime;

static BOOL MGStartupProfilingEnabled(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id override = [defaults objectForKey:@"app_startup_profiling"];
    return override == nil || [defaults boolForKey:@"app_startup_profiling"];
}

__attribute__((constructor)) static void MGStartupProfilerConstructor(void) {
    sMGStartupStartTime = CFAbsoluteTimeGetCurrent();
    if (MGStartupProfilingEnabled()) {
        MGLog(@"General", @"[MartyGram][startup] +0.000s constructor entry");
    }
}

void MGStartupMark(NSString *event) {
    if (!MGStartupProfilingEnabled()) {
        return;
    }

    if (sMGStartupStartTime <= 0.0) {
        sMGStartupStartTime = CFAbsoluteTimeGetCurrent();
    }

    NSTimeInterval elapsed = CFAbsoluteTimeGetCurrent() - sMGStartupStartTime;
    MGLog(@"General", @"[MartyGram][startup] +%.3fs %@", elapsed, event ?: @"mark");
}

#endif
