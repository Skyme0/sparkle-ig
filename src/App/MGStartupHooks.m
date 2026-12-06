#import "MGStartupHooks.h"

#import "../Utils.h"
#import "../Shared/i18n/MGLanguagePackUpdater.h"
#import "../Shared/Updates/MGUpdateChecker.h"
#import "MGHookBisect.h"
#import "MGStabilityGuard.h"
#import "../Features/Tools/MGNetworkInterceptor.h"

FOUNDATION_EXPORT void MGInstallLiquidGlassHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNativeTabBarHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProgressiveBlurHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDebugButtonIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHeaderActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowingFeedHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoriesActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryButtonRelayoutHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallStoryAudioToggleHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryPlaybackControlsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideAudioUnavailableToastHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideMetaAIStoryCameraHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallStoryAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDirectAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallMessagesActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAggregatedMediaActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfilePhotoZoomHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileSuggestionsButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSquareGridHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallBackgroundRefreshHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSeenButtonHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallFollowConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallCreateGroupButtonControlHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallConfirmSendHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSharedLinkCleanupHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallBrowserLinkRoutingHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallShareLongPressCopyHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallShareSheetPinsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallSearchPinsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallRestoreAccountSearchHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallHideMetaAIHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAccountSwitchHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallAdBlockingEarlyHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryAdBlockingHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedFilteringHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedFilteringFeedHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNoSuggestedUsersHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideMuseHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallLikeConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakFeedHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakStoryHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakReelsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakMessagesHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakGeneralUIHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDownloadNotificationRoutingHooks(void);
FOUNDATION_EXPORT void MGInstallTweakLaunchCriticalHooks(void);
FOUNDATION_EXPORT void MGInstallOpenLinkFromClipboardHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideExploreGridHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideTrendingSearchesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCustomFontHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallOLEDDarkModeHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNavigationHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallSettingsShortcutsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableHapticsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstagramToastDesignHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallCopyDescriptionHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallTappableTextLinksHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRecentSearchesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSearchBarIconRemapHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDetailedColorPickerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallEnhancedMediaResolutionHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideMetricsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableFeedAutoplayHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedRefreshConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallPostCommentConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSwipeCloseCommentsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCommentActionsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideCommentGiftsButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideCommentEmojiBarHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCommentComposerGalleryUploadHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideStoryTrayHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRepostButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideVisualSearchButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableHomeButtonRefreshHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableStorySeenHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallStickerInteractConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryPollVoteCountsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideReelsHeaderHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallRepostDateHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideReelsViewerCommentBarHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsPlaybackHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallReelsPlaybackControlsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsStopLoopingHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallReelsHoldToPauseHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableScrollingReelsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsAutoScrollDefaultHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowIndicatorHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileAnalyzerVisitTrackerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileAnalyzerAutoRefreshIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableDMStorySeenHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableInstantsCreationHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsNavigationBarItemsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallInstantsAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsAllowScreenshotHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsReactionConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsGalleryUploadHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsManualSeenHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsHideInInboxHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallVisualMsgModifierHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNoSuggestedChatsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallChangeThemeConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowRequestConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableTypingStatusHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFullLastActiveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallShhConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallHideFriendsMapHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFakeLocationHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallFriendsMapFakeLocationButtonHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallKeepDeletedMessagesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHiddenChatsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallPresenceNotificationsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAccurateActiveStatusHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCallConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMAudioMsgConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMInteractionConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMRefreshConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCaptureHidingHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileHeaderControlsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileSavedTabHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileGridHideReelsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileExactFollowerCountHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileHighlightReorderHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileReelsSortModeHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallAudioPageDownloadHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDirectMessageMenuHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallNotesActionsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideDirectCallButtonsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideFlagButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFixDuplicateNotificationsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallOpenPostNativePushHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallEditsShareFallbackHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableAppIconGestureHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAppIconResetGuardHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallUnlockStoryPreviewHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallUnlockMessagePreviewHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideViewerPlusButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSearchStoryViewersHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryVideoStickerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRecentHighlightsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryHighlightTrayTrackingHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallKeepOtherAudioPlayingHooksIfNeeded(void);

