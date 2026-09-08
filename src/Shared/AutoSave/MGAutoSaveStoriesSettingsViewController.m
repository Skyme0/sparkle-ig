#import "MGStrings.h"
#import "MGAutoSaveStoriesSettingsViewController.h"

#import "../Instants/MGInstantsAutoSave.h"
#import "../Messages/MGDirectAutoSave.h"
#import "../Stories/MGStoryAutoSave.h"
#import "MGAutoSaveFilter.h"

@implementation MGAutoSaveStoriesSettingsViewController

+ (MGAutoSaveSurfaceDescriptor *)descriptor {
    static MGAutoSaveSurfaceDescriptor *descriptor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descriptor = [MGAutoSaveSurfaceDescriptor new];
        descriptor.filter = MGStoryAutoSaveFilterConfig();
        descriptor.title = MGL(@"STORIES_OTHER_STORIES_TITLE");
        descriptor.masterTitle = MGL(@"STORIES_STORY_AUTO_SAVE_AUTO_SAVE_STORIES_TEXT");
        descriptor.listIcon = @"users";
        descriptor.listProvider = ^UIViewController * {
            return MGStoryAutoSaveListViewController();
        };
        descriptor.masterHelp = MGL(@"AUTO_SAVE_STORIES_MASTER_HELP");
    });
    return descriptor;
}

@end

@implementation MGAutoSaveMessagesSettingsViewController

+ (MGAutoSaveSurfaceDescriptor *)descriptor {
    static MGAutoSaveSurfaceDescriptor *descriptor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descriptor = [MGAutoSaveSurfaceDescriptor new];
        descriptor.filter = MGDirectAutoSaveFilterConfig();
        descriptor.title = MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE");
        descriptor.masterTitle = MGL(@"AUTO_SAVE_AUTO_SAVE_STORIES_SETTINGS_AUTO_SAVE_VIEW_ONCE_MEDIA_TEXT");
        descriptor.listIcon = @"messages";
        descriptor.listProvider = ^UIViewController * {
            return MGDirectAutoSaveListViewController();
        };
        descriptor.masterHelp = MGL(@"AUTO_SAVE_MESSAGES_MASTER_HELP");
    });
    return descriptor;
}

@end

@implementation MGAutoSaveInstantsSettingsViewController

+ (MGAutoSaveSurfaceDescriptor *)descriptor {
    static MGAutoSaveSurfaceDescriptor *descriptor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        descriptor = [MGAutoSaveSurfaceDescriptor new];
        descriptor.filter = MGInstantsAutoSaveFilterConfig();
        descriptor.title = MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE");
        descriptor.masterTitle = MGL(@"AUTO_SAVE_AUTO_SAVE_STORIES_SETTINGS_AUTO_SAVE_INSTANTS_TEXT");
        descriptor.listIcon = @"users";
        descriptor.listProvider = ^UIViewController * {
            return MGInstantsAutoSaveListViewController();
        };
        descriptor.masterHelp = MGL(@"AUTO_SAVE_INSTANTS_MASTER_HELP");
    });
    return descriptor;
}

@end
