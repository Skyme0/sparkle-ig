#import "MGDownloadsSettingsProvider.h"
#import "MGStrings.h"
#import <UIKit/UIKit.h>

#import "../../Shared/Downloads/MGDownloadsHistoryViewController.h"
#import "../../Shared/Downloads/MGDownloadsSettingsViewController.h"
#import "../../Utils.h"
#import "../MGSetting.h"
#import "../MGTopicSettingsSupport.h"

@implementation MGDownloadsSettingsProvider

+ (MGSetting *)rootSetting {
    // Opens straight into the download history — the in-screen gear button leads
    // to the download settings. The settings sections are still surfaced to
    // settings search via the provider below.
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"download")
                                               viewController:[MGDownloadsHistoryViewController new]];
    setting.searchKeywords = @"downloads history queue retry cancel duplicate parallel concurrent quality encoding ffmpeg audio resolution";
    setting.searchSectionsProvider = ^NSArray * {
        return [MGDownloadsSettingsViewController searchSections];
    };
    return MGSettingApplyIconTint(setting, [MGUtils MGColor_InstagramPrimaryText]);
}

@end
