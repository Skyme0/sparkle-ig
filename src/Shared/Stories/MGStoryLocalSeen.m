#import "MGStoryLocalSeen.h"
#import "MGStoryContext.h"

#import "MGStrings.h"

#import "../../InstagramHeaders.h"
#import "../../Settings/MGSetting.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../Messages/MGDirectUserResolver.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGUserListViewController.h"
#import "../UI/MGNotificationCenter.h"

// Instagram keeps a story's seen state in three places, all behind the session's
// story seen state store: a per-media seen date, the reel's set of seen media ids,
// and the reel's latest seen media date. The last one decides the ring on every
// surface (tray, profile, feed header, DMs) and the story a reel opens on. Writing
// them the way Instagram's own mark does turns a story seen on this device without
// queueing a view receipt, because the receipt goes out through a separate upload
// path that only Instagram's mark feeds.
//
// Reset needs what each reel looked like before, so every reel touched here is
// recorded with its previous latest seen date and the media ids marked locally.
// Records are keyed by account: accounts on one device share reel pks, and each
// account has its own seen state store.

static NSString *const kMGStoryLocalSeenRecordsKey = @"stories_local_seen_reels";
static NSString *const kMGStoryLocalSeenPreviousDateKey = @"previousDate";
static NSString *const kMGStoryLocalSeenMediaIdsKey = @"mediaIds";
static NSString *const kMGStoryLocalSeenUpdatedKey = @"updatedAt";
static NSString *const kMGStoryLocalSeenOwnerPKKey = @"ownerPK";
static NSString *const kMGStoryLocalSeenUsernameKey = @"username";
// Stories expire after a day; a record outlives its stories by another day so a
// reel that was open across the boundary can still be reset.
static const NSTimeInterval kMGStoryLocalSeenRecordLifetime = 48 * 60 * 60;

BOOL MGStoryLocalSeenEnabled(void) {
    return MGStoryManualSeenEnabled() && [MGUtils getBoolPref:@"stories_manual_seen_keep_local"];
}

static id MGStoryLocalSeenObject(id target, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!target || ![target respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static NSString *MGStoryLocalSeenMediaID(id item) {
    id mediaID = MGStoryLocalSeenObject(item, @"mediaId");
    if ([mediaID isKindOfClass:NSString.class] && [mediaID length] > 0)
        return mediaID;
    id pk = MGStoryLocalSeenObject(item, @"pk");
    if ([pk isKindOfClass:NSNumber.class])
        pk = [pk stringValue];
    if (![pk isKindOfClass:NSString.class] || [pk length] == 0)
        return nil;
    // Story items answer pk as "<media id>_<owner pk>"; the seen state uses the media id.
    return [pk componentsSeparatedByString:@"_"].firstObject;
}

static NSString *MGStoryLocalSeenReelPK(id viewer, id sectionController) {
    NSString *reelPK = MGStoryLocalSeenObject(MGStoryLocalSeenObject(sectionController, @"viewModel"), @"reelPK");
    if (![reelPK isKindOfClass:NSString.class] || reelPK.length == 0)
        reelPK = MGStoryLocalSeenObject(MGStoryLocalSeenObject(viewer, @"currentViewModel"), @"reelPK");
    return [reelPK isKindOfClass:NSString.class] && reelPK.length > 0 ? reelPK : nil;
}

static IGStorySeenStateStore *MGStoryLocalSeenStore(id viewer) {
    id session = MGStoryLocalSeenObject(viewer, @"userSession") ?: [MGUtils activeUserSession];
    id store = MGStoryLocalSeenObject(session, @"storySeenStateStore");
    return [store isKindOfClass:NSClassFromString(@"IGStorySeenStateStore")] ? store : nil;
}

static IGStoryPogSeenStateStore *MGStoryLocalSeenPogStore(IGStorySeenStateStore *store) {
    id pogStore = store ? [MGUtils getIvarForObj:store name:"_pogSeenStateStore"] : nil;
    return [pogStore respondsToSelector:@selector(setLatestSeenMediaDateForceUpdate:forReelPK:)] ? pogStore : nil;
}

#pragma mark - Records

// A person's own story reel is keyed by their numeric pk. Highlights and the
// other collections the viewer plays ("highlight:<id>", "highlightRewind:<id>")
// always show a grey ring and stop collecting viewers after two days, so there
// is nothing to keep locally for them.
static BOOL MGStoryLocalSeenIsUserReel(NSString *reelPK) {
    if (reelPK.length == 0)
        return NO;
    return [reelPK rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
}

static NSString *MGStoryLocalSeenAccountPK(void) {
    return [MGUtils currentUserPK];
}

static NSString *MGStoryLocalSeenRecordKey(NSString *accountPK, NSString *reelPK) {
    return [NSString stringWithFormat:@"%@|%@", accountPK, reelPK];
}

// Stored outside the per-account preference namespace on purpose: the records are
// data, not a setting, and they are already scoped by account in their keys.
static NSMutableDictionary<NSString *, NSDictionary *> *MGStoryLocalSeenRecords(void) {
    NSDictionary *stored = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGStoryLocalSeenRecordsKey];
    NSMutableDictionary *records = [NSMutableDictionary dictionary];
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-kMGStoryLocalSeenRecordLifetime];
    [stored enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *record, BOOL *stop) {
        if (![key isKindOfClass:NSString.class] || ![record isKindOfClass:NSDictionary.class])
            return;
        // Drops highlight records written before they were skipped.
        NSRange separator = [key rangeOfString:@"|"];
        if (separator.location == NSNotFound || !MGStoryLocalSeenIsUserReel([key substringFromIndex:NSMaxRange(separator)]))
            return;
        NSDate *updatedAt = record[kMGStoryLocalSeenUpdatedKey];
        if ([updatedAt isKindOfClass:NSDate.class] && [updatedAt compare:cutoff] == NSOrderedAscending)
            return;
        records[key] = record;
    }];
    return records;
}

