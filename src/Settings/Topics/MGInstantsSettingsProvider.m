#import "MGStrings.h"
#import "MGInstantsSettingsProvider.h"
#include <UIKit/UIKit.h>

#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Utils.h"
#import "../MGPreferenceAvailability.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"

static NSString *const kMGInstantsActionButtonEnabledKey = @"instants_action_btn";

static NSArray *MGInstantsSettingsSections(void);

@interface MGInstantsSettingsViewController : MGSettingsViewController
@end

@implementation MGInstantsSettingsViewController
- (instancetype)init {
    return [super initWithTitle:MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE") sections:MGInstantsSettingsSections() reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGInstantsSettingsSections()];
}
@end

static NSArray *MGInstantsSettingsSections(void) {
    return @[
        MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_ACTION_BUTTON_INSTANTS_ACTION_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"action")
                                    defaultsKey:kMGInstantsActionButtonEnabledKey],
                               MGL(@"INSTANTS_ACTION_BUTTON_ENABLED_HELP")),
            MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceInstants),
            MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceInstants, MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE"), MGActionButtonSupportedActionsForSource(MGActionButtonSourceInstants), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceInstants))
        ],
                        nil),
        MGTopicSection(MGL(@"INSTANTS_PRIVACY_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_PRIVACY_ALLOW_SCREENSHOTS_TITLE")
                                           icon:MGSettingsIcon(@"warning")
                                    defaultsKey:@"instants_allow_screenshot"],
                               MGL(@"INSTANTS_PRIVACY_ALLOW_SCREENSHOTS_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"INSTANTS_CREATION_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INSTANTS_CREATION_DISABLE_INSTANTS_CREATION_TITLE") icon:MGSettingsIcon(@"instants") defaultsKey:@"instants_disable_creation"];
                s.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), @"instants_disable_creation");
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"MGQuickSnapCreationPrefChangedNotification" object:nil];
                };
                s.helpText = MGL(@"INSTANTS_CREATION_DISABLE_CREATION_HELP");
                s;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_CREATION_SKIP_CAMERA_AFTER_INSTANTS_TITLE")
                                           icon:MGSettingsIcon(@"camera")
                                    defaultsKey:@"instants_skip_camera_after_viewing"],
                               MGL(@"INSTANTS_CREATION_SKIP_CAMERA_HELP")),
            ({
                BOOL cameraControlAvailable = MGPrefIsAvailable(@"instants_disable_camera_control");
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INSTANTS_CREATION_DISABLE_CAMERA_CONTROL_TITLE")
                                                       subtitle:cameraControlAvailable ? @"" : MGL(@"SETTINGS_INSTANTS_REQUIRES_IPHONE_CAMERA_CONTROL_TEXT")
                                                           icon:MGSettingsSystemIcon(@"button.vertical.right.press", MGSettingsCellIconPointSize, UIImageSymbolWeightSemibold)
                                                    defaultsKey:@"instants_disable_camera_control"];
                s.helpText = MGL(@"INSTANTS_CREATION_DISABLE_CAMERA_CONTROL_HELP");
                s;
            }),
        ],
                        nil),
        MGTopicSection(@"", @[
            // Same glyph the button itself wears: the global "Open Menu Icon" choice.
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_CREATION_CAMERA_VIEW_BUTTON_TITLE")
                                           icon:MGSettingsIcon(MGActionButtonOpenMenuIconName())
                                    defaultsKey:@"instants_camera_btn"],
                               MGL(@"INSTANTS_CREATION_CAMERA_VIEW_BUTTON_HELP")),
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_CONFIRMATION_HEADER"), @[
            ({
                MGSetting *s = [MGSetting switchCellWithTitle:MGL(@"INSTANTS_CONFIRMATION_CONFIRM_INSTANT_CAPTURE_TITLE")
                                                           icon:MGSettingsIcon(@"instants_burst")
                                                    defaultsKey:@"instants_confirm_capture"];
                s.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), @"instants_confirm_capture");
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"MGQuickSnapCreationPrefChangedNotification" object:nil];
                };
                s.helpText = MGL(@"INSTANTS_CONFIRMATION_CONFIRM_CAPTURE_HELP");
                s;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_CONFIRMATION_CONFIRM_INSTANT_REACTION_TITLE")
                                           icon:MGSettingsIcon(@"reactions")
                                    defaultsKey:@"instants_confirm_reaction"],
                               MGL(@"INSTANTS_CONFIRMATION_CONFIRM_REACTION_HELP")),
        ],
                        nil),
    ];
}

@implementation MGInstantsSettingsProvider

+ (UIViewController *)makeSettingsViewController {
    return [[MGInstantsSettingsViewController alloc] init];
}

+ (MGSetting *)rootSetting {
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"instants")
                                               viewController:[[MGInstantsSettingsViewController alloc] init]];
    setting.searchSectionsProvider = ^NSArray * {
        return MGInstantsSettingsSections();
    };
    return MGSettingApplyIconTint(setting, [MGUtils MGColor_InstagramPrimaryText]);
}

@end
