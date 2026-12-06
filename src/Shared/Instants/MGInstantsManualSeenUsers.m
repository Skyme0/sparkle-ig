#import "MGStrings.h"
#import "MGInstantsManualSeenUsers.h"

#import "../../Features/Instants/InstantsManualSeen.h"
#import "../../Networking/MGInstagramAPI.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../AutoSave/MGAutoSaveFilter.h"
#import "../Messages/MGDirectUserResolver.h"
#import "../Privacy/MGProtectedAccounts.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGUserListViewController.h"

static NSString *const kMGInstantsManualSeenEnabledKey = @"instants_manual_seen";

#pragma mark - Filter

MGAutoSaveFilterConfig *MGInstantsManualSeenUsersConfig(void) {
    static MGAutoSaveFilterConfig *config = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        config = [MGAutoSaveFilterConfig new];
        config.enabledKey = kMGInstantsManualSeenEnabledKey;
        config.allModeProvider = ^BOOL {
            return [MGUtils getBoolPref:kMGInstantsManualSeenEnabledKey];
        };
        config.excludedKey = @"instants_manual_seen_excluded";
        config.includedKey = @"instants_manual_seen_included";
        config.identityField = @"pk";
        config.sortField = @"username";
        config.subject = MGAutoSaveFilterSubjectUsers;
        config.ruleNotificationIdentifier = kMGNotificationInstantsMarkSeen;
        // Excluded / Included, the wording the Stories and Messages manual-seen lists use,
        // rather than auto-save's Selected.
        config.listTitleProvider = ^NSString * {
            return [MGUtils getBoolPref:kMGInstantsManualSeenEnabledKey] ? MGL(@"INSTANTS_MANUAL_SEEN_LIST_EXCLUDED_TITLE")
                                                                            : MGL(@"INSTANTS_MANUAL_SEEN_LIST_INCLUDED_TITLE");
        };
    });
    return config;
}

BOOL MGInstantsManualSeenAllUsersMode(void) {
    return MGAutoSaveFilterAllMode(MGInstantsManualSeenUsersConfig());
}

NSUInteger MGInstantsManualSeenUserCount(void) {
    return MGAutoSaveFilterList(MGInstantsManualSeenUsersConfig()).count;
}

BOOL MGInstantsManualSeenCoversEveryone(void) {
    return MGInstantsManualSeenAllUsersMode() && MGInstantsManualSeenUserCount() == 0;
}

BOOL MGInstantsManualSeenAppliesToAuthorPK(NSString *authorPK) {
    // A protected account's Instants are always marked seen normally.
    if (MGIsProtectedPK(authorPK))
        return NO;
    return MGAutoSaveFilterApplies(MGInstantsManualSeenUsersConfig(), authorPK);
}

MGInstantsManualSeenAuthorTest MGInstantsManualSeenMakeAuthorTest(void) {
    BOOL allMode = MGInstantsManualSeenAllUsersMode();
    NSMutableSet<NSString *> *listed = [NSMutableSet set];
    for (NSDictionary *entry in MGAutoSaveFilterList(MGInstantsManualSeenUsersConfig())) {
        NSString *pk = MGStringFromValue(entry[@"pk"]);
        if (pk.length > 0)
            [listed addObject:pk];
    }
    return ^BOOL(NSString *authorPK) {
        if (MGIsProtectedPK(authorPK))
            return NO;
        BOOL isListed = authorPK.length > 0 && [listed containsObject:authorPK];
        return allMode ? !isListed : isListed;
    };
}

#pragma mark - Current-user rule (action menu)

static NSDictionary *MGInstantsManualSeenEntryForUsername(NSString *username) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return nil;
    for (NSDictionary *entry in MGAutoSaveFilterList(MGInstantsManualSeenUsersConfig())) {
        if ([MGAutoSaveFilterNormalizedUsername(entry[@"username"]) isEqualToString:normalized])
            return entry;
    }
    // An entry added before a rename still matches through the pk the announcements map to.
    NSString *pk = MGInstantsManualSeenAuthorPKForUsername(normalized);
    if (pk.length == 0)
        return nil;
    for (NSDictionary *entry in MGAutoSaveFilterList(MGInstantsManualSeenUsersConfig())) {
        if ([MGStringFromValue(entry[@"pk"]) isEqualToString:pk])
            return entry;
    }
    return nil;
}

