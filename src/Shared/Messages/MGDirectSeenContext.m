#import "MGStrings.h"
#import "MGDirectSeenContext.h"

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../AssetUtils.h"
#import "../../Networking/MGInstagramAPI.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Shared/UI/MGMediaChrome.h"
#import "../../Shared/UI/MGUserListViewController.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../Privacy/MGProtectedAccounts.h"
#import "MGDirectUserResolver.h"

@implementation MGDirectThreadContext
- (instancetype)init {
    if ((self = [super init])) {
        _users = @[];
    }
    return self;
}
@end

static MGDirectThreadContext *MGDirectActiveContext;
static NSArray<NSDictionary *> *MGDirectManualSeenThreadsCache;
static NSSet<NSString *> *MGDirectManualSeenThreadIdsCache;
// Effective defaults key the caches were built from; when the current mode or
// account produces a different key, the caches are rebuilt.
static NSString *MGDirectManualSeenCachedKey;
BOOL MGDirectSeenDebugPrintEnabled = NO;

static id MGDirectKVCObject(id target, NSString *key) {
    if (!target || key.length == 0)
        return nil;
    @try {
        return [target valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id MGDirectObjectForSelector(id target, NSString *selectorName) {
    if (!target || selectorName.length == 0)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    NSMethodSignature *sig = [target methodSignatureForSelector:selector];
    if (!sig)
        return nil;

    const char *returnType = [sig methodReturnType];
    if (returnType == NULL)
        return nil;

    if (strcmp(returnType, "@") == 0) {
        return ((id (*)(id, SEL))objc_msgSend)(target, selector);
    }

    if (strcmp(returnType, "c") == 0 || strcmp(returnType, "B") == 0) {
        BOOL val = ((BOOL (*)(id, SEL))objc_msgSend)(target, selector);
        return @(val);
    }
    if (strcmp(returnType, "i") == 0 || strcmp(returnType, "I") == 0 ||
        strcmp(returnType, "s") == 0 || strcmp(returnType, "S") == 0) {
        int val = ((int (*)(id, SEL))objc_msgSend)(target, selector);
        return @(val);
    }
    if (strcmp(returnType, "l") == 0 || strcmp(returnType, "L") == 0 ||
        strcmp(returnType, "q") == 0 || strcmp(returnType, "Q") == 0) {
        long long val = ((long long (*)(id, SEL))objc_msgSend)(target, selector);
        return @(val);
    }
    if (strcmp(returnType, "f") == 0) {
        float val = ((float (*)(id, SEL))objc_msgSend)(target, selector);
        return @(val);
    }
    if (strcmp(returnType, "d") == 0) {
        double val = ((double (*)(id, SEL))objc_msgSend)(target, selector);
        return @(val);
    }

    return nil;
}

static NSString *MGDirectStringFromValue(id value) {
    if (!value || value == (id)kCFNull)
        return nil;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *string = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return string.length > 0 ? string : nil;
    }
    if ([value respondsToSelector:@selector(stringValue)]) {
        NSString *string = [[value stringValue] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return string.length > 0 ? string : nil;
    }
    NSString *description = [[value description] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return description.length > 0 ? description : nil;
}

static NSString *MGDirectFirstStringForSelectors(id target, NSArray<NSString *> *selectors) {
    for (NSString *selectorName in selectors) {
        NSString *value = MGDirectStringFromValue(MGDirectObjectForSelector(target, selectorName));
        if (value.length == 0)
            value = MGDirectStringFromValue(MGDirectKVCObject(target, selectorName));
        if (value.length > 0)
            return value;
    }
    return nil;
}

static NSString *MGDirectThreadIdDirectlyFromObject(id object) {
    if (!object)
        return nil;
    NSString *threadId = MGDirectFirstStringForSelectors(object, @[ @"threadId", @"threadID", @"thread_id", @"threadIdV2ForInboxPaging" ]);
    if (threadId.length == 0 && [object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)object;
        threadId = MGDirectStringFromValue(dict[@"threadId"] ?: dict[@"thread_id"]);
    }
    return threadId;
}

static NSNumber *MGDirectFirstNumberForSelectors(id target, NSArray<NSString *> *selectors) {
    for (NSString *selectorName in selectors) {
        id value = MGDirectObjectForSelector(target, selectorName);
        if (!value)
            value = MGDirectKVCObject(target, selectorName);
        if ([value respondsToSelector:@selector(boolValue)])
            return @([value boolValue]);
    }
    return nil;
}

static NSArray *MGDirectArrayFromCollection(id collection) {
    if (!collection ||
        [collection isKindOfClass:[NSString class]] ||
        [collection isKindOfClass:[NSDictionary class]] ||
        [collection isKindOfClass:[NSURL class]]) {
        return nil;
    }
    if ([collection isKindOfClass:[NSArray class]])
        return collection;
    if ([collection isKindOfClass:[NSOrderedSet class]])
        return [(NSOrderedSet *)collection array];
    if ([collection isKindOfClass:[NSSet class]])
        return [(NSSet *)collection allObjects];
    if ([collection conformsToProtocol:@protocol(NSFastEnumeration)]) {
        NSMutableArray *array = [NSMutableArray array];
        for (id item in collection)
            [array addObject:item];
        return array;
    }
    return nil;
}

static NSArray<NSDictionary *> *MGDirectUsersFromObject(id object) {
    NSMutableArray<NSDictionary *> *users = [NSMutableArray array];
    NSArray<NSString *> *selectors = @[
        @"users",
        @"threadUsers",
        @"recentlyActiveUsers",
        @"participants",
        @"recipientUsers"
    ];

    for (NSString *selectorName in selectors) {
        id collection = MGDirectObjectForSelector(object, selectorName);
        if (!collection)
            collection = MGDirectKVCObject(object, selectorName);
        NSArray *rawUsers = MGDirectArrayFromCollection(collection);
        if (rawUsers.count == 0)
            continue;

        for (id user in rawUsers) {
            NSString *pk = MGDirectFirstStringForSelectors(user, @[ @"pk", @"userId", @"userID", @"id" ]);
            NSString *username = MGDirectFirstStringForSelectors(user, @[ @"username", @"userName" ]);
            NSString *fullName = MGDirectFirstStringForSelectors(user, @[ @"fullName", @"full_name", @"name" ]);
            NSMutableDictionary *entry = [NSMutableDictionary dictionary];
            if (pk.length > 0)
                entry[@"pk"] = pk;
            if (username.length > 0)
                entry[@"username"] = username;
            if (fullName.length > 0)
                entry[@"fullName"] = fullName;
            NSString *profilePicUrl = mgDirectUserResolverProfilePicURLStringFromUser(user);
            if (profilePicUrl.length > 0)
                entry[@"profilePicUrl"] = profilePicUrl;
            if (entry.count > 0)
                [users addObject:entry];
        }

        if (users.count > 0)
            break;
    }

    return users.copy;
}

static NSString *MGDirectGroupCustomNameFromTarget(id target) {
    if (!target)
        return nil;
    id groupMetadata = MGDirectObjectForSelector(target, @"groupMetadata")
                           ?: MGDirectKVCObject(target, @"groupMetadata")
                           ?: [MGUtils getIvarForObj:target name:"_groupMetadata"];
    if (!groupMetadata)
        return nil;
    NSString *customName = MGDirectFirstStringForSelectors(groupMetadata, @[ @"customName" ]);
    if (customName.length == 0)
        customName = MGDirectStringFromValue([MGUtils getIvarForObj:groupMetadata name:"_customName"]);
    return customName;
}

// Pulls the group's custom photo URL from a thread / metadata object via
// groupMetadata → groupPhotoIdentifier → groupImageSpecifier → remoteImageURL.
// `target` may be the thread, its provider, or the thread metadata itself.
static NSString *MGDirectGroupPhotoURLFromTarget(id target) {
    if (!target)
        return nil;
    @try {
        id groupMeta = MGDirectObjectForSelector(target, @"groupMetadata") ?: target;
        id photoId = MGDirectObjectForSelector(groupMeta, @"groupPhotoIdentifier");
        if (!photoId)
            return nil;
        id specifier = MGDirectObjectForSelector(photoId, @"groupImageSpecifier");
        id remoteUrl = specifier ? MGDirectObjectForSelector(specifier, @"remoteImageURL") : nil;
        id url = remoteUrl ? MGDirectObjectForSelector(remoteUrl, @"url") : nil;
        if ([url isKindOfClass:[NSURL class]])
            return ((NSURL *)url).absoluteString;
        if ([url isKindOfClass:[NSString class]] && [(NSString *)url length])
            return url;
    } @catch (__unused id e) {
    }
    return nil;
}

static NSString *MGDirectNameFromUsers(NSArray<NSDictionary *> *users) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSDictionary *user in users) {
        NSString *username = [user[@"username"] isKindOfClass:[NSString class]] ? user[@"username"] : nil;
        NSString *fullName = [user[@"fullName"] isKindOfClass:[NSString class]] ? user[@"fullName"] : nil;
        NSString *name = fullName.length > 0 ? fullName : (username.length > 0 ? [@"@" stringByAppendingString:username] : nil);
        if (name.length > 0)
            [names addObject:name];
    }
    return names.count > 0 ? [names componentsJoinedByString:@", "] : nil;
}

static NSString *MGDirectNormalizeUsername(NSString *username) {
    NSString *trimmed = [[username ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if ([trimmed hasPrefix:@"@"])
        trimmed = [trimmed substringFromIndex:1];
    return trimmed;
}

static NSString *MGDirectCleanFullName(NSString *fullName, NSString *username) {
    NSString *cleanName = [MGDirectStringFromValue(fullName) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *normalizedUsername = MGDirectNormalizeUsername(username);
    if (cleanName.length == 0)
        return nil;
    if ([MGDirectNormalizeUsername(cleanName) isEqualToString:normalizedUsername])
        return nil;
    return cleanName;
}

static MGDirectThreadContext *MGDirectThreadContextFromSourceInternal(id source, NSMutableSet<NSValue *> *visited, BOOL allowActiveFallback);

static id MGDirectFindThreadMetadata(id object, NSUInteger depth, NSMutableSet<NSValue *> *visited) {
    if (!object || depth == 0)
        return nil;
    // A Class is also an Objective-C object, but it is not an instance of the
    // class returned by +class. Reading that class's instance ivars from the
    // Class object makes object_getIvar walk an incompatible layout and can
    // segfault before Objective-C exception handling has a chance to run.
    if (object_isClass(object))
        return nil;
    Class metadataClass = NSClassFromString(@"IGDirectThreadMetadata");
    if (metadataClass && [object isKindOfClass:metadataClass])
        return object;
    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSURL.class])
        return nil;

    if ([object isKindOfClass:NSDictionary.class]) {
        for (id value in [(NSDictionary *)object allValues]) {
            id metadata = MGDirectFindThreadMetadata(value, depth - 1, visited);
            if (metadata)
                return metadata;
        }
        return nil;
    }
    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class]) {
        for (id value in (id<NSFastEnumeration>)object) {
            id metadata = MGDirectFindThreadMetadata(value, depth - 1, visited);
            if (metadata)
                return metadata;
        }
        return nil;
    }

    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    for (Class currentClass = [object class]; currentClass && currentClass != NSObject.class; currentClass = class_getSuperclass(currentClass)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(currentClass, &count);
        for (unsigned int index = 0; index < count; index++) {
            const char *type = ivar_getTypeEncoding(ivars[index]);
            if (!type || type[0] != '@')
                continue;
            id value = nil;
            @try {
                value = object_getIvar(object, ivars[index]);
            } @catch (__unused NSException *exception) {
            }
            id metadata = MGDirectFindThreadMetadata(value, depth - 1, visited);
            if (metadata) {
                free(ivars);
                return metadata;
            }
        }
        free(ivars);
    }
    return nil;
}

static MGDirectThreadContext *MGDirectContextDirectlyFromObject(id object) {
    if (!object)
        return nil;

    id target = object;

    // Resolve threadInfoProvider (e.g. from IGDirectThreadViewController, or via _threadSession)
    id provider = [MGUtils getIvarForObj:object name:"_threadInfoProvider"];
    if (!provider) {
        provider = MGDirectObjectForSelector(object, @"threadInfoProvider");
    }
    if (!provider) {
        id threadSession = [MGUtils getIvarForObj:object name:"_threadSession"];
        if (threadSession) {
            provider = [MGUtils getIvarForObj:threadSession name:"_threadInfoProvider"];
            if (!provider)
                provider = MGDirectObjectForSelector(threadSession, @"threadInfoProvider");
        }
    }
    if (!provider) {
        id vcCtx = [MGUtils getIvarForObj:object name:"_threadViewControllerContext"];
        if (!vcCtx)
            vcCtx = MGDirectObjectForSelector(object, @"threadViewControllerContext");
        if (vcCtx) {
            provider = MGDirectObjectForSelector(vcCtx, @"threadInfoProvider");
        }
    }
    if (provider) {
        target = provider;
    }

    id metadata = MGDirectObjectForSelector(target, @"threadMetadata")
                      ?: [MGUtils getIvarForObj:target name:"_threadMetadata"];
    if (!metadata && target != object) {
        metadata = MGDirectObjectForSelector(object, @"threadMetadata")
                       ?: [MGUtils getIvarForObj:object name:"_threadMetadata"];
    }
    // Published IGDirectDjangoUIThread values expose only their paging id in
    // dumped headers. Their IGDirectThreadMetadata still lives in the inherited
    // devirtualized field cache, so locate that typed value when direct accessors
    // are unavailable. Keep raw ivar traversal scoped to that model family;
    // walking an arbitrary view controller graph is both unnecessary and unsafe.
    Class djangoThreadClass = NSClassFromString(@"IGDirectDjangoUIThread");
    id hiddenMetadataRoot = nil;
    if (djangoThreadClass && [target isKindOfClass:djangoThreadClass])
        hiddenMetadataRoot = target;
    else if (djangoThreadClass && target != object && [object isKindOfClass:djangoThreadClass])
        hiddenMetadataRoot = object;
    if (!metadata && hiddenMetadataRoot)
        metadata = MGDirectFindThreadMetadata(hiddenMetadataRoot, 6, [NSMutableSet set]);
    if (metadata)
        target = metadata;

    NSString *threadId = MGDirectThreadIdDirectlyFromObject(target);
    if (threadId.length == 0 && target != object) {
        threadId = MGDirectThreadIdDirectlyFromObject(object);
    }
    if (threadId.length == 0 && [object respondsToSelector:NSSelectorFromString(@"threadKey")]) {
        id key = MGDirectObjectForSelector(object, @"threadKey");
        threadId = MGDirectThreadIdDirectlyFromObject(key);
    }
    if (threadId.length == 0)
        return nil;

    NSArray<NSDictionary *> *users = MGDirectUsersFromObject(target);
    if (users.count == 0 && target != object) {
        users = MGDirectUsersFromObject(object);
    }

    NSString *threadName = MGDirectFirstStringForSelectors(target, @[ @"threadName", @"threadTitle", @"title", @"name" ]);
    if (threadName.length == 0 && [object isKindOfClass:[UIViewController class]]) {
        threadName = ((UIViewController *)object).navigationItem.title;
    }
    if (threadName.length == 0 && [object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)object;
        threadName = MGDirectStringFromValue(dict[@"threadName"] ?: dict[@"thread_title"] ?
                                                                                           : dict[@"title"]);
    }
    if (threadName.length == 0 && target != object) {
        threadName = MGDirectFirstStringForSelectors(object, @[ @"threadName", @"threadTitle", @"title", @"name" ]);
    }
    if (threadName.length == 0)
        threadName = MGDirectNameFromUsers(users);

    NSNumber *isGroupValue = MGDirectFirstNumberForSelectors(target, @[ @"isGroup", @"isGroupThread", @"groupThread" ]);
    if (!isGroupValue && [object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)object;
        id raw = dict[@"isGroup"] ?: dict[@"is_group"] ?
                                                       : dict[@"is_group_thread"];
        if ([raw respondsToSelector:@selector(boolValue)])
            isGroupValue = @([raw boolValue]);
    }
    if (!isGroupValue && target != object) {
        isGroupValue = MGDirectFirstNumberForSelectors(object, @[ @"isGroup", @"isGroupThread", @"groupThread" ]);
    }
    if (isGroupValue.boolValue) {
        NSString *customName = MGDirectGroupCustomNameFromTarget(target)
                                   ?: MGDirectGroupCustomNameFromTarget(object);
        if (customName.length > 0)
            threadName = customName;
    }

    if (MGDirectSeenDebugPrintEnabled) {
        MGLog(@"Messages", @"MGDirectContextDirectlyFromObject: object=%@ provider=%@ metadata=%@ target=%@ threadId=%@ name=%@ usersCount=%lu users=%@",
               NSStringFromClass([object class]),
               provider ? NSStringFromClass([provider class]) : @"nil",
               metadata ? NSStringFromClass([metadata class]) : @"nil",
               NSStringFromClass([target class]),
               threadId,
               threadName,
               (unsigned long)users.count,
               users);
    }

    MGDirectThreadContext *context = [MGDirectThreadContext new];
    context.threadId = threadId;
    context.threadName = threadName ?: @"";
    context.isGroup = [isGroupValue boolValue];
    context.users = users ?: @[];

    if (context.isGroup) {
        context.groupPhotoUrl = MGDirectGroupPhotoURLFromTarget(target)
                                    ?: MGDirectGroupPhotoURLFromTarget(object);
    }

    return context;
}

static MGDirectThreadContext *MGDirectThreadContextFromSourceInternal(id source, NSMutableSet<NSValue *> *visited, BOOL allowActiveFallback) {
    if (!source)
        return allowActiveFallback ? MGDirectActiveContext : nil;

    NSValue *pointerValue = [NSValue valueWithNonretainedObject:source];
    if ([visited containsObject:pointerValue])
        return nil;
    [visited addObject:pointerValue];

    MGDirectThreadContext *context = MGDirectContextDirectlyFromObject(source);
    if (context.threadId.length > 0)
        return context;

    if ([source isKindOfClass:[UIView class]]) {
        context = MGDirectThreadContextFromSourceInternal([MGUtils nearestViewControllerForView:(UIView *)source], visited, NO);
        if (context.threadId.length > 0)
            return context;
    }

    if ([source isKindOfClass:[UIViewController class]]) {
        UIViewController *viewController = (UIViewController *)source;
        context = MGDirectThreadContextFromSourceInternal(viewController.parentViewController, visited, NO);
        if (context.threadId.length > 0)
            return context;
        context = MGDirectThreadContextFromSourceInternal(viewController.navigationController, visited, NO);
        if (context.threadId.length > 0)
            return context;
        for (UIViewController *child in viewController.childViewControllers) {
            context = MGDirectThreadContextFromSourceInternal(child, visited, NO);
            if (context.threadId.length > 0)
                return context;
        }
    }

    for (NSString *key in @[
             @"_thread",
             @"thread",
             @"_directThread",
             @"directThread",
             @"_threadInfoProvider",
             @"threadInfoProvider",
             @"_threadViewController",
             @"threadViewController",
             @"_messageListViewController",
             @"messageListViewController",
             @"_directMessageListViewController",
             @"directMessageListViewController",
             @"_messageListDataSource",
             @"messageListDataSource",
             @"_dataSource",
             @"dataSource",
             @"_stateProvider",
             @"stateProvider",
             @"_delegate",
             @"delegate",
             @"_viewModel",
             @"viewModel",
             @"_item",
             @"item"
         ]) {
        id candidate = [key hasPrefix:@"_"] ? [MGUtils getIvarForObj:source name:key.UTF8String] : MGDirectKVCObject(source, key);
        context = MGDirectThreadContextFromSourceInternal(candidate, visited, NO);
        if (context.threadId.length > 0)
            return context;
    }

    return allowActiveFallback ? MGDirectActiveContext : nil;
}

// A source deep in the DM stack -- the visual-message viewer, a cell -- can usually reach
// a thread id but nothing else: only the thread view controller owns the info provider
// that carries the title and roster. The active context IS that controller's, so borrow
// what's missing from it whenever the ids agree. Without this the viewer resolves a
// nameless context and every prompt/list row built from it reads "Unknown Chat".
static MGDirectThreadContext *MGDirectContextEnrichedFromActiveContext(MGDirectThreadContext *context) {
    MGDirectThreadContext *active = MGDirectActiveContext;
    if (!context || !active || context == active)
        return context;

    NSString *threadId = MGDirectStringFromValue(context.threadId);
    if (threadId.length == 0 || ![threadId isEqualToString:MGDirectStringFromValue(active.threadId)])
        return context;

    if (context.users.count == 0)
        context.users = active.users;
    if (context.threadName.length == 0)
        context.threadName = active.threadName.length > 0 ? active.threadName : MGDirectNameFromUsers(context.users);
    if (context.groupPhotoUrl.length == 0)
        context.groupPhotoUrl = active.groupPhotoUrl;
    if (!context.isGroup)
        context.isGroup = active.isGroup;
    return context;
}

MGDirectThreadContext *MGDirectThreadContextFromSource(id source) {
    return MGDirectContextEnrichedFromActiveContext(
        MGDirectThreadContextFromSourceInternal(source, [NSMutableSet set], YES));
}

NSString *MGDirectDisplayNameForThreadEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]])
        return nil;
    NSString *threadName = MGDirectStringFromValue(entry[@"threadName"]);
    if (threadName.length > 0)
        return threadName;
    return MGDirectNameFromUsers([entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[]);
}

NSString *MGDirectHandleNameForThreadEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]])
        return nil;
    // A group has no handle, so its own title is already the most recognisable name.
    if (![entry[@"isGroup"] boolValue]) {
        NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
        for (NSDictionary *user in users) {
            NSString *username = MGDirectStringFromValue(user[@"username"]);
            if (username.length > 0)
                return [@"@" stringByAppendingString:username];
        }
    }
    return MGDirectDisplayNameForThreadEntry(entry);
}

NSString *MGDirectHandleNameForThreadContext(MGDirectThreadContext *context) {
    return context ? MGDirectHandleNameForThreadEntry(MGDirectThreadEntryFromContext(context)) : nil;
}

NSString *MGDirectParticipantSubtitleForThreadEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]] || ![entry[@"isGroup"] boolValue])
        return nil;
    NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
    NSUInteger count = users.count;
    if (count == 0)
        return nil;

    // IG's recipient list excludes the current user, so add yourself back to report the
    // real member count. Only when we actually have the roster.
    NSString *currentPk = [MGUtils currentUserPK];
    if (currentPk.length > 0) {
        BOOL includesSelf = NO;
        for (NSDictionary *user in users) {
            if ([MGDirectStringFromValue(user[@"pk"]) isEqualToString:currentPk]) {
                includesSelf = YES;
                break;
            }
        }
        if (!includesSelf)
            count += 1;
    }
    return MGLP(@"COMMON_PARTICIPANT_COUNT", (NSInteger)count);
}

void MGDirectOpenProfileForThreadEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]] || [entry[@"isGroup"] boolValue])
        return;
    NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
    if (users.count != 1)
        return;
    NSDictionary *userDict = users.firstObject;
    NSString *username = MGDirectStringFromValue(userDict[@"username"]);
    NSString *pk = MGDirectStringFromValue(userDict[@"pk"]);
    if (username.length > 0 || pk.length > 0)
        [MGUtils openInstagramProfileForUser:nil pk:pk username:username fromViewController:nil];
}

NSString *MGDirectDisplayNameForThreadContext(MGDirectThreadContext *context) {
    NSString *threadName = MGDirectStringFromValue(context.threadName);
    if (threadName.length > 0)
        return threadName;
    return MGDirectNameFromUsers(context.users ?: @[]);
}

static id MGDirectInboxValueForKeys(id candidate, NSArray<NSString *> *keys) {
    if (!candidate)
        return nil;
    for (NSString *key in keys) {
        id value = nil;
        if ([candidate isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)candidate;
            value = dict[key];
            if (!value && [key containsString:@"_"]) {
                NSString *camelKey = [key stringByReplacingOccurrencesOfString:@"_" withString:@""];
                value = dict[camelKey];
            }
        } else {
            value = MGDirectKVCObject(candidate, key);
            if (!value) {
                NSString *ivarKey = [@"_" stringByAppendingString:key];
                value = [MGUtils getIvarForObj:candidate name:ivarKey.UTF8String];
            }
        }
        if (value && value != (id)kCFNull)
            return value;
    }
    return nil;
}

