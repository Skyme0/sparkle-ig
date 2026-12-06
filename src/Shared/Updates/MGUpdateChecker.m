//  MGUpdateChecker.m

#import "MGUpdateChecker.h"
#import <dlfcn.h>

#import "MGStrings.h"
#import "MGUpdateSheetViewController.h"
#import "../../Settings/MGSetting.h"
#import "../../Tweak.h"
#import "../../Utils.h"

NSNotificationName const MGUpdateCheckerStateDidChangeNotification = @"MGUpdateCheckerStateDidChangeNotification";

static NSString *const kMGLastCheckKey = @"app_update_last_check";
// Separate from the last SUCCESSFUL check, so a device with no network tries once an hour rather
// than on every launch, while a good check waits the full interval.
static NSString *const kMGLastAttemptKey = @"app_update_last_attempt";
static NSString *const kMGLatestVersionKey = @"app_update_latest_version";
// The release links the last `latest.json` named, for the update action between requests.
static NSString *const kMGLatestFeedKey = @"app_update_latest_feed";
static NSString *const kMGSkippedVersionKey = @"app_update_skipped_version";
#if MG_DEV
static NSString *const kMGDevInstalledVersionKey = @"app_update_dev_installed_version";
static NSString *const kMGDevFeedURLKey = @"app_update_dev_feed_url";
#endif

static NSString *const kMGRepoBaseURL = @"https://efibalogh.github.io/martygram-ig/";
static NSString *const kMGPackageIdentifier = @"com.martygram.martygram";
static NSString *const kMGSideloadUpdateURL = @"https://t.me/martygram_ig";

static const NSTimeInterval kMGCheckInterval = 6 * 60 * 60;
static const NSTimeInterval kMGRetryInterval = 60 * 60;
// Held off the first moments of launch: nothing about this is urgent, and a sheet over a feed
// that is still loading reads as part of the launch going wrong.
static const NSTimeInterval kMGLaunchDelay = 4.0;
// While something else is presented (a story, a share sheet, What's New), the prompt waits for
// it to close, polling this often, and gives up for this launch after the last attempt.
static const NSTimeInterval kMGPromptRetryInterval = 5.0;
static const NSInteger kMGPromptMaxAttempts = 24;
static const NSUInteger kMGMaxFeedBytes = 64 * 1024;

typedef void (^MGUpdateFetchCompletion)(NSString *_Nullable latestVersion, NSDictionary *_Nullable feed);

// Main-thread only. Callers that arrive while a request is in flight wait for its answer.
static BOOL sMGChecking = NO;
static BOOL sMGLastCheckFailed = NO;
static BOOL sMGPromptedThisLaunch = NO;
static NSMutableArray<void (^)(BOOL)> *sMGPendingCompletions = nil;

@implementation MGUpdateChecker

#pragma mark - Versions

