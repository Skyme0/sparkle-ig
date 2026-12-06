#import "MGStrings.h"
#import "MGAudioDownloadCoordinator.h"

#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "../Downloads/MGDownloadHelpers.h"
#import "../Downloads/MGDownloadRequest.h"
#import "../Downloads/MGDownloadService.h"
#import "../Downloads/MGDownloadTypes.h"
#import "../Downloads/MGExportFileNaming.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../MediaDownload/MGDashParser.h"
#import "../MediaDownload/MGMediaFFmpeg.h"
#import "../MediaPreview/MGFullScreenMediaPlayer.h"
#import "../MediaPreview/MGMediaItem.h"
#import "../UI/MGNotificationCenter.h"

static id MGAudioObjectForSelector(id target, NSString *selectorName) {
    if (!target || selectorName.length == 0)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGAudioKVCObject(id target, NSString *key) {
    if (!target || key.length == 0)
        return nil;
    @try {
        return [target valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGAudioFieldCacheValue(id object, NSString *key) {
    if (!object || key.length == 0)
        return nil;
    Ivar fieldCacheIvar = NULL;
    for (Class cls = [object class]; cls && !fieldCacheIvar;
         cls = class_getSuperclass(cls)) {
        fieldCacheIvar = class_getInstanceVariable(cls, "_fieldCache");
    }
    if (!fieldCacheIvar)
        return nil;
    id fieldCache = nil;
    @try {
        fieldCache = object_getIvar(object, fieldCacheIvar);
    } @catch (__unused NSException *exception) {
        fieldCache = nil;
    }
    if (![fieldCache isKindOfClass:NSDictionary.class])
        return nil;
    return ((NSDictionary *)fieldCache)[key];
}

static id MGAudioIvarValue(id target, const char *name) {
    if (!target || !name)
        return nil;
    @try {
        for (Class cls = [target class]; cls && cls != NSObject.class;
             cls = class_getSuperclass(cls)) {
            Ivar ivar = class_getInstanceVariable(cls, name);
            if (!ivar)
                continue;
            const char *encoding = ivar_getTypeEncoding(ivar);
            if (encoding && encoding[0] == '@') {
                return object_getIvar(target, ivar);
            }
        }
    } @catch (__unused NSException *exception) {
    }
    return nil;
}

static NSString *MGAudioStringValue(id value) {
    if ([value isKindOfClass:NSString.class])
        return [(NSString *)value length] > 0 ? value : nil;
    if ([value respondsToSelector:@selector(stringValue)]) {
        NSString *string = [value stringValue];
        return string.length > 0 ? string : nil;
    }
    return nil;
}

static NSURL *MGAudioURLFromValue(id value) {
    if ([value isKindOfClass:NSURL.class]) {
        NSURL *url = value;
        if (url.scheme.length > 0 || url.isFileURL)
            return url;
        return nil;
    }
    NSString *string = MGAudioStringValue(value);
    if (string.length == 0)
        return nil;

    NSString *trimmed = [string
        stringByTrimmingCharactersInSet:[NSCharacterSet
                                            whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0)
        return nil;
    if ([trimmed hasPrefix:@"//"]) {
        trimmed = [@"https:" stringByAppendingString:trimmed];
    }

    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url && ![trimmed containsString:@"://"]) {
        url = [NSURL fileURLWithPath:trimmed];
    }
    if (!url.scheme.length && !url.isFileURL)
        return nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (scheme.length > 0 &&
        ![@[ @"http", @"https", @"file" ] containsObject:scheme])
        return nil;
    return url;
}

static NSURL *MGAudioURLFromCollectionValue(id collection) {
    if (!collection)
        return nil;
    if ([collection isKindOfClass:NSURL.class] ||
        [collection isKindOfClass:NSString.class]) {
        return MGAudioURLFromValue(collection);
    }

    NSArray *items = nil;
    if ([collection isKindOfClass:NSArray.class]) {
        items = collection;
    } else if ([collection isKindOfClass:NSSet.class]) {
        items = [(NSSet *)collection allObjects];
    } else if ([collection isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = collection;
        NSURL *direct = MGAudioURLFromValue(dict[@"url"] ?: dict[@"src"] ?
                                                                          : dict[@"uri"]);
        if (direct)
            return direct;
        id candidates = dict[@"candidates"] ?: dict[@"items"] ?
                                                              : dict[@"urls"];
        if ([candidates isKindOfClass:NSArray.class] ||
            [candidates isKindOfClass:NSSet.class]) {
            return MGAudioURLFromCollectionValue(candidates);
        }
        return nil;
    }

    for (id item in items ?: @[]) {
        NSURL *url = nil;
        if ([item isKindOfClass:NSDictionary.class]) {
            NSDictionary *dict = item;
            url = MGAudioURLFromValue(dict[@"url"] ?: dict[@"src"] ?
                                                                    : dict[@"uri"]);
        } else {
            url = MGAudioURLFromValue(MGAudioObjectForSelector(item, @"url")
                                           ?: MGAudioKVCObject(item, @"url"));
            if (!url)
                url =
                    MGAudioURLFromValue(MGAudioObjectForSelector(item, @"urlString")
                                             ?: MGAudioKVCObject(item, @"urlString"));
            if (!url)
                url = MGAudioURLFromValue(item);
        }
        if (url)
            return url;
    }
    return nil;
}

static NSURL *MGAudioURLForNames(id object, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSURL *url = MGAudioURLFromValue(MGAudioObjectForSelector(object, name));
        if (!url)
            url = MGAudioURLFromValue(MGAudioKVCObject(object, name));
        if (url)
            return url;
    }
    return nil;
}

static NSURL *MGAudioCollectionURLForNames(id object,
                                            NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSURL *url =
            MGAudioURLFromCollectionValue(MGAudioObjectForSelector(object, name));
        if (!url)
            url = MGAudioURLFromCollectionValue(MGAudioKVCObject(object, name));
        if (url)
            return url;
    }
    return nil;
}

static NSString *MGAudioManifestString(id value) {
    if ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 10)
        return value;
    if ([value isKindOfClass:NSData.class] && [(NSData *)value length] > 10) {
        NSString *string = [[NSString alloc] initWithData:value
                                                 encoding:NSUTF8StringEncoding];
        return string.length > 10 ? string : nil;
    }
    return nil;
}

static NSURL *MGAudioURLFromDashManifest(NSString *manifest) {
    NSArray<MGDashRepresentation *> *representations =
        [MGDashParser parseManifest:manifest ?: @""];
    MGDashRepresentation *best = nil;
    for (MGDashRepresentation *rep in representations) {
        if (![rep.contentType.lowercaseString containsString:@"audio"] || !rep.url)
            continue;
        if (!best || rep.bandwidth > best.bandwidth)
            best = rep;
    }
    return best.url;
}

static NSURL *MGAudioDashAudioURLFromObject(id object) {
    for (NSString *name in @[
             @"dashManifestData", @"videoDashManifest", @"dashManifest",
             @"audioDashManifest"
         ]) {
        NSString *manifest =
            MGAudioManifestString(MGAudioObjectForSelector(object, name));
        if (!manifest)
            manifest = MGAudioManifestString(MGAudioKVCObject(object, name));
        NSURL *url = MGAudioURLFromDashManifest(manifest);
        if (url)
            return url;
    }

    for (NSString *key in
         @[ @"dash_manifest", @"video_dash_manifest", @"audio_dash_manifest" ]) {
        NSURL *url = MGAudioURLFromDashManifest(
            MGAudioManifestString(MGAudioFieldCacheValue(object, key)));
        if (url)
            return url;
    }

    id ivarValue = MGAudioIvarValue(object, "_dashManifestData");
    return MGAudioURLFromDashManifest(MGAudioManifestString(ivarValue));
}

static BOOL MGAudioObjectLooksAudioLike(id object) {
    if (!object)
        return NO;
    NSString *className = NSStringFromClass([object class]);
    return [className containsString:@"Audio"] ||
           [className containsString:@"Music"] ||
           [className containsString:@"Sound"] ||
           [className containsString:@"Track"];
}

static BOOL MGAudioKeyLooksAudioLike(NSString *key) {
    NSString *lower = key.lowercaseString;
    return [lower containsString:@"audio"] || [lower containsString:@"music"] ||
           [lower containsString:@"sound"] || [lower containsString:@"track"] ||
           [lower containsString:@"dash"] || [lower containsString:@"manifest"];
}

static BOOL MGAudioKeyLooksGenericURLLike(NSString *key) {
    NSString *lower = key.lowercaseString;
    return [lower containsString:@"url"] || [lower containsString:@"uri"] ||
           [lower containsString:@"download"] ||
           [lower containsString:@"progressive"];
}

static BOOL MGAudioDictionaryLooksAudioLike(NSDictionary *dict) {
    for (id key in dict.allKeys) {
        if ([key isKindOfClass:NSString.class] &&
            MGAudioKeyLooksAudioLike((NSString *)key)) {
            return YES;
        }
    }
    return NO;
}

static BOOL MGAudioBoolValue(id value) {
    if (!value)
        return NO;
    if ([value respondsToSelector:@selector(boolValue)])
        return [value boolValue];
    return NO;
}

static NSURL *MGAudioBestVideoURLFromVersions(id versions) {
    NSArray *items = nil;
    if ([versions isKindOfClass:NSArray.class]) {
        items = versions;
    } else if ([versions isKindOfClass:NSDictionary.class]) {
        id candidates = ((NSDictionary *)versions)[@"candidates"]
                            ?: ((NSDictionary *)versions)[@"items"];
        if ([candidates isKindOfClass:NSArray.class])
            items = candidates;
    }

    NSURL *bestURL = nil;
    NSInteger bestArea = -1;
    for (id item in items ?: @[]) {
        id urlValue = nil;
        NSInteger width = 0;
        NSInteger height = 0;
        if ([item isKindOfClass:NSDictionary.class]) {
            NSDictionary *dict = item;
            urlValue = dict[@"url"] ?: dict[@"src"];
            width = [dict[@"width"] integerValue];
            height = [dict[@"height"] integerValue];
        } else {
            urlValue = MGAudioObjectForSelector(item, @"url")
                           ?: MGAudioKVCObject(item, @"url");
            id widthValue = MGAudioObjectForSelector(item, @"width")
                                ?: MGAudioKVCObject(item, @"width");
            id heightValue = MGAudioObjectForSelector(item, @"height")
                                 ?: MGAudioKVCObject(item, @"height");
            width = [widthValue integerValue];
            height = [heightValue integerValue];
        }
        NSURL *url = MGAudioURLFromValue(urlValue);
        if (!url)
            continue;
        NSInteger area = width * height;
        if (!bestURL || area > bestArea) {
            bestURL = url;
            bestArea = area;
        }
    }
    return bestURL;
}

static BOOL MGAudioMediaHasAudio(id object, NSMutableSet<NSValue *> *visited,
                                  NSUInteger depth) {
    if (!object || depth > 4)
        return NO;
    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return NO;
    [visited addObject:identity];

    if ([object isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = object;
        for (NSString *key in @[
                 @"has_audio", @"hasAudio", @"audio_enabled", @"contains_audio",
                 @"audio_detected", @"is_audio_detected", @"audio_available",
                 @"is_audio_available", @"has_original_audio"
             ]) {
            if (MGAudioBoolValue(dict[key]))
                return YES;
        }
        for (id value in dict.allValues) {
            if (MGAudioMediaHasAudio(value, visited, depth + 1))
                return YES;
        }
        return NO;
    }
    if ([object isKindOfClass:NSArray.class] ||
        [object isKindOfClass:NSSet.class]) {
        for (id value in object) {
            if (MGAudioMediaHasAudio(value, visited, depth + 1))
                return YES;
        }
        return NO;
    }

    for (NSString *name in @[
             @"hasAudio", @"audioEnabled", @"containsAudio", @"isAudioDetected",
             @"audioDetected", @"isAudioAvailable", @"audioAvailable",
             @"hasOriginalAudio"
         ]) {
        id value = MGAudioObjectForSelector(object, name)
                       ?: MGAudioKVCObject(object, name);
        if (MGAudioBoolValue(value))
            return YES;
    }

    for (NSString *key in @[
             @"has_audio", @"audio_enabled", @"contains_audio", @"audio_detected",
             @"is_audio_detected", @"audio_available", @"is_audio_available",
             @"has_original_audio"
         ]) {
        if (MGAudioBoolValue(MGAudioFieldCacheValue(object, key)))
            return YES;
    }

    for (NSString *name in @[
             @"media", @"item", @"video", @"rawVideo", @"clipsMedia", @"clipsItem",
             @"post", @"clipsMetadata", @"musicInfo", @"musicMetadata",
             @"originalAudio", @"originalAudioInfo", @"originalSoundInfo",
             @"audioTrack"
         ]) {
        id nested = MGAudioObjectForSelector(object, name)
                        ?: MGAudioKVCObject(object, name);
        if (nested && nested != object &&
            MGAudioMediaHasAudio(nested, visited, depth + 1))
            return YES;
    }
    for (NSString *key in @[
             @"clips_metadata", @"music_info", @"music_metadata", @"original_audio",
             @"original_audio_info", @"original_sound_info", @"audio",
             @"audio_track", @"video"
         ]) {
        id nested = MGAudioFieldCacheValue(object, key);
        if (nested && nested != object &&
            MGAudioMediaHasAudio(nested, visited, depth + 1))
            return YES;
    }
    return NO;
}

static NSURL *MGAudioVideoURLFromObject(id object,
                                         NSMutableSet<NSValue *> *visited,
                                         NSUInteger depth) {
    if (!object || depth > 4)
        return nil;
    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    if ([object isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = object;
        NSURL *direct = MGAudioURLFromValue(dict[@"video_url"] ?: dict[@"videoURL"] ?
                                                                                     : dict[@"url"]);
        if (direct)
            return direct;
        NSURL *versionURL = MGAudioBestVideoURLFromVersions(
            dict[@"video_versions"] ?: dict[@"videoVersions"]);
        if (versionURL)
            return versionURL;
        for (id value in dict.allValues) {
            NSURL *url = MGAudioVideoURLFromObject(value, visited, depth + 1);
            if (url)
                return url;
        }
        return nil;
    }
    if ([object isKindOfClass:NSArray.class] ||
        [object isKindOfClass:NSSet.class]) {
        for (id value in object) {
            NSURL *url = MGAudioVideoURLFromObject(value, visited, depth + 1);
            if (url)
                return url;
        }
        return nil;
    }

    NSURL *mediaVideoURL = [MGUtils getVideoUrlForMedia:object];
    if (mediaVideoURL)
        return mediaVideoURL;

    NSURL *direct = MGAudioURLForNames(object, @[
        @"videoURL", @"videoUrl", @"playableURL", @"playableUrl",
        @"progressiveDownloadURL"
    ]);
    if (direct)
        return direct;

    NSURL *fieldCacheURL = MGAudioBestVideoURLFromVersions(
        MGAudioFieldCacheValue(object, @"video_versions"));
    if (fieldCacheURL)
        return fieldCacheURL;

    for (NSString *name in @[
             @"media", @"item", @"video", @"rawVideo", @"clipsMedia", @"clipsItem",
             @"post", @"clipsMetadata"
         ]) {
        id nested = MGAudioObjectForSelector(object, name)
                        ?: MGAudioKVCObject(object, name);
        if (nested && nested != object) {
            NSURL *url = MGAudioVideoURLFromObject(nested, visited, depth + 1);
            if (url)
                return url;
        }
    }
    for (NSString *key in @[ @"video", @"video_versions", @"clips_metadata" ]) {
        id nested = MGAudioFieldCacheValue(object, key);
        if (nested && nested != object) {
            NSURL *url = MGAudioVideoURLFromObject(nested, visited, depth + 1);
            if (url)
                return url;
        }
    }
    return nil;
}

static NSURL *MGAudioFallbackVideoURLFromMediaObject(id mediaObject) {
    if (!MGAudioMediaHasAudio(mediaObject, [NSMutableSet set], 0))
        return nil;
    return MGAudioVideoURLFromObject(mediaObject, [NSMutableSet set], 0);
}

static BOOL MGAudioShouldTraverseObject(id object) {
    if (!object)
        return NO;
    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSURL.class] ||
        [object isKindOfClass:NSData.class] ||
        [object isKindOfClass:UIImage.class] ||
        [object isKindOfClass:UIView.class] ||
        [object isKindOfClass:UIViewController.class]) {
        return NO;
    }
    NSString *name = NSStringFromClass([object class]);
    return [name containsString:@"Direct"] || [name containsString:@"Audio"] ||
           [name containsString:@"Message"] || [name containsString:@"Media"] ||
           [name containsString:@"GraphQL"] || [name containsString:@"GQL"] ||
           [name containsString:@"Model"];
}

static NSURL *MGAudioBestURLFromObject(id mediaObject,
                                        NSMutableSet<NSValue *> *visited,
                                        NSUInteger depth) {
    if (!mediaObject || depth > 5)
        return nil;
    if ([mediaObject isKindOfClass:NSURL.class] ||
        [mediaObject isKindOfClass:NSString.class]) {
        return depth == 0 ? MGAudioURLFromValue(mediaObject) : nil;
    }

    NSValue *identity = [NSValue valueWithNonretainedObject:mediaObject];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    NSURL *direct = MGAudioURLForNames(mediaObject, @[
        @"audioFileUrl", @"audioFileURL", @"playableAudioURL", @"audioURL",
        @"audioUrl", @"progressiveDownloadURL", @"progressiveDownloadUrl",
        @"progressiveAudioURL", @"progressiveAudioUrl", @"_progressiveAudioUrl",
        @"audioSrc"
    ]);
    if (direct)
        return direct;

    NSURL *collectionURL = MGAudioCollectionURLForNames(mediaObject, @[
        @"_audioUrls", @"audioUrls", @"audioURLs", @"allAudioURLs",
        @"_allDashAudioURLs", @"allDashAudioURLs", @"sortedAudioURLsBySize"
    ]);
    if (collectionURL)
        return collectionURL;

    NSURL *dashAudioURL = MGAudioDashAudioURLFromObject(mediaObject);
    if (dashAudioURL)
        return dashAudioURL;

    if (MGAudioObjectLooksAudioLike(mediaObject)) {
        NSURL *genericAudioURL = MGAudioURLForNames(
            mediaObject,
            @[ @"mediaUrl", @"mediaURL", @"downloadUrl", @"downloadURL", @"url" ]);
        if (genericAudioURL)
            return genericAudioURL;
    }

    if ([mediaObject isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)mediaObject;
        NSURL *direct = MGAudioURLFromValue(dict[@"audioFileUrl"] ?: dict[@"audioFileURL"]         ?
                                                                  : dict[@"playableAudioURL"]       ?
                                                                  : dict[@"audioURL"]               ?
                                                                  : dict[@"audioUrl"]               ?
                                                                  : dict[@"progressiveAudioURL"]    ?
                                                                  : dict[@"progressiveAudioUrl"]    ?
                                                                  : dict[@"progressiveDownloadURL"] ?
                                                                                                    : dict[@"progressiveDownloadUrl"]);
        if (direct)
            return direct;
        if (!MGAudioDictionaryLooksAudioLike(dict))
            return nil;
        for (id value in dict.allValues) {
            NSURL *url = MGAudioBestURLFromObject(value, visited, depth + 1);
            if (url)
                return url;
        }
    } else if ([mediaObject isKindOfClass:NSArray.class] ||
               [mediaObject isKindOfClass:NSSet.class]) {
        for (id value in mediaObject) {
            NSURL *url = MGAudioBestURLFromObject(value, visited, depth + 1);
            if (url)
                return url;
        }
    }

    for (NSString *name in @[
             @"audio",
             @"audioAsset",
             @"music",
             @"originalAudio",
             @"originalAudioInfo",
             @"clipsAudio",
             @"sound",
             @"musicInfo",
             @"musicMetadata",
             @"originalSoundInfo",
             @"audioTrack",
             @"sundialMusicAsset",
             @"sundialOriginalAudioAsset",
             @"videoURLProvider",
             @"asMusicInfoFragment",
             @"musicAssetInfo",
             @"musicConsumptionInfo",
             @"media",
             @"item",
             @"viewModel",
             @"message",
             @"messageCellViewModel",
             @"audioMessageViewModel",
             @"messageMetadata"
         ]) {
        id nested = MGAudioObjectForSelector(mediaObject, name)
                        ?: MGAudioKVCObject(mediaObject, name);
        if (nested && nested != mediaObject) {
            NSURL *url = MGAudioKeyLooksAudioLike(name)
                             ? (MGAudioURLFromValue(nested)
                                    ?: MGAudioURLFromCollectionValue(nested))
                             : nil;
            if (!url)
                url = MGAudioBestURLFromObject(nested, visited, depth + 1);
            if (url)
                return url;
        }
    }

    for (NSString *key in @[
             @"audio", @"audio_asset", @"music", @"music_info", @"music_metadata",
             @"music_asset_info", @"audio_asset_info", @"clips_audio",
             @"clips_metadata", @"original_audio", @"original_audio_info",
             @"original_sound_info", @"audio_track"
         ]) {
        id nested = MGAudioFieldCacheValue(mediaObject, key);
        if (nested && nested != mediaObject) {
            NSURL *url = MGAudioURLFromValue(nested)
                             ?: MGAudioBestURLFromObject(nested, visited, depth + 1);
            if (url)
                return url;
        }
    }

    if (MGAudioShouldTraverseObject(mediaObject)) {
        for (Class cls = [mediaObject class]; cls && cls != NSObject.class;
             cls = class_getSuperclass(cls)) {
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList(cls, &count);
            for (unsigned int i = 0; i < count; i++) {
                Ivar ivar = ivars[i];
                const char *encoding = ivar_getTypeEncoding(ivar);
                if (!encoding || encoding[0] != '@')
                    continue;
                id value = nil;
                @try {
                    value = object_getIvar(mediaObject, ivar);
                } @catch (__unused NSException *exception) {
                    value = nil;
                }

                NSString *ivarName =
                    [NSString stringWithUTF8String:ivar_getName(ivar) ?: ""];
                BOOL ivarIsAudioURL = MGAudioKeyLooksAudioLike(ivarName) ||
                                      (MGAudioObjectLooksAudioLike(mediaObject) &&
                                       MGAudioKeyLooksGenericURLLike(ivarName));
                NSURL *url = ivarIsAudioURL
                                 ? (MGAudioURLFromValue(value)
                                        ?: MGAudioURLFromCollectionValue(value))
                                 : nil;
                if (!url)
                    url = MGAudioBestURLFromObject(value, visited, depth + 1);
                if (url) {
                    free(ivars);
                    return url;
                }
            }
            free(ivars);
        }
    }

    return nil;
}

static NSTimeInterval MGAudioDurationForObject(id object) {
    for (NSString *name in @[
             @"duration", @"durationSeconds", @"audioDuration",
             @"audioDurationSeconds", @"videoDuration"
         ]) {
        id value = MGAudioObjectForSelector(object, name)
                       ?: MGAudioKVCObject(object, name);
        if ([value respondsToSelector:@selector(doubleValue)] &&
            [value doubleValue] > 0.0) {
            return [value doubleValue];
        }
    }
    return 0.0;
}

static MGGallerySaveMetadata *
MGAudioMetadataFromItem(MGAudioItem *item, MGGallerySaveMetadata *metadata) {
    MGGallerySaveMetadata *resolved =
        metadata ?: [[MGGallerySaveMetadata alloc] init];
    resolved.source = (int16_t)[item gallerySource];
    // The "audio" placeholder only names files that have nothing better; an
    // artist display name in importFileNameStem already names this one.
    if (!resolved.sourceUsername.length && (item.artist.length > 0 || !resolved.importFileNameStem.length)) {
        resolved.sourceUsername = item.artist.length > 0 ? item.artist : @"audio";
    }
    if (!resolved.sourceMediaPK.length) {
        resolved.sourceMediaPK = item.mediaIdentifier;
    }
    if (!resolved.sourceMediaURLString.length) {
        NSString *rawURL = item.sourceURLString ?: item.url.absoluteString;
        // Normalize by stripping query/fragment for stable duplicate detection (CDN params change)
        if (rawURL.length > 0) {
            NSURLComponents *components = [NSURLComponents componentsWithString:rawURL];
            if (components) {
                components.query = nil;
                components.fragment = nil;
                resolved.sourceMediaURLString = components.string ?: rawURL;
            } else {
                resolved.sourceMediaURLString = rawURL;
            }
        }
    }
    if (!resolved.customName.length && item.title.length > 0) {
        resolved.customName = item.title;
    }
    if (resolved.durationSeconds <= 0.05) {
        resolved.durationSeconds = item.duration;
    }
    return resolved;
}

static NSString *MGAudioNotificationIdentifier(NSString *provided,
                                                MGAudioAction action) {
    if (provided.length > 0)
        return provided;
    switch (action) {
    case MGAudioActionSaveToGallery:
    case MGAudioActionConvertAndSaveToGallery:
        return kMGNotificationDownloadGallery;
    case MGAudioActionCopyURL:
        return kMGNotificationDownloadShare;
    case MGAudioActionSaveToFiles:
        return kMGNotificationDownloadAudio;
    case MGAudioActionShare:
    case MGAudioActionConvertAndShare:
    case MGAudioActionPlay:
    default:
        return kMGNotificationDownloadShare;
    }
}

static void MGAudioConvertToM4A(NSURL *sourceURL, NSString *basename,
                                 void (^progress)(float, NSString *),
                                 void (^completion)(NSURL *, NSError *)) {
    NSString *safeBase = basename.length > 0 ? basename : NSUUID.UUID.UUIDString;
    NSURL *outputURL = [NSURL
        fileURLWithPath:[NSTemporaryDirectory()
                            stringByAppendingPathComponent:
                                [NSString stringWithFormat:@"%@.m4a", safeBase]]];
    [[NSFileManager defaultManager] removeItemAtURL:outputURL error:nil];

    void (^runFFmpegFallback)(NSError *) = ^(NSError *avError) {
        if (![MGMediaFFmpeg isAvailable]) {
            if (completion)
                completion(
                    nil,
                    avError
                        ?: [MGUtils errorWithDescription:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_CONVERSION_FAILED_TEXT")]);
            return;
        }
        if (progress)
            progress(0.1f, MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_FINALIZING_AUDIO_TEXT"));
        [MGMediaFFmpeg extractAudioFileURL:sourceURL
            preferredBasename:safeBase
            progress:^(double ffmpegProgress, NSString *stage) {
                if (progress)
                    progress(0.1f + (float)(ffmpegProgress * 0.85),
                             stage.length > 0 ? stage : MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_FINALIZING_AUDIO_TEXT"));
            }
            completion:^(NSURL *_Nullable ffmpegURL,
                         NSError *_Nullable ffmpegError) {
                if (ffmpegURL && !ffmpegError) {
                    if (completion)
                        completion(ffmpegURL, nil);
                    return;
                }
                if (completion)
                    completion(nil, ffmpegError ?: avError ?
                                                           : [MGUtils errorWithDescription:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_CONVERSION_FAILED_TEXT")]);
            }
            cancelOut:nil];
    };

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:sourceURL options:nil];
    AVAssetExportSession *export =
        [[AVAssetExportSession alloc] initWithAsset:asset
                                         presetName:AVAssetExportPresetAppleM4A];
    if (!export) {
        runFFmpegFallback(
            [MGUtils errorWithDescription:
                          MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_AUDIO_CONVERSION_NOT_AVAILABLE_FILE_TEXT")]);
        return;
    }
    export.outputURL = outputURL;
    export.outputFileType = AVFileTypeAppleM4A;
    export.shouldOptimizeForNetworkUse = YES;
    if (progress)
        progress(0.05f, MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT"));
    [export exportAsynchronouslyWithCompletionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (export.status == AVAssetExportSessionStatusCompleted &&
                [[NSFileManager defaultManager] fileExistsAtPath:outputURL.path]) {
                if (completion)
                    completion(outputURL, nil);
                return;
            }
            NSError *error =
                export.error
                    ?: [MGUtils errorWithDescription:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_CONVERSION_FAILED_TEXT")];
            runFFmpegFallback(error);
        });
    }];
}

static BOOL MGAudioShouldConvertURL(NSURL *url, BOOL explicitConvert) {
    if (explicitConvert)
        return YES;
    NSString *ext = url.pathExtension.lowercaseString;
    if (ext.length == 0)
        return YES;
    return ![@[ @"m4a", @"mp3", @"aac", @"caf", @"wav" ] containsObject:ext];
}

static NSString *MGAudioBasename(MGAudioItem *item) {
    NSString *identifier = item.mediaIdentifier.length > 0
                               ? item.mediaIdentifier
                               : NSUUID.UUID.UUIDString;
    return [NSString stringWithFormat:@"martygram_audio_%@", identifier];
}

static void MGAudioPresentSaveToFiles(NSURL *fileURL,
                                       MGGallerySaveMetadata *metadata,
                                       UIViewController *presenter,
                                       UIView *sourceView,
                                       NSString *identifier) {
    if (!fileURL.isFileURL)
        return;
    UIViewController *controller = presenter ?: topMostController();
    if (!controller) {
        MGNotify(identifier, MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_COULD_NOT_OPEN_FILES_TEXT"), nil, @"error_filled",
                  MGNotificationToneError);
        return;
    }

    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForExportingURLs:@[ MGExportShareableFileURL(fileURL, metadata, MGDownloadDestinationShare) ]
                                                              asCopy:YES];
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    if (sourceView) {
        picker.popoverPresentationController.sourceView = sourceView;
        picker.popoverPresentationController.sourceRect = sourceView.bounds;
    }
    [controller presentViewController:picker animated:YES completion:nil];
}

static void MGAudioDownloadForSaveToFiles(MGAudioItem *item, BOOL convert,
                                           MGGallerySaveMetadata *metadata,
                                           UIViewController *presenter,
                                           UIView *sourceView,
                                           NSString *identifier) {
    BOOL showProgress = MGNotificationIsEnabled(identifier);
    // Cancelling stops the download; a conversion already running finishes on
    // its own, but nothing is presented once the pill was cancelled.
    __block BOOL cancelled = NO;
    __block NSURLSessionDownloadTask *task = nil;
    __block MGNotificationPillView *pill =
        showProgress ? MGNotifyProgress(identifier, MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_DOWNLOADING_AUDIO_TEXT"), ^{
            cancelled = YES;
            [task cancel];
            [pill dismiss];
        })
                     : nil;

    void (^finishWithError)(NSString *, NSString *) =
        ^(NSString *title, NSString *subtitle) {
            if (cancelled)
                return;
            if (pill) {
                [pill showErrorWithTitle:title subtitle:subtitle icon:nil];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(MGNotificationPillDuration() *
                                                       NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                                   [pill dismiss];
                               });
            } else {
                MGNotify(identifier, title, subtitle, @"error_filled",
                          MGNotificationToneError);
            }
        };

    void (^presentFile)(NSURL *) = ^(NSURL *fileURL) {
        if (cancelled)
            return;
        if (pill)
            [pill dismiss];
        MGAudioPresentSaveToFiles(fileURL, metadata, presenter, sourceView, identifier);
    };

    void (^processDownloadedFile)(NSURL *) = ^(NSURL *sourceURL) {
        if (cancelled)
            return;
        if (MGAudioShouldConvertURL(sourceURL, convert)) {
            if (pill)
                [pill updateProgressTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT") subtitle:nil];
            MGAudioConvertToM4A(
                sourceURL, MGAudioBasename(item),
                ^(float progress, NSString *title) {
                    (void)title;
                    if (pill)
                        [pill setProgress:0.75f + progress * 0.2f animated:YES];
                },
                ^(NSURL *outputURL, NSError *convertError) {
                    if (outputURL)
                        presentFile(outputURL);
                    else
                        finishWithError(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_CONVERSION_FAILED_TEXT"),
                                        convertError.localizedDescription
                                            ?: MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_UNABLE_CONVERT_AUDIO_TEXT"));
                });
            return;
        }
        presentFile(sourceURL);
    };

    if (item.url.isFileURL) {
        processDownloadedFile(item.url);
        return;
    }

    NSURLSessionConfiguration *configuration =
        [NSURLSessionConfiguration defaultSessionConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    task = [session
        downloadTaskWithURL:item.url
          completionHandler:^(NSURL *location, NSURLResponse *response,
                              NSError *error) {
              (void)response;
              NSURL *movedTempURL = nil;
              NSError *moveError = nil;
              if (location && !error) {
                  NSString *ext = item.url.pathExtension.length > 0
                                      ? item.url.pathExtension
                                      : @"m4a";
                  movedTempURL = [NSURL
                      fileURLWithPath:[NSTemporaryDirectory()
                                          stringByAppendingPathComponent:
                                              [NSString
                                                  stringWithFormat:@"%@-raw.%@",
                                                                   MGAudioBasename(
                                                                       item),
                                                                   ext]]];
                  [[NSFileManager defaultManager] removeItemAtURL:movedTempURL
                                                            error:nil];
                  if (![[NSFileManager defaultManager] moveItemAtURL:location
                                                               toURL:movedTempURL
                                                               error:&moveError]) {
                      movedTempURL = nil;
                  }
              }
              dispatch_async(dispatch_get_main_queue(), ^{
                  if (error || !movedTempURL) {
                      finishWithError(MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_AUDIO_DOWNLOAD_FAILED_TEXT"), error.localizedDescription ?: moveError.localizedDescription ?
                                                                                                                             : MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_REFRESH_SOURCE_TRY_AGAIN_IF_URL_EXPIRED_TEXT"));
                      return;
                  }
                  if (pill)
                      [pill setProgress:0.7f animated:YES];
                  processDownloadedFile(movedTempURL);
              });
          }];
    [task resume];
}

@implementation MGAudioDownloadCoordinator

+ (NSString *)processingBasenameForAudioItem:(MGAudioItem *)item {
    return MGAudioBasename(item);
}

+ (void)convertAudioAtURL:(NSURL *)sourceURL
                 basename:(NSString *)basename
                 progress:(void (^)(float, NSString *))progress
               completion:(void (^)(NSURL *, NSError *))completion {
    MGAudioConvertToM4A(sourceURL, basename, progress, completion);
}

+ (NSURL *)bestAudioURLFromMediaObject:(id)mediaObject {
    if (!mediaObject)
        return nil;
    NSURL *direct = MGAudioBestURLFromObject(mediaObject, [NSMutableSet set], 0);
    if (direct)
        return direct;

    return MGAudioURLFromDashManifest(
        [MGDashParser dashManifestForMedia:mediaObject]);
}

+ (NSURL *)bestAudioDownloadURLFromMediaObject:(id)mediaObject {
    return [self bestAudioURLFromMediaObject:mediaObject]
               ?: MGAudioFallbackVideoURLFromMediaObject(mediaObject);
}

+ (MGAudioItem *)audioItemFromMediaObject:(id)mediaObject
                                    source:(MGAudioSource)source {
    return [self audioItemFromMediaObject:mediaObject
                                   source:source
                       allowVideoFallback:NO];
}

+ (MGAudioItem *)audioItemFromMediaObject:(id)mediaObject
                                    source:(MGAudioSource)source
                        allowVideoFallback:(BOOL)allowVideoFallback {
    NSURL *url = [self bestAudioURLFromMediaObject:mediaObject];
    if (!url && allowVideoFallback) {
        url = MGAudioFallbackVideoURLFromMediaObject(mediaObject);
    }
    if (!url)
        return nil;
    MGAudioItem *item = [MGAudioItem itemWithURL:url source:source];
    item.duration = MGAudioDurationForObject(mediaObject);
    item.title = MGAudioStringValue(MGAudioObjectForSelector(mediaObject, @"title") ?: MGAudioKVCObject(mediaObject, @"title") ?
                                                                                                                                  : MGAudioObjectForSelector(mediaObject, @"displayTitle"));
    item.artist = MGAudioStringValue(MGAudioObjectForSelector(mediaObject, @"artistDisplayName") ?: MGAudioKVCObject(mediaObject, @"artistDisplayName") ?
                                                                                                  : MGAudioObjectForSelector(mediaObject, @"username")    ?
                                                                                                                                                           : MGAudioKVCObject(mediaObject, @"username"));
    item.mediaIdentifier = MGAudioStringValue(MGAudioObjectForSelector(mediaObject, @"audioAssetId") ?: MGAudioKVCObject(mediaObject, @"audioAssetId") ?
                                                                                                      : MGAudioObjectForSelector(mediaObject, @"pk")     ?
                                                                                                      : MGAudioKVCObject(mediaObject, @"pk")             ?
                                                                                                      : MGAudioObjectForSelector(mediaObject, @"id")     ?
                                                                                                                                                          : MGAudioKVCObject(mediaObject, @"id"));
    item.sourceURLString = url.absoluteString;
    return item;
}

+ (void)performAction:(MGAudioAction)action
                      item:(MGAudioItem *)item
                 presenter:(UIViewController *)presenter
                sourceView:(UIView *)sourceView
                  metadata:(MGGallerySaveMetadata *)metadata
    notificationIdentifier:(NSString *)notificationIdentifier {
    [self performAction:action
                          item:item
                     presenter:presenter
                    sourceView:sourceView
                      metadata:metadata
        notificationIdentifier:notificationIdentifier
                playbackSource:MGFullScreenPlaybackSourceUnknown
                 pausePlayback:nil
                resumePlayback:nil];
}

+ (void)performAction:(MGAudioAction)action
                      item:(MGAudioItem *)item
                 presenter:(UIViewController *)presenter
                sourceView:(UIView *)sourceView
                  metadata:(MGGallerySaveMetadata *)metadata
    notificationIdentifier:(NSString *)notificationIdentifier
            playbackSource:(MGFullScreenPlaybackSource)playbackSource
             pausePlayback:(MGMediaPreviewPlaybackBlock)pausePlayback
            resumePlayback:(MGMediaPreviewPlaybackBlock)resumePlayback {
    if (!item.url) {
        MGNotify(MGAudioNotificationIdentifier(notificationIdentifier, action),
                  MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"), nil, @"error_filled",
                  MGNotificationToneError);
        return;
    }

    NSString *identifier =
        MGAudioNotificationIdentifier(notificationIdentifier, action);
    if (action == MGAudioActionCopyURL) {
        UIPasteboard.generalPasteboard.string = item.url.absoluteString;
        MGNotify(identifier, MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_COPIED_AUDIO_URL_TEXT"), nil, @"copy_filled",
                  MGNotificationToneSuccess);
        return;
    }

    if (action == MGAudioActionPlay) {
        MGMediaItem *previewItem = [MGMediaItem itemWithFileURL:item.url];
        previewItem.mediaType = MGMediaItemTypeAudio;
        previewItem.galleryMetadata = MGAudioMetadataFromItem(item, metadata);
        previewItem.title = item.title.length > 0 ? item.title : MGL(@"COMMON_MEDIA_TYPE_AUDIO");
        [MGFullScreenMediaPlayer showMediaItems:@[ previewItem ]
                                 startingAtIndex:0
                                        metadata:previewItem.galleryMetadata
                                  playbackSource:playbackSource
                                      sourceView:sourceView
                                      controller:presenter
                                   pausePlayback:pausePlayback
                                  resumePlayback:resumePlayback];
        return;
    }

    BOOL saveToFilesAction = (action == MGAudioActionSaveToFiles);
    BOOL convert = (action == MGAudioActionConvertAndShare ||
                    action == MGAudioActionConvertAndSaveToGallery);
    MGDownloadDestination destination =
        saveToFilesAction ? MGDownloadDestinationCacheOnly
                          : ((action == MGAudioActionSaveToGallery ||
                              action == MGAudioActionConvertAndSaveToGallery)
                                 ? MGDownloadDestinationGallery
                                 : MGDownloadDestinationShare);
    MGGallerySaveMetadata *resolvedMetadata =
        MGAudioMetadataFromItem(item, metadata);

    NSString *scheme = item.url.scheme.lowercaseString;
    if (!item.url.isFileURL && ![@[ @"http", @"https" ] containsObject:scheme]) {
        MGNotify(identifier, MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_AUDIO_DOWNLOAD_FAILED_TEXT"),
                  MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_INSTAGRAM_EXPOSED_UNSUPPORTED_AUDIO_URL_REFRESH_THREAD_TRY_AGAIN_TEXT"),
                  @"error_filled", MGNotificationToneError);
        return;
    }

    if (saveToFilesAction) {
        if (item.url.isFileURL && !MGAudioShouldConvertURL(item.url, convert)) {
            MGAudioPresentSaveToFiles(item.url, resolvedMetadata, presenter, sourceView, identifier);
            return;
        }
        MGAudioDownloadForSaveToFiles(item, convert, resolvedMetadata, presenter, sourceView,
                                       identifier);
        return;
    }

    if (!MGAudioShouldConvertURL(item.url, convert)) {
        NSString *extension = [item preferredFileExtension];
        MGDownloadItemRequest *itemRequest = item.url.isFileURL
                                                  ? [MGDownloadItemRequest itemWithLocalPath:item.url.path
                                                                                    mediaKind:MGDownloadMediaKindAudio]
                                                  : [MGDownloadItemRequest itemWithRemoteURL:item.url
                                                                                    mediaKind:MGDownloadMediaKindAudio];
        itemRequest.preferredFileExtension = extension;
        itemRequest.metadata = resolvedMetadata;
        itemRequest.expectedFilenameStem =
            [[MGDownloadHelpers preferredFilenameForURL:item.url
                                               mediaKind:MGDownloadMediaKindAudio
                                                metadata:resolvedMetadata] stringByDeletingPathExtension];
        MGDownloadRequest *request =
            [MGDownloadRequest requestWithItems:@[ itemRequest ]
                                     destination:destination];
        request.metadata = resolvedMetadata;
        request.notificationIdentifier = identifier;
        request.presenter = presenter;
        request.anchorView = sourceView;
        request.sourceSurface = MGDownloadSourceSurfaceAudioPage;
        request.titleOverride = item.title.length > 0 ? item.title : nil;
        request.presentationMode = MGNotificationIsEnabled(identifier) ? MGDownloadPresentationModeQueuePill
                                                               : MGDownloadPresentationModeErrorsOnly;
        [[MGDownloadService shared] submitRequest:request completion:nil];
        return;
    }

    MGDownloadItemRequest *itemRequest =
        [MGDownloadItemRequest itemWithRemoteURL:item.url
                                        mediaKind:MGDownloadMediaKindAudio];
    itemRequest.preferredFileExtension = @"m4a";
    itemRequest.metadata = resolvedMetadata;
    itemRequest.requiresAudioConversion = YES;
    itemRequest.audioProcessingBasename =
        [self processingBasenameForAudioItem:item];
    MGDownloadRequest *request =
        [MGDownloadRequest requestWithItems:@[ itemRequest ]
                                 destination:destination];
    request.metadata = resolvedMetadata;
    request.notificationIdentifier = identifier;
    request.presenter = presenter;
    request.anchorView = sourceView;
    request.sourceSurface = MGDownloadSourceSurfaceAudioPage;
    request.titleOverride = item.title.length > 0 ? item.title : nil;
    request.presentationMode = MGNotificationIsEnabled(identifier) ? MGDownloadPresentationModeQueuePill
                                                               : MGDownloadPresentationModeErrorsOnly;
    [[MGDownloadService shared] submitRequest:request completion:nil];
}

@end
