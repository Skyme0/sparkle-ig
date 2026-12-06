#import "MGStrings.h"
#import "MGDownloadHelpers.h"

#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../MGStoragePaths.h"
#import "../UI/MGNotificationCenter.h"
#import "MGDownloadService.h"

static NSString *MGDownloadDisplayUsername(NSString *username) {
    NSString *trimmed =
        [username stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 30)
        return nil;
    NSString *lower = trimmed.lowercaseString;
    NSSet<NSString *> *blocked = [NSSet setWithArray:@[
        @"more", @"options", @"menu", @"close", @"done", @"cancel", @"all",
        @"active", @"queued", @"failed", @"completed", @"clipboard", @"download",
        @"save", @"share", @"copy", @"gallery", @"photos", @"instants"
    ]];
    if ([blocked containsObject:lower])
        return nil;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
                                                   @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"] invertedSet];
    return [trimmed rangeOfCharacterFromSet:invalid].location == NSNotFound ? trimmed : nil;
}

// `showProgress` NO is a caller asking for silence on purpose (auto-save, which
// reports through its own summary), so event downloads stay fully quiet. A
// confirmation whose group shows no banner still reports a failure.
static MGDownloadPresentationMode MGDownloadPresentationModeForNotification(NSString *identifier, BOOL showProgress) {
    if (showProgress && MGNotificationIsEnabled(identifier))
        return MGDownloadPresentationModeQueuePill;
    if (!showProgress && MGNotificationIdentifierIsEvent(identifier))
        return MGDownloadPresentationModeQuiet;
    return identifier.length > 0 ? MGDownloadPresentationModeErrorsOnly : MGDownloadPresentationModeQuiet;
}

@implementation MGDownloadHelpers

+ (MGDownloadSourceSurface)sourceSurfaceForGallerySource:
    (MGGallerySource)source {
    switch (source) {
    case MGGallerySourceFeed:
        return MGDownloadSourceSurfaceFeed;
    case MGGallerySourceReels:
        return MGDownloadSourceSurfaceReels;
    case MGGallerySourceStories:
        return MGDownloadSourceSurfaceStories;
    case MGGallerySourceDMs:
        return MGDownloadSourceSurfaceDirect;
    case MGGallerySourceProfile:
        return MGDownloadSourceSurfaceProfile;
    case MGGallerySourceInstants:
        return MGDownloadSourceSurfaceInstants;
    case MGGallerySourceAudioPage:
        return MGDownloadSourceSurfaceAudioPage;
    case MGGallerySourceComments:
        return MGDownloadSourceSurfaceComments;
    default:
        return MGDownloadSourceSurfaceOther;
    }
}

+ (MGDownloadSourceSurface)sourceSurfaceForActionButtonSource:
    (NSInteger)actionButtonSource {
    switch ((MGActionButtonSource)actionButtonSource) {
    case MGActionButtonSourceFeed:
        return MGDownloadSourceSurfaceFeed;
    case MGActionButtonSourceReels:
        return MGDownloadSourceSurfaceReels;
    case MGActionButtonSourceStories:
        return MGDownloadSourceSurfaceStories;
    case MGActionButtonSourceDirect:
        return MGDownloadSourceSurfaceDirect;
    case MGActionButtonSourceProfile:
        return MGDownloadSourceSurfaceProfile;
    case MGActionButtonSourceInstants:
        return MGDownloadSourceSurfaceInstants;
    default:
        return MGDownloadSourceSurfaceOther;
    }
}

+ (MGDownloadSourceSurface)
    resolvedSourceSurface:(MGDownloadSourceSurface)surface
                 metadata:(MGGallerySaveMetadata *)metadata {
    if (surface != MGDownloadSourceSurfaceOther)
        return surface;
    if (!metadata)
        return MGDownloadSourceSurfaceOther;
    return [self sourceSurfaceForGallerySource:(MGGallerySource)metadata.source];
}

