#import "MGStrings.h"
#import "MGAutoSave.h"

#import "../../Utils.h"
#import "../Downloads/MGDownloadHelpers.h"
#import "../Downloads/MGDownloadJob.h"
#import "../Downloads/MGDownloadService.h"
#import "../Downloads/MGDownloadTypes.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "../UI/MGNotificationCenter.h"

NSString *const kMGAutoSaveDestinationKey = @"downloads_autosave_destination";
NSString *const kMGAutoSaveVideoQualityKey = @"downloads_autosave_video_quality";
NSString *const kMGAutoSavePhotoQualityKey = @"downloads_autosave_photo_quality";
NSString *const kMGAutoSaveKeepHistoryKey = @"downloads_autosave_keep_history";

static NSMutableSet<NSString *> *MGAutoSaveNotificationIdentifiers(void) {
    static NSMutableSet<NSString *> *identifiers = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        identifiers = [NSMutableSet set];
    });
    return identifiers;
}

MGDownloadDestination MGAutoSaveDestination(void) {
    return [[MGUtils getStringPref:kMGAutoSaveDestinationKey] isEqualToString:@"photos"]
               ? MGDownloadDestinationPhotos
               : MGDownloadDestinationGallery;
}

void MGAutoSaveRegisterNotificationIdentifier(NSString *identifier) {
    if (identifier.length == 0)
        return;
    [MGAutoSaveNotificationIdentifiers() addObject:identifier];
}

#pragma mark - Session state

// Feedback is session-scoped: one "started" pill on the first save, one summary once
// every job has drained. All of this is touched only from the main thread -- submission
// runs from the story overlay's layoutSubviews, and the job watcher observes on the main
// queue -- so no locking.
static NSUInteger MGAutoSaveSessionSavedCount = 0;
static NSUInteger MGAutoSaveSessionFailedCount = 0;
static NSUInteger MGAutoSaveSessionPendingCount = 0;
static BOOL MGAutoSaveSessionStarted = NO;
static BOOL MGAutoSaveSessionEnded = NO;
// Bumped on every reset so an armed flush timeout belonging to a finished session
// can tell that it's stale and bow out.
static NSUInteger MGAutoSaveSessionGeneration = 0;
// Captured on the session's first submission rather than read at flush time, so
// changing the destination mid-session can't make the summary offer to open the
// place the items didn't go.
static MGDownloadDestination MGAutoSaveSessionDestination = MGDownloadDestinationGallery;

// A job that never reports a terminal state (dropped as a duplicate inside the quality
// manager, or lost to an app-level failure) would otherwise pin the summary forever.
static const NSTimeInterval kMGAutoSaveDrainTimeout = 30.0;

static void MGAutoSaveResetSession(void) {
    MGAutoSaveSessionSavedCount = 0;
    MGAutoSaveSessionFailedCount = 0;
    MGAutoSaveSessionPendingCount = 0;
    MGAutoSaveSessionStarted = NO;
    MGAutoSaveSessionEnded = NO;
    MGAutoSaveSessionDestination = MGDownloadDestinationGallery;
    MGAutoSaveSessionGeneration++;
}

