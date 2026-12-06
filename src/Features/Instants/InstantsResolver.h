#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGInstantsResolvedSnap, MGInstantsResolverResult;

/// Primary resolution entry point. Called at action execution time only.
/// @param header The QuickSnap header view (used to locate stack view for active index).
/// @param reason Debug string: "media", "bulk", or "index".
MGInstantsResolverResult *MGInstantsResolveForHeader(UIView *header, NSString *reason);

/// Installs service/listener hooks. Called once at startup.
void MGInstallInstantsResolverHooks(void);

/// The snap currently on screen, resolved purely from the view hierarchy -- no snap
/// store, no tracked index. IG pops the displayed snap off the store, so the store
/// never contains the item being viewed; only the view knows. Pass any view in the
/// viewer's window. Returns nil when no snap is displayed or its media hasn't loaded
/// yet (callers should retry rather than treat it as "nothing to save").
MGInstantsResolvedSnap *MGInstantsResolveActiveSnapInView(UIView *viewInHierarchy);

/// Username of the instant currently on screen, read straight off the author label in
/// the view hierarchy. Deliberately separate from the full snap resolution above: this
/// touches no media at all, so it is cheap enough for menu construction, where
/// resolving the snap itself could fall back to re-encoding the screen.
NSString *MGInstantsResolveCurrentAuthorUsername(UIView *viewInHierarchy);

@interface MGInstantsResolvedSnap : NSObject
@property (nonatomic, strong) NSURL *martygramMediaURL;
@property (nonatomic, strong) NSURL *martygramPhotoURL;
@property (nonatomic, strong) NSURL *martygramVideoURL;
@property (nonatomic, assign) BOOL martygramIsVideo;
@property (nonatomic, copy) NSString *sourceUsername;
@property (nonatomic, copy) NSString *sourceMediaPK;
@property (nonatomic, copy) NSString *sourceMediaURLString;
@property (nonatomic, strong) NSDate *importPostedDate;
@property (nonatomic, strong) id backingMedia;
@property (nonatomic, copy) NSString *resolverPath;
@property (nonatomic, copy) NSString *authorResolverPath;
@end

@interface MGInstantsResolverResult : NSObject
@property (nonatomic, copy) NSArray<MGInstantsResolvedSnap *> *snaps;
@property (nonatomic, assign) NSInteger activeIndex;
@property (nonatomic, copy) NSString *path;
/// The currently-displayed snap, resolved directly from the active view. This is the
/// source of truth for single-tap downloads and is always correct regardless of whether
/// it could be matched into the bulk `snaps` list (which comes from the full store list).
@property (nonatomic, strong) MGInstantsResolvedSnap *activeSnap;
@end
