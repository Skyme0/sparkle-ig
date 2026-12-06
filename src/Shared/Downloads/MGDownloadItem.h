#import <Foundation/Foundation.h>

#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadItem : NSObject <NSCopying>
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, assign) NSInteger index;
@property (nonatomic, assign) MGDownloadState state;
@property (nonatomic, assign) double progress;
@property (nonatomic, assign) int64_t bytesWritten;
@property (nonatomic, assign) int64_t totalBytesExpected;
@property (nonatomic, copy, nullable) NSString *stagedPath;
@property (nonatomic, copy, nullable) NSString *finalPath;
@property (nonatomic, copy, nullable) NSString *photosAssetIdentifier;
@property (nonatomic, strong, nullable) NSError *error;
@property (nonatomic, assign) MGDownloadMediaKind mediaKind;
@property (nonatomic, copy, nullable) NSString *linkString;
@property (nonatomic, strong, nullable) MGGallerySaveMetadata *metadata;
@property (nonatomic, assign) BOOL retryable;
@property (nonatomic, copy, nullable) NSString *detail;

@property (nonatomic, strong, readonly) MGDownloadItemRequest *request;

- (instancetype)initWithRequest:(MGDownloadItemRequest *)request;
- (NSDictionary *)dictionaryRepresentation;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict request:(MGDownloadItemRequest *)request;
@end

@interface MGDownloadMutableItemSnapshot : MGDownloadItem
@end

NS_ASSUME_NONNULL_END
