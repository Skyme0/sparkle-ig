#import "MGStrings.h"
#import "MGAutoSaveSurfaceSettingsViewController.h"

#import "../../Settings/MGSetting.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../../Utils.h"
#import "MGAutoSaveFilter.h"

@implementation MGAutoSaveSurfaceDescriptor
@end

@implementation MGAutoSaveSurfaceSettingsViewController

+ (MGAutoSaveSurfaceDescriptor *)descriptor {
    NSAssert(NO, @"%@ must override +descriptor", NSStringFromClass(self));
    return nil;
}

+ (NSArray *)contentSections {
    MGAutoSaveSurfaceDescriptor *descriptor = [self descriptor];
    MGAutoSaveFilterConfig *filter = descriptor.filter;

    BOOL (^autoSaveEnabled)(void) = ^BOOL {
        return MGAutoSaveFilterEnabled(filter);
    };

    MGSetting *master = [MGSetting switchCellWithTitle:descriptor.masterTitle
                                                    icon:MGSettingsIcon(@"martygram_gallery")
                                             defaultsKey:filter.enabledKey];
    master.reloadsTableOnSwitchChange = YES; // grey out / re-enable the dependents live
    master.helpText = descriptor.masterHelp;

    MGSetting *filterMode = [MGSetting menuCellWithTitle:MGL(@"AUTO_SAVE_AUTO_SAVE_SURFACE_SETTINGS_FILTER_MODE_TITLE")
                                                      icon:MGSettingsIcon(@"filter")
                                                      menu:MGAutoSaveFilterModeMenu(filter.filterModeKey, filter.subjectPlural)];
    filterMode.enabledProvider = autoSaveEnabled;

    MGSetting *list = [MGSetting navigationCellWithTitle:MGAutoSaveFilterListTitle(filter)
                                                  subtitle:@""
                                                      icon:MGSettingsIcon(descriptor.listIcon)
                                            viewController:descriptor.listProvider()];
    list.userInfo = @{@"accessoryText" : [NSString stringWithFormat:@"%lu", (unsigned long)MGAutoSaveFilterList(filter).count]};
    list.enabledProvider = autoSaveEnabled;

    return @[ MGTopicSection(descriptor.title, @[ master, filterMode, list ], nil) ];
}

+ (NSArray *)searchSections {
    return [self contentSections];
}

- (instancetype)init {
    return [super initWithTitle:[[self class] descriptor].title
                       sections:[[self class] contentSections]
                   reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Rebuild so the list row reflects the current mode + count after editing it.
    [self replaceSections:[[self class] contentSections]];
}

- (void)menuChanged:(UICommand *)command {
    [super menuChanged:command];
    // Switching Filter Mode swaps which list is active, so the list row's title,
    // count, and the section footer all change with it.
    if ([command.propertyList[@"defaultsKey"] isEqualToString:[[self class] descriptor].filter.filterModeKey]) {
        [self replaceSections:[[self class] contentSections]];
    }
}

@end
