#import "MGStrings.h"
#import "MGInstantsSettingsProvider.h"
#include <UIKit/UIKit.h>

#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/Instants/MGInstantsManualSeenUsers.h"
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

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super switchChanged:sender];
    // The switch flips the users list between Excluded and Included, so its title and
    // help have to be rebuilt.
    if ([row.defaultsKey isEqualToString:@"instants_manual_seen"])
        [self replaceSections:MGInstantsSettingsSections()];
}
@end

static NSString *const kMGInstantsHideInInboxKey = @"instants_hide_in_inbox";

// With the inbox stack hidden there is no way to reach an Instant, so every other
// row on the page is locked. Values are kept, only editing is blocked, and each
// row's own enabled condition still applies once the lock lifts.
static NSArray *MGInstantsLockSectionsWhileHidden(NSArray *sections) {
    for (NSDictionary *section in sections) {
        for (MGSetting *row in section[@"rows"]) {
            if (![row isKindOfClass:MGSetting.class] || [row.defaultsKey isEqualToString:kMGInstantsHideInInboxKey])
                continue;
            BOOL (^ownEnabled)(void) = row.enabledProvider;
            row.enabledProvider = ^BOOL {
                if ([MGUtils getBoolPref:kMGInstantsHideInInboxKey])
                    return NO;
                return ownEnabled ? ownEnabled() : YES;
            };
        }
    }
    return sections;
}

static NSArray *MGInstantsSettingsSections(void) {
    return MGInstantsLockSectionsWhileHidden(@[
        MGTopicSection(MGL(@"INSTANTS_INBOX_HEADER"), @[
            ({
                MGSetting *s = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_INBOX_HIDE_INSTANTS_TITLE")
                                                                              icon:MGSettingsIcon(@"circle_off")
                                                                       defaultsKey:kMGInstantsHideInInboxKey],
                                                   MGL(@"INSTANTS_INBOX_HIDE_INSTANTS_HELP"));
                // Detaches a stack already mounted in the inbox now, rather than
                // on the inbox's next layout pass.
                s.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), kMGInstantsHideInInboxKey);
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"MGInstantsHideInInboxDidChangeNotification" object:nil];
                };
                s.reloadsTableOnSwitchChange = YES;
                s;
            }),
        ],
                        nil),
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
        MGTopicSection(MGL(@"INSTANTS_SEEN_RECEIPTS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_MANUALLY_MARK_SEEN_TITLE")
                                           icon:MGSettingsIcon(@"eye")
                                    defaultsKey:@"instants_manual_seen"],
                               MGL(@"INSTANTS_SEEN_RECEIPTS_MANUALLY_MARK_SEEN_HELP")),
            ({
                MGSetting *s = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"INSTANTS_SEEN_RECEIPTS_ADVANCE_AFTER_MARK_SEEN_TITLE")
                                                                              icon:MGSettingsIcon(@"autoscroll")
                                                                       defaultsKey:@"instants_advance_on_manual_seen"],
                                                   MGL(@"INSTANTS_SEEN_RECEIPTS_ADVANCE_AFTER_MARK_SEEN_HELP"));
                // The eye button only exists while Manually Mark Seen applies to someone.
                s.enabledProvider = ^BOOL {
                    return MGInstantsManualSeenAllUsersMode() || MGInstantsManualSeenUserCount() > 0;
                };
                s;
            }),
            ({
                BOOL allUsers = MGInstantsManualSeenAllUsersMode();
                MGSetting *s = [MGSetting navigationCellWithTitle:MGInstantsManualSeenListTitle()
                                                           subtitle:@""
                                                               icon:MGSettingsIcon(@"users")
                                                     viewController:MGInstantsManualSeenListViewController()];
                // Flips between an exclude and an include list with the switch above.
                s.helpText = allUsers ? MGL(@"INSTANTS_SEEN_RECEIPTS_EXCLUDED_USERS_HELP")
                                      : MGL(@"INSTANTS_SEEN_RECEIPTS_INCLUDED_USERS_HELP");
                s.accessoryTextProvider = ^NSString * {
                    return [NSString stringWithFormat:@"%lu", (unsigned long)MGInstantsManualSeenUserCount()];
                };
                s;
            }),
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
    ]);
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
