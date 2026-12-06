#import "MGStrings.h"
#import <AVFoundation/AVFoundation.h>
#import <Photos/Photos.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <UIKit/UIKit.h>

#import "../../AssetUtils.h"
#import "../../Networking/MGInstagramAPI.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonCore.h"
#import "../ActionButton/MGActionDescriptor.h"
#import "../ActionButton/MGBulkMediaSelectionViewController.h"
#import "../Audio/MGAudioDownloadCoordinator.h"
#import "../Audio/MGAudioItem.h"
#import "../Downloads/MGDownloadHelpers.h"
#import "../Downloads/MGExportFileNaming.h"
#import "../Gallery/MGGalleryCoreDataStack.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryManager.h"
#import "../Gallery/MGGalleryOriginController.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "../MediaTrim/MGTrimConfiguration.h"
#import "../MediaTrim/MGTrimEditorViewController.h"
#import "../MediaTrim/MGTrimEntry.h"
#import "../MediaTrim/MGTrimResult.h"
#import "../MediaTrim/MGTrimSaveCoordinator.h"
#import "../PhotoEdit/MGPhotoEditEntry.h"
#import "../PhotoEdit/MGPhotoEditorViewController.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGNotificationCenter.h"
#import "MGFullScreenImageViewController.h"
#import "MGFullScreenMediaPlayer.h"
#import "MGFullScreenVideoViewController.h"
#import "MGMediaCacheManager.h"
#import "MGMediaItem.h"
#import "MGMediaPreviewInfoOverlay.h"

static CGFloat const kDismissAxisLockSlop = 20.0;
static CGFloat const kDismissDistanceRatio = 50.0 / 667.0;
static CGFloat const kDismissMaximumDuration = 0.45;
static CGFloat const kDismissReturnVelocityAnimationRatio = 0.00007;
static CGFloat const kDismissMinimumVelocity = 1.0;
static CGFloat const kDismissMinimumDuration = 0.12;
static CGFloat const kDismissFinalBackdropAlpha = 0.1;
static NSTimeInterval const kPresentationFadeDuration = 0.22;
static NSTimeInterval const kDismissFadeDuration = 0.18;

// Absolute medium-style date ("8 Jul 2026") for the preview metadata overlay.
static NSString *MGPreviewMediumDateString(NSDate *date) {
    return [MGUtils mg_formattedDate:date includingYear:YES];
}
static UIImage *MGGalleryPreviewMenuIcon(NSString *resourceName) {
    // menuIconNamed: avoids the UIGraphicsImageRenderer downscale that iOS 16's
    // UIMenu renders blank for vector-backed (.svg) glyphs. See MGAssetUtils.
    return [MGAssetUtils menuIconNamed:(resourceName.length > 0 ? resourceName : @"more")];
}

static MGActionButtonSource MGActionButtonSourceForPlaybackSource(
    MGFullScreenPlaybackSource playbackSource) {
    switch (playbackSource) {
    case MGFullScreenPlaybackSourceFeed:
        return MGActionButtonSourceFeed;
    case MGFullScreenPlaybackSourceReels:
        return MGActionButtonSourceReels;
    case MGFullScreenPlaybackSourceStories:
        return MGActionButtonSourceStories;
    case MGFullScreenPlaybackSourceDirect:
        return MGActionButtonSourceDirect;
    case MGFullScreenPlaybackSourceProfile:
        return MGActionButtonSourceProfile;
    case MGFullScreenPlaybackSourceInstants:
        return MGActionButtonSourceInstants;
    case MGFullScreenPlaybackSourceUnknown:
    default:
        return MGActionButtonSourceFeed;
    }
}

static MGDownloadSourceSurface MGDownloadSurfaceForPlaybackSource(
    MGFullScreenPlaybackSource playbackSource) {
    return [MGDownloadHelpers
        sourceSurfaceForActionButtonSource:MGActionButtonSourceForPlaybackSource(
                                               playbackSource)];
}

static MGGallerySource MGGallerySourceForPlaybackSource(
    MGFullScreenPlaybackSource playbackSource) {
    switch (playbackSource) {
    case MGFullScreenPlaybackSourceFeed:
        return MGGallerySourceFeed;
    case MGFullScreenPlaybackSourceReels:
        return MGGallerySourceReels;
    case MGFullScreenPlaybackSourceStories:
        return MGGallerySourceStories;
    case MGFullScreenPlaybackSourceDirect:
        return MGGallerySourceDMs;
    case MGFullScreenPlaybackSourceProfile:
        return MGGallerySourceProfile;
    case MGFullScreenPlaybackSourceInstants:
        return MGGallerySourceInstants;
    case MGFullScreenPlaybackSourceUnknown:
    default:
        return MGGallerySourceOther;
    }
}

static NSString *MGCopiedDownloadURLTitleForPlaybackSource(
    MGFullScreenPlaybackSource playbackSource, BOOL plural) {
    NSString *noun = nil;
    switch (playbackSource) {
    case MGFullScreenPlaybackSourceStories:
        noun = MGL(@"COMMON_MEDIA_TYPE_STORY");
        break;
    case MGFullScreenPlaybackSourceReels:
        noun = MGL(@"COMMON_MEDIA_TYPE_REEL");
        break;
    case MGFullScreenPlaybackSourceFeed:
        noun = MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_POST_TEXT");
        break;
    case MGFullScreenPlaybackSourceProfile:
    case MGFullScreenPlaybackSourceDirect:
    case MGFullScreenPlaybackSourceInstants:
    case MGFullScreenPlaybackSourceUnknown:
    default:
        noun = nil;
        break;
    }

    NSString *urlWord = plural ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_URLS_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_URL_TEXT");
    return noun.length > 0
               ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_SOURCE_DOWNLOAD_URL_COPIED_FORMAT"), noun, urlWord]
               : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_DOWNLOAD_URL_COPIED_FORMAT"), urlWord];
}

static UIViewController *
MGPreviewPresenterForContext(MGFullScreenPlaybackSource playbackSource,
                              UIViewController *sourceController) {
    if ((playbackSource == MGFullScreenPlaybackSourceStories ||
         playbackSource == MGFullScreenPlaybackSourceDirect) &&
        sourceController.view.window) {
        return sourceController;
    }

    return topMostController();
}

static CGPoint MGCenterForBounds(CGRect bounds) {
    return CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
}

@interface MGFullScreenMediaPlayer () <
    UIPageViewControllerDataSource, UIPageViewControllerDelegate,
    UIGestureRecognizerDelegate, UIViewControllerTransitioningDelegate,
    UIViewControllerAnimatedTransitioning,
    UIViewControllerInteractiveTransitioning, MGFullScreenContentDelegate>

// Eager item list. Every entry point except the gallery hands us a small,
// already-built array (a carousel, a story tray, one file), so those keep using
// it directly.
@property (nonatomic, strong) NSArray<MGMediaItem *> *items;
// Gallery browsing spans the whole current scope, which with flat browsing on is
// the entire gallery -- thousands of files. Building an MGMediaItem per file up
// front cost a stat() and a full Core Data fault each, on the main thread, before
// the first page could even be shown. Hold the files instead and build items on
// demand around the visible page (-itemAtIndex:), so opening a photo is O(1).
@property (nonatomic, strong, nullable) NSArray<MGGalleryFile *> *galleryFiles;
// index -> item, populated by -itemAtIndex: and trimmed with the controller cache.
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, MGMediaItem *> *lazyItems;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, strong)
    NSMutableDictionary<NSNumber *, UIViewController *> *controllerCache;

@property (nonatomic, strong) UIPageViewController *pageViewController;

@property (nonatomic, strong) UIBarButtonItem *topFavoriteItem;

@property (nonatomic, strong) UIBarButtonItem *savePhotosItem;
// Takes Save to Photos' slot for audio, which Photos cannot hold.
@property (nonatomic, strong) UIBarButtonItem *saveFilesItem;
@property (nonatomic, strong) UIBarButtonItem *saveGalleryItem;
@property (nonatomic, strong) UIBarButtonItem *deleteGalleryItem;
@property (nonatomic, strong) UIBarButtonItem *shareItem;
@property (nonatomic, strong) UIBarButtonItem *clipboardItem;
@property (nonatomic, strong) UIBarButtonItem *downloadURLItem;
@property (nonatomic, strong) UIBarButtonItem *bulkActionsItem;
@property (nonatomic, strong) UIBarButtonItem *galleryOriginItem;
@property (nonatomic, strong) UIBarButtonItem *trimItem;
@property (nonatomic, strong) UIBarButtonItem *editItem;

- (void)syncItemFileURLToGalleryFile:(MGMediaItem *)item;
@property (nonatomic, assign) BOOL bulkActionsItemVisible;
@property (nonatomic, assign) BOOL galleryOriginItemVisible;

@property (nonatomic, assign) BOOL isToolbarVisible;
@property (nonatomic, assign) BOOL isSingleItemMode;
// Bare local-file preview: no bottom action toolbar, no metadata/remote resolution.
@property (nonatomic, assign) BOOL previewOnly;

@property (nonatomic, assign) BOOL dismissPanDecided;
@property (nonatomic, assign) BOOL dismissPanIsVertical;
@property (nonatomic, weak) UIScrollView *pageScrollView;
@property (nonatomic, assign) BOOL interactiveDismissalInProgress;
@property (nonatomic, assign) CGPoint interactiveDismissAnchorPoint;
@property (nonatomic, strong, nullable) id<UIViewControllerContextTransitioning>
    interactiveDismissTransitionContext;
@property (nonatomic, assign) BOOL presentingTransition;

- (void)presentBulkSelectionForItems:(NSArray<MGDownloadItemRequest *> *)bulkItems
                         identifiers:(NSArray<NSString *> *)identifiers
                       sourceSurface:(MGDownloadSourceSurface)surface;

@property (nonatomic, assign) MGFullScreenPlaybackSource playbackSource;
@property (nonatomic, weak, nullable) UIView *playbackSourceView;
@property (nonatomic, weak, nullable) UIViewController *playbackSourceController;
@property (nonatomic, copy, nullable)
    MGMediaPreviewPlaybackBlock pausePlaybackBlock;
@property (nonatomic, copy, nullable)
    MGMediaPreviewPlaybackBlock resumePlaybackBlock;
@property (nonatomic, assign) BOOL explicitPlaybackPauseActive;
/// Set when playback was paused for a screen pushed over this player, so returning resumes it.
@property (nonatomic, assign) BOOL pausedForNavigationAway;

/// Opaque black behind page content (letterboxing); alpha fades during
/// interactive dismiss.
@property (nonatomic, strong) UIView *presentationBackdropView;

/// Fixed insets (top/bottom bar heights) applied to media content on
/// non-notched devices so it sits between the bars. Captured only while the
/// chrome is visible so the value survives a chrome toggle.
@property (nonatomic, assign) UIEdgeInsets mediaContentBarInsets;

/// Set while a page's video plays in a Picture in Picture window and this viewer
/// has stepped off screen for it. The dismissal skipped its usual cleanup, so the
/// pages (and the player the window is drawing) are still alive to be restored.
@property (nonatomic, assign) BOOL pictureInPictureHandoffActive;
/// Keeps the viewer alive while it is off screen for the window, and remembers
/// what to present again when the restore button is pressed.
@property (nonatomic, strong, nullable) MGFullScreenMediaPlayer *pictureInPictureSelfRetain;
@property (nonatomic, strong, nullable) UIViewController *pictureInPicturePresentation;

/// The content insets actually applied right now: the bar heights while the
/// chrome is visible, zero (full-screen) while it's hidden. Animated alongside
/// the bar fade in toggleToolbar so the media expands/contracts smoothly.
@property (nonatomic, assign) UIEdgeInsets currentContentInsets;

/// Suppresses safe-area-driven inset recomputation while a chrome toggle
/// animation is running (the toggle drives the insets explicitly).
@property (nonatomic, assign) BOOL chromeToggleInProgress;

/// Overlay showing author/date on the live media preview (photos only).
/// Non-interactive; its visibility tracks the chrome (fades with the bars on tap).
@property (nonatomic, strong, nullable) MGMediaPreviewInfoOverlay *infoOverlay;
/// Bottom pin for the overlay, frozen to the toolbar-visible position so the overlay
/// fades in place rather than sliding as the chrome (and its safe-area inset) moves.
@property (nonatomic, strong, nullable) NSLayoutConstraint *infoOverlayBottomConstraint;
/// Live Text is highlighting recognized text on the visible photo. VisionKit draws
/// its "Copy All" quick action over the bottom of the image, from inside the page's
/// own view hierarchy, so it lands underneath the info overlay in the exact same
/// spot. Both cannot be readable at once; the info overlay yields.
@property (nonatomic, assign) BOOL liveTextHighlightActive;
/// Distance from the bottom of the player's view to the top of the action toolbar,
/// captured while the chrome is visible. Pages anchor their own floating controls to
/// it so they stay put when the chrome toggles instead of riding the safe area.
@property (nonatomic, assign) CGFloat chromeBottomLimit;
@property (nonatomic, assign) BOOL hasChromeBottomLimit;

@end

@implementation MGFullScreenMediaPlayer

#pragma mark - Convenience Factories

+ (void)showFileURL:(NSURL *)fileURL {
    [self showFileURL:fileURL fromGallery:NO];
}

