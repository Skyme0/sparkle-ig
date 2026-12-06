#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGPlaybackSurface) {
    MGPlaybackSurfaceStories = 0,
    MGPlaybackSurfaceReels,
};

/// How long a speed picked in the playback panel stays applied.
typedef NS_ENUM(NSInteger, MGPlaybackSpeedScope) {
    MGPlaybackSpeedScopeVideo = 0,
    MGPlaybackSpeedScopeSession,
    MGPlaybackSpeedScopeAlways,
};

/// Posted on the main queue whenever a surface's speed or scope changes. The
/// `object` is the surface as an NSNumber.
FOUNDATION_EXPORT NSNotificationName const MGPlaybackSpeedDidChangeNotification;

FOUNDATION_EXPORT double const MGPlaybackSpeedMinimum;
FOUNDATION_EXPORT double const MGPlaybackSpeedMaximum;
FOUNDATION_EXPORT double const MGPlaybackSpeedStep;

#ifdef __cplusplus
extern "C" {
#endif

/// The feature toggle for `surface` (`stories_playback_controls` / `reels_playback_controls`).
BOOL MGPlaybackControlsEnabled(MGPlaybackSurface surface);

NSString *MGPlaybackSpeedScopePreferenceKey(MGPlaybackSurface surface);
MGPlaybackSpeedScope MGPlaybackSpeedCurrentScope(MGPlaybackSurface surface);
void MGPlaybackSpeedSetScope(MGPlaybackSurface surface, MGPlaybackSpeedScope scope, id _Nullable currentItem);

/// The speed that should play for `item` (the story item or reel media model).
/// Returns 1.0 whenever the feature is off.
double MGPlaybackSpeedEffective(MGPlaybackSurface surface, id _Nullable item);

/// Records a speed picked for `item`, honouring the surface's current scope.
void MGPlaybackSpeedSetForItem(MGPlaybackSurface surface, double speed, id _Nullable item);

/// Ends a viewing session: session-scoped and video-scoped speeds fall back to 1x.
void MGPlaybackSpeedEndSession(MGPlaybackSurface surface);

double MGPlaybackSpeedClamp(double speed);
BOOL MGPlaybackSpeedIsNormal(double speed);

/// Localized "1.5×" style label.
NSString *MGPlaybackSpeedLabel(double speed);
NSArray<NSNumber *> *MGPlaybackSpeedPresets(void);
NSString *MGPlaybackSpeedScopeTitle(MGPlaybackSpeedScope scope);
/// Stored preference value for `scope` ("video" / "session" / "always").
NSString *MGPlaybackSpeedScopeValue(MGPlaybackSpeedScope scope);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