+ (nullable NSString *)historyTitleForRequest:(MGDownloadRequest *)request {
    if (request.items.count > 1) {
        NSMutableOrderedSet<NSString *> *usernames = [NSMutableOrderedSet orderedSet];
        for (MGDownloadItemRequest *item in request.items) {
            NSString *username = MGDownloadDisplayUsername(item.metadata.sourceUsername);
            if (username.length > 0)
                [usernames addObject:username];
        }
        if (usernames.count == 1)
            return usernames.firstObject;
        if (usernames.count > 1)
            return [NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOAD_HELPERS_VALUE_VALUE_MORE_FORMAT"), usernames.firstObject,
                                              (unsigned long)(usernames.count - 1)];
        return nil;
    }

    NSString *requestUsername = MGDownloadDisplayUsername(request.metadata.sourceUsername);
    if (requestUsername.length > 0)
        return requestUsername;
    for (MGDownloadItemRequest *item in request.items) {
        NSString *itemUsername = MGDownloadDisplayUsername(item.metadata.sourceUsername);
        if (itemUsername.length > 0)
            return itemUsername;
    }
    return nil;
}

+ (MGGalleryMediaType)galleryMediaTypeForKind:(MGDownloadMediaKind)kind {
    switch (kind) {
    case MGDownloadMediaKindVideo:
        return MGGalleryMediaTypeVideo;
    case MGDownloadMediaKindAudio:
        return MGGalleryMediaTypeAudio;
    default:
        return MGGalleryMediaTypeImage;
    }
}

+ (NSString *)preferredFilenameForURL:(NSURL *)url
                            mediaKind:(MGDownloadMediaKind)kind
                             metadata:(MGGallerySaveMetadata *)metadata {
    if (!url)
        return nil;
    return MGFileNameForMedia(url, [self galleryMediaTypeForKind:kind],
                               metadata);
}

+ (MGDownloadMediaKind)mediaKindForExtension:(NSString *)ext {
    NSString *lower = ext.lowercaseString;
    NSSet *audio = [NSSet setWithArray:@[
        @"m4a", @"aac", @"mp3", @"wav", @"caf", @"aiff", @"flac", @"opus", @"ogg"
    ]];
    NSSet *video = [NSSet setWithArray:@[
        @"mp4", @"mov", @"m4v", @"avi", @"webm", @"mkv", @"3gp"
    ]];
    if ([audio containsObject:lower])
        return MGDownloadMediaKindAudio;
    if ([video containsObject:lower])
        return MGDownloadMediaKindVideo;
    return MGDownloadMediaKindImage;
}

