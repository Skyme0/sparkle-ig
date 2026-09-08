#import "MGStrings.h"
#import "MGDownloadDuplicatePolicy.h"

#import <Photos/Photos.h>

#import "../../Utils.h"
#import "../Gallery/MGGalleryCoreDataStack.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryHiddenSources.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../UI/MGIGAlertPresenter.h"

// Constants
static NSString *const kMGPhotosSaveLedgerKey = @"general_detect_duplicate_photos_ledger_v2";
static NSUInteger const kMGPhotosSaveLedgerLimit = 2000;

// Internal decision enums for alerts
typedef NS_ENUM(NSInteger, MGDownloadDuplicateDecision) {
    MGDownloadDuplicateDecisionDownloadAgain = 1,
    MGDownloadDuplicateDecisionDeleteExistingAndDownloadAgain = 2,
    MGDownloadDuplicateDecisionCancel = 3,
};

typedef NS_ENUM(NSInteger, MGDownloadBulkDuplicateDecision) {
    MGDownloadBulkDuplicateDecisionSkipExisting = 1,
    MGDownloadBulkDuplicateDecisionDownloadAllAnyway,
    MGDownloadBulkDuplicateDecisionCancel,
};

// Helper functions
static NSString *MGNormalizedMediaURLString(NSString *string) {
    NSURLComponents *components = [NSURLComponents componentsWithString:string];
    if (!components)
        return string;
    components.query = nil;
    components.fragment = nil;
    return components.string ?: string;
}

static NSString *MGDuplicateKey(MGGallerySaveMetadata *metadata, NSInteger mediaType) {
    if (!metadata)
        return nil;
    NSString *identity = nil;
    if (metadata.sourceMediaPK.length > 0) {
        identity = [@"pk:" stringByAppendingString:metadata.sourceMediaPK];
        // Differentiate carousel slides by their img_index
        if (metadata.sourceMediaURLString.length > 0) {
            NSURLComponents *components = [NSURLComponents componentsWithString:metadata.sourceMediaURLString];
            for (NSURLQueryItem *item in components.queryItems) {
                if ([item.name isEqualToString:@"img_index"] && item.value.length > 0) {
                    identity = [identity stringByAppendingFormat:@"|idx:%@", item.value];
                    break;
                }
            }
        }
    } else if (metadata.sourceMediaURLString.length > 0) {
        identity = [@"url:" stringByAppendingString:MGNormalizedMediaURLString(metadata.sourceMediaURLString)];
    }
    if (identity.length == 0)
        return nil;
    return [NSString stringWithFormat:@"%ld|%@", (long)mediaType, identity];
}

static NSString *MGDuplicateMessageFormat(NSInteger mediaType) {
    switch (mediaType) {
    case MGGalleryMediaTypeVideo:
        return MGL(@"DOWNLOADS_DUPLICATE_VIDEO_DESTINATION_FORMAT");
    case MGGalleryMediaTypeAudio:
        return MGL(@"DOWNLOADS_DUPLICATE_AUDIO_DESTINATION_FORMAT");
    case MGGalleryMediaTypeImage:
    default:
        return MGL(@"DOWNLOADS_DUPLICATE_PHOTO_DESTINATION_FORMAT");
    }
}

static NSString *MGDestinationLabel(MGDownloadDuplicateDestination destination) {
    return destination == MGDownloadDuplicateDestinationPhotos ? MGL(@"DOWNLOADS_DOWNLOAD_DUPLICATE_POLICY_PHOTOS_TEXT") : MGL(@"GALLERY_TITLE");
}

static MGGalleryFile *MGExistingGalleryFile(MGGallerySaveMetadata *metadata, NSInteger mediaType) {
    NSString *key = MGDuplicateKey(metadata, mediaType);
    if (key.length == 0)
        return nil;
    __block MGGalleryFile *match = nil;
    NSManagedObjectContext *context = [MGGalleryCoreDataStack shared].viewContext;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
        // Narrow to the same sourceMediaPK when we have one. A row with a different
        // (or empty) sourceMediaPK can never produce a "pk:"-based key equal to this
        // one, so this is equivalent to scanning every row of the media type — but it
        // avoids fetching the whole table and stat-ing each file, which is what made
        // auto-save stutter the story viewer on large galleries.
        NSPredicate *predicate = nil;
        if (metadata.sourceMediaPK.length > 0) {
            predicate = [NSPredicate predicateWithFormat:@"mediaType == %d AND sourceMediaPK == %@",
                                                         (int)mediaType, metadata.sourceMediaPK];
        } else {
            predicate = [NSPredicate predicateWithFormat:@"mediaType == %d", (int)mediaType];
        }
        // "Already in the Gallery" has to mean the Gallery the user can actually see.
        // With per-account filtering on, another account's copy is invisible to them, so
        // counting it as a duplicate would silently make the media unsavable.
        NSPredicate *accountScope = MGGalleryAccountScopePredicate();
        if (accountScope)
            predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[ predicate, accountScope ]];
        request.predicate = predicate;
        NSArray<MGGalleryFile *> *files = [context executeFetchRequest:request error:nil] ?: @[];
        for (MGGalleryFile *file in files) {
            MGGallerySaveMetadata *stored = [[MGGallerySaveMetadata alloc] init];
            stored.sourceMediaPK = file.sourceMediaPK;
            stored.sourceMediaURLString = file.sourceMediaURLString;
            if ([MGDuplicateKey(stored, mediaType) isEqualToString:key] && [file fileExists]) {
                match = file;
                break;
            }
        }
    }];
    return match;
}

