#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <substrate.h>

// Restores square tiles in media grids that Instagram now lays out taller than
// wide (3:4 today, 4:5 before). Profile and Explore have separate toggles.
//
// Profile grids are sized by IGMediaThumbnailSectionController, so the item
// size is rewritten there. Only portrait tiles between 4:5 and 3:4 are touched:
// square grids stay square and grids with another intended shape (Reels at
// 9:16) are left alone. The variable aspect ratio gate is turned off so the
// profile grid does not mix tile heights.
//
// Explore uses a waterfall layout that closes a row at its tallest tile, so
// photo tiles (IGDiscoveryMediaSectionController) and Reels tiles
// (IGDiscoveryTopReelsSectionController) must both be squared or the row keeps
// its 3:4 height and leaves gaps. A tile spanning two base rows keeps its span:
// it becomes two squares plus the original row spacing.
//
// The profile Posts tab glyph is Instagram's tall grid icon. With the profile
// toggle on, the tab segment's icon is swapped for the square grid glyph that
// ships beside it (ig_icon_photo_grid_tall_outline_24 becomes
// ig_icon_photo_grid_outline_24). The swap happens on the profile tab segment
// only, so the tall glyph keeps its shape everywhere else.
//
// The loading shimmer grid carries its own layout configuration, so its tile
// shape is squared too, or placeholders flash tall before thumbnails load.

static NSString *const kMGSquareProfileGridPrefKey = @"profile_square_grid";
static NSString *const kMGSquareExploreGridPrefKey = @"interface_explore_square_grid";

static BOOL MGSquareProfileGridEnabled(void) {
    return [MGUtils getBoolPref:kMGSquareProfileGridPrefKey];
}

static BOOL MGSquareExploreGridEnabled(void) {
    return [MGUtils getBoolPref:kMGSquareExploreGridPrefKey];
}

static BOOL MGIsTallGridSize(CGSize size) {
    if (size.width <= 0.0 || size.height <= 0.0)
        return NO;
    CGFloat ratio = size.height / size.width;
    return ratio > 1.2 && ratio < 1.4;
}

// Grid configurations store the ratio as width over height (0.75 for 3:4), but
// both portrait forms are recognized in case a surface stores the inverse.
static BOOL MGIsPortraitGridAspectRatio(CGFloat ratio) {
    return (ratio > 1.2 && ratio < 1.4) || (ratio > 1.0 / 1.4 && ratio < 1.0 / 1.2);
}

// Squares an Explore tile size. Base tiles are 3:4. Double-height tiles are
// two 3:4 rows plus the row spacing, which is recovered from the original
// height so the span stays aligned with the neighbouring columns.
static CGSize MGSquaredExploreTileSize(CGSize size) {
    if (MGIsTallGridSize(size)) {
        size.height = size.width;
        return size;
    }
    if (size.width <= 0.0)
        return size;
    CGFloat spacing = size.height - 2.0 * size.width * 4.0 / 3.0;
    if (spacing >= 0.0 && spacing < 12.0)
        size.height = 2.0 * size.width + spacing;
    return size;
}

// Logs each distinct combination once so a device run shows which grids the
// rewrite reaches and what shapes they report.
static void MGSquareGridLogOnce(NSString *key, NSString *message) {
    static NSMutableSet<NSString *> *seen;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        seen = [NSMutableSet set];
    });
    @synchronized(seen) {
        if ([seen containsObject:key] || seen.count > 64)
            return;
        [seen addObject:key];
    }
    MGLog(@"SquareGrid", @"%@", message);
}

static NSString *MGSquareGridHostName(id sectionController) {
    UIViewController *host = nil;
    if ([sectionController respondsToSelector:@selector(viewController)])
        host = ((UIViewController * (*)(id, SEL))objc_msgSend)(sectionController, @selector(viewController));
    return host ? NSStringFromClass(host.class) : @"nil";
}

static char kMGShimmerHostKey;

typedef NS_ENUM(NSInteger, MGShimmerHost) {
    MGShimmerHostProfile = 1,
    MGShimmerHostExplore,
    // The Adjust Preview crop editor draws a shimmer grid as a mockup of the
    // real 3:4 profile grid its crop is made for, so it keeps its shape.
    MGShimmerHostCropEditor,
};

static BOOL MGViewIsInsideCropEditor(UIView *view) {
    Class cropEditor = NSClassFromString(@"IGProfileCropEditorView");
    if (!cropEditor)
        return NO;
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:cropEditor])
            return YES;
    }
    return NO;
}

