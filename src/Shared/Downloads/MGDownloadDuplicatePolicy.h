#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "MGDownloadRequest.h"
#import "MGDownloadTypes.h"

NS_ASSUME_NONNULL_BEGIN

@class MGGallerySaveMetadata;

typedef NS_ENUM(NSInteger, MGDownloadDuplicateDestination) {
    MGDownloadDuplicateDestinationGallery = 1,
    MGDownloadDuplicateDestinationPhotos = 2,
};

typedef NS_ENUM(NSInteger, MGDownloadPreflightResult) {
    MGDownloadPreflightContinue = 0,
    MGDownloadPreflightSkipSucceeded,
    MGDownloadPreflightCancelled,
};

typedef void (^MGDownloadPreflightCompletion)(MGDownloadPreflightResult result);

@interface MGDownloadDuplicatePolicy : NSObject

- (BOOL)duplicateDestinationFor:(MGDownloadDestination)destination
                       outValue:(MGDownloadDuplicateDestination *)outValue;
- (NSInteger)mediaTypeForKind:(MGDownloadMediaKind)kind;

- (void)runPreflightForRequest:(MGDownloadRequest *)request
                     presenter:(nullable UIViewController *)presenter
                    completion:(MGDownloadPreflightCompletion)completion;

// Low-level duplicate detection and ledger management
+ (BOOL)hasDuplicateForDestination:(MGDownloadDuplicateDestination)destination
                          metadata:(nullable MGGallerySaveMetadata *)metadata
                         mediaType:(NSInteger)mediaType;

/// Unconditional "has this media already been saved to `destination`?" check --
/// the Gallery's own records for Gallery, the Photos save ledger for Photos.
/// Any other destination has nothing durable to check and answers NO.
///
/// Unlike `hasDuplicateForDestination:`, this ignores the user-facing
/// detect-duplicates preference. Auto-save needs a guard that holds across
/// launches regardless of that setting, since its session set only dedupes
/// within a single viewer session.
+ (BOOL)destinationContainsMediaForMetadata:(nullable MGGallerySaveMetadata *)metadata
                                  mediaType:(NSInteger)mediaType
                                destination:(MGDownloadDestination)destination;

+ (void)recordPhotosSaveWithMetadata:(nullable MGGallerySaveMetadata *)metadata
                           mediaType:(NSInteger)mediaType
                assetLocalIdentifier:(nullable NSString *)assetLocalIdentifier;

@end

NS_ASSUME_NONNULL_END
