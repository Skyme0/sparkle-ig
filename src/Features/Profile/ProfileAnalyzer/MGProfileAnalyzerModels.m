#import "MGProfileAnalyzerModels.h"
#import <objc/runtime.h>

// Reads a value from an IGUser's `_fieldCache` dict, walking the superclass
// chain to find the ivar. Returns nil for missing keys and NSNull.
static id mgFieldCacheValue(id obj, NSString *key) {
    if (!obj || !key)
        return nil;
    Ivar fcIvar = NULL;
    for (Class c = [obj class]; c && !fcIvar; c = class_getSuperclass(c)) {
        fcIvar = class_getInstanceVariable(c, "_fieldCache");
    }
    if (!fcIvar)
        return nil;
    NSDictionary *fc = object_getIvar(obj, fcIvar);
    if (![fc isKindOfClass:[NSDictionary class]])
        return nil;
    id v = fc[key];
    if (!v || [v isKindOfClass:[NSNull class]])
        return nil;
    return v;
}

static NSString *mgStringFromValue(id value) {
    if ([value isKindOfClass:[NSString class]])
        return value;
    if ([value respondsToSelector:@selector(stringValue)])
        return [value stringValue];
    return nil;
}

#pragma mark - User

@implementation MGProfileAnalyzerUser

+ (instancetype)userFromAPIDict:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]])
        return nil;
    NSString *pk = mgStringFromValue(d[@"pk"] ?: d[@"pk_id"] ?
                                                              : d[@"id"]);
    if (!pk.length)
        return nil;

    MGProfileAnalyzerUser *u = [self new];
    u.pk = pk;
    u.username = [d[@"username"] isKindOfClass:[NSString class]] ? d[@"username"] : @"";
    u.fullName = [d[@"full_name"] isKindOfClass:[NSString class]] ? d[@"full_name"] : nil;
    u.profilePicURL = [d[@"profile_pic_url"] isKindOfClass:[NSString class]] ? d[@"profile_pic_url"] : nil;
    u.profilePicID = mgStringFromValue(d[@"profile_pic_id"]);
    u.isPrivate = [d[@"is_private"] boolValue];
    u.isVerified = [d[@"is_verified"] boolValue];
    return u;
}

+ (instancetype)userFromIGUserObject:(id)igUser {
    if (!igUser)
        return nil;
    NSString *pk = mgStringFromValue(mgFieldCacheValue(igUser, @"strong_id__")
                                          ?: mgFieldCacheValue(igUser, @"pk")
                                             ?
                                             : mgFieldCacheValue(igUser, @"pk_id"));
    if (!pk.length)
        return nil;

    MGProfileAnalyzerUser *u = [self new];
    u.pk = pk;
    id un = mgFieldCacheValue(igUser, @"username");
    u.username = [un isKindOfClass:[NSString class]] ? un : @"";
    id fn = mgFieldCacheValue(igUser, @"full_name");
    if ([fn isKindOfClass:[NSString class]])
        u.fullName = fn;
    id pic = mgFieldCacheValue(igUser, @"profile_pic_url");
    if ([pic isKindOfClass:[NSString class]])
        u.profilePicURL = pic;
    u.profilePicID = mgStringFromValue(mgFieldCacheValue(igUser, @"profile_pic_id"));
    u.isPrivate = [mgFieldCacheValue(igUser, @"is_private") boolValue];
    u.isVerified = [mgFieldCacheValue(igUser, @"is_verified") boolValue];
    return u;
}

+ (instancetype)userFromJSONDict:(NSDictionary *)d {
    if (![d[@"pk"] isKindOfClass:[NSString class]])
        return nil;
    MGProfileAnalyzerUser *u = [self new];
    u.pk = d[@"pk"];
    u.username = [d[@"username"] isKindOfClass:[NSString class]] ? d[@"username"] : @"";
    u.fullName = [d[@"full_name"] isKindOfClass:[NSString class]] ? d[@"full_name"] : nil;
    u.profilePicURL = [d[@"profile_pic_url"] isKindOfClass:[NSString class]] ? d[@"profile_pic_url"] : nil;
    u.profilePicID = [d[@"profile_pic_id"] isKindOfClass:[NSString class]] ? d[@"profile_pic_id"] : nil;
    u.isPrivate = [d[@"is_private"] boolValue];
    u.isVerified = [d[@"is_verified"] boolValue];
    return u;
}

