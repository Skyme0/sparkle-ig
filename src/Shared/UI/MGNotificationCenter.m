#import "MGStrings.h"
#import "MGNotificationHistory.h"
#import "MGNotificationCenter.h"
#import "../../AssetUtils.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"
#import "../AutoSave/MGAutoSaveFilter.h"
#import "../Instants/MGInstantsAutoSave.h"
#import "../Messages/MGDirectAutoSave.h"
#import "../Messages/MGDirectHiddenChats.h"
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
MG_NOTIF_CONST(kMGNotificationExpand, "expand");
MG_NOTIF_CONST(kMGNotificationViewThumbnail, "view_thumbnail");
MG_NOTIF_CONST(kMGNotificationCopyCaption, "copy_caption");
MG_NOTIF_CONST(kMGNotificationCopyLink, "copy_link");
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
MG_NOTIF_CONST(kMGNotificationDirectSeenReceiptBlocked, "direct_seen_receipt_blocked");
MG_NOTIF_CONST(kMGNotificationDirectThreadSeenRule, "direct_thread_seen_rule");
MG_NOTIF_CONST(kMGNotificationDirectHiddenChat, "direct_hidden_chat");
MG_NOTIF_CONST(kMGNotificationShareSheetPin, "share_sheet_pin");
MG_NOTIF_CONST(kMGNotificationSearchPin, "search_pin");
MG_NOTIF_CONST(kMGNotificationClipboardUsername, "clipboard_username");
MG_NOTIF_CONST(kMGNotificationDirectAutoSave, "direct_auto_save");
MG_NOTIF_CONST(kMGNotificationDirectAutoSaveThreadRule, "toggle_direct_auto_save_thread_rule");
MG_NOTIF_CONST(kMGNotificationUnsentMessage, "unsent_message");
MG_NOTIF_CONST(kMGNotificationPresenceOnline, "presence_online");
MG_NOTIF_CONST(kMGNotificationPresenceOffline, "presence_offline");
MG_NOTIF_CONST(kMGNotificationPresenceTyping, "presence_typing");
MG_NOTIF_CONST(kMGNotificationPresenceRead, "presence_read");
MG_NOTIF_CONST(kMGNotificationPresenceUserRule, "presence_user_rule");
MG_NOTIF_CONST(kMGNotificationUnsentReaction, "unsent_reaction");
MG_NOTIF_CONST(kMGNotificationInstantsUpload, "instants_upload");
MG_NOTIF_CONST(kMGNotificationInstantsAutoSave, "instants_auto_save");
MG_NOTIF_CONST(kMGNotificationInstantsAutoSaveUserRule, "toggle_instants_auto_save_user_rule");
MG_NOTIF_CONST(kMGNotificationInstantsMarkSeen, "instants_mark_seen");

MG_NOTIF_CONST(kMGNotificationProfileCopyInfo, "profile_copy_info");
MG_NOTIF_CONST(kMGNotificationProfileAnalyzerComplete, "profile_analyzer_complete");
MG_NOTIF_CONST(kMGNotificationProfileStorySeenUserRule, "toggle_profile_story_seen_user_rule");
MG_NOTIF_CONST(kMGNotificationProfileMessagesSeenUserRule, "toggle_profile_messages_seen_user_rule");

MG_NOTIF_CONST(kMGNotificationMediaPreviewSavePhotos, "media_preview_save_photos");
MG_NOTIF_CONST(kMGNotificationMediaPreviewSaveGallery, "media_preview_save_gallery");
MG_NOTIF_CONST(kMGNotificationMediaPreviewShare, "media_preview_share");
MG_NOTIF_CONST(kMGNotificationMediaPreviewCopy, "media_preview_copy");
MG_NOTIF_CONST(kMGNotificationMediaPreviewDeleteGallery, "media_preview_delete_gallery");

MG_NOTIF_CONST(kMGNotificationGalleryOpenOriginal, "gallery_open_original");
MG_NOTIF_CONST(kMGNotificationGalleryOpenProfile, "gallery_open_profile");
MG_NOTIF_CONST(kMGNotificationGalleryDeleteFile, "gallery_delete_file");
MG_NOTIF_CONST(kMGNotificationGalleryDeleteSelected, "gallery_delete_selected");
MG_NOTIF_CONST(kMGNotificationGalleryBulkDelete, "gallery_bulk_delete");
MG_NOTIF_CONST(kMGNotificationGalleryImport, "gallery_import");

MG_NOTIF_CONST(kMGNotificationSettingsExport, "settings_export");
MG_NOTIF_CONST(kMGNotificationSettingsImport, "settings_import");
MG_NOTIF_CONST(kMGNotificationSettingsClearCache, "settings_clear_cache");
MG_NOTIF_CONST(kMGNotificationDownloadHistoryClear, "download_history_clear");
MG_NOTIF_CONST(kMGNotificationDeletedMessagesClear, "deleted_messages_clear");
MG_NOTIF_CONST(kMGNotificationProfileAnalyzerClear, "profile_analyzer_clear");
MG_NOTIF_CONST(kMGNotificationLocalSeenReset, "story_local_seen_reset");
MG_NOTIF_CONST(kMGNotificationPasscodeChanged, "passcode_changed");
MG_NOTIF_CONST(kMGNotificationLanguagePackUpdate, "language_pack_update");
MG_NOTIF_CONST(kMGNotificationCopyDescription, "copy_description");
MG_NOTIF_CONST(kMGNotificationCopyNoteText, "copy_note_text");
MG_NOTIF_CONST(kMGNotificationStoryMentionsCopyUsername, "story_mentions_copy_username");
MG_NOTIF_CONST(kMGNotificationFakeLocation, "fake_location");
MG_NOTIF_CONST(kMGNotificationShareLongPressCopyLink, "share_long_press_copy_link");
MG_NOTIF_CONST(kMGNotificationCopyComment, "copy_comment");
MG_NOTIF_CONST(kMGNotificationCopyGIFLink, "copy_gif_link");
MG_NOTIF_CONST(kMGNotificationCopyGIFTitle, "copy_gif_title");
MG_NOTIF_CONST(kMGNotificationMediaEncodingLogs, "media_encoding_logs");
MG_NOTIF_CONST(kMGNotificationNetworkInterceptor, "network_interceptor");
MG_NOTIF_CONST(kMGNotificationNotificationSupport, "notification_support");
MG_NOTIF_CONST(kMGNotificationFlexUnavailable, "flex_unavailable");
#undef MG_NOTIF_CONST

