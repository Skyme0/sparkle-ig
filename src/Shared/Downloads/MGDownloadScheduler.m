#import "MGStrings.h"
#import "MGDownloadScheduler.h"
#import "MGExportFileNaming.h"

#import "../../Utils.h"
#import "../Audio/MGAudioDownloadCoordinator.h"
#import "../Gallery/MGGalleryCoreDataStack.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryPaths.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "MGDownloadDestinationWriter.h"
#import "MGDownloadDuplicatePolicy.h"
#import "MGDownloadHelpers.h"
#import "MGDownloadPresenter.h"
#import "MGDownloadStore.h"
#import "MGDownloadBackgroundKeeper.h"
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

// /private/var and /var name the same container; compare without the prefix so a
// path built from NSTemporaryDirectory() matches one built from the documents dir.
static NSString *MGComparablePath(NSString *path) {
    NSString *standardized = path.stringByStandardizingPath;
    if ([standardized hasPrefix:@"/private/"])
        standardized = [standardized substringFromIndex:@"/private".length];
    return standardized;
}

static BOOL MGPathIsInsideDirectory(NSString *path, NSString *directory) {
    if (path.length == 0 || directory.length == 0)
        return NO;
    NSString *child = MGComparablePath(path);
    NSString *parent = MGComparablePath(directory);
    if (![parent hasSuffix:@"/"])
        parent = [parent stringByAppendingString:@"/"];
    return [child hasPrefix:parent];
}

