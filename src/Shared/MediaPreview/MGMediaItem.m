#import "MGMediaItem.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"

@implementation MGMediaItem

- (instancetype)init {
    if ((self = [super init])) {
        _gallerySaveSource = -1;
    }
    return self;
}

+ (instancetype)itemWithFileURL:(NSURL *)url {
    MGMediaItem *item = [[MGMediaItem alloc] init];
    item.fileURL = url;
    item.mediaType = [self mediaTypeForFileExtension:url.pathExtension];
    return item;
}

+ (instancetype)itemWithImage:(UIImage *)image {
    MGMediaItem *item = [[MGMediaItem alloc] init];
    item.image = image;
    item.mediaType = MGMediaItemTypeImage;
    return item;
}

+ (instancetype)itemWithGalleryFile:(MGGalleryFile *)file {
    MGMediaItem *item = [[MGMediaItem alloc] init];
    item.galleryFile = file;
    item.isFromGallery = YES;
    item.fileURL = [file fileURL];
    item.mediaType = (file.mediaType == MGGalleryMediaTypeAudio) ? MGMediaItemTypeAudio : ((file.mediaType == MGGalleryMediaTypeVideo) ? MGMediaItemTypeVideo : MGMediaItemTypeImage);
    MGGallerySaveMetadata *meta = [[MGGallerySaveMetadata alloc] init];
    meta.source = file.source;
    meta.sourceUsername = file.sourceUsername;
    meta.sourceUserPK = file.sourceUserPK;
    meta.sourceProfileURLString = file.sourceProfileURLString;
    meta.sourceMediaPK = file.sourceMediaPK;
    meta.sourceMediaCode = file.sourceMediaCode;
    meta.sourceMediaURLString = file.sourceMediaURLString;
    item.galleryMetadata = meta;

    // Cache-only. The gallery builds one item per file in the folder before it
    // presents the preview, so anything that touches the disk here is paid N
    // times on the main thread -- and loadThumbnailForFile: additionally force
    // decodes the JPEG, which made opening a single item in a large folder take
    // seconds. Pages that actually need the thumbnail load it lazily
    // (-[MGMediaCacheManager loadThumbnailForVideoItem:]).
    UIImage *thumb = [MGGalleryFile cachedThumbnailForFile:file];
    if (thumb) {
        item.thumbnail = thumb;
    }

    return item;
}

+ (MGMediaItemType)mediaTypeForFileExtension:(NSString *)extension {
    NSString *ext = extension.lowercaseString;
    if ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] ||
        [ext isEqualToString:@"m4v"] || [ext isEqualToString:@"avi"] ||
        [ext isEqualToString:@"webm"]) {
        return MGMediaItemTypeVideo;
    }
    if ([ext isEqualToString:@"m4a"] || [ext isEqualToString:@"aac"] ||
        [ext isEqualToString:@"mp3"] || [ext isEqualToString:@"wav"] ||
        [ext isEqualToString:@"caf"] || [ext isEqualToString:@"flac"] ||
        [ext isEqualToString:@"opus"] || [ext isEqualToString:@"ogg"]) {
        return MGMediaItemTypeAudio;
    }
    return MGMediaItemTypeImage;
}

@end
