#import "MGStrings.h"
#import "MGDownloadDestinationWriter.h"

#import "../../Utils.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../UI/MGNotificationCenter.h"
#import "MGDownloadDuplicatePolicy.h"
#import <Photos/Photos.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation MGDownloadDestinationWriter

+ (BOOL)isVideoFileAtURL:(NSURL *)fileURL {
    NSString *ext = fileURL.pathExtension.lowercaseString;
    NSSet<NSString *> *videoExtensions = [NSSet setWithArray:@[
        @"mp4", @"mov", @"m4v", @"avi", @"webm", @"mkv", @"3gp"
    ]];
    return [videoExtensions containsObject:ext];
}

+ (BOOL)isAudioFileAtURL:(NSURL *)fileURL {
    NSString *ext = fileURL.pathExtension.lowercaseString;
    NSSet<NSString *> *audioExtensions = [NSSet setWithArray:@[
        @"m4a", @"aac", @"mp3", @"wav", @"caf", @"aiff", @"flac", @"opus", @"ogg"
    ]];
    return [audioExtensions containsObject:ext];
}

+ (void)saveFileURLToPhotos:(NSURL *)fileURL
                   metadata:(MGGallerySaveMetadata *)metadata
                 completion:(void (^)(BOOL success, NSError *error))completion {
    BOOL isVideo = [self isVideoFileAtURL:fileURL];
    MGGalleryMediaType mediaType =
        [self isAudioFileAtURL:fileURL]
            ? MGGalleryMediaTypeAudio
            : (isVideo ? MGGalleryMediaTypeVideo : MGGalleryMediaTypeImage);
    __block NSString *assetLocalIdentifier = nil;

    BOOL albumEnabled = [MGUtils getBoolPref:@"downloads_photos_album_enabled"];
    NSString *albumName = albumEnabled ? [MGUtils getStringPref:@"downloads_photos_album"] : nil;

    if (albumName.length > 0) {
        PHFetchOptions *fetchOptions = [[PHFetchOptions alloc] init];
        fetchOptions.predicate = [NSPredicate predicateWithFormat:@"title = %@", albumName];
        PHFetchResult *fetchResult = [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum
                                                                              subtype:PHAssetCollectionSubtypeAny
                                                                              options:fetchOptions];
        PHAssetCollection *collection = fetchResult.firstObject;

        [[PHPhotoLibrary sharedPhotoLibrary]
            performChanges:^{
                PHAssetChangeRequest *assetRequest = nil;
                if (isVideo) {
                    assetRequest = [PHAssetChangeRequest
                        creationRequestForAssetFromVideoAtFileURL:fileURL];
                } else {
                    assetRequest = [PHAssetChangeRequest
                        creationRequestForAssetFromImageAtFileURL:fileURL];
                }
                PHObjectPlaceholder *assetPlaceholder = assetRequest.placeholderForCreatedAsset;
                assetLocalIdentifier = assetPlaceholder.localIdentifier;

                PHAssetCollectionChangeRequest *albumChangeRequest = nil;
                if (collection) {
                    albumChangeRequest = [PHAssetCollectionChangeRequest changeRequestForAssetCollection:collection];
                } else {
                    albumChangeRequest = [PHAssetCollectionChangeRequest creationRequestForAssetCollectionWithTitle:albumName];
                }
                [albumChangeRequest addAssets:@[assetPlaceholder]];
            }
            completionHandler:^(BOOL success, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (success) {
                        [MGDownloadDuplicatePolicy
                            recordPhotosSaveWithMetadata:metadata
                                               mediaType:mediaType
                                    assetLocalIdentifier:assetLocalIdentifier];
                    }
                    if (completion)
                        completion(success, error);
                });
            }];
    } else {
        [[PHPhotoLibrary sharedPhotoLibrary]
            performChanges:^{
                PHAssetChangeRequest *request = nil;
                if (isVideo) {
                    request = [PHAssetChangeRequest
                        creationRequestForAssetFromVideoAtFileURL:fileURL];
                } else {
                    request = [PHAssetChangeRequest
                        creationRequestForAssetFromImageAtFileURL:fileURL];
                }
                assetLocalIdentifier =
                    request.placeholderForCreatedAsset.localIdentifier;
            }
            completionHandler:^(BOOL success, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (success) {
                        [MGDownloadDuplicatePolicy
                            recordPhotosSaveWithMetadata:metadata
                                               mediaType:mediaType
                                    assetLocalIdentifier:assetLocalIdentifier];
                    }
                    if (completion)
                        completion(success, error);
                });
            }];
    }
}

