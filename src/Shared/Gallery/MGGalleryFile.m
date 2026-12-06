#import "MGStrings.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <ctype.h>
#import <math.h>

#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "MGGalleryCoreDataStack.h"
#import "MGGalleryFile.h"
#import "MGGalleryOriginController.h"
#import "MGGalleryPaths.h"

static CGFloat const kThumbnailSize = 300.0;

static NSCache<NSString *, UIImage *> *MGGalleryThumbnailCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 2000;
        cache.totalCostLimit = 64 * 1024 * 1024; // 64 MB
    });
    return cache;
}

static dispatch_queue_t MGGalleryThumbnailStateQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.martygram.gallery.thumbnail-state", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

// Reads and decodes off the main thread. UIImage(contentsOfFile:) only maps the
// file and defers the JPEG decode to the CA commit, so a grid that loads
// thumbnails inside cellForItemAtIndexPath pays a decode per cell on the main
// thread while scrolling. Loads run here instead.
// Serial on purpose. A fast scroll enqueues a load for every cell that passes,
// and each block does blocking file I/O -- on a concurrent queue GCD reacts to
// the blocked threads by spawning more, up to dozens, which saturates every core
// and starves the main thread that the scroll is running on. Decoding a 300px
// thumbnail is ~1ms, so one queue drains a backlog fast enough and costs the
// scroll nothing.
static dispatch_queue_t MGGalleryThumbnailLoadQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                             QOS_CLASS_USER_INITIATED, 0);
        queue = dispatch_queue_create("com.martygram.gallery.thumbnail-load", attr);
    });
    return queue;
}

static dispatch_queue_t MGGalleryThumbnailRenderQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                             QOS_CLASS_UTILITY, 0);
        queue = dispatch_queue_create("com.martygram.gallery.thumbnail-render", attr);
    });
    return queue;
}

// Forces the decode now, so what lands in the cache is a ready-to-draw bitmap
// and the main thread only has to blit it.
static UIImage *MGGalleryDecodedImage(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) {
        return image;
    }
    size_t width = CGImageGetWidth(cgImage);
    size_t height = CGImageGetHeight(cgImage);
    if (width == 0 || height == 0) {
        return image;
    }

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, colorSpace,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        return image;
    }

    CGContextDrawImage(context, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), cgImage);
    CGImageRef decoded = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!decoded) {
        return image;
    }

    UIImage *result = [UIImage imageWithCGImage:decoded scale:image.scale orientation:image.imageOrientation];
    CGImageRelease(decoded);
    return result;
}

static NSUInteger MGGalleryImageCacheCost(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (cgImage) {
        return CGImageGetHeight(cgImage) * CGImageGetBytesPerRow(cgImage);
    }
    return (NSUInteger)(image.size.width * image.size.height * 4.0);
}

static void MGGalleryCacheThumbnail(UIImage *image, NSString *thumbPath) {
    if (!image || thumbPath.length == 0) {
        return;
    }
    [MGGalleryThumbnailCache() setObject:image forKey:thumbPath cost:MGGalleryImageCacheCost(image)];
}

static NSMutableDictionary<NSString *, NSMutableArray<void (^)(BOOL success)> *> *MGGalleryThumbnailCompletions(void) {
    static NSMutableDictionary<NSString *, NSMutableArray<void (^)(BOOL success)> *> *completions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        completions = [NSMutableDictionary dictionary];
    });
    return completions;
}

static NSString *MGGalleryNormalizedExtension(NSString *_Nullable origExt, MGGalleryMediaType mediaType) {
    NSString *e = origExt.length ? origExt.lowercaseString : @"";
    static NSSet<NSString *> *imageExts;
    static NSSet<NSString *> *videoExts;
    static NSSet<NSString *> *audioExts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imageExts = [NSSet setWithArray:@[ @"jpg", @"jpeg", @"png", @"heic", @"webp", @"gif" ]];
        videoExts = [NSSet setWithArray:@[ @"mp4", @"mov", @"m4v", @"webm" ]];
        audioExts = [NSSet setWithArray:@[ @"m4a", @"aac", @"mp3", @"wav", @"caf", @"aiff", @"flac", @"opus", @"ogg" ]];
    });
    // Only keep the original extension when it belongs to the SAME category as the
    // requested media type. Otherwise we'd e.g. keep a ".mp4" extension for audio
    // (audio extracted from a video container), which makes the file look like a
    // video to every downstream extension-based check and breaks duplicate detection.
    if (e.length > 0 && e.length <= 5) {
        if (mediaType == MGGalleryMediaTypeAudio && [audioExts containsObject:e])
            return e;
        if (mediaType == MGGalleryMediaTypeVideo && [videoExts containsObject:e])
            return e;
        if (mediaType == MGGalleryMediaTypeImage && [imageExts containsObject:e]) {
            return [e isEqualToString:@"jpeg"] ? @"jpg" : e;
        }
    }
    if (mediaType == MGGalleryMediaTypeAudio)
        return @"m4a";
    return (mediaType == MGGalleryMediaTypeVideo) ? @"mp4" : @"jpg";
}

static NSString *MGGallerySourceSlug(MGGallerySource source) {
    switch (source) {
    case MGGallerySourceFeed:
        return @"feed";
    case MGGallerySourceStories:
        return @"story";
    case MGGallerySourceReels:
        return @"reel";
    case MGGallerySourceProfile:
        return @"profile-photo";
    case MGGallerySourceDMs:
        return @"dms";
    case MGGallerySourceThumbnail:
        return @"thumbnail";
    case MGGallerySourceInstants:
        return @"instants";
    case MGGallerySourceAudioPage:
        return @"audio-page";
    case MGGallerySourceComments:
        return @"comments";
    case MGGallerySourceOther:
    default:
        return @"other";
    }
}

/// Path component for a canonical web post/reel link (`/p/` or `/reel/`). Stories are intentionally excluded — they use `/stories/<user>/<pk>/` instead, built separately. Returns nil for sources that have no shareable post link.
static NSString *MGGalleryPostPathComponentForSource(MGGallerySource source) {
    switch (source) {
    case MGGallerySourceReels:
        return @"reel";
    case MGGallerySourceFeed:
    case MGGallerySourceProfile:
    case MGGallerySourceOther:
        return @"p";
    default:
        return nil;
    }
}

static long long MGEpochMillisecondsForDate(NSDate *date) {
    NSTimeInterval interval = [date timeIntervalSince1970];
    if (interval <= 0.0) {
        interval = [[NSDate date] timeIntervalSince1970];
    }
    return (long long)llround(interval * 1000.0);
}

/// Safe single path segment: ASCII-ish, no path separators.
static NSString *MGSanitizedGalleryUsername(NSString *raw) {
    if (!raw.length) {
        return @"";
    }
    NSMutableString *out = [NSMutableString stringWithCapacity:MIN((NSUInteger)48, raw.length)];
    NSUInteger maxLen = 48;
    [raw enumerateSubstringsInRange:NSMakeRange(0, raw.length)
                            options:NSStringEnumerationByComposedCharacterSequences
                         usingBlock:^(NSString *_Nullable substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                             if (out.length >= maxLen) {
                                 *stop = YES;
                                 return;
                             }
                             if (substring.length != 1) {
                                 [out appendString:@"_"];
                                 return;
                             }
                             unichar c = [substring characterAtIndex:0];
                             if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') {
                                 [out appendString:substring];
                             } else if (c == ' ') {
                                 [out appendString:@"_"];
                             } else {
                                 [out appendString:@"_"];
                             }
                         }];
    NSString *collapsed = [out stringByReplacingOccurrencesOfString:@"__" withString:@"_"];
    while ([collapsed containsString:@"__"]) {
        collapsed = [collapsed stringByReplacingOccurrencesOfString:@"__" withString:@"_"];
    }
    collapsed = [collapsed stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"._-"]];
    return collapsed.length ? collapsed : @"user";
}

