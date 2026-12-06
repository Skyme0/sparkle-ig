#import "MGSettingsInfoSheetViewController.h"
#import "MGNewBadges.h"
#import "MGStrings.h"
#import "MGTopicSettingsSupport.h"
#import "../Features/Feed/HeaderActionButton.h"
#import "MGHeaderButtonDefaultActionPickerViewController.h"
#import "../Shared/UI/MGNotificationCenter.h"
#import "MGActionButtonDefaultActionPickerViewController.h"
#import "MGBulkActionMenuEditViewController.h"
#import "MGEditActionsListViewController.h"
#import "MGPreferences.h"
#import "MGSettingsViewController.h"

#import "../AssetUtils.h"
#import "../Shared/AutoSave/MGAutoSave.h"
#import "../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../Shared/ActionButton/MGActionDescriptor.h"
#import "../Utils.h"

CGFloat const MGSettingsCellIconPointSize = 24.0;

UIViewController *MGSettingsTopPresenter(void) {
    UIViewController *presenter = UIApplication.sharedApplication.keyWindow.rootViewController;
    while (presenter.presentedViewController)
        presenter = presenter.presentedViewController;
    return presenter;
}

void MGSettingsReloadPresenter(UIViewController *presenter) {
    MGSettingsViewController *settingsVC = nil;
    if ([presenter isKindOfClass:MGSettingsViewController.class]) {
        settingsVC = (MGSettingsViewController *)presenter;
    } else if ([presenter isKindOfClass:UINavigationController.class]) {
        UIViewController *top = ((UINavigationController *)presenter).topViewController;
        if ([top isKindOfClass:MGSettingsViewController.class])
            settingsVC = (MGSettingsViewController *)top;
    }
    [settingsVC.tableView reloadData];
}

NSDictionary *MGTopicSection(NSString *header, NSArray *rows, NSString *footer) {
    NSMutableDictionary *section = [@{
        @"header" : header ?: @"",
        @"rows" : rows ?: @[]
    } mutableCopy];

    if (footer.length > 0) {
        section[@"footer"] = footer;
    }

    return [section copy];
}

NSDictionary *MGTopicSectionWithInfoSheet(NSDictionary *section, BOOL usesInfoSheet) {
    if (![section isKindOfClass:[NSDictionary class]])
        return section;

    NSMutableDictionary *overridden = [section mutableCopy];
    overridden[MGTopicSectionInfoSheetKey] = @(usesInfoSheet);
    return [overridden copy];
}

UIImage *MGSettingsIcon(NSString *name) {
    return [MGAssetUtils instagramIconNamed:name pointSize:MGSettingsCellIconPointSize];
}

UIImage *MGSettingsPlaybackIcon(void) {
    // MGSettingsIcon substitutes a placeholder for a missing glyph, so look it up
    // without one to know when to fall back.
    UIImage *glyph = [MGAssetUtils resolvedImageNamed:@"playback"
                                             pointSize:MGSettingsCellIconPointSize
                                                weight:UIImageSymbolWeightRegular
                                                source:MGResolvedImageSourceInstagramIcon
                                         renderingMode:UIImageRenderingModeAlwaysTemplate];
    return glyph ?: MGSettingsSystemIcon(@"speedometer", MGSettingsCellIconPointSize, UIImageSymbolWeightRegular);
}

