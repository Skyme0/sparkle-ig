#import "MGStrings.h"
#import "MGDownloadScheduler.h"

#import "../../Utils.h"
#import "../Audio/MGAudioDownloadCoordinator.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "MGDownloadDestinationWriter.h"
#import "MGDownloadDuplicatePolicy.h"
#import "MGDownloadHelpers.h"
#import "MGDownloadPresenter.h"
#import "MGDownloadStore.h"
#import "MGDownloadTransfer.h"

@interface MGDownloadActiveTransfer : NSObject
@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, strong, nullable) MGDownloadTransfer *transfer;
@property (nonatomic, copy, nullable) dispatch_block_t cancelHandler;
@end
@implementation MGDownloadActiveTransfer
@end

@interface MGDownloadScheduler ()
@property (nonatomic, strong) NSMutableArray<MGDownloadJob *> *jobs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, MGDownloadActiveTransfer *> *activeTransfers;
@property (nonatomic, strong) MGDownloadDuplicatePolicy *duplicatePolicy;
@property (nonatomic, strong) MGDownloadDestinationWriter *destinationWriter;
@property (nonatomic, assign) NSInteger concurrencyLimit;
@end

static MGGalleryMediaType MGGalleryMediaTypeForDownloadKind(MGDownloadMediaKind kind) {
    switch (kind) {
    case MGDownloadMediaKindVideo:
        return MGGalleryMediaTypeVideo;
    case MGDownloadMediaKindAudio:
        return MGGalleryMediaTypeAudio;
    default:
        return MGGalleryMediaTypeImage;
    }
}

static BOOL MGDownloadJobHasInFlightItems(MGDownloadJob *job) {
    for (MGDownloadItem *item in job.mutableItems) {
        switch (item.state) {
        case MGDownloadStatePending:
        case MGDownloadStateWaitingForPreflight:
        case MGDownloadStateQueued:
        case MGDownloadStateRunning:
        case MGDownloadStateFinalizing:
            return YES;
        default:
            break;
        }
    }
    return NO;
}

// Delete a job's on-disk scratch (its staging directory + any staged source
// input files). Called when a job leaves history: the staged file backs the
// history entry's tap-to-preview, so it must live exactly as long as the entry.
static void MGDeleteJobScratch(MGDownloadJob *job) {
    if (!job)
        return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *staging = [MGDownloadStore stagingDirectoryForJobID:job.jobID];
    if (staging.length)
        [fm removeItemAtPath:staging error:nil];
    for (MGDownloadItem *item in job.mutableItems) {
        NSString *source = item.request.localSourcePath;
        if (source.length)
            [fm removeItemAtPath:source error:nil];
    }
}

static NSString *MGPreferredExtensionForDownloadItem(NSString *stagedPath, NSURL *sourceURL, MGDownloadItem *item) {
    NSString *extension = item.request.preferredFileExtension;
    if (extension.length == 0)
        extension = stagedPath.pathExtension;
    if (extension.length == 0)
        extension = sourceURL.pathExtension;
    if ([extension hasPrefix:@"."])
        extension = [extension substringFromIndex:1];
    extension = extension.lowercaseString;

    // Guard against an audio item inheriting a video/container extension (e.g. an
    // audio track extracted from an .mp4). The on-disk file is audio, so its name
    // must reflect that — otherwise it gets misclassified as video everywhere.
    if (item.mediaKind == MGDownloadMediaKindAudio) {
        static NSSet<NSString *> *audioExts;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            audioExts = [NSSet setWithArray:@[ @"m4a", @"aac", @"mp3", @"wav", @"caf", @"aiff", @"flac", @"opus", @"ogg" ]];
        });
        if (![audioExts containsObject:extension])
            extension = @"m4a";
    }

    if (extension.length == 0) {
        switch (item.mediaKind) {
        case MGDownloadMediaKindVideo:
            extension = @"mp4";
            break;
        case MGDownloadMediaKindAudio:
            extension = @"m4a";
            break;
        default:
            extension = @"jpg";
            break;
        }
    }
    return extension.length > 0 ? extension : nil;
}