static NSMutableDictionary<NSString *, NSString *> *MGPhotosSaveLedger(void) {
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGPhotosSaveLedgerKey];
    return [saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
}

static void MGPhotosSaveLedgerRemoveKey(NSString *key) {
    if (key.length == 0)
        return;
    @synchronized([MGDownloadDuplicatePolicy class]) {
        NSMutableDictionary<NSString *, NSString *> *ledger = MGPhotosSaveLedger();
        if (!ledger[key])
            return;
        [ledger removeObjectForKey:key];
        [[NSUserDefaults standardUserDefaults] setObject:ledger forKey:kMGPhotosSaveLedgerKey];
    }
}

// The Photos counterpart of the Gallery branch's `fileExists`: a ledger entry only
// counts while the asset it points at is still in the library, so deleting the photo in
// Photos lets it be saved again instead of being skipped forever.
static BOOL MGPhotosLedgerEntryIsLive(NSString *key, NSString *localIdentifier) {
    if (localIdentifier.length == 0)
        return NO;
    // Verifying means *reading* the library, which add-only and limited access don't
    // allow -- a fetch there comes back empty even for assets we did save, which would
    // read as "deleted" and re-save every item on every view. Without read access the
    // ledger is the only evidence there is, so trust it.
    if ([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite] != PHAuthorizationStatusAuthorized)
        return YES;

    if ([PHAsset fetchAssetsWithLocalIdentifiers:@[ localIdentifier ] options:nil].count > 0)
        return YES;

    MGPhotosSaveLedgerRemoveKey(key);
    return NO;
}

static BOOL MGHasDuplicate(MGDownloadDuplicateDestination destination, MGGallerySaveMetadata *metadata, NSInteger mediaType) {
    NSString *key = MGDuplicateKey(metadata, mediaType);
    if (key.length == 0)
        return NO;
    if (destination == MGDownloadDuplicateDestinationPhotos) {
        return MGPhotosLedgerEntryIsLive(key, MGPhotosSaveLedger()[key]);
    }
    return MGExistingGalleryFile(metadata, mediaType) != nil;
}

static BOOL MGPresentSingleDuplicateAlert(MGDownloadDuplicateDestination destination,
                                           MGGallerySaveMetadata *metadata,
                                           NSInteger mediaType,
                                           UIViewController *presenter,
                                           void (^continuation)(MGDownloadDuplicateDecision)) {
    if (!MGHasDuplicate(destination, metadata, mediaType))
        return NO;
    NSString *message = [NSString stringWithFormat:MGDuplicateMessageFormat(mediaType),
                                                   MGDestinationLabel(destination)];
    [MGIGAlertPresenter presentAlertFromViewController:presenter
                                                  title:MGL(@"DOWNLOADS_DOWNLOAD_DUPLICATE_POLICY_DUPLICATE_DOWNLOAD_DETECTED_TEXT")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DOWNLOAD_ANYWAY")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  if (continuation)
                                                                                      continuation(MGDownloadDuplicateDecisionDownloadAgain);
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DELETE_EXISTING_DOWNLOAD")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  if (continuation)
                                                                                      continuation(MGDownloadDuplicateDecisionDeleteExistingAndDownloadAgain);
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:^{
                                                                                  if (continuation)
                                                                                      continuation(MGDownloadDuplicateDecisionCancel);
                                                                              }],
                                                ]];
    return YES;
}