+ (nullable NSString *)stageImageForDownload:(UIImage *)image {
    NSData *data = UIImagePNGRepresentation(image);
    if (!data)
        return nil;
    NSString *directory = [[MGStoragePaths downloadsDirectory]
        stringByAppendingPathComponent:@"v2/sources"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSString *path = [directory
        stringByAppendingPathComponent:
            [[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"png"]];
    return [data writeToFile:path atomically:YES] ? path : nil;
}

+ (void)submitRemoteURL:(NSURL *)url
              extension:(NSString *)extension
            destination:(MGDownloadDestination)destination
               metadata:(MGGallerySaveMetadata *)metadata
         notificationID:(NSString *)notificationID
              presenter:(UIViewController *)presenter
             anchorView:(UIView *)anchorView
          sourceSurface:(MGDownloadSourceSurface)sourceSurface
           showProgress:(BOOL)showProgress {
    [self submitRemoteURL:url
                extension:extension
              destination:destination
                 metadata:metadata
           notificationID:notificationID
                presenter:presenter
               anchorView:anchorView
            sourceSurface:sourceSurface
             showProgress:showProgress
            configureItem:nil];
}

+ (void)submitRemoteURL:(NSURL *)url
              extension:(NSString *)extension
            destination:(MGDownloadDestination)destination
               metadata:(MGGallerySaveMetadata *)metadata
         notificationID:(NSString *)notificationID
              presenter:(UIViewController *)presenter
             anchorView:(UIView *)anchorView
          sourceSurface:(MGDownloadSourceSurface)sourceSurface
           showProgress:(BOOL)showProgress
          configureItem:(void (^)(MGDownloadItemRequest *item))configureItem {
    MGDownloadMediaKind kind = [self mediaKindForExtension:extension];
    MGDownloadItemRequest *item =
        [MGDownloadItemRequest itemWithRemoteURL:url
                                        mediaKind:kind];
    item.preferredFileExtension = extension;
    item.metadata = metadata;
    item.expectedFilenameStem =
        [[self preferredFilenameForURL:url
                             mediaKind:kind
                              metadata:metadata] stringByDeletingPathExtension];
    if (configureItem)
        configureItem(item);
    MGDownloadRequest *request =
        [MGDownloadRequest requestWithItems:@[ item ]
                                 destination:destination];
    request.metadata = metadata;
    request.notificationIdentifier = notificationID;
    request.presenter = presenter;
    request.anchorView = anchorView;
    request.sourceSurface = [self resolvedSourceSurface:sourceSurface
                                               metadata:metadata];
    request.presentationMode = MGDownloadPresentationModeForNotification(notificationID, showProgress);
    [[MGDownloadService shared] submitRequest:request completion:nil];
}

+ (void)downloadURL:(NSURL *)url
          extension:(NSString *)extension
        destination:(MGDownloadDestination)destination
           metadata:(MGGallerySaveMetadata *)metadata
     notificationID:(NSString *)notificationID
          presenter:(UIViewController *)presenter
      sourceSurface:(MGDownloadSourceSurface)sourceSurface {
    [self submitRemoteURL:url
                extension:extension
              destination:destination
                 metadata:metadata
           notificationID:notificationID
                presenter:presenter
               anchorView:nil
            sourceSurface:sourceSurface
             showProgress:YES];
}

+ (void)performBulkItems:(NSArray<MGDownloadItemRequest *> *)items
               destination:(MGDownloadDestination)destination
          actionIdentifier:(NSString *)identifier
                 presenter:(UIViewController *)presenter
                anchorView:(UIView *)anchorView
             sourceSurface:(MGDownloadSourceSurface)sourceSurface
        finalizeBatchShare:(BOOL)batchShare
    finalizeBatchClipboard:(BOOL)batchClipboard {
    if (items.count == 0) {
        MGNotify(identifier ?: kMGNotificationDownloadAllLibrary,
                  MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_DOWNLOADABLE_MEDIA_TEXT"), nil, @"error_filled",
                  MGNotificationToneError);
        return;
    }

    MGDownloadItemRequest *firstItem = items.firstObject;
    MGDownloadRequest *request =
        [MGDownloadRequest requestWithItems:items
                                 destination:destination];
    request.metadata = firstItem.metadata;
    request.notificationIdentifier = identifier;
    request.presenter = presenter;
    request.anchorView = anchorView;
    request.finalizeAsBatchShare = batchShare;
    request.finalizeAsBatchClipboard = batchClipboard;
    request.sourceSurface = sourceSurface;
    request.presentationMode = MGDownloadPresentationModeForNotification(identifier, YES);
    [[MGDownloadService shared] submitRequest:request completion:nil];
}

+ (BOOL)performBulkDownloadIdentifier:(NSString *)identifier
                                items:(NSArray<MGDownloadItemRequest *> *)items
                            presenter:(UIViewController *)presenter
                           anchorView:(UIView *)anchorView
                        sourceSurface:(MGDownloadSourceSurface)sourceSurface {
    MGDownloadDestination destination;
    BOOL batchShare = NO;
    BOOL batchClipboard = NO;

    if ([identifier isEqualToString:kMGActionDownloadAllLibrary]) {
        destination = MGDownloadDestinationPhotos;
    } else if ([identifier isEqualToString:kMGActionDownloadAllShare]) {
        destination = MGDownloadDestinationCacheOnly;
        batchShare = YES;
    } else if ([identifier isEqualToString:kMGActionDownloadAllGallery]) {
        destination = MGDownloadDestinationGallery;
    } else if ([identifier isEqualToString:kMGActionDownloadAllClipboard]) {
        destination = MGDownloadDestinationCacheOnly;
        batchClipboard = YES;
    } else {
        return NO;
    }

    [self performBulkItems:items
                   destination:destination
              actionIdentifier:identifier
                     presenter:presenter
                    anchorView:anchorView
                 sourceSurface:sourceSurface
            finalizeBatchShare:batchShare
        finalizeBatchClipboard:batchClipboard];
    return YES;
}

+ (void)submitDashDownloadWithPrimaryURL:(NSURL *)primaryURL
                            secondaryURL:(NSURL *)secondaryURL
                              optionKind:(NSInteger)optionKind
                                basename:(NSString *)basename
                                duration:(double)duration
                                   width:(NSInteger)width
                                  height:(NSInteger)height
                           sourceBitrate:(NSInteger)bandwidth
                               extension:(NSString *)extension
                                metadata:(MGGallerySaveMetadata *)metadata
                             destination:(MGDownloadDestination)destination
                          notificationID:(NSString *)notificationID
                               presenter:(UIViewController *)presenter
                           sourceSurface:(MGDownloadSourceSurface)sourceSurface
                            showProgress:(BOOL)showProgress {
    MGDownloadMediaKind kind = MGDownloadMediaKindVideo;
    if (optionKind == 3)
        kind = MGDownloadMediaKindAudio;
    MGDownloadItemRequest *item =
        [MGDownloadItemRequest itemWithRemoteURL:primaryURL
                                        mediaKind:kind];
    item.preferredFileExtension = extension;
    item.metadata = metadata;
    item.requiresDashMerge = YES;
    item.dashSecondaryURLString = secondaryURL.absoluteString;
    item.dashOptionKind = optionKind;
    item.dashDuration = duration;
    item.dashWidth = width;
    item.dashHeight = height;
    item.dashBandwidth = bandwidth;
    NSString *preferred = metadata ? [self preferredFilenameForURL:primaryURL
                                                         mediaKind:kind
                                                          metadata:metadata]
                                   : nil;
    item.expectedFilenameStem =
        preferred.length ? preferred.stringByDeletingPathExtension : basename;
    MGDownloadRequest *request =
        [MGDownloadRequest requestWithItems:@[ item ]
                                 destination:destination];
    request.metadata = metadata;
    request.notificationIdentifier = notificationID;
    request.presenter = presenter;
    request.sourceSurface = [self resolvedSourceSurface:sourceSurface
                                               metadata:metadata];
    request.presentationMode = MGDownloadPresentationModeForNotification(notificationID, showProgress);
    [[MGDownloadService shared] submitRequest:request completion:nil];
}

+ (void)submitLocalFileURL:(NSURL *)fileURL
                 extension:(NSString *)extension
               destination:(MGDownloadDestination)destination
                  metadata:(MGGallerySaveMetadata *)metadata
            notificationID:(NSString *)notificationID
                 presenter:(UIViewController *)presenter
                anchorView:(UIView *)anchorView
             sourceSurface:(MGDownloadSourceSurface)sourceSurface {
    MGDownloadMediaKind kind = [self mediaKindForExtension:extension];
    MGDownloadItemRequest *item =
        [MGDownloadItemRequest itemWithLocalPath:fileURL.path
                                        mediaKind:kind];
    item.preferredFileExtension = extension;
    item.metadata = metadata;
    item.expectedFilenameStem =
        [[self preferredFilenameForURL:fileURL
                             mediaKind:kind
                              metadata:metadata] stringByDeletingPathExtension];
    MGDownloadRequest *request =
        [MGDownloadRequest requestWithItems:@[ item ]
                                 destination:destination];
    request.metadata = metadata;
    request.notificationIdentifier = notificationID;
    request.presenter = presenter;
    request.anchorView = anchorView;
    request.sourceSurface = [self resolvedSourceSurface:sourceSurface
                                               metadata:metadata];
    request.presentationMode = MGDownloadPresentationModeForNotification(notificationID, YES);
    [[MGDownloadService shared] submitRequest:request completion:nil];
}

@end
