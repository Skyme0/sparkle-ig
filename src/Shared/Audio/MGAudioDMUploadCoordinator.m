#import "MGStrings.h"
#import "MGAudioDMUploadCoordinator.h"

#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryPickerViewController.h"
#import "../MediaTrim/MGTrimConfiguration.h"
#import "../MediaTrim/MGTrimEditorViewController.h"
#import "../MediaTrim/MGTrimRenderer.h"
#import "../MediaTrim/MGTrimResult.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"

@interface MGAudioDMUploadCoordinator () <UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) id senderTarget;
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, weak) UIView *sourceView;
@property (nonatomic, strong) MGNotificationPillView *progressView;
// Set by the progress pill's cancel. The conversion is stopped, and every later
// step checks this before going on, so nothing is sent.
@property (nonatomic) BOOL cancelled;
@property (nonatomic, strong) AVAssetExportSession *exportSession;
- (void)sendConvertedURL:(NSURL *)url duration:(NSTimeInterval)duration waveform:(id)waveform;
@end

static MGAudioDMUploadCoordinator *sMGAudioActiveDMUploadCoordinator;

extern void MGDMConfirmVoiceMessageIfNeeded(void (^confirmBlock)(void), void (^cancelBlock)(void));

static SEL MGAudioDMSendSelector(void) {
    return NSSelectorFromString(@"sendAudioWithURL:waveform:duration:entryPoint:aiVoiceEffectApplied:aiVoiceEffectType:messageID:quotedPublishedMessage:");
}

static SEL MGAudioDMSendLegacySelector(void) {
    return NSSelectorFromString(@"sendAudioWithURL:waveform:duration:entryPoint:messageID:quotedPublishedMessage:");
}

static SEL MGAudioDMVoiceSelector(void) {
    return NSSelectorFromString(@"voiceRecordViewController:didRecordAudioClipWithURL:waveform:duration:entryPoint:aiVoiceEffectApplied:aiVoiceEffectType:sendButtonTypeTapped:");
}

static SEL MGAudioDMVoiceLegacySelector(void) {
    return NSSelectorFromString(@"voiceRecordViewController:didRecordAudioClipWithURL:waveform:duration:entryPoint:sendButtonTypeTapped:");
}

static NSURL *MGAudioDMTemporaryURL(NSString *extension) {
    NSString *name = [NSString stringWithFormat:@"martygram-dm-audio-%@.%@",
                                                NSUUID.UUID.UUIDString,
                                                extension.length ? extension : @"m4a"];
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
}

static id MGAudioDMCreateWaveformWithSamples(NSArray<NSNumber *> *averageVolume, NSTimeInterval duration) {
    Class waveformClass = NSClassFromString(@"IGDirectAudioWaveform");
    SEL initializer = NSSelectorFromString(@"initWithVolumeRecordingInterval:averageVolume:");
    if (averageVolume.count == 0 || !waveformClass || ![waveformClass instancesRespondToSelector:initializer])
        return nil;

    double interval = (isfinite(duration) && duration > 0.0) ? MAX(duration / (double)averageVolume.count, 0.02) : 0.1;
    id waveform = ((id (*)(id, SEL, double, id))objc_msgSend)([waveformClass alloc],
                                                              initializer,
                                                              interval,
                                                              averageVolume);
    return [waveform respondsToSelector:@selector(averageVolume)] ? waveform : nil;
}

