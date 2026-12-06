#import "MGStrings.h"
#import "../MGNewBadges.h"
#import "MGProfileSettingsProvider.h"

#import "../../AssetUtils.h"
#import "../../Features/Profile/FollowIndicator.h"
#import "../../Features/Profile/HighlightReorder.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Utils.h"
#import "../MGTopicSettingsSupport.h"

static NSString *const kMGProfileActionNone = @"none";
static NSString *const kMGProfileActionCopyInfo = @"copy_info";
static NSString *const kMGProfileActionViewPicture = @"view_picture";
static NSString *const kMGProfileActionSharePicture = @"share_picture";
static NSString *const kMGProfileActionSavePictureToGallery = @"save_picture_gallery";
static NSString *const kMGProfileActionOpenSettings = @"profile_settings";
static NSString *const kMGProfileDefaultCopyInfoKey = @"profile_action_btn_default_copy_info_action";
static NSString *const kMGProfileCopyInfoID = @"id";
static NSString *const kMGProfileCopyInfoUsername = @"username";
static NSString *const kMGProfileCopyInfoName = @"name";
static NSString *const kMGProfileCopyInfoBio = @"bio";
static NSString *const kMGProfileCopyInfoLink = @"link";
static CGFloat const kMGProfileSettingsMenuIconPointSize = 22.0;

static UIImage *MGProfileSettingsMenuIcon(NSString *resourceName) {
    return [MGAssetUtils instagramIconNamed:resourceName pointSize:kMGProfileSettingsMenuIconPointSize];
}

static UICommand *MGProfileActionDefaultCommand(NSString *title, NSString *resourceName, NSString *value) {
    UIImage *image = MGProfileSettingsMenuIcon(resourceName);
    return [UICommand commandWithTitle:title
                                 image:image
                                action:@selector(menuChanged:)
                          propertyList:@{
                              @"defaultsKey" : @"profile_action_btn_default_action",
                              @"value" : value,
                              @"iconName" : resourceName
                          }];
}

static UIMenu *MGProfileActionDefaultMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGProfileActionDefaultCommand(MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT"), @"action", kMGProfileActionNone),
        MGProfileActionDefaultCommand(MGL(@"SETTINGS_PROFILE_COPY_INFO_TEXT"), @"copy", kMGProfileActionCopyInfo),
        MGProfileActionDefaultCommand(MGL(@"SETTINGS_PROFILE_VIEW_PICTURE_TEXT"), @"photo", kMGProfileActionViewPicture),
        MGProfileActionDefaultCommand(MGL(@"SETTINGS_PROFILE_SHARE_PICTURE_TEXT"), @"share", kMGProfileActionSharePicture),
        MGProfileActionDefaultCommand(MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT"), @"martygram_gallery", kMGProfileActionSavePictureToGallery),
        MGProfileActionDefaultCommand(MGL(@"SETTINGS_PROFILE_PROFILE_SETTINGS_TEXT"), @"settings", kMGProfileActionOpenSettings)
    ]];
}

static UICommand *MGProfileDefaultCopyInfoCommand(NSString *title, NSString *resourceName, NSString *value) {
    UIImage *image = MGProfileSettingsMenuIcon(resourceName);
    return [UICommand commandWithTitle:title
                                 image:image
                                action:@selector(menuChanged:)
                          propertyList:@{
                              @"defaultsKey" : kMGProfileDefaultCopyInfoKey,
                              @"value" : value,
                              @"iconName" : resourceName
                          }];
}

static UIMenu *MGProfileDefaultCopyInfoMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGProfileDefaultCopyInfoCommand(MGL(@"SETTINGS_PROFILE_ID_TEXT"), @"key", kMGProfileCopyInfoID),
        MGProfileDefaultCopyInfoCommand(MGL(@"SETTINGS_PROFILE_USERNAME_TEXT"), @"username", kMGProfileCopyInfoUsername),
        MGProfileDefaultCopyInfoCommand(MGL(@"SETTINGS_PROFILE_NAME_TEXT"), @"text", kMGProfileCopyInfoName),
        MGProfileDefaultCopyInfoCommand(MGL(@"SETTINGS_PROFILE_BIO_TEXT"), @"caption", kMGProfileCopyInfoBio),
        MGProfileDefaultCopyInfoCommand(MGL(@"SETTINGS_PROFILE_PROFILE_LINK_TEXT"), @"link", kMGProfileCopyInfoLink)
    ]];
}

static NSString *const kMGFollowIndicatorModeKey = @"profile_follow_indicator_mode";
static NSString *const kMGFollowIndicatorModeOff = @"off";
static NSString *const kMGFollowIndicatorModeText = @"text";
static NSString *const kMGFollowIndicatorModeIcon = @"icon";
static NSString *const kMGFollowIndicatorModeIconText = @"icontext";

