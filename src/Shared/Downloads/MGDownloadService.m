#import "MGStrings.h"
#import "MGDownloadService.h"

#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGNotificationCenter.h"
#import "MGDownloadPresenter.h"
#import "MGDownloadScheduler.h"
#import "MGDownloadsHistoryViewController.h"

@interface MGDownloadService ()
@property (nonatomic, strong) MGDownloadScheduler *scheduler;
@property (nonatomic, strong) MGDownloadPresenter *presenter;
@end

@implementation MGDownloadService

+ (instancetype)shared {
    static MGDownloadService *service;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        service = [MGDownloadService new];
    });
    return service;
}

- (instancetype)init {
    if (!(self = [super init]))
        return nil;
    _scheduler = [MGDownloadScheduler new];
    _presenter = [MGDownloadPresenter new];
    _scheduler.presenter = _presenter;
    _presenter.cancelAllActiveHandler = ^{
        [MGDownloadService confirmCancelAllActive];
    };
    __weak typeof(self) weakSelf = self;
    _presenter.cancelHandlerForActiveJob = ^(NSString *jobID) {
        [weakSelf confirmCancelForJobID:jobID];
    };
    _presenter.openHistoryForJobID = ^(NSString *jobID) {
        (void)jobID;
        [MGDownloadService presentDownloadsHistorySheet];
    };
    return self;
}

+ (void)presentDownloadsHistorySheet {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = topMostController();
        if ([presenter isKindOfClass:UINavigationController.class] &&
            [((UINavigationController *)presenter).topViewController isKindOfClass:MGDownloadsHistoryViewController.class]) {
            return;
        }
        MGDownloadsHistoryViewController *vc = [MGDownloadsHistoryViewController new];
        UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        UISheetPresentationController *sheet = nav.sheetPresentationController;
        sheet.prefersGrabberVisible = YES;
        sheet.detents = @[
            UISheetPresentationControllerDetent.mediumDetent,
            UISheetPresentationControllerDetent.largeDetent
        ];
        sheet.prefersScrollingExpandsWhenScrolledToEdge = NO;
        [presenter presentViewController:nav animated:YES completion:nil];
    });
}

+ (void)confirmCancelAllActive {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = topMostController();
        if (!presenter)
            return;
        [MGIGAlertPresenter presentAlertFromViewController:presenter
                                                      title:MGL(@"DOWNLOADS_DOWNLOAD_SERVICE_CANCEL_PENDING_DOWNLOADS_TEXT")
                                                    message:MGL(@"DOWNLOADS_DOWNLOAD_SERVICE_STOPS_QUEUED_WORK_ANY_ACTIVE_DOWNLOADS_CAN_STILL_CANCELLED_TEXT")
                                                    actions:@[
                                                        [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_KEEP")
                                                                                    style:MGIGAlertActionStyleCancel
                                                                                  handler:nil],
                                                        [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL_ALL")
                                                                                    style:MGIGAlertActionStyleDestructive
                                                                                  handler:^{
                                                                                      [[MGDownloadService shared] cancelAllActive];
                                                                                  }],
                                                    ]];
    });
}

- (void)cancelAllActive {
    for (MGDownloadJob *job in [self.scheduler allJobs]) {
        if (job.state == MGDownloadStateRunning || job.state == MGDownloadStateQueued || job.state == MGDownloadStatePending) {
            [self.scheduler cancelJobID:job.jobID];
        }
    }
}

- (void)submitRequest:(MGDownloadRequest *)request completion:(MGDownloadSubmissionCompletion)completion {
    if (request.presentationMode != MGDownloadPresentationModeQuiet) {
        request.notificationIdentifier = request.notificationIdentifier ?: kMGNotificationDownloadLibrary;
        [self.presenter prepareForNewJobSubmission];
    }
    [self.scheduler submitRequest:request completion:completion];
}