BOOL MGInstantsManualSeenAppliesToUsername(NSString *username) {
    BOOL listed = MGInstantsManualSeenEntryForUsername(username) != nil;
    return MGInstantsManualSeenAllUsersMode() ? !listed : listed;
}

NSString *MGInstantsManualSeenActionTitleForUsername(NSString *username) {
    if (MGAutoSaveFilterNormalizedUsername(username).length == 0)
        return nil;
    return MGInstantsManualSeenAppliesToUsername(username) ? MGL(@"INSTANTS_ACTION_START_MARKING_SEEN_TITLE")
                                                            : MGL(@"INSTANTS_ACTION_STOP_MARKING_SEEN_TITLE");
}

NSString *MGInstantsManualSeenConfirmationMessageForUsername(NSString *username) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    if (normalized.length == 0)
        return nil;
    NSString *format = MGInstantsManualSeenAppliesToUsername(normalized)
                           ? MGL(@"INSTANTS_ACTION_START_MARKING_SEEN_CONFIRMATION_MESSAGE_FORMAT")
                           : MGL(@"INSTANTS_ACTION_STOP_MARKING_SEEN_CONFIRMATION_MESSAGE_FORMAT");
    return [NSString stringWithFormat:format, normalized];
}

static void MGInstantsManualSeenFinishToggle(NSString *username, BOOL heldBefore,
                                              void (^completion)(BOOL, NSString *, NSString *)) {
    NSString *title = heldBefore
                          ? [NSString stringWithFormat:MGL(@"INSTANTS_NOTIFICATION_MARKING_SEEN_ON_TITLE_FORMAT"), username]
                          : [NSString stringWithFormat:MGL(@"INSTANTS_NOTIFICATION_MARKING_SEEN_OFF_TITLE_FORMAT"), username];
    if (completion)
        completion(YES, title, MGInstantsManualSeenListTitle());
}

void MGInstantsToggleManualSeenForUsername(NSString *username, void (^completion)(BOOL, NSString *, NSString *)) {
    NSString *normalized = MGAutoSaveFilterNormalizedUsername(username);
    MGAutoSaveFilterConfig *config = MGInstantsManualSeenUsersConfig();
    if (normalized.length == 0) {
        if (completion)
            completion(NO, nil, nil);
        return;
    }
    BOOL heldBefore = MGInstantsManualSeenAppliesToUsername(normalized);

    NSDictionary *existing = MGInstantsManualSeenEntryForUsername(normalized);
    if (existing) {
        MGAutoSaveFilterRemoveIdentity(config, existing[@"pk"]);
        MGInstantsManualSeenFinishToggle(normalized, heldBefore, completion);
        return;
    }

    NSString *knownPK = MGInstantsManualSeenAuthorPKForUsername(normalized);
    if (knownPK.length > 0) {
        MGAutoSaveFilterToggleEntry(config, @{@"pk" : knownPK, @"username" : normalized});
        MGInstantsManualSeenFinishToggle(normalized, heldBefore, completion);
    }

    // The lookup fills in the avatar and full name, and is the only source of the pk when the
    // author never appeared in an announcement.
    [MGInstagramAPI resolveUserForUsername:normalized
                                 completion:^(NSDictionary *user, NSError *error) {
                                     dispatch_async(dispatch_get_main_queue(), ^{
                                         NSString *pk = [user isKindOfClass:NSDictionary.class] && !error
                                                            ? MGStringFromValue(user[@"pk"] ?: user[@"id"])
                                                            : nil;
                                         if (pk.length == 0) {
                                             if (knownPK.length == 0 && completion)
                                                 completion(NO, nil, nil);
                                             return;
                                         }
                                         NSMutableDictionary *entry = [@{@"pk" : pk, @"username" : normalized} mutableCopy];
                                         NSString *fullName = MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]);
                                         NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                         if (fullName.length > 0)
                                             entry[@"fullName"] = fullName;
                                         if (profilePicUrl.length > 0)
                                             entry[@"profilePicUrl"] = profilePicUrl;

                                         if (knownPK.length > 0) {
                                             // Already added above; enrich it in place unless the
                                             // user toggled it back off while this was in flight.
                                             if (!MGAutoSaveFilterListContains(config, knownPK))
                                                 return;
                                             MGAutoSaveFilterRemoveIdentity(config, knownPK);
                                             MGAutoSaveFilterToggleEntry(config, entry);
                                             return;
                                         }
                                         MGAutoSaveFilterToggleEntry(config, entry);
                                         MGInstantsManualSeenFinishToggle(normalized, heldBefore, completion);
                                     });
                                 }];
}

