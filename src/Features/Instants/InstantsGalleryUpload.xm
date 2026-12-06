#import "MGStrings.h"
#import "../../App/MGPerfMeter.h"
#import <AVFoundation/AVFoundation.h>
#import <Accelerate/Accelerate.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Settings/Topics/MGInstantsSettingsProvider.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryPickerViewController.h"
#import "../../Shared/Instants/MGInstantsVideoConfirmation.h"
#import "../../Shared/Instants/MGInstantsSavedUsersViewController.h"
#import "../../Shared/Instants/MGInstantsVideoStreamer.h"
#import "../../Shared/MediaTrim/MGTrimConfiguration.h"
#import "../../Shared/MediaTrim/MGTrimEditorViewController.h"
#import "../../Shared/MediaTrim/MGTrimResult.h"
#import "../../Shared/MediaTrim/MGTrimSaveCoordinator.h"
#import "../../Shared/PhotoEdit/MGPhotoEditorViewController.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "InstantsHeaderItems.h"
#import "InstantsModeViews.h"

// One MartyGram button for the whole Instants camera screen: uploading a photo from
// Photos/Gallery/Files, browsing what you have already saved, and the settings page all
// hang off its menu. It replaces the two separate injected buttons this file and
// InstantsBrowseSaved used to place, which competed for the same header slot.
static NSString *const kMGInstantsCameraButtonPref = @"instants_camera_btn";

static BOOL MGInstantsCameraButtonEnabled(void) {
    return [MGUtils getBoolPref:kMGInstantsCameraButtonPref];
}

static UIImage *sMGInstantsPendingImage = nil;
static CVPixelBufferRef sMGInstantsCachedPixelBuffer = NULL;
static __weak UIImage *sMGInstantsCachedImage = nil;
static int32_t sMGInstantsCachedWidth = 0;
static int32_t sMGInstantsCachedHeight = 0;
static OSType sMGInstantsCachedFormat = 0;

static const void *kMGInstantsGalleryButtonKey = &kMGInstantsGalleryButtonKey;
static const void *kMGInstantsGalleryFrameKey = &kMGInstantsGalleryFrameKey;
static const void *kMGInstantsGalleryIconKey = &kMGInstantsGalleryIconKey;
static const void *kMGInstantsVideoInjectorKey = &kMGInstantsVideoInjectorKey;
static NSInteger const kMGInstantsGalleryButtonTag = 921401;
static __weak UIView *sMGInstantsVisibleCreationView = nil;

static void MGInstantsPinEdges(UIView *view, UIView *host) {
    if (!view || !host)
        return;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:host.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:host.bottomAnchor]
    ]];
}

static void MGInstantsClearFrameCache(void) {
    if (sMGInstantsCachedPixelBuffer) {
        CVPixelBufferRelease(sMGInstantsCachedPixelBuffer);
        sMGInstantsCachedPixelBuffer = NULL;
    }
    sMGInstantsCachedImage = nil;
    sMGInstantsCachedWidth = 0;
    sMGInstantsCachedHeight = 0;
    sMGInstantsCachedFormat = 0;
}

static UIImage *MGInstantsNormalizedImage(UIImage *image) {
    if (!image || image.imageOrientation == UIImageOrientationUp)
        return image;
    UIGraphicsBeginImageContextWithOptions(image.size, YES, image.scale);
    [image drawInRect:(CGRect){CGPointZero, image.size}];
    UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return normalized ?: image;
}

static void MGInstantsSetPendingImage(UIImage *image) {
    sMGInstantsPendingImage = MGInstantsNormalizedImage(image);
    MGInstantsClearFrameCache();
    UIImage *capturedImage = sMGInstantsPendingImage;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sMGInstantsPendingImage == capturedImage) {
            sMGInstantsPendingImage = nil;
            MGInstantsClearFrameCache();
        }
    });
}

static UIViewController *MGInstantsTopPresenter(void) {
    UIViewController *presenter = topMostController();
    while (presenter.presentedViewController) {
        presenter = presenter.presentedViewController;
    }
    return presenter;
}

static UIWindow *MGInstantsWindowForView(UIView *view) {
    if (view.window)
        return view.window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow)
                return window;
        }
    }
    return nil;
}

static void MGInstantsWalkViews(UIView *root, void (^visitor)(UIView *view, BOOL *stop)) {
    if (!root || !visitor)
        return;
    BOOL stop = NO;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger idx = 0; idx < queue.count && !stop; idx++) {
        UIView *view = queue[idx];
        visitor(view, &stop);
        if (stop)
            break;
        [queue addObjectsFromArray:view.subviews];
    }
}

static BOOL MGInstantsViewIsVisible(UIView *view) {
    return MGInstantsModeViewIsVisible(view);
}

static BOOL MGInstantsHeaderHasVisibleCreationView(UIView *header) {
    return MGInstantsWindowShowsCreationView(MGInstantsWindowForView(header));
}

static BOOL MGInstantsHeaderHasVisibleSnapView(UIView *header) {
    return MGInstantsWindowShowsSnapView(MGInstantsWindowForView(header));
}

static UIView *MGInstantsHeaderOwnedView(UIView *header, NSString *key) {
    if (!header || key.length == 0)
        return nil;
    id view = nil;
    @try {
        view = MGKVCObject(header, key);
    } @catch (__unused NSException *exception) {
    }
    if (![view isKindOfClass:UIView.class]) {
        Ivar ivar = class_getInstanceVariable(header.class, key.UTF8String);
        if (ivar) {
            @try {
                view = object_getIvar(header, ivar);
            } @catch (__unused NSException *exception) {
            }
        }
    }
    return [view isKindOfClass:UIView.class] ? (UIView *)view : nil;
}

static UIView *MGInstantsHeaderArchiveButton(UIView *header) {
    UIView *archiveButton = MGInstantsHeaderOwnedView(header, @"archiveButton");
    if (archiveButton && archiveButton.superview == header && !archiveButton.hidden && archiveButton.alpha >= 0.01) {
        return archiveButton;
    }
    return nil;
}

static NSString *MGInstantsControlText(UIView *view) {
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        return [button titleForState:UIControlStateNormal] ?: button.accessibilityLabel;
    }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        return label.text ?: label.accessibilityLabel;
    }
    return view.accessibilityLabel;
}