// Master kill switch: when YES, suppress all feature hook installation, but
// keep the home long-press shortcut so users can still reach Settings to turn
// it back off. Toggling requires a restart (each installer is dispatch_once).
static BOOL MGShouldSuppressFeatureHooks(void) {
    return [MGUtils getBoolPref:@"tools_disable_all"] || MGStabilityGuardIsSafeStartupMode();
}

// Hooks that must always install regardless of the kill switch so users keep
// access to MartyGram Settings (home tab long-press → settings).
static void MGInstallEssentialAccessHooks(void) {
    MGInstallNavigationHooksIfNeeded();
    MGInstallSettingsShortcutsHooksIfNeeded();
}

// Every feature installer below goes through MG_INSTALL so a single installer
// can be skipped at launch from Settings > Tools > Hook Bisect. Feature prefs
// can't do this: most installers ignore their pref and install unconditionally,
// leaving the swizzle (and its per-layout work) in place with the feature "off".
#define MG_INSTALL(installer)                                    \
    do {                                                          \
        if (!MGHookBisectShouldSkipInstaller(#installer))        \
            installer();                                          \
    } while (0)

void MGInstallLaunchCriticalHooks(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Launch");
    // Installed first so requests made during startup are recorded. A no-op
    // unless recording is on.
    MG_INSTALL(MGNetworkInterceptorInstallIfEnabled);
    // The presence scheduler is constructed while Instagram builds the user
    // session. Installing this with the delayed Messages surface misses that
    // one-time initializer, leaving the configured refresh interval inert.
    MG_INSTALL(MGInstallAccurateActiveStatusHooksIfEnabled);
    // The scroll edge style relies on UIScrollEdgeEffect (iOS 26+ only). The
    // hooks install in every mode and read the style at call time, so changing
    // it applies live; Off makes them pass through.
    if (SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0")) {
        MG_INSTALL(MGInstallProgressiveBlurHooksIfEnabled);
    }
    // Liquid Glass surface hooks install on any iOS: the tab bar experiment
    // gates reshape the bar into the floating pill even pre-26 (only the glass
    // material is unavailable). The ObjC button hooks inside self-skip when
    // their classes are absent, so this is safe on older systems. They install
    // in every mode: Follow still needs the tab bar behavior hooks.
    MG_INSTALL(MGInstallLiquidGlassHooksIfEnabled);
    // Instagram picks its tab bar implementation inside IGTabBarController's
    // init, which runs before any surface timer fires.
    MG_INSTALL(MGInstallNativeTabBarHooksIfEnabled);
    MG_INSTALL(MGInstallTweakLaunchCriticalHooks);
    MG_INSTALL(MGInstallFollowingFeedHooksIfEnabled);
    MG_INSTALL(MGInstallAdBlockingEarlyHooksIfEnabled);
    // Instagram starts locating (and the Friends Map uploads) as the session comes
    // up. A fake location installed with the delayed Messages surface would let
    // that first upload carry the real position.
    MG_INSTALL(MGInstallFakeLocationHooksIfNeeded);
    MG_INSTALL(MGInstallStoryAdBlockingHooksIfEnabled);
    // The audio session manager reads its mode gate once as the user session
    // starts, so the override has to be registered before that.
    MG_INSTALL(MGInstallKeepOtherAudioPlayingHooksIfNeeded);
    // Instagram resets the app icon shortly after launch. On a slow cold launch
    // its reset can come before the surface timers fire, so the guard goes in
    // here. Installed in every mode; the stored pick is read on every call.
    MG_INSTALL(MGInstallAppIconResetGuardHooksIfNeeded);
    // A share from Edits can be the URL that cold-launches the app, and that URL
    // is delivered while the first scene connects.
    MG_INSTALL(MGInstallEditsShareFallbackHooksIfNeeded);
    MG_INSTALL(MGInstallNavigationHooksIfNeeded);
    MG_INSTALL(MGInstallSettingsShortcutsHooksIfNeeded);
}

void MGInstallFeedSurfaceHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Feed");
    MG_INSTALL(MGInstallTweakFeedHooksIfNeeded);
    MG_INSTALL(MGInstallFeedFilteringFeedHooksIfEnabled);
    MG_INSTALL(MGInstallFeedActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallHeaderActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallBackgroundRefreshHooksIfEnabled);
    MG_INSTALL(MGInstallFeedRefreshConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallLikeConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallDisableFeedAutoplayHooksIfEnabled);
    MG_INSTALL(MGInstallPostCommentConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallSwipeCloseCommentsHooksIfEnabled);
    MG_INSTALL(MGInstallCommentActionsHooksIfEnabled);
    MG_INSTALL(MGInstallHideCommentGiftsButtonHooksIfEnabled);
    MG_INSTALL(MGInstallHideCommentEmojiBarHooksIfEnabled);
    MG_INSTALL(MGInstallCommentComposerGalleryUploadHooksIfEnabled);
    MG_INSTALL(MGInstallHideStoryTrayHooksIfEnabled);
    MG_INSTALL(MGInstallHideRecentHighlightsHooksIfEnabled);
    MG_INSTALL(MGInstallHideRepostButtonHooksIfEnabled);
    MG_INSTALL(MGInstallDisableHomeButtonRefreshHooksIfEnabled);
    MG_INSTALL(MGInstallCopyDescriptionHooksIfEnabled);
    MG_INSTALL(MGInstallTappableTextLinksHooksIfEnabled);
    MG_INSTALL(MGInstallHideMetricsHooksIfEnabled);
    MG_INSTALL(MGInstallDisableAppIconGestureHooksIfEnabled);
}

void MGInstallStorySurfaceHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Stories");
    MG_INSTALL(MGInstallTweakStoryHooksIfNeeded);
    MG_INSTALL(MGInstallFeedFilteringHooksIfEnabled);
    MG_INSTALL(MGInstallStoriesActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallStoryButtonRelayoutHooksIfNeeded);
    MG_INSTALL(MGInstallStoryAudioToggleHooksIfEnabled);
    MG_INSTALL(MGInstallStoryPlaybackControlsHooksIfEnabled);
    MG_INSTALL(MGInstallHideAudioUnavailableToastHooksIfEnabled);
    MG_INSTALL(MGInstallHideMetaAIStoryCameraHooksIfNeeded);
    MG_INSTALL(MGInstallStoryAutoSaveHooksIfEnabled);
    MG_INSTALL(MGInstallSeenButtonHooksIfNeeded);
    MG_INSTALL(MGInstallHideMetaAIHooksIfEnabled);
    MG_INSTALL(MGInstallLikeConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallDisableStorySeenHooksIfNeeded);
    MG_INSTALL(MGInstallStickerInteractConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallStoryPollVoteCountsHooksIfEnabled);
    MG_INSTALL(MGInstallDetailedColorPickerHooksIfEnabled);
    MG_INSTALL(MGInstallUnlockStoryPreviewHooksIfEnabled);
    MG_INSTALL(MGInstallHideViewerPlusButtonHooksIfEnabled);
    MG_INSTALL(MGInstallSearchStoryViewersHooksIfEnabled);
    MG_INSTALL(MGInstallStoryVideoStickerHooksIfEnabled);
}

void MGInstallReelsSurfaceHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Reels");
    MG_INSTALL(MGInstallTweakReelsHooksIfNeeded);
    MG_INSTALL(MGInstallReelsActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallFeedFilteringHooksIfEnabled);
    MG_INSTALL(MGInstallLikeConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallReelsPlaybackHooksIfNeeded);
    MG_INSTALL(MGInstallReelsPlaybackControlsHooksIfEnabled);
    MG_INSTALL(MGInstallReelsStopLoopingHooksIfNeeded);
    MG_INSTALL(MGInstallReelsHoldToPauseHooksIfNeeded);
    MG_INSTALL(MGInstallHideReelsHeaderHooksIfEnabled);
    MG_INSTALL(MGInstallRepostDateHooksIfEnabled);
    MG_INSTALL(MGInstallHideReelsViewerCommentBarHooksIfEnabled);
    MG_INSTALL(MGInstallDisableScrollingReelsHooksIfEnabled);
    MG_INSTALL(MGInstallReelsAutoScrollDefaultHooksIfEnabled);
    MG_INSTALL(MGInstallHideRepostButtonHooksIfEnabled);
    MG_INSTALL(MGInstallHideVisualSearchButtonHooksIfEnabled);
    MG_INSTALL(MGInstallHideMetricsHooksIfEnabled);
    MG_INSTALL(MGInstallTappableTextLinksHooksIfEnabled);
}

void MGInstallMessagesSurfaceHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Messages");
    MG_INSTALL(MGInstallTweakMessagesHooksIfNeeded);
    MG_INSTALL(MGInstallDirectAutoSaveHooksIfEnabled);
    MG_INSTALL(MGInstallMessagesActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallAggregatedMediaActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallSeenButtonHooksIfNeeded);
    MG_INSTALL(MGInstallCreateGroupButtonControlHooksIfEnabled);
    MG_INSTALL(MGInstallConfirmSendHooksIfEnabled);
    MG_INSTALL(MGInstallHideMetaAIHooksIfEnabled);
    MG_INSTALL(MGInstallDisableDMStorySeenHooksIfNeeded);
    MG_INSTALL(MGInstallDisableInstantsCreationHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsNavigationBarItemsHooksIfNeeded);
    MG_INSTALL(MGInstallInstantsAutoSaveHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsAllowScreenshotHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsReactionConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsGalleryUploadHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsManualSeenHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsHideInInboxHooksIfEnabled);
    MG_INSTALL(MGInstallVisualMsgModifierHooksIfEnabled);
    MG_INSTALL(MGInstallNoSuggestedChatsHooksIfEnabled);
    MG_INSTALL(MGInstallHiddenChatsHooksIfEnabled);
    MG_INSTALL(MGInstallChangeThemeConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallFollowRequestConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDisableTypingStatusHooksIfEnabled);
    MG_INSTALL(MGInstallFullLastActiveHooksIfEnabled);
    MG_INSTALL(MGInstallPresenceNotificationsHooksIfEnabled);
    MG_INSTALL(MGInstallShhConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallHideFriendsMapHooksIfEnabled);
    MG_INSTALL(MGInstallFriendsMapFakeLocationButtonHooksIfNeeded);
    MG_INSTALL(MGInstallKeepDeletedMessagesHooksIfEnabled);
    MG_INSTALL(MGInstallCallConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDMAudioMsgConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDMInteractionConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDMRefreshConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDirectMessageMenuHooksIfNeeded);
    MG_INSTALL(MGInstallNotesActionsHooksIfEnabled);
    MG_INSTALL(MGInstallHideDirectCallButtonsHooksIfEnabled);
    MG_INSTALL(MGInstallHideFlagButtonHooksIfEnabled);
    MG_INSTALL(MGInstallUnlockMessagePreviewHooksIfEnabled);
    MG_INSTALL(MGInstallHideRecentSearchesHooksIfEnabled);
    MG_INSTALL(MGInstallDetailedColorPickerHooksIfEnabled);
    MG_INSTALL(MGInstallHeaderActionButtonHooksIfEnabled);
}

void MGInstallProfileSurfaceHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"Profile");
    MG_INSTALL(MGInstallProfileActionButtonHooksIfEnabled);
    MG_INSTALL(MGInstallProfilePhotoZoomHooksIfEnabled);
    MG_INSTALL(MGInstallFollowConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallNoSuggestedUsersHooksIfEnabled);
    MG_INSTALL(MGInstallProfileSuggestionsButtonHooksIfEnabled);
    MG_INSTALL(MGInstallFollowIndicatorHooksIfEnabled);
    MG_INSTALL(MGInstallProfileHeaderControlsHooksIfNeeded);
    MG_INSTALL(MGInstallProfileSavedTabHooksIfNeeded);
    MG_INSTALL(MGInstallProfileGridHideReelsHooksIfNeeded);
    MG_INSTALL(MGInstallProfileExactFollowerCountHooksIfNeeded);
    MG_INSTALL(MGInstallProfileHighlightReorderHooksIfNeeded);
    MG_INSTALL(MGInstallProfileReelsSortModeHooksIfNeeded);
    MG_INSTALL(MGInstallProfileAnalyzerVisitTrackerHooksIfEnabled);
    // Not a hook: re-scans the active account when its last scan is older than the
    // chosen interval.
    MG_INSTALL(MGInstallProfileAnalyzerAutoRefreshIfNeeded);
    MG_INSTALL(MGInstallStoryHighlightTrayTrackingHooksIfNeeded);
    MG_INSTALL(MGInstallSettingsShortcutsHooksIfNeeded);
}

void MGInstallGeneralUIHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"General UI");
    // Not a hook: the language packs already installed ask the catalog whether newer builds of
    // themselves exist. It throttles itself to once a day and delays past launch, so it costs a
    // no-op call here on every other launch.
    [MGLanguagePackUpdater checkForUpdatesIfDue];
    // Not a hook either: offers a newer MartyGram once launch settles, refreshing the feed when due.
    [MGUpdateChecker scheduleLaunchCheck];
    MG_INSTALL(MGInstallAccountSwitchHooksIfNeeded);
    MG_INSTALL(MGInstallTweakGeneralUIHooksIfNeeded);
    // Not a hook: shows the floating debug button from Tools > Diagnostics.
    MG_INSTALL(MGInstallDebugButtonIfEnabled);
    // Installed regardless of the toggle: a notification posted before the user
    // turned it off can still be tapped afterwards.
    MG_INSTALL(MGInstallDownloadNotificationRoutingHooks);
    MG_INSTALL(MGInstallSharedLinkCleanupHooksIfEnabled);
    // Installed regardless of the setting: the mode is read on every browser launch.
    MG_INSTALL(MGInstallBrowserLinkRoutingHooksIfNeeded);
    MG_INSTALL(MGInstallShareLongPressCopyHooksIfNeeded);
    MG_INSTALL(MGInstallShareSheetPinsHooksIfNeeded);
    MG_INSTALL(MGInstallSearchPinsHooksIfNeeded);
    MG_INSTALL(MGInstallRestoreAccountSearchHooksIfNeeded);
    MG_INSTALL(MGInstallHideMetaAIHooksIfEnabled);
    // Installed regardless of the toggles: both are read at call time.
    MG_INSTALL(MGInstallHideMuseHooksIfNeeded);
    MG_INSTALL(MGInstallNoSuggestedUsersHooksIfEnabled);
    MG_INSTALL(MGInstallOpenLinkFromClipboardHooksIfEnabled);
    MG_INSTALL(MGInstallHideExploreGridHooksIfEnabled);
    MG_INSTALL(MGInstallSquareGridHooksIfEnabled);
    MG_INSTALL(MGInstallHideTrendingSearchesHooksIfEnabled);
    MG_INSTALL(MGInstallCustomFontHooksIfEnabled);
    MG_INSTALL(MGInstallOLEDDarkModeHooksIfEnabled);
    MG_INSTALL(MGInstallNavigationHooksIfNeeded);
    MG_INSTALL(MGInstallSettingsShortcutsHooksIfNeeded);
    MG_INSTALL(MGInstallDisableHapticsHooksIfEnabled);
    // Installed in every mode (iOS 26+ only): the mode is read on every call.
    MG_INSTALL(MGInstallInstagramToastDesignHooksIfNeeded);
    MG_INSTALL(MGInstallCopyDescriptionHooksIfEnabled);
    MG_INSTALL(MGInstallHideRecentSearchesHooksIfEnabled);
    MG_INSTALL(MGInstallSearchBarIconRemapHooksIfNeeded);
    MG_INSTALL(MGInstallEnhancedMediaResolutionHooksIfEnabled);
    MG_INSTALL(MGInstallAudioPageDownloadHooksIfNeeded);
    MG_INSTALL(MGInstallCaptureHidingHooksIfNeeded);
    MG_INSTALL(MGInstallFixDuplicateNotificationsHooksIfNeeded);
    MG_INSTALL(MGInstallOpenPostNativePushHooksIfNeeded);
}

void MGInstallEnabledFeatureHooks(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGInstallGeneralUIHooksIfNeeded();
    MGInstallFeedSurfaceHooksIfNeeded();
    MGInstallStorySurfaceHooksIfNeeded();
    MGInstallReelsSurfaceHooksIfNeeded();
    MGInstallMessagesSurfaceHooksIfNeeded();
    MGInstallProfileSurfaceHooksIfNeeded();
}
