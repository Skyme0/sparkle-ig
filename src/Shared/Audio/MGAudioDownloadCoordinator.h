#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "../MediaPreview/MGFullScreenMediaPlayer.h"
#import "MGAudioItem.h"

@class MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

@interface MGAudioDownloadCoordinator : NSObject

+ (void)performAction:(MGAudioAction)action
                      item:(MGAudioItem *)item
                 presenter:(nullable UIViewController *)presenter
                sourceView:(nullable UIView *)sourceView
                  metadata:(nullable MGGallerySaveMetadata *)metadata
    notificationIdentifier:(nullable NSString *)notificationIdentifier;

+ (void)performAction:(MGAudioAction)action
                      item:(MGAudioItem *)item
                 presenter:(nullable UIViewController *)presenter
                sourceView:(nullable UIView *)sourceView
                  metadata:(nullable MGGallerySaveMetadata *)metadata
    notificationIdentifier:(nullable NSString *)notificationIdentifier
            playbackSource:(MGFullScreenPlaybackSource)playbackSource
             pausePlayback:(nullable MGMediaPreviewPlaybackBlock)pausePlayback
            resumePlayback:(nullable MGMediaPreviewPlaybackBlock)resumePlayback;

+ (nullable MGAudioItem *)audioItemFromMediaObject:(nullable id)mediaObject
                                             source:(MGAudioSource)source;

+ (nullable MGAudioItem *)audioItemFromMediaObject:(nullable id)mediaObject
                                             source:(MGAudioSource)source
                                 allowVideoFallback:(BOOL)allowVideoFallback;

+ (nullable NSURL *)bestAudioURLFromMediaObject:(nullable id)mediaObject;

+ (nullable NSURL *)bestAudioDownloadURLFromMediaObject:(nullable id)mediaObject;

+ (NSString *)processingBasenameForAudioItem:(MGAudioItem *)item;
+ (void)convertAudioAtURL:(NSURL *)sourceURL
                 basename:(NSString *)basename
                 progress:(void (^)(float progress, NSString *_Nullable title))progress
               completion:(void (^)(NSURL *_Nullable outputURL, NSError *_Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
