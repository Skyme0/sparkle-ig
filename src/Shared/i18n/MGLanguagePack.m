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

#pragma mark - Provenance

// Which published pack an installed language currently is. Stored device-global alongside
// `interface_language` rather than through the account-scoped preference helpers, because the packs
// themselves live in one shared directory: a pack installed while one account is active is the same
// file every other account reads, so an account-scoped record of it would disagree with the disk.
static NSString *const kMGLanguagePackProvenanceKey = @"language_pack_provenance";

static NSDictionary *MGProvenanceRecords(void) {
    NSDictionary *records = [NSUserDefaults.standardUserDefaults dictionaryForKey:kMGLanguagePackProvenanceKey];
    return [records isKindOfClass:[NSDictionary class]] ? records : @{};
}

void MGLanguagePackRecordProvenance(NSString *code, NSString *sourceURL, NSString *sha256) {
    if (code.length == 0)
        return;
    NSMutableDictionary *records = [MGProvenanceRecords() mutableCopy];
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    if (sourceURL.length)
        entry[@"url"] = sourceURL;
    if (sha256.length)
        entry[@"sha256"] = sha256.lowercaseString;
    entry[@"installedAt"] = @([NSDate date].timeIntervalSince1970);
    records[code] = entry;
    [NSUserDefaults.standardUserDefaults setObject:records forKey:kMGLanguagePackProvenanceKey];
}

NSString *MGLanguagePackRecordedSHA256(NSString *code) {
    if (code.length == 0)
        return nil;
    NSDictionary *entry = MGProvenanceRecords()[code];
    NSString *sha = [entry isKindOfClass:[NSDictionary class]] ? entry[@"sha256"] : nil;
    return [sha isKindOfClass:[NSString class]] && sha.length ? sha : nil;
}

void MGLanguagePackForgetProvenance(NSString *code) {
    if (code.length == 0)
        return;
    NSMutableDictionary *records = [MGProvenanceRecords() mutableCopy];
    if (!records[code])
        return;
    [records removeObjectForKey:code];
    [NSUserDefaults.standardUserDefaults setObject:records forKey:kMGLanguagePackProvenanceKey];
}

NSArray<NSString *> *MGLanguagePackRetireSuperseded(NSArray<NSString *> *shippedCodes) {
    NSMutableArray<NSString *> *retired = [NSMutableArray array];
    for (NSString *code in MGInstalledLanguagePackCodes()) {
        if (![shippedCodes containsObject:code] || !MGLanguagePackRecordedSHA256(code))
            continue;
        NSError *error = nil;
        if (![NSFileManager.defaultManager removeItemAtPath:MGLanguagePackPathForCode(code) error:&error]) {
            MGWarnLog(@"i18n", @"Could not retire language pack %@: %@", code, error.localizedDescription);
            continue;
        }
        // The language override is left alone: the same code still resolves, now to the shipped catalog.
        MGLanguagePackForgetProvenance(code);
        [retired addObject:code];
        MGLog(@"i18n", @"Retired language pack %@, the language now ships with MartyGram", code);
    }
    return retired;
}

// A .strings file is an old-style property list, so the system parser reads it
// without a hand-written lexer and rejects a malformed one for us.
static NSDictionary<NSString *, NSString *> *MGCatalogAtPath(NSString *path) {
    if (path.length == 0)
        return nil;
    NSDictionary *catalog = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
    return [catalog isKindOfClass:[NSDictionary class]] ? catalog : nil;
}

#pragma mark - Catalog sanitizing

// Every value in a catalog reaches -[NSString stringWithFormat:] or
// +[NSString localizedStringWithFormat:] at some call site, with the arguments the English wording
// implies. A pack is data from outside the app, and since one can now arrive over the network
// rather than only from a file the user chose, a value that declares MORE conversions than English
// does would read arguments that were never passed: garbage pointers formatted as objects, which
// crashes at best and prints adjacent stack at worst. So a pack is normalized against English on
// install, and any entry that would change the argument list is dropped back to its English text.
//
// This runs once per install, never per lookup, so it costs nothing at runtime.