NSString *const kMGNotificationPillDurationKey = @"notifs_pill_duration";
NSString *const kMGNotificationPillGlowEnabledKey = @"notifs_pill_glow";
NSString *const kMGNotificationPillLiquidGlassEnabledKey = @"notifs_pill_liquid_glass";
NSString *const kMGNotificationProgressSubtitleStyleKey = @"notifs_progress_subtitle_style";
NSString *const kMGNotificationPillPositionKey = @"notifs_pill_position";
NSString *const kMGNotificationStyleKey = @"notifs_style";

static CGFloat const kMGNotificationStackSpacing = 8.0;
static CGFloat const kMGNotificationTopMargin = 8.0;
// Bottom notifications rest just above whatever is at the bottom of the screen: the
// tab bar, a toolbar, the bottom search bar, the keyboard, or the bottom safe area
// when there is nothing, and flush on the Direct composer. The Instagram style uses
// Instagram's own spacing (measured on 453); the pill keeps a little more room.
static CGFloat const kMGNotificationInstagramChromeGap = 8.0;
static CGFloat const kMGNotificationPillChromeGap = 12.0;
static NSTimeInterval const kMGNotificationInsertDuration = 0.55;
static NSTimeInterval const kMGNotificationDefaultPillDuration = 1.5;
static NSTimeInterval const kMGNotificationMinPillDuration = 0.5;
static NSTimeInterval const kMGNotificationMaxPillDuration = 5.0;
static NSUInteger const kMGNotificationMaxQueuedToasts = 3;

// Last keyboard end frame in screen coordinates, CGRectNull while hidden. Tracked
// from load because the center is created lazily, often after the keyboard is up.
static CGRect sMGNotificationKeyboardScreenFrame = {{INFINITY, INFINITY}, {0, 0}};

@interface MGNotificationSlot : NSObject
@property (nonatomic, strong) MGNotificationPillView *pill;
@property (nonatomic, strong) NSLayoutConstraint *topConstraint;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) BOOL progress;
@property (nonatomic, strong) NSTimer *timer;
// What a toast shows (identifier, text and tone), so a repeat can join it.
@property (nonatomic, copy) NSString *contentKey;
@end

@implementation MGNotificationSlot

// One dismiss timer per pill, restarted rather than added to: a pill shown again stays
// for a full duration from its latest content, and no earlier timer cuts it short or
// dismisses a pill that has since gone back to showing progress.
- (void)restartDismissTimer {
    [self.timer invalidate];
    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:MGNotificationPillDuration()
                                                 repeats:NO
                                                   block:^(__unused NSTimer *timer) {
                                                       MGNotificationPillView *pill = weakSelf.pill;
                                                       if (pill.superview)
                                                           [pill dismiss];
                                                   }];
}

- (void)cancelDismissTimer {
    [self.timer invalidate];
    self.timer = nil;
}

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

NSString *const kMGNotificationModeValueAll = @"all";
NSString *const kMGNotificationModeValueBanner = @"banner";
NSString *const kMGNotificationModeValueHaptic = @"haptic";
NSString *const kMGNotificationModeValueOff = @"off";
NSString *const kMGNotificationErrorHapticKey = @"notifs_error_haptic";