static BOOL MGPresentBulkDuplicateAlert(NSUInteger duplicateCount,
                                         NSUInteger totalCount,
                                         UIViewController *presenter,
                                         void (^continuation)(MGDownloadBulkDuplicateDecision)) {
    if (duplicateCount == 0 || !continuation)
        return NO;
    NSString *message = [NSString stringWithFormat:MGL(@"DOWNLOADS_DUPLICATE_SELECTION_SUMMARY_FORMAT"),
                                                   MGLP(@"COMMON_ITEM_COUNT", (NSInteger)duplicateCount),
                                                   MGLP(@"COMMON_ITEM_COUNT", (NSInteger)totalCount)];
    [MGIGAlertPresenter presentAlertFromViewController:presenter ?: topMostController()
                                                  title:MGL(@"DOWNLOADS_DOWNLOAD_DUPLICATE_POLICY_DUPLICATE_DOWNLOADS_TEXT")
                                                message:message
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SKIP_EXISTING")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  continuation(MGDownloadBulkDuplicateDecisionSkipExisting);
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_DOWNLOAD_ALL_ANYWAY")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:^{
                                                                                  continuation(MGDownloadBulkDuplicateDecisionDownloadAllAnyway);
                                                                              }],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                style:MGIGAlertActionStyleCancel
                                                                              handler:^{
                                                                                  continuation(MGDownloadBulkDuplicateDecisionCancel);
                                                                              }],
                                                ]];
    return YES;
}

static void MGDeleteExistingDuplicate(MGDownloadDuplicateDestination destination,
                                       MGGallerySaveMetadata *metadata,
                                       NSInteger mediaType,
                                       void (^completion)(BOOL, NSError *)) {
    if (destination == MGDownloadDuplicateDestinationGallery) {
        MGGalleryFile *file = MGExistingGalleryFile(metadata, mediaType);
        NSError *error = nil;
        BOOL success = !file || [file removeWithError:&error];
        if (completion)
            completion(success, error);
        return;
    }
    NSString *key = MGDuplicateKey(metadata, mediaType);
    NSMutableDictionary<NSString *, NSString *> *ledger = MGPhotosSaveLedger();
    NSString *localIdentifier = ledger[key];
    PHFetchResult<PHAsset *> *assets = localIdentifier.length > 0
                                           ? [PHAsset fetchAssetsWithLocalIdentifiers:@[ localIdentifier ] options:nil]
                                           : nil;
    if (assets.count == 0) {
        [ledger removeObjectForKey:key];
        [[NSUserDefaults standardUserDefaults] setObject:ledger forKey:kMGPhotosSaveLedgerKey];
        if (completion)
            completion(YES, nil);
        return;
    }
    [[PHPhotoLibrary sharedPhotoLibrary]
        performChanges:^{
            [PHAssetChangeRequest deleteAssets:assets];
        }
        completionHandler:^(BOOL success, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (success) {
                    NSMutableDictionary<NSString *, NSString *> *updatedLedger = MGPhotosSaveLedger();
                    [updatedLedger removeObjectForKey:key];
                    [[NSUserDefaults standardUserDefaults] setObject:updatedLedger forKey:kMGPhotosSaveLedgerKey];
                }
                if (completion)
                    completion(success, error);
            });
        }];
}
@implementation MGDownloadDuplicatePolicy

- (BOOL)duplicateDetectionEnabled {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:kMGDownloadDetectDuplicatesKey])
        return NO;
    return YES;
}

- (BOOL)duplicateDestinationFor:(MGDownloadDestination)destination outValue:(MGDownloadDuplicateDestination *)outValue {
    switch (destination) {
    case MGDownloadDestinationPhotos:
        if (outValue)
            *outValue = MGDownloadDuplicateDestinationPhotos;
        return YES;
    case MGDownloadDestinationGallery:
        if (outValue)
            *outValue = MGDownloadDuplicateDestinationGallery;
        return YES;
    default:
        return NO;
    }
}

- (NSInteger)mediaTypeForKind:(MGDownloadMediaKind)kind {
    switch (kind) {
    case MGDownloadMediaKindVideo:
        return MGGalleryMediaTypeVideo;
    case MGDownloadMediaKindAudio:
        return MGGalleryMediaTypeAudio;
    case MGDownloadMediaKindImage:
        return MGGalleryMediaTypeImage;
    default:
        return MGGalleryMediaTypeImage;
    }
}

- (NSUInteger)duplicateCountForRequest:(MGDownloadRequest *)request destination:(MGDownloadDuplicateDestination)dest {
    NSUInteger duplicateCount = 0;
    for (MGDownloadItemRequest *item in request.items) {
        MGGallerySaveMetadata *metadata = item.metadata ?: request.metadata;
        if (MGHasDuplicate(dest, metadata, [self mediaTypeForKind:item.mediaKind])) {
            duplicateCount++;
        }
    }
    return duplicateCount;
}

