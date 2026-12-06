#import "MGStrings.h"
#import "MGInstantsAutoSave.h"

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
#import "../Privacy/MGProtectedAccounts.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGUserListViewController.h"

static NSString *const kMGInstantsAutoSaveEnabledKey = @"instants_auto_save";

#pragma mark - Filter

MGAutoSaveFilterConfig *MGInstantsAutoSaveFilterConfig(void) {
    static MGAutoSaveFilterConfig *config = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        config = [MGAutoSaveFilterConfig new];
        config.enabledKey = kMGInstantsAutoSaveEnabledKey;
        config.filterModeKey = @"instants_auto_save_filter_mode";
        config.excludedKey = @"instants_auto_save_excluded";
        config.includedKey = @"instants_auto_save_included";
        config.identityField = @"username";
        config.sortField = @"username";
        config.subject = MGAutoSaveFilterSubjectUsers;
        config.ruleNotificationIdentifier = kMGNotificationInstantsAutoSaveUserRule;
    });
    return config;
}

BOOL MGInstantsAutoSaveAllUsersMode(void) {
    return MGAutoSaveFilterAllMode(MGInstantsAutoSaveFilterConfig());
}

NSString *MGInstantsAutoSaveListTitle(void) {
    return MGAutoSaveFilterListTitle(MGInstantsAutoSaveFilterConfig());
}

BOOL MGInstantsAutoSaveAppliesToUsername(NSString *username) {
    // A protected account's Instants are never auto-saved, in list or all-users mode.
    if (MGIsProtectedUsername(MGAutoSaveFilterNormalizedUsername(username)))
        return NO;
    return MGAutoSaveFilterApplies(MGInstantsAutoSaveFilterConfig(), username);
}

NSString *MGInstantsAutoSaveSettingsSummary(void) {
    return MGAutoSaveFilterSummary(MGInstantsAutoSaveFilterConfig());
}

#pragma mark - Current-user rule (action menu)

static NSMutableSet<NSString *> *MGInstantsAutoSaveSessionKeys(void);

/// Fills in the pk, full name, and avatar for an entry that was added with only a
/// username, so a rule added from the viewer ends up looking like one added from
/// Settings. Fire-and-forget: the entry is already valid without any of this, so a
/// failed or slow lookup costs nothing but a plainer-looking row.
static void MGInstantsAutoSaveEnrichEntryForUsername(NSString *username) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return;

    MGAutoSaveFilterConfig *config = MGInstantsAutoSaveFilterConfig();
    for (NSDictionary *entry in MGAutoSaveFilterList(config)) {
        if ([MGAutoSaveFilterNormalizedUsername(entry[@"username"]) isEqualToString:normalized]) {
            // Already enriched (added from Settings, or a repeat toggle).
            if (MGStringFromValue(entry[@"pk"]).length > 0)
                return;
            break;
        }
    }

    [MGInstagramAPI resolveUserForUsername:normalized
                                 completion:^(NSDictionary *user, NSError *error) {
                                     if (![user isKindOfClass:[NSDictionary class]] || error)
                                         return;
                                     NSString *pk = MGStringFromValue(user[@"pk"] ?: user[@"id"]);
                                     NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]);
                                     NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                     if (pk.length == 0 && fullName.length == 0 && profilePicUrl.length == 0)
                                         return;

                                     dispatch_async(dispatch_get_main_queue(), ^{
                                         // Re-read rather than capture: the user may have
                                         // toggled the rule off, or switched Filter Mode to
                                         // the other list, while the lookup was in flight.
                                         NSArray<NSDictionary *> *current = MGAutoSaveFilterList(config);
                                         NSMutableArray<NSDictionary *> *updated = [NSMutableArray arrayWithCapacity:current.count];
                                         BOOL changed = NO;
                                         for (NSDictionary *entry in current) {
                                             if (!changed && [MGAutoSaveFilterNormalizedUsername(entry[@"username"]) isEqualToString:normalized]) {
                                                 NSMutableDictionary *enriched = [entry mutableCopy];
                                                 if (pk.length > 0)
                                                     enriched[@"pk"] = pk;
                                                 if (fullName.length > 0)
                                                     enriched[@"fullName"] = fullName;
                                                 if (profilePicUrl.length > 0)
                                                     enriched[@"profilePicUrl"] = profilePicUrl;
                                                 [updated addObject:enriched.copy];
                                                 changed = YES;
                                                 continue;
                                             }
                                             [updated addObject:entry];
                                         }
                                         if (changed)
                                             MGAutoSaveFilterSetList(config, updated);
                                     });
                                 }];
}

// The menu action reads as "does auto-save currently apply to this user?", which in
// All Users mode means removing them from the exclusion list and in Selected Users
// mode means adding them to the inclusion list. Both are the same toggle underneath.
NSString *MGInstantsAutoSaveActionTitleForUsername(NSString *username) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return nil;
    return MGInstantsAutoSaveAppliesToUsername(normalized) ? MGL(@"INSTANTS_ACTION_STOP_AUTO_SAVING_TITLE") : MGL(@"INSTANTS_ACTION_START_AUTO_SAVING_TITLE");
}

