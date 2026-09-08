#import "MGStrings.h"
#import "MGDirectAutoSave.h"

#import "../../Networking/MGInstagramAPI.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonCore.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../AutoSave/MGAutoSave.h"
#import "../AutoSave/MGAutoSaveFilter.h"
#import "../Downloads/MGDownloadDuplicatePolicy.h"
#import "../Downloads/MGDownloadTypes.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGUserListViewController.h"
#import "MGDirectSeenContext.h"
#import "MGDirectUserResolver.h"
#import "../Privacy/MGProtectedAccounts.h"

static NSString *const kMGDirectAutoSaveEnabledKey = @"msgs_auto_save";

#pragma mark - Filter

MGAutoSaveFilterConfig *MGDirectAutoSaveFilterConfig(void) {
    static MGAutoSaveFilterConfig *config = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        config = [MGAutoSaveFilterConfig new];
        config.enabledKey = kMGDirectAutoSaveEnabledKey;
        config.filterModeKey = @"msgs_auto_save_filter_mode";
        config.excludedKey = @"msgs_auto_save_excluded";
        config.includedKey = @"msgs_auto_save_included";
        config.identityField = @"threadId";
        config.sortField = @"threadName";
        config.subjectPlural = @"Chats";
        config.ruleNotificationIdentifier = kMGNotificationDirectAutoSaveThreadRule;
    });
    return config;
}

BOOL MGDirectAutoSaveAllChatsMode(void) {
    return MGAutoSaveFilterAllMode(MGDirectAutoSaveFilterConfig());
}

NSString *MGDirectAutoSaveListTitle(void) {
    return MGAutoSaveFilterListTitle(MGDirectAutoSaveFilterConfig());
}

BOOL MGDirectAutoSaveAppliesToThread(NSString *threadId) {
    if (MGIsProtectedScope(threadId))
        return NO;
    return MGAutoSaveFilterApplies(MGDirectAutoSaveFilterConfig(), threadId);
}

NSString *MGDirectAutoSaveSettingsSummary(void) {
    return MGAutoSaveFilterSummary(MGDirectAutoSaveFilterConfig());
}

#pragma mark - Auto-saver

// Item keys already handled this viewer session -- both saved items and items rejected
// by the filter, so a rejected item costs one list lookup rather than one per callback.
static NSMutableSet<NSString *> *MGDirectAutoSaveSessionKeys(void) {
    static NSMutableSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSMutableSet set];
    });
    return keys;
}

void MGDirectAutoSaveViewerSessionDidEnd(void) {
    [MGDirectAutoSaveSessionKeys() removeAllObjects];
}

void MGDirectAutoSaveConsiderController(UIViewController *controller) {
    if (!controller)
        return;
    if (![MGUtils getBoolPref:kMGDirectAutoSaveEnabledKey])
        return;

    MGDirectThreadContext *thread = MGDirectThreadContextFromSource(controller);
    NSString *threadId = MGStringFromValue(thread.threadId);
    if (threadId.length == 0)
        return;
    if (MGProtectedAccountAppliesToDirectSource(nil, controller))
        return;
    if (!MGDirectAutoSaveAppliesToThread(threadId))
        return;

    id media = MGDirectResolvedMediaFromController(controller);
    if (!media)
        return;
    if (MGProtectedAccountAppliesToDirectSource(media, controller))
        return;

    NSString *username = MGDirectUsernameFromController(controller);
    NSURL *photoURL = nil;
    NSURL *videoURL = nil;
    MGGallerySaveMetadata *metadata = nil;
    if (!MGResolveGalleryDownloadForMedia(media, MGActionButtonSourceDirect, username,
                                           &photoURL, &videoURL, &metadata)) {
        MGLog(@"Messages", @"[MartyGram AutoSave] No downloadable media for DM thread=%@ user=@%@", threadId, username);
        return;
    }
    BOOL isVideo = (videoURL != nil);

    // View-once media has no stable server id in every payload, so fall back to the
    // resolved URL: it's per-item and stable for the life of the viewer session.
    NSString *itemKey = MGStringFromValue(metadata.sourceMediaPK);
    if (itemKey.length == 0)
        itemKey = (videoURL ?: photoURL).absoluteString;
    if (itemKey.length == 0)
        return;

    NSMutableSet<NSString *> *sessionKeys = MGDirectAutoSaveSessionKeys();
    if ([sessionKeys containsObject:itemKey])
        return;
    // Claim the item before any async work so a later callback for the same item
    // can't queue a second download for it.
    [sessionKeys addObject:itemKey];

    // Durable guard: the session set only covers this viewer session.
    MGGalleryMediaType mediaType = isVideo ? MGGalleryMediaTypeVideo : MGGalleryMediaTypeImage;
    MGDownloadDestination destination = MGAutoSaveDestination();
    if ([MGDownloadDuplicatePolicy destinationContainsMediaForMetadata:metadata
                                                              mediaType:mediaType
                                                            destination:destination]) {
        MGLog(@"Messages", @"[MartyGram AutoSave] Already in %@, skipping DM item thread=%@ user=@%@",
               MGDownloadDestinationDisplayName(destination), threadId, username);
        return;
    }

    MGLog(@"Messages", @"[MartyGram AutoSave] Saving DM media thread=%@ user=@%@ video=%d", threadId, username, isVideo);
    if (!MGAutoSaveSubmitMedia(media, MGActionButtonSourceDirect, username, kMGNotificationDirectAutoSave)) {
        // Nothing was queued, so let the item be retried next time it's displayed.
        [sessionKeys removeObject:itemKey];
        MGLog(@"Messages", @"[MartyGram AutoSave] Failed to submit DM item thread=%@ user=@%@", threadId, username);
    }
}