+ (MGGalleryFile *)saveFileURLToGallery:(NSURL *)fileURL
                                metadata:(MGGallerySaveMetadata *)metadata
                                   error:(NSError **)error {
    MGGalleryMediaType galleryType =
        [self isAudioFileAtURL:fileURL]
            ? MGGalleryMediaTypeAudio
            : ([self isVideoFileAtURL:fileURL] ? MGGalleryMediaTypeVideo
                                               : MGGalleryMediaTypeImage);
    return [MGGalleryFile saveFileToGallery:fileURL
                                      source:MGGallerySourceOther
                                   mediaType:galleryType
                                  folderPath:nil
                                    metadata:metadata
                                       error:error];
}

- (void)finalizeFileAtPath:(NSString *)stagedPath
                   request:(MGDownloadRequest *)request
               itemRequest:(MGDownloadItemRequest *)itemRequest
                 presenter:(UIViewController *)presenter
                anchorView:(UIView *)anchorView
                completion:(MGDownloadDestinationCompletion)completion {
    NSURL *fileURL = [NSURL fileURLWithPath:stagedPath];
    MGGallerySaveMetadata *metadata = itemRequest.metadata ?: request.metadata;
    switch (request.destination) {
    case MGDownloadDestinationPhotos:
        [self saveToPhotos:fileURL
                  metadata:metadata
               itemRequest:itemRequest
                completion:completion];
        break;
    case MGDownloadDestinationGallery:
        [self saveToGallery:fileURL metadata:metadata completion:completion];
        break;
    case MGDownloadDestinationShare:
        [self presentShare:fileURL
                   request:request
                 presenter:presenter
                anchorView:anchorView
                completion:completion];
        break;
    case MGDownloadDestinationClipboard:
        [self copyToClipboard:fileURL
                  itemRequest:itemRequest
                   completion:completion];
        break;
    case MGDownloadDestinationCacheOnly:
        if (completion)
            completion(stagedPath, nil, nil);
        break;
    }
}