static MGDirectThreadContext *MGDirectContextFromShallowInboxObject(id object) {
    if (!object)
        return nil;

    id target = object;

    id provider = [MGUtils getIvarForObj:object name:"_threadInfoProvider"];
    if (!provider)
        provider = MGDirectObjectForSelector(object, @"threadInfoProvider");
    if (!provider) {
        id threadSession = [MGUtils getIvarForObj:object name:"_threadSession"];
        if (threadSession) {
            provider = [MGUtils getIvarForObj:threadSession name:"_threadInfoProvider"];
            if (!provider)
                provider = MGDirectObjectForSelector(threadSession, @"threadInfoProvider");
        }
    }
    if (!provider) {
        id vcCtx = [MGUtils getIvarForObj:object name:"_threadViewControllerContext"];
        if (!vcCtx)
            vcCtx = MGDirectObjectForSelector(object, @"threadViewControllerContext");
        if (vcCtx) {
            provider = MGDirectObjectForSelector(vcCtx, @"threadInfoProvider");
        }
    }
    if (provider) {
        target = provider;
    }

    if ([target respondsToSelector:NSSelectorFromString(@"threadMetadata")]) {
        id meta = MGDirectObjectForSelector(target, @"threadMetadata");
        if (meta)
            target = meta;
    }

    NSString *threadId = MGDirectStringFromValue(MGDirectInboxValueForKeys(target, @[ @"threadId", @"threadID", @"thread_id", @"threadIdV2ForInboxPaging" ]));
    if (threadId.length == 0 && target != object) {
        threadId = MGDirectStringFromValue(MGDirectInboxValueForKeys(object, @[ @"threadId", @"threadID", @"thread_id", @"threadIdV2ForInboxPaging" ]));
    }
    if (threadId.length == 0)
        return nil;

    NSString *threadName = MGDirectStringFromValue(MGDirectInboxValueForKeys(target, @[ @"threadName", @"threadTitle", @"thread_title", @"title", @"name" ]));
    if (threadName.length == 0 && target != object) {
        threadName = MGDirectStringFromValue(MGDirectInboxValueForKeys(object, @[ @"threadName", @"threadTitle", @"thread_title", @"title", @"name" ]));
    }

    id isGroupValue = MGDirectInboxValueForKeys(target, @[ @"isGroup", @"isGroupThread", @"groupThread", @"is_group", @"is_group_thread" ]);
    if (!isGroupValue && target != object) {
        isGroupValue = MGDirectInboxValueForKeys(object, @[ @"isGroup", @"isGroupThread", @"groupThread", @"is_group", @"is_group_thread" ]);
    }

    NSArray<NSDictionary *> *users = MGDirectUsersFromObject(target);
    if (users.count == 0 && target != object) {
        users = MGDirectUsersFromObject(object);
    }
    if (threadName.length == 0) {
        threadName = MGDirectNameFromUsers(users);
    }

    MGDirectThreadContext *context = [MGDirectThreadContext new];
    context.threadId = threadId;
    context.threadName = threadName ?: @"";
    context.isGroup = [isGroupValue respondsToSelector:@selector(boolValue)] ? [isGroupValue boolValue] : NO;
    context.users = users ?: @[];
    if (context.isGroup) {
        context.groupPhotoUrl = MGDirectGroupPhotoURLFromTarget(target)
                                    ?: MGDirectGroupPhotoURLFromTarget(object);
    }
    return context;
}

static MGDirectThreadContext *MGDirectContextFromShallowInboxCandidate(id candidate) {
    if (!candidate)
        return nil;

    MGDirectThreadContext *context = MGDirectContextFromShallowInboxObject(candidate);
    if (context.threadId.length > 0)
        return context;

    NSArray<NSString *> *keys = @[
        @"_thread",
        @"thread",
        @"_directThread",
        @"directThread",
        @"_threadInfo",
        @"threadInfo",
        @"_threadSummary",
        @"threadSummary",
        @"_threadMetadata",
        @"threadMetadata",
        @"_threadViewModel",
        @"threadViewModel",
        @"_inboxItem",
        @"inboxItem",
        @"_item",
        @"item"
    ];

    for (NSString *key in keys) {
        id nested = nil;
        if ([candidate isKindOfClass:[NSDictionary class]]) {
            nested = ((NSDictionary *)candidate)[key];
        }
        if (!nested) {
            nested = [key hasPrefix:@"_"] ? [MGUtils getIvarForObj:candidate name:key.UTF8String] : MGDirectKVCObject(candidate, key);
        }
        context = MGDirectContextFromShallowInboxObject(nested);
        if (context.threadId.length > 0)
            return context;
    }

    return nil;
}

MGDirectThreadContext *MGDirectThreadContextFromInboxViewModel(id viewModel) {
    return MGDirectContextFromShallowInboxCandidate(viewModel);
}

NSDictionary *MGDirectThreadEntryFromContext(MGDirectThreadContext *context) {
    NSString *threadId = MGDirectStringFromValue(context.threadId);
    if (threadId.length == 0)
        return nil;
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"threadId"] = threadId;
    entry[@"threadName"] = context.threadName ?: @"";
    entry[@"isGroup"] = @(context.isGroup);
    entry[@"users"] = context.users ?: @[];
    if (context.groupPhotoUrl.length)
        entry[@"groupPhotoUrl"] = context.groupPhotoUrl;
    return entry.copy;
}

void MGDirectSetActiveThreadContext(MGDirectThreadContext *context) {
    NSString *oldThreadId = MGDirectActiveContext.threadId ?: @"";
    NSString *newThreadId = context.threadId ?: @"";
    MGDirectActiveContext = context;
    if (newThreadId.length > 0 && ![oldThreadId isEqualToString:newThreadId]) {
        MGLog(@"Messages", @"[MartyGram MessagesSeen] Active thread context set threadId=%@ threadName=%@ isGroup=%d",
               newThreadId,
               context.threadName ?: @"",
               context.isGroup);
    } else if (newThreadId.length == 0 && oldThreadId.length > 0) {
        MGLog(@"Messages", @"[MartyGram MessagesSeen] Active thread context cleared threadId=%@", oldThreadId);
    }
}

