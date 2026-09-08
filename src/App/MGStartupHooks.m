#import "MGStartupHooks.h"

#import "../Utils.h"
#import "MGHookBisect.h"
#import "MGStabilityGuard.h"

FOUNDATION_EXPORT void MGInstallLiquidGlassHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProgressiveBlurHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHeaderActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowingFeedHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoriesActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryAudioToggleHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDirectAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallMessagesActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAggregatedMediaActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfilePhotoZoomHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallBackgroundRefreshHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSeenButtonHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallFollowConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallCreateGroupButtonControlHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallConfirmSendHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSharedLinkCleanupHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallShareLongPressCopyHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallHideMetaAIHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAccountSwitchHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallAdBlockingEarlyHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryAdBlockingHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedFilteringHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFeedFilteringFeedHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNoSuggestedUsersHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallLikeConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakFeedHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakStoryHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakReelsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakMessagesHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakGeneralUIHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallTweakLaunchCriticalHooks(void);
FOUNDATION_EXPORT void MGInstallOpenLinkFromClipboardHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideExploreGridHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideTrendingSearchesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCustomFontHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNavigationHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallSettingsShortcutsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableHapticsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCopyDescriptionHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRecentSearchesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSearchBarIconRemapHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDetailedColorPickerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallEnhancedMediaResolutionHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideMetricsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableFeedAutoplayHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallPostCommentConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSwipeCloseCommentsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCommentActionsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideCommentGiftsButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCommentComposerGalleryUploadHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideStoryTrayHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideThreadsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRepostButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableHomeButtonRefreshHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableStorySeenHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallStickerInteractConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryPollVoteCountsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideReelsHeaderHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideReelsViewerCommentBarHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallReelsPlaybackHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableScrollingReelsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowIndicatorHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallProfileAnalyzerVisitTrackerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableDMStorySeenHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableInstantsCreationHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsActionButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsAutoSaveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsAllowScreenshotHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsReactionConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallInstantsGalleryUploadHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallVisualMsgModifierHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallNoSuggestedChatsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallChangeThemeConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFollowRequestConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDisableTypingStatusHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFullLastActiveHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallShhConfirmHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallHideFriendsMapHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallKeepDeletedMessagesHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallPresenceNotificationsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallAccurateActiveStatusHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCallConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMAudioMsgConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMInteractionConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallDMRefreshConfirmHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallCaptureHidingHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileHeaderControlsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallAudioPageDownloadHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDirectMessageMenuHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallNotesActionsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideDirectCallButtonsHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideFlagButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallFixDuplicateNotificationsHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallOpenPostNativePushHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallDisableAppIconGestureHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallUnlockStoryPreviewHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallUnlockMessagePreviewHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideViewerPlusButtonHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallSearchStoryViewersHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallStoryVideoStickerHooksIfEnabled(void);
FOUNDATION_EXPORT void MGInstallHideRecentHighlightsHooksIfEnabled(void);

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
    // The presence scheduler is constructed while Instagram builds the user
    // session. Installing this with the delayed Messages surface misses that
    // one-time initializer, leaving the configured refresh interval inert.
    MG_INSTALL(MGInstallAccurateActiveStatusHooksIfEnabled);
    // Progressive blur relies on UIScrollEdgeEffect (iOS 26+ only).
    if (SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0")) {
        if ([MGUtils getBoolPref:@"interface_progressive_blur"]) {
            MG_INSTALL(MGInstallProgressiveBlurHooksIfEnabled);
        }
    }
    // Liquid Glass surface hooks install on any iOS: the tab bar experiment
    // gates reshape the bar into the floating pill even pre-26 (only the glass
    // material is unavailable). The ObjC button hooks inside self-skip when
    // their classes are absent, so this is safe on older systems.
    if ([MGUtils mg_isLiquidGlassEffectivelyEnabled]) {
        MG_INSTALL(MGInstallLiquidGlassHooksIfEnabled);
    }
    MG_INSTALL(MGInstallTweakLaunchCriticalHooks);
    MG_INSTALL(MGInstallFollowingFeedHooksIfEnabled);
    MG_INSTALL(MGInstallAdBlockingEarlyHooksIfEnabled);
    MG_INSTALL(MGInstallStoryAdBlockingHooksIfEnabled);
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
    MG_INSTALL(MGInstallLikeConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallDisableFeedAutoplayHooksIfEnabled);
    MG_INSTALL(MGInstallPostCommentConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallSwipeCloseCommentsHooksIfEnabled);
    MG_INSTALL(MGInstallCommentActionsHooksIfEnabled);
    MG_INSTALL(MGInstallHideCommentGiftsButtonHooksIfEnabled);
    MG_INSTALL(MGInstallCommentComposerGalleryUploadHooksIfEnabled);
    MG_INSTALL(MGInstallHideStoryTrayHooksIfEnabled);
    MG_INSTALL(MGInstallHideRecentHighlightsHooksIfEnabled);
    MG_INSTALL(MGInstallHideThreadsHooksIfEnabled);
    MG_INSTALL(MGInstallHideRepostButtonHooksIfEnabled);
    MG_INSTALL(MGInstallDisableHomeButtonRefreshHooksIfEnabled);
    MG_INSTALL(MGInstallCopyDescriptionHooksIfEnabled);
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
    MG_INSTALL(MGInstallStoryAudioToggleHooksIfEnabled);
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
    MG_INSTALL(MGInstallHideReelsHeaderHooksIfEnabled);
    MG_INSTALL(MGInstallHideReelsViewerCommentBarHooksIfEnabled);
    MG_INSTALL(MGInstallDisableScrollingReelsHooksIfEnabled);
    MG_INSTALL(MGInstallHideRepostButtonHooksIfEnabled);
    MG_INSTALL(MGInstallHideMetricsHooksIfEnabled);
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
    MG_INSTALL(MGInstallInstantsAutoSaveHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsAllowScreenshotHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsReactionConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallInstantsGalleryUploadHooksIfEnabled);
    MG_INSTALL(MGInstallVisualMsgModifierHooksIfEnabled);
    MG_INSTALL(MGInstallNoSuggestedChatsHooksIfEnabled);
    MG_INSTALL(MGInstallChangeThemeConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallFollowRequestConfirmHooksIfEnabled);
    MG_INSTALL(MGInstallDisableTypingStatusHooksIfEnabled);
    MG_INSTALL(MGInstallFullLastActiveHooksIfEnabled);
    MG_INSTALL(MGInstallPresenceNotificationsHooksIfEnabled);
    MG_INSTALL(MGInstallShhConfirmHooksIfNeeded);
    MG_INSTALL(MGInstallHideFriendsMapHooksIfEnabled);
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
    MG_INSTALL(MGInstallFollowIndicatorHooksIfEnabled);
    MG_INSTALL(MGInstallProfileHeaderControlsHooksIfNeeded);
    MG_INSTALL(MGInstallProfileAnalyzerVisitTrackerHooksIfEnabled);
    MG_INSTALL(MGInstallSettingsShortcutsHooksIfNeeded);
}