static BOOL MGInstantsCreationViewIsPostCapture(UIView *creationView) {
    if (!creationView)
        return NO;
    __block BOOL foundUndo = NO;
    MGInstantsWalkViews(creationView, ^(UIView *view, BOOL *stop) {
        if (!MGInstantsViewIsVisible(view))
            return;

        // Instagram's visible text follows Instagram's language, which may differ
        // from MartyGram's override. Use stable action and icon signals only.
        if ([view isKindOfClass:UIControl.class] &&
            [MGUtils control:(UIControl *)view
                hasTapActionContaining:@"undo"]) {
            foundUndo = YES;
            *stop = YES;
            return;
        }
        if ([view isKindOfClass:UIButton.class]) {
            NSString *iconName = [MGUtils igImageNameForImage:((UIButton *)view).currentImage];
            if ([iconName rangeOfString:@"undo" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                foundUndo = YES;
                *stop = YES;
                return;
            }
        }
    });
    return foundUndo;
}

static void MGInstantsClearPendingVideo(void);
static void MGInstantsPresentVideoForPositioning(NSURL *videoURL);

static NSString *const kMGInstantsImportPrefix = @"MGInstantImport-";

/// UIImagePickerController hands back a URL inside the Photos picker extension's
/// own container. AVFoundation reads it through the sandbox extension granted
/// with the pick, but FFmpeg's plain open() cannot ("Operation not permitted"),
/// so the render failed only after the user had finished trimming. Copy the file
/// into our own container while the grant is still live. Only one import is kept
/// around: the previous one is purged on each pick.
static NSURL *MGInstantsImportPickedVideo(NSURL *sourceURL) {
    if (!sourceURL)
        return nil;
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *temporaryPath = NSTemporaryDirectory();
    for (NSString *name in [manager contentsOfDirectoryAtPath:temporaryPath error:nil] ?: @[]) {
        if ([name hasPrefix:kMGInstantsImportPrefix]) {
            [manager removeItemAtPath:[temporaryPath stringByAppendingPathComponent:name] error:nil];
        }
    }

    NSString *extension = sourceURL.pathExtension.length > 0 ? sourceURL.pathExtension : @"mov";
    NSString *fileName = [NSString stringWithFormat:@"%@%@.%@", kMGInstantsImportPrefix,
                                                    NSUUID.UUID.UUIDString, extension];
    NSURL *destination = [NSURL fileURLWithPath:[temporaryPath stringByAppendingPathComponent:fileName]];

    BOOL scoped = [sourceURL startAccessingSecurityScopedResource];
    NSError *error = nil;
    BOOL ok = [manager copyItemAtURL:sourceURL toURL:destination error:&error];
    if (scoped) {
        [sourceURL stopAccessingSecurityScopedResource];
    }
    if (!ok) {
        MGLog(@"Instants", @"[MartyGram] could not import picked video: %@", error.localizedDescription);
        return nil;
    }
    return destination;
}

/// The picked file is the untouched original, which for a long 4K clip is large
/// enough that copying it on the main thread would visibly hang. Copy on a work
/// queue behind a progress pill and hand back the local URL on the main thread.
/// Cancelling lets the copy finish, then deletes it and skips `completion`.
static void MGInstantsImportPickedVideoAsync(NSURL *sourceURL, void (^completion)(NSURL *_Nullable)) {
    __block BOOL cancelled = NO;
    __block MGNotificationPillView *pill = MGNotifyProgress(kMGNotificationInstantsUpload, MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_IMPORTING_VIDEO_TEXT"), ^{
        cancelled = YES;
        [pill dismiss];
    });
    [pill setProgressIndeterminate:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *localURL = MGInstantsImportPickedVideo(sourceURL);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cancelled) {
                if (localURL)
                    [[NSFileManager defaultManager] removeItemAtURL:localURL error:nil];
                return;
            }
            if (localURL) {
                [pill dismiss];
            } else {
                [pill showErrorWithTitle:MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_COULD_NOT_OPEN_VIDEO_TEXT")
                                subtitle:MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_PICKED_FILE_COULD_NOT_READ_TEXT")
                                    icon:nil];
            }
            completion(localURL);
        });
    });
}

static void MGInstantsClearPendingImageForCreationView(UIView *creationView) {
    (void)creationView;
    sMGInstantsPendingImage = nil;
    MGInstantsClearFrameCache();
    MGInstantsClearPendingVideo();
}

static void MGInstantsPresentImageForPositioning(UIImage *image) {
    if (!image)
        return;
    [MGPhotoEditorViewController presentWithSourceImage:MGInstantsNormalizedImage(image)
                                           configuration:[MGPhotoEditorConfiguration lockedSquareConfiguration]
                                                    from:MGInstantsTopPresenter()
                                              completion:^(UIImage *croppedImage) {
                                                  MGInstantsSetPendingImage(croppedImage);
                                              }];
}

static CVPixelBufferRef MGInstantsRenderImageToPixelBuffer(UIImage *image,
                                                            int32_t width,
                                                            int32_t height,
                                                            OSType format) CF_RETURNS_RETAINED;