- (void)saveToPhotos:(NSURL *)fileURL
            metadata:(MGGallerySaveMetadata *)metadata
         itemRequest:(MGDownloadItemRequest *)itemRequest
          completion:(MGDownloadDestinationCompletion)completion {
    if (itemRequest.mediaKind == MGDownloadMediaKindAudio ||
        [[self class] isAudioFileAtURL:fileURL]) {
        if (completion) {
            completion(nil, nil,
                       MGDownloadError(MGDownloadErrorAudioPhotosUnsupported,
                                        MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_AUDIO_CANNOT_SAVED_PHOTOS_TEXT"),
                                        MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_USE_GALLERY_SHARE_INSTEAD_TEXT")));
        }
        return;
    }
    [[self class]
        saveFileURLToPhotos:fileURL
                   metadata:metadata
                 completion:^(BOOL success, NSError *error) {
                     if (!success) {
                         NSString *desc = error.localizedDescription
                                              ?: MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_SAVE_PHOTOS_CHECK_PHOTO_LIBRARY_PERMISSION_TEXT");
                         if (completion)
                             completion(
                                 nil, nil,
                                 MGDownloadError(MGDownloadErrorPhotosSaveFailed,
                                                  desc, nil));
                         return;
                     }
                     if (completion)
                         completion(fileURL.path, nil, nil);
                 }];
}

- (void)saveToGallery:(NSURL *)fileURL
             metadata:(MGGallerySaveMetadata *)metadata
           completion:(MGDownloadDestinationCompletion)completion {
    NSError *error = nil;
    MGGalleryFile *file = [[self class] saveFileURLToGallery:fileURL
                                                     metadata:metadata
                                                        error:&error];
    if (!file) {
        if (completion)
            completion(nil, nil,
                       MGDownloadError(MGDownloadErrorGallerySaveFailed,
                                        error.localizedDescription
                                            ?: MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_SAVE_GALLERY_TEXT"),
                                        nil));
        return;
    }
    if (completion)
        completion(file.filePath, nil, nil);
}

- (void)presentShare:(NSURL *)fileURL
             request:(MGDownloadRequest *)request
           presenter:(UIViewController *)presenter
          anchorView:(UIView *)anchorView
          completion:(MGDownloadDestinationCompletion)completion {
    UIViewController *host = presenter ?: topMostController();
    if (!host) {
        if (completion)
            completion(nil, nil,
                       MGDownloadError(MGDownloadErrorSharePresentationFailed,
                                        MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_PRESENT_SHARE_SHEET_TEXT"), nil));
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (request.items.count > 1) {
            UIActivityViewController *vc =
                [[UIActivityViewController alloc] initWithActivityItems:@[ fileURL ]
                                                  applicationActivities:nil];
            if (anchorView && UIDevice.currentDevice.userInterfaceIdiom ==
                                  UIUserInterfaceIdiomPad) {
                vc.popoverPresentationController.sourceView = anchorView;
                vc.popoverPresentationController.sourceRect = anchorView.bounds;
            }
            [host presentViewController:vc animated:YES completion:nil];
        } else {
            [MGUtils showShareVC:fileURL];
        }
        if (completion)
            completion(fileURL.path, nil, nil);
    });
}

- (void)copyToClipboard:(NSURL *)fileURL
            itemRequest:(MGDownloadItemRequest *)itemRequest
             completion:(MGDownloadDestinationCompletion)completion {
    if (itemRequest.linkString.length > 0 && !fileURL.isFileURL) {
        UIPasteboard.generalPasteboard.string = itemRequest.linkString;
        if (completion)
            completion(nil, nil, nil);
        return;
    }
    NSDictionary *attrs =
        [[NSFileManager defaultManager] attributesOfItemAtPath:fileURL.path
                                                         error:nil];
    int64_t size = [attrs[NSFileSize] longLongValue];
    if (size > 80 * 1024 * 1024) {
        if (completion)
            completion(nil, nil,
                       MGDownloadError(
                           MGDownloadErrorClipboardTooLarge,
                           MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_FILE_TOO_LARGE_COPY_CLIPBOARD_TEXT"), nil));
        return;
    }
    NSString *ext = fileURL.pathExtension.lowercaseString;
    NSString *uti = @"public.data";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"])
        uti = UTTypeJPEG.identifier;
    else if ([ext isEqualToString:@"png"])
        uti = UTTypePNG.identifier;
    else if ([ext isEqualToString:@"gif"])
        uti = UTTypeGIF.identifier;
    else if ([ext isEqualToString:@"webp"])
        uti = UTTypeWebP.identifier;
    else if ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"])
        uti = UTTypeMovie.identifier;
    else if ([ext isEqualToString:@"m4a"] || [ext isEqualToString:@"mp3"])
        uti = UTTypeAudio.identifier;
    NSData *data = [NSData dataWithContentsOfURL:fileURL
                                         options:NSDataReadingMappedIfSafe
                                           error:nil];
    if (!data) {
        if (completion)
            completion(nil, nil,
                       MGDownloadError(MGDownloadErrorFileMoveFailed,
                                        MGL(@"DOWNLOADS_DOWNLOAD_DESTINATION_WRITER_COULD_NOT_READ_FILE_CLIPBOARD_TEXT"), nil));
        return;
    }
    [UIPasteboard generalPasteboard].items = @[ @{uti : data} ];
    if (completion)
        completion(fileURL.path, nil, nil);
}

@end
