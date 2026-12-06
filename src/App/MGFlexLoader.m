#import "MGStrings.h"
#import "MGFlexLoader.h"

#import <dlfcn.h>
#import <objc/message.h>

#import "../Utils.h"

FOUNDATION_EXPORT void MGInstallFlexLoadedCompatibilityHooksIfNeeded(void);

static void *sMGFlexHandle = NULL;
static id (*sMGFlexGetManager)(void) = NULL;
static SEL (*sMGFlexRevealSEL)(void) = NULL;
static Class (*sMGFlexWindowClassGetter)(void) = NULL;
static id sMGFlexManager = nil;
static SEL sMGFlexShowSelector = NULL;
static NSString *sMGFlexLoadedPath = nil;
static NSString *sMGFlexLoadError = nil;
static NSTimeInterval sMGFlexLastShowAttempt = 0.0;
static NSString *sMGFlexLastShowTrigger = nil;

static dispatch_queue_t MGFlexLoaderQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.martygram.flex-loader", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void MGAppendFlexPath(NSMutableArray<NSString *> *paths, NSString *path) {
    if (path.length == 0) {
        return;
    }

    if (![paths containsObject:path]) {
        [paths addObject:path];
    }
}

static NSString *MGDylibDirectory(void) {
    Dl_info info;
    if (dladdr((void *)MGDylibDirectory, &info) && info.dli_fname) {
        return [@(info.dli_fname) stringByDeletingLastPathComponent];
    }
    return nil;
}

static void MGAppendLiveContainerApplicationFlexPaths(NSMutableArray<NSString *> *paths) {
    NSString *dylibDirectory = MGDylibDirectory();
    if (dylibDirectory.length == 0) {
        return;
    }

    NSString *documentsPath = nil;
    NSRange tweaksRange = [dylibDirectory rangeOfString:@"/Documents/Tweaks/" options:NSBackwardsSearch];
    if (tweaksRange.location != NSNotFound) {
        documentsPath = [dylibDirectory substringToIndex:tweaksRange.location + @"/Documents".length];
    } else {
        NSRange documentsRange = [dylibDirectory rangeOfString:@"/Documents/" options:NSBackwardsSearch];
        if (documentsRange.location != NSNotFound) {
            documentsPath = [dylibDirectory substringToIndex:documentsRange.location + @"/Documents".length];
        }
    }

    if (documentsPath.length == 0) {
        return;
    }

    NSString *applicationsPath = [documentsPath stringByAppendingPathComponent:@"Applications"];
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:applicationsPath error:nil];
    for (NSString *entry in entries) {
        if (![entry.pathExtension isEqualToString:@"app"]) {
            continue;
        }

        NSString *candidate = [[[applicationsPath stringByAppendingPathComponent:entry]
            stringByAppendingPathComponent:@"Frameworks"]
            stringByAppendingPathComponent:@"libFLEX.dylib"];
        MGAppendFlexPath(paths, candidate);
    }
}

static NSArray<NSString *> *MGFlexCandidatePaths(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    if (bundlePath.length > 0) {
        MGAppendFlexPath(paths, [bundlePath stringByAppendingPathComponent:@"Frameworks/libFLEX.dylib"]);
    }

    NSString *executablePath = NSProcessInfo.processInfo.arguments.firstObject;
    NSString *executableDirectory = executablePath.stringByDeletingLastPathComponent;
    if (executableDirectory.length > 0) {
        MGAppendFlexPath(paths, [executableDirectory stringByAppendingPathComponent:@"Frameworks/libFLEX.dylib"]);
    }

    NSString *dylibDirectory = MGDylibDirectory();
    if (dylibDirectory.length > 0) {
        MGAppendFlexPath(paths, [dylibDirectory stringByAppendingPathComponent:@"libFLEX.dylib"]);
        MGAppendFlexPath(paths, [dylibDirectory stringByAppendingPathComponent:@"libflex.dylib"]);
    }

    MGAppendLiveContainerApplicationFlexPaths(paths);

    // Jailbreak package locations.
    MGAppendFlexPath(paths, @"/var/jb/Library/MobileSubstrate/DynamicLibraries/libFLEX.dylib");
    MGAppendFlexPath(paths, @"/Library/MobileSubstrate/DynamicLibraries/libFLEX.dylib");

    return paths;
}

static NSString *MGFlexBundledPath(void) {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    for (NSString *path in MGFlexCandidatePaths()) {
        if ([fileManager fileExistsAtPath:path]) {
            return path;
        }
    }
    return nil;
}

