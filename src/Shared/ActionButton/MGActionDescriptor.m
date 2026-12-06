#import "MGStrings.h"
#import "MGActionDescriptor.h"
#import "ActionButtonCore.h"

@implementation MGActionDescriptor

+ (instancetype)descriptorWithIdentifier:(NSString *)identifier
                                   title:(NSString *)title
                                iconName:(NSString *)iconName {
    MGActionDescriptor *descriptor = [[self alloc] init];
    descriptor.identifier = identifier;
    descriptor.title = title;
    descriptor.iconName = iconName;
    return descriptor;
}

+ (NSArray<MGActionDescriptor *> *)descriptors {
    static NSArray<MGActionDescriptor *> *descriptors = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descriptors = @[
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadLibrary
                                                    title:MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT")
                                                 iconName:@"download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadShare
                                                    title:MGL(@"ALERT_ACTION_SHARE")
                                                 iconName:@"share"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionCopyDownloadLink
                                                    title:MGL(@"FEED_COMMENT_ACTIONS_COPY_DOWNLOAD_URL_TEXT")
                                                 iconName:@"link"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionCopyMedia
                                                    title:MGL(@"ACTION_BUTTON_COPY_MEDIA_TITLE")
                                                 iconName:@"copy"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadGallery
                                                    title:MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT")
                                                 iconName:@"martygram_gallery"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionTrimSave
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_TRIM_SAVE_TEXT")
                                                 iconName:@"trim"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionEditSave
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_EDIT_SAVE_TEXT")
                                                 iconName:@"crop"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAudio
                                                    title:MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES")
                                                 iconName:@"audio_download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAudioShare
                                                    title:MGL(@"ALERT_ACTION_SHARE_AUDIO")
                                                 iconName:@"share"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAudioGallery
                                                    title:MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY")
                                                 iconName:@"martygram_gallery"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionPlayAudio
                                                    title:MGL(@"ALERT_ACTION_PLAY_AUDIO")
                                                 iconName:@"play"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionCopyAudioURL
                                                    title:MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL")
                                                 iconName:@"link"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAllLibrary
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SAVE_PHOTOS_TEXT")
                                                 iconName:@"download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAllShare
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SHARE_TEXT")
                                                 iconName:@"share"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAllGallery
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_SAVE_GALLERY_TEXT")
                                                 iconName:@"martygram_gallery"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAllClipboard
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_MEDIA_TEXT")
                                                 iconName:@"copy"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAllLinks
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_DOWNLOAD_URLS_TEXT")
                                                 iconName:@"link"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDownloadAll
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_DOWNLOAD_TEXT")
                                                 iconName:@"more"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionExpand
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_EXPAND_TEXT")
                                                 iconName:@"expand"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionViewThumbnail
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_VIEW_THUMBNAIL_TEXT")
                                                 iconName:@"photo_gallery"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionCopyCaption
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_CAPTION_TEXT")
                                                 iconName:@"caption"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionCopyLink
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_STORY_LINK_TEXT")
                                                 iconName:@"story"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionOpenTopicSettings
                                                    title:MGL(@"DATA_GENERAL_SETTINGS_TITLE")
                                                 iconName:@"settings"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionDeletedMessagesLog
                                                    title:MGL(@"ALERT_ACTION_DELETED_MESSAGES")
                                                 iconName:@"channels"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionRepost
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_REPOST_TEXT")
                                                 iconName:@"repost"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleStorySeenUserRule
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_TOGGLE_STORY_USER_RULE_TEXT")
                                                 iconName:@"eye"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleStoryAutoSaveUserRule
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_TOGGLE_STORY_AUTO_SAVE_TEXT")
                                                 iconName:@"download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleDirectAutoSaveThreadRule
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_TOGGLE_CHAT_AUTO_SAVE_TEXT")
                                                 iconName:@"download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleInstantsAutoSaveUserRule
                                                    title:MGL(@"INSTANTS_ACTION_TOGGLE_TITLE")
                                                 iconName:@"download"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleInstantsManualSeenUserRule
                                                    title:MGL(@"INSTANTS_ACTION_TOGGLE_MANUAL_SEEN_TITLE")
                                                 iconName:@"eye"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionInstantsMarkSeen
                                                    title:MGL(@"INSTANTS_MARK_SEEN_TITLE")
                                                 iconName:@"eye"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleProfileStorySeenUserRule
                                                    title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_TOGGLE_STORY_SEEN_TEXT")
                                                 iconName:@"eye"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionToggleProfileMessagesSeenUserRule
                                                    title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_TOGGLE_MESSAGES_SEEN_MESSAGE")
                                                 iconName:@"eye"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionStoryMentionsSheet
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_STORY_MENTIONS_TEXT")
                                                 iconName:@"mention"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyInfo
                                                    title:MGL(@"SETTINGS_PROFILE_COPY_INFO_TEXT")
                                                 iconName:@"info"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyID
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_ID_TEXT")
                                                 iconName:@"key"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyUsername
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_USERNAME_TEXT")
                                                 iconName:@"username"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyName
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_NAME_TEXT")
                                                 iconName:@"text"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyBio
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_BIO_TEXT")
                                                 iconName:@"caption"],
            [MGActionDescriptor descriptorWithIdentifier:kMGActionProfileCopyLink
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_COPY_PROFILE_URL_TEXT")
                                                 iconName:@"link"],
            [MGActionDescriptor descriptorWithIdentifier:@"more"
                                                    title:MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT")
                                                 iconName:@"more"],
            [MGActionDescriptor descriptorWithIdentifier:@"action"
                                                    title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_ACTIONS_ACTION")
                                                 iconName:@"action"]
        ];
    });
    return descriptors;
}