static void MGAutoSaveFlushSummaryIfDrained(void) {
    if (!MGAutoSaveSessionEnded || MGAutoSaveSessionPendingCount > 0)
        return;

    NSUInteger saved = MGAutoSaveSessionSavedCount;
    NSUInteger failed = MGAutoSaveSessionFailedCount;
    BOOL toPhotos = MGAutoSaveSessionDestination == MGDownloadDestinationPhotos;
    MGAutoSaveResetSession();

    if (saved == 0 && failed == 0)
        return;

    NSString *title = saved == 1 ? MGL(@"AUTO_SAVE_AUTO_SAVE_AUTO_SAVED_ITEM_TEXT")
                                 : [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_AUTO_SAVED_VALUE_ITEMS_FORMAT"), (unsigned long)saved];
    NSString *subtitle = toPhotos ? MGL(@"AUTO_SAVE_AUTO_SAVE_TAP_OPEN_PHOTOS_TEXT") : MGL(@"AUTO_SAVE_AUTO_SAVE_TAP_OPEN_GALLERY_TEXT");
    if (failed > 0) {
        subtitle = failed == 1 ? MGL(@"AUTO_SAVE_AUTO_SAVE_ITEM_FAILED_TEXT") : [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_VALUE_ITEMS_FAILED_FORMAT"), (unsigned long)failed];
        if (saved == 0)
            title = MGL(@"AUTO_SAVE_AUTO_SAVE_AUTO_SAVE_FAILED_TEXT");
    }

    // Nothing landed, so there's nothing to go look at -- leave the pill inert.
    void (^onTap)(void) = nil;
    if (saved > 0) {
        onTap = toPhotos ? ^{
            [MGUtils openPhotosApp];
        }
                         : ^{
                               // Presents from the topmost controller and runs the Vault's Face ID /
                               // passcode gate itself, so this is safe from wherever the pill is tapped.
                               [MGGalleryViewController presentGallery];
                           };
    }

    MGNotifyTappable(kMGNotificationAutoSaveSummary, title, subtitle, toPhotos ? @"photo" : @"martygram_gallery",
                      saved > 0 ? MGNotificationToneSuccess : MGNotificationToneError, onTap);
}

static void MGAutoSaveNoteSubmission(NSString *notificationIdentifier, MGDownloadDestination destination) {
    // A save arriving after the session was declared over means a new session began
    // without the previous one draining (it timed out, or the viewer reopened fast).
    // Start clean rather than folding the two together.
    if (MGAutoSaveSessionEnded)
        MGAutoSaveResetSession();

    MGAutoSaveSessionPendingCount++;
    if (MGAutoSaveSessionStarted)
        return;
    MGAutoSaveSessionStarted = YES;
    MGAutoSaveSessionDestination = destination;

    MGNotify(notificationIdentifier, MGL(@"AUTO_SAVE_AUTO_SAVE_AUTO_SAVE_STARTED_TEXT"),
              [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_SAVING_VALUE_FORMAT"), MGDownloadDestinationDisplayName(destination)],
              @"info_filled", MGNotificationToneInfo);
}

#pragma mark - Submission

BOOL MGAutoSaveSubmitMedia(id media,
                            MGActionButtonSource source,
                            NSString *username,
                            NSString *notificationIdentifier) {
    if (!media)
        return NO;

    NSURL *photoURL = nil;
    NSURL *videoURL = nil;
    MGGallerySaveMetadata *metadata = nil;
    if (!MGResolveGalleryDownloadForMedia(media, source, username, &photoURL, &videoURL, &metadata))
        return NO;
    metadata.isAutoSave = YES;

    BOOL isVideo = (videoURL != nil);
    NSString *quality = [MGUtils getStringPref:(isVideo ? kMGAutoSaveVideoQualityKey : kMGAutoSavePhotoQualityKey)];
    if (quality.length == 0)
        quality = isVideo ? @"high_ignore_dash" : @"high";

    MGDownloadSourceSurface surface = [MGDownloadHelpers sourceSurfaceForActionButtonSource:source];
    MGDownloadDestination destination = MGAutoSaveDestination();
    MGAutoSaveNoteSubmission(notificationIdentifier, destination);

    // The quality manager owns DASH resolution + muxing -- skipping it is what made
    // auto-saved videos land as raw DASH artifacts instead of playable files.
    if ([MGMediaQualityManager handleDownloadDestination:destination
                                               identifier:notificationIdentifier
                                                presenter:nil
                                               sourceView:nil
                                              mediaObject:media
                                                 photoURL:photoURL
                                                 videoURL:videoURL
                                          galleryMetadata:metadata
                                             showProgress:NO
                                            sourceSurface:surface
                                          qualityOverride:quality]) {
        return YES;
    }

    // The manager declines when it can't analyze the media into any option. The
    // resolved URL is still downloadable, so fall back to a plain quiet submission.
    NSURL *url = videoURL ?: photoURL;
    NSString *extension = url.pathExtension.length > 0 ? url.pathExtension : (isVideo ? @"mp4" : @"jpg");
    [MGDownloadHelpers submitRemoteURL:url
                              extension:extension
                            destination:destination
                               metadata:metadata
                         notificationID:notificationIdentifier
                              presenter:nil
                             anchorView:nil
                          sourceSurface:surface
                           showProgress:NO];
    return YES;
}

#pragma mark - Job watcher

// A job can report a terminal state more than once (the scheduler posts per item
// change), so remember the ones already handled to avoid double-counting the summary
// and double-posting the pill.
static NSMutableSet<NSString *> *MGAutoSaveHandledJobIDs(void) {
    static NSMutableSet<NSString *> *jobIDs = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        jobIDs = [NSMutableSet set];
    });
    return jobIDs;
}

static void MGAutoSaveHandleFinishedJob(MGDownloadJob *job) {
    NSString *identifier = job.request.notificationIdentifier;
    if (identifier.length == 0 || ![MGAutoSaveNotificationIdentifiers() containsObject:identifier])
        return;

    if (job.jobID.length == 0 || [MGAutoSaveHandledJobIDs() containsObject:job.jobID])
        return;
    [MGAutoSaveHandledJobIDs() addObject:job.jobID];

    // Terminal means fully saved, merge included: a DASH item runs FFmpeg inside the
    // job and only then reaches Succeeded. That's what makes the drained count honest.
    if (MGAutoSaveSessionPendingCount > 0)
        MGAutoSaveSessionPendingCount--;

    if (job.state == MGDownloadStateSucceeded) {
        MGAutoSaveSessionSavedCount++;
        // Auto-saves are background noise in the Downloads list, so they're pruned
        // unless the user opts to keep them.
        if (![MGUtils getBoolPref:kMGAutoSaveKeepHistoryKey]) {
            [[MGDownloadService shared] removeJobID:job.jobID];
        }
    } else {
        MGAutoSaveSessionFailedCount++;
        MGLog(@"General", @"[MartyGram AutoSave] Download did not succeed jobID=%@ state=%ld", job.jobID, (long)job.state);
    }

    // The viewer is usually already dismissed by the time a merge lands, so this --
    // not the dismissal -- is what normally posts the summary.
    MGAutoSaveFlushSummaryIfDrained();
}

void MGAutoSaveStartWatching(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:MGDownloadJobDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
                                                          MGDownloadJob *snapshot = note.userInfo[MGDownloadNotificationSnapshotKey];
                                                          if (!snapshot || !MGDownloadStateIsTerminal(snapshot.state))
                                                              return;
                                                          MGAutoSaveHandleFinishedJob(snapshot);
                                                      }];
    });
}