// Files the scheduler owns and may rename or delete: its own download tree and the
// process tmp directory, where callers stage one-off inputs and hand them over.
// Every other local source (Gallery originals, preview cache entries) belongs to
// someone else, so it is copied into the job's staging directory and only read.
static BOOL MGDownloadPathIsScratch(NSString *path) {
    return MGPathIsInsideDirectory(path, [MGDownloadStore v2RootDirectory]) ||
           MGPathIsInsideDirectory(path, NSTemporaryDirectory());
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
        // History written by older builds can point a source at a Gallery
        // original; only ever delete inputs the scheduler owns.
        if (source.length && MGDownloadPathIsScratch(source))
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

// The user's custom export name for this item, or nil to keep the default one.
// Items of one job that would share a name (a carousel's slides have the same
// author and posted date) are numbered in job order.
static NSString *MGCustomExportStemForItem(MGDownloadItem *item, MGDownloadJob *job) {
    // Download All → Share stages the batch cache-only and presents one share
    // sheet at the end, so it names like any other share.
    MGDownloadDestination destination = job.request.finalizeAsBatchShare ? MGDownloadDestinationShare : job.request.destination;
    if (!MGExportNamingAppliesToDestination(destination))
        return nil;
    NSString * (^stemFor)(MGDownloadItem *) = ^NSString *(MGDownloadItem *candidate) {
        MGGallerySaveMetadata *metadata = candidate.request.metadata ?: job.request.metadata;
        // A local source keeps its original name (a Gallery file's carries its dates).
        return MGExportFileNameStem(metadata, candidate.request.localSourcePath.lastPathComponent);
    };
    NSString *stem = stemFor(item);
    if (stem.length == 0)
        return nil;
    NSArray<MGDownloadItem *> *items = job.items;
    if (items.count < 2)
        return stem;
    NSInteger matches = 0;
    NSInteger position = 0;
    for (MGDownloadItem *candidate in items) {
        BOOL isSelf = [candidate.itemID isEqualToString:item.itemID];
        if (isSelf || [stemFor(candidate) isEqualToString:stem]) {
            matches++;
            if (isSelf)
                position = matches;
        }
    }
    return (matches > 1 && position > 0) ? MGExportFileNameAppendingIndex(stem, position) : stem;
}

static NSString *MGRenameStagedPath(NSString *stagedPath, MGDownloadItem *item, MGDownloadJob *job) {
    // The rename replaces whatever already sits at the destination, so it must
    // never run beside files the scheduler does not own.
    if (!stagedPath.length || !MGDownloadPathIsScratch(stagedPath))
        return stagedPath;
    MGGallerySaveMetadata *metadata = item.request.metadata ?: job.request.metadata;
    NSURL *sourceURL = item.request.remoteURLString.length ? [NSURL URLWithString:item.request.remoteURLString] : [NSURL fileURLWithPath:stagedPath];
    NSString *customStem = MGCustomExportStemForItem(item, job);
    if (customStem.length > 0) {
        // User-chosen names can repeat across files, so number a clash instead of
        // replacing the file already there.
        NSString *extension = MGPreferredExtensionForDownloadItem(stagedPath, sourceURL, item);
        NSString *destination = MGExportUniquePath(stagedPath.stringByDeletingLastPathComponent, customStem, extension, stagedPath);
        if ([destination isEqualToString:stagedPath])
            return stagedPath;
        NSError *moveError = nil;
        if ([[NSFileManager defaultManager] moveItemAtPath:stagedPath toPath:destination error:&moveError])
            return destination;
        MGLog(@"Downloads", @"Custom export name rename failed: %@", moveError);
    }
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

static int64_t MGFileSizeAtPath(NSString *path) {
    if (!path.length)
        return 0;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    int64_t size = [attrs[NSFileSize] longLongValue];
    return size > 0 ? size : 0;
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
    [self restoreGalleryOriginalsRenamedBySaves];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(defaultsChanged) name:NSUserDefaultsDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Builds before the scratch guard renamed a Gallery original in place when it was
// saved from the preview (to Photos, Share, ...), leaving its Gallery row pointing
// at a name that no longer exists. History still records both names: the request's
// local source is the Gallery path, the item's staged path is where the file went.
// Move each one back. If another Gallery row owns the renamed name, the rename
// overwrote that row's file, so restore a copy and leave that file in place.
- (void)restoreGalleryOriginalsRenamedBySaves {
    NSString *galleryMedia = [MGGalleryPaths galleryMediaDirectory];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<MGDownloadItem *> *candidates = [NSMutableArray array];
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            for (MGDownloadItem *item in job.mutableItems) {
                NSString *original = item.request.localSourcePath;
                NSString *renamed = item.stagedPath;
                if (!MGPathIsInsideDirectory(original, galleryMedia) || !MGPathIsInsideDirectory(renamed, galleryMedia))
                    continue;
                if ([MGComparablePath(original) isEqualToString:MGComparablePath(renamed)])
                    continue;
                if ([fm fileExistsAtPath:original] || ![fm fileExistsAtPath:renamed])
                    continue;
                [candidates addObject:item];
            }
        }
    }
    if (candidates.count == 0)
        return;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf)
            return;
        NSMutableArray<NSString *> *renamedNames = [NSMutableArray array];
        for (MGDownloadItem *item in candidates)
            [renamedNames addObject:item.stagedPath.lastPathComponent];
        NSFetchRequest *request = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
        request.predicate = [NSPredicate predicateWithFormat:@"relativePath IN %@", renamedNames];
        request.resultType = NSDictionaryResultType;
        request.propertiesToFetch = @[ @"relativePath" ];
        NSArray<NSDictionary *> *rows = [[MGGalleryCoreDataStack shared].viewContext executeFetchRequest:request error:nil] ?: @[];
        NSMutableSet<NSString *> *ownedNames = [NSMutableSet set];
        for (NSDictionary *row in rows) {
            NSString *name = row[@"relativePath"];
            if ([name isKindOfClass:NSString.class])
                [ownedNames addObject:name];
        }

        NSUInteger restored = 0;
        @synchronized(strongSelf) {
            for (MGDownloadItem *item in candidates) {
                NSString *original = item.request.localSourcePath;
                NSString *renamed = item.stagedPath;
                // Two saves can claim the same renamed file; the first one wins.
                if ([fm fileExistsAtPath:original] || ![fm fileExistsAtPath:renamed])
                    continue;
                BOOL ownedByAnotherRow = [ownedNames containsObject:renamed.lastPathComponent];
                NSError *error = nil;
                BOOL ok = ownedByAnotherRow ? [fm copyItemAtPath:renamed toPath:original error:&error]
                                            : [fm moveItemAtPath:renamed toPath:original error:&error];
                if (!ok) {
                    MGLog(@"Downloads", @"Failed to restore Gallery file %@: %@", original.lastPathComponent, error);
                    continue;
                }
                item.stagedPath = original;
                restored++;
            }
        }
        if (restored == 0)
            return;
        MGLog(@"Downloads", @"Restored %lu Gallery file(s) renamed by earlier saves", (unsigned long)restored);
        [strongSelf.store persistJobs:[strongSelf allJobs] immediately:YES];
    });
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
        [self updateBackgroundKeepAliveForJob:snapshot];
    });
}

