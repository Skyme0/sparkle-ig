#import "../../InstagramHeaders.h"
#import "../../Utils.h"

FOUNDATION_EXPORT BOOL MGProfileSuggestionsShouldDropChainingModel(id header, id model);

static inline BOOL MGHideFeedSuggestedUsers(void) {
    return [MGUtils getBoolPref:@"general_hide_suggested_users_feed"];
}

static inline BOOL MGHideProfileSuggestedUsers(void) {
    return [MGUtils getBoolPref:@"general_hide_suggested_users_profile"];
}

static inline BOOL MGHideActivitySuggestedUsers(void) {
    return [MGUtils getBoolPref:@"general_hide_suggested_users_activity"];
}

static inline BOOL MGHideFollowListSuggestedUsers(void) {
    return [MGUtils getBoolPref:@"general_hide_suggested_users_follow_lists"];
}

static inline BOOL MGHideSubscriptionSuggestedUsers(void) {
    return [MGUtils getBoolPref:@"general_hide_suggested_users_subscriptions"];
}

%group MGNoSuggestedUsersHooks

// "Welcome to instagram" suggested users in feed
%hook IGSuggestedUnitViewModel
- (id)initWithAYMFModel:(id)arg1 headerViewModel:(id)arg2 {
    if (MGHideFeedSuggestedUsers()) {
        MGLog(@"General", @"[MartyGram] Hiding suggested users: main feed welcome section");

        return nil;
    }

    return %orig;
}
%end

%hook IGSuggestionsUnitViewModel
- (id)initWithAYMFModel:(id)arg1 headerViewModel:(id)arg2 {
    if (MGHideFeedSuggestedUsers()) {
        MGLog(@"General", @"[MartyGram] Hiding suggested users: main feed welcome section");

        return nil;
    }

    return %orig;
}
%end

// Suggested users in profile header
%hook IGProfileHeaderView
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig();
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        if ([obj isKindOfClass:%c(IGProfileChainingModel)] && MGProfileSuggestionsShouldDropChainingModel(self, obj)) {
            MGLog(@"General", @"[MartyGram] Hiding suggested users: profile header");

            shouldHide = YES;
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

// Notifications/activity feed
%hook IGActivityFeedViewController
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig();
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Section header
        if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {
            // Suggested for you
            if ([[obj valueForKey:@"tag"] intValue] == 2) { // 2 == Suggested Users
                if (MGHideActivitySuggestedUsers()) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested users (header: activity feed)");

                    shouldHide = YES;
                }
            }
        }

        // Suggested user
        else if ([obj isKindOfClass:%c(IGDiscoverPeopleItemConfiguration)]) {
            if (MGHideActivitySuggestedUsers()) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: (user: activity feed)");

                shouldHide = YES;
            }
        }

        // "See all" button
        else if ([obj isKindOfClass:%c(IGSeeAllItemConfiguration)]) {
            if (MGHideActivitySuggestedUsers()) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: (see all: activity feed)");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

// Profile "following" and "followers" tabs
%hook IGFollowListViewController
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig(arg1);
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (IGStoryTrayViewModel *obj in originalObjs) {
        BOOL shouldHide = NO;

        if (MGHideFollowListSuggestedUsers()) {

            // Suggested user
            if ([obj isKindOfClass:%c(IGDiscoverPeopleItemConfiguration)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: follow list suggested user");

                shouldHide = YES;
            }

            // Section header
            else if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {

                // "Suggested for you" search results header
                if ([[obj valueForKey:@"labelTitle"] isEqualToString:@"Suggested for you"]) {
                    shouldHide = YES;
                }

            }

            // See all suggested users
            else if ([obj isKindOfClass:%c(IGSeeAllItemConfiguration)] && ((IGSeeAllItemConfiguration *)obj).destination == 4) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: follow list suggested user");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

%hook IGSegmentedTabControl
- (void)setSegments:(id)segments {
    NSArray *originalObjs = segments;
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (IGStoryTrayViewModel *obj in originalObjs) {
        BOOL shouldHide = NO;

        if (MGHideFollowListSuggestedUsers()) {
            if ([obj isKindOfClass:%c(IGFindUsersViewController)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: find users segmented tab");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return %orig([filteredObjs copy]);
}
%end

// Suggested subscriptions
%hook IGFanClubSuggestedUsersDataSource
- (id)initWithUserSession:(id)arg1 delegate:(id)arg2 {
    if (MGHideSubscriptionSuggestedUsers()) {
        return nil;
    }

    return %orig(arg1, arg2);
}
%end

// Follow request/discover section (accessed through notifications page)
// Demangled name: IGFriendingCenter.IGFriendingCenterViewController
%hook _TtC17IGFriendingCenter31IGFriendingCenterViewController
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig(arg1);
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (IGStoryTrayViewModel *obj in originalObjs) {
        BOOL shouldHide = NO;

        if (MGHideActivitySuggestedUsers()) {

            // Suggested user
            if ([obj isKindOfClass:%c(IGDiscoverPeopleItemConfiguration)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: follow list suggested user");

                shouldHide = YES;
            }

            // Section header
            else if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {

                // "Suggested for you" search results header
                if ([[obj valueForKey:@"labelTitle"] isEqualToString:@"Suggested for you"]) {
                    shouldHide = YES;
                }
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

%end

void MGInstallNoSuggestedUsersHooksIfEnabled(void) {
    if (!MGHideFeedSuggestedUsers() &&
        !MGHideProfileSuggestedUsers() &&
        !MGHideActivitySuggestedUsers() &&
        !MGHideFollowListSuggestedUsers() &&
        !MGHideSubscriptionSuggestedUsers()) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGNoSuggestedUsersHooks,
                       IGSuggestionsUnitViewModel = MGResolveIGClass(@"IGSuggestionsUnit.IGSuggestionsUnitViewModel", @"IGSuggestionsUnitViewModel"),
                       IGProfileHeaderView = MGResolveIGClass(@"IGProfileHeader.IGProfileHeaderView", @"IGProfileHeaderView"));
    });
}