MGDirectThreadContext *MGDirectActiveThreadContext(void) {
    return MGDirectActiveContext;
}

static NSArray<NSDictionary *> *MGDirectManualSeenThreadListFromRawValue(id rawStored) {
    NSArray *stored = [rawStored isKindOfClass:[NSArray class]] ? rawStored : nil;
    NSMutableArray<NSDictionary *> *threads = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (id value in stored ?: @[]) {
        NSDictionary *dict = [value isKindOfClass:[NSDictionary class]] ? value : nil;
        NSString *threadId = MGDirectStringFromValue(dict[@"threadId"]);
        if (threadId.length == 0 || [seen containsObject:threadId])
            continue;
        [seen addObject:threadId];

        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        entry[@"threadId"] = threadId;
        entry[@"threadName"] = MGDirectStringFromValue(dict[@"threadName"]) ?: @"";
        entry[@"isGroup"] = @([dict[@"isGroup"] respondsToSelector:@selector(boolValue)] ? [dict[@"isGroup"] boolValue] : NO);
        entry[@"users"] = [dict[@"users"] isKindOfClass:[NSArray class]] ? dict[@"users"] : @[];
        if (dict[@"addedAt"])
            entry[@"addedAt"] = dict[@"addedAt"];
        NSString *groupPhotoUrl = MGDirectStringFromValue(dict[@"groupPhotoUrl"]);
        if (groupPhotoUrl.length)
            entry[@"groupPhotoUrl"] = groupPhotoUrl;
        [threads addObject:entry.copy];
    }

    return threads.copy;
}

static void MGDirectUpdateManualSeenThreadCaches(NSArray<NSDictionary *> *threads) {
    MGDirectManualSeenThreadsCache = [threads copy] ?: @[];
    NSMutableSet<NSString *> *threadIds = [NSMutableSet set];
    for (NSDictionary *entry in MGDirectManualSeenThreadsCache) {
        NSString *threadId = MGDirectStringFromValue(entry[@"threadId"]);
        if (threadId.length > 0)
            [threadIds addObject:threadId];
    }
    MGDirectManualSeenThreadIdsCache = threadIds.copy;
}

static NSString *MGDirectManualSeenThreadsKeyForMode(BOOL manualSeenEnabled) {
    // Separate lists per mode: ON → Excluded (chats using default seen),
    // OFF → Included (chats requiring manual seen).
    return manualSeenEnabled ? @"msgs_manual_seen_excluded" : @"msgs_manual_seen_included";
}

NSArray<NSDictionary *> *MGDirectManualSeenThreadList(BOOL manualSeenEnabled) {
    NSString *baseKey = MGDirectManualSeenThreadsKeyForMode(manualSeenEnabled);
    NSString *effectiveKey = MGEffectivePreferenceKey(baseKey);
    // Rebuild when the mode or account changes (effective key differs).
    if (!MGDirectManualSeenThreadsCache || ![effectiveKey isEqualToString:MGDirectManualSeenCachedKey]) {
        MGDirectManualSeenCachedKey = effectiveKey;
        MGDirectUpdateManualSeenThreadCaches(MGDirectManualSeenThreadListFromRawValue(MGPreferenceObjectForKey(baseKey)));
    }
    return MGDirectManualSeenThreadsCache;
}

void MGDirectSetManualSeenThreadList(NSArray<NSDictionary *> *threads, BOOL manualSeenEnabled) {
    NSString *baseKey = MGDirectManualSeenThreadsKeyForMode(manualSeenEnabled);
    NSArray *normalized = MGDirectManualSeenThreadListFromRawValue(threads);
    MGPreferenceSetObject(normalized, baseKey);
    MGDirectManualSeenCachedKey = MGEffectivePreferenceKey(baseKey);
    MGDirectUpdateManualSeenThreadCaches(normalized);
}

BOOL MGDirectManualSeenListContainsThreadId(NSString *threadId, BOOL manualSeenEnabled) {
    NSString *normalizedThreadId = MGDirectStringFromValue(threadId);
    if (normalizedThreadId.length == 0)
        return NO;
    // Always go through the list (cheap when cached) so the membership set
    // matches the current mode/account, not a stale one.
    (void)MGDirectManualSeenThreadList(manualSeenEnabled);
    return [MGDirectManualSeenThreadIdsCache containsObject:normalizedThreadId];
}

void MGDirectAddOrUpdateManualSeenThreadEntry(NSDictionary *entry, BOOL manualSeenEnabled) {
    NSString *threadId = MGDirectStringFromValue(entry[@"threadId"]);
    if (threadId.length == 0) {
        MGLog(@"Messages", @"[MartyGram MessagesSeen] Ignored add/update for manual seen list: missing threadId entry=%@", entry);
        return;
    }

    NSMutableArray<NSDictionary *> *threads = [MGDirectManualSeenThreadList(manualSeenEnabled) mutableCopy];
    NSInteger existingIndex = -1;
    for (NSInteger idx = 0; idx < (NSInteger)threads.count; idx++) {
        if ([threads[idx][@"threadId"] isEqualToString:threadId]) {
            existingIndex = idx;
            break;
        }
    }

    NSMutableDictionary *merged = [entry mutableCopy];
    merged[@"threadId"] = threadId;
    NSDictionary *existing = existingIndex >= 0 ? threads[existingIndex] : nil;
    if (!merged[@"threadName"] && existing[@"threadName"])
        merged[@"threadName"] = existing[@"threadName"];
    if (!merged[@"threadName"])
        merged[@"threadName"] = @"";
    if (!merged[@"isGroup"] && existing[@"isGroup"])
        merged[@"isGroup"] = existing[@"isGroup"];
    if (!merged[@"isGroup"])
        merged[@"isGroup"] = @(NO);
    if (![merged[@"users"] isKindOfClass:[NSArray class]] || [(NSArray *)merged[@"users"] count] == 0) {
        merged[@"users"] = [existing[@"users"] isKindOfClass:[NSArray class]] ? existing[@"users"] : @[];
    }
    if (existing[@"addedAt"]) {
        merged[@"addedAt"] = existing[@"addedAt"];
    }
    if (!merged[@"addedAt"])
        merged[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);
    if (!merged[@"groupPhotoUrl"] && existing[@"groupPhotoUrl"])
        merged[@"groupPhotoUrl"] = existing[@"groupPhotoUrl"];

    if (existingIndex >= 0) {
        threads[existingIndex] = merged.copy;
    } else {
        [threads addObject:merged.copy];
    }
    MGDirectSetManualSeenThreadList(threads, manualSeenEnabled);
    MGLog(@"Messages", @"[MartyGram MessagesSeen] %@ manual seen list entry threadId=%@ threadName=%@ list=%@ count=%lu",
           existingIndex >= 0 ? @"Updated" : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADDED_TEXT"),
           threadId,
           merged[@"threadName"] ?: @"",
           MGDirectManualSeenListTitle(manualSeenEnabled),
           (unsigned long)threads.count);
}

void MGDirectRemoveManualSeenThreadId(NSString *threadId, BOOL manualSeenEnabled) {
    NSString *normalizedThreadId = MGDirectStringFromValue(threadId);
    if (normalizedThreadId.length == 0) {
        MGLog(@"Messages", @"[MartyGram MessagesSeen] Ignored remove for manual seen list: missing threadId");
        return;
    }
    NSMutableArray<NSDictionary *> *threads = [MGDirectManualSeenThreadList(manualSeenEnabled) mutableCopy];
    NSUInteger beforeCount = threads.count;
    [threads filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
                 (void)bindings;
                 return ![entry[@"threadId"] isEqualToString:normalizedThreadId];
             }]];
    MGDirectSetManualSeenThreadList(threads, manualSeenEnabled);
    MGLog(@"Messages", @"[MartyGram MessagesSeen] Removed manual seen list entry threadId=%@ list=%@ before=%lu after=%lu",
           normalizedThreadId,
           MGDirectManualSeenListTitle(manualSeenEnabled),
           (unsigned long)beforeCount,
           (unsigned long)threads.count);
}

