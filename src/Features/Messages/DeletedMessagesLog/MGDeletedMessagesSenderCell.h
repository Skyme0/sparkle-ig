#import "MGDeletedMessagesModels.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const MGDeletedMessagesSenderCellReuseID;

// Inbox-style row: circular avatar, @username + pin badge, kind glyph + last
// message preview, and a trailing "deleted N ago" timestamp. Blocked senders
// render dimmed.
@interface MGDeletedMessagesSenderCell : UITableViewCell

- (void)configureWithGroup:(MGDeletedMessageGroup *)group;

@end

NS_ASSUME_NONNULL_END
