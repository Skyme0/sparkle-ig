#import <UIKit/UIKit.h>

#import "MGMediaItem.h"  // for MGMediaItemType

@class MGGalleryFile, MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGFullScreenPlaybackSource) {
    MGFullScreenPlaybackSourceUnknown = 0,
    MGFullScreenPlaybackSourceFeed = 1,
    MGFullScreenPlaybackSourceReels = 2,
    MGFullScreenPlaybackSourceStories = 3,
    MGFullScreenPlaybackSourceDirect = 4,
    MGFullScreenPlaybackSourceProfile = 5,
    MGFullScreenPlaybackSourceInstants = 6,
};

typedef void (^MGMediaPreviewPlaybackBlock)(void);

@protocol MGFullScreenMediaPlayerDelegate <NSObject>
@optional
- (void)fullScreenMediaPlayerDidDismiss;
- (void)fullScreenMediaPlayerDidDeleteFileAtIndex:(NSInteger)index;
@end

@interface MGFullScreenMediaPlayer : UIViewController

@property (nonatomic, assign) BOOL isFromGallery;
@property (nonatomic, weak, nullable) id<MGFullScreenMediaPlayerDelegate> delegate;

/// Silences the preview for a screen pushed over this player (a post or profile),
/// remembering that the pause was ours.
- (void)pauseForNavigationAway;
/// Resumes what -pauseForNavigationAway paused, once that screen is closed. Needed
/// because the player is presented *over*, never replaced, so it receives no
/// appearance callbacks for the trip.
- (void)resumeAfterNavigationBack;

- (void)playItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
    fromViewController:(UIViewController *)presenter;

+ (void)showFileURL:(NSURL *)fileURL;
+ (void)showFileURL:(NSURL *)fileURL metadata:(nullable MGGallerySaveMetadata *)metadata;
+ (void)showFileURL:(NSURL *)fileURL fromGallery:(BOOL)fromGallery;

/// Bare, read-only preview of a local file: media + close + zoom only, no action toolbar and no
/// metadata (so nothing attempts remote resolution). Used by the Files-import queue.
///
/// The media type is required rather than sniffed from the extension, because the extension can lie:
/// a Regram vault stores audio inside an `.mp4` container, which would otherwise open as a black
/// "video" showing AVPlayer's generic QuickTime placeholder instead of the audio artwork overlay.
+ (void)showLocalFilePreview:(NSURL *)fileURL mediaType:(MGMediaItemType)mediaType;

+ (void)showGalleryFiles:(NSArray<MGGalleryFile *> *)files
         startingAtIndex:(NSInteger)index
      fromViewController:(UIViewController *)presenter;

+ (void)showPhotoURLs:(NSArray<NSURL *> *)urls initialIndex:(NSInteger)index;
+ (void)showPhotoURLs:(NSArray<NSURL *> *)urls initialIndex:(NSInteger)index metadata:(nullable MGGallerySaveMetadata *)metadata;

/// Ordered carousel / album: images and videos as `MGMediaItem` (matches gallery `playItems` behavior).
+ (void)showMediaItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
              metadata:(nullable MGGallerySaveMetadata *)metadata;
+ (void)showMediaItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
              metadata:(nullable MGGallerySaveMetadata *)metadata
        playbackSource:(MGFullScreenPlaybackSource)playbackSource
            sourceView:(nullable UIView *)sourceView
            controller:(nullable UIViewController *)controller
         pausePlayback:(nullable MGMediaPreviewPlaybackBlock)pausePlayback
        resumePlayback:(nullable MGMediaPreviewPlaybackBlock)resumePlayback;

+ (void)showImage:(UIImage *)image;
+ (void)showImage:(UIImage *)image metadata:(nullable MGGallerySaveMetadata *)metadata;
+ (void)showImage:(UIImage *)image
          metadata:(nullable MGGallerySaveMetadata *)metadata
    playbackSource:(MGFullScreenPlaybackSource)playbackSource
        sourceView:(nullable UIView *)sourceView
        controller:(nullable UIViewController *)controller
     pausePlayback:(nullable MGMediaPreviewPlaybackBlock)pausePlayback
    resumePlayback:(nullable MGMediaPreviewPlaybackBlock)resumePlayback;
+ (void)showRemoteImageURL:(NSURL *)url;
+ (void)showRemoteImageURL:(NSURL *)url metadata:(nullable MGGallerySaveMetadata *)metadata;
+ (void)showRemoteImageURL:(NSURL *)url
                  metadata:(nullable MGGallerySaveMetadata *)metadata
            playbackSource:(MGFullScreenPlaybackSource)playbackSource
                sourceView:(nullable UIView *)sourceView
                controller:(nullable UIViewController *)controller
             pausePlayback:(nullable MGMediaPreviewPlaybackBlock)pausePlayback
            resumePlayback:(nullable MGMediaPreviewPlaybackBlock)resumePlayback;
/// Profile / avatar long-press: sets Gallery source + optional username for “Save to Gallery”.
+ (void)showRemoteImageURL:(NSURL *)url profileUsername:(nullable NSString *)username;
/// Read-only preview without bottom action toolbar (used by options sheet).
+ (void)showRemoteImageURLPreview:(NSURL *)url;

@end

NS_ASSUME_NONNULL_END