// Instagram records waveform levels at roughly 10 Hz. Decode the final file we
// hand to its sender so imported and trimmed clips describe their real audio
// instead of using a decorative pattern unrelated to the sound.
static void MGAudioDMSampleWaveform(NSURL *audioURL, NSTimeInterval duration,
                                     void (^completion)(NSArray<NSNumber *> *samples)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:audioURL options:nil];
            AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
            if (!track) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
                return;
            }

            NSTimeInterval resolvedDuration = duration;
            if (!isfinite(resolvedDuration) || resolvedDuration <= 0.0)
                resolvedDuration = CMTimeGetSeconds(asset.duration);
            if (!isfinite(resolvedDuration) || resolvedDuration <= 0.0)
                resolvedDuration = CMTimeGetSeconds(track.timeRange.duration);

            NSInteger bucketCount = MAX((NSInteger)10, MIN((NSInteger)ceil(MAX(resolvedDuration, 1.0) * 10.0), (NSInteger)300));
            double *sumSquares = calloc((size_t)bucketCount, sizeof(double));
            uint64_t *valueCounts = calloc((size_t)bucketCount, sizeof(uint64_t));
            if (!sumSquares || !valueCounts) {
                free(sumSquares);
                free(valueCounts);
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
                return;
            }

            NSError *readerError = nil;
            AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&readerError];
            NSDictionary *settings = @{
                AVFormatIDKey : @(kAudioFormatLinearPCM),
                AVLinearPCMBitDepthKey : @16,
                AVLinearPCMIsBigEndianKey : @NO,
                AVLinearPCMIsFloatKey : @NO,
                AVLinearPCMIsNonInterleaved : @NO,
            };
            AVAssetReaderTrackOutput *output = reader ? [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:settings] : nil;
            output.alwaysCopiesSampleData = NO;
            if (!reader || !output || ![reader canAddOutput:output]) {
                free(sumSquares);
                free(valueCounts);
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
                return;
            }
            [reader addOutput:output];
            if (![reader startReading]) {
                free(sumSquares);
                free(valueCounts);
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
                return;
            }

            double sampleRate = 44100.0;
            UInt32 channelCount = 1;
            CMFormatDescriptionRef format = (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject;
            if (format) {
                const AudioStreamBasicDescription *description = CMAudioFormatDescriptionGetStreamBasicDescription(format);
                if (description) {
                    if (description->mSampleRate > 0.0)
                        sampleRate = description->mSampleRate;
                    if (description->mChannelsPerFrame > 0)
                        channelCount = description->mChannelsPerFrame;
                }
            }

            int64_t estimatedValueCount = (int64_t)(MAX(resolvedDuration, 0.0) * sampleRate * channelCount);
            if (estimatedValueCount <= 0)
                estimatedValueCount = bucketCount;

            int64_t valueIndex = 0;
            while (reader.status == AVAssetReaderStatusReading) {
                CMSampleBufferRef sampleBuffer = [output copyNextSampleBuffer];
                if (!sampleBuffer)
                    break;
                CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sampleBuffer);
                if (block) {
                    size_t byteLength = CMBlockBufferGetDataLength(block);
                    size_t valueCount = byteLength / sizeof(int16_t);
                    int16_t *values = valueCount > 0 ? malloc(byteLength) : NULL;
                    if (values && CMBlockBufferCopyDataBytes(block, 0, byteLength, values) == kCMBlockBufferNoErr) {
                        for (size_t i = 0; i < valueCount; i++) {
                            NSInteger bucket = (NSInteger)((valueIndex * bucketCount) / estimatedValueCount);
                            bucket = MAX((NSInteger)0, MIN(bucket, bucketCount - 1));
                            double amplitude = (double)values[i] / 32768.0;
                            sumSquares[bucket] += amplitude * amplitude;
                            valueCounts[bucket]++;
                            valueIndex++;
                        }
                    }
                    free(values);
                }
                CMSampleBufferInvalidate(sampleBuffer);
                CFRelease(sampleBuffer);
            }

            BOOL readSucceeded = reader.status == AVAssetReaderStatusCompleted && valueIndex > 0;
            NSMutableArray<NSNumber *> *samples = readSucceeded ? [NSMutableArray arrayWithCapacity:(NSUInteger)bucketCount] : nil;
            double maximum = 0.0;
            if (readSucceeded) {
                for (NSInteger i = 0; i < bucketCount; i++) {
                    double rms = valueCounts[i] > 0 ? sqrt(sumSquares[i] / (double)valueCounts[i]) : 0.0;
                    [samples addObject:@(rms)];
                    maximum = MAX(maximum, rms);
                }
                if (maximum > 0.0) {
                    for (NSInteger i = 0; i < bucketCount; i++) {
                        // Normalize each clip while retaining its real dynamics;
                        // light gamma keeps quieter details visible in the bubble.
                        double normalized = pow(samples[i].doubleValue / maximum, 0.65);
                        samples[i] = @(normalized);
                    }
                }
            }
            free(sumSquares);
            free(valueCounts);

            dispatch_async(dispatch_get_main_queue(), ^{ completion(samples); });
        }
    });
}