+ (NSArray<NSNumber *> *)componentsOfVersion:(NSString *)version {
    NSString *trimmed = [version ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([trimmed hasPrefix:@"v"] || [trimmed hasPrefix:@"V"])
        trimmed = [trimmed substringFromIndex:1];
    NSMutableArray<NSNumber *> *components = [NSMutableArray array];
    for (NSString *part in [trimmed componentsSeparatedByString:@"."]) {
        NSScanner *scanner = [NSScanner scannerWithString:part];
        NSInteger value = 0;
        if (![scanner scanInteger:&value] || value < 0)
            break;
        [components addObject:@(value)];
        if (!scanner.isAtEnd)
            break;  // "2-beta": the numeric part counts, the rest ends the version
    }
    return components;
}

+ (NSComparisonResult)compareVersion:(NSString *)lhs toVersion:(NSString *)rhs {
    NSArray<NSNumber *> *a = [self componentsOfVersion:lhs];
    NSArray<NSNumber *> *b = [self componentsOfVersion:rhs];
    NSUInteger count = MAX(a.count, b.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger x = i < a.count ? a[i].integerValue : 0;
        NSInteger y = i < b.count ? b[i].integerValue : 0;
        if (x != y)
            return x < y ? NSOrderedAscending : NSOrderedDescending;
    }
    return NSOrderedSame;
}

+ (NSString *)normalizedVersion:(NSString *)version {
    NSArray<NSNumber *> *components = [self componentsOfVersion:version];
    return components.count ? [components componentsJoinedByString:@"."] : nil;
}

+ (NSString *)displayVersion:(NSString *)version {
    NSString *normalized = [self normalizedVersion:version];
    return normalized ? [@"v" stringByAppendingString:normalized] : (version ?: @"");
}

+ (NSString *)installedVersion {
#if MG_DEV
    NSString *fake = [MGUtils getStringPref:kMGDevInstalledVersionKey];
    if ([self normalizedVersion:fake])
        return fake;
#endif
    return MGVersionString;
}

+ (nullable NSString *)latestKnownVersion {
    NSString *latest = [NSUserDefaults.standardUserDefaults stringForKey:kMGLatestVersionKey];
    return latest.length ? latest : nil;
}

+ (BOOL)updateAvailable {
    NSString *latest = [self latestKnownVersion];
    return latest && [self compareVersion:latest toVersion:[self installedVersion]] == NSOrderedDescending;
}

+ (BOOL)isChecking {
    return sMGChecking;
}

+ (BOOL)lastCheckFailed {
    return sMGLastCheckFailed;
}

+ (BOOL)latestIsSkipped {
    NSString *latest = [self latestKnownVersion];
    NSString *skipped = [NSUserDefaults.standardUserDefaults stringForKey:kMGSkippedVersionKey];
    return latest && skipped && [self compareVersion:skipped toVersion:latest] == NSOrderedSame;
}

+ (void)skipLatestVersion {
    NSString *latest = [self latestKnownVersion];
    if (latest)
        [NSUserDefaults.standardUserDefaults setObject:latest forKey:kMGSkippedVersionKey];
}

+ (NSURL *)changelogURL {
    return [NSURL URLWithString:[kMGRepoBaseURL stringByAppendingString:@"changelog.html"]];
}

#pragma mark - Feed

+ (NSArray<NSURL *> *)feedURLs {
#if MG_DEV
    NSString *override = [MGUtils getStringPref:kMGDevFeedURLKey];
    NSURL *overrideURL = override.length ? [NSURL URLWithString:override] : nil;
    if (overrideURL.host.length && ([overrideURL.scheme isEqualToString:@"https"] || [overrideURL.scheme isEqualToString:@"http"]))
        return @[ overrideURL ];
#endif
    return @[
        [NSURL URLWithString:[kMGRepoBaseURL stringByAppendingString:@"latest.json"]],
        [NSURL URLWithString:[kMGRepoBaseURL stringByAppendingString:@"Packages"]],
    ];
}

/// `latest.json` is `{"version": "1.5.2", ...}`; a `Packages` index carries one `Version:` line per
/// architecture, of which the highest wins.
+ (nullable NSString *)versionFromFeedData:(NSData *)data feed:(NSDictionary **)feedOut {
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if ([root isKindOfClass:[NSDictionary class]]) {
        id version = ((NSDictionary *)root)[@"version"];
        NSString *normalized = [version isKindOfClass:[NSString class]] ? [self normalizedVersion:version] : nil;
        if (normalized && feedOut)
            *feedOut = root;
        return normalized;
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *best = nil;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"Version:"])
            continue;
        NSString *candidate = [self normalizedVersion:[line substringFromIndex:8]];
        if (candidate && (!best || [self compareVersion:candidate toVersion:best] == NSOrderedDescending))
            best = candidate;
    }
    return best;
}

/// Keeps only what the update action reads, with the types it expects, so a malformed feed cannot
/// break the stored defaults.
+ (NSDictionary *)storableFeedFromFeed:(NSDictionary *)feed {
    NSMutableDictionary *stored = [NSMutableDictionary dictionary];
    for (NSString *key in @[ @"jailbreakURL", @"sideloadURL" ]) {
        if ([feed[key] isKindOfClass:[NSString class]])
            stored[key] = feed[key];
    }
    return stored;
}

+ (NSDictionary *)storedFeed {
    id feed = [NSUserDefaults.standardUserDefaults objectForKey:kMGLatestFeedKey];
    return [feed isKindOfClass:[NSDictionary class]] ? feed : @{};
}

