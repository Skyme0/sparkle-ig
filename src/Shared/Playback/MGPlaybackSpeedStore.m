#import "MGPlaybackSpeedStore.h"

#import "../../Utils.h"
#import "../i18n/MGStrings.h"

NSNotificationName const MGPlaybackSpeedDidChangeNotification = @"MGPlaybackSpeedDidChangeNotification";

// Instagram's players don't go below half speed (its own speed options stop at 0.5x).
double const MGPlaybackSpeedMinimum = 0.5;
double const MGPlaybackSpeedMaximum = 2.0;
double const MGPlaybackSpeedStep = 0.25;

// In-memory state per surface. Session speed lives until the viewer closes; the
// video speed is bound to one model object and never outlives it.
typedef struct {
    double sessionSpeed;
    double videoSpeed;
} MGPlaybackSpeedState;

static MGPlaybackSpeedState sMGPlaybackSpeedStates[2] = {{1.0, 1.0}, {1.0, 1.0}};
static __weak id sMGPlaybackStoriesVideoItem = nil;
static __weak id sMGPlaybackReelsVideoItem = nil;

static NSInteger MGPlaybackSurfaceIndex(MGPlaybackSurface surface) {
    return surface == MGPlaybackSurfaceReels ? 1 : 0;
}

static id MGPlaybackVideoItem(MGPlaybackSurface surface) {
    return surface == MGPlaybackSurfaceReels ? sMGPlaybackReelsVideoItem : sMGPlaybackStoriesVideoItem;
}

static void MGPlaybackSetVideoItem(MGPlaybackSurface surface, id item) {
    if (surface == MGPlaybackSurfaceReels)
        sMGPlaybackReelsVideoItem = item;
    else
        sMGPlaybackStoriesVideoItem = item;
}

static NSString *MGPlaybackSurfacePrefix(MGPlaybackSurface surface) {
    return surface == MGPlaybackSurfaceReels ? @"reels" : @"stories";
}

static NSString *MGPlaybackSavedSpeedKey(MGPlaybackSurface surface) {
    return [MGPlaybackSurfacePrefix(surface) stringByAppendingString:@"_playback_saved_speed"];
}

static void MGPlaybackSpeedPostChange(MGPlaybackSurface surface) {
    void (^post)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGPlaybackSpeedDidChangeNotification object:@(surface)];
    };
    if ([NSThread isMainThread])
        post();
    else
        dispatch_async(dispatch_get_main_queue(), post);
}

BOOL MGPlaybackControlsEnabled(MGPlaybackSurface surface) {
    return [MGUtils getBoolPref:[MGPlaybackSurfacePrefix(surface) stringByAppendingString:@"_playback_controls"]];
}

NSString *MGPlaybackSpeedScopePreferenceKey(MGPlaybackSurface surface) {
    return [MGPlaybackSurfacePrefix(surface) stringByAppendingString:@"_playback_speed_scope"];
}

NSString *MGPlaybackSpeedScopeValue(MGPlaybackSpeedScope scope) {
    switch (scope) {
        case MGPlaybackSpeedScopeVideo:
            return @"video";
        case MGPlaybackSpeedScopeAlways:
            return @"always";
        case MGPlaybackSpeedScopeSession:
        default:
            return @"session";
    }
}

MGPlaybackSpeedScope MGPlaybackSpeedCurrentScope(MGPlaybackSurface surface) {
    NSString *value = [MGUtils getStringPref:MGPlaybackSpeedScopePreferenceKey(surface)];
    if ([value isEqualToString:@"video"])
        return MGPlaybackSpeedScopeVideo;
    if ([value isEqualToString:@"always"])
        return MGPlaybackSpeedScopeAlways;
    return MGPlaybackSpeedScopeSession;
}

double MGPlaybackSpeedClamp(double speed) {
    if (!isfinite(speed) || speed <= 0.0)
        return 1.0;
    double stepped = round(speed / MGPlaybackSpeedStep) * MGPlaybackSpeedStep;
    return MIN(MGPlaybackSpeedMaximum, MAX(MGPlaybackSpeedMinimum, stepped));
}

BOOL MGPlaybackSpeedIsNormal(double speed) {
    return fabs(speed - 1.0) < 0.001;
}

static double MGPlaybackSavedSpeed(MGPlaybackSurface surface) {
    return MGPlaybackSpeedClamp([MGUtils getDoublePref:MGPlaybackSavedSpeedKey(surface)]);
}