static CVPixelBufferRef MGInstantsRenderImageToPixelBuffer(UIImage *image,
                                                            int32_t width,
                                                            int32_t height,
                                                            OSType format) {
    if (!image.CGImage || width <= 0 || height <= 0)
        return NULL;
    NSDictionary *attributes = @{
        (NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
        (NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
        (NSString *)kCVPixelBufferOpenGLESCompatibilityKey : @YES
    };

    CVPixelBufferRef pixelBuffer = NULL;
    CVReturn status = CVPixelBufferCreate(kCFAllocatorDefault,
                                          width,
                                          height,
                                          format,
                                          (__bridge CFDictionaryRef)attributes,
                                          &pixelBuffer);
    if (status != kCVReturnSuccess || !pixelBuffer)
        return NULL;

    CGFloat visibleSide = MIN((CGFloat)width, (CGFloat)height);
    CGRect drawRect = CGRectMake(((CGFloat)width - visibleSide) / 2.0,
                                 ((CGFloat)height - visibleSide) / 2.0,
                                 visibleSide,
                                 visibleSide);
    BOOL rendered = NO;

    if (format == kCVPixelFormatType_32BGRA) {
        CVPixelBufferLockBaseAddress(pixelBuffer, 0);
        void *base = CVPixelBufferGetBaseAddress(pixelBuffer);
        size_t bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer);
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(base,
                                                     width,
                                                     height,
                                                     8,
                                                     bytesPerRow,
                                                     colorSpace,
                                                     kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
        if (context) {
            CGContextSetFillColorWithColor(context, UIColor.blackColor.CGColor);
            CGContextFillRect(context, CGRectMake(0.0, 0.0, width, height));
            CGContextDrawImage(context, drawRect, image.CGImage);
            CGContextRelease(context);
            rendered = YES;
        }
        CGColorSpaceRelease(colorSpace);
        CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
    } else if (format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
               format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        size_t bgraBytesPerRow = ((width * 4 + 63) / 64) * 64;
        void *bgra = calloc(bgraBytesPerRow * height, 1);
        if (bgra) {
            CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
            CGContextRef context = CGBitmapContextCreate(bgra,
                                                         width,
                                                         height,
                                                         8,
                                                         bgraBytesPerRow,
                                                         colorSpace,
                                                         kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
            if (context) {
                CGContextSetFillColorWithColor(context, UIColor.blackColor.CGColor);
                CGContextFillRect(context, CGRectMake(0.0, 0.0, width, height));
                CGContextDrawImage(context, drawRect, image.CGImage);
                CGContextRelease(context);

                if (CVPixelBufferLockBaseAddress(pixelBuffer, 0) == kCVReturnSuccess) {
                    void *yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0);
                    void *cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1);
                    if (yBase && cbcrBase) {
                        vImage_Buffer src = {bgra, (vImagePixelCount)height, (vImagePixelCount)width, bgraBytesPerRow};
                        vImage_Buffer yPlane = {
                            yBase,
                            CVPixelBufferGetHeightOfPlane(pixelBuffer, 0),
                            CVPixelBufferGetWidthOfPlane(pixelBuffer, 0),
                            CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)};
                        vImage_Buffer cbcrPlane = {
                            cbcrBase,
                            CVPixelBufferGetHeightOfPlane(pixelBuffer, 1),
                            CVPixelBufferGetWidthOfPlane(pixelBuffer, 1),
                            CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)};
                        BOOL fullRange = (format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
                        vImage_YpCbCrPixelRange range = fullRange
                                                            ? (vImage_YpCbCrPixelRange){0, 128, 255, 255, 255, 1, 255, 0}
                                                            : (vImage_YpCbCrPixelRange){16, 128, 235, 240, 235, 16, 240, 16};
                        vImage_ARGBToYpCbCr conversion;
                        if (vImageConvert_ARGBToYpCbCr_GenerateConversion(kvImage_ARGBToYpCbCrMatrix_ITU_R_601_4,
                                                                          &range,
                                                                          &conversion,
                                                                          kvImageARGB8888,
                                                                          kvImage420Yp8_CbCr8,
                                                                          kvImageNoFlags) == kvImageNoError) {
                            const uint8_t permuteMap[4] = {3, 2, 1, 0};
                            rendered = (vImageConvert_ARGB8888To420Yp8_CbCr8(&src,
                                                                             &yPlane,
                                                                             &cbcrPlane,
                                                                             &conversion,
                                                                             permuteMap,
                                                                             kvImageNoFlags) == kvImageNoError);
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
                }
            }
            CGColorSpaceRelease(colorSpace);
            free(bgra);
        }
    }

    if (!rendered) {
        CVPixelBufferRelease(pixelBuffer);
        return NULL;
    }
    return pixelBuffer;
}

// Wrap an existing pixel buffer (a snapshotted live frame) into a fresh sample
// buffer that carries the template's timing/format, so it can be replayed
// downstream as if it were the current camera frame.
static CMSampleBufferRef MGInstantsSampleBufferForPixelBuffer(CVPixelBufferRef pixelBuffer,
                                                               CMSampleBufferRef templateBuffer) CF_RETURNS_RETAINED;
static CMSampleBufferRef MGInstantsSampleBufferForPixelBuffer(CVPixelBufferRef pixelBuffer,
                                                               CMSampleBufferRef templateBuffer) {
    if (!pixelBuffer || !templateBuffer)
        return NULL;

    CMVideoFormatDescriptionRef formatDescription = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,
                                                     pixelBuffer,
                                                     &formatDescription) != noErr ||
        !formatDescription) {
        return NULL;
    }

    CMSampleTimingInfo timing = {kCMTimeInvalid, kCMTimeZero, kCMTimeInvalid};
    CMSampleBufferGetSampleTimingInfo(templateBuffer, 0, &timing);

    CMSampleBufferRef output = NULL;
    CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault,
                                       pixelBuffer,
                                       true,
                                       NULL,
                                       NULL,
                                       formatDescription,
                                       &timing,
                                       &output);
    CFRelease(formatDescription);
    return output;
}

static CMSampleBufferRef MGInstantsSampleBufferForImage(UIImage *image,
                                                         CMSampleBufferRef templateBuffer) CF_RETURNS_RETAINED;
static CMSampleBufferRef MGInstantsSampleBufferForImage(UIImage *image,
                                                         CMSampleBufferRef templateBuffer) {
    if (!image.CGImage || !templateBuffer)
        return NULL;
    CMFormatDescriptionRef templateFormat = CMSampleBufferGetFormatDescription(templateBuffer);
    if (!templateFormat)
        return NULL;

    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(templateFormat);
    OSType format = CMFormatDescriptionGetMediaSubType(templateFormat);
    if (!sMGInstantsCachedPixelBuffer ||
        sMGInstantsCachedImage != image ||
        sMGInstantsCachedWidth != dimensions.width ||
        sMGInstantsCachedHeight != dimensions.height ||
        sMGInstantsCachedFormat != format) {
        MGInstantsClearFrameCache();
        sMGInstantsCachedPixelBuffer = MGInstantsRenderImageToPixelBuffer(image, dimensions.width, dimensions.height, format);
        sMGInstantsCachedImage = image;
        sMGInstantsCachedWidth = dimensions.width;
        sMGInstantsCachedHeight = dimensions.height;
        sMGInstantsCachedFormat = format;
    }
    if (!sMGInstantsCachedPixelBuffer)
        return NULL;

    CMVideoFormatDescriptionRef formatDescription = NULL;
    if (CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault,
                                                     sMGInstantsCachedPixelBuffer,
                                                     &formatDescription) != noErr ||
        !formatDescription) {
        return NULL;
    }

    CMSampleTimingInfo timing = {kCMTimeInvalid, kCMTimeZero, kCMTimeInvalid};
    CMSampleBufferGetSampleTimingInfo(templateBuffer, 0, &timing);

    CMSampleBufferRef output = NULL;
    CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault,
                                       sMGInstantsCachedPixelBuffer,
                                       true,
                                       NULL,
                                       NULL,
                                       formatDescription,
                                       &timing,
                                       &output);
    CFRelease(formatDescription);
    return output;
}

@interface MGInstantsVideoBufferInjector : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property (nonatomic, strong) id realDelegate;
@end

@implementation MGInstantsVideoBufferInjector
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self.realDelegate respondsToSelector:selector];
}

- (id)forwardingTargetForSelector:(SEL)selector {
    return self.realDelegate;
}

