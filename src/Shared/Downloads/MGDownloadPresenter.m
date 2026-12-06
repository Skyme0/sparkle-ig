#import "MGStrings.h"
#import "MGDownloadPresenter.h"
#import "MGDownloadService.h"

#import "../../Utils.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../UI/MGNotificationCenter.h"
#import "MGDownloadJob.h"
#import "MGDownloadTypes.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static UIViewController *MGDownloadPresenterHost(MGDownloadJob *job) {
    return job.request.presenter ?: topMostController();
}

static NSArray<NSURL *> *MGDownloadSucceededFileURLsForJob(MGDownloadJob *job) {
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (MGDownloadItem *item in job.items) {
        if (item.state != MGDownloadStateSucceeded)
            continue;
        NSString *path = item.finalPath ?: item.stagedPath;
        if (path.length && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [urls addObject:[NSURL fileURLWithPath:path]];
        }
    }
    return urls;
}

@interface MGDownloadPresenter ()
@property (nonatomic, strong, nullable) MGNotificationPillView *activePill;
@property (nonatomic, copy, nullable) NSString *activeJobID;
@property (nonatomic, assign) NSTimeInterval lastProgressUpdate;
@property (nonatomic, assign) BOOL terminalShownForActiveJob;
@property (nonatomic, assign) BOOL pillDismissedByUser;
// Errors-only jobs already reported, since a job posts its terminal state more than once.
@property (nonatomic, strong) NSMutableSet<NSString *> *reportedErrorsOnlyJobIDs;
@end

@implementation MGDownloadPresenter

- (BOOL)itemIsInFlight:(MGDownloadItem *)item {
    switch (item.state) {
    case MGDownloadStatePending:
    case MGDownloadStateWaitingForPreflight:
    case MGDownloadStateQueued:
    case MGDownloadStateRunning:
    case MGDownloadStateFinalizing:
        return YES;
    default:
        return NO;
    }
}

- (BOOL)jobIsActive:(MGDownloadJob *)job {
    if (job.state == MGDownloadStateRunning || job.state == MGDownloadStateQueued || job.state == MGDownloadStateFinalizing) {
        return YES;
    }
    for (MGDownloadItem *item in job.items) {
        if ([self itemIsInFlight:item])
            return YES;
    }
    return NO;
}

- (NSUInteger)completedItemCount:(MGDownloadJob *)job {
    NSUInteger count = 0;
    for (MGDownloadItem *item in job.items) {
        if (item.state == MGDownloadStateSucceeded)
            count++;
    }
    return count;
}