- (NSDictionary *)toJSONDict {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"pk"] = self.pk ?: @"";
    d[@"username"] = self.username ?: @"";
    if (self.fullName)
        d[@"full_name"] = self.fullName;
    if (self.profilePicURL)
        d[@"profile_pic_url"] = self.profilePicURL;
    if (self.profilePicID)
        d[@"profile_pic_id"] = self.profilePicID;
    d[@"is_private"] = @(self.isPrivate);
    d[@"is_verified"] = @(self.isVerified);
    return d;
}

- (id)copyWithZone:(NSZone *)zone {
    MGProfileAnalyzerUser *u = [MGProfileAnalyzerUser new];
    u.pk = self.pk;
    u.username = self.username;
    u.fullName = self.fullName;
    u.profilePicURL = self.profilePicURL;
    u.profilePicID = self.profilePicID;
    u.isPrivate = self.isPrivate;
    u.isVerified = self.isVerified;
    return u;
}

- (NSUInteger)hash {
    return self.pk.hash;
}
- (BOOL)isEqual:(id)other {
    if (other == self)
        return YES;
    if (![other isKindOfClass:[MGProfileAnalyzerUser class]])
        return NO;
    return [self.pk isEqualToString:((MGProfileAnalyzerUser *)other).pk];
}

@end

#pragma mark - Visit

@implementation MGProfileAnalyzerVisit

+ (instancetype)visitFromJSONDict:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]])
        return nil;
    NSDictionary *userDict = d[@"user"];
    if (![userDict isKindOfClass:[NSDictionary class]])
        return nil;
    MGProfileAnalyzerUser *u = [MGProfileAnalyzerUser userFromJSONDict:userDict];
    if (!u)
        return nil;
    double first = [d[@"first_seen"] doubleValue];
    double last = [d[@"last_seen"] doubleValue];
    if (last <= 0)
        last = [[NSDate date] timeIntervalSince1970]; // legacy zero -> "now"
    if (first <= 0)
        first = last;
    MGProfileAnalyzerVisit *v = [self new];
    v.user = u;
    v.firstSeen = [NSDate dateWithTimeIntervalSince1970:first];
    v.lastSeen = [NSDate dateWithTimeIntervalSince1970:last];
    v.visitCount = MAX(1, [d[@"visit_count"] integerValue]);
    return v;
}

- (NSDictionary *)toJSONDict {
    return @{
        @"user" : [self.user toJSONDict],
        @"first_seen" : @([self.firstSeen timeIntervalSince1970]),
        @"last_seen" : @([self.lastSeen timeIntervalSince1970]),
        @"visit_count" : @(self.visitCount),
    };
}

@end

#pragma mark - Snapshot

@implementation MGProfileAnalyzerSnapshot

