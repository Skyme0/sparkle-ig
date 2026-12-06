#import "MGDeletedMessagesModels.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGDMDateRange) {
    MGDMDateRangeAll = 0,
    MGDMDateRangeToday,
    MGDMDateRangeWeek,
    MGDMDateRangeMonth,
    MGDMDateRangeCustom,
};

typedef NS_ENUM(NSInteger, MGDMSort) {
    MGDMSortRecent = 0, // newest deleted first
    MGDMSortOldest,
    MGDMSortCountDesc, // groups only
};

// Filter spec shared between the top VC and the per-user detail VC.
@interface MGDeletedMessagesFilter : NSObject <NSCopying>

@property (nonatomic, copy, nullable) NSString *searchText;
// Set of NSNumber-wrapped MGDeletedMessageKind. Empty = match all kinds.
@property (nonatomic, strong) NSMutableSet<NSNumber *> *kinds;
@property (nonatomic, assign) MGDMDateRange dateRange;
@property (nonatomic, strong, nullable) NSDate *customStart;
@property (nonatomic, strong, nullable) NSDate *customEnd;
@property (nonatomic, assign) MGDMSort sort;

- (BOOL)isEmpty;
- (BOOL)hasKindFilter; // YES when at least one kind is selected
- (BOOL)matchesKind:(MGDeletedMessageKind)kind;
- (void)toggleKind:(MGDeletedMessageKind)kind;
- (void)clearKinds;

- (NSArray<MGDeletedMessage *> *)apply:(NSArray<MGDeletedMessage *> *)messages;
- (NSArray<MGDeletedMessageGroup *> *)applyToGroups:(NSArray<MGDeletedMessageGroup *> *)groups;

@end

NS_ASSUME_NONNULL_END