static NSString *MGRenameStagedPath(NSString *stagedPath, MGDownloadItem *item, MGDownloadJob *job) {
    if (!stagedPath.length)
        return stagedPath;
    MGGallerySaveMetadata *metadata = item.request.metadata ?: job.request.metadata;
    NSURL *sourceURL = item.request.remoteURLString.length ? [NSURL URLWithString:item.request.remoteURLString] : [NSURL fileURLWithPath:stagedPath];
    NSString *preferred = nil;
    NSString *expectedStem = item.request.expectedFilenameStem;
    if (expectedStem.length > 0) {
        NSString *extension = MGPreferredExtensionForDownloadItem(stagedPath, sourceURL, item);
        preferred = extension.length > 0 ? [expectedStem stringByAppendingPathExtension:extension] : expectedStem;
    }
    if (preferred.length == 0) {
        preferred = MGFileNameForMedia(sourceURL, MGGalleryMediaTypeForDownloadKind(item.mediaKind), metadata);
    }
    if (!preferred.length)
        return stagedPath;
    NSString *directory = stagedPath.stringByDeletingLastPathComponent;
    NSString *destination = [directory stringByAppendingPathComponent:preferred];
    if ([destination isEqualToString:stagedPath])
        return stagedPath;
    [[NSFileManager defaultManager] removeItemAtPath:destination error:nil];
    NSError *moveError = nil;
    if ([[NSFileManager defaultManager] moveItemAtPath:stagedPath toPath:destination error:&moveError]) {
        return destination;
    }
    return stagedPath;
}

@implementation MGDownloadScheduler

- (instancetype)init {
    if (!(self = [super init]))
        return nil;
    _store = [MGDownloadStore new];
    _jobs = [[self.store loadJobsMarkingInterrupted:YES] mutableCopy];
    _activeTransfers = [NSMutableDictionary dictionary];
    _duplicatePolicy = [MGDownloadDuplicatePolicy new];
    _destinationWriter = [MGDownloadDestinationWriter new];
    [self refreshConcurrencyLimit];
    [self sweepOrphanedScratch];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(defaultsChanged) name:NSUserDefaultsDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Reclaim staged scratch that no longer belongs to a history entry — interrupted
// downloads, crash leftovers, or backlog from builds that didn't clean up on
// history removal. Loaded jobs are all in history (active items were marked
// interrupted on load), so anything on disk without a matching job is an orphan.
- (void)sweepOrphanedScratch {
    NSMutableSet<NSString *> *jobIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *sourcePaths = [NSMutableSet set];
    for (MGDownloadJob *job in self.jobs) {
        if (job.jobID)
            [jobIDs addObject:job.jobID];
        for (MGDownloadItem *item in job.mutableItems) {
            NSString *source = item.request.localSourcePath;
            if (source.length)
                [sourcePaths addObject:source];
        }
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [MGDownloadStore purgeTransientCacheKeepingJobIDs:jobIDs sourcePaths:sourcePaths];
    });
}

- (void)defaultsChanged {
    [self refreshConcurrencyLimit];
    [self trimHistory];
}

- (NSArray<MGDownloadJob *> *)allJobs {
    @synchronized(self) {
        return [[NSArray alloc] initWithArray:self.jobs copyItems:YES];
    }
}

- (MGDownloadJob *)jobWithID:(NSString *)jobID {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if ([job.jobID isEqualToString:jobID])
                return [job copy];
        }
    }
    return nil;
}

- (NSInteger)historyLimit {
    NSInteger value = [[NSUserDefaults standardUserDefaults] integerForKey:kMGDownloadHistoryLimitKey];
    if (value <= 0)
        value = 300;
    return MAX(50, MIN(1000, value));
}

- (void)refreshConcurrencyLimit {
    NSInteger value = [[NSUserDefaults standardUserDefaults] integerForKey:kMGDownloadMaxConcurrentKey];
    self.concurrencyLimit = MAX(1, MIN(4, value > 0 ? value : 2));
}

- (void)notifyJob:(MGDownloadJob *)job itemID:(NSString *)itemID {
    MGDownloadJob *snapshot = [job copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGDownloadJobDidChangeNotification
                                                            object:self
                                                          userInfo:@{
                                                              MGDownloadNotificationJobIDKey : job.jobID ?: @"",
                                                              MGDownloadNotificationItemIDKey : itemID ?: @"",
                                                              MGDownloadNotificationSnapshotKey : snapshot,
                                                          }];
        [[NSNotificationCenter defaultCenter] postNotificationName:MGDownloadServiceDidChangeNotification object:self];
        [self.presenter handleJobSnapshot:snapshot];
    });
}

- (void)reportItemProgressForJobID:(NSString *)jobID
                            itemID:(NSString *)itemID
                             block:(void (^)(MGDownloadItem *))block {
    if (!block)
        return;
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (![job.jobID isEqualToString:jobID])
                continue;
            MGDownloadItem *item = [job itemWithIdentifier:itemID];
            if (!item || MGDownloadStateIsTerminal(item.state))
                return;
            block(item);
            job.updatedAt = NSDate.date.timeIntervalSince1970;
            [job recomputeDerivedState];
            [self notifyJob:job itemID:itemID];
            return;
        }
    }
}