#pragma mark - Current-thread rule (DM viewer action menu)

// Never prefixes "@": the resolved name is a group title, a full name, or an already
// "@"-prefixed username, and only the last of those is a handle.
static NSString *MGDirectAutoSaveThreadDisplayName(MGDirectThreadContext *context) {
    NSString *name = MGDirectDisplayNameForThreadContext(context);
    if (name.length > 0)
        return name;
    return context.isGroup ? MGL(@"MESSAGES_DIRECT_AUTO_SAVE_GROUP_TEXT") : MGL(@"MESSAGES_DIRECT_AUTO_SAVE_CHAT_TEXT");
}

BOOL MGDirectAutoSaveAppliesToCurrentThread(MGDirectThreadContext *context) {
    NSString *threadId = MGStringFromValue(context.threadId);
    if (threadId.length == 0)
        return NO;
    return MGDirectAutoSaveAppliesToThread(threadId);
}

// The menu action reads as "does auto-save currently apply to this chat?", which in All
// Chats mode means removing it from the exclusion list and in Selected Chats mode means
// adding it to the inclusion list. Both are the same toggle underneath.
NSString *MGDirectAutoSaveCurrentThreadActionTitle(MGDirectThreadContext *context) {
    NSString *threadId = MGStringFromValue(context.threadId);
    if (threadId.length == 0)
        return nil;
    return MGDirectAutoSaveAppliesToCurrentThread(context) ? MGL(@"MESSAGES_DIRECT_AUTO_SAVE_STOP_AUTO_SAVING_CHAT_TEXT") : MGL(@"MESSAGES_DIRECT_AUTO_SAVE_AUTO_SAVE_CHAT_TEXT");
}

NSString *MGDirectAutoSaveCurrentThreadConfirmationTitle(MGDirectThreadContext *context) {
    return MGDirectAutoSaveCurrentThreadActionTitle(context);
}

