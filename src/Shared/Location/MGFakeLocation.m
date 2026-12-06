#import "MGFakeLocation.h"

#import <os/lock.h>

#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../i18n/MGStrings.h"

NSNotificationName const MGFakeLocationDidChangeNotification = @"MGFakeLocationDidChangeNotification";

NSString *const kMGFakeLocationEnabledKey = @"msgs_fake_location";
NSString *const kMGFakeLocationPlaceKey = @"msgs_fake_location_place";
NSString *const kMGFakeLocationSavedPlacesKey = @"msgs_fake_location_saved_places";
NSString *const kMGFakeLocationMapButtonKey = @"msgs_fake_location_map_button";

// Instagram waits this long after its first forced upload before the map settles;
// a second pass catches the case where the first one raced its own session setup.
static const NSTimeInterval kMGFakeLocationSecondPushDelay = 1.0;

#pragma mark - Place

@implementation MGFakeLocationPlace

+ (instancetype)placeWithName:(NSString *)name address:(NSString *)address coordinate:(CLLocationCoordinate2D)coordinate {
    MGFakeLocationPlace *place = [MGFakeLocationPlace new];
    place.identifier = [NSUUID UUID].UUIDString;
    place.name = name ?: @"";
    place.address = address.length ? address : nil;
    place.coordinate = coordinate;
    return place;
}

+ (instancetype)placeFromDictionary:(id)dictionary {
    if (![dictionary isKindOfClass:[NSDictionary class]])
        return nil;
    NSDictionary *values = dictionary;
    id lat = values[@"lat"];
    id lon = values[@"lon"];
    if (![lat respondsToSelector:@selector(doubleValue)] || ![lon respondsToSelector:@selector(doubleValue)])
        return nil;
    CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake([lat doubleValue], [lon doubleValue]);
    if (!CLLocationCoordinate2DIsValid(coordinate))
        return nil;

    MGFakeLocationPlace *place = [MGFakeLocationPlace new];
    NSString *identifier = [values[@"id"] isKindOfClass:[NSString class]] ? values[@"id"] : nil;
    place.identifier = identifier.length ? identifier : [NSUUID UUID].UUIDString;
    place.name = [values[@"name"] isKindOfClass:[NSString class]] ? values[@"name"] : @"";
    NSString *address = [values[@"address"] isKindOfClass:[NSString class]] ? values[@"address"] : nil;
    place.address = address.length ? address : nil;
    place.coordinate = coordinate;
    return place;
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *values = [@{
        @"id" : self.identifier ?: [NSUUID UUID].UUIDString,
        @"name" : self.name ?: @"",
        @"lat" : @(self.coordinate.latitude),
        @"lon" : @(self.coordinate.longitude),
    } mutableCopy];
    if (self.address.length)
        values[@"address"] = self.address;
    return values;
}

- (NSString *)displaySubtitle {
    if (self.address.length)
        return self.address;
    NSNumberFormatter *formatter = [NSNumberFormatter new];
    formatter.locale = [MGUtils mg_activeFormattingLocale];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    formatter.minimumFractionDigits = 5;
    formatter.maximumFractionDigits = 5;
    NSString *lat = [formatter stringFromNumber:@(self.coordinate.latitude)] ?: @"";
    NSString *lon = [formatter stringFromNumber:@(self.coordinate.longitude)] ?: @"";
    return [NSString stringWithFormat:MGL(@"MESSAGES_FAKE_LOCATION_COORDINATE_FORMAT"), lat, lon];
}

@end

#pragma mark - Cache

// Written on the main thread, read from IG's location thread.
static os_unfair_lock sMGFakeLocationLock = OS_UNFAIR_LOCK_INIT;
static BOOL sMGFakeLocationCachedActive = NO;
static CLLocationCoordinate2D sMGFakeLocationCachedCoordinate;

@implementation MGFakeLocation

+ (void)load {
    // Account switches change which per-account place applies. The observer is
    // registered here rather than at hook install so the cache is right even when
    // the settings page is the first thing to touch it.
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:MGAccountDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          [MGFakeLocation reloadCache];
                                                          [[NSNotificationCenter defaultCenter] postNotificationName:MGFakeLocationDidChangeNotification object:nil];
                                                      }];
    });
}

