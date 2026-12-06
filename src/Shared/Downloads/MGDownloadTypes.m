#import "MGStrings.h"
#import "MGDownloadTypes.h"

NSErrorDomain const MGDownloadErrorDomain = @"com.martygram.download";

NSInteger const MGDownloadStoreSchemaVersion = 2;

NSString *const kMGDownloadMaxConcurrentKey = @"downloads_max_concurrent";
NSString *const kMGDownloadHistoryLimitKey = @"downloads_history_limit";
NSString *const kMGDownloadDetectDuplicatesKey = @"downloads_detect_duplicates";
NSString *const kMGDownloadBackgroundKey = @"downloads_background";
NSString *const kMGDownloadBackgroundNotificationKey = @"downloads_background_notification";

NSNotificationName const MGDownloadServiceDidChangeNotification = @"MGDownloadServiceDidChangeNotification";
NSNotificationName const MGDownloadJobDidChangeNotification = @"MGDownloadJobDidChangeNotification";

NSString *const MGDownloadNotificationJobIDKey = @"jobID";
NSString *const MGDownloadNotificationItemIDKey = @"itemID";
NSString *const MGDownloadNotificationSnapshotKey = @"snapshot";

NSError *MGDownloadError(MGDownloadErrorCode code, NSString *description, NSString *recovery) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (description.length > 0)
        info[NSLocalizedDescriptionKey] = description;
    if (recovery.length > 0)
        info[NSLocalizedRecoverySuggestionErrorKey] = recovery;
    return [NSError errorWithDomain:MGDownloadErrorDomain code:code userInfo:info];
}

NSString *MGDownloadErrorDisplayDescription(NSError *error) {
    if (!error)
        return nil;

    NSString *liveDescription = error.userInfo[NSLocalizedDescriptionKey];
    if (liveDescription.length > 0)
        return liveDescription;

    if ([error.domain isEqualToString:MGDownloadErrorDomain]) {
        switch ((MGDownloadErrorCode)error.code) {
        case MGDownloadErrorInvalidURL:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_INVALID_DOWNLOAD_URL_TEXT");
        case MGDownloadErrorUnsupportedScheme:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_ONLY_HTTP_HTTPS_URLS_SUPPORTED_TEXT");
        case MGDownloadErrorExpiredURL:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_MEDIA_URL_EXPIRED_REFRESH_TRY_AGAIN_TEXT");
        case MGDownloadErrorHTTPFailure:
            return MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_DOWNLOAD_FAILED_TEXT");
        case MGDownloadErrorEmptyFile:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_DOWNLOADED_FILE_EMPTY_TEXT");
        case MGDownloadErrorInvalidContentType:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_INSTAGRAM_RETURNED_UNEXPECTED_RESPONSE_TEXT");
        case MGDownloadErrorFileMoveFailed:
        case MGDownloadErrorDiskFull:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_COULD_NOT_STORE_DOWNLOADED_FILE_TEXT");
        case MGDownloadErrorPhotosPermissionDenied:
        case MGDownloadErrorPhotosSaveFailed:
            return MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_SAVE_PHOTOS_CHECK_PHOTO_LIBRARY_PERMISSION_TEXT");
        case MGDownloadErrorGallerySaveFailed:
            return MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_SAVE_GALLERY_TEXT");
        case MGDownloadErrorSharePresentationFailed:
            return MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_PRESENT_SHARE_SHEET_TEXT");
        case MGDownloadErrorClipboardTooLarge:
            return MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_FILE_TOO_LARGE_COPY_CLIPBOARD_TEXT");
        case MGDownloadErrorDuplicateSkipped:
            return MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_SKIPPED_DUPLICATE_TEXT");
        case MGDownloadErrorCancelled:
            return MGL(@"DOWNLOADS_SCHEDULER_DOWNLOAD_CANCELLED_ERROR");
        case MGDownloadErrorInterrupted:
            return MGL(@"DOWNLOADS_DOWNLOAD_JOB_INTERRUPTED_INSTAGRAM_EXITED_TEXT");
        case MGDownloadErrorAudioPhotosUnsupported:
            return MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_AUDIO_CANNOT_SAVED_PHOTOS_TEXT");
        case MGDownloadErrorServerUnavailable:
            return MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_INSTAGRAM_THROTTLED_TEXT");
        }
    }

    return MGL(@"DOWNLOADS_DOWNLOADS_HISTORY_UNKNOWN_ERROR_OCCURRED_TEXT");
}

BOOL MGDownloadStateIsTerminal(MGDownloadState state) {
    switch (state) {
    case MGDownloadStateSucceeded:
    case MGDownloadStateFailed:
    case MGDownloadStateCancelled:
    case MGDownloadStateInterrupted:
        return YES;
    default:
        return NO;
    }
}

