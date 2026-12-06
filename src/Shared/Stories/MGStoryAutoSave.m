#import "MGStrings.h"
#import "MGStoryAutoSave.h"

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
#import "../Messages/MGDirectUserResolver.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGUserListViewController.h"
#import "MGStoryContext.h"
#import "../Privacy/MGProtectedAccounts.h"

static NSString *const kMGStoryAutoSaveEnabledKey = @"stories_auto_save";
static NSString *const kMGStoryAutoSaveFilterModeKey = @"stories_auto_save_filter_mode";

#pragma mark - Filter

// Stories key their list by user pk. The list keys predate the shared filter layer and
// are unchanged, so existing users' lists carry over untouched.
MGAutoSaveFilterConfig *MGStoryAutoSaveFilterConfig(void) {
    static MGAutoSaveFilterConfig *config = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        config = [MGAutoSaveFilterConfig new];
        config.enabledKey = kMGStoryAutoSaveEnabledKey;
        config.filterModeKey = kMGStoryAutoSaveFilterModeKey;
        config.excludedKey = @"stories_auto_save_excluded";
        config.includedKey = @"stories_auto_save_included";
        config.identityField = @"pk";
        config.sortField = @"username";
        config.subject = MGAutoSaveFilterSubjectUsers;
        config.ruleNotificationIdentifier = kMGNotificationStoryAutoSaveUserRule;
    });
    return config;
}

BOOL MGStoryAutoSaveAllUsersMode(void) {
    return MGAutoSaveFilterAllMode(MGStoryAutoSaveFilterConfig());
}

NSString *MGStoryAutoSaveListTitle(void) {
    return MGAutoSaveFilterListTitle(MGStoryAutoSaveFilterConfig());
}

NSArray<NSDictionary *> *MGStoryAutoSaveUserList(void) {
    return MGAutoSaveFilterList(MGStoryAutoSaveFilterConfig());
}

BOOL MGStoryAutoSaveListContainsUser(NSString *pk) {
    return MGAutoSaveFilterListContains(MGStoryAutoSaveFilterConfig(), pk);
}

BOOL MGStoryAutoSaveAppliesToUser(NSString *pk) {
    if (MGIsProtectedPK(pk))
        return NO;
    return MGAutoSaveFilterApplies(MGStoryAutoSaveFilterConfig(), pk);
}

void MGStoryToggleAutoSaveForPK(NSString *pk, NSString *username, NSString *fullName, NSString *profilePicUrl) {
    if (pk.length == 0)
        return;
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"pk"] = pk;
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length > 0)
        entry[@"username"] = normalized;
    entry[@"fullName"] = fullName ?: @"";
    if (profilePicUrl.length > 0)
        entry[@"profilePicUrl"] = profilePicUrl;
    MGAutoSaveFilterToggleEntry(MGStoryAutoSaveFilterConfig(), entry);
}

#pragma mark - Auto-saver

// Media IDs already handled this viewer session -- both saved items and items
// rejected by the allow-list, so a rejected item costs one list lookup rather
// than one per `-layoutSubviews` pass.
static NSMutableSet<NSString *> *MGStoryAutoSaveSessionKeys(void) {
    static NSMutableSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSMutableSet set];
    });
    return keys;
}

void MGStoryAutoSaveViewerSessionDidEnd(void) {
    [MGStoryAutoSaveSessionKeys() removeAllObjects];
}

void MGStoryAutoSaveConsiderOverlay(UIView *overlayView) {
    if (!overlayView)
        return;
    if (![MGUtils getBoolPref:kMGStoryAutoSaveEnabledKey])
        return;

    // Memoized per displayed item on the overlay, so this is cheap on repeat passes.
    MGStoryContext *context = MGStoryContextFromOverlay(overlayView);
    if (!context.media)
        return;

    NSString *mediaID = MGStoryMediaIdentifierForContext(context);
    if (mediaID.length == 0)
        return;

    NSMutableSet<NSString *> *sessionKeys = MGStoryAutoSaveSessionKeys();
    if ([sessionKeys containsObject:mediaID])
        return;

    NSString *userPK = MGStoryUserPKFromMediaObject(context.media);
    if (!MGStoryAutoSaveAppliesToUser(userPK)) {
        [sessionKeys addObject:mediaID];
        return;
    }

    // Claim the item before any async work so later passes over the same item
    // can't queue a second download for it.
    [sessionKeys addObject:mediaID];

    NSString *username = MGStoryUsernameForContext(context);
    NSURL *videoURL = nil;
    MGGallerySaveMetadata *metadata = nil;
    if (!MGResolveGalleryDownloadForMedia(context.media, MGActionButtonSourceStories, username,
                                           NULL, &videoURL, &metadata)) {
        MGLog(@"Stories", @"[MartyGram AutoSave] No downloadable media for story mediaID=%@ user=@%@", mediaID, username);
        return;
    }
    BOOL isVideo = (videoURL != nil);

    // Durable guard: the session set only covers this viewer session.
    MGGalleryMediaType mediaType = isVideo ? MGGalleryMediaTypeVideo : MGGalleryMediaTypeImage;
    MGDownloadDestination destination = MGAutoSaveDestination();
    if ([MGDownloadDuplicatePolicy destinationContainsMediaForMetadata:metadata
                                                              mediaType:mediaType
                                                            destination:destination]) {
        MGLog(@"Stories", @"[MartyGram AutoSave] Already in %@, skipping mediaID=%@ user=@%@",
               MGDownloadDestinationDisplayName(destination), mediaID, username);
        return;
    }

    MGLog(@"Stories", @"[MartyGram AutoSave] Saving story mediaID=%@ user=@%@ video=%d", mediaID, username, isVideo);
    if (!MGAutoSaveSubmitMedia(context.media, MGActionButtonSourceStories, username, kMGNotificationStoryAutoSave)) {
        // Nothing was queued, so let the item be retried next time it's displayed.
        [sessionKeys removeObject:mediaID];
        MGLog(@"Stories", @"[MartyGram AutoSave] Failed to submit mediaID=%@ user=@%@", mediaID, username);
    }
}

