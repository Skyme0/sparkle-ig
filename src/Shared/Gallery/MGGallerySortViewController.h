#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGGallerySortMode) {
    MGGallerySortModeDateAddedDesc = 0, // Newest first (default)
    MGGallerySortModeDateAddedAsc,      // Oldest first
    MGGallerySortModeNameAsc,           // A→Z
    MGGallerySortModeNameDesc,          // Z→A
    MGGallerySortModeSizeDesc,          // Largest first
    MGGallerySortModeSizeAsc,           // Smallest first
    MGGallerySortModeTypeAsc,           // Legacy: grouped by media type
    MGGallerySortModeTypeDesc,          // Legacy: grouped by media type
};

@class MGGallerySortViewController;

@protocol MGGallerySortViewControllerDelegate <NSObject>
- (void)sortController:(MGGallerySortViewController *)controller didSelectSortMode:(MGGallerySortMode)mode groupByMediaType:(BOOL)groupByMediaType;
@end

@interface MGGallerySortViewController : UIViewController

@property (nonatomic, weak) id<MGGallerySortViewControllerDelegate> delegate;
@property (nonatomic, assign) MGGallerySortMode currentSortMode;
@property (nonatomic, assign) BOOL currentGroupByMediaType;

/// The height the content needs at the given width (excluding the nav bar and
/// bottom safe area), so the presenter can size a single fixed sheet detent to it
/// once — no layout-time detent invalidation (which deadlocks iOS 26).
- (CGFloat)mgContentHeightForWidth:(CGFloat)width;

+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForMode:(MGGallerySortMode)mode;
+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForMode:(MGGallerySortMode)mode groupByMediaType:(BOOL)groupByMediaType;
+ (NSString *)labelForMode:(MGGallerySortMode)mode;

@end

NS_ASSUME_NONNULL_END