static void MGDirectEnrichManualSeenThreadEntryIfNeeded(NSDictionary *entry, BOOL manualSeenEnabled) {
    if ([entry[@"isGroup"] boolValue])
        return;
    NSString *threadId = MGDirectStringFromValue(entry[@"threadId"]);
    NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];

    NSString *currentPk = [MGUtils currentUserPK];
    NSDictionary *user = nil;
    for (NSDictionary *u in users) {
        if (![u isKindOfClass:[NSDictionary class]])
            continue;
        NSString *pk = u[@"pk"];
        if (currentPk.length > 0 && [pk isEqualToString:currentPk])
            continue;
        user = u;
        break;
    }
    if (!user && users.count > 0) {
        user = users.firstObject;
    }

    NSString *username = MGDirectStringFromValue(user[@"username"]);
    NSString *pk = MGDirectStringFromValue(user[@"pk"]);
    NSString *profilePicUrl = MGDirectStringFromValue(user[@"profilePicUrl"]);
    if (threadId.length == 0 || username.length == 0)
        return;
    if (pk.length > 0 && profilePicUrl.length > 0)
        return; // already fully enriched!

    [MGInstagramAPI resolveUserForUsername:username
                                  completion:^(NSDictionary *resolvedUser, NSError *error) {
                                    if (![resolvedUser isKindOfClass:[NSDictionary class]] || error) {
                                        MGLog(@"Messages", @"[MartyGram MessagesSeen] Thread metadata enrichment failed threadId=%@ username=%@ error=%@",
                                               threadId,
                                               username,
                                               error);
                                        return;
                                    }

                                    NSString *resolvedUsername = MGDirectStringFromValue(resolvedUser[@"username"]) ?: username;
                                    NSString *resolvedPk = MGDirectStringFromValue(resolvedUser[@"id"] ?: resolvedUser[@"pk"]) ?: pk ?
                                                                                                                                      : @"";
                                    NSString *fullName = MGDirectCleanFullName(MGDirectStringFromValue(resolvedUser[@"full_name"] ?: resolvedUser[@"fullName"]), resolvedUsername) ?: MGDirectStringFromValue(user[@"fullName"]) ?
                                                                                                                                                                                                                                    : @"";
                                    NSString *profilePic = MGDirectStringFromValue(resolvedUser[@"profile_pic_url"] ?: resolvedUser[@"profile_pic_url_hd"]);

                                    NSMutableDictionary *updatedEntry = [entry mutableCopy];
                                    NSString *threadName = MGDirectStringFromValue(updatedEntry[@"threadName"]);
                                    NSString *normalizedThreadName = MGDirectNormalizeUsername(threadName);
                                    NSString *normalizedUsername = MGDirectNormalizeUsername(resolvedUsername);
                                    if (threadName.length == 0 ||
                                        [normalizedThreadName isEqualToString:normalizedUsername] ||
                                        [[threadName stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"@"]] caseInsensitiveCompare:resolvedUsername] == NSOrderedSame) {
                                        updatedEntry[@"threadName"] = fullName.length > 0 ? fullName : resolvedUsername;
                                    }

                                    NSMutableDictionary *mutUser = [NSMutableDictionary dictionary];
                                    mutUser[@"pk"] = resolvedPk;
                                    mutUser[@"username"] = resolvedUsername;
                                    mutUser[@"fullName"] = fullName;
                                    if (profilePic.length > 0)
                                        mutUser[@"profilePicUrl"] = profilePic;

                                    updatedEntry[@"users"] = @[ mutUser.copy ];

                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        MGDirectAddOrUpdateManualSeenThreadEntry(updatedEntry, manualSeenEnabled);
                                    });
                                }];
}

NSString *MGDirectManualSeenListTitle(BOOL manualSeenEnabled) {
    return manualSeenEnabled ? MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_EXCLUDED_CHATS_TEXT") : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_INCLUDED_CHATS_TEXT");
}

NSUInteger MGDirectManualSeenThreadCount(BOOL manualSeenEnabled) {
    return MGDirectManualSeenThreadList(manualSeenEnabled).count;
}

NSDictionary *MGDirectManualSeenThreadEntryForUserPK(NSString *pk, BOOL manualSeenEnabled) {
    if (pk.length == 0)
        return nil;
    NSArray<NSDictionary *> *threads = MGDirectManualSeenThreadList(manualSeenEnabled);
    for (NSDictionary *entry in threads) {
        if ([entry[@"isGroup"] boolValue])
            continue;
        NSArray *users = entry[@"users"];
        for (NSDictionary *user in users) {
            if ([user[@"pk"] isEqualToString:pk]) {
                return entry;
            }
        }
    }
    return nil;
}

static BOOL MGDirectManualSeenListContainsThreadIdInList(NSString *threadId, NSArray<NSDictionary *> *threads) {
    if (threads == MGDirectManualSeenThreadsCache) {
        return MGDirectManualSeenListContainsThreadId(threadId, [MGUtils getBoolPref:@"msgs_manual_seen"]);
    }

    NSString *normalizedThreadId = MGDirectStringFromValue(threadId);
    if (normalizedThreadId.length == 0)
        return NO;
    for (NSDictionary *entry in threads) {
        if ([entry[@"threadId"] isEqualToString:normalizedThreadId])
            return YES;
    }
    return NO;
}

static NSString *MGDirectFastThreadIdForSource(id source) {
    NSString *threadId = MGDirectThreadIdDirectlyFromObject(source);
    if (threadId.length > 0)
        return threadId;

    if ([source isKindOfClass:[UIView class]]) {
        UIViewController *viewController = [MGUtils nearestViewControllerForView:(UIView *)source];
        threadId = MGDirectThreadIdDirectlyFromObject(viewController);
        if (threadId.length > 0)
            return threadId;
    }

    threadId = MGDirectActiveContext.threadId;
    return threadId.length > 0 ? threadId : nil;
}

static NSString *MGDirectManualSeenListModeTitle(BOOL manualSeenEnabled) {
    return manualSeenEnabled ? @"Excluded" : @"Included";
}

static NSString *MGDirectManualSeenListHelpText(BOOL manualSeenEnabled) {
    return manualSeenEnabled
               ? MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_MANUALLY_MARK_SEEN_ENABLED_CHATS_LIST_USE_INSTAGRAM_S_TEXT")
               : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_MANUALLY_MARK_SEEN_DISABLED_ONLY_CHATS_LIST_REQUIRE_EYE_TEXT");
}

BOOL MGDirectManualSeenAppliesToSource(id source) {
    // Protected one-to-one threads never get a spoofed seen status. A group
    // stays on its configured thread rule because a thread-level receipt cannot
    // be disabled for only one participant; media-level hooks remain
    // sender-specific there. Registering the one-to-one scope also lets hooks
    // that only see a bare threadId recognize it later.
    MGDirectThreadContext *protectionContext = MGDirectThreadContextFromSource(source);
    BOOL rosterIncludesProtectedAccount = MGUsersIncludeProtectedAccount(protectionContext.users);
    if (!protectionContext.isGroup) {
        MGRegisterProtectedScope(protectionContext.threadId, protectionContext.users);
        if (rosterIncludesProtectedAccount || MGIsProtectedScope(protectionContext.threadId))
            return NO;
    }

    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
    NSArray<NSDictionary *> *threads = MGDirectManualSeenThreadList(manualSeenEnabled);
    if (threads.count == 0)
        return manualSeenEnabled;

    NSString *threadId = MGDirectFastThreadIdForSource(source);
    if (threadId.length == 0)
        return manualSeenEnabled;

    BOOL listed = MGDirectManualSeenListContainsThreadIdInList(threadId, threads);
    return manualSeenEnabled ? !listed : listed;
}