static BOOL MGDigitsOnlyString(NSString *s) {
    if (s.length == 0) {
        return NO;
    }
    for (NSUInteger i = 0; i < s.length; i++) {
        if (!isdigit((unsigned char)[s characterAtIndex:i])) {
            return NO;
        }
    }
    return YES;
}

static NSDate *_Nullable MGParseCompactDigitDateFromString(NSString *s) {
    if (!MGDigitsOnlyString(s)) {
        return nil;
    }
    NSUInteger n = s.length;
    if (n != 8 && n != 12 && n != 14) {
        return nil;
    }
    static NSDateFormatter *fmt8;
    static NSDateFormatter *fmt12;
    static NSDateFormatter *fmt14;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt8 = [[NSDateFormatter alloc] init];
        fmt8.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt8.timeZone = [NSTimeZone localTimeZone];
        fmt8.dateFormat = @"yyyyMMdd";

        fmt12 = [[NSDateFormatter alloc] init];
        fmt12.locale = fmt8.locale;
        fmt12.timeZone = fmt8.timeZone;
        fmt12.dateFormat = @"yyyyMMddHHmm";

        fmt14 = [[NSDateFormatter alloc] init];
        fmt14.locale = fmt8.locale;
        fmt14.timeZone = fmt8.timeZone;
        fmt14.dateFormat = @"yyyyMMddHHmmss";
    });
    if (n == 14) {
        return [fmt14 dateFromString:s];
    }
    if (n == 12) {
        return [fmt12 dateFromString:s];
    }
    return [fmt8 dateFromString:s];
}

/// Parses unix epoch seconds/milliseconds, with sanity bounds to avoid confusing user ids for timestamps.
static NSDate *_Nullable MGParseEpochDateFromString(NSString *s) {
    if (!MGDigitsOnlyString(s)) {
        return nil;
    }
    if (s.length < 10 || s.length > 13) {
        return nil;
    }
    unsigned long long raw = strtoull(s.UTF8String, NULL, 10);
    if (raw == 0ULL) {
        return nil;
    }
    NSTimeInterval seconds = (s.length >= 13) ? ((NSTimeInterval)raw / 1000.0) : (NSTimeInterval)raw;
    // Keep plausible Instagram-era timestamps and avoid treating pk values as epochs.
    if (seconds < 946684800.0 || seconds > 4102444800.0) { // 2000-01-01 ... 2100-01-01
        return nil;
    }
    return [NSDate dateWithTimeIntervalSince1970:seconds];
}

/// Recognizes slug segments matching `MGGallerySourceSlug` output (feed, story, reel, ...).
/// Also recognizes Regram's own basename slugs (tv, dm-story, dm-note, post-audio, highlight-cover)
/// so imported Regram media strips the slug token instead of folding it into the username — see
/// MGRegramImporter for the full source-value → slug table.
static BOOL MGSourceFromBasenameSlug(NSString *low, MGGallerySource *out) {
    if ([low isEqualToString:@"feed"]) {
        *out = MGGallerySourceFeed;
        return YES;
    }
    if ([low isEqualToString:@"story"] || [low isEqualToString:@"stories"]) {
        *out = MGGallerySourceStories;
        return YES;
    }
    if ([low isEqualToString:@"reel"] || [low isEqualToString:@"reels"] || [low isEqualToString:@"tv"]) {
        *out = MGGallerySourceReels;
        return YES;
    }
    if ([low isEqualToString:@"profile"] || [low isEqualToString:@"profile-photo"] || [low isEqualToString:@"profilephoto"]) {
        *out = MGGallerySourceProfile;
        return YES;
    }
    if ([low isEqualToString:@"dm"] || [low isEqualToString:@"dms"] || [low isEqualToString:@"dm-story"] ||
        [low isEqualToString:@"dm-note"]) {
        *out = MGGallerySourceDMs;
        return YES;
    }
    if ([low isEqualToString:@"thumbnail"] || [low isEqualToString:@"thumb"] || [low isEqualToString:@"cover"] ||
        [low isEqualToString:@"highlight-cover"]) {
        *out = MGGallerySourceThumbnail;
        return YES;
    }
    if ([low isEqualToString:@"instant"] || [low isEqualToString:@"instants"]) {
        *out = MGGallerySourceInstants;
        return YES;
    }
    if ([low isEqualToString:@"audio"] || [low isEqualToString:@"audio-page"] || [low isEqualToString:@"audiopage"] ||
        [low isEqualToString:@"post-audio"]) {
        *out = MGGallerySourceAudioPage;
        return YES;
    }
    if ([low isEqualToString:@"comment"] || [low isEqualToString:@"comments"]) {
        *out = MGGallerySourceComments;
        return YES;
    }
    if ([low isEqualToString:@"other"]) {
        *out = MGGallerySourceOther;
        return YES;
    }
    return NO;
}

void MGGalleryApplyImportHeuristicsFromFilename(NSString *fileName, MGGallerySaveMetadata *m) {
    if (!fileName.length || !m) {
        return;
    }
    NSString *stem = [fileName lastPathComponent].stringByDeletingPathExtension;
    if (stem.length == 0) {
        return;
    }

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *p in [stem componentsSeparatedByString:@"_"]) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length > 0) {
            [parts addObject:t];
        }
    }
    if (parts.count == 0) {
        return;
    }

    BOOL hasLeadEpoch = NO;
    NSDate *leadEpochDate = MGParseEpochDateFromString(parts.firstObject);
    if (leadEpochDate) {
        hasLeadEpoch = YES;
        if (!m.importCapturedDate) {
            m.importCapturedDate = leadEpochDate;
        }
        [parts removeObjectAtIndex:0];
    }
    // Files the user imported into Regram keep their original name behind an import stamp:
    // `<epoch>_<UUID>_<original name>`. Drop the UUID so it is not read as a username. When the
    // original name is itself a saved-media name, its own leading epoch is the real save time and
    // wins over the stamp. Only a millisecond (13-digit) epoch counts there: a 10-digit user pk
    // would also parse as seconds.
    if (hasLeadEpoch && parts.count > 1 && [[NSUUID alloc] initWithUUIDString:parts.firstObject]) {
        [parts removeObjectAtIndex:0];
        NSDate *originalEpochDate = (parts.count > 1 && parts.firstObject.length == 13) ? MGParseEpochDateFromString(parts.firstObject) : nil;
        if (originalEpochDate) {
            m.importCapturedDate = originalEpochDate;
            [parts removeObjectAtIndex:0];
        }
    }
    if (parts.count == 0) {
        return;
    }

    BOOL hasTrailDate = NO;
    NSDate *trailDate = MGParseCompactDigitDateFromString(parts.lastObject);
    if (trailDate) {
        hasTrailDate = YES;
        if (!m.importPostedDate) {
            m.importPostedDate = trailDate;
        }
        // Backward-compatible fallback: if no epoch/save-time token exists, use trailing date.
        if (!m.importCapturedDate) {
            m.importCapturedDate = trailDate;
        }
        [parts removeLastObject];
    }
    if (parts.count == 0) {
        return;
    }

    NSString *slugLow = parts.lastObject.lowercaseString;
    MGGallerySource slugSource = MGGallerySourceOther;
    if (MGSourceFromBasenameSlug(slugLow, &slugSource)) {
        if (m.source == (int16_t)MGGallerySourceOther) {
            m.source = (int16_t)slugSource;
        }
        [parts removeLastObject];
    }
    if (parts.count == 0) {
        return;
    }

    // Only auto-fill a username when the filename matches MartyGram's own export layout
    // (epoch_user_slug_date — see MGFileNameForMedia). For arbitrary Files, leave the username
    // blank rather than guessing a handle from an unrelated file name.
    if (!(hasLeadEpoch && hasTrailDate)) {
        return;
    }

    // The remaining parts are the username region. A leading digits-only token is the user pk;
    // rejoin everything after it with "_" so usernames containing underscores survive (this is
    // the inverse of MGSanitizedGalleryUsername).
    NSUInteger usernameStart = 0;
    if (parts.count >= 2 && MGDigitsOnlyString(parts[0])) {
        if (!m.sourceUserPK.length) {
            m.sourceUserPK = parts[0];
        }
        usernameStart = 1;
    }
    NSArray<NSString *> *usernameParts =
        [parts subarrayWithRange:NSMakeRange(usernameStart, parts.count - usernameStart)];
    NSString *username = [usernameParts componentsJoinedByString:@"_"];
    if (username.length == 0) {
        return;
    }
    if (MGDigitsOnlyString(username)) {
        if (!m.sourceUserPK.length) {
            m.sourceUserPK = username;
        }
    } else if (!m.sourceUsername.length) {
        m.sourceUsername = username;
        [MGGalleryOriginController populateProfileMetadata:m username:username user:nil];
    }
}