static NSArray<NSNumber *> *MGAudioDMFallbackWaveformSamples(NSTimeInterval duration) {
    NSInteger count = MAX((NSInteger)10, MIN((NSInteger)ceil(MAX(duration, 1.0) * 10.0), (NSInteger)300));
    NSMutableArray<NSNumber *> *samples = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (NSInteger i = 0; i < count; i++)
        [samples addObject:@(0.12)];
    return samples;
}

static id MGAudioDMIvarValue(id object, const char *name) {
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

static id MGAudioDMCall(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!object || ![object respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGAudioDMThreadContextFromTarget(id target) {
    return MGAudioDMCall(target, @"threadViewControllerContext") ?: MGAudioDMIvarValue(target, "_threadViewControllerContext");
}

static id MGAudioDMVoiceControllerFromTarget(id target) {
    id voiceController = MGAudioDMCall(target, @"voiceController") ?: MGAudioDMIvarValue(target, "_voiceController");
    if (voiceController)
        return voiceController;

    id threadContext = MGAudioDMThreadContextFromTarget(target);
    voiceController = MGAudioDMCall(threadContext, @"voiceController") ?: MGAudioDMIvarValue(threadContext, "_voiceController");
    if (voiceController)
        return voiceController;

    id featureDelegate = MGAudioDMCall(target, @"featureDelegate") ?: MGAudioDMIvarValue(target, "_featureDelegate");
    voiceController = MGAudioDMCall(featureDelegate, @"voiceController") ?: MGAudioDMIvarValue(featureDelegate, "_voiceController");
    if (voiceController)
        return voiceController;

    id composerTapHandler = MGAudioDMCall(featureDelegate, @"composerTapHandler") ?: MGAudioDMIvarValue(featureDelegate, "_composerTapHandler");
    return MGAudioDMCall(composerTapHandler, @"voiceController") ?: MGAudioDMIvarValue(composerTapHandler, "_voiceController");
}

static id MGAudioDMMessageSenderFromTarget(id target) {
    id sender = MGAudioDMCall(target, @"messageSenderFeatureController") ?: MGAudioDMIvarValue(target, "_messageSenderFeatureController");
    if (sender)
        return sender;

    id threadContext = MGAudioDMThreadContextFromTarget(target);
    sender = MGAudioDMCall(threadContext, @"messageSenderFeatureController") ?: MGAudioDMIvarValue(threadContext, "_messageSenderFeatureController");
    if (sender)
        return sender;

    id featureDelegate = MGAudioDMCall(target, @"featureDelegate") ?: MGAudioDMIvarValue(target, "_featureDelegate");
    return MGAudioDMCall(featureDelegate, @"messageSenderFeatureController") ?: MGAudioDMIvarValue(featureDelegate, "_messageSenderFeatureController");
}

static void MGAudioDMNotify(NSString *title, NSString *message, BOOL success) {
    MGNotify(kMGNotificationDownloadShare,
              title,
              message,
              success ? @"checkmark_circle" : @"error_filled",
              success ? MGNotificationToneSuccess : MGNotificationToneError);
}

@implementation MGAudioDMUploadCoordinator

+ (BOOL)senderTargetSupportsAudioUpload:(id)senderTarget {
    id voiceController = MGAudioDMVoiceControllerFromTarget(senderTarget);
    SEL voiceSelector = MGAudioDMVoiceSelector();
    SEL voiceLegacySelector = MGAudioDMVoiceLegacySelector();
    if (voiceController && ([voiceController respondsToSelector:voiceSelector] || [voiceController respondsToSelector:voiceLegacySelector]))
        return YES;

    id sender = MGAudioDMMessageSenderFromTarget(senderTarget) ?: senderTarget;
    return sender && ([sender respondsToSelector:MGAudioDMSendSelector()] || [sender respondsToSelector:MGAudioDMSendLegacySelector()]);
}

// Shared setup for both entry points: returns the retained coordinator, or nil
// when this build has no reachable audio sender.
+ (MGAudioDMUploadCoordinator *)coordinatorForSenderTarget:(id)senderTarget
                                                  presenter:(UIViewController *)presenter
                                                 sourceView:(UIView *)sourceView {
    if (![self senderTargetSupportsAudioUpload:senderTarget] || !presenter) {
        MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT"), MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_INSTAGRAM_BUILD_NOT_EXPOSE_DIRECT_AUDIO_SENDER_TEXT"), NO);
        MGWarnLog(@"AudioUpload", @"Missing direct audio sender on target: %@", senderTarget);
        return nil;
    }

    MGAudioDMUploadCoordinator *coordinator = [[MGAudioDMUploadCoordinator alloc] init];
    coordinator.senderTarget = senderTarget;
    coordinator.presenter = presenter;
    coordinator.sourceView = sourceView ?: presenter.view;
    sMGAudioActiveDMUploadCoordinator = coordinator;
    return coordinator;
}

+ (void)presentUploadPickerForSource:(MGAudioDMUploadSource)source
                        senderTarget:(id)senderTarget
                           presenter:(UIViewController *)presenter
                          sourceView:(UIView *)sourceView {
    MGAudioDMUploadCoordinator *coordinator = [self coordinatorForSenderTarget:senderTarget
                                                                      presenter:presenter
                                                                     sourceView:sourceView];
    if (!coordinator)
        return;

    switch (source) {
        case MGAudioDMUploadSourcePhotos:
            [coordinator presentLibraryPicker];
            break;
        case MGAudioDMUploadSourceGallery:
            [coordinator presentGalleryPicker];
            break;
        case MGAudioDMUploadSourceFiles:
            [coordinator presentFilesPicker];
            break;
    }
}

+ (void)presentUploadPickerForSenderTarget:(id)senderTarget
                                 presenter:(UIViewController *)presenter
                                sourceView:(UIView *)sourceView {
    MGAudioDMUploadCoordinator *coordinator = [self coordinatorForSenderTarget:senderTarget
                                                                      presenter:presenter
                                                                     sourceView:sourceView];
    if (!coordinator)
        return;

    [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                        title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SEND_AUDIO_MESSAGE")
                                                      message:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CHOOSE_AUDIO_VIDEO_FILE_CONVERT_SEND_VOICE_NOTE_TEXT")
                                                      actions:@[
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_PHOTOS")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [coordinator presentLibraryPicker];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_GALLERY")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [coordinator presentGalleryPicker];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_FILES")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [coordinator presentFilesPicker];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                      style:MGIGAlertActionStyleCancel
                                                                                    handler:^{
                                                                                        if (sMGAudioActiveDMUploadCoordinator == coordinator)
                                                                                            sMGAudioActiveDMUploadCoordinator = nil;
                                                                                    }]
                                                      ]];
}