#pragma mark - Current-user rule (story action menu)

static BOOL MGStoryAutoSaveResolveCurrentUser(MGStoryContext *context, NSString **outUsername, NSString **outPK) {
    NSString *username = MGStoryUsernameForContext(context);
    if (username.length == 0)
        return NO;
    NSString *pk = MGStoryUserPKFromMediaObject(context.media);
    if (pk.length == 0)
        return NO;
    MGRegisterProtectedAccountIdentity(pk, username);
    if (outUsername)
        *outUsername = username;
    if (outPK)
        *outPK = pk;
    return YES;
}

BOOL MGStoryAutoSaveAppliesToCurrentUser(MGStoryContext *context) {
    NSString *pk = nil;
    if (!MGStoryAutoSaveResolveCurrentUser(context, NULL, &pk) || pk.length == 0)
        return NO;
    return MGStoryAutoSaveAppliesToUser(pk);
}

// The menu action reads as "does auto-save currently apply to this user?", which in
// All Users mode means removing them from the exclusion list and in Selected Users
// mode means adding them to the inclusion list. Both are the same toggle underneath.
NSString *MGStoryAutoSaveCurrentUserActionTitle(MGStoryContext *context) {
    NSString *pk = nil;
    if (!MGStoryAutoSaveResolveCurrentUser(context, NULL, &pk))
        return nil;
    return MGStoryAutoSaveAppliesToCurrentUser(context) ? MGL(@"STORIES_STORY_AUTO_SAVE_STOP_AUTO_SAVING_STORIES_TEXT") : MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_STORIES_TEXT");
}

NSString *MGStoryAutoSaveCurrentUserConfirmationTitle(MGStoryContext *context) {
    return MGStoryAutoSaveCurrentUserActionTitle(context);
}