NSString *MGFileNameForMedia(NSURL *fileURL,
                              MGGalleryMediaType mediaType,
                              MGGallerySaveMetadata *_Nullable metadata) {
    NSString *orig = fileURL.lastPathComponent ?: @"";
    NSString *origExt = orig.pathExtension;
    NSString *ext = MGGalleryNormalizedExtension(origExt, mediaType);

    static NSDateFormatter *compactDateFmt;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        compactDateFmt = [[NSDateFormatter alloc] init];
        compactDateFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        compactDateFmt.timeZone = [NSTimeZone localTimeZone];
        compactDateFmt.dateFormat = @"yyyyMMddHHmmss";
    });
    NSDate *saveDate = metadata.importCapturedDate ?: [NSDate date];
    if (metadata && !metadata.importCapturedDate) {
        metadata.importCapturedDate = saveDate;
    }
    NSDate *postedDate = metadata.importPostedDate ?: saveDate;
    if (metadata && !metadata.importPostedDate) {
        metadata.importPostedDate = postedDate;
    }
    NSString *dateCompact = [compactDateFmt stringFromDate:postedDate];
    NSString *epoch = [NSString stringWithFormat:@"%lld", MGEpochMillisecondsForDate(saveDate)];

    MGGallerySource src = metadata ? (MGGallerySource)metadata.source : MGGallerySourceOther;
    NSString *slug = MGGallerySourceSlug(src);
    NSString *user = @"media";

    if (metadata.importFileNameStem.length > 0) {
        NSString *sanitizedStem = MGSanitizedGalleryUsername(metadata.importFileNameStem);
        if (sanitizedStem.length > 0) {
            user = sanitizedStem;
        }
    } else if (metadata.sourceUsername.length > 0) {
        NSString *sanitizedUser = MGSanitizedGalleryUsername(metadata.sourceUsername);
        if (sanitizedUser.length > 0) {
            user = sanitizedUser;
        }
    }

    return [NSString stringWithFormat:@"%@_%@_%@_%@.%@", epoch, user, slug, dateCompact, ext];
}

BOOL MGGalleryParseMartyGramFilenameDates(NSString *fileName, NSDate **savedDate, NSDate **postedDate) {
    NSString *stem = fileName.lastPathComponent.stringByDeletingPathExtension;
    NSArray<NSString *> *parts = [stem componentsSeparatedByString:@"_"];
    if (parts.count < 3) {
        return NO;
    }
    NSDate *saved = MGParseEpochDateFromString(parts.firstObject);
    NSDate *posted = MGParseCompactDigitDateFromString(parts.lastObject);
    if (!saved || !posted) {
        return NO;
    }
    if (savedDate) {
        *savedDate = saved;
    }
    if (postedDate) {
        *postedDate = posted;
    }
    return YES;
}

@implementation MGGalleryFile

@dynamic identifier;
@dynamic relativePath;
@dynamic mediaType;
@dynamic source;
@dynamic dateAdded;
@dynamic fileSize;
@dynamic isFavorite;
@dynamic isAutoSave;
@dynamic folderPath;
@dynamic customName;
@dynamic sourceUsername;
@dynamic sourceUserPK;
@dynamic sourceProfileURLString;
@dynamic sourceMediaPK;
@dynamic sourceMediaCode;
@dynamic sourceMediaURLString;
@dynamic pixelWidth;
@dynamic pixelHeight;
@dynamic durationSeconds;
@dynamic ownerAccountPK;
@dynamic ownerUsername;

#pragma mark - Save to Gallery

+ (MGGalleryFile *)saveFileToGallery:(NSURL *)fileURL
                               source:(MGGallerySource)source
                            mediaType:(MGGalleryMediaType)mediaType
                                error:(NSError **)error {
    return [self saveFileToGallery:fileURL source:source mediaType:mediaType folderPath:nil metadata:nil error:error];
}

+ (MGGalleryFile *)saveFileToGallery:(NSURL *)fileURL
                               source:(MGGallerySource)source
                            mediaType:(MGGalleryMediaType)mediaType
                           folderPath:(NSString *)folderPath
                                error:(NSError **)error {
    return [self saveFileToGallery:fileURL source:source mediaType:mediaType folderPath:folderPath metadata:nil error:error];
}

+ (void)applyMetadata:(nullable MGGallerySaveMetadata *)metadata toFile:(MGGalleryFile *)file fallbackSource:(MGGallerySource)fallbackSource {
    if (metadata) {
        file.source = metadata.source;
        file.sourceUsername = metadata.sourceUsername.length ? metadata.sourceUsername : nil;
        file.sourceUserPK = metadata.sourceUserPK.length ? metadata.sourceUserPK : nil;
        file.sourceProfileURLString = metadata.sourceProfileURLString.length ? metadata.sourceProfileURLString : nil;
        file.sourceMediaPK = metadata.sourceMediaPK.length ? metadata.sourceMediaPK : nil;
        file.sourceMediaCode = metadata.sourceMediaCode.length ? metadata.sourceMediaCode : nil;
        file.sourceMediaURLString = metadata.sourceMediaURLString.length ? metadata.sourceMediaURLString : nil;
        file.pixelWidth = metadata.pixelWidth;
        file.pixelHeight = metadata.pixelHeight;
        file.durationSeconds = metadata.durationSeconds;
        file.customName = metadata.customName.length ? metadata.customName : nil;
        file.isAutoSave = metadata.isAutoSave;
    } else {
        file.source = fallbackSource;
        file.sourceUsername = nil;
        file.sourceUserPK = nil;
        file.sourceProfileURLString = nil;
        file.sourceMediaPK = nil;
        file.sourceMediaCode = nil;
        file.sourceMediaURLString = nil;
        file.pixelWidth = 0;
        file.pixelHeight = 0;
        file.durationSeconds = 0;
        file.customName = nil;
        file.isAutoSave = NO;
    }
}

+ (NSFetchRequest *)unassignedFetchRequest {
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"MGGalleryFile"];
    request.predicate = [NSPredicate predicateWithFormat:@"ownerAccountPK == nil OR ownerAccountPK == ''"];
    return request;
}

+ (NSUInteger)unassignedFileCount {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSUInteger count = [ctx countForFetchRequest:[self unassignedFetchRequest] error:nil];
    return count == NSNotFound ? 0 : count;
}

+ (NSUInteger)claimUnassignedFilesForAccountPK:(NSString *)pk username:(NSString *)username {
    if (pk.length == 0)
        return 0;
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    NSArray<MGGalleryFile *> *files = [ctx executeFetchRequest:[self unassignedFetchRequest] error:nil];
    for (MGGalleryFile *file in files) {
        file.ownerAccountPK = pk;
        file.ownerUsername = username.length > 0 ? username : nil;
    }
    if (files.count > 0)
        [[MGGalleryCoreDataStack shared] saveContext];
    return files.count;
}