+ (void)fetchURLs:(NSArray<NSURL *> *)urls session:(NSURLSession *)session completion:(MGUpdateFetchCompletion)completion {
    if (urls.count == 0) {
        completion(nil, nil);
        return;
    }
    NSURL *url = urls.firstObject;
    NSArray<NSURL *> *rest = [urls subarrayWithRange:NSMakeRange(1, urls.count - 1)];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:[NSString stringWithFormat:@"MartyGram/%@", MGVersionString] forHTTPHeaderField:@"User-Agent"];
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        BOOL ok = !error && data.length > 0 && data.length <= kMGMaxFeedBytes && (!http || (http.statusCode >= 200 && http.statusCode < 300));
        NSDictionary *feed = nil;
        NSString *version = ok ? [self versionFromFeedData:data feed:&feed] : nil;
        if (version) {
            completion(version, feed);
            return;
        }
        MGLog(@"Update", @"No version from %@ (%@)", url.lastPathComponent, error.localizedDescription ?: @(http.statusCode));
        [self fetchURLs:rest session:session completion:completion];
    }] resume];
}

+ (void)fetchFeedWithSession:(NSURLSession *)session completion:(MGUpdateFetchCompletion)completion {
#if MG_DEV
    // The dev feed field also takes the feed itself, pasted as JSON, so the sheet can be tried
    // without hosting a file anywhere.
    NSString *override = [[MGUtils getStringPref:kMGDevFeedURLKey] ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([override hasPrefix:@"{"]) {
        // Smart punctuation turns typed quotes curly, which JSON rejects.
        for (NSString *curly in @[ @"\u201C", @"\u201D", @"\u201E" ])
            override = [override stringByReplacingOccurrencesOfString:curly withString:@"\""];
        NSDictionary *feed = nil;
        NSString *version = [self versionFromFeedData:[override dataUsingEncoding:NSUTF8StringEncoding] feed:&feed];
        if (!version)
            MGLog(@"Update", @"Dev feed JSON has no usable version");
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            completion(version, feed);
        });
        return;
    }
#endif
    [self fetchURLs:[self feedURLs] session:session completion:completion];
}

+ (void)fetchLatestWithCompletion:(void (^)(BOOL success))completion {
    if (!sMGPendingCompletions)
        sMGPendingCompletions = [NSMutableArray array];
    [sMGPendingCompletions addObject:[completion copy]];
    if (sMGChecking)
        return;
    sMGChecking = YES;
    [self postStateChange];
    [NSUserDefaults.standardUserDefaults setDouble:NSDate.date.timeIntervalSince1970 forKey:kMGLastAttemptKey];

    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 12.0;
    configuration.timeoutIntervalForResource = 20.0;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    [self fetchFeedWithSession:session completion:^(NSString *version, NSDictionary *feed) {
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            sMGChecking = NO;
            sMGLastCheckFailed = (version == nil);
            if (version) {
                NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
                [defaults setObject:version forKey:kMGLatestVersionKey];
                [defaults setDouble:NSDate.date.timeIntervalSince1970 forKey:kMGLastCheckKey];
                // A Packages answer has no feed; drop the previous release's links with it.
                [defaults setObject:[self storableFeedFromFeed:feed ?: @{}] forKey:kMGLatestFeedKey];
                MGLog(@"Update", @"Latest %@, installed %@", version, [self installedVersion]);
            }
            [self postStateChange];
            NSArray<void (^)(BOOL)> *completions = [sMGPendingCompletions copy];
            [sMGPendingCompletions removeAllObjects];
            for (void (^pending)(BOOL) in completions)
                pending(version != nil);
        });
    }];
}

+ (void)postStateChange {
    dispatch_block_t post = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:MGUpdateCheckerStateDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:MGSettingAccessoryTextDidChangeNotification object:nil];
    };
    if (NSThread.isMainThread)
        post();
    else
        dispatch_async(dispatch_get_main_queue(), post);
}

#pragma mark - Checks

+ (BOOL)fetchIsDue {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval lastCheck = [defaults doubleForKey:kMGLastCheckKey];
    NSTimeInterval lastAttempt = [defaults doubleForKey:kMGLastAttemptKey];
    if (lastCheck > 0 && now - lastCheck < kMGCheckInterval)
        return NO;
    if (lastAttempt > 0 && now - lastAttempt < kMGRetryInterval)
        return NO;
    return YES;
}

