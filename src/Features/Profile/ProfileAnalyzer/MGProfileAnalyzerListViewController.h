#import "MGProfileAnalyzerModels.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGPAListKind) {
    MGPAListKindPlain,         // no action button (e.g. lost followers)
    MGPAListKindUnfollow,      // you follow them — show Unfollow
    MGPAListKindFollow,        // you don't follow them — show Follow
    MGPAListKindProfileUpdate, // previous → current change rows
    MGPAListKindVisited,       // visited-profiles tracker — last-seen subtitle
};

@interface MGProfileAnalyzerListViewController : UIViewController

- (instancetype)initWithTitle:(NSString *)title
                        users:(NSArray<MGProfileAnalyzerUser *> *)users
                         kind:(MGPAListKind)kind;

- (instancetype)initWithTitle:(NSString *)title
               profileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)updates;

// Grouped variants — split a change category into "Latest" (unseen) above
// "Previous" (seen). Empty groups are omitted.
- (instancetype)initWithTitle:(NSString *)title
                  latestUsers:(NSArray<MGProfileAnalyzerUser *> *)latestUsers
                previousUsers:(NSArray<MGProfileAnalyzerUser *> *)previousUsers
                         kind:(MGPAListKind)kind;

- (instancetype)initWithTitle:(NSString *)title
         latestProfileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)latestUpdates
       previousProfileUpdates:(NSArray<MGProfileAnalyzerProfileChange *> *)previousUpdates;

- (instancetype)initVisitedListWithTitle:(NSString *)title
                                  visits:(NSArray<MGProfileAnalyzerVisit *> *)visits;

// Visited-list only: invoked when the user swipes to remove a visit, so the
// owner can persist the deletion. Optional.
@property (nonatomic, copy, nullable) void (^onRemoveVisit)(MGProfileAnalyzerVisit *visit);

// Visited-list only: invoked when the user clears the whole history from the ⋯
// menu, so the owner can wipe stored visits. Optional.
@property (nonatomic, copy, nullable) void (^onClearHistory)(void);

// Change lists: setting this enables swipe-to-delete on the rows, and hands back the
// item the user removed (a `MGProfileAnalyzerUser`, or a
// `MGProfileAnalyzerProfileChange` for Profile Updates) so the owner can drop the
// matching event from the durable change log. Setting it is what turns the swipe on,
// so a list whose owner cannot persist a deletion never offers one. Optional.
@property (nonatomic, copy, nullable) void (^onRemoveEntry)(id item);

@end

NS_ASSUME_NONNULL_END