+ (MGGalleryMediaType)inferMediaTypeFromFileURL:(NSURL *)fileURL {
    NSString *e = fileURL.pathExtension.lowercaseString;
    static NSSet<NSString *> *videoExts;
    static NSSet<NSString *> *audioExts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        videoExts = [NSSet setWithArray:@[ @"mp4", @"mov", @"m4v", @"webm" ]];
        audioExts = [NSSet setWithArray:@[ @"m4a", @"aac", @"mp3", @"wav", @"caf", @"aiff", @"flac", @"opus", @"ogg" ]];
    });
    if ([audioExts containsObject:e]) {
        return MGGalleryMediaTypeAudio;
    }
    if ([videoExts containsObject:e]) {
        return MGGalleryMediaTypeVideo;
    }
    return MGGalleryMediaTypeImage;
}

+ (void)probeMediaAtPath:(NSString *)path mediaType:(MGGalleryMediaType)mediaType file:(MGGalleryFile *)file {
    if (mediaType == MGGalleryMediaTypeImage) {
        CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
        if (!src) {
            return;
        }
        CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
        CFRelease(src);
        if (!props) {
            return;
        }
        NSNumber *w = CFDictionaryGetValue(props, kCGImagePropertyPixelWidth);
        NSNumber *h = CFDictionaryGetValue(props, kCGImagePropertyPixelHeight);
        if (file.pixelWidth <= 0 && [w respondsToSelector:@selector(intValue)]) {
            file.pixelWidth = (int32_t)w.intValue;
        }
        if (file.pixelHeight <= 0 && [h respondsToSelector:@selector(intValue)]) {
            file.pixelHeight = (int32_t)h.intValue;
        }
        CFRelease(props);
        return;
    }

    NSURL *url = [NSURL fileURLWithPath:path];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    CMTime dur = asset.duration;
    if (file.durationSeconds <= 0.05 && CMTIME_IS_NUMERIC(dur)) {
        double sec = CMTimeGetSeconds(dur);
        if (sec > 0.05 && !isnan(sec)) {
            file.durationSeconds = sec;
        }
    }
    if (mediaType == MGGalleryMediaTypeAudio) {
        return;
    }

    NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    if (tracks.count == 0) {
        return;
    }
    AVAssetTrack *track = tracks.firstObject;
    CGSize natural = track.naturalSize;
    CGAffineTransform tx = track.preferredTransform;
    CGSize rendered = CGSizeApplyAffineTransform(natural, tx);
    int32_t w = (int32_t)lround(fabs(rendered.width));
    int32_t h = (int32_t)lround(fabs(rendered.height));
    if (file.pixelWidth <= 0) {
        file.pixelWidth = w;
    }
    if (file.pixelHeight <= 0) {
        file.pixelHeight = h;
    }
}

+ (MGGalleryFile *)saveFileToGallery:(NSURL *)fileURL
                               source:(MGGallerySource)source
                            mediaType:(MGGalleryMediaType)mediaType
                           folderPath:(NSString *)folderPath
                             metadata:(MGGallerySaveMetadata *)metadata
                                error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:fileURL.path]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MGGallery"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey : MGL(@"GALLERY_GALLERY_FILE_SOURCE_FILE_NOT_EXIST_TEXT")}];
        }
        return nil;
    }

    NSString *fileName = MGFileNameForMedia(fileURL, mediaType, metadata);
    NSString *destPath = [[MGGalleryPaths galleryMediaDirectory] stringByAppendingPathComponent:fileName];

    if ([fm fileExistsAtPath:destPath]) {
        NSString *stem = [fileName stringByDeletingPathExtension];
        NSString *ext = fileName.pathExtension;
        for (int n = 1; n < 100; n++) {
            NSString *candidate = [NSString stringWithFormat:@"%@-%d.%@", stem, n, ext];
            NSString *candidatePath = [[MGGalleryPaths galleryMediaDirectory] stringByAppendingPathComponent:candidate];
            if (![fm fileExistsAtPath:candidatePath]) {
                fileName = candidate;
                destPath = candidatePath;
                break;
            }
        }
    }

    NSError *copyError;
    if (![fm copyItemAtPath:fileURL.path toPath:destPath error:&copyError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to copy file: %@", copyError);
        if (error)
            *error = copyError;
        return nil;
    }

    NSDictionary *attrs = [fm attributesOfItemAtPath:destPath error:nil];
    int64_t size = [attrs[NSFileSize] longLongValue];

    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    MGGalleryFile *file = [NSEntityDescription insertNewObjectForEntityForName:@"MGGalleryFile"
                                                         inManagedObjectContext:ctx];
    file.identifier = [NSUUID UUID].UUIDString;
    file.relativePath = fileName;
    file.mediaType = mediaType;
    file.dateAdded = metadata.importCapturedDate ?: metadata.importPostedDate ?
                                                                              : [NSDate date];
    file.fileSize = size;
    file.isFavorite = NO;
    file.folderPath = folderPath;

    [self applyMetadata:metadata toFile:file fallbackSource:source];
    // Tag with the saving account so the per-account gallery filter can scope it.
    // Editable afterwards via the file's edit-details sheet.
    NSString *ownerPK = [MGAccountManager currentAccountPK];
    if (ownerPK.length > 0) {
        file.ownerAccountPK = ownerPK;
        file.ownerUsername = [MGAccountManager currentAccountUsername];
    }
    [self probeMediaAtPath:destPath mediaType:mediaType file:file];

    NSError *saveError;
    if (![ctx save:&saveError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to save entity: %@", saveError);
        [fm removeItemAtPath:destPath error:nil];
        if (error)
            *error = saveError;
        return nil;
    }

    [self generateThumbnailForFile:file completion:nil];

    return file;
}

#pragma mark - Remove

- (BOOL)removeWithError:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *mediaPath = [self filePath];
    if ([fm fileExistsAtPath:mediaPath]) {
        [fm removeItemAtPath:mediaPath error:nil];
    }

    NSString *thumbPath = [self thumbnailPath];
    if ([fm fileExistsAtPath:thumbPath]) {
        [fm removeItemAtPath:thumbPath error:nil];
    }

    NSManagedObjectContext *ctx = self.managedObjectContext;
    [ctx deleteObject:self];

    NSError *saveError;
    if (![ctx save:&saveError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to delete entity: %@", saveError);
        if (error)
            *error = saveError;
        return NO;
    }

    return YES;
}

- (BOOL)replaceMediaWithFileURL:(NSURL *)newURL
                      mediaType:(MGGalleryMediaType)mediaType
                          error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!newURL || ![fm fileExistsAtPath:newURL.path]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MGGallery"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey : MGL(@"GALLERY_GALLERY_FILE_REPLACEMENT_FILE_NOT_EXIST_TEXT")}];
        }
        return NO;
    }

    NSString *dir = [MGGalleryPaths galleryMediaDirectory];
    NSString *oldMediaPath = [self filePath];
    NSString *thumbPath = [self thumbnailPath];

    NSString *stem = [self.relativePath stringByDeletingPathExtension];
    if (stem.length == 0) {
        stem = [NSUUID UUID].UUIDString;
    }
    NSString *newExt = MGGalleryNormalizedExtension(newURL.pathExtension, mediaType);
    NSString *newName = [stem stringByAppendingPathExtension:newExt];
    NSString *newPath = [dir stringByAppendingPathComponent:newName];

    // Land on a path distinct from the existing media file so the copy can be
    // verified before the original is removed (a failed copy never destroys it).
    if ([newPath isEqualToString:oldMediaPath] || [fm fileExistsAtPath:newPath]) {
        for (int n = 1; n < 1000; n++) {
            NSString *candidate = [NSString stringWithFormat:@"%@-%d.%@", stem, n, newExt];
            NSString *candidatePath = [dir stringByAppendingPathComponent:candidate];
            if (![candidatePath isEqualToString:oldMediaPath] && ![fm fileExistsAtPath:candidatePath]) {
                newName = candidate;
                newPath = candidatePath;
                break;
            }
        }
    }

    NSError *copyError = nil;
    if (![fm copyItemAtPath:newURL.path toPath:newPath error:&copyError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to copy replacement file: %@", copyError);
        if (error)
            *error = copyError;
        return NO;
    }

    if (![oldMediaPath isEqualToString:newPath]) {
        [fm removeItemAtPath:oldMediaPath error:nil];
    }

    self.relativePath = newName;
    self.mediaType = mediaType;

    NSDictionary *attrs = [fm attributesOfItemAtPath:newPath error:nil];
    self.fileSize = [attrs[NSFileSize] longLongValue];
    // Reset so probeMediaAtPath (which only fills when <= 0) repopulates them.
    self.pixelWidth = 0;
    self.pixelHeight = 0;
    self.durationSeconds = 0;
    [[self class] probeMediaAtPath:newPath mediaType:mediaType file:self];

    // Thumbnail path is keyed by identifier (unchanged), so drop the stale
    // on-disk thumbnail and its cache entry before regenerating.
    [fm removeItemAtPath:thumbPath error:nil];
    [MGGalleryThumbnailCache() removeObjectForKey:thumbPath];

    NSManagedObjectContext *ctx = self.managedObjectContext ?: [MGGalleryCoreDataStack shared].viewContext;
    NSError *saveError = nil;
    if (![ctx save:&saveError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to save replaced entity: %@", saveError);
        if (error)
            *error = saveError;
        return NO;
    }

    [[self class] generateThumbnailForFile:self completion:nil];
    return YES;
}

- (MGGallerySaveMetadata *)saveMetadata {
    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = self.source;
    metadata.sourceUsername = self.sourceUsername;
    metadata.sourceUserPK = self.sourceUserPK;
    metadata.sourceProfileURLString = self.sourceProfileURLString;
    metadata.sourceMediaPK = self.sourceMediaPK;
    metadata.sourceMediaCode = self.sourceMediaCode;
    metadata.sourceMediaURLString = self.sourceMediaURLString;
    metadata.customName = self.customName;
    // Keep the derived copy's date/filename aligned with the original.
    metadata.importCapturedDate = self.dateAdded;
    metadata.importPostedDate = self.dateAdded;
    // Dimensions/duration deliberately left unset — the trimmed file differs and
    // is probed fresh.
    return metadata;
}

- (void)markAddedNow {
    self.dateAdded = [NSDate date];
    NSManagedObjectContext *ctx = self.managedObjectContext ?: [MGGalleryCoreDataStack shared].viewContext;
    NSError *saveError = nil;
    if (![ctx save:&saveError]) {
        MGLog(@"General", @"[MartyGram Gallery] Failed to stamp fresh date: %@", saveError);
    }
}

#pragma mark - Paths

- (NSString *)filePath {
    return [[MGGalleryPaths galleryMediaDirectory] stringByAppendingPathComponent:self.relativePath];
}

- (NSURL *)fileURL {
    return [NSURL fileURLWithPath:[self filePath]];
}

- (BOOL)fileExists {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self filePath]];
}