- (void)runPreflightForRequest:(MGDownloadRequest *)request
                     presenter:(UIViewController *)presenter
                    completion:(MGDownloadPreflightCompletion)completion {
    if (![self duplicateDetectionEnabled]) {
        completion(MGDownloadPreflightContinue);
        return;
    }
    if (request.destination != MGDownloadDestinationPhotos && request.destination != MGDownloadDestinationGallery) {
        completion(MGDownloadPreflightContinue);
        return;
    }
    if (request.duplicatePolicy == MGDownloadDuplicatePolicyAlwaysDownload) {
        completion(MGDownloadPreflightContinue);
        return;
    }
    if (request.duplicatePolicy == MGDownloadDuplicatePolicySkipExisting) {
        completion(MGDownloadPreflightSkipSucceeded);
        return;
    }

    MGDownloadDuplicateDestination dest = MGDownloadDuplicateDestinationGallery;
    if (![self duplicateDestinationFor:request.destination outValue:&dest]) {
        completion(MGDownloadPreflightContinue);
        return;
    }
    if (request.items.count == 1) {
        MGDownloadItemRequest *item = request.items.firstObject;
        MGGallerySaveMetadata *metadata = item.metadata ?: request.metadata;
        BOOL presented = MGPresentSingleDuplicateAlert(dest, metadata, [self mediaTypeForKind:item.mediaKind],
                                                        presenter ?: topMostController(),
                                                        ^(MGDownloadDuplicateDecision decision) {
                                                            if (decision == MGDownloadDuplicateDecisionCancel) {
                                                                completion(MGDownloadPreflightCancelled);
                                                                return;
                                                            }
                                                            if (decision == MGDownloadDuplicateDecisionDeleteExistingAndDownloadAgain) {
                                                                MGDeleteExistingDuplicate(dest, metadata, [self mediaTypeForKind:item.mediaKind],
                                                                                           ^(BOOL success, NSError *error) {
                                                                                               (void)error;
                                                                                               if (success)
                                                                                                   completion(MGDownloadPreflightContinue);
                                                                                               else
                                                                                                   completion(MGDownloadPreflightCancelled);
                                                                                           });
                                                            } else {
                                                                completion(MGDownloadPreflightContinue);
                                                            }
                                                        });
        if (!presented)
            completion(MGDownloadPreflightContinue);
        return;
    }

    NSUInteger duplicateCount = [self duplicateCountForRequest:request destination:dest];
    if (duplicateCount == 0) {
        completion(MGDownloadPreflightContinue);
        return;
    }

    BOOL presented = MGPresentBulkDuplicateAlert(duplicateCount, request.items.count,
                                                  presenter ?: topMostController(),
                                                  ^(MGDownloadBulkDuplicateDecision decision) {
                                                      switch (decision) {
                                                      case MGDownloadBulkDuplicateDecisionSkipExisting:
                                                          completion(MGDownloadPreflightSkipSucceeded);
                                                          break;
                                                      case MGDownloadBulkDuplicateDecisionDownloadAllAnyway:
                                                          completion(MGDownloadPreflightContinue);
                                                          break;
                                                      case MGDownloadBulkDuplicateDecisionCancel:
                                                      default:
                                                          completion(MGDownloadPreflightCancelled);
                                                          break;
                                                      }
                                                  });
    if (!presented)
        completion(MGDownloadPreflightContinue);
}

#pragma mark - Public Utilities

+ (BOOL)hasDuplicateForDestination:(MGDownloadDuplicateDestination)destination
                          metadata:(MGGallerySaveMetadata *)metadata
                         mediaType:(NSInteger)mediaType {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:kMGDownloadDetectDuplicatesKey])
        return NO;
    return MGHasDuplicate(destination, metadata, mediaType);
}

+ (BOOL)destinationContainsMediaForMetadata:(MGGallerySaveMetadata *)metadata
                                  mediaType:(NSInteger)mediaType
                                destination:(MGDownloadDestination)destination {
    switch (destination) {
    case MGDownloadDestinationPhotos:
        return MGHasDuplicate(MGDownloadDuplicateDestinationPhotos, metadata, mediaType);
    case MGDownloadDestinationGallery:
        return MGHasDuplicate(MGDownloadDuplicateDestinationGallery, metadata, mediaType);
    default:
        return NO;
    }
}

+ (void)recordPhotosSaveWithMetadata:(MGGallerySaveMetadata *)metadata
                           mediaType:(NSInteger)mediaType
                assetLocalIdentifier:(NSString *)assetLocalIdentifier {
    NSString *key = MGDuplicateKey(metadata, mediaType);
    if (key.length == 0 || assetLocalIdentifier.length == 0)
        return;
    @synchronized(self) {
        NSMutableDictionary<NSString *, NSString *> *ledger = MGPhotosSaveLedger();
        ledger[key] = assetLocalIdentifier;
        if (ledger.count > kMGPhotosSaveLedgerLimit) {
            NSArray<NSString *> *keys = ledger.allKeys;
            NSUInteger removeCount = ledger.count - kMGPhotosSaveLedgerLimit;
            [ledger removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(0, removeCount)]];
        }
        [[NSUserDefaults standardUserDefaults] setObject:ledger forKey:kMGPhotosSaveLedgerKey];
    }
}

@end