- (void)captureOutput:(AVCaptureOutput *)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection *)connection {
    id realDelegate = self.realDelegate;
    if (!realDelegate)
        return;

    // A pending video outranks everything for the same reason a pending image does:
    // it is the content the user chose to send. Frames come pre-rendered to the
    // camera's exact geometry and pixel format, so they drop straight in.
    if (MGInstantsCameraButtonEnabled() && [MGInstantsVideoStreamer isArmed]) {
        CMFormatDescriptionRef templateFormat = CMSampleBufferGetFormatDescription(sampleBuffer);
        if (templateFormat) {
            CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(templateFormat);
            CVPixelBufferRef streamed =
                [MGInstantsVideoStreamer copyPixelBufferForCameraTime:CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                                                                 width:dimensions.width
                                                                height:dimensions.height
                                                                format:CMFormatDescriptionGetMediaSubType(templateFormat)];
            if (streamed) {
                CMSampleBufferRef replacement = MGInstantsSampleBufferForPixelBuffer(streamed, sampleBuffer);
                CVPixelBufferRelease(streamed);
                if (replacement) {
                    [(id<AVCaptureVideoDataOutputSampleBufferDelegate>)realDelegate captureOutput:output
                                                                            didOutputSampleBuffer:replacement
                                                                                   fromConnection:connection];
                    CFRelease(replacement);
                    return;
                }
            }
        }
    }

    // Gallery/files upload: when the user has positioned and cropped an image to
    // send, this pending image is the user's intended content.
    UIImage *pendingImage = MGInstantsCameraButtonEnabled() ? sMGInstantsPendingImage : nil;
    if (pendingImage) {
        CMSampleBufferRef replacement = MGInstantsSampleBufferForImage(pendingImage, sampleBuffer);
        if (replacement) {
            [(id<AVCaptureVideoDataOutputSampleBufferDelegate>)realDelegate captureOutput:output
                                                                    didOutputSampleBuffer:replacement
                                                                           fromConnection:connection];
            CFRelease(replacement);
            return;
        }
    }

    if ([realDelegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {
        [(id<AVCaptureVideoDataOutputSampleBufferDelegate>)realDelegate captureOutput:output
                                                                didOutputSampleBuffer:sampleBuffer
                                                                       fromConnection:connection];
    }
}
@end

@interface MGInstantsImagePickerDelegate : NSObject <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

@implementation MGInstantsImagePickerDelegate
+ (instancetype)shared {
    static MGInstantsImagePickerDelegate *delegate;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        delegate = [[MGInstantsImagePickerDelegate alloc] init];
    });
    return delegate;
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    NSURL *pickedURL = info[UIImagePickerControllerMediaURL];
    [picker dismissViewControllerAnimated:YES
                               completion:^{
                                   if (pickedURL) {
                                       MGInstantsImportPickedVideoAsync(pickedURL, ^(NSURL *localURL) {
                                           if (localURL) {
                                               MGInstantsPresentVideoForPositioning(localURL);
                                           }
                                       });
                                   } else if (image) {
                                       MGInstantsPresentImageForPositioning(image);
                                   }
                               }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface MGInstantsDocumentPickerDelegate : NSObject <UIDocumentPickerDelegate>
@end

@implementation MGInstantsDocumentPickerDelegate
+ (instancetype)shared {
    static MGInstantsDocumentPickerDelegate *delegate;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        delegate = [[MGInstantsDocumentPickerDelegate alloc] init];
    });
    return delegate;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url)
        return;
    // `asCopy:YES` already vends a local copy, so a video can be handed to the
    // trim editor by URL; only an image needs reading into memory here.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    UIImage *image = nil;
    BOOL isVideo = NO;
    NSString *type = nil;
    if ([url getResourceValue:&type forKey:NSURLTypeIdentifierKey error:nil] && type) {
        isVideo = [[UTType typeWithIdentifier:type] conformsToType:UTTypeMovie];
    }
    if (!isVideo) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        image = data ? [UIImage imageWithData:data] : nil;
    }
    if (scoped)
        [url stopAccessingSecurityScopedResource];
    [controller dismissViewControllerAnimated:YES
                                   completion:^{
                                       if (isVideo) {
                                           MGInstantsPresentVideoForPositioning(url);
                                       } else if (image) {
                                           MGInstantsPresentImageForPositioning(image);
                                       }
                                   }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    [self documentPicker:controller didPickDocumentsAtURLs:(url ? @[ url ] : @[])];
}
@end

@interface MGInstantsGalleryButtonTarget : NSObject
+ (instancetype)shared;
- (void)buttonTapped:(UIButton *)sender;
@end

/// Plain UIButton plus the menu-open haptic every other MartyGram menu button has
/// (MGChromeButton gets it from `menuWillDisplayHandler`; the action button
/// from its own interaction delegate). UIButton is the delegate of its built-in
/// context-menu interaction, so this fires for the primary-action tap too.
@interface MGInstantsGalleryButton : UIButton
@end

@implementation MGInstantsGalleryButton
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                           animator:(id<UIContextMenuInteractionAnimating>)animator {
    if ([UIButton instancesRespondToSelector:_cmd]) {
        [super contextMenuInteraction:interaction
      willDisplayMenuForConfiguration:configuration
                             animator:animator];
    }
    if (![MGUtils getBoolPref:@"general_disable_haptics"]) {
        UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
        [feedback selectionChanged];
    }
}
@end

/// Longest clip we let the user select. IG caps a recorded Instant at 6 seconds
/// (observed; the cap is not readable statically because `videoCaptureMaxDuration`
/// is a Swift lazy).
static NSTimeInterval const kMGInstantsMaxVideoSeconds = 6.0;

static NSURL *MGInstantsPendingVideoURL(void) {
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"MGInstantVideo.mp4"]];
}

static void MGInstantsClearPendingVideo(void) {
    [MGInstantsVideoStreamer stop];
    [[NSFileManager defaultManager] removeItemAtURL:MGInstantsPendingVideoURL() error:nil];
}

/// Trim + crop the chosen video to the Instants square, then arm the streamer so
/// the camera feed becomes those frames. Rendering first (rather than cropping
/// live per frame) keeps the capture callback free of per-frame work and reuses
/// the same single-pass trim+crop render as everything else.
static void MGInstantsPresentVideoForPositioning(NSURL *videoURL) {
    if (!videoURL)
        return;
    MGTrimConfiguration *configuration = [MGTrimConfiguration configurationWithVideoURL:videoURL];
    configuration.title = MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_TRIM_INSTANT_TEXT");
    configuration.allowsFrameOnly = NO;
    configuration.allowsAudioOnly = NO;
    configuration.allowsCrop = YES;
    configuration.lockedCropAspectRatio = 1.0;
    configuration.maximumDuration = kMGInstantsMaxVideoSeconds;

    [MGTrimEditorViewController presentWithConfiguration:configuration
                                                    from:MGInstantsTopPresenter()
                                              completion:^(MGTrimResult *result) {
                                                  if (!result)
                                                      return;
                                                  [MGTrimSaveCoordinator renderResult:result
                                                      progressTitle:MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_PREPARING_INSTANT_TEXT")
                                                       existingPill:nil
                                                              store:^(NSURL *renderedURL, MGTrimStoreCompletion done) {
                                                                  NSURL *destination = MGInstantsPendingVideoURL();
                                                                  NSFileManager *manager = [NSFileManager defaultManager];
                                                                  [manager removeItemAtURL:destination error:nil];
                                                                  NSError *error = nil;
                                                                  // The coordinator cleans up its temp file after this
                                                                  // block, so keep our own copy for the streamer.
                                                                  BOOL ok = [manager copyItemAtURL:renderedURL toURL:destination error:&error];
                                                                  if (ok) {
                                                                      [MGInstantsVideoStreamer startWithVideoURL:destination];
                                                                  } else {
                                                                      MGLog(@"Instants", @"[MartyGram] instant video copy failed: %@",
                                                                             error.localizedDescription);
                                                                  }
                                                                  done(ok, ok ? MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_PRESS_HOLD_RECORD_TEXT") : MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_COULD_NOT_PREPARE_VIDEO_TEXT"));
                                                              }
                                                       onSuccessTap:nil
                                                         completion:nil];
                                              }];
}