- (void)presentFilesPicker {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[ @"public.audio", @"public.movie", @"public.mpeg-4" ]
                                                                                                    inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    picker.popoverPresentationController.sourceView = self.sourceView ?: self.presenter.view;
    picker.popoverPresentationController.sourceRect = self.sourceView ? self.sourceView.bounds : self.presenter.view.bounds;
    [self.presenter presentViewController:picker animated:YES completion:nil];
}

- (void)presentLibraryPicker {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_LIBRARY_UNAVAILABLE_TEXT"), MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PHOTO_LIBRARY_NOT_AVAILABLE_DEVICE_TEXT"), NO);
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.mediaTypes = @[ @"public.movie" ];
    picker.delegate = self;
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    picker.popoverPresentationController.sourceView = self.sourceView ?: self.presenter.view;
    picker.popoverPresentationController.sourceRect = self.sourceView ? self.sourceView.bounds : self.presenter.view.bounds;
    [self.presenter presentViewController:picker animated:YES completion:nil];
}

- (void)presentGalleryPicker {
    __weak typeof(self) weakSelf = self;
    NSSet<NSNumber *> *mediaTypes = [NSSet setWithArray:@[ @(MGGalleryMediaTypeAudio), @(MGGalleryMediaTypeVideo) ]];
    if (![MGGalleryPickerViewController hasSelectableFilesForAllowedMediaTypes:mediaTypes]) {
        MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_NO_GALLERY_AUDIO_TEXT"), MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SAVE_AUDIO_VIDEO_GALLERY_FIRST_TEXT"), NO);
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    [MGGalleryPickerViewController presentFromViewController:self.presenter
                                                        title:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                            allowedMediaTypes:mediaTypes
                                      allowsMultipleSelection:NO
                                                   completion:^(NSArray<MGGalleryFile *> *selectedFiles) {
                                                       MGGalleryFile *file = selectedFiles.firstObject;
                                                       NSURL *fileURL = [file fileURL];
                                                       if (!file || ![file fileExists] || !fileURL) {
                                                           MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_NO_GALLERY_AUDIO_TEXT"), MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SAVE_AUDIO_VIDEO_GALLERY_FIRST_TEXT"), NO);
                                                           if (sMGAudioActiveDMUploadCoordinator == weakSelf)
                                                               sMGAudioActiveDMUploadCoordinator = nil;
                                                           return;
                                                       }
                                                       [weakSelf convertAndSendURL:fileURL];
                                                   }];
}