static void MGStoryLocalSeenSaveRecords(NSDictionary *records) {
    if (records.count > 0)
        [[NSUserDefaults standardUserDefaults] setObject:records forKey:kMGStoryLocalSeenRecordsKey];
    else
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kMGStoryLocalSeenRecordsKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGSettingAccessoryTextDidChangeNotification object:nil];
    });
}

#pragma mark - Marking

void MGStoryLocalSeenMarkItem(id viewer, id sectionController, id item) {
    NSString *accountPK = MGStoryLocalSeenAccountPK();
    NSString *reelPK = MGStoryLocalSeenReelPK(viewer, sectionController);
    if (reelPK && !MGStoryLocalSeenIsUserReel(reelPK))
        return;
    NSString *mediaID = MGStoryLocalSeenMediaID(item);
    IGStorySeenStateStore *store = MGStoryLocalSeenStore(viewer);
    IGStoryPogSeenStateStore *pogStore = MGStoryLocalSeenPogStore(store);
    id mediaStore = store ? [MGUtils getIvarForObj:store name:"_mediaSeenStateStore"] : nil;
    NSDate *takenAt = MGStoryLocalSeenObject(item, @"takenAtDate");
    if (accountPK.length == 0 || !reelPK || !mediaID || !pogStore || ![mediaStore respondsToSelector:@selector(setSeenMediaId:forReelPK:)] ||
        ![takenAt isKindOfClass:NSDate.class]) {
        MGLog(@"Stories", @"[MartyGram LocalSeen] Unable to mark locally reel=%@ media=%@ store=%@ pog=%@ mediaStore=%@", reelPK, mediaID, store, pogStore, mediaStore);
        return;
    }

    NSMutableDictionary *records = MGStoryLocalSeenRecords();
    NSString *recordKey = MGStoryLocalSeenRecordKey(accountPK, reelPK);
    NSMutableDictionary *record = [records[recordKey] mutableCopy];
    if (!record) {
        record = [NSMutableDictionary dictionary];
        NSDate *previousDate = [pogStore latestSeenMediaDateForReelPK:reelPK];
        if ([previousDate isKindOfClass:NSDate.class])
            record[kMGStoryLocalSeenPreviousDateKey] = previousDate;
    }
    // Who the stories belong to, for the list of locally seen stories.
    NSString *ownerPK = MGStoryUserPKFromMediaObject(item);
    NSString *username = MGUsernameFromMediaObject(item);
    if (ownerPK.length > 0)
        record[kMGStoryLocalSeenOwnerPKKey] = ownerPK;
    if (username.length > 0)
        record[kMGStoryLocalSeenUsernameKey] = username;
    NSMutableOrderedSet *mediaIDs = [NSMutableOrderedSet orderedSetWithArray:record[kMGStoryLocalSeenMediaIdsKey] ?: @[]];
    [mediaIDs addObject:mediaID];
    record[kMGStoryLocalSeenMediaIdsKey] = mediaIDs.array;
    record[kMGStoryLocalSeenUpdatedKey] = [NSDate date];
    records[recordKey] = record;

    // Same writes, in the same order, as Instagram's own mark. The latest seen date
    // only moves forward, so marking an older story does not unsee newer ones.
    @try {
        [store addSeenDateForStoryItem:item reelPK:reelPK];
        [pogStore setLatestSeenMediaDate:takenAt forReelPK:reelPK];
        [mediaStore setSeenMediaId:mediaID forReelPK:reelPK];
    } @catch (NSException *exception) {
        MGLog(@"Stories", @"[MartyGram LocalSeen] Marking reel=%@ media=%@ failed: %@", reelPK, mediaID, exception.reason);
        return;
    }
    MGStoryLocalSeenSaveRecords(records);
    MGLog(@"Stories", @"[MartyGram LocalSeen] Marked reel=%@ media=%@ locally", reelPK, mediaID);
}