+ (void)scheduleLaunchCheck {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGLaunchDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![self fetchIsDue]) {
            [self promptOnLaunchAttempt:0];
            return;
        }
        // A failed refresh still prompts for the update already known.
        [self fetchLatestWithCompletion:^(__unused BOOL success) {
            [self promptOnLaunchAttempt:0];
        }];
    });
}

+ (void)promptOnLaunchAttempt:(NSInteger)attempt {
    if (sMGPromptedThisLaunch || ![self updateAvailable] || [self latestIsSkipped])
        return;
    UIViewController *top = topMostController();
    BOOL busy = UIApplication.sharedApplication.applicationState != UIApplicationStateActive || !top || top.presentingViewController != nil;
    if (busy) {
        if (attempt + 1 >= kMGPromptMaxAttempts)
            return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGPromptRetryInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self promptOnLaunchAttempt:attempt + 1];
        });
        return;
    }
    sMGPromptedThisLaunch = YES;
    [MGUpdateSheetViewController presentFromViewController:top announce:YES];
}

+ (void)checkNowFromViewController:(nullable UIViewController *)presenter {
    if ([self updateAvailable]) {
        [MGUpdateSheetViewController presentFromViewController:presenter];
        return;
    }
    __weak UIViewController *weakPresenter = presenter;
    [self fetchLatestWithCompletion:^(BOOL success) {
        if (success && [self updateAvailable])
            [MGUpdateSheetViewController presentFromViewController:weakPresenter];
    }];
}

#pragma mark - Update destination

/// A tweak dylib loaded from the package manager's tweak directories, rather than from inside the
/// app bundle or a LiveContainer folder, means the install is a jailbreak package.
+ (BOOL)isJailbreakInstall {
    static BOOL jailbreak = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Dl_info info;
        if (!dladdr((const void *)&MGUpdateCheckerStateDidChangeNotification, &info) || !info.dli_fname)
            return;
        NSString *path = [NSString stringWithUTF8String:info.dli_fname];
        if ([path hasPrefix:NSBundle.mainBundle.bundlePath])
            return;
        for (NSString *marker in @[ @"/Library/MobileSubstrate/DynamicLibraries/", @"/usr/lib/TweakInject/", @"/var/jb/" ]) {
            if ([path containsString:marker]) {
                jailbreak = YES;
                return;
            }
        }
    });
    return jailbreak;
}

+ (nullable NSURL *)feedURLForKey:(NSString *)key {
    id value = [self storedFeed][key];
    NSURL *url = [value isKindOfClass:[NSString class]] ? [NSURL URLWithString:value] : nil;
    return url.scheme.length ? url : nil;
}

+ (void)openURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0)
        return;
    NSArray<NSURL *> *rest = [urls subarrayWithRange:NSMakeRange(1, urls.count - 1)];
    [UIApplication.sharedApplication openURL:urls.firstObject
                                     options:@{}
                           completionHandler:^(BOOL success) {
                               if (!success)
                                   [self openURLs:rest];
                           }];
}

+ (void)openUpdateDestination {
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    if ([self isJailbreakInstall]) {
        NSURL *custom = [self feedURLForKey:@"jailbreakURL"];
        if (custom)
            [urls addObject:custom];
        // Whichever package manager is installed opens on the package; the repo page is the last resort.
        [urls addObject:[NSURL URLWithString:[@"sileo://package/" stringByAppendingString:kMGPackageIdentifier]]];
        [urls addObject:[NSURL URLWithString:[@"zbra://packages/" stringByAppendingString:kMGPackageIdentifier]]];
        [urls addObject:[NSURL URLWithString:[@"cydia://package/" stringByAppendingString:kMGPackageIdentifier]]];
        [urls addObject:[NSURL URLWithString:kMGRepoBaseURL]];
    } else {
        NSURL *custom = [self feedURLForKey:@"sideloadURL"];
        if (custom)
            [urls addObject:custom];
        [urls addObject:[NSURL URLWithString:kMGSideloadUpdateURL]];
    }
    [self openURLs:urls];
}

#if MG_DEV
+ (void)resetState {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *key in @[ kMGLastCheckKey, kMGLastAttemptKey, kMGLatestVersionKey, kMGLatestFeedKey, kMGSkippedVersionKey ])
        [defaults removeObjectForKey:key];
    sMGPromptedThisLaunch = NO;
    sMGLastCheckFailed = NO;
    [self postStateChange];
}
#endif

@end