- (void)beginUploadProgressWithTitle:(NSString *)title subtitle:(NSString *)subtitle {
    if (!MGNotificationIsEnabled(kMGNotificationDownloadShare))
        return;
    if (!self.progressView) {
        __weak typeof(self) weakSelf = self;
        self.progressView = MGNotifyProgress(kMGNotificationDownloadShare, title ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PREPARING_AUDIO_TEXT"), ^{
            [weakSelf cancelUpload];
        });
    }
    [self.progressView updateProgressTitle:title ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PREPARING_AUDIO_TEXT") subtitle:subtitle];
    [self.progressView setProgress:0.05f animated:NO];
}

- (void)updateUploadProgress:(float)progress title:(NSString *)title subtitle:(NSString *)subtitle {
    if (!self.progressView)
        return;
    [self.progressView updateProgressTitle:title subtitle:subtitle];
    [self.progressView setProgress:progress animated:YES];
}

- (void)finishUploadProgressWithSuccess {
    if (self.progressView) {
        [self.progressView showSuccessWithTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_SENT_TEXT")
                                       subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_UPLOADED_SELECTED_FILE_VOICE_NOTE_TEXT")
                                           icon:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MGNotificationPillDuration() * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.progressView dismiss];
            self.progressView = nil;
        });
    } else {
        MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_SENT_TEXT"), MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_UPLOADED_SELECTED_FILE_VOICE_NOTE_TEXT"), YES);
    }
}

- (void)finishUploadProgressWithErrorTitle:(NSString *)title subtitle:(NSString *)subtitle {
    if (self.progressView) {
        [self.progressView showErrorWithTitle:title ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_FAILED_TEXT") subtitle:subtitle icon:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MGNotificationPillDuration() * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.progressView dismiss];
            self.progressView = nil;
        });
    } else {
        MGAudioDMNotify(title ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_FAILED_TEXT"), subtitle, NO);
    }
}

- (void)cancelUpload {
    self.cancelled = YES;
    [self.exportSession cancelExport];
    [self finishUploadProgressWithCancel];
    if (sMGAudioActiveDMUploadCoordinator == self)
        sMGAudioActiveDMUploadCoordinator = nil;
}