NSString *MGStoryAutoSaveCurrentUserConfirmationMessage(MGStoryContext *context) {
    NSString *username = nil;
    NSString *pk = nil;
    if (!MGStoryAutoSaveResolveCurrentUser(context, &username, &pk))
        return nil;
    return MGStoryAutoSaveAppliesToUser(pk)
               ? [NSString stringWithFormat:MGL(@"STORIES_STORY_AUTO_SAVE_STOP_AUTO_SAVING_STORIES_VALUE_FORMAT"), username]
               : [NSString stringWithFormat:MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_EVERY_STORY_VALUE_FORMAT"), username];
}

BOOL MGStoryToggleAutoSaveCurrentUser(MGStoryContext *context, NSString **notificationTitle, NSString **notificationSubtitle) {
    NSString *username = nil;
    NSString *pk = nil;
    if (!MGStoryAutoSaveResolveCurrentUser(context, &username, &pk))
        return NO;

    BOOL appliedBefore = MGStoryAutoSaveAppliesToUser(pk);
    NSString *fullName = MGStoryFullNameForContext(context);
    // A nil avatar here is fine: -buildItems re-resolves it by PK on each load.
    NSString *profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);

    MGStoryToggleAutoSaveForPK(pk, username, fullName, profilePicUrl);

    // Users who just started auto-saving shouldn't have to wait for the next item:
    // drop this item's "already considered" memo and re-check the story on screen.
    // Only this key is dropped, so other users' memos survive the toggle.
    if (!appliedBefore) {
        NSString *mediaID = MGStoryMediaIdentifierForContext(context);
        if (mediaID.length > 0)
            [MGStoryAutoSaveSessionKeys() removeObject:mediaID];
        MGStoryAutoSaveConsiderOverlay(context.overlayView);
    }

    if (notificationTitle) {
        *notificationTitle = appliedBefore
                                 ? [NSString stringWithFormat:MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_OFF_VALUE_FORMAT"), username]
                                 : [NSString stringWithFormat:MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_VALUE_FORMAT"), username];
    }
    if (notificationSubtitle)
        *notificationSubtitle = MGStoryAutoSaveListTitle();
    return YES;
}

#pragma mark - Auto-save users list

@interface MGStoryAutoSaveUsersViewController : MGAutoSaveFilterListViewController
@end

@implementation MGStoryAutoSaveUsersViewController

- (instancetype)init {
    if ((self = [super initWithConfig:MGStoryAutoSaveFilterConfig()])) {
        BOOL allUsers = MGStoryAutoSaveAllUsersMode();
        self.showsAddButton = YES;
        self.infoText = allUsers
                            ? MGL(@"STORIES_STORY_AUTO_SAVE_FILTER_MODE_USERS_SO_EVERY_STORY_WATCH_SAVED_EXCEPT_TEXT")
                            : MGL(@"STORIES_STORY_AUTO_SAVE_FILTER_MODE_SELECTED_USERS_SO_ONLY_STORIES_USERS_LIST_TEXT");
        self.emptyTitle = MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_NO_USERS_YET_TEXT");
        self.emptySubtitle = allUsers
                                 ? MGL(@"STORIES_STORY_AUTO_SAVE_ADD_USERS_WHOSE_STORIES_SHOULD_NEVER_AUTO_SAVED_TEXT")
                                 : MGL(@"STORIES_STORY_AUTO_SAVE_ADD_USERS_WHOSE_STORIES_SHOULD_SAVED_AUTOMATICALLY_WATCH_TEXT");
    }
    return self;
}

- (NSString *)removalDisplayNameForEntry:(NSDictionary *)entry {
    NSString *username = MGStringFromValue(entry[@"username"]);
    return username.length > 0 ? [@"@" stringByAppendingString:username] : nil;
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in MGStoryAutoSaveUserList()) {
        NSString *username = entry[@"username"];
        NSString *pk = [entry[@"pk"] isKindOfClass:[NSString class]] ? entry[@"pk"] : nil;
        NSString *fullName = entry[@"fullName"];
        NSString *profilePicUrl = entry[@"profilePicUrl"];
        if (profilePicUrl.length == 0 && pk.length > 0)
            profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);

        MGUserListItem *item = [MGUserListItem new];
        item.pk = pk;
        item.title = username.length ? [@"@" stringByAppendingString:username] : MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
        item.subtitle = fullName.length ? fullName : nil;
        item.avatarURLString = profilePicUrl;
        item.representedObject = entry;
        [items addObject:item];
    }
    return items;
}

- (void)presentError:(NSString *)message {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_UNABLE_ADD_USER_TEXT")
                                                message:message
                                                actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleCancel handler:nil] ]];
}

- (void)didTapAdd {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentTextInputAlertFromViewController:self
                                                           title:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADD_USER_TEXT")
                                                         message:MGL(@"STORIES_STORY_AUTO_SAVE_ENTER_INSTAGRAM_USERNAME_WHOSE_STORIES_SHOULD_AUTO_SAVED_TEXT")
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
    NSString *username = [MGUtils usernameFromUserInput:rawUsername];
    if (username.length == 0) {
        [self presentError:MGL(@"NETWORK_INSTAGRAM_API_INVALID_USERNAME_TEXT")];
        return;
    }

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
                                      NSString *resolvedUsername = MGStringFromValue(user[@"username"]) ?: username;
                                      NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @"";
                                      NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);

                                      NSString *message = fullName.length > 0
                                                              ? [NSString stringWithFormat:@"@%@ (%@)", resolvedUsername, fullName]
                                                              : [@"@" stringByAppendingString:resolvedUsername];

                                      [MGIGAlertPresenter presentAlertFromViewController:strongSelf
                                                                                    title:MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_STORIES_QUESTION")
                                                                                  message:message
                                                                                  actions:@[
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                  style:MGIGAlertActionStyleCancel
                                                                                                                handler:nil],
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                                                  style:MGIGAlertActionStyleDefault
                                                                                                                handler:^{
                                                                                                                    [strongSelf addResolvedUserPK:pk username:resolvedUsername fullName:fullName profilePicUrl:profilePicUrl];
                                                                                                                }],
                                                                                  ]];
                                   }];
}

- (void)addResolvedUserPK:(NSString *)pk username:(NSString *)username fullName:(NSString *)fullName profilePicUrl:(NSString *)profilePicUrl {
    if (MGStoryAutoSaveListContainsUser(pk))
        return;
    MGStoryToggleAutoSaveForPK(pk, username, fullName, profilePicUrl);
    MGNotify(kMGNotificationStoryAutoSaveUserRule,
              [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADDED_VALUE_FORMAT"), username],
              MGStoryAutoSaveListTitle(),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end

UIViewController *MGStoryAutoSaveListViewController(void) {
    return [[MGStoryAutoSaveUsersViewController alloc] init];
}

NSString *MGStoryAutoSaveSettingsSummary(void) {
    return MGAutoSaveFilterSummary(MGStoryAutoSaveFilterConfig());
}
