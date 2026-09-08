#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGMediaItem;

NS_ASSUME_NONNULL_BEGIN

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