// Mirrors FollowIndicator.x: no default is registered for the mode key, so an
// empty value means "use the legacy on/off bool" for pre-mode-menu users.
static NSString *MGFollowIndicatorEffectiveMode(void) {
    NSString *mode = [MGUtils getStringPref:kMGFollowIndicatorModeKey];
    if (mode.length > 0)
        return mode;
    return [MGUtils getBoolPref:@"profile_follow_indicator"] ? kMGFollowIndicatorModeText
                                                              : kMGFollowIndicatorModeOff;
}

static NSString *const kMGFollowIndicatorColorfulKey = @"profile_follow_indicator_colorful";

// Mirrors FollowIndicator.x: no default is registered, so a never-set value
// falls back to the legacy bool (pre-menu enabled users keep colored).
static BOOL MGFollowIndicatorColorfulEnabled(void) {
    id value = MGPreferenceObjectForKey(kMGFollowIndicatorColorfulKey);
    if (value == nil)
        return [MGUtils getBoolPref:@"profile_follow_indicator"];
    return [value boolValue];
}

// No per-item icons: the menu is a plain title list. The cell keeps a static
// leading icon instead of reflecting the selection.
static UICommand *MGFollowIndicatorModeCommand(NSString *title, NSString *value) {
    return [UICommand commandWithTitle:title
                                 image:nil
                                action:@selector(menuChanged:)
                          propertyList:@{
                              @"defaultsKey" : kMGFollowIndicatorModeKey,
                              @"value" : value
                          }];
}

static UIMenu *MGFollowIndicatorModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGFollowIndicatorModeCommand(MGL(@"MENU_OFF"), kMGFollowIndicatorModeOff),
        MGFollowIndicatorModeCommand(MGL(@"SETTINGS_PROFILE_ICON_TEXT"), kMGFollowIndicatorModeIcon),
        MGFollowIndicatorModeCommand(MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_TEXT"), kMGFollowIndicatorModeText),
        MGFollowIndicatorModeCommand(MGL(@"PROFILE_FOLLOW_INDICATOR_ICON_AND_TEXT_LABEL"), kMGFollowIndicatorModeIconText)
    ]];
}

@implementation MGProfileSettingsProvider