/// Ordered conversion signature of a format string, e.g. "%@ has %ld" → ("@", "ld"). Returns nil
/// when the string uses something a catalog has no business containing: `%n` writes through a
/// pointer argument, and `*` width/precision consumes an extra argument the call site never passes.
static NSArray<NSString *> *MGFormatSignature(NSString *format) {
    if (format.length == 0)
        return @[];
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSString *> *positional = [NSMutableDictionary dictionary];
    NSUInteger length = format.length;
    for (NSUInteger i = 0; i < length; i++) {
        if ([format characterAtIndex:i] != '%')
            continue;
        if (++i >= length)
            return nil;  // trailing '%'
        if ([format characterAtIndex:i] == '%')
            continue;  // literal percent

        // Optional explicit argument position, "%2$@".
        NSUInteger digitsStart = i, position = 0;
        while (i < length && isdigit([format characterAtIndex:i]))
            position = position * 10 + (NSUInteger)([format characterAtIndex:i++] - '0');
        BOOL hasPosition = (i < length && i > digitsStart && [format characterAtIndex:i] == '$');
        if (hasPosition)
            i++;
        else
            i = digitsStart;  // those digits were flags/width, not a position

        while (i < length && strchr("-+ #0'", [format characterAtIndex:i]))  // flags
            i++;
        while (i < length && isdigit([format characterAtIndex:i]))           // width
            i++;
        if (i < length && [format characterAtIndex:i] == '*')
            return nil;  // width from an argument
        if (i < length && [format characterAtIndex:i] == '.') {              // precision
            i++;
            if (i < length && [format characterAtIndex:i] == '*')
                return nil;
            while (i < length && isdigit([format characterAtIndex:i]))
                i++;
        }
        NSUInteger modifierStart = i;
        while (i < length && strchr("hlLqzjt", [format characterAtIndex:i]))  // length modifier
            i++;
        if (i >= length)
            return nil;  // ran out before the conversion character
        unichar conversion = [format characterAtIndex:i];
        if (conversion == 'n')
            return nil;  // writes through a pointer argument
        if (!strchr("diouxXeEfgGaAcsSpv@", conversion))
            return nil;  // not a conversion we recognise, so not one we can vouch for
        NSString *signature = [format substringWithRange:NSMakeRange(modifierStart, i - modifierStart + 1)];
        if (hasPosition) {
            if (position == 0)
                return nil;
            positional[@(position)] = signature;
        } else {
            [ordered addObject:signature];
        }
    }
    // A format mixing positional and implicit conversions is ambiguous; refuse rather than guess.
    if (positional.count > 0) {
        if (ordered.count > 0)
            return nil;
        NSArray<NSNumber *> *keys = [positional.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSNumber *key in keys)
            [ordered addObject:positional[key]];
    }
    return ordered;
}

/// English's catalog, the shape every pack is measured against.
static NSDictionary<NSString *, NSString *> *MGEnglishCatalog(void) {
    static NSDictionary *english = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        english = MGCatalogAtPath(MGResourcePath([@"en.lproj" stringByAppendingPathComponent:kMGCatalogFileName]));
    });
    return english;
}

/// Rewrites the installed catalog at `lprojPath` with every unsafe entry removed. An entry goes
/// when it is not a string pair, names a key English does not have, or would change the argument
/// list English established. Dropped keys fall back to English at lookup, which is exactly what an
/// untranslated key already does, so the cost of being strict here is only ever English text.
static NSUInteger MGSanitizeInstalledCatalog(NSString *lprojPath) {
    NSString *catalogPath = [lprojPath stringByAppendingPathComponent:kMGCatalogFileName];
    NSDictionary *catalog = MGCatalogAtPath(catalogPath);
    NSDictionary<NSString *, NSString *> *english = MGEnglishCatalog();
    if (catalog.count == 0 || english.count == 0)
        return 0;

    NSMutableDictionary<NSString *, NSString *> *clean = [NSMutableDictionary dictionaryWithCapacity:catalog.count];
    NSUInteger dropped = 0;
    for (id key in catalog) {
        id value = catalog[key];
        NSString *englishValue = [key isKindOfClass:[NSString class]] ? english[key] : nil;
        if (![key isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]] || !englishValue) {
            dropped++;
            continue;
        }
        NSArray<NSString *> *packSignature = MGFormatSignature(value);
        NSArray<NSString *> *englishSignature = MGFormatSignature(englishValue);
        if (!packSignature || !englishSignature || ![packSignature isEqualToArray:englishSignature]) {
            dropped++;
            continue;
        }
        clean[key] = value;
    }
    if (dropped == 0)
        return 0;

    NSData *data = [NSPropertyListSerialization dataWithPropertyList:clean
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    if (data)
        [data writeToFile:catalogPath atomically:YES];
    return dropped;
}