+ (void)showFileURL:(NSURL *)fileURL
           metadata:(MGGallerySaveMetadata *)metadata {
    MGMediaItem *item = [MGMediaItem itemWithFileURL:fileURL];
    item.isFromGallery = NO;
    item.galleryMetadata = metadata;

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.isFromGallery = NO;

    UIViewController *presenter = topMostController();
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

+ (void)showFileURL:(NSURL *)fileURL fromGallery:(BOOL)fromGallery {
    MGMediaItem *item = [MGMediaItem itemWithFileURL:fileURL];
    item.isFromGallery = fromGallery;

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.isFromGallery = fromGallery;

    UIViewController *presenter = topMostController();
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

+ (void)showLocalFilePreview:(NSURL *)fileURL mediaType:(MGMediaItemType)mediaType {
    // A read-only look at a local file (Files-import queue): just the media, close button,
    // and pinch/zoom. Pre-resolve the on-disk URL so the video path never falls through the cache
    // manager to its "Missing remote media URL" branch (there is no remote for an import preview).
    MGMediaItem *item = [MGMediaItem itemWithFileURL:fileURL];
    // Trust the caller's type over the extension: Regram stores audio in .mp4, which would
    // otherwise play as a black video with no audio artwork overlay.
    item.mediaType = mediaType;
    item.resolvedFileURL = fileURL;
    item.isFromGallery = NO;

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.isFromGallery = NO;
    player.previewOnly = YES;

    UIViewController *presenter = topMostController();
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

+ (void)showGalleryFiles:(NSArray<MGGalleryFile *> *)files
         startingAtIndex:(NSInteger)index
      fromViewController:(UIViewController *)presenter {
    if (files.count == 0)
        return;

    // No existence pre-pass here: it cost one stat() plus a fired Core Data fault
    // per file, on the main thread, which is what made opening a photo in a large
    // gallery take seconds. A file that went missing behind the gallery's back is
    // rare and its page already shows the load-failure state, so let the page that
    // actually gets displayed discover it.
    NSInteger adjustedIndex = MAX(0, MIN(index, (NSInteger)files.count - 1));

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.isFromGallery = YES;
    [player playGalleryFiles:files
             startingAtIndex:adjustedIndex
          fromViewController:presenter];
}

+ (void)showPhotoURLs:(NSArray<NSURL *> *)urls initialIndex:(NSInteger)index {
    [self showPhotoURLs:urls initialIndex:index metadata:nil];
}

+ (void)showPhotoURLs:(NSArray<NSURL *> *)urls
         initialIndex:(NSInteger)index
             metadata:(MGGallerySaveMetadata *)metadata {
    if (urls.count == 0)
        return;

    NSMutableArray<MGMediaItem *> *items =
        [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *url in urls) {
        MGMediaItem *item = [MGMediaItem itemWithFileURL:url];
        item.galleryMetadata = metadata;
        [items addObject:item];
    }

    NSInteger adjustedIndex = MAX(0, MIN(index, (NSInteger)items.count - 1));

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    UIViewController *presenter = topMostController();
    [player playItems:items
           startingAtIndex:adjustedIndex
        fromViewController:presenter];
}

+ (void)showMediaItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
              metadata:(MGGallerySaveMetadata *)metadata {
    [self showMediaItems:items
         startingAtIndex:index
                metadata:metadata
          playbackSource:MGFullScreenPlaybackSourceUnknown
              sourceView:nil
              controller:nil
           pausePlayback:nil
          resumePlayback:nil];
}

+ (void)showMediaItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
              metadata:(MGGallerySaveMetadata *)metadata
        playbackSource:(MGFullScreenPlaybackSource)playbackSource
            sourceView:(UIView *)sourceView
            controller:(UIViewController *)controller
         pausePlayback:(MGMediaPreviewPlaybackBlock)pausePlayback
        resumePlayback:(MGMediaPreviewPlaybackBlock)resumePlayback {
    if (items.count == 0)
        return;

    if (metadata) {
        for (MGMediaItem *item in items) {
            if (item && !item.galleryMetadata) {
                item.galleryMetadata = metadata;
            }
        }
    }

    NSInteger adjustedIndex = MAX(0, MIN(index, (NSInteger)items.count - 1));

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.isFromGallery = NO;
    [player configurePlaybackContextWithSource:playbackSource
                                    sourceView:sourceView
                                    controller:controller
                                 pausePlayback:pausePlayback
                                resumePlayback:resumePlayback];
    UIViewController *presenter =
        MGPreviewPresenterForContext(playbackSource, controller);
    [player playItems:items
           startingAtIndex:adjustedIndex
        fromViewController:presenter];
}

+ (void)showImage:(UIImage *)image {
    [self showImage:image metadata:nil];
}

+ (void)showImage:(UIImage *)image metadata:(MGGallerySaveMetadata *)metadata {
    [self showImage:image
              metadata:metadata
        playbackSource:MGFullScreenPlaybackSourceUnknown
            sourceView:nil
            controller:nil
         pausePlayback:nil
        resumePlayback:nil];
}

+ (void)showImage:(UIImage *)image
          metadata:(MGGallerySaveMetadata *)metadata
    playbackSource:(MGFullScreenPlaybackSource)playbackSource
        sourceView:(UIView *)sourceView
        controller:(UIViewController *)controller
     pausePlayback:(MGMediaPreviewPlaybackBlock)pausePlayback
    resumePlayback:(MGMediaPreviewPlaybackBlock)resumePlayback {
    if (!image)
        return;
    MGMediaItem *item = [MGMediaItem itemWithImage:image];
    item.galleryMetadata = metadata;
    if (metadata.sourceUsername.length > 0) {
        item.title = metadata.sourceUsername;
    }
    item.gallerySaveSource = metadata ? (NSInteger)metadata.source : -1;

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    [player configurePlaybackContextWithSource:playbackSource
                                    sourceView:sourceView
                                    controller:controller
                                 pausePlayback:pausePlayback
                                resumePlayback:resumePlayback];
    UIViewController *presenter =
        MGPreviewPresenterForContext(playbackSource, controller);
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

+ (void)showRemoteImageURL:(NSURL *)url {
    [self showRemoteImageURL:url metadata:nil];
}

+ (void)showRemoteImageURL:(NSURL *)url
                  metadata:(MGGallerySaveMetadata *)metadata {
    [self showRemoteImageURL:url
                    metadata:metadata
              playbackSource:MGFullScreenPlaybackSourceUnknown
                  sourceView:nil
                  controller:nil
               pausePlayback:nil
              resumePlayback:nil];
}

+ (void)showRemoteImageURL:(NSURL *)url
                  metadata:(MGGallerySaveMetadata *)metadata
            playbackSource:(MGFullScreenPlaybackSource)playbackSource
                sourceView:(UIView *)sourceView
                controller:(UIViewController *)controller
             pausePlayback:(MGMediaPreviewPlaybackBlock)pausePlayback
            resumePlayback:(MGMediaPreviewPlaybackBlock)resumePlayback {
    if (!url)
        return;

    MGMediaItem *item = [MGMediaItem itemWithFileURL:url];
    item.galleryMetadata = metadata;
    if (metadata.sourceUsername.length > 0) {
        item.title = metadata.sourceUsername;
    }
    item.gallerySaveSource = metadata ? (NSInteger)metadata.source : -1;

    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    [player configurePlaybackContextWithSource:playbackSource
                                    sourceView:sourceView
                                    controller:controller
                                 pausePlayback:pausePlayback
                                resumePlayback:resumePlayback];
    UIViewController *presenter =
        MGPreviewPresenterForContext(playbackSource, controller);
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

+ (void)showRemoteImageURL:(NSURL *)url profileUsername:(NSString *)username {
    if (!url)
        return;
    MGGallerySaveMetadata *meta = [[MGGallerySaveMetadata alloc] init];
    meta.source = (int16_t)MGGallerySourceProfile;
    [MGGalleryOriginController populateProfileMetadata:meta
                                               username:username
                                                   user:nil];
    [self showRemoteImageURL:url metadata:meta];
}

+ (void)showRemoteImageURLPreview:(NSURL *)url {
    if (!url)
        return;
    MGMediaItem *item = [MGMediaItem itemWithFileURL:url];
    MGFullScreenMediaPlayer *player = [[MGFullScreenMediaPlayer alloc] init];
    player.previewOnly = YES;
    UIViewController *presenter = topMostController();
    [player playItems:@[ item ] startingAtIndex:0 fromViewController:presenter];
}

#pragma mark - Playback Context

- (void)configurePlaybackContextWithSource:
            (MGFullScreenPlaybackSource)playbackSource
                                sourceView:(UIView *)sourceView
                                controller:(UIViewController *)controller
                             pausePlayback:
                                 (MGMediaPreviewPlaybackBlock)pausePlayback
                            resumePlayback:
                                (MGMediaPreviewPlaybackBlock)resumePlayback {
    self.playbackSource = playbackSource;
    self.playbackSourceView = sourceView;
    self.playbackSourceController = controller;
    self.pausePlaybackBlock = pausePlayback;
    self.resumePlaybackBlock = resumePlayback;
    self.explicitPlaybackPauseActive = NO;
}

#pragma mark - Present

- (void)playItems:(NSArray<MGMediaItem *> *)items
       startingAtIndex:(NSInteger)index
    fromViewController:(UIViewController *)presenter {
    _items = [items copy];
    [self prepareForPresentationAtIndex:index];
    [self presentFromViewController:presenter];
}

- (void)playGalleryFiles:(NSArray<MGGalleryFile *> *)files
         startingAtIndex:(NSInteger)index
      fromViewController:(UIViewController *)presenter {
    _galleryFiles = [files copy];
    [self prepareForPresentationAtIndex:index];
    [self presentFromViewController:presenter];
}

- (void)prepareForPresentationAtIndex:(NSInteger)index {
    _lazyItems = [NSMutableDictionary dictionary];
    _currentIndex = MAX(0, MIN(index, [self itemCount] - 1));
    _controllerCache = [NSMutableDictionary dictionary];
    _isSingleItemMode = ([self itemCount] <= 1);
    _isToolbarVisible = YES;
}

- (void)presentFromViewController:(UIViewController *)presenter {
    [self beginPreviewPlaybackSuppressionIfNeeded];
    UINavigationController *navigationController =
        [[UINavigationController alloc] initWithRootViewController:self];
    navigationController.navigationBar.prefersLargeTitles = NO;
    navigationController.navigationBar.tintColor =
        [MGUtils MGColor_InstagramPrimaryText];
    navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    navigationController.modalPresentationStyle =
        [self shouldUseLifecycleSuppressingPresentation]
            ? UIModalPresentationFullScreen
            : UIModalPresentationOverFullScreen;
    navigationController.modalPresentationCapturesStatusBarAppearance = YES;
    navigationController.transitioningDelegate = self;
    [presenter presentViewController:navigationController
                            animated:YES
                          completion:nil];
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.edgesForExtendedLayout = UIRectEdgeAll;
    self.extendedLayoutIncludesOpaqueBars = YES;
    self.view.backgroundColor = [UIColor clearColor];
    [self setupPresentationBackdrop];

    [self setupTopNavigationItems];
    [self setupBottomBar];
    [self setupPageViewController];
    [self setupInfoOverlay];
    [self setupDismissGesture];
    [self updateUI];
}

// Metadata overlay over the media: author + subtitle (post date, or full name for
// profile pictures; source + both dates in the gallery). Shown for the live
// action-button preview path and the gallery — not the bare local-file preview — and
// only when the corresponding pref is enabled.
//
// PHOTOS ONLY: on video the bottom is occupied by AVPlayerViewController's scrubber
// and the top-right by its route/cast button, so there is no non-colliding spot; we
// skip the overlay for video pages entirely (see refreshInfoOverlay).
//
// Anchored to the bottom, but its bottom constraint is frozen at the toolbar-visible
// position (updateInfoOverlayPositionIfNeeded) so it fades in place instead of
// sliding as the chrome and its safe-area inset move.
- (void)setupInfoOverlay {
    if (_previewOnly)
        return;
    NSString *prefKey = _isFromGallery ? @"gallery_preview_show_metadata"
                                       : @"general_preview_show_metadata";
    if (![MGUtils getBoolPref:prefKey])
        return;

    _infoOverlay = [[MGMediaPreviewInfoOverlay alloc] initWithFrame:CGRectZero];
    _infoOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    _infoOverlay.alpha = [self infoOverlayVisibleAlpha];
    [self.view addSubview:_infoOverlay];
    _infoOverlayBottomConstraint =
        [_infoOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [_infoOverlay.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [_infoOverlay.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        _infoOverlayBottomConstraint,
    ]];
    [self refreshInfoOverlay];
}

// Freeze the overlay just above the action toolbar. Only recompute while the chrome
// is visible and not mid-toggle, so the position is captured once from the
// toolbar-visible layout and never shifts as the toolbar animates away.
- (void)updateInfoOverlayPositionIfNeeded {
    if (!_infoOverlayBottomConstraint)
        return;
    if (!_isToolbarVisible || self.chromeToggleInProgress)
        return;

    UIToolbar *toolbar = self.navigationController.toolbar;
    CGFloat toolbarTopInView;
    if (toolbar && !toolbar.hidden && toolbar.window) {
        CGRect frameInView = [self.view convertRect:toolbar.bounds fromView:toolbar];
        toolbarTopInView = CGRectGetMinY(frameInView);
    } else {
        toolbarTopInView =
            CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom;
    }

    CGFloat newConstant = (toolbarTopInView - 6.0) - CGRectGetHeight(self.view.bounds);
    if (ABS(newConstant - _infoOverlayBottomConstraint.constant) > 0.5) {
        _infoOverlayBottomConstraint.constant = newConstant;
    }
}

// Same frozen measurement the info overlay uses, handed to the pages so their own
// floating controls (the Live Text button) sit at a fixed height. Recomputed only
// while the chrome is visible and settled, so toggling it never moves anything.
- (void)updateChromeBottomLimitIfNeeded {
    if (!_isToolbarVisible || self.chromeToggleInProgress)
        return;

    UIToolbar *toolbar = self.navigationController.toolbar;
    CGFloat toolbarTopInView;
    if (toolbar && !toolbar.hidden && toolbar.window) {
        CGRect frameInView = [self.view convertRect:toolbar.bounds fromView:toolbar];
        toolbarTopInView = CGRectGetMinY(frameInView);
    } else {
        toolbarTopInView =
            CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom;
    }

    CGFloat limit = MAX(0.0, CGRectGetMaxY(self.view.bounds) - toolbarTopInView);
    if (_hasChromeBottomLimit && ABS(limit - _chromeBottomLimit) < 0.5)
        return;
    _chromeBottomLimit = limit;
    _hasChromeBottomLimit = YES;
    for (UIViewController *controller in self.pageViewController.viewControllers) {
        [self applyChromeBottomLimitToController:controller];
    }
}

- (void)applyChromeBottomLimitToController:(UIViewController *)controller {
    if (!_hasChromeBottomLimit)
        return;
    if ([controller respondsToSelector:@selector(applyChromeBottomLimit:)]) {
        [(id)controller applyChromeBottomLimit:_chromeBottomLimit];
    }
}

// The overlay is visible only while the chrome is and Live Text is not drawing its
// own quick action over the same corner.
- (CGFloat)infoOverlayVisibleAlpha {
    return (_isToolbarVisible && !_liveTextHighlightActive) ? 1.0 : 0.0;
}

- (void)refreshInfoOverlay {
    if (!_infoOverlay)
        return;
    // A new page carries no highlight of its own; the page left behind keeps its
    // VisionKit state but is no longer on screen.
    if (_liveTextHighlightActive) {
        _liveTextHighlightActive = NO;
        _infoOverlay.alpha = [self infoOverlayVisibleAlpha];
    }

    MGMediaItem *item = [self currentItem];
    // Photos only — the video transport bar has no free space for it.
    if (item.mediaType != MGMediaItemTypeImage) {
        _infoOverlay.hidden = YES;
        return;
    }

    MGGallerySaveMetadata *meta = [self metadataForMediaItem:item];
    NSString *username = meta.sourceUsername;
    NSString *handle = username.length > 0 ? [@"@" stringByAppendingString:username] : nil;

    NSString *title = nil;
    NSString *subtitle = nil;

    if (self.isFromGallery) {
        // Gallery: "@user · Feed" (or just the source when there's no username),
        // subtitle "Posted <date> · Saved <date>".
        MGGalleryFile *file = item.galleryFile;
        NSString *sourceLabel =
            file ? [file sourceLabel] : [MGGalleryFile labelForSource:(MGGallerySource)meta.source];
        if (handle.length > 0 && sourceLabel.length > 0) {
            title = [NSString stringWithFormat:@"%@ · %@", handle, sourceLabel];
        } else {
            title = handle.length > 0 ? handle : sourceLabel;
        }

        NSDate *savedDate = file.dateAdded;
        // The posted date isn't persisted, but MartyGram filenames encode it as a
        // trailing compact segment — recover it with the shared parser.
        MGGallerySaveMetadata *parsed = [[MGGallerySaveMetadata alloc] init];
        MGGalleryApplyImportHeuristicsFromFilename(file.relativePath, parsed);
        NSDate *postedDate = parsed.importPostedDate;

        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        // Only surface "Posted" when it meaningfully differs from "Saved" (the
        // generator writes posted == saved when IG exposed no taken_at).
        if (postedDate &&
            (!savedDate || ABS([postedDate timeIntervalSinceDate:savedDate]) > 120.0)) {
            [parts addObject:[NSString stringWithFormat:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_POSTED_VALUE_FORMAT"),
                                                        MGPreviewMediumDateString(postedDate)]];
        }
        if (savedDate) {
            [parts addObject:[NSString stringWithFormat:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_SAVED_VALUE_FORMAT"),
                                                        MGPreviewMediumDateString(savedDate)]];
        }
        subtitle = [parts componentsJoinedByString:@" · "];
    } else {
        // Live preview: "@user"; subtitle = post date + time (hour), or full name for profile pics.
        title = handle;
        subtitle = [MGUtils mg_formattedDateHeader:meta.importPostedDate];
        if (subtitle.length == 0) {
            subtitle = meta.sourceFullName;
        }
    }

    BOOL hasContent = [_infoOverlay configureWithTitle:title subtitle:subtitle];
    _infoOverlay.hidden = !hasContent;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self prepareViewControllerForDisplay:self.pageViewController.viewControllers
                                              .firstObject];
    [self prepareAdjacentViewControllersAroundIndex:self.currentIndex];
}

// Called when a screen pushed over this player is closed. It cannot be done in
// -viewDidAppear:, which never fires again: the pushed screen is presented *over*
// the player, so the player never disappears in the first place.
- (void)resumeAfterNavigationBack {
    if (!self.pausedForNavigationAway)
        return;
    self.pausedForNavigationAway = NO;
    [[self currentVideoViewController] play];
}

// Pauses the preview for a screen pushed over it, remembering that it was us, so
// -viewDidAppear: knows whether resuming is correct.
- (void)pauseForNavigationAway {
    MGFullScreenVideoViewController *video = [self currentVideoViewController];
    if (!video)
        return;
    // A video the viewer already paused is not ours to resume.
    self.pausedForNavigationAway = video.isPlaybackActive;
    [video pause];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMediaContentBarInsetsIfNeeded];
    [self updateInfoOverlayPositionIfNeeded];
    [self updateChromeBottomLimitIfNeeded];
    [self updateCurrentVideoPlayerControlInsetsAnimated:NO];
}

// On non-notched devices the opaque top/bottom bars overlap edge-to-edge media,
// so we inset the content between them while the chrome is visible. The bar
// heights are captured only while the chrome is visible; the chrome toggle then
// animates the applied inset between those heights and zero (full-screen).
- (void)updateMediaContentBarInsetsIfNeeded {
    if (!MGFullScreenPreviewShouldInsetMediaBetweenBars())
        return;
    if (self.chromeToggleInProgress)
        return;
    if (!_isToolbarVisible)
        return;

    UIEdgeInsets insets = UIEdgeInsetsMake(self.view.safeAreaInsets.top, 0.0,
                                           self.view.safeAreaInsets.bottom, 0.0);
    if (UIEdgeInsetsEqualToEdgeInsets(insets, self.mediaContentBarInsets) &&
        UIEdgeInsetsEqualToEdgeInsets(insets, self.currentContentInsets))
        return;

    self.mediaContentBarInsets = insets;
    self.currentContentInsets = insets;
    for (UIViewController *controller in self.pageViewController.viewControllers) {
        [self applyMediaContentBarInsetsToController:controller];
    }
}

- (void)applyMediaContentBarInsetsToController:(UIViewController *)controller {
    if (!MGFullScreenPreviewShouldInsetMediaBetweenBars())
        return;
    if ([controller respondsToSelector:@selector(applyMediaContentInsets:)]) {
        [(id)controller applyMediaContentInsets:self.currentContentInsets];
    }
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    // NSCache sheds its own entries under pressure, but the images parked on the
    // items are strong references it cannot reach. Drop the pages outside the
    // usual window, then the images of everything but the page on screen and the
    // two it can be swiped onto.
    [self trimControllerCacheAroundIndex:_currentIndex];
    for (NSNumber *builtIndex in self.lazyItems.allKeys.copy) {
        if (ABS(builtIndex.integerValue - _currentIndex) <= 1)
            continue;
        [self releaseImageForItem:self.lazyItems[builtIndex]];
    }
    if (!_galleryFiles) {
        for (NSInteger i = 0; i < (NSInteger)_items.count; i++) {
            if (ABS(i - _currentIndex) <= 1)
                continue;
            [self releaseImageForItem:_items[(NSUInteger)i]];
        }
    }
}

- (BOOL)prefersStatusBarHidden {
    return !self.isToolbarVisible;
}

- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return UIStatusBarAnimationFade;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

- (void)setupPresentationBackdrop {
    _presentationBackdropView = [[UIView alloc] initWithFrame:CGRectZero];
    _presentationBackdropView.backgroundColor = [UIColor blackColor];
    _presentationBackdropView.translatesAutoresizingMaskIntoConstraints = NO;
    _presentationBackdropView.alpha = 1.0;
    [self.view addSubview:_presentationBackdropView];
    [NSLayoutConstraint activateConstraints:@[
        [_presentationBackdropView.topAnchor
            constraintEqualToAnchor:self.view.topAnchor],
        [_presentationBackdropView.leadingAnchor
            constraintEqualToAnchor:self.view.leadingAnchor],
        [_presentationBackdropView.trailingAnchor
            constraintEqualToAnchor:self.view.trailingAnchor],
        [_presentationBackdropView.bottomAnchor
            constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    [self.view sendSubviewToBack:_presentationBackdropView];
}

#pragma mark - Top Navigation

- (void)setupTopNavigationItems {
    UIBarButtonItem *closeItem = MGMediaChromeTopBarButtonItemWithTint(
        @"xmark", self, @selector(closeTapped), [UIColor labelColor], MGL(@"COMMON_ACTION_CLOSE"));
    MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ closeItem ]);

    if (_isFromGallery) {
        _topFavoriteItem = MGMediaChromeTopBarButtonItemWithTint(
            @"heart", self, @selector(favoriteTapped), [UIColor labelColor],
            MGL(@"GALLERY_GALLERY_FAVORITE_TEXT"));
    } else {
        _topFavoriteItem = nil;
    }
    [self updateFavoriteButton];
}

#pragma mark - Bottom Bar

- (void)setupBottomBar {
    UINavigationController *nav = self.navigationController;
    if (_previewOnly) {
        // No action toolbar in bare preview mode — keep it hidden and skip item setup.
        [nav setToolbarHidden:YES animated:NO];
        MGMediaChromeSetBarsMaterialActive(nav, NO);
        return;
    }
    MGMediaChromeConfigureBottomToolbar(nav.toolbar);

    _savePhotosItem = MGMediaChromeBottomBarButtonItem(
        @"download", MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT"), self, @selector(saveToPhotos));
    _saveFilesItem = MGMediaChromeBottomBarButtonItem(
        @"audio_download", MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES"), self, @selector(saveAudioToFiles));
    _shareItem = MGMediaChromeBottomBarButtonItem(@"share", MGL(@"ALERT_ACTION_SHARE"), self,
                                                   @selector(shareMedia));
    _clipboardItem = MGMediaChromeBottomBarButtonItem(@"copy", MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT"), self,
                                                       @selector(copyMedia));
    _trimItem = MGMediaChromeBottomBarButtonItem(@"trim", MGL(@"ALERT_ACTION_TRIM"), self,
                                                  @selector(trimCurrentItem));
    _editItem = MGMediaChromeBottomBarButtonItem(@"crop", MGL(@"ALERT_ACTION_EDIT"), self,
                                                  @selector(editCurrentItem));

    // The bulk actions menu sits in the top trailing corner: the bottom row is
    // at its width limit where UIKit widens item slots.
    if (!_isFromGallery && [self itemCount] > 1) {
        _bulkActionsItem = [[UIBarButtonItem alloc] initWithImage:MGMediaChromeTopBarIcon(@"more")
                                                            style:UIBarButtonItemStylePlain
                                                           target:nil
                                                           action:nil];
        _bulkActionsItem.tintColor = [UIColor labelColor];
        _bulkActionsItem.accessibilityLabel = MGActionButtonTitleForIdentifier(kMGActionDownloadAll);
    }

    if (_isFromGallery) {
        _galleryOriginItem =
            MGMediaChromeBottomBarButtonItem(@"more", MGL(@"COMMON_MORE_ACCESSIBILITY_LABEL"), nil, nil);

        _deleteGalleryItem = MGMediaChromeBottomBarButtonItem(
            @"trash", MGL(@"GALLERY_GALLERY_DELETE_GALLERY_TEXT"), self, @selector(deleteFromGallery));
        _deleteGalleryItem.tintColor = [MGUtils MGColor_InstagramDestructive];
    } else {
        _saveGalleryItem = MGMediaChromeBottomBarButtonItem(
            @"martygram_gallery", MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT"), self, @selector(saveToGallery));
        _downloadURLItem = MGMediaChromeBottomBarButtonItem(
            @"link", MGL(@"FEED_COMMENT_ACTIONS_COPY_DOWNLOAD_URL_TEXT"), self,
            @selector(copyDownloadURLForCurrentItem));
    }

    [self rebuildBottomToolbarItems];
    [nav setToolbarHidden:NO animated:NO];

    // Start with transparent bars (letterboxed content). On iOS <= 18 we switch
    // to a material backing when the image is zoomed in behind the bars.
    MGMediaChromeSetBarsMaterialActive(nav, NO);
}

- (void)rebuildBottomToolbarItems {
    // Bare preview mode never creates the toolbar items (setupBottomBar returns
    // early), so there is nothing to lay out and the nil items would throw.
    if (_previewOnly)
        return;
    NSMutableArray<UIBarButtonItem *> *primary = [NSMutableArray array];
    NSMutableArray<UIBarButtonItem *> *editing = [NSMutableArray array];
    NSMutableArray<UIBarButtonItem *> *trailing = [NSMutableArray array];
    MGMediaItemType currentType = [self currentItem].mediaType;
    [primary addObject:(currentType == MGMediaItemTypeAudio && _saveFilesItem) ? _saveFilesItem : _savePhotosItem];
    [primary addObject:_shareItem];
    [primary addObject:_clipboardItem];

    // Trim (video or audio) breaks out into its own trailing capsule so it reads
    // as a distinct action rather than crowding the save/share group.
    if (_trimItem && (currentType == MGMediaItemTypeVideo ||
                      currentType == MGMediaItemTypeAudio)) {
        [editing addObject:_trimItem];
    }
    // Photos get an Edit (crop / rotate / flip) action in the same trailing
    // capsule the video/audio Trim uses — both Gallery items (Replace / Copy) and
    // expanded Instagram photos (destination menu), mirroring Trim's availability.
    if (_editItem && currentType == MGMediaItemTypeImage) {
        [editing addObject:_editItem];
    }

    if (_isFromGallery) {
        // Delete stays in the primary group; "more" breaks out into its own
        // capsule after Trim / Edit, so the two never share a bubble.
        if (_deleteGalleryItem) {
            [primary addObject:_deleteGalleryItem];
        }
        if (_galleryOriginItem && _galleryOriginItemVisible) {
            [trailing addObject:_galleryOriginItem];
        }
    } else {
        if (_saveGalleryItem) {
            [primary addObject:_saveGalleryItem];
        }
        // Copy Download URL is the last action in the primary (first) group.
        if (_downloadURLItem) {
            [primary addObject:_downloadURLItem];
        }
    }

    self.toolbarItems = MGMediaChromeBottomToolbarItemsWithGroups(@[ primary, editing, trailing ]);
    [self updateTrailingTopBarItems];
}

// Gallery items show Favorite, expanded Instagram media the bulk actions menu.
- (void)updateTrailingTopBarItems {
    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray array];
    if (_topFavoriteItem && [self currentItem].galleryFile)
        [items addObject:_topFavoriteItem];
    if (_bulkActionsItem && _bulkActionsItemVisible)
        [items addObject:_bulkActionsItem];
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, items);
}

/// Anchor view for popovers/action sheets presented from the bottom toolbar.
- (UIView *)bottomBarAnchorView {
    return self.navigationController.toolbar ?: self.view;
}

#pragma mark - Page View Controller

- (void)setupPageViewController {
    _pageViewController = [[UIPageViewController alloc]
        initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
          navigationOrientation:
              UIPageViewControllerNavigationOrientationHorizontal
                        options:nil];
    _pageViewController.dataSource = self;
    _pageViewController.delegate = self;

    [self addChildViewController:_pageViewController];
    _pageViewController.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:_pageViewController.view
                aboveSubview:_presentationBackdropView];
    [_pageViewController didMoveToParentViewController:self];

    [NSLayoutConstraint activateConstraints:@[
        [_pageViewController.view.topAnchor
            constraintEqualToAnchor:self.view.topAnchor],
        [_pageViewController.view.bottomAnchor
            constraintEqualToAnchor:self.view.bottomAnchor],
        [_pageViewController.view.leadingAnchor
            constraintEqualToAnchor:self.view.leadingAnchor],
        [_pageViewController.view.trailingAnchor
            constraintEqualToAnchor:self.view.trailingAnchor],
    ]];

    for (UIView *subview in _pageViewController.view.subviews) {
        if ([subview isKindOfClass:[UIScrollView class]]) {
            _pageScrollView = (UIScrollView *)subview;
            break;
        }
    }

    // The video page (and the embedded AVPlayerViewController transport controls)
    // live inside this paging scroll view. With delaysContentTouches = YES (the
    // default) the scroll view withholds touch-began from those controls while it
    // decides whether a scroll is starting, which on iOS 18 and lower leaves the
    // player controls unresponsive to taps. Deliver touches immediately; paging
    // still works because canCancelContentTouches stays on for actual drags.
    _pageScrollView.delaysContentTouches = NO;

    UIViewController *initialVC = [self viewControllerForIndex:_currentIndex];
    if (initialVC) {
        [_pageViewController
            setViewControllers:@[ initialVC ]
                     direction:UIPageViewControllerNavigationDirectionForward
                      animated:NO
                    completion:nil];
    }
}

#pragma mark - Items

- (NSInteger)itemCount {
    return _galleryFiles ? (NSInteger)_galleryFiles.count : (NSInteger)_items.count;
}

/// The item for `index`, built on first use when browsing the gallery. Items stay
/// cached for as long as their page controller does, so paging back and forth
/// across the same few pages doesn't rebuild them.
- (MGMediaItem *)itemAtIndex:(NSInteger)index {
    if (index < 0 || index >= [self itemCount])
        return nil;
    if (!_galleryFiles)
        return _items[(NSUInteger)index];

    NSNumber *key = @(index);
    MGMediaItem *cached = _lazyItems[key];
    if (cached)
        return cached;

    MGMediaItem *item =
        [MGMediaItem itemWithGalleryFile:_galleryFiles[(NSUInteger)index]];
    _lazyItems[key] = item;
    return item;
}

- (NSInteger)indexOfItem:(MGMediaItem *)item {
    if (!item)
        return NSNotFound;
    if (!_galleryFiles)
        return [_items indexOfObjectIdenticalTo:item];

    // Built items are trimmed in lockstep with the controller cache, so any page
    // that can ask for its index still has its item here (a handful of entries).
    for (NSNumber *key in _lazyItems) {
        if (_lazyItems[key] == item)
            return key.integerValue;
    }
    return NSNotFound;
}

/// Drops the full-size image an item is holding. Only safe for items that can
/// reload it from disk -- an item created straight from a UIImage (no file behind
/// it) would lose its only copy.
- (void)releaseImageForItem:(MGMediaItem *)item {
    if (item.fileURL || item.resolvedFileURL) {
        item.image = nil;
    }
}

- (UIViewController *)createViewControllerForIndex:(NSInteger)index {
    MGMediaItem *item = [self itemAtIndex:index];
    if (!item)
        return nil;

    if (item.mediaType == MGMediaItemTypeVideo ||
        item.mediaType == MGMediaItemTypeAudio) {
        MGFullScreenVideoViewController *vc =
            [[MGFullScreenVideoViewController alloc] initWithMediaItem:item];
        vc.delegate = self;
        return vc;
    }

    MGFullScreenImageViewController *vc =
        [[MGFullScreenImageViewController alloc] initWithMediaItem:item];
    vc.delegate = self;
    return vc;
}

- (UIViewController *)viewControllerForIndex:(NSInteger)index {
    if (index < 0 || index >= [self itemCount])
        return nil;

    NSNumber *cacheKey = @(index);
    UIViewController *cachedController = self.controllerCache[cacheKey];
    if (cachedController) {
        return cachedController;
    }

    UIViewController *controller = [self createViewControllerForIndex:index];
    if (controller) {
        self.controllerCache[cacheKey] = controller;
    }
    return controller;
}

- (NSInteger)indexOfViewController:(UIViewController *)vc {
    MGMediaItem *item = nil;
    if ([vc isKindOfClass:[MGFullScreenImageViewController class]]) {
        item = ((MGFullScreenImageViewController *)vc).mediaItem;
    } else if ([vc isKindOfClass:[MGFullScreenVideoViewController class]]) {
        item = ((MGFullScreenVideoViewController *)vc).mediaItem;
    }
    return [self indexOfItem:item];
}

- (void)prepareViewControllerForDisplay:(UIViewController *)controller {
    MGMediaItem *item = nil;
    if ([controller isKindOfClass:[MGFullScreenImageViewController class]]) {
        item = ((MGFullScreenImageViewController *)controller).mediaItem;
    } else if ([controller
                   isKindOfClass:[MGFullScreenVideoViewController class]]) {
        item = ((MGFullScreenVideoViewController *)controller).mediaItem;
    }
    if (item) {
        [[MGMediaCacheManager sharedManager] prefetchItem:item];
    }

    if ([controller isKindOfClass:[MGFullScreenVideoViewController class]]) {
        [self updatePlayerControlInsetsForVideoController:
                  (MGFullScreenVideoViewController *)controller
                                                 animated:NO];
        [(MGFullScreenVideoViewController *)controller prepareForDisplay];
    } else if ([controller
                   isKindOfClass:[MGFullScreenImageViewController class]]) {
        [(MGFullScreenImageViewController *)controller preloadContent];
    }

    // Keep the fixed between-bars inset applied to whatever page is shown.
    [controller loadViewIfNeeded];
    [self applyMediaContentBarInsetsToController:controller];
    [self applyChromeBottomLimitToController:controller];
}

- (void)prepareAdjacentViewControllersAroundIndex:(NSInteger)index {
    for (NSInteger resolvedIndex = index - 2; resolvedIndex <= index + 2;
         resolvedIndex++) {
        if (resolvedIndex == index)
            continue;
        MGMediaItem *adjacentItem = [self itemAtIndex:resolvedIndex];
        if (!adjacentItem)
            continue;

        [[MGMediaCacheManager sharedManager] prefetchItem:adjacentItem];
        UIViewController *controller = [self viewControllerForIndex:resolvedIndex];
        if ([controller isKindOfClass:[MGFullScreenVideoViewController class]]) {
            [(MGFullScreenVideoViewController *)controller preloadContent];
        } else if ([controller
                       isKindOfClass:[MGFullScreenImageViewController class]]) {
            [(MGFullScreenImageViewController *)controller preloadContent];
        }
        // Pre-apply the inset so paging onto this page shows content already
        // fitted between the bars (no full-bleed flash on arrival).
        [controller loadViewIfNeeded];
        [self applyMediaContentBarInsetsToController:controller];
    }

    [self trimControllerCacheAroundIndex:index];
}

- (void)trimControllerCacheAroundIndex:(NSInteger)index {
    NSArray<NSNumber *> *cachedIndexes = self.controllerCache.allKeys.copy;
    for (NSNumber *cachedIndex in cachedIndexes) {
        NSInteger value = cachedIndex.integerValue;
        if (ABS(value - index) <= 2)
            continue;

        UIViewController *controller = self.controllerCache[cachedIndex];
        if ([controller respondsToSelector:@selector(cleanup)]) {
            [(id)controller cleanup];
        }
        [self.controllerCache removeObjectForKey:cachedIndex];
    }

    // Built items go with their page. They must be trimmed on exactly the same
    // window as the controllers, because -indexOfItem: resolves a page back to
    // its index through this dictionary.
    NSArray<NSNumber *> *builtIndexes = self.lazyItems.allKeys.copy;
    for (NSNumber *builtIndex in builtIndexes) {
        if (ABS(builtIndex.integerValue - index) <= 2)
            continue;
        [self releaseImageForItem:self.lazyItems[builtIndex]];
        [self.lazyItems removeObjectForKey:builtIndex];
    }
}

- (MGFullScreenVideoViewController *)currentVideoViewController {
    UIViewController *currentVC =
        self.pageViewController.viewControllers.firstObject;
    return [currentVC isKindOfClass:[MGFullScreenVideoViewController class]]
               ? (MGFullScreenVideoViewController *)currentVC
               : nil;
}

/// Whether the currently visible page (image or video) is zoomed in. Used to
/// suppress paging/dismiss and drive the bar material.
- (BOOL)isViewControllerZoomed:(UIViewController *)vc {
    if ([vc isKindOfClass:[MGFullScreenImageViewController class]]) {
        return ((MGFullScreenImageViewController *)vc).isZoomed;
    }
    if ([vc isKindOfClass:[MGFullScreenVideoViewController class]]) {
        return ((MGFullScreenVideoViewController *)vc).isZoomed;
    }
    return NO;
}

- (void)updatePlayerControlInsetsForVideoController:
            (MGFullScreenVideoViewController *)videoController
                                           animated:(BOOL)animated {
    CGFloat bottomBoundaryInset = 0.0;
    BOOL usesLegacyToolbar = YES;
    if (@available(iOS 26.0, *)) {
        usesLegacyToolbar = NO;
    }
    if (usesLegacyToolbar && self.isToolbarVisible && !self.previewOnly &&
        !MGFullScreenPreviewShouldInsetMediaBetweenBars()) {
        UIToolbar *toolbar = self.navigationController.toolbar;
        if (toolbar && !toolbar.hidden && toolbar.window) {
            CGRect toolbarFrame = [self.view convertRect:toolbar.bounds
                                                 fromView:toolbar];
            bottomBoundaryInset =
                MAX(0.0, CGRectGetMaxY(self.view.bounds) -
                             CGRectGetMinY(toolbarFrame));
        } else if (self.hasChromeBottomLimit) {
            bottomBoundaryInset = self.chromeBottomLimit;
        }
    }
    [videoController synchronizePlayerControlsToBottomBoundaryInset:
                         bottomBoundaryInset
                                                          animated:animated];
}

- (void)updateCurrentVideoPlayerControlInsetsAnimated:(BOOL)animated {
    MGFullScreenVideoViewController *videoController =
        [self currentVideoViewController];
    if (!videoController)
        return;
    [self updatePlayerControlInsetsForVideoController:videoController
                                             animated:animated];
}

#pragma mark - UIPageViewControllerDataSource

- (UIViewController *)pageViewController:
                          (UIPageViewController *)pageViewController
      viewControllerBeforeViewController:(UIViewController *)viewController {
    NSInteger index = [self indexOfViewController:viewController];
    if (index == NSNotFound || index == 0)
        return nil;
    return [self viewControllerForIndex:index - 1];
}

- (UIViewController *)pageViewController:
                          (UIPageViewController *)pageViewController
       viewControllerAfterViewController:(UIViewController *)viewController {
    NSInteger index = [self indexOfViewController:viewController];
    if (index == NSNotFound || index >= [self itemCount] - 1)
        return nil;
    return [self viewControllerForIndex:index + 1];
}

#pragma mark - UIPageViewControllerDelegate

- (void)pageViewController:(UIPageViewController *)pageViewController
         didFinishAnimating:(BOOL)finished
    previousViewControllers:
        (NSArray<UIViewController *> *)previousViewControllers
        transitionCompleted:(BOOL)completed {
    if (!completed)
        return;

    UIViewController *currentVC = pageViewController.viewControllers.firstObject;
    NSInteger newIndex = [self indexOfViewController:currentVC];
    if (newIndex == NSNotFound)
        return;

    _currentIndex = newIndex;
    [self updateUI];
    [self prepareViewControllerForDisplay:currentVC];
    [self prepareAdjacentViewControllersAroundIndex:newIndex];

    // Match the bar material to the newly visible page's zoom state.
    BOOL zoomed = [self isViewControllerZoomed:currentVC];
    MGMediaChromeSetBarsMaterialActive(self.navigationController, zoomed);

    for (UIViewController *prevVC in previousViewControllers) {
        if ([prevVC isKindOfClass:[MGFullScreenVideoViewController class]]) {
            [(MGFullScreenVideoViewController *)prevVC suspendPlayback];
        }
    }
}

#pragma mark - MGFullScreenContentDelegate

- (void)mediaContentDidTap:(UIViewController *)controller {
    [self toggleToolbar];
}

- (void)mediaContent:(UIViewController *)controller
    didFailWithError:(NSError *)error {
}

- (void)mediaContent:(UIViewController *)controller
    didChangeZoomState:(BOOL)isZoomed {
    // Only adapt for the visible page.
    if (controller != self.pageViewController.viewControllers.firstObject)
        return;
    MGMediaChromeSetBarsMaterialActive(self.navigationController, isZoomed);
    _pageScrollView.scrollEnabled = !isZoomed;
}

#pragma mark - Picture in Picture Handoff

- (void)mediaContentWillStartPictureInPicture:(UIViewController *)controller {
    if (self.pictureInPictureHandoffActive)
        return;
    UIViewController *presented = self.navigationController ?: self;
    if (!presented.presentingViewController)
        return;

    self.pictureInPictureHandoffActive = YES;
    self.pictureInPictureSelfRetain = self;
    self.pictureInPicturePresentation = presented;

    // Our zoom transition animates between the media and the view it was opened
    // from, which is not where this is going: the window takes the media's place.
    // Plain modal dismissal for this one trip; the delegate goes back on once the
    // viewer is restored, because it is also what drives the interactive swipe.
    presented.transitioningDelegate = nil;

    // Deliberately none of the cleanup the other dismissal paths run: the pages
    // stay built and the host's own playback stays suppressed until the window
    // closes, either straight into -mediaContentDidStopPictureInPicture: or after
    // a restore.
    [presented dismissViewControllerAnimated:YES completion:nil];
}

- (void)mediaContent:(UIViewController *)controller
    restorePictureInPictureWithCompletion:(void (^)(BOOL restored))completion {
    UIViewController *presented = self.pictureInPicturePresentation ?: (self.navigationController ?: self);
    if (!self.pictureInPictureHandoffActive || presented.presentingViewController) {
        // Never stepped aside (or already back): the content is in a window already.
        completion(presented.view.window != nil);
        return;
    }

    UIViewController *presenter = topMostController();
    if (!presenter) {
        completion(NO);
        return;
    }
    __weak typeof(self) weakSelf = self;
    [presenter presentViewController:presented
                            animated:YES
                          completion:^{
                              // Back on screen, so the zoom transition is meaningful
                              // again. It also vends the dismissal's interaction
                              // controller, and without it a swipe down dismisses the
                              // moment it starts instead of tracking the finger.
                              presented.transitioningDelegate = weakSelf;
                              completion(YES);
                          }];
}

- (void)mediaContentDidStopPictureInPicture:(UIViewController *)controller {
    if (!self.pictureInPictureHandoffActive)
        return;
    self.pictureInPictureHandoffActive = NO;

    UIViewController *presented = self.pictureInPicturePresentation;
    self.pictureInPicturePresentation = nil;
    if (presented.presentingViewController) {
        // Restored: the viewer is back on screen and owns the player again.
        [self releasePictureInPictureRetain];
        return;
    }

    // The window closed without coming back, so this is where the dismissal that
    // started the handoff actually finishes.
    [self cleanupAll];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self restorePreviewPlaybackIfNeeded];
    });
    if ([self.delegate respondsToSelector:@selector(fullScreenMediaPlayerDidDismiss)]) {
        [self.delegate fullScreenMediaPlayerDidDismiss];
    }
    [self releasePictureInPictureRetain];
}

// Dropping the self-reference inline can be the last release, running -dealloc
// inside this call. Hand it to the next main-queue turn instead.
- (void)releasePictureInPictureRetain {
    MGFullScreenMediaPlayer *retained = self.pictureInPictureSelfRetain;
    _pictureInPictureSelfRetain = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        (void)retained;
    });
}

