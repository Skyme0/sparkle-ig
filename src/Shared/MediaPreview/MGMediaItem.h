#import <UIKit/UIKit.h>

@class MGGalleryFile, MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGMediaItemType) {
    MGMediaItemTypeImage = 1,
    MGMediaItemTypeVideo = 2,
    MGMediaItemTypeAudio = 3,
};

@interface MGMediaItem : NSObject

@property (nonatomic) MGMediaItemType mediaType;
@property (nonatomic, strong, nullable) NSURL *fileURL;
@property (nonatomic, strong, nullable) NSURL *resolvedFileURL;
@property (nonatomic, strong, nullable) UIImage *image;
@property (nonatomic, strong, nullable) UIImage *thumbnail;
@property (nonatomic, strong, nullable) id sourceMediaObject;
/// The post a carousel child belongs to, for post-level metadata and 4K lookups in bulk saves.
@property (nonatomic, strong, nullable) id parentMediaObject;
@property (nonatomic, copy, nullable) NSString *title;
/// When >= 0, `MGGallerySaveMetadata.source` uses this value (`MGGallerySource`). Default -1 = not set.
@property (nonatomic, assign) NSInteger gallerySaveSource;
@property (nonatomic, strong, nullable) MGGallerySaveMetadata *galleryMetadata;
@property (nonatomic, strong, nullable) MGGalleryFile *galleryFile;
@property (nonatomic, assign) BOOL isFromGallery;

+ (instancetype)itemWithFileURL:(NSURL *)url;
+ (instancetype)itemWithImage:(UIImage *)image;
+ (instancetype)itemWithGalleryFile:(MGGalleryFile *)file;
+ (MGMediaItemType)mediaTypeForFileExtension:(NSString *)extension;

@end

NS_ASSUME_NONNULL_END
