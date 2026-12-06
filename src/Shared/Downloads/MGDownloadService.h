#import <Foundation/Foundation.h>

#import "MGDownloadJob.h"
#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^MGDownloadSubmissionCompletion)(NSString *_Nullable jobID, NSError *_Nullable error);

@interface MGDownloadService : NSObject

+ (instancetype)shared;

/// Same sheet UI used by queue pill "Tap to open Downloads" and in-app entry points.
+ (void)presentDownloadsHistorySheet;
+ (void)confirmCancelAllActive;

- (void)submitRequest:(MGDownloadRequest *)request
           completion:(nullable MGDownloadSubmissionCompletion)completion;

/// Post-hoc history entry for an already-saved local file (trim / crop /
/// photo edit). Quiet: no pill, no transfer, no duplicate preflight.
/// See MGDownloadScheduler for semantics.
- (nullable NSString *)recordCompletedFileAtURL:(nullable NSURL *)fileURL
                                      mediaKind:(MGDownloadMediaKind)kind
                                    destination:(MGDownloadDestination)destination
                                       metadata:(nullable MGGallerySaveMetadata *)metadata
                                  sourceSurface:(MGDownloadSourceSurface)surface
                                      finalPath:(nullable NSString *)finalPath;

- (BOOL)hasActiveJobWithHiddenPill;
- (void)reshowProgressPill;
- (void)confirmCancelForJobID:(NSString *)jobID;

- (NSArray<MGDownloadJob *> *)jobsMatchingFilter:(MGDownloadHistoryFilter)filter;
- (nullable MGDownloadJob *)jobWithID:(NSString *)jobID;

- (void)cancelJobID:(NSString *)jobID;
- (void)cancelAllActive;
- (void)cancelItemID:(NSString *)itemID inJobID:(NSString *)jobID;
- (void)retryJobID:(NSString *)jobID;
- (void)retryItemID:(NSString *)itemID inJobID:(NSString *)jobID;
- (void)clearFinishedHistory;
- (void)removeJobID:(NSString *)jobID;

@end

NS_ASSUME_NONNULL_END
