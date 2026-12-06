#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Where a destination may be offered. A screen that only makes sense as an
/// action (opening the clipboard link) is not offered as a tab, and a screen
/// MartyGram cannot host inside a tab is not offered there either.
typedef NS_OPTIONS(NSUInteger, MGDestinationPlacement) {
    MGDestinationPlacementHold = 1 << 0,
    MGDestinationPlacementHeaderButton = 1 << 1,
    MGDestinationPlacementTab = 1 << 2,
};

typedef NS_ENUM(NSInteger, MGDestinationGroup) {
    MGDestinationGroupMartyGram = 0,
    MGDestinationGroupInstagram,
    MGDestinationGroupAction,
};

FOUNDATION_EXPORT NSString *const MGDestinationSettings;
FOUNDATION_EXPORT NSString *const MGDestinationGallery;
FOUNDATION_EXPORT NSString *const MGDestinationAnalyzer;
FOUNDATION_EXPORT NSString *const MGDestinationDeletedMessages;
FOUNDATION_EXPORT NSString *const MGDestinationDownloads;
FOUNDATION_EXPORT NSString *const MGDestinationSavedInstants;
FOUNDATION_EXPORT NSString *const MGDestinationInstagramSaved;
FOUNDATION_EXPORT NSString *const MGDestinationClipboardLink;
FOUNDATION_EXPORT NSString *const MGDestinationClipboardLinkOrUsername;

/// One screen or action that MartyGram can open from a shortcut: a tab hold, the
/// feed header button, or a tab of its own.
@interface MGDestination : NSObject
/// Stable identifier, stored in preferences. Never rename one.
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *title;
/// The title where space is tight (the chosen value beside a row). Same as
/// `title` unless the destination gives a shorter one.
@property (nonatomic, copy, readonly) NSString *shortTitle;
/// Settings icon name (MGSettingsIcon / the asset map).
@property (nonatomic, copy, readonly) NSString *iconName;
@property (nonatomic, readonly) MGDestinationGroup group;
@property (nonatomic, readonly) MGDestinationPlacement placements;
/// Opens the destination. `window` is the window the shortcut fired in, when known.
- (void)openFromWindow:(nullable UIWindow *)window;
/// A fresh root controller for hosting the screen inside a tab, or nil when the
/// destination has no tab presentation of its own.
- (nullable UIViewController *)makeTabRootViewController;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// Every destination, in display order: MartyGram screens, then Instagram's, then actions.
NSArray<MGDestination *> *MGAllDestinations(void);
NSArray<MGDestination *> *MGDestinationsForPlacement(MGDestinationPlacement placement);
MGDestination *_Nullable MGDestinationForIdentifier(NSString *_Nullable identifier);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