- (void)mediaContent:(UIViewController *)controller
    didChangeLiveTextHighlight:(BOOL)highlighted {
    // Only the visible page owns the chrome; a page being torn down or preloaded
    // off screen must not fade the overlay for the photo the user is looking at.
    if (controller != self.pageViewController.viewControllers.firstObject)
        return;
    if (_liveTextHighlightActive == highlighted)
        return;
    _liveTextHighlightActive = highlighted;
    if (!_infoOverlay || _infoOverlay.hidden)
        return;
    // Match the chrome toggle so the two never look like separate events.
    [UIView animateWithDuration:UINavigationControllerHideShowBarDuration
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseInOut |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         self.infoOverlay.alpha = [self infoOverlayVisibleAlpha];
                     }
                     completion:nil];
}

#pragma mark - UI Updates

- (void)updateUI {
    [self updateCounter];
    [self updateFavoriteButton];
    [self updateGalleryOriginButton];
    [self refreshInfoOverlay];
    if (self.bulkActionsItem) {
        UIMenu *menu = [self bulkActionsMenu];
        self.bulkActionsItem.menu = menu;
        self.bulkActionsItemVisible = (menu != nil);
        [self rebuildBottomToolbarItems];
    } else if (!_isFromGallery) {
        // The save slot and Trim follow the current item's type. Gallery pages
        // rebuild through updateGalleryOriginButton.
        [self rebuildBottomToolbarItems];
    }
}

