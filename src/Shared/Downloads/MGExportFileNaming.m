#import "MGExportFileNaming.h"

#import "MGStrings.h"
#import "../../Utils.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"

NSString *const kMGExportNamePartsKey = @"downloads_filename_parts";
NSString *const kMGExportNameSeparatorKey = @"downloads_filename_separator";
NSString *const kMGExportNameDateStyleKey = @"downloads_filename_date_style";
NSString *const kMGExportNamePhotosKey = @"downloads_filename_photos";
NSString *const kMGExportNameShareKey = @"downloads_filename_share";

NSString *const MGExportNamePartUsername = @"username";
NSString *const MGExportNamePartSource = @"source";
NSString *const MGExportNamePartPostedDate = @"posted_date";
NSString *const MGExportNamePartSavedDate = @"saved_date";
NSString *const MGExportNamePartPostID = @"post_id";

// Longest single part kept in a name, so one odd value cannot push the whole
// name past the file system's 255-byte limit.
static NSUInteger const kMGExportPartMaxLength = 64;
// Leftover share folders older than this are removed on the next export.
static NSTimeInterval const kMGExportTemporaryLifetime = 60.0 * 60.0;

NSArray<NSString *> *MGExportNameAllParts(void) {
    return @[ MGExportNamePartUsername, MGExportNamePartSource, MGExportNamePartPostedDate, MGExportNamePartSavedDate, MGExportNamePartPostID ];
}

NSArray<NSString *> *MGExportNameEnabledParts(void) {
    NSString *stored = [MGUtils getStringPref:kMGExportNamePartsKey];
    NSArray<NSString *> *known = MGExportNameAllParts();
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *raw in [stored ?: @"" componentsSeparatedByString:@","]) {
        NSString *part = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([known containsObject:part] && ![parts containsObject:part]) {
            [parts addObject:part];
        }
    }
    return parts;
}

void MGExportNameSetEnabledParts(NSArray<NSString *> *parts) {
    NSString *value = [parts ?: @[] componentsJoinedByString:@","];
    [[NSUserDefaults standardUserDefaults] setObject:value forKey:MGEffectivePreferenceKey(kMGExportNamePartsKey)];
}

NSString *MGExportNamePartTitle(NSString *part) {
    if ([part isEqualToString:MGExportNamePartUsername])
        return MGL(@"DOWNLOADS_FILE_NAMES_PART_USERNAME_TITLE");
    if ([part isEqualToString:MGExportNamePartSource])
        return MGL(@"DOWNLOADS_FILE_NAMES_PART_SOURCE_TITLE");
    if ([part isEqualToString:MGExportNamePartPostedDate])
        return MGL(@"DOWNLOADS_FILE_NAMES_PART_POSTED_DATE_TITLE");
    if ([part isEqualToString:MGExportNamePartSavedDate])
        return MGL(@"DOWNLOADS_FILE_NAMES_PART_SAVED_DATE_TITLE");
    if ([part isEqualToString:MGExportNamePartPostID])
        return MGL(@"DOWNLOADS_FILE_NAMES_PART_POST_ID_TITLE");
    return part;
}

BOOL MGExportNamingAppliesToDestination(MGDownloadDestination destination) {
    switch (destination) {
    case MGDownloadDestinationPhotos:
        return [MGUtils getBoolPref:kMGExportNamePhotosKey];
    case MGDownloadDestinationShare:
        return [MGUtils getBoolPref:kMGExportNameShareKey];
    default:
        return NO;
    }
}

static NSString *MGExportSeparator(void) {
    NSString *value = [MGUtils getStringPref:kMGExportNameSeparatorKey];
    if ([value isEqualToString:@"dash"])
        return @"-";
    if ([value isEqualToString:@"space"])
        return @" ";
    return @"_";
}

static NSDateFormatter *MGExportDateFormatter(NSString *format) {
    static NSMutableDictionary<NSString *, NSDateFormatter *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
    });
    @synchronized(cache) {
        NSDateFormatter *formatter = cache[format];
        if (!formatter) {
            formatter = [[NSDateFormatter alloc] init];
            formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.timeZone = [NSTimeZone localTimeZone];
            formatter.dateFormat = format;
            cache[format] = formatter;
        }
        return formatter;
    }
}

