#import "MGStrings.h"
#import "MGNotificationCenter.h"
#import "../../AssetUtils.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"
#import "../AutoSave/MGAutoSaveFilter.h"
#import "../Instants/MGInstantsAutoSave.h"
#import "../Messages/MGDirectAutoSave.h"
#import "../Messages/MGDirectSeenContext.h"
#import "../Messages/MGPresenceTracking.h"
#import "../Stories/MGStoryAutoSave.h"
#import "../Stories/MGStoryContext.h"

// Every filter list-change notification offers the same "tap to open the list"
// affordance, so they live in one table rather than a branch per surface. Returns nil
// when there's nothing to offer -- unknown identifier, or the user is already looking
// at a filter list.
static UIViewController *MGAutoSaveListViewControllerForRuleIdentifier(NSString *identifier) {
    if (identifier.length == 0 || MGAutoSaveFilterListUIVisible())
        return nil;
    if ([identifier isEqualToString:kMGNotificationStoryAutoSaveUserRule])
        return MGStoryAutoSaveListViewController();
    if ([identifier isEqualToString:kMGNotificationDirectAutoSaveThreadRule])
        return MGDirectAutoSaveListViewController();
    if ([identifier isEqualToString:kMGNotificationInstantsAutoSaveUserRule])
        return MGInstantsAutoSaveListViewController();
    if ([identifier isEqualToString:kMGNotificationPresenceUserRule])
        return MGPresenceListViewController();
    return nil;
}

#define MG_NOTIF_CONST(name, value) NSString *const name = @value
MG_NOTIF_CONST(kMGNotificationDownloadLibrary, "download_library");
MG_NOTIF_CONST(kMGNotificationDownloadShare, "download_share");
MG_NOTIF_CONST(kMGNotificationCopyDownloadLink, "copy_download_link");
MG_NOTIF_CONST(kMGNotificationCopyMedia, "copy_media");
MG_NOTIF_CONST(kMGNotificationDownloadGallery, "download_gallery");
MG_NOTIF_CONST(kMGNotificationDownloadAllLibrary, "download_all_library");
MG_NOTIF_CONST(kMGNotificationDownloadAllShare, "download_all_share");
MG_NOTIF_CONST(kMGNotificationDownloadAllGallery, "download_all_gallery");
MG_NOTIF_CONST(kMGNotificationDownloadAllClipboard, "download_all_clipboard");
MG_NOTIF_CONST(kMGNotificationDownloadAllLinks, "download_all_links");
MG_NOTIF_CONST(kMGNotificationDownloadQueueFinished, "download_queue_finished");
MG_NOTIF_CONST(kMGNotificationQueuedDownloadFailed, "queued_download_failed");
MG_NOTIF_CONST(kMGNotificationExpand, "expand");
MG_NOTIF_CONST(kMGNotificationViewThumbnail, "view_thumbnail");
MG_NOTIF_CONST(kMGNotificationCopyCaption, "copy_caption");
MG_NOTIF_CONST(kMGNotificationOpenTopicSettings, "open_topic_settings");
MG_NOTIF_CONST(kMGNotificationRepost, "repost");

MG_NOTIF_CONST(kMGNotificationDownloadAudio, "download_audio");
MG_NOTIF_CONST(kMGNotificationDownloadAudioShare, "download_audio_share");
MG_NOTIF_CONST(kMGNotificationDownloadAudioGallery, "download_audio_gallery");
MG_NOTIF_CONST(kMGNotificationPlayAudio, "play_audio");
MG_NOTIF_CONST(kMGNotificationCopyAudioURL, "copy_audio_url");

MG_NOTIF_CONST(kMGNotificationStoryMarkSeen, "story_mark_seen");
MG_NOTIF_CONST(kMGNotificationStorySeenUserRule, "toggle_story_seen_user_rule");
MG_NOTIF_CONST(kMGNotificationStoryMentionsSheet, "story_mentions_sheet");
MG_NOTIF_CONST(kMGNotificationStoryAutoSave, "story_auto_save");
MG_NOTIF_CONST(kMGNotificationStoryAutoSaveUserRule, "toggle_story_auto_save_user_rule");
MG_NOTIF_CONST(kMGNotificationAutoSaveSummary, "auto_save_summary");
MG_NOTIF_CONST(kMGNotificationAutoSavePending, "auto_save_pending");
MG_NOTIF_CONST(kMGNotificationDirectVisualMarkSeen, "direct_visual_mark_seen");
MG_NOTIF_CONST(kMGNotificationThreadMessagesMarkSeen, "thread_messages_mark_seen");
MG_NOTIF_CONST(kMGNotificationDirectThreadSeenRule, "direct_thread_seen_rule");
MG_NOTIF_CONST(kMGNotificationDirectAutoSave, "direct_auto_save");
MG_NOTIF_CONST(kMGNotificationDirectAutoSaveThreadRule, "toggle_direct_auto_save_thread_rule");
MG_NOTIF_CONST(kMGNotificationUnsentMessage, "unsent_message");
MG_NOTIF_CONST(kMGNotificationPresenceOnline, "presence_online");
MG_NOTIF_CONST(kMGNotificationPresenceOffline, "presence_offline");
MG_NOTIF_CONST(kMGNotificationPresenceTyping, "presence_typing");
MG_NOTIF_CONST(kMGNotificationPresenceRead, "presence_read");
MG_NOTIF_CONST(kMGNotificationPresenceUserRule, "presence_user_rule");
MG_NOTIF_CONST(kMGNotificationUnsentReaction, "unsent_reaction");
MG_NOTIF_CONST(kMGNotificationInstantsCaptureBlocked, "instants_capture_blocked");
MG_NOTIF_CONST(kMGNotificationInstantsUpload, "instants_upload");
MG_NOTIF_CONST(kMGNotificationInstantsAutoSave, "instants_auto_save");
MG_NOTIF_CONST(kMGNotificationInstantsAutoSaveUserRule, "toggle_instants_auto_save_user_rule");