// Which identifiers each group covers. Kept apart from the titles so the
// preference migration, which runs before localization is ready, can read it.
NSDictionary<NSString *, NSArray<NSString *> *> *MGNotificationGroupMembership(void) {
    static NSDictionary<NSString *, NSArray<NSString *> *> *membership;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        membership = @{
            @"downloads" : @[
                kMGNotificationDownloadLibrary,
                kMGNotificationDownloadShare,
                kMGNotificationDownloadGallery,
                kMGNotificationDownloadAllLibrary,
                kMGNotificationDownloadAllShare,
                kMGNotificationDownloadAllGallery,
                kMGNotificationDownloadAudio,
                kMGNotificationDownloadAudioShare,
                kMGNotificationDownloadAudioGallery,
                kMGNotificationPlayAudio,
                kMGNotificationRepost,
                kMGNotificationExpand,
                kMGNotificationViewThumbnail,
                kMGNotificationMediaPreviewSavePhotos,
                kMGNotificationMediaPreviewSaveGallery,
                kMGNotificationMediaPreviewShare,
                kMGNotificationInstantsUpload,
            ],
            @"copies" : @[
                kMGNotificationCopyDownloadLink,
                kMGNotificationCopyMedia,
                kMGNotificationDownloadAllClipboard,
                kMGNotificationDownloadAllLinks,
                kMGNotificationCopyCaption,
                kMGNotificationCopyLink,
                kMGNotificationCopyAudioURL,
                kMGNotificationMediaPreviewCopy,
                kMGNotificationProfileCopyInfo,
                kMGNotificationCopyComment,
                kMGNotificationCopyGIFLink,
                kMGNotificationCopyGIFTitle,
                kMGNotificationCopyDescription,
                kMGNotificationCopyNoteText,
                kMGNotificationStoryMentionsCopyUsername,
                kMGNotificationShareLongPressCopyLink,
            ],
            @"seen" : @[
                kMGNotificationStoryMarkSeen,
                kMGNotificationDirectVisualMarkSeen,
                kMGNotificationThreadMessagesMarkSeen,
                kMGNotificationDirectSeenReceiptBlocked,
                kMGNotificationInstantsMarkSeen,
            ],
            @"lists" : @[
                kMGNotificationStorySeenUserRule,
                kMGNotificationProfileStorySeenUserRule,
                kMGNotificationDirectThreadSeenRule,
                kMGNotificationProfileMessagesSeenUserRule,
                kMGNotificationDirectHiddenChat,
                kMGNotificationStoryAutoSaveUserRule,
                kMGNotificationDirectAutoSaveThreadRule,
                kMGNotificationInstantsAutoSaveUserRule,
                kMGNotificationPresenceUserRule,
                kMGNotificationShareSheetPin,
                kMGNotificationSearchPin,
            ],
            @"gallery" : @[
                kMGNotificationGalleryOpenOriginal,
                kMGNotificationGalleryOpenProfile,
                kMGNotificationGalleryDeleteFile,
                kMGNotificationGalleryDeleteSelected,
                kMGNotificationGalleryBulkDelete,
                kMGNotificationGalleryImport,
                kMGNotificationMediaPreviewDeleteGallery,
                kMGNotificationSettingsExport,
                kMGNotificationSettingsImport,
                kMGNotificationSettingsClearCache,
                kMGNotificationDownloadHistoryClear,
                kMGNotificationDeletedMessagesClear,
                kMGNotificationProfileAnalyzerClear,
                kMGNotificationLocalSeenReset,
            ],
            @"other" : @[
                kMGNotificationStoryMentionsSheet,
                kMGNotificationOpenTopicSettings,
                kMGNotificationClipboardUsername,
                kMGNotificationFakeLocation,
                kMGNotificationMediaEncodingLogs,
                kMGNotificationNetworkInterceptor,
                kMGNotificationNotificationSupport,
                kMGNotificationFlexUnavailable,
                kMGNotificationPasscodeChanged,
            ],
            @"activity" : @[
                kMGNotificationPresenceOnline,
                kMGNotificationPresenceOffline,
                kMGNotificationPresenceTyping,
                kMGNotificationPresenceRead,
            ],
            @"unsent_messages" : @[
                kMGNotificationUnsentMessage,
            ],
            @"unsent_reactions" : @[
                kMGNotificationUnsentReaction,
            ],
            @"auto_save" : @[
                kMGNotificationStoryAutoSave,
                kMGNotificationDirectAutoSave,
                kMGNotificationInstantsAutoSave,
                kMGNotificationAutoSavePending,
                kMGNotificationAutoSaveSummary,
            ],
            @"profile_analyzer" : @[
                kMGNotificationProfileAnalyzerComplete,
            ],
            @"language_packs" : @[
                kMGNotificationLanguagePackUpdate,
            ],
        };
    });
    return membership;
}

static NSDictionary *MGNotificationGroup(NSString *group, NSString *kind, NSString *title, NSString *iconName, NSString *footer) {
    return @{
        @"group" : group,
        @"kind" : kind,
        @"title" : title ?: @"",
        @"iconName" : iconName ?: @"info",
        @"footer" : footer ?: @"",
        @"identifiers" : MGNotificationGroupMembership()[group] ?: @[],
    };
}

// Groups follow what a notification tells you, not which screen sent it: the same
// "Saved to Photos" posted from the action button, the full-screen preview and an
// audio menu is one thing to the user, so it is one setting. Confirmations echo
// something you just did; events report something that happened without you.
// Built per call because the titles follow the interface language.
NSArray<NSDictionary *> *MGNotificationGroups(void) {
    return @[
        MGNotificationGroup(@"downloads", @"confirmation", MGL(@"NOTIFICATION_GROUP_DOWNLOADS_TITLE"), @"download", MGL(@"NOTIFICATION_GROUP_DOWNLOADS_HELP")),
        MGNotificationGroup(@"copies", @"confirmation", MGL(@"NOTIFICATION_GROUP_COPIES_TITLE"), @"copy", MGL(@"NOTIFICATION_GROUP_COPIES_HELP")),
        MGNotificationGroup(@"seen", @"confirmation", MGL(@"NOTIFICATION_GROUP_SEEN_TITLE"), @"eye", MGL(@"NOTIFICATION_GROUP_SEEN_HELP")),
        MGNotificationGroup(@"lists", @"confirmation", MGL(@"NOTIFICATION_GROUP_LISTS_TITLE"), @"pin", MGL(@"NOTIFICATION_GROUP_LISTS_HELP")),
        MGNotificationGroup(@"gallery", @"confirmation", MGL(@"NOTIFICATION_GROUP_DATA_TITLE"), @"cloud", MGL(@"NOTIFICATION_GROUP_DATA_HELP")),
        MGNotificationGroup(@"other", @"confirmation", MGL(@"NOTIFICATION_GROUP_OTHER_TITLE"), @"settings", MGL(@"NOTIFICATION_GROUP_OTHER_HELP")),
        MGNotificationGroup(@"activity", @"event", MGL(@"NOTIFICATION_EVENT_ACTIVITY_TITLE"), @"activity", MGL(@"NOTIFICATION_EVENT_ACTIVITY_HELP")),
        MGNotificationGroup(@"unsent_messages", @"event", MGL(@"NOTIFICATION_EVENT_UNSENT_MESSAGES_TITLE"), @"undo", MGL(@"NOTIFICATION_EVENT_UNSENT_MESSAGES_HELP")),
        MGNotificationGroup(@"unsent_reactions", @"event", MGL(@"NOTIFICATION_EVENT_REMOVED_REACTIONS_TITLE"), @"reactions", MGL(@"NOTIFICATION_EVENT_REMOVED_REACTIONS_HELP")),
        MGNotificationGroup(@"auto_save", @"event", MGL(@"UI_NOTIFICATION_CENTER_AUTO_SAVE_TITLE"), @"download", MGL(@"NOTIFICATION_EVENT_AUTO_SAVE_HELP")),
        MGNotificationGroup(@"profile_analyzer", @"event", MGL(@"NOTIFICATION_EVENT_PROFILE_ANALYZER_TITLE"), @"profile_analyzer", MGL(@"NOTIFICATION_EVENT_PROFILE_ANALYZER_HELP")),
        MGNotificationGroup(@"language_packs", @"event", MGL(@"SETTINGS_STORAGE_USAGE_LANGUAGE_PACKS_TITLE"), @"translate", MGL(@"NOTIFICATION_EVENT_LANGUAGE_PACKS_HELP")),
    ];
}