void MGStoryLocalSeenNoteItemSent(id viewer, id sectionController, id item) {
    NSString *accountPK = MGStoryLocalSeenAccountPK();
    NSString *reelPK = MGStoryLocalSeenReelPK(viewer, sectionController);
    NSString *mediaID = MGStoryLocalSeenMediaID(item);
    if (accountPK.length == 0 || !reelPK || !mediaID)
        return;

    NSMutableDictionary *records = MGStoryLocalSeenRecords();
    NSString *recordKey = MGStoryLocalSeenRecordKey(accountPK, reelPK);
    NSMutableDictionary *record = [records[recordKey] mutableCopy];
    if (!record)
        return;

    // The owner now knows this story was seen, so Reset must not move the reel's
    // seen date back past it.
    NSMutableArray *mediaIDs = [record[kMGStoryLocalSeenMediaIdsKey] mutableCopy] ?: [NSMutableArray array];
    [mediaIDs removeObject:mediaID];
    NSDate *takenAt = MGStoryLocalSeenObject(item, @"takenAtDate");
    NSDate *previousDate = record[kMGStoryLocalSeenPreviousDateKey];
    if ([takenAt isKindOfClass:NSDate.class] && (!previousDate || [takenAt compare:previousDate] == NSOrderedDescending))
        record[kMGStoryLocalSeenPreviousDateKey] = takenAt;

    if (mediaIDs.count == 0) {
        [records removeObjectForKey:recordKey];
    } else {
        record[kMGStoryLocalSeenMediaIdsKey] = mediaIDs;
        record[kMGStoryLocalSeenUpdatedKey] = [NSDate date];
        records[recordKey] = record;
    }
    MGStoryLocalSeenSaveRecords(records);
}

#pragma mark - Reset

static NSArray<NSString *> *MGStoryLocalSeenRecordKeysForAccount(NSDictionary *records, NSString *accountPK) {
    if (accountPK.length == 0)
        return @[];
    NSString *prefix = [accountPK stringByAppendingString:@"|"];
    NSMutableArray *keys = [NSMutableArray array];
    for (NSString *key in records) {
        if ([key hasPrefix:prefix])
            [keys addObject:key];
    }
    return keys;
}

NSUInteger MGStoryLocalSeenUserCount(void) {
    return MGStoryLocalSeenRecordKeysForAccount(MGStoryLocalSeenRecords(), MGStoryLocalSeenAccountPK()).count;
}

// Puts the reels behind `keys` back the way they were before they were marked
// locally. Keys of another account are skipped, since only the current account's
// seen state store is reachable.
static void MGStoryLocalSeenResetRecordKeys(NSArray<NSString *> *keys) {
    NSString *accountPK = MGStoryLocalSeenAccountPK();
    IGStorySeenStateStore *store = MGStoryLocalSeenStore(nil);
    IGStoryPogSeenStateStore *pogStore = MGStoryLocalSeenPogStore(store);
    if (accountPK.length == 0 || !pogStore) {
        MGLog(@"Stories", @"[MartyGram LocalSeen] Unable to reset account=%@ store=%@", accountPK, store);
        return;
    }

    NSString *prefix = [accountPK stringByAppendingString:@"|"];
    NSMutableDictionary *records = MGStoryLocalSeenRecords();
    NSUInteger resetCount = 0;
    for (NSString *key in keys) {
        NSDictionary *record = records[key];
        if (!record || ![key hasPrefix:prefix])
            continue;
        NSString *reelPK = [key substringFromIndex:prefix.length];
        // A reel never seen before has no date; the distant past reads as unseen.
        NSDate *previousDate = record[kMGStoryLocalSeenPreviousDateKey] ?: [NSDate distantPast];
        NSArray *mediaIDs = record[kMGStoryLocalSeenMediaIdsKey] ?: @[];
        @try {
            // The forced update notifies every ring listener itself.
            [pogStore setLatestSeenMediaDateForceUpdate:previousDate forReelPK:reelPK];
            // Instagram's store subtracts these as a set; an array throws.
            [store removeSeenMediaIds:[NSSet setWithArray:mediaIDs] forReelPk:reelPK];
        } @catch (NSException *exception) {
            MGLog(@"Stories", @"[MartyGram LocalSeen] Resetting reel=%@ failed: %@", reelPK, exception.reason);
        }
        [records removeObjectForKey:key];
        resetCount++;
    }
    @try {
        [pogStore archive];
    } @catch (NSException *exception) {
        MGLog(@"Stories", @"[MartyGram LocalSeen] Saving the reset failed: %@", exception.reason);
    }
    MGStoryLocalSeenSaveRecords(records);
    MGLog(@"Stories", @"[MartyGram LocalSeen] Reset %lu reels", (unsigned long)resetCount);
}

