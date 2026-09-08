#import "MGLanguagePack.h"
#import "MGStrings.h"
#import "../MGResourceBundle.h"
#import "../MGStoragePaths.h"
#import "../../Settings/MGSettingsTransferManager.h"
#import "../../Utils.h"

NSString *const MGLanguagePackErrorDomain = @"com.martygram.languagepacks";
static NSString *const kMGCatalogFileName = @"Localizable.strings";
static NSString *const kMGPluralFileName = @"Localizable.stringsdict";

static NSError *MGLanguagePackMakeError(MGLanguagePackErrorCode code, NSString *message) {
    return [NSError errorWithDomain:MGLanguagePackErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message ?: @""}];
}

// A code becomes a path component, so anything but a plain locale identifier is
// rejected outright rather than sanitized.
BOOL MGLanguageCodeIsWellFormed(NSString *code) {
    if (code.length == 0 || code.length > 20)
        return NO;
    static NSCharacterSet *disallowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
        [allowed addCharactersInString:@"-_"];
        disallowed = [allowed invertedSet];
    });
    if ([code rangeOfCharacterFromSet:disallowed].location != NSNotFound)
        return NO;
    // "-Hans" or "de-" is a typo, not a locale, and "en" needs a letter first.
    return [[NSCharacterSet letterCharacterSet] characterIsMember:[code characterAtIndex:0]];
}

NSString *MGLanguagePacksDirectory(void) {
    return [MGStoragePaths languagePacksDirectory];
}

// Reads resolve the path without creating it. String lookup runs before the first
// view exists and asks which languages are installed, so the read path must not
// touch the file system beyond the question it was asked.
static NSString *MGLanguagePacksRoot(void) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [documents stringByAppendingPathComponent:@"MartyGram/Languages"];
}

NSString *MGLanguagePackPathForCode(NSString *code) {
    if (!MGLanguageCodeIsWellFormed(code))
        return nil;
    NSString *path = [MGLanguagePacksRoot() stringByAppendingPathComponent:
                                                      [code stringByAppendingPathExtension:@"lproj"]];
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory] || !isDirectory)
        return nil;
    return [NSFileManager.defaultManager fileExistsAtPath:[path stringByAppendingPathComponent:kMGCatalogFileName]]
               ? path
               : nil;
}

NSArray<NSString *> *MGInstalledLanguagePackCodes(void) {
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:MGLanguagePacksRoot()
                                                                                     error:nil];
    NSMutableArray<NSString *> *codes = [NSMutableArray array];
    for (NSString *entry in entries) {
        if (![entry.pathExtension isEqualToString:@"lproj"])
            continue;
        NSString *code = entry.stringByDeletingPathExtension;
        if (MGLanguagePackPathForCode(code))
            [codes addObject:code];
    }
    [codes sortUsingSelector:@selector(caseInsensitiveCompare:)];
    return codes;
}

// A .strings file is an old-style property list, so the system parser reads it
// without a hand-written lexer and rejects a malformed one for us.
static NSDictionary<NSString *, NSString *> *MGCatalogAtPath(NSString *path) {
    if (path.length == 0)
        return nil;
    NSDictionary *catalog = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
    return [catalog isKindOfClass:[NSDictionary class]] ? catalog : nil;
}

/// A value no translation would change: a single technical token or brand name
/// ("Instagram", "VideoToolbox", "GIF", "1:1"), or a string made only of
/// placeholders and punctuation ("%@ - %@"). Counting these as untranslated made
/// a fully translated pack report in the nineties, which reads as a warning about
/// a catalog that has nothing wrong with it.
static BOOL MGValueIsLanguageNeutral(NSString *value) {
    if (value.length == 0)
        return YES;
    if ([value rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location == NSNotFound)
        return YES;
    return [value rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound;
}

static NSUInteger MGEnglishStringCount(void) {
    static NSUInteger count = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        count = MGCatalogAtPath(MGResourcePath([@"en.lproj" stringByAppendingPathComponent:kMGCatalogFileName])).count;
    });
    return count;
}

@implementation MGLanguagePack
@end

@implementation MGLanguagePackManager

