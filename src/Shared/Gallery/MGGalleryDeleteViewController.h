#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGGalleryDeletePageMode) {
    MGGalleryDeletePageModeRoot = 0,
    MGGalleryDeletePageModeUsers
};

@interface MGGalleryDeleteViewController : UITableViewController

@property (nonatomic, copy, nullable) void (^onDidDelete)(void);

- (instancetype)initWithMode:(MGGalleryDeletePageMode)mode;

@end

NS_ASSUME_NONNULL_END
