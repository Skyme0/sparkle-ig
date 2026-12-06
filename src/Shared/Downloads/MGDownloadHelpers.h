/// Helpers for building download requests and mapping between legacy types.
/// Provides convenient wrappers around MGDownloadService for common submission patterns.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "../Gallery/MGGalleryFile.h"
#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

@class MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadHelpers : NSObject

+ (MGDownloadSourceSurface)sourceSurfaceForGallerySource:
    (MGGallerySource)source;
+ (MGDownloadSourceSurface)sourceSurfaceForActionButtonSource:
    (NSInteger)actionButtonSource;
+ (MGDownloadSourceSurface)
    resolvedSourceSurface:(MGDownloadSourceSurface)surface
                 metadata:(nullable MGGallerySaveMetadata *)metadata;

+ (nullable NSString *)historyTitleForRequest:(MGDownloadRequest *)request;

+ (MGDownloadMediaKind)mediaKindForExtension:(NSString *)ext;
+ (nullable NSString *)
    preferredFilenameForURL:(NSURL *)url
                  mediaKind:(MGDownloadMediaKind)kind
                   metadata:(nullable MGGallerySaveMetadata *)metadata;
+ (nullable NSString *)stageImageForDownload:(UIImage *)image;

+ (void)downloadURL:(NSURL *)url
          extension:(NSString *)extension
        destination:(MGDownloadDestination)destination
           metadata:(nullable MGGallerySaveMetadata *)metadata
     notificationID:(NSString *)notificationID
          presenter:(nullable UIViewController *)presenter
      sourceSurface:(MGDownloadSourceSurface)sourceSurface;

+ (void)submitRemoteURL:(NSURL *)url
              extension:(NSString *)extension
            destination:(MGDownloadDestination)destination
               metadata:(nullable MGGallerySaveMetadata *)metadata
         notificationID:(NSString *)notificationID
              presenter:(nullable UIViewController *)presenter
             anchorView:(nullable UIView *)anchorView
          sourceSurface:(MGDownloadSourceSurface)sourceSurface
           showProgress:(BOOL)showProgress;

/// Same as above; `configureItem` can adjust the item request before submission.
+ (void)submitRemoteURL:(NSURL *)url
              extension:(NSString *)extension
            destination:(MGDownloadDestination)destination
               metadata:(nullable MGGallerySaveMetadata *)metadata
         notificationID:(NSString *)notificationID
              presenter:(nullable UIViewController *)presenter
             anchorView:(nullable UIView *)anchorView
          sourceSurface:(MGDownloadSourceSurface)sourceSurface
           showProgress:(BOOL)showProgress
          configureItem:(nullable void (^)(MGDownloadItemRequest *item))configureItem;

+ (void)performBulkItems:(NSArray<MGDownloadItemRequest *> *)items
               destination:(MGDownloadDestination)destination
          actionIdentifier:(NSString *)identifier
                 presenter:(nullable UIViewController *)presenter
                anchorView:(nullable UIView *)anchorView
             sourceSurface:(MGDownloadSourceSurface)sourceSurface
        finalizeBatchShare:(BOOL)batchShare
    finalizeBatchClipboard:(BOOL)batchClipboard;

/// Routes a bulk-download action identifier (Library / Share / Gallery /
/// Clipboard) to `performBulkItems:` with the correct destination and finalize
/// flags. Shared by the action-button menu and the media-preview toolbar so the
/// destination mapping lives in one place. Returns NO when `identifier` is not a
/// recognized bulk download/clipboard action (e.g. Copy Links), letting the
/// caller handle that case itself.
+ (BOOL)performBulkDownloadIdentifier:(NSString *)identifier
                                items:(NSArray<MGDownloadItemRequest *> *)items
                            presenter:(nullable UIViewController *)presenter
                           anchorView:(nullable UIView *)anchorView
                        sourceSurface:(MGDownloadSourceSurface)sourceSurface;

+ (void)
    submitDashDownloadWithPrimaryURL:(NSURL *)primaryURL
                        secondaryURL:(nullable NSURL *)secondaryURL
                          optionKind:(NSInteger)optionKind
                            basename:(NSString *)basename
                            duration:(double)duration
                               width:(NSInteger)width
                              height:(NSInteger)height
                       sourceBitrate:(NSInteger)bandwidth
                           extension:(NSString *)extension
                            metadata:(nullable MGGallerySaveMetadata *)metadata
                         destination:(MGDownloadDestination)destination
                      notificationID:(NSString *)notificationID
                           presenter:(nullable UIViewController *)presenter
                       sourceSurface:(MGDownloadSourceSurface)sourceSurface
                        showProgress:(BOOL)showProgress;

+ (void)submitLocalFileURL:(NSURL *)fileURL
                 extension:(NSString *)extension
               destination:(MGDownloadDestination)destination
                  metadata:(nullable MGGallerySaveMetadata *)metadata
            notificationID:(NSString *)notificationID
                 presenter:(nullable UIViewController *)presenter
                anchorView:(nullable UIView *)anchorView
             sourceSurface:(MGDownloadSourceSurface)sourceSurface;

@end

NS_ASSUME_NONNULL_END
