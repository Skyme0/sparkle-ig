#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

/// Orchestrates the action-button / long-press "Edit & Save" flow for a still
/// photo: fetches the image to a temp file (photos have no DASH quality choice,
/// so it's a plain GET), presents the shared photo editor with a destination
/// menu (Photos / Gallery / Share / Copy), then routes the edited image through
/// `MGTrimSaveCoordinator`.
@interface MGPhotoEditEntry : NSObject

+ (void)beginEditAndSaveForMediaObject:(nullable id)mediaObject
                              photoURL:(nullable NSURL *)photoURL
                              metadata:(nullable MGGallerySaveMetadata *)metadata
                             presenter:(UIViewController *)presenter;

@end

NS_ASSUME_NONNULL_END