BOOL MGFlexIsBundled(void) {
    return MGFlexBundledPath() != nil;
}

BOOL MGFlexIsLoaded(void) {
    return sMGFlexManager != nil && sMGFlexShowSelector != NULL;
}

BOOL MGFlexLoadIfNeeded(void) {
    if (MGFlexIsLoaded()) {
        return YES;
    }

    NSString *path = MGFlexBundledPath();
    if (path.length == 0) {
        sMGFlexLoadError = MGL(@"FLEX_ERROR_NOT_BUNDLED");
        MGLog(@"FLEX", @"FLEX unavailable: %@", sMGFlexLoadError);
        return NO;
    }

    void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        const char *error = dlerror();
        sMGFlexLoadError = error ? @(error) : @"dlopen failed";
        MGLog(@"FLEX", @"FLEX dlopen failed at %@: %@", path, sMGFlexLoadError);
        return NO;
    }

    sMGFlexHandle = handle;
    sMGFlexGetManager = (id (*)(void))dlsym(handle, "FLXGetManager");
    sMGFlexRevealSEL = (SEL (*)(void))dlsym(handle, "FLXRevealSEL");
    sMGFlexWindowClassGetter = (Class (*)(void))dlsym(handle, "FLXWindowClass");

    if (!sMGFlexGetManager || !sMGFlexRevealSEL) {
        sMGFlexLoadError = MGL(@"FLEX_ERROR_SYMBOLS_NOT_EXPORTED");
        MGLog(@"FLEX", @"FLEX symbol resolution failed at %@", path);
        return NO;
    }

    sMGFlexManager = sMGFlexGetManager();
    sMGFlexShowSelector = sMGFlexRevealSEL();
    sMGFlexLoadedPath = path;
    sMGFlexLoadError = nil;

    MGInstallFlexLoadedCompatibilityHooksIfNeeded();

    MGLog(@"FLEX", @"FLEX loaded lazily from %@", sMGFlexLoadedPath);
    return MGFlexIsLoaded();
}

Class MGFlexWindowClass(void) {
    if (!MGFlexIsLoaded() || !sMGFlexWindowClassGetter) {
        return Nil;
    }
    return sMGFlexWindowClassGetter();
}

static BOOL MGFlexShouldSuppressDuplicateShow(NSString *trigger) {
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    BOOL duplicateLaunchFocus = [trigger isEqualToString:@"focus"] &&
                                [sMGFlexLastShowTrigger isEqualToString:@"launch"] &&
                                now - sMGFlexLastShowAttempt < 2.0;

    if (!duplicateLaunchFocus) {
        sMGFlexLastShowAttempt = now;
        sMGFlexLastShowTrigger = [trigger copy];
    }

    return duplicateLaunchFocus;
}

static void MGFlexShowMissingPill(NSString *trigger) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *subtitle = MGL(@"APP_FLEX_LOADER_REBUILD_FLEX_TEXT");
        if (sMGFlexLoadError.length > 0 && ![sMGFlexLoadError isEqualToString:@"libFLEX.dylib was not bundled"]) {
            subtitle = sMGFlexLoadError;
        }

        MGLog(@"FLEX", @"FLEX show requested by %@ but unavailable: %@", trigger, subtitle);
        MGNotify(kMGNotificationFlexUnavailable, MGL(@"APP_FLEX_LOADER_FLEX_UNAVAILABLE_TEXT"), subtitle, @"warning_filled", MGNotificationToneInfo);
    });
}

void MGFlexShowExplorer(NSString *trigger) {
    NSString *showTrigger = trigger ?: @"unknown";
    if (MGFlexShouldSuppressDuplicateShow(showTrigger)) {
        MGLog(@"FLEX", @"Skipping duplicate FLEX show for trigger %@", showTrigger);
        return;
    }

    if (MGFlexIsLoaded()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (sMGFlexManager && sMGFlexShowSelector) {
                ((void (*)(id, SEL))objc_msgSend)(sMGFlexManager, sMGFlexShowSelector);
            }
        });
        return;
    }

    dispatch_async(MGFlexLoaderQueue(), ^{
        if (!MGFlexLoadIfNeeded()) {
            MGFlexShowMissingPill(showTrigger);
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (sMGFlexManager && sMGFlexShowSelector) {
                ((void (*)(id, SEL))objc_msgSend)(sMGFlexManager, sMGFlexShowSelector);
            }
        });
    });
}
