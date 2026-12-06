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
FOUNDATION_EXPORT NSString *const kMGNotificationExpand;
FOUNDATION_EXPORT NSString *const kMGNotificationViewThumbnail;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyCaption;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyLink;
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
FOUNDATION_EXPORT NSString *const kMGNotificationDirectSeenReceiptBlocked;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectThreadSeenRule;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectHiddenChat;
FOUNDATION_EXPORT NSString *const kMGNotificationShareSheetPin;
FOUNDATION_EXPORT NSString *const kMGNotificationSearchPin;
FOUNDATION_EXPORT NSString *const kMGNotificationClipboardUsername;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectAutoSave;
FOUNDATION_EXPORT NSString *const kMGNotificationDirectAutoSaveThreadRule;
FOUNDATION_EXPORT NSString *const kMGNotificationUnsentMessage;
FOUNDATION_EXPORT NSString *const kMGNotificationUnsentReaction;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceOnline;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceOffline;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceTyping;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceRead;
FOUNDATION_EXPORT NSString *const kMGNotificationPresenceUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsUpload;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsAutoSave;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsAutoSaveUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationInstantsMarkSeen;

FOUNDATION_EXPORT NSString *const kMGNotificationProfileCopyInfo;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileAnalyzerComplete;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileStorySeenUserRule;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileMessagesSeenUserRule;

FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewSavePhotos;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewSaveGallery;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewShare;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewCopy;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaPreviewDeleteGallery;

FOUNDATION_EXPORT NSString *const kMGNotificationGalleryOpenOriginal;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryOpenProfile;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryDeleteFile;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryDeleteSelected;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryBulkDelete;
FOUNDATION_EXPORT NSString *const kMGNotificationGalleryImport;

FOUNDATION_EXPORT NSString *const kMGNotificationSettingsExport;
FOUNDATION_EXPORT NSString *const kMGNotificationSettingsImport;
FOUNDATION_EXPORT NSString *const kMGNotificationSettingsClearCache;
FOUNDATION_EXPORT NSString *const kMGNotificationDownloadHistoryClear;
FOUNDATION_EXPORT NSString *const kMGNotificationDeletedMessagesClear;
FOUNDATION_EXPORT NSString *const kMGNotificationProfileAnalyzerClear;
FOUNDATION_EXPORT NSString *const kMGNotificationLocalSeenReset;
FOUNDATION_EXPORT NSString *const kMGNotificationPasscodeChanged;
FOUNDATION_EXPORT NSString *const kMGNotificationLanguagePackUpdate;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyDescription;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyNoteText;
FOUNDATION_EXPORT NSString *const kMGNotificationStoryMentionsCopyUsername;
FOUNDATION_EXPORT NSString *const kMGNotificationFakeLocation;
FOUNDATION_EXPORT NSString *const kMGNotificationShareLongPressCopyLink;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyComment;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyGIFLink;
FOUNDATION_EXPORT NSString *const kMGNotificationCopyGIFTitle;
FOUNDATION_EXPORT NSString *const kMGNotificationMediaEncodingLogs;
FOUNDATION_EXPORT NSString *const kMGNotificationNetworkInterceptor;
FOUNDATION_EXPORT NSString *const kMGNotificationNotificationSupport;
FOUNDATION_EXPORT NSString *const kMGNotificationFlexUnavailable;
FOUNDATION_EXPORT NSString *const kMGNotificationPillDurationKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillGlowEnabledKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillLiquidGlassEnabledKey;
FOUNDATION_EXPORT NSString *const kMGNotificationProgressSubtitleStyleKey;
FOUNDATION_EXPORT NSString *const kMGNotificationPillPositionKey;
FOUNDATION_EXPORT NSString *const kMGNotificationStyleKey;

#ifdef __cplusplus
extern "C" {
#endif

// How a notification group reports: a banner with a haptic, a banner alone, a haptic
// alone, or nothing. Errors ignore the mode and always show a banner; their haptic
// follows kMGNotificationErrorHapticKey.
typedef NS_ENUM(NSInteger, MGNotificationMode) {
    MGNotificationModeBannerAndHaptic = 0,
    MGNotificationModeBannerOnly,
    MGNotificationModeHapticOnly,
    MGNotificationModeOff,
};

// Stored values of a group's mode preference.
FOUNDATION_EXPORT NSString *const kMGNotificationModeValueAll;
FOUNDATION_EXPORT NSString *const kMGNotificationModeValueBanner;
FOUNDATION_EXPORT NSString *const kMGNotificationModeValueHaptic;
FOUNDATION_EXPORT NSString *const kMGNotificationModeValueOff;
FOUNDATION_EXPORT NSString *const kMGNotificationErrorHapticKey;

// Every group, in display order. Each entry: @"group" (stable id), @"title",
// @"iconName", @"kind" (@"confirmation" or @"event"), @"footer" (help text) and
// @"identifiers" (the notification identifiers it covers).
NSArray<NSDictionary *> *MGNotificationGroups(void);
// Group id -> identifiers it covers. Safe to call before localization is ready.
NSDictionary<NSString *, NSArray<NSString *> *> *MGNotificationGroupMembership(void);
// Preference key holding a group's mode (`notifs_group_<group>`).
NSString *MGNotificationGroupModeKey(NSString *group);
NSDictionary<NSString *, id> *MGNotificationDefaultPreferences(void);
MGNotificationMode MGNotificationModeForIdentifier(NSString *identifier);
// A non-error banner shows for this identifier. Gates progress pills too.
BOOL MGNotificationIsEnabled(NSString *identifier);
// Any feedback at all (banner or haptic). Use it to decide whether work that only
// exists to produce a notification is worth doing.
BOOL MGNotificationIsActive(NSString *identifier);
// The identifier belongs to an event group (activity, unsent, auto-save, ...) rather
// than a confirmation of something the user just did.
BOOL MGNotificationIdentifierIsEvent(NSString *identifier);
NSTimeInterval MGNotificationPillDuration(void);
// Notifications render as Instagram's own toast view instead of MartyGram's pill. Read
// when a notification is created, so the setting applies to the next one.
BOOL MGNotificationUsesInstagramStyle(void);
// Glyph size for the Instagram style, which draws its icon larger than the pill.
static CGFloat const kMGNotificationInstagramIconSize = 24.0;
// The glyph for a notification icon in the given style. The pill sets its glyph on a
// coloured badge, so it takes the filled variants; the Instagram toast has no badge
// and takes Instagram's outline variant of the same glyph, as its own toasts do.
UIImage *_Nullable MGNotificationIconNamed(NSString *_Nullable iconResource, BOOL instagramStyle);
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