+ (instancetype)snapshotFromJSONDict:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]])
        return nil;
    if (![d[@"self_pk"] isKindOfClass:[NSString class]])
        return nil;
    MGProfileAnalyzerSnapshot *s = [self new];
    s.scanDate = [NSDate dateWithTimeIntervalSince1970:[d[@"scan_date"] doubleValue]];
    s.selfPK = d[@"self_pk"];
    s.selfUsername = [d[@"self_username"] isKindOfClass:[NSString class]] ? d[@"self_username"] : nil;
    s.selfFullName = [d[@"self_full_name"] isKindOfClass:[NSString class]] ? d[@"self_full_name"] : nil;
    s.selfProfilePicURL = [d[@"self_profile_pic_url"] isKindOfClass:[NSString class]] ? d[@"self_profile_pic_url"] : nil;
    s.followerCount = [d[@"follower_count"] integerValue];
    s.followingCount = [d[@"following_count"] integerValue];
    s.mediaCount = [d[@"media_count"] integerValue];

    NSMutableArray *f = [NSMutableArray array];
    if ([d[@"followers"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *u in d[@"followers"]) {
            MGProfileAnalyzerUser *user = [MGProfileAnalyzerUser userFromJSONDict:u];
            if (user)
                [f addObject:user];
        }
    }
    s.followers = f;

    NSMutableArray *g = [NSMutableArray array];
    if ([d[@"following"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *u in d[@"following"]) {
            MGProfileAnalyzerUser *user = [MGProfileAnalyzerUser userFromJSONDict:u];
            if (user)
                [g addObject:user];
        }
    }
    s.following = g;
    return s;
}

- (NSDictionary *)toJSONDict {
    NSMutableArray *f = [NSMutableArray arrayWithCapacity:self.followers.count];
    for (MGProfileAnalyzerUser *u in self.followers)
        [f addObject:[u toJSONDict]];
    NSMutableArray *g = [NSMutableArray arrayWithCapacity:self.following.count];
    for (MGProfileAnalyzerUser *u in self.following)
        [g addObject:[u toJSONDict]];

    return @{
        @"scan_date" : @([self.scanDate timeIntervalSince1970]),
        @"self_pk" : self.selfPK ?: @"",
        @"self_username" : self.selfUsername ?: @"",
        @"self_full_name" : self.selfFullName ?: @"",
        @"self_profile_pic_url" : self.selfProfilePicURL ?: @"",
        @"follower_count" : @(self.followerCount),
        @"following_count" : @(self.followingCount),
        @"media_count" : @(self.mediaCount),
        @"followers" : f,
        @"following" : g,
    };
}

@end

#pragma mark - Profile change

@implementation MGProfileAnalyzerProfileChange
- (BOOL)usernameChanged {
    return ![(self.previous.username ?: @"") isEqualToString:(self.current.username ?: @"")];
}
- (BOOL)fullNameChanged {
    return ![(self.previous.fullName ?: @"") isEqualToString:(self.current.fullName ?: @"")];
}
// Compare profile_pic_id (stable per upload); URL diffing is useless because
// IG rotates the CDN host per request. Skip when either side lacks the id.
- (BOOL)profilePicChanged {
    NSString *a = self.previous.profilePicID;
    NSString *b = self.current.profilePicID;
    if (!a.length || !b.length)
        return NO;
    return ![a isEqualToString:b];
}
@end

#pragma mark - Report

@implementation MGProfileAnalyzerReport

static NSArray *mgSubtract(NSArray *a, NSSet *bSet) {
    if (!a.count)
        return @[];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:a.count];
    for (MGProfileAnalyzerUser *u in a)
        if (![bSet containsObject:u])
            [out addObject:u];
    return out;
}

static NSArray *mgIntersect(NSArray *a, NSSet *bSet) {
    if (!a.count)
        return @[];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:a.count];
    for (MGProfileAnalyzerUser *u in a)
        if ([bSet containsObject:u])
            [out addObject:u];
    return out;
}

+ (MGProfileAnalyzerReport *)reportFromCurrent:(MGProfileAnalyzerSnapshot *)current
                                       previous:(MGProfileAnalyzerSnapshot *)previous {
    MGProfileAnalyzerReport *r = [self new];
    r.current = current;
    r.previous = previous;
    r.mutualFollowers = @[];
    r.notFollowingYouBack = @[];
    r.youDontFollowBack = @[];
    r.recentFollowers = @[];
    r.lostFollowers = @[];
    r.youStartedFollowing = @[];
    r.youUnfollowed = @[];
    r.profileUpdates = @[];
    if (!current)
        return r;

    NSSet *followersSet = [NSSet setWithArray:current.followers];
    NSSet *followingSet = [NSSet setWithArray:current.following];

    r.mutualFollowers = mgIntersect(current.followers, followingSet);
    r.notFollowingYouBack = mgSubtract(current.following, followersSet);
    r.youDontFollowBack = mgSubtract(current.followers, followingSet);

    if (previous) {
        NSSet *prevFollowers = [NSSet setWithArray:previous.followers];
        NSSet *prevFollowing = [NSSet setWithArray:previous.following];
        r.recentFollowers = mgSubtract(current.followers, prevFollowers);
        r.lostFollowers = mgSubtract(previous.followers, followersSet);
        r.youStartedFollowing = mgSubtract(current.following, prevFollowing);
        r.youUnfollowed = mgSubtract(previous.following, followingSet);

        // Same pk in both snapshots, any tracked field differs.
        NSMutableDictionary *prevByPK = [NSMutableDictionary dictionary];
        for (MGProfileAnalyzerUser *u in previous.followers)
            prevByPK[u.pk] = u;
        for (MGProfileAnalyzerUser *u in previous.following)
            prevByPK[u.pk] = u;

        NSMutableArray *updates = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        NSArray *currentAll = [current.followers arrayByAddingObjectsFromArray:current.following];
        for (MGProfileAnalyzerUser *u in currentAll) {
            if ([seen containsObject:u.pk])
                continue;
            [seen addObject:u.pk];
            MGProfileAnalyzerUser *prev = prevByPK[u.pk];
            if (!prev)
                continue;
            MGProfileAnalyzerProfileChange *ch = [MGProfileAnalyzerProfileChange new];
            ch.previous = prev;
            ch.current = u;
            if (ch.usernameChanged || ch.fullNameChanged || ch.profilePicChanged)
                [updates addObject:ch];
        }
        r.profileUpdates = updates;
    }
    return r;
}