- (void)updateCounter {
    if (_isSingleItemMode) {
        MGMediaChromeSetGlassTitle(self, nil);
        return;
    }
    MGMediaChromeSetGlassTitle(
        self, [NSString stringWithFormat:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_VALUE_VALUE_FORMAT"),
                                         (long)_currentIndex + 1, (unsigned long)[self itemCount]]);
}

- (void)updateFavoriteButton {
    MGMediaItem *item = [self currentItem];
    if (_topFavoriteItem && item.galleryFile) {
        BOOL isFav = item.galleryFile.isFavorite;
        _topFavoriteItem.image = isFav ? MGMediaChromeTopBarIcon(@"heart_filled")
                                       : MGMediaChromeTopBarIcon(@"heart");
        _topFavoriteItem.tintColor =
            isFav ? [UIColor systemPinkColor] : [UIColor labelColor];
        _topFavoriteItem.accessibilityLabel = isFav ? MGL(@"GALLERY_GALLERY_UNFAVORITE_TEXT") : MGL(@"GALLERY_GALLERY_FAVORITE_TEXT");
    }
    [self updateTrailingTopBarItems];
}

- (void)showGalleryOpenFailureMessage:(NSString *)title
                     actionIdentifier:(NSString *)actionIdentifier {
    MGNotify(actionIdentifier, title,
              MGL(@"COMMON_ORIGINAL_CONTENT_UNAVAILABLE_TOAST"), @"error_filled",
              MGNotificationToneError);
}

- (void)dismissGalleryFlowForOriginOpenWithCompletion:
    (void (^)(void))completion {
    UIViewController *previewContainer = self.navigationController ?: self;
    UIViewController *galleryPresenter =
        previewContainer.presentingViewController;
    UIViewController *galleryContainer =
        galleryPresenter.navigationController ?: galleryPresenter;

    if (self.isFromGallery && galleryContainer) {
        [self cleanupAll];
        [self restorePreviewPlaybackIfNeeded];
        if ([MGGalleryManager sharedManager].isLockEnabled) {
            [[MGGalleryManager sharedManager] lockGallery];
        }
        [previewContainer
            dismissViewControllerAnimated:NO
                               completion:^{
                                   [galleryContainer
                                       dismissViewControllerAnimated:YES
                                                          completion:^{
                                                              if ([self.delegate
                                                                      respondsToSelector:
                                                                          @selector(fullScreenMediaPlayerDidDismiss)]) {
                                                                  [self.delegate
                                                                          fullScreenMediaPlayerDidDismiss];
                                                              }
                                                              if (completion) {
                                                                  completion();
                                                              }
                                                          }];
                               }];
        return;
    }

    [previewContainer
        dismissViewControllerAnimated:YES
                           completion:^{
                               [self cleanupAll];
                               dispatch_async(dispatch_get_main_queue(), ^{
                                   [self restorePreviewPlaybackIfNeeded];
                               });
                               if ([self.delegate
                                       respondsToSelector:@selector(fullScreenMediaPlayerDidDismiss)]) {
                                   [self.delegate fullScreenMediaPlayerDidDismiss];
                               }
                               if (completion) {
                                   completion();
                               }
                           }];
}

- (void)openOriginalPostForCurrentGalleryItem {
    MGGalleryFile *file = self.currentItem.galleryFile;
    __weak __typeof(self) weakSelf = self;
    // Named for what the item is, as the Gallery list does.
    NSString *failureTitle = nil;
    switch ((MGGallerySource)file.source) {
    case MGGallerySourceStories:
        failureTitle = MGL(@"GALLERY_UNABLE_OPEN_ORIGINAL_STORY_TOAST");
        break;
    case MGGallerySourceReels:
        failureTitle = MGL(@"GALLERY_UNABLE_OPEN_ORIGINAL_REEL_TOAST");
        break;
    default:
        failureTitle = MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_UNABLE_OPEN_ORIGINAL_POST_TEXT");
        break;
    }
    // The post is pushed over the player rather than replacing it, so the preview
    // stays alive behind it and would otherwise keep playing audio under the post.
    [self pauseForNavigationAway];
    // Pushed over the player, so closing the post comes back to it. See the note
    // in -openOriginalPostForFile:.
    if ([MGGalleryOriginController openOriginalPostForGalleryFile:file
                                               fromViewController:self
                                                   legacyFallback:^{
                                                       // The post is what shows next, so there is nothing to announce;
                                                       // the tap is still felt.
                                                       [weakSelf dismissGalleryFlowForOriginOpenWithCompletion:^{
                                                           MGNotificationTriggerHaptic(kMGNotificationGalleryOpenOriginal, MGNotificationToneInfo);
                                                       }];
                                                   }
                                                        onDismiss:^{
                                                            [weakSelf resumeAfterNavigationBack];
                                                        }]) {
        // Nothing to announce: the post is on screen.
    } else {
        [self showGalleryOpenFailureMessage:failureTitle
                           actionIdentifier:kMGNotificationGalleryOpenOriginal];
    }
}

- (void)openProfileForCurrentGalleryItem {
    MGGalleryFile *file = self.currentItem.galleryFile;
    // Completion, not the return value: see the note in -openProfileForFile:.
    __weak __typeof(self) weakSelf = self;
    // The profile is pushed over the player, which stays alive behind it, so its
    // audio has to be stopped explicitly.
    [self pauseForNavigationAway];
    [MGGalleryOriginController openProfileForGalleryFile:file
                                      fromViewController:self
                                              completion:^(BOOL success, BOOL didLink) {
                                                  // The profile on screen is the confirmation, so only the tap is
                                                  // felt; a link just made already posted its own notification.
                                                  if (success) {
                                                      if (!didLink)
                                                          MGNotificationTriggerHaptic(kMGNotificationGalleryOpenProfile, MGNotificationToneInfo);
                                                  } else {
                                                      [weakSelf showGalleryOpenFailureMessage:MGL(@"COMMON_UNABLE_OPEN_PROFILE_TOAST")
                                                                             actionIdentifier:kMGNotificationGalleryOpenProfile];
                                                  }
                                              }];
}

- (UIMenu *)galleryOriginMenuForCurrentItem {
    MGGalleryFile *file = self.currentItem.galleryFile;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;

    if (file.hasOpenableOriginalMedia) {
        [actions addObject:[UIAction
                               actionWithTitle:[file openOriginalActionTitle]
                                         image:MGGalleryPreviewMenuIcon(
                                                   @"external_link")
                                    identifier:nil
                                       handler:^(__unused UIAction *action) {
                                           [weakSelf
                                               openOriginalPostForCurrentGalleryItem];
                                       }]];
    }

    if (file.hasOpenableProfile) {
        [actions
            addObject:[UIAction
                          actionWithTitle:MGL(@"ALERT_ACTION_OPEN_PROFILE")
                                    image:MGGalleryPreviewMenuIcon(@"user_circle")
                               identifier:nil
                                  handler:^(__unused UIAction *action) {
                                      [weakSelf openProfileForCurrentGalleryItem];
                                  }]];
    }

    if (actions.count == 0) {
        UIAction *empty = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_NO_ORIGIN_ACTIONS_AVAILABLE")
                                              image:nil
                                         identifier:nil
                                            handler:^(__unused UIAction *action){
                                            }];
        empty.attributes = UIMenuElementAttributesDisabled;
        [actions addObject:empty];
    }

    return [UIMenu menuWithTitle:@"" children:actions];
}

- (void)performSingleGalleryOriginAction {
    MGGalleryFile *file = self.currentItem.galleryFile;
    if (file.hasOpenableProfile && !file.hasOpenableOriginalMedia) {
        [self openProfileForCurrentGalleryItem];
        return;
    }
    if (file.hasOpenableOriginalMedia && !file.hasOpenableProfile) {
        [self openOriginalPostForCurrentGalleryItem];
    }
}

#pragma mark - Trim

- (void)trimCurrentItem {
    MGMediaItem *item = [self currentItem];
    BOOL isAudio = (item.mediaType == MGMediaItemTypeAudio);
    if (!item || (item.mediaType != MGMediaItemTypeVideo && !isAudio)) {
        return;
    }
    NSURL *url = item.resolvedFileURL ?: item.fileURL;
    BOOL fromGallery = (item.galleryFile != nil);

    // Expanded Instagram video: the file on screen is the playback rendition,
    // which is usually well below the post's best quality. Hand off to the
    // action button's flow so the cut (and any single frame) renders from the
    // quality the download settings pick, scrubbing the on-screen copy meanwhile.
    if (!fromGallery && !isAudio && item.sourceMediaObject && item.fileURL && !item.fileURL.isFileURL) {
        [[self currentVideoViewController] suspendPlayback];
        [MGTrimEntry beginTrimAndSaveForMediaObject:item.sourceMediaObject
                                            photoURL:nil
                                            videoURL:item.fileURL
                                        localFileURL:url
                                      localSourceURL:item.fileURL
                                            metadata:[self metadataForCurrentItem]
                                           presenter:self];
        return;
    }

    if (!url || ![[NSFileManager defaultManager] fileExistsAtPath:url.path]) {
        MGNotify(@"mg.trim.preview", MGL(@"MEDIA_TRIM_CANNOT_TRIM_TOAST"),
                  MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_MEDIA_FILE_UNAVAILABLE_TEXT"), @"error_filled",
                  MGNotificationToneError);
        return;
    }
    // Pause the preview's playback so its audio stops while the editor is open.
    [[self currentVideoViewController] suspendPlayback];

    MGTrimConfiguration *config = isAudio
                                       ? [MGTrimConfiguration configurationWithAudioURL:url]
                                       : [MGTrimConfiguration configurationWithVideoURL:url];

    // Gallery-origin files keep the Replace / Save-as-Copy flow (handled after
    // dismiss). Other media (audio, or video with no remote source) instead pick
    // a destination in-editor — Photos / Gallery / Share / Copy — exactly like the
    // "Trim & Save" action button, so it no longer silently dumps a copy into the
    // Gallery (and carries source attribution so the filename isn't media_other_...).
    if (!fromGallery) {
        NSMutableArray<MGTrimDoneOption *> *options = [NSMutableArray array];
        // Photos can't hold an audio file, so for audio offer "Save Audio to Files"
        // (broadly available for audio) in its place.
        if (isAudio) {
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES") identifier:@"files" iconName:@"audio_download"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"ALERT_ACTION_SHARE_AUDIO") identifier:@"share" iconName:@"share"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_COPY_AUDIO_TEXT") identifier:@"clipboard" iconName:@"copy"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY") identifier:@"gallery" iconName:@"martygram_gallery"]];
        } else {
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT") identifier:@"photos" iconName:@"download"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"ALERT_ACTION_SHARE") identifier:@"share" iconName:@"share"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT") identifier:@"clipboard" iconName:@"copy"]];
            [options addObject:[MGTrimDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT") identifier:@"gallery" iconName:@"martygram_gallery"]];
        }
        config.doneOptions = options;
    }

    __weak typeof(self) weakSelf = self;
    [MGTrimEditorViewController presentWithConfiguration:config
                                                     from:self
                                               completion:^(MGTrimResult *result) {
                                                   if (!result) {
                                                       return; // Cancelled.
                                                   }
                                                   if (fromGallery) {
                                                       [weakSelf saveTrimResultToGallery:result fromItem:item];
                                                   } else {
                                                       [MGTrimSaveCoordinator routeResult:result
                                                                             toDestination:(result.destinationTag ?: @"gallery")
                                                                                           metadata:item.galleryMetadata
                                                                                 presenter:weakSelf
                                                                              existingPill:nil
                                                                                completion:nil];
                                                   }
                                               }];
}