#pragma mark - List

@interface MGStoryLocalSeenUsersViewController : MGUserListViewController
@property (nonatomic, strong) UIBarButtonItem *resetAllItem;
@end

@implementation MGStoryLocalSeenUsersViewController

- (instancetype)init {
    if ((self = [super init])) {
        self.title = MGL(@"STORIES_SEEN_RECEIPTS_LOCALLY_SEEN_TITLE");
        self.emptyTitle = MGL(@"STORIES_SEEN_RECEIPTS_LOCALLY_SEEN_EMPTY_TITLE");
        self.emptySubtitle = MGL(@"STORIES_SEEN_RECEIPTS_LOCALLY_SEEN_EMPTY_SUBTITLE");
        self.emptyIconName = @"empty";
    }
    return self;
}

- (NSArray<UIBarButtonItem *> *)additionalTrailingBarItems {
    self.resetAllItem = MGMediaChromeTopBarButtonItemWithTint(@"trash", self, @selector(mg_resetAllTapped), [MGUtils MGColor_InstagramDestructive],
                                                               MGL(@"STORIES_SEEN_RECEIPTS_RESET_LOCAL_SEEN_TITLE"));
    return @[ self.resetAllItem ];
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSDictionary *records = MGStoryLocalSeenRecords();
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSString *key in MGStoryLocalSeenRecordKeysForAccount(records, MGStoryLocalSeenAccountPK())) {
        NSDictionary *record = records[key];
        NSString *ownerPK = record[kMGStoryLocalSeenOwnerPKKey];
        NSString *username = record[kMGStoryLocalSeenUsernameKey];
        NSUInteger storyCount = [record[kMGStoryLocalSeenMediaIdsKey] count];

        MGUserListItem *item = [MGUserListItem new];
        item.pk = ownerPK;
        item.title = username.length ? [@"@" stringByAppendingString:username] : MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_UNKNOWN_USER_TEXT");
        item.subtitle = MGLP(@"STORIES_SEEN_RECEIPTS_LOCALLY_SEEN_STORY_COUNT", storyCount);
        item.avatarURLString = mgDirectUserResolverProfilePicURLStringForPK(ownerPK);
        item.representedObject = key;
        [items addObject:item];
    }
    return items;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    self.resetAllItem.enabled = count > 0;
}

// Swiping a person away makes just their stories unseen again.
- (void)didDeleteItem:(MGUserListItem *)item {
    if ([item.representedObject isKindOfClass:NSString.class])
        MGStoryLocalSeenResetRecordKeys(@[ item.representedObject ]);
    [self reloadItems];
}

- (void)mg_resetAllTapped {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"STORIES_SEEN_RECEIPTS_RESET_LOCAL_SEEN_TITLE")
                                                message:MGL(@"STORIES_SEEN_RECEIPTS_RESET_LOCAL_SEEN_CONFIRM")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL") style:MGIGAlertActionStyleCancel handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_RESET")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  MGStoryLocalSeenResetRecordKeys(MGStoryLocalSeenRecordKeysForAccount(MGStoryLocalSeenRecords(), MGStoryLocalSeenAccountPK()));
                                                                                  [weakSelf reloadItems];
                                                                                  MGNotify(kMGNotificationLocalSeenReset, MGL(@"STORIES_SEEN_RECEIPTS_LOCAL_SEEN_RESET_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

@end

UIViewController *MGStoryLocalSeenListViewController(void) {
    return [[MGStoryLocalSeenUsersViewController alloc] init];
}