NSString *MGNotificationGroupModeKey(NSString *group) {
    return [NSString stringWithFormat:@"notifs_group_%@", group ?: @""];
}

static NSDictionary<NSString *, NSString *> *MGNotificationGroupByIdentifier(void) {
    static NSDictionary<NSString *, NSString *> *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary<NSString *, NSString *> *m = [NSMutableDictionary dictionary];
        [MGNotificationGroupMembership() enumerateKeysAndObjectsUsingBlock:^(NSString *group, NSArray<NSString *> *identifiers, __unused BOOL *stop) {
            for (NSString *identifier in identifiers)
                m[identifier] = group;
        }];
        map = [m copy];
    });
    return map;
}

NSDictionary<NSString *, id> *MGNotificationDefaultPreferences(void) {
    NSMutableDictionary *defaults = [@{
        kMGNotificationPillGlowEnabledKey : @YES,
        kMGNotificationPillLiquidGlassEnabledKey : @NO,
        kMGNotificationPillDurationKey : @(kMGNotificationDefaultPillDuration),
        kMGNotificationProgressSubtitleStyleKey : @"both",
        kMGNotificationPillPositionKey : @"top",
        kMGNotificationStyleKey : @"instagram",
        kMGNotificationErrorHapticKey : @YES,
        kMGNotificationHistoryEnabledKey : @YES,
    } mutableCopy];
    for (NSString *group in MGNotificationGroupMembership())
        defaults[MGNotificationGroupModeKey(group)] = kMGNotificationModeValueAll;
    return defaults;
}

MGNotificationMode MGNotificationModeForIdentifier(NSString *identifier) {
    NSString *group = identifier.length > 0 ? MGNotificationGroupByIdentifier()[identifier] : nil;
    if (group.length == 0)
        return MGNotificationModeOff;
    // Via MGUtils so per-account values resolve (see MGNotificationPillDuration).
    NSString *value = [MGUtils getStringPref:MGNotificationGroupModeKey(group)];
    if ([value isEqualToString:kMGNotificationModeValueOff])
        return MGNotificationModeOff;
    if ([value isEqualToString:kMGNotificationModeValueHaptic])
        return MGNotificationModeHapticOnly;
    if ([value isEqualToString:kMGNotificationModeValueBanner])
        return MGNotificationModeBannerOnly;
    return MGNotificationModeBannerAndHaptic;
}

BOOL MGNotificationIsEnabled(NSString *identifier) {
    MGNotificationMode mode = MGNotificationModeForIdentifier(identifier);
    return mode == MGNotificationModeBannerAndHaptic || mode == MGNotificationModeBannerOnly;
}

BOOL MGNotificationIsActive(NSString *identifier) {
    return MGNotificationModeForIdentifier(identifier) != MGNotificationModeOff;
}

BOOL MGNotificationIdentifierIsEvent(NSString *identifier) {
    static NSSet<NSString *> *eventGroups;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        eventGroups = [NSSet setWithArray:@[ @"activity", @"unsent_messages", @"unsent_reactions", @"auto_save", @"profile_analyzer", @"language_packs" ]];
    });
    NSString *group = identifier.length > 0 ? MGNotificationGroupByIdentifier()[identifier] : nil;
    return group.length > 0 && [eventGroups containsObject:group];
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

BOOL MGNotificationUsesInstagramStyle(void) {
    return [[MGUtils getStringPref:kMGNotificationStyleKey] isEqualToString:@"instagram"];
}

UIImage *MGNotificationIconNamed(NSString *iconResource, BOOL instagramStyle) {
    if (iconResource.length == 0)
        return nil;
    NSString *name = iconResource;
    if (instagramStyle) {
        NSString *base = [name hasSuffix:@"_filled"] ? [name substringToIndex:name.length - @"_filled".length] : name;
        NSString *outline = [base stringByAppendingString:@"_outline"];
        if ([MGAssetUtils resolvedInstagramIconNameForName:outline].length > 0)
            name = outline;
        else if (base.length < name.length && [MGAssetUtils resolvedInstagramIconNameForName:base].length > 0)
            name = base;
    }
    return [MGAssetUtils instagramIconNamed:name
                                   pointSize:instagramStyle ? kMGNotificationInstagramIconSize : 16.0
                               renderingMode:UIImageRenderingModeAlwaysTemplate];
}

void MGNotificationTriggerHaptic(NSString *identifier, MGNotificationTone tone) {
    if ([MGUtils getBoolPref:@"general_disable_haptics"])
        return;
    if (tone == MGNotificationToneError) {
        // Errors have their own switch: they show whatever the group says, so the
        // group cannot be what silences their haptic.
        if (!MGNotificationGroupByIdentifier()[identifier ?: @""] || ![MGUtils getBoolPref:kMGNotificationErrorHapticKey])
            return;
    } else {
        MGNotificationMode mode = MGNotificationModeForIdentifier(identifier);
        if (mode != MGNotificationModeBannerAndHaptic && mode != MGNotificationModeHapticOnly)
            return;
    }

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

// Builds a pill about to be presented. In the Instagram style it is built with
// animations off: setting a pill up runs layout passes and an icon pulse, and those
// would still be playing inside Instagram's toast while it slides in, where
// Instagram's own toast arrives settled and only slides.
static void MGNotificationBuildPill(dispatch_block_t build) {
    if (!MGNotificationUsesInstagramStyle()) {
        build();
        return;
    }
    [UIView performWithoutAnimation:build];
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
// Identifier of the flow that last claimed the shared progress pill.
@property (nonatomic, copy) NSString *progressIdentifier;
// The transient pill last told to go away, while it is still animating out.
@property (nonatomic, weak) MGNotificationPillView *departingTransientPill;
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

+ (void)load {
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillChangeFrameNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
                                                    [self mg_keyboardWillChange:note hiding:NO];
                                                }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
                                                    [self mg_keyboardWillChange:note hiding:YES];
                                                }];
}