#pragma mark - Edit (photo)

- (void)editCurrentItem {
    MGMediaItem *item = [self currentItem];
    if (!item || item.mediaType != MGMediaItemTypeImage) {
        return;
    }

    BOOL fromGallery = (item.galleryFile != nil);

    // Resolve a source image. Gallery items decode from disk (freshest after an
    // in-place Replace). Expanded Instagram photos (feed/stories/DMs) reuse the
    // bitmap already on screen; if that's somehow missing, hand off to the
    // download+edit entry (which fetches the remote original).
    UIImage *source = nil;
    if (fromGallery) {
        NSURL *url = [item.galleryFile fileURL];
        source = url ? [UIImage imageWithContentsOfFile:url.path] : nil;
    } else {
        // Reuse the bitmap that's already been fetched for display (the cache
        // manager keeps a local copy) so we don't re-download what's on screen.
        source = item.image;
        if (!source) {
            NSURL *cached = [[MGMediaCacheManager sharedManager] bestAvailableFileURLForItem:item];
            NSURL *url = cached ?: item.resolvedFileURL ?
                                                        : item.fileURL;
            if (url.isFileURL)
                source = [UIImage imageWithContentsOfFile:url.path];
        }
    }

    // An expanded Instagram photo goes through the Edit & Save entry, which picks the
    // source by the photo quality preference (asking when it is Always Ask) and only
    // reuses the on-screen bitmap when that choice is the file already displayed.
    if (!fromGallery && item.sourceMediaObject && item.fileURL && !item.fileURL.isFileURL) {
        __weak typeof(self) weakSelf = self;
        if ([self beginFetching4KCandidatesForItem:item
                                        identifier:kMGActionEditSave
                                             retry:^{
                                                 [weakSelf editCurrentItem];
                                             }]) {
            return;
        }
        [MGPhotoEditEntry beginEditAndSaveForMediaObject:item.sourceMediaObject
                                                 photoURL:item.fileURL
                                           displayedImage:source
                                                 metadata:item.galleryMetadata
                                                presenter:self];
        return;
    }

    if (!source) {
        if (!fromGallery) {
            [MGPhotoEditEntry beginEditAndSaveForMediaObject:item.sourceMediaObject
                                                     photoURL:(item.resolvedFileURL ?: item.fileURL)
                                                              metadata:item.galleryMetadata
                                                    presenter:self];
            return;
        }
        MGNotify(@"mg.photoedit.load", MGL(@"GALLERY_GALLERY_CANNOT_EDIT_TEXT"),
                  MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_IMAGE_FILE_UNAVAILABLE_TEXT"), @"error_filled",
                  MGNotificationToneError);
        return;
    }

    __weak typeof(self) weakSelf = self;
    if (fromGallery) {
        // Gallery origin: edit, then offer Replace / Save-as-Copy and re-display.
        [MGPhotoEditorViewController presentWithSourceImage:source
                                               configuration:[MGPhotoEditorConfiguration freeformConfiguration]
                                                        from:self
                                                  completion:^(UIImage *edited) {
                                                      if (!edited)
                                                          return;
                                                      [MGTrimSaveCoordinator saveEditedImage:edited
                                                                                   originFile:item.galleryFile
                                                                               fallbackSource:(MGGallerySource)item.gallerySaveSource
                                                                                   folderPath:nil
                                                                                    presenter:weakSelf
                                                                                   completion:^(BOOL didChange) {
                                                                                       // On a Replace, the current item's media changed on disk; re-display it so
                                                                                       // the preview shows the edit without needing to reopen the viewer. (On a
                                                                                       // Copy the media is unchanged, so this harmlessly re-shows the original.)
                                                                                       if (didChange)
                                                                                           [weakSelf refreshDisplayedImageForItem:item];
                                                                                   }];
                                                  }];
        return;
    }

    // Non-gallery expanded media: pick a destination in-editor (Photos / Gallery /
    // Share / Copy), mirroring the "Edit & Save" action button and the non-gallery
    // trim flow — no silent Gallery dump.
    MGPhotoEditorConfiguration *config = [MGPhotoEditorConfiguration freeformConfiguration];
    config.doneOptions = @[
        [MGPhotoEditorDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT")
                                       identifier:@"photos"
                                         iconName:@"download"],
        [MGPhotoEditorDoneOption optionWithTitle:MGL(@"ALERT_ACTION_SHARE")
                                       identifier:@"share"
                                         iconName:@"share"],
        [MGPhotoEditorDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT")
                                       identifier:@"clipboard"
                                         iconName:@"copy"],
        [MGPhotoEditorDoneOption optionWithTitle:MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT")
                                       identifier:@"gallery"
                                         iconName:@"martygram_gallery"],
    ];
    [MGPhotoEditorViewController presentWithSourceImage:source
                                           configuration:config
                                                    from:self
                                   destinationCompletion:^(UIImage *edited, NSString *destinationTag) {
                                       if (!edited)
                                           return;
                                       [MGTrimSaveCoordinator routeEditedImage:edited
                                                                  toDestination:(destinationTag ?: @"gallery")
                                                                                metadata:item.galleryMetadata
                                                                      presenter:weakSelf
                                                                     completion:nil];
                                   }];
}

// Re-decodes the item's media straight from disk (bypassing the in-memory /
// cached image, which the edit made stale) and re-displays it in the current
// image page.
- (void)refreshDisplayedImageForItem:(MGMediaItem *)item {
    if (!item)
        return;
    NSURL *url = item.galleryFile ? [item.galleryFile fileURL] : (item.resolvedFileURL ?: item.fileURL);
    UIImage *fresh = url ? [UIImage imageWithContentsOfFile:url.path] : nil;
    if (!fresh)
        return;
    [self syncItemFileURLToGalleryFile:item];
    item.image = fresh;
    UIViewController *currentVC = self.pageViewController.viewControllers.firstObject;
    if ([currentVC isKindOfClass:[MGFullScreenImageViewController class]] &&
        ((MGFullScreenImageViewController *)currentVC).mediaItem == item) {
        [(MGFullScreenImageViewController *)currentVC preloadContent];
    }
}

- (void)saveTrimResultToGallery:(MGTrimResult *)result
                       fromItem:(MGMediaItem *)item {
    // When the trimmed video came from the Gallery, the coordinator may offer to
    // replace the original in place; otherwise it saves a new copy.
    __weak typeof(self) weakSelf = self;
    [MGTrimSaveCoordinator saveResult:result
                            originFile:item.galleryFile
                        fallbackSource:(MGGallerySource)item.gallerySaveSource
                            folderPath:nil
                             presenter:self
                            completion:^(BOOL didChange) {
                                // A Replace renames the file on disk; resync the item's canonical URL so a
                                // follow-up Trim/Edit doesn't resolve the stale (deleted) original path, and
                                // reload the live player so it stops playing the now-replaced original.
                                if (didChange) {
                                    [weakSelf syncItemFileURLToGalleryFile:item];
                                    [weakSelf refreshDisplayedVideoForItem:item];
                                }
                            }];
}

// Rebuilds the on-screen video/audio player from the item's live Gallery path
// after an in-place Replace (the AVPlayer otherwise keeps the old asset until
// the page is re-prepared). Mirrors refreshDisplayedImageForItem: for stills.
- (void)refreshDisplayedVideoForItem:(MGMediaItem *)item {
    if (!item.galleryFile)
        return;
    NSURL *url = [item.galleryFile fileURL];
    if (!url)
        return;
    MGFullScreenVideoViewController *videoVC = [self currentVideoViewController];
    if (videoVC && videoVC.mediaItem == item) {
        [videoVC reloadWithFileURL:url];
    }
}

// After an in-place Gallery Replace the media is renamed on disk, leaving
// item.fileURL pointing at the deleted original. Repoint it at the live gallery
// path so subsequent Edit/Trim/save actions resolve the new file.
- (void)syncItemFileURLToGalleryFile:(MGMediaItem *)item {
    if (!item.galleryFile)
        return;
    NSURL *url = [item.galleryFile fileURL];
    if (!url)
        return;
    item.fileURL = url;
    item.resolvedFileURL = nil;
}

- (void)updateGalleryOriginButton {
    if (!_galleryOriginItem)
        return;

    MGGalleryFile *file = self.currentItem.galleryFile;
    BOOL hasOriginal = file.hasOpenableOriginalMedia;
    BOOL hasProfile = file.hasOpenableProfile;
    NSInteger actionCount = (hasOriginal ? 1 : 0) + (hasProfile ? 1 : 0);

    _galleryOriginItemVisible = (file != nil);
    _galleryOriginItem.target = nil;
    _galleryOriginItem.action = nil;

    // With neither a profile nor a post to open there is nothing to offer.
    if (actionCount <= 0) {
        _galleryOriginItemVisible = NO;
        _galleryOriginItem.menu = nil;
        [self rebuildBottomToolbarItems];
        return;
    }

    _galleryOriginItem.enabled = YES;

    if (actionCount == 1) {
        NSString *resourceName = hasProfile ? @"user_circle" : @"external_link";
        NSString *label = hasProfile ? MGL(@"ALERT_ACTION_OPEN_PROFILE") : [self.currentItem.galleryFile openOriginalActionTitle];
        _galleryOriginItem.image = MGMediaChromeBottomBarIcon(resourceName);
        _galleryOriginItem.accessibilityLabel = label;
        _galleryOriginItem.menu = nil;
        _galleryOriginItem.target = self;
        _galleryOriginItem.action = @selector(performSingleGalleryOriginAction);
        [self rebuildBottomToolbarItems];
        return;
    }

    _galleryOriginItem.image = MGMediaChromeBottomBarIcon(@"more");
    _galleryOriginItem.accessibilityLabel = MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT");
    _galleryOriginItem.menu = [self galleryOriginMenuForCurrentItem];
    [self rebuildBottomToolbarItems];
}

#pragma mark - Toolbar Toggle

- (void)toggleToolbar {
    _isToolbarVisible = !_isToolbarVisible;
    UINavigationController *navigationController = self.navigationController;
    BOOL visible = _isToolbarVisible;

    navigationController.navigationBar.userInteractionEnabled = visible;
    navigationController.toolbar.userInteractionEnabled = visible;
    [self updateCurrentVideoPlayerControlInsetsAnimated:YES];

    // Expand the media to full-screen when hiding the chrome, or back between the
    // bars when showing it. The inset is decoupled from the safe area (driven by
    // explicit constraint constants), so it animates smoothly in lockstep with
    // the bars below.
    self.chromeToggleInProgress = YES;
    self.currentContentInsets =
        visible ? self.mediaContentBarInsets : UIEdgeInsetsZero;

    // Slide the bars in/out via the navigation controller's own hide transition.
    // This is OS-agnostic: it works identically on every version, including iOS
    // 26's floating glass toolbar (which ignores alpha), so there's no per-OS
    // special-casing. Content resize runs at the matching system bar duration.
    navigationController.navigationBar.alpha = 1.0;
    navigationController.toolbar.alpha = 1.0;
    [navigationController setNavigationBarHidden:!visible animated:YES];
    // Preview mode never has a bottom toolbar; keep it hidden when toggling chrome.
    [navigationController setToolbarHidden:(_previewOnly ? YES : !visible) animated:YES];

    [UIView animateWithDuration:UINavigationControllerHideShowBarDuration
        delay:0.0
        options:UIViewAnimationOptionCurveEaseInOut |
                UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            [self setNeedsStatusBarAppearanceUpdate];
            [navigationController setNeedsStatusBarAppearanceUpdate];
            self.infoOverlay.alpha =
                (visible && !self.liveTextHighlightActive) ? 1.0 : 0.0;
            for (UIViewController *controller in self.pageViewController
                     .viewControllers) {
                [self applyMediaContentBarInsetsToController:controller];
            }
        }
        completion:^(__unused BOOL finished) {
            self.chromeToggleInProgress = NO;
            [self updateCurrentVideoPlayerControlInsetsAnimated:NO];
        }];
}

#pragma mark - Current Item

- (MGMediaItem *)currentItem {
    return [self itemAtIndex:_currentIndex];
}

- (NSURL *)currentFileURL {
    MGMediaItem *item = [self currentItem];
    NSURL *bestURL =
        [[MGMediaCacheManager sharedManager] bestAvailableFileURLForItem:item];
    return bestURL ?: item.fileURL;
}

- (NSURL *)currentOperationURL {
    MGMediaItem *item = [self currentItem];
    if (item.fileURL && !item.fileURL.isFileURL) {
        return item.fileURL;
    }
    return [self currentFileURL];
}

- (MGGallerySaveMetadata *)metadataForMediaItem:(MGMediaItem *)item {
    if (item.galleryMetadata) {
        if (item.sourceMediaObject && !item.galleryMetadata.importPostedDate) {
            NSString *preservedURL = [item.galleryMetadata.sourceMediaURLString copy];
            [MGGalleryOriginController populateMetadata:item.galleryMetadata
                                               fromMedia:item.sourceMediaObject];
            if (preservedURL.length > 0 && [preservedURL containsString:@"img_index"]) {
                item.galleryMetadata.sourceMediaURLString = preservedURL;
            }
        }
        return item.galleryMetadata;
    }

    if (item.title.length == 0 && item.gallerySaveSource < 0) {
        return nil;
    }

    MGGallerySaveMetadata *meta = [[MGGallerySaveMetadata alloc] init];
    MGGallerySource fallbackSource =
        MGGallerySourceForPlaybackSource(self.playbackSource);
    meta.source = item.gallerySaveSource >= 0 ? (int16_t)item.gallerySaveSource
                                              : (int16_t)fallbackSource;
    if (item.title.length > 0) {
        meta.sourceUsername = item.title;
    }
    if (item.sourceMediaObject) {
        [MGGalleryOriginController populateMetadata:meta
                                           fromMedia:item.sourceMediaObject];
    }
    return meta;
}

static MGAudioSource MGAudioSourceForGallerySource(MGGallerySource source) {
    switch (source) {
    case MGGallerySourceFeed:
        return MGAudioSourceFeed;
    case MGGallerySourceReels:
        return MGAudioSourceReels;
    case MGGallerySourceStories:
        return MGAudioSourceStories;
    case MGGallerySourceDMs:
        return MGAudioSourceDMs;
    case MGGallerySourceAudioPage:
        return MGAudioSourceAudioPage;
    default:
        return MGAudioSourceOther;
    }
}

// Audio leaves the player through the audio pipeline, never the photo/video one:
// an audio page's track is often an audio-only .mp4, which the generic paths file
// as a video by its extension. The audio flow converts anything that is not
// already an audio file to .m4a and saves it as audio. Returns NO for other items.
- (BOOL)performAudioActionForCurrentItem:(MGAudioAction)action identifier:(NSString *)identifier {
    MGMediaItem *item = [self currentItem];
    if (item.mediaType != MGMediaItemTypeAudio)
        return NO;
    NSURL *url = [self currentOperationURL];
    if (!url)
        return YES;
    MGGallerySaveMetadata *meta = [self metadataForCurrentItem];
    MGGallerySource gallerySource = meta ? (MGGallerySource)meta.source : MGGallerySourceForPlaybackSource(self.playbackSource);
    MGAudioItem *audio = [MGAudioItem itemWithURL:url source:MGAudioSourceForGallerySource(gallerySource)];
    audio.artist = meta.sourceUsername;
    audio.title = meta.customName ?: item.galleryFile.customName;
    audio.mediaIdentifier = meta.sourceMediaPK;
    [MGAudioDownloadCoordinator performAction:action
                                          item:audio
                                     presenter:self
                                    sourceView:[self bottomBarAnchorView]
                                      metadata:meta
                        notificationIdentifier:identifier];
    return YES;
}

// Audio's stand-in for Save to Photos.
- (void)saveAudioToFiles {
    [self performAudioActionForCurrentItem:MGAudioActionSaveToFiles identifier:kMGNotificationDownloadAudio];
}

// Copies the played file as audio. A track not cached locally has nothing to copy.
- (BOOL)copyAudioForCurrentItem {
    MGMediaItem *item = [self currentItem];
    if (item.mediaType != MGMediaItemTypeAudio)
        return NO;
    NSURL *url = [self currentFileURL];
    NSData *data = url.isFileURL ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil] : nil;
    if (!data) {
        MGNotify(kMGNotificationMediaPreviewCopy, MGL(@"MEDIA_TRIM_TRIM_SAVE_COORDINATOR_COULD_NOT_COPY_AUDIO_TEXT"), nil,
                  @"error_filled", MGNotificationToneError);
        return YES;
    }
    UTType *type = [UTType typeWithFilenameExtension:url.pathExtension.lowercaseString];
    // An audio-only .mp4 is MPEG-4 audio, not a movie.
    if (!type || ![type conformsToType:UTTypeAudio])
        type = UTTypeMPEG4Audio;
    [UIPasteboard generalPasteboard].items = @[ @{type.identifier : data} ];
    MGNotify(kMGNotificationMediaPreviewCopy, MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_COPIED_AUDIO_CLIPBOARD_TEXT"), nil,
              @"circle_check_filled", MGNotificationToneSuccess);
    return YES;
}

- (MGGallerySaveMetadata *)metadataForCurrentItem {
    return [self metadataForMediaItem:[self currentItem]];
}