+ (BOOL)isEnabled {
    return [MGUtils getBoolPref:kMGFakeLocationEnabledKey];
}

+ (MGFakeLocationPlace *)currentPlace {
    return [MGFakeLocationPlace placeFromDictionary:MGPreferenceObjectForKey(kMGFakeLocationPlaceKey)];
}

+ (BOOL)isActive {
    return [self isEnabled] && [self currentPlace] != nil;
}

+ (void)reloadCache {
    MGFakeLocationPlace *place = [self currentPlace];
    BOOL active = [self isEnabled] && place != nil;
    os_unfair_lock_lock(&sMGFakeLocationLock);
    sMGFakeLocationCachedActive = active;
    if (place)
        sMGFakeLocationCachedCoordinate = place.coordinate;
    os_unfair_lock_unlock(&sMGFakeLocationLock);
}

+ (CLLocation *)spoofedLocation {
    os_unfair_lock_lock(&sMGFakeLocationLock);
    BOOL active = sMGFakeLocationCachedActive;
    CLLocationCoordinate2D coordinate = sMGFakeLocationCachedCoordinate;
    os_unfair_lock_unlock(&sMGFakeLocationLock);
    if (!active)
        return nil;
    // A fresh timestamp on every read: IG discards fixes it considers stale, and a
    // tight accuracy keeps it from waiting on a better one.
    return [[CLLocation alloc] initWithCoordinate:coordinate
                                         altitude:0.0
                               horizontalAccuracy:5.0
                                 verticalAccuracy:5.0
                                        timestamp:[NSDate date]];
}

+ (void)mg_commitChangePushing:(BOOL)push {
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self reloadCache];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGFakeLocationDidChangeNotification object:nil];
    if (push)
        [self pushToFriendsMap];
}

+ (BOOL)setEnabled:(BOOL)enabled {
    if (enabled && ![self currentPlace])
        return NO;
    if (enabled == [self isEnabled])
        return YES;
    MGPreferenceSetObject(@(enabled), kMGFakeLocationEnabledKey);
    // Switching off pushes too, so friends see the real location again right away
    // instead of the fake one lingering until IG's next scheduled upload.
    [self mg_commitChangePushing:YES];
    return YES;
}

+ (void)applyPlace:(MGFakeLocationPlace *)place enable:(BOOL)enable {
    if (!place)
        return;
    MGPreferenceSetObject([place dictionaryRepresentation], kMGFakeLocationPlaceKey);
    if (enable)
        MGPreferenceSetObject(@YES, kMGFakeLocationEnabledKey);
    [self mg_commitChangePushing:[self isEnabled]];
}

#pragma mark Saved places

+ (NSArray<MGFakeLocationPlace *> *)savedPlaces {
    id stored = MGPreferenceObjectForKey(kMGFakeLocationSavedPlacesKey);
    if (![stored isKindOfClass:[NSArray class]])
        return @[];
    NSMutableArray<MGFakeLocationPlace *> *places = [NSMutableArray array];
    for (id entry in (NSArray *)stored) {
        MGFakeLocationPlace *place = [MGFakeLocationPlace placeFromDictionary:entry];
        if (place)
            [places addObject:place];
    }
    return places;
}

+ (void)mg_storeSavedPlaces:(NSArray<MGFakeLocationPlace *> *)places {
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:places.count];
    for (MGFakeLocationPlace *place in places)
        [values addObject:[place dictionaryRepresentation]];
    MGPreferenceSetObject(values, kMGFakeLocationSavedPlacesKey);
    [self mg_commitChangePushing:NO];
}

+ (void)addSavedPlace:(MGFakeLocationPlace *)place {
    if (!place)
        return;
    NSMutableArray *places = [[self savedPlaces] mutableCopy];
    [places addObject:place];
    [self mg_storeSavedPlaces:places];
}

+ (void)removeSavedPlaceWithIdentifier:(NSString *)identifier {
    NSMutableArray *places = [[self savedPlaces] mutableCopy];
    NSIndexSet *matches = [places indexesOfObjectsPassingTest:^BOOL(MGFakeLocationPlace *place, __unused NSUInteger idx, __unused BOOL *stop) {
        return [place.identifier isEqualToString:identifier];
    }];
    if (matches.count == 0)
        return;
    [places removeObjectsAtIndexes:matches];
    [self mg_storeSavedPlaces:places];
}