- (NSString *)progressTitleForJob:(MGDownloadJob *)job {
    if (job.items.count > 1) {
        NSUInteger current = MIN(job.items.count, [self completedItemCount:job] + 1);
        return [NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADS_VALUE_VALUE_FORMAT"), (unsigned long)current, (unsigned long)job.items.count];
    }
    MGDownloadItem *item = job.items.firstObject;
    if (item.state == MGDownloadStateFinalizing) {
        return [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_SAVING_VALUE_FORMAT"), MGDownloadDestinationDisplayName(job.request.destination)];
    }
    // Detail is already localized at the point where the current progress
    // stage is reported. Never use English text matching as a stage signal.
    if (item.detail.length > 0)
        return item.detail;
    switch (item.mediaKind) {
    case MGDownloadMediaKindVideo:
        return MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADING_VIDEO_TEXT");
    case MGDownloadMediaKindAudio:
        return MGL(@"AUDIO_AUDIO_DOWNLOAD_COORDINATOR_DOWNLOADING_AUDIO_TEXT");
    case MGDownloadMediaKindImage:
        return MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADING_IMAGE_TEXT");
    default:
        return MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOADING_TEXT");
    }
}

- (float)displayProgressForJob:(MGDownloadJob *)job {
    float progress = (float)job.aggregateProgress;
    MGDownloadItem *item = job.items.firstObject;
    if (item.state == MGDownloadStateFinalizing) {
        return fmaxf(progress, 0.97f);
    }
    return progress;
}

- (NSArray<MGDownloadJob *> *)activeJobsSortedByCreationTime {
    NSArray<MGDownloadJob *> *allJobs = [[MGDownloadService shared] jobsMatchingFilter:MGDownloadHistoryFilterAll];
    NSMutableArray<MGDownloadJob *> *activeJobs = [NSMutableArray array];
    for (MGDownloadJob *job in allJobs) {
        // Only jobs that asked for the pill count toward it, or a silent job would
        // keep it open and inflate its "1 of N" count.
        MGDownloadPresentationMode mode = job.request.presentationMode;
        if (mode == MGDownloadPresentationModeQuiet || mode == MGDownloadPresentationModeErrorsOnly)
            continue;
        if ([self jobIsActive:job]) {
            [activeJobs addObject:job];
        }
    }
    [activeJobs sortUsingComparator:^NSComparisonResult(MGDownloadJob *a, MGDownloadJob *b) {
        if (a.createdAt == b.createdAt)
            return NSOrderedSame;
        return a.createdAt < b.createdAt ? NSOrderedAscending : NSOrderedDescending;
    }];
    return activeJobs;
}

- (NSString *)progressSubtitleForJob:(MGDownloadJob *)job activeJobsCount:(NSUInteger)activeCount activeJobIndex:(NSUInteger)activeIndex {
    float progress = [self displayProgressForJob:job];
    NSInteger percent = (NSInteger)lroundf(progress * 100.0f);
    percent = MAX(0, MIN(100, percent));
    NSString *percentString = [NSString stringWithFormat:@"%ld%%", (long)percent];

    // Check style
    NSString *style = [MGUtils getStringPref:kMGNotificationProgressSubtitleStyleKey];
    if (style.length == 0)
        style = @"both";
    if ([style isEqualToString:@"off"]) {
        // Off hides the progress figures, not the queue position.
        return activeCount > 1 ? [NSString stringWithFormat:MGL(@"COMMON_PROGRESS_FORMAT"), (unsigned long)activeIndex, (unsigned long)activeCount] : nil;
    }

    MGDownloadItem *primary = job.items.firstObject;
    int64_t bytesWritten = primary.bytesWritten;
    int64_t totalBytesExpected = primary.totalBytesExpected;

    BOOL hasByteTotals = (bytesWritten > 0 && totalBytesExpected > 0);
    NSString *bytesString = nil;
    if (hasByteTotals) {
        NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
        formatter.countStyle = NSByteCountFormatterCountStyleFile;
        formatter.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseMB | NSByteCountFormatterUseGB;
        formatter.includesUnit = YES;
        formatter.includesCount = YES;
        formatter.zeroPadsFractionDigits = NO;
        bytesString = [NSString stringWithFormat:MGL(@"DOWNLOADS_PROGRESS_BYTES_OF_TOTAL_FORMAT"),
                                                 [formatter stringFromByteCount:bytesWritten],
                                                 [formatter stringFromByteCount:totalBytesExpected]];
    }

    NSMutableArray *parts = [NSMutableArray array];
    if ([style isEqualToString:@"percent"]) {
        [parts addObject:percentString];
    } else if ([style isEqualToString:@"bytes"]) {
        if (bytesString)
            [parts addObject:bytesString];
        else
            [parts addObject:percentString];
    } else { // @"both" or default
        [parts addObject:percentString];
        if (bytesString)
            [parts addObject:bytesString];
    }

    if (activeCount > 1) {
        [parts addObject:[NSString stringWithFormat:MGL(@"COMMON_PROGRESS_FORMAT"), (unsigned long)activeIndex, (unsigned long)activeCount]];
    }

    return [parts componentsJoinedByString:@" • "];
}

- (void)handleErrorsOnlyJobSnapshot:(MGDownloadJob *)job {
    if (!MGDownloadStateIsTerminal(job.state) || job.jobID.length == 0)
        return;
    if (!self.reportedErrorsOnlyJobIDs)
        self.reportedErrorsOnlyJobIDs = [NSMutableSet set];
    if ([self.reportedErrorsOnlyJobIDs containsObject:job.jobID])
        return;
    [self.reportedErrorsOnlyJobIDs addObject:job.jobID];

    NSString *identifier = job.request.notificationIdentifier ?: kMGNotificationDownloadLibrary;
    __weak typeof(self) weakSelf = self;
    switch (job.state) {
    case MGDownloadStateSucceeded:
        if (job.request.finalizeAsBatchShare)
            [self presentBatchShareForJob:job];
        else if (job.request.finalizeAsBatchClipboard)
            [self copyBatchToClipboardForJob:job];
        MGNotificationTriggerHaptic(identifier, MGNotificationToneSuccess);
        break;
    case MGDownloadStateFailed:
    case MGDownloadStatePartial: {
        NSString *message = MGDownloadErrorDisplayDescription(job.items.firstObject.error) ?: MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_FAILED_TEXT");
        NSString *title = job.state == MGDownloadStatePartial ? MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SOME_DOWNLOADS_FAILED_TEXT") : MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_FAILED_TEXT");
        MGNotifyTappable(identifier, title, message, @"error_filled", MGNotificationToneError, ^{
            if (weakSelf.openHistoryForJobID)
                weakSelf.openHistoryForJobID(nil);
        });
        break;
    }
    default:
        break;
    }
}

- (void)handleJobSnapshot:(MGDownloadJob *)job {
    if (job.request.presentationMode == MGDownloadPresentationModeQuiet)
        return;
    if (job.request.presentationMode == MGDownloadPresentationModeErrorsOnly) {
        [self handleErrorsOnlyJobSnapshot:job];
        return;
    }

    NSArray<MGDownloadJob *> *activeJobs = [self activeJobsSortedByCreationTime];

    if (activeJobs.count > 0) {
        MGDownloadJob *focusedJob = activeJobs.firstObject;

        if (![focusedJob.jobID isEqualToString:self.activeJobID]) {
            self.activeJobID = focusedJob.jobID;
            self.terminalShownForActiveJob = NO;
        }

        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        BOOL throttle = (now - self.lastProgressUpdate < 0.066) && self.activePill;
        if (!throttle)
            self.lastProgressUpdate = now;

        if (!self.activePill && !self.pillDismissedByUser) {
            // A fresh pill has shown no outcome yet, whatever an earlier pill for
            // the same job did.
            self.terminalShownForActiveJob = NO;
            __weak typeof(self) weakSelf = self;
            NSString *identifier = focusedJob.request.notificationIdentifier ?: kMGNotificationDownloadLibrary;
            self.activePill = MGNotifyProgress(identifier, [self progressTitleForJob:focusedJob], ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf && strongSelf.cancelHandlerForActiveJob) {
                    strongSelf.cancelHandlerForActiveJob(strongSelf.activeJobID);
                } else if (weakSelf.cancelAllActiveHandler) {
                    weakSelf.cancelAllActiveHandler();
                }
            });
            self.activePill.onTapWhenProgress = ^{
                if (weakSelf.openHistoryForJobID)
                    weakSelf.openHistoryForJobID(focusedJob.jobID);
            };
            void (^previousDismiss)(void) = [self.activePill.onDidDismiss copy];
            __weak MGNotificationPillView *weakPill = self.activePill;
            self.activePill.onDidDismiss = ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf) {
                    if (strongSelf.activePill == weakPill) {
                        if (!strongSelf.terminalShownForActiveJob) {
                            strongSelf.pillDismissedByUser = YES;
                        }
                        strongSelf.activePill = nil;
                    }
                }
                if (previousDismiss) {
                    previousDismiss();
                }
            };
            throttle = NO;
        }

        if (self.activePill && !throttle) {
            NSUInteger activeIndex = [activeJobs indexOfObject:focusedJob] + 1;
            NSString *title = [self progressTitleForJob:focusedJob];
            NSString *subtitle = [self progressSubtitleForJob:focusedJob activeJobsCount:activeJobs.count activeJobIndex:activeIndex];

            [self.activePill updateProgressTitle:title subtitle:subtitle];

            float progress = [self displayProgressForJob:focusedJob];
            MGDownloadItem *primary = focusedJob.items.firstObject;
            if (primary.totalBytesExpected > 0 && primary.bytesWritten > 0) {
                [self.activePill setProgress:progress
                                bytesWritten:primary.bytesWritten
                          totalBytesExpected:primary.totalBytesExpected
                                    animated:YES];
            } else {
                [self.activePill setProgress:progress
                                bytesWritten:0
                          totalBytesExpected:0
                                    animated:YES];
            }
        }
    } else {
        // Activity is read from the live jobs, but this snapshot may predate their
        // current state: a job that fails within moments of starting has its running
        // snapshot delivered after it already ended. Only the terminal snapshot that
        // follows carries the outcome and its error, so the pill waits for it.
        if (!MGDownloadStateIsTerminal(job.state) && job.state != MGDownloadStatePartial)
            return;
        if ([job.jobID isEqualToString:self.activeJobID] && self.activePill && !self.terminalShownForActiveJob) {
            [self showTerminalOnActivePillForJob:job];
            self.terminalShownForActiveJob = YES;
        }
    }
}