- (NSString *)thumbnailPath {
    return [[MGGalleryPaths galleryThumbnailsDirectory]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.jpg", self.identifier]];
}

- (BOOL)thumbnailExists {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self thumbnailPath]];
}

#pragma mark - Display helpers

- (NSString *)displayName {
    if (self.customName.length > 0)
        return self.customName;

    // relativePath: "<epochMs>_<rest>" — rest may be "user_slug_date.ext" or legacy "originalFilename".
    NSString *rel = self.relativePath ?: @"";
    NSRange sep = [rel rangeOfString:@"_"];
    if (sep.location != NSNotFound && sep.location + 1 < rel.length) {
        return [rel substringFromIndex:sep.location + 1];
    }
    return rel;
}

- (BOOL)isFromHighlight {
    if (self.source != MGGallerySourceStories || self.sourceMediaURLString.length == 0)
        return NO;
    // A highlight's share link is /s/<token>/; a live story's is /stories/<user>/<pk>/.
    return [[NSURL URLWithString:self.sourceMediaURLString].path.lowercaseString hasPrefix:@"/s/"];
}

- (NSString *)sourceLabel {
    if ([self isFromHighlight])
        return MGL(@"GALLERY_GALLERY_FILE_SOURCE_HIGHLIGHTS_TEXT");
    return [MGGalleryFile labelForSource:(MGGallerySource)self.source];
}

- (NSString *)sourceSymbolName {
    if ([self isFromHighlight])
        return @"highlights";
    return [MGGalleryFile symbolNameForSource:(MGGallerySource)self.source];
}

- (NSString *)listPrimaryTitle {
    if (self.sourceUsername.length) {
        return self.sourceUsername;
    }
    return [self displayName];
}

- (NSString *)listFormattedDuration {
    if (self.durationSeconds <= 0.05) {
        return @"";
    }
    NSInteger total = (NSInteger)llround(self.durationSeconds);
    NSInteger m = total / 60;
    NSInteger s = total % 60;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)s];
}

- (NSString *)listBitrateString {
    if (self.mediaType != MGGalleryMediaTypeVideo && self.mediaType != MGGalleryMediaTypeAudio) {
        return @"";
    }
    if (self.durationSeconds < 0.5 || self.fileSize <= 0) {
        return @"";
    }
    double mbps = (double)self.fileSize * 8.0 / self.durationSeconds / 1e6;
    if (mbps < 0.01) {
        return @"";
    }
    return [NSString stringWithFormat:@"%.1f Mbps", mbps];
}

- (NSString *)listTechnicalLine {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    BOOL isTimedMedia = (self.mediaType == MGGalleryMediaTypeVideo || self.mediaType == MGGalleryMediaTypeAudio);
    if (isTimedMedia) {
        NSString *d = [self listFormattedDuration];
        if (d.length) {
            [parts addObject:d];
        }
    }
    NSString *sz = [NSByteCountFormatter stringFromByteCount:self.fileSize
                                                  countStyle:NSByteCountFormatterCountStyleFile];
    if (sz.length) {
        [parts addObject:sz];
    }
    if (self.mediaType != MGGalleryMediaTypeAudio && self.pixelWidth > 0 && self.pixelHeight > 0) {
        [parts addObject:[NSString stringWithFormat:@"%dx%d", self.pixelWidth, self.pixelHeight]];
    }
    if (isTimedMedia) {
        NSString *br = [self listBitrateString];
        if (br.length) {
            [parts addObject:br];
        }
    }
    return [parts componentsJoinedByString:@" • "];
}

- (NSString *)listDownloadDateString {
    return [MGUtils mg_formattedDateTime:self.dateAdded includingYear:NO] ?: @"";
}

- (NSURL *)preferredProfileURL {
    if (self.sourceProfileURLString.length > 0) {
        NSURL *url = [NSURL URLWithString:self.sourceProfileURLString];
        if (url)
            return url;
    }
    if (self.sourceUsername.length > 0) {
        NSString *encodedUsername = [self.sourceUsername stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        if (encodedUsername.length > 0) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"instagram://user?username=%@", encodedUsername]];
            if (url)
                return url;
        }
    }
    return nil;
}

