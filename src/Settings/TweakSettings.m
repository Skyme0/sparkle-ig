#import "MGStrings.h"
#import "TweakSettings.h"

#import "Topics/MGAboutSettingsProvider.h"
#import "Topics/MGDataSettingsProvider.h"
#import "Topics/MGDownloadsSettingsProvider.h"
#import "Topics/MGFeedSettingsProvider.h"
#import "Topics/MGGallerySettingsProvider.h"
#import "Topics/MGGeneralSettingsProvider.h"
#import "Topics/MGInstantsSettingsProvider.h"
#import "Topics/MGInterfaceSettingsProvider.h"
#import "Topics/MGMessagesSettingsProvider.h"
#import "Topics/MGProfileAnalyzerSettingsProvider.h"
#import "Topics/MGProfileSettingsProvider.h"
#import "Topics/MGReelsSettingsProvider.h"
#import "Topics/MGStoriesSettingsProvider.h"
#import "Topics/MGToolsSettingsProvider.h"

@implementation MGTweakSettings

+ (NSArray *)sections {
    return @[
        @{
            @"header" : @"",
            @"rows" : @[
                [MGGeneralSettingsProvider rootSetting],
                [MGInterfaceSettingsProvider rootSetting],
                [MGFeedSettingsProvider rootSetting],
                [MGStoriesSettingsProvider rootSetting],
                [MGReelsSettingsProvider rootSetting],
                [MGMessagesSettingsProvider rootSetting],
                [MGInstantsSettingsProvider rootSetting],
                [MGProfileSettingsProvider rootSetting]
            ]
        },
        @{
            @"header" : @"",
            @"rows" : @[
                [MGGallerySettingsProvider rootSetting],
                [MGDownloadsSettingsProvider rootSetting],
                [MGProfileAnalyzerSettingsProvider rootSetting]
            ]
        },
        @{
            @"header" : @"",
            @"rows" : @[
                [MGToolsSettingsProvider rootSetting],
                [MGDataSettingsProvider rootSetting]
            ]
        },
        @{
            @"header" : @"",
            @"rows" : @[
                [MGAboutSettingsProvider rootSetting]
            ]
        }
    ];
}

+ (NSString *)title {
    return MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE");
}

@end
