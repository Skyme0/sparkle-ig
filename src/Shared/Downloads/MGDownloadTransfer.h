#import <Foundation/Foundation.h>

#import "MGDownloadTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^MGDownloadTransferProgressBlock)(int64_t bytesWritten, int64_t totalBytesExpected, double progress);
typedef void (^MGDownloadTransferCompletionBlock)(NSString *_Nullable stagedPath, NSError *_Nullable error);

@interface MGDownloadTransfer : NSObject

- (void)downloadURL:(NSURL *)url
          mediaKind:(MGDownloadMediaKind)mediaKind
      fileExtension:(nullable NSString *)fileExtension
         stagingDir:(NSString *)stagingDir
             itemID:(NSString *)itemID
           progress:(nullable MGDownloadTransferProgressBlock)progress
         completion:(MGDownloadTransferCompletionBlock)completion;

- (void)cancel;

@end

NS_ASSUME_NONNULL_END
