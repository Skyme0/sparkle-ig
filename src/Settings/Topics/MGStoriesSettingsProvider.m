#import "MGStrings.h"
#import "MGStoriesSettingsProvider.h"

#import "../../Features/Stories/StoryAudioToggle.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Utils.h"
#import "../MGSettingsViewController.h"
#import "../MGTopicSettingsSupport.h"
static NSString *const kMGStoriesActionButtonEnabledKey = @"stories_action_btn";

static NSDictionary *MGStoriesSeenReceiptsSection(void);
static NSArray *MGStoriesSettingsSections(void);

@interface MGStoriesSettingsViewController : MGSettingsViewController
@end

@implementation MGStoriesSettingsViewController
- (instancetype)init {
    return [super initWithTitle:MGL(@"STORIES_OTHER_STORIES_TITLE") sections:MGStoriesSettingsSections() reduceMargin:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self replaceSections:MGStoriesSettingsSections()];
}

- (void)switchChanged:(UISwitch *)sender {
    MGSetting *row = [self settingForSender:sender];
    [super switchChanged:sender];
    if ([row.defaultsKey isEqualToString:@"stories_manual_seen"]) {
        [self replaceSections:MGStoriesSettingsSections()];
    }
}
@end

static NSDictionary *MGStoriesSeenReceiptsSection(void) {
    BOOL manualSeen = [MGUtils getBoolPref:@"stories_manual_seen"];
    MGSetting *manualSeenList = [MGSetting navigationCellWithTitle:MGStoryManualSeenListTitle(manualSeen)
                                                            subtitle:@""
                                                                icon:MGSettingsIcon(@"users")
                                                      viewController:MGStoryManualSeenListViewController()];
    manualSeenList.userInfo = @{@"accessoryText" : [NSString stringWithFormat:@"%lu", (unsigned long)MGStoryManualSeenUserList(manualSeen).count]};
    // The list flips between an exclude and an include list with the manual-seen
    // switch, so its explanation has to flip with it.
    manualSeenList.helpText = manualSeen ? MGL(@"STORIES_SEEN_RECEIPTS_EXCLUDED_USERS_HELP")
                                         : MGL(@"STORIES_SEEN_RECEIPTS_INCLUDED_USERS_HELP");

    // The auto-seen triggers only do anything while manual seen is on. Keep their
    // stored value but lock the cells when manual seen is off.
    MGSetting *markSeenOnLike = [MGSetting switchCellWithTitle:MGL(@"STORIES_GENERAL_MARK_SEEN_LIKE_TITLE") icon:MGSettingsIcon(@"heart") defaultsKey:@"stories_mark_seen_on_like"];
    MGSetting *markSeenOnReply = [MGSetting switchCellWithTitle:MGL(@"STORIES_GENERAL_MARK_SEEN_REPLY_TITLE") icon:MGSettingsIcon(@"reply") defaultsKey:@"stories_mark_seen_on_reply"];
    markSeenOnLike.helpText = MGL(@"STORIES_SEEN_RECEIPTS_MARK_SEEN_LIKE_HELP");
    markSeenOnReply.helpText = MGL(@"STORIES_SEEN_RECEIPTS_MARK_SEEN_REPLY_HELP");
    markSeenOnLike.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"stories_manual_seen"];
    };
    markSeenOnReply.enabledProvider = ^BOOL {
        return [MGUtils getBoolPref:@"stories_manual_seen"];
    };

    return MGTopicSection(MGL(@"STORIES_SEEN_RECEIPTS_HEADER"), @[
        MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_MESSAGING_MANUALLY_MARK_SEEN_TITLE")
                                       icon:MGSettingsIcon(@"eye")
                                defaultsKey:@"stories_manual_seen"],
                           MGL(@"STORIES_SEEN_RECEIPTS_MANUALLY_MARK_SEEN_HELP")),
        markSeenOnLike,
        markSeenOnReply,
        manualSeenList,
    ],
                           nil);
}