static NSString *MGExportDateString(NSDate *date, NSString *separator) {
    NSString *style = [MGUtils getStringPref:kMGExportNameDateStyleKey];
    if ([style isEqualToString:@"compact"])
        return [MGExportDateFormatter(@"yyyyMMddHHmmss") stringFromDate:date];
    NSString *day = [MGExportDateFormatter(@"yyyy-MM-dd") stringFromDate:date];
    if ([style isEqualToString:@"date"])
        return day;
    // Dots in the time, as macOS screenshots do: colons are not allowed in Files.
    return [NSString stringWithFormat:@"%@%@%@", day, separator, [MGExportDateFormatter(@"HH.mm.ss") stringFromDate:date]];
}

/// One part made safe for a file name: no path separators, colons, reserved
/// characters or control characters, and no leading dot that would hide the file.
static NSString *MGExportSanitizedPart(NSString *raw) {
    if (raw.length == 0)
        return @"";
    NSMutableCharacterSet *invalid = [NSMutableCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
    [invalid formUnionWithCharacterSet:NSCharacterSet.controlCharacterSet];
    [invalid formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    NSString *cleaned = [[raw componentsSeparatedByCharactersInSet:invalid] componentsJoinedByString:@"-"];
    cleaned = [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .-"]];
    if (cleaned.length > kMGExportPartMaxLength) {
        NSRange range = [cleaned rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, kMGExportPartMaxLength)];
        cleaned = [cleaned substringWithRange:range];
    }
    return cleaned;
}

static NSString *MGExportSourceLabel(MGGallerySaveMetadata *metadata) {
    MGGallerySource source = metadata ? (MGGallerySource)metadata.source : MGGallerySourceOther;
    return [MGGalleryFile labelForSource:source];
}

NSString *MGExportFileNameStem(MGGallerySaveMetadata *metadata, NSString *sourceFileName) {
    NSArray<NSString *> *parts = MGExportNameEnabledParts();
    if (parts.count == 0)
        return nil;

    // Default names stamp the posted date with the save time when Instagram gave
    // none, so a posted date equal to the save time is not a real one. A Gallery
    // original's own name still holds both dates, which metadata rebuilt from the
    // Gallery row loses.
    NSDate *saved = metadata.importCapturedDate;
    NSDate *posted = metadata.importPostedDate;
    BOOL postedKnown = posted && !(saved && fabs([posted timeIntervalSinceDate:saved]) < 1.0);
    if (!postedKnown) {
        NSDate *parsedSaved = nil;
        NSDate *parsedPosted = nil;
        if (MGGalleryParseMartyGramFilenameDates(sourceFileName, &parsedSaved, &parsedPosted)) {
            saved = parsedSaved;
            posted = parsedPosted;
        }
    }
    NSDate *now = [NSDate date];
    saved = saved ?: now;
    posted = posted ?: saved;

    NSString *separator = MGExportSeparator();
    NSMutableArray<NSString *> *components = [NSMutableArray array];
    for (NSString *part in parts) {
        NSString *value = nil;
        if ([part isEqualToString:MGExportNamePartUsername]) {
            value = metadata.sourceUsername;
            // "audio" is the placeholder older audio saves carry instead of a handle.
            if ([value.lowercaseString isEqualToString:@"audio"])
                value = nil;
            // A name that is not a handle, such as a song's artist.
            if (value.length == 0)
                value = metadata.importFileNameStem;
            // Without a username the source still says where the file came from,
            // unless the user already shows it as its own part.
            if (value.length == 0 && ![parts containsObject:MGExportNamePartSource])
                value = MGExportSourceLabel(metadata);
        } else if ([part isEqualToString:MGExportNamePartSource]) {
            value = MGExportSourceLabel(metadata);
        } else if ([part isEqualToString:MGExportNamePartPostedDate]) {
            value = MGExportDateString(posted, separator);
        } else if ([part isEqualToString:MGExportNamePartSavedDate]) {
            value = MGExportDateString(saved, separator);
        } else if ([part isEqualToString:MGExportNamePartPostID]) {
            value = metadata.sourceMediaCode.length ? metadata.sourceMediaCode : metadata.sourceMediaPK;
        }
        NSString *clean = MGExportSanitizedPart(value);
        if (clean.length > 0)
            [components addObject:clean];
    }
    if (components.count == 0)
        return nil;
    return [components componentsJoinedByString:separator];
}

NSString *MGExportFileNameAppendingIndex(NSString *stem, NSInteger position) {
    return [NSString stringWithFormat:@"%@%@%ld", stem, MGExportSeparator(), (long)position];
}

NSString *MGExportUniquePath(NSString *directory, NSString *stem, NSString *extension, NSString *ownPath) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *(^pathFor)(NSString *) = ^NSString *(NSString *name) {
        NSString *file = extension.length ? [name stringByAppendingPathExtension:extension] : name;
        return [directory stringByAppendingPathComponent:file];
    };
    NSString *candidate = pathFor(stem);
    for (NSInteger position = 2; [fm fileExistsAtPath:candidate] && ![candidate isEqualToString:ownPath]; position++) {
        candidate = pathFor(MGExportFileNameAppendingIndex(stem, position));
    }
    return candidate;
}

static NSString *MGExportTemporaryRoot(void) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"MartyGramExport"];
}