UIImage *MGSettingsSystemIcon(NSString *name, CGFloat pointSize, UIImageSymbolWeight weight) {
    UIImage *symbol = [MGAssetUtils resolvedImageNamed:name
                                              pointSize:pointSize
                                                 weight:weight
                                                 source:MGResolvedImageSourceSystemSymbol
                                          renderingMode:UIImageRenderingModeAlwaysTemplate];
    if (!symbol)
        return nil;

    // SF Symbols size by cap-height, so a wide/tall glyph (e.g.
    // button.vertical.right.press) renders to a larger bounding box than the
    // IG asset icons, which are a fixed square. Aspect-fit the symbol into the
    // same square canvas so it lines up with the other settings rows.
    CGFloat side = MGSettingsCellIconPointSize;
    CGSize canvasSize = CGSizeMake(side, side);
    CGSize sourceSize = symbol.size;
    if (sourceSize.width <= 0.0 || sourceSize.height <= 0.0) {
        return symbol;
    }

    CGFloat scale = MIN(canvasSize.width / sourceSize.width, canvasSize.height / sourceSize.height);
    CGSize drawSize = CGSizeMake(sourceSize.width * scale, sourceSize.height * scale);
    CGRect drawRect = CGRectMake((canvasSize.width - drawSize.width) / 2.0,
                                 (canvasSize.height - drawSize.height) / 2.0,
                                 drawSize.width,
                                 drawSize.height);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:canvasSize format:format];
    UIImage *normalized = [renderer imageWithActions:^(UIGraphicsImageRendererContext *_Nonnull context) {
        (void)context;
        [symbol drawInRect:CGRectIntegral(drawRect)];
    }];
    return [normalized imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

MGSetting *MGSettingWithHelp(MGSetting *setting, NSString *helpText) {
    setting.helpText = helpText;
    return setting;
}

MGSetting *MGSettingApplyIconTint(MGSetting *setting, UIColor *tintColor) {
    setting.iconTintColor = tintColor;
    return setting;
}

static UIImage *MGSelectedMenuIconInMenu(UIMenu *menu) {
    for (UIMenuElement *element in menu.children) {
        if ([element isKindOfClass:[UIMenu class]]) {
            UIImage *icon = MGSelectedMenuIconInMenu((UIMenu *)element);
            if (icon)
                return icon;
            continue;
        }

        if (![element isKindOfClass:[UICommand class]])
            continue;
        UICommand *command = (UICommand *)element;
        NSDictionary *propertyList = command.propertyList;
        NSString *defaultsKey = propertyList[@"defaultsKey"];
        NSString *value = propertyList[@"value"];
        NSString *iconName = propertyList[@"iconName"];
        if (defaultsKey.length == 0 || value.length == 0 || iconName.length == 0)
            continue;

        // Read through the namespaced accessor so the selected-icon lookup
        // matches how menuChanged: writes (per-account effective key). A raw
        // standardUserDefaults read misses the value when per-account prefs are
        // enabled, leaving the cell stuck on its fallback icon.
        NSString *saved = [MGUtils getStringPref:defaultsKey];
        if ([saved isEqualToString:value]) {
            return MGSettingsIcon(iconName);
        }
    }

    return nil;
}

MGSetting *MGSettingApplySelectedMenuIcon(MGSetting *setting, UIImage *fallbackIcon) {
    __weak MGSetting *weakSetting = setting;
    setting.iconProvider = ^UIImage * {
        MGSetting *strongSetting = weakSetting;
        if (!strongSetting)
            return fallbackIcon;
        return MGSelectedMenuIconInMenu(strongSetting.baseMenu) ?: fallbackIcon ?
                                                                                 : strongSetting.icon;
    };
    return setting;
}

MGSetting *MGTopicNavigationSetting(NSString *title, NSString *iconName, CGFloat iconSize, NSArray *sections) {
    CGFloat resolvedIconSize = iconSize > 0.0 ? iconSize : MGSettingsCellIconPointSize;
    return MGSettingApplyIconTint([MGSetting navigationCellWithTitle:title
                                                              subtitle:@""
                                                                  icon:[MGAssetUtils instagramIconNamed:iconName pointSize:resolvedIconSize]
                                                           navSections:sections],
                                   [MGUtils MGColor_InstagramPrimaryText]);
}

MGSetting *MGActionButtonDefaultActionNavigationSetting(MGActionButtonSource source) {
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"MGTOPICSETTINGSSUPPORT_GENERAL_DEFAULT_TAP_ACTION_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"action")
                                               viewController:[[MGActionButtonDefaultActionPickerViewController alloc] initWithSource:source]];
    setting.accessoryTextProvider = ^NSString * {
        return MGActionButtonDefaultActionTitleForSource(source);
    };
    setting.iconProvider = ^UIImage * {
        return MGSettingsIcon(MGActionButtonDefaultActionIconNameForSource(source));
    };
    return setting;
}