- (void)finishUploadProgressWithCancel {
    if (self.progressView) {
        [self.progressView dismiss];
        self.progressView = nil;
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    if (sMGAudioActiveDMUploadCoordinator == self)
        sMGAudioActiveDMUploadCoordinator = nil;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) {
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    [self convertAndSendURL:url];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (sMGAudioActiveDMUploadCoordinator == self)
        sMGAudioActiveDMUploadCoordinator = nil;
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    NSURL *url = info[UIImagePickerControllerMediaURL];
    [picker dismissViewControllerAnimated:YES
                               completion:^{
                                   if (url) {
                                       [self convertAndSendURL:url];
                                   } else if (sMGAudioActiveDMUploadCoordinator == self) {
                                       sMGAudioActiveDMUploadCoordinator = nil;
                                   }
                               }];
}

- (void)convertAndSendURL:(NSURL *)url {
    BOOL securityScoped = [url startAccessingSecurityScopedResource];
    NSURL *inputURL = url;
    NSURL *copiedURL = MGAudioDMTemporaryURL(url.pathExtension.length ? url.pathExtension : @"input");
    NSError *copyError = nil;
    [[NSFileManager defaultManager] removeItemAtURL:copiedURL error:nil];
    if ([[NSFileManager defaultManager] copyItemAtURL:url toURL:copiedURL error:&copyError]) {
        inputURL = copiedURL;
    }
    if (securityScoped)
        [url stopAccessingSecurityScopedResource];

    if (copyError && ![inputURL isFileURL]) {
        MGAudioDMNotify(MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_FAILED_TEXT"), copyError.localizedDescription ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_COULD_NOT_IMPORT_SELECTED_FILE_TEXT"), NO);
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    [self beginUploadProgressWithTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PREPARING_AUDIO_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PREPARING_VOICE_NOTE_COMPATIBLE_FILE_TEXT")];

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:inputURL options:nil];
    NSArray<NSString *> *compatiblePresets = [AVAssetExportSession exportPresetsCompatibleWithAsset:asset];
    NSString *preset = [compatiblePresets containsObject:AVAssetExportPresetAppleM4A] ? AVAssetExportPresetAppleM4A : AVAssetExportPresetPassthrough;
    AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:asset presetName:preset];
    if (!session) {
        [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_FAILED_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_COULD_NOT_CREATE_AUDIO_CONVERSION_SESSION_TEXT")];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    NSURL *outputURL = MGAudioDMTemporaryURL(@"m4a");
    [[NSFileManager defaultManager] removeItemAtURL:outputURL error:nil];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeAppleM4A;
    self.exportSession = session;
    [self updateUploadProgress:0.15f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_CONVERTING_AUDIO_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_PREPARING_VOICE_NOTE_COMPATIBLE_FILE_TEXT")];

    [session exportAsynchronouslyWithCompletionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            self.exportSession = nil;
            if (self.cancelled)
                return;
            if (session.status != AVAssetExportSessionStatusCompleted || ![[NSFileManager defaultManager] fileExistsAtPath:outputURL.path]) {
                NSString *message = session.error.localizedDescription ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_INSTAGRAM_MAY_NOT_SUPPORT_MEDIA_FORMAT");
                [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_CONVERSION_FAILED_TEXT") subtitle:message];
                if (sMGAudioActiveDMUploadCoordinator == self)
                    sMGAudioActiveDMUploadCoordinator = nil;
                return;
            }

            [self offerTrimThenSendURL:outputURL duration:CMTimeGetSeconds(asset.duration)];
        });
    }];
}

#pragma mark - Trim before send

// After the file is converted to a voice-note-compatible m4a, optionally let the
// user trim it first (pref-gated so it can be turned off). "Send" uses the file
// as-is; "Trim & Send" opens the audio trim editor and sends the rendered cut.
- (void)offerTrimThenSendURL:(NSURL *)url duration:(NSTimeInterval)duration {
    if (![MGUtils getBoolPref:@"msgs_audio_upload_trim"]) {
        [self updateUploadProgress:0.85f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SENDING_AUDIO_TEXT") subtitle:nil];
        [self sendConvertedURL:url duration:duration];
        return;
    }

    UIViewController *presenter = self.presenter;
    if (!presenter) {
        [self updateUploadProgress:0.85f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SENDING_AUDIO_TEXT") subtitle:nil];
        [self sendConvertedURL:url duration:duration];
        return;
    }

    // Drop the progress pill while the choice / editor is up.
    [self finishUploadProgressWithCancel];

    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                        title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SEND_VOICE_NOTE_TEXT")
                                                      message:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SEND_NOW_TRIM_AUDIO_FIRST_TEXT")
                                                      actions:@[
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SEND")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [weakSelf beginUploadProgressWithTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SENDING_AUDIO_TEXT") subtitle:nil];
                                                                                        [weakSelf sendConvertedURL:url duration:duration];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_TRIM_SEND")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [weakSelf presentAudioTrimForURL:url];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                      style:MGIGAlertActionStyleCancel
                                                                                    handler:^{
                                                                                        if (sMGAudioActiveDMUploadCoordinator == weakSelf)
                                                                                            sMGAudioActiveDMUploadCoordinator = nil;
                                                                                    }]
                                                      ]];
}