BOOL MGDirectShouldShowSeenButtonForSource(id source) {
    return MGDirectManualSeenAppliesToSource(source);
}

static BOOL MGDirectCurrentThreadRuleState(MGDirectThreadContext *context, NSString **outThreadId, NSString **outThreadName, NSString **outListTitle, BOOL *outListed, BOOL *outManualSeenEnabled) {
    NSString *threadId = MGDirectStringFromValue(context.threadId);
    if (threadId.length == 0)
        return NO;

    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
    BOOL listed = MGDirectManualSeenListContainsThreadId(threadId, manualSeenEnabled);
    NSString *listTitle = MGDirectManualSeenListTitle(manualSeenEnabled);
    NSString *threadName = context.threadName.length > 0 ? context.threadName : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_CHAT_TEXT");

    if (outThreadId)
        *outThreadId = threadId;
    if (outThreadName)
        *outThreadName = threadName;
    if (outListTitle)
        *outListTitle = listTitle;
    if (outListed)
        *outListed = listed;
    if (outManualSeenEnabled)
        *outManualSeenEnabled = manualSeenEnabled;
    return YES;
}

NSString *MGDirectCurrentThreadRuleActionTitle(MGDirectThreadContext *context) {
    if (!context)
        return nil;
    BOOL applies = MGDirectManualSeenAppliesToSource(context);
    return applies ? MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_START_MARKING_SEEN_TEXT") : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_STOP_MARKING_SEEN_TEXT");
}

NSString *MGDirectCurrentThreadRuleConfirmationTitle(MGDirectThreadContext *context) {
    if (!context)
        return nil;
    BOOL applies = MGDirectManualSeenAppliesToSource(context);
    return applies ? MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_CONFIRM_START_MARKING_SEEN_TEXT") : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_CONFIRM_STOP_MARKING_SEEN_TEXT");
}

NSString *MGDirectCurrentThreadRuleConfirmationMessage(MGDirectThreadContext *context) {
    NSString *threadName = nil;
    if (!MGDirectCurrentThreadRuleState(context, NULL, &threadName, NULL, NULL, NULL))
        return nil;
    BOOL applies = MGDirectManualSeenAppliesToSource(context);
    return applies
               ? [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_START_MARKING_VALUE_SEEN_FORMAT"), threadName]
               : [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_STOP_MARKING_VALUE_SEEN_FORMAT"), threadName];
}

BOOL MGDirectToggleCurrentThreadRule(MGDirectThreadContext *context, NSString **notificationTitle, NSString **notificationSubtitle) {
    NSString *threadId = nil;
    NSString *threadName = nil;
    NSString *listTitle = nil;
    BOOL listed = NO;
    BOOL manualSeenEnabled = NO;
    if (!MGDirectCurrentThreadRuleState(context, &threadId, &threadName, &listTitle, &listed, &manualSeenEnabled)) {
        MGLog(@"Messages", @"[MartyGram MessagesSeen] Toggle thread rule failed: missing current thread context=%@", context);
        return NO;
    }

    BOOL applies = MGDirectManualSeenAppliesToSource(context);

    if (listed) {
        MGDirectRemoveManualSeenThreadId(threadId, manualSeenEnabled);
    } else {
        NSDictionary *entry = MGDirectThreadEntryFromContext(context);
        if (!entry)
            return NO;
        MGDirectAddOrUpdateManualSeenThreadEntry(entry, manualSeenEnabled);
        MGDirectEnrichManualSeenThreadEntryIfNeeded(entry, manualSeenEnabled);
    }
    MGLog(@"Messages", @"[MartyGram MessagesSeen] %@ %@ threadId=%@ threadName=%@ manualSeenEnabled=%d",
           listed ? @"Removed from" : @"Added to",
           listTitle,
           threadId,
           threadName,
           manualSeenEnabled);

    if (notificationTitle) {
        *notificationTitle = applies
                                 ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_MESSAGES_SEEN_ON_FORMAT"), threadName]
                                 : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_MESSAGES_SEEN_OFF_FORMAT"), threadName];
    }
    if (notificationSubtitle)
        *notificationSubtitle = listTitle;
    return YES;
}

#pragma mark - Chat rows

static NSString *MGDirectListSubtitleForThreadEntry(NSDictionary *entry) {
    NSString *participants = MGDirectParticipantSubtitleForThreadEntry(entry);
    if (participants)
        return participants;
    NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSDictionary *user in users) {
        NSString *username = [user[@"username"] isKindOfClass:[NSString class]] ? user[@"username"] : nil;
        if (username.length > 0)
            [parts addObject:[@"@" stringByAppendingString:username]];
    }
    return [parts componentsJoinedByString:@", "];
}

MGUserListItem *MGDirectUserListItemForThreadEntry(NSDictionary *entry) {
    MGUserListItem *item = [MGUserListItem new];
    item.representedObject = entry;
    NSString *displayName = MGDirectDisplayNameForThreadEntry(entry) ?: MGL(@"MESSAGES_DIRECT_AUTO_SAVE_UNKNOWN_CHAT_TEXT");

    if ([entry[@"isGroup"] boolValue]) {
        item.isGroup = YES;
        item.title = displayName;
        item.subtitle = MGDirectListSubtitleForThreadEntry(entry);
        // Shared cache key matches Deleted Messages' group photos; a synthetic
        // "grp_" PK can't self-heal, but MGAvatarView draws the group glyph.
        NSString *threadId = [entry[@"threadId"] isKindOfClass:[NSString class]] ? entry[@"threadId"] : nil;
        if (threadId.length)
            item.pk = [@"grp_" stringByAppendingString:threadId];
        item.avatarURLString = [entry[@"groupPhotoUrl"] isKindOfClass:[NSString class]] ? entry[@"groupPhotoUrl"] : nil;
        return item;
    }

    NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
    NSString *pk = nil, *username = nil, *fullName = nil, *profilePicUrl = nil;
    for (NSDictionary *user in users) {
        if (!pk.length && [user[@"pk"] isKindOfClass:[NSString class]])
            pk = user[@"pk"];
        if (!username.length && [user[@"username"] isKindOfClass:[NSString class]])
            username = user[@"username"];
        if (!fullName.length && [user[@"fullName"] isKindOfClass:[NSString class]])
            fullName = user[@"fullName"];
        if (!profilePicUrl.length && [user[@"profilePicUrl"] isKindOfClass:[NSString class]])
            profilePicUrl = user[@"profilePicUrl"];
        if (pk.length && username.length && fullName.length && profilePicUrl.length)
            break;
    }
    if (!profilePicUrl.length && pk.length)
        profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);
    item.title = username.length ? [@"@" stringByAppendingString:username] : displayName;
    item.subtitle = username.length ? (fullName.length ? fullName : nil) : MGDirectListSubtitleForThreadEntry(entry);
    item.pk = pk;
    item.avatarURLString = profilePicUrl;
    return item;
}

#pragma mark - Manual-seen chats list

@interface MGDirectManualSeenThreadsViewController : MGUserListViewController
@property (nonatomic, assign) BOOL manualSeenEnabled;
@end

@implementation MGDirectManualSeenThreadsViewController

