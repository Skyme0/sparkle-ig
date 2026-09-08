#import "MGNotificationPillView.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const kMGNotificationDownloadLibrary;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadShare;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyDownloadLink;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyMedia;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAllLibrary;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAllShare;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAllGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAllClipboard;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAllLinks;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadQueueFinished;
FOUNDATION_EXPORT NSString *const kMGNotificationQueuedDownloadFailed;
FOUNDATION_EXPORT NSString *const kMGNotificationExpand;
FOUNDATION_EXPORT NSString *const kMGNotificationViewThumbnail;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyCaption;
FOUNDATION_EXPORT NSString *const kMGNotificationOpenTopicSettings;
FOUNDATION_EXPORT NSString *const kMGNotificationRepost;

FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAudio;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAudioShare;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadAudioGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationPlayAudio;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyAudioURL;

FOUNDATION_EXPORT NSString *const kMGNotificationStoryMarkSeen;
FOUNDATION_EXPORT NSString *const kMGNotificationStorySeenUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationStoryMentionsSheet;
FOUNDATION_EXPORT NSString *const kMGNotificationStoryAutoSave;
FOUNDATION_EXPORT NSString *const kMGNotificationStoryAutoSaveUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationAutoSaveSummary;
FOUNDATION_EXPORT NSString *const kMGNotificationAutoSavePending;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectVisualMarkSeen;
FOUNDATION_EXPORT NSString *const kMGNotificationThreadMessagesMarkSeen;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectThreadSeenRule;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectAutoSave;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectAutoSaveThreadRule;
FOUNDATION_EXPORT NSString *const kMGNotificationUnsentMessage;
FOUNDATION_EXPORT NSString *const kMGNotificationUnsentReaction;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceOnline;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceOffline;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceTyping;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceRead;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsCaptureBlocked;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsUpload;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsAutoSave;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsAutoSaveUserRule;

FOUNDATION_EXPORT NSString *const kMGNotificationProfileCopyInfo;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileAnalyzerComplete;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileStorySeenUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileMessagesSeenUserRule;

FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewSavePhotos;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewSaveGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewShare;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewCopy;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewDeleteGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewOpenGallery;

FOUNDATION_EXPORT NSString *const kMGNotificationGalleryOpenOriginal;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryOpenProfile;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryDeleteFile;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryDeleteSelected;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryBulkDelete;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryImport;

FOUNDATION_EXPORT NSString *const kMGNotificationSettingsExport;
FOUNDATION_EXPORT NSString *const kMGNotificationSettingsImport;
FOUNDATION_EXPORT NSString *const kMGNotificationSettingsClearCache;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyDescription;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyNoteText;
FOUNDATION_EXPORT NSString *const kMGNotificationShareLongPressCopyLink;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyComment;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyGIFLink;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyGIFTitle;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaEncodingLogs;
FOUNDATION_EXPORT NSString *const kMGNotificationFlexUnavailable;
FOUNDATION_EXPORT NSString *const kMGNotificationPillDurationKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillGlowEnabledKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillLiquidGlassEnabledKey;
FOUNDATION_EXPORT NSString *const kMGNotificationProgressSubtitleStyleKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillPositionKey;

#ifdef __cplusplus
extern "C" {
#endif

NSString *MGNotificationDefaultsKey(NSString *identifier);
NSString *MGNotificationHapticDefaultsKey(NSString *identifier);
NSArray<NSDictionary *> *MGNotificationPreferenceSections(void);
NSDictionary<NSString *, id> *MGNotificationDefaultPreferences(void);
BOOL MGNotificationIsEnabled(NSString *identifier);
NSTimeInterval MGNotificationPillDuration(void);
void MGNotificationTriggerHaptic(NSString *identifier, MGNotificationTone tone);
MGNotificationTone MGNotificationToneForIconResource(NSString *_Nullable iconResource);

void MGNotify(NSString *identifier,
               NSString *title,
               NSString *_Nullable subtitle,
               NSString *_Nullable iconResource,
               MGNotificationTone tone);

// As MGNotify, but the pill runs `onTap` when tapped (then dismisses). Used to
// jump from a toast to a relevant screen (e.g. the deleted-messages log).
void MGNotifyTappable(NSString *identifier,
                       NSString *title,
                       NSString *_Nullable subtitle,
                       NSString *_Nullable iconResource,
                       MGNotificationTone tone,
                       void (^_Nullable onTap)(void));

MGNotificationPillView *_Nullable MGNotifyProgress(NSString *identifier,
                                                     NSString *_Nullable title,
                                                     void (^_Nullable onCancel)(void));

#ifdef __cplusplus
}
#endif

@interface MGNotificationCenter : NSObject
+ (instancetype)shared;
- (void)notifyIdentifier:(NSString *)identifier
                   title:(NSString *)title
                subtitle:(nullable NSString *)subtitle
            iconResource:(nullable NSString *)iconResource
                    tone:(MGNotificationTone)tone;
- (nullable MGNotificationPillView *)beginProgressForIdentifier:(NSString *)identifier
                                                           title:(nullable NSString *)title
                                                        onCancel:(nullable void (^)(void))onCancel;
- (MGNotificationPillView *)beginUnmanagedProgressWithTitle:(nullable NSString *)title
                                                    onCancel:(nullable void (^)(void))onCancel;
// As above, but marks the pill as transient: it covers preparatory work that runs
// before the real flow starts (e.g. the 4K candidate fetch). It morphs into the real
// progress pill if a download picks it up, and -dismissTransientProgressPill clears it
// if the flow instead stops to ask the user something or bails.
- (MGNotificationPillView *)beginTransientProgressWithTitle:(nullable NSString *)title
                                                    onCancel:(nullable void (^)(void))onCancel;
- (void)dismissTransientProgressPill;
@end

NS_ASSUME_NONNULL_END
