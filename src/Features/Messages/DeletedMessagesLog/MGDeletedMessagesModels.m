#import "MGStrings.h"
#import "MGDeletedMessagesModels.h"

NSString *MGDeletedMessageKindToString(MGDeletedMessageKind kind) {
    switch (kind) {
    case MGDeletedMessageKindText:
        return @"text";
    case MGDeletedMessageKindPhoto:
        return @"photo";
    case MGDeletedMessageKindVideo:
        return @"video";
    case MGDeletedMessageKindVoice:
        return @"voice";
    case MGDeletedMessageKindGif:
        return @"gif";
    case MGDeletedMessageKindSticker:
        return @"sticker";
    case MGDeletedMessageKindShare:
        return @"share";
    case MGDeletedMessageKindLink:
        return @"link";
    case MGDeletedMessageKindAudioShare:
        return @"audio_share";
    case MGDeletedMessageKindReaction:
        return @"reaction";
    case MGDeletedMessageKindOther:
        return @"other";
    case MGDeletedMessageKindUnknown:
    default:
        return @"unknown";
    }
}

NSString *_Nullable MGDeletedMessageDisplayBody(MGDeletedMessage *message) {
    if (!message)
        return nil;
    if (message.kind == MGDeletedMessageKindReaction) {
        // Composed here rather than read back from `text` so the sentence follows
        // the reader's language instead of whichever one was active at capture.
        NSString *emoji = message.reactionEmoji;
        NSString *target = message.reactionTargetPreview;
        if (!target.length && message.reactionTargetKind != MGDeletedMessageKindUnknown)
            target = [MGDeletedMessageKindLocalizedName(message.reactionTargetKind) lowercaseString];
        if (emoji.length && target.length)
            return [NSString stringWithFormat:MGL(@"MESSAGES_DELETED_MESSAGES_CAPTURE_REMOVED_VALUE_VALUE_FORMAT"), emoji, target];
        if (emoji.length)
            return [NSString stringWithFormat:MGL(@"MESSAGES_DELETED_MESSAGES_CAPTURE_REMOVED_REACTION_VALUE_ACTION"), emoji];
        // Records written before the emoji was captured still carry a stored body.
        if (!message.text.length && !message.previewText.length)
            return MGL(@"MESSAGES_DELETED_MESSAGES_CAPTURE_REMOVED_REACTION_ACTION");
    }
    return message.text.length ? message.text : message.previewText;
}

MGDeletedMessageKind MGDeletedMessageKindFromString(NSString *s) {
    if (![s isKindOfClass:[NSString class]])
        return MGDeletedMessageKindUnknown;
    if ([s isEqualToString:@"text"])
        return MGDeletedMessageKindText;
    if ([s isEqualToString:@"photo"])
        return MGDeletedMessageKindPhoto;
    if ([s isEqualToString:@"video"])
        return MGDeletedMessageKindVideo;
    if ([s isEqualToString:@"voice"])
        return MGDeletedMessageKindVoice;
    if ([s isEqualToString:@"gif"])
        return MGDeletedMessageKindGif;
    if ([s isEqualToString:@"sticker"])
        return MGDeletedMessageKindSticker;
    if ([s isEqualToString:@"share"])
        return MGDeletedMessageKindShare;
    if ([s isEqualToString:@"link"])
        return MGDeletedMessageKindLink;
    if ([s isEqualToString:@"audio_share"])
        return MGDeletedMessageKindAudioShare;
    if ([s isEqualToString:@"reaction"])
        return MGDeletedMessageKindReaction;
    if ([s isEqualToString:@"other"])
        return MGDeletedMessageKindOther;
    return MGDeletedMessageKindUnknown;
}

NSString *MGDeletedMessageKindLocalizedName(MGDeletedMessageKind kind) {
    switch (kind) {
    case MGDeletedMessageKindText:
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_TEXT");
    case MGDeletedMessageKindPhoto:
        return MGL(@"COMMON_MEDIA_TYPE_PHOTO");
    case MGDeletedMessageKindVideo:
        return MGL(@"COMMON_MEDIA_TYPE_VIDEO");
    case MGDeletedMessageKindVoice:
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_VOICE_TEXT");
    case MGDeletedMessageKindGif:
        return MGL(@"COMMON_MEDIA_TYPE_GIF");
    case MGDeletedMessageKindSticker:
        return MGL(@"COMMON_MEDIA_TYPE_STICKER");
    case MGDeletedMessageKindShare:
        return MGL(@"ALERT_ACTION_SHARE");
    case MGDeletedMessageKindLink:
        return MGL(@"ACTION_BUTTON_ACTION_DESCRIPTOR_LINK_TEXT");
    case MGDeletedMessageKindAudioShare:
        return MGL(@"COMMON_MEDIA_TYPE_AUDIO");
    case MGDeletedMessageKindReaction:
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_REACTION_ACTION");
    case MGDeletedMessageKindOther:
        return MGL(@"STORIES_OTHER_HEADER");
    case MGDeletedMessageKindUnknown:
    default:
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_TEXT");
    }
}