// Every item mutation funnels through notifyJob:, so this is the one place that
// has to tell the keeper whether anything is still running. The notified job
// answers the question on its own whenever it still has work, which is the case
// for every progress tick; only a job that just went quiet costs a full scan.
- (void)updateBackgroundKeepAliveForJob:(MGDownloadJob *)snapshot {
    if (snapshot && MGDownloadJobHasInFlightItems(snapshot)) {
        [MGDownloadBackgroundKeeper.shared setHasActiveWork:YES];
        return;
    }
    [MGDownloadBackgroundKeeper.shared setHasActiveWork:[self hasInFlightWork]];
}

- (BOOL)hasInFlightWork {
    @synchronized(self) {
        for (MGDownloadJob *job in self.jobs) {
            if (MGDownloadJobHasInFlightItems(job))
                return YES;
        }
    }
    return NO;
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
            // Cancelled and interrupted items are deliberately not tallied: the
            // finish notification reports work that ran to a conclusion, and a
            // cancellation is already the user's own doing.
            if (newState == MGDownloadStateSucceeded || newState == MGDownloadStateFailed) {
                [MGDownloadBackgroundKeeper.shared noteItemFinishedWithSuccess:(newState == MGDownloadStateSucceeded)
                                                                    destination:job.request.destination];
            }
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
        NSString *source = req.localSourcePath;
        if (!MGDownloadPathIsScratch(source)) {
            // Work on a copy (an APFS clone, so near free) so the rename and the
            // history cleanup below never touch the caller's file.
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *staging = [MGDownloadStore stagingDirectoryForJobID:job.jobID];
            [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *copy = [staging stringByAppendingPathComponent:source.lastPathComponent];
            [fm removeItemAtPath:copy error:nil];
            NSError *copyError = nil;
            if (![fm copyItemAtPath:source toPath:copy error:&copyError]) {
                MGLog(@"Downloads", @"Failed to stage local source %@: %@", source.lastPathComponent, copyError);
                [self transitionItemID:item.itemID
                                 jobID:job.jobID
                                  from:MGDownloadStateRunning
                                    to:MGDownloadStateFailed
                                update:^(MGDownloadMutableItemSnapshot *snap) {
                                    snap.error = MGDownloadError(MGDownloadErrorFileMoveFailed, MGL(@"DOWNLOADS_DOWNLOAD_TRANSFER_COULD_NOT_STORE_DOWNLOADED_FILE_TEXT"), nil);
                                    snap.progress = 1.0;
                                }];
                [self pumpQueue];
                return;
            }
            source = copy;
        }
        NSString *renamed = MGRenameStagedPath(source, item, job);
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
            if ([error.domain isEqualToString:MGDownloadErrorDomain] && error.code == MGDownloadErrorServerUnavailable &&
                req.dashFallbackURLString.length > 0) {
                MGLog(@"Downloads", @"ready-to-play file unavailable, falling back to DASH %ldx%ld", (long)req.dashWidth, (long)req.dashHeight);
                req.remoteURLString = req.dashFallbackURLString;
                req.dashFallbackURLString = nil;
                req.requiresDashMerge = YES;
                req.preferredFileExtension = @"mp4";
                [strongSelf startDashMergeItem:item job:job fromState:MGDownloadStateRunning];
                return;
            }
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
    [self startDashMergeItem:item job:job fromState:MGDownloadStateQueued];
}

- (void)startDashMergeItem:(MGDownloadItem *)item job:(MGDownloadJob *)job fromState:(MGDownloadState)fromState {
    MGDownloadItemRequest *req = item.request;
    NSURL *primary = [NSURL URLWithString:req.remoteURLString];
    NSURL *secondary = req.dashSecondaryURLString.length ? [NSURL URLWithString:req.dashSecondaryURLString] : nil;
    if (!primary) {
        [self transitionItemID:item.itemID
                         jobID:job.jobID
                          from:fromState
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
                      from:fromState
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
                                                   // Merge/transcode stages report (0, 0) — keep the
                                                   // last known download byte counts so history and
                                                   // the progress pill don't lose the size. The final
                                                   // merged file size is stamped in finalizeItem.
                                                   // Written and expected move together, so an
                                                   // unknown-length track never pairs its bytes with
                                                   // the previous track's total.
                                                   if (bytesWritten > 0) {
                                                       snap.bytesWritten = bytesWritten;
                                                       snap.totalBytesExpected = MAX(totalBytesExpected, 0);
                                                   }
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
                    // A track with no separate audio finishes as the raw download in
                    // Caches, outside the scheduler's scratch, where the rename never
                    // runs and the file kept a UUID name. It is this job's own file,
                    // so it moves into the job's staging first.
                    NSString *outputPath = outputURL.path;
                    if (!MGDownloadPathIsScratch(outputPath)) {
                        NSString *staging = [MGDownloadStore stagingDirectoryForJobID:liveJob.jobID];
                        [[NSFileManager defaultManager] createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];
                        NSString *staged = [staging stringByAppendingPathComponent:outputPath.lastPathComponent];
                        if ([[NSFileManager defaultManager] moveItemAtPath:outputPath toPath:staged error:nil])
                            outputPath = staged;
                    }
                    NSString *renamed = MGRenameStagedPath(outputPath, liveItem, liveJob);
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
                                                                   // Keep the downloaded raw size visible during
                                                                   // conversion; the converted size is stamped in
                                                                   // finalizeItem.
                                                                   int64_t rawSize = MGFileSizeAtPath(rawURL.path);
                                                                   if (rawSize > 0) {
                                                                       snap.bytesWritten = rawSize;
                                                                       snap.totalBytesExpected = rawSize;
                                                                   }
                                                               }];
                              [MGAudioDownloadCoordinator convertAudioAtURL:rawURL
                                  basename:basename
                                  progress:^(float convertProgress, NSString *title) {
                                      [strongSelf reportItemProgressForJobID:jobID
                                                                      itemID:itemID
                                                                       block:^(MGDownloadItem *snap) {
                                                                           snap.progress = 0.72 + (convertProgress * 0.23);
                                                                           snap.detail = title.length > 0 ? title : MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT");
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
    // Stamp the on-disk size: merged/transcoded outputs and local-source files
    // never reported meaningful byte counts, so without this history shows no
    // size for them. For plain downloads this matches the transferred bytes.
    int64_t stagedSize = MGFileSizeAtPath(stagedPath);
    [self transitionItemID:item.itemID
                     jobID:job.jobID
                      from:item.state
                        to:MGDownloadStateFinalizing
                    update:^(MGDownloadMutableItemSnapshot *snap) {
                        snap.stagedPath = stagedPath;
                        snap.progress = 0.97;
                        snap.detail = [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_SAVING_VALUE_FORMAT"), MGDownloadDestinationDisplayName(job.request.destination)];
                        if (stagedSize > 0) {
                            snap.bytesWritten = stagedSize;
                            snap.totalBytesExpected = stagedSize;
                        }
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
                                            if (error)
                                                MGLog(@"Downloads", @"Finalize failed: %@", error);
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
                                                // Re-stamp from the final path in case the
                                                // destination writer produced a different file
                                                // (e.g. Gallery copy). Falls back to the staged
                                                // size stamped on finalize entry.
                                                int64_t finalSize = MGFileSizeAtPath(finalPath);
                                                if (finalSize <= 0)
                                                    finalSize = stagedSize;
                                                [strongSelf transitionItemID:item.itemID
                                                                       jobID:job.jobID
                                                                        from:MGDownloadStateFinalizing
                                                                          to:MGDownloadStateSucceeded
                                                                      update:^(MGDownloadMutableItemSnapshot *snap) {
                                                                          snap.finalPath = finalPath;
                                                                          snap.photosAssetIdentifier = photosAssetID;
                                                                          snap.progress = 1.0;
                                                                          snap.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_COMPLETED_TEXT");
                                                                          if (finalSize > 0) {
                                                                              snap.bytesWritten = finalSize;
                                                                              snap.totalBytesExpected = finalSize;
                                                                          }
                                                                      }];
                                            }
                                            [strongSelf pumpQueue];
                                            [strongSelf trimHistory];
                                        });
                                    }];
}

- (nullable NSString *)recordCompletedFileAtURL:(nullable NSURL *)fileURL
                                      mediaKind:(MGDownloadMediaKind)kind
                                    destination:(MGDownloadDestination)destination
                                       metadata:(nullable MGGallerySaveMetadata *)metadata
                                  sourceSurface:(MGDownloadSourceSurface)surface
                                      finalPath:(nullable NSString *)finalPath {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL sourceExists = fileURL.isFileURL && [fm fileExistsAtPath:fileURL.path];
    BOOL finalExists = finalPath.length > 0 && [fm fileExistsAtPath:finalPath];
    if (!sourceExists && !finalExists)
        return nil;

    NSString *jobID = NSUUID.UUID.UUIDString;
    NSString *staging = [MGDownloadStore stagingDirectoryForJobID:jobID];
    [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];

    // Staged copy backs tap-to-preview, mirroring pipeline downloads. Never
    // point the item's localSourcePath at the gallery/final file:
    // MGDeleteJobScratch deletes it when the entry leaves history.
    NSString *stagedPath = nil;
    if (sourceExists) {
        NSString *ext = fileURL.pathExtension.length > 0 ? fileURL.pathExtension.lowercaseString : nil;
        if (ext.length == 0) {
            switch (kind) {
            case MGDownloadMediaKindVideo:
                ext = @"mp4";
                break;
            case MGDownloadMediaKindAudio:
                ext = @"m4a";
                break;
            default:
                ext = @"jpg";
                break;
            }
        }
        stagedPath = [staging stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:ext]];
        if (![fm copyItemAtPath:fileURL.path toPath:stagedPath error:nil])
            stagedPath = nil;
    }
    int64_t fileSize = MGFileSizeAtPath(stagedPath);
    if (fileSize <= 0)
        fileSize = MGFileSizeAtPath(finalPath);
    if (fileSize <= 0)
        fileSize = MGFileSizeAtPath(fileURL.path);

    MGDownloadItemRequest *itemRequest = [MGDownloadItemRequest itemWithLocalPath:stagedPath ?: @"" mediaKind:kind];
    if (stagedPath.length == 0)
        itemRequest.localSourcePath = nil;
    NSString *preferredExt = stagedPath.pathExtension.length > 0 ? stagedPath.pathExtension.lowercaseString
                             : fileURL.pathExtension.length > 0 ? fileURL.pathExtension.lowercaseString
                                                                : finalPath.pathExtension.lowercaseString;
    if (preferredExt.length > 0)
        itemRequest.preferredFileExtension = preferredExt;
    itemRequest.metadata = metadata;
    MGDownloadRequest *request = [MGDownloadRequest requestWithItems:@[ itemRequest ] destination:destination];
    request.metadata = metadata;
    request.sourceSurface = surface;
    request.presentationMode = MGDownloadPresentationModeQuiet;
    request.duplicatePolicy = MGDownloadDuplicatePolicyAlwaysDownload; // post-hoc record; never preflighted

    MGDownloadJob *job = [[MGDownloadJob alloc] initWithRequest:request jobID:jobID];
    @synchronized(self) {
        for (MGDownloadItem *item in job.mutableItems) {
            item.state = MGDownloadStateSucceeded;
            item.progress = 1.0;
            item.bytesWritten = fileSize;
            item.totalBytesExpected = fileSize;
            item.stagedPath = stagedPath;
            item.finalPath = finalPath;
            item.detail = MGL(@"DOWNLOADS_DOWNLOAD_SCHEDULER_COMPLETED_TEXT");
        }
        job.updatedAt = NSDate.date.timeIntervalSince1970;
        [job recomputeDerivedState];
        [self.jobs insertObject:job atIndex:0];
    }
    [self trimHistory]; // also persists
    MGDownloadJob *snapshot = [self jobWithID:jobID];
    if (snapshot)
        [self notifyJob:snapshot itemID:nil];
    return jobID;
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
