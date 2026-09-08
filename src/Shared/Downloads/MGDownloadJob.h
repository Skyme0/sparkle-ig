#import <Foundation/Foundation.h>

#import "MGDownloadItem.h"
#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadJob : NSObject <NSCopying>
@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, assign) NSTimeInterval createdAt;
@property (nonatomic, assign) NSTimeInterval updatedAt;
@property (nonatomic, assign) MGDownloadState state;
@property (nonatomic, assign) double aggregateProgress;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *detail;
@property (nonatomic, strong, readonly) MGDownloadRequest *request;
@property (nonatomic, copy, readonly) NSArray<MGDownloadItem *> *items;
/// Mutable backing store; scheduler/store use this for in-place updates.
@property (nonatomic, strong, readonly) NSMutableArray<MGDownloadItem *> *mutableItems;
@property (nonatomic, copy, nullable) NSString *completionAction;
/// Account that initiated the download (stamped at creation). nil = legacy /
/// pre-feature. Drives the per-account Download History filter.
@property (nonatomic, copy, nullable) NSString *ownerAccountPK;

- (instancetype)initWithRequest:(MGDownloadRequest *)request jobID:(NSString *)jobID;
- (void)recomputeDerivedState;
- (void)markActiveItemsInterrupted;
- (void)replaceItems:(NSArray<MGDownloadItem *> *)items;
- (nullable MGDownloadItem *)itemWithIdentifier:(NSString *)itemID;
- (NSDictionary *)dictionaryRepresentation;
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

NS_ASSUME_NONNULL_END
