#import "MGStrings.h"
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryPickerViewController.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

// Long-press the comment composer's photo entry button to attach an image from the
// in-app MartyGram Gallery. A normal tap still opens Instagram's own photo
// gallery; the long-press routes through our gallery picker sheet instead and feeds
// the chosen image into the composer via the same entry point IG uses internally
// (-setupImageBeforeCommentComposingBeginWithSelectedPhoto:, which takes a UIImage).

static NSString *const kMGCommentGalleryUploadPref = @"general_comments_gallery_upload";
static const void *kMGCommentGalleryGestureKey = &kMGCommentGalleryGestureKey;

static inline BOOL MGCommentGalleryUploadEnabled(void) {
    return [MGUtils getBoolPref:kMGCommentGalleryUploadPref];
}

// _lazyPhotoEntryButton / _lazyPhotoCommentButton are IGLazyView wrappers (NOT UIViews).
// The real button view is created lazily and retrieved via -viewIfLoaded.
static UIView *MGCommentComposerLoadedView(id lazyView) {
    if (![lazyView respondsToSelector:@selector(viewIfLoaded)])
        return nil;
    id view = ((id (*)(id, SEL))objc_msgSend)(lazyView, @selector(viewIfLoaded));
    return [view isKindOfClass:[UIView class]] ? (UIView *)view : nil;
}

static UIView *MGCommentComposerPhotoEntryButton(UIView *composerView) {
    for (NSString *ivar in @[ @"_lazyPhotoEntryButton", @"_lazyPhotoCommentButton" ]) {
        id lazyView = [MGUtils getIvarForObj:composerView name:ivar.UTF8String];
        if (!lazyView)
            continue;
        UIView *button = MGCommentComposerLoadedView(lazyView);
        if (button && button.window) {
            return button;
        }
    }
    return nil;
}

// The composer view's delegate is the IGCommentComposerController, which exposes the
// public attach entry point used here. Walk up from the button to find the composer.
static UIView *MGCommentComposerViewForView(UIView *view) {
    UIView *candidate = view;
    while (candidate && ![candidate isKindOfClass:NSClassFromString(@"IGCommentComposerView")]) {
        candidate = candidate.superview;
    }
    return candidate;
}

static void MGCommentComposerAttachImage(UIView *composerView, UIImage *image) {
    if (!composerView || !image)
        return;
    id controller = nil;
    if ([composerView respondsToSelector:@selector(delegate)]) {
        controller = ((id (*)(id, SEL))objc_msgSend)(composerView, @selector(delegate));
    }
    SEL setup = @selector(setupImageBeforeCommentComposingBeginWithSelectedPhoto:);
    if (![controller respondsToSelector:setup]) {
        MGNotify(kMGNotificationDownloadGallery, MGL(@"FEED_COMMENT_COMPOSER_GALLERY_UPLOAD_COULDN_T_ATTACH_PHOTO_TEXT"), nil, @"error", MGNotificationToneError);
        return;
    }
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, setup, image);
    } @catch (NSException *exception) {
        MGLog(@"Comments", @"[MartyGram] attach photo threw: %@", exception);
    }
}

static void MGCommentComposerPresentGalleryPicker(UIView *composerView) {
    if (!composerView)
        return;

    NSSet<NSNumber *> *imageTypes = [NSSet setWithObject:@(MGGalleryMediaTypeImage)];
    if (![MGGalleryPickerViewController hasSelectableFilesForAllowedMediaTypes:imageTypes]) {
        MGNotify(kMGNotificationDownloadGallery, MGL(@"FEED_COMMENT_COMPOSER_GALLERY_UPLOAD_NO_PHOTOS_GALLERY_TEXT"), nil, @"martygram_gallery", MGNotificationToneError);
        return;
    }

    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];

    __weak UIView *weakComposer = composerView;
    [MGGalleryPickerViewController presentFromViewController:topMostController()
                                                        title:MGL(@"FEED_COMMENT_COMPOSER_GALLERY_UPLOAD_CHOOSE_PHOTO_TEXT")
                                            allowedMediaTypes:imageTypes
                                      allowsMultipleSelection:NO
                                                   completion:^(NSArray<MGGalleryFile *> *selectedFiles) {
                                                       MGGalleryFile *file = selectedFiles.firstObject;
                                                       UIImage *image = file ? [UIImage imageWithContentsOfFile:file.filePath] : nil;
                                                       if (image)
                                                           MGCommentComposerAttachImage(weakComposer, image);
                                                   }];
}

@interface MGCommentGalleryUploadTarget : NSObject
+ (instancetype)shared;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
@end

@implementation MGCommentGalleryUploadTarget
+ (instancetype)shared {
    static MGCommentGalleryUploadTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [[MGCommentGalleryUploadTarget alloc] init];
    });
    return target;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan)
        return;
    if (!MGCommentGalleryUploadEnabled())
        return;
    MGCommentComposerPresentGalleryPicker(MGCommentComposerViewForView(gesture.view));
}
@end

static void MGCommentComposerInstallLongPress(UIView *composerView) {
    if (!MGCommentGalleryUploadEnabled())
        return;

    UIView *photoButton = MGCommentComposerPhotoEntryButton(composerView);
    if (!photoButton)
        return;
    if (objc_getAssociatedObject(photoButton, kMGCommentGalleryGestureKey))
        return;

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc]
        initWithTarget:[MGCommentGalleryUploadTarget shared]
                action:@selector(handleLongPress:)];
    [photoButton addGestureRecognizer:longPress];
    objc_setAssociatedObject(photoButton, kMGCommentGalleryGestureKey, longPress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group MGCommentComposerGalleryUploadHooks

%hook IGCommentComposerView

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"CommentComposerGalleryUpload.layoutSubviews");
    MGCommentComposerInstallLongPress((UIView *)self);
}

%end

%end

extern "C" void MGInstallCommentComposerGalleryUploadHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGCommentComposerGalleryUploadHooks);
    });
}