static UICommand *MGMenuCommand(NSString *title, NSString *imageName, NSString *fallback, NSString *defaultsKey, NSString *value, BOOL requiresRestart) {
    NSMutableDictionary *propertyList = [@{
        @"defaultsKey" : defaultsKey,
        @"value" : value
    } mutableCopy];

    if (requiresRestart) {
        propertyList[@"requiresRestart"] = @YES;
    }
    if (imageName.length > 0) {
        propertyList[@"iconName"] = imageName;
    }

    UIImage *image = [MGAssetUtils resolvedImageNamed:imageName
                                    fallbackSystemName:fallback
                                             pointSize:22.0
                                                weight:UIImageSymbolWeightRegular
                                                source:(imageName.length > 0 ? MGResolvedImageSourceInstagramIcon : MGResolvedImageSourceSystemSymbol)
                                         renderingMode:UIImageRenderingModeAlwaysTemplate];

    return [UICommand commandWithTitle:title
                                 image:image
                                action:@selector(menuChanged:)
                          propertyList:[propertyList copy]];
}

MGSetting *MGActionButtonConfigurationNavigationSetting(MGActionButtonSource source, NSString *topicTitle, NSArray<NSString *> *supportedActions, NSArray<MGActionMenuSection *> *defaultSections) {
    MGEditActionsListViewController *controller = [[MGEditActionsListViewController alloc] initWithSource:source topicTitle:topicTitle];
    (void)supportedActions;
    (void)defaultSections;
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"MGTOPICSETTINGSSUPPORT_GENERAL_CONFIGURE_ACTIONS_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"slider")
                                               viewController:controller];
    setting.addedContentItems = MGNewBadgeActionItemsForSource(source);
    return setting;
}

UIMenu *MGReelsTapControlMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"reels_tap_control", @"default", YES),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_PAUSE_PLAY"), nil, nil, @"reels_tap_control", @"pause", YES),
                         MGMenuCommand(MGL(@"MENU_MUTE_UNMUTE"), nil, nil, @"reels_tap_control", @"mute", YES)
                     ]]
    ]];
}

UIMenu *MGReelsAutoScrollDefaultMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"reels_auto_scroll_default", @"default", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_ON"), nil, nil, @"reels_auto_scroll_default", @"on", NO),
                         MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"reels_auto_scroll_default", @"off", NO)
                     ]]
    ]];
}

UIMenu *MGProfileGridFilterModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"profile_grid_filter", @"off", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"PROFILE_TABS_GRID_FILTER_ALL_OPTION"), nil, nil, @"profile_grid_filter", @"all", NO),
                         MGMenuCommand(MGL(@"PROFILE_TABS_GRID_FILTER_POSTS_ONLY_OPTION"), nil, nil, @"profile_grid_filter", @"posts", NO)
                     ]]
    ]];
}

UIMenu *MGProfileReelsSortModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"profile_reels_sort_mode", @"default", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_ON"), nil, nil, @"profile_reels_sort_mode", @"on", NO),
                         MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"profile_reels_sort_mode", @"off", NO)
                     ]]
    ]];
}

UIMenu *MGPlaybackSpeedScopeMenu(NSString *defaultsKey) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"PLAYBACK_PANEL_SCOPE_VIDEO"), nil, nil, defaultsKey, @"video", NO),
        MGMenuCommand(MGL(@"PLAYBACK_PANEL_SCOPE_SESSION"), nil, nil, defaultsKey, @"session", NO),
        MGMenuCommand(MGL(@"PLAYBACK_PANEL_SCOPE_ALWAYS"), nil, nil, defaultsKey, @"always", NO)
    ]];
}

UIMenu *MGMainFeedModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_FOR_YOU"), @"heart", nil, @"feed_mode", @"default", YES),
        MGMenuCommand(MGL(@"MENU_FOLLOWING"), @"users", nil, @"feed_mode", @"following", YES)
    ]];
}

UIMenu *MGLinkOpeningModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"general_link_opening_mode", @"default", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"COMMON_LINK_OPEN_IN_APP_BROWSER_TEXT"), nil, nil, @"general_link_opening_mode", @"in_app", NO),
                         MGMenuCommand(MGL(@"COMMON_LINK_OPEN_SAFARI_TEXT"), nil, nil, @"general_link_opening_mode", @"safari", NO),
                         MGMenuCommand(MGL(@"COMMON_LINK_OPEN_ALWAYS_ASK_TEXT"), nil, nil, @"general_link_opening_mode", @"ask", NO)
                     ]]
    ]];
}