+ (void)mg_keyboardWillChange:(NSNotification *)note hiding:(BOOL)hiding {
    NSValue *endFrame = note.userInfo[UIKeyboardFrameEndUserInfoKey];
    sMGNotificationKeyboardScreenFrame = (hiding || !endFrame) ? CGRectNull : endFrame.CGRectValue;
    MGNotificationCenter *center = [self mg_existingCenter];
    if (center.visible.count == 0)
        return;
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = (UIViewAnimationCurve)[note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    [center relayout];
    [UIView animateWithDuration:duration > 0.0 ? duration : 0.25
                          delay:0
                        options:(UIViewAnimationOptions)curve << 16 | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         [center.overlayRoot.view layoutIfNeeded];
                     }
                     completion:nil];
}

static MGNotificationCenter *sMGNotificationSharedCenter;

+ (instancetype)mg_existingCenter {
    return sMGNotificationSharedCenter;
}

+ (instancetype)shared {
    static MGNotificationCenter *center;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        center = [MGNotificationCenter new];
        sMGNotificationSharedCenter = center;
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

// How far the keyboard rises above the host's safe-area bottom, 0 while it is
// hidden, undocked or floating (narrower than the host).
- (CGFloat)keyboardLift {
    UIView *host = self.overlayRoot.view;
    UIScreen *screen = host.window.screen;
    if (!host.window || !screen || CGRectIsNull(sMGNotificationKeyboardScreenFrame) || CGRectIsEmpty(sMGNotificationKeyboardScreenFrame))
        return 0.0;
    CGRect keyboard = [host convertRect:sMGNotificationKeyboardScreenFrame fromCoordinateSpace:screen.coordinateSpace];
    if (CGRectGetWidth(keyboard) < CGRectGetWidth(host.bounds) - 1.0 || CGRectGetMinY(keyboard) >= CGRectGetMaxY(host.bounds))
        return 0.0;
    CGFloat safeBottom = CGRectGetMaxY(host.bounds) - host.safeAreaInsets.bottom;
    return MAX(0.0, safeBottom - CGRectGetMinY(keyboard));
}

// The app's own window: the key window that is not MartyGram's overlay.
- (UIWindow *)mg_appWindow {
    UIWindowScene *scene = self.overlayWindow.windowScene;
    NSMutableArray<UIWindowScene *> *scenes = [NSMutableArray array];
    if (scene)
        [scenes addObject:scene];
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if ([candidate isKindOfClass:UIWindowScene.class] && candidate != scene)
            [scenes addObject:(UIWindowScene *)candidate];
    }
    UIWindow *fallback = nil;
    for (UIWindowScene *windowScene in scenes) {
        for (UIWindow *window in windowScene.windows) {
            if (window == self.overlayWindow || window.hidden || [window isKindOfClass:MGNotificationPassthroughWindow.class])
                continue;
            if (window.isKeyWindow)
                return window;
            if (!fallback && window.windowLevel == UIWindowLevelNormal)
                fallback = window;
        }
    }
    return fallback;
}

static BOOL MGNotificationViewIsOnScreen(UIView *view, UIWindow *window) {
    if (!view || view.window != window)
        return NO;
    for (UIView *current = view; current && current != window; current = current.superview) {
        if (current.hidden || current.alpha < 0.01)
            return NO;
    }
    CGRect frame = [view convertRect:view.bounds toView:nil];
    return CGRectGetHeight(frame) > 1.0 && CGRectGetMinY(frame) < CGRectGetHeight(window.bounds) - 1.0;
}

static UIViewController *MGNotificationNextController(UIViewController *controller) {
    UIViewController *presented = controller.presentedViewController;
    if (presented && !presented.isBeingDismissed)
        return presented;
    if ([controller isKindOfClass:UINavigationController.class])
        return ((UINavigationController *)controller).topViewController;
    if ([controller isKindOfClass:UITabBarController.class])
        return ((UITabBarController *)controller).selectedViewController;
    // Instagram's containers are custom: follow the visible child covering the most.
    UIViewController *best = nil;
    CGFloat bestArea = 0.0;
    for (UIViewController *child in controller.childViewControllers) {
        if (!child.isViewLoaded || !child.view.window || child.view.hidden || child.view.alpha < 0.01)
            continue;
        CGRect frame = [child.view convertRect:child.view.bounds toView:nil];
        CGFloat area = CGRectGetWidth(frame) * CGRectGetHeight(frame);
        if (area > bestArea) {
            bestArea = area;
            best = child;
        }
    }
    return best;
}