- (void)showCompletedPillForActionIdentifier:(NSString *)identifier
                                       title:(NSString *)title
                                    subtitle:(NSString *)subtitle
                                completedTap:(void (^)(void))completedTap {
    MGNotificationPillView *pill = MGNotifyProgress(identifier, title, nil);
    if (!pill) {
        MGNotificationTriggerHaptic(identifier, MGNotificationToneSuccess);
        return;
    }
    [pill setProgress:1.0f animated:NO];
    [pill showSuccessWithTitle:title subtitle:subtitle icon:nil];
    pill.onTapWhenCompleted = completedTap;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW,
                      (int64_t)(MGNotificationPillDuration() * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            [pill dismiss];
        });
}

// Cleanup of `fileURL` is deliberately not ours, even when the caller just staged it: the
// submission is asynchronous (a duplicate prompt can hold it up indefinitely). The download
// scheduler consumes sources in tmp and clears them with the job; anything else, such as a
// Gallery original, is copied into the job's staging directory and left untouched.
- (void)saveLocalFileURLToPhotos:(NSURL *)fileURL {
    if (!fileURL)
        return;

    MGMediaItem *item = [self currentItem];
    MGGallerySaveMetadata *meta = [self metadataForCurrentItem];
    NSString *ext =
        fileURL.pathExtension.length
            ? fileURL.pathExtension
            : (item.mediaType == MGMediaItemTypeVideo ? @"mp4" : @"jpg");
    [MGDownloadHelpers
        submitLocalFileURL:fileURL
                 extension:ext
               destination:MGDownloadDestinationPhotos
                  metadata:meta
            notificationID:kMGNotificationMediaPreviewSavePhotos
                 presenter:self
                anchorView:[self bottomBarAnchorView]
             sourceSurface:MGDownloadSurfaceForPlaybackSource(
                               self.playbackSource)];
}

#pragma mark - Playback Suppression

- (BOOL)shouldUseLifecycleSuppressingPresentation {
    if (self.isFromGallery) {
        return YES;
    }

    switch (self.playbackSource) {
    case MGFullScreenPlaybackSourceFeed:
    case MGFullScreenPlaybackSourceReels:
    case MGFullScreenPlaybackSourceProfile:
    case MGFullScreenPlaybackSourceStories:
    case MGFullScreenPlaybackSourceDirect:
    case MGFullScreenPlaybackSourceInstants:
        return YES;
    case MGFullScreenPlaybackSourceUnknown:
    default:
        return NO;
    }
}

- (BOOL)shouldUseExplicitPlaybackCallbacks {
    switch (self.playbackSource) {
    case MGFullScreenPlaybackSourceStories:
    case MGFullScreenPlaybackSourceDirect:
    case MGFullScreenPlaybackSourceInstants:
        return YES;
    case MGFullScreenPlaybackSourceFeed:
    case MGFullScreenPlaybackSourceReels:
    case MGFullScreenPlaybackSourceProfile:
    case MGFullScreenPlaybackSourceUnknown:
    default:
        return NO;
    }
}

- (void)beginPreviewPlaybackSuppressionIfNeeded {
    if ([self shouldUseExplicitPlaybackCallbacks] && self.pausePlaybackBlock &&
        !self.explicitPlaybackPauseActive) {
        self.pausePlaybackBlock();
        self.explicitPlaybackPauseActive = YES;
    }
}

- (void)restorePreviewPlaybackIfNeeded {
    if (self.explicitPlaybackPauseActive && self.resumePlaybackBlock) {
        self.resumePlaybackBlock();
    }
    self.explicitPlaybackPauseActive = NO;
}

#pragma mark - Actions

- (void)closeTapped {
    UIViewController *dismissTarget = self.navigationController ?: self;
    [dismissTarget
        dismissViewControllerAnimated:YES
                           completion:^{
                               [self cleanupAll];
                               dispatch_async(dispatch_get_main_queue(), ^{
                                   [self restorePreviewPlaybackIfNeeded];
                               });
                               if ([self.delegate
                                       respondsToSelector:@selector(fullScreenMediaPlayerDidDismiss)]) {
                                   [self.delegate fullScreenMediaPlayerDidDismiss];
                               }
                           }];
}

- (void)favoriteTapped {
    MGMediaItem *item = [self currentItem];
    if (!item.galleryFile)
        return;

    item.galleryFile.isFavorite = !item.galleryFile.isFavorite;
    [[MGGalleryCoreDataStack shared] saveContext];
    [self updateFavoriteButton];

    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
}

// Bulk actions ("Download All") only exist off the gallery -- the gallery grid has
// its own selection mode -- so these walk the eager item list directly. Gallery
// playback leaves `items` nil and builds pages lazily instead (see -itemAtIndex:).
- (NSArray<MGDownloadItemRequest *> *)bulkDownloadItemsForPreview {
    NSMutableArray<MGDownloadItemRequest *> *items = [NSMutableArray array];
    NSInteger index = 0;
    for (MGMediaItem *mediaItem in self.items) {
        MGDownloadMediaKind kind = (mediaItem.mediaType == MGMediaItemTypeVideo)
                                        ? MGDownloadMediaKindVideo
                                        : MGDownloadMediaKindImage;
        MGGallerySaveMetadata *metadata = [self metadataForMediaItem:mediaItem];
        if (mediaItem.image && !mediaItem.fileURL) {
            NSString *staged =
                [MGDownloadHelpers stageImageForDownload:mediaItem.image];
            if (staged) {
                MGDownloadItemRequest *req = [MGDownloadItemRequest
                    itemWithLocalPath:staged
                            mediaKind:MGDownloadMediaKindImage];
                req.preferredFileExtension = @"png";
                req.metadata = metadata;
                req.index = index;
                req.expectedFilenameStem = [[MGDownloadHelpers
                    preferredFilenameForURL:[NSURL fileURLWithPath:staged]
                                  mediaKind:MGDownloadMediaKindImage
                                   metadata:metadata]
                    stringByDeletingPathExtension];
                [items addObject:req];
            }
            index++;
            continue;
        }
        NSURL *resolvedURL = [[MGMediaCacheManager sharedManager]
                                 bestAvailableFileURLForItem:mediaItem]
                                 ?: mediaItem.fileURL;
        if (!resolvedURL) {
            index++;
            continue;
        }
        NSString *extension =
            resolvedURL.pathExtension.length > 0
                ? resolvedURL.pathExtension
                : (kind == MGDownloadMediaKindVideo ? @"mp4" : @"jpg");
        MGDownloadItemRequest *req =
            resolvedURL.isFileURL
                ? [MGDownloadItemRequest itemWithLocalPath:resolvedURL.path
                                                  mediaKind:kind]
                : [MGDownloadItemRequest itemWithRemoteURL:resolvedURL
                                                  mediaKind:kind];
        req.preferredFileExtension = extension;
        req.metadata = metadata;
        req.index = index;
        req.linkString = [self downloadLinkStringForItem:mediaItem]
                             ?: resolvedURL.absoluteString;
        req.expectedFilenameStem = [[MGDownloadHelpers
            preferredFilenameForURL:resolvedURL
                          mediaKind:kind
                           metadata:metadata]
            stringByDeletingPathExtension];
        [items addObject:req];
        index++;
    }
    return items;
}

// Remote photos and videos with a source media pick their link through the
// download-quality preferences, like a download does. Local files, audio and bare
// URLs copy as they are.
- (nullable NSString *)downloadLinkStringForItem:(MGMediaItem *)item {
    NSURL *fileURL = item.fileURL;
    BOOL isImage = item.mediaType == MGMediaItemTypeImage;
    BOOL isVideo = item.mediaType == MGMediaItemTypeVideo;
    if (item.sourceMediaObject && fileURL && !fileURL.isFileURL && (isImage || isVideo)) {
        NSURL *linkURL = [MGMediaQualityManager downloadLinkURLForMediaObject:item.sourceMediaObject
                                                                      photoURL:isImage ? fileURL : nil
                                                                      videoURL:isVideo ? fileURL : nil
                                                          photoQualityOverride:nil];
        if (linkURL.absoluteString.length > 0)
            return linkURL.absoluteString;
    }
    NSString *linkString = fileURL.absoluteString;
    if (linkString.length == 0) {
        linkString = [[MGMediaCacheManager sharedManager] bestAvailableFileURLForItem:item].absoluteString;
    }
    return linkString.length > 0 ? linkString : nil;
}

- (NSArray<NSString *> *)bulkDownloadLinksForPreview {
    NSMutableOrderedSet<NSString *> *links = [NSMutableOrderedSet orderedSet];
    for (MGMediaItem *item in self.items) {
        NSString *linkString = [self downloadLinkStringForItem:item];
        if (linkString.length > 0) {
            [links addObject:linkString];
        }
    }
    return links.array;
}

- (void)copyAllDownloadLinks {
    __weak typeof(self) weakSelf = self;
    if ([self beginFetching4KCandidatesForItem:[self currentItem]
                                    identifier:kMGActionCopyDownloadLink
                                         retry:^{
                                             [weakSelf copyAllDownloadLinks];
                                         }]) {
        return;
    }
    [self copyDownloadLinks:[self bulkDownloadLinksForPreview]];
}

- (void)copyDownloadLinksForItems:(NSArray<MGDownloadItemRequest *> *)items {
    NSMutableOrderedSet<NSString *> *links = [NSMutableOrderedSet orderedSet];
    for (MGDownloadItemRequest *req in items) {
        if (req.linkString.length > 0) {
            [links addObject:req.linkString];
        }
    }
    [self copyDownloadLinks:links.array];
}

- (void)copyDownloadLinks:(NSArray<NSString *> *)links {
    [[MGNotificationCenter shared] dismissTransientProgressPill];
    if (links.count == 0) {
        MGNotify(kMGActionCopyDownloadLink, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_LINKS_AVAILABLE_TEXT"), nil,
                  @"error_filled", MGNotificationToneError);
        return;
    }

    [UIPasteboard generalPasteboard].string =
        [links componentsJoinedByString:@"\n"];
    BOOL plural = links.count > 1;
    MGNotify(
        kMGActionCopyDownloadLink,
        MGCopiedDownloadURLTitleForPlaybackSource(self.playbackSource, plural),
        plural ? MGLP(@"COMMON_ITEM_COUNT", (NSInteger)links.count) : nil,
        @"circle_check_filled", MGNotificationToneSuccess);
}

- (void)copyDownloadURLForCurrentItem {
    MGMediaItem *item = [self currentItem];
    __weak typeof(self) weakSelf = self;
    if ([self beginFetching4KCandidatesForItem:item
                                    identifier:kMGActionCopyDownloadLink
                                         retry:^{
                                             [weakSelf copyDownloadURLForCurrentItem];
                                         }]) {
        return;
    }
    NSURL *fileURL = item.fileURL;
    BOOL isImage = item.mediaType == MGMediaItemTypeImage;
    BOOL isVideo = item.mediaType == MGMediaItemTypeVideo;
    if (item.sourceMediaObject && fileURL && !fileURL.isFileURL && (isImage || isVideo)) {
        [[MGNotificationCenter shared] dismissTransientProgressPill];
        [MGMediaQualityManager resolveDownloadLinkForMediaObject:item.sourceMediaObject
                                                         photoURL:isImage ? fileURL : nil
                                                         videoURL:isVideo ? fileURL : nil
                                                        presenter:self
                                                       sourceView:[self bottomBarAnchorView]
                                                       completion:^(NSURL *url) {
                                                           NSString *linkString = url.absoluteString;
                                                           [weakSelf copyDownloadLinks:linkString.length > 0 ? @[ linkString ] : @[]];
                                                       }];
        return;
    }
    NSString *linkString = [self downloadLinkStringForItem:item];
    [self copyDownloadLinks:linkString.length > 0 ? @[ linkString ] : @[]];
}

// Bulk saves of Instagram media go through the action button's batch path, so the
// photo-quality setting, Always Ask and 4K apply exactly as they do there. Falls back
// (returns NO) for local files, rendered images, and Gallery items, which have no
// Instagram media to re-resolve. Copy Download URLs is handled here too.
- (BOOL)performNativeBulkIdentifier:(NSString *)identifier
                       forBulkItems:(NSArray<MGDownloadItemRequest *> *)bulkItems
                      sourceSurface:(MGDownloadSourceSurface)surface {
    if (_isFromGallery || bulkItems.count == 0)
        return NO;
    NSMutableArray *mediaObjects = [NSMutableArray arrayWithCapacity:bulkItems.count];
    id parentMedia = nil;
    NSString *username = nil;
    for (MGDownloadItemRequest *req in bulkItems) {
        MGMediaItem *mediaItem = [self itemAtIndex:req.index];
        if (!mediaItem.sourceMediaObject)
            return NO;
        [mediaObjects addObject:mediaItem.sourceMediaObject];
        parentMedia = parentMedia ?: mediaItem.parentMediaObject;
        username = username ?: (mediaItem.title.length ? mediaItem.title : mediaItem.galleryMetadata.sourceUsername);
    }
    return MGPerformBulkDownloadForMediaObjects(mediaObjects,
                                                 MGActionButtonSourceForPlaybackSource(self.playbackSource),
                                                 username,
                                                 parentMedia,
                                                 identifier,
                                                 self,
                                                 [self bottomBarAnchorView],
                                                 surface);
}

- (UIMenu *)bulkActionsMenu {
    NSArray<MGDownloadItemRequest *> *bulkItems =
        [self bulkDownloadItemsForPreview];
    if (bulkItems.count < 2)
        return nil;

    MGActionButtonSource source =
        MGActionButtonSourceForPlaybackSource(self.playbackSource);
    NSArray<NSString *> *identifiers =
        MGConfiguredBulkActionIdentifiersForSource(source);
    if (identifiers.count == 0)
        return nil;

    MGDownloadSourceSurface surface =
        MGDownloadSurfaceForPlaybackSource(self.playbackSource);
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    for (NSString *identifier in identifiers) {
        NSString *title = MGActionButtonTitleForIdentifier(identifier);
        UIImage *image = MGActionButtonMenuIconForIdentifier(identifier, 22.0);
        UIAction *action = [UIAction
            actionWithTitle:title
                      image:image
                 identifier:nil
                    handler:^(__unused UIAction *a) {
                        typeof(self) strongSelf = weakSelf;
                        if (!strongSelf)
                            return;
                        if ([strongSelf performNativeBulkIdentifier:identifier
                                                       forBulkItems:bulkItems
                                                      sourceSurface:surface])
                            return;
                        if (![MGDownloadHelpers
                                performBulkDownloadIdentifier:identifier
                                                        items:bulkItems
                                                    presenter:strongSelf
                                                   anchorView:[strongSelf
                                                                  bottomBarAnchorView]
                                                sourceSurface:surface]) {
                            if ([identifier
                                    isEqualToString:kMGActionDownloadAllLinks]) {
                                [strongSelf copyAllDownloadLinks];
                            }
                        }
                    }];
        [children addObject:action];
    }

    // Mirror the action-button bulk menu: let the user hand-pick a subset.
    UIAction *selectMediaAction = [UIAction
        actionWithTitle:[NSString stringWithFormat:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_SELECT_MEDIA_VALUE_FORMAT"),
                                                   (unsigned long)bulkItems.count]
                  image:[MGAssetUtils menuIconNamed:@"carousel"]
             identifier:nil
                handler:^(__unused UIAction *a) {
                    typeof(self) strongSelf = weakSelf;
                    if (strongSelf)
                        [strongSelf presentBulkSelectionForItems:bulkItems
                                                     identifiers:identifiers
                                                   sourceSurface:surface];
                }];
    UIMenu *selectGroup = [UIMenu menuWithTitle:@""
                                          image:nil
                                     identifier:nil
                                        options:UIMenuOptionsDisplayInline
                                       children:@[ selectMediaAction ]];
    UIMenu *destinationGroup = [UIMenu menuWithTitle:@""
                                               image:nil
                                          identifier:nil
                                             options:UIMenuOptionsDisplayInline
                                            children:children];
    return [UIMenu menuWithTitle:@"" children:@[ destinationGroup, selectGroup ]];
}

- (void)presentBulkSelectionForItems:(NSArray<MGDownloadItemRequest *> *)bulkItems
                         identifiers:(NSArray<NSString *> *)identifiers
                       sourceSurface:(MGDownloadSourceSurface)surface {
    // Build the destination buttons and selection thumbnails 1:1 with bulkItems.
    // The picker's bottom toolbar uses a fixed order matching the preview screen's
    // own toolbar (download, share, copy, gallery, url), independent of the user's
    // configured bulk-action order; only the actually-available destinations show.
    NSArray<NSString *> *selectMediaOrder = @[
        kMGActionDownloadAllLibrary, kMGActionDownloadAllShare,
        kMGActionDownloadAllClipboard, kMGActionDownloadAllGallery,
        kMGActionDownloadAllLinks
    ];
    NSMutableArray<MGBulkSelectionDestination *> *destinations =
        [NSMutableArray array];
    for (NSString *identifier in selectMediaOrder) {
        if (![identifiers containsObject:identifier])
            continue;
        [destinations
            addObject:[MGBulkSelectionDestination
                          destinationWithIdentifier:identifier
                                              title:MGActionButtonTitleForIdentifier(
                                                        identifier)
                                           iconName:MGActionDescriptorIconName(
                                                        identifier)]];
    }

    NSMutableArray<MGBulkSelectionItem *> *selectionItems =
        [NSMutableArray array];
    for (MGDownloadItemRequest *req in bulkItems) {
        BOOL isVideo = (req.mediaKind == MGDownloadMediaKindVideo);
        MGMediaItem *mediaItem = [self itemAtIndex:req.index];
        UIImage *thumb = mediaItem.thumbnail ?: mediaItem.image;
        if (thumb) {
            [selectionItems
                addObject:[MGBulkSelectionItem itemWithThumbnailImage:thumb
                                                               isVideo:isVideo]];
        } else {
            NSURL *thumbURL = mediaItem.resolvedFileURL ?: mediaItem.fileURL;
            [selectionItems
                addObject:[MGBulkSelectionItem itemWithThumbnailURL:thumbURL
                                                             isVideo:isVideo]];
        }
    }

    __weak typeof(self) weakSelf = self;
    [MGBulkMediaSelectionViewController
        presentFromViewController:self
                            items:selectionItems
                     destinations:destinations
                       completion:^(NSIndexSet *selectedIndexes,
                                    NSString *destinationIdentifier) {
                           typeof(self) strongSelf = weakSelf;
                           if (!strongSelf || selectedIndexes.count == 0)
                               return;
                           NSArray<MGDownloadItemRequest *> *selected =
                               [bulkItems objectsAtIndexes:selectedIndexes];
                           if ([strongSelf performNativeBulkIdentifier:destinationIdentifier
                                                          forBulkItems:selected
                                                         sourceSurface:surface])
                               return;
                           if ([MGDownloadHelpers
                                   performBulkDownloadIdentifier:destinationIdentifier
                                                           items:selected
                                                       presenter:strongSelf
                                                      anchorView:
                                                          [strongSelf
                                                              bottomBarAnchorView]
                                                   sourceSurface:surface]) {
                               return;
                           }
                           if ([destinationIdentifier
                                   isEqualToString:kMGActionDownloadAllLinks]) {
                               [strongSelf copyDownloadLinksForItems:selected];
                           }
                       }];
}