@end

#pragma mark - Change event

@implementation MGProfileAnalyzerChangeEvent

- (NSString *)eventID {
    return [NSString stringWithFormat:@"%ld|%@|%.0f",
                                      (long)self.type, self.user.pk ?: @"", [self.date timeIntervalSince1970]];
}

- (MGProfileAnalyzerProfileChange *)asProfileChange {
    if (self.type != MGPAChangeTypeProfileUpdate || !self.previousUser)
        return nil;
    MGProfileAnalyzerProfileChange *ch = [MGProfileAnalyzerProfileChange new];
    ch.previous = self.previousUser;
    ch.current = self.user;
    return ch;
}

+ (instancetype)eventFromJSONDict:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]])
        return nil;
    MGProfileAnalyzerUser *u = [MGProfileAnalyzerUser userFromJSONDict:d[@"user"]];
    if (!u)
        return nil;
    MGProfileAnalyzerChangeEvent *e = [self new];
    e.type = [d[@"type"] integerValue];
    e.user = u;
    e.previousUser = [MGProfileAnalyzerUser userFromJSONDict:d[@"previous_user"]]; // nil-safe
    e.date = [NSDate dateWithTimeIntervalSince1970:[d[@"date"] doubleValue]];
    e.seen = [d[@"seen"] boolValue];
    return e;
}

- (NSDictionary *)toJSONDict {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"type"] = @(self.type);
    d[@"user"] = [self.user toJSONDict];
    if (self.previousUser)
        d[@"previous_user"] = [self.previousUser toJSONDict];
    d[@"date"] = @([self.date timeIntervalSince1970]);
    d[@"seen"] = @(self.seen);
    return d;
}

+ (MGProfileAnalyzerChangeEvent *)eventOfType:(MGPAChangeType)type
                                          user:(MGProfileAnalyzerUser *)user
                                          date:(NSDate *)date {
    MGProfileAnalyzerChangeEvent *e = [self new];
    e.type = type;
    e.user = user;
    e.date = date;
    e.seen = NO;
    return e;
}

+ (NSArray<MGProfileAnalyzerChangeEvent *> *)eventsFromReport:(MGProfileAnalyzerReport *)report
                                                          date:(NSDate *)date {
    if (!date)
        date = [NSDate date];
    NSMutableArray<MGProfileAnalyzerChangeEvent *> *out = [NSMutableArray array];
    for (MGProfileAnalyzerUser *u in report.recentFollowers)
        [out addObject:[self eventOfType:MGPAChangeTypeNewFollower user:u date:date]];
    for (MGProfileAnalyzerUser *u in report.lostFollowers)
        [out addObject:[self eventOfType:MGPAChangeTypeLostFollower user:u date:date]];
    for (MGProfileAnalyzerUser *u in report.youStartedFollowing)
        [out addObject:[self eventOfType:MGPAChangeTypeStartedFollowing user:u date:date]];
    for (MGProfileAnalyzerUser *u in report.youUnfollowed)
        [out addObject:[self eventOfType:MGPAChangeTypeUnfollowed user:u date:date]];
    for (MGProfileAnalyzerProfileChange *ch in report.profileUpdates) {
        MGProfileAnalyzerChangeEvent *e = [self eventOfType:MGPAChangeTypeProfileUpdate user:ch.current date:date];
        e.previousUser = ch.previous;
        [out addObject:e];
    }
    return out;
}

@end
