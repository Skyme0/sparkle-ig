#import "MGFullScreenImageViewController.h"
#import <AVKit/AVKit.h>
#import <UIKit/UIKit.h>

@class MGMediaItem;

NS_ASSUME_NONNULL_BEGIN

@interface MGFullScreenVideoViewController : UIViewController

@property (nonatomic, strong, readonly) MGMediaItem *mediaItem;
@property (nonatomic, weak) id<MGFullScreenContentDelegate> delegate;
@property (nonatomic, strong, readonly, nullable) UIView *contentOverlayView;
@property (nonatomic, readonly) BOOL isZoomed;

- (instancetype)initWithMediaItem:(MGMediaItem *)item;
- (void)preloadContent;
- (void)prepareForDisplay;
/// Rebuilds the AVPlayer from `url`, discarding the currently-loaded asset. Used
/// after an in-place Gallery Replace, where the media on disk changed but the
/// live player still holds the old asset.
- (void)reloadWithFileURL:(NSURL *)url;
- (void)cleanup;
- (void)resetZoomIfNeeded;
- (void)setPlayerControlOverlayInsets:(UIEdgeInsets)insets animated:(BOOL)animated;
- (void)applyMediaContentInsets:(UIEdgeInsets)insets;
- (void)play;
- (void)pause;

@end

NS_ASSUME_NONNULL_END