- (void)persist {
    @synchronized(self) {
        BOOL hasActive = NO;
        for (MGDownloadJob *job in self.jobs) {
            for (MGDownloadItem *item in job.items) {
                if (!MGDownloadStateIsTerminal(item.state)) {
                    hasActive = YES;
                    break;
                }
            }
        }
        if (hasActive) {
            [self.store debouncedPersistJobs:[self allJobs]];
        } else {
            [self.store persistJobs:[self allJobs] immediately:YES];
        }
    }
}

- (void)trimHistory {
    @synchronized(self) {
        NSInteger limit = [self historyLimit];
        NSMutableArray *finished = [NSMutableArray array];
        NSMutableArray *active = [NSMutableArray array];
        for (MGDownloadJob *job in self.jobs) {
            if (MGDownloadStateIsTerminal(job.state))
                [finished addObject:job];
            else
                [active addObject:job];
        }
        [finished sortUsingComparator:^NSComparisonResult(MGDownloadJob *a, MGDownloadJob *b) {
            return a.updatedAt < b.updatedAt ? NSOrderedDescending : NSOrderedAscending;
        }];
        if (finished.count > limit) {
            NSRange trim = NSMakeRange(limit, finished.count - limit);
            for (MGDownloadJob *job in [finished subarrayWithRange:trim])
                MGDeleteJobScratch(job);
            [finished removeObjectsInRange:trim];
        }
        self.jobs = [[active arrayByAddingObjectsFromArray:finished] mutableCopy];
        [self.store persistJobs:[self allJobs] immediately:YES];
    }
}

- (void)submitRequest:(MGDownloadRequest *)request completion:(void (^)(NSString *, NSError *))completion {
    NSString *jobID = NSUUID.UUID.UUIDString;
    MGDownloadJob *job = [[MGDownloadJob alloc] initWithRequest:request jobID:jobID];
    @synchronized(self) {
        [self.jobs insertObject:job atIndex:0];
    }
    [self.store persistJobs:[self allJobs] immediately:YES];
    __weak typeof(self) weakSelf = self;
    [self.duplicatePolicy runPreflightForRequest:request
                                       presenter:request.presenter
                                      completion:^(MGDownloadPreflightResult result) {
                                          __strong typeof(weakSelf) strongSelf = weakSelf;
                                          if (!strongSelf)
                                              return;
                                          if (result == MGDownloadPreflightCancelled) {
                                              [strongSelf cancelJobID:jobID];
                                              MGDownloadJob *cancelled = [strongSelf jobWithID:jobID];
                                              if (cancelled)
                                                  [strongSelf notifyJob:cancelled itemID:nil];
                                              if (completion)
                                                  completion(nil, MGDownloadError(MGDownloadErrorCancelled, MGL(@"DOWNLOADS_SCHEDULER_DOWNLOAD_CANCELLED_ERROR"), nil));
                                              return;
                                          }
                                          if (result == MGDownloadPreflightSkipSucceeded) {
                                              MGDownloadDuplicateDestination duplicateDest = MGDownloadDuplicateDestinationGallery;
                                              BOOL checksDuplicates = [strongSelf.duplicatePolicy duplicateDestinationFor:request.destination outValue:&duplicateDest];
                                              NSUInteger queuedCount = 0;
                                              for (NSUInteger index = 0; index < job.mutableItems.count; index++) {
                                                  MGDownloadItem *item = job.mutableItems[index];
                                                  MGDownloadItemRequest *itemRequest = request.items[index];
                                                  BOOL isDuplicate = checksDuplicates && [MGDownloadDuplicatePolicy hasDuplicateForDestination:duplicateDest
                                                                                                                                       metadata:itemRequest.metadata ?: request.metadata
                                                                                                                                      mediaType:[strongSelf.duplicatePolicy mediaTypeForKind:item.mediaKind]];
                                                  if (isDuplicate) {
                                                      item.state = MGDownloadStateSucceeded;
                                                      item.progress = 1.0;
                                                      item.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_SKIPPED_DUPLICATE_TEXT");
                                                  } else {
                                                      [strongSelf transitionItemID:item.itemID jobID:jobID from:MGDownloadStatePending to:MGDownloadStateQueued update:nil];
                                                      queuedCount++;
                                                  }
                                              }
                                              [job recomputeDerivedState];
                                              [strongSelf notifyJob:job itemID:nil];
                                              [strongSelf persist];
                                              if (queuedCount > 0) {
                                                  [strongSelf pumpQueue];
                                              }
                                              if (completion)
                                                  completion(jobID, nil);
                                              return;
                                          }
                                          for (MGDownloadItem *item in job.mutableItems) {
                                              [strongSelf transitionItemID:item.itemID jobID:jobID from:MGDownloadStatePending to:MGDownloadStateQueued update:nil];
                                          }
                                          [strongSelf notifyJob:job itemID:nil];
                                          [strongSelf pumpQueue];
                                          if (completion)
                                              completion(jobID, nil);
                                      }];
}

