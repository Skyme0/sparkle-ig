#pragma once

#import "../UI/MGChrome.h"
#import "ActionButtonLookupUtils.h"
#import <UIKit/UIKit.h>

@class MGGallerySaveMetadata;

typedef NS_ENUM(NSInteger, MGActionButtonSource) {
    MGActionButtonSourceFeed = 1,
    MGActionButtonSourceReels = 2,
    MGActionButtonSourceStories = 3,
    MGActionButtonSourceDirect = 4,
    MGActionButtonSourceProfile = 5,
    MGActionButtonSourceInstants = 6
};

FOUNDATION_EXPORT NSString *const kMGActionNone;
FOUNDATION_EXPORT NSString *const kMGActionDownloadLibrary;
FOUNDATION_EXPORT NSString *const kMGActionDownloadShare;
FOUNDATION_EXPORT NSString *const kMGActionCopyDownloadLink;
FOUNDATION_EXPORT NSString *const kMGActionCopyMedia;
FOUNDATION_EXPORT NSString *const kMGActionDownloadGallery;
FOUNDATION_EXPORT NSString *const kMGActionTrimSave;
FOUNDATION_EXPORT NSString *const kMGActionEditSave;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAudio;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAudioShare;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAudioGallery;
FOUNDATION_EXPORT NSString *const kMGActionPlayAudio;
FOUNDATION_EXPORT NSString *const kMGActionCopyAudioURL;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAll;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAllLibrary;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAllShare;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAllGallery;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAllClipboard;
FOUNDATION_EXPORT NSString *const kMGActionDownloadAllLinks;
FOUNDATION_EXPORT NSString *const kMGActionExpand;
FOUNDATION_EXPORT NSString *const kMGActionViewThumbnail;
FOUNDATION_EXPORT NSString *const kMGActionCopyCaption;
FOUNDATION_EXPORT NSString *const kMGActionOpenTopicSettings;
FOUNDATION_EXPORT NSString *const kMGActionDeletedMessagesLog;
FOUNDATION_EXPORT NSString *const kMGActionRepost;
FOUNDATION_EXPORT NSString *const kMGActionToggleStorySeenUserRule;
FOUNDATION_EXPORT NSString *const kMGActionToggleStoryAutoSaveUserRule;
FOUNDATION_EXPORT NSString *const kMGActionToggleDirectAutoSaveThreadRule;
FOUNDATION_EXPORT NSString *const kMGActionToggleInstantsAutoSaveUserRule;
FOUNDATION_EXPORT NSString *const kMGActionToggleProfileStorySeenUserRule;
FOUNDATION_EXPORT NSString *const kMGActionToggleProfileMessagesSeenUserRule;
FOUNDATION_EXPORT NSString *const kMGActionStoryMentionsSheet;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyInfo;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyID;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyUsername;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyName;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyBio;
FOUNDATION_EXPORT NSString *const kMGActionProfileCopyLink;
FOUNDATION_EXPORT NSString *const MGActionButtonConfigurationDidChangeNotification;

@interface MGActionMenuButton : MGChromeButton
@end

typedef id _Nullable (^MGActionButtonMediaResolver)(id context);
typedef NSInteger (^MGActionButtonIndexResolver)(id context);
typedef NSString *_Nullable (^MGActionButtonCaptionResolver)(id context, id _Nullable media, NSArray *entries, NSInteger currentIndex);
typedef BOOL (^MGActionButtonRepostHandler)(id context);
typedef BOOL (^MGActionButtonVisibilityResolver)(id context, NSString *identifier, id _Nullable media, NSArray *entries, NSInteger currentIndex);

@interface MGActionButtonContext : NSObject
@property (nonatomic, assign) MGActionButtonSource source;
@property (nonatomic, weak, nullable) UIView *view;
@property (nonatomic, weak, nullable) UIViewController *controller;
@property (nonatomic, assign) NSInteger currentIndexOverride;
@property (nonatomic, strong, nullable) id mediaOverride;
@property (nonatomic, copy, nullable) NSString *settingsTitle;
@property (nonatomic, copy, nullable) NSArray<NSString *> *supportedActions;
@property (nonatomic, copy, nullable) MGActionButtonMediaResolver mediaResolver;
@property (nonatomic, copy, nullable) MGActionButtonMediaResolver bulkMediaResolver;
@property (nonatomic, copy, nullable) MGActionButtonIndexResolver currentIndexResolver;
@property (nonatomic, copy, nullable) MGActionButtonCaptionResolver captionResolver;
@property (nonatomic, copy, nullable) MGActionButtonRepostHandler repostHandler;
@property (nonatomic, copy, nullable) MGActionButtonVisibilityResolver visibilityResolver;
@end

#ifdef __cplusplus
extern "C" {
#endif
UIButton *MGActionButtonWithTag(UIView *container, NSInteger tag);
void MGApplyButtonStyle(UIButton *button, MGActionButtonSource source);
BOOL MGIsDirectVisualViewerAncestor(UIView *view);
void MGConfigureActionButton(UIButton *button, MGActionButtonContext *context);
MGActionButtonContext *MGActionButtonContextFromButton(UIButton *button);
NSString *MGActionButtonTitleForIdentifier(NSString *identifier);
UIImage *MGActionButtonMenuIconForIdentifier(NSString *identifier, CGFloat size);
// Glyph name shown on the action button when its default tap action is "Open
// Menu" (kMGActionNone). User-configurable; defaults to "action".
NSString *MGActionButtonOpenMenuIconName(void);
BOOL MGExecuteActionIdentifier(NSString *identifier, MGActionButtonContext *context, BOOL isDefaultTap);
/// Resolves `media` down to the photo/video URLs and gallery metadata a manual save
/// would produce. Lets non-action-button callers (auto-save) reuse the action button's
/// own resolution instead of duplicating it, so their files carry identical metadata
/// and the quality manager sees exactly what it sees on a manual save.
///
/// Either URL may come back nil (a photo has no videoURL, and vice versa). Returns NO
/// when neither resolves.
BOOL MGResolveGalleryDownloadForMedia(id _Nullable media,
                                       MGActionButtonSource source,
                                       NSString *_Nullable fallbackUsername,
                                       NSURL *_Nullable *_Nullable outPhotoURL,
                                       NSURL *_Nullable *_Nullable outVideoURL,
                                       MGGallerySaveMetadata *_Nullable *_Nullable outMetadata);
NSArray<NSString *> *MGConfiguredBulkActionIdentifiersForSource(MGActionButtonSource source);
NSArray *MGActionButtonCarouselChildren(id _Nullable media);
void MGArmPendingRepostFeedback(MGActionButtonContext *context);
NSDictionary<NSString *, NSString *> *_Nullable MGConsumePendingRepostFeedback(MGActionButtonSource source);
void MGPauseStoryPlaybackFromOverlaySubview(UIView *overlayView);
void MGResumeStoryPlaybackFromOverlaySubview(UIView *overlayView);
#ifdef __cplusplus
}
#endif