NSString *MGInstantsManualSeenListTitle(void) {
    return MGAutoSaveFilterListTitle(MGInstantsManualSeenUsersConfig());
}

#pragma mark - Users list

@interface MGInstantsManualSeenUsersViewController : MGAutoSaveFilterListViewController
@end

@implementation MGInstantsManualSeenUsersViewController

- (instancetype)init {
    if ((self = [super initWithConfig:MGInstantsManualSeenUsersConfig()])) {
        BOOL allUsers = MGInstantsManualSeenAllUsersMode();
        self.showsAddButton = YES;
        self.infoText = allUsers ? MGL(@"INSTANTS_MANUAL_SEEN_LIST_EXCLUDED_INFO")
                                 : MGL(@"INSTANTS_MANUAL_SEEN_LIST_INCLUDED_INFO");
        self.emptyTitle = MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_NO_USERS_YET_TEXT");
        self.emptySubtitle = allUsers ? MGL(@"INSTANTS_MANUAL_SEEN_LIST_EXCLUDED_EMPTY_SUBTITLE")
                                      : MGL(@"INSTANTS_MANUAL_SEEN_LIST_INCLUDED_EMPTY_SUBTITLE");
    }
    return self;
}

- (NSString *)removalDisplayNameForEntry:(NSDictionary *)entry {
    NSString *username = MGStringFromValue(entry[@"username"]);
    return username.length > 0 ? [@"@" stringByAppendingString:username] : nil;
}

// The base title is "<count> Selected"; keep the Excluded / Included title instead. The
// count is already on the settings row.
- (void)listDidUpdateItemCount:(NSUInteger)count {
    self.title = MGInstantsManualSeenListTitle();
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
                                                         message:MGL(@"INSTANTS_MANUAL_SEEN_LIST_ADD_USER_MESSAGE")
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

// The list keys on pk, which is what a snap's media PK carries, so a lookup that cannot
// produce one cannot produce a usable entry either.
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
                                      NSString *message = fullName.length > 0
                                                              ? [NSString stringWithFormat:@"@%@ (%@)", resolvedUsername, fullName]
                                                              : [@"@" stringByAppendingString:resolvedUsername];
                                      NSMutableDictionary *entry = [@{@"pk" : pk, @"username" : resolvedUsername, @"fullName" : fullName} mutableCopy];
                                      NSString *profilePicUrl = MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                      if (profilePicUrl.length > 0)
                                          entry[@"profilePicUrl"] = profilePicUrl;

                                      [MGIGAlertPresenter presentAlertFromViewController:strongSelf
                                                                                    title:MGL(@"INSTANTS_MANUAL_SEEN_LIST_ADD_CONFIRM_TITLE")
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
    if (MGAutoSaveFilterListContains(self.config, entry[@"pk"]))
        return;
    MGAutoSaveFilterToggleEntry(self.config, entry);
    MGNotify(kMGNotificationInstantsMarkSeen,
              [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_ADDED_VALUE_FORMAT"), username],
              MGInstantsManualSeenListTitle(),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end

UIViewController *MGInstantsManualSeenListViewController(void) {
    return [[MGInstantsManualSeenUsersViewController alloc] init];
}
