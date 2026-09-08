#import "MGStrings.h"
#import "MGFontManager.h"

#import <CoreText/CoreText.h>
#import <os/lock.h>

#import "../../Utils.h"
#import "../MGStoragePaths.h"

NSString *const kMGPrefInterfaceCustomFont = @"interface_custom_font";

static NSString *const kMGFontErrorDomain = @"com.martygram.fonts";

typedef NS_ENUM(NSInteger, MGFontError) {
    MGFontErrorUnreadable = 1,
    MGFontErrorNotAFont,
    MGFontErrorAlreadyImported,
    MGFontErrorRegistrationFailed,
    MGFontErrorCopyFailed,
};

static NSError *MGFontMakeError(MGFontError code, NSString *message) {
    return [NSError errorWithDomain:kMGFontErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message ?: MGL(@"FONT_ERROR_UNKNOWN")}];
}

@implementation MGFontFile
@end

@implementation MGFontFace
@end

#pragma mark - Cached state

// The active family is read on every single font lookup once the feature is on,
// so it is held in a static rather than re-read from NSUserDefaults each time.
// `mg_activeFamilyLoaded` distinguishes "no font selected" from "not yet read".
//
// Text lays out on more than the main thread, so every access to this state is
// taken under `mg_stateLock`. It is uncontended in practice and the lookup
// already takes NSCache's own lock, so the cost is nothing next to shaping text.
static os_unfair_lock mg_stateLock = OS_UNFAIR_LOCK_INIT;
static NSString *mg_activeFamily = nil;
static BOOL mg_activeFamilyLoaded = NO;
static NSCache<NSString *, UIFont *> *mg_fontCache = nil;
// Families that are installed right now. Rebuilt on registration and after an
// import or delete, so a stale preference naming a deleted family reads as off.
static NSSet<NSString *> *mg_installedFamilies = nil;
// family -> the faces it ships, with their traits already read out of Core Text.
// Without this every cache miss re-created a CTFont per face just to ask its
// weight, and a miss happens for each new point size the app asks for.
static NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *mg_faceIndex = nil;

static NSCache<NSString *, UIFont *> *MGFontCache(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mg_fontCache = [[NSCache alloc] init];
        mg_fontCache.countLimit = 256;
    });
    return mg_fontCache;
}

static void MGFontInvalidateCaches(void) {
    [MGFontCache() removeAllObjects];
    os_unfair_lock_lock(&mg_stateLock);
    mg_activeFamilyLoaded = NO;
    mg_activeFamily = nil;
    [mg_faceIndex removeAllObjects];
    os_unfair_lock_unlock(&mg_stateLock);
}

#pragma mark - Font file inspection

/// Family + PostScript name of the first face in a font file, read without
/// registering it. Nil when the file is not a font Core Text can parse.
static BOOL MGFontInspectFile(NSURL *url, NSString **outFamily, NSString **outPostScript) {
    NSArray *descriptors = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)url));
    if (descriptors.count == 0)
        return NO;

    CTFontDescriptorRef descriptor = (__bridge CTFontDescriptorRef)descriptors.firstObject;
    NSString *family = CFBridgingRelease(CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute));
    NSString *postScript = CFBridgingRelease(CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute));
    if (family.length == 0)
        return NO;

    if (outFamily)
        *outFamily = family;
    if (outPostScript)
        *outPostScript = postScript;
    return YES;
}

static BOOL MGFontPathHasFontExtension(NSString *path) {
    NSString *extension = path.pathExtension.lowercaseString;
    return [extension isEqualToString:@"otf"] || [extension isEqualToString:@"ttf"] ||
           [extension isEqualToString:@"ttc"] || [extension isEqualToString:@"otc"];
}

#pragma mark - Weight matching