/// Plural rules are format strings too, and reach +localizedStringWithFormat: the same way. English
/// owns which keys exist and what they take, so a pack's file is kept only when every key it defines
/// is one English defines with the same argument shape; otherwise it is removed and plurals fall
/// back to English wholesale. Partial repair is not worth it — a stringsdict is a handful of keys.
static BOOL MGPluralFileIsSafe(NSString *pluralPath) {
    NSDictionary *pack = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:pluralPath] error:nil];
    if (![pack isKindOfClass:[NSDictionary class]])
        return NO;
    NSDictionary *english = [NSDictionary dictionaryWithContentsOfURL:
                                              [NSURL fileURLWithPath:MGResourcePath([@"en.lproj" stringByAppendingPathComponent:kMGPluralFileName])]
                                                               error:nil];
    if (![english isKindOfClass:[NSDictionary class]])
        return NO;

    for (id key in pack) {
        if (![key isKindOfClass:[NSString class]])
            return NO;
        NSDictionary *entry = pack[key], *englishEntry = english[key];
        if (![entry isKindOfClass:[NSDictionary class]] || ![englishEntry isKindOfClass:[NSDictionary class]])
            return NO;
        NSArray *signature = MGFormatSignature(entry[@"NSStringLocalizedFormatKey"]);
        NSArray *englishSignature = MGFormatSignature(englishEntry[@"NSStringLocalizedFormatKey"]);
        if (!signature || !englishSignature || ![signature isEqualToArray:englishSignature])
            return NO;
        // Each variable block spells out the conversion its plural cases use; anything but a plain
        // integer there would take an argument the count-based call site never supplies.
        for (id variable in entry) {
            if ([variable isEqual:@"NSStringLocalizedFormatKey"])
                continue;
            NSDictionary *rules = entry[variable];
            if (![rules isKindOfClass:[NSDictionary class]])
                return NO;
            NSString *valueType = rules[@"NSStringFormatValueTypeKey"];
            if (![valueType isKindOfClass:[NSString class]])
                return NO;
            static NSSet<NSString *> *allowedTypes;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                allowedTypes = [NSSet setWithArray:@[ @"d", @"i", @"u", @"ld", @"lu", @"lld", @"llu", @"zd", @"zu", @"jd", @"ju" ]];
            });
            if (![allowedTypes containsObject:valueType])
                return NO;
            for (id plural in rules) {
                if ([plural isEqual:@"NSStringFormatSpecTypeKey"] || [plural isEqual:@"NSStringFormatValueTypeKey"])
                    continue;
                NSString *text = rules[plural];
                if (![text isKindOfClass:[NSString class]])
                    return NO;
                NSArray *caseSignature = MGFormatSignature(text);
                if (!caseSignature || caseSignature.count > 1)
                    return NO;
            }
        }
    }
    return YES;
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

// A real pack is two small text files, so these leave generous room while refusing a zip bomb.
static const unsigned long long kMGMaxPackExpandedBytes = 32ULL * 1024 * 1024;
static const NSUInteger kMGMaxPackArchiveEntries = 256;

/// Resolves whatever the user picked to the `.lproj` directory to install. When the pick is a
/// zip, `expandedRoot` receives the temporary expansion so the caller can delete it.
+ (nullable NSString *)catalogDirectoryForPickedPath:(NSString *)path
                                        expandedRoot:(NSString **)expandedRoot
                                               error:(NSError **)error {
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
                                                      maximumUncompressedBytes:kMGMaxPackExpandedBytes
                                                                maximumEntries:kMGMaxPackArchiveEntries
                                                                         error:&expandError];
        if (expanded.length == 0) {
            if (error) {
                // The unzip reader's own messages describe settings backups, so they are not shown here.
                BOOL tooLarge = (expandError.code == MGZipExpandLimitErrorCode);
                *error = MGLanguagePackMakeError(MGLanguagePackErrorUnreadable,
                                                  MGL(tooLarge ? @"LANGUAGE_PACK_TOO_LARGE" : @"LANGUAGE_PACK_ERROR_UNREADABLE"));
            }
            return nil;
        }
        if (expandedRoot)
            *expandedRoot = expanded.stringByDeletingLastPathComponent;  // the per-import temp folder
        return [self firstCatalogDirectoryUnder:expanded];
    }

    return nil;
}

+ (MGLanguagePack *)importPackAtURL:(NSURL *)url error:(NSError **)error {
    // The picker hands over a file outside the sandbox, so the security scope
    // has to be held for the whole read.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *expandedRoot = nil;
    @try {
        NSError *resolveError = nil;
        NSString *source = [self catalogDirectoryForPickedPath:url.path expandedRoot:&expandedRoot error:&resolveError];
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

        // Normalize before anything reads it: from here on the catalog is treated as MartyGram's own
        // strings, so it has to be unable to misuse the call sites that format it.
        NSUInteger dropped = MGSanitizeInstalledCatalog(destination);
        if (dropped > 0)
            MGWarnLog(@"i18n", @"Dropped %lu unsafe or unknown entr%@ from the %@ pack",
                       (unsigned long)dropped, dropped == 1 ? @"y" : @"ies", code);
        NSString *plurals = [destination stringByAppendingPathComponent:kMGPluralFileName];
        if ([fm fileExistsAtPath:plurals] && !MGPluralFileIsSafe(plurals)) {
            MGWarnLog(@"i18n", @"Discarded the %@ pack's plural rules: they do not match English's arguments", code);
            [fm removeItemAtPath:plurals error:nil];
        }

        // Provisionally a file import, with no published identity. The network importer overwrites
        // this with the URL and hash it verified, which is what separates a pack that tracks a
        // release from one the user built themselves and must not have replaced under them.
        MGLanguagePackRecordProvenance(code, nil, nil);

        [MGStrings languagePacksDidChange];
        MGLanguagePack *pack = [self packAtPath:destination code:code];
        MGLog(@"i18n", @"Imported language pack %@ (%lu strings)", code, (unsigned long)pack.stringCount);
        return pack;
    } @finally {
        if (expandedRoot.length)
            [NSFileManager.defaultManager removeItemAtPath:expandedRoot error:nil];  // the installed copy is separate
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

    MGLanguagePackForgetProvenance(pack.code);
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