static void MGInstantsPickFromPhotos(void) {
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.mediaTypes = @[ @"public.image", @"public.movie" ];
    // Hand us the untouched file: the trim editor does its own trimming, and
    // UIImagePickerController would otherwise transcode to its own preset.
    picker.videoExportPreset = AVAssetExportPresetPassthrough;
    picker.delegate = [MGInstantsImagePickerDelegate shared];
    picker.modalPresentationStyle = UIModalPresentationFullScreen;
    [MGInstantsTopPresenter() presentViewController:picker animated:YES completion:nil];
}

static NSSet<NSNumber *> *MGInstantsUploadableMediaTypes(void) {
    return [NSSet setWithObjects:@(MGGalleryMediaTypeImage), @(MGGalleryMediaTypeVideo), nil];
}

static void MGInstantsPickFromGallery(void) {
    [MGGalleryPickerViewController presentFromViewController:MGInstantsTopPresenter()
                                                        title:MGL(@"INSTANTS_INSTANTS_GALLERY_UPLOAD_CHOOSE_MEDIA_TEXT")
                                            allowedMediaTypes:MGInstantsUploadableMediaTypes()
                                      allowsMultipleSelection:NO
                                                   completion:^(NSArray<MGGalleryFile *> *selectedFiles) {
                                                       MGGalleryFile *file = selectedFiles.firstObject;
                                                       if (!file.filePath)
                                                           return;
                                                       if (file.mediaType == MGGalleryMediaTypeVideo) {
                                                           MGInstantsPresentVideoForPositioning([NSURL fileURLWithPath:file.filePath]);
                                                           return;
                                                       }
                                                       UIImage *image = [UIImage imageWithContentsOfFile:file.filePath];
                                                       if (image)
                                                           MGInstantsPresentImageForPositioning(image);
                                                   }];
}

static void MGInstantsPickFromFiles(void) {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeImage, UTTypeMovie ] asCopy:YES];
    picker.allowsMultipleSelection = NO;
    picker.delegate = [MGInstantsDocumentPickerDelegate shared];
    [MGInstantsTopPresenter() presentViewController:picker animated:YES completion:nil];
}

/// The camera button's menu content: upload sources, then browsing what is already saved,
/// then settings -- each its own inline group, so the three concerns read as separate.
static NSArray<UIMenuElement *> *MGInstantsCameraButtonMenuGroups(void) {
    NSMutableArray<UIAction *> *sourceActions = [NSMutableArray array];
    [sourceActions addObject:[UIAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_PHOTOS")
                                                 image:[MGAssetUtils menuIconNamed:@"photo_gallery"]
                                            identifier:nil
                                               handler:^(__unused UIAction *action) {
                                                   MGInstantsPickFromPhotos();
                                               }]];
    if ([MGGalleryPickerViewController hasSelectableFilesForAllowedMediaTypes:MGInstantsUploadableMediaTypes()]) {
        [sourceActions addObject:[UIAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_GALLERY")
                                                     image:[MGAssetUtils menuIconNamed:@"martygram_gallery"]
                                                identifier:nil
                                                   handler:^(__unused UIAction *action) {
                                                       MGInstantsPickFromGallery();
                                                   }]];
    }
    [sourceActions addObject:[UIAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_FILES")
                                                 image:[MGAssetUtils menuIconNamed:@"folder"]
                                            identifier:nil
                                               handler:^(__unused UIAction *action) {
                                                   MGInstantsPickFromFiles();
                                               }]];

    UIAction *browseAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_BROWSE_SAVED")
                                                 image:[MGAssetUtils menuIconNamed:@"instants"]
                                            identifier:nil
                                               handler:^(__unused UIAction *action) {
                                                   [MGInstantsSavedUsersViewController presentFromViewController:MGInstantsTopPresenter()];
                                               }];

    UIAction *settingsAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_INSTANTS_SETTINGS")
                                                   image:[MGAssetUtils menuIconNamed:@"settings"]
                                              identifier:nil
                                                 handler:^(__unused UIAction *action) {
                                                     [MGUtils showSettingsForTopicTitle:@"Instants"];
                                                 }];

    return @[
        [UIMenu menuWithTitle:MGL(@"MENU_UPLOAD") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:sourceActions],
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ browseAction ]],
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ settingsAction ]],
    ];
}

/// Built through an uncached deferred element so the contents are rebuilt on every open:
/// "Select from Gallery" only belongs there while the Gallery holds a photo, and that
/// changes underneath a menu assembled once at button creation.
static UIMenu *MGInstantsCameraButtonMenu(void) {
    UIDeferredMenuElement *deferred =
        [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
            completion(MGInstantsCameraButtonMenuGroups());
        }];
    return [UIMenu menuWithTitle:@"" children:@[ deferred ]];
}

@implementation MGInstantsGalleryButtonTarget
+ (instancetype)shared {
    static MGInstantsGalleryButtonTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [[MGInstantsGalleryButtonTarget alloc] init];
    });
    return target;
}

- (void)buttonTapped:(UIButton *)sender {
    // Only reached on systems where the menu didn't take (it is the primary action
    // otherwise); rebuilding it here keeps the button from being a dead tap.
    sender.menu = MGInstantsCameraButtonMenu();
}
@end

// MARK: - Shared Builders

BOOL MGInstantsWindowWantsGalleryButton(UIWindow *window) {
    return MGInstantsWindowShowsCreationView(window) && !MGInstantsWindowShowsSnapView(window);
}