NSString *MGInstantsAutoSaveConfirmationTitleForUsername(NSString *username) {
    return MGInstantsAutoSaveActionTitleForUsername(username);
}

NSString *MGInstantsAutoSaveConfirmationMessageForUsername(NSString *username) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return nil;
    return MGInstantsAutoSaveAppliesToUsername(normalized)
               ? [NSString stringWithFormat:MGL(@"INSTANTS_ACTION_STOP_CONFIRMATION_MESSAGE_FORMAT"), normalized]
               : [NSString stringWithFormat:MGL(@"INSTANTS_ACTION_START_CONFIRMATION_MESSAGE_FORMAT"), normalized];
}

BOOL MGInstantsToggleAutoSaveForUsername(NSString *username,
                                          NSString **notificationTitle,
                                          NSString **notificationSubtitle) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return NO;

    BOOL appliedBefore = MGInstantsAutoSaveAppliesToUsername(normalized);
    // An instant resolved from the view carries no author pk, so only the username is
    // known at this point. The entry is stored immediately on that alone -- the list
    // keys on username, so it is already complete as a rule -- and the pk, full name,
    // and avatar are filled in afterwards without blocking the toggle.
    BOOL listed = MGAutoSaveFilterToggleEntry(MGInstantsAutoSaveFilterConfig(), @{@"username" : normalized});
    if (listed)
        MGInstantsAutoSaveEnrichEntryForUsername(normalized);

    // Users who just started auto-saving shouldn't have to tap forward to get the
    // instant they're looking at. The snap itself is re-considered by the caller,
    // which owns the view; all this can do is drop the "already seen" memos so the
    // next pass isn't short-circuited.
    if (!appliedBefore)
        [MGInstantsAutoSaveSessionKeys() removeAllObjects];

    if (notificationTitle) {
        *notificationTitle = appliedBefore
                                 ? [NSString stringWithFormat:MGL(@"INSTANTS_NOTIFICATION_AUTO_SAVE_OFF_TITLE_FORMAT"), normalized]
                                 : [NSString stringWithFormat:MGL(@"INSTANTS_NOTIFICATION_AUTO_SAVE_ON_TITLE_FORMAT"), normalized];
    }
    if (notificationSubtitle)
        *notificationSubtitle = MGInstantsAutoSaveListTitle();
    return YES;
}

#pragma mark - Auto-saver

// Snap keys already handled this viewer session -- both saved snaps and snaps rejected
// by the filter, so a rejected snap costs one list lookup rather than one per pass.
static NSMutableSet<NSString *> *MGInstantsAutoSaveSessionKeys(void) {
    static NSMutableSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = [NSMutableSet set];
    });
    return keys;
}

void MGInstantsAutoSaveViewerSessionDidEnd(void) {
    [MGInstantsAutoSaveSessionKeys() removeAllObjects];
}

// Keys are usually 700-character CDN URLs; logs get the tail, which is enough to tell
// two snaps apart.
static NSString *MGInstantsAutoSaveLoggableKey(NSString *key) {
    if (key.length <= 24)
        return key ?: @"(none)";
    return [NSString stringWithFormat:@"…%@", [key substringFromIndex:key.length - 24]];
}

void MGInstantsAutoSaveConsiderSnap(id snap, NSString *username, NSString *snapKey) {
    if (!snap)
        return;
    if (![MGUtils getBoolPref:kMGInstantsAutoSaveEnabledKey])
        return;

    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return;

    if (snapKey.length == 0)
        return;

    NSMutableSet<NSString *> *sessionKeys = MGInstantsAutoSaveSessionKeys();
    if ([sessionKeys containsObject:snapKey])
        return;

    if (!MGInstantsAutoSaveAppliesToUsername(normalized)) {
        [sessionKeys addObject:snapKey];
        return;
    }

    // Claim the snap before any async work so a later pass over the same snap can't
    // queue a second download for it.
    [sessionKeys addObject:snapKey];

    NSURL *photoURL = nil;
    NSURL *videoURL = nil;
    MGGallerySaveMetadata *metadata = nil;
    if (!MGResolveGalleryDownloadForMedia(snap, MGActionButtonSourceInstants, normalized,
                                           &photoURL, &videoURL, &metadata)) {
        MGLog(@"Instants", @"[MartyGram AutoSave] No downloadable media for snap=%@ user=@%@", MGInstantsAutoSaveLoggableKey(snapKey), normalized);
        return;
    }

    // Durable guard: the session set only covers this viewer session.
    MGGalleryMediaType mediaType = videoURL ? MGGalleryMediaTypeVideo : MGGalleryMediaTypeImage;
    MGDownloadDestination destination = MGAutoSaveDestination();
    if ([MGDownloadDuplicatePolicy destinationContainsMediaForMetadata:metadata
                                                              mediaType:mediaType
                                                            destination:destination]) {
        MGLog(@"Instants", @"[MartyGram AutoSave] Already in %@, skipping snap=%@ user=@%@",
               MGDownloadDestinationDisplayName(destination), MGInstantsAutoSaveLoggableKey(snapKey), normalized);
        return;
    }

    MGLog(@"Instants", @"[MartyGram AutoSave] Saving instant snap=%@ user=@%@ video=%d", MGInstantsAutoSaveLoggableKey(snapKey), normalized, videoURL != nil);
    if (!MGAutoSaveSubmitMedia(snap, MGActionButtonSourceInstants, normalized, kMGNotificationInstantsAutoSave)) {
        // Nothing was queued, so let the snap be retried while it's still displayed.
        [sessionKeys removeObject:snapKey];
        MGLog(@"Instants", @"[MartyGram AutoSave] Failed to submit snap=%@ user=@%@", MGInstantsAutoSaveLoggableKey(snapKey), normalized);
    }
}

