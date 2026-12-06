#import <UIKit/UIKit.h>

#import "MGAutoSaveSurfaceSettingsViewController.h"

NS_ASSUME_NONNULL_BEGIN

/// Downloads > Auto-Save > Stories.
@interface MGAutoSaveStoriesSettingsViewController : MGAutoSaveSurfaceSettingsViewController
@end

/// Downloads > Auto-Save > Messages. View-once / replayable DM media, keyed by chat.
@interface MGAutoSaveMessagesSettingsViewController : MGAutoSaveSurfaceSettingsViewController
@end

/// Downloads > Auto-Save > Instants.
@interface MGAutoSaveInstantsSettingsViewController : MGAutoSaveSurfaceSettingsViewController
@end

NS_ASSUME_NONNULL_END