/// A readable style name for a face whose file declares none, so the picker never
/// shows a blank label. Deliberately coarse: it only has the weight to go on.
/// Called when a face is displayed, never while resolving a font.
static NSString *MGFontDerivedStyleName(CGFloat weight, BOOL italic) {
    // Regular is tracked separately because its italic form is just "Italic", not
    // "Regular Italic". Comparing the resolved (localized) name would break that.
    BOOL isRegular = NO;
    NSString *name;
    if (weight <= -0.6)
        name = MGL(@"FONT_STYLE_ULTRA_LIGHT");
    else if (weight <= -0.35)
        name = MGL(@"FONT_STYLE_THIN");
    else if (weight <= -0.15)
        name = MGL(@"FONT_STYLE_LIGHT");
    else if (weight <= 0.1) {
        name = MGL(@"FONT_STYLE_REGULAR");
        isRegular = YES;
    } else if (weight <= 0.25)
        name = MGL(@"FONT_STYLE_MEDIUM");
    else if (weight <= 0.35)
        name = MGL(@"FONT_STYLE_SEMIBOLD");
    else if (weight <= 0.5)
        name = MGL(@"FONT_STYLE_BOLD");
    else if (weight <= 0.6)
        name = MGL(@"FONT_STYLE_HEAVY");
    else
        name = MGL(@"FONT_STYLE_BLACK");

    if (!italic)
        return name;
    return isRegular ? MGL(@"FONT_STYLE_ITALIC") : [NSString stringWithFormat:MGL(@"FONT_STYLE_ITALIC_VARIANT_FORMAT"), name];
}

/// Normalized weight (-1…1), slant, and declared style name of a registered face,
/// straight from Core Text. UIFontDescriptor's traits dictionary is empty for a
/// font built with `fontWithName:size:`, so it cannot be used here.
static void MGFontTraitsForName(NSString *postScriptName, CGFloat *outWeight, BOOL *outItalic, NSString **outStyle) {
    CGFloat weight = 0.0;
    BOOL italic = NO;
    NSString *style = nil;

    CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)postScriptName, 12.0, NULL);
    if (font) {
        NSDictionary *traits = CFBridgingRelease(CTFontCopyTraits(font));
        NSNumber *weightValue = traits[(__bridge NSString *)kCTFontWeightTrait];
        if (weightValue)
            weight = weightValue.doubleValue;

        NSNumber *symbolic = traits[(__bridge NSString *)kCTFontSymbolicTrait];
        italic = (symbolic.unsignedIntValue & kCTFontTraitItalic) != 0;
        if (!italic) {
            NSNumber *slant = traits[(__bridge NSString *)kCTFontSlantTrait];
            italic = slant.doubleValue > 0.01;
        }
        style = CFBridgingRelease(CTFontCopyName(font, kCTFontStyleNameKey));
        CFRelease(font);
    }

    if (outWeight)
        *outWeight = weight;
    if (outItalic)
        *outItalic = italic;
    if (outStyle)
        *outStyle = style.length > 0 ? style : nil;
}

/// The faces of `family` with their traits, read from Core Text once and kept.
/// Each entry is @{@"name", @"weight", @"italic", @"style"}, where "style" is the
/// name the file declares or an empty string when it declares none. Nothing here
/// is localized: this index is built from inside the app-wide UIFont hook, so a
/// string lookup on this path would re-enter font resolution, and the cache would
/// otherwise keep whatever language was active when the family was first used.
static NSArray<NSDictionary *> *MGFontFacesForFamily(NSString *family) {
    os_unfair_lock_lock(&mg_stateLock);
    NSArray<NSDictionary *> *cached = mg_faceIndex[family];
    os_unfair_lock_unlock(&mg_stateLock);
    if (cached)
        return cached;

    NSArray<NSString *> *names = [UIFont fontNamesForFamilyName:family];
    NSMutableArray<NSDictionary *> *faces = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        CGFloat faceWeight = 0.0;
        BOOL faceItalic = NO;
        NSString *faceStyle = nil;
        MGFontTraitsForName(name, &faceWeight, &faceItalic, &faceStyle);
        [faces addObject:@{
            @"name" : name,
            @"weight" : @(faceWeight),
            @"italic" : @(faceItalic),
            @"style" : faceStyle ?: @"",
        }];
    }

    os_unfair_lock_lock(&mg_stateLock);
    if (!mg_faceIndex)
        mg_faceIndex = [NSMutableDictionary dictionary];
    mg_faceIndex[family] = faces;
    os_unfair_lock_unlock(&mg_stateLock);
    return faces;
}