- (instancetype)init {
    if ((self = [super init])) {
        _manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
        self.title = MGDirectManualSeenListTitle(_manualSeenEnabled);
        self.showsAddButton = YES;
        self.infoText = MGDirectManualSeenListHelpText(_manualSeenEnabled);
        self.emptyTitle = MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_CHATS_YET_TEXT");
        self.emptySubtitle = _manualSeenEnabled
                                 ? MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADD_CHATS_SHOULD_KEEP_INSTAGRAM_S_NORMAL_SEEN_BEHAVIOR_TEXT")
                                 : MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADD_CHATS_REQUIRE_EYE_BUTTON_MARK_SEEN_TEXT");
    }
    return self;
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSArray<NSDictionary *> *threads = [MGDirectManualSeenThreadList(self.manualSeenEnabled) sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSNumber *aAdded = [a[@"addedAt"] respondsToSelector:@selector(compare:)] ? a[@"addedAt"] : @0;
        NSNumber *bAdded = [b[@"addedAt"] respondsToSelector:@selector(compare:)] ? b[@"addedAt"] : @0;
        return [bAdded compare:aAdded];
    }];

    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in threads)
        [items addObject:MGDirectUserListItemForThreadEntry(entry)];
    return items;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    self.title = [NSString stringWithFormat:@"%lu %@", (unsigned long)count, MGDirectManualSeenListModeTitle(self.manualSeenEnabled)];
}

- (void)didSelectItem:(MGUserListItem *)item {
    MGDirectOpenProfileForThreadEntry(item.representedObject);
}

- (void)didDeleteItem:(MGUserListItem *)item {
    NSDictionary *entry = item.representedObject;
    NSString *threadId = [entry[@"threadId"] isKindOfClass:[NSString class]] ? entry[@"threadId"] : nil;
    if (threadId.length == 0)
        return;
    NSString *threadName = MGDirectDisplayNameForThreadEntry(entry) ?: MGL(@"MESSAGES_DIRECT_AUTO_SAVE_UNKNOWN_CHAT_TEXT");
    MGDirectRemoveManualSeenThreadId(threadId, self.manualSeenEnabled);
    MGNotify(kMGNotificationDirectThreadSeenRule,
              [NSString stringWithFormat:MGL(@"COMMON_REMOVED_VALUE_FORMAT"), threadName],
              MGDirectManualSeenListTitle(self.manualSeenEnabled),
              @"circle_check_filled",
              MGNotificationToneSuccess);
    [self reloadItems];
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
                                                         message:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ENTER_INSTAGRAM_USERNAME_DM_THREAD_TEXT")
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

    MGLog(@"Messages", @"[MartyGram MessagesSeen] Settings add chat lookup started username=%@ list=%@",
           username, MGDirectManualSeenListTitle(self.manualSeenEnabled));

    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI resolveUserForUsername:username
                                  completion:^(NSDictionary *user, NSError *error) {
                                      __strong typeof(weakSelf) strongSelf = weakSelf;
                                      if (!strongSelf)
                                          return;
                                      if (![user isKindOfClass:[NSDictionary class]] || error) {
                                          MGLog(@"Messages", @"[MartyGram MessagesSeen] Settings add chat user lookup failed username=%@ error=%@", username, error);
                                          [strongSelf presentError:[NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USER_VALUE_NOT_FOUND_FORMAT"), username]];
                                          return;
                                      }
                                      NSString *pk = MGDirectStringFromValue(user[@"pk"] ?: user[@"id"]);
                                      NSString *resolvedUsername = MGDirectStringFromValue(user[@"username"]) ?: username;
                                      NSString *fullName = MGDirectStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @"";
                                      NSString *profilePicUrl = MGDirectStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]);
                                      if (pk.length == 0) {
                                          MGLog(@"Messages", @"[MartyGram MessagesSeen] Settings add chat user lookup missing pk username=%@ response=%@", username, user);
                                          [strongSelf presentError:MGL(@"MESSAGES_DIRECT_SEEN_USER_ID_UNRESOLVED_ERROR")];
                                          return;
                                      }
                                      [strongSelf resolveThreadForPK:pk username:resolvedUsername fullName:fullName profilePicUrl:profilePicUrl];
                                  }];
}

- (void)resolveThreadForPK:(NSString *)pk username:(NSString *)resolvedUsername fullName:(NSString *)fullName profilePicUrl:(NSString *)profilePicUrl {
    NSString *encodedRecipients = [[NSString stringWithFormat:@"[%@]", pk] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    __weak typeof(self) weakSelf = self;
    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"direct_v2/threads/get_by_participants/?recipient_users=%@", encodedRecipients]
                                      body:nil
                                completion:^(NSDictionary *threadResponse, NSError *threadError) {
                                    __strong typeof(weakSelf) innerSelf = weakSelf;
                                    if (!innerSelf)
                                        return;
                                    NSDictionary *thread = threadResponse[@"thread"];
                                    if (![thread isKindOfClass:[NSDictionary class]] || threadError) {
                                        MGLog(@"Messages", @"[MartyGram MessagesSeen] Settings add chat thread lookup failed username=%@ pk=%@ error=%@", resolvedUsername, pk, threadError);
                                        [innerSelf presentError:[NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_DM_THREAD_FOUND_VALUE_FORMAT"), resolvedUsername]];
                                        return;
                                    }
                                    NSString *threadId = MGDirectStringFromValue(thread[@"thread_id"] ?: thread[@"threadId"]);
                                    if (threadId.length == 0) {
                                        MGLog(@"Messages", @"[MartyGram MessagesSeen] Settings add chat thread lookup missing threadId username=%@ pk=%@ response=%@", resolvedUsername, pk, thread);
                                        [innerSelf presentError:[NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_DM_THREAD_FOUND_VALUE_FORMAT"), resolvedUsername]];
                                        return;
                                    }
                                    NSString *threadName = MGDirectStringFromValue(thread[@"thread_title"] ?: thread[@"threadName"]) ?: resolvedUsername;
                                    NSString *message = fullName.length > 0
                                                            ? [NSString stringWithFormat:@"@%@ (%@)", resolvedUsername, fullName]
                                                            : [@"@" stringByAppendingString:resolvedUsername];
                                    [MGIGAlertPresenter presentAlertFromViewController:innerSelf
                                                                                  title:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADD_LIST_QUESTION")
                                                                                message:message
                                                                                actions:@[
                                                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                                                style:MGIGAlertActionStyleCancel
                                                                                                              handler:nil],
                                                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                                                style:MGIGAlertActionStyleDefault
                                                                                                              handler:^{
                                                                                                                  NSMutableDictionary *usersEntry = [@{
                                                                                                                      @"pk" : pk,
                                                                                                                      @"username" : resolvedUsername,
                                                                                                                      @"fullName" : fullName,
                                                                                                                  } mutableCopy];
                                                                                                                  if (profilePicUrl.length > 0)
                                                                                                                      usersEntry[@"profilePicUrl"] = profilePicUrl;
                                                                                                                  MGDirectAddOrUpdateManualSeenThreadEntry(@{@"threadId" : threadId,
                                                                                                                                                              @"threadName" : threadName,
                                                                                                                                                              @"isGroup" : @(NO),
                                                                                                                                                              @"users" : @[ usersEntry.copy ] },
                                                                                                                                                            innerSelf.manualSeenEnabled);
                                                                                                                  MGNotify(kMGNotificationDirectThreadSeenRule,
                                                                                                                            [NSString stringWithFormat:MGL(@"MESSAGES_DIRECT_SEEN_CONTEXT_ADDED_VALUE_FORMAT"), threadName],
                                                                                                                            MGDirectManualSeenListTitle(innerSelf.manualSeenEnabled),
                                                                                                                            @"circle_check_filled",
                                                                                                                            MGNotificationToneSuccess);
                                                                                                                  [innerSelf reloadItems];
                                                                                                              }],
                                                                                ]];
                                }];
}

@end

UIViewController *MGDirectManualSeenListViewController(void) {
    return [[MGDirectManualSeenThreadsViewController alloc] init];
}
