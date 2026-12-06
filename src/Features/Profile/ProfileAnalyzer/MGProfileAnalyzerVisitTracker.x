// Records IGProfileViewController visits when profile_analyzer_track_visits is on.

#import "../../../Utils.h"
#import "MGProfileAnalyzerModels.h"
#import "MGProfileAnalyzerStorage.h"

// 30s per-pk debounce so back-and-forth navigation doesn't inflate the count.
static NSMutableDictionary<NSString *, NSDate *> *mgPAVisitDebounce(void) {
    static NSMutableDictionary *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = [NSMutableDictionary dictionary];
    });
    return m;
}

%group MGProfileAnalyzerVisitHooks

%hook IGProfileViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;

    if (![MGUtils getBoolPref:@"profile_analyzer_track_visits"])
        return;

    id igUser = nil;
    @try {
        igUser = [(id)self valueForKey:@"user"];
    } @catch (__unused NSException *e) {
    }
    if (!igUser)
        return;

    MGProfileAnalyzerUser *user = [MGProfileAnalyzerUser userFromIGUserObject:igUser];
    if (!user.pk.length)
        return;
    // Skip when fieldCache hasn't loaded yet — the next viewDidAppear catches it.
    if (!user.username.length)
        return;

    NSString *selfPK = [MGUtils currentUserPK];
    if (selfPK.length && [user.pk isEqualToString:selfPK])
        return; // ignore own profile

    NSMutableDictionary *deb = mgPAVisitDebounce();
    NSString *key = [NSString stringWithFormat:@"%@>%@", selfPK ?: @"anon", user.pk];
    NSDate *last = deb[key];
    if (last && [[NSDate date] timeIntervalSinceDate:last] < 30.0)
        return;
    deb[key] = [NSDate date];

    [MGProfileAnalyzerStorage recordVisitForUser:user forUserPK:selfPK];
}

%end

%end

void MGInstallProfileAnalyzerVisitTrackerHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"profile_analyzer_track_visits"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGProfileAnalyzerVisitHooks);
    });
}
