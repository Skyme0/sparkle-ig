#import "MGStrings.h"
#import "MGAutoSaveFilter.h"

#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../UI/MGNotificationCenter.h"

@implementation MGAutoSaveFilterConfig
@end

#pragma mark - Filter mode

NSString *MGAutoSaveFilterNormalizedUsername(NSString *username) {
    NSString *trimmed = [MGStringFromValue(username) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if ([trimmed hasPrefix:@"@"])
        trimmed = [trimmed substringFromIndex:1];
    return trimmed;
}

BOOL MGAutoSaveFilterEnabled(MGAutoSaveFilterConfig *config) {
    return [MGUtils getBoolPref:config.enabledKey];
}

BOOL MGAutoSaveFilterAllMode(MGAutoSaveFilterConfig *config) {
    if (config.allModeProvider)
        return config.allModeProvider();
    NSString *mode = [MGUtils getStringPref:config.filterModeKey];
    // Default "all": enabling auto-save should just work without curating a list first.
    return mode.length == 0 || [mode isEqualToString:@"all"];
}

NSString *MGAutoSaveFilterListTitle(MGAutoSaveFilterConfig *config) {
    if (config.listTitleProvider)
        return config.listTitleProvider();
    BOOL chats = config.subject == MGAutoSaveFilterSubjectChats;
    if (MGAutoSaveFilterAllMode(config))
        return chats ? MGL(@"AUTO_SAVE_FILTER_LIST_EXCLUDED_CHATS_TITLE") : MGL(@"AUTO_SAVE_FILTER_LIST_EXCLUDED_USERS_TITLE");
    return chats ? MGL(@"AUTO_SAVE_FILTER_LIST_SELECTED_CHATS_TITLE") : MGL(@"AUTO_SAVE_FILTER_LIST_SELECTED_USERS_TITLE");
}

NSString *MGAutoSaveFilterModeTitle(MGAutoSaveFilterSubject subject, BOOL allMode) {
    BOOL chats = subject == MGAutoSaveFilterSubjectChats;
    if (allMode)
        return chats ? MGL(@"AUTO_SAVE_FILTER_MODE_ALL_CHATS_TITLE") : MGL(@"AUTO_SAVE_FILTER_MODE_ALL_USERS_TITLE");
    return chats ? MGL(@"AUTO_SAVE_FILTER_MODE_SELECTED_CHATS_TITLE") : MGL(@"AUTO_SAVE_FILTER_MODE_SELECTED_USERS_TITLE");
}

static NSString *MGAutoSaveFilterActiveListKey(MGAutoSaveFilterConfig *config) {
    return MGAutoSaveFilterAllMode(config) ? config.excludedKey : config.includedKey;
}

#pragma mark - List storage

// A username identity is normalized on both write and read, so entries stay comparable
// no matter how they were typed in.
static BOOL MGAutoSaveFilterIdentityIsUsername(MGAutoSaveFilterConfig *config) {
    return [config.identityField isEqualToString:@"username"];
}

static NSString *MGAutoSaveFilterNormalizedIdentity(MGAutoSaveFilterConfig *config, NSString *identity) {
    return MGAutoSaveFilterIdentityIsUsername(config) ? MGAutoSaveFilterNormalizedUsername(identity)
                                                       : MGStringFromValue(identity);
}

static NSArray<NSDictionary *> *MGAutoSaveFilterEntriesFromRawValue(MGAutoSaveFilterConfig *config, id rawStored) {
    if (![rawStored isKindOfClass:[NSArray class]])
        return @[];

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seenIdentities = [NSMutableSet set];

    for (id value in (NSArray *)rawStored) {
        if (![value isKindOfClass:[NSDictionary class]])
            continue;
        NSDictionary *dict = (NSDictionary *)value;

        NSMutableDictionary *entry = [dict mutableCopy];
        // Normalize before the identity is read, so a username identity dedupes on its
        // normalized form.
        NSString *username = MGAutoSaveFilterNormalizedUsername(dict[@"username"]);
        if (username.length > 0)
            entry[@"username"] = username;

        NSString *identity = MGAutoSaveFilterNormalizedIdentity(config, entry[config.identityField]);
        if (identity.length == 0 || [seenIdentities containsObject:identity])
            continue;
        [seenIdentities addObject:identity];

        if (!entry[@"fullName"])
            entry[@"fullName"] = @"";
        [entries addObject:entry.copy];
    }
    return entries.copy;
}

static NSString *MGAutoSaveFilterResolvedListKey(MGAutoSaveFilterConfig *config, NSString *key) {
    if (!config.alwaysAccountScopedLists)
        return MGEffectivePreferenceKey(key);
    NSString *pk = [MGAccountManager preferenceNamespacePK];
    return pk.length > 0 ? [NSString stringWithFormat:@"u_%@_%@", pk, key] : nil;
}

NSArray<NSDictionary *> *MGAutoSaveFilterList(MGAutoSaveFilterConfig *config) {
    NSString *baseKey = MGAutoSaveFilterActiveListKey(config);
    if (!config.alwaysAccountScopedLists)
        return MGAutoSaveFilterEntriesFromRawValue(config, MGPreferenceObjectForKey(baseKey));
    NSString *resolvedKey = MGAutoSaveFilterResolvedListKey(config, baseKey);
    id raw = resolvedKey.length > 0 ? [NSUserDefaults.standardUserDefaults objectForKey:resolvedKey] : nil;
    return MGAutoSaveFilterEntriesFromRawValue(config, raw);
}

void MGAutoSaveFilterSetList(MGAutoSaveFilterConfig *config, NSArray<NSDictionary *> *entries) {
    NSArray *normalized = MGAutoSaveFilterEntriesFromRawValue(config, entries);
    NSString *baseKey = MGAutoSaveFilterActiveListKey(config);
    if (!config.alwaysAccountScopedLists) {
        MGPreferenceSetObject(normalized, baseKey);
        return;
    }
    NSString *resolvedKey = MGAutoSaveFilterResolvedListKey(config, baseKey);
    if (resolvedKey.length > 0)
        [NSUserDefaults.standardUserDefaults setObject:normalized forKey:resolvedKey];
}

BOOL MGAutoSaveFilterListContains(MGAutoSaveFilterConfig *config, NSString *identity) {
    NSString *needle = MGAutoSaveFilterNormalizedIdentity(config, identity);
    if (needle.length == 0)
        return NO;
    for (NSDictionary *entry in MGAutoSaveFilterList(config)) {
        NSString *value = MGStringFromValue(entry[config.identityField]);
        if (value.length > 0 && [needle isEqualToString:value])
            return YES;
    }
    return NO;
}

BOOL MGAutoSaveFilterApplies(MGAutoSaveFilterConfig *config, NSString *identity) {
    BOOL listed = MGAutoSaveFilterListContains(config, identity);
    // All -> the list excludes; Selected -> the list includes.
    return MGAutoSaveFilterAllMode(config) ? !listed : listed;
}

BOOL MGAutoSaveFilterToggleEntry(MGAutoSaveFilterConfig *config, NSDictionary *entry) {
    NSString *identity = MGAutoSaveFilterNormalizedIdentity(config, entry[config.identityField]);
    if (identity.length == 0)
        return NO;

    NSMutableArray<NSDictionary *> *entries = [MGAutoSaveFilterList(config) mutableCopy];
    for (NSInteger idx = 0; idx < (NSInteger)entries.count; idx++) {
        NSString *value = MGStringFromValue(entries[idx][config.identityField]);
        if (value.length > 0 && [identity isEqualToString:value]) {
            [entries removeObjectAtIndex:idx];
            MGAutoSaveFilterSetList(config, entries.copy);
            return NO;
        }
    }

    NSMutableDictionary *added = [entry mutableCopy];
    added[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);
    [entries addObject:added.copy];
    NSString *sortField = config.sortField;
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [MGStringFromValue(a[sortField]) localizedCaseInsensitiveCompare:MGStringFromValue(b[sortField])];
    }];
    MGAutoSaveFilterSetList(config, entries.copy);
    return YES;
}

