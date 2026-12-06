#import "MGStrings.h"
#import "MGAboutSettingsProvider.h"
#import "../../Features/Tools/MGNotificationSupport.h"

#import "../../AssetUtils.h"
#import "../../Shared/Links/MGIssueReport.h"
#import "../../Shared/Updates/MGChangelogViewController.h"
#import "../../Shared/Updates/MGUpdateChecker.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "../MGNewBadges.h"
#import "../MGTopicSettingsSupport.h"
#import "../../Shared/UI/MGFont.h"

/// The installed version, which doubles as the way to check for a newer one: it shows what the
/// last check found, and a tap opens the update sheet or checks again.
static MGSetting *MGMartyGramVersionCell(void) {
    MGSetting *version = [MGSetting buttonCellWithTitle:MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE")
                                                 subtitle:MGVersionString
                                                     icon:MGSettingsIcon(@"action")
                                                   action:^{
                                                       [MGUpdateChecker checkNowFromViewController:MGSettingsTopPresenter()];
                                                   }];
    version.accessoryTextProvider = ^NSString * {
        if ([MGUpdateChecker isChecking])
            return MGL(@"ABOUT_UPDATES_CHECKING_VALUE");
        if ([MGUpdateChecker updateAvailable])
            return MGL(@"ABOUT_UPDATES_UPDATE_BADGE");
        if ([MGUpdateChecker lastCheckFailed])
            return MGL(@"ABOUT_UPDATES_CHECK_FAILED_VALUE");
        return [MGUpdateChecker latestKnownVersion] ? MGL(@"ABOUT_UPDATES_UP_TO_DATE_VALUE") : nil;
    };
    version.accessoryTextProminentProvider = ^BOOL {
        return ![MGUpdateChecker isChecking] && [MGUpdateChecker updateAvailable];
    };
    return version;
}

/// Styled as a link, but opened in an in-app Safari view: handed to the system, the
/// GitHub app claims the link and drops the prefilled form fields.
static MGSetting *MGFeedbackLinkCell(NSString *title, NSString *subtitle, NSString *icon, NSString *url, void (^open)(void)) {
    MGSetting *row = [MGSetting linkCellWithTitle:title subtitle:subtitle icon:MGSettingsIcon(icon) url:url];
    row.action = open;
    return row;
}

#if MG_DEV
// Dev builds only: compare against a pretend installed version, or a feed of your own, to see the
// update sheet without publishing a release.
static NSDictionary *MGUpdatesDevSection(void) {
    return MGTopicSection(@"", @[
        [MGSetting textFieldCellWithTitle:MGL(@"ABOUT_UPDATES_DEV_INSTALLED_VERSION_TITLE")
                               placeholder:MGVersionString
                              keyboardType:UIKeyboardTypeDefault
                               defaultsKey:@"app_update_dev_installed_version"],
        [MGSetting textFieldCellWithTitle:MGL(@"ABOUT_UPDATES_DEV_FEED_URL_TITLE")
                               placeholder:@"https://…/latest.json or {\"version\":…}" // MG_I18N_IGNORE: feed example
                              keyboardType:UIKeyboardTypeURL
                               defaultsKey:@"app_update_dev_feed_url"],
        [MGSetting buttonCellWithTitle:MGL(@"ABOUT_UPDATES_DEV_RESET_STATE_TITLE")
                               subtitle:nil
                                   icon:nil
                                 action:^{
                                     [MGUpdateChecker resetState];
                                 }]
    ],
                           nil);
}
#endif

@implementation MGAboutSettingsProvider

