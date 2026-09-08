#import "../../Utils.h"
#import <objc/message.h>

static id MGValueForSelectorOrKey(id object, NSString *name) {
    if (!object || name.length == 0)
        return nil;

    SEL selector = NSSelectorFromString(name);
    if ([object respondsToSelector:selector]) {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    }

    @try {
        return [object valueForKey:name];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static Class MGFriendMapSectionControllerClass(void) {
    return NSClassFromString(@"_TtC24IGDirectNotesTrayUISwift43IGDirectNotesTrayFriendMapSectionController");
}

static BOOL MGShouldHideFriendsMapObject(id object) {
    if (![MGUtils getBoolPref:@"msgs_hide_friends_map"])
        return NO;

    NSString *className = NSStringFromClass([object class]);
    if ([className containsString:@"FriendMap"])
        return YES;

    // IG 436+ : the friend-map entry is an opaque IGDirectNotesTrayUserViewModel
    // (IGDevirtualizedValueObject), so the class name no longer says "FriendMap".
    // The notePk heuristic is kept as a fallback for builds that still expose it.
    id notePk = MGValueForSelectorOrKey(object, @"notePk");
    if ([notePk isKindOfClass:[NSString class]] &&
        ([notePk isEqualToString:@"friends_map"] || [notePk isEqualToString:@"friend_map"])) {
        return YES;
    }
    return NO;
}

static NSArray *MGFilterFriendsMapObjects(NSArray *originalObjs) {
    if (![originalObjs isKindOfClass:[NSArray class]])
        return originalObjs;

    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];
    for (id obj in originalObjs) {
        if (MGShouldHideFriendsMapObject(obj)) {
            MGLog(@"General", @"[MartyGram] Hiding friends map");
            continue;
        }
        [filteredObjs addObject:obj];
    }

    return [filteredObjs copy];
}

// Model-independent friend-map removal: IGListKit picks the section controller
// for each object via -listAdapter:sectionControllerForObject:. The friend-map
// entry is the object whose section controller is an
// IGDirectNotesTrayFriendMapSectionController — true regardless of the (now
// opaque) view-model's class or note PK. Filter those out of the objects array.
static NSArray *MGFilterFriendsMapObjectsForDataSource(id dataSource, id adapter, NSArray *originalObjs) {
    if (![MGUtils getBoolPref:@"msgs_hide_friends_map"])
        return originalObjs;
    if (![originalObjs isKindOfClass:[NSArray class]])
        return originalObjs;

    Class friendMapSection = MGFriendMapSectionControllerClass();
    SEL scSelector = @selector(listAdapter:sectionControllerForObject:);
    BOOL canResolveSection = friendMapSection && adapter &&
                             [dataSource respondsToSelector:scSelector];

    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];
    for (id obj in originalObjs) {
        if (MGShouldHideFriendsMapObject(obj)) {
            MGLog(@"General", @"[MartyGram] Hiding friends map");
            continue;
        }
        if (canResolveSection) {
            @try {
                id sectionController = ((id (*)(id, SEL, id, id))objc_msgSend)(dataSource, scSelector, adapter, obj);
                if ([sectionController isKindOfClass:friendMapSection]) {
                    MGLog(@"General", @"[MartyGram] Hiding friends map (section match)");
                    continue;
                }
            } @catch (__unused NSException *exception) {
            }
        }
        [filteredObjs addObject:obj];
    }

    return [filteredObjs copy];
}

%group MGHideFriendsMapHooks

%hook IGDirectNotesTrayRowCell
- (id)listAdapterObjects {
    return MGFilterFriendsMapObjects(%orig());
}
%end

%hook _TtC24IGDirectNotesTrayUISwift42IGDirectNotesTrayCellListAdapterDataSource
- (id)objectsForListAdapter:(id)adapter {
    return MGFilterFriendsMapObjectsForDataSource(self, adapter, %orig());
}
%end

%hook _TtC24IGDirectNotesTrayUISwift43IGDirectNotesTrayFriendMapSectionController
- (long long)numberOfItems {
    if ([MGUtils getBoolPref:@"msgs_hide_friends_map"]) {
        MGLog(@"General", @"[MartyGram] Hiding friends map section");
        return 0;
    }
    return %orig();
}
%end

%end

void MGInstallHideFriendsMapHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_hide_friends_map"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideFriendsMapHooks,
                       IGDirectNotesTrayRowCell = MGResolveIGClass(@"IGDirectNotesTrayUISwift.IGDirectNotesTrayRowCell", @"IGDirectNotesTrayRowCell"));
    });
}
