#import "MGStrings.h"
#import "MGMediaDMUploadCoordinator.h"

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryPickerViewController.h"
#import "../UI/MGNotificationCenter.h"

static SEL MGMediaDMSendImageSelector(void) {
    return NSSelectorFromString(@"sendImage:");
}

static id MGMediaDMIvarValue(id object, const char *name) {
    if (!object || !name)
        return nil;
    @try {
        for (Class cls = [object class]; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
            Ivar ivar = class_getInstanceVariable(cls, name);
            if (!ivar)
                continue;
            const char *encoding = ivar_getTypeEncoding(ivar);
            if (encoding && encoding[0] == '@')
                return object_getIvar(object, ivar);
        }
    } @catch (__unused NSException *exception) {
    }
    return nil;
}

static id MGMediaDMCall(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!object || ![object respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGMediaDMThreadContextFromTarget(id target) {
    return MGMediaDMCall(target, @"threadViewControllerContext") ?: MGMediaDMIvarValue(target, "_threadViewControllerContext");
}

static id MGMediaDMMessageSenderFromTarget(id target) {
    id sender = MGMediaDMCall(target, @"messageSenderFeatureController") ?: MGMediaDMIvarValue(target, "_messageSenderFeatureController");
    if (sender)
        return sender;

    id threadContext = MGMediaDMThreadContextFromTarget(target);
    sender = MGMediaDMCall(threadContext, @"messageSenderFeatureController") ?: MGMediaDMIvarValue(threadContext, "_messageSenderFeatureController");
    if (sender)
        return sender;

    id featureDelegate = MGMediaDMCall(target, @"featureDelegate") ?: MGMediaDMIvarValue(target, "_featureDelegate");
    return MGMediaDMCall(featureDelegate, @"messageSenderFeatureController") ?: MGMediaDMIvarValue(featureDelegate, "_messageSenderFeatureController");
}

static void MGMediaDMNotify(NSString *title, NSString *message, BOOL success) {
    MGNotify(kMGNotificationDownloadShare,
              title,
              message,
              success ? @"checkmark_circle" : @"error_filled",
              success ? MGNotificationToneSuccess : MGNotificationToneError);
}

@interface MGMediaDMUploadCoordinator ()
@property (nonatomic, strong) id senderTarget;
@end

static MGMediaDMUploadCoordinator *sMGMediaActiveDMUploadCoordinator;

@implementation MGMediaDMUploadCoordinator

+ (BOOL)senderTargetSupportsMediaUpload:(id)senderTarget {
    id sender = MGMediaDMMessageSenderFromTarget(senderTarget) ?: senderTarget;
    return sender && [sender respondsToSelector:MGMediaDMSendImageSelector()];
}

+ (void)presentGalleryUploadPickerForSenderTarget:(id)senderTarget
                                        presenter:(UIViewController *)presenter
                                       sourceView:(UIView *)sourceView {
    if (![self senderTargetSupportsMediaUpload:senderTarget] || !presenter) {
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_MEDIA_UPLOAD_UNAVAILABLE_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_INSTAGRAM_BUILD_NOT_EXPOSE_DIRECT_MEDIA_SENDER_TEXT"), NO);
        MGWarnLog(@"MediaUpload", @"Missing direct media sender on target: %@", senderTarget);
        return;
    }

    NSSet<NSNumber *> *mediaTypes = [NSSet setWithObject:@(MGGalleryMediaTypeImage)];
    if (![MGGalleryPickerViewController hasSelectableFilesForAllowedMediaTypes:mediaTypes]) {
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_NO_GALLERY_PHOTOS_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_SAVE_PHOTO_GALLERY_FIRST_TEXT"), NO);
        return;
    }

    MGMediaDMUploadCoordinator *coordinator = [[MGMediaDMUploadCoordinator alloc] init];
    coordinator.senderTarget = senderTarget;
    sMGMediaActiveDMUploadCoordinator = coordinator;

    __weak typeof(coordinator) weakCoordinator = coordinator;
    [MGGalleryPickerViewController presentFromViewController:presenter
                                                        title:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                            allowedMediaTypes:mediaTypes
                                      allowsMultipleSelection:NO
                                                   completion:^(NSArray<MGGalleryFile *> *selectedFiles) {
                                                       MGGalleryFile *file = selectedFiles.firstObject;
                                                       NSURL *fileURL = [file fileURL];
                                                       if (!file || ![file fileExists] || !fileURL) {
                                                           if (sMGMediaActiveDMUploadCoordinator == weakCoordinator)
                                                               sMGMediaActiveDMUploadCoordinator = nil;
                                                           return;
                                                       }
                                                       [weakCoordinator sendImageFromURL:fileURL];
                                                   }];
}

- (void)sendImageFromURL:(NSURL *)url {
    UIImage *image = [UIImage imageWithContentsOfFile:url.path];
    if (!image) {
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_MEDIA_UPLOAD_FAILED_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_COULD_NOT_READ_SELECTED_PHOTO_TEXT"), NO);
        if (sMGMediaActiveDMUploadCoordinator == self)
            sMGMediaActiveDMUploadCoordinator = nil;
        return;
    }

    id sender = MGMediaDMMessageSenderFromTarget(self.senderTarget) ?: self.senderTarget;
    if (![sender respondsToSelector:MGMediaDMSendImageSelector()]) {
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_MEDIA_UPLOAD_UNAVAILABLE_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_DIRECT_MEDIA_SENDER_DISAPPEARED_BEFORE_SENDING_TEXT"), NO);
        if (sMGMediaActiveDMUploadCoordinator == self)
            sMGMediaActiveDMUploadCoordinator = nil;
        return;
    }

    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(sender, MGMediaDMSendImageSelector(), image);
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_PHOTO_SENT_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_SENT_SELECTED_PHOTO_CHAT_TEXT"), YES);
    } @catch (__unused NSException *exception) {
        MGMediaDMNotify(MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_MEDIA_UPLOAD_FAILED_TEXT"), MGL(@"MEDIA_UPLOAD_MEDIA_DMUPLOAD_COORDINATOR_INSTAGRAM_REJECTED_SELECTED_PHOTO_TEXT"), NO);
    }
    if (sMGMediaActiveDMUploadCoordinator == self)
        sMGMediaActiveDMUploadCoordinator = nil;
}

@end