+ (MGLanguagePack *)packAtPath:(NSString *)lprojPath code:(NSString *)code {
    NSDictionary<NSString *, NSString *> *catalog =
        MGCatalogAtPath([lprojPath stringByAppendingPathComponent:kMGCatalogFileName]);
    if (catalog.count == 0)
        return nil;

    MGLanguagePack *pack = [MGLanguagePack new];
    pack.code = code;
    pack.stringCount = catalog.count;
    pack.hasPlurals = [NSFileManager.defaultManager
        fileExistsAtPath:[lprojPath stringByAppendingPathComponent:kMGPluralFileName]];
    pack.byteSize = [MGStoragePaths sizeOfDirectory:lprojPath];

    NSUInteger englishCount = MGEnglishStringCount();
    if (englishCount > 0) {
        NSDictionary<NSString *, NSString *> *english =
            MGCatalogAtPath(MGResourcePath([@"en.lproj" stringByAppendingPathComponent:kMGCatalogFileName]));
        // A string left verbatim in English is not translated, so a pack seeded
        // from the English template reports what it really is rather than 100%.
        NSUInteger translated = 0;
        for (NSString *key in english) {
            NSString *value = catalog[key];
            if (value.length == 0)
                continue;
            if (![value isEqualToString:english[key]] || MGValueIsLanguageNeutral(english[key]))
                translated++;
        }
        // Floor, so an all-but-one catalog never advertises itself as complete.
        pack.coveragePercent = (100 * translated) / englishCount;
    }
    return pack;
}

+ (NSArray<MGLanguagePack *> *)installedPacks {
    NSMutableArray<MGLanguagePack *> *packs = [NSMutableArray array];
    for (NSString *code in MGInstalledLanguagePackCodes()) {
        MGLanguagePack *pack = [self packAtPath:MGLanguagePackPathForCode(code) code:code];
        if (pack)
            [packs addObject:pack];
    }
    return packs;
}

+ (unsigned long long)installedPacksByteSize {
    return [MGStoragePaths sizeOfDirectory:MGLanguagePacksRoot()];
}

#pragma mark - Import

/// First `<code>.lproj` holding a catalog anywhere under `root`, so an archive
/// zipped from a parent folder, or with the Finder's __MACOSX sidecar, still
/// resolves to the one directory that matters.
+ (nullable NSString *)firstCatalogDirectoryUnder:(NSString *)root {
    NSDirectoryEnumerator<NSString *> *enumerator =
        [NSFileManager.defaultManager enumeratorAtPath:root];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSString *relative in enumerator) {
        if ([relative.pathComponents containsObject:@"__MACOSX"])
            continue;
        if (![relative.pathExtension isEqualToString:@"lproj"])
            continue;
        NSString *absolute = [root stringByAppendingPathComponent:relative];
        if ([NSFileManager.defaultManager fileExistsAtPath:[absolute stringByAppendingPathComponent:kMGCatalogFileName]])
            [candidates addObject:absolute];
    }
    [candidates sortUsingSelector:@selector(compare:)];
    return candidates.firstObject;
}

/// Resolves whatever the user picked to the `.lproj` directory to install.
+ (nullable NSString *)catalogDirectoryForPickedPath:(NSString *)path error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDirectory]) {
        if (error)
            *error = MGLanguagePackMakeError(MGLanguagePackErrorUnreadable, MGL(@"LANGUAGE_PACK_ERROR_UNREADABLE"));
        return nil;
    }

    if (isDirectory) {
        if ([path.pathExtension isEqualToString:@"lproj"] &&
            [fm fileExistsAtPath:[path stringByAppendingPathComponent:kMGCatalogFileName]])
            return path;
        return [self firstCatalogDirectoryUnder:path];
    }

    if ([path.pathExtension caseInsensitiveCompare:@"zip"] == NSOrderedSame) {
        NSError *expandError = nil;
        NSString *expanded = [MGSettingsTransferManager expandZipArchiveAtURL:[NSURL fileURLWithPath:path]
                                                                         error:&expandError];
        if (expanded.length == 0) {
            if (error)
                *error = expandError ?: MGLanguagePackMakeError(MGLanguagePackErrorUnreadable,
                                                                 MGL(@"LANGUAGE_PACK_ERROR_UNREADABLE"));
            return nil;
        }
        return [self firstCatalogDirectoryUnder:expanded];
    }

    return nil;
}