/// Face of `family` closest to `weight`. Faces whose italic-ness matches the
/// request win outright, so a family that ships an italic never has it selected
/// for upright text just because its weight happens to be nearer.
static NSString *MGFontBestFaceInFamily(NSString *family, CGFloat weight, BOOL italic) {
    NSArray<NSDictionary *> *faces = MGFontFacesForFamily(family);
    if (faces.count == 0)
        return nil;

    NSString *bestName = nil;
    CGFloat bestScore = CGFLOAT_MAX;
    for (NSDictionary *face in faces) {
        CGFloat faceWeight = [face[@"weight"] doubleValue];
        BOOL faceItalic = [face[@"italic"] boolValue];

        // The italic penalty exceeds the widest possible weight distance (2.0),
        // which makes the slant match strictly dominant over the weight match.
        CGFloat score = fabs(faceWeight - weight) + (faceItalic == italic ? 0.0 : 4.0);
        if (score < bestScore) {
            bestScore = score;
            bestName = face[@"name"];
        }
    }
    return bestName;
}

#pragma mark -

@implementation MGFontManager

+ (NSString *)fontsDirectory {
    return [MGStoragePaths fontsDirectory];
}

#pragma mark - Registration

+ (void)registerImportedFonts {
    NSString *directory = [self fontsDirectory];
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil];
    NSMutableSet<NSString *> *families = [NSMutableSet set];

    for (NSString *entry in entries) {
        if (!MGFontPathHasFontExtension(entry))
            continue;

        NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:entry]];
        NSString *family = nil;
        if (!MGFontInspectFile(url, &family, NULL)) {
            MGWarnLog(@"Fonts", @"Skipping unreadable font file %@", entry);
            continue;
        }

        CFErrorRef error = NULL;
        // Already-registered files report kCTFontManagerErrorAlreadyRegistered,
        // which is success as far as callers are concerned -- this method is
        // deliberately idempotent so it can run again after every import.
        if (!CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error)) {
            CFIndex code = error ? CFErrorGetCode(error) : 0;
            if (code != kCTFontManagerErrorAlreadyRegistered)
                MGWarnLog(@"Fonts", @"Failed to register %@ (code %ld)", entry, (long)code);
        }
        if (error)
            CFRelease(error);

        [families addObject:family];
    }

    mg_installedFamilies = families;
    MGFontInvalidateCaches();
}

+ (NSSet<NSString *> *)installedFamiliesRegisteringIfNeeded {
    if (!mg_installedFamilies)
        [self registerImportedFonts];
    return mg_installedFamilies ?: [NSSet set];
}

#pragma mark - Listing

+ (NSArray<MGFontFile *> *)importedFonts {
    [self registerImportedFonts];

    NSString *directory = [self fontsDirectory];
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil];
    NSMutableArray<MGFontFile *> *files = [NSMutableArray array];

    for (NSString *entry in entries) {
        if (!MGFontPathHasFontExtension(entry))
            continue;

        NSString *path = [directory stringByAppendingPathComponent:entry];
        NSString *family = nil;
        NSString *postScript = nil;
        MGFontInspectFile([NSURL fileURLWithPath:path], &family, &postScript);

        MGFontFile *file = [[MGFontFile alloc] init];
        file.fileName = entry;
        file.familyName = family;
        file.postScriptName = postScript;
        file.byteSize = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize;
        [files addObject:file];
    }

    [files sortUsingComparator:^NSComparisonResult(MGFontFile *lhs, MGFontFile *rhs) {
        NSComparisonResult byFamily = [(lhs.familyName ?: @"") localizedCaseInsensitiveCompare:rhs.familyName ?: @""];
        if (byFamily != NSOrderedSame)
            return byFamily;
        return [lhs.fileName localizedCaseInsensitiveCompare:rhs.fileName];
    }];
    return files;
}

+ (NSArray<NSString *> *)importedFamilyNames {
    NSMutableOrderedSet<NSString *> *families = [NSMutableOrderedSet orderedSet];
    for (MGFontFile *file in [self importedFonts]) {
        if (file.familyName.length > 0)
            [families addObject:file.familyName];
    }
    [families sortUsingComparator:^NSComparisonResult(NSString *lhs, NSString *rhs) {
        return [lhs localizedCaseInsensitiveCompare:rhs];
    }];
    return families.array;
}