// The Direct composer under `root`, if one is showing. Bounded: it is only looked for
// inside a Direct thread.
static UIView *MGNotificationDirectComposer(UIView *root) {
    static NSArray<Class> *composerClasses;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<Class> *classes = [NSMutableArray array];
        for (NSString *name in @[ @"IGDirectComposer.IGDirectComposer", @"IGDirectComposer" ]) {
            Class cls = NSClassFromString(name);
            if (cls)
                [classes addObject:cls];
        }
        composerClasses = [classes copy];
    });
    if (!root || composerClasses.count == 0)
        return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 800) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if (view.hidden)
            continue;
        for (Class cls in composerClasses) {
            if ([view isKindOfClass:cls])
                return view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

// How far above the screen's bottom edge a bottom notification should end, keyboard
// aside, by what is on screen: Instagram's tab bar and Direct composer do not report through the
// safe area, so they are found as views; UIKit chrome (toolbars, the bottom search bar)
// raises the top controllers' safe area, so that covers the rest.
- (CGFloat)mg_bottomChromeGapWithSpacing:(CGFloat)spacing {
    UIWindow *window = [self mg_appWindow];
    CGFloat screenHeight = window ? CGRectGetHeight(window.bounds) : CGRectGetHeight(UIScreen.mainScreen.bounds);
    CGFloat gap = (window ? window.safeAreaInsets.bottom : 34.0) + spacing;
    if (!window)
        return gap;

    Class tabBarControllerClass = NSClassFromString(@"IGTabBarController");
    UIViewController *threadController = nil;
    UIViewController *controller = window.rootViewController;
    for (int depth = 0; controller && depth < 16; depth++) {
        if (controller.isViewLoaded && controller.view.window == window) {
            UIView *view = controller.view;
            // A scroll view's bounds follow its content, so its safe area edge is not a
            // screen position.
            if (![view isKindOfClass:UIScrollView.class]) {
                CGFloat edge = [view convertPoint:CGPointMake(0.0, CGRectGetHeight(view.bounds) - view.safeAreaInsets.bottom) toView:nil].y;
                CGFloat chrome = screenHeight - edge;
                if (chrome >= 0.0 && chrome < screenHeight / 2.0)
                    gap = MAX(gap, chrome + spacing);
            }
            if (tabBarControllerClass && [controller isKindOfClass:tabBarControllerClass] && [controller respondsToSelector:@selector(tabBar)]) {
                UIView *tabBar = ((UITabBarController *)controller).tabBar;
                // Only a bottom bar counts. Beside a vertical side bar (foldables,
                // regular width) the bar's top is mid-screen and says nothing about
                // the bottom edge.
                if ([tabBar isKindOfClass:UIView.class] && MGNotificationViewIsOnScreen(tabBar, window)) {
                    CGRect frame = [tabBar convertRect:tabBar.bounds toView:nil];
                    if (CGRectGetWidth(frame) > CGRectGetHeight(frame) && screenHeight - CGRectGetMinY(frame) < screenHeight / 2.0)
                        gap = MAX(gap, screenHeight - CGRectGetMinY(frame) + spacing);
                }
            }
            if ([NSStringFromClass(controller.class) containsString:@"DirectThread"])
                threadController = controller;
        }
        controller = MGNotificationNextController(controller);
    }

    UIView *composer = threadController ? MGNotificationDirectComposer(threadController.view) : nil;
    if (composer && MGNotificationViewIsOnScreen(composer, window)) {
        CGFloat top = CGRectGetMinY([composer convertRect:composer.bounds toView:nil]);
        gap = MAX(gap, screenHeight - top);
    }
    return gap;
}

- (CGFloat)mg_chromeSpacing {
    return MGNotificationUsesInstagramStyle() ? kMGNotificationInstagramChromeGap : kMGNotificationPillChromeGap;
}

// Where the bottom stack rests with no keyboard, above the overlay's safe area (the
// stack is anchored to it).
- (CGFloat)baseBottomMargin {
    // One relayout asks once per toast; the screen cannot change in between, and the
    // lookup walks the controller chain, so it is reused for a moment.
    static CFTimeInterval cachedAt = 0.0;
    static CGFloat cachedGap = 0.0;
    static CGFloat cachedSpacing = -1.0;
    CGFloat spacing = [self mg_chromeSpacing];
    CFTimeInterval now = CACurrentMediaTime();
    if (now - cachedAt > 0.05 || cachedSpacing != spacing) {
        cachedGap = [self mg_bottomChromeGapWithSpacing:spacing];
        cachedSpacing = spacing;
        cachedAt = now;
    }
    return MAX(0.0, cachedGap - self.overlayRoot.view.safeAreaInsets.bottom);
}

// How much the keyboard raises the bottom stack above its resting spot. Kept apart
// from the base so the pill can leave from the keyboard edge instead of sliding
// behind the keyboard.
- (CGFloat)bottomStackLift {
    CGFloat lift = [self keyboardLift];
    return lift > 0.0 ? MAX(0.0, lift + [self mg_chromeSpacing] - [self baseBottomMargin]) : 0.0;
}

- (CGFloat)offsetForIndex:(NSUInteger)index {
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    CGFloat offset = isBottom ? [self baseBottomMargin] : kMGNotificationTopMargin;
    if (isBottom)
        offset += [self bottomStackLift];
    for (NSUInteger i = 0; i < index && i < self.visible.count; i++) {
        MGNotificationPillView *pill = self.visible[i].pill;
        CGFloat height = CGRectGetHeight(pill.bounds);
        if (height < 1.0)
            height = 52.0;
        offset += height + kMGNotificationStackSpacing;
    }
    return offset;
}

- (void)relayout {
    BOOL isBottom = [[MGUtils getStringPref:kMGNotificationPillPositionKey] isEqualToString:@"bottom"];
    CGFloat bottomLift = isBottom ? [self bottomStackLift] : 0.0;
    for (NSUInteger i = 0; i < self.visible.count; i++) {
        CGFloat offset = [self offsetForIndex:i];
        self.visible[i].topConstraint.constant = isBottom ? -offset : offset;
        self.visible[i].pill.presentationBottomLift = bottomLift;
    }
}

- (void)relayoutAnimated:(BOOL)animated {
    UIView *host = self.overlayRoot.view;
    [self relayout];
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
        // Starts just under the stack's base, so with the keyboard up it rises from
        // the keyboard edge rather than through it.
        CGFloat lift = [self bottomStackLift];
        anchor = [pill.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:90.0 - lift];
    } else {
        anchor = [pill.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:-90.0];
    }
    [pill setPresentationTopConstraint:anchor];
    [NSLayoutConstraint activateConstraints:@[
        anchor,
        [pill.centerXAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.centerXAnchor],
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

    if (pill.instagramSkin) {
        [self mg_presentInstagramToast:pill anchor:anchor bottom:isBottom host:host];
    } else {
        [self mg_presentMartyGramPill:pill anchor:anchor bottom:isBottom host:host];
    }

    if (!progress)
        [slot restartDismissTimer];
}

- (MGNotificationSlot *)slotForPill:(MGNotificationPillView *)pill {
    for (MGNotificationSlot *slot in self.visible) {
        if (slot.pill == pill)
            return slot;
    }
    return nil;
}

// Instagram's own toast (measured on 453): no fade and no scale, only an additive
// position spring from just past the screen edge to its place. Mass 1, stiffness
// 977.163, damping 46.889: a 0.2s perceptual spring with 0.25 bounce.
- (void)mg_presentInstagramToast:(MGNotificationPillView *)pill
                           anchor:(NSLayoutConstraint *)anchor
                           bottom:(BOOL)isBottom
                             host:(UIView *)host {
    pill.alpha = 1.0;
    pill.transform = CGAffineTransformIdentity;
    anchor.constant = isBottom ? -[self offsetForIndex:self.visible.count - 1] : [self offsetForIndex:self.visible.count - 1];
    [UIView performWithoutAnimation:^{
        [host layoutIfNeeded];
    }];
    CGFloat distance = isBottom ? CGRectGetHeight(host.bounds) - CGRectGetMinY(pill.frame) : -CGRectGetMaxY(pill.frame);
    // Through UIKit, as Instagram does, rather than a spring added to the layer by
    // hand: UIKit's animation asks for the display's high frame rate (30-120Hz) and a
    // hand-built one asks for nothing, which is what made MartyGram's entrance less
    // smooth with otherwise identical numbers. A property animator also makes the same
    // additive position spring Instagram's does.
    CGPoint restingCenter = pill.center;
    [UIView performWithoutAnimation:^{
        pill.center = CGPointMake(restingCenter.x, restingCenter.y + distance);
    }];
    UISpringTimingParameters *spring = [[UISpringTimingParameters alloc] initWithMass:1.0
                                                                            stiffness:977.163
                                                                              damping:46.889
                                                                      initialVelocity:CGVectorMake(0.0, 0.0)];
    UIViewPropertyAnimator *entrance = [[UIViewPropertyAnimator alloc] initWithDuration:0.3 timingParameters:spring];
    [entrance addAnimations:^{
        pill.center = restingCenter;
    }];
    [entrance startAnimation];

    // Pills already on screen make room with the usual motion.
    [UIView animateWithDuration:kMGNotificationInsertDuration
                          delay:0
         usingSpringWithDamping:0.78
          initialSpringVelocity:0.85
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         [self relayoutAnimated:NO];
                     }
                     completion:nil];
}

- (void)mg_presentMartyGramPill:(MGNotificationPillView *)pill
                        anchor:(NSLayoutConstraint *)anchor
                        bottom:(BOOL)isBottom
                          host:(UIView *)host {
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
        // Queued toasts are replayed with triggerHaptic NO, so each one is logged once.
        MGNotificationHistoryRecord(identifier, title, subtitle, MGNotificationIconResourceForTone(iconResource, tone), tone);
        MGNotificationTriggerHaptic(identifier, tone);
    }
    // A failure always shows: silencing a group is about the confirmations, and a
    // hidden error looks exactly like an action that did nothing.
    BOOL showsBanner = tone == MGNotificationToneError ? MGNotificationGroupByIdentifier()[identifier ?: @""] != nil
                                                        : MGNotificationIsEnabled(identifier);
    if (!showsBanner)
        return;
    [self onMain:^{
        // A repeat of a toast already on screen (an action tapped again, a retry that
        // fails the same way) joins it: its time restarts and its icon pulses, instead
        // of identical toasts stacking and queueing behind each other.
        NSString *contentKey = [NSString stringWithFormat:@"%@\x1f%@\x1f%@\x1f%ld", identifier ?: @"", title ?: @"",
                                                          subtitle ?: @"", (long)tone];
        for (MGNotificationSlot *slot in self.visible) {
            if (slot.progress || ![slot.contentKey isEqualToString:contentKey] || !slot.pill.superview || slot.pill.isDismissing)
                continue;
            [slot restartDismissTimer];
            [slot.pill animateIconPulse];
            if (onTap)
                slot.pill.onTapWhenCompleted = onTap;
            return;
        }
        for (NSDictionary *queued in self.queue) {
            if ([queued[@"contentKey"] isEqualToString:contentKey])
                return;
        }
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
                @"contentKey" : contentKey,
            } mutableCopy];
            if (onTap)
                queued[@"onTap"] = [onTap copy];
            [self.queue addObject:queued];
            return;
        }
        // When the user is already in the manage list (or anywhere in Settings),
        // don't advertise/enable "tap to open" — there's nothing to open.
        BOOL suppressSeenListTap = MGManualSeenSettingsUIVisible();
        // Hidden chat pills are informational rather than success toned, because their
        // icon says which way the chat went and the success tone replaces it with a
        // checkmark. They still open their list, so the tap is offered for that
        // identifier on any tone.
        BOOL offersListTap = (tone == MGNotificationToneSuccess ||
                              [identifier isEqualToString:kMGNotificationDirectHiddenChat]) &&
                             !suppressSeenListTap;
        NSString *resolvedSubtitle = subtitle;
        if (offersListTap) {
            if ([identifier isEqualToString:kMGNotificationStorySeenUserRule] ||
                [identifier isEqualToString:kMGNotificationProfileStorySeenUserRule]) {
                BOOL manualSeenEnabled = MGStoryManualSeenEnabled();
                resolvedSubtitle = manualSeenEnabled ? MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_EXCLUDED_LIST_TEXT") : MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_INCLUDED_LIST_TEXT");
            } else if ([identifier isEqualToString:kMGNotificationDirectThreadSeenRule] ||
                       [identifier isEqualToString:kMGNotificationProfileMessagesSeenUserRule]) {
                BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
                resolvedSubtitle = manualSeenEnabled ? MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_EXCLUDED_LIST_TEXT") : MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_INCLUDED_LIST_TEXT");
            } else if ([identifier isEqualToString:kMGNotificationDirectHiddenChat]) {
                // Only when the pill has nothing more specific to say: the hide pill's
                // own subtitle explains how to get the chat back, which is worth more
                // than naming the screen the tap opens.
                if (resolvedSubtitle.length == 0)
                    resolvedSubtitle = MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_HIDDEN_CHATS_TEXT");
            } else if ([identifier isEqualToString:kMGNotificationPresenceUserRule]) {
                resolvedSubtitle = MGL(@"MESSAGES_ACTIVITY_TAP_TO_OPEN_LIST_SUBTITLE");
            } else if (MGAutoSaveListViewControllerForRuleIdentifier(identifier)) {
                resolvedSubtitle = MGL(@"UI_NOTIFICATION_CENTER_TAP_OPEN_AUTO_SAVE_LIST_TEXT");
            }
        }

        NSString *resolvedIconResource = MGNotificationIconResourceForTone(iconResource, tone);
        UIImage *icon = MGNotificationIconNamed(resolvedIconResource, MGNotificationUsesInstagramStyle());
        __block MGNotificationPillView *pill = nil;
        MGNotificationBuildPill(^{
            pill = [MGNotificationPillView toastPillWithTitle:title subtitle:resolvedSubtitle icon:icon tone:tone];
        });

        if (offersListTap) {
            if ([identifier isEqualToString:kMGNotificationStorySeenUserRule] ||
                [identifier isEqualToString:kMGNotificationProfileStorySeenUserRule]) {
                pill.onTapWhenCompleted = ^{
                    [MGUtils presentViewControllerInSheet:MGStoryManualSeenListViewController() revealKey:@"list.story_manual_seen"];
                };
            } else if ([identifier isEqualToString:kMGNotificationDirectThreadSeenRule] ||
                       [identifier isEqualToString:kMGNotificationProfileMessagesSeenUserRule]) {
                pill.onTapWhenCompleted = ^{
                    [MGUtils presentViewControllerInSheet:MGDirectManualSeenListViewController() revealKey:@"list.direct_manual_seen"];
                };
            } else if ([identifier isEqualToString:kMGNotificationDirectHiddenChat]) {
                pill.onTapWhenCompleted = ^{
                    [MGUtils presentViewControllerInSheet:MGDirectHiddenChatsListViewController() revealKey:@"list.direct_hidden_chats"];
                };
            } else if (MGAutoSaveListViewControllerForRuleIdentifier(identifier)) {
                pill.onTapWhenCompleted = ^{
                    // Re-resolved on tap rather than captured: by then the user may have
                    // switched Filter Mode, and the list screen reads its mode at init.
                    UIViewController *list = MGAutoSaveListViewControllerForRuleIdentifier(identifier);
                    if (list)
                        [MGUtils presentViewControllerInSheet:list revealKey:[@"list." stringByAppendingString:identifier]];
                };
            }
        }
        // An explicit tap handler takes precedence over the identifier-based ones.
        if (onTap)
            pill.onTapWhenCompleted = onTap;

        [self insertPill:pill identifier:identifier progress:NO];
        [self slotForPill:pill].contentKey = contentKey;
    }];
}