+ (MGLanguagePack *)importPackAtURL:(NSURL *)url error:(NSError **)error {
    // The picker hands over a file outside the sandbox, so the security scope
    // has to be held for the whole read.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        NSError *resolveError = nil;
        NSString *source = [self catalogDirectoryForPickedPath:url.path error:&resolveError];
        if (source.length == 0) {
            if (error)
                *error = resolveError ?: MGLanguagePackMakeError(MGLanguagePackErrorNoCatalog,
                                                                  MGL(@"LANGUAGE_PACK_ERROR_NO_CATALOG"));
            return nil;
        }

        NSString *code = source.lastPathComponent.stringByDeletingPathExtension;
        if (!MGLanguageCodeIsWellFormed(code)) {
            if (error)
                *error = MGLanguagePackMakeError(MGLanguagePackErrorBadCode,
                                                  [NSString stringWithFormat:MGL(@"LANGUAGE_PACK_ERROR_BAD_CODE_FORMAT"), code]);
            return nil;
        }
        if (MGCatalogAtPath([source stringByAppendingPathComponent:kMGCatalogFileName]).count == 0) {
            if (error)
                *error = MGLanguagePackMakeError(MGLanguagePackErrorEmptyCatalog,
                                                  MGL(@"LANGUAGE_PACK_ERROR_EMPTY_CATALOG"));
            return nil;
        }

        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *destination = [MGLanguagePacksDirectory()
            stringByAppendingPathComponent:[code stringByAppendingPathExtension:@"lproj"]];
        // Re-importing a corrected archive is the normal way a translator
        // iterates, so a pack for the same language is replaced, not refused.
        [fm removeItemAtPath:destination error:nil];

        NSError *copyError = nil;
        if (![fm copyItemAtPath:source toPath:destination error:&copyError]) {
            if (error)
                *error = MGLanguagePackMakeError(MGLanguagePackErrorCopyFailed, copyError.localizedDescription);
            return nil;
        }

        [MGStrings languagePacksDidChange];
        MGLanguagePack *pack = [self packAtPath:destination code:code];
        MGLog(@"i18n", @"Imported language pack %@ (%lu strings)", code, (unsigned long)pack.stringCount);
        return pack;
    } @finally {
        if (scoped)
            [url stopAccessingSecurityScopedResource];
    }
}

#pragma mark - Removal and export

+ (BOOL)removePack:(MGLanguagePack *)pack error:(NSError **)error {
    NSString *path = MGLanguagePackPathForCode(pack.code);
    if (path.length == 0)
        return YES;

    NSError *removeError = nil;
    if (![NSFileManager.defaultManager removeItemAtPath:path error:&removeError]) {
        if (error)
            *error = removeError;
        return NO;
    }

    [MGStrings languagePacksDidChange];
    // The selected language just stopped existing, so fall back to following the
    // system rather than leaving a dangling override behind.
    NSString *selected = [MGStrings languageOverride];
    if ([selected isEqualToString:pack.code])
        [MGStrings setLanguageOverride:nil];

    MGLog(@"i18n", @"Removed language pack %@", pack.code);
    return YES;
}

+ (NSString *)exportArchiveForLanguage:(NSString *)code error:(NSError **)error {
    if (!MGLanguageCodeIsWellFormed(code)) {
        if (error)
            *error = MGLanguagePackMakeError(MGLanguagePackErrorBadCode,
                                              [NSString stringWithFormat:MGL(@"LANGUAGE_PACK_ERROR_BAD_CODE_FORMAT"), code]);
        return nil;
    }

    NSString *lprojName = [code stringByAppendingPathExtension:@"lproj"];
    NSString *source = MGLanguagePackPathForCode(code)
                           ?: MGResourcePath([lprojName stringByAppendingPathComponent:kMGCatalogFileName])
                                  .stringByDeletingLastPathComponent;
    if (source.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:source]) {
        if (error)
            *error = MGLanguagePackMakeError(MGLanguagePackErrorNoCatalog, MGL(@"LANGUAGE_PACK_ERROR_NO_CATALOG"));
        return nil;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *staging = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"MartyGramLanguage-%@", NSUUID.UUID.UUIDString]];
    // The archive must not sit inside the directory being zipped.
    NSString *payload = [staging stringByAppendingPathComponent:@"Payload"];
    NSString *stagedCatalog = [payload stringByAppendingPathComponent:lprojName];
    if (![fm createDirectoryAtPath:stagedCatalog withIntermediateDirectories:YES attributes:nil error:nil]) {
        if (error)
            *error = MGLanguagePackMakeError(MGLanguagePackErrorCopyFailed, MGL(@"LANGUAGE_PACK_ERROR_EXPORT_FAILED"));
        return nil;
    }
    for (NSString *fileName in @[ kMGCatalogFileName, kMGPluralFileName ]) {
        NSString *file = [source stringByAppendingPathComponent:fileName];
        if ([fm fileExistsAtPath:file])
            [fm copyItemAtPath:file toPath:[stagedCatalog stringByAppendingPathComponent:fileName] error:nil];
    }

    NSString *archive = [staging stringByAppendingPathComponent:
                                     [NSString stringWithFormat:@"MartyGram-%@.zip", code]];
    NSError *zipError = nil;
    if (![MGSettingsTransferManager writeZipArchiveFromDirectory:payload toPath:archive error:&zipError]) {
        if (error)
            *error = zipError ?: MGLanguagePackMakeError(MGLanguagePackErrorCopyFailed,
                                                          MGL(@"LANGUAGE_PACK_ERROR_EXPORT_FAILED"));
        return nil;
    }
    return archive;
}

@end
