#import "MGStrings.h"
#import "MGAboutSettingsProvider.h"

#import "../../AssetUtils.h"
#import "../../Tweak.h"
#import "../../Utils.h"
#import "../MGTopicSettingsSupport.h"

@implementation MGAboutSettingsProvider

+ (MGSetting *)rootSetting {
    // Larger, bolder title so it reads in balance with the 45pt Ko-fi icon.
    MGSetting *donate = [MGSetting linkCellWithTitle:MGL(@"ABOUT_GENERAL_DONATE_WAFFLE_TITLE")
                                              subtitle:@""
                                              imageUrl:@"https://cdn.prod.website-files.com/5c14e387dab576fe667689cf/670f5a01229bf8a18f97a3c1_favion.png"
                                                   url:@"https://ko-fi.com/martygram_ig"];
    donate.userInfo = @{
        @"titleFont" : [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold],
        @"remoteImageCircular" : @NO
    };

    return MGTopicNavigationSetting(MGL(@"ABOUT_TITLE"), @"info", 24.0, @[
        MGTopicSection(MGL(@"ABOUT_SUPPORT_HEADER"), @[
            MGSettingWithHelp(donate, MGL(@"ABOUT_SUPPORT_DONATE_HELP"))
        ],
                        nil),
        MGTopicSection(MGL(@"ABOUT_INFORMATION_HEADER"), @[
            [MGSetting staticCellWithTitle:MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE")
                                   subtitle:MGVersionString
                                       icon:MGSettingsIcon(@"action")],
            [MGSetting staticCellWithTitle:MGL(@"ABOUT_INFORMATION_INSTAGRAM_TITLE")
                                   subtitle:[MGUtils IGVersionString]
                                       icon:MGSettingsIcon(@"app")],
            [MGSetting staticCellWithTitle:MGL(@"ABOUT_INFORMATION_BUNDLE_ID_TITLE")
                                   subtitle:[[NSBundle mainBundle] bundleIdentifier]
                                       icon:MGSettingsIcon(@"key")]
        ],
                        nil),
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
    ]);
}

@end