UIMenu *MGSeenButtonPositionMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_TOP"), @"arrow_up", nil, @"msgs_seen_button_position", @"top", NO),
        MGMenuCommand(MGL(@"MENU_BOTTOM"), @"arrow_down", nil, @"msgs_seen_button_position", @"bottom", NO)
    ]];
}

UIMenu *MGHiddenChatsRevealResetMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_LEAVING_THE_INBOX"), nil, nil, @"msgs_hidden_chats_reveal_reset", @"leave_inbox", NO),
        MGMenuCommand(MGL(@"MENU_APP_BACKGROUNDED"), nil, nil, @"msgs_hidden_chats_reveal_reset", @"background", NO),
        MGMenuCommand(MGL(@"MENU_MANUALLY"), nil, nil, @"msgs_hidden_chats_reveal_reset", @"never", NO)
    ]];
}

UIMenu *MGLastActiveFormatMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"msgs_last_active_format", @"off", NO),
        MGMenuCommand(MGL(@"MENU_SMART"), nil, nil, @"msgs_last_active_format", @"smart", NO),
        MGMenuCommand(MGL(@"MENU_DATE_TIME"), nil, nil, @"msgs_last_active_format", @"datetime", NO)
    ]];
}

UIMenu *MGLiquidGlassModeMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, kMGPrefInterfaceLiquidGlassMode, @"follow", YES),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_ON"), nil, nil, kMGPrefInterfaceLiquidGlassMode, @"on", YES),
                         MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, kMGPrefInterfaceLiquidGlassMode, @"off", YES)
                     ]]
    ]];
}

UIMenu *MGLiquidGlassTabBarStateMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, kMGPrefInterfaceLiquidGlassTabBarMode, @"default", YES),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_FIXED"), nil, nil, kMGPrefInterfaceLiquidGlassTabBarMode, @"fixed", YES),
                         MGMenuCommand(MGL(@"MENU_HIDE_SCROLL"), nil, nil, kMGPrefInterfaceLiquidGlassTabBarMode, @"hide", YES)
                     ]]
    ]];
}

UIMenu *MGScrollEdgeStyleMenu(void) {
    // Only Off needs a restart: Instagram's own edge effect hides happen once
    // while screens are set up. Every other style applies to open screens live.
    NSMutableArray<UIMenuElement *> *styles = [NSMutableArray arrayWithArray:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, kMGPrefInterfaceScrollEdgeStyle, @"default", NO),
        MGMenuCommand(MGL(@"MENU_SOFT"), nil, nil, kMGPrefInterfaceScrollEdgeStyle, @"soft", NO),
        MGMenuCommand(MGL(@"MENU_HARD"), nil, nil, kMGPrefInterfaceScrollEdgeStyle, @"hard", NO)
    ]];
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, kMGPrefInterfaceScrollEdgeStyle, @"off", YES),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:styles]
    ]];
}

UIMenu *MGStoryManualSeenModeMenu(void) {
    static NSString *const kMGStoryManualSeenModeKey = @"stories_manual_seen_mode";
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, kMGStoryManualSeenModeKey, @"off", NO),
        MGMenuCommand(MGL(@"STORIES_SEEN_RECEIPTS_MANUAL_SEEN_MODE_TAP"), nil, nil, kMGStoryManualSeenModeKey, @"tap", NO),
        MGMenuCommand(MGL(@"STORIES_SEEN_RECEIPTS_MANUAL_SEEN_MODE_TOGGLE"), nil, nil, kMGStoryManualSeenModeKey, @"toggle", NO)
    ]];
}

UIMenu *MGSwipeCloseCommentsDirectionMenu(void) {
    static NSString *const kMGSwipeCloseCommentsDirectionKey = @"general_comments_swipe_close_direction";
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_BOTH"), @"left_right", nil, kMGSwipeCloseCommentsDirectionKey, @"both", NO),
        MGMenuCommand(MGL(@"MENU_LEFT"), @"arrow_left", nil, kMGSwipeCloseCommentsDirectionKey, @"left", NO),
        MGMenuCommand(MGL(@"MENU_RIGHT"), @"arrow_right", nil, kMGSwipeCloseCommentsDirectionKey, @"right", NO)
    ]];
}

UIMenu *MGSettingsNewBadgesMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_NEW_BADGES_UNTIL_SEEN"), nil, nil, @"tools_settings_new_badges", @"until_seen", NO),
        MGMenuCommand(MGL(@"MENU_NEW_BADGES_KEEP"), nil, nil, @"tools_settings_new_badges", @"keep", NO),
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"tools_settings_new_badges", @"off", NO)
    ]];
}

UIMenu *MGCacheAutoClearMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_NEVER"), nil, nil, @"general_cache_auto_clear", @"never", NO),
        MGMenuCommand(MGL(@"MENU_ALWAYS"), nil, nil, @"general_cache_auto_clear", @"always", NO),
        MGMenuCommand(MGL(@"MENU_DAILY"), nil, nil, @"general_cache_auto_clear", @"daily", NO),
        MGMenuCommand(MGL(@"MENU_WEEKLY"), nil, nil, @"general_cache_auto_clear", @"weekly", NO),
        MGMenuCommand(MGL(@"MENU_MONTHLY"), nil, nil, @"general_cache_auto_clear", @"monthly", NO)
    ]];
}

UIMenu *MGNotificationProgressSubtitleStyleMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_BOTH"), nil, nil, kMGNotificationProgressSubtitleStyleKey, @"both", NO),
        MGMenuCommand(MGL(@"MENU_PERCENT"), nil, nil, kMGNotificationProgressSubtitleStyleKey, @"percent", NO),
        MGMenuCommand(MGL(@"MENU_BYTES"), nil, nil, kMGNotificationProgressSubtitleStyleKey, @"bytes", NO),
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, kMGNotificationProgressSubtitleStyleKey, @"off", NO)
    ]];
}

UIMenu *MGNotificationStyleMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_NOTIFICATION_STYLE_PILL"), nil, nil, kMGNotificationStyleKey, @"pill", NO),
        MGMenuCommand(MGL(@"MENU_NOTIFICATION_STYLE_INSTAGRAM"), nil, nil, kMGNotificationStyleKey, @"instagram", NO)
    ]];
}

UIMenu *MGInstagramToastDesignMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"notifs_instagram_toast_design", @"default", YES),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_ON"), nil, nil, @"notifs_instagram_toast_design", @"on", YES),
                         MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, @"notifs_instagram_toast_design", @"off", YES)
                     ]]
    ]];
}

UIMenu *MGNotificationModeMenu(NSString *defaultsKey) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_NOTIFICATION_MODE_ALL"), nil, nil, defaultsKey, kMGNotificationModeValueAll, NO),
        MGMenuCommand(MGL(@"MENU_NOTIFICATION_MODE_BANNER"), nil, nil, defaultsKey, kMGNotificationModeValueBanner, NO),
        MGMenuCommand(MGL(@"MENU_NOTIFICATION_MODE_HAPTIC"), nil, nil, defaultsKey, kMGNotificationModeValueHaptic, NO),
        MGMenuCommand(MGL(@"MENU_OFF"), nil, nil, defaultsKey, kMGNotificationModeValueOff, NO)
    ]];
}

UIMenu *MGNotificationPillPositionMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_TOP"), nil, nil, kMGNotificationPillPositionKey, @"top", NO),
        MGMenuCommand(MGL(@"MENU_BOTTOM"), nil, nil, kMGNotificationPillPositionKey, @"bottom", NO)
    ]];
}

UIMenu *MGMediaVideoQualityMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, @"downloads_video_quality", @"high_ignore_dash", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_ALWAYS_ASK"), nil, nil, @"downloads_video_quality", @"always_ask", NO),
                         MGMenuCommand(MGL(@"MENU_HIGH"), nil, nil, @"downloads_video_quality", @"high", NO),
                         MGMenuCommand(MGL(@"MENU_MEDIUM"), nil, nil, @"downloads_video_quality", @"medium", NO),
                         MGMenuCommand(MGL(@"MENU_LOW"), nil, nil, @"downloads_video_quality", @"low", NO)
                     ]]
    ]];
}

UIMenu *MGMediaPhotoQualityMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_ALWAYS_ASK"), nil, nil, @"downloads_photo_quality", @"always_ask", NO),
        MGMenuCommand(MGL(@"MENU_MAX"), nil, nil, @"downloads_photo_quality", @"max", NO),
        MGMenuCommand(MGL(@"MENU_HIGH"), nil, nil, @"downloads_photo_quality", @"high", NO),
        MGMenuCommand(MGL(@"MENU_MEDIUM"), nil, nil, @"downloads_photo_quality", @"medium", NO),
        MGMenuCommand(MGL(@"MENU_LOW"), nil, nil, @"downloads_photo_quality", @"low", NO)
    ]];
}

// Auto-save mirrors the download quality menus minus "Always Ask": there's no user
// present to answer a picker mid-story. "Default" (ignore DASH) is the auto-save
// default -- it takes the ready-to-play file instead of running an FFmpeg merge for
// every story you happen to watch.
UIMenu *MGAutoSaveDestinationMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_MARTYGRAM_GALLERY"), nil, nil, kMGAutoSaveDestinationKey, @"gallery", NO),
        MGMenuCommand(MGL(@"MENU_PHOTOS_APP"), nil, nil, kMGAutoSaveDestinationKey, @"photos", NO)
    ]];
}

UIMenu *MGAutoSaveVideoQualityMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_DEFAULT"), nil, nil, kMGAutoSaveVideoQualityKey, @"high_ignore_dash", NO),
        [UIMenu menuWithTitle:@""
                        image:nil
                   identifier:nil
                      options:UIMenuOptionsDisplayInline
                     children:@[
                         MGMenuCommand(MGL(@"MENU_HIGH"), nil, nil, kMGAutoSaveVideoQualityKey, @"high", NO),
                         MGMenuCommand(MGL(@"MENU_MEDIUM"), nil, nil, kMGAutoSaveVideoQualityKey, @"medium", NO),
                         MGMenuCommand(MGL(@"MENU_LOW"), nil, nil, kMGAutoSaveVideoQualityKey, @"low", NO)
                     ]]
    ]];
}

UIMenu *MGAutoSavePhotoQualityMenu(void) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGL(@"MENU_HIGH"), nil, nil, kMGAutoSavePhotoQualityKey, @"high", NO),
        MGMenuCommand(MGL(@"MENU_LOW"), nil, nil, kMGAutoSavePhotoQualityKey, @"low", NO)
    ]];
}

// Every auto-save surface offers the same All/Selected choice over its own pref; only
// the subject differs (users for stories/instants, chats for DMs).
UIMenu *MGAutoSaveFilterModeMenu(NSString *filterModeKey, MGAutoSaveFilterSubject subject) {
    return [UIMenu menuWithChildren:@[
        MGMenuCommand(MGAutoSaveFilterModeTitle(subject, YES), nil, nil, filterModeKey, @"all", NO),
        MGMenuCommand(MGAutoSaveFilterModeTitle(subject, NO), nil, nil, filterModeKey, @"selected", NO)
    ]];
}

UIMenu *MGStoryAutoSaveFilterModeMenu(void) {
    return MGAutoSaveFilterModeMenu(@"stories_auto_save_filter_mode", MGAutoSaveFilterSubjectUsers);
}

MGSetting *MGFeedHeaderButtonDefaultActionNavigationSetting(void) {
    // A navigation row (like the media action button's Default Tap Action) rather
    // than a menu-button cell: the selected value renders as a full-width subtitle
    // beneath the title instead of squeezing / truncating the title on one line.
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"MGTOPICSETTINGSSUPPORT_GENERAL_DEFAULT_TAP_ACTION_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"action")
                                               viewController:[MGHeaderButtonDefaultActionPickerViewController new]];
    setting.accessoryTextProvider = ^NSString * {
        return MGHeaderButtonDefaultActionTitle();
    };
    setting.iconProvider = ^UIImage * {
        return MGSettingsIcon(MGHeaderButtonDefaultActionIconName());
    };
    return setting;
}

