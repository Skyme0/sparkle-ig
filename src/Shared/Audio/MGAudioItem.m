#import "MGAudioItem.h"

@implementation MGAudioItem

+ (instancetype)itemWithURL:(NSURL *)url source:(MGAudioSource)source {
    if (!url.absoluteString.length)
        return nil;
    MGAudioItem *item = [[self alloc] init];
    item.url = url;
    item.source = source;
    item.sourceURLString = url.absoluteString;
    return item;
}

- (id)copyWithZone:(NSZone *)zone {
    MGAudioItem *copy = [[[self class] allocWithZone:zone] init];
    copy.url = self.url;
    copy.dashManifest = [self.dashManifest copy];
    copy.title = [self.title copy];
    copy.artist = [self.artist copy];
    copy.mediaIdentifier = [self.mediaIdentifier copy];
    copy.sourceURLString = [self.sourceURLString copy];
    copy.duration = self.duration;
    copy.bitrate = self.bitrate;
    copy.source = self.source;
    return copy;
}

- (MGGallerySource)gallerySource {
    switch (self.source) {
    case MGAudioSourceFeed:
        return MGGallerySourceFeed;
    case MGAudioSourceReels:
        return MGGallerySourceReels;
    case MGAudioSourceStories:
        return MGGallerySourceStories;
    case MGAudioSourceDMs:
    case MGAudioSourceDMNotes:
        return MGGallerySourceDMs;
    case MGAudioSourceAudioPage:
        return MGGallerySourceAudioPage;
    case MGAudioSourceOther:
    default:
        return MGGallerySourceOther;
    }
}

- (NSString *)preferredFileExtension {
    NSString *ext = self.url.pathExtension.lowercaseString;
    if (ext.length > 0 && ext.length <= 5)
        return ext;
    return @"m4a";
}

@end