double MGPlaybackSpeedEffective(MGPlaybackSurface surface, id item) {
    if (!MGPlaybackControlsEnabled(surface))
        return 1.0;

    NSInteger index = MGPlaybackSurfaceIndex(surface);
    switch (MGPlaybackSpeedCurrentScope(surface)) {
        case MGPlaybackSpeedScopeAlways:
            return MGPlaybackSavedSpeed(surface);
        case MGPlaybackSpeedScopeVideo: {
            id videoItem = MGPlaybackVideoItem(surface);
            return (item && videoItem == item) ? sMGPlaybackSpeedStates[index].videoSpeed : 1.0;
        }
        case MGPlaybackSpeedScopeSession:
        default:
            return sMGPlaybackSpeedStates[index].sessionSpeed;
    }
}

void MGPlaybackSpeedSetForItem(MGPlaybackSurface surface, double speed, id item) {
    speed = MGPlaybackSpeedClamp(speed);
    NSInteger index = MGPlaybackSurfaceIndex(surface);
    switch (MGPlaybackSpeedCurrentScope(surface)) {
        case MGPlaybackSpeedScopeAlways:
            MGPreferenceSetObject(@(speed), MGPlaybackSavedSpeedKey(surface));
            break;
        case MGPlaybackSpeedScopeVideo:
            MGPlaybackSetVideoItem(surface, item);
            sMGPlaybackSpeedStates[index].videoSpeed = speed;
            break;
        case MGPlaybackSpeedScopeSession:
        default:
            sMGPlaybackSpeedStates[index].sessionSpeed = speed;
            break;
    }
    MGPlaybackSpeedPostChange(surface);
}

void MGPlaybackSpeedSetScope(MGPlaybackSurface surface, MGPlaybackSpeedScope scope, id currentItem) {
    // Carry the speed the viewer is hearing right now into the new scope, so
    // switching the picker never changes playback on its own.
    double current = MGPlaybackSpeedEffective(surface, currentItem);
    NSInteger index = MGPlaybackSurfaceIndex(surface);

    MGPreferenceSetObject(MGPlaybackSpeedScopeValue(scope), MGPlaybackSpeedScopePreferenceKey(surface));
    if (scope != MGPlaybackSpeedScopeAlways)
        MGPreferenceSetObject(@(1.0), MGPlaybackSavedSpeedKey(surface));
    if (scope != MGPlaybackSpeedScopeSession)
        sMGPlaybackSpeedStates[index].sessionSpeed = 1.0;
    if (scope != MGPlaybackSpeedScopeVideo) {
        MGPlaybackSetVideoItem(surface, nil);
        sMGPlaybackSpeedStates[index].videoSpeed = 1.0;
    }

    MGPlaybackSpeedSetForItem(surface, current, currentItem);
}

void MGPlaybackSpeedEndSession(MGPlaybackSurface surface) {
    NSInteger index = MGPlaybackSurfaceIndex(surface);
    BOOL changed = !MGPlaybackSpeedIsNormal(sMGPlaybackSpeedStates[index].sessionSpeed) ||
                   MGPlaybackVideoItem(surface) != nil;
    sMGPlaybackSpeedStates[index].sessionSpeed = 1.0;
    sMGPlaybackSpeedStates[index].videoSpeed = 1.0;
    MGPlaybackSetVideoItem(surface, nil);
    if (changed)
        MGPlaybackSpeedPostChange(surface);
}

NSString *MGPlaybackSpeedLabel(double speed) {
    static NSNumberFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSNumberFormatter new];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        // Decimal separator follows MartyGram's interface language (restart-required,
        // so resolving it once is enough).
        formatter.locale = [MGUtils mg_activeFormattingLocale];
        formatter.minimumFractionDigits = 0;
        formatter.maximumFractionDigits = 2;
    });
    NSString *number = [formatter stringFromNumber:@(speed)] ?: [NSString stringWithFormat:@"%g", speed];
    return [NSString stringWithFormat:MGL(@"PLAYBACK_PANEL_SPEED_VALUE_FORMAT"), number];
}

NSArray<NSNumber *> *MGPlaybackSpeedPresets(void) {
    return @[ @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0 ];
}

NSString *MGPlaybackSpeedScopeTitle(MGPlaybackSpeedScope scope) {
    switch (scope) {
        case MGPlaybackSpeedScopeVideo:
            return MGL(@"PLAYBACK_PANEL_SCOPE_VIDEO");
        case MGPlaybackSpeedScopeAlways:
            return MGL(@"PLAYBACK_PANEL_SCOPE_ALWAYS");
        case MGPlaybackSpeedScopeSession:
        default:
            return MGL(@"PLAYBACK_PANEL_SCOPE_SESSION");
    }
}