- (NSString *)fullInstagramMediaID {
    NSString *rawMediaPK = self.sourceMediaPK ?: @"";

    // Already a composite "<mediaPK>_<userPK>" (e.g. captured from media.id)? Use as-is.
    NSArray<NSString *> *parts = [rawMediaPK componentsSeparatedByString:@"_"];
    if (parts.count == 2) {
        NSString *m = parts[0];
        NSString *u = parts[1];
        BOOL mDigits = m.length > 0 && [m rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
        BOOL uDigits = u.length > 0 && [u rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
        if (mDigits && uDigits)
            return rawMediaPK;
    }

    NSString *mediaPK = parts.firstObject ?: rawMediaPK;
    if (mediaPK.length == 0)
        return nil;
    if ([mediaPK rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound)
        return nil;

    NSString *userPK = [self.sourceUserPK componentsSeparatedByString:@"_"].lastObject ?: self.sourceUserPK;
    if (userPK.length == 0)
        return nil;
    if ([userPK rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound)
        return nil;

    return [NSString stringWithFormat:@"%@_%@", mediaPK, userPK];
}

/// An audio-page save keeps the audio asset id as its media pk; its page lives at
/// /reels/audio/<id>/. Older saves may hold no id, so only a numeric one counts.
- (nullable NSURL *)mg_audioPageURL {
    if ((MGGallerySource)self.source != MGGallerySourceAudioPage || !MGDigitsOnlyString(self.sourceMediaPK))
        return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/reels/audio/%@/", self.sourceMediaPK]];
}

- (NSURL *)preferredOriginalMediaURL {
    MGGallerySource source = (MGGallerySource)self.source;
    if (source == MGGallerySourceAudioPage)
        return [self mg_audioPageURL];
    if (source != MGGallerySourceFeed &&
        source != MGGallerySourceStories &&
        source != MGGallerySourceReels) {
        return nil;
    }

    // Stories are not posts: build https://www.instagram.com/stories/<username>/<pk>/ — never /p/, /reel/ or instagram://media (which all resolve to the feed viewer).
    if (self.source == MGGallerySourceStories) {
        if (self.sourceMediaURLString.length > 0) {
            NSURL *stored = [NSURL URLWithString:self.sourceMediaURLString];
            NSString *scheme = stored.scheme.lowercaseString ?: @"";
            NSString *path = stored.path.lowercaseString ?: @"";
            BOOL validScheme = stored && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"instagram"]);
            // Reject stale post/reel links wrongly stored on story entries by older builds.
            BOOL stalePostURL = [path containsString:@"/p/"] || [path containsString:@"/reel/"] || [path containsString:@"/reels/"];
            if (validScheme && !stalePostURL) {
                MGLog(@"General", @"[MartyGram Gallery] Open original using stored story URL url=%@", stored.absoluteString);
                return stored;
            }
            MGLog(@"General", @"[MartyGram Gallery] Ignoring stored story URL (stale/invalid) url=%@", self.sourceMediaURLString);
        }

        NSString *identifier = [self.sourceMediaPK componentsSeparatedByString:@"_"].firstObject ?: self.sourceMediaPK;
        if (self.sourceUsername.length > 0 && identifier.length > 0) {
            NSString *encodedUsername = [self.sourceUsername stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
            NSString *encodedIdentifier = [identifier stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
            if (encodedUsername.length > 0 && encodedIdentifier.length > 0) {
                NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/stories/%@/%@/", encodedUsername, encodedIdentifier]];
                MGLog(@"General", @"[MartyGram Gallery] Open original built story URL username=%@ id=%@ url=%@", self.sourceUsername, identifier, url.absoluteString);
                return url;
            }
        }
        MGLog(@"General", @"[MartyGram Gallery] Open original story missing username/pk username=%@ mediaPK=%@", self.sourceUsername, self.sourceMediaPK);
        return nil;
    }

    // Posts/reels: prefer the authenticated instagram://media?id= route. It hands the
    // media id straight to Instagram's in-app router, which opens the post on its own
    // single-post page. The https://instagram.com/<p|reel>/<code>/ permalink instead
    // travels through continueUserActivity:, which resolves the post into the *main
    // feed* and leaves it sitting on top of the timeline rather than on a page of its
    // own. So the web permalink is the fallback, used only when the composite
    // <mediaPK>_<userPK> id cannot be assembled (a bare media pk on its own resolves
    // to the home feed).
    NSString *fullMediaID = [self fullInstagramMediaID];
    if (fullMediaID.length > 0) {
        NSString *encodedID = [fullMediaID stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        if (encodedID.length > 0) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"instagram://media?id=%@", encodedID]];
            MGLog(@"General", @"[MartyGram Gallery] Open original using media deep link source=%d id=%@ url=%@", self.source, fullMediaID, url.absoluteString);
            return url;
        }
    }

    NSString *pathComponent = MGGalleryPostPathComponentForSource((MGGallerySource)self.source);
    if (self.sourceMediaCode.length > 0) {
        if (pathComponent.length == 0) {
            MGLog(@"General", @"[MartyGram Gallery] Open original has code but no safe path source=%d code=%@", self.source, self.sourceMediaCode);
            return nil;
        }
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/%@/", pathComponent, self.sourceMediaCode]];
        MGLog(@"General", @"[MartyGram Gallery] Open original generated from code source=%d code=%@ url=%@", self.source, self.sourceMediaCode, url.absoluteString);
        return url;
    }

    if (self.sourceMediaPK.length > 0 && pathComponent.length > 0) {
        NSString *code = [MGUtils instagramShortcodeForMediaPK:self.sourceMediaPK];
        if (code.length > 0) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/%@/", pathComponent, code]];
            MGLog(@"General", @"[MartyGram Gallery] Open original generated from media pk source=%d mediaPK=%@ code=%@ url=%@", self.source, self.sourceMediaPK, code, url.absoluteString);
            return url;
        }
        MGLog(@"General", @"[MartyGram Gallery] Open original could not derive shortcode from media pk source=%d mediaPK=%@", self.source, self.sourceMediaPK);
    }

    // Stored permalink (typically a /p/ or /reel/ web link captured at save time).
    if (self.sourceMediaURLString.length > 0) {
        NSURL *url = [NSURL URLWithString:self.sourceMediaURLString];
        NSString *scheme = url.scheme.lowercaseString ?: @"";
        if (url && ([scheme isEqualToString:@"http"] ||
                    [scheme isEqualToString:@"https"] ||
                    [scheme isEqualToString:@"instagram"])) {
            MGLog(@"General", @"[MartyGram Gallery] Open original using stored URL source=%d url=%@", self.source, url.absoluteString);
            return url;
        }
        MGLog(@"General", @"[MartyGram Gallery] Ignoring invalid stored original URL source=%d raw=%@", self.source, self.sourceMediaURLString);
    }

    MGLog(@"General", @"[MartyGram Gallery] Open original unavailable source=%d relativePath=%@", self.source, self.relativePath);
    return nil;
}

- (NSURL *)originalWebURL {
    MGGallerySource source = (MGGallerySource)self.source;
    if (source == MGGallerySourceStories) {
        NSURL *url = [self preferredOriginalMediaURL];
        return [url.scheme.lowercaseString hasPrefix:@"http"] ? url : nil;
    }
    if (source == MGGallerySourceAudioPage)
        return [self mg_audioPageURL];
    if (source != MGGallerySourceFeed && source != MGGallerySourceReels)
        return nil;

    NSString *pathComponent = MGGalleryPostPathComponentForSource(source);
    NSString *code = self.sourceMediaCode.length > 0 ? self.sourceMediaCode : [MGUtils instagramShortcodeForMediaPK:self.sourceMediaPK];
    if (pathComponent.length > 0 && code.length > 0)
        return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/%@/", pathComponent, code]];

    NSURL *stored = self.sourceMediaURLString.length > 0 ? [NSURL URLWithString:self.sourceMediaURLString] : nil;
    return [stored.scheme.lowercaseString hasPrefix:@"http"] ? stored : nil;
}

- (BOOL)hasOpenableProfile {
    return [self preferredProfileURL] != nil;
}

- (BOOL)hasOpenableOriginalMedia {
    return [self preferredOriginalMediaURL] != nil;
}

- (NSString *)openOriginalActionTitle {
    switch ((MGGallerySource)self.source) {
    case MGGallerySourceStories:
        return MGL(@"GALLERY_GALLERY_FILE_OPEN_STORY_TEXT");
    case MGGallerySourceReels:
        return MGL(@"GALLERY_GALLERY_FILE_OPEN_REEL_TEXT");
    case MGGallerySourceFeed:
    case MGGallerySourceProfile:
        return MGL(@"GALLERY_GALLERY_FILE_OPEN_POST_TEXT");
    case MGGallerySourceAudioPage:
        return MGL(@"GALLERY_GALLERY_FILE_OPEN_AUDIO_PAGE_TEXT");
    default:
        return MGL(@"ALERT_ACTION_OPEN_ORIGINAL_POST");
    }
}

+ (NSString *)labelForSource:(MGGallerySource)source {
    switch (source) {
    case MGGallerySourceFeed:
        return MGL(@"FEED_TITLE");
    case MGGallerySourceStories:
        return MGL(@"STORIES_OTHER_STORIES_TITLE");
    case MGGallerySourceReels:
        return MGL(@"REELS_TITLE");
    case MGGallerySourceProfile:
        return MGL(@"PROFILE_TITLE");
    case MGGallerySourceDMs:
        return MGL(@"GALLERY_FILTER_MESSAGES_LABEL");
    case MGGallerySourceThumbnail:
        return MGL(@"GALLERY_GALLERY_FILE_THUMB_TEXT");
    case MGGallerySourceInstants:
        return MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE");
    case MGGallerySourceAudioPage:
        return MGL(@"GALLERY_GALLERY_FILE_AUDIO_PAGE_TEXT");
    case MGGallerySourceComments:
        return MGL(@"GENERAL_COMMENTS_HEADER");
    case MGGallerySourceOther:
    default:
        return MGL(@"STORIES_OTHER_HEADER");
    }
}

+ (NSString *)symbolNameForSource:(MGGallerySource)source {
    switch (source) {
    case MGGallerySourceFeed:
        return @"feed";
    case MGGallerySourceStories:
        return @"story";
    case MGGallerySourceReels:
        return @"reels";
    case MGGallerySourceProfile:
        return @"user_circle";
    case MGGallerySourceDMs:
        return @"messages";
    case MGGallerySourceThumbnail:
        return @"photo_gallery";
    case MGGallerySourceInstants:
        return @"instants";
    case MGGallerySourceAudioPage:
        return @"audio_page";
    case MGGallerySourceComments:
        return @"comment";
    case MGGallerySourceOther:
    default:
        return @"media";
    }
}

#pragma mark - Thumbnails

// Synchronous render core shared by the saved-file thumbnailer and the URL variant. Call off the
// main thread. Images are decoded + downscaled; videos yield a frame at the half-second mark.
+ (nullable UIImage *)renderThumbnailForURL:(NSURL *)url mediaType:(MGGalleryMediaType)mediaType maxSize:(CGSize)maxSize {
    if (mediaType == MGGalleryMediaTypeImage) {
        // Decode via ImageIO with downsampling: this handles formats -imageWithContentsOfFile: chokes
        // on (WebP, some HEIC/animated frames) and applies the EXIF orientation, so Regram exports and
        // odd Files imports render a thumbnail instead of falling back to the grey placeholder glyph.
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        if (source) {
            CGFloat scale = MAX(UIScreen.mainScreen.scale, 1.0);
            CGFloat maxPixel = MAX(maxSize.width, maxSize.height);
            if (maxPixel < 1.0) {
                maxPixel = 256.0 * scale;
            }
            NSDictionary *opts = @{
                (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
                (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
                (id)kCGImageSourceShouldCacheImmediately : @YES,
                (id)kCGImageSourceThumbnailMaxPixelSize : @(maxPixel),
            };
            CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)opts);
            CFRelease(source);
            if (cg) {
                UIImage *img = [UIImage imageWithCGImage:cg];
                CGImageRelease(cg);
                return img;
            }
        }
        // Last resort for anything ImageIO couldn't thumbnail (e.g. a raw pixel buffer format).
        UIImage *full = [UIImage imageWithContentsOfFile:url.path];
        return full ? [self resizeImage:full toSize:maxSize] : nil;
    }
    if (mediaType == MGGalleryMediaTypeVideo) {
        AVAsset *asset = [AVAsset assetWithURL:url];
        AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.maximumSize = maxSize;
        gen.requestedTimeToleranceBefore = kCMTimePositiveInfinity;
        gen.requestedTimeToleranceAfter = kCMTimePositiveInfinity;

        // Prefer a frame ~0.5s in, but fall back to the very first frame for clips shorter than that
        // (a single grabbed frame is why some short reels/audio-cover videos showed no thumbnail).
        CMTime times[] = { CMTimeMakeWithSeconds(0.5, 600), kCMTimeZero };
        for (int i = 0; i < 2; i++) {
            CGImageRef cgImage = [gen copyCGImageAtTime:times[i] actualTime:NULL error:NULL];
            if (cgImage) {
                UIImage *img = [UIImage imageWithCGImage:cgImage];
                CGImageRelease(cgImage);
                return img;
            }
        }
    }
    return nil;
}

+ (void)generateThumbnailForURL:(NSURL *)url
                      mediaType:(MGGalleryMediaType)mediaType
                           size:(CGSize)size
                     completion:(void (^)(UIImage *_Nullable))completion {
    if (!completion) {
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *thumb = [self renderThumbnailForURL:url mediaType:mediaType maxSize:size];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(thumb);
        });
    });
}