UIView *MGInstantsNewGalleryButtonHost(void) {
    UIView *host = [[UIView alloc] init];
    host.clipsToBounds = NO;

    MGChromeCanvas *canvas = [[MGChromeCanvas alloc] init];
    canvas.userInteractionEnabled = YES;
    [host addSubview:canvas];
    MGInstantsPinEdges(canvas, host);

    MGInstantsGalleryButton *button = [MGInstantsGalleryButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    // The whole point of the merged button is its menu, so the menu *is* the tap.
    button.showsMenuAsPrimaryAction = YES;
    button.menu = MGInstantsCameraButtonMenu();
    button.adjustsImageWhenHighlighted = YES;
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE");
    [button addTarget:[MGInstantsGalleryButtonTarget shared]
                  action:@selector(buttonTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    [canvas.contentContainer addSubview:button];
    MGInstantsPinEdges(button, canvas.contentContainer);
    objc_setAssociatedObject(host, kMGInstantsGalleryButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return host;
}

UIButton *MGInstantsGalleryButtonInHost(UIView *host) {
    UIButton *button = objc_getAssociatedObject(host, kMGInstantsGalleryButtonKey);
    return [button isKindOfClass:UIButton.class] ? button : nil;
}

void MGInstantsRefreshGalleryButtonHost(UIView *host) {
    UIButton *button = objc_getAssociatedObject(host, kMGInstantsGalleryButtonKey);
    if (![button isKindOfClass:UIButton.class])
        return;
    // The glyph follows the global "Open Menu Icon" choice, like every other MartyGram
    // button whose tap opens a menu. Re-applied whenever that choice changes, so the
    // setting takes effect without recreating the button (or restarting).
    NSString *iconName = MGActionButtonOpenMenuIconName();
    NSString *appliedIconName = objc_getAssociatedObject(button, kMGInstantsGalleryIconKey);
    if (![appliedIconName isEqualToString:iconName]) {
        UIImage *image = [MGAssetUtils instagramIconNamed:iconName
                                                 pointSize:24.0
                                             renderingMode:UIImageRenderingModeAlwaysTemplate];
        [button setImage:image forState:UIControlStateNormal];
        objc_setAssociatedObject(button, kMGInstantsGalleryIconKey, iconName, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
}

static BOOL MGInstantsGalleryFrameMatches(UIView *view, CGRect frame) {
    if (![view isKindOfClass:UIView.class] || view.hidden || !view.superview)
        return NO;
    return ABS(CGRectGetMinX(view.frame) - CGRectGetMinX(frame)) < 0.5 &&
           ABS(CGRectGetMinY(view.frame) - CGRectGetMinY(frame)) < 0.5 &&
           ABS(CGRectGetWidth(view.frame) - CGRectGetWidth(frame)) < 0.5 &&
           ABS(CGRectGetHeight(view.frame) - CGRectGetHeight(frame)) < 0.5;
}

static UIView *MGInstantsGalleryFallbackRightAnchor(UIView *header, UIView *host) {
    CGFloat halfWidth = header.bounds.size.width / 2.0;
    UIView *anchor = nil;
    CGFloat minX = CGFLOAT_MAX;

    for (UIView *subview in header.subviews) {
        if (subview == host || subview.hidden || subview.alpha < 0.01)
            continue;
        if (subview.bounds.size.width < 4.0 || subview.bounds.size.height < 4.0)
            continue;
        if (CGRectGetMidX(subview.frame) < halfWidth)
            continue;
        if (CGRectGetMinX(subview.frame) < minX) {
            anchor = subview;
            minX = CGRectGetMinX(subview.frame);
        }
    }
    return anchor;
}

static CGRect MGInstantsGalleryButtonFrame(UIView *header, UIView *host) {
    CGFloat side = 44.0;
    CGFloat gap = 0.0;
    UIView *anchor = MGInstantsHeaderArchiveButton(header) ?: MGInstantsGalleryFallbackRightAnchor(header, host);

    if (anchor) {
        return CGRectMake(CGRectGetMinX(anchor.frame) - side - gap,
                          CGRectGetMidY(anchor.frame) - side / 2.0,
                          side,
                          side);
    }

    return CGRectMake(header.bounds.size.width - side - 12.0,
                      (header.bounds.size.height - side) / 2.0,
                      side,
                      side);
}

static NSString *MGInstantsGalleryFrameKey(UIView *header, UIView *anchor, CGRect frame) {
    return [NSString stringWithFormat:@"%p|%@|%@",
                                      anchor ?: header,
                                      NSStringFromCGRect(anchor ? anchor.frame : CGRectZero),
                                      NSStringFromCGRect(frame)];
}

static void MGRemoveInstantsGalleryButton(UIView *header) {
    UIView *host = [header viewWithTag:kMGInstantsGalleryButtonTag];
    [host removeFromSuperview];
}

static void MGInstantsInstallGalleryButton(UIView *header) {
    MG_PERF_SCOPE(@"InstantsGalleryUpload.placeButton");
    if (!header)
        return;
    UIView *host = [header viewWithTag:kMGInstantsGalleryButtonTag];
    UIButton *button = [host isKindOfClass:UIView.class] ? objc_getAssociatedObject(host, kMGInstantsGalleryButtonKey) : nil;
    if (!MGInstantsCameraButtonEnabled()) {
        MGRemoveInstantsGalleryButton(header);
        return;
    }

    if (!MGInstantsHeaderHasVisibleCreationView(header) || MGInstantsHeaderHasVisibleSnapView(header)) {
        MGRemoveInstantsGalleryButton(header);
        return;
    }

    if (![button isKindOfClass:MGInstantsGalleryButton.class]) {
        [host removeFromSuperview];
        host = MGInstantsNewGalleryButtonHost();
        host.tag = kMGInstantsGalleryButtonTag;
        host.translatesAutoresizingMaskIntoConstraints = YES;
        [header addSubview:host];
    }
    MGInstantsRefreshGalleryButtonHost(host);

    UIView *anchor = MGInstantsHeaderArchiveButton(header) ?: MGInstantsGalleryFallbackRightAnchor(header, host);
    CGRect frame = MGInstantsGalleryButtonFrame(header, host);
    NSString *frameKey = MGInstantsGalleryFrameKey(header, anchor, frame);
    NSString *previousFrameKey = objc_getAssociatedObject(host, kMGInstantsGalleryFrameKey);
    if ([previousFrameKey isEqualToString:frameKey] && MGInstantsGalleryFrameMatches(host, frame)) {
        return;
    }

    if (!MGInstantsGalleryFrameMatches(host, frame)) {
        host.frame = frame;
    }
    objc_setAssociatedObject(host, kMGInstantsGalleryFrameKey, frameKey, OBJC_ASSOCIATION_COPY_NONATOMIC);

    host.hidden = NO;
    host.alpha = 1.0;
    [header bringSubviewToFront:host];
}

typedef void (*MGInstantsCreationViewLayoutIMP)(id, SEL);
typedef void (*MGInstantsCreationViewMoveIMP)(id, SEL, id);
typedef void (*MGInstantsHeaderLayoutIMP)(id, SEL);
typedef void (*MGInstantsSetSampleDelegateIMP)(id, SEL, id, dispatch_queue_t);

static MGInstantsCreationViewLayoutIMP orig_creationViewLayoutSubviews = NULL;
static MGInstantsCreationViewMoveIMP orig_creationViewWillMoveToWindow = NULL;
static MGInstantsHeaderLayoutIMP orig_headerLayoutSubviews = NULL;
static MGInstantsSetSampleDelegateIMP orig_setSampleBufferDelegate = NULL;

static void replaced_creationViewLayoutSubviews(id self, SEL _cmd) {
    if (orig_creationViewLayoutSubviews)
        orig_creationViewLayoutSubviews(self, _cmd);
    UIView *creationView = (UIView *)self;
    if (MGInstantsViewIsVisible(creationView)) {
        sMGInstantsVisibleCreationView = creationView;
        if (sMGInstantsPendingImage && MGInstantsCreationViewIsPostCapture(creationView)) {
            MGInstantsClearPendingImageForCreationView(creationView);
            return;
        }
        UIView *header = MGInstantsVisibleHeaderInWindow(MGInstantsWindowForView(creationView));
        if (header)
            MGInstantsInstallGalleryButton(header);
        else
            MGInstantsNavigationBarItemsSetNeedsUpdate();
    }
}

static void replaced_creationViewWillMoveToWindow(id self, SEL _cmd, id window) {
    if (!window && (sMGInstantsPendingImage || [MGInstantsVideoStreamer isArmed])) {
        MGInstantsClearPendingImageForCreationView((UIView *)self);
    }
    if (!window && sMGInstantsVisibleCreationView == (UIView *)self) {
        sMGInstantsVisibleCreationView = nil;
    }
    if (orig_creationViewWillMoveToWindow)
        orig_creationViewWillMoveToWindow(self, _cmd, window);
}

static void replaced_headerLayoutSubviews(id self, SEL _cmd) {
    if (orig_headerLayoutSubviews)
        orig_headerLayoutSubviews(self, _cmd);
    MGInstantsInstallGalleryButton((UIView *)self);
}

static void replaced_setSampleBufferDelegate(id self, SEL _cmd, id delegate, dispatch_queue_t queue) {
    if (delegate && MGInstantsCameraButtonEnabled() && ![delegate isKindOfClass:MGInstantsVideoBufferInjector.class]) {
        MGInstantsVideoBufferInjector *injector = [[MGInstantsVideoBufferInjector alloc] init];
        injector.realDelegate = delegate;
        objc_setAssociatedObject(self, kMGInstantsVideoInjectorKey, injector, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (orig_setSampleBufferDelegate)
            orig_setSampleBufferDelegate(self, _cmd, injector, queue);
        return;
    }
    if (orig_setSampleBufferDelegate)
        orig_setSampleBufferDelegate(self, _cmd, delegate, queue);
}

// An injected video is held on its first frame until IG actually starts
// recording, because IG records from the instant the shutter is pressed: a
// preview that was already playing would start the take mid-clip.
//
// Two independent signals are hooked because it is not obvious which one the
// QuickSnap path drives. FBCaptureCoordinator is Optic's own recorder (the
// processor controller owns one), while didStart/StopRecording is the delegate
// notification. `play`/`pause` are idempotent, so whichever fires first wins and
// the other is a no-op rather than a rewind mid-take.
static void MGInstantsHandleRecordingStart(const char *signal) {
    BOOL armed = [MGInstantsVideoStreamer isArmed];
    MGLog(@"Instants", @"[MartyGram] record start via %s (armed=%d)", signal, armed);
    if (MGInstantsCameraButtonEnabled() && armed) {
        [MGInstantsVideoStreamer play];
    }
}

static void MGInstantsHandleRecordingEnd(const char *signal) {
    BOOL armed = [MGInstantsVideoStreamer isArmed];
    MGLog(@"Instants", @"[MartyGram] record end via %s (armed=%d)", signal, armed);
    if (MGInstantsCameraButtonEnabled() && armed) {
        [MGInstantsVideoStreamer pause];
    }
}

static void (*orig_didStartRecording)(id, SEL) = NULL;
static void replaced_didStartRecording(id self, SEL _cmd) {
    MGInstantsHandleRecordingStart("IGCameraOptic.didStartRecording");
    if (orig_didStartRecording)
        orig_didStartRecording(self, _cmd);
}

static void (*orig_didStopRecording)(id, SEL) = NULL;
static void replaced_didStopRecording(id self, SEL _cmd) {
    MGInstantsHandleRecordingEnd("IGCameraOptic.didStopRecording");
    if (orig_didStopRecording)
        orig_didStopRecording(self, _cmd);
}

static void (*orig_startRecordingWithCompletion)(id, SEL, id, BOOL) = NULL;
static void replaced_startRecordingWithCompletion(id self, SEL _cmd, id completion, BOOL echoCancellation) {
    MGInstantsHandleRecordingStart("FBCaptureCoordinator.startRecording");
    if (orig_startRecordingWithCompletion)
        orig_startRecordingWithCompletion(self, _cmd, completion, echoCancellation);
}

static void (*orig_stopRecordingWithCompletion)(id, SEL, id, id) = NULL;
static void replaced_stopRecordingWithCompletion(id self, SEL _cmd, id completion, id queue) {
    MGInstantsHandleRecordingEnd("FBCaptureCoordinator.stopRecording");
    if (orig_stopRecordingWithCompletion)
        orig_stopRecordingWithCompletion(self, _cmd, completion, queue);
}

static void (*orig_cancelRecordingIfAny)(id, SEL) = NULL;
static void replaced_cancelRecordingIfAny(id self, SEL _cmd) {
    MGInstantsHandleRecordingEnd("FBCaptureCoordinator.cancelRecording");
    if (orig_cancelRecordingIfAny)
        orig_cancelRecordingIfAny(self, _cmd);
}

// The shutter's own long-press handler. IGQuickSnapCameraManager drives
// recording from Swift (its `recordingState` is a Swift stored property with no
// ObjC entry point), so the button is the closest hookable point to the actual
// start of a take -- and being a gesture handler it is necessarily @objc.
static void (*orig_captureButtonLongPress)(id, SEL, id) = NULL;
static void replaced_captureButtonLongPress(id self, SEL _cmd, id gesture) {
    if ([self isKindOfClass:UIView.class] && [gesture isKindOfClass:UIGestureRecognizer.class]) {
        MGInstantsVideoConfirmationHandleLongPress((UIView *)self, (UIGestureRecognizer *)gesture);
    }
    UIGestureRecognizerState state = [(UIGestureRecognizer *)gesture state];
    if (state == UIGestureRecognizerStateBegan) {
        MGInstantsHandleRecordingStart("IGCameraCaptureButton.longPress");
    } else if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled ||
               state == UIGestureRecognizerStateFailed) {
        MGInstantsHandleRecordingEnd("IGCameraCaptureButton.longPress");
    }
    if (orig_captureButtonLongPress)
        orig_captureButtonLongPress(self, _cmd, gesture);
}

// Since IG 453 the QuickSnap control view can show a Swift shutter
// (IGQuickSnapCaptureButton) instead of IGCameraCaptureButton, picked per account
// by a server flag (`nativeShutterIsEnabled`). Its press recognizer begins on
// touch-down and recording only starts once the hold threshold elapses, so its
// Began is not a record-start signal. It still marks the end of a take.
static void (*orig_nativeShutterPress)(id, SEL, id) = NULL;
static void replaced_nativeShutterPress(id self, SEL _cmd, id gesture) {
    if ([gesture isKindOfClass:UIGestureRecognizer.class]) {
        UIGestureRecognizerState state = [(UIGestureRecognizer *)gesture state];
        if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled ||
            state == UIGestureRecognizerStateFailed) {
            MGInstantsHandleRecordingEnd("IGQuickSnapCaptureButton.press");
        }
    }
    if (orig_nativeShutterPress)
        orig_nativeShutterPress(self, _cmd, gesture);
}

// The writer opens its session on the first frame of the take, whichever shutter
// is on screen, so it is the button-independent record-start signal. A session
// cannot start before frames arrive, so this never fires early. The handler is a
// no-op unless an injected video is armed, which only happens in the Instants
// camera.
static void (*orig_assetWriterStartSession)(id, SEL, CMTime) = NULL;
static void replaced_assetWriterStartSession(id self, SEL _cmd, CMTime startTime) {
    if ([MGInstantsVideoStreamer isArmed])
        MGInstantsHandleRecordingStart("AVAssetWriter.startSession");
    if (orig_assetWriterStartSession)
        orig_assetWriterStartSession(self, _cmd, startTime);
}

// AVCaptureMovieFileOutput provides a stable recording signal even though Optic
// owns the surrounding pipeline. Hooking AVFoundation avoids Instagram class
// churn while the handler remains gated by an armed injected video.
static void (*orig_startRecordingToOutputFileURL)(id, SEL, id, id) = NULL;
static void replaced_startRecordingToOutputFileURL(id self, SEL _cmd, id fileURL, id delegate) {
    MGInstantsHandleRecordingStart("AVCaptureMovieFileOutput.startRecording");
    if (orig_startRecordingToOutputFileURL)
        orig_startRecordingToOutputFileURL(self, _cmd, fileURL, delegate);
}

static void (*orig_movieOutputStopRecording)(id, SEL) = NULL;
static void replaced_movieOutputStopRecording(id self, SEL _cmd) {
    MGInstantsHandleRecordingEnd("AVCaptureMovieFileOutput.stopRecording");
    if (orig_movieOutputStopRecording)
        orig_movieOutputStopRecording(self, _cmd);
}

static void MGHookInstanceMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!cls || !method) {
        MGLog(@"Instants", @"[MartyGram] Missing hook target %s %@", className, NSStringFromSelector(selector));
        return;
    }
    MSHookMessageEx(cls, selector, replacement, original);
}

extern "C" void MGInstallInstantsGalleryUploadHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGInstallInstantsModeViewHooks();
        MGHookInstanceMethod("_TtC29IGQuickSnapCreationController23IGQuickSnapCreationView",
                              @selector(layoutSubviews),
                              (IMP)replaced_creationViewLayoutSubviews,
                              (IMP *)&orig_creationViewLayoutSubviews);
        MGHookInstanceMethod("_TtC29IGQuickSnapCreationController23IGQuickSnapCreationView",
                              @selector(willMoveToWindow:),
                              (IMP)replaced_creationViewWillMoveToWindow,
                              (IMP *)&orig_creationViewWillMoveToWindow);
        MGHookInstanceMethod("_TtC45IGQuickSnapNavigationV3HeaderButtonController39IGQuickSnapNavigationV3HeaderButtonView",
                              @selector(layoutSubviews),
                              (IMP)replaced_headerLayoutSubviews,
                              (IMP *)&orig_headerLayoutSubviews);
        MGHookInstanceMethod("AVCaptureVideoDataOutput",
                              @selector(setSampleBufferDelegate:queue:),
                              (IMP)replaced_setSampleBufferDelegate,
                              (IMP *)&orig_setSampleBufferDelegate);
        MGHookInstanceMethod("IGCameraOpticVideoProcessorController",
                              @selector(didStartRecording),
                              (IMP)replaced_didStartRecording,
                              (IMP *)&orig_didStartRecording);
        MGHookInstanceMethod("IGCameraOpticVideoProcessorController",
                              @selector(didStopRecording),
                              (IMP)replaced_didStopRecording,
                              (IMP *)&orig_didStopRecording);
        MGHookInstanceMethod("FBCaptureCoordinator",
                              @selector(startRecordingWithCompletion:enableEchoCancellation:),
                              (IMP)replaced_startRecordingWithCompletion,
                              (IMP *)&orig_startRecordingWithCompletion);
        MGHookInstanceMethod("FBCaptureCoordinator",
                              @selector(stopRecordingWithCompletion:callbackQueue:),
                              (IMP)replaced_stopRecordingWithCompletion,
                              (IMP *)&orig_stopRecordingWithCompletion);
        MGHookInstanceMethod("FBCaptureCoordinator",
                              @selector(cancelRecordingIfAny),
                              (IMP)replaced_cancelRecordingIfAny,
                              (IMP *)&orig_cancelRecordingIfAny);
        MGHookInstanceMethod("IGCameraCaptureButton",
                              @selector(_longPress:),
                              (IMP)replaced_captureButtonLongPress,
                              (IMP *)&orig_captureButtonLongPress);
        MGHookInstanceMethod("_TtC24IGQuickSnapCaptureButton24IGQuickSnapCaptureButton",
                              @selector(handlePressGesture:),
                              (IMP)replaced_nativeShutterPress,
                              (IMP *)&orig_nativeShutterPress);
        MGHookInstanceMethod("AVAssetWriter",
                              @selector(startSessionAtSourceTime:),
                              (IMP)replaced_assetWriterStartSession,
                              (IMP *)&orig_assetWriterStartSession);
        MGHookInstanceMethod("AVCaptureMovieFileOutput",
                              @selector(startRecordingToOutputFileURL:recordingDelegate:),
                              (IMP)replaced_startRecordingToOutputFileURL,
                              (IMP *)&orig_startRecordingToOutputFileURL);
        MGHookInstanceMethod("AVCaptureMovieFileOutput",
                              @selector(stopRecording),
                              (IMP)replaced_movieOutputStopRecording,
                              (IMP *)&orig_movieOutputStopRecording);
        [[NSNotificationCenter defaultCenter] addObserverForName:MGInstantsVideoSendConfirmedNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          if ([MGInstantsVideoStreamer isArmed]) {
                                                              MGInstantsClearPendingImageForCreationView(
                                                                  sMGInstantsVisibleCreationView);
                                                          }
                                                      }];
        MGLog(@"Instants", @"[MartyGram] Instants gallery upload hooks installed");
    });
}