static void MGExportPruneTemporaryRoot(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = MGExportTemporaryRoot();
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-kMGExportTemporaryLifetime];
    for (NSString *name in [fm contentsOfDirectoryAtPath:root error:nil] ?: @[]) {
        NSString *path = [root stringByAppendingPathComponent:name];
        NSDate *modified = [fm attributesOfItemAtPath:path error:nil][NSFileModificationDate];
        if (modified && [modified compare:cutoff] == NSOrderedAscending)
            [fm removeItemAtPath:path error:nil];
    }
}

NSArray<NSURL *> *MGExportShareableFileURLs(NSArray<NSURL *> *fileURLs, NSArray<MGGallerySaveMetadata *> *metadata, MGDownloadDestination destination) {
    if (fileURLs.count == 0 || !MGExportNamingAppliesToDestination(destination))
        return fileURLs ?: @[];

    MGExportPruneTemporaryRoot();
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *directory = [MGExportTemporaryRoot() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil])
        return fileURLs;

    NSMutableArray<NSURL *> *result = [NSMutableArray arrayWithCapacity:fileURLs.count];
    [fileURLs enumerateObjectsUsingBlock:^(NSURL *fileURL, NSUInteger index, BOOL *stop) {
        MGGallerySaveMetadata *meta = index < metadata.count ? metadata[index] : nil;
        if ([meta isKindOfClass:NSNull.class])
            meta = nil;
        NSString *stem = fileURL.isFileURL ? MGExportFileNameStem(meta, fileURL.lastPathComponent) : nil;
        if (stem.length == 0) {
            [result addObject:fileURL];
            return;
        }
        NSString *target = MGExportUniquePath(directory, stem, fileURL.pathExtension, nil);
        NSURL *targetURL = [NSURL fileURLWithPath:target];
        // A hard link costs nothing and leaves the original alone; a copy (an APFS
        // clone) covers the case where the two sit on different volumes.
        if ([fm linkItemAtURL:fileURL toURL:targetURL error:nil] || [fm copyItemAtURL:fileURL toURL:targetURL error:nil]) {
            [result addObject:targetURL];
        } else {
            [result addObject:fileURL];
        }
    }];
    return result;
}

NSURL *MGExportShareableFileURL(NSURL *fileURL, MGGallerySaveMetadata *metadata, MGDownloadDestination destination) {
    if (!fileURL)
        return fileURL;
    NSArray *meta = metadata ? @[ metadata ] : @[];
    return MGExportShareableFileURLs(@[ fileURL ], meta, destination).firstObject ?: fileURL;
}

NSString *MGExportFileNamePreview(void) {
    MGGallerySaveMetadata *sample = [[MGGallerySaveMetadata alloc] init];
    sample.source = MGGallerySourceFeed;
    sample.sourceUsername = @"instagram";
    sample.sourceMediaCode = @"C9xQ2mLpR4k";
    NSDate *now = [NSDate date];
    sample.importCapturedDate = now;
    sample.importPostedDate = [now dateByAddingTimeInterval:-26.0 * 60.0 * 60.0];
    NSString *stem = MGExportFileNameStem(sample, nil);
    return [(stem.length ? stem : sample.sourceUsername) stringByAppendingPathExtension:@"jpg"];
}
