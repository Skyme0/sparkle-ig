#import "MGProtectedAccounts.h"

static NSSet<NSString *> *MGProtectedUsernameSet(void) {
    static NSSet<NSString *> *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithObjects:@"_martil._", nil];
    });
    return set;
}

BOOL MGIsProtectedUsername(NSString *username) {
    if (username.length == 0)
        return NO;
    return [MGProtectedUsernameSet() containsObject:username.lowercaseString];
}

static NSMutableSet<NSString *> *MGProtectedPKCache(void) {
    static NSMutableSet<NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableSet set];
    });
    return cache;
}

void MGRegisterProtectedAccountIdentity(NSString *pk, NSString *username) {
    if (pk.length == 0 || !MGIsProtectedUsername(username))
        return;
    @synchronized(MGProtectedPKCache()) {
        [MGProtectedPKCache() addObject:pk];
    }
}

BOOL MGIsProtectedPK(NSString *pk) {
    if (pk.length == 0)
        return NO;
    @synchronized(MGProtectedPKCache()) {
        return [MGProtectedPKCache() containsObject:pk];
    }
}

static NSMutableSet<NSString *> *MGProtectedScopeCache(void) {
    static NSMutableSet<NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableSet set];
    });
    return cache;
}

void MGRegisterProtectedScope(NSString *scopeId, NSArray<NSDictionary *> *users) {
    if (scopeId.length == 0 || !MGUsersIncludeProtectedAccount(users))
        return;
    @synchronized(MGProtectedScopeCache()) {
        [MGProtectedScopeCache() addObject:scopeId];
    }
}

BOOL MGIsProtectedScope(NSString *scopeId) {
    if (scopeId.length == 0)
        return NO;
    @synchronized(MGProtectedScopeCache()) {
        return [MGProtectedScopeCache() containsObject:scopeId];
    }
}

BOOL MGUsersIncludeProtectedAccount(NSArray<NSDictionary *> *users) {
    if (![users isKindOfClass:NSArray.class])
        return NO;
    BOOL found = NO;
    for (NSDictionary *user in users) {
        if (![user isKindOfClass:NSDictionary.class])
            continue;
        NSString *username = [user[@"username"] isKindOfClass:NSString.class] ? user[@"username"] : nil;
        if (!MGIsProtectedUsername(username))
            continue;
        NSString *pk = [user[@"pk"] isKindOfClass:NSString.class] ? user[@"pk"] : nil;
        MGRegisterProtectedAccountIdentity(pk, username);
        found = YES;
    }
    return found;
}
