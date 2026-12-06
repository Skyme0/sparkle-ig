#import <Foundation/Foundation.h>

@class MGDownloadJob;

NS_ASSUME_NONNULL_BEGIN

@interface MGDownloadStore : NSObject

+ (NSString *)v2RootDirectory;
+ (NSString *)historyFilePath;
+ (NSString *)stagingDirectoryForJobID:(NSString *)jobID;

/// Deletes the transient download cache — leftover staged media (full copies
/// each download leaves behind after being exported), staged source files, and
/// preview scratch. Staging directories keyed by `keepJobIDs` and source files
/// in `keepSourcePaths` are preserved (they still back a history entry or an
/// in-flight download). Returns bytes freed.
+ (unsigned long long)purgeTransientCacheKeepingJobIDs:(nullable NSSet<NSString *> *)keepJobIDs
                                           sourcePaths:(nullable NSSet<NSString *> *)keepSourcePaths;

- (NSArray<MGDownloadJob *> *)loadJobsMarkingInterrupted:(BOOL)markInterrupted;
- (void)replaceJobs:(NSArray<MGDownloadJob *> *)jobs;
- (void)persistJobs:(NSArray<MGDownloadJob *> *)jobs immediately:(BOOL)immediately;
- (void)debouncedPersistJobs:(NSArray<MGDownloadJob *> *)jobs;
- (void)ensureDirectories;

@end

NS_ASSUME_NONNULL_END