+ (nullable instancetype)descriptorForIdentifier:(NSString *)identifier {
    for (MGActionDescriptor *descriptor in [self descriptors]) {
        if ([descriptor.identifier isEqualToString:identifier]) {
            return descriptor;
        }
    }
    return nil;
}

+ (NSArray<MGActionDescriptor *> *)availableSectionIconDescriptors {
    return @[
        [MGActionDescriptor descriptorWithIdentifier:@"action"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_ACTIONS_ACTION")
                                             iconName:@"action"],
        [MGActionDescriptor descriptorWithIdentifier:@"copy"
                                                title:MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT")
                                             iconName:@"copy"],
        [MGActionDescriptor descriptorWithIdentifier:@"key"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_KEY_TEXT")
                                             iconName:@"key"],
        [MGActionDescriptor descriptorWithIdentifier:@"caption"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_CAPTION_TEXT")
                                             iconName:@"caption"],
        [MGActionDescriptor descriptorWithIdentifier:@"download"
                                                title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT")
                                             iconName:@"download"],
        [MGActionDescriptor descriptorWithIdentifier:@"share"
                                                title:MGL(@"ALERT_ACTION_SHARE")
                                             iconName:@"share"],
        [MGActionDescriptor descriptorWithIdentifier:@"link"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_LINK_TEXT")
                                             iconName:@"link"],
        [MGActionDescriptor descriptorWithIdentifier:@"media"
                                                title:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                             iconName:@"martygram_gallery"],
        [MGActionDescriptor descriptorWithIdentifier:@"expand"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_EXPAND_TEXT")
                                             iconName:@"expand"],
        [MGActionDescriptor descriptorWithIdentifier:@"photo_gallery"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_THUMBNAIL_TEXT")
                                             iconName:@"photo_gallery"],
        [MGActionDescriptor descriptorWithIdentifier:@"repost"
                                                title:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_REPOST_TEXT")
                                             iconName:@"repost"],
        [MGActionDescriptor descriptorWithIdentifier:@"mention"
                                                title:MGL(@"STORIES_STORY_MENTIONS_MENTIONS_TEXT")
                                             iconName:@"mention"],
        [MGActionDescriptor descriptorWithIdentifier:@"feed"
                                                title:MGL(@"FEED_TITLE")
                                             iconName:@"feed"],
        [MGActionDescriptor descriptorWithIdentifier:@"reels"
                                                title:MGL(@"REELS_TITLE")
                                             iconName:@"reels"],
        [MGActionDescriptor descriptorWithIdentifier:@"story"
                                                title:MGL(@"STORIES_OTHER_STORIES_TITLE")
                                             iconName:@"story"],
        [MGActionDescriptor descriptorWithIdentifier:@"messages"
                                                title:MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE")
                                             iconName:@"messages"],
        [MGActionDescriptor descriptorWithIdentifier:@"profile"
                                                title:MGL(@"PROFILE_TITLE")
                                             iconName:@"user_circle"],
        [MGActionDescriptor descriptorWithIdentifier:@"settings"
                                                title:MGL(@"DATA_GENERAL_SETTINGS_TITLE")
                                             iconName:@"settings"],
        [MGActionDescriptor descriptorWithIdentifier:@"more"
                                                title:MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT")
                                             iconName:@"more"]
    ];
}

@end

NSString *MGActionDescriptorDisplayTitle(NSString *identifier, NSString *topicTitle) {
    if ([identifier isEqualToString:kMGActionOpenTopicSettings] && topicTitle.length > 0) {
        return [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_VALUE_SETTINGS_FORMAT"), topicTitle];
    }
    MGActionDescriptor *descriptor = [MGActionDescriptor descriptorForIdentifier:identifier];
    return descriptor.title ?: MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_ACTION");
}

NSString *MGActionDescriptorIconName(NSString *identifier) {
    MGActionDescriptor *descriptor = [MGActionDescriptor descriptorForIdentifier:identifier];
    return descriptor.iconName ?: @"action";
}
