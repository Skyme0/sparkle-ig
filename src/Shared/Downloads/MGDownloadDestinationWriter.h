#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

@class MGGallerySaveMetadata;
@class MGGalleryFile;

NS_ASSUME_NONNULL_BEGIN

typedef void (^MGDownloadDestinationCompletion)(
    NSString *_Nullable finalPath, NSString *_Nullable photosAssetID,
    NSError *_Nullable error);

@interface MGDownloadDestinationWriter : NSObject

+ (BOOL)isVideoFileAtURL:(NSURL *)fileURL;
+ (BOOL)isAudioFileAtURL:(NSURL *)fileURL;
+ (void)saveFileURLToPhotos:(NSURL *)fileURL
                   metadata:(nullable MGGallerySaveMetadata *)metadata
                 completion:(void (^)(BOOL success,
                                      NSError *_Nullable error))completion;
+ (nullable MGGalleryFile *)
    saveFileURLToGallery:(NSURL *)fileURL
                metadata:(nullable MGGallerySaveMetadata *)metadata
                   error:(NSError **)error;

- (void)finalizeFileAtPath:(NSString *)stagedPath
                   request:(MGDownloadRequest *)request
               itemRequest:(MGDownloadItemRequest *)itemRequest
                 presenter:(nullable UIViewController *)presenter
                anchorView:(nullable UIView *)anchorView
                completion:(MGDownloadDestinationCompletion)completion;

@end

NS_ASSUME_NONNULL_END