- (NSArray<MGDownloadJob *> *)jobsMatchingFilter:(MGDownloadHistoryFilter)filter {
    NSArray<MGDownloadJob *> *jobs = [self.scheduler allJobs];
    NSArray *filtered = [jobs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MGDownloadJob *job, NSDictionary *bindings) {
                                  (void)bindings;
                                  switch (filter) {
                                  case MGDownloadHistoryFilterActive:
                                      return job.state == MGDownloadStateRunning || job.state == MGDownloadStateFinalizing;
                                  case MGDownloadHistoryFilterQueued:
                                      return job.state == MGDownloadStateQueued || job.state == MGDownloadStatePending;
                                  case MGDownloadHistoryFilterFailed:
                                      return job.state == MGDownloadStateFailed || job.state == MGDownloadStatePartial || job.state == MGDownloadStateInterrupted;
                                  case MGDownloadHistoryFilterRecent:
                                      return job.state == MGDownloadStateSucceeded || job.state == MGDownloadStateCancelled;
                                  default:
                                      return YES;
                                  }
                              }]];
    return [filtered sortedArrayUsingComparator:^NSComparisonResult(MGDownloadJob *a, MGDownloadJob *b) {
        if (a.updatedAt == b.updatedAt)
            return NSOrderedSame;
        return a.updatedAt < b.updatedAt ? NSOrderedDescending : NSOrderedAscending;
    }];
}

- (MGDownloadJob *)jobWithID:(NSString *)jobID {
    return [self.scheduler jobWithID:jobID];
}

- (void)cancelJobID:(NSString *)jobID {
    [self.scheduler cancelJobID:jobID];
}
- (void)cancelItemID:(NSString *)itemID inJobID:(NSString *)jobID {
    [self.scheduler cancelItemID:itemID inJobID:jobID];
}
- (void)retryJobID:(NSString *)jobID {
    [self.scheduler retryJobID:jobID];
}
- (void)retryItemID:(NSString *)itemID inJobID:(NSString *)jobID {
    [self.scheduler retryItemID:itemID inJobID:jobID];
}
- (void)clearFinishedHistory {
    NSString *accountPK = MGPerAccountModeActive() ? [MGAccountManager currentAccountPK] : nil;
    [self.scheduler clearFinishedHistoryForAccountPK:accountPK];
}
- (void)removeJobID:(NSString *)jobID {
    [self.scheduler removeJobID:jobID];
}

- (BOOL)hasActiveJobWithHiddenPill {
    for (MGDownloadJob *job in [self.scheduler allJobs]) {
        if ([self.presenter jobIsActive:job]) {
            if ([self.presenter hasActiveJobWithoutPillForJobID:job.jobID]) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)reshowProgressPill {
    for (MGDownloadJob *job in [self.scheduler allJobs]) {
        if ([self.presenter jobIsActive:job]) {
            if ([self.presenter hasActiveJobWithoutPillForJobID:job.jobID]) {
                [self.presenter reshowPillForJob:job];
                break;
            }
        }
    }
}

- (void)confirmCancelForJobID:(NSString *)jobID {
    if (!jobID)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenterHost = topMostController();
        if (!presenterHost)
            return;

        NSUInteger activeCount = 0;
        for (MGDownloadJob *job in [self.scheduler allJobs]) {
            if ([self.presenter jobIsActive:job]) {
                activeCount++;
            }
        }

        NSMutableArray<MGIGAlertAction *> *actions = [NSMutableArray array];

        // Keep at the top, blue bold font
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_KEEP") style:MGIGAlertActionStyleCancel handler:nil]];

        if (activeCount > 1) {
            // Cancel current, still blue but not bold
            [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL_CURRENT")
                                                           style:MGIGAlertActionStyleDefault
                                                         handler:^{
                                                             [self cancelJobID:jobID];
                                                         }]];
            // Cancel all, red, not bold
            [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL_ALL")
                                                           style:MGIGAlertActionStyleDestructive
                                                         handler:^{
                                                             [self cancelAllActive];
                                                         }]];
        } else {
            // Cancel, red not bold
            [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                           style:MGIGAlertActionStyleDestructive
                                                         handler:^{
                                                             [self cancelJobID:jobID];
                                                         }]];
        }

        [MGIGAlertPresenter presentAlertFromViewController:presenterHost
                                                      title:MGL(@"DOWNLOADS_DOWNLOAD_SERVICE_CANCEL_DOWNLOAD_TEXT")
                                                    message:activeCount > 1 ? MGL(@"DOWNLOADS_DOWNLOAD_SERVICE_CANCEL_CURRENT_DOWNLOAD_ACTIVE_DOWNLOADS_CONFIRMATION_MESSAGE") : MGL(@"DOWNLOADS_DOWNLOAD_SERVICE_CANCEL_DOWNLOAD_CONFIRMATION_MESSAGE")
                                                    actions:actions];
    });
}

@end