- (BOOL)transitionItemID:(NSString *)itemID
                   jobID:(NSString *)jobID
                    from:(MGDownloadState)expectedState
                      to:(MGDownloadState)newState
                  update:(void (^)(MGDownloadMutableItemSnapshot *))update {
    @synchronized(self) {
        MGDownloadJob *job = nil;
        for (MGDownloadJob *candidate in self.jobs) {
            if ([candidate.jobID isEqualToString:jobID]) {
                job = candidate;
                break;
            }
        }
        if (!job)
            return NO;
        MGDownloadItem *item = [job itemWithIdentifier:itemID];
        if (!item)
            return NO;
        if (MGDownloadStateIsTerminal(item.state))
            return NO;
        if (item.state != expectedState)
            return NO;
        if (!MGDownloadStateAllowsTransition(item.state, newState))
            return NO;
        item.state = newState;
        if (update)
            update((MGDownloadMutableItemSnapshot *)item);
        job.updatedAt = NSDate.date.timeIntervalSince1970;
        [job recomputeDerivedState];
        [self notifyJob:job itemID:itemID];
        if (MGDownloadStateIsTerminal(newState)) {
            [self.store persistJobs:[self allJobs] immediately:YES];
        } else {
            [self persist];
        }
        return YES;
    }
}

- (NSUInteger)runningTransferCount {
    return self.activeTransfers.count;
}

- (void)pumpQueue {
    @synchronized(self) {
        if ([self runningTransferCount] >= self.concurrencyLimit)
            return;
        NSArray *sortedJobs = [self.jobs sortedArrayUsingComparator:^NSComparisonResult(MGDownloadJob *a, MGDownloadJob *b) {
            return a.createdAt < b.createdAt ? NSOrderedAscending : NSOrderedDescending;
        }];
        for (MGDownloadJob *job in sortedJobs) {
            NSArray *sortedItems = [job.mutableItems sortedArrayUsingComparator:^NSComparisonResult(MGDownloadItem *a, MGDownloadItem *b) {
                return a.index > b.index ? NSOrderedDescending : NSOrderedAscending;
            }];
            for (MGDownloadItem *item in sortedItems) {
                if (item.state != MGDownloadStateQueued)
                    continue;
                if ([self runningTransferCount] >= self.concurrencyLimit)
                    return;
                [self startItem:item job:job];
                if ([self runningTransferCount] >= self.concurrencyLimit)
                    return;
            }
        }
    }
}

- (void)startItem:(MGDownloadItem *)item job:(MGDownloadJob *)job {
    MGDownloadItemRequest *req = item.request;
    if (req.requiresDashMerge && req.remoteURLString.length > 0) {
        [self startDashMergeItem:item job:job];
        return;
    }
    if (req.requiresAudioConversion && req.remoteURLString.length > 0) {
        [self startAudioConversionItem:item job:job];
        return;
    }
    if (req.localSourcePath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:req.localSourcePath]) {
        [self transitionItemID:item.itemID
                         jobID:job.jobID
                          from:MGDownloadStateQueued
                            to:MGDownloadStateRunning
                        update:^(MGDownloadMutableItemSnapshot *snap) {
                            snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_PREPARING_LOCAL_FILE_TEXT");
                            snap.progress = 0.5;
                        }];
        NSString *renamed = MGRenameStagedPath(req.localSourcePath, item, job);
        [self finalizeItem:item job:job stagedPath:renamed];
        return;
    }
    NSURL *url = req.remoteURLString.length ? [NSURL URLWithString:req.remoteURLString] : nil;
    [self transitionItemID:item.itemID
                     jobID:job.jobID
                      from:MGDownloadStateQueued
                        to:MGDownloadStateRunning
                    update:^(MGDownloadMutableItemSnapshot *snap) {
                        snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADING_TEXT");
                        snap.progress = 0.05;
                    }];
    NSString *staging = [MGDownloadStore stagingDirectoryForJobID:job.jobID];
    MGDownloadTransfer *transfer = [MGDownloadTransfer new];
    MGDownloadActiveTransfer *active = [MGDownloadActiveTransfer new];
    active.jobID = job.jobID;
    active.itemID = item.itemID;
    active.transfer = transfer;
    self.activeTransfers[item.itemID] = active;
    __weak typeof(self) weakSelf = self;
    [transfer downloadURL:url
        mediaKind:item.mediaKind
        fileExtension:req.preferredFileExtension
        stagingDir:staging
        itemID:item.itemID
        progress:^(int64_t written, int64_t expected, double progress) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf)
                return;
            [strongSelf reportItemProgressForJobID:job.jobID
                                            itemID:item.itemID
                                             block:^(MGDownloadItem *snap) {
                                                 snap.bytesWritten = written;
                                                 snap.totalBytesExpected = expected;
                                                 snap.progress = progress;
                                                 snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADING_TEXT");
                                             }];
        }
        completion:^(NSString *stagedPath, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf)
                return;
            [strongSelf.activeTransfers removeObjectForKey:item.itemID];
            if (!stagedPath || error) {
                [strongSelf transitionItemID:item.itemID
                                       jobID:job.jobID
                                        from:MGDownloadStateRunning
                                          to:MGDownloadStateFailed
                                      update:^(MGDownloadMutableItemSnapshot *snap) {
                                          snap.error = error ?: MGDownloadError(MGDownloadErrorHTTPFailure, MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_DOWNLOAD_FAILED_TEXT"), nil);
                                          snap.progress = 1.0;
                                      }];
                [strongSelf pumpQueue];
                return;
            }
            NSString *renamed = MGRenameStagedPath(stagedPath, item, job);
            [strongSelf finalizeItem:item job:job stagedPath:renamed];
        }];
}