// The shimmer view is shared by several screens, so it follows the toggle of
// the screen hosting it. The host is resolved once the view is on screen.
static BOOL MGShimmerViewSquareEnabled(UIView *view) {
    NSNumber *cached = objc_getAssociatedObject(view, &kMGShimmerHostKey);
    MGShimmerHost host = cached.integerValue;
    if (!cached) {
        if (MGViewIsInsideCropEditor(view)) {
            host = MGShimmerHostCropEditor;
        } else if (view.window) {
            UIViewController *controller = [MGUtils viewControllerForAncestralView:view];
            NSString *name = controller ? NSStringFromClass(controller.class) : @"";
            host = ([name containsString:@"Explore"] || [name containsString:@"Discovery"]) ? MGShimmerHostExplore : MGShimmerHostProfile;
        }
        if (host)
            objc_setAssociatedObject(view, &kMGShimmerHostKey, @(host), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    switch (host) {
    case MGShimmerHostCropEditor:
        return NO;
    case MGShimmerHostExplore:
        return MGSquareExploreGridEnabled();
    case MGShimmerHostProfile:
        return MGSquareProfileGridEnabled();
    default:
        return MGSquareProfileGridEnabled() || MGSquareExploreGridEnabled();
    }
}

%group MGSquareGridHooks

%hook IGMediaThumbnailSectionController

- (CGSize)sizeForItemAtIndex:(NSInteger)index {
    CGSize size = %orig;
    if (!MGSquareProfileGridEnabled() || !MGIsTallGridSize(size))
        return size;
    size.height = size.width;
    return size;
}

%end

%hook IGDiscoveryMediaSectionController

- (CGSize)sizeForItemAtIndex:(NSInteger)index {
    CGSize size = %orig;
    if (!MGSquareExploreGridEnabled())
        return size;
    MGSquareGridLogOnce([NSString stringWithFormat:@"explore-media|%.2f", size.height / MAX(size.width, 1.0)],
                         [NSString stringWithFormat:@"explore media host=%@ size=%@", MGSquareGridHostName(self), NSStringFromCGSize(size)]);
    return MGSquaredExploreTileSize(size);
}

%end

%hook IGDiscoveryTopReelsSectionController

- (CGSize)sizeForItemAtIndex:(NSInteger)index {
    CGSize size = %orig;
    if (!MGSquareExploreGridEnabled())
        return size;
    MGSquareGridLogOnce([NSString stringWithFormat:@"explore-reels|%.2f", size.height / MAX(size.width, 1.0)],
                         [NSString stringWithFormat:@"explore reels host=%@ size=%@", MGSquareGridHostName(self), NSStringFromCGSize(size)]);
    return MGSquaredExploreTileSize(size);
}

%end

%hook IGDSShimmeringGridModel

- (instancetype)initWithLayoutConfiguration:(MGGridLayoutConfiguration)configuration pattern:(id)pattern contentInset:(UIEdgeInsets)inset shimmering:(BOOL)shimmering {
    // The model is created before it is attached to a screen, so either toggle
    // squares it; the view hook below still follows the hosting screen.
    if ((MGSquareProfileGridEnabled() || MGSquareExploreGridEnabled()) && MGIsPortraitGridAspectRatio(configuration.aspectRatio))
        configuration.aspectRatio = 1.0;
    return %orig(configuration, pattern, inset, shimmering);
}

%end

%hook IGDSShimmeringGridView

- (CGSize)layoutDataSourceCollectionView:(id)view layout:(id)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    CGSize size = %orig;
    if (MGIsTallGridSize(size) && MGShimmerViewSquareEnabled(self))
        size.height = size.width;
    return size;
}

%end

%end

static BOOL (*orig_profileGridUseVariableAspectRatio)(id, SEL, id);
static BOOL hooked_profileGridUseVariableAspectRatio(id self, SEL _cmd, id launcherSet) {
    if (MGSquareProfileGridEnabled())
        return NO;
    return orig_profileGridUseVariableAspectRatio(self, _cmd, launcherSet);
}

// IG 451 dropped the gating service's Objective-C entry point, so the gate is
// also held off where it lands: the flag on the section controller itself.
static BOOL (*orig_thumbnailUsesVariableAspectRatio)(id, SEL);
static BOOL hooked_thumbnailUsesVariableAspectRatio(id self, SEL _cmd) {
    if (MGSquareProfileGridEnabled())
        return NO;
    return orig_thumbnailUsesVariableAspectRatio(self, _cmd);
}

static void (*orig_thumbnailSetUsesVariableAspectRatio)(id, SEL, BOOL);
static void hooked_thumbnailSetUsesVariableAspectRatio(id self, SEL _cmd, BOOL uses) {
    orig_thumbnailSetUsesVariableAspectRatio(self, _cmd, MGSquareProfileGridEnabled() ? NO : uses);
}

// Returns the square grid glyph for a tall grid tab icon, or nil when the image
// is some other tab's icon. The asset name Instagram tags on the image is the
// signal, so one check covers the per-tab segment classes and the shared
// segment class older builds use for every profile tab.
static UIImage *MGSquareGridTabIcon(UIImage *icon) {
    NSString *name = [MGUtils igImageNameForImage:icon];
    if (![name containsString:@"photo_grid_tall"])
        return nil;
    NSString *squareName = [name stringByReplacingOccurrencesOfString:@"_tall" withString:@""];
    return [MGAssetUtils instagramIconNamed:squareName pointSize:icon.size.width > 0.0 ? icon.size.width : 24.0 renderingMode:icon.renderingMode];
}

// The newer grid segment class only ever returns the grid glyph, so when an
// image carries no asset name the known square asset is used directly.
static UIImage *MGSquareGridSegmentIcon(UIImage *icon, BOOL filled) {
    UIImage *square = MGSquareGridTabIcon(icon);
    if (square || [MGUtils igImageNameForImage:icon])
        return square;
    return [MGAssetUtils instagramIconNamed:(filled ? @"ig_icon_photo_grid_filled_24" : @"ig_icon_photo_grid_outline_24")
                                   pointSize:icon.size.width > 0.0 ? icon.size.width : 24.0
                               renderingMode:icon ? icon.renderingMode : UIImageRenderingModeAlwaysTemplate];
}

static id (*orig_segmentFallbackIcon)(id, SEL);
static id hooked_segmentFallbackIcon(id self, SEL _cmd) {
    id icon = orig_segmentFallbackIcon(self, _cmd);
    if (!MGSquareProfileGridEnabled())
        return icon;
    return MGSquareGridSegmentIcon(icon, NO) ?: icon;
}

static id (*orig_segmentFallbackPrismActiveIcon)(id, SEL);
static id hooked_segmentFallbackPrismActiveIcon(id self, SEL _cmd) {
    id icon = orig_segmentFallbackPrismActiveIcon(self, _cmd);
    if (!MGSquareProfileGridEnabled())
        return icon;
    return MGSquareGridSegmentIcon(icon, YES) ?: icon;
}

static id (*orig_legacySegmentFallbackIcon)(id, SEL);
static id hooked_legacySegmentFallbackIcon(id self, SEL _cmd) {
    id icon = orig_legacySegmentFallbackIcon(self, _cmd);
    if (!MGSquareProfileGridEnabled())
        return icon;
    return MGSquareGridTabIcon(icon) ?: icon;
}

static id (*orig_legacySegmentFallbackPrismActiveIcon)(id, SEL);
static id hooked_legacySegmentFallbackPrismActiveIcon(id self, SEL _cmd) {
    id icon = orig_legacySegmentFallbackPrismActiveIcon(self, _cmd);
    if (!MGSquareProfileGridEnabled())
        return icon;
    return MGSquareGridTabIcon(icon) ?: icon;
}

static void MGHookInstanceMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    if (cls && class_getInstanceMethod(cls, selector))
        MSHookMessageEx(cls, selector, replacement, original);
}

