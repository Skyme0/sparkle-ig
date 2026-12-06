#import "MGProfileAnalyzerSettingsProvider.h"
#import "../MGNewBadges.h"
#import "MGStrings.h"
#import <UIKit/UIKit.h>

#import "../../Features/Profile/ProfileAnalyzer/MGProfileAnalyzerViewController.h"
#import "../../Utils.h"
#import "../MGSetting.h"
#import "../MGTopicSettingsSupport.h"

@implementation MGProfileAnalyzerSettingsProvider

+ (MGSetting *)rootSetting {
    // Opens straight into the analyzer dashboard — no intermediate settings page.
    // Track Visits, Visited Profiles, About and Reset all live inside the dashboard.
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"profile_analyzer")
                                               viewController:[MGProfileAnalyzerViewController new]];
    setting.searchKeywords = @"profile analyzer followers following mutual unfollow tracker visited stalkers";
    setting.addedContentItems = @[ @"profile_analyzer_auto_refresh" ];
    return MGSettingApplyIconTint(setting, [MGUtils MGColor_InstagramPrimaryText]);
}

@end