BOOL MGDownloadStateAllowsTransition(MGDownloadState from, MGDownloadState to) {
    if (from == to)
        return YES;
    if (MGDownloadStateIsTerminal(from))
        return NO;
    switch (from) {
    case MGDownloadStatePending:
        return to == MGDownloadStateWaitingForPreflight || to == MGDownloadStateQueued || to == MGDownloadStateCancelled;
    case MGDownloadStateWaitingForPreflight:
        return to == MGDownloadStateQueued || to == MGDownloadStateCancelled;
    case MGDownloadStateQueued:
        return to == MGDownloadStateRunning || to == MGDownloadStateCancelled;
    case MGDownloadStateRunning:
        return to == MGDownloadStateFinalizing || to == MGDownloadStateFailed || to == MGDownloadStateCancelled || to == MGDownloadStateInterrupted;
    case MGDownloadStateFinalizing:
        return to == MGDownloadStateSucceeded || to == MGDownloadStateFailed || to == MGDownloadStateCancelled;
    case MGDownloadStateFailed:
    case MGDownloadStateCancelled:
    case MGDownloadStateInterrupted:
        return to == MGDownloadStateQueued;
    default:
        return NO;
    }
}

MGDownloadState MGDownloadDerivedJobState(NSArray<NSNumber *> *itemStates) {
    if (itemStates.count == 0)
        return MGDownloadStatePending;
    BOOL anyRunning = NO;
    BOOL anyFinalizing = NO;
    BOOL anyQueuedLike = NO;
    NSUInteger succeeded = 0;
    NSUInteger failed = 0;
    NSUInteger cancelled = 0;
    NSUInteger interrupted = 0;
    for (NSNumber *n in itemStates) {
        MGDownloadState s = (MGDownloadState)n.integerValue;
        if (s == MGDownloadStateRunning)
            anyRunning = YES;
        if (s == MGDownloadStateFinalizing)
            anyFinalizing = YES;
        if (s == MGDownloadStatePending || s == MGDownloadStateWaitingForPreflight || s == MGDownloadStateQueued)
            anyQueuedLike = YES;
        if (s == MGDownloadStateSucceeded)
            succeeded++;
        else if (s == MGDownloadStateFailed)
            failed++;
        else if (s == MGDownloadStateCancelled)
            cancelled++;
        else if (s == MGDownloadStateInterrupted)
            interrupted++;
    }
    if (anyRunning || anyFinalizing)
        return MGDownloadStateRunning;
    if (anyQueuedLike)
        return MGDownloadStateQueued;
    NSUInteger total = itemStates.count;
    if (succeeded == total)
        return MGDownloadStateSucceeded;
    if (failed == total)
        return MGDownloadStateFailed;
    if (cancelled == total)
        return MGDownloadStateCancelled;
    if (interrupted == total)
        return MGDownloadStateInterrupted;
    if (succeeded > 0 && (failed + cancelled + interrupted) > 0)
        return MGDownloadStatePartial;
    if (failed > 0 && succeeded == 0 && cancelled == 0 && interrupted == 0)
        return MGDownloadStateFailed;
    if (cancelled > 0 && succeeded == 0)
        return MGDownloadStateCancelled;
    if (interrupted > 0 && succeeded == 0)
        return MGDownloadStateInterrupted;
    return MGDownloadStatePartial;
}

NSString *MGDownloadDestinationDisplayName(MGDownloadDestination destination) {
    switch (destination) {
    case MGDownloadDestinationPhotos:
        return MGL(@"DOWNLOADS_DOWNLOAD_DUPLICATE_POLICY_PHOTOS_TEXT");
    case MGDownloadDestinationGallery:
        return MGL(@"GALLERY_TITLE");
    case MGDownloadDestinationShare:
        return MGL(@"ALERT_ACTION_SHARE");
    case MGDownloadDestinationClipboard:
        return MGL(@"DOWNLOADS_DOWNLOAD_TYPES_CLIPBOARD_TEXT");
    case MGDownloadDestinationCacheOnly:
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT");
    }
    return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT");
}

NSString *MGDownloadSourceSurfaceDisplayName(MGDownloadSourceSurface surface) {
    switch (surface) {
    case MGDownloadSourceSurfaceFeed:
        return MGL(@"FEED_TITLE");
    case MGDownloadSourceSurfaceReels:
        return MGL(@"REELS_TITLE");
    case MGDownloadSourceSurfaceStories:
        return MGL(@"STORIES_OTHER_STORIES_TITLE");
    case MGDownloadSourceSurfaceDirect:
        return MGL(@"GALLERY_FILTER_MESSAGES_LABEL");
    case MGDownloadSourceSurfaceAudioPage:
        return MGL(@"GALLERY_GALLERY_FILE_AUDIO_PAGE_TEXT");
    case MGDownloadSourceSurfaceMediaPreview:
        return MGL(@"NOTIFICATION_PREVIEW_HEADER");
    case MGDownloadSourceSurfaceGallery:
        return MGL(@"GALLERY_TITLE");
    case MGDownloadSourceSurfaceProfile:
        return MGL(@"PROFILE_TITLE");
    case MGDownloadSourceSurfaceInstants:
        return MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE");
    case MGDownloadSourceSurfaceComments:
        return MGL(@"GENERAL_COMMENTS_HEADER");
    default:
        return MGL(@"STORIES_OTHER_HEADER");
    }
}