NSString *MGDirectAutoSaveCurrentThreadConfirmationMessage(MGDirectThreadContext *context) {
    NSString *threadId = MGStringFromValue(context.threadId);
    if (threadId.length == 0)
        return nil;
    NSString *name = MGDirectAutoSaveThreadDisplayName(context);
    return MGDirectAutoSaveAppliesToThread(threadId)
               ? [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_STOP_AUTO_SAVING_VIEW_ONCE_MEDIA_VALUE_FORMAT"), name]
               : [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_AUTO_SAVE_EVERY_VIEW_ONCE_PHOTO_VIDEO_VALUE_FORMAT"), name];
}

BOOL MGDirectToggleAutoSaveCurrentThread(MGDirectThreadContext *context,
                                          NSString **notificationTitle,
                                          NSString **notificationSubtitle) {
    NSDictionary *entry = MGDirectThreadEntryFromContext(context);
    if (!entry)
        return NO;

    NSString *threadId = MGStringFromValue(context.threadId);
    BOOL appliedBefore = MGDirectAutoSaveAppliesToThread(threadId);
    MGAutoSaveFilterToggleEntry(MGDirectAutoSaveFilterConfig(), entry);

    NSString *name = MGDirectAutoSaveThreadDisplayName(context);
    if (notificationTitle) {
        *notificationTitle = appliedBefore ? [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_AUTO_SAVE_OFF_VALUE_FORMAT"), name]
                                           : [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_AUTO_SAVE_VALUE_FORMAT"), name];
    }
    if (notificationSubtitle)
        *notificationSubtitle = MGDirectAutoSaveListTitle();
    return YES;
}

void MGDirectPresentAutoSaveThreadRuleToggle(MGDirectThreadContext *context) {
    NSString *title = MGDirectAutoSaveCurrentThreadConfirmationTitle(context);
    NSString *message = MGDirectAutoSaveCurrentThreadConfirmationMessage(context);
    if (title.length == 0 || message.length == 0) {
        MGNotify(kMGNotificationDirectAutoSaveThreadRule, MGL(@"MESSAGES_DIRECT_AUTO_SAVE_CHAT_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return;
    }

    [MGUtils
        showConfirmation:^{
            NSString *notificationTitle = nil;
            NSString *notificationSubtitle = nil;
            if (!MGDirectToggleAutoSaveCurrentThread(context, &notificationTitle, &notificationSubtitle)) {
                MGNotify(kMGNotificationDirectAutoSaveThreadRule, MGL(@"MESSAGES_DIRECT_AUTO_SAVE_CHAT_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
                return;
            }
            MGNotify(kMGNotificationDirectAutoSaveThreadRule, notificationTitle, notificationSubtitle, @"circle_check_filled",
                      MGNotificationToneSuccess);
            // The item on screen was already skipped this session, so turning the rule
            // on only takes effect from the next one.
        }
                   title:title
                 message:message];
}

#pragma mark - Auto-save chats list

@interface MGDirectAutoSaveChatsViewController : MGAutoSaveFilterListViewController
@end

@implementation MGDirectAutoSaveChatsViewController

- (instancetype)init {
    if ((self = [super initWithConfig:MGDirectAutoSaveFilterConfig()])) {
        BOOL allChats = MGDirectAutoSaveAllChatsMode();
        self.showsAddButton = YES;
        self.infoText = allChats
                            ? MGL(@"MESSAGES_DIRECT_AUTO_SAVE_FILTER_MODE_CHATS_SO_EVERY_VIEW_ONCE_PHOTO_VIDEO_TEXT")
                            : MGL(@"MESSAGES_DIRECT_AUTO_SAVE_FILTER_MODE_SELECTED_CHATS_SO_ONLY_VIEW_ONCE_MEDIA_TEXT");
        self.emptyTitle = MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_CHATS_YET_TEXT");
        self.emptySubtitle = allChats
                                 ? MGL(@"MESSAGES_DIRECT_AUTO_SAVE_ADD_CHATS_WHOSE_VIEW_ONCE_MEDIA_SHOULD_NEVER_AUTO_TEXT")
                                 : MGL(@"MESSAGES_DIRECT_AUTO_SAVE_ADD_CHATS_WHOSE_VIEW_ONCE_MEDIA_SHOULD_SAVED_AUTOMATICALLY_TEXT");
    }
    return self;
}

- (NSString *)displayNameForEntry:(NSDictionary *)entry {
    return MGDirectDisplayNameForThreadEntry(entry) ?: MGL(@"MESSAGES_DIRECT_AUTO_SAVE_UNKNOWN_CHAT_TEXT");
}

- (NSString *)removalDisplayNameForEntry:(NSDictionary *)entry {
    return [self displayNameForEntry:entry];
}

// Without this the base class would treat a group's *name* as a handle and try to open
// a profile for it.
- (void)didSelectItem:(MGUserListItem *)item {
    MGDirectOpenProfileForThreadEntry(item.representedObject);
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in MGAutoSaveFilterList(self.config)) {
        MGUserListItem *item = [MGUserListItem new];
        item.representedObject = entry;

        if ([entry[@"isGroup"] boolValue]) {
            item.isGroup = YES;
            item.title = [self displayNameForEntry:entry];
            item.subtitle = MGDirectParticipantSubtitleForThreadEntry(entry);
            NSString *threadId = MGStringFromValue(entry[@"threadId"]);
            // Shared cache key matches the manual-seen thread list; a synthetic "grp_"
            // PK can't self-heal, but MGAvatarView draws the group glyph.
            if (threadId.length > 0)
                item.pk = [@"grp_" stringByAppendingString:threadId];
            item.avatarURLString = MGStringFromValue(entry[@"groupPhotoUrl"]);
            [items addObject:item];
            continue;
        }

        NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
        NSDictionary *user = users.firstObject;
        NSString *pk = MGStringFromValue(user[@"pk"]);
        NSString *username = MGStringFromValue(user[@"username"]);
        NSString *fullName = MGStringFromValue(user[@"fullName"]);
        NSString *profilePicUrl = MGStringFromValue(user[@"profilePicUrl"]);
        if (profilePicUrl.length == 0 && pk.length > 0)
            profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);

        item.pk = pk;
        item.title = username.length > 0 ? [@"@" stringByAppendingString:username] : [self displayNameForEntry:entry];
        item.subtitle = fullName.length > 0 ? fullName : nil;
        item.avatarURLString = profilePicUrl;
        [items addObject:item];
    }
    return items;
}

- (void)presentError:(NSString *)message {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_UNABLE_ADD_CHAT_TEXT")
                                                message:message
                                                actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleCancel handler:nil] ]];
}

- (void)didTapAdd {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentTextInputAlertFromViewController:self
                                                           title:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_ADD_CHAT_TEXT")
                                                         message:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_ENTER_INSTAGRAM_USERNAME_DM_THREAD_GROUP_CHATS_CAN_ADDED_TEXT")
                                                     placeholder:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USERNAME_TEXT")
                                                     initialText:nil
                                                 autocapitalized:NO
                                                    confirmTitle:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_SEARCH_TEXT")
                                                     cancelTitle:MGL(@"VC_BTN_CANCEL")
                                                    confirmStyle:MGIGAlertActionStyleDefault
                                                    confirmBlock:^(NSString *text) {
                                                        [weakSelf lookupUsername:text];
                                                    }
                                                     cancelBlock:nil];
}

- (void)lookupUsername:(NSString *)rawUsername {
    NSString *username = [MGUtils sanitizedInstagramUsername:rawUsername];
    if (username.length == 0)
        return;

    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI resolveUserForUsername:username
                                  completion:^(NSDictionary *user, NSError *error) {
                                      __strong typeof(weakSelf) strongSelf = weakSelf;
                                      if (!strongSelf)
                                          return;
                                      if (![user isKindOfClass:[NSDictionary class]] || error) {
                                          [strongSelf presentError:[NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USER_VALUE_NOT_FOUND_FORMAT"), username]];
                                          return;
                                      }
                                      NSString *pk = MGStringFromValue(user[@"pk"] ?: user[@"id"]);
                                      if (pk.length == 0) {
                                          [strongSelf presentError:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_COULD_NOT_RESOLVE_USER_S_INSTAGRAM_ID_TEXT")];
                                          return;
                                      }
                                      [strongSelf resolveThreadForPK:pk
                                                            username:MGStringFromValue(user[@"username"]) ?: username
                                                            fullName:MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @""
                                                       profilePicUrl:MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"])];
                                  }];
}

// The list is keyed by thread, so a username has to be turned into the 1:1 thread it
// maps to. A user you've never DM'd has no thread to key on.
- (void)resolveThreadForPK:(NSString *)pk username:(NSString *)username fullName:(NSString *)fullName profilePicUrl:(NSString *)profilePicUrl {
    NSString *encodedRecipients = [[NSString stringWithFormat:@"[%@]", pk] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"direct_v2/threads/get_by_participants/?recipient_users=%@", encodedRecipients]
                                      body:nil
                                completion:^(NSDictionary *threadResponse, NSError *threadError) {
                                    __strong typeof(weakSelf) strongSelf = weakSelf;
                                    if (!strongSelf)
                                        return;
                                    NSDictionary *thread = threadResponse[@"thread"];
                                    NSString *threadId = [thread isKindOfClass:[NSDictionary class]]
                                                             ? MGStringFromValue(thread[@"thread_id"] ?: thread[@"threadId"])
                                                             : nil;
                                    if (threadId.length == 0 || threadError) {
                                        [strongSelf presentError:[NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_DM_THREAD_FOUND_VALUE_FORMAT"), username]];
                                        return;
                                    }

                                    NSMutableDictionary *userEntry = [@{@"pk" : pk, @"username" : username, @"fullName" : fullName} mutableCopy];
                                    if (profilePicUrl.length > 0)
                                        userEntry[@"profilePicUrl"] = profilePicUrl;
                                    NSDictionary *entry = @{
                                        @"threadId" : threadId,
                                        @"threadName" : MGStringFromValue(thread[@"thread_title"]) ?: username,
                                        @"isGroup" : @(NO),
                                        @"users" : @[ userEntry.copy ],
                                    };

                                    NSString *message = fullName.length > 0 ? [NSString stringWithFormat:@"@%@ (%@)", username, fullName]
                                                                            : [@"@" stringByAppendingString:username];
                                    [MGIGAlertPresenter presentAlertFromViewController:strongSelf
                                                                                  title:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_AUTO_SAVE_CHAT_QUESTION")
                                                                                message:message
                                                                                actions:@[
                                                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                style:MGIGAlertActionStyleCancel
                                                                                                              handler:nil],
                                                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                                                style:MGIGAlertActionStyleDefault
                                                                                                              handler:^{
                                                                                                                  [strongSelf addResolvedEntry:entry username:username];
                                                                                                              }],
                                                                                ]];
                                }];
}

- (void)addResolvedEntry:(NSDictionary *)entry username:(NSString *)username {
    if (MGAutoSaveFilterListContains(self.config, entry[@"threadId"]))
        return;
    MGAutoSaveFilterToggleEntry(self.config, entry);
    MGNotify(kMGNotificationDirectAutoSaveThreadRule,
              [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADDED_VALUE_FORMAT"), username],
              MGDirectAutoSaveListTitle(),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end

UIViewController *MGDirectAutoSaveListViewController(void) {
    return [[MGDirectAutoSaveChatsViewController alloc] init];
}