NSString *MGDeletedMessageKindSymbol(MGDeletedMessageKind kind) {
    return MGDeletedMessageKindSymbolFilled(kind, NO);
}

NSString *MGDeletedMessageKindSymbolFilled(MGDeletedMessageKind kind, BOOL filled) {
    switch (kind) {
    case MGDeletedMessageKindText:
        return @"message";
    case MGDeletedMessageKindPhoto:
        return filled ? @"photo_filled" : @"photo";
    case MGDeletedMessageKindVideo:
        return filled ? @"video_filled" : @"video";
    case MGDeletedMessageKindVoice:
        return filled ? @"voice_filled" : @"voice";
    case MGDeletedMessageKindGif:
        return filled ? @"gif_filled" : @"gif";
    case MGDeletedMessageKindSticker:
        return filled ? @"sticker_filled" : @"sticker";
    case MGDeletedMessageKindShare:
        return @"share";
    case MGDeletedMessageKindLink:
        return @"link";
    case MGDeletedMessageKindAudioShare:
        return @"audio";
    case MGDeletedMessageKindReaction:
        return @"reactions";
    case MGDeletedMessageKindOther:
        return @"message";
    case MGDeletedMessageKindUnknown:
    default:
        return @"message";
    }
}

NSString *MGDeletedMessageShareSubtypeName(NSString *subtype) {
    if ([subtype isEqualToString:@"reel"])
        return MGL(@"COMMON_MEDIA_TYPE_REEL");
    if ([subtype isEqualToString:@"post"])
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_POST_TEXT");
    if ([subtype isEqualToString:@"story"])
        return MGL(@"COMMON_MEDIA_TYPE_STORY");
    if ([subtype isEqualToString:@"profile"])
        return MGL(@"PROFILE_TITLE");
    if ([subtype isEqualToString:@"note"])
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_NOTE_TEXT");
    if ([subtype isEqualToString:@"location"])
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_LOCATION_TEXT");
    if ([subtype isEqualToString:@"audio"])
        return MGL(@"COMMON_MEDIA_TYPE_AUDIO");
    return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_SHARED_POST_TEXT");
}

NSString *MGDeletedMessageShareSubtypeSymbol(__unused NSString *subtype) {
    // A shared post is a DM-forwarded post in every case, so use IG's "share to
    // direct" prism glyph for all subtypes.
    return @"ig_icon_direct_prism_filled_12";
}

static NSDate *mgDateFromJSON(id v) {
    if ([v isKindOfClass:[NSNumber class]])
        return [NSDate dateWithTimeIntervalSince1970:[v doubleValue]];
    return nil;
}
static NSNumber *mgDateToJSON(NSDate *d) {
    return d ? @(d.timeIntervalSince1970) : nil;
}
static NSString *mgStr(id v) {
    return [v isKindOfClass:[NSString class]] ? v : nil;
}
static double mgDouble(id v) {
    return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0;
}

@implementation MGDeletedMessage

+ (instancetype)messageFromJSONDict:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]])
        return nil;
    MGDeletedMessage *m = [MGDeletedMessage new];
    m.viewMode = -1;
    m.messageId = mgStr(dict[@"message_id"]);
    m.threadId = mgStr(dict[@"thread_id"]);
    m.threadTitle = mgStr(dict[@"thread_title"]);
    m.isGroup = [dict[@"is_group"] boolValue];
    m.threadPhotoURL = mgStr(dict[@"thread_photo_url"]);
    m.senderPk = mgStr(dict[@"sender_pk"]);
    m.senderUsername = mgStr(dict[@"sender_username"]);
    m.senderFullName = mgStr(dict[@"sender_full_name"]);
    m.senderProfilePicURL = mgStr(dict[@"sender_profile_pic_url"]);
    m.sentAt = mgDateFromJSON(dict[@"sent_at"]);
    m.capturedAt = mgDateFromJSON(dict[@"captured_at"]);
    m.deletedAt = mgDateFromJSON(dict[@"deleted_at"]);
    m.kind = MGDeletedMessageKindFromString(mgStr(dict[@"kind"]));
    m.text = mgStr(dict[@"text"]);
    m.previewText = mgStr(dict[@"preview"]);
    m.mediaURL = mgStr(dict[@"media_url"]);
    m.mediaPath = mgStr(dict[@"media_path"]);
    m.thumbnailURL = mgStr(dict[@"thumbnail_url"]);
    m.thumbnailPath = mgStr(dict[@"thumbnail_path"]);
    m.mediaMimeType = mgStr(dict[@"media_mime"]);
    if ([dict[@"view_mode"] isKindOfClass:[NSNumber class]])
        m.viewMode = [dict[@"view_mode"] integerValue];
    m.stagedMediaPath = mgStr(dict[@"staged_media_path"]);
    m.stagedThumbnailPath = mgStr(dict[@"staged_thumbnail_path"]);
    m.mediaURLStaleAt = mgDateFromJSON(dict[@"media_url_stale_at"]);
    m.durationSeconds = mgDouble(dict[@"duration"]);
    id wf = dict[@"waveform"];
    if ([wf isKindOfClass:[NSArray class]])
        m.waveform = wf;
    m.width = mgDouble(dict[@"width"]);
    m.height = mgDouble(dict[@"height"]);
    m.replyToMessageId = mgStr(dict[@"reply_to_id"]);
    m.reactionEmoji = mgStr(dict[@"reaction_emoji"]);
    m.reactionTargetPreview = mgStr(dict[@"reaction_target"]);
    // Absent on records written before the field existed, which decode to
    // Unknown and keep falling back to their stored body.
    m.reactionTargetKind = MGDeletedMessageKindFromString(mgStr(dict[@"reaction_target_kind"]));
    m.shareSubtype = mgStr(dict[@"share_subtype"]);
    m.shareAuthor = mgStr(dict[@"share_author"]);
    if (!m.messageId.length || !m.senderPk.length)
        return nil;
    return m;
}