void MGAutoSaveSessionDidEnd(void) {
    if (!MGAutoSaveSessionStarted || MGAutoSaveSessionEnded)
        return;
    MGAutoSaveSessionEnded = YES;

    if (MGAutoSaveSessionPendingCount == 0) {
        MGAutoSaveFlushSummaryIfDrained();
        return;
    }

    // The summary is deliberately withheld until everything lands, which can be a while
    // after dismissal when High quality is muxing DASH video and audio. Say so, rather
    // than leaving the viewer thinking nothing happened.
    NSUInteger pending = MGAutoSaveSessionPendingCount;
    MGNotify(kMGNotificationAutoSavePending, MGL(@"AUTO_SAVE_AUTO_SAVE_AUTO_SAVE_STILL_WORKING_TEXT"),
              pending == 1 ? MGL(@"AUTO_SAVE_AUTO_SAVE_ITEM_BEING_PROCESSED_TEXT")
                           : [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_VALUE_ITEMS_BEING_PROCESSED_FORMAT"), (unsigned long)pending],
              @"history", MGNotificationToneInfo);

    // Still downloading or merging. The watcher posts the summary the moment the last
    // job lands; this only catches jobs that never report back at all.
    NSUInteger generation = MGAutoSaveSessionGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGAutoSaveDrainTimeout * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       if (generation != MGAutoSaveSessionGeneration)
                           return;
                       MGLog(@"General", @"[MartyGram AutoSave] Drain timed out with %lu job(s) outstanding",
                              (unsigned long)MGAutoSaveSessionPendingCount);
                       MGAutoSaveSessionPendingCount = 0;
                       MGAutoSaveFlushSummaryIfDrained();
                   });
}