- (void)saveToPhotos {
    if ([self handleRemoteOperationWithAction:MGDownloadDestinationPhotos
                           feedbackIdentifier:
                               kMGNotificationMediaPreviewSavePhotos]) {
        return;
    }

    NSURL *url = [self currentOperationURL];
    MGMediaItem *item = [self currentItem];
    if (!url && !item.image)
        return;

    if (url.isFileURL) {
        [self saveLocalFileURLToPhotos:url];
        return;
    }

    if (!url && item.image) {
        NSData *jpegData = UIImageJPEGRepresentation(item.image, 0.85);
        if (jpegData) {
            MGGallerySaveMetadata *meta = [self metadataForCurrentItem];
            NSString *fileName =
                MGFileNameForMedia([NSURL fileURLWithPath:@"preview.jpg"],
                                    MGGalleryMediaTypeImage, meta);
            NSURL *tempURL =
                [NSURL fileURLWithPath:[NSTemporaryDirectory()
                                           stringByAppendingPathComponent:fileName]];
            if ([jpegData writeToURL:tempURL atomically:YES]) {
                [self saveLocalFileURLToPhotos:tempURL];
                return;
            }
        }
        return;
    }

    NSString *ext = url.pathExtension;
    if (ext.length == 0)
        ext = item.mediaType == MGMediaItemTypeVideo ? @"mp4" : @"jpg";

    [MGDownloadHelpers
           downloadURL:url
             extension:ext
           destination:MGDownloadDestinationPhotos
              metadata:[self metadataForCurrentItem]
        notificationID:kMGNotificationMediaPreviewSavePhotos
             presenter:self
         sourceSurface:MGDownloadSurfaceForPlaybackSource(self.playbackSource)];
}

- (void)showSaveResult:(BOOL)success error:(NSError *)error {
    if (success) {
        MGNotify(kMGNotificationMediaPreviewSavePhotos, MGL(@"DOWNLOADS_DOWNLOAD_PRESENTER_SAVED_PHOTOS_TEXT"), nil,
                  @"circle_check_filled", MGNotificationToneSuccess);
    } else {
        MGNotify(kMGNotificationMediaPreviewSavePhotos, MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_FAILED_SAVE_TEXT"),
                  error.localizedDescription, @"error_filled",
                  MGNotificationToneError);
    }
}

// The 4K web candidates are fetched lazily, once per post, by whoever needs them
// first — and the action button only does so for its own download/copy actions.
// A download or copy started from inside the preview reaches
// MGMediaQualityManager directly, bypassing that fetch, so unless the action
// button happened to fetch them for this post already, "Max" quality would
// silently fall back to the mobile-sized variant. Fetch them here too.
//
// Returns YES when a fetch was started; `retry` re-runs the operation once the
// candidates have landed (or the request failed, which is marked so it is not
// retried on every tap).
- (BOOL)beginFetching4KCandidatesForItem:(MGMediaItem *)item
                              identifier:(NSString *)identifier
                                   retry:(void (^)(void))retry {
    if (item.mediaType != MGMediaItemTypeImage)
        return NO;
    if (![MGUtils getBoolPref:@"downloads_fetch_4k_images"])
        return NO;

    // Same gate the action button applies: the candidates only change the result
    // for quality modes that can pick them.
    NSString *photoQuality = [MGUtils getStringPref:@"downloads_photo_quality"] ?: @"high";
    if (![photoQuality isEqualToString:@"max"] && ![photoQuality isEqualToString:@"always_ask"])
        return NO;

    // For a carousel child this is the parent post's PK (the metadata is
    // populated from the top-level media), which is what the web media endpoint
    // expects — a child PK does not resolve there.
    NSString *mediaPK = [self metadataForCurrentItem].sourceMediaPK;
    if (mediaPK.length == 0)
        return NO;
    if ([MGMediaQualityManager hasWebPhotoCandidatesFetchedForPK:mediaPK])
        return NO;

    if (identifier.length > 0 && MGActionShowsCandidateFetchPill(identifier)) {
        [[MGNotificationCenter shared] beginTransientProgressWithTitle:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_FETCHING_4K_CANDIDATES_TEXT")
                                                               onCancel:nil];
    }
    [MGInstagramAPI fetchWebMediaInfoForPK:mediaPK
                                 completion:^(NSDictionary *response, NSError *error) {
                                     [MGMediaQualityManager markWebPhotoCandidatesFetchedForPK:mediaPK];
                                     if (response) {
                                         [MGMediaQualityManager cacheWebCandidatesFromResponse:response];
                                     }
                                     dispatch_async(dispatch_get_main_queue(), ^{
                                         if (retry)
                                             retry();
                                     });
                                 }];
    return YES;
}

- (BOOL)handleRemoteOperationWithAction:(MGDownloadDestination)destination
                     feedbackIdentifier:(NSString *)feedbackIdentifier {
    MGMediaItem *item = [self currentItem];
    NSURL *url = [self currentOperationURL];
    if (!item.sourceMediaObject || !item.fileURL || item.fileURL.isFileURL) {
        return NO;
    }

    __weak typeof(self) weakSelf = self;
    if ([self beginFetching4KCandidatesForItem:item
                                    identifier:feedbackIdentifier
                                         retry:^{
                                             [weakSelf handleRemoteOperationWithAction:destination
                                                                    feedbackIdentifier:feedbackIdentifier];
                                         }]) {
        return YES;
    }

    NSURL *sourceURL = item.fileURL ?: url;
    NSURL *photoURL = item.mediaType == MGMediaItemTypeImage ? sourceURL : nil;
    NSURL *videoURL = item.mediaType == MGMediaItemTypeVideo ? sourceURL : nil;
    BOOL showProgress = MGNotificationIsEnabled(feedbackIdentifier);
    return [MGMediaQualityManager
        handleDownloadDestination:destination
                       identifier:feedbackIdentifier
                        presenter:self
                       sourceView:[self bottomBarAnchorView]
                      mediaObject:item.sourceMediaObject
                         photoURL:photoURL
                         videoURL:videoURL
                  galleryMetadata:[self metadataForCurrentItem]
                     showProgress:showProgress
                    sourceSurface:MGDownloadSurfaceForPlaybackSource(
                                      self.playbackSource)];
}

- (BOOL)handleRemoteCopyOperation {
    MGMediaItem *item = [self currentItem];
    if (!item.sourceMediaObject || !item.fileURL || item.fileURL.isFileURL) {
        return NO;
    }

    __weak typeof(self) weakSelf = self;
    if ([self beginFetching4KCandidatesForItem:item
                                    identifier:kMGNotificationMediaPreviewCopy
                                         retry:^{
                                             [weakSelf handleRemoteCopyOperation];
                                         }]) {
        return YES;
    }

    NSURL *sourceURL = item.fileURL;
    BOOL showProgress =
        MGNotificationIsEnabled(kMGNotificationMediaPreviewCopy);
    return [MGMediaQualityManager
        handleCopyActionWithIdentifier:kMGNotificationMediaPreviewCopy
                             presenter:self
                            sourceView:[self bottomBarAnchorView]
                           mediaObject:item.sourceMediaObject
                              photoURL:(item.mediaType == MGMediaItemTypeImage
                                            ? sourceURL
                                            : nil)
                              videoURL:(item.mediaType == MGMediaItemTypeVideo
                                            ? sourceURL
                                            : nil)
                       galleryMetadata:[self metadataForCurrentItem]
                          showProgress:showProgress
                         sourceSurface:MGDownloadSurfaceForPlaybackSource(
                                           self.playbackSource)];
}

- (void)saveToGallery {
    if ([self performAudioActionForCurrentItem:MGAudioActionSaveToGallery identifier:kMGNotificationMediaPreviewSaveGallery]) {
        return;
    }
    if ([self handleRemoteOperationWithAction:MGDownloadDestinationGallery
                           feedbackIdentifier:
                               kMGNotificationMediaPreviewSaveGallery]) {
        return;
    }

    NSURL *targetURL = [self currentOperationURL];
    MGMediaItem *item = [self currentItem];

    if (!targetURL && !item.image) {
        MGNotify(kMGNotificationMediaPreviewSaveGallery, MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_NO_MEDIA_SAVE_TEXT"), nil,
                  @"media", MGNotificationToneError);
        return;
    }

    MGGalleryMediaType galleryType =
        (item.mediaType == MGMediaItemTypeVideo && targetURL)
            ? MGGalleryMediaTypeVideo
            : MGGalleryMediaTypeImage;

    if (targetURL.isFileURL &&
        [[NSFileManager defaultManager] fileExistsAtPath:targetURL.path]) {
        [self gallerySaveLocalFile:targetURL mediaType:galleryType];
        return;
    } else if (!targetURL && item.image) {
        NSData *jpegData = UIImageJPEGRepresentation(item.image, 0.85);
        if (jpegData) {
            NSString *tempPath = [NSTemporaryDirectory()
                stringByAppendingPathComponent:
                    [[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"jpg"]];
            NSURL *tempURL = [NSURL fileURLWithPath:tempPath];
            [jpegData writeToURL:tempURL atomically:YES];
            // No delete here: submitting is asynchronous (a duplicate prompt can sit in
            // front of the copy for as long as the user leaves it there), and the download
            // scheduler owns a job's local source file — it consumes it on finalize and
            // clears it when the job leaves history.
            [self gallerySaveLocalFile:tempURL mediaType:MGGalleryMediaTypeImage];
            return;
        }
    }

    NSString *ext = targetURL.pathExtension;
    if (ext.length == 0)
        ext = galleryType == MGGalleryMediaTypeVideo ? @"mp4" : @"jpg";

    MGGallerySaveMetadata *meta = [self metadataForCurrentItem];

    [MGDownloadHelpers
           downloadURL:targetURL
             extension:ext
           destination:MGDownloadDestinationGallery
              metadata:meta
        notificationID:kMGNotificationMediaPreviewSaveGallery
             presenter:self
         sourceSurface:MGDownloadSurfaceForPlaybackSource(self.playbackSource)];
}

- (void)gallerySaveLocalFile:(NSURL *)localURL
                   mediaType:(MGGalleryMediaType)galleryType {
    MGGallerySaveMetadata *meta = [self metadataForCurrentItem];
    NSString *ext =
        localURL.pathExtension.length
            ? localURL.pathExtension
            : (galleryType == MGGalleryMediaTypeVideo ? @"mp4" : @"jpg");
    [MGDownloadHelpers
        submitLocalFileURL:localURL
                 extension:ext
               destination:MGDownloadDestinationGallery
                  metadata:meta
            notificationID:kMGNotificationMediaPreviewSaveGallery
                 presenter:self
                anchorView:[self bottomBarAnchorView]
             sourceSurface:MGDownloadSurfaceForPlaybackSource(
                               self.playbackSource)];
}

- (void)shareMedia {
    if ([self performAudioActionForCurrentItem:MGAudioActionShare identifier:kMGNotificationMediaPreviewShare]) {
        return;
    }
    if ([self
            handleRemoteOperationWithAction:MGDownloadDestinationShare
                         feedbackIdentifier:kMGNotificationMediaPreviewShare]) {
        return;
    }

    NSURL *url = [self currentOperationURL];
    MGMediaItem *item = [self currentItem];
    if (!url && !item.image)
        return;

    if (url.isFileURL || (!url && item.image)) {
        id activityItem = url;
        MGGallerySaveMetadata *meta = [self metadataForCurrentItem];
        if (url.isFileURL && MGExportNamingAppliesToDestination(MGDownloadDestinationShare)) {
            // Name from the original file, whose own name still holds a Gallery
            // item's dates.
            activityItem = MGExportShareableFileURL(url, meta, MGDownloadDestinationShare);
        } else if (url.isFileURL) {
            MGGalleryMediaType mediaType = (item.mediaType == MGMediaItemTypeVideo)
                                                ? MGGalleryMediaTypeVideo
                                                : MGGalleryMediaTypeImage;
            NSString *fileName = MGFileNameForMedia(url, mediaType, meta);
            if (![url.lastPathComponent isEqualToString:fileName]) {
                NSURL *targetURL = [NSURL
                    fileURLWithPath:[NSTemporaryDirectory()
                                        stringByAppendingPathComponent:fileName]];
                [[NSFileManager defaultManager] removeItemAtURL:targetURL error:nil];
                if ([[NSFileManager defaultManager] copyItemAtURL:url
                                                            toURL:targetURL
                                                            error:nil]) {
                    activityItem = targetURL;
                }
            }
        } else if (item.image) {
            NSData *jpegData = UIImageJPEGRepresentation(item.image, 0.85);
            NSString *fileName =
                MGFileNameForMedia([NSURL fileURLWithPath:@"preview.jpg"],
                                    MGGalleryMediaTypeImage, meta);
            NSURL *targetURL =
                [NSURL fileURLWithPath:[NSTemporaryDirectory()
                                           stringByAppendingPathComponent:fileName]];
            [[NSFileManager defaultManager] removeItemAtURL:targetURL error:nil];
            if (jpegData && [jpegData writeToURL:targetURL atomically:YES]) {
                activityItem = MGExportShareableFileURL(targetURL, meta, MGDownloadDestinationShare);
            } else {
                activityItem = item.image;
            }
        }
        MGNotificationTriggerHaptic(kMGNotificationMediaPreviewShare, MGNotificationToneInfo);
        UIActivityViewController *acVC = [[UIActivityViewController alloc]
            initWithActivityItems:@[ activityItem ]
            applicationActivities:nil];
        if ([UIDevice currentDevice].userInterfaceIdiom ==
            UIUserInterfaceIdiomPad) {
            UIView *anchor = [self bottomBarAnchorView];
            acVC.popoverPresentationController.sourceView = anchor;
            acVC.popoverPresentationController.sourceRect = anchor.bounds;
        }
        [self presentViewController:acVC animated:YES completion:nil];
        return;
    }

    NSString *ext = url.pathExtension;
    if (ext.length == 0)
        ext = item.mediaType == MGMediaItemTypeVideo ? @"mp4" : @"jpg";

    [MGDownloadHelpers
           downloadURL:url
             extension:ext
           destination:MGDownloadDestinationShare
              metadata:[self metadataForCurrentItem]
        notificationID:kMGNotificationMediaPreviewShare
             presenter:self
         sourceSurface:MGDownloadSurfaceForPlaybackSource(self.playbackSource)];
}

- (void)copyMedia {
    if ([self copyAudioForCurrentItem]) {
        return;
    }
    if ([self handleRemoteCopyOperation]) {
        return;
    }

    MGMediaItem *item = [self currentItem];
    NSURL *url = [self currentFileURL];
    if (!url && !item.image)
        return;

    if (item.mediaType == MGMediaItemTypeImage || (!url && item.image)) {
        NSData *imageData = url ? [NSData dataWithContentsOfURL:url] : nil;
        UIImage *image = item.image ?: [UIImage imageWithData:imageData];
        if (image) {
            [[UIPasteboard generalPasteboard] setImage:image];
            MGNotify(kMGNotificationMediaPreviewCopy, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_PHOTO_CLIPBOARD_TEXT"),
                      nil, @"circle_check_filled", MGNotificationToneSuccess);
        }
    } else {
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (data) {
            [[UIPasteboard generalPasteboard] setData:data
                                    forPasteboardType:@"public.mpeg-4"];
            MGNotify(kMGNotificationMediaPreviewCopy, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_VIDEO_CLIPBOARD_TEXT"),
                      nil, @"circle_check_filled", MGNotificationToneSuccess);
        }
    }
}

- (void)deleteFromGallery {
    MGMediaItem *item = [self currentItem];
    if (!item.galleryFile)
        return;

    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter
        presentAlertFromViewController:self
                                 title:MGL(@"GALLERY_GALLERY_DELETE_GALLERY_TEXT")
                               message:MGL(@"MEDIA_PREVIEW_FULL_SCREEN_MEDIA_PLAYER_PERMANENTLY_REMOVE_FILE_TEXT")
                               actions:@[
                                   [MGIGAlertAction
                                       actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                 style:MGIGAlertActionStyleCancel
                                               handler:nil],
                                   [MGIGAlertAction
                                       actionWithTitle:MGL(@"ALERT_ACTION_DELETE")
                                                 style:
                                                     MGIGAlertActionStyleDestructive
                                               handler:^{
                                                   [weakSelf
                                                       performDeleteCurrentItem];
                                               }],
                               ]];
}