#pragma mark - Auto-save users list

@interface MGInstantsAutoSaveUsersViewController : MGAutoSaveFilterListViewController
@end

@implementation MGInstantsAutoSaveUsersViewController

- (instancetype)init {
    if ((self = [super initWithConfig:MGInstantsAutoSaveFilterConfig()])) {
        BOOL allUsers = MGInstantsAutoSaveAllUsersMode();
        self.showsAddButton = YES;
        self.infoText = allUsers
                            ? MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_FILTER_MODE_USERS_SO_EVERY_INSTANT_OPEN_SAVED_EXCEPT_TEXT")
                            : MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_FILTER_MODE_SELECTED_USERS_SO_ONLY_INSTANTS_USERS_LIST_TEXT");
        self.emptyTitle = MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_NO_USERS_YET_TEXT");
        self.emptySubtitle = allUsers
                                 ? MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADD_USERS_WHOSE_INSTANTS_SHOULD_NEVER_AUTO_SAVED_HERE_TEXT")
                                 : MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADD_USERS_WHOSE_INSTANTS_SHOULD_SAVED_AUTOMATICALLY_OPEN_HERE_TEXT");
    }
    return self;
}

- (NSString *)removalDisplayNameForEntry:(NSDictionary *)entry {
    NSString *username = MGStringFromValue(entry[@"username"]);
    return username.length > 0 ? [@"@" stringByAppendingString:username] : nil;
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in MGAutoSaveFilterList(self.config)) {
        NSString *username = MGStringFromValue(entry[@"username"]);
        NSString *pk = MGStringFromValue(entry[@"pk"]);
        NSString *fullName = MGStringFromValue(entry[@"fullName"]);
        NSString *profilePicUrl = MGStringFromValue(entry[@"profilePicUrl"]);
        if (profilePicUrl.length == 0 && pk.length > 0)
            profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);

        MGUserListItem *item = [MGUserListItem new];
        item.pk = pk;
        item.title = username.length > 0 ? [@"@" stringByAppendingString:username] : MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
        item.subtitle = fullName.length > 0 ? fullName : nil;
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
                                                         message:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ENTER_INSTAGRAM_USERNAME_WHOSE_INSTANTS_SHOULD_AUTO_SAVED_TEXT")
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

// The list keys on username, so the lookup is only for the avatar, full name, and to
// catch typos -- a failed lookup still leaves a usable entry.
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

                                      NSString *resolvedUsername = MGStringFromValue(user[@"username"]) ?: username;
                                      NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @"";
                                      NSString *message = fullName.length > 0
                                                              ? [NSString stringWithFormat:@"@%@ (%@)", resolvedUsername, fullName]
                                                              : [@"@" stringByAppendingString:resolvedUsername];
                                      NSMutableDictionary *entry = [@{@"username" : resolvedUsername, @"fullName" : fullName} mutableCopy];
                                      NSString *pk = MGStringFromValue(user[@"pk"] ?: user[@"id"]);
                                      if (pk.length > 0)
                                          entry[@"pk"] = pk;
                                      NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                      if (profilePicUrl.length > 0)
                                          entry[@"profilePicUrl"] = profilePicUrl;

                                      [MGIGAlertPresenter presentAlertFromViewController:strongSelf
                                                                                    title:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_AUTO_SAVE_INSTANTS_QUESTION")
                                                                                  message:message
                                                                                  actions:@[
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                  style:MGIGAlertActionStyleCancel
                                                                                                                handler:nil],
                                                                                      [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                                                  style:MGIGAlertActionStyleDefault
                                                                                                                handler:^{
                                                                                                                    [strongSelf addResolvedEntry:entry.copy username:resolvedUsername];
                                                                                                                }],
                                                                                  ]];
                                  }];
}

- (void)addResolvedEntry:(NSDictionary *)entry username:(NSString *)username {
    if (MGAutoSaveFilterListContains(self.config, username))
        return;
    MGAutoSaveFilterToggleEntry(self.config, entry);
    MGNotify(kMGNotificationInstantsAutoSaveUserRule,
              [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADDED_VALUE_FORMAT"), username],
              MGInstantsAutoSaveListTitle(),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end

UIViewController *MGInstantsAutoSaveListViewController(void) {
    return [[MGInstantsAutoSaveUsersViewController alloc] init];
}