- (void)startDashMergeItem:(MGDownloadItem *)item job:(MGDownloadJob *)job {
    MGDownloadItemRequest *req = item.request;
    NSURL *primary = [NSURL URLWithString:req.remoteURLString];
    NSURL *secondary = req.dashSecondaryURLString.length ? [NSURL URLWithString:req.dashSecondaryURLString] : nil;
    if (!primary) {
        [self transitionItemID:item.itemID
                         jobID:job.jobID
                          from:MGDownloadStateQueued
                            to:MGDownloadStateFailed
                        update:^(MGDownloadMutableItemSnapshot *snap) {
                            snap.error = MGDownloadError(MGDownloadErrorInvalidURL, MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_INVALID_MEDIA_URL_TEXT"), nil);
                            snap.progress = 1.0;
                        }];
        [self pumpQueue];
        return;
    }
    [self transitionItemID:item.itemID
                     jobID:job.jobID
                      from:MGDownloadStateQueued
                        to:MGDownloadStateRunning
                    update:^(MGDownloadMutableItemSnapshot *snap) {
                        snap.progress = 0.05;
                        snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_PREPARING_MEDIA_TEXT");
                        snap.bytesWritten = 0;
                        snap.totalBytesExpected = 0;
                    }];
    NSString *basename = req.expectedFilenameStem.length > 0 ? req.expectedFilenameStem : NSUUID.UUID.UUIDString;
    MGDownloadActiveTransfer *active = [MGDownloadActiveTransfer new];
    active.jobID = job.jobID;
    active.itemID = item.itemID;
    self.activeTransfers[item.itemID] = active;

    __weak typeof(self) weakSelf = self;
    NSString *jobID = job.jobID;
    NSString *itemID = item.itemID;
    [MGMediaQualityManager runDashDownloadWithPrimaryURL:primary
        secondaryURL:secondary
        optionKind:req.dashOptionKind
        basename:basename
        duration:req.dashDuration
        width:req.dashWidth
        height:req.dashHeight
        sourceBitrate:req.dashBandwidth
        extension:req.preferredFileExtension ?: @"mp4"
        progress:^(float progress, NSString *stageTitle, int64_t bytesWritten, int64_t totalBytesExpected) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf reportItemProgressForJobID:jobID
                                              itemID:itemID
                                               block:^(MGDownloadItem *snap) {
                                                   snap.progress = progress;
                                                   snap.detail = stageTitle;
                                                   snap.bytesWritten = bytesWritten;
                                                   snap.totalBytesExpected = totalBytesExpected;
                                               }];
            });
        }
        failure:^(NSString *title, NSString *message) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.activeTransfers removeObjectForKey:itemID];
                [weakSelf transitionItemID:itemID
                                     jobID:jobID
                                      from:MGDownloadStateRunning
                                        to:MGDownloadStateFailed
                                    update:^(MGDownloadMutableItemSnapshot *snap) {
                                        snap.error = MGDownloadError(MGDownloadErrorHTTPFailure, message ?: title, nil);
                                        snap.progress = 1.0;
                                        snap.detail = title;
                                    }];
                [weakSelf pumpQueue];
            });
        }
        success:^(NSURL *outputURL) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.activeTransfers removeObjectForKey:itemID];
                MGDownloadJob *liveJob = nil;
                MGDownloadItem *liveItem = nil;
                @synchronized(weakSelf) {
                    for (MGDownloadJob *j in weakSelf.jobs) {
                        if ([j.jobID isEqualToString:jobID]) {
                            liveJob = j;
                            liveItem = [j itemWithIdentifier:itemID];
                            break;
                        }
                    }
                }
                if (liveJob && liveItem) {
                    if (MGDownloadStateIsTerminal(liveItem.state)) {
                        [[NSFileManager defaultManager] removeItemAtURL:outputURL error:nil];
                        [weakSelf pumpQueue];
                        return;
                    }
                    NSString *renamed = MGRenameStagedPath(outputURL.path, liveItem, liveJob);
                    [weakSelf finalizeItem:liveItem job:liveJob stagedPath:renamed];
                } else
                    [weakSelf pumpQueue];
            });
        }
        cancelOut:^(dispatch_block_t cancelBlock) {
            active.cancelHandler = cancelBlock;
        }];
}