+ (MGSetting *)rootSetting {
    NSMutableArray *sections = [NSMutableArray array];
    [sections addObjectsFromArray:@[
        // Two short explanations, each about one control: they read better as
        // footers under their own rows than behind a shared info button.
        MGTopicSectionWithInfoSheet(MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
                                         MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_ACTION_BUTTON_PROFILE_ACTION_BUTTON_TITLE")
                                                                        icon:MGSettingsIcon(@"action")
                                                                 defaultsKey:@"profile_action_btn"],
                                                            MGL(@"PROFILE_ACTION_BUTTON_ENABLED_HELP")),
                                         MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceProfile),
                                         MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceProfile, MGL(@"PROFILE_TITLE"), MGActionButtonSupportedActionsForSource(MGActionButtonSourceProfile), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceProfile))
                                     ],
                                                            nil),
                                     NO),
        MGTopicSection(@"", @[
            MGSettingWithHelp(MGSettingApplySelectedMenuIcon([MGSetting menuCellWithTitle:MGL(@"PROFILE_ACTION_BUTTON_COPY_INFO_DEFAULT_TITLE") icon:MGSettingsIcon(@"copy") menu:MGProfileDefaultCopyInfoMenu()], MGSettingsIcon(@"copy")),
                               MGL(@"PROFILE_ACTION_BUTTON_COPY_INFO_DEFAULT_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"PROFILE_PROFILE_PICTURE_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_MEDIA_LONG_PRESS_EXPAND_TITLE")
                                           icon:MGSettingsIcon(@"expand")
                                    defaultsKey:@"profile_photo_zoom"],
                               MGL(@"PROFILE_PROFILE_PICTURE_LONG_PRESS_EXPAND_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"PROFILE_HIGHLIGHTS_HEADER"), @[
            ({
                BOOL available = MGHighlightReorderIsAvailable();
                MGSetting *reorder = MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_HIGHLIGHTS_REORDER_TITLE")
                                                                                    icon:MGSettingsIcon(@"left_right")
                                                                             defaultsKey:@"profile_highlight_reorder"],
                                                         available ? MGL(@"PROFILE_HIGHLIGHTS_REORDER_HELP")
                                                                   : MGL(@"PROFILE_HIGHLIGHTS_REORDER_UNAVAILABLE_HELP"));
                // Builds without the config have nothing for the switch to turn on.
                reorder.enabledProvider = ^BOOL {
                    return available;
                };
                MGSettingMarkedNew(reorder, @"v1.7.0");
            })
        ],
                        nil),
        MGTopicSection(MGL(@"PROFILE_TABS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_TABS_SQUARE_GRID_TITLE")
                                           icon:MGSettingsIcon(@"grid_square")
                                    defaultsKey:@"profile_square_grid"],
                               MGL(@"PROFILE_TABS_SQUARE_GRID_HELP")),
            MGSettingMarkedNewWithID(MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"PROFILE_TABS_GRID_FILTER_TITLE")
                                                        icon:MGSettingsIcon(@"filter")
                                                        menu:MGProfileGridFilterModeMenu()],
                               MGL(@"PROFILE_TABS_GRID_FILTER_HELP")), @"v1.7.0", @"profile_grid_filter_mode"),
            MGSettingMarkedNewWithID(MGSettingWithHelp([MGSetting menuCellWithTitle:MGL(@"PROFILE_TABS_REELS_SORT_TITLE")
                                                        icon:MGSettingsIcon(@"sort")
                                                        menu:MGProfileReelsSortModeMenu()],
                               MGL(@"PROFILE_TABS_REELS_SORT_HELP")), @"v1.7.0", @"profile_reels_sort_mode"),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_TABS_SAVED_TAB_TITLE")
                                                          icon:MGSettingsIcon(@"save")
                                                   defaultsKey:@"profile_saved_tab"],
                               MGL(@"PROFILE_TABS_SAVED_TAB_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"PROFILE_INDICATORS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_INDICATORS_EXACT_FOLLOWER_COUNT_TITLE")
                                           icon:MGSettingsIcon(@"hashtag")
                                    defaultsKey:@"profile_exact_follower_count"],
                               MGL(@"PROFILE_INDICATORS_EXACT_FOLLOWER_COUNT_HELP")),
            ({
                MGSetting *mode = [MGSetting menuCellWithTitle:MGL(@"PROFILE_INDICATORS_FOLLOWING_INDICATOR_TITLE")
                                                            icon:MGSettingsIcon(@"user_check")
                                                            menu:MGFollowIndicatorModeMenu()];
                mode.accessoryTextProvider = ^NSString * {
                    NSString *value = MGFollowIndicatorEffectiveMode();
                    if ([value isEqualToString:kMGFollowIndicatorModeText])
                        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_TEXT");
                    if ([value isEqualToString:kMGFollowIndicatorModeIcon])
                        return MGL(@"SETTINGS_PROFILE_ICON_TEXT");
                    if ([value isEqualToString:kMGFollowIndicatorModeIconText])
                        return MGL(@"PROFILE_HEADER_BUTTON_ICON_AND_TEXT_LABEL");
                    return MGL(@"MENU_OFF");
                };
                mode.helpText = MGL(@"PROFILE_INDICATORS_FOLLOWING_INDICATOR_HELP");
                mode;
            }),
            ({
                // Off (default) = Instagram's native gray for both states, so it
                // doesn't stand out as modded. On = the colored green/red. Uses a
                // custom value provider so the legacy fallback (pre-menu users who
                // had the indicator on keep colored) is reflected accurately.
                MGSetting *colorful = [MGSetting switchCellWithTitle:MGL(@"PROFILE_INDICATORS_COLORFUL_INDICATOR_TITLE")
                                                                  icon:MGSettingsIcon(@"palette")
                                                           defaultsKey:kMGFollowIndicatorColorfulKey];
                colorful.switchValueProvider = ^BOOL {
                    return MGFollowIndicatorColorfulEnabled();
                };
                colorful.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), kMGFollowIndicatorColorfulKey);
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGFollowIndicatorDidChangeNotification object:nil];
                };
                colorful.hiddenProvider = ^BOOL {
                    return [MGFollowIndicatorEffectiveMode() isEqualToString:kMGFollowIndicatorModeOff];
                };
                colorful.helpText = MGL(@"PROFILE_INDICATORS_COLORFUL_INDICATOR_HELP");
                colorful;
            })
        ],
                        nil),
        MGTopicSection(@"", @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_INDICATORS_HIDE_NOTES_BUBBLE_TITLE")
                                           icon:MGSettingsIcon(@"notes")
                                    defaultsKey:@"profile_hide_notes_bubble"],
                               MGL(@"PROFILE_INDICATORS_HIDE_NOTES_BUBBLE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_INDICATORS_HIDE_THREADS_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"threads")
                                    defaultsKey:@"profile_hide_threads_btn"],
                               MGL(@"PROFILE_INDICATORS_HIDE_THREADS_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_INDICATORS_FORCE_SUGGESTIONS_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"user_follow")
                                    defaultsKey:@"profile_force_suggestions_button"],
                               MGL(@"PROFILE_INDICATORS_FORCE_SUGGESTIONS_BUTTON_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"FEED_CONFIRMATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_CONFIRMATION_CONFIRM_FOLLOW_TITLE")
                                           icon:MGSettingsIcon(@"user_follow")
                                    defaultsKey:@"profile_confirm_follow"],
                               MGL(@"PROFILE_CONFIRMATION_CONFIRM_FOLLOW_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"PROFILE_CONFIRMATION_CONFIRM_UNFOLLOW_TITLE")
                                           icon:MGSettingsIcon(@"user_unfollow")
                                    defaultsKey:@"profile_confirm_unfollow"],
                               MGL(@"PROFILE_CONFIRMATION_CONFIRM_UNFOLLOW_HELP"))
        ],
                        nil)
    ]];
    return MGTopicNavigationSetting(MGL(@"PROFILE_TITLE"), @"user_circle", 24.0, sections);
}

@end
