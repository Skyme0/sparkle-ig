#import "MGStoragePaths.h"
#import "../Utils.h"

static NSString *MGDocumentsDirectory(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static BOOL MGEnsureDirectory(NSString *path) {
    if (!path.length)
        return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:path isDirectory:&isDirectory])
        return isDirectory;

    NSError *error = nil;
    BOOL created = [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&error];
    if (!created)
        MGWarnLog(@"Storage", @"Failed to create directory %@: %@", path, error);
    return created;
}

static NSString *MGStorageRoot(void) {
    NSString *root = [MGDocumentsDirectory() stringByAppendingPathComponent:@"MartyGram"];
    MGEnsureDirectory(root);
    return root;
}

static NSString *MGStorageFeatureDirectory(NSString *featureName) {
    NSString *directory = [MGStorageRoot() stringByAppendingPathComponent:featureName];
    MGEnsureDirectory(directory);
    return directory;
}

@implementation MGStoragePaths

+ (NSString *)galleryDirectory {
    return MGStorageFeatureDirectory(@"Gallery");
}

+ (NSString *)deletedMessagesDirectory {
    return MGStorageFeatureDirectory(@"DeletedMessages");
}

+ (NSString *)deletedMessagesPendingDirectory {
    return MGStorageFeatureDirectory(@"DeletedMessagesPending");
}

+ (NSString *)profileAnalyzerDirectory {
    return MGStorageFeatureDirectory(@"ProfileAnalyzer");
}

+ (NSString *)downloadsDirectory {
    return MGStorageFeatureDirectory(@"Downloads");
}

+ (NSString *)avatarCacheDirectory {
    return MGStorageFeatureDirectory(@"Avatars");
}

+ (NSString *)fontsDirectory {
    return MGStorageFeatureDirectory(@"Fonts");
}

+ (NSString *)languagePacksDirectory {
    return MGStorageFeatureDirectory(@"Languages");
}

+ (unsigned long long)sizeOfDirectory:(NSString *)path {
    if (path.length == 0)
        return 0;
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDirectory] || !isDirectory)
        return 0;

    NSArray<NSURLResourceKey> *resourceKeys = @[ NSURLIsRegularFileKey, NSURLFileSizeKey ];
    NSURL *root = [NSURL fileURLWithPath:path isDirectory:YES];
    NSDirectoryEnumerator<NSURL *> *enumerator = [fm enumeratorAtURL:root
                                          includingPropertiesForKeys:resourceKeys
                                                             options:0
                                                        errorHandler:nil];
    unsigned long long total = 0;
    for (NSURL *fileURL in enumerator) {
        NSDictionary<NSURLResourceKey, id> *values = [fileURL resourceValuesForKeys:resourceKeys error:nil];
        if ([values[NSURLIsRegularFileKey] boolValue]) {
            total += [values[NSURLFileSizeKey] unsignedLongLongValue];
        }
    }
    return total;
}

+ (NSDictionary<NSString *, NSNumber *> *)storageBreakdown {
    unsigned long long gallery = [self sizeOfDirectory:[self galleryDirectory]];
    unsigned long long downloads = [self sizeOfDirectory:[self downloadsDirectory]];
    unsigned long long deletedMessages = [self sizeOfDirectory:[self deletedMessagesDirectory]] + [self sizeOfDirectory:[self deletedMessagesPendingDirectory]];
    unsigned long long profileAnalyzer = [self sizeOfDirectory:[self profileAnalyzerDirectory]];
    unsigned long long avatars = [self sizeOfDirectory:[self avatarCacheDirectory]];
    unsigned long long fonts = [self sizeOfDirectory:[self fontsDirectory]];
    unsigned long long languages = [self sizeOfDirectory:[self languagePacksDirectory]];
    unsigned long long total = gallery + downloads + deletedMessages + profileAnalyzer + avatars + fonts + languages;

    return @{
        @"gallery" : @(gallery),
        @"downloads" : @(downloads),
        @"deletedMessages" : @(deletedMessages),
        @"profileAnalyzer" : @(profileAnalyzer),
        @"avatars" : @(avatars),
        @"fonts" : @(fonts),
        @"languages" : @(languages),
        @"total" : @(total),
    };
}

@end