static void MGHookClassMethod(const char *className, SEL selector, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    if (cls && class_getClassMethod(cls, selector))
        MSHookMessageEx(object_getClass(cls), selector, replacement, original);
}

extern void MGInstallSquareGridHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGSquareGridHooks);
        MGHookClassMethod("_TtC22IGProfileGatingService22IGProfileGatingService",
                           @selector(profileGridUseVariableAspectRatioWithLauncherSet:),
                           (IMP)hooked_profileGridUseVariableAspectRatio,
                           (IMP *)&orig_profileGridUseVariableAspectRatio);
        MGHookInstanceMethod("IGMediaThumbnailSectionController",
                              @selector(usesVariableAspectRatio),
                              (IMP)hooked_thumbnailUsesVariableAspectRatio,
                              (IMP *)&orig_thumbnailUsesVariableAspectRatio);
        MGHookInstanceMethod("IGMediaThumbnailSectionController",
                              @selector(setUsesVariableAspectRatio:),
                              (IMP)hooked_thumbnailSetUsesVariableAspectRatio,
                              (IMP *)&orig_thumbnailSetUsesVariableAspectRatio);
        // Posts tab segment: its own Swift class on newer builds, one shared
        // segment class for every profile tab on older builds.
        MGHookInstanceMethod("_TtC15IGProfilePluginP33_8E4C0B5300E00051E8F92B34A684A10523IGProfileGridTabSegment",
                              @selector(fallbackIcon), (IMP)hooked_segmentFallbackIcon, (IMP *)&orig_segmentFallbackIcon);
        MGHookInstanceMethod("_TtC15IGProfilePluginP33_8E4C0B5300E00051E8F92B34A684A10523IGProfileGridTabSegment",
                              @selector(fallbackPrismActiveIcon), (IMP)hooked_segmentFallbackPrismActiveIcon, (IMP *)&orig_segmentFallbackPrismActiveIcon);
        MGHookInstanceMethod("IGProfileTabControlSegment",
                              @selector(fallbackIcon), (IMP)hooked_legacySegmentFallbackIcon, (IMP *)&orig_legacySegmentFallbackIcon);
        MGHookInstanceMethod("IGProfileTabControlSegment",
                              @selector(fallbackPrismActiveIcon), (IMP)hooked_legacySegmentFallbackPrismActiveIcon, (IMP *)&orig_legacySegmentFallbackPrismActiveIcon);
    });
}
