#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const MGDownloadErrorDomain;

typedef NS_ERROR_ENUM(MGDownloadErrorDomain, MGDownloadErrorCode){
    MGDownloadErrorInvalidURL = 1,
    MGDownloadErrorUnsupportedScheme,
    MGDownloadErrorExpiredURL,
    MGDownloadErrorHTTPFailure,
    MGDownloadErrorEmptyFile,
    MGDownloadErrorInvalidContentType,
    MGDownloadErrorFileMoveFailed,
    MGDownloadErrorDiskFull,
    MGDownloadErrorPhotosPermissionDenied,
    MGDownloadErrorPhotosSaveFailed,
    MGDownloadErrorGallerySaveFailed,
    MGDownloadErrorSharePresentationFailed,
    MGDownloadErrorClipboardTooLarge,
    MGDownloadErrorDuplicateSkipped,
    MGDownloadErrorCancelled,
    MGDownloadErrorInterrupted,
    MGDownloadErrorAudioPhotosUnsupported,
    MGDownloadErrorServerUnavailable,
};

typedef NS_ENUM(NSInteger, MGDownloadState) {
    MGDownloadStatePending = 0,
    MGDownloadStateWaitingForPreflight,
    MGDownloadStateQueued,
    MGDownloadStateRunning,
    MGDownloadStateFinalizing,
    MGDownloadStateSucceeded,
    MGDownloadStatePartial,
    MGDownloadStateFailed,
    MGDownloadStateCancelled,
    MGDownloadStateInterrupted,
};

typedef NS_ENUM(NSInteger, MGDownloadSourceSurface) {
    MGDownloadSourceSurfaceOther = 0,
    MGDownloadSourceSurfaceFeed,
    MGDownloadSourceSurfaceReels,
    MGDownloadSourceSurfaceStories,
    MGDownloadSourceSurfaceDirect,
    MGDownloadSourceSurfaceAudioPage,
    MGDownloadSourceSurfaceMediaPreview,
    MGDownloadSourceSurfaceGallery,
    MGDownloadSourceSurfaceProfile,
    MGDownloadSourceSurfaceInstants,
    MGDownloadSourceSurfaceComments,
};

typedef NS_ENUM(NSInteger, MGDownloadDestination) {
    MGDownloadDestinationPhotos = 0,
    MGDownloadDestinationGallery,
    MGDownloadDestinationShare,
    MGDownloadDestinationClipboard,
    MGDownloadDestinationCacheOnly,
};

typedef NS_ENUM(NSInteger, MGDownloadPresentationMode) {
    MGDownloadPresentationModeQueuePill = 0,
    MGDownloadPresentationModeQuiet,
    MGDownloadPresentationModeImmediateShare,
    // No progress pill, but a failure still posts an error and a success plays the
    // group's haptic: the mode for a download whose group shows no banner.
    MGDownloadPresentationModeErrorsOnly,
};

typedef NS_ENUM(NSInteger, MGDownloadDuplicatePolicyMode) {
    MGDownloadDuplicatePolicyAsk = 0,
    MGDownloadDuplicatePolicyAlwaysDownload,
    MGDownloadDuplicatePolicyReplaceExisting,
    MGDownloadDuplicatePolicySkipExisting,
};

typedef NS_ENUM(NSInteger, MGDownloadQualityPolicy) {
    MGDownloadQualityPolicyDefault = 0,
    MGDownloadQualityPolicyBestAvailable,
    MGDownloadQualityPolicyUserSetting,
};

typedef NS_ENUM(NSInteger, MGDownloadMediaKind) {
    MGDownloadMediaKindUnknown = 0,
    MGDownloadMediaKindImage,
    MGDownloadMediaKindVideo,
    MGDownloadMediaKindAudio,
};

typedef NS_ENUM(NSInteger, MGDownloadHistoryFilter) {
    MGDownloadHistoryFilterAll = 0,
    MGDownloadHistoryFilterActive,
    MGDownloadHistoryFilterQueued,
    MGDownloadHistoryFilterFailed,
    MGDownloadHistoryFilterRecent,
};

FOUNDATION_EXPORT NSInteger const MGDownloadStoreSchemaVersion;

FOUNDATION_EXPORT NSString *const kMGDownloadMaxConcurrentKey;
FOUNDATION_EXPORT NSString *const kMGDownloadHistoryLimitKey;
FOUNDATION_EXPORT NSString *const kMGDownloadDetectDuplicatesKey;
FOUNDATION_EXPORT NSString *const kMGDownloadBackgroundKey;
FOUNDATION_EXPORT NSString *const kMGDownloadBackgroundNotificationKey;

FOUNDATION_EXPORT NSNotificationName const MGDownloadServiceDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const MGDownloadJobDidChangeNotification;

FOUNDATION_EXPORT NSString *const MGDownloadNotificationJobIDKey;
FOUNDATION_EXPORT NSString *const MGDownloadNotificationItemIDKey;
FOUNDATION_EXPORT NSString *const MGDownloadNotificationSnapshotKey;

FOUNDATION_EXPORT NSError *MGDownloadError(MGDownloadErrorCode code, NSString *description, NSString *_Nullable recovery);
/// Returns a current-locale description without relying on localized text stored in history.
FOUNDATION_EXPORT NSString *_Nullable MGDownloadErrorDisplayDescription(NSError *_Nullable error);
FOUNDATION_EXPORT BOOL MGDownloadStateIsTerminal(MGDownloadState state);
FOUNDATION_EXPORT BOOL MGDownloadStateAllowsTransition(MGDownloadState from, MGDownloadState to);
FOUNDATION_EXPORT MGDownloadState MGDownloadDerivedJobState(NSArray<NSNumber *> *itemStates);
FOUNDATION_EXPORT NSString *MGDownloadDestinationDisplayName(MGDownloadDestination destination);
FOUNDATION_EXPORT NSString *MGDownloadSourceSurfaceDisplayName(MGDownloadSourceSurface surface);

NS_ASSUME_NONNULL_END