- (void)performDeleteCurrentItem {
    MGMediaItem *item = [self currentItem];
    if (!item.galleryFile)
        return;

    NSInteger deletedIndex = _currentIndex;
    NSError *err;
    [item.galleryFile removeWithError:&err];
    if (err) {
        MGNotify(kMGNotificationMediaPreviewDeleteGallery, MGL(@"COMMON_DELETE_FAILED_TOAST"),
                  err.localizedDescription, @"error_filled",
                  MGNotificationToneError);
        return;
    }

    if (_galleryFiles) {
        NSMutableArray *mutableFiles = [_galleryFiles mutableCopy];
        [mutableFiles removeObjectAtIndex:deletedIndex];
        _galleryFiles = [mutableFiles copy];
    } else {
        NSMutableArray *mutableItems = [_items mutableCopy];
        [mutableItems removeObjectAtIndex:deletedIndex];
        _items = [mutableItems copy];
    }
    _isSingleItemMode = ([self itemCount] <= 1);

    if ([self.delegate respondsToSelector:@selector(fullScreenMediaPlayerDidDeleteFileAtIndex:)]) {
        [self.delegate fullScreenMediaPlayerDidDeleteFileAtIndex:deletedIndex];
    }

    if ([self itemCount] == 0) {
        MGNotify(kMGNotificationMediaPreviewDeleteGallery,
                  MGL(@"GALLERY_DELETED_FROM_GALLERY_TOAST"), nil, @"circle_check_filled",
                  MGNotificationToneSuccess);
        [self closeTapped];
        return;
    }

    for (UIViewController *controller in self.controllerCache.allValues) {
        if ([controller respondsToSelector:@selector(cleanup)]) {
            [(id)controller cleanup];
        }
    }
    [self.controllerCache removeAllObjects];
    // Removing a file shifts every index after it, so the built items no longer
    // line up with their keys -- drop them all and let them rebuild.
    [self.lazyItems removeAllObjects];

    _currentIndex = MIN(deletedIndex, [self itemCount] - 1);
    UIViewController *newVC = [self viewControllerForIndex:_currentIndex];
    if (newVC) {
        [_pageViewController
            setViewControllers:@[ newVC ]
                     direction:UIPageViewControllerNavigationDirectionForward
                      animated:YES
                    completion:nil];
    }
    [self prepareViewControllerForDisplay:newVC];
    [self prepareAdjacentViewControllersAroundIndex:_currentIndex];
    [self updateUI];
    MGNotify(kMGNotificationMediaPreviewDeleteGallery, MGL(@"GALLERY_DELETED_FROM_GALLERY_TOAST"),
              nil, @"circle_check_filled", MGNotificationToneSuccess);
}

#pragma mark - Swipe to Dismiss

- (void)setupDismissGesture {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self
                action:@selector(handlePanDismiss:)];
    pan.delegate = self;
    pan.maximumNumberOfTouches = 1;
    [self.view addGestureRecognizer:pan];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    UIViewController *currentVC = _pageViewController.viewControllers.firstObject;
    if ([self isViewControllerZoomed:currentVC]) {
        return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:
        (UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handlePanDismiss:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    CGPoint velocity = [pan velocityInView:self.view];

    if (pan.state == UIGestureRecognizerStateBegan) {
        _dismissPanDecided = NO;
        _dismissPanIsVertical = NO;
        _pageScrollView.scrollEnabled = YES;
        return;
    }

    CGFloat tx = translation.x;
    CGFloat ty = translation.y;

    if (!_dismissPanDecided) {
        CGFloat mag = hypot(tx, ty);
        if (mag < kDismissAxisLockSlop) {
            if (pan.state == UIGestureRecognizerStateEnded ||
                pan.state == UIGestureRecognizerStateCancelled) {
                [self resetDismissInteractiveStateAnimated:NO];
            }
            return;
        }
        _dismissPanDecided = YES;
        _dismissPanIsVertical = fabs(ty) >= fabs(tx);
        _pageScrollView.scrollEnabled = !_dismissPanIsVertical;
    }

    if (!_dismissPanIsVertical) {
        if (pan.state == UIGestureRecognizerStateEnded ||
            pan.state == UIGestureRecognizerStateCancelled) {
            [self resetDismissInteractiveStateAnimated:NO];
        }
        return;
    }

    [self beginInteractiveDismissalIfNeeded];
    if (!self.interactiveDismissTransitionContext)
        return;

    CGFloat dy = ty;
    CGFloat absDy = fabs(dy);
    CGFloat maximumBackdropDelta =
        MAX(1.0, CGRectGetHeight(self.view.bounds) / 2.0);
    CGFloat deltaRatio = MIN(1.0, absDy / maximumBackdropDelta);
    CGFloat backdropAlpha =
        1.0 - (deltaRatio * (1.0 - kDismissFinalBackdropAlpha));

    switch (pan.state) {
    case UIGestureRecognizerStateChanged: {
        [self updateInteractiveDismissalWithVerticalDelta:dy
                                            backdropAlpha:backdropAlpha];
        break;
    }
    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
        CGFloat dismissDistance =
            kDismissDistanceRatio * CGRectGetHeight(self.view.bounds);
        BOOL commit = pan.state != UIGestureRecognizerStateCancelled &&
                      absDy > dismissDistance;
        if (commit) {
            CGFloat direction = dy >= 0.0 ? 1.0 : -1.0;
            CGFloat finalCenterY = self.interactiveDismissAnchorPoint.y +
                                   direction * CGRectGetHeight(self.view.bounds);
            CGFloat vy = MAX(fabs(velocity.y), kDismissMinimumVelocity);
            CGFloat duration =
                fabs(finalCenterY - _pageViewController.view.center.y) / vy;
            duration = MIN(duration, kDismissMaximumDuration);
            duration = MAX(kDismissMinimumDuration, duration);

            // iOS 26's glass toolbar ignores alpha; hide its platter directly
            // so it doesn't linger over the dismissing content.
            if (@available(iOS 26.0, *)) {
                [self.navigationController setToolbarHidden:YES animated:YES];
            }

            [UIView animateWithDuration:duration
                delay:0
                options:UIViewAnimationOptionCurveEaseOut |
                        UIViewAnimationOptionBeginFromCurrentState
                animations:^{
                    self->_pageViewController.view.center =
                        CGPointMake(self.interactiveDismissAnchorPoint.x, finalCenterY);
                    self.presentationBackdropView.alpha = 0.0;
                    self.navigationController.navigationBar.alpha = 0.0;
                    self.navigationController.toolbar.alpha = 0.0;
                    self.infoOverlay.transform = CGAffineTransformMakeTranslation(
                        0.0, finalCenterY - self.interactiveDismissAnchorPoint.y);
                    self.infoOverlay.alpha = 0.0;
                }
                completion:^(BOOL finished) {
                    [self finishInteractiveDismissal];
                }];
        } else {
            CGFloat duration =
                fabs(velocity.y) * kDismissReturnVelocityAnimationRatio + 0.2;
            [self removeTransitionToViewForCancelledInteractiveDismissalIfNeeded];
            [UIView animateWithDuration:duration
                delay:0
                options:UIViewAnimationOptionCurveEaseOut |
                        UIViewAnimationOptionBeginFromCurrentState
                animations:^{
                    self->_pageViewController.view.center =
                        self.interactiveDismissAnchorPoint;
                    self.presentationBackdropView.alpha = 1.0;
                    CGFloat alpha = self->_isToolbarVisible ? 1.0 : 0.0;
                    self.navigationController.navigationBar.alpha = alpha;
                    self.navigationController.toolbar.alpha = alpha;
                    self.infoOverlay.transform = CGAffineTransformIdentity;
                    self.infoOverlay.alpha = [self infoOverlayVisibleAlpha];
                }
                completion:^(BOOL finished) {
                    UIViewController *currentVC =
                        self->_pageViewController.viewControllers.firstObject;
                    if ([currentVC
                            isKindOfClass:[MGFullScreenImageViewController class]]) {
                        [(MGFullScreenImageViewController *)currentVC resetZoomIfNeeded];
                    } else if ([currentVC
                                   isKindOfClass:[MGFullScreenVideoViewController class]]) {
                        [(MGFullScreenVideoViewController *)currentVC resetZoomIfNeeded];
                    }
                    [self cancelInteractiveDismissal];
                }];
        }
        _dismissPanDecided = NO;
        _pageScrollView.scrollEnabled = YES;
        break;
    }
    case UIGestureRecognizerStateFailed: {
        if (self.interactiveDismissTransitionContext) {
            [self removeTransitionToViewForCancelledInteractiveDismissalIfNeeded];
            [self cancelInteractiveDismissal];
        } else if (_dismissPanDecided && _dismissPanIsVertical) {
            [self resetDismissInteractiveStateAnimated:YES];
        }
        _dismissPanDecided = NO;
        _dismissPanIsVertical = NO;
        _pageScrollView.scrollEnabled = YES;
        break;
    }
    default:
        break;
    }
}

- (void)resetDismissInteractiveStateAnimated:(BOOL)animated {
    _dismissPanDecided = NO;
    _dismissPanIsVertical = NO;
    _pageScrollView.scrollEnabled = YES;
    void (^animations)(void) = ^{
        self->_pageViewController.view.transform = CGAffineTransformIdentity;
        self->_pageViewController.view.center =
            MGCenterForBounds(self.view.bounds);
        self.presentationBackdropView.alpha = 1.0;
        CGFloat alpha = self->_isToolbarVisible ? 1.0 : 0.0;
        self.navigationController.navigationBar.alpha = alpha;
        self.navigationController.toolbar.alpha = alpha;
        self.infoOverlay.transform = CGAffineTransformIdentity;
        self.infoOverlay.alpha = [self infoOverlayVisibleAlpha];
    };
    if (animated) {
        [UIView animateWithDuration:0.25 animations:animations];
    } else {
        animations();
    }
}

#pragma mark - Interactive Dismissal Transition

- (void)beginInteractiveDismissalIfNeeded {
    if (self.interactiveDismissalInProgress)
        return;

    self.interactiveDismissalInProgress = YES;
    self.interactiveDismissAnchorPoint = self.pageViewController.view.center;
    UIViewController *dismissTarget = self.navigationController ?: self;
    [dismissTarget dismissViewControllerAnimated:YES completion:nil];
}

- (void)updateInteractiveDismissalWithVerticalDelta:(CGFloat)verticalDelta
                                      backdropAlpha:(CGFloat)backdropAlpha {
    id<UIViewControllerContextTransitioning> transitionContext =
        self.interactiveDismissTransitionContext;
    UIView *fromView =
        [transitionContext viewForKey:UITransitionContextFromViewKey];
    UIView *toView = [transitionContext viewForKey:UITransitionContextToViewKey];

    if (toView && !toView.superview) {
        UIViewController *toViewController = [transitionContext
            viewControllerForKey:UITransitionContextToViewControllerKey];
        toView.frame =
            [transitionContext finalFrameForViewController:toViewController];
        if (![toView isDescendantOfView:transitionContext.containerView]) {
            [transitionContext.containerView addSubview:toView];
        }
        [transitionContext.containerView bringSubviewToFront:fromView ?: self.view];
    }

    self.pageViewController.view.center =
        CGPointMake(self.interactiveDismissAnchorPoint.x,
                    self.interactiveDismissAnchorPoint.y + verticalDelta);
    self.presentationBackdropView.alpha = backdropAlpha;
    CGFloat fade = (self.isToolbarVisible ? 1.0 : 0.0) * backdropAlpha;
    self.navigationController.navigationBar.alpha = MAX(0.0, fade);
    self.navigationController.toolbar.alpha = MAX(0.0, fade);
    // Keep the info overlay attached to the media: translate with it and fade
    // together with the chrome.
    self.infoOverlay.transform = CGAffineTransformMakeTranslation(0.0, verticalDelta);
    self.infoOverlay.alpha = MAX(0.0, fade) * [self infoOverlayVisibleAlpha];
}

- (void)removeTransitionToViewForCancelledInteractiveDismissalIfNeeded {
    id<UIViewControllerContextTransitioning> transitionContext =
        self.interactiveDismissTransitionContext;
    if (transitionContext.presentationStyle != UIModalPresentationFullScreen)
        return;

    UIView *toView = [transitionContext viewForKey:UITransitionContextToViewKey];
    [toView removeFromSuperview];
}

- (void)finishInteractiveDismissal {
    id<UIViewControllerContextTransitioning> transitionContext =
        self.interactiveDismissTransitionContext;
    [transitionContext finishInteractiveTransition];
    [transitionContext
        completeTransition:!transitionContext.transitionWasCancelled];
    self.interactiveDismissTransitionContext = nil;
    self.interactiveDismissalInProgress = NO;

    [self cleanupAll];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self restorePreviewPlaybackIfNeeded];
    });
    if ([self.delegate
            respondsToSelector:@selector(fullScreenMediaPlayerDidDismiss)]) {
        [self.delegate fullScreenMediaPlayerDidDismiss];
    }
}

- (void)cancelInteractiveDismissal {
    id<UIViewControllerContextTransitioning> transitionContext =
        self.interactiveDismissTransitionContext;
    [transitionContext cancelInteractiveTransition];
    [transitionContext completeTransition:NO];
    self.interactiveDismissTransitionContext = nil;
    self.interactiveDismissalInProgress = NO;
    self.pageViewController.view.transform = CGAffineTransformIdentity;
    self.pageViewController.view.center = MGCenterForBounds(self.view.bounds);
    self.infoOverlay.transform = CGAffineTransformIdentity;
    self.infoOverlay.alpha = [self infoOverlayVisibleAlpha];
}

- (id<UIViewControllerAnimatedTransitioning>)
    animationControllerForPresentedController:(UIViewController *)presented
                         presentingController:(UIViewController *)presenting
                             sourceController:(UIViewController *)source {
    self.presentingTransition = YES;
    return self;
}

- (id<UIViewControllerAnimatedTransitioning>)
    animationControllerForDismissedController:(UIViewController *)dismissed {
    self.presentingTransition = NO;
    return self;
}

- (id<UIViewControllerInteractiveTransitioning>)
    interactionControllerForDismissal:
        (id<UIViewControllerAnimatedTransitioning>)animator {
    return self.interactiveDismissalInProgress ? self : nil;
}

- (NSTimeInterval)transitionDuration:
    (id<UIViewControllerContextTransitioning>)transitionContext {
    return self.presentingTransition ? kPresentationFadeDuration
                                     : kDismissFadeDuration;
}

- (void)animateTransition:
    (id<UIViewControllerContextTransitioning>)transitionContext {
    if (self.presentingTransition) {
        UIView *toView =
            [transitionContext viewForKey:UITransitionContextToViewKey];
        UIViewController *toViewController = [transitionContext
            viewControllerForKey:UITransitionContextToViewControllerKey];
        toView.frame =
            [transitionContext finalFrameForViewController:toViewController];
        toView.alpha = 0.0;
        [transitionContext.containerView addSubview:toView];

        [UIView animateWithDuration:kPresentationFadeDuration
            delay:0
            options:UIViewAnimationOptionCurveEaseOut
            animations:^{
                toView.alpha = 1.0;
            }
            completion:^(__unused BOOL finished) {
                [transitionContext
                    completeTransition:!transitionContext.transitionWasCancelled];
            }];
        return;
    }

    UIView *fromView =
        [transitionContext viewForKey:UITransitionContextFromViewKey];
    UIView *toView = [transitionContext viewForKey:UITransitionContextToViewKey];

    // Reveal the real screen behind the preview during the tap-X fade. The blind
    // fade (fromView.alpha = 0) faded the whole opaque preview as one unit: under
    // UIModalPresentationFullScreen the presenting screen is no longer in the
    // hierarchy, so it faded through black and snapped. Drop the real screen
    // behind the preview into the transition container, then fade the page
    // content and black backdrop out so the underlying screen is progressively
    // revealed (a cross-fade rather than a black flash) while keeping content in
    // place — no slide.
    if (toView && !toView.superview) {
        UIViewController *toViewController = [transitionContext
            viewControllerForKey:UITransitionContextToViewControllerKey];
        toView.frame =
            [transitionContext finalFrameForViewController:toViewController];
        if (![toView isDescendantOfView:transitionContext.containerView]) {
            [transitionContext.containerView addSubview:toView];
        }
        [transitionContext.containerView bringSubviewToFront:fromView ?: self.view];
    }

    // iOS 26's glass toolbar ignores alpha; hide its platter directly so it
    // doesn't linger over the dismissing content.
    if (@available(iOS 26.0, *)) {
        [self.navigationController setToolbarHidden:YES animated:YES];
    }

    [UIView animateWithDuration:kDismissFadeDuration
        delay:0
        options:UIViewAnimationOptionCurveEaseOut
        animations:^{
            self.pageViewController.view.alpha = 0.0;
            self.presentationBackdropView.alpha = 0.0;
            self.navigationController.navigationBar.alpha = 0.0;
            self.navigationController.toolbar.alpha = 0.0;
            self.infoOverlay.alpha = 0.0;
        }
        completion:^(__unused BOOL finished) {
            BOOL completed = !transitionContext.transitionWasCancelled;
            if (!completed) {
                self.pageViewController.view.alpha = 1.0;
                self.presentationBackdropView.alpha = 1.0;
                self.infoOverlay.alpha = [self infoOverlayVisibleAlpha];
                [toView removeFromSuperview];
            }
            [transitionContext completeTransition:completed];
        }];
}

- (void)startInteractiveTransition:
    (id<UIViewControllerContextTransitioning>)transitionContext {
    self.interactiveDismissTransitionContext = transitionContext;
}

#pragma mark - Cleanup

- (void)cleanupAll {
    for (UIViewController *controller in self.controllerCache.allValues) {
        if ([controller respondsToSelector:@selector(cleanup)]) {
            [(id)controller cleanup];
        }
    }
    [self.controllerCache removeAllObjects];
}

@end