+ (MGSetting *)rootSetting {
    // Larger, bolder title so it reads in balance with the 45pt Ko-fi icon.
    MGSetting *donate = [MGSetting linkCellWithTitle:MGL(@"ABOUT_GENERAL_DONATE_WAFFLE_TITLE")
                                              subtitle:@""
                                              imageUrl:@"https://cdn.prod.website-files.com/5c14e387dab576fe667689cf/670f5a01229bf8a18f97a3c1_favion.png"
                                                   url:@"https://ko-fi.com/martygram_ig"];
    donate.userInfo = @{
        @"titleFont" : [MGFont fontForStyle:MGFontStyleTitle3 weight:UIFontWeightSemibold],
        @"remoteImageCircular" : @NO
    };

    NSMutableArray *sections = [@[
        MGTopicSection(MGL(@"ABOUT_SUPPORT_HEADER"), @[
            MGSettingWithHelp(donate, MGL(@"ABOUT_SUPPORT_DONATE_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"ABOUT_INFORMATION_HEADER"), @[
            MGMartyGramVersionCell(),
            [MGSetting staticCellWithTitle:MGL(@"ABOUT_INFORMATION_INSTAGRAM_TITLE")
                                   subtitle:[MGUtils IGVersionString]
                                       icon:MGSettingsIcon(@"app")],
            [MGSetting staticCellWithTitle:MGL(@"ABOUT_INFORMATION_BUNDLE_ID_TITLE")
                                   subtitle:[MGNotificationSupport installBundleIdentifier]
                                       icon:MGSettingsIcon(@"key")]
        ],
                        nil),
        MGTopicSection(@"", @[
            [MGSetting navigationCellWithTitle:MGL(@"ABOUT_INFORMATION_CHANGELOG_TITLE")
                                       subtitle:@""
                                           icon:MGSettingsIcon(@"history")
                                 viewController:[MGChangelogViewController new]],
        ],
                        nil),
        MGTopicSection(MGL(@"ABOUT_FEEDBACK_HEADER"), @[
            MGSettingMarkedNewWithID(MGFeedbackLinkCell(MGL(@"ABOUT_FEEDBACK_REPORT_BUG_TITLE"),
                                                          MGL(@"ABOUT_FEEDBACK_REPORT_BUG_SUBTITLE"),
                                                          @"flag", MGIssueReportBugURLString(),
                                                          ^{
                                                              MGIssueReportOpenBugForm();
                                                          }),
                                      @"v1.7.0", @"about_feedback_report_bug"),
            MGSettingMarkedNewWithID(MGFeedbackLinkCell(MGL(@"ABOUT_FEEDBACK_REQUEST_FEATURE_TITLE"),
                                                          MGL(@"ABOUT_FEEDBACK_REQUEST_FEATURE_SUBTITLE"),
                                                          @"comment", MGIssueReportFeatureURLString(),
                                                          ^{
                                                              MGIssueReportOpenFeatureForm();
                                                          }),
                                      @"v1.7.0", @"about_feedback_request_feature")
        ],
                        MGL(@"ABOUT_FEEDBACK_FOOTER")),
        MGTopicSection(@"", @[
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_INFORMATION_WAFFLE_TITLE")
                                 subtitle:MGL(@"ABOUT_INFORMATION_MARTYGRAM_DEVELOPER_SUBTITLE")
                                 imageUrl:@"https://avatars.githubusercontent.com/u/117626247?v=4"
                                      url:@"https://github.com/efibalogh"],
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_INFORMATION_VIEW_SOURCE_CODE_TITLE")
                                 subtitle:MGL(@"ABOUT_INFORMATION_TAP_OPEN_GITHUB_SUBTITLE")
                                 imageUrl:@"https://i.imgur.com/BBUNzeP.png"
                                      url:@"https://github.com/efibalogh/martygram-ig"]
        ],
                        nil),
        MGTopicSection(MGL(@"ABOUT_COMMUNITY_HEADER"), @[
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_COMMUNITY_TELEGRAM_CHANNEL_TITLE")
                                 subtitle:MGL(@"ABOUT_COMMUNITY_JOIN_COMMUNITY_UPDATES_SUPPORT_SUBTITLE")
                                 imageUrl:@"https://upload.wikimedia.org/wikipedia/commons/thumb/8/82/Telegram_logo.svg/960px-Telegram_logo.svg.png"
                                      url:@"https://t.me/martygram_ig"],
        ],
                        nil),
        MGTopicSection(MGL(@"ABOUT_CREDITS_HEADER"), @[
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_CREDITS_SOCUUL_SCINSTA_TITLE")
                                 subtitle:MGL(@"ABOUT_CREDITS_BASE_PROJECT_MARTYGRAM_BUILT_SUBTITLE")
                                 imageUrl:@"https://i.imgur.com/c9CbytZ.png"
                                      url:@"https://github.com/SoCuul/SCInsta"],
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_CREDITS_RYUK_RYUKGRAM_TITLE")
                                 subtitle:MGL(@"ABOUT_CREDITS_CODE_INSPIRATION_HELP_SUBTITLE")
                                 imageUrl:@"https://avatars.githubusercontent.com/u/51106560?v=4"
                                      url:@"https://github.com/faroukbmiled/"],
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_CREDITS_N3D1117_INSTASANE_TITLE")
                                 subtitle:MGL(@"ABOUT_CREDITS_FOLLOWING_FEED_MODE_SUBTITLE")
                                 imageUrl:@"https://avatars.githubusercontent.com/u/11541888?v=4"
                                      url:@"https://github.com/n3d1117/InstaSane"],
            [MGSetting linkCellWithTitle:MGL(@"ABOUT_CREDITS_ASDFZXCVBN_ZXPLUGINSINJECT_TITLE")
                                 subtitle:MGL(@"ABOUT_CREDITS_FIXES_SIDELOADED_INSTALLS_SUBTITLE")
                                 imageUrl:@"https://avatars.githubusercontent.com/u/109937991?v=4"
                                      url:@"https://github.com/asdfzxcvbn/zxPluginsInject"]
        ],
                        nil),
        MGTopicSection(@"", @[
            [MGSetting staticCellWithTitle:@"@grxphxnx" // MG_I18N_IGNORE: contributor name
                                   subtitle:MGL(@"ABOUT_CREDITS_LOCALIZATION_SUBTITLE")
                                   imageUrl:@"https://avatars.githubusercontent.com/u/26267688?v=4"]
        ],
                        nil)
    ] mutableCopy];
#if MG_DEV
    // Right under Information, beside the version row it drives.
    [sections insertObject:MGUpdatesDevSection() atIndex:2];
#endif
    return MGTopicNavigationSetting(MGL(@"ABOUT_TITLE"), @"info", 24.0, sections);
}

@end