- (void)presentBatchShareForJob:(MGDownloadJob *)job {
    NSArray<NSURL *> *urls = MGDownloadSucceededFileURLsForJob(job);
    if (urls.count == 0)
        return;
    UIViewController *host = MGDownloadPresenterHost(job);
    if (!host)
        return;
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        UIView *source = job.request.anchorView ?: host.view;
        activity.popoverPresentationController.sourceView = source;
        activity.popoverPresentationController.sourceRect = source.bounds;
    }
    [host presentViewController:activity animated:YES completion:nil];
}

- (void)copyBatchToClipboardForJob:(MGDownloadJob *)job {
    NSArray<NSURL *> *urls = MGDownloadSucceededFileURLsForJob(job);
    if (urls.count == 0)
        return;
    NSMutableArray *items = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        UTType *type = [UTType typeWithFilenameExtension:url.pathExtension];
        if (data && type.identifier)
            [items addObject:@{type.identifier : data}];
    }
    if (items.count > 0)
        UIPasteboard.generalPasteboard.items = items;
}

- (void)showTerminalOnActivePillForJob:(MGDownloadJob *)job {
    if (!self.activePill)
        return;
    __weak typeof(self) weakSelf = self;
    NSString *title = nil;
    NSString *subtitle = nil;
    void (^openHistory)(void) = ^{
        if (weakSelf.openHistoryForJobID)
            weakSelf.openHistoryForJobID(nil);
    };

    if (job.request.finalizeAsBatchShare && job.state == MGDownloadStateSucceeded) {
        [self presentBatchShareForJob:job];
    } else if (job.request.finalizeAsBatchClipboard && job.state == MGDownloadStateSucceeded) {
        [self copyBatchToClipboardForJob:job];
    }

    // Anything but a real success or a cancellation is reported as a failure, so a
    // job that ends without a saved file never claims to have saved one.
    if (job.state != MGDownloadStateSucceeded && job.state != MGDownloadStateCancelled) {
        NSString *message = MGDownloadErrorDisplayDescription(job.items.firstObject.error) ?: MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_FAILED_TEXT");
        [self.activePill showErrorWithTitle:job.state == MGDownloadStatePartial ? MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SOME_DOWNLOADS_FAILED_TEXT") : MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_FAILED_TEXT")
                                   subtitle:message
                                       icon:nil];
        self.activePill.onTapWhenCompleted = openHistory;
        return;
    }
    if (job.state == MGDownloadStateCancelled) {
        [self.activePill showInfoWithTitle:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_CANCELLED_TEXT") subtitle:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_TAP_OPEN_DOWNLOADS_TEXT") icon:nil];
        self.activePill.onTapWhenCompleted = openHistory;
        return;
    }

    // Determine terminal title/subtitle/action based on destination
    switch (job.request.destination) {
    case MGDownloadDestinationPhotos:
        title = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SAVED_PHOTOS_TEXT");
        subtitle = MGL(@"AUTO_SAVE_AUTO_SAVE_TAP_OPEN_PHOTOS_TEXT");
        self.activePill.onTapWhenCompleted = ^{
            [MGUtils openPhotosApp];
        };
        break;
    case MGDownloadDestinationGallery:
        title = MGL(@"SETTINGS_NOTIFICATION_SAVED_GALLERY_TEXT");
        subtitle = MGL(@"AUTO_SAVE_AUTO_SAVE_TAP_OPEN_GALLERY_TEXT");
        self.activePill.onTapWhenCompleted = ^{
            [MGGalleryViewController presentGallery];
        };
        break;
    case MGDownloadDestinationShare:
        if (job.request.finalizeAsBatchShare) {
            NSUInteger count = [self completedItemCount:job];
            title = count > 1
                        ? [NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SHARED_VALUE_ITEMS_FORMAT"), (unsigned long)count]
                        : MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SHARED_TEXT");
            subtitle = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_TAP_OPEN_DOWNLOADS_TEXT");
            self.activePill.onTapWhenCompleted = openHistory;
        } else {
            title = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_READY_SHARE_TEXT");
            subtitle = nil;
            self.activePill.onTapWhenCompleted = nil;
        }
        break;
    case MGDownloadDestinationClipboard:
        if (job.request.finalizeAsBatchClipboard) {
            NSUInteger count = [self completedItemCount:job];
            title = count > 1
                        ? [NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_COPIED_VALUE_ITEMS_CLIPBOARD_FORMAT"), (unsigned long)count]
                        : MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_COPIED_CLIPBOARD_TEXT");
        } else {
            MGDownloadItem *first = job.items.firstObject;
            switch (first.mediaKind) {
            case MGDownloadMediaKindVideo:
                title = MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_VIDEO_CLIPBOARD_TEXT");
                break;
            case MGDownloadMediaKindAudio:
                title = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_COPIED_AUDIO_CLIPBOARD_TEXT");
                break;
            case MGDownloadMediaKindImage:
                title = MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_PHOTO_CLIPBOARD_TEXT");
                break;
            default:
                title = MGL(@"MESSAGES_DELETED_MESSAGES_USER_DETAIL_COPIED_CLIPBOARD_TEXT");
                break;
            }
        }
        subtitle = nil;
        self.activePill.onTapWhenCompleted = nil;
        break;
    case MGDownloadDestinationCacheOnly:
    default:
        if (job.items.count > 1) {
            NSUInteger count = [self completedItemCount:job];
            title = [NSString stringWithFormat:MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_VALUE_ITEMS_SAVED_FORMAT"), (unsigned long)count];
            subtitle = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_TAP_OPEN_DOWNLOADS_TEXT");
            self.activePill.onTapWhenCompleted = openHistory;
        } else {
            title = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_DOWNLOAD_COMPLETE_TEXT");
            subtitle = MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_TAP_OPEN_DOWNLOADS_TEXT");
            self.activePill.onTapWhenCompleted = openHistory;
        }
        break;
    }

    [self.activePill showSuccessWithTitle:title subtitle:subtitle icon:nil];
}

- (void)dismissProgress {
    MGNotificationPillView *oldPill = self.activePill;
    self.activePill = nil;
    [oldPill dismiss];
    self.activeJobID = nil;
    self.terminalShownForActiveJob = NO;
    self.pillDismissedByUser = NO;
}

- (void)prepareForNewJobSubmission {
    self.pillDismissedByUser = NO;
    self.terminalShownForActiveJob = NO;
}

- (BOOL)hasActiveJobWithoutPillForJobID:(NSString *)jobID {
    if ([self.activeJobID isEqualToString:jobID] && self.activePill == nil) {
        return YES;
    }
    if (self.activeJobID == nil && self.activePill == nil) {
        return YES;
    }
    return NO;
}

- (void)reshowPillForJob:(MGDownloadJob *)job {
    self.activeJobID = job.jobID;
    self.pillDismissedByUser = NO;
    [self handleJobSnapshot:job];
}

@end