- (void)startAudioConversionItem:(MGDownloadItem *)item job:(MGDownloadJob *)job {
    MGDownloadItemRequest *req = item.request;
    NSURL *url = [NSURL URLWithString:req.remoteURLString];
    if (!url) {
        [self transitionItemID:item.itemID
                         jobID:job.jobID
                          from:MGDownloadStateQueued
                            to:MGDownloadStateFailed
                        update:^(MGDownloadMutableItemSnapshot *snap) {
                            snap.error = MGDownloadError(MGDownloadErrorInvalidURL, MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_INVALID_AUDIO_URL_TEXT"), nil);
                            snap.progress = 1.0;
                        }];
        [self pumpQueue];
        return;
    }
    [self transitionItemID:item.itemID
                     jobID:job.jobID
                      from:MGDownloadStateQueued
                        to:MGDownloadStateRunning
                    update:^(MGDownloadMutableItemSnapshot *snap) {
                        snap.progress = 0.05;
                        snap.detail = MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_DOWNLOADING_AUDIO_TEXT");
                    }];
    NSString *basename = req.audioProcessingBasename.length > 0 ? req.audioProcessingBasename : NSUUID.UUID.UUIDString;
    NSString *staging = [MGDownloadStore stagingDirectoryForJobID:job.jobID];
    [[NSFileManager defaultManager] createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];

    MGDownloadActiveTransfer *active = [MGDownloadActiveTransfer new];
    active.jobID = job.jobID;
    active.itemID = item.itemID;
    __block NSURLSessionDownloadTask *task = nil;
    __block NSURLSession *session = nil;
    active.cancelHandler = ^{
        [task cancel];
        [session invalidateAndCancel];
    };
    self.activeTransfers[item.itemID] = active;

    __weak typeof(self) weakSelf = self;
    NSString *jobID = job.jobID;
    NSString *itemID = item.itemID;
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
    session = [NSURLSession sessionWithConfiguration:config];
    task = [session downloadTaskWithURL:url
                      completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
                          (void)response;
                          __block NSURL *rawURL = nil;
                          if (location && !error) {
                              NSString *ext = url.pathExtension.length > 0 ? url.pathExtension : @"m4a";
                              rawURL = [NSURL fileURLWithPath:[staging stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-raw.%@", itemID, ext]]];
                              [[NSFileManager defaultManager] removeItemAtURL:rawURL error:nil];
                              if (![[NSFileManager defaultManager] moveItemAtURL:location toURL:rawURL error:nil]) {
                                  rawURL = nil;
                              }
                          }
                          dispatch_async(dispatch_get_main_queue(), ^{
                              __strong typeof(weakSelf) strongSelf = weakSelf;
                              if (!strongSelf)
                                  return;
                              if (error || !rawURL) {
                                  [strongSelf.activeTransfers removeObjectForKey:itemID];
                                  [strongSelf transitionItemID:itemID
                                                         jobID:jobID
                                                          from:MGDownloadStateRunning
                                                            to:MGDownloadStateFailed
                                                        update:^(MGDownloadMutableItemSnapshot *snap) {
                                                            snap.error = error ?: MGDownloadError(MGDownloadErrorHTTPFailure, MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_AUDIO_DOWNLOAD_FAILED_TEXT"), nil);
                                                            snap.progress = 1.0;
                                                        }];
                                  [strongSelf pumpQueue];
                                  return;
                              }
                              [strongSelf reportItemProgressForJobID:jobID
                                                              itemID:itemID
                                                               block:^(MGDownloadItem *snap) {
                                                                   snap.progress = 0.72;
                                                                   snap.detail = MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT");
                                                                   snap.bytesWritten = 0;
                                                                   snap.totalBytesExpected = 0;
                                                               }];
                              [MGAudioDownloadCoordinator convertAudioAtURL:rawURL
                                  basename:basename
                                  progress:^(float convertProgress, NSString *title) {
                                      [strongSelf reportItemProgressForJobID:jobID
                                                                      itemID:itemID
                                                                       block:^(MGDownloadItem *snap) {
                                                                           snap.progress = 0.72 + (convertProgress * 0.23);
                                                                           snap.detail = title.length > 0 ? title : MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT");
                                                                           snap.bytesWritten = 0;
                                                                           snap.totalBytesExpected = 0;
                                                                       }];
                                  }
                                  completion:^(NSURL *outputURL, NSError *convertError) {
                                      dispatch_async(dispatch_get_main_queue(), ^{
                                          [strongSelf.activeTransfers removeObjectForKey:itemID];
                                          if (!outputURL || convertError) {
                                              [strongSelf transitionItemID:itemID
                                                                     jobID:jobID
                                                                      from:MGDownloadStateRunning
                                                                        to:MGDownloadStateFailed
                                                                    update:^(MGDownloadMutableItemSnapshot *snap) {
                                                                        snap.error = convertError ?: MGDownloadError(MGDownloadErrorHTTPFailure, MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_AUDIO_CONVERSION_FAILED_TEXT"), nil);
                                                                        snap.progress = 1.0;
                                                                    }];
                                              [strongSelf pumpQueue];
                                              return;
                                          }
                                          NSString *dest = [staging stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.m4a", itemID]];
                                          [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
                                          NSError *moveError = nil;
                                          if (![[NSFileManager defaultManager] moveItemAtURL:outputURL toURL:[NSURL fileURLWithPath:dest] error:&moveError]) {
                                              dest = outputURL.path;
                                          }
                                          MGDownloadJob *liveJob = nil;
                                          MGDownloadItem *liveItem = nil;
                                          @synchronized(strongSelf) {
                                              for (MGDownloadJob *j in strongSelf.jobs) {
                                                  if ([j.jobID isEqualToString:jobID]) {
                                                      liveJob = j;
                                                      liveItem = [j itemWithIdentifier:itemID];
                                                      break;
                                                  }
                                              }
                                          }
                                          if (liveJob && liveItem) {
                                              if (MGDownloadStateIsTerminal(liveItem.state)) {
                                                  [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
                                                  [strongSelf pumpQueue];
                                                  return;
                                              }
                                              NSString *renamed = MGRenameStagedPath(dest, liveItem, liveJob);
                                              [strongSelf finalizeItem:liveItem job:liveJob stagedPath:renamed];
                                          } else
                                              [strongSelf pumpQueue];
                                      });
                                  }];
                          });
                      }];
    [task resume];
}

- (void)finalizeItem:(MGDownloadItem *)item job:(MGDownloadJob *)job stagedPath:(NSString *)stagedPath {
    [self transitionItemID:item.itemID
                     jobID:job.jobID
                      from:item.state
                        to:MGDownloadStateFinalizing
                    update:^(MGDownloadMutableItemSnapshot *snap) {
                        snap.stagedPath = stagedPath;
                        snap.progress = 0.97;
                        snap.detail = [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_SAVING_VALUE_FORMAT"), MGDownloadDestinationDisplayName(job.request.destination)];
                    }];
    __weak typeof(self) weakSelf = self;
    [self.destinationWriter finalizeFileAtPath:stagedPath
                                       request:job.request
                                   itemRequest:item.request
                                     presenter:job.request.presenter
                                    anchorView:job.request.anchorView
                                    completion:^(NSString *finalPath, NSString *photosAssetID, NSError *error) {
                                        dispatch_async(dispatch_get_main_queue(), ^{
                                            __strong typeof(weakSelf) strongSelf = weakSelf;
                                            if (!strongSelf)
                                                return;
                                            if (error) {
                                                [strongSelf transitionItemID:item.itemID
                                                                       jobID:job.jobID
                                                                        from:MGDownloadStateFinalizing
                                                                          to:MGDownloadStateFailed
                                                                      update:^(MGDownloadMutableItemSnapshot *snap) {
                                                                          snap.error = error;
                                                                          snap.progress = 1.0;
                                                                      }];
                                            } else {
                                                [strongSelf transitionItemID:item.itemID
                                                                       jobID:job.jobID
                                                                        from:MGDownloadStateFinalizing
                                                                          to:MGDownloadStateSucceeded
                                                                      update:^(MGDownloadMutableItemSnapshot *snap) {
                                                                          snap.finalPath = finalPath;
                                                                          snap.photosAssetIdentifier = photosAssetID;
                                                                          snap.progress = 1.0;
                                                                          snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_COMPLETED_TEXT");
                                                                      }];
                                            }
                                            [strongSelf pumpQueue];
                                            [strongSelf trimHistory];
                                        });
                                    }];
}

- (void)cancelJobID:(NSString *)jobID {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (![job.jobID isEqualToString:jobID])
                continue;
            for (MGDownloadItem *item in job.mutableItems) {
                [self cancelItemInternal:item job:job];
            }
            [job recomputeDerivedState];
        }
    }
    [self pumpQueue];
    MGDownloadJob *snapshot = [self jobWithID:jobID];
    if (snapshot)
        [self notifyJob:snapshot itemID:nil];
}

- (void)cancelItemID:(NSString *)itemID inJobID:(NSString *)jobID {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (![job.jobID isEqualToString:jobID])
                continue;
            MGDownloadItem *item = [job itemWithIdentifier:itemID];
            if (item)
                [self cancelItemInternal:item job:job];
        }
    }
    [self pumpQueue];
}

- (void)cancelItemInternal:(MGDownloadItem *)item job:(MGDownloadJob *)job {
    if (MGDownloadStateIsTerminal(item.state))
        return;
    MGDownloadActiveTransfer *active = self.activeTransfers[item.itemID];
    if (active) {
        [active.transfer cancel];
        if (active.cancelHandler)
            active.cancelHandler();
        [self.activeTransfers removeObjectForKey:item.itemID];
    }
    MGDownloadState from = item.state;
    if (![self transitionItemID:item.itemID
                          jobID:job.jobID
                           from:from
                             to:MGDownloadStateCancelled
                         update:^(MGDownloadMutableItemSnapshot *snap) {
                             snap.error = MGDownloadError(MGDownloadErrorCancelled, MGL(@"DOWNLOADS_SCHEDULER_DOWNLOAD_CANCELLED_ERROR"), nil);
                             snap.progress = 1.0;
                             snap.detail = MGL(@"DOWNLOADS_SCHEDULER_CANCELLED_LABEL");
                         }]) {
        item.state = MGDownloadStateCancelled;
        item.error = MGDownloadError(MGDownloadErrorCancelled, MGL(@"DOWNLOADS_SCHEDULER_DOWNLOAD_CANCELLED_ERROR"), nil);
        item.progress = 1.0;
        item.detail = @"Cancelled";
        [job recomputeDerivedState];
        [self notifyJob:job itemID:item.itemID];
        [self persist];
    }
}

- (void)retryJobID:(NSString *)jobID {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (![job.jobID isEqualToString:jobID])
                continue;
            for (MGDownloadItem *item in job.mutableItems) {
                if (item.state == MGDownloadStateFailed || item.state == MGDownloadStateCancelled || item.state == MGDownloadStateInterrupted) {
                    item.state = MGDownloadStateQueued;
                    item.progress = 0;
                    item.error = nil;
                    item.stagedPath = nil;
                }
            }
            [job recomputeDerivedState];
            [self notifyJob:job itemID:nil];
        }
    }
    [self pumpQueue];
}

- (void)retryItemID:(NSString *)itemID inJobID:(NSString *)jobID {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (![job.jobID isEqualToString:jobID])
                continue;
            MGDownloadItem *item = [job itemWithIdentifier:itemID];
            if (!item)
                continue;
            item.state = MGDownloadStateQueued;
            item.progress = 0;
            item.error = nil;
            item.stagedPath = nil;
            [job recomputeDerivedState];
            [self notifyJob:job itemID:itemID];
        }
    }
    [self pumpQueue];
}