+ (void)generateThumbnailForFile:(MGGalleryFile *)file completion:(void (^)(BOOL success))completion {
    int16_t mediaType = file.mediaType;
    if (mediaType == MGGalleryMediaTypeAudio) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(YES);
            });
        }
        return;
    }

    NSString *filePath = [file filePath];
    NSString *thumbPath = [file thumbnailPath];
    NSCache<NSString *, UIImage *> *cache = MGGalleryThumbnailCache();

    UIImage *cachedThumb = [cache objectForKey:thumbPath];
    if (cachedThumb || [file thumbnailExists]) {
        if (!cachedThumb) {
            cachedThumb = [UIImage imageWithContentsOfFile:thumbPath];
            if (cachedThumb) {
                cachedThumb = MGGalleryDecodedImage(cachedThumb);
                MGGalleryCacheThumbnail(cachedThumb, thumbPath);
            }
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(cachedThumb != nil);
            });
        }
        return;
    }

    __block BOOL shouldGenerate = NO;
    dispatch_sync(MGGalleryThumbnailStateQueue(), ^{
        NSMutableDictionary<NSString *, NSMutableArray<void (^)(BOOL success)> *> *pending = MGGalleryThumbnailCompletions();
        NSMutableArray<void (^)(BOOL success)> *callbacks = pending[thumbPath];
        if (callbacks) {
            if (completion) {
                [callbacks addObject:[completion copy]];
            }
            return;
        }

        shouldGenerate = YES;
        callbacks = [NSMutableArray array];
        if (completion) {
            [callbacks addObject:[completion copy]];
        }
        pending[thumbPath] = callbacks;
    });

    if (!shouldGenerate) {
        return;
    }

    // Also serial, and for a stronger reason than the load queue: generating a
    // video thumbnail spins up an AVAssetImageGenerator. Scrolling past a run of
    // videos that have no thumbnail yet would otherwise start one per file at
    // once and flatten the CPU.
    dispatch_async(MGGalleryThumbnailRenderQueue(), ^{
        UIImage *thumb = [self renderThumbnailForURL:[NSURL fileURLWithPath:filePath]
                                           mediaType:(MGGalleryMediaType)mediaType
                                             maxSize:CGSizeMake(kThumbnailSize, kThumbnailSize)];

        if (thumb) {
            NSData *jpegData = UIImageJPEGRepresentation(thumb, 0.8);
            [jpegData writeToFile:thumbPath atomically:YES];
            MGGalleryCacheThumbnail(thumb, thumbPath);
        }

        __block NSArray<void (^)(BOOL success)> *callbacks = nil;
        dispatch_sync(MGGalleryThumbnailStateQueue(), ^{
            callbacks = [[MGGalleryThumbnailCompletions()[thumbPath] copy] ?: @[] copy];
            [MGGalleryThumbnailCompletions() removeObjectForKey:thumbPath];
        });

        if (callbacks.count == 0) {
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL success = (thumb != nil);
            for (void (^callback)(BOOL success) in callbacks) {
                callback(success);
            }
        });
    });
}