+ (NSArray<MGFontFace *> *)facesInFamily:(NSString *)familyName {
    if (familyName.length == 0)
        return @[];
    [self installedFamiliesRegisteringIfNeeded];

    NSMutableArray<MGFontFace *> *faces = [NSMutableArray array];
    for (NSDictionary *entry in MGFontFacesForFamily(familyName)) {
        MGFontFace *face = [[MGFontFace alloc] init];
        face.postScriptName = entry[@"name"];
        face.weight = [entry[@"weight"] doubleValue];
        face.italic = [entry[@"italic"] boolValue];
        NSString *declaredStyle = entry[@"style"];
        face.styleName = declaredStyle.length > 0 ? declaredStyle : MGFontDerivedStyleName(face.weight, face.italic);
        [faces addObject:face];
    }

    [faces sortUsingComparator:^NSComparisonResult(MGFontFace *lhs, MGFontFace *rhs) {
        if (lhs.italic != rhs.italic)
            return lhs.italic ? NSOrderedDescending : NSOrderedAscending;
        if (lhs.weight != rhs.weight)
            return lhs.weight < rhs.weight ? NSOrderedAscending : NSOrderedDescending;
        return [lhs.postScriptName localizedCaseInsensitiveCompare:rhs.postScriptName];
    }];
    return faces;
}

#pragma mark - Import & delete

+ (MGFontFile *)importFontAtURL:(NSURL *)url error:(NSError **)error {
    // Files handed over by the document picker live outside the sandbox until
    // they are copied, so the security scope has to be held for the whole read.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        if (!MGFontPathHasFontExtension(url.path)) {
            if (error)
                *error = MGFontMakeError(MGFontErrorNotAFont, MGL(@"FONT_ERROR_NOT_A_FONT"));
            return nil;
        }

        NSString *family = nil;
        NSString *postScript = nil;
        if (!MGFontInspectFile(url, &family, &postScript)) {
            if (error)
                *error = MGFontMakeError(MGFontErrorNotAFont, MGL(@"FONT_ERROR_UNPARSEABLE"));
            return nil;
        }

        NSString *directory = [self fontsDirectory];
        NSString *fileName = url.lastPathComponent;
        NSString *destination = [directory stringByAppendingPathComponent:fileName];
        if ([NSFileManager.defaultManager fileExistsAtPath:destination]) {
            if (error)
                *error = MGFontMakeError(MGFontErrorAlreadyImported,
                                          [NSString stringWithFormat:MGL(@"FONT_ERROR_ALREADY_IMPORTED_FORMAT"), fileName]);
            return nil;
        }

        NSError *copyError = nil;
        if (![NSFileManager.defaultManager copyItemAtPath:url.path toPath:destination error:&copyError]) {
            if (error)
                *error = MGFontMakeError(MGFontErrorCopyFailed, copyError.localizedDescription);
            return nil;
        }

        CFErrorRef registerError = NULL;
        NSURL *destinationURL = [NSURL fileURLWithPath:destination];
        BOOL registered = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)destinationURL,
                                                           kCTFontManagerScopeProcess, &registerError);
        CFIndex code = registerError ? CFErrorGetCode(registerError) : 0;
        if (registerError)
            CFRelease(registerError);

        if (!registered && code != kCTFontManagerErrorAlreadyRegistered) {
            // Leaving an unusable file behind would keep failing on every
            // launch, so back the copy out.
            [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
            if (error)
                *error = MGFontMakeError(MGFontErrorRegistrationFailed,
                                          MGL(@"FONT_ERROR_REGISTRATION_FAILED"));
            return nil;
        }

        MGFontFile *file = [[MGFontFile alloc] init];
        file.fileName = fileName;
        file.familyName = family;
        file.postScriptName = postScript;
        file.byteSize = [NSFileManager.defaultManager attributesOfItemAtPath:destination error:nil].fileSize;

        mg_installedFamilies = nil;
        MGFontInvalidateCaches();
        MGLog(@"Fonts", @"Imported %@ (family %@)", fileName, family);
        return file;
    } @finally {
        if (scoped)
            [url stopAccessingSecurityScopedResource];
    }
}