- (NSDictionary *)toJSONDict {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (self.messageId)
        d[@"message_id"] = self.messageId;
    if (self.threadId)
        d[@"thread_id"] = self.threadId;
    if (self.threadTitle.length)
        d[@"thread_title"] = self.threadTitle;
    if (self.isGroup)
        d[@"is_group"] = @YES;
    if (self.threadPhotoURL.length)
        d[@"thread_photo_url"] = self.threadPhotoURL;
    if (self.senderPk)
        d[@"sender_pk"] = self.senderPk;
    if (self.senderUsername)
        d[@"sender_username"] = self.senderUsername;
    if (self.senderFullName)
        d[@"sender_full_name"] = self.senderFullName;
    if (self.senderProfilePicURL)
        d[@"sender_profile_pic_url"] = self.senderProfilePicURL;
    if (self.sentAt)
        d[@"sent_at"] = mgDateToJSON(self.sentAt);
    if (self.capturedAt)
        d[@"captured_at"] = mgDateToJSON(self.capturedAt);
    if (self.deletedAt)
        d[@"deleted_at"] = mgDateToJSON(self.deletedAt);
    d[@"kind"] = MGDeletedMessageKindToString(self.kind);
    if (self.text.length)
        d[@"text"] = self.text;
    if (self.previewText.length)
        d[@"preview"] = self.previewText;
    if (self.mediaURL)
        d[@"media_url"] = self.mediaURL;
    if (self.mediaPath)
        d[@"media_path"] = self.mediaPath;
    if (self.thumbnailURL)
        d[@"thumbnail_url"] = self.thumbnailURL;
    if (self.thumbnailPath)
        d[@"thumbnail_path"] = self.thumbnailPath;
    if (self.mediaMimeType)
        d[@"media_mime"] = self.mediaMimeType;
    if (self.viewMode >= 0)
        d[@"view_mode"] = @(self.viewMode);
    if (self.stagedMediaPath)
        d[@"staged_media_path"] = self.stagedMediaPath;
    if (self.stagedThumbnailPath)
        d[@"staged_thumbnail_path"] = self.stagedThumbnailPath;
    if (self.mediaURLStaleAt)
        d[@"media_url_stale_at"] = mgDateToJSON(self.mediaURLStaleAt);
    if (self.durationSeconds > 0)
        d[@"duration"] = @(self.durationSeconds);
    if (self.waveform.count)
        d[@"waveform"] = self.waveform;
    if (self.width > 0)
        d[@"width"] = @(self.width);
    if (self.height > 0)
        d[@"height"] = @(self.height);
    if (self.replyToMessageId.length)
        d[@"reply_to_id"] = self.replyToMessageId;
    if (self.reactionEmoji.length)
        d[@"reaction_emoji"] = self.reactionEmoji;
    if (self.reactionTargetPreview.length)
        d[@"reaction_target"] = self.reactionTargetPreview;
    if (self.reactionTargetKind != MGDeletedMessageKindUnknown)
        d[@"reaction_target_kind"] = MGDeletedMessageKindToString(self.reactionTargetKind);
    if (self.shareSubtype.length)
        d[@"share_subtype"] = self.shareSubtype;
    if (self.shareAuthor.length)
        d[@"share_author"] = self.shareAuthor;
    return d;
}

@end

@implementation MGDeletedMessageGroup

- (NSUInteger)count {
    return self.messages.count;
}
- (NSDate *)lastDeletedAt {
    return self.latest.deletedAt ?: self.latest.capturedAt;
}
- (MGDeletedMessage *)latest {
    return self.messages.firstObject;
}

- (NSString *)displayName {
    if (self.isGroup) {
        if (self.threadTitle.length)
            return self.threadTitle;
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_GROUP_CHAT_TEXT");
    }
    if (self.senderUsername.length)
        return [@"@" stringByAppendingString:self.senderUsername];
    if (self.senderFullName.length)
        return self.senderFullName;
    return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
}

- (NSString *)flagKey {
    if (self.isGroup)
        return self.threadId.length ? [@"thread:" stringByAppendingString:self.threadId] : @"";
    return self.senderPk ?: @"";
}

@end