// Draws the three rounded EQ bars (short / tall / short) centered in `size`,
// filled with `barColor`. Shared by the gallery grid's gray-card placeholder and
// the trim editor's audio pane (white bars on black).
static void MGGalleryDrawAudioBars(CGSize size, UIColor *barColor) {
    [barColor setFill];

    CGFloat const w = 12.0;
    CGFloat const s = 28.0;
    CGFloat const h_middle = 130.0;
    CGFloat const h_side = 85.0;
    CGFloat const cx = size.width / 2.0;
    CGFloat const cy = size.height / 2.0;

    // Left bar
    CGRect leftRect = CGRectMake(cx - w / 2.0 - s - w, cy - h_side / 2.0, w, h_side);
    [[UIBezierPath bezierPathWithRoundedRect:leftRect cornerRadius:w / 2.0] fill];

    // Middle bar
    CGRect middleRect = CGRectMake(cx - w / 2.0, cy - h_middle / 2.0, w, h_middle);
    [[UIBezierPath bezierPathWithRoundedRect:middleRect cornerRadius:w / 2.0] fill];

    // Right bar
    CGRect rightRect = CGRectMake(cx + w / 2.0 + s, cy - h_side / 2.0, w, h_side);
    [[UIBezierPath bezierPathWithRoundedRect:rightRect cornerRadius:w / 2.0] fill];
}

static UIImage *MGGalleryAudioPlaceholderImage(void) {
    UIUserInterfaceStyle style = [UITraitCollection currentTraitCollection].userInterfaceStyle;

    static NSMutableDictionary<NSNumber *, UIImage *> *cachedImages = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cachedImages = [NSMutableDictionary dictionary];
    });

    UIImage *cached = cachedImages[@(style)];
    if (cached) {
        return cached;
    }

    CGSize size = CGSizeMake(kThumbnailSize, kThumbnailSize);
    UIGraphicsBeginImageContextWithOptions(size, YES, 0.0);
    [[MGUtils MGColor_InstagramTertiaryBackground] setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    MGGalleryDrawAudioBars(size, [MGUtils MGColor_InstagramSecondaryText]);
    UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (thumb) {
        cachedImages[@(style)] = thumb;
    }
    return thumb;
}

+ (UIImage *)audioGlyphImageWithBarColor:(UIColor *)barColor {
    CGSize size = CGSizeMake(kThumbnailSize, kThumbnailSize);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0); // transparent background
    MGGalleryDrawAudioBars(size, barColor ?: [UIColor whiteColor]);
    UIImage *glyph = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return glyph;
}

+ (UIImage *)audioPlaceholderThumbnail {
    return MGGalleryAudioPlaceholderImage();
}

+ (UIImage *)loadThumbnailForFile:(MGGalleryFile *)file {
    if (file.mediaType == MGGalleryMediaTypeAudio) {
        return MGGalleryAudioPlaceholderImage();
    }

    NSString *thumbPath = [file thumbnailPath];
    UIImage *cached = [MGGalleryThumbnailCache() objectForKey:thumbPath];
    if (cached) {
        return cached;
    }
    if ([file thumbnailExists]) {
        UIImage *image = [UIImage imageWithContentsOfFile:thumbPath];
        if (image) {
            image = MGGalleryDecodedImage(image);
            MGGalleryCacheThumbnail(image, thumbPath);
        }
        return image;
    }
    return nil;
}

+ (UIImage *)cachedThumbnailForFile:(MGGalleryFile *)file {
    if (file.mediaType == MGGalleryMediaTypeAudio) {
        return MGGalleryAudioPlaceholderImage();
    }
    return [MGGalleryThumbnailCache() objectForKey:[file thumbnailPath]];
}

+ (void)loadThumbnailAsyncForFile:(MGGalleryFile *)file completion:(void (^)(UIImage *_Nullable))completion {
    if (!completion) {
        return;
    }
    if (file.mediaType == MGGalleryMediaTypeAudio) {
        UIImage *placeholder = MGGalleryAudioPlaceholderImage();
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(placeholder);
        });
        return;
    }

    // Snapshot the path on the caller's (main) thread: the background block must
    // never touch the managed object, whose context is main-queue confined.
    NSString *thumbPath = [file thumbnailPath];
    dispatch_async(MGGalleryThumbnailLoadQueue(), ^{
        UIImage *cached = [MGGalleryThumbnailCache() objectForKey:thumbPath];
        if (!cached && [[NSFileManager defaultManager] fileExistsAtPath:thumbPath]) {
            UIImage *image = [UIImage imageWithContentsOfFile:thumbPath];
            if (image) {
                cached = MGGalleryDecodedImage(image);
                MGGalleryCacheThumbnail(cached, thumbPath);
            }
        }

        if (cached) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(cached);
            });
            return;
        }

        // Nothing on disk yet. Generation reads the managed object, so hop back
        // to the main queue to kick it off.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self generateThumbnailForFile:file
                                completion:^(BOOL success) {
                                    completion(success ? [MGGalleryThumbnailCache() objectForKey:thumbPath] : nil);
                                }];
        });
    });
}

+ (UIImage *)resizeImage:(UIImage *)image toSize:(CGSize)targetSize {
    // Guard against a zero/degenerate target (e.g. a not-yet-laid-out view passing a 0 width),
    // which would make UIGraphicsBeginImageContext assert on a {0,0} bitmap.
    if (!image || image.size.width < 1.0 || image.size.height < 1.0 ||
        targetSize.width < 1.0 || targetSize.height < 1.0) {
        return image;
    }
    CGFloat scale = MIN(targetSize.width / image.size.width, targetSize.height / image.size.height);
    CGSize newSize = CGSizeMake(image.size.width * scale, image.size.height * scale);

    UIGraphicsBeginImageContextWithOptions(newSize, NO, 1.0);
    [image drawInRect:CGRectMake(0, 0, newSize.width, newSize.height)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    return resized;
}

@end

@interface MGGalleryStorageStats ()
@property (nonatomic, readwrite) NSInteger totalFiles;
@property (nonatomic, readwrite) NSInteger imageCount;
@property (nonatomic, readwrite) NSInteger videoCount;
@property (nonatomic, readwrite) NSInteger audioCount;
@property (nonatomic, readwrite) long long totalSize;
@end

@implementation MGGalleryStorageStats

+ (instancetype)currentStats {
    MGGalleryStorageStats *stats = [MGGalleryStorageStats new];
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    if (!ctx)
        return stats;

    NSExpressionDescription *count = [NSExpressionDescription new];
    count.name = @"count";
    count.expression = [NSExpression expressionForFunction:@"count:" arguments:@[ [NSExpression expressionForKeyPath:@"mediaType"] ]];
    count.expressionResultType = NSInteger64AttributeType;

    NSExpressionDescription *size = [NSExpressionDescription new];
    size.name = @"size";
    size.expression = [NSExpression expressionForFunction:@"sum:" arguments:@[ [NSExpression expressionForKeyPath:@"fileSize"] ]];
    size.expressionResultType = NSInteger64AttributeType;

    NSFetchRequest *req = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    req.resultType = NSDictionaryResultType;
    req.propertiesToGroupBy = @[ @"mediaType" ];
    req.propertiesToFetch = @[ @"mediaType", count, size ];

    NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:req error:nil] ?: @[];
    for (NSDictionary *row in rows) {
        NSInteger rowCount = [row[@"count"] integerValue];
        stats.totalFiles += rowCount;
        stats.totalSize += [row[@"size"] longLongValue];
        switch ((MGGalleryMediaType)[row[@"mediaType"] integerValue]) {
        case MGGalleryMediaTypeAudio:
            stats.audioCount += rowCount;
            break;
        case MGGalleryMediaTypeVideo:
            stats.videoCount += rowCount;
            break;
        default:
            stats.imageCount += rowCount;
            break;
        }
    }
    return stats;
}

@end
