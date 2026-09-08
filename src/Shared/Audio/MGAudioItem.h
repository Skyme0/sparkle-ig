#import <Foundation/Foundation.h>

#import "../Gallery/MGGalleryFile.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGAudioSource) {
    MGAudioSourceAudioPage = 1,
    MGAudioSourceFeed,
    MGAudioSourceReels,
    MGAudioSourceStories,
    MGAudioSourceDMs,
    MGAudioSourceDMNotes,
    MGAudioSourceOther
};

typedef NS_ENUM(NSInteger, MGAudioAction) {
    MGAudioActionShare = 1,
    MGAudioActionSaveToGallery,
    MGAudioActionSaveToFiles,
    MGAudioActionCopyURL,
    MGAudioActionPlay,
    MGAudioActionConvertAndShare,
    MGAudioActionConvertAndSaveToGallery
};

@interface MGAudioItem : NSObject <NSCopying>

@property (nonatomic, strong, nullable) NSURL *url;
@property (nonatomic, copy, nullable) NSString *dashManifest;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *artist;
@property (nonatomic, copy, nullable) NSString *mediaIdentifier;
@property (nonatomic, copy, nullable) NSString *sourceURLString;
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) NSInteger bitrate;
@property (nonatomic) MGAudioSource source;

+ (nullable instancetype)itemWithURL:(NSURL *)url source:(MGAudioSource)source;
- (MGGallerySource)gallerySource;
- (NSString *)preferredFileExtension;

@end

NS_ASSUME_NONNULL_END