- (MGNotificationPillView *)beginProgressForIdentifier:(NSString *)identifier
                                                  title:(NSString *)title
                                               onCancel:(void (^)(void))onCancel {
    if (!MGNotificationIsEnabled(identifier))
        return nil;
    self.progressIdentifier = identifier;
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
        self.departingTransientPill = pill;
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
            // A pill on its way out still has a superview, but adopting it would
            // put the new title on something that vanishes a moment later and
            // leave the new step with no pill at all. That is what happens when
            // one preparatory step ends and the next begins in the same pass.
            if (slot.pill && slot.pill == self.departingTransientPill)
                continue;
            if (slot.progress && slot.pill && slot.pill.superview && !slot.pill.isDismissing) {
                pill = slot.pill;
                // Back to showing progress: the outcome it showed no longer times it out.
                [slot cancelDismissTimer];
                if (title.length > 0) {
                    [pill updateProgressTitle:title subtitle:nil];
                }
                if (onCancel) {
                    pill.onCancel = onCancel;
                }
                pill.cancellable = YES;
                // Reusing a live progress pill means a real flow now owns it (either
                // it was already real, or a transient pill just morphed into one), so
                // it must no longer be dismissed as transient.
                self.transientProgressPill = nil;
                return;
            }
        }
        MGNotificationBuildPill(^{
            pill = [MGNotificationPillView progressPill];
            [pill updateProgressTitle:title ?: MGL(@"MEDIA_TRIM_TRIM_ENTRY_DOWNLOADING_TEXT") subtitle:nil];
        });
        pill.onCancel = onCancel;
        __weak MGNotificationPillView *weakPillRef = pill;
        pill.onTonePresented = ^(MGNotificationTone tone) {
            // The shared progress pill belongs to whichever group claimed it last, so
            // its finishing haptic follows that group (Banner Only stays silent).
            // Pills started without an identifier keep the old behaviour.
            NSString *progressIdentifier = self.progressIdentifier;
            BOOL hapticAllowed = YES;
            if (progressIdentifier.length > 0) {
                if (tone == MGNotificationToneError)
                    hapticAllowed = [MGUtils getBoolPref:kMGNotificationErrorHapticKey];
                else
                    hapticAllowed = MGNotificationModeForIdentifier(progressIdentifier) == MGNotificationModeBannerAndHaptic;
            }
            if (hapticAllowed && ![MGUtils getBoolPref:@"general_disable_haptics"]) {
                UINotificationFeedbackGenerator *haptic = [[UINotificationFeedbackGenerator alloc] init];
                if (tone == MGNotificationToneError)
                    [haptic notificationOccurred:UINotificationFeedbackTypeError];
                else if (tone == MGNotificationToneSuccess)
                    [haptic notificationOccurred:UINotificationFeedbackTypeSuccess];
                else
                    [haptic notificationOccurred:UINotificationFeedbackTypeWarning];
            }
            // Auto-dismiss progress pills in terminal state after the configured duration.
            MGNotificationPillView *p = weakPillRef;
            if (p)
                [[self slotForPill:p] restartDismissTimer];
        };
        pill.onReturnedToProgress = ^{
            MGNotificationPillView *p = weakPillRef;
            if (p)
                [[self slotForPill:p] cancelDismissTimer];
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