MG_NOTIF_CONST(kMGNotificationProfileCopyInfo, "profile_copy_info");
MG_NOTIF_CONST(kMGNotificationProfileAnalyzerComplete, "profile_analyzer_complete");
MG_NOTIF_CONST(kMGNotificationProfileStorySeenUserRule, "toggle_profile_story_seen_user_rule");
MG_NOTIF_CONST(kMGNotificationProfileMessagesSeenUserRule, "toggle_profile_messages_seen_user_rule");

MG_NOTIF_CONST(kMGNotificationMediaPreviewSavePhotos, "media_preview_save_photos");
MG_NOTIF_CONST(kMGNotificationMediaPreviewSaveGallery, "media_preview_save_gallery");
MG_NOTIF_CONST(kMGNotificationMediaPreviewShare, "media_preview_share");
MG_NOTIF_CONST(kMGNotificationMediaPreviewCopy, "media_preview_copy");
MG_NOTIF_CONST(kMGNotificationMediaPreviewDeleteGallery, "media_preview_delete_gallery");
MG_NOTIF_CONST(kMGNotificationMediaPreviewOpenGallery, "media_preview_open_gallery");

MG_NOTIF_CONST(kMGNotificationGalleryOpenOriginal, "gallery_open_original");
MG_NOTIF_CONST(kMGNotificationGalleryOpenProfile, "gallery_open_profile");
MG_NOTIF_CONST(kMGNotificationGalleryDeleteFile, "gallery_delete_file");
MG_NOTIF_CONST(kMGNotificationGalleryDeleteSelected, "gallery_delete_selected");
MG_NOTIF_CONST(kMGNotificationGalleryBulkDelete, "gallery_bulk_delete");
MG_NOTIF_CONST(kMGNotificationGalleryImport, "gallery_import");

MG_NOTIF_CONST(kMGNotificationSettingsExport, "settings_export");
MG_NOTIF_CONST(kMGNotificationSettingsImport, "settings_import");
MG_NOTIF_CONST(kMGNotificationSettingsClearCache, "settings_clear_cache");
MG_NOTIF_CONST(kMGNotificationCopyDescription, "copy_description");
MG_NOTIF_CONST(kMGNotificationCopyNoteText, "copy_note_text");
MG_NOTIF_CONST(kMGNotificationShareLongPressCopyLink, "share_long_press_copy_link");
MG_NOTIF_CONST(kMGNotificationCopyComment, "copy_comment");
MG_NOTIF_CONST(kMGNotificationCopyGIFLink, "copy_gif_link");
MG_NOTIF_CONST(kMGNotificationCopyGIFTitle, "copy_gif_title");
MG_NOTIF_CONST(kMGNotificationMediaEncodingLogs, "media_encoding_logs");
MG_NOTIF_CONST(kMGNotificationFlexUnavailable, "flex_unavailable");
#undef MG_NOTIF_CONST

NSString *const kMGNotificationPillDurationKey = @"notifs_pill_duration";
NSString *const kMGNotificationPillGlowEnabledKey = @"notifs_pill_glow";
NSString *const kMGNotificationPillLiquidGlassEnabledKey = @"notifs_pill_liquid_glass";
NSString *const kMGNotificationProgressSubtitleStyleKey = @"notifs_progress_subtitle_style";
NSString *const kMGNotificationPillPositionKey = @"notifs_pill_position";

static CGFloat const kMGNotificationStackSpacing = 8.0;
static CGFloat const kMGNotificationTopMargin = 8.0;
// Bottom pills clear the safe-area bottom, but IG stacks a tab bar / composer /
// toolbar above it that the safe area doesn't cover. Lift bottom pills further so
// they float clear of that chrome instead of overlapping it.
static CGFloat const kMGNotificationBottomMargin = 60.0;
static NSTimeInterval const kMGNotificationInsertDuration = 0.55;
static NSTimeInterval const kMGNotificationDefaultPillDuration = 1.5;
static NSTimeInterval const kMGNotificationMinPillDuration = 0.5;
static NSTimeInterval const kMGNotificationMaxPillDuration = 5.0;
static NSUInteger const kMGNotificationMaxQueuedToasts = 3;

@interface MGNotificationSlot : NSObject
@property (nonatomic, strong) MGNotificationPillView *pill;
@property (nonatomic, strong) NSLayoutConstraint *topConstraint;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) BOOL progress;
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation MGNotificationSlot
@end

@interface MGNotificationOverlayRootViewController : UIViewController
@end

@implementation MGNotificationOverlayRootViewController
- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    view.backgroundColor = UIColor.clearColor;
    self.view = view;
}
@end

@interface MGNotificationPassthroughWindow : UIWindow
@end

@implementation MGNotificationPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view)
        return nil;
    return hit;
}
// Tapping a pill must not make this overlay the key window — otherwise anything
// a pill's tap handler presents (e.g. the deleted-messages log sheet) attaches
// to this window and gets torn down with it when the pill dismisses. Pills still
// receive touches; key status isn't required for that.
- (BOOL)canBecomeKeyWindow {
    return NO;
}
@end

static NSDictionary *MGNotificationItem(NSString *identifier, NSString *title, NSString *iconName) {
    return @{@"identifier" : identifier ?: @"", @"title" : title ?: @"", @"iconName" : iconName ?: @"info"};
}

NSString *MGNotificationDefaultsKey(NSString *identifier) {
    return MGPrefNotificationKey(identifier);
}

NSString *MGNotificationHapticDefaultsKey(NSString *identifier) {
    return MGPrefNotificationHapticKey(identifier);
}

