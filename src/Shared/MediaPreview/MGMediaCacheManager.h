#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGMediaItem;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const MGMediaCacheErrorDomain;

/// The item points at a local file that is no longer on disk (for a Gallery item:
/// its row survived, its media file did not). Retrying cannot help.
static const NSInteger MGMediaCacheErrorLocalFileMissing = -6;

/// YES for MGMediaCacheErrorLocalFileMissing.
FOUNDATION_EXPORT BOOL MGMediaCacheErrorIsLocalFileMissing(NSError *_Nullable error);

@interface MGMediaCacheManager : NSObject

+ (instancetype)sharedManager;

- (nullable NSURL *)bestAvailableFileURLForItem:(MGMediaItem *)item;
- (nullable NSURL *)cachedFileURLForRemoteURL:(NSURL *)url;

- (void)fetchLocalFileURLForItem:(MGMediaItem *)item
                      completion:(void (^)(NSURL *_Nullable localURL, NSError *_Nullable error))completion;

- (void)loadImageForItem:(MGMediaItem *)item
              completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

- (void)loadThumbnailForVideoItem:(MGMediaItem *)item
                       completion:(void (^)(UIImage *_Nullable image))completion;

- (void)prefetchItem:(MGMediaItem *)item;

@end

NS_ASSUME_NONNULL_END
