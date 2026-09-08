#import "MGHookBisect.h"

#if MG_DEV

#import "../Utils.h"

// One bool per installer. The `tools_bisect_` prefix is registered as a global
// key (see MGPrefIsGlobalKey), because a bisect must mean the same thing on
// every account and must resolve during the early-launch window, before the
// session PK exists.
static NSString *const kMGHookBisectKeyPrefix = @"tools_bisect_skip_";

static NSString *const kMGHookBisectUngroupedSurface = @"Launch";

// Skipping these would strand the user in a bisect round with no way back into
// MartyGram Settings: navigation owns the tab surfaces and the shortcut owns the
// long-press that opens Settings.
static NSSet<NSString *> *MGHookBisectEssentialInstallers(void) {
    static NSSet<NSString *> *essential;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        essential = [NSSet setWithArray:@[
            @"MGInstallNavigationHooksIfNeeded",
            @"MGInstallSettingsShortcutsHooksIfNeeded",
        ]];
    });
    return essential;
}

BOOL MGHookBisectInstallerIsEssential(NSString *installerName) {
    return [MGHookBisectEssentialInstallers() containsObject:installerName ?: @""];
}

NSString *MGHookBisectSkipKey(NSString *installerName) {
    return [kMGHookBisectKeyPrefix stringByAppendingString:installerName ?: @""];
}

// MARK: - Session registry

// Installer names in the order MG_INSTALL first reached them, plus the surface
// that was installing at the time. Mutated only from the main thread (hook
// installation is staged on main from AppBootstrap), read from the Settings UI.
static NSMutableArray<NSString *> *MGHookBisectOrder(void) {
    static NSMutableArray<NSString *> *order;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        order = [NSMutableArray array];
    });
    return order;
}

static NSMutableDictionary<NSString *, NSString *> *MGHookBisectSurfaceForInstaller(void) {
    static NSMutableDictionary<NSString *, NSString *> *surfaces;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        surfaces = [NSMutableDictionary dictionary];
    });
    return surfaces;
}

static NSString *mgHookBisectCurrentSurface = nil;

void MGHookBisectSetCurrentSurface(NSString *surface) {
    mgHookBisectCurrentSurface = surface.length > 0 ? [surface copy] : nil;
}

BOOL MGHookBisectInstallerIsSkipped(NSString *installerName) {
    if (installerName.length == 0 || MGHookBisectInstallerIsEssential(installerName))
        return NO;
    return [MGUtils getBoolPref:MGHookBisectSkipKey(installerName)];
}

void MGHookBisectSetInstaller(NSString *installerName, BOOL skipped) {
    if (installerName.length == 0 || MGHookBisectInstallerIsEssential(installerName))
        return;
    MGPreferenceSetObject(@(skipped), MGHookBisectSkipKey(installerName));
}

BOOL MGHookBisectShouldSkipInstaller(const char *installerName) {
    if (installerName == NULL)
        return NO;
    NSString *name = @(installerName);

    NSMutableDictionary<NSString *, NSString *> *surfaces = MGHookBisectSurfaceForInstaller();
    if (!surfaces[name]) {
        surfaces[name] = mgHookBisectCurrentSurface ?: kMGHookBisectUngroupedSurface;
        [MGHookBisectOrder() addObject:name];
    }

    if (!MGHookBisectInstallerIsSkipped(name))
        return NO;

    MGLog(@"Bisect", @"Skipping installer %@ (surface=%@)", name, surfaces[name]);
    return YES;
}

NSArray<NSDictionary *> *MGHookBisectRegisteredGroups(void) {
    NSMutableArray<NSDictionary *> *groups = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *bySurface = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, NSString *> *surfaces = MGHookBisectSurfaceForInstaller();

    for (NSString *name in MGHookBisectOrder()) {
        NSString *surface = surfaces[name] ?: kMGHookBisectUngroupedSurface;
        NSMutableArray<NSString *> *bucket = bySurface[surface];
        if (!bucket) {
            bucket = [NSMutableArray array];
            bySurface[surface] = bucket;
            // Groups follow first-registration order, which is install order:
            // Launch, then whichever surface timer fired first.
            [groups addObject:@{@"surface" : surface, @"installers" : bucket}];
        }
        [bucket addObject:name];
    }
    return groups;
}

// MARK: - Bulk operations

static NSArray<NSString *> *MGHookBisectCandidates(void) {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSString *name in MGHookBisectOrder()) {
        if (!MGHookBisectInstallerIsEssential(name))
            [candidates addObject:name];
    }
    return candidates;
}

NSUInteger MGHookBisectSkippedCount(void) {
    NSUInteger count = 0;
    for (NSString *name in MGHookBisectCandidates()) {
        if (MGHookBisectInstallerIsSkipped(name))
            count++;
    }
    return count;
}

NSUInteger MGHookBisectRegisteredInstallerCount(void) {
    return MGHookBisectCandidates().count;
}

void MGHookBisectSetAll(BOOL skipped) {
    for (NSString *name in MGHookBisectCandidates()) {
        MGHookBisectSetInstaller(name, skipped);
    }
    MGLog(@"Bisect", @"%@ all installers", skipped ? @"Skipped" : @"Restored");
}

NSUInteger MGHookBisectSkipHalfOfRemaining(void) {
    NSMutableArray<NSString *> *remaining = [NSMutableArray array];
    for (NSString *name in MGHookBisectCandidates()) {
        if (!MGHookBisectInstallerIsSkipped(name))
            [remaining addObject:name];
    }
    if (remaining.count < 2)
        return 0;

    NSUInteger half = remaining.count / 2;
    for (NSUInteger i = 0; i < half; i++) {
        MGHookBisectSetInstaller(remaining[i], YES);
    }
    MGLog(@"Bisect", @"Skipped %lu of %lu remaining installers",
           (unsigned long)half, (unsigned long)remaining.count);
    return half;
}

// MARK: - Display

NSString *MGHookBisectDisplayName(NSString *installerName) {
    NSString *name = installerName ?: @"";
    if ([name hasPrefix:@"MGInstall"])
        name = [name substringFromIndex:@"MGInstall".length];
    for (NSString *suffix in @[ @"HooksIfEnabled", @"HooksIfNeeded", @"HooksNow", @"Hooks", @"HookIfNeeded", @"Hook" ]) {
        if ([name hasSuffix:suffix]) {
            name = [name substringToIndex:name.length - suffix.length];
            break;
        }
    }
    return name.length > 0 ? name : (installerName ?: @"");
}

#endif // MG_DEV