void MGAutoSaveFilterRemoveIdentity(MGAutoSaveFilterConfig *config, NSString *identity) {
    NSString *needle = MGAutoSaveFilterNormalizedIdentity(config, identity);
    if (needle.length == 0)
        return;
    NSMutableArray<NSDictionary *> *entries = [MGAutoSaveFilterList(config) mutableCopy];
    for (NSUInteger idx = 0; idx < entries.count; idx++) {
        NSString *value = MGStringFromValue(entries[idx][config.identityField]);
        if (value.length > 0 && [needle isEqualToString:value]) {
            [entries removeObjectAtIndex:idx];
            break;
        }
    }
    MGAutoSaveFilterSetList(config, entries.copy);
}

NSString *MGAutoSaveFilterSummary(MGAutoSaveFilterConfig *config) {
    if (!MGAutoSaveFilterEnabled(config))
        return MGL(@"MENU_OFF");
    NSUInteger count = MGAutoSaveFilterList(config).count;
    if (MGAutoSaveFilterAllMode(config)) {
        return count == 0 ? MGAutoSaveFilterModeTitle(config.subject, YES)
                          : [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_FILTER_VALUE_EXCLUDED_FORMAT"), (unsigned long)count];
    }
    return count == 0 ? MGL(@"AUTO_SAVE_AUTO_SAVE_FILTER_NONE_SELECTED_TEXT") : [NSString stringWithFormat:MGL(@"AUTO_SAVE_AUTO_SAVE_FILTER_VALUE_SELECTED_FORMAT"), (unsigned long)count];
}

#pragma mark - List screen

static NSInteger MGAutoSaveFilterVisibleListCount = 0;

BOOL MGAutoSaveFilterListUIVisible(void) {
    return MGAutoSaveFilterVisibleListCount > 0;
}

@implementation MGAutoSaveFilterListViewController

- (instancetype)initWithConfig:(MGAutoSaveFilterConfig *)config {
    if ((self = [super init])) {
        _config = config;
        self.title = MGAutoSaveFilterListTitle(config);
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    MGAutoSaveFilterVisibleListCount++;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    MGAutoSaveFilterVisibleListCount = MAX(0, MGAutoSaveFilterVisibleListCount - 1);
}

- (NSString *)removalDisplayNameForEntry:(NSDictionary *)entry {
    return nil;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    if (count == 0)
        self.title = MGAutoSaveFilterListTitle(self.config);
    else if (MGAutoSaveFilterAllMode(self.config))
        self.title = MGLP(@"AUTO_SAVE_FILTER_LIST_EXCLUDED_COUNT", (NSInteger)count);
    else
        self.title = MGLP(@"AUTO_SAVE_FILTER_LIST_SELECTED_COUNT", (NSInteger)count);
}

- (void)didDeleteItem:(MGUserListItem *)item {
    NSDictionary *entry = item.representedObject;
    if (![entry isKindOfClass:[NSDictionary class]])
        return;
    NSString *identity = MGStringFromValue(entry[self.config.identityField]);
    if (identity.length == 0)
        return;

    MGAutoSaveFilterRemoveIdentity(self.config, identity);

    NSString *name = [self removalDisplayNameForEntry:entry];
    MGNotify(self.config.ruleNotificationIdentifier,
              name.length > 0 ? [NSString stringWithFormat:MGL(@"COMMON_REMOVED_VALUE_FORMAT"), name] : MGL(@"AUTO_SAVE_AUTO_SAVE_FILTER_REMOVED_ENTRY_TEXT"),
              MGAutoSaveFilterListTitle(self.config),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
}

@end
