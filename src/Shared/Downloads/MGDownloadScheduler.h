#import <Foundation/Foundation.h>

#import "MGDownloadJob.h"
#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

@class MGDownloadPresenter;
@class MGDownloadStore;

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadScheduler : NSObject

@property (nonatomic, weak, nullable) MGDownloadPresenter *presenter;
@property (nonatomic, strong) MGDownloadStore *store;

- (NSArray<MGDownloadJob *> *)allJobs;
- (nullable MGDownloadJob *)jobWithID:(NSString *)jobID;

- (void)submitRequest:(MGDownloadRequest *)request completion:(void (^_Nullable)(NSString *_Nullable jobID, NSError *_Nullable error))completion;
- (void)cancelJobID:(NSString *)jobID;
- (void)cancelItemID:(NSString *)itemID inJobID:(NSString *)jobID;
- (void)retryJobID:(NSString *)jobID;
- (void)retryItemID:(NSString *)itemID inJobID:(NSString *)jobID;
- (void)clearFinishedHistory;
- (void)clearFinishedHistoryForAccountPK:(nullable NSString *)accountPK;
- (void)refreshConcurrencyLimit;
- (void)removeJobID:(NSString *)jobID;

- (void)reportItemProgressForJobID:(NSString *)jobID
                            itemID:(NSString *)itemID
                             block:(void (^)(MGDownloadItem *item))block;

@end

NS_ASSUME_NONNULL_END