void MGInstallGeneralUIHooksIfNeeded(void) {
    if (MGShouldSuppressFeatureHooks()) {
        MGInstallEssentialAccessHooks();
        return;
    }
    MGHookBisectSetCurrentSurface(@"General UI");
    MG_INSTALL(MGInstallAccountSwitchHooksIfNeeded);
    MG_INSTALL(MGInstallTweakGeneralUIHooksIfNeeded);
    MG_INSTALL(MGInstallSharedLinkCleanupHooksIfEnabled);
    MG_INSTALL(MGInstallShareLongPressCopyHooksIfNeeded);
    MG_INSTALL(MGInstallHideMetaAIHooksIfEnabled);
    MG_INSTALL(MGInstallNoSuggestedUsersHooksIfEnabled);
    MG_INSTALL(MGInstallOpenLinkFromClipboardHooksIfEnabled);
    MG_INSTALL(MGInstallHideExploreGridHooksIfEnabled);
    MG_INSTALL(MGInstallHideTrendingSearchesHooksIfEnabled);
    MG_INSTALL(MGInstallCustomFontHooksIfEnabled);
    MG_INSTALL(MGInstallNavigationHooksIfNeeded);
    MG_INSTALL(MGInstallSettingsShortcutsHooksIfNeeded);
    MG_INSTALL(MGInstallDisableHapticsHooksIfEnabled);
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