+ (void)renameSavedPlaceWithIdentifier:(NSString *)identifier toName:(NSString *)name {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0)
        return;
    NSArray<MGFakeLocationPlace *> *places = [self savedPlaces];
    BOOL renamedCurrent = NO;
    for (MGFakeLocationPlace *place in places) {
        if (![place.identifier isEqualToString:identifier])
            continue;
        renamedCurrent = [self savedPlaceMatchesCurrent:place];
        place.name = trimmed;
    }
    [self mg_storeSavedPlaces:places];
    if (renamedCurrent) {
        MGFakeLocationPlace *current = [self currentPlace];
        current.name = trimmed;
        MGPreferenceSetObject([current dictionaryRepresentation], kMGFakeLocationPlaceKey);
        [self mg_commitChangePushing:NO];
    }
}

+ (BOOL)savedPlaceMatchesCurrent:(MGFakeLocationPlace *)place {
    MGFakeLocationPlace *current = [self currentPlace];
    if (!current || !place)
        return NO;
    if ([current.identifier isEqualToString:place.identifier])
        return YES;
    // Coordinates are compared at roughly a metre so a place re-applied from the
    // picker still reads as the saved one it came from.
    return fabs(current.coordinate.latitude - place.coordinate.latitude) < 1e-5 &&
           fabs(current.coordinate.longitude - place.coordinate.longitude) < 1e-5;
}

#pragma mark Friends Map push

static id MGFakeLocationFriendsMapService(void) {
    id session = [MGUtils activeUserSession];
    SEL selector = NSSelectorFromString(@"friendsMapService");
    if (!session || ![session respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(session, selector);
}

// The service's completions are Swift closures on some builds; hand it empty
// blocks rather than nil so a callee that invokes them unconditionally is safe.
static void MGFakeLocationRequestUpload(id service) {
    if (!service)
        return;
    SEL fetchSettings = NSSelectorFromString(@"_fetchSettingsAndUpdateLocationWithSource:completion:");
    if ([service respondsToSelector:fetchSettings]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(service, fetchSettings, @"APP_FOREGROUND", ^{
        });
    }
    SEL updateLocation = NSSelectorFromString(@"updateCurrentLocationWithCompletion:isSubscriptionUpdate:");
    if ([service respondsToSelector:updateLocation]) {
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(service, updateLocation, ^{
        }, NO);
    }
}

static void MGFakeLocationCollectStackViews(UIView *view, Class stackClass, NSMutableArray<UIView *> *found) {
    if ([view isKindOfClass:stackClass]) {
        [found addObject:view];
        return;
    }
    for (UIView *subview in view.subviews)
        MGFakeLocationCollectStackViews(subview, stackClass, found);
}

// Recentres an open Friends Map on the (now fake) self location through IG's own
// locate button, so the map shows where friends will see you.
static void MGFakeLocationRecentreOpenMaps(void) {
    Class stackClass = MGResolveIGClass(@"IGFriendsMapSecondaryButtonsStackController.IGFriendsMapSecondaryButtonsStackView", nil);
    SEL locate = NSSelectorFromString(@"didTapLocateButton");
    if (!stackClass || ![stackClass instancesRespondToSelector:locate])
        return;
    NSMutableArray<UIView *> *stacks = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]])
            continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.hidden)
                MGFakeLocationCollectStackViews(window, stackClass, stacks);
        }
    }
    for (UIView *stack in stacks) {
        if (stack.window)
            ((void (*)(id, SEL))objc_msgSend)(stack, locate);
    }
}

+ (void)pushToFriendsMap {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self pushToFriendsMap];
        });
        return;
    }
    id service = MGFakeLocationFriendsMapService();
    if (!service) {
        MGLog(@"FakeLocation", @"[MartyGram] No Friends Map service on this session; upload waits for Instagram");
        return;
    }
    MGLog(@"FakeLocation", @"[MartyGram] Requesting Friends Map upload (active=%@)", [self isActive] ? @"YES" : @"NO");
    MGFakeLocationRequestUpload(service);
    __weak id weakService = service;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGFakeLocationSecondPushDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MGFakeLocationRequestUpload(weakService);
        MGFakeLocationRecentreOpenMaps();
    });
}

@end