- (void)clearFinishedHistory {
    [self clearFinishedHistoryForAccountPK:nil];
}

- (void)clearFinishedHistoryForAccountPK:(NSString *)accountPK {
    @synchronized(self) {
        NSMutableArray *remaining = [NSMutableArray array];
        for (MGDownloadJob *job in self.jobs) {
            BOOL belongsToScope = accountPK.length == 0 ||
                                  job.ownerAccountPK.length == 0 ||
                                  [job.ownerAccountPK isEqualToString:accountPK];
            if (MGDownloadJobHasInFlightItems(job) || !belongsToScope) {
                [remaining addObject:job];
            } else {
                MGDeleteJobScratch(job);
            }
        }
        self.jobs = remaining;
    }
    [self.store persistJobs:[self allJobs] immediately:YES];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGDownloadServiceDidChangeNotification object:self];
}

- (void)removeJobID:(NSString *)jobID {
    @synchronized(self) {
        NSIndexSet *indexes = [self.jobs indexesOfObjectsPassingTest:^BOOL(MGDownloadJob *obj, NSUInteger idx, BOOL *stop) {
            (void)idx;
            return [obj.jobID isEqualToString:jobID];
        }];
        if (indexes.count) {
            for (MGDownloadJob *job in [self.jobs objectsAtIndexes:indexes])
                MGDeleteJobScratch(job);
            [self.jobs removeObjectsAtIndexes:indexes];
        }
    }
    [self.store persistJobs:[self allJobs] immediately:YES];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGDownloadServiceDidChangeNotification object:self];
}

@end