static NSArray *MGStoriesSettingsSections(void) {
    return @[
        MGTopicSection(MGL(@"FEED_ACTION_BUTTON_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_ACTION_BUTTON_STORIES_ACTION_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"action")
                                    defaultsKey:kMGStoriesActionButtonEnabledKey],
                               MGL(@"STORIES_ACTION_BUTTON_ENABLED_HELP")),
            MGActionButtonDefaultActionNavigationSetting(MGActionButtonSourceStories),
            MGActionButtonConfigurationNavigationSetting(MGActionButtonSourceStories, MGL(@"STORIES_OTHER_STORIES_TITLE"), MGActionButtonSupportedActionsForSource(MGActionButtonSourceStories), MGActionButtonDefaultSectionsForSource(MGActionButtonSourceStories))
        ],
                        nil),
        MGStoriesSeenReceiptsSection(), MGTopicSection(MGL(@"STORIES_STORY_NAVIGATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"MESSAGES_VISUAL_MESSAGES_STOP_AUTO_ADVANCE_TITLE")
                                           icon:MGSettingsIcon(@"autoscroll")
                                    defaultsKey:@"stories_stop_auto_advance"],
                               MGL(@"STORIES_NAVIGATION_STOP_AUTO_ADVANCE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_STORY_NAVIGATION_ADVANCE_EYE_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"eye")
                                    defaultsKey:@"stories_advance_on_manual_seen"],
                               MGL(@"STORIES_NAVIGATION_ADVANCE_EYE_BUTTON_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_STORY_NAVIGATION_ADVANCE_STORY_LIKE_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"stories_advance_on_like_seen"],
                               MGL(@"STORIES_NAVIGATION_ADVANCE_STORY_LIKE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_STORY_NAVIGATION_ADVANCE_STORY_REPLY_TITLE")
                                           icon:MGSettingsIcon(@"reply")
                                    defaultsKey:@"stories_advance_on_reply_seen"],
                               MGL(@"STORIES_NAVIGATION_ADVANCE_STORY_REPLY_HELP")),
        ],
                                                         nil),
        MGTopicSection(MGL(@"STORIES_CONFIRMATIONS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"FEED_CONFIRMATION_CONFIRM_LIKE_TITLE")
                                           icon:MGSettingsIcon(@"heart")
                                    defaultsKey:@"stories_confirm_like"],
                               MGL(@"STORIES_CONFIRMATIONS_CONFIRM_LIKE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                                           icon:MGSettingsIcon(@"reactions")
                                    defaultsKey:@"stories_confirm_quick_reaction"],
                               MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_STICKER_INTERACTION_TITLE")
                                           icon:MGSettingsIcon(@"sticker")
                                    defaultsKey:@"stories_confirm_sticker"],
                               MGL(@"STORIES_CONFIRMATIONS_CONFIRM_STICKER_HELP"))
        ],
                        nil),
        
        MGTopicSection(MGL(@"STORIES_INSTAGRAM_PLUS_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_INSTAGRAM_PLUS_UNLOCK_STORY_PREVIEW_TITLE")
                                           icon:MGSettingsIcon(@"story_preview")
                                    defaultsKey:@"stories_unlock_preview"],
                               MGL(@"STORIES_INSTAGRAM_PLUS_UNLOCK_STORY_PREVIEW_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_INSTAGRAM_PLUS_HIDE_INSTAGRAM_PLUS_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"aura")
                                    defaultsKey:@"stories_hide_ig_plus_button"],
                               MGL(@"STORIES_INSTAGRAM_PLUS_HIDE_BUTTON_HELP"))
        ],
                        nil),

        MGTopicSection(MGL(@"INSTANTS_CREATION_HEADER"), @[
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_CREATION_ALLOW_VIDEOS_PHOTO_STICKER_TITLE")
                                           icon:MGSettingsIcon(@"video")
                                    defaultsKey:@"stories_allow_video_sticker"],
                               MGL(@"STORIES_CREATION_ALLOW_VIDEOS_PHOTO_STICKER_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_CREATION_SHOW_GALLERY_UPLOAD_BUTTON_TITLE")
                                           icon:MGSettingsIcon(@"martygram_gallery")
                                    defaultsKey:@"stories_gallery_upload_sticker"],
                               MGL(@"STORIES_CREATION_GALLERY_STICKER_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_CREATION_USE_DETAILED_COLOR_PICKER_TITLE")
                                           icon:MGSettingsIcon(@"eyedropper")
                                    defaultsKey:@"stories_detailed_color_picker"],
                               MGL(@"STORIES_CREATION_DETAILED_COLOR_PICKER_HELP"))
        ],
                        nil),

        MGTopicSection(MGL(@"STORIES_OTHER_HEADER"), @[
            ({
                MGSetting *storyAudioToggle = [MGSetting switchCellWithTitle:MGL(@"STORIES_PLAYBACK_AUDIO_TOGGLE_TITLE")
                                                                           icon:MGSettingsIcon(@"volume")
                                                                    defaultsKey:@"stories_audio_toggle"];
                storyAudioToggle.switchChangeHandler = ^(BOOL isOn) {
                    MGPreferenceSetObject(@(isOn), @"stories_audio_toggle");
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGStoryAudioTogglePreferenceDidChangeNotification object:nil];
                };
                storyAudioToggle.helpText = MGL(@"STORIES_PLAYBACK_AUDIO_TOGGLE_HELP");
                storyAudioToggle;
            }),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_SEARCH_VIEWER_LIST_TITLE")
                                           icon:MGSettingsIcon(@"search")
                                    defaultsKey:@"stories_search_viewer_list"],
                               MGL(@"STORIES_OTHER_SEARCH_VIEWER_LIST_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_HIDE_JOIN_TRENDING_TITLE")
                                           icon:MGSettingsIcon(@"arrow_up_right")
                                    defaultsKey:@"stories_hide_join_trending"],
                               MGL(@"STORIES_OTHER_HIDE_JOIN_TRENDING_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_HIDE_RECENT_HIGHLIGHTS_TITLE")
                                           icon:MGSettingsIcon(@"highlights")
                                    defaultsKey:@"stories_hide_recent_highlights"],
                               MGL(@"STORIES_OTHER_HIDE_RECENT_HIGHLIGHTS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_SHOW_STORY_MENTIONS_TITLE")
                                           icon:MGSettingsIcon(@"mention")
                                    defaultsKey:@"stories_mentions_btn"],
                               MGL(@"STORIES_OTHER_SHOW_STORY_MENTIONS_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_MENTIONS_COUNT_BADGE_TITLE")
                                           icon:MGSettingsIcon(@"users")
                                    defaultsKey:@"stories_mentions_count_badge"],
                               MGL(@"STORIES_OTHER_MENTIONS_COUNT_BADGE_HELP")),
            MGSettingWithHelp([MGSetting switchCellWithTitle:MGL(@"STORIES_OTHER_SHOW_POLL_VOTE_COUNTS_TITLE")
                                           icon:MGSettingsIcon(@"poll")
                                    defaultsKey:@"stories_poll_vote_counts"],
                               MGL(@"STORIES_OTHER_SHOW_POLL_VOTE_COUNTS_HELP")),
        ],
                        nil)
    ];
}

@implementation MGStoriesSettingsProvider

+ (MGSetting *)rootSetting {
    MGSetting *setting = [MGSetting navigationCellWithTitle:MGL(@"STORIES_OTHER_STORIES_TITLE")
                                                     subtitle:@""
                                                         icon:MGSettingsIcon(@"story")
                                               viewController:[[MGStoriesSettingsViewController alloc] init]];
    setting.searchSectionsProvider = ^NSArray * {
        return MGStoriesSettingsSections();
    };
    return MGSettingApplyIconTint(setting, [MGUtils MGColor_InstagramPrimaryText]);
}

@end
