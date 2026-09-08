#import <Foundation/Foundation.h>

@class MGDownloadJob;

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadPresenter : NSObject

@property (nonatomic, copy, nullable) void (^openHistoryForJobID)(NSString *_Nullable jobID);
@property (nonatomic, copy, nullable) void (^cancelAllActiveHandler)(void);
@property (nonatomic, copy, readonly, nullable) NSString *activeJobID;
@property (nonatomic, copy, nullable) void (^cancelHandlerForActiveJob)(NSString *jobID);

- (void)handleJobSnapshot:(MGDownloadJob *)job;
- (void)dismissProgress;
- (void)prepareForNewJobSubmission;

- (BOOL)jobIsActive:(MGDownloadJob *)job;
- (BOOL)hasActiveJobWithoutPillForJobID:(NSString *)jobID;
- (void)reshowPillForJob:(MGDownloadJob *)job;

@end

NS_ASSUME_NONNULL_END