- (void)presentAudioTrimForURL:(NSURL *)url {
    UIViewController *presenter = self.presenter;
    if (!presenter) {
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }
    MGTrimConfiguration *config = [MGTrimConfiguration configurationWithAudioURL:url];
    __weak typeof(self) weakSelf = self;
    [MGTrimEditorViewController presentWithConfiguration:config
                                                     from:presenter
                                               completion:^(MGTrimResult *result) {
                                                   __strong typeof(weakSelf) strongSelf = weakSelf;
                                                   if (!strongSelf)
                                                       return;
                                                   if (!result) {
                                                       // Cancelled the editor → abort the whole send.
                                                       if (sMGAudioActiveDMUploadCoordinator == strongSelf)
                                                           sMGAudioActiveDMUploadCoordinator = nil;
                                                       return;
                                                   }
                                                   [strongSelf renderTrimResultThenSend:result];
                                               }];
}

- (void)renderTrimResultThenSend:(MGTrimResult *)result {
    [self beginUploadProgressWithTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_TRIMMING_AUDIO_TEXT") subtitle:nil];
    NSString *basename = [NSString stringWithFormat:@"martygram-dm-audio-trim-%@", NSUUID.UUID.UUIDString];
    __weak typeof(self) weakSelf = self;
    [MGTrimRenderer renderTrimAudioForSourceURL:result.sourceURL
                                           asset:nil
                                    startSeconds:result.startSeconds
                                 durationSeconds:result.durationSeconds
                                        basename:basename
                                      completion:^(NSURL *outputURL, NSError *error) {
                                          __strong typeof(weakSelf) strongSelf = weakSelf;
                                          if (!strongSelf || strongSelf.cancelled)
                                              return;
                                          if (!outputURL) {
                                              [strongSelf finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_TRIM_FAILED_TEXT")
                                                                                    subtitle:error.localizedDescription ?: MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_COULD_NOT_TRIM_AUDIO_TEXT")];
                                              if (sMGAudioActiveDMUploadCoordinator == strongSelf)
                                                  sMGAudioActiveDMUploadCoordinator = nil;
                                              return;
                                          }
                                          [strongSelf updateUploadProgress:0.85f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_SENDING_AUDIO_TEXT") subtitle:nil];
                                          [strongSelf sendConvertedURL:outputURL duration:result.durationSeconds];
                                      }];
}

- (void)sendConvertedURL:(NSURL *)url duration:(NSTimeInterval)duration {
    if (self.cancelled)
        return;
    if (![MGAudioDMUploadCoordinator senderTargetSupportsAudioUpload:self.senderTarget]) {
        [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_DIRECT_AUDIO_SENDER_DISAPPEARED_BEFORE_SENDING_TEXT")];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    NSTimeInterval safeDuration = isfinite(duration) && duration > 0 ? duration : 0;
    __weak typeof(self) weakSelf = self;
    MGAudioDMSampleWaveform(url, safeDuration, ^(NSArray<NSNumber *> *samples) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.cancelled)
            return;
        if (samples.count == 0) {
            MGWarnLog(@"AudioUpload", @"Could not decode waveform samples for %@; using flat fallback", url.lastPathComponent);
            samples = MGAudioDMFallbackWaveformSamples(safeDuration);
        }
        id waveform = MGAudioDMCreateWaveformWithSamples(samples, safeDuration);
        if (!waveform) {
            [strongSelf finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_COULD_NOT_CREATE_INSTAGRAM_AUDIO_WAVEFORM_TEXT")];
            if (sMGAudioActiveDMUploadCoordinator == strongSelf)
                sMGAudioActiveDMUploadCoordinator = nil;
            return;
        }
        [strongSelf sendConvertedURL:url duration:safeDuration waveform:waveform];
    });
}

- (void)sendConvertedURL:(NSURL *)url duration:(NSTimeInterval)safeDuration waveform:(id)waveform {
    if (self.cancelled)
        return;
    if (![MGAudioDMUploadCoordinator senderTargetSupportsAudioUpload:self.senderTarget]) {
        [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_DIRECT_AUDIO_SENDER_DISAPPEARED_BEFORE_SENDING_TEXT")];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }
    if (!waveform) {
        [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_COULD_NOT_CREATE_INSTAGRAM_AUDIO_WAVEFORM_TEXT")];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    id voiceController = MGAudioDMVoiceControllerFromTarget(self.senderTarget);
    SEL voiceSelector = MGAudioDMVoiceSelector();
    SEL voiceLegacySelector = MGAudioDMVoiceLegacySelector();
    if (voiceController && ([voiceController respondsToSelector:voiceSelector] || [voiceController respondsToSelector:voiceLegacySelector])) {
        MGDMConfirmVoiceMessageIfNeeded(^{
            if (self.cancelled)
                return;
            if ([voiceController respondsToSelector:voiceSelector]) {
                void (*sendVoice)(id, SEL, id, id, id, double, long long, id, id, long long) = (void (*)(id, SEL, id, id, id, double, long long, id, id, long long))objc_msgSend;
                sendVoice(voiceController, voiceSelector, nil, url, waveform, safeDuration, 0, nil, nil, 0);
            } else {
                void (*sendVoiceLegacy)(id, SEL, id, id, id, double, long long, long long) = (void (*)(id, SEL, id, id, id, double, long long, long long))objc_msgSend;
                sendVoiceLegacy(voiceController, voiceLegacySelector, nil, url, waveform, safeDuration, 0, 0);
            }
            [self updateUploadProgress:1.0f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_SENT_TEXT") subtitle:nil];
            [self finishUploadProgressWithSuccess];
            if (sMGAudioActiveDMUploadCoordinator == self)
                sMGAudioActiveDMUploadCoordinator = nil;
        },
                                         ^{
                                             [self finishUploadProgressWithCancel];
                                             if (sMGAudioActiveDMUploadCoordinator == self)
                                                 sMGAudioActiveDMUploadCoordinator = nil;
                                         });
        return;
    }

    id sender = MGAudioDMMessageSenderFromTarget(self.senderTarget) ?: self.senderTarget;
    if (![sender respondsToSelector:MGAudioDMSendSelector()] && ![sender respondsToSelector:MGAudioDMSendLegacySelector()]) {
        [self finishUploadProgressWithErrorTitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_UPLOAD_UNAVAILABLE_TEXT") subtitle:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_DIRECT_AUDIO_SENDER_DISAPPEARED_BEFORE_SENDING_TEXT")];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
        return;
    }

    MGDMConfirmVoiceMessageIfNeeded(^{
        if (self.cancelled)
            return;
        if ([sender respondsToSelector:MGAudioDMSendSelector()]) {
            void (*sendAudio)(id, SEL, id, id, double, long long, id, id, id, id) = (void (*)(id, SEL, id, id, double, long long, id, id, id, id))objc_msgSend;
            sendAudio(sender,
                      MGAudioDMSendSelector(),
                      url,
                      waveform,
                      safeDuration,
                      0,
                      nil,
                      nil,
                      nil,
                      nil);
        } else {
            SEL legacySelector = MGAudioDMSendLegacySelector();
            void (*sendAudioLegacy)(id, SEL, id, id, double, long long, id, id) = (void (*)(id, SEL, id, id, double, long long, id, id))objc_msgSend;
            sendAudioLegacy(sender,
                            legacySelector,
                            url,
                            waveform,
                            safeDuration,
                            0,
                            nil,
                            nil);
        }
        [self updateUploadProgress:1.0f title:MGL(@"AUDIO_AUDIO_DMUPLOAD_COORDINATOR_AUDIO_SENT_TEXT") subtitle:nil];
        [self finishUploadProgressWithSuccess];
        if (sMGAudioActiveDMUploadCoordinator == self)
            sMGAudioActiveDMUploadCoordinator = nil;
    },
                                     ^{
                                         [self finishUploadProgressWithCancel];
                                         if (sMGAudioActiveDMUploadCoordinator == self)
                                             sMGAudioActiveDMUploadCoordinator = nil;
                                     });
}

@end