+ (BOOL)removeFontFile:(MGFontFile *)file error:(NSError **)error {
    NSString *path = [[self fontsDirectory] stringByAppendingPathComponent:file.fileName];
    NSURL *url = [NSURL fileURLWithPath:path];

    CFErrorRef unregisterError = NULL;
    CTFontManagerUnregisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &unregisterError);
    if (unregisterError)
        CFRelease(unregisterError);

    NSError *removeError = nil;
    if (![NSFileManager.defaultManager removeItemAtPath:path error:&removeError]) {
        if (error)
            *error = removeError;
        return NO;
    }

    mg_installedFamilies = nil;
    MGFontInvalidateCaches();

    // Another file may still provide the same family (a family is usually split
    // across one file per weight), so only drop the selection once the family
    // has genuinely gone.
    NSString *selected = MGPreferenceObjectForKey(kMGPrefInterfaceCustomFont);
    if ([selected isKindOfClass:[NSString class]] && selected.length > 0) {
        if (![[self installedFamiliesRegisteringIfNeeded] containsObject:selected])
            [self setSelectedFamilyName:nil];
    }

    MGLog(@"Fonts", @"Removed font file %@", file.fileName);
    return YES;
}

#pragma mark - Selection

+ (NSString *)selectedFamilyName {
    os_unfair_lock_lock(&mg_stateLock);
    BOOL loaded = mg_activeFamilyLoaded;
    NSString *family = mg_activeFamily;
    os_unfair_lock_unlock(&mg_stateLock);
    if (loaded)
        return family;

    // Resolved outside the lock: registration touches the file system, and it
    // re-enters MGFontInvalidateCaches, which takes the same lock.
    NSString *resolved = nil;
    NSString *stored = MGPreferenceObjectForKey(kMGPrefInterfaceCustomFont);
    if ([stored isKindOfClass:[NSString class]] && stored.length > 0) {
        if ([[self installedFamiliesRegisteringIfNeeded] containsObject:stored]) {
            resolved = stored;
        } else {
            // The file backing the preference is gone (deleted outside MartyGram,
            // or the import was rolled back). Fall back rather than resolving
            // every lookup against a family that no longer exists.
            MGWarnLog(@"Fonts", @"Selected family %@ is not installed, using the default font", stored);
        }
    }

    os_unfair_lock_lock(&mg_stateLock);
    mg_activeFamily = resolved;
    mg_activeFamilyLoaded = YES;
    os_unfair_lock_unlock(&mg_stateLock);
    return resolved;
}

+ (void)setSelectedFamilyName:(NSString *)familyName {
    MGPreferenceSetObject(familyName.length > 0 ? familyName : @"", kMGPrefInterfaceCustomFont);
    MGFontInvalidateCaches();
}

+ (BOOL)isActive {
    return [self selectedFamilyName].length > 0;
}

#pragma mark - Resolution

+ (UIFont *)fontOfSize:(CGFloat)size weight:(UIFontWeight)weight italic:(BOOL)italic {
    NSString *family = [self selectedFamilyName];
    if (family.length == 0)
        return nil;
    return [self fontInFamily:family size:size weight:weight italic:italic];
}

+ (UIFont *)fontInFamily:(NSString *)family size:(CGFloat)size weight:(UIFontWeight)weight italic:(BOOL)italic {
    if (family.length == 0)
        return nil;
    // Sizes arrive from layout code and can carry fractional noise, which would
    // make the cache miss constantly. Rounding to a tenth of a point keys the
    // cache tightly without any visible difference.
    CGFloat roundedSize = round(size * 10.0) / 10.0;
    NSString *key = [NSString stringWithFormat:@"%@|%.1f|%.2f|%d", family, roundedSize, (double)weight, italic];

    UIFont *cached = [MGFontCache() objectForKey:key];
    if (cached)
        return cached;

    NSString *faceName = MGFontBestFaceInFamily(family, weight, italic);
    if (faceName.length == 0)
        return nil;

    UIFont *font = [UIFont fontWithName:faceName size:roundedSize];
    if (!font)
        return nil;

    [MGFontCache() setObject:font forKey:key];
    return font;
}

@end