NSArray<NSDictionary *> *MGNotificationPreferenceSections(void) {
    return @[
        @{@"title" : MGL(@"UI_NOTIFICATION_CENTER_ACTION_BUTTONS_ACTION"),
          @"items" : @[
              MGNotificationItem(kMGNotificationDownloadLibrary, MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT"), @"download"),
              MGNotificationItem(kMGNotificationDownloadShare, MGL(@"ALERT_ACTION_SHARE"), @"share"),
              MGNotificationItem(kMGNotificationCopyDownloadLink, MGL(@"FEED_COMMENT_ACTIONS_COPY_DOWNLOAD_URL_TEXT"), @"link"),
              MGNotificationItem(kMGNotificationCopyMedia, MGL(@"ACTION_BUTTON_COPY_MEDIA_TITLE"), @"copy"),
              MGNotificationItem(kMGNotificationDownloadGallery, MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT"), @"martygram_gallery"),
              MGNotificationItem(kMGNotificationDownloadAllLibrary, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SAVE_PHOTOS_TEXT"), @"download"),
              MGNotificationItem(kMGNotificationDownloadAllShare, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SHARE_TEXT"), @"share"),
              MGNotificationItem(kMGNotificationDownloadAllGallery, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SAVE_GALLERY_TEXT"), @"martygram_gallery"),
              MGNotificationItem(kMGNotificationDownloadAllClipboard, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_MEDIA_TEXT"), @"copy"),
              MGNotificationItem(kMGNotificationDownloadAllLinks, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_DOWNLOAD_URLS_TEXT"), @"link"),
              MGNotificationItem(kMGNotificationExpand, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_EXPAND_TEXT"), @"expand"),
              MGNotificationItem(kMGNotificationViewThumbnail, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_VIEW_THUMBNAIL_TEXT"), @"photo_gallery"),
              MGNotificationItem(kMGNotificationCopyCaption, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_CAPTION_TEXT"), @"caption"),
              MGNotificationItem(kMGNotificationOpenTopicSettings, MGL(@"UI_NOTIFICATION_CENTER_OPEN_TOPIC_SETTINGS_TEXT"), @"settings"),
              MGNotificationItem(kMGNotificationRepost, MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_REPOST_TEXT"), @"repost"),
              MGNotificationItem(kMGNotificationDownloadAudio, MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES"), @"audio_download"),
              MGNotificationItem(kMGNotificationDownloadAudioShare, MGL(@"ALERT_ACTION_SHARE_AUDIO"), @"share"),
              MGNotificationItem(kMGNotificationDownloadAudioGallery, MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY"), @"martygram_gallery"),
              MGNotificationItem(kMGNotificationPlayAudio, MGL(@"ALERT_ACTION_PLAY_AUDIO"), @"play"),
              MGNotificationItem(kMGNotificationCopyAudioURL, MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL"), @"link"),
          ]},
        // Every auto-save toast lives here rather than under its surface: they're
        // configured together, and the summary/pending pair isn't per-surface at all.
        @{@"title" : MGL(@"UI_NOTIFICATION_CENTER_AUTO_SAVE_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationStoryAutoSave, MGL(@"UI_NOTIFICATION_CENTER_STORY_AUTO_SAVE_STARTED_TEXT"), @"story"),
              MGNotificationItem(kMGNotificationDirectAutoSave, MGL(@"UI_NOTIFICATION_CENTER_DM_AUTO_SAVE_STARTED_TEXT"), @"messages"),
              MGNotificationItem(kMGNotificationInstantsAutoSave, MGL(@"UI_NOTIFICATION_CENTER_INSTANTS_AUTO_SAVE_STARTED_TEXT"), @"instants"),
              MGNotificationItem(kMGNotificationAutoSavePending, MGL(@"UI_NOTIFICATION_CENTER_AUTO_SAVE_STILL_WORKING_TEXT"), @"history"),
              MGNotificationItem(kMGNotificationAutoSaveSummary, MGL(@"UI_NOTIFICATION_CENTER_AUTO_SAVE_SUMMARY_TEXT"), @"download"),
              MGNotificationItem(kMGNotificationStoryAutoSaveUserRule, MGL(@"UI_NOTIFICATION_CENTER_STORY_AUTO_SAVE_LIST_CHANGES_TEXT"), @"story"),
              MGNotificationItem(kMGNotificationDirectAutoSaveThreadRule, MGL(@"UI_NOTIFICATION_CENTER_DM_AUTO_SAVE_LIST_CHANGES_TEXT"), @"messages"),
              MGNotificationItem(kMGNotificationInstantsAutoSaveUserRule, MGL(@"UI_NOTIFICATION_CENTER_INSTANTS_AUTO_SAVE_LIST_CHANGES_TEXT"), @"instants"),
          ]},
        @{@"title" : MGL(@"STORIES_OTHER_STORIES_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationStoryMarkSeen, MGL(@"UI_NOTIFICATION_CENTER_MARK_STORY_SEEN_TEXT"), @"story"),
              MGNotificationItem(kMGNotificationStorySeenUserRule, MGL(@"UI_NOTIFICATION_CENTER_STORY_SEEN_LIST_CHANGES_TEXT"), @"eye"),
              MGNotificationItem(kMGNotificationStoryMentionsSheet, MGL(@"UI_NOTIFICATION_CENTER_OPEN_STORY_MENTIONS_TEXT"), @"mention"),
          ]},
        @{@"title" : MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationDirectVisualMarkSeen, MGL(@"UI_NOTIFICATION_CENTER_MARK_VISUAL_MESSAGE_SEEN_MESSAGE"), @"view_twice"),
              MGNotificationItem(kMGNotificationThreadMessagesMarkSeen, MGL(@"UI_NOTIFICATION_CENTER_MARK_MESSAGES_SEEN_MESSAGE"), @"messages"),
              MGNotificationItem(kMGNotificationDirectThreadSeenRule, MGL(@"UI_NOTIFICATION_CENTER_CHAT_SEEN_LIST_CHANGES_TEXT"), @"eye"),
              MGNotificationItem(kMGNotificationUnsentMessage, MGL(@"UI_NOTIFICATION_CENTER_UNSENT_MESSAGE"), @"undo"),
              MGNotificationItem(kMGNotificationUnsentReaction, MGL(@"UI_NOTIFICATION_CENTER_REMOVED_REACTION_ACTION"), @"reactions"),
              MGNotificationItem(kMGNotificationPresenceOnline, MGL(@"MESSAGES_ACTIVITY_USER_ONLINE_TITLE"), @"circle_check_filled"),
              MGNotificationItem(kMGNotificationPresenceOffline, MGL(@"MESSAGES_ACTIVITY_USER_OFFLINE_TITLE"), @"circle_xmark_filled"),
              MGNotificationItem(kMGNotificationPresenceTyping, MGL(@"MESSAGES_ACTIVITY_USER_TYPING_TITLE"), @"keyboard"),
              MGNotificationItem(kMGNotificationPresenceRead, MGL(@"MESSAGES_ACTIVITY_MESSAGE_READ_TITLE"), @"eye"),
              MGNotificationItem(kMGNotificationPresenceUserRule, MGL(@"MESSAGES_ACTIVITY_LIST_CHANGES_TITLE"), @"activity"),
          ]},
        @{@"title" : MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationInstantsCaptureBlocked, MGL(@"UI_NOTIFICATION_CENTER_INSTANT_CAPTURE_BLOCKED_TEXT"), @"lock"),
              MGNotificationItem(kMGNotificationInstantsUpload, MGL(@"UI_NOTIFICATION_CENTER_INSTANT_UPLOAD_FAILED_TEXT"), @"warning"),
          ]},
        @{@"title" : MGL(@"PROFILE_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationProfileCopyInfo, MGL(@"UI_NOTIFICATION_CENTER_COPY_PROFILE_INFO_TEXT"), @"copy"),
              MGNotificationItem(kMGNotificationProfileAnalyzerComplete, MGL(@"UI_NOTIFICATION_CENTER_PROFILE_ANALYZER_COMPLETE_TEXT"), @"profile_analyzer"),
              MGNotificationItem(kMGNotificationProfileStorySeenUserRule, MGL(@"UI_NOTIFICATION_CENTER_STORY_SEEN_LIST_CHANGES_TEXT"), @"eye"),
              MGNotificationItem(kMGNotificationProfileMessagesSeenUserRule, MGL(@"UI_NOTIFICATION_CENTER_CHAT_SEEN_LIST_CHANGES_TEXT"), @"eye"),
          ]},
        @{@"title" : MGL(@"GENERAL_COMMENTS_HEADER"),
          @"items" : @[
              MGNotificationItem(kMGNotificationCopyComment, MGL(@"GENERAL_COMMENTS_COPY_COMMENT_TITLE"), @"copy"),
              MGNotificationItem(kMGNotificationCopyGIFLink, MGL(@"UI_NOTIFICATION_CENTER_COPY_MEDIA_LINK_TEXT"), @"link"),
              MGNotificationItem(kMGNotificationCopyGIFTitle, MGL(@"UI_NOTIFICATION_CENTER_COPY_GIF_TITLE"), @"gif"),
          ]},
        @{@"title" : MGL(@"FEED_MEDIA_HEADER"),
          @"items" : @[
              MGNotificationItem(kMGNotificationMediaPreviewSavePhotos, MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT"), @"download"),
              MGNotificationItem(kMGNotificationMediaPreviewSaveGallery, MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT"), @"martygram_gallery"),
              MGNotificationItem(kMGNotificationMediaPreviewShare, MGL(@"ALERT_ACTION_SHARE"), @"share"),
              MGNotificationItem(kMGNotificationMediaPreviewCopy, MGL(@"ACTION_BUTTON_COPY_MEDIA_TITLE"), @"copy"),
              MGNotificationItem(kMGNotificationMediaPreviewDeleteGallery, MGL(@"UI_NOTIFICATION_CENTER_DELETE_MEDIA_TEXT"), @"trash"),
              MGNotificationItem(kMGNotificationMediaPreviewOpenGallery, MGL(@"UI_NOTIFICATION_CENTER_OPEN_MEDIA_TEXT"), @"media"),
              MGNotificationItem(kMGNotificationMediaEncodingLogs, MGL(@"MEDIA_DOWNLOAD_MEDIA_FFMPEG_ENCODING_LOGS_TEXT"), @"logs"),
          ]},
        @{@"title" : MGL(@"GALLERY_TITLE"),
          @"items" : @[
              MGNotificationItem(kMGNotificationGalleryOpenOriginal, MGL(@"ALERT_ACTION_OPEN_ORIGINAL_POST"), @"external_link"),
              MGNotificationItem(kMGNotificationGalleryOpenProfile, MGL(@"ALERT_ACTION_OPEN_PROFILE"), @"user_circle"),
              MGNotificationItem(kMGNotificationGalleryDeleteFile, MGL(@"UI_NOTIFICATION_CENTER_DELETE_FILE_TEXT"), @"media"),
              MGNotificationItem(kMGNotificationGalleryDeleteSelected, MGL(@"UI_NOTIFICATION_CENTER_DELETE_SELECTED_FILES_TEXT"), @"circle_check"),
              MGNotificationItem(kMGNotificationGalleryBulkDelete, MGL(@"UI_NOTIFICATION_CENTER_BULK_DELETE_TEXT"), @"trash"),
              MGNotificationItem(kMGNotificationGalleryImport, MGL(@"GALLERY_GALLERY_SETTINGS_IMPORT_MEDIA_TITLE"), @"media"),
          ]},
        @{@"title" : MGL(@"UI_NOTIFICATION_CENTER_SETTINGS_TOOLS_TEXT"),
          @"items" : @[
              MGNotificationItem(kMGNotificationSettingsExport, MGL(@"UI_NOTIFICATION_CENTER_EXPORT_SETTINGS_TEXT"), @"arrow_up"),
              MGNotificationItem(kMGNotificationSettingsImport, MGL(@"UI_NOTIFICATION_CENTER_IMPORT_SETTINGS_TEXT"), @"arrow_down"),
              MGNotificationItem(kMGNotificationSettingsClearCache, MGL(@"GENERAL_GENERAL_CLEAR_CACHE_TITLE"), @"trash"),
              MGNotificationItem(kMGNotificationCopyDescription, MGL(@"UI_NOTIFICATION_CENTER_COPY_DESCRIPTION_TEXT"), @"copy"),
              MGNotificationItem(kMGNotificationCopyNoteText, MGL(@"MESSAGES_NOTES_COPY_NOTE_TEXT_TITLE"), @"copy"),
              MGNotificationItem(kMGNotificationShareLongPressCopyLink, MGL(@"GENERAL_BEHAVIOR_HOLD_SEND_COPY_LINK_TITLE"), @"link"),
              MGNotificationItem(kMGNotificationFlexUnavailable, MGL(@"UI_NOTIFICATION_CENTER_FLEX_UNAVAILABLE_TEXT"), @"warning"),
          ]},
    ];
}

static BOOL MGNotificationIdentifierIsRegistered(NSString *identifier) {
    if (identifier.length == 0)
        return NO;
    static NSSet<NSString *> *registeredIdentifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *identifiers = [NSMutableSet set];
        for (NSDictionary *section in MGNotificationPreferenceSections()) {
            for (NSDictionary *item in section[@"items"] ?: @[]) {
                NSString *itemIdentifier = item[@"identifier"];
                if (itemIdentifier.length > 0) {
                    [identifiers addObject:itemIdentifier];
                }
            }
        }
        registeredIdentifiers = [identifiers copy];
    });
    return [registeredIdentifiers containsObject:identifier];
}

NSDictionary<NSString *, id> *MGNotificationDefaultPreferences(void) {
    NSMutableDictionary *defaults = [@{
        kMGNotificationPillGlowEnabledKey : @YES,
        kMGNotificationPillLiquidGlassEnabledKey : @NO,
        kMGNotificationPillDurationKey : @(kMGNotificationDefaultPillDuration),
        kMGNotificationProgressSubtitleStyleKey : @"both",
        kMGNotificationPillPositionKey : @"top",
    } mutableCopy];
    for (NSDictionary *section in MGNotificationPreferenceSections()) {
        for (NSDictionary *item in section[@"items"] ?: @[]) {
            defaults[MGNotificationDefaultsKey(item[@"identifier"])] = @YES;
            defaults[MGNotificationHapticDefaultsKey(item[@"identifier"])] = @YES;
        }
    }
    return defaults;
}

BOOL MGNotificationIsEnabled(NSString *identifier) {
    if (!MGNotificationIdentifierIsRegistered(identifier))
        return NO;
    // Via MGUtils so per-account toggles resolve (see MGNotificationPillDuration).
    return [MGUtils getBoolPref:MGNotificationDefaultsKey(identifier)];
}

NSTimeInterval MGNotificationPillDuration(void) {
    // Read through MGUtils so the per-account effective key resolves — the
    // settings UI writes via MGEffectivePreferenceKey, so a raw read here would
    // always miss it and fall back to the default when per-account prefs are on.
    NSTimeInterval duration = [MGUtils getDoublePref:kMGNotificationPillDurationKey];
    if (duration <= 0.0)
        duration = kMGNotificationDefaultPillDuration;
    return MIN(kMGNotificationMaxPillDuration, MAX(kMGNotificationMinPillDuration, duration));
}

void MGNotificationTriggerHaptic(NSString *identifier, MGNotificationTone tone) {
    if (!MGNotificationIdentifierIsRegistered(identifier))
        return;
    if ([MGUtils getBoolPref:@"general_disable_haptics"])
        return;
    if (![MGUtils getBoolPref:MGNotificationHapticDefaultsKey(identifier)])
        return;

    dispatch_block_t trigger = ^{
        switch (tone) {
        case MGNotificationToneSuccess: {
            UINotificationFeedbackGenerator *haptic = [[UINotificationFeedbackGenerator alloc] init];
            [haptic notificationOccurred:UINotificationFeedbackTypeSuccess];
            break;
        }
        case MGNotificationToneError: {
            UINotificationFeedbackGenerator *haptic = [[UINotificationFeedbackGenerator alloc] init];
            [haptic notificationOccurred:UINotificationFeedbackTypeError];
            break;
        }
        case MGNotificationToneInfo:
        default: {
            UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [haptic impactOccurred];
            break;
        }
        }
    };

    if (NSThread.isMainThread)
        trigger();
    else
        dispatch_async(dispatch_get_main_queue(), trigger);
}

MGNotificationTone MGNotificationToneForIconResource(NSString *iconResource) {
    if ([iconResource isEqualToString:@"error_filled"] ||
        [iconResource isEqualToString:@"error_circle_filled"])
        return MGNotificationToneError;
    if ([iconResource isEqualToString:@"circle_check_filled"] ||
        [iconResource isEqualToString:@"copy_filled"]) {
        return MGNotificationToneSuccess;
    }
    return MGNotificationToneInfo;
}

static NSString *MGNotificationIconResourceForTone(NSString *iconResource, MGNotificationTone tone) {
    switch (tone) {
    case MGNotificationToneSuccess:
        return @"circle_check_filled";
    case MGNotificationToneError:
        return @"error_filled";
    case MGNotificationToneInfo:
    default:
        return iconResource.length ? iconResource : @"info_filled";
    }
}

@interface MGNotificationCenter ()
@property (nonatomic, strong) NSMutableArray<MGNotificationSlot *> *visible;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *queue;
@property (nonatomic, strong) MGNotificationPassthroughWindow *overlayWindow;
@property (nonatomic, strong) MGNotificationOverlayRootViewController *overlayRoot;
// The pill shown for preparatory work that runs before the real flow starts (e.g.
// the 4K candidate fetch). Weak: it's owned by its slot, and whoever adopts it as a
// real progress pill clears this so it's no longer dismissed out from under them.
@property (nonatomic, weak) MGNotificationPillView *transientProgressPill;
- (void)notifyIdentifier:(NSString *)identifier
                   title:(NSString *)title
                subtitle:(NSString *)subtitle
            iconResource:(NSString *)iconResource
                    tone:(MGNotificationTone)tone
           triggerHaptic:(BOOL)triggerHaptic
                   onTap:(void (^)(void))onTap;
@end

// Whether any MartyGram settings UI is on screen — the manual-seen manage lists are
// MGSettingsViewController subclasses, so this is YES both when that list is open
// and anywhere else in Settings. Used to suppress the "tap to open list" pill
// affordance when the user is already there.
static BOOL MGNotifTreeHasClass(UIViewController *vc, Class cls, NSMutableSet *seen) {
    if (!vc || [seen containsObject:vc])
        return NO;
    [seen addObject:vc];
    if ([vc isKindOfClass:cls])
        return YES;
    if (MGNotifTreeHasClass(vc.presentedViewController, cls, seen))
        return YES;
    if ([vc isKindOfClass:UINavigationController.class]) {
        for (UIViewController *child in ((UINavigationController *)vc).viewControllers) {
            if (MGNotifTreeHasClass(child, cls, seen))
                return YES;
        }
    }
    for (UIViewController *child in vc.childViewControllers) {
        if (MGNotifTreeHasClass(child, cls, seen))
            return YES;
    }
    return NO;
}

static BOOL MGManualSeenSettingsUIVisible(void) {
    Class cls = NSClassFromString(@"MGSettingsViewController");
    if (!cls)
        return NO;
    NSMutableSet *seen = [NSMutableSet set];
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.hidden)
            continue;
        if (MGNotifTreeHasClass(window.rootViewController, cls, seen))
            return YES;
    }
    return NO;
}

@implementation MGNotificationCenter

+ (instancetype)shared {
    static MGNotificationCenter *center;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        center = [MGNotificationCenter new];
    });
    return center;
}

- (instancetype)init {
    self = [super init];
    if (!self)
        return nil;
    _visible = [NSMutableArray array];
    _queue = [NSMutableArray array];
    return self;
}

- (UIWindow *)primaryWindow {
    UIViewController *topController = topMostController();
    if (topController.view.window && !topController.view.window.hidden)
        return topController.view.window;
    if (UIApplication.sharedApplication.keyWindow && !UIApplication.sharedApplication.keyWindow.hidden)
        return UIApplication.sharedApplication.keyWindow;
    for (UIWindow *window in UIApplication.sharedApplication.windows.reverseObjectEnumerator) {
        if (!window.hidden && window.alpha > 0.01 && window.windowLevel <= UIWindowLevelAlert)
            return window;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

- (UIWindowScene *)windowScene {
    UIWindow *window = [self primaryWindow];
    if ([window.windowScene isKindOfClass:UIWindowScene.class])
        return window.windowScene;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class])
            return (UIWindowScene *)scene;
    }
    return nil;
}

- (UIView *)hostView {
    UIWindowScene *scene = [self windowScene];
    if (!scene)
        return [self primaryWindow] ?: topMostController().view;
    if (!self.overlayWindow || self.overlayWindow.windowScene != scene) {
        self.overlayRoot = [MGNotificationOverlayRootViewController new];
        self.overlayWindow = [[MGNotificationPassthroughWindow alloc] initWithWindowScene:scene];
        self.overlayWindow.rootViewController = self.overlayRoot;
        self.overlayWindow.backgroundColor = UIColor.clearColor;
        self.overlayWindow.opaque = NO;
        self.overlayWindow.windowLevel = UIWindowLevelAlert + 100.0;
        self.overlayWindow.frame = scene.coordinateSpace.bounds;
    }
    self.overlayRoot.view.frame = self.overlayWindow.bounds;
    self.overlayWindow.hidden = NO;
    return self.overlayRoot.view;
}

- (void)cleanupIfEmpty {
    if (self.visible.count > 0 || self.queue.count > 0)
        return;
    self.overlayWindow.hidden = YES;
    self.overlayWindow.rootViewController = nil;
    self.overlayWindow = nil;
    self.overlayRoot = nil;
}

- (void)onMain:(dispatch_block_t)block {
    if (!block)
        return;
    if (NSThread.isMainThread)
        block();
    else
        dispatch_async(dispatch_get_main_queue(), block);
}

- (CGFloat)offsetForIndex:(NSUInteger)index {
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    CGFloat offset = isBottom ? kMGNotificationBottomMargin : kMGNotificationTopMargin;
    for (NSUInteger i = 0; i < index && i < self.visible.count; i++) {
        MGNotificationPillView *pill = self.visible[i].pill;
        CGFloat height = CGRectGetHeight(pill.bounds);
        if (height < 1.0)
            height = 52.0;
        offset += height + kMGNotificationStackSpacing;
    }
    return offset;
}

- (void)relayoutAnimated:(BOOL)animated {
    UIView *host = self.overlayRoot.view;
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    for (NSUInteger i = 0; i < self.visible.count; i++) {
        CGFloat offset = [self offsetForIndex:i];
        self.visible[i].topConstraint.constant = isBottom ? -offset : offset;
    }
    void (^layout)(void) = ^{
        [host layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.5 options:UIViewAnimationOptionCurveEaseOut animations:layout completion:nil];
    } else {
        layout();
    }
}

- (void)insertPill:(MGNotificationPillView *)pill identifier:(NSString *)identifier progress:(BOOL)progress {
    UIView *host = [self hostView];
    [host addSubview:pill];
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    NSLayoutConstraint *anchor;
    if (isBottom) {
        anchor = [pill.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:90.0];
    } else {
        anchor = [pill.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:-90.0];
    }
    [pill setPresentationTopConstraint:anchor];
    [NSLayoutConstraint activateConstraints:@[
        anchor,
        [pill.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
    ]];

    MGNotificationSlot *slot = [MGNotificationSlot new];
    slot.pill = pill;
    slot.topConstraint = anchor;
    slot.identifier = identifier ?: @"";
    slot.progress = progress;
    [self.visible addObject:slot];

    __weak typeof(self) weakSelf = self;
    __weak MGNotificationSlot *weakSlot = slot;
    pill.onDidDismiss = ^{
        __strong typeof(weakSelf) self = weakSelf;
        MGNotificationSlot *strongSlot = weakSlot;
        if (!self || !strongSlot)
            return;
        [strongSlot.timer invalidate];
        [self.visible removeObject:strongSlot];
        [self relayoutAnimated:YES];
        [self drainQueue];
        [self cleanupIfEmpty];
    };

    [host layoutIfNeeded];
    pill.alpha = 0.0;
    CGFloat entranceY = isBottom ? 24.0 : -24.0;
    pill.transform = CGAffineTransformConcat(CGAffineTransformMakeTranslation(0.0, entranceY), CGAffineTransformMakeScale(0.88, 0.88));
    anchor.constant = isBottom ? -[self offsetForIndex:self.visible.count - 1] : [self offsetForIndex:self.visible.count - 1];
    [UIView animateWithDuration:kMGNotificationInsertDuration
                          delay:0
         usingSpringWithDamping:0.78
          initialSpringVelocity:0.85
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         pill.alpha = 1.0;
                         pill.transform = CGAffineTransformIdentity;
                         [self relayoutAnimated:NO];
                     }
                     completion:nil];

    if (!progress) {
        slot.timer = [NSTimer scheduledTimerWithTimeInterval:MGNotificationPillDuration()
                                                     repeats:NO
                                                       block:^(__unused NSTimer *timer) {
                                                           MGNotificationSlot *strongSlot = weakSlot;
                                                           if (strongSlot.pill.superview)
                                                               [strongSlot.pill dismiss];
                                                       }];
    }
}

- (void)drainQueue {
    while (self.queue.count > 0) {
        NSUInteger visibleToasts = 0;
        for (MGNotificationSlot *slot in self.visible) {
            if (!slot.progress)
                visibleToasts++;
        }
        if (visibleToasts >= kMGNotificationMaxQueuedToasts)
            return;
        NSDictionary *next = self.queue.firstObject;
        [self.queue removeObjectAtIndex:0];
        [self notifyIdentifier:next[@"identifier"]
                         title:next[@"title"]
                      subtitle:next[@"subtitle"]
                  iconResource:next[@"icon"]
                          tone:[next[@"tone"] unsignedIntegerValue]
                 triggerHaptic:NO
                         onTap:next[@"onTap"]];
    }
}

- (void)notifyIdentifier:(NSString *)identifier
                   title:(NSString *)title
                subtitle:(NSString *)subtitle
            iconResource:(NSString *)iconResource
                    tone:(MGNotificationTone)tone {
    [self notifyIdentifier:identifier title:title subtitle:subtitle iconResource:iconResource tone:tone triggerHaptic:YES onTap:nil];
}

- (void)notifyIdentifier:(NSString *)identifier
                   title:(NSString *)title
                subtitle:(NSString *)subtitle
            iconResource:(NSString *)iconResource
                    tone:(MGNotificationTone)tone
           triggerHaptic:(BOOL)triggerHaptic
                   onTap:(void (^)(void))onTap {
    if (triggerHaptic) {
        MGNotificationTriggerHaptic(identifier, tone);
    }
    if (!MGNotificationIsEnabled(identifier))
        return;
    [self onMain:^{
        NSUInteger visibleToasts = 0;
        for (MGNotificationSlot *slot in self.visible) {
            if (!slot.progress)
                visibleToasts++;
        }
        if (visibleToasts >= kMGNotificationMaxQueuedToasts) {
            NSMutableDictionary *queued = [@{
                @"identifier" : identifier ?: @"",
                @"title" : title ?: @"",
                @"subtitle" : subtitle ?: @"",
                @"icon" : MGNotificationIconResourceForTone(iconResource, tone) ?: @"",
                @"tone" : @(tone),
            } mutableCopy];
            if (onTap)
                queued[@"onTap"] = [onTap copy];
            [self.queue addObject:queued];
            return;
        }
        // When the user is already in the manage list (or anywhere in Settings),
        // don't advertise/enable "tap to open" — there's nothing to open.
        BOOL suppressSeenListTap = MGManualSeenSettingsUIVisible();
        NSString *resolvedSubtitle = subtitle;
        if (tone == MGNotificationToneSuccess && !suppressSeenListTap) {
            if ([identifier isEqualToString:kMGNotificationStorySeenUserRule] ||
                [identifier isEqualToString:kMGNotificationProfileStorySeenUserRule]) {
                BOOL manualSeenEnabled = [MGUtils getBoolPref:@"stories_manual_seen"];
                resolvedSubtitle = manualSeenEnabled ? MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_EXCLUDED_LIST_TEXT") : MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_INCLUDED_LIST_TEXT");
            } else if ([identifier isEqualToString:kMGNotificationDirectThreadSeenRule] ||
                       [identifier isEqualToString:kMGNotificationProfileMessagesSeenUserRule]) {
                BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
                resolvedSubtitle = manualSeenEnabled ? MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_EXCLUDED_LIST_TEXT") : MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_INCLUDED_LIST_TEXT");
            } else if ([identifier isEqualToString:kMGNotificationPresenceUserRule]) {
                resolvedSubtitle = MGL(@"MESSAGES_ACTIVITY_TAP_TO_OPEN_LIST_SUBTITLE");
            } else if (MGAutoSaveListViewControllerForRuleIdentifier(identifier)) {
                resolvedSubtitle = MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_AUTO_SAVE_LIST_TEXT");
            }
        }

        NSString *resolvedIconResource = MGNotificationIconResourceForTone(iconResource, tone);
        UIImage *icon = resolvedIconResource.length
                            ? [MGAssetUtils instagramIconNamed:resolvedIconResource pointSize:16.0 renderingMode:UIImageRenderingModeAlwaysTemplate]
                            : nil;
        MGNotificationPillView *pill = [MGNotificationPillView toastPillWithTitle:title subtitle:resolvedSubtitle icon:icon tone:tone];

        if (tone == MGNotificationToneSuccess && !suppressSeenListTap) {
            if ([identifier isEqualToString:kMGNotificationStorySeenUserRule] ||
                [identifier isEqualToString:kMGNotificationProfileStorySeenUserRule]) {
                pill.onTapWhenCompleted = ^{
                    [MGUtils presentViewControllerInSheet:MGStoryManualSeenListViewController()];
                };
            } else if ([identifier isEqualToString:kMGNotificationDirectThreadSeenRule] ||
                       [identifier isEqualToString:kMGNotificationProfileMessagesSeenUserRule]) {
                pill.onTapWhenCompleted = ^{
                    [MGUtils presentViewControllerInSheet:MGDirectManualSeenListViewController()];
                };
            } else if (MGAutoSaveListViewControllerForRuleIdentifier(identifier)) {
                pill.onTapWhenCompleted = ^{
                    // Re-resolved on tap rather than captured: by then the user may have
                    // switched Filter Mode, and the list screen reads its mode at init.
                    UIViewController *list = MGAutoSaveListViewControllerForRuleIdentifier(identifier);
                    if (list)
                        [MGUtils presentViewControllerInSheet:list];
                };
            }
        }
        // An explicit tap handler takes precedence over the identifier-based ones.
        if (onTap)
            pill.onTapWhenCompleted = onTap;

        [self insertPill:pill identifier:identifier progress:NO];
    }];
}

- (MGNotificationPillView *)beginProgressForIdentifier:(NSString *)identifier
                                                  title:(NSString *)title
                                               onCancel:(void (^)(void))onCancel {
    if (!MGNotificationIsEnabled(identifier))
        return nil;
    return [self beginUnmanagedProgressWithTitle:title onCancel:onCancel];
}

- (MGNotificationPillView *)beginUnmanagedProgressWithTitle:(NSString *)title
                                                    onCancel:(void (^)(void))onCancel {
    return [self beginUnmanagedProgressWithTitle:title onCancel:onCancel transient:NO];
}

- (MGNotificationPillView *)beginTransientProgressWithTitle:(NSString *)title
                                                    onCancel:(void (^)(void))onCancel {
    return [self beginUnmanagedProgressWithTitle:title onCancel:onCancel transient:YES];
}

- (void)dismissTransientProgressPill {
    dispatch_block_t dismiss = ^{
        MGNotificationPillView *pill = self.transientProgressPill;
        self.transientProgressPill = nil;
        if (pill && pill.superview)
            [pill dismiss];
    };
    if (NSThread.isMainThread)
        dismiss();
    else
        dispatch_async(dispatch_get_main_queue(), dismiss);
}

- (MGNotificationPillView *)beginUnmanagedProgressWithTitle:(NSString *)title
                                                    onCancel:(void (^)(void))onCancel
                                                   transient:(BOOL)transient {
    __block MGNotificationPillView *pill = nil;
    dispatch_block_t create = ^{
        for (MGNotificationSlot *slot in self.visible) {
            if (slot.progress && slot.pill && slot.pill.superview) {
                pill = slot.pill;
                if (title.length > 0) {
                    [pill updateProgressTitle:title subtitle:nil];
                }
                if (onCancel) {
                    pill.onCancel = onCancel;
                }
                // Reusing a live progress pill means a real flow now owns it (either
                // it was already real, or a transient pill just morphed into one), so
                // it must no longer be dismissed as transient.
                self.transientProgressPill = nil;
                return;
            }
        }
        pill = [MGNotificationPillView progressPill];
        [pill updateProgressTitle:title ?: MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT") subtitle:nil];
        pill.onCancel = onCancel;
        __weak MGNotificationPillView *weakPillRef = pill;
        pill.onTonePresented = ^(MGNotificationTone tone) {
            if (![MGUtils getBoolPref:@"general_disable_haptics"]) {
                UINotificationFeedbackGenerator *haptic = [[UINotificationFeedbackGenerator alloc] init];
                if (tone == MGNotificationToneError)
                    [haptic notificationOccurred:UINotificationFeedbackTypeError];
                else if (tone == MGNotificationToneSuccess)
                    [haptic notificationOccurred:UINotificationFeedbackTypeSuccess];
                else
                    [haptic notificationOccurred:UINotificationFeedbackTypeWarning];
            }
            // Auto-dismiss progress pills in terminal state after the configured duration.
            NSTimeInterval duration = MGNotificationPillDuration();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MGNotificationPillView *p = weakPillRef;
                if (p && p.superview)
                    [p dismiss];
            });
        };
        self.transientProgressPill = transient ? pill : nil;
        // Prep work is a single request with nothing to report: spin instead of
        // sitting at 0%. The download that adopts this pill flips it back.
        if (transient)
            [pill setProgressIndeterminate:YES];
        [self insertPill:pill identifier:@"download_queue_aggregate" progress:YES];
    };
    if (NSThread.isMainThread)
        create();
    else
        dispatch_sync(dispatch_get_main_queue(), create);
    return pill;
}

@end

void MGNotify(NSString *identifier,
               NSString *title,
               NSString *subtitle,
               NSString *iconResource,
               MGNotificationTone tone) {
    [[MGNotificationCenter shared] notifyIdentifier:identifier title:title subtitle:subtitle iconResource:iconResource tone:tone];
}

void MGNotifyTappable(NSString *identifier,
                       NSString *title,
                       NSString *subtitle,
                       NSString *iconResource,
                       MGNotificationTone tone,
                       void (^onTap)(void)) {
    [[MGNotificationCenter shared] notifyIdentifier:identifier title:title subtitle:subtitle iconResource:iconResource tone:tone triggerHaptic:YES onTap:onTap];
}

MGNotificationPillView *MGNotifyProgress(NSString *identifier, NSString *title, void (^onCancel)(void)) {
    return [[MGNotificationCenter shared] beginProgressForIdentifier:identifier title:title onCancel:onCancel];
}
