#import "MGStrings.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../AssetUtils.h"
#import "../../Features/Messages/DeletedMessagesLog/MGDeletedMessagesViewController.h"
#import "../../InstagramHeaders.h"
#import "../../Networking/MGInstagramAPI.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"
#import "../Audio/MGAudioDownloadCoordinator.h"
#import "../Audio/MGAudioItem.h"
#import "../Downloads/MGDownloadHelpers.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryOriginController.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../MediaDownload/MGMediaQualityManager.h"
#import "../MediaPreview/MGFullScreenMediaPlayer.h"
#import "../MediaPreview/MGMediaItem.h"
#import "../../Features/Instants/InstantsResolver.h"
#import "../Instants/MGInstantsAutoSave.h"
#import "../Instants/MGInstantsManualSeenUsers.h"
#import "../MediaTrim/MGTrimEntry.h"
#import "../Messages/MGDirectAutoSave.h"
#import "../Messages/MGDirectSeenContext.h"
#import "../Messages/MGDirectUserResolver.h"
#import "../PhotoEdit/MGPhotoEditEntry.h"
#import "../Stories/MGStoryAutoSave.h"
#import "../Stories/MGStoryContext.h"
#import "../Stories/MGStoryDynamicRange.h"
#import "../UI/MGChrome.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "../../Features/Instants/InstantsAdvance.h"
#import "../../Features/Instants/InstantsManualSeen.h"
#import "../Privacy/MGProtectedAccounts.h"
#import "ActionButtonCore.h"
#import "MGActionButtonConfiguration.h"
#import "MGActionDescriptor.h"
#import "MGBulkMediaSelectionViewController.h"

NSString *const kMGActionNone = @"none";
NSString *const kMGActionDownloadLibrary = @"download_library";
NSString *const kMGActionDownloadShare = @"download_share";
NSString *const kMGActionCopyDownloadLink = @"copy_download_link";
NSString *const kMGActionCopyMedia = @"copy_media";
NSString *const kMGActionDownloadGallery = @"download_gallery";
NSString *const kMGActionTrimSave = @"trim_save";
NSString *const kMGActionEditSave = @"edit_save";
NSString *const kMGActionDownloadAudio = @"download_audio";
NSString *const kMGActionDownloadAudioShare = @"download_audio_share";
NSString *const kMGActionDownloadAudioGallery = @"download_audio_gallery";
NSString *const kMGActionPlayAudio = @"play_audio";
NSString *const kMGActionCopyAudioURL = @"copy_audio_url";
NSString *const kMGActionDownloadAll = @"download_all";
NSString *const kMGActionDownloadAllLibrary = @"download_all_library";
NSString *const kMGActionDownloadAllShare = @"download_all_share";
NSString *const kMGActionDownloadAllGallery = @"download_all_gallery";
NSString *const kMGActionDownloadAllClipboard = @"download_all_clipboard";
NSString *const kMGActionDownloadAllLinks = @"download_all_links";
NSString *const kMGActionExpand = @"expand";
NSString *const kMGActionViewThumbnail = @"view_thumbnail";
NSString *const kMGActionCopyCaption = @"copy_caption";
NSString *const kMGActionCopyLink = @"copy_link";
NSString *const kMGActionOpenTopicSettings = @"open_topic_settings";
NSString *const kMGActionDeletedMessagesLog = @"deleted_messages_log";
NSString *const kMGActionRepost = @"repost";
NSString *const kMGActionToggleStorySeenUserRule = @"toggle_story_seen_user_rule";
NSString *const kMGActionToggleStoryAutoSaveUserRule = @"toggle_story_auto_save_user_rule";
NSString *const kMGActionToggleDirectAutoSaveThreadRule = @"toggle_direct_auto_save_thread_rule";
NSString *const kMGActionToggleInstantsAutoSaveUserRule = @"toggle_instants_auto_save_user_rule";
NSString *const kMGActionInstantsMarkSeen = @"instants_mark_seen";
NSString *const kMGActionToggleInstantsManualSeenUserRule = @"toggle_instants_manual_seen_user_rule";

/// Defined further down, next to the other Instants executors, but needed by the
/// action-availability switch above it.
static NSString *MGInstantsMarkSeenMediaPKForContext(MGActionButtonContext *context);
NSString *const kMGActionToggleProfileStorySeenUserRule = @"toggle_profile_story_seen_user_rule";
NSString *const kMGActionToggleProfileMessagesSeenUserRule = @"toggle_profile_messages_seen_user_rule";
NSString *const kMGActionStoryMentionsSheet = @"story_mentions_sheet";
NSString *const kMGActionProfileCopyInfo = @"profile_copy_info";
NSString *const kMGActionProfileCopyID = @"profile_copy_id";
NSString *const kMGActionProfileCopyUsername = @"profile_copy_username";
NSString *const kMGActionProfileCopyName = @"profile_copy_name";
NSString *const kMGActionProfileCopyBio = @"profile_copy_bio";
NSString *const kMGActionProfileCopyLink = @"profile_copy_link";
NSString *const MGActionButtonConfigurationDidChangeNotification = @"MGActionButtonConfigurationDidChangeNotification";

static const void *kMGActionButtonContextAssocKey = &kMGActionButtonContextAssocKey;
static const void *kMGActionButtonTapActionAssocKey = &kMGActionButtonTapActionAssocKey;
static const void *kMGActionButtonHapticActionAssocKey = &kMGActionButtonHapticActionAssocKey;
static const void *kMGActionButtonIconImageViewAssocKey = &kMGActionButtonIconImageViewAssocKey;
static const void *kMGActionButtonIconWidthConstraintAssocKey = &kMGActionButtonIconWidthConstraintAssocKey;
static const void *kMGActionButtonIconHeightConstraintAssocKey = &kMGActionButtonIconHeightConstraintAssocKey;
static const void *kMGActionButtonMenuSignatureAssocKey = &kMGActionButtonMenuSignatureAssocKey;
static const void *kMGActionButtonLastMenuActionAssocKey = &kMGActionButtonLastMenuActionAssocKey;
static const void *kMGActionButtonMenuTransitionAssocKey = &kMGActionButtonMenuTransitionAssocKey;
static const void *kMGActionButtonConfigurationObserverAssocKey = &kMGActionButtonConfigurationObserverAssocKey;
static NSDictionary<NSString *, NSString *> *MGPendingRepostFeedback = nil;

@interface MGResolvedMediaEntry : NSObject
@property (nonatomic, strong, nullable) id mediaObject;
@property (nonatomic, strong, nullable) id metadataObject;
@property (nonatomic, strong, nullable) NSURL *photoURL;
@property (nonatomic, strong, nullable) NSURL *videoURL;
@property (nonatomic, copy, nullable) NSString *sourceUsername;
@property (nonatomic, copy, nullable) NSString *sourceMediaPK;
@property (nonatomic, copy, nullable) NSString *sourceMediaURLString;
@property (nonatomic, strong, nullable) NSDate *importPostedDate;
@end

static void MGPauseDirectPlaybackFromController(UIViewController *controller);
static void MGResumeDirectPlaybackFromController(UIViewController *controller);
static BOOL MGActionIdentifierOpensPreview(NSString *identifier);
static id MGResolveMediaForContext(MGActionButtonContext *context);
static NSString *MGActionMenuDateTitle(MGActionButtonContext *context);
static UIViewController *MGActionContextPresenter(MGActionButtonContext *context);
static UIView *MGActionContextAnchorView(MGActionButtonContext *context);
static UIColor *MGActionButtonTintForSource(MGActionButtonSource source);
void MGPauseStoryPlaybackFromOverlaySubview(UIView *overlayView);
void MGResumeStoryPlaybackFromOverlaySubview(UIView *overlayView);
MGActionButtonContext *MGActionButtonContextFromButton(UIButton *button);

#ifdef __cplusplus
extern "C" {
#endif
void MGPresentStoryMentionsSheet(UIView *overlayView);
#ifdef __cplusplus
}
#endif

static BOOL MGActionMenuButtonIsReels(UIButton *button) {
    MGActionButtonContext *context = MGActionButtonContextFromButton(button);
    return context.source == MGActionButtonSourceReels;
}

static BOOL MGActionMenuButtonIsStories(UIButton *button) {
    MGActionButtonContext *context = MGActionButtonContextFromButton(button);
    return context.source == MGActionButtonSourceStories;
}

// Reapply the story header's EDR tint around a context-menu transition: UIKit resets
// layer compositing while it animates, so the button would drop out of extended
// dynamic range and stop matching IG's native header buttons.
static void MGReapplyStoriesActionButtonDynamicRange(UIButton *button) {
    if (!MGActionMenuButtonIsStories(button))
        return;

    MGStoryApplyDynamicRangeToButton(button);
}

static UITargetedPreview *MGActionMenuButtonMenuPreview(UIButton *button) {
    if (!MGActionMenuButtonIsReels(button) || CGRectIsEmpty(button.bounds))
        return [[UITargetedPreview alloc] initWithView:button];

    // Reels floats the bare glyph over the video. The default preview parameters
    // paint an SDR platter behind the preview, which read as a dim square around
    // the EDR glyph on HDR reels during the highlight and the menu morph.
    UIPreviewParameters *parameters = [[UIPreviewParameters alloc] init];
    parameters.backgroundColor = UIColor.clearColor;
    parameters.visiblePath = [UIBezierPath bezierPathWithOvalInRect:button.bounds];
    return [[UITargetedPreview alloc] initWithView:button parameters:parameters];
}

@implementation MGResolvedMediaEntry
@end

// The menu state is stored as a deadline, so a dismissal callback that never
// arrives cannot leave the button frozen: an open menu holds it for at most
// kMGActionMenuOpenHold, a closing one for kMGActionMenuCloseHold. The close
// animation's completion normally clears it about 1.2s after it starts, so the
// close hold must outlast that or a layout pass in the tail (swiping to the
// next story right away) disturbs the morph.
static const CFTimeInterval kMGActionMenuOpenHold = 30.0;
static const CFTimeInterval kMGActionMenuCloseHold = 2.5;

extern "C" BOOL MGActionButtonMenuIsTransitioning(UIView *button) {
    if (!button)
        return NO;
    NSNumber *deadline = objc_getAssociatedObject(button, kMGActionButtonMenuTransitionAssocKey);
    if (!deadline)
        return NO;
    if (CACurrentMediaTime() < deadline.doubleValue)
        return YES;
    objc_setAssociatedObject(button, kMGActionButtonMenuTransitionAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGLog(@"ActionButton", @"menu transition expired without a dismissal completion (tag=%ld)", (long)button.tag);
    return NO;
}

static void MGActionButtonSetMenuTransitionHold(UIView *button, CFTimeInterval hold) {
    NSNumber *deadline = hold > 0.0 ? @(CACurrentMediaTime() + hold) : nil;
    objc_setAssociatedObject(button, kMGActionButtonMenuTransitionAssocKey, deadline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@implementation MGActionMenuButton

- (void)setAlpha:(CGFloat)alpha {
    UIView *source = self.mg_alphaSource;
    if (source)
        alpha = source.hidden ? 0.0 : source.alpha;
    [super setAlpha:alpha];
}

// The Instants button keeps one menu while the snap under it changes, so the posted
// date in its title is read again for the snap on screen, before UIKit builds the menu.
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    MGActionButtonContext *context = MGActionButtonContextFromButton(self);
    UIMenu *menu = self.menu;
    if (menu && context.source == MGActionButtonSourceInstants) {
        NSString *title = MGActionMenuDateTitle(context);
        if (![title isEqualToString:menu.title])
            self.menu = [UIMenu menuWithTitle:title image:menu.image identifier:menu.identifier options:menu.options children:menu.children];
    }
    return [super contextMenuInteraction:interaction configurationForMenuAtLocation:location];
}

- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    previewForHighlightingMenuWithConfiguration:(UIContextMenuConfiguration *)configuration {
    (void)interaction;
    (void)configuration;
    return MGActionMenuButtonMenuPreview(self);
}

- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    previewForDismissingMenuWithConfiguration:(UIContextMenuConfiguration *)configuration {
    (void)interaction;
    (void)configuration;
    return MGActionMenuButtonMenuPreview(self);
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    willDisplayMenuForConfiguration:(id)configuration
                           animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    (void)interaction;
    (void)configuration;
    (void)animator;
    MGActionButtonSetMenuTransitionHold(self, kMGActionMenuOpenHold);

    // Menu-open haptic (long-press, or tap when the button opens the menu as its primary
    // action). Lives here rather than on touch-down so it fires only when the menu actually
    // appears — a touch-down tick stacked a second haptic on top of the action's own
    // completion feedback for plain action taps.
    if (![MGUtils getBoolPref:@"general_disable_haptics"]) {
        UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
        [feedback selectionChanged];
    }

    MGActionButtonContext *context = MGActionButtonContextFromButton(self);
    if (!context)
        return;

    MGReapplyStoriesActionButtonDynamicRange(self);
    [animator addAnimations:^{
        MGReapplyStoriesActionButtonDynamicRange(self);
    }];

    objc_setAssociatedObject(self, kMGActionButtonLastMenuActionAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (context.source == MGActionButtonSourceStories) {
        MGPauseStoryPlaybackFromOverlaySubview(context.view);
    } else if (context.source == MGActionButtonSourceDirect) {
        MGPauseDirectPlaybackFromController(context.controller);
    }
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
       willEndForConfiguration:(id)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    (void)interaction;
    (void)configuration;
    MGActionButtonSetMenuTransitionHold(self, kMGActionMenuCloseHold);

    MGReapplyStoriesActionButtonDynamicRange(self);
    [animator addAnimations:^{
        MGReapplyStoriesActionButtonDynamicRange(self);
    }];

    [animator addCompletion:^{
        MGActionMenuButton *strongSelf = self;
        if (!strongSelf)
            return;
        MGActionButtonSetMenuTransitionHold(strongSelf, 0.0);
        MGReapplyStoriesActionButtonDynamicRange(strongSelf);
        // Layout passes skipped during the morph; place the button again now.
        [strongSelf.superview setNeedsLayout];

        MGActionButtonContext *context = MGActionButtonContextFromButton(strongSelf);
        NSString *lastAction = objc_getAssociatedObject(strongSelf, kMGActionButtonLastMenuActionAssocKey);
        objc_setAssociatedObject(strongSelf, kMGActionButtonLastMenuActionAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (!context)
            return;
        if ([lastAction isEqualToString:kMGActionOpenTopicSettings])
            return;
        if (MGActionIdentifierOpensPreview(lastAction))
            return;

        if (context.source == MGActionButtonSourceStories) {
            MGResumeStoryPlaybackFromOverlaySubview(context.view);
        } else if (context.source == MGActionButtonSourceDirect) {
            MGResumeDirectPlaybackFromController(context.controller);
        }
    }];
}

@end

@implementation MGActionButtonContext
- (instancetype)init {
    if ((self = [super init])) {
        _currentIndexOverride = -1;
    }
    return self;
}
@end

static BOOL MGIsVideoExtension(NSString *ext) {
    if (ext.length == 0)
        return NO;

    static NSSet<NSString *> *videoExts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        videoExts = [NSSet setWithArray:@[ @"mp4", @"mov", @"m4v", @"avi", @"webm", @"hevc", @"m3u8" ]];
    });

    return [videoExts containsObject:ext.lowercaseString];
}

static NSString *MGExtensionForURL(NSURL *url, BOOL isVideo) {
    NSString *ext = url.pathExtension;
    if (ext.length > 0)
        return ext;
    return isVideo ? @"mp4" : @"jpg";
}

static UIViewController *MGViewControllerForAncestorView(UIView *view) {
    if (!view)
        return nil;

    id candidate = MGObjectForSelector(view, @"_viewControllerForAncestor");
    if ([candidate isKindOfClass:[UIViewController class]]) {
        return (UIViewController *)candidate;
    }

    return [MGUtils viewControllerForAncestralView:view];
}

static UIColor *MGActionButtonTintForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceProfile:
        return [UIColor labelColor];
    case MGActionButtonSourceReels:
    case MGActionButtonSourceStories:
    case MGActionButtonSourceDirect:
    case MGActionButtonSourceInstants:
    default:
        return [UIColor whiteColor];
    }
}

static NSString *MGDefaultActionPrefKeyForSource(MGActionButtonSource source) {
    return MGPrefActionButtonDefaultActionKey(MGActionButtonTopicKeyForSource(source));
}

static MGGallerySource MGGallerySourceForActionSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
        return MGGallerySourceFeed;
    case MGActionButtonSourceReels:
        return MGGallerySourceReels;
    case MGActionButtonSourceStories:
        return MGGallerySourceStories;
    case MGActionButtonSourceDirect:
        return MGGallerySourceDMs;
    case MGActionButtonSourceProfile:
        return MGGallerySourceProfile;
    case MGActionButtonSourceInstants:
        return MGGallerySourceInstants;
    default:
        return MGGallerySourceOther;
    }
}

static MGAudioSource MGAudioSourceForActionSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
        return MGAudioSourceFeed;
    case MGActionButtonSourceReels:
        return MGAudioSourceReels;
    case MGActionButtonSourceStories:
        return MGAudioSourceStories;
    case MGActionButtonSourceDirect:
        return MGAudioSourceDMs;
    case MGActionButtonSourceProfile:
    case MGActionButtonSourceInstants:
    default:
        return MGAudioSourceOther;
    }
}

static NSString *MGDownloadURLNounForActionSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceStories:
        return MGL(@"COMMON_MEDIA_TYPE_STORY");
    case MGActionButtonSourceReels:
        return MGL(@"COMMON_MEDIA_TYPE_REEL");
    case MGActionButtonSourceFeed:
        return MGL(@"MESSAGES_DELETED_MESSAGES_MODELS_POST_TEXT");
    case MGActionButtonSourceInstants:
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_INSTANT_TEXT");
    case MGActionButtonSourceDirect:
    default:
        return MGL(@"FEED_MEDIA_HEADER");
    }
}

static NSString *MGCopiedDownloadURLTitleForSource(MGActionButtonSource source, BOOL plural) {
    NSString *urlWord = plural ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_URLS_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_URL_TEXT");
    // Sources whose noun is the generic "Media" read as a redundant "Media download
    // URL copied", so they use the short form. Decided on the source, never by
    // comparing the resolved noun, which is localized.
    switch (source) {
    case MGActionButtonSourceStories:
    case MGActionButtonSourceReels:
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceInstants:
        return [NSString stringWithFormat:MGL(@"ACTION_BUTTON_SOURCE_DOWNLOAD_URL_COPIED_FORMAT"), MGDownloadURLNounForActionSource(source), urlWord];
    default:
        return [NSString stringWithFormat:MGL(@"ACTION_BUTTON_DOWNLOAD_URL_COPIED_FORMAT"), urlWord];
    }
}

static NSString *MGProfileStringValue(id value) {
    if (!value)
        return nil;
    if ([value isKindOfClass:[NSString class]])
        return [(NSString *)value length] > 0 ? value : nil;
    if ([value respondsToSelector:@selector(stringValue)]) {
        NSString *stringValue = [value stringValue];
        return stringValue.length > 0 ? stringValue : nil;
    }
    return nil;
}

static NSString *MGProfileUserPK(id user) {
    NSString *pk = MGProfileStringValue(MGKVCObject(user, @"pk"));
    if (pk.length == 0)
        pk = MGProfileStringValue(MGKVCObject(user, @"id"));
    return pk;
}

static NSString *MGProfileUsername(id user) {
    return MGProfileStringValue(MGKVCObject(user, @"username"));
}

static NSString *MGProfileFullName(id user) {
    for (NSString *key in @[ @"fullName", @"full_name", @"name" ]) {
        NSString *name = MGProfileStringValue(MGKVCObject(user, key));
        if (name.length > 0)
            return name;
    }
    return nil;
}

static NSString *MGProfileBiography(id user) {
    for (NSString *key in @[ @"biography", @"bio" ]) {
        NSString *bio = MGProfileStringValue(MGKVCObject(user, key));
        if (bio.length > 0)
            return bio;
    }
    return nil;
}

static NSURL *MGProfileURL(id user) {
    NSString *username = MGProfileUsername(user);
    if (username.length == 0)
        return nil;
    NSString *encoded = [username stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    if (encoded.length == 0)
        return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/", encoded]];
}

static NSNumber *MGProfileNumberValue(id value) {
    if (!value)
        return nil;
    if ([value isKindOfClass:[NSNumber class]])
        return value;
    if ([value respondsToSelector:@selector(integerValue)])
        return @([value integerValue]);
    for (NSString *key in @[ @"value", @"number", @"count" ]) {
        id nested = MGKVCObject(value, key);
        if (nested && nested != value) {
            NSNumber *number = MGProfileNumberValue(nested);
            if (number)
                return number;
        }
    }
    return nil;
}

static NSNumber *MGProfileNumericSelectorValue(id target, SEL selector) {
    if (!target || !selector || ![target respondsToSelector:selector])
        return nil;
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 2)
        return nil;

    const char *type = signature.methodReturnType;
    while (type && (*type == 'r' || *type == 'n' || *type == 'N' || *type == 'o' || *type == 'O' || *type == 'R' || *type == 'V')) {
        type++;
    }
    if (!type)
        return nil;

    switch (type[0]) {
    case '@':
        return MGProfileNumberValue(((id (*)(id, SEL))objc_msgSend)(target, selector));
    case 'q':
        return @(((long long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'Q':
        return @(((unsigned long long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'i':
        return @(((int (*)(id, SEL))objc_msgSend)(target, selector));
    case 'I':
        return @(((unsigned int (*)(id, SEL))objc_msgSend)(target, selector));
    case 'l':
        return @(((long (*)(id, SEL))objc_msgSend)(target, selector));
    case 'L':
        return @(((unsigned long (*)(id, SEL))objc_msgSend)(target, selector));
    case 's':
        return @(((short (*)(id, SEL))objc_msgSend)(target, selector));
    case 'S':
        return @(((unsigned short (*)(id, SEL))objc_msgSend)(target, selector));
    default:
        return nil;
    }
}

static BOOL MGProfileNameMatchesCountKind(NSString *name, BOOL followers) {
    NSString *lower = name.lowercaseString;
    if (![lower containsString:@"count"])
        return NO;
    if (followers) {
        return ([lower containsString:@"follower"] ||
                [lower containsString:@"followedby"] ||
                [lower containsString:@"followed_by"]) &&
               ![lower containsString:@"following"];
    }
    return [lower containsString:@"following"] ||
           [lower containsString:@"followings"] ||
           [lower containsString:@"edgefollow"];
}

static NSNumber *MGProfileIvarNumberValue(id object, Ivar ivar) {
    if (!object || !ivar)
        return nil;
    const char *type = ivar_getTypeEncoding(ivar);
    if (!type)
        return nil;
    while (*type == 'r' || *type == 'n' || *type == 'N' || *type == 'o' || *type == 'O' || *type == 'R' || *type == 'V') {
        type++;
    }
    if (type[0] == '@') {
        @try {
            return MGProfileNumberValue(object_getIvar(object, ivar));
        } @catch (__unused NSException *exception) {
            return nil;
        }
    }

    ptrdiff_t offset = ivar_getOffset(ivar);
    const uint8_t *bytes = (const uint8_t *)(__bridge const void *)object;
    const void *slot = bytes + offset;
    switch (type[0]) {
    case 'q':
        return @(*(const long long *)slot);
    case 'Q':
        return @(*(const unsigned long long *)slot);
    case 'i':
        return @(*(const int *)slot);
    case 'I':
        return @(*(const unsigned int *)slot);
    case 'l':
        return @(*(const long *)slot);
    case 'L':
        return @(*(const unsigned long *)slot);
    case 's':
        return @(*(const short *)slot);
    case 'S':
        return @(*(const unsigned short *)slot);
    default:
        return nil;
    }
}

static NSString *MGProfileInfoString(NSNumber *value) {
    if (!value)
        return nil;
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.numberStyle = NSNumberFormatterDecimalStyle;
    return [formatter stringFromNumber:value];
}

static NSString *MGProfilePrivacyText(id user) {
    NSNumber *privacyStatus = MGProfileNumberValue(MGKVCObject(user, @"privacyStatus"));
    if (privacyStatus) {
        if (privacyStatus.integerValue == 2)
            return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PRIVATE_PROFILE_TEXT");
        if (privacyStatus.integerValue == 1)
            return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PUBLIC_PROFILE_TEXT");
    }

    id privateValue = MGKVCObject(user, @"isPrivate");
    if (!privateValue)
        privateValue = MGKVCObject(user, @"privateAccount");
    if (!privateValue)
        privateValue = MGKVCObject(user, @"isPrivateAccount");
    if ([privateValue respondsToSelector:@selector(boolValue)]) {
        return [privateValue boolValue] ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PRIVATE_PROFILE_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PUBLIC_PROFILE_TEXT");
    }

    return nil;
}

static UIAction *MGProfileDisabledInfoAction(NSString *title, NSString *resourceName) {
    UIAction *action = [UIAction actionWithTitle:title
                                           image:[MGAssetUtils menuIconNamed:(resourceName.length > 0 ? resourceName : @"info")]
                                      identifier:nil
                                         handler:^(__unused UIAction *menuAction){
                                         }];
    action.attributes = UIMenuElementAttributesDisabled;
    return action;
}

static NSNumber *MGProfileFollowerCount(id user);
static NSNumber *MGProfileFollowingCount(id user);

static NSArray<UIMenuElement *> *MGProfileInfoMenuElements(id user) {
    if (!user)
        return @[];

    NSMutableArray<UIMenuElement *> *infoItems = [NSMutableArray array];
    NSString *privacyText = MGProfilePrivacyText(user);
    if (privacyText.length > 0) {
        [infoItems addObject:MGProfileDisabledInfoAction(privacyText, [privacyText containsString:@"Private"] ? @"lock" : @"unlock")];
    }

    NSString *followers = MGProfileInfoString(MGProfileFollowerCount(user));
    if (followers.length > 0) {
        [infoItems addObject:MGProfileDisabledInfoAction([NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_FOLLOWERS_VALUE_FORMAT"), followers], @"users")];
    }

    NSString *following = MGProfileInfoString(MGProfileFollowingCount(user));
    if (following.length > 0) {
        [infoItems addObject:MGProfileDisabledInfoAction([NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_FOLLOWING_VALUE_FORMAT"), following], @"users")];
    }

    return infoItems;
}

static NSArray *MGProfileCountCandidates(id user) {
    if (!user)
        return @[];

    NSMutableArray *candidates = [NSMutableArray arrayWithObject:user];
    NSMutableSet<NSValue *> *seen = [NSMutableSet setWithObject:[NSValue valueWithNonretainedObject:user]];
    NSArray<NSString *> *keys = @[
        @"userGQL", @"profileUser", @"user", @"wrappedUser", @"baseUser",
        @"profile", @"profileModel", @"profileContext", @"profileHeader",
        @"header", @"model", @"viewModel", @"userInfo", @"data", @"fieldCache",
        @"additionalData", @"additionalUserData", @"profileData", @"graphqlUser"
    ];

    for (NSUInteger depth = 0; depth < 2; depth++) {
        NSArray *snapshot = [candidates copy];
        for (id candidate in snapshot) {
            for (NSString *key in keys) {
                id nested = MGKVCObject(candidate, key) ?: MGObjectForSelector(candidate, key);
                if (!nested ||
                    [nested isKindOfClass:[NSString class]] ||
                    [nested isKindOfClass:[NSNumber class]] ||
                    [nested isKindOfClass:[NSURL class]]) {
                    continue;
                }
                NSValue *seenKey = [NSValue valueWithNonretainedObject:nested];
                if ([seen containsObject:seenKey])
                    continue;
                [seen addObject:seenKey];
                [candidates addObject:nested];
            }
        }
    }

    return candidates;
}

static NSNumber *MGProfileCountForUser(id user, NSArray<NSString *> *keys) {
    for (id candidate in MGProfileCountCandidates(user)) {
        for (NSString *key in keys) {
            NSNumber *value = [MGUtils numericValueForObj:candidate selectorName:key];
            if (value)
                return value;
            value = MGProfileNumberValue(MGObjectForSelector(candidate, key));
            if (value)
                return value;
            value = MGProfileNumberValue(MGKVCObject(candidate, key));
            if (value)
                return value;
        }
    }
    return nil;
}

static NSNumber *MGProfileRuntimeCountForUser(id user, BOOL followers) {
    for (id candidate in MGProfileCountCandidates(user)) {
        for (Class cls = [candidate class]; cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(cls, &methodCount);
            for (unsigned int index = 0; index < methodCount; index++) {
                SEL selector = method_getName(methods[index]);
                NSString *name = NSStringFromSelector(selector);
                if (!MGProfileNameMatchesCountKind(name, followers))
                    continue;
                NSNumber *value = MGProfileNumericSelectorValue(candidate, selector);
                if (value) {
                    free(methods);
                    return value;
                }
            }
            free(methods);

            unsigned int ivarCount = 0;
            Ivar *ivars = class_copyIvarList(cls, &ivarCount);
            for (unsigned int index = 0; index < ivarCount; index++) {
                NSString *name = [NSString stringWithUTF8String:ivar_getName(ivars[index]) ?: ""];
                if (!MGProfileNameMatchesCountKind(name, followers))
                    continue;
                NSNumber *value = MGProfileIvarNumberValue(candidate, ivars[index]);
                if (value) {
                    free(ivars);
                    return value;
                }
            }
            free(ivars);
        }
    }
    return nil;
}

static NSNumber *MGProfileFollowerCount(id user) {
    NSNumber *value = MGProfileCountForUser(user, @[
        @"followerCount",
        @"followersCount",
        @"follower_count",
        @"followers_count",
        @"edgeFollowedBy",
        @"edge_followed_by",
        @"followedByCount",
        @"followed_by_count"
    ]);
    return value ?: MGProfileRuntimeCountForUser(user, YES);
}

static NSNumber *MGProfileFollowingCount(id user) {
    NSNumber *value = MGProfileCountForUser(user, @[
        @"followingCount",
        @"followingsCount",
        @"following_count",
        @"followings_count",
        @"edgeFollow",
        @"edge_follow",
        @"followCount"
    ]);
    return value ?: MGProfileRuntimeCountForUser(user, NO);
}

static NSString *MGProfileInfoSignature(id user) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *privacy = MGProfilePrivacyText(user);
    if (privacy.length > 0)
        [parts addObject:privacy];
    NSString *followers = MGProfileInfoString(MGProfileFollowerCount(user));
    if (followers.length > 0)
        [parts addObject:[NSString stringWithFormat:MGL(@"ACTION_BUTTON_MEDIA_STATS_FOLLOWERS_FORMAT"), followers]];
    NSString *following = MGProfileInfoString(MGProfileFollowingCount(user));
    if (following.length > 0)
        [parts addObject:[NSString stringWithFormat:MGL(@"ACTION_BUTTON_MEDIA_STATS_FOLLOWING_FORMAT"), following]];
    return [parts componentsJoinedByString:@"|"];
}

static NSString *MGProfileDefaultCopyInfoIdentifier(void) {
    NSString *identifier = [MGUtils getStringPref:@"profile_action_btn_default_copy_info_action"] ?: kMGActionProfileCopyUsername;
    NSDictionary<NSString *, NSString *> *legacyMap = @{
        @"id" : kMGActionProfileCopyID,
        @"username" : kMGActionProfileCopyUsername,
        @"name" : kMGActionProfileCopyName,
        @"bio" : kMGActionProfileCopyBio,
        @"link" : kMGActionProfileCopyLink
    };
    identifier = legacyMap[identifier] ?: identifier;
    NSSet<NSString *> *supported = [NSSet setWithArray:@[
        kMGActionProfileCopyID,
        kMGActionProfileCopyUsername,
        kMGActionProfileCopyName,
        kMGActionProfileCopyBio,
        kMGActionProfileCopyLink
    ]];
    return [supported containsObject:identifier] ? identifier : kMGActionProfileCopyUsername;
}

static NSString *MGProfileCopyValueForIdentifier(id user, NSString *identifier) {
    if ([identifier isEqualToString:kMGActionProfileCopyID])
        return MGProfileUserPK(user);
    if ([identifier isEqualToString:kMGActionProfileCopyName])
        return MGProfileFullName(user);
    if ([identifier isEqualToString:kMGActionProfileCopyBio])
        return MGProfileBiography(user);
    if ([identifier isEqualToString:kMGActionProfileCopyLink])
        return MGProfileURL(user).absoluteString;
    return MGProfileUsername(user);
}

static NSString *MGProfileCopySuccessTitleForIdentifier(NSString *identifier) {
    if ([identifier isEqualToString:kMGActionProfileCopyID])
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_ID_COPIED_TEXT");
    if ([identifier isEqualToString:kMGActionProfileCopyName])
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NAME_COPIED_TEXT");
    if ([identifier isEqualToString:kMGActionProfileCopyBio])
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_BIO_COPIED_TEXT");
    if ([identifier isEqualToString:kMGActionProfileCopyLink])
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PROFILE_LINK_COPIED_TEXT");
    return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_USERNAME_COPIED_TEXT");
}

static BOOL MGIsProfileCopyActionIdentifier(NSString *identifier) {
    return [@[
        kMGActionProfileCopyInfo,
        kMGActionProfileCopyID,
        kMGActionProfileCopyUsername,
        kMGActionProfileCopyName,
        kMGActionProfileCopyBio,
        kMGActionProfileCopyLink
    ] containsObject:identifier];
}

static BOOL MGExecuteProfileCopyAction(NSString *identifier, MGActionButtonContext *context) {
    id user = MGResolveMediaForContext(context);
    if (!user) {
        MGNotify(kMGActionProfileCopyInfo, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_PROFILE_UNAVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }
    NSString *copyIdentifier = [identifier isEqualToString:kMGActionProfileCopyInfo] ? MGProfileDefaultCopyInfoIdentifier() : identifier;
    NSString *value = MGProfileCopyValueForIdentifier(user, copyIdentifier);
    if (value.length == 0) {
        MGNotify(kMGActionProfileCopyInfo, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NOTHING_COPY_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }
    UIPasteboard.generalPasteboard.string = value;
    MGNotify(kMGActionProfileCopyInfo, MGProfileCopySuccessTitleForIdentifier(copyIdentifier), nil, @"circle_check_filled", MGNotificationToneSuccess);
    return YES;
}

static BOOL MGActionMediaLooksLikeReel(id media) {
    if (!media)
        return NO;
    for (NSString *selectorName in @[ @"isReelMedia", @"isClipsMedia", @"isClipsItem", @"isReel", @"isInstagramReel" ]) {
        NSNumber *value = [MGUtils numericValueForObj:media selectorName:selectorName];
        if (value.boolValue)
            return YES;
    }
    for (NSString *key in @[ @"productType", @"mediaType", @"mediaSource", @"inventorySource", @"clipsTabEntryPoint" ]) {
        NSString *value = MGStringFromValue(MGObjectForSelector(media, key));
        if (value.length == 0)
            value = MGStringFromValue(MGKVCObject(media, key));
        NSString *lower = value.lowercaseString;
        if ([lower containsString:@"clips"] || [lower containsString:@"reel"])
            return YES;
    }
    return NO;
}

static MGGallerySaveMetadata *MGGalleryMetadata(MGActionButtonSource source, NSString *username, id media) {
    MGGallerySaveMetadata *meta = [[MGGallerySaveMetadata alloc] init];
    MGGallerySource gallerySource = MGGallerySourceForActionSource(source);
    if (source == MGActionButtonSourceFeed && MGActionMediaLooksLikeReel(media)) {
        gallerySource = MGGallerySourceReels;
    }
    meta.source = (int16_t)gallerySource;
    if (username.length > 0) {
        meta.sourceUsername = username;
    }
    if (source == MGActionButtonSourceProfile) {
        [MGGalleryOriginController populateProfileMetadata:meta username:username user:media];
    } else {
        [MGGalleryOriginController populateMetadata:meta fromMedia:media];
    }
    return meta;
}

static NSString *MGExplicitSourceUsernameFromObject(id object) {
    NSString *username = MGStringFromValue(MGObjectForSelector(object, @"sourceUsername") ?: MGKVCObject(object, @"sourceUsername"));
    return username.length > 0 ? username : nil;
}

static NSDate *MGDateFromActionValue(id value) {
    if ([value isKindOfClass:NSDate.class])
        return (NSDate *)value;
    if ([value respondsToSelector:@selector(doubleValue)]) {
        double timestamp = [value doubleValue];
        if (timestamp <= 0)
            return nil;
        if (timestamp > 100000000000.0)
            timestamp /= 1000.0;
        return [NSDate dateWithTimeIntervalSince1970:timestamp];
    }
    return nil;
}

static NSString *MGUsernameForEntry(MGResolvedMediaEntry *entry, NSString *fallbackUsername) {
    NSString *username = entry.sourceUsername;
    if (username.length == 0)
        username = MGExplicitSourceUsernameFromObject(entry.metadataObject ?: entry.mediaObject);
    if (username.length == 0)
        username = MGExplicitSourceUsernameFromObject(entry.mediaObject);
    if (username.length == 0)
        username = MGUsernameFromMediaObject(entry.metadataObject ?: entry.mediaObject);
    if (username.length == 0)
        username = fallbackUsername;
    return username;
}

static void MGApplyEntryMetadata(MGGallerySaveMetadata *meta, MGResolvedMediaEntry *entry) {
    if (!meta || !entry)
        return;
    if (entry.sourceUsername.length > 0)
        meta.sourceUsername = entry.sourceUsername;
    if (entry.sourceMediaPK.length > 0)
        meta.sourceMediaPK = entry.sourceMediaPK;
    if (entry.sourceMediaURLString.length > 0)
        meta.sourceMediaURLString = entry.sourceMediaURLString;
    if (entry.importPostedDate)
        meta.importPostedDate = entry.importPostedDate;
}

extern "C" NSString *MGActionButtonTitleForIdentifier(NSString *identifier) {
    return MGActionDescriptorDisplayTitle(identifier, nil);
}

static NSArray<NSString *> *MGBulkActionChildIdentifiers(void) {
    return @[
        kMGActionDownloadAllLibrary,
        kMGActionDownloadAllShare,
        kMGActionDownloadAllGallery,
        kMGActionDownloadAllClipboard,
        kMGActionDownloadAllLinks
    ];
}

static BOOL MGIsBulkChildActionIdentifier(NSString *identifier) {
    return [MGBulkActionChildIdentifiers() containsObject:identifier];
}

static BOOL MGIsBulkDownloadActionIdentifier(NSString *identifier) {
    return [@[
        kMGActionDownloadAllLibrary,
        kMGActionDownloadAllShare,
        kMGActionDownloadAllGallery
    ] containsObject:identifier];
}

static BOOL MGIsBulkCopyActionIdentifier(NSString *identifier) {
    return [@[
        kMGActionDownloadAllClipboard,
        kMGActionDownloadAllLinks
    ] containsObject:identifier];
}

static NSString *MGBaseActionIdentifierForBulkChild(NSString *identifier) {
    if ([identifier isEqualToString:kMGActionDownloadAllLibrary])
        return kMGActionDownloadLibrary;
    if ([identifier isEqualToString:kMGActionDownloadAllShare])
        return kMGActionDownloadShare;
    if ([identifier isEqualToString:kMGActionDownloadAllGallery])
        return kMGActionDownloadGallery;
    if ([identifier isEqualToString:kMGActionDownloadAllClipboard])
        return kMGActionCopyMedia;
    if ([identifier isEqualToString:kMGActionDownloadAllLinks])
        return kMGActionCopyDownloadLink;
    return identifier;
}

static MGStoryContext *MGStoryContextForActionButtonContext(MGActionButtonContext *context) {
    if (context.source != MGActionButtonSourceStories)
        return nil;
    MGStoryContext *storyContext = MGStoryContextFromView(context.view);
    if (storyContext)
        return storyContext;
    return MGStoryContextFromOverlay(MGStoryActiveOverlay());
}

// Author of the instant on screen. Read from the author label only -- resolving the
// snap itself is far too expensive for menu construction, and can fall back to
// re-encoding the screen.
//
// Even the label lookup is a breadth-first walk of the whole window, and building one
// menu asks for the author four times (availability, title, icon, signature). The
// answer is memoized for long enough to collapse those into a single walk and no
// longer: the author only changes when the user taps to the next instant, which cannot
// happen and be followed by a menu build inside the window below.
static NSString *MGInstantsAutoSaveUsernameForContext(MGActionButtonContext *context) {
    if (!context || context.source != MGActionButtonSourceInstants)
        return nil;
    UIView *view = context.view ?: context.controller.view;
    if (!view)
        return nil;

    static const CFTimeInterval kMemoWindow = 0.2;
    static NSString *memoUsername = nil;
    static __weak UIView *memoView = nil;
    static CFTimeInterval memoTime = 0;

    CFTimeInterval now = CACurrentMediaTime();
    if (memoView == view && (now - memoTime) < kMemoWindow)
        return memoUsername;

    memoUsername = MGInstantsResolveCurrentAuthorUsername(view);
    memoView = view;
    memoTime = now;
    return memoUsername;
}

static NSString *MGActionButtonDisplayTitleForContext(NSString *identifier,
                                                       MGActionButtonContext *context,
                                                       MGResolvedMediaEntry *currentEntry) {
    if ([identifier isEqualToString:kMGActionToggleStorySeenUserRule]) {
        NSString *title = MGStoryCurrentUserRuleActionTitle(MGStoryContextForActionButtonContext(context));
        return title ?: MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
    }
    if ([identifier isEqualToString:kMGActionToggleStoryAutoSaveUserRule]) {
        NSString *title = MGStoryAutoSaveCurrentUserActionTitle(MGStoryContextForActionButtonContext(context));
        return title ?: MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
    }
    if ([identifier isEqualToString:kMGActionToggleDirectAutoSaveThreadRule]) {
        NSString *title = MGDirectAutoSaveCurrentThreadActionTitle(MGDirectThreadContextFromSource(context.controller));
        return title ?: MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsAutoSaveUserRule]) {
        NSString *title = MGInstantsAutoSaveActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context));
        return title ?: MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsManualSeenUserRule]) {
        NSString *title = MGInstantsManualSeenActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context));
        return title ?: MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
    }
    if ([identifier isEqualToString:kMGActionToggleProfileStorySeenUserRule]) {
        id user = MGResolveMediaForContext(context);
        NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
        if (pk.length > 0) {
            BOOL manualSeenEnabled = MGStoryManualSeenEnabled();
            BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
            BOOL applies = manualSeenEnabled ? !listed : listed;
            return applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_SEEN_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_SEEN_TEXT");
        }
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_TOGGLE_STORY_SEEN_TEXT");
    }
    if ([identifier isEqualToString:kMGActionToggleProfileMessagesSeenUserRule]) {
        id user = MGResolveMediaForContext(context);
        NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
        if (pk.length > 0) {
            BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
            NSDictionary *existingEntry = MGDirectManualSeenThreadEntryForUserPK(pk, manualSeenEnabled);
            BOOL listed = (existingEntry != nil);
            BOOL applies = manualSeenEnabled ? !listed : listed;
            return applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_MESSAGES_SEEN_MESSAGE") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_MESSAGES_SEEN_MESSAGE");
        }
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_TOGGLE_MESSAGES_SEEN_MESSAGE");
    }
    if ([identifier isEqualToString:kMGActionCopyMedia]) {
        BOOL isVideo = (currentEntry.videoURL != nil);
        if (isVideo) {
            return (context.source == MGActionButtonSourceReels) ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPY_REEL_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPY_VIDEO_TEXT");
        }
        return MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPY_PHOTO_TEXT");
    }
    return MGActionDescriptorDisplayTitle(identifier, context.settingsTitle);
}

static NSString *MGResolvedSettingsTitleForContext(MGActionButtonContext *context) {
    if (context.settingsTitle.length > 0)
        return context.settingsTitle;
    return MGActionButtonTopicTitleForSource(context.source);
}

static BOOL MGStoryMediaHasMentions(id media) {
    NSArray *mentions = MGArrayFromCollection(MGObjectForSelector(media, @"reelMentions") ?: MGKVCObject(media, @"reelMentions"));
    return mentions.count > 0;
}

NSString *MGActionButtonOpenMenuIconName(void) {
    NSString *name = [MGUtils getStringPref:@"general_action_btn_default_menu_icon"];
    return name.length > 0 ? name : @"action";
}

static UIImage *MGIconForActionIdentifier(NSString *identifier, MGActionButtonSource source, CGFloat size, MGActionButtonContext *context) {
    if (MGIsBulkChildActionIdentifier(identifier)) {
        return MGIconForActionIdentifier(MGBaseActionIdentifierForBulkChild(identifier), source, size, context);
    }

    NSString *iconName = [identifier isEqualToString:kMGActionNone]
                             ? MGActionButtonOpenMenuIconName()
                             : MGActionDescriptorIconName(identifier);

    if (source == MGActionButtonSourceReels) {
        NSString *reelsIconName = [iconName stringByAppendingString:@"_reels"];
        UIImage *reelsImage = [MGAssetUtils resolvedImageNamed:reelsIconName
                                             fallbackSystemName:nil
                                                      pointSize:size
                                                         weight:UIImageSymbolWeightUnspecified
                                                         source:MGResolvedImageSourceInstagramIcon
                                                  renderingMode:UIImageRenderingModeAlwaysTemplate];
        if (reelsImage) {
            return reelsImage;
        }
    }

    if ([identifier isEqualToString:kMGActionToggleStorySeenUserRule]) {
        MGStoryContext *storyCtx = MGStoryContextForActionButtonContext(context);
        BOOL applies = storyCtx ? MGStoryManualSeenAppliesToContext(storyCtx) : YES;
        return [MGAssetUtils instagramIconNamed:applies ? @"eye_off" : @"eye" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleStoryAutoSaveUserRule]) {
        MGStoryContext *storyCtx = MGStoryContextForActionButtonContext(context);
        BOOL applies = storyCtx ? MGStoryAutoSaveAppliesToCurrentUser(storyCtx) : NO;
        return [MGAssetUtils instagramIconNamed:applies ? @"download_off" : @"download" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleDirectAutoSaveThreadRule]) {
        MGDirectThreadContext *threadCtx = MGDirectThreadContextFromSource(context.controller);
        BOOL applies = threadCtx ? MGDirectAutoSaveAppliesToCurrentThread(threadCtx) : NO;
        return [MGAssetUtils instagramIconNamed:applies ? @"download_off" : @"download" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsAutoSaveUserRule]) {
        NSString *username = MGInstantsAutoSaveUsernameForContext(context);
        BOOL applies = username.length > 0 ? MGInstantsAutoSaveAppliesToUsername(username) : NO;
        return [MGAssetUtils instagramIconNamed:applies ? @"download_off" : @"download" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsManualSeenUserRule]) {
        // Same mapping as the profile seen toggles: held reads as eye_off.
        NSString *username = MGInstantsAutoSaveUsernameForContext(context);
        BOOL held = username.length > 0 ? MGInstantsManualSeenAppliesToUsername(username) : NO;
        return [MGAssetUtils instagramIconNamed:held ? @"eye_off" : @"eye" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleProfileStorySeenUserRule]) {
        id user = context ? MGResolveMediaForContext(context) : nil;
        NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
        BOOL applies = YES;
        if (pk.length > 0) {
            BOOL manualSeenEnabled = MGStoryManualSeenEnabled();
            BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
            applies = manualSeenEnabled ? !listed : listed;
        }
        return [MGAssetUtils instagramIconNamed:applies ? @"eye_off" : @"eye" pointSize:size];
    }
    if ([identifier isEqualToString:kMGActionToggleProfileMessagesSeenUserRule]) {
        id user = context ? MGResolveMediaForContext(context) : nil;
        NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
        BOOL applies = YES;
        if (pk.length > 0) {
            BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
            NSDictionary *existingEntry = MGDirectManualSeenThreadEntryForUserPK(pk, manualSeenEnabled);
            applies = manualSeenEnabled ? !(existingEntry != nil) : (existingEntry != nil);
        }
        return [MGAssetUtils instagramIconNamed:applies ? @"eye_off" : @"eye" pointSize:size];
    }

    return [MGAssetUtils instagramIconNamed:iconName pointSize:size];
}

static MGFullScreenPlaybackSource MGPlaybackSourceForActionSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
        return MGFullScreenPlaybackSourceFeed;
    case MGActionButtonSourceProfile:
        return MGFullScreenPlaybackSourceProfile;
    case MGActionButtonSourceReels:
        return MGFullScreenPlaybackSourceReels;
    case MGActionButtonSourceStories:
        return MGFullScreenPlaybackSourceStories;
    case MGActionButtonSourceDirect:
        return MGFullScreenPlaybackSourceDirect;
    case MGActionButtonSourceInstants:
        return MGFullScreenPlaybackSourceInstants;
    default:
        return MGFullScreenPlaybackSourceUnknown;
    }
}

static void MGPausePlaybackForPreviewContext(MGActionButtonContext *context) {
    if (!context)
        return;

    switch (context.source) {
    case MGActionButtonSourceStories:
        MGPauseStoryPlaybackFromOverlaySubview(context.view);
        return;
    case MGActionButtonSourceDirect:
        MGPauseDirectPlaybackFromController(context.controller);
        return;
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceReels:
    case MGActionButtonSourceProfile:
    default:
        return;
    }
}

static void MGResumePlaybackForPreviewContext(MGActionButtonContext *context) {
    if (!context)
        return;

    switch (context.source) {
    case MGActionButtonSourceStories:
        MGResumeStoryPlaybackFromOverlaySubview(context.view);
        return;
    case MGActionButtonSourceDirect:
        MGResumeDirectPlaybackFromController(context.controller);
        return;
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceReels:
    case MGActionButtonSourceProfile:
    default:
        return;
    }
}

static BOOL MGActionIdentifierOpensPreview(NSString *identifier) {
    return [identifier isEqualToString:kMGActionExpand] ||
           [identifier isEqualToString:kMGActionViewThumbnail] ||
           [identifier isEqualToString:kMGActionStoryMentionsSheet];
}

static MGMediaPreviewPlaybackBlock MGPausePlaybackBlockForContext(MGActionButtonContext *context) {
    if (!context)
        return nil;
    __weak UIView *sourceView = context.view;
    __weak UIViewController *sourceController = context.controller;
    MGActionButtonSource source = context.source;
    return [^{
        MGActionButtonContext *previewContext = [[MGActionButtonContext alloc] init];
        previewContext.source = source;
        previewContext.view = sourceView;
        previewContext.controller = sourceController;
        MGPausePlaybackForPreviewContext(previewContext);
    } copy];
}

static MGMediaPreviewPlaybackBlock MGResumePlaybackBlockForContext(MGActionButtonContext *context) {
    if (!context)
        return nil;
    __weak UIView *sourceView = context.view;
    __weak UIViewController *sourceController = context.controller;
    MGActionButtonSource source = context.source;
    return [^{
        MGActionButtonContext *previewContext = [[MGActionButtonContext alloc] init];
        previewContext.source = source;
        previewContext.view = sourceView;
        previewContext.controller = sourceController;
        MGResumePlaybackForPreviewContext(previewContext);
    } copy];
}

// Load at native size (0 = no downscale) and reinterpret to 22pt via
// menuSizedIcon:. Requesting a sub-native size here would send the icon through
// MGAssetScaleImage's UIGraphicsImageRenderer pass, which iOS 16's UIMenu
// renders blank for vector-backed (.svg) glyphs. `size` is kept for API compat.
UIImage *MGActionButtonMenuIconForIdentifier(NSString *identifier, CGFloat size) {
    (void)size;
    UIImage *icon = MGIconForActionIdentifier(identifier, MGActionButtonSourceFeed, 0, nil);
    return [MGAssetUtils menuSizedIcon:icon];
}

static UIImage *MGActionButtonMenuIconForContext(NSString *identifier, MGActionButtonContext *context, CGFloat size) {
    (void)size;
    MGActionButtonSource menuSource = (context.source == MGActionButtonSourceReels)
                                           ? MGActionButtonSourceFeed
                                           : context.source;
    UIImage *icon = MGIconForActionIdentifier(identifier, menuSource, 0, context);
    return [MGAssetUtils menuSizedIcon:icon];
}

static NSInteger MGClampedIndex(NSInteger index, NSInteger count) {
    if (count <= 0)
        return 0;
    if (index < 0)
        return 0;
    if (index >= count)
        return count - 1;
    return index;
}

static NSURL *MGURLFromURLCollectionValue(id collection) {
    if (!collection)
        return nil;

    NSArray *items = MGArrayFromCollection(collection);
    if (!items)
        return MGURLFromValue(collection);

    for (id item in items) {
        NSURL *url = nil;
        if ([item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)item;
            url = MGURLFromValue(dict[@"url"] ?: dict[@"urlString"]);
        } else {
            url = MGURLFromValue(MGObjectForSelector(item, @"url"));
            if (!url)
                url = MGURLFromValue(MGObjectForSelector(item, @"urlString"));
            if (!url)
                url = MGURLFromValue(item);
        }
        if (url)
            return url;
    }

    return nil;
}

static NSURL *MGURLFromAssetLikeObject(id object, BOOL videoHint) {
    if (!object)
        return nil;

    NSArray<NSString *> *primarySelectors = videoHint
                                                ? @[ @"videoURL", @"videoUrl", @"downloadURL", @"url", @"urlString" ]
                                                : @[ @"imageURL", @"imageUrl", @"displayURL", @"thumbnailURL", @"url", @"urlString" ];

    for (NSString *selectorName in primarySelectors) {
        NSURL *url = MGURLFromValue(MGObjectForSelector(object, selectorName));
        if (!url)
            url = MGURLFromValue(MGKVCObject(object, selectorName));
        if (url)
            return url;
    }

    if (videoHint) {
        for (NSString *selectorName in @[ @"allVideoURLs", @"sortedVideoURLsBySize", @"videoURLs", @"videoUrls" ]) {
            NSURL *url = MGURLFromURLCollectionValue(MGObjectForSelector(object, selectorName));
            if (!url)
                url = MGURLFromURLCollectionValue(MGKVCObject(object, selectorName));
            if (url)
                return url;
        }
    } else {
        SEL imageURLForWidth = NSSelectorFromString(MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_IMAGEURLFORWIDTH_TEXT"));
        if ([object respondsToSelector:imageURLForWidth]) {
            NSURL *url = ((id (*)(id, SEL, CGFloat))objc_msgSend)(object, imageURLForWidth, 100000.0);
            if ([url isKindOfClass:[NSURL class]])
                return url;
        }
    }

    return nil;
}

static id MGFieldCacheValue(id obj, NSString *key) {
    if (!obj || key.length == 0)
        return nil;

    static Ivar fieldCacheIvar = NULL;
    static Class storableClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        storableClass = NSClassFromString(@"IGAPIStorableObject");
        if (storableClass) {
            fieldCacheIvar = class_getInstanceVariable(storableClass, "_fieldCache");
        }
    });

    if (!fieldCacheIvar || !storableClass || ![obj isKindOfClass:storableClass])
        return nil;

    id fieldCache = nil;
    @try {
        fieldCache = object_getIvar(obj, fieldCacheIvar);
    } @catch (__unused NSException *exception) {
        return nil;
    }

    if (![fieldCache isKindOfClass:[NSDictionary class]])
        return nil;
    id value = ((NSDictionary *)fieldCache)[key];
    if (!value || [value isKindOfClass:[NSNull class]])
        return nil;
    return value;
}

static id MGUnderlyingMediaObjectForAction(id object) {
    if (!object)
        return nil;

    if ([MGUtils getPhotoUrlForMedia:object] || [MGUtils getVideoUrlForMedia:object]) {
        return object;
    }

    for (NSString *selectorName in @[ @"photo", @"rawPhoto", @"video", @"rawVideo" ]) {
        id nestedAsset = MGObjectForSelector(object, selectorName);
        if (!nestedAsset)
            nestedAsset = MGKVCObject(object, selectorName);
        if (nestedAsset && nestedAsset != object) {
            return object;
        }
    }

    for (NSString *selectorName in @[ @"media", @"item", @"storyItem", @"visualMessage", @"explorePostInFeed", @"rootItem", @"clipsItem", @"clipsMedia", @"post" ]) {
        id nested = MGObjectForSelector(object, selectorName);
        if (!nested)
            nested = MGKVCObject(object, selectorName);
        if (nested && nested != object) {
            id resolved = MGUnderlyingMediaObjectForAction(nested);
            if (resolved)
                return resolved;
        }
    }

    return object;
}

static NSURL *MGBestCandidatePhotoURLFromCandidates(id candidates) {
    if (![candidates isKindOfClass:[NSArray class]] || [(NSArray *)candidates count] == 0) {
        return nil;
    }

    NSDictionary *bestCandidate = nil;
    NSInteger bestWidth = 0;
    for (id candidate in (NSArray *)candidates) {
        if (![candidate isKindOfClass:[NSDictionary class]])
            continue;
        NSInteger width = [((NSDictionary *)candidate)[@"width"] integerValue];
        if (width > bestWidth) {
            bestWidth = width;
            bestCandidate = candidate;
        }
    }

    NSString *urlString = bestCandidate[@"url"];
    return urlString.length > 0 ? [NSURL URLWithString:urlString] : nil;
}

static NSString *MGMediaPKForMediaObject(id mediaObject) {
    if (!mediaObject)
        return nil;
    for (NSString *selectorName in @[ @"pk", @"mediaID", @"id", @"mediaId", @"mediaIdentifier" ]) {
        id value = MGObjectForSelector(mediaObject, selectorName);
        if (!value)
            value = MGKVCObject(mediaObject, selectorName);
        if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
            return value;
        }
        if ([value respondsToSelector:@selector(stringValue)]) {
            NSString *strVal = [value stringValue];
            if (strVal.length > 0)
                return strVal;
        }
    }
    return nil;
}

static NSURL *MGHDPhotoURLForMediaObject(id mediaObject) {
    NSString *mediaPK = MGMediaPKForMediaObject(mediaObject);
    if (mediaPK.length > 0) {
        NSArray *webCandidates = [MGMediaQualityManager webPhotoCandidatesForPK:mediaPK];
        NSURL *webCacheURL = MGBestCandidatePhotoURLFromCandidates(webCandidates);
        if (webCacheURL)
            return webCacheURL;
    }

    id imageVersions = MGFieldCacheValue(mediaObject, @"image_versions2");
    id candidates = [imageVersions isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)imageVersions)[@"candidates"] : nil;
    if (!candidates) {
        candidates = MGFieldCacheValue(mediaObject, @"candidates");
    }

    NSURL *fieldCacheURL = MGBestCandidatePhotoURLFromCandidates(candidates);
    if (fieldCacheURL)
        return fieldCacheURL;

    id photoObject = MGObjectForSelector(mediaObject, @"photo");
    if (!photoObject)
        return nil;

    Ivar originalVersionsIvar = class_getInstanceVariable([photoObject class], "_originalImageVersions");
    if (!originalVersionsIvar)
        return nil;

    id originalVersions = nil;
    @try {
        originalVersions = object_getIvar(photoObject, originalVersionsIvar);
    } @catch (__unused NSException *exception) {
        return nil;
    }

    if (![originalVersions isKindOfClass:[NSArray class]] || [(NSArray *)originalVersions count] == 0) {
        return nil;
    }

    NSURL *bestURL = nil;
    NSInteger bestWidth = 0;
    for (id item in (NSArray *)originalVersions) {
        NSURL *url = nil;
        NSInteger width = 0;
        if ([item isKindOfClass:[NSDictionary class]]) {
            NSString *urlString = ((NSDictionary *)item)[@"url"];
            if (urlString.length > 0)
                url = [NSURL URLWithString:urlString];
            width = [((NSDictionary *)item)[@"width"] integerValue];
        } else {
            if ([item respondsToSelector:@selector(url)]) {
                url = MGURLFromValue([item valueForKey:@"url"]);
            }
            if ([item respondsToSelector:@selector(width)]) {
                width = [[item valueForKey:@"width"] integerValue];
            }
        }
        if (url && width > bestWidth) {
            bestWidth = width;
            bestURL = url;
        }
    }

    return bestURL;
}

static NSURL *MGFieldCachePhotoURLForMediaObject(id mediaObject) {
    id imageVersions = MGFieldCacheValue(mediaObject, @"image_versions2");
    id candidates = [imageVersions isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)imageVersions)[@"candidates"] : nil;
    if (!candidates) {
        candidates = MGFieldCacheValue(mediaObject, @"candidates");
    }
    return MGBestCandidatePhotoURLFromCandidates(candidates);
}

static NSURL *MGBestDownloadURLForMediaObject(id mediaObject) {
    if (!mediaObject)
        return nil;

    mediaObject = MGUnderlyingMediaObjectForAction(mediaObject);

    NSURL *videoURL = [MGUtils getVideoUrlForMedia:mediaObject];
    if (videoURL)
        return videoURL;

    NSURL *hdPhotoURL = MGHDPhotoURLForMediaObject(mediaObject);
    if (hdPhotoURL)
        return hdPhotoURL;

    NSURL *photoURL = [MGUtils getPhotoUrlForMedia:mediaObject];
    if (photoURL)
        return photoURL;

    return MGFieldCachePhotoURLForMediaObject(mediaObject);
}

static NSURL *MGCoverURLForMediaObject(id mediaObject) {
    if (!mediaObject)
        return nil;

    mediaObject = MGUnderlyingMediaObjectForAction(mediaObject);

    NSURL *hdPhotoURL = MGHDPhotoURLForMediaObject(mediaObject);
    if (hdPhotoURL)
        return hdPhotoURL;

    NSURL *photoURL = [MGUtils getPhotoUrlForMedia:mediaObject];
    if (photoURL)
        return photoURL;

    return MGFieldCachePhotoURLForMediaObject(mediaObject);
}

static MGResolvedMediaEntry *MGEntryFromMediaObject(id mediaObject) {
    if (!mediaObject)
        return nil;

    NSURL *instantsURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"martygramMediaURL") ?: MGKVCObject(mediaObject, @"martygramMediaURL"));
    NSURL *instantsPhotoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"martygramPhotoURL") ?: MGKVCObject(mediaObject, @"martygramPhotoURL"));
    NSURL *instantsVideoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"martygramVideoURL") ?: MGKVCObject(mediaObject, @"martygramVideoURL"));
    NSNumber *instantsIsVideoNumber = [MGUtils numericValueForObj:mediaObject selectorName:@"martygramIsVideo"];
    BOOL instantsHasHint = instantsURL || instantsPhotoURL || instantsVideoURL || instantsIsVideoNumber != nil;
    if (instantsHasHint) {
        MGResolvedMediaEntry *entry = [[MGResolvedMediaEntry alloc] init];
        entry.mediaObject = mediaObject;
        entry.metadataObject = mediaObject;
        entry.sourceUsername = MGExplicitSourceUsernameFromObject(mediaObject);
        entry.sourceMediaPK = MGStringFromValue(MGObjectForSelector(mediaObject, @"sourceMediaPK") ?: MGKVCObject(mediaObject, @"sourceMediaPK"));
        entry.sourceMediaURLString = MGStringFromValue(MGObjectForSelector(mediaObject, @"sourceMediaURLString") ?: MGKVCObject(mediaObject, @"sourceMediaURLString"));
        entry.importPostedDate = MGDateFromActionValue(MGObjectForSelector(mediaObject, @"importPostedDate") ?: MGKVCObject(mediaObject, @"importPostedDate") ?
                                                                                                              : MGObjectForSelector(mediaObject, @"takenAt")    ?
                                                                                                                                                                 : MGKVCObject(mediaObject, @"takenAt"));
        BOOL isVideo = instantsIsVideoNumber ? instantsIsVideoNumber.boolValue : MGIsVideoExtension((instantsVideoURL ?: instantsURL).pathExtension);
        if (isVideo) {
            entry.videoURL = instantsVideoURL ?: instantsURL;
            entry.photoURL = instantsPhotoURL;
        } else {
            entry.photoURL = instantsPhotoURL ?: instantsURL;
            if (!entry.photoURL && instantsVideoURL) {
                entry.videoURL = instantsVideoURL;
            }
        }
        return (entry.photoURL || entry.videoURL) ? entry : nil;
    }

    NSURL *directURL = MGURLFromValue(mediaObject);
    if (directURL) {
        MGResolvedMediaEntry *entry = [[MGResolvedMediaEntry alloc] init];
        entry.mediaObject = mediaObject;
        entry.metadataObject = mediaObject;
        if (MGIsVideoExtension(directURL.pathExtension)) {
            entry.videoURL = directURL;
        } else {
            entry.photoURL = directURL;
        }
        return entry;
    }

    mediaObject = MGUnderlyingMediaObjectForAction(mediaObject);

    MGResolvedMediaEntry *entry = [[MGResolvedMediaEntry alloc] init];
    entry.mediaObject = mediaObject;
    entry.metadataObject = mediaObject;

    if (!entry.photoURL) {
        entry.photoURL = [MGUtils getPhotoUrlForMedia:mediaObject];
    }
    if (!entry.videoURL) {
        entry.videoURL = [MGUtils getVideoUrlForMedia:mediaObject];
    }

    id photoObject = MGObjectForSelector(mediaObject, @"photo");
    if (!photoObject)
        photoObject = MGObjectForSelector(mediaObject, @"rawPhoto");
    if (photoObject) {
        entry.photoURL = [MGUtils getPhotoUrl:photoObject];
        if (!entry.photoURL) {
            entry.photoURL = MGURLFromAssetLikeObject(photoObject, NO);
        }
    }

    if (!entry.photoURL)
        entry.photoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"imageURL"));
    if (!entry.photoURL)
        entry.photoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"imageUrl"));
    if (!entry.photoURL) {
        id imageSpecifier = MGObjectForSelector(mediaObject, @"imageSpecifier");
        entry.photoURL = MGURLFromValue(MGObjectForSelector(imageSpecifier, @"url"));
    }
    if (!entry.photoURL)
        entry.photoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"displayURL"));
    if (!entry.photoURL)
        entry.photoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"thumbnailURL"));
    if (!entry.photoURL)
        entry.photoURL = [MGUtils getBestProfilePictureURLForUser:mediaObject];

    id videoObject = MGObjectForSelector(mediaObject, @"video");
    if (!videoObject)
        videoObject = MGObjectForSelector(mediaObject, @"rawVideo");
    if (videoObject) {
        entry.videoURL = [MGUtils getVideoUrl:videoObject];
        if (!entry.videoURL) {
            entry.videoURL = MGURLFromAssetLikeObject(videoObject, YES);
        }
    }

    if (!entry.videoURL)
        entry.videoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"videoURL"));
    if (!entry.videoURL)
        entry.videoURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"videoUrl"));

    NSURL *genericURL = MGURLFromValue(MGObjectForSelector(mediaObject, @"url"));
    if (genericURL) {
        if (!entry.videoURL && MGIsVideoExtension(genericURL.pathExtension)) {
            entry.videoURL = genericURL;
        } else if (!entry.photoURL && !MGIsVideoExtension(genericURL.pathExtension)) {
            entry.photoURL = genericURL;
        }
    }

    if (!entry.photoURL && !entry.videoURL) {
        return nil;
    }

    entry.sourceMediaPK = MGMediaPKForMediaObject(mediaObject);

    return entry;
}

NSArray *MGActionButtonCarouselChildren(id media) {
    if (!media)
        return @[];

    for (NSString *selectorName in @[ @"items", @"carouselMedia", @"carouselChildren", @"children", @"carousel_media" ]) {
        id value = MGObjectForSelector(media, selectorName);
        if (!value)
            value = MGKVCObject(media, selectorName);
        NSArray *items = MGArrayFromCollection(value);
        if (items.count > 0)
            return items;
    }

    return @[];
}

static NSArray<MGResolvedMediaEntry *> *MGEntriesFromMedia(id media) {
    if (!media)
        return @[];

    NSMutableArray<MGResolvedMediaEntry *> *entries = [NSMutableArray array];

    NSArray *directCollection = MGArrayFromCollection(media);
    if (directCollection.count > 0) {
        for (id item in directCollection) {
            MGResolvedMediaEntry *entry = MGEntryFromMediaObject(item);
            if (!entry) {
                id nestedMedia = MGObjectForSelector(item, @"media") ?: MGKVCObject(item, @"media");
                entry = MGEntryFromMediaObject(nestedMedia);
                if (entry && !entry.metadataObject) {
                    entry.metadataObject = nestedMedia ?: item;
                }
            }
            if (entry) {
                if (!entry.mediaObject)
                    entry.mediaObject = item;
                if (!entry.metadataObject)
                    entry.metadataObject = item;
                [entries addObject:entry];
            }
        }
        if (entries.count > 0)
            return entries;
    }

    NSArray *items = MGActionButtonCarouselChildren(media);

    if (items.count > 0) {
        for (id item in items) {
            id nestedMedia = MGObjectForSelector(item, @"media") ?: MGKVCObject(item, @"media");
            MGResolvedMediaEntry *entry = MGEntryFromMediaObject(nestedMedia);
            if (!entry)
                entry = MGEntryFromMediaObject(MGObjectForSelector(item, @"visualMessage") ?: MGKVCObject(item, @"visualMessage"));
            if (!entry)
                entry = MGEntryFromMediaObject(MGObjectForSelector(item, @"item") ?: MGKVCObject(item, @"item"));
            if (!entry)
                entry = MGEntryFromMediaObject(item);
            if (entry) {
                if (!entry.mediaObject) {
                    entry.mediaObject = item;
                }
                if (!entry.metadataObject) {
                    entry.metadataObject = nestedMedia ?: item;
                }
                [entries addObject:entry];
            }
        }
    } else {
        MGResolvedMediaEntry *directEntry = MGEntryFromMediaObject(media);
        if (directEntry)
            return @[ directEntry ];

        id nested = MGObjectForSelector(media, @"media");
        if (!nested)
            nested = MGKVCObject(media, @"media");
        MGResolvedMediaEntry *singleEntry = MGEntryFromMediaObject(nested);
        if (!singleEntry) {
            singleEntry = MGEntryFromMediaObject(media);
        }
        if (singleEntry)
            [entries addObject:singleEntry];
    }

    return entries;
}

extern "C" BOOL MGResolveGalleryDownloadForMedia(id media,
                                                  MGActionButtonSource source,
                                                  NSString *fallbackUsername,
                                                  NSURL *__autoreleasing *outPhotoURL,
                                                  NSURL *__autoreleasing *outVideoURL,
                                                  MGGallerySaveMetadata *__autoreleasing *outMetadata) {
    if (!media)
        return NO;

    MGResolvedMediaEntry *entry = MGEntriesFromMedia(media).firstObject;
    if (!entry.videoURL && !entry.photoURL)
        return NO;

    NSString *username = MGUsernameForEntry(entry, fallbackUsername);
    MGGallerySaveMetadata *meta = MGGalleryMetadata(source, username, entry.metadataObject ?: entry.mediaObject ?: media);
    MGApplyEntryMetadata(meta, entry);

    if (outPhotoURL)
        *outPhotoURL = entry.photoURL;
    if (outVideoURL)
        *outVideoURL = entry.videoURL;
    if (outMetadata)
        *outMetadata = meta;
    return YES;
}

static NSArray<MGMediaItem *> *MGPlayerItemsFromEntries(NSArray<MGResolvedMediaEntry *> *entries, MGActionButtonSource source, NSString *username, id media) {
    NSMutableArray<MGMediaItem *> *items = [NSMutableArray array];

    NSInteger index = 0;
    for (MGResolvedMediaEntry *entry in entries) {
        NSURL *url = entry.videoURL ?: entry.photoURL;
        if (!url) {
            index++;
            continue;
        }
        id metadataObject = entry.metadataObject ?: entry.mediaObject ?
                                                                      : media;
        NSString *itemUsername = source == MGActionButtonSourceInstants ? MGUsernameForEntry(entry, username) : username;

        MGMediaItem *item = [MGMediaItem itemWithFileURL:url];
        item.mediaType = entry.videoURL ? MGMediaItemTypeVideo : MGMediaItemTypeImage;
        item.gallerySaveSource = MGGallerySourceForActionSource(source);
        item.galleryMetadata = MGGalleryMetadata(source, itemUsername, metadataObject);
        MGApplyEntryMetadata(item.galleryMetadata, entry);
        if (metadataObject != media && source != MGActionButtonSourceInstants) {
            [MGGalleryOriginController populateMetadata:item.galleryMetadata fromMedia:media];
            if (entries.count > 1) {
                item.galleryMetadata.sourceMediaURLString = [MGUtils appendImgIndex:index toURLString:item.galleryMetadata.sourceMediaURLString];
            }
        }
        item.sourceMediaObject = metadataObject;
        // The post itself, so the preview's bulk saves resolve exactly like this
        // button's (post-level metadata, 4K lookup).
        item.parentMediaObject = media;
        if (itemUsername.length > 0)
            item.title = itemUsername;
        [items addObject:item];
        index++;
    }

    return items;
}

static UIView *MGDirectMediaView(UIViewController *controller) {
    if (!controller)
        return nil;
    id viewerContainer = [MGUtils getIvarForObj:controller name:"_viewerContainerView"];
    if (!viewerContainer)
        viewerContainer = MGKVCObject(controller, @"viewerContainerView");
    id mediaView = MGObjectForSelector(viewerContainer, @"mediaView");
    return [mediaView isKindOfClass:[UIView class]] ? (UIView *)mediaView : nil;
}

extern "C" void MGPauseStoryPlaybackFromOverlaySubview(UIView *overlayView) {
    UIViewController *ancestorController = MGViewControllerForAncestorView(overlayView);
    if (!ancestorController)
        return;

    if ([ancestorController respondsToSelector:NSSelectorFromString(@"pauseWithReason:")]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(ancestorController, NSSelectorFromString(@"pauseWithReason:"), 1);
    } else if ([ancestorController respondsToSelector:NSSelectorFromString(@"pauseWithReason:callsiteContext:")]) {
        ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(ancestorController, NSSelectorFromString(@"pauseWithReason:callsiteContext:"), 1, nil);
    } else if ([ancestorController respondsToSelector:NSSelectorFromString(@"pause")]) {
        ((void (*)(id, SEL))objc_msgSend)(ancestorController, NSSelectorFromString(@"pause"));
    }
}

extern "C" void MGResumeStoryPlaybackFromOverlaySubview(UIView *overlayView) {
    UIViewController *ancestorController = MGViewControllerForAncestorView(overlayView);
    if (!ancestorController)
        return;

    if ([ancestorController respondsToSelector:NSSelectorFromString(@"tryResumePlayback")]) {
        ((void (*)(id, SEL))objc_msgSend)(ancestorController, NSSelectorFromString(@"tryResumePlayback"));
    } else if ([ancestorController respondsToSelector:NSSelectorFromString(@"tryResumePlaybackWithReason:")]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(ancestorController, NSSelectorFromString(@"tryResumePlaybackWithReason:"), 1);
    } else if ([ancestorController respondsToSelector:NSSelectorFromString(@"resumePlayback")]) {
        ((void (*)(id, SEL))objc_msgSend)(ancestorController, NSSelectorFromString(@"resumePlayback"));
    } else if ([ancestorController respondsToSelector:NSSelectorFromString(@"play")]) {
        ((void (*)(id, SEL))objc_msgSend)(ancestorController, NSSelectorFromString(@"play"));
    }
}

static void MGPauseDirectPlaybackFromController(UIViewController *controller) {
    UIView *mediaView = MGDirectMediaView(controller);
    SEL pauseSelector = NSSelectorFromString(@"pauseWithReason:");
    if (mediaView && [mediaView respondsToSelector:pauseSelector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(mediaView, pauseSelector, 0);
    }
}

static void MGResumeDirectPlaybackFromController(UIViewController *controller) {
    UIView *mediaView = MGDirectMediaView(controller);
    SEL playSelector = NSSelectorFromString(@"play");
    if (mediaView && [mediaView respondsToSelector:playSelector]) {
        ((void (*)(id, SEL))objc_msgSend)(mediaView, playSelector);
    }
}

static UIImage *MGButtonDefaultImage(NSString *identifier, MGActionButtonSource source, MGActionButtonContext *context) {
    CGFloat size = 24.0;
    if (source == MGActionButtonSourceReels) {
        size = 44.0;
    } else if ([identifier isEqualToString:kMGActionDownloadShare] ||
               [identifier isEqualToString:kMGActionViewThumbnail] ||
               [identifier isEqualToString:kMGActionDownloadGallery]) {
        size = 23.0;
    }

    NSString *resolvedIdentifier = identifier;
    if (source == MGActionButtonSourceProfile && [identifier isEqualToString:kMGActionProfileCopyInfo]) {
        resolvedIdentifier = MGProfileDefaultCopyInfoIdentifier();
    }

    return MGIconForActionIdentifier(resolvedIdentifier, source, size, context);
}

static CGSize MGCustomButtonIconDisplaySize(NSString *identifier, MGActionButtonSource source, UIImage *image, UIButton *button) {
    if (!image)
        return CGSizeZero;

    CGFloat width = image.size.width;
    CGFloat height = image.size.height;

    if (source == MGActionButtonSourceReels) {
        if ([identifier isEqualToString:kMGActionDownloadShare] ||
            [identifier isEqualToString:kMGActionDownloadAudioShare]) {
            width = height = 38.0;
        } else if ([identifier isEqualToString:kMGActionNone] ||
                   [identifier isEqualToString:kMGActionViewThumbnail] ||
                   [identifier isEqualToString:kMGActionDownloadGallery] ||
                   [identifier isEqualToString:kMGActionCopyMedia] ||
                   [identifier isEqualToString:kMGActionTrimSave] ||
                   [identifier isEqualToString:kMGActionDownloadAudio] ||
                   [identifier isEqualToString:kMGActionDownloadAudioGallery] ||
                   [identifier isEqualToString:kMGActionPlayAudio] ||
                   [identifier isEqualToString:kMGActionCopyCaption]) {
            // Actions without a dedicated 44pt _reels asset render at 28pt.
            width = height = 28.0;
        }
    }

    CGFloat maxWidth = CGRectGetWidth(button.bounds) > 0.0 ? CGRectGetWidth(button.bounds) : 44.0;
    CGFloat maxHeight = CGRectGetHeight(button.bounds) > 0.0 ? CGRectGetHeight(button.bounds) : 44.0;

    return CGSizeMake(MAX(1.0, MIN(maxWidth, width)), MAX(1.0, MIN(maxHeight, height)));
}

static UIImageView *MGEnsureCustomIconImageView(UIButton *button) {
    UIImageView *imageView = objc_getAssociatedObject(button, kMGActionButtonIconImageViewAssocKey);
    if ([imageView isKindOfClass:[UIImageView class]])
        return imageView;

    imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    imageView.translatesAutoresizingMaskIntoConstraints = NO;
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.userInteractionEnabled = NO;
    [button addSubview:imageView];

    [NSLayoutConstraint activateConstraints:@[
        [imageView.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [imageView.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [imageView.widthAnchor constraintLessThanOrEqualToAnchor:button.widthAnchor],
        [imageView.heightAnchor constraintLessThanOrEqualToAnchor:button.heightAnchor],
    ]];

    NSLayoutConstraint *widthConstraint = [imageView.widthAnchor constraintEqualToConstant:24.0];
    NSLayoutConstraint *heightConstraint = [imageView.heightAnchor constraintEqualToConstant:24.0];
    widthConstraint.active = YES;
    heightConstraint.active = YES;

    objc_setAssociatedObject(button, kMGActionButtonIconImageViewAssocKey, imageView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, kMGActionButtonIconWidthConstraintAssocKey, widthConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, kMGActionButtonIconHeightConstraintAssocKey, heightConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return imageView;
}

static void MGSetButtonVisualImage(UIButton *button, UIImage *image, MGActionButtonSource source, NSString *identifier) {
    UIImage *templatedImage = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    if ([button isKindOfClass:[MGChromeButton class]]) {
        MGChromeButton *chromeButton = (MGChromeButton *)button;
        if (source == MGActionButtonSourceReels) {
            chromeButton.iconView.contentMode = UIViewContentModeScaleAspectFit;
            CGSize displaySize = MGCustomButtonIconDisplaySize(identifier, source, templatedImage, button);
            NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(chromeButton, kMGActionButtonIconWidthConstraintAssocKey);
            NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(chromeButton, kMGActionButtonIconHeightConstraintAssocKey);
            if (!widthConstraint) {
                widthConstraint = [chromeButton.iconView.widthAnchor constraintEqualToConstant:displaySize.width];
                heightConstraint = [chromeButton.iconView.heightAnchor constraintEqualToConstant:displaySize.height];
                widthConstraint.active = YES;
                heightConstraint.active = YES;
                objc_setAssociatedObject(chromeButton, kMGActionButtonIconWidthConstraintAssocKey, widthConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(chromeButton, kMGActionButtonIconHeightConstraintAssocKey, heightConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else {
                widthConstraint.constant = displaySize.width;
                heightConstraint.constant = displaySize.height;
            }
        } else {
            NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(chromeButton, kMGActionButtonIconWidthConstraintAssocKey);
            NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(chromeButton, kMGActionButtonIconHeightConstraintAssocKey);
            if (widthConstraint) {
                widthConstraint.active = NO;
                heightConstraint.active = NO;
                objc_setAssociatedObject(chromeButton, kMGActionButtonIconWidthConstraintAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(chromeButton, kMGActionButtonIconHeightConstraintAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            chromeButton.iconView.contentMode = UIViewContentModeCenter;
        }
        chromeButton.iconView.image = templatedImage;
        // ReelsActionButton mirrors Instagram's live UFI tint, including HDR/EDR.
        // Preserve it when settings rebuild the default-action image; other
        // surfaces continue to receive their normal source tint here.
        if (source != MGActionButtonSourceReels)
            chromeButton.iconTint = MGActionButtonTintForSource(source);
        [button setImage:nil forState:UIControlStateNormal];
        return;
    }

    UIImageView *customIconView = objc_getAssociatedObject(button, kMGActionButtonIconImageViewAssocKey);
    if ([customIconView isKindOfClass:[UIImageView class]]) {
        customIconView.hidden = YES;
        customIconView.image = nil;
    }
    [button setImage:templatedImage forState:UIControlStateNormal];
}

static id MGResolveMediaForContext(MGActionButtonContext *context) {
    if (!context)
        return nil;
    if (context.mediaOverride)
        return context.mediaOverride;
    if (context.mediaResolver)
        return context.mediaResolver(context);
    return nil;
}

static id MGResolveBulkMediaForContext(MGActionButtonContext *context) {
    if (!context)
        return nil;
    if (context.bulkMediaResolver)
        return context.bulkMediaResolver(context);
    return MGResolveMediaForContext(context);
}

static NSInteger MGResolveCurrentIndexForContext(MGActionButtonContext *context) {
    if (!context)
        return 0;
    if (context.currentIndexOverride >= 0)
        return context.currentIndexOverride;
    if (context.currentIndexResolver)
        return context.currentIndexResolver(context);
    return 0;
}

static NSArray<MGResolvedMediaEntry *> *MGBulkEntriesForContext(MGActionButtonContext *context) {
    id bulkMedia = MGResolveBulkMediaForContext(context);
    NSArray<MGResolvedMediaEntry *> *entries = MGEntriesFromMedia(bulkMedia);
    if (context.source != MGActionButtonSourceDirect)
        return entries;

    NSMutableArray<MGResolvedMediaEntry *> *allowed = [NSMutableArray arrayWithCapacity:entries.count];
    for (MGResolvedMediaEntry *entry in entries) {
        id sourceObject = entry.metadataObject ?: entry.mediaObject;
        // Bulk entries can come from several senders in the same group. Do not
        // pass the current controller here: sender identity must come from this
        // entry itself, never from whichever group message is currently open.
        if (!MGProtectedAccountAppliesToDirectSource(sourceObject, nil))
            [allowed addObject:entry];
    }
    return allowed;
}

static NSArray<MGResolvedMediaEntry *> *MGDownloadableEntries(NSArray<MGResolvedMediaEntry *> *entries) {
    NSMutableArray<MGResolvedMediaEntry *> *filtered = [NSMutableArray array];
    for (MGResolvedMediaEntry *entry in entries) {
        NSURL *url = entry.videoURL ?: entry.photoURL;
        if (url)
            [filtered addObject:entry];
    }
    return filtered;
}

// Where does the item on screen sit in the list we are about to hand the preview player?
// Not necessarily at the resolved index: that index counts the surface's own item list,
// while the preview list is a URL-filtered (and for stories, user-filtered) copy of it, so
// one item dropped for having no resolvable URL shifts everything after it and the viewer
// opens on a neighbour. Match the entry itself instead, and keep the number as a fallback.
static NSInteger MGPreviewIndexForEntry(MGResolvedMediaEntry *currentEntry,
                                         NSArray<MGResolvedMediaEntry *> *previewEntries,
                                         NSInteger fallbackIndex) {
    NSInteger clampedFallback = MGClampedIndex(fallbackIndex, (NSInteger)previewEntries.count);
    if (!currentEntry || previewEntries.count == 0)
        return clampedFallback;

    // Same surface, same entry objects (a non-bulk carousel): settled immediately.
    NSUInteger identical = [previewEntries indexOfObjectIdenticalTo:currentEntry];
    if (identical != NSNotFound)
        return (NSInteger)identical;

    // Bulk lists are resolved separately, so compare by URL — the one signal that stays
    // distinct across carousel slides of a single media object.
    NSString *currentURLString = (currentEntry.videoURL ?: currentEntry.photoURL).absoluteString;
    if (currentURLString.length > 0) {
        for (NSUInteger i = 0; i < previewEntries.count; i++) {
            MGResolvedMediaEntry *entry = previewEntries[i];
            NSString *entryURLString = (entry.videoURL ?: entry.photoURL).absoluteString;
            if ([entryURLString isEqualToString:currentURLString])
                return (NSInteger)i;
        }
    }

    // Last signal: the media object behind the entry. Only trustworthy when exactly one
    // entry carries it, since every slide of a carousel shares the same parent object.
    id currentMedia = currentEntry.metadataObject ?: currentEntry.mediaObject;
    if (currentMedia) {
        NSInteger match = NSNotFound;
        NSUInteger matchCount = 0;
        for (NSUInteger i = 0; i < previewEntries.count; i++) {
            MGResolvedMediaEntry *entry = previewEntries[i];
            if ((entry.metadataObject ?: entry.mediaObject) == currentMedia) {
                match = (NSInteger)i;
                matchCount++;
            }
        }
        if (matchCount == 1)
            return match;
    }

    return clampedFallback;
}

static UIViewController *MGActionContextPresenter(MGActionButtonContext *context) {
    if (context.controller.view.window)
        return context.controller;
    UIViewController *ancestor = MGViewControllerForAncestorView(context.view);
    if (ancestor.view.window)
        return ancestor;
    return topMostController();
}

static UIView *MGActionContextAnchorView(MGActionButtonContext *context) {
    if ([context.view isKindOfClass:[UIView class]] && context.view.window)
        return context.view;
    return MGActionContextPresenter(context).view;
}

static NSArray<MGDownloadItemRequest *> *MGBulkDownloadItemsFromEntries(NSArray<MGResolvedMediaEntry *> *entries,
                                                                          MGActionButtonSource source,
                                                                          NSString *username,
                                                                          id media,
                                                                          NSString *qualityOverride,
                                                                          MGDownloadDestination destination) {
    NSMutableArray<MGDownloadItemRequest *> *items = [NSMutableArray array];
    NSInteger index = 0;
    for (MGResolvedMediaEntry *entry in entries) {
        NSURL *url = entry.videoURL ?: entry.photoURL;
        if (!url) {
            index++;
            continue;
        }
        BOOL isVideo = (entry.videoURL != nil);
        id metadataObject = entry.metadataObject ?: entry.mediaObject ?
                                                                      : media;

        if (!isVideo && (qualityOverride.length > 0 || ![[MGUtils getStringPref:@"downloads_photo_quality"] isEqualToString:@"always_ask"])) {
            NSURL *resolvedURL = [MGMediaQualityManager resolvedURLForMediaObject:metadataObject photoURL:entry.photoURL videoURL:entry.videoURL qualityOverride:qualityOverride destination:destination];
            if (resolvedURL.absoluteString.length > 0) {
                url = resolvedURL;
            }
        }

        NSString *itemUsername = source == MGActionButtonSourceInstants ? MGUsernameForEntry(entry, username) : username;
        MGGallerySaveMetadata *meta = MGGalleryMetadata(source, itemUsername, metadataObject);
        MGApplyEntryMetadata(meta, entry);
        if (metadataObject != media && source != MGActionButtonSourceInstants) {
            [MGGalleryOriginController populateMetadata:meta fromMedia:media];
            if (entries.count > 1) {
                meta.sourceMediaURLString = [MGUtils appendImgIndex:index toURLString:meta.sourceMediaURLString];
            }
        }
        NSString *extension = MGExtensionForURL(url, isVideo);
        MGDownloadMediaKind kind = isVideo ? MGDownloadMediaKindVideo : MGDownloadMediaKindImage;
        MGDownloadItemRequest *item = url.isFileURL
                                           ? [MGDownloadItemRequest itemWithLocalPath:url.path mediaKind:kind]
                                           : [MGDownloadItemRequest itemWithRemoteURL:url mediaKind:kind];
        item.preferredFileExtension = extension;
        item.metadata = meta;
        item.index = index;
        item.linkString = MGBestDownloadURLForMediaObject(metadataObject).absoluteString ?: url.absoluteString;
        item.expectedFilenameStem = [[MGDownloadHelpers preferredFilenameForURL:url mediaKind:kind metadata:meta] stringByDeletingPathExtension];
        [items addObject:item];
        index++;
    }
    return items;
}

static NSArray<NSString *> *MGBulkDownloadLinksFromEntries(NSArray<MGResolvedMediaEntry *> *entries, id media, NSString *photoQualityOverride) {
    NSMutableOrderedSet<NSString *> *links = [NSMutableOrderedSet orderedSet];
    for (MGResolvedMediaEntry *entry in entries) {
        id metadataObject = entry.metadataObject ?: entry.mediaObject ?
                                                                      : media;
        NSURL *linkURL = [MGMediaQualityManager downloadLinkURLForMediaObject:metadataObject
                                                                      photoURL:entry.photoURL
                                                                      videoURL:entry.videoURL
                                                          photoQualityOverride:photoQualityOverride];
        if (linkURL.absoluteString.length > 0) {
            [links addObject:linkURL.absoluteString];
        }
    }
    return links.array;
}

NSArray<NSString *> *MGConfiguredBulkActionIdentifiersForSource(MGActionButtonSource source) {
    NSMutableOrderedSet<NSString *> *ordered = [NSMutableOrderedSet orderedSet];
    [ordered addObjectsFromArray:MGActionButtonConfiguredBulkDownloadActionsForSource(source)];
    [ordered addObjectsFromArray:MGActionButtonConfiguredBulkCopyActionsForSource(source)];
    return ordered.array;
}

static NSArray<UIMenuElement *> *MGBulkActionMenuElementsForIdentifiers(NSArray<NSString *> *identifiers,
                                                                         void (^selectionHandler)(NSString *identifier)) {
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    for (NSString *identifier in identifiers) {
        UIImage *image = MGActionButtonMenuIconForIdentifier(identifier, 22.0);
        NSString *title = MGActionButtonTitleForIdentifier(identifier);
        [elements addObject:[UIAction actionWithTitle:title
                                                image:image
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  selectionHandler(identifier);
                                              }]];
    }
    return elements;
}

static NSArray<NSString *> *MGFilterBulkActionIdentifiers(NSArray<NSString *> *identifiers,
                                                           BOOL (^predicate)(NSString *identifier)) {
    NSMutableArray<NSString *> *filtered = [NSMutableArray array];
    for (NSString *identifier in identifiers) {
        if (predicate && predicate(identifier)) {
            [filtered addObject:identifier];
        }
    }
    return filtered;
}

static UIMenu *MGBulkActionMenuForContext(MGActionButtonContext *context,
                                           NSArray<MGResolvedMediaEntry *> *entries,
                                           NSString *username,
                                           id media,
                                           NSArray<NSString *> *configuredIdentifiers) {
    NSArray<MGResolvedMediaEntry *> *downloadableEntries = MGDownloadableEntries(entries);
    if (downloadableEntries.count < 2) {
        return nil;
    }

    __weak MGActionButtonContext *weakContext = context;
    NSArray<UIMenuElement *> *children = MGBulkActionMenuElementsForIdentifiers(configuredIdentifiers, ^(NSString *identifier) {
        MGActionButtonContext *strongContext = weakContext;
        if (strongContext) {
            MGExecuteActionIdentifier(identifier, strongContext, NO);
        }
    });
    if (children.count == 0)
        return nil;
    return [UIMenu menuWithTitle:@"" children:children];
}

static void MGPresentBulkActionChooser(MGActionButtonContext *context,
                                        NSArray<MGResolvedMediaEntry *> *entries,
                                        NSString *username,
                                        id media) {
    UIMenu *menu = MGBulkActionMenuForContext(context, entries, username, media, MGConfiguredBulkActionIdentifiersForSource(context.source));
    if (!menu) {
        MGNotify(kMGActionDownloadAllLibrary, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_BULK_MEDIA_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
    }
}

// Renders `children` as a labeled, collapsible submenu — but when there is only
// one child, returns that child inline instead, so single-element submenus never
// add a redundant nesting level. Used everywhere a submenu/section is built so
// the behavior is uniform across built-in and custom sections.
static UIMenuElement *MGSubmenuOrSingleElement(NSString *title, UIImage *image, NSArray<UIMenuElement *> *children) {
    if (children.count == 0)
        return nil;
    if (children.count == 1)
        return children.firstObject;
    return [UIMenu menuWithTitle:title ?: @""
                           image:image
                      identifier:nil
                         options:0
                        children:children];
}

static UIMenuElement *MGBulkActionMenuElementForContext(MGActionButtonContext *context,
                                                         NSArray<MGResolvedMediaEntry *> *entries,
                                                         NSString *username,
                                                         id media,
                                                         NSArray<NSString *> *configuredIdentifiers,
                                                         NSString *title,
                                                         NSString *iconIdentifier) {
    UIMenu *menu = MGBulkActionMenuForContext(context, entries, username, media, configuredIdentifiers);
    if (!menu)
        return nil;
    return MGSubmenuOrSingleElement(title,
                                     MGActionButtonMenuIconForContext(iconIdentifier ?: kMGActionDownloadAll, context, 22.0),
                                     menu.children);
}

static NSString *MGResolvedBulkUsernameForContext(MGActionButtonContext *context, NSArray<MGResolvedMediaEntry *> *entries, id media) {
    NSString *username = (context.source == MGActionButtonSourceDirect)
                             ? MGDirectUsernameFromController(context.controller)
                             : MGUsernameFromMediaObject(media);
    if (username.length > 0)
        return username;
    for (MGResolvedMediaEntry *entry in entries) {
        username = MGUsernameFromMediaObject(entry.metadataObject ?: entry.mediaObject);
        if (username.length > 0)
            return username;
    }
    return nil;
}

// Audio is downloadable when the item is a video — its dash manifest carries an
// audio track. Reels are always videos (their videoURL resolves lazily and may be
// nil at menu-build), so the Reels tab always qualifies. Every other source keys
// off the already-resolved `videoURL` — the exact signal the video-download action
// uses — so audio appears wherever video download does, with no deep/expensive
// media traversal at menu-build time. Photos have no audio (no reliable cheap way
// to detect a rare photo-with-song, and guessing caused false positives → errors).
static BOOL MGEntryHasDownloadableAudio(MGActionButtonSource source, MGResolvedMediaEntry *entry) {
    if (source == MGActionButtonSourceReels)
        return YES;
    return entry.videoURL != nil;
}

static BOOL MGIsActionVisible(MGActionButtonContext *context,
                               MGActionButtonConfiguration *configuration,
                               NSString *identifier,
                               id media,
                               NSArray<MGResolvedMediaEntry *> *entries,
                               NSInteger currentIndex) {
    if (identifier.length == 0)
        return NO;
    if ([configuration.disabledActions containsObject:identifier] || [configuration.unassignedActions containsObject:identifier]) {
        return NO;
    }

    if ([identifier isEqualToString:kMGActionToggleStorySeenUserRule]) {
        return context.source == MGActionButtonSourceStories &&
               MGStoryCurrentUserRuleActionTitle(MGStoryContextForActionButtonContext(context)).length > 0;
    }
    if ([identifier isEqualToString:kMGActionToggleStoryAutoSaveUserRule]) {
        return context.source == MGActionButtonSourceStories &&
               [MGUtils getBoolPref:@"stories_auto_save"] &&
               MGStoryAutoSaveCurrentUserActionTitle(MGStoryContextForActionButtonContext(context)).length > 0;
    }
    if ([identifier isEqualToString:kMGActionToggleDirectAutoSaveThreadRule]) {
        return context.source == MGActionButtonSourceDirect &&
               [MGUtils getBoolPref:@"msgs_auto_save"] &&
               MGDirectAutoSaveCurrentThreadActionTitle(MGDirectThreadContextFromSource(context.controller)).length > 0;
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsAutoSaveUserRule]) {
        return context.source == MGActionButtonSourceInstants &&
               [MGUtils getBoolPref:@"instants_auto_save"] &&
               MGInstantsAutoSaveActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context)).length > 0;
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsManualSeenUserRule]) {
        // Offered even while Manually Mark Seen is off: adding an Included User from here is
        // how per-user holding starts.
        return context.source == MGActionButtonSourceInstants &&
               MGInstantsManualSeenActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context)).length > 0;
    }
    if ([identifier isEqualToString:kMGActionInstantsMarkSeen]) {
        // Not a menu action. It backs the viewer's own eye button, which has no need of a
        // menu row beside it, and the Instants menu is built once per button lifecycle so a
        // row there could never track the snap on screen anyway.
        return NO;
    }
    if ([identifier isEqualToString:kMGActionToggleProfileStorySeenUserRule]) {
        return context.source == MGActionButtonSourceProfile &&
               MGResolveMediaForContext(context) != nil;
    }
    if ([identifier isEqualToString:kMGActionToggleProfileMessagesSeenUserRule]) {
        return context.source == MGActionButtonSourceProfile &&
               MGResolveMediaForContext(context) != nil;
    }
    if ([identifier isEqualToString:kMGActionStoryMentionsSheet]) {
        return context.source == MGActionButtonSourceStories && MGStoryMediaHasMentions(media);
    }
    if ([identifier isEqualToString:kMGActionCopyLink]) {
        // The link is built at tap time from the same metadata a Gallery save records,
        // so the menu only needs to know there is a story on screen.
        return context.source == MGActionButtonSourceStories && media != nil;
    }
    if (context.source == MGActionButtonSourceProfile && [identifier isEqualToString:kMGActionProfileCopyInfo]) {
        return media != nil;
    }
    if (context.source == MGActionButtonSourceProfile && [identifier isEqualToString:kMGActionOpenTopicSettings]) {
        return MGResolvedSettingsTitleForContext(context).length > 0;
    }
    if (context.source == MGActionButtonSourceDirect && [identifier isEqualToString:kMGActionDeletedMessagesLog]) {
        return YES;
    }

    if (entries.count == 0)
        return NO;

    NSInteger idx = MGClampedIndex(currentIndex, (NSInteger)entries.count);
    MGResolvedMediaEntry *currentEntry = entries[idx];
    NSURL *currentURL = currentEntry.videoURL ?: currentEntry.photoURL;

    if ([identifier isEqualToString:kMGActionViewThumbnail]) {
        if (!currentEntry.videoURL)
            return NO;
        // For stories, photo items may falsely expose a videoURL.
        // Only show thumbnail if no photoURL exists (pure video),
        // or if both exist but are distinct URLs.
        if (context.source == MGActionButtonSourceStories && currentEntry.photoURL) {
            return ![currentEntry.videoURL isEqual:currentEntry.photoURL];
        }
        return YES;
    }
    if ([identifier isEqualToString:kMGActionTrimSave]) {
        // Video-only, but unlike thumbnail/download we can't rely on a resolved
        // videoURL — feed-inline reels resolve it lazily. Fall back to a cheap
        // media-object video check (duration / resolvable URL).
        if (currentEntry.videoURL) {
            if (context.source == MGActionButtonSourceStories && currentEntry.photoURL) {
                return ![currentEntry.videoURL isEqual:currentEntry.photoURL];
            }
            return YES;
        }
        id mediaObj = currentEntry.mediaObject ?: media;
        return [MGMediaQualityManager mediaObjectIsVideo:mediaObj];
    }
    if ([identifier isEqualToString:kMGActionEditSave]) {
        // Photo-only (crop/rotate/flip editor) — the inverse of Trim & Save.
        // Needs a still image: a photoURL present and not a video.
        if (!currentEntry.photoURL)
            return NO;
        // A video item may also carry a photoURL (poster frame); treat any
        // distinct videoURL as video and hide edit.
        if (currentEntry.videoURL && ![currentEntry.videoURL isEqual:currentEntry.photoURL])
            return NO;
        id mediaObj = currentEntry.mediaObject ?: media;
        if ([MGMediaQualityManager mediaObjectIsVideo:mediaObj])
            return NO;
        return YES;
    }
    if ([identifier isEqualToString:kMGActionDownloadLibrary] ||
        [identifier isEqualToString:kMGActionDownloadShare] ||
        [identifier isEqualToString:kMGActionCopyDownloadLink] ||
        [identifier isEqualToString:kMGActionCopyMedia] ||
        [identifier isEqualToString:kMGActionDownloadGallery]) {
        return currentURL != nil;
    }
    if ([identifier isEqualToString:kMGActionDownloadAudio] ||
        [identifier isEqualToString:kMGActionDownloadAudioShare] ||
        [identifier isEqualToString:kMGActionDownloadAudioGallery] ||
        [identifier isEqualToString:kMGActionPlayAudio] ||
        [identifier isEqualToString:kMGActionCopyAudioURL]) {
        if (![MGUtils getBoolPref:@"downloads_audio_enabled"])
            return NO;
        return MGEntryHasDownloadableAudio(context.source, currentEntry);
    }
    if ([identifier isEqualToString:kMGActionCopyCaption]) {
        return context.captionResolver != nil && [context.captionResolver(context, media, entries, idx) length] > 0;
    }
    if ([identifier isEqualToString:kMGActionOpenTopicSettings]) {
        return MGResolvedSettingsTitleForContext(context).length > 0;
    }
    if ([identifier isEqualToString:kMGActionRepost]) {
        return context.repostHandler != nil;
    }
    if (MGIsBulkChildActionIdentifier(identifier)) {
        NSArray<MGResolvedMediaEntry *> *bulkEntries = MGDownloadableEntries(MGBulkEntriesForContext(context));
        if (bulkEntries.count <= 1)
            return NO;
        if (MGIsBulkDownloadActionIdentifier(identifier)) {
            return ![configuration.disabledActions containsObject:kMGActionDownloadLibrary] ||
                   ![configuration.disabledActions containsObject:kMGActionDownloadShare] ||
                   ![configuration.disabledActions containsObject:kMGActionDownloadGallery];
        }
        if (MGIsBulkCopyActionIdentifier(identifier)) {
            return ![configuration.disabledActions containsObject:kMGActionCopyDownloadLink] ||
                   ![configuration.disabledActions containsObject:kMGActionCopyMedia];
        }
    }
    if (context.visibilityResolver) {
        return context.visibilityResolver(context, identifier, media, entries, idx);
    }
    return YES;
}

static NSArray<NSString *> *MGVisibleActionsForContext(MGActionButtonContext *context, id media, NSArray<MGResolvedMediaEntry *> *entries, NSInteger currentIndex) {
    MGActionButtonConfiguration *configuration = [MGActionButtonConfiguration configurationForSource:context.source
                                                                                            topicTitle:context.settingsTitle ?: MGActionButtonTopicTitleForSource(context.source)
                                                                                      supportedActions:context.supportedActions ?: MGActionButtonSupportedActionsForSource(context.source)
                                                                                       defaultSections:MGActionButtonDefaultSectionsForSource(context.source)];
    NSArray<NSString *> *supportedActions = configuration.supportedActions ?: @[];
    if (supportedActions.count == 0)
        return @[];

    NSMutableArray<NSString *> *visible = [NSMutableArray array];
    for (NSString *identifier in supportedActions) {
        if (MGIsActionVisible(context, configuration, identifier, media, entries, currentIndex)) {
            [visible addObject:identifier];
        }
    }
    return visible;
}

static NSString *MGResolvedDefaultActionIdentifier(NSArray<NSString *> *visibleIdentifiers, MGActionButtonSource source) {
    if (visibleIdentifiers.count == 0)
        return nil;

    NSString *saved = [MGUtils getStringPref:MGDefaultActionPrefKeyForSource(source)];
    if (source == MGActionButtonSourceProfile && saved.length > 0) {
        NSDictionary<NSString *, NSString *> *legacyMap = @{
            @"copy_info" : kMGActionProfileCopyInfo,
            @"view_picture" : kMGActionExpand,
            @"share_picture" : kMGActionDownloadShare,
            @"save_picture_gallery" : kMGActionDownloadGallery,
            @"profile_settings" : kMGActionOpenTopicSettings
        };
        saved = legacyMap[saved] ?: saved;
    }
    if ([saved isEqualToString:kMGActionNone])
        return kMGActionNone;
    if ([saved isEqualToString:kMGActionDownloadAll] && [visibleIdentifiers containsObject:kMGActionDownloadAllLibrary]) {
        return kMGActionDownloadAllLibrary;
    }
    if (saved.length > 0 && [visibleIdentifiers containsObject:saved])
        return saved;
    if (saved.length > 0)
        return kMGActionNone;
    if (source == MGActionButtonSourceProfile)
        return kMGActionNone;
    if ([visibleIdentifiers containsObject:kMGActionDownloadLibrary])
        return kMGActionDownloadLibrary;
    return visibleIdentifiers.firstObject;
}

static NSString *MGActionButtonMenuSignature(MGActionButtonContext *context,
                                              MGActionButtonConfiguration *configuration,
                                              NSArray<NSString *> *visibleActions,
                                              NSString *defaultIdentifier,
                                              NSUInteger bulkEntryCount) {
    NSString *dynamicStoryRuleTitle = [visibleActions containsObject:kMGActionToggleStorySeenUserRule]
                                          ? MGStoryCurrentUserRuleActionTitle(MGStoryContextForActionButtonContext(context))
                                          : @"";
    NSString *dynamicStoryAutoSaveTitle = [visibleActions containsObject:kMGActionToggleStoryAutoSaveUserRule]
                                              ? MGStoryAutoSaveCurrentUserActionTitle(MGStoryContextForActionButtonContext(context))
                                              : @"";
    NSString *dynamicDirectAutoSaveTitle = [visibleActions containsObject:kMGActionToggleDirectAutoSaveThreadRule]
                                               ? MGDirectAutoSaveCurrentThreadActionTitle(MGDirectThreadContextFromSource(context.controller))
                                               : @"";
    NSString *dynamicInstantsAutoSaveTitle = [visibleActions containsObject:kMGActionToggleInstantsAutoSaveUserRule]
                                                 ? MGInstantsAutoSaveActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context))
                                                 : @"";
    if ([visibleActions containsObject:kMGActionToggleInstantsManualSeenUserRule]) {
        NSString *manualSeenTitle = MGInstantsManualSeenActionTitleForUsername(MGInstantsAutoSaveUsernameForContext(context));
        dynamicInstantsAutoSaveTitle = [NSString stringWithFormat:@"%@/%@", dynamicInstantsAutoSaveTitle ?: @"", manualSeenTitle ?: @""];
    }
    NSString *dynamicProfileStoryRuleTitle = [visibleActions containsObject:kMGActionToggleProfileStorySeenUserRule]
                                                 ? MGActionButtonDisplayTitleForContext(kMGActionToggleProfileStorySeenUserRule, context, nil)
                                                 : @"";
    NSString *dynamicProfileMessagesRuleTitle = [visibleActions containsObject:kMGActionToggleProfileMessagesSeenUserRule]
                                                    ? MGActionButtonDisplayTitleForContext(kMGActionToggleProfileMessagesSeenUserRule, context, nil)
                                                    : @"";
    NSString *profileInfoSignature = (context.source == MGActionButtonSourceProfile)
                                         ? MGProfileInfoSignature(MGResolveMediaForContext(context))
                                         : @"";
    id media = MGResolveMediaForContext(context);
    NSInteger currentIndex = MGResolveCurrentIndexForContext(context);
    return [NSString stringWithFormat:@"%@|%@|%@|bulk:%lu|%@|%@|%@|%@|%@|%@|%@|%@|%p|idx:%ld",
                                      MGActionButtonTopicKeyForSource(context.source),
                                      defaultIdentifier ?: @"",
                                      [visibleActions componentsJoinedByString:@","],
                                      (unsigned long)bulkEntryCount,
                                      dynamicStoryRuleTitle ?: @"",
                                      dynamicStoryAutoSaveTitle ?: @"",
                                      dynamicDirectAutoSaveTitle ?: @"",
                                      dynamicInstantsAutoSaveTitle ?: @"",
                                      dynamicProfileStoryRuleTitle ?: @"",
                                      dynamicProfileMessagesRuleTitle ?: @"",
                                      profileInfoSignature ?: @"",
                                      configuration.dictionaryRepresentation.description ?: @"",
                                      media,
                                      (long)currentIndex];
}

void MGArmPendingRepostFeedback(MGActionButtonContext *context) {
    if (!context)
        return;

    NSString *sourceValue = [NSString stringWithFormat:@"%ld", (long)context.source];
    MGPendingRepostFeedback = @{
        @"title" : MGL(@"GENERAL_REPOST_TAPPED_TOAST"),
        @"iconResource" : @"ig_icon_reshare_outline_24",
        @"source" : sourceValue
    };
}

NSDictionary<NSString *, NSString *> *MGConsumePendingRepostFeedback(MGActionButtonSource source) {
    NSString *expectedSource = [NSString stringWithFormat:@"%ld", (long)source];
    if (![MGPendingRepostFeedback[@"source"] isEqualToString:expectedSource])
        return nil;

    NSDictionary<NSString *, NSString *> *feedback = MGPendingRepostFeedback;
    MGPendingRepostFeedback = nil;
    return feedback;
}

// A cover is a separate artifact from the video it belongs to, but it shares the post's
// identity — and without any identity, `MGDuplicateKey` has nothing to hash, so
// duplicate detection waves every cover save through no matter how often the same one was
// already downloaded. Carry the identity fields over (the media type already keeps the
// cover's key apart from the video's) and leave the measurements behind: the entry's pixel
// size and duration describe the video, not its cover.
static MGGallerySaveMetadata *MGThumbnailMetadataFromEntryMetadata(MGGallerySaveMetadata *meta) {
    MGGallerySaveMetadata *thumbnailMeta = [[MGGallerySaveMetadata alloc] init];
    thumbnailMeta.source = (int16_t)MGGallerySourceThumbnail;
    thumbnailMeta.sourceUsername = meta.sourceUsername;
    thumbnailMeta.sourceUserPK = meta.sourceUserPK;
    thumbnailMeta.sourceProfileURLString = meta.sourceProfileURLString;
    thumbnailMeta.sourceMediaPK = meta.sourceMediaPK;
    thumbnailMeta.sourceMediaCode = meta.sourceMediaCode;
    // Keeps any `img_index` the carousel slide added, so two slides' covers stay distinct.
    thumbnailMeta.sourceMediaURLString = meta.sourceMediaURLString;
    thumbnailMeta.importPostedDate = meta.importPostedDate;
    thumbnailMeta.sourceFullName = meta.sourceFullName;
    return thumbnailMeta;
}

static void MGShowExtractedVideoCover(NSURL *videoURL, MGGallerySaveMetadata *metadata, MGActionButtonContext *context) {
    if (!videoURL) {
        MGNotify(kMGNotificationViewThumbnail, MGL(@"ACTION_BUTTON_COVER_UNAVAILABLE_TOAST"), nil, @"error_filled", MGNotificationToneError);
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
        AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
        generator.appliesPreferredTrackTransform = YES;
        generator.maximumSize = CGSizeMake(2160, 2160);

        NSError *error = nil;
        CGImageRef imageRef = [generator copyCGImageAtTime:CMTimeMakeWithSeconds(0.0, 600) actualTime:NULL error:&error];
        if (!imageRef) {
            dispatch_async(dispatch_get_main_queue(), ^{
                MGNotify(kMGNotificationViewThumbnail, MGL(@"ACTION_BUTTON_COVER_UNAVAILABLE_TOAST"), error.localizedDescription ?: @"", @"error_filled", MGNotificationToneError);
            });
            return;
        }

        UIImage *image = [UIImage imageWithCGImage:imageRef];
        CGImageRelease(imageRef);

        dispatch_async(dispatch_get_main_queue(), ^{
            [MGFullScreenMediaPlayer showImage:image
                                       metadata:metadata
                                 playbackSource:MGPlaybackSourceForActionSource(context.source)
                                     sourceView:context.view
                                     controller:context.controller
                                  pausePlayback:MGPausePlaybackBlockForContext(context)
                                 resumePlayback:MGResumePlaybackBlockForContext(context)];
        });
    });
}

static void MGPerformBatchDownloadWithQualityPrompt(NSArray<MGResolvedMediaEntry *> *selectedEntries,
                                                      MGActionButtonSource source,
                                                      NSString *username,
                                                      id media,
                                                      MGDownloadDestination destination,
                                                      NSString *identifier,
                                                      UIViewController *presenter,
                                                      UIView *anchorView,
                                                      MGDownloadSourceSurface surface) {
    if (selectedEntries.count == 0)
        return;

    BOOL copiesLinks = [identifier isEqualToString:kMGActionDownloadAllLinks];
    void (^performBatchDownloadWithQuality)(NSString *) = ^(NSString *qualityOverride) {
        void (^startDownload)(void) = ^{
            if (copiesLinks) {
                [[MGNotificationCenter shared] dismissTransientProgressPill];
                NSArray<NSString *> *links = MGBulkDownloadLinksFromEntries(selectedEntries, media, qualityOverride);
                if (links.count == 0) {
                    MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_LINKS_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
                    return;
                }
                [UIPasteboard generalPasteboard].string = [links componentsJoinedByString:@"\n"];
                MGNotify(identifier, MGCopiedDownloadURLTitleForSource(source, links.count > 1), links.count > 1 ? MGLP(@"COMMON_ITEM_COUNT", (NSInteger)links.count) : nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
                return;
            }
            NSArray<MGDownloadItemRequest *> *bulkItems = MGBulkDownloadItemsFromEntries(selectedEntries, source, username, media, qualityOverride, destination);
            [MGDownloadHelpers performBulkDownloadIdentifier:identifier
                                                         items:bulkItems
                                                     presenter:presenter
                                                    anchorView:anchorView
                                                 sourceSurface:surface];
        };

        NSString *effectiveQuality = qualityOverride.length > 0 ? qualityOverride : [MGUtils getStringPref:@"downloads_photo_quality"];
        // Without a presenter to ask, a link resolves Always Ask to Max.
        if (copiesLinks && [effectiveQuality isEqualToString:@"always_ask"])
            effectiveQuality = @"max";
        if ([effectiveQuality isEqualToString:@"max"] && [MGUtils getBoolPref:@"downloads_fetch_4k_images"]) {
            NSString *topPK = MGMediaPKForMediaObject(media);
            if (topPK.length > 0 && ![MGMediaQualityManager hasWebPhotoCandidatesFetchedForPK:topPK]) {
                // Cancelling drops the download that was waiting on the fetch;
                // the candidates are still cached for the next attempt.
                __block BOOL cancelled = NO;
                if (MGNotificationIsEnabled(identifier)) {
                    [[MGNotificationCenter shared] beginTransientProgressWithTitle:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_FETCHING_4K_CANDIDATES_TEXT")
                                                                           onCancel:^{
                                                                               cancelled = YES;
                                                                               [[MGNotificationCenter shared] dismissTransientProgressPill];
                                                                           }];
                }
                [MGInstagramAPI fetchWebMediaInfoForPK:topPK completion:^(NSDictionary *response, NSError *error) {
                    [MGMediaQualityManager markWebPhotoCandidatesFetchedForPK:topPK];
                    if (response) {
                        [MGMediaQualityManager cacheWebCandidatesFromResponse:response];
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (!cancelled)
                            startDownload();
                    });
                }];
                return;
            }
        }

        startDownload();
    };

    NSString *photoQuality = [MGUtils getStringPref:@"downloads_photo_quality"] ?: @"high";
    if ([photoQuality isEqualToString:@"always_ask"] && presenter) {
        BOOL can4K = [MGUtils getBoolPref:@"downloads_fetch_4k_images"];
        NSMutableArray<MGIGAlertAction *> *actions = [NSMutableArray array];
        if (can4K) {
            [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_MAX") style:MGIGAlertActionStyleDefault handler:^{
                performBatchDownloadWithQuality(@"max");
            }]];
        }
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_HIGH") style:MGIGAlertActionStyleDefault handler:^{
            performBatchDownloadWithQuality(@"high");
        }]];
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_MEDIUM") style:MGIGAlertActionStyleDefault handler:^{
            performBatchDownloadWithQuality(@"medium");
        }]];
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_LOW") style:MGIGAlertActionStyleDefault handler:^{
            performBatchDownloadWithQuality(@"low");
        }]];
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL") style:MGIGAlertActionStyleCancel handler:nil]];

        [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                             title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_BATCH_DOWNLOAD_QUALITY_TEXT")
                                                           message:[NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_SELECT_QUALITY_VALUE_ITEMS_FORMAT"), (unsigned long)selectedEntries.count]
                                                           actions:actions];
        return;
    }

    performBatchDownloadWithQuality(nil);
}

static BOOL MGExecuteBulkChildAction(NSString *identifier,
                                      MGActionButtonContext *context,
                                      NSArray<MGResolvedMediaEntry *> *entries,
                                      NSString *username,
                                      id media) {
    NSArray<MGResolvedMediaEntry *> *downloadableEntries = MGDownloadableEntries(entries);
    if (downloadableEntries.count < 2) {
        MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_BULK_MEDIA_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    UIViewController *presenter = MGActionContextPresenter(context);
    UIView *anchorView = MGActionContextAnchorView(context);
    MGDownloadSourceSurface surface = [MGDownloadHelpers sourceSurfaceForActionButtonSource:context.source];
    MGDownloadDestination destination = [identifier isEqualToString:kMGActionDownloadAllGallery] ? MGDownloadDestinationGallery : MGDownloadDestinationPhotos;

    MGPerformBatchDownloadWithQualityPrompt(downloadableEntries, context.source, username, media, destination, identifier, presenter, anchorView, surface);
    return YES;
}

BOOL MGPerformBulkDownloadForMediaObjects(NSArray *mediaObjects,
                                           MGActionButtonSource source,
                                           NSString *username,
                                           id parentMedia,
                                           NSString *identifier,
                                           UIViewController *presenter,
                                           UIView *anchorView,
                                           MGDownloadSourceSurface surface) {
    if (mediaObjects.count == 0)
        return NO;
    // All or nothing: a batch that mixed this path with the caller's own would
    // apply two different quality rules to one download.
    NSMutableArray<MGResolvedMediaEntry *> *entries = [NSMutableArray arrayWithCapacity:mediaObjects.count];
    for (id mediaObject in mediaObjects) {
        MGResolvedMediaEntry *entry = MGEntryFromMediaObject(mediaObject);
        if (!entry || (!entry.photoURL && !entry.videoURL))
            return NO;
        [entries addObject:entry];
    }
    MGDownloadDestination destination = [identifier isEqualToString:kMGActionDownloadAllGallery] ? MGDownloadDestinationGallery : MGDownloadDestinationPhotos;
    MGPerformBatchDownloadWithQualityPrompt(entries, source, username, parentMedia, destination, identifier, presenter, anchorView, surface);
    return YES;
}

static BOOL MGExecuteCommonAction(NSString *identifier,
                                   MGActionButtonContext *context,
                                   MGResolvedMediaEntry *currentEntry,
                                   NSArray<MGResolvedMediaEntry *> *entries,
                                   NSInteger resolvedIndex,
                                   NSString *username,
                                   MGGallerySaveMetadata *meta,
                                   id media) {
    NSURL *currentURL = currentEntry.videoURL ?: currentEntry.photoURL;
    BOOL isVideo = (currentEntry.videoURL != nil);
    BOOL shouldNotify = MGNotificationIsEnabled(identifier);

    if ([identifier isEqualToString:kMGActionDownloadAll]) {
        return YES;
    }
    if (MGIsBulkChildActionIdentifier(identifier)) {
        return MGExecuteBulkChildAction(identifier, context, entries, username, media);
    }

    // Master audio-downloads toggle — guards here too in case a cached (stale) menu
    // still exposes an audio action after the toggle was turned off.
    if (([identifier isEqualToString:kMGActionDownloadAudio] ||
         [identifier isEqualToString:kMGActionDownloadAudioShare] ||
         [identifier isEqualToString:kMGActionDownloadAudioGallery] ||
         [identifier isEqualToString:kMGActionPlayAudio] ||
         [identifier isEqualToString:kMGActionCopyAudioURL]) &&
        ![MGUtils getBoolPref:@"downloads_audio_enabled"]) {
        return YES;
    }

    if ([identifier isEqualToString:kMGActionDownloadAudio] ||
        [identifier isEqualToString:kMGActionDownloadAudioShare] ||
        [identifier isEqualToString:kMGActionDownloadAudioGallery]) {
        id audioMedia = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                : media;
        MGAudioItem *audioItem = [MGAudioDownloadCoordinator audioItemFromMediaObject:audioMedia
                                                                                 source:MGAudioSourceForActionSource(context.source)
                                                                     allowVideoFallback:YES];
        if (!audioItem && media && media != audioMedia) {
            audioItem = [MGAudioDownloadCoordinator audioItemFromMediaObject:media
                                                                       source:MGAudioSourceForActionSource(context.source)
                                                           allowVideoFallback:YES];
        }
        if (!audioItem) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_AUDIO_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }
        if (audioItem.artist.length == 0)
            audioItem.artist = username;
        if (audioItem.sourceURLString.length == 0)
            audioItem.sourceURLString = audioItem.url.absoluteString;

        MGAudioAction audioAction = MGAudioActionConvertAndShare;
        if ([identifier isEqualToString:kMGActionDownloadAudioGallery]) {
            audioAction = MGAudioActionConvertAndSaveToGallery;
        } else if ([identifier isEqualToString:kMGActionDownloadAudio]) {
            audioAction = MGAudioActionSaveToFiles;
        }
        [MGAudioDownloadCoordinator performAction:audioAction
                                              item:audioItem
                                         presenter:MGActionContextPresenter(context)
                                        sourceView:MGActionContextAnchorView(context)
                                          metadata:meta
                            notificationIdentifier:identifier
                                    playbackSource:MGPlaybackSourceForActionSource(context.source)
                                     pausePlayback:MGPausePlaybackBlockForContext(context)
                                    resumePlayback:MGResumePlaybackBlockForContext(context)];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionPlayAudio] ||
        [identifier isEqualToString:kMGActionCopyAudioURL]) {
        id audioMedia = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                : media;
        MGAudioItem *audioItem = [MGAudioDownloadCoordinator audioItemFromMediaObject:audioMedia
                                                                                 source:MGAudioSourceForActionSource(context.source)];
        if (!audioItem && media && media != audioMedia) {
            audioItem = [MGAudioDownloadCoordinator audioItemFromMediaObject:media
                                                                       source:MGAudioSourceForActionSource(context.source)];
        }
        if (!audioItem) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_AUDIO_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }
        if (audioItem.artist.length == 0)
            audioItem.artist = username;
        if (audioItem.sourceURLString.length == 0)
            audioItem.sourceURLString = audioItem.url.absoluteString;

        MGAudioAction audioAction = [identifier isEqualToString:kMGActionPlayAudio] ? MGAudioActionPlay : MGAudioActionCopyURL;
        [MGAudioDownloadCoordinator performAction:audioAction
                                              item:audioItem
                                         presenter:MGActionContextPresenter(context)
                                        sourceView:MGActionContextAnchorView(context)
                                          metadata:meta
                            notificationIdentifier:identifier
                                    playbackSource:MGPlaybackSourceForActionSource(context.source)
                                     pausePlayback:MGPausePlaybackBlockForContext(context)
                                    resumePlayback:MGResumePlaybackBlockForContext(context)];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionTrimSave]) {
        id mediaForTrim = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                  : media;
        [MGTrimEntry beginTrimAndSaveForMediaObject:mediaForTrim
                                            photoURL:currentEntry.photoURL
                                            videoURL:currentEntry.videoURL
                                            metadata:meta
                                           presenter:MGActionContextPresenter(context)];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionEditSave]) {
        id mediaForEdit = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                  : media;
        [MGPhotoEditEntry beginEditAndSaveForMediaObject:mediaForEdit
                                                 photoURL:currentEntry.photoURL
                                                 metadata:meta
                                                presenter:MGActionContextPresenter(context)];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionDownloadLibrary] ||
        [identifier isEqualToString:kMGActionDownloadShare] ||
        [identifier isEqualToString:kMGActionDownloadGallery]) {
        if (!currentURL) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_DOWNLOADABLE_MEDIA_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        MGDownloadDestination destination = MGDownloadDestinationPhotos;
        if ([identifier isEqualToString:kMGActionDownloadShare])
            destination = MGDownloadDestinationShare;
        else if ([identifier isEqualToString:kMGActionDownloadGallery])
            destination = MGDownloadDestinationGallery;

        id mediaForDownload = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                      : media;
        UIViewController *presenter = MGActionContextPresenter(context);
        UIView *anchorView = MGActionContextAnchorView(context);
        MGDownloadSourceSurface surface = [MGDownloadHelpers sourceSurfaceForActionButtonSource:context.source];
        if ([MGMediaQualityManager handleDownloadDestination:destination
                                                   identifier:identifier
                                                    presenter:presenter
                                                   sourceView:anchorView
                                                  mediaObject:mediaForDownload
                                                     photoURL:currentEntry.photoURL
                                                     videoURL:currentEntry.videoURL
                                              galleryMetadata:meta
                                                 showProgress:shouldNotify
                                                sourceSurface:surface]) {
            return YES;
        }

        [MGDownloadHelpers downloadURL:currentURL
                              extension:MGExtensionForURL(currentURL, isVideo)
                            destination:destination
                               metadata:meta
                         notificationID:identifier
                              presenter:presenter
                          sourceSurface:surface];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionCopyDownloadLink]) {
        id mediaForCopy = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                  : media;
        // Copying never adopts the "Fetching 4K candidates" pill the way a download
        // does, so it has to clear it or the pill spins forever.
        [[MGNotificationCenter shared] dismissTransientProgressPill];
        MGActionButtonSource source = context.source;
        [MGMediaQualityManager resolveDownloadLinkForMediaObject:mediaForCopy
                                                         photoURL:currentEntry.photoURL
                                                         videoURL:currentEntry.videoURL
                                                        presenter:MGActionContextPresenter(context)
                                                       sourceView:MGActionContextAnchorView(context)
                                                       completion:^(NSURL *url) {
                                                           NSURL *bestURL = url ?: MGBestDownloadURLForMediaObject(mediaForCopy);
                                                           if (!bestURL) {
                                                               MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_LINK_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
                                                               return;
                                                           }
                                                           [UIPasteboard generalPasteboard].string = bestURL.absoluteString ?: @"";
                                                           MGNotify(identifier, MGCopiedDownloadURLTitleForSource(source, NO), nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
                                                       }];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionCopyMedia]) {
        id mediaForCopy = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                  : media;
        MGDownloadSourceSurface surface = [MGDownloadHelpers sourceSurfaceForActionButtonSource:context.source];
        if ([MGMediaQualityManager handleCopyActionWithIdentifier:identifier
                                                         presenter:MGActionContextPresenter(context)
                                                        sourceView:MGActionContextAnchorView(context)
                                                       mediaObject:mediaForCopy
                                                          photoURL:currentEntry.photoURL
                                                          videoURL:currentEntry.videoURL
                                                   galleryMetadata:meta
                                                      showProgress:shouldNotify
                                                     sourceSurface:surface]) {
            return YES;
        }

        if (!currentURL && !currentEntry.photoURL) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NOTHING_COPY_TEXT"), nil, @"error_filled", MGNotificationToneForIconResource(@"error_filled"));
            return YES;
        }

        if (!isVideo) {
            NSData *imageData = currentURL ? [NSData dataWithContentsOfURL:currentURL] : nil;
            UIImage *image = imageData ? [UIImage imageWithData:imageData] : nil;
            if (image) {
                [[UIPasteboard generalPasteboard] setImage:image];
                MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_PHOTO_CLIPBOARD_TEXT"), nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
            }
            return YES;
        }

        NSData *data = [NSData dataWithContentsOfURL:currentURL];
        if (data) {
            [[UIPasteboard generalPasteboard] setData:data forPasteboardType:@"public.mpeg-4"];
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPIED_VIDEO_CLIPBOARD_TEXT"), nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
        } else {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NOTHING_COPY_TEXT"), nil, @"error_filled", MGNotificationToneForIconResource(@"error_filled"));
        }
        return YES;
    }

    if ([identifier isEqualToString:kMGActionExpand]) {
        // Filter here as well, so `playerItems` below (which skips entries with no URL)
        // stays one-to-one with `previewEntries` and the index needs no second mapping.
        NSArray<MGResolvedMediaEntry *> *previewEntries = MGDownloadableEntries(entries);
        NSArray<MGResolvedMediaEntry *> *bulkEntries = MGDownloadableEntries(MGBulkEntriesForContext(context));
        if (bulkEntries.count > previewEntries.count) {
            previewEntries = bulkEntries;
        }
        NSArray<MGMediaItem *> *playerItems = MGPlayerItemsFromEntries(previewEntries, context.source, username, media);
        if (playerItems.count == 0) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_MEDIA_EXPAND_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        NSInteger previewIndex = MGPreviewIndexForEntry(currentEntry, previewEntries,
                                                         MGResolveCurrentIndexForContext(context));
        NSInteger clampedIndex = MGClampedIndex(previewIndex, (NSInteger)playerItems.count);
        // What opens is the confirmation; only the tap is felt.
        MGNotificationTriggerHaptic(identifier, MGNotificationToneInfo);
        [MGFullScreenMediaPlayer showMediaItems:playerItems
                                 startingAtIndex:clampedIndex
                                        metadata:meta
                                  playbackSource:MGPlaybackSourceForActionSource(context.source)
                                      sourceView:context.view
                                      controller:context.controller
                                   pausePlayback:MGPausePlaybackBlockForContext(context)
                                  resumePlayback:MGResumePlaybackBlockForContext(context)];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionViewThumbnail]) {
        BOOL isVideo = currentEntry.videoURL != nil;
        if (isVideo && context.source == MGActionButtonSourceStories && currentEntry.photoURL) {
            isVideo = ![currentEntry.videoURL isEqual:currentEntry.photoURL];
        }
        if (!isVideo) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_THUMBNAIL_ONLY_AVAILABLE_VIDEOS_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        MGGallerySaveMetadata *thumbnailMeta = MGThumbnailMetadataFromEntryMetadata(meta);
        id mediaForThumbnail = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                       : media;
        NSURL *coverURL = MGCoverURLForMediaObject(mediaForThumbnail);
        if (coverURL) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSData *data = [NSData dataWithContentsOfURL:coverURL];
                UIImage *image = data ? [UIImage imageWithData:data] : nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (image) {
                        [MGFullScreenMediaPlayer showImage:image
                                                   metadata:thumbnailMeta
                                             playbackSource:MGPlaybackSourceForActionSource(context.source)
                                                 sourceView:context.view
                                                 controller:context.controller
                                              pausePlayback:MGPausePlaybackBlockForContext(context)
                                             resumePlayback:MGResumePlaybackBlockForContext(context)];
                    } else {
                        MGShowExtractedVideoCover(currentEntry.videoURL, thumbnailMeta, context);
                    }
                });
            });
        } else {
            MGShowExtractedVideoCover(currentEntry.videoURL, thumbnailMeta, context);
        }
        MGNotificationTriggerHaptic(identifier, MGNotificationToneInfo);
        return YES;
    }

    if ([identifier isEqualToString:kMGActionCopyCaption]) {
        NSString *caption = context.captionResolver ? context.captionResolver(context, media, entries, resolvedIndex) : nil;
        if (caption.length == 0) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_CAPTION_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        [UIPasteboard generalPasteboard].string = caption;
        MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_CAPTION_COPIED_TEXT"), nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
        return YES;
    }

    if ([identifier isEqualToString:kMGActionCopyLink]) {
        // Instagram hides its own share button on some stories (Close Friends, for
        // one), but the web link still opens for anyone allowed to see the story.
        // This is the link a Gallery save stores: the story permalink, or the
        // highlight link when the story is being viewed from a highlight.
        NSString *linkString = meta.sourceMediaURLString;
        NSURL *link = linkString.length > 0 ? [NSURL URLWithString:linkString] : nil;
        if (!link) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_LINK_AVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        [UIPasteboard generalPasteboard].string = link.absoluteString;
        MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STORY_LINK_COPIED_TEXT"), nil, @"copy_filled", MGNotificationToneForIconResource(@"copy_filled"));
        return YES;
    }

    if ([identifier isEqualToString:kMGActionOpenTopicSettings]) {
        NSString *settingsTitle = MGResolvedSettingsTitleForContext(context);
        if (settingsTitle.length == 0) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_SETTINGS_UNAVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }

        MGNotificationTriggerHaptic(identifier, MGNotificationToneInfo);
        [MGUtils showSettingsForTopicTitle:settingsTitle];
        return YES;
    }

    if ([identifier isEqualToString:kMGActionRepost]) {
        if (context.repostHandler) {
            MGArmPendingRepostFeedback(context);
        }
        BOOL handled = context.repostHandler ? context.repostHandler(context) : NO;
        if (!handled) {
            MGConsumePendingRepostFeedback(context.source);
        }
        if (!handled) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_REPOST_UNAVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
        }
        return YES;
    }

    return NO;
}

static BOOL MGExecuteToggleStoryAutoSaveUserRuleAction(MGActionButtonContext *context) {
    MGStoryContext *storyContext = MGStoryContextForActionButtonContext(context);
    NSString *title = MGStoryAutoSaveCurrentUserConfirmationTitle(storyContext);
    NSString *message = MGStoryAutoSaveCurrentUserConfirmationMessage(storyContext);
    if (title.length == 0 || message.length == 0) {
        MGNotify(kMGNotificationStoryAutoSaveUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    [MGUtils
        showConfirmation:^{
            NSString *notificationTitle = nil;
            NSString *notificationSubtitle = nil;
            if (!MGStoryToggleAutoSaveCurrentUser(storyContext, &notificationTitle, &notificationSubtitle)) {
                MGNotify(kMGNotificationStoryAutoSaveUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
                return;
            }
            MGNotify(kMGNotificationStoryAutoSaveUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
            [storyContext.overlayView setNeedsLayout];
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteToggleDirectAutoSaveThreadRuleAction(MGActionButtonContext *context) {
    MGDirectPresentAutoSaveThreadRuleToggle(MGDirectThreadContextFromSource(context.controller));
    return YES;
}

/// The media PK of the Instant currently on screen, read straight off the resolved snap.
/// Deliberately a PK read and nothing more: this runs during menu construction.
static NSString *MGInstantsMarkSeenMediaPKForContext(MGActionButtonContext *context) {
    id media = context ? MGResolveMediaForContext(context) : nil;
    if (!media)
        return nil;
    NSString *pk = MGStringFromValue(MGObjectForSelector(media, @"sourceMediaPK"));
    if (pk.length == 0)
        pk = MGStringFromValue(MGObjectForSelector(media, @"pk"));
    return pk;
}

/// Releases one held Instant: stops keeping it unseen and marks it seen for real.
static BOOL MGExecuteInstantsMarkSeenAction(MGActionButtonContext *context) {
    NSString *pk = MGInstantsMarkSeenMediaPKForContext(context);
    if (pk.length == 0) {
        MGNotify(kMGNotificationInstantsMarkSeen,
                  MGL(@"INSTANTS_MARK_SEEN_FAILED_TOAST"), nil, @"error_filled",
                  MGNotificationToneError);
        return YES;
    }
    MGInstantsManualSeenMarkMediaPK(pk);
    MGNotify(kMGNotificationInstantsMarkSeen,
              MGL(@"INSTANTS_MARK_SEEN_DONE_TOAST"), nil, @"circle_check_filled",
              MGNotificationToneSuccess);
    // The release above is written synchronously, so the viewer can move on straight away.
    if ([MGUtils getBoolPref:@"instants_advance_on_manual_seen"])
        MGInstantsAdvanceViewer(context.view);
    return YES;
}

static BOOL MGExecuteToggleInstantsAutoSaveUserRuleAction(MGActionButtonContext *context) {
    NSString *username = MGInstantsAutoSaveUsernameForContext(context);
    NSString *title = MGInstantsAutoSaveConfirmationTitleForUsername(username);
    NSString *message = MGInstantsAutoSaveConfirmationMessageForUsername(username);
    if (title.length == 0 || message.length == 0) {
        MGNotify(kMGNotificationInstantsAutoSaveUserRule, MGL(@"INSTANTS_AUTO_SAVE_AUTHOR_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    __weak UIView *weakView = context.view;
    [MGUtils
        showConfirmation:^{
            NSString *notificationTitle = nil;
            NSString *notificationSubtitle = nil;
            if (!MGInstantsToggleAutoSaveForUsername(username, &notificationTitle, &notificationSubtitle)) {
                MGNotify(kMGNotificationInstantsAutoSaveUserRule, MGL(@"INSTANTS_AUTO_SAVE_AUTHOR_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
                return;
            }
            MGNotify(kMGNotificationInstantsAutoSaveUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
            UIView *view = weakView;
            if (!view)
                return;

            // Catch the instant that's still on screen rather than making the user
            // tap forward for the rule to take effect.
            MGInstantsAutoSaveConsiderCurrentSnapInView(view);

            // The Instants button builds its menu once per button lifecycle and is
            // never reconfigured from layout (unlike the story overlay, which a
            // setNeedsLayout would be enough for), so the action's title would keep
            // reading the pre-toggle state until the viewer is closed. Rebuild it
            // here, which is safe: the menu is already dismissed by the time an
            // action executes, so this cannot fight the iOS 26 menu morph.
            if ([view isKindOfClass:[UIButton class]])
                MGConfigureActionButton((UIButton *)view, context);
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteToggleInstantsManualSeenUserRuleAction(MGActionButtonContext *context) {
    NSString *username = MGInstantsAutoSaveUsernameForContext(context);
    NSString *title = MGInstantsManualSeenActionTitleForUsername(username);
    NSString *message = MGInstantsManualSeenConfirmationMessageForUsername(username);
    if (title.length == 0 || message.length == 0) {
        MGNotify(kMGNotificationInstantsMarkSeen, MGL(@"INSTANTS_AUTO_SAVE_AUTHOR_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    __weak UIView *weakView = context.view;
    [MGUtils
        showConfirmation:^{
            MGInstantsToggleManualSeenForUsername(username, ^(BOOL ok, NSString *notificationTitle, NSString *notificationSubtitle) {
                if (!ok) {
                    MGNotify(kMGNotificationInstantsMarkSeen, MGL(@"INSTANTS_AUTO_SAVE_AUTHOR_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
                    return;
                }
                MGNotify(kMGNotificationInstantsMarkSeen, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
                UIView *view = weakView;
                if (!view)
                    return;
                // The eye button follows the on-screen author, so re-decide it now rather
                // than on the next tap.
                MGInstantsManualSeenDisplayedSnapMayHaveChanged(view, NO);
                // Same reason as the auto-save toggle: the Instants menu is built once per
                // button lifecycle, so its title only updates if rebuilt here.
                if ([view isKindOfClass:[UIButton class]])
                    MGConfigureActionButton((UIButton *)view, context);
            });
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteToggleStorySeenUserRuleAction(MGActionButtonContext *context) {
    MGStoryContext *storyContext = MGStoryContextForActionButtonContext(context);
    NSString *title = MGStoryCurrentUserRuleConfirmationTitle(storyContext);
    NSString *message = MGStoryCurrentUserRuleConfirmationMessage(storyContext);
    if (title.length == 0 || message.length == 0) {
        MGNotify(kMGNotificationStorySeenUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    [MGUtils
        showConfirmation:^{
            NSString *notificationTitle = nil;
            NSString *notificationSubtitle = nil;
            if (!MGStoryToggleCurrentUserRule(storyContext, &notificationTitle, &notificationSubtitle)) {
                MGNotify(kMGNotificationStorySeenUserRule, MGL(@"STORIES_STORY_SEEN_BUTTONS_STORY_USER_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
                return;
            }
            MGNotify(kMGNotificationStorySeenUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
            [storyContext.overlayView setNeedsLayout];
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteToggleProfileStorySeenUserRuleAction(MGActionButtonContext *context) {
    id user = MGResolveMediaForContext(context);
    NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
    NSString *username = user ? MGProfileUsername(user) : nil;
    NSString *fullName = user ? MGProfileFullName(user) : nil;
    NSString *profilePicUrl = user ? mgDirectUserResolverProfilePicURLStringFromUser(user) : nil;
    if (pk.length == 0 || username.length == 0) {
        MGNotify(kMGNotificationProfileStorySeenUserRule, MGL(@"MESSAGES_ACTIVITY_USER_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    BOOL manualSeenEnabled = MGStoryManualSeenEnabled();
    BOOL listed = MGStoryManualSeenListContainsUser(pk, manualSeenEnabled);
    BOOL applies = manualSeenEnabled ? !listed : listed;

    NSString *title = applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_SEEN_TEXT") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_SEEN_TEXT");
    NSString *message = applies
                            ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_STORIES_VALUE_SEEN_FORMAT"), username]
                            : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_STORIES_VALUE_SEEN_FORMAT"), username];

    [MGUtils
        showConfirmation:^{
            MGStoryToggleUserRuleForPK(pk, username, fullName, profilePicUrl);
            NSString *notificationTitle = applies
                                              ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_STORIES_SEEN_ON_FORMAT"), username]
                                              : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_STORIES_SEEN_OFF_FORMAT"), username];
            MGNotify(kMGNotificationProfileStorySeenUserRule, notificationTitle, nil, @"circle_check_filled", MGNotificationToneSuccess);
            [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteToggleProfileMessagesSeenUserRuleAction(MGActionButtonContext *context) {
    id user = MGResolveMediaForContext(context);
    NSString *pk = user ? [MGUtils pkFromIGUser:user] : nil;
    NSString *username = user ? MGProfileUsername(user) : nil;
    NSString *fullName = user ? MGProfileFullName(user) : nil;
    NSString *profilePicUrl = user ? mgDirectUserResolverProfilePicURLStringFromUser(user) : nil;
    if (pk.length == 0 || username.length == 0) {
        MGNotify(kMGNotificationProfileMessagesSeenUserRule, MGL(@"MESSAGES_ACTIVITY_USER_NOT_FOUND_TOAST"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
    NSDictionary *existingEntry = MGDirectManualSeenThreadEntryForUserPK(pk, manualSeenEnabled);
    BOOL listed = (existingEntry != nil);
    BOOL applies = manualSeenEnabled ? !listed : listed;

    NSString *title = applies ? MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_MESSAGES_SEEN_MESSAGE") : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_MESSAGES_SEEN_MESSAGE");
    NSString *message = applies
                            ? [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_START_MARKING_MESSAGES_VALUE_SEEN_MESSAGE"), (fullName.length > 0 ? fullName : [@"@" stringByAppendingString:username])]
                            : [NSString stringWithFormat:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STOP_MARKING_MESSAGES_VALUE_SEEN_MESSAGE"), (fullName.length > 0 ? fullName : [@"@" stringByAppendingString:username])];
    [MGUtils
        showConfirmation:^{
            if (listed) {
                NSString *threadId = existingEntry[@"threadId"];
                MGDirectRemoveManualSeenThreadId(threadId, manualSeenEnabled);
                NSString *notificationTitle = [NSString stringWithFormat:MGL(@"ACTION_BUTTON_MESSAGES_SEEN_OFF_FORMAT"), (fullName.length > 0 ? fullName : [@"@" stringByAppendingString:username])];
                NSString *notificationSubtitle = MGDirectManualSeenListTitle(manualSeenEnabled);
                MGNotify(kMGNotificationProfileMessagesSeenUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
                [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
            } else {
                NSString *encodedRecipients = [[NSString stringWithFormat:@"[%@]", pk] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
                [MGInstagramAPI sendRequestWithMethod:@"GET"
                                                  path:[NSString stringWithFormat:@"direct_v2/threads/get_by_participants/?recipient_users=%@", encodedRecipients]
                                                  body:nil
                                            completion:^(NSDictionary *threadResponse, NSError *threadError) {
                                                NSDictionary *thread = threadResponse[@"thread"];
                                                NSString *threadId = MGStringFromValue(thread[@"thread_id"] ?: thread[@"threadId"]);
                                                if (threadId.length == 0 || threadError) {
                                                    dispatch_async(dispatch_get_main_queue(), ^{
                                                        MGNotify(kMGNotificationProfileMessagesSeenUserRule, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_CHAT_THREAD_FOUND_TEXT"), MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_MAKE_ACTIVE_CHAT_USER_TEXT"), @"error_filled", MGNotificationToneError);
                                                    });
                                                    return;
                                                }
                                                dispatch_async(dispatch_get_main_queue(), ^{
                                                    NSMutableDictionary *usersEntry = [@{
                                                        @"pk" : pk,
                                                        @"username" : username,
                                                        @"fullName" : fullName ?: @"",
                                                    } mutableCopy];
                                                    if (profilePicUrl.length > 0)
                                                        usersEntry[@"profilePicUrl"] = profilePicUrl;

                                                    MGDirectAddOrUpdateManualSeenThreadEntry(@{@"threadId" : threadId,
                                                                                                @"threadName" : fullName.length > 0 ? fullName : username,
                                                                                                @"isGroup" : @(NO),
                                                                                                @"users" : @[ usersEntry.copy ],
                                                    },
                                                                                              manualSeenEnabled);

                                                    NSString *notificationTitle = [NSString stringWithFormat:MGL(@"ACTION_BUTTON_MESSAGES_SEEN_ON_FORMAT"), (fullName.length > 0 ? fullName : [@"@" stringByAppendingString:username])];
                                                    NSString *notificationSubtitle = MGDirectManualSeenListTitle(manualSeenEnabled);
                                                    MGNotify(kMGNotificationProfileMessagesSeenUserRule, notificationTitle, notificationSubtitle, @"circle_check_filled", MGNotificationToneSuccess);
                                                    [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
                                                });
                                            }];
            }
        }
                   title:title
                 message:message];
    return YES;
}

static BOOL MGExecuteStoryMentionsSheetAction(MGActionButtonContext *context) {
    if (context.source != MGActionButtonSourceStories || !context.view) {
        MGNotify(kMGNotificationStoryMentionsSheet, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_STORY_MENTIONS_UNAVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    id media = MGResolveMediaForContext(context);
    if (!MGStoryMediaHasMentions(media)) {
        MGNotify(kMGNotificationStoryMentionsSheet, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NO_MENTIONS_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return YES;
    }

    MGPresentStoryMentionsSheet(context.view);
    return YES;
}

BOOL MGActionShowsCandidateFetchPill(NSString *identifier) {
    return [identifier isEqualToString:kMGActionEditSave] || MGNotificationIsEnabled(identifier);
}

// Actions whose photo source is chosen by the photo quality preference, so they
// wait on the 4K candidate fetch before resolving.
static BOOL MGActionUsesPhotoQuality(NSString *identifier) {
    return [identifier isEqualToString:kMGActionDownloadLibrary] ||
           [identifier isEqualToString:kMGActionEditSave] ||
           [identifier isEqualToString:kMGActionDownloadShare] ||
           [identifier isEqualToString:kMGActionDownloadGallery] ||
           [identifier isEqualToString:kMGActionCopyDownloadLink] ||
           [identifier isEqualToString:kMGActionDownloadAllLibrary] ||
           [identifier isEqualToString:kMGActionDownloadAllShare] ||
           [identifier isEqualToString:kMGActionDownloadAllGallery] ||
           [identifier isEqualToString:kMGActionDownloadAllClipboard] ||
           [identifier isEqualToString:kMGActionDownloadAllLinks];
}

BOOL MGExecuteActionIdentifier(NSString *identifier, MGActionButtonContext *context, BOOL isDefaultTap) {
    if (identifier.length == 0 || !context)
        return NO;

    // The Instants menu is built once and reused while the snap under it changes,
    // so the configure-time check cannot see whose Instant is on screen when an
    // action runs. Check the author again here.
    if (context.source == MGActionButtonSourceInstants && MGIsProtectedUsername(MGInstantsAutoSaveUsernameForContext(context)))
        return NO;

    if ([identifier isEqualToString:kMGActionToggleStorySeenUserRule]) {
        return MGExecuteToggleStorySeenUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleDirectAutoSaveThreadRule]) {
        return MGExecuteToggleDirectAutoSaveThreadRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsAutoSaveUserRule]) {
        return MGExecuteToggleInstantsAutoSaveUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionInstantsMarkSeen]) {
        return MGExecuteInstantsMarkSeenAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleInstantsManualSeenUserRule]) {
        return MGExecuteToggleInstantsManualSeenUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleStoryAutoSaveUserRule]) {
        return MGExecuteToggleStoryAutoSaveUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleProfileStorySeenUserRule]) {
        return MGExecuteToggleProfileStorySeenUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionToggleProfileMessagesSeenUserRule]) {
        return MGExecuteToggleProfileMessagesSeenUserRuleAction(context);
    }
    if ([identifier isEqualToString:kMGActionStoryMentionsSheet]) {
        return MGExecuteStoryMentionsSheetAction(context);
    }
    if (context.source == MGActionButtonSourceProfile && MGIsProfileCopyActionIdentifier(identifier)) {
        return MGExecuteProfileCopyAction(identifier, context);
    }
    if ([identifier isEqualToString:kMGActionOpenTopicSettings]) {
        NSString *settingsTitle = MGResolvedSettingsTitleForContext(context);
        if (settingsTitle.length == 0) {
            MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_SETTINGS_UNAVAILABLE_TEXT"), nil, @"error_filled", MGNotificationToneError);
            return YES;
        }
        MGNotificationTriggerHaptic(identifier, MGNotificationToneInfo);
        [MGUtils showSettingsForTopicTitle:settingsTitle];
        return YES;
    }
    if (context.source == MGActionButtonSourceDirect && [identifier isEqualToString:kMGActionDeletedMessagesLog]) {
        [MGDeletedMessagesViewController presentFromViewController:MGActionContextPresenter(context)];
        return YES;
    }

    id media = MGResolveMediaForContext(context);

    BOOL isVideo = [MGMediaQualityManager mediaObjectIsVideo:media];
    NSString *photoQuality = [MGUtils getStringPref:@"downloads_photo_quality"] ?: @"high";
    BOOL isBulkAction = MGIsBulkChildActionIdentifier(identifier);
    // The profile button acts on an IGUser: its pk is a user id, which the web media
    // endpoint can't resolve, and a profile picture has no 4K candidates anyway.
    BOOL shouldFetch4K = [MGUtils getBoolPref:@"downloads_fetch_4k_images"] &&
                         context.source != MGActionButtonSourceProfile &&
                         !isVideo && 
                         ([photoQuality isEqualToString:@"max"] || ([photoQuality isEqualToString:@"always_ask"] && !isBulkAction));

    if (MGActionUsesPhotoQuality(identifier) && shouldFetch4K) {
        NSString *topPK = MGMediaPKForMediaObject(media);
        if (topPK.length > 0 && ![MGMediaQualityManager hasWebPhotoCandidatesFetchedForPK:topPK]) {
            BOOL pausedPlayback = isDefaultTap && !MGActionIdentifierOpensPreview(identifier);
            if (pausedPlayback) {
                MGPausePlaybackForPreviewContext(context);
            }
            // Cancelling drops the action that was waiting on the fetch; the
            // candidates are still cached for the next attempt.
            __block BOOL cancelled = NO;
            if (MGActionShowsCandidateFetchPill(identifier)) {
                [[MGNotificationCenter shared] beginTransientProgressWithTitle:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_FETCHING_4K_CANDIDATES_TEXT")
                                                                       onCancel:^{
                                                                           cancelled = YES;
                                                                           [[MGNotificationCenter shared] dismissTransientProgressPill];
                                                                           if (pausedPlayback)
                                                                               MGResumePlaybackForPreviewContext(context);
                                                                       }];
            }
            [MGInstagramAPI fetchWebMediaInfoForPK:topPK completion:^(NSDictionary *response, NSError *error) {
                [MGMediaQualityManager markWebPhotoCandidatesFetchedForPK:topPK];
                if (response) {
                    [MGMediaQualityManager cacheWebCandidatesFromResponse:response];
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!cancelled)
                        MGExecuteActionIdentifier(identifier, context, isDefaultTap);
                });
            }];
            return YES;
        }
    }

    NSArray<MGResolvedMediaEntry *> *entries = MGEntriesFromMedia(media);
    if (MGIsBulkChildActionIdentifier(identifier)) {
        id bulkMedia = MGResolveBulkMediaForContext(context);
        NSArray<MGResolvedMediaEntry *> *bulkEntries = MGDownloadableEntries(MGBulkEntriesForContext(context));
        if (bulkEntries.count > 0) {
            media = bulkMedia ?: media;
            entries = bulkEntries;
        }
    }
    if (entries.count == 0) {
        [[MGNotificationCenter shared] dismissTransientProgressPill];
        MGNotify(identifier, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_MEDIA_NOT_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return NO;
    }

    NSInteger resolvedIndex = MGClampedIndex(MGResolveCurrentIndexForContext(context), (NSInteger)entries.count);
    MGResolvedMediaEntry *currentEntry = entries[resolvedIndex];
    id metadataObject = currentEntry.metadataObject ?: currentEntry.mediaObject ?
                                                                                : media;

    NSString *username = (context.source == MGActionButtonSourceDirect)
                             ? MGDirectUsernameFromController(context.controller)
                             : MGUsernameFromMediaObject(media);
    if (context.source == MGActionButtonSourceInstants) {
        NSString *explicitUsername = MGUsernameForEntry(currentEntry, nil);
        if (explicitUsername.length > 0) {
            username = explicitUsername;
        }
    }
    if (username.length == 0)
        username = MGUsernameFromMediaObject(metadataObject);
    if (username.length == 0) {
        for (MGResolvedMediaEntry *entry in entries) {
            username = MGUsernameFromMediaObject(entry.metadataObject ?: entry.mediaObject);
            if (username.length > 0)
                break;
        }
    }
    if (context.source == MGActionButtonSourceDirect && username.length > 0) {
        NSString *sessionUsername = MGSessionUsernameFromController(context.controller);
        if (sessionUsername.length > 0 && [username caseInsensitiveCompare:sessionUsername] == NSOrderedSame) {
            username = nil;
        }
    }

    MGGallerySaveMetadata *meta = MGGalleryMetadata(context.source, username, metadataObject);
    MGApplyEntryMetadata(meta, currentEntry);
    if (metadataObject != media && context.source != MGActionButtonSourceInstants) {
        [MGGalleryOriginController populateMetadata:meta fromMedia:media];
        if (entries.count > 1) {
            meta.sourceMediaURLString = [MGUtils appendImgIndex:resolvedIndex toURLString:meta.sourceMediaURLString];
        }
    }

    if (isDefaultTap && !MGActionIdentifierOpensPreview(identifier)) {
        MGPausePlaybackForPreviewContext(context);
    }

    return MGExecuteCommonAction(identifier, context, currentEntry, entries, resolvedIndex, username, meta, media);
}

static BOOL MGActionButtonLegacyDiagnosticsEnabled(MGActionButtonSource source) {
    return source == MGActionButtonSourceFeed && SYSTEM_VERSION_LESS_THAN(@"26.0");
}

UIButton *MGActionButtonWithTag(UIView *container, NSInteger tag) {
    UIView *existing = [container viewWithTag:tag];
    if ([existing isKindOfClass:[UIButton class]]) {
        return (UIButton *)existing;
    }
    [existing removeFromSuperview];

    MGActionMenuButton *button = [[MGActionMenuButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:44.0];
    button.tag = tag;
    button.adjustsImageWhenHighlighted = YES;
    button.showsMenuAsPrimaryAction = NO;
    button.clipsToBounds = NO;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    [container addSubview:button];
    if (SYSTEM_VERSION_LESS_THAN(@"26.0")) {
        MGLog(@"ActionButton", @"Created action button tag=%ld class=%@ container=%@ iOS=%@",
               (long)tag,
               NSStringFromClass(button.class),
               NSStringFromClass(container.class),
               [UIDevice currentDevice].systemVersion);
    }
    return button;
}

void MGApplyButtonStyle(UIButton *button, MGActionButtonSource source) {
    if (!button)
        return;

    button.tintColor = MGActionButtonTintForSource(source);
    button.backgroundColor = UIColor.clearColor;
    button.layer.cornerRadius = 0.0;
    button.layer.shadowColor = UIColor.clearColor.CGColor;
    button.layer.shadowOpacity = 0.0;
    button.layer.shadowRadius = 0.0;
    button.layer.shadowOffset = CGSizeZero;
    button.clipsToBounds = NO;

    BOOL isChrome = [button isKindOfClass:[MGChromeButton class]];
    if (isChrome) {
        MGChromeButton *chromeButton = (MGChromeButton *)button;
        chromeButton.iconTint = MGActionButtonTintForSource(source);
        chromeButton.bubbleColor = UIColor.clearColor;

        // Reset iconView shadow by default
        chromeButton.iconView.layer.shadowColor = UIColor.clearColor.CGColor;
        chromeButton.iconView.layer.shadowOpacity = 0.0;
        chromeButton.iconView.layer.shadowRadius = 0.0;
        chromeButton.iconView.layer.shadowOffset = CGSizeZero;
        chromeButton.iconView.layer.masksToBounds = NO;
    }

    if (source == MGActionButtonSourceReels) {
        if (isChrome) {
            MGChromeButton *chromeButton = (MGChromeButton *)button;
            chromeButton.iconView.layer.shadowColor = [UIColor blackColor].CGColor;
            chromeButton.iconView.layer.shadowOpacity = 0.24;
            chromeButton.iconView.layer.shadowRadius = 1.8;
            chromeButton.iconView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        } else {
            button.layer.cornerRadius = CGRectGetHeight(button.bounds) / 2.0;
            button.layer.shadowColor = [UIColor blackColor].CGColor;
            button.layer.shadowOpacity = 0.24;
            button.layer.shadowRadius = 1.8;
            button.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        }
    } else if (source == MGActionButtonSourceStories || source == MGActionButtonSourceDirect) {
        // Instants is deliberately absent: its viewer draws on a fully black background, so
        // a drop shadow separates the glyph from nothing and only muddies it. The reset at
        // the top of this function is the Instants style.
        if (isChrome) {
            MGChromeButton *chromeButton = (MGChromeButton *)button;
            chromeButton.iconView.layer.shadowColor = [UIColor blackColor].CGColor;
            chromeButton.iconView.layer.shadowOpacity = 0.5;
            chromeButton.iconView.layer.shadowRadius = 2.0;
            chromeButton.iconView.layer.shadowOffset = CGSizeMake(0.0, 2.0);
        } else {
            button.layer.cornerRadius = 8.0;
            button.layer.shadowColor = [UIColor blackColor].CGColor;
            button.layer.shadowOpacity = 0.5;
            button.layer.shadowRadius = 2.0;
            button.layer.shadowOffset = CGSizeMake(0.0, 2.0);
        }
    }
}

BOOL MGIsDirectVisualViewerAncestor(UIView *view) {
    static Class directViewerClass;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        directViewerClass = NSClassFromString(@"IGDirectVisualMessageViewerController");
    });
    if (!directViewerClass)
        return NO;
    UIViewController *ancestorController = MGViewControllerForAncestorView(view);
    return [ancestorController isKindOfClass:directViewerClass];
}

MGActionButtonContext *MGActionButtonContextFromButton(UIButton *button) {
    id context = objc_getAssociatedObject(button, kMGActionButtonContextAssocKey);
    return [context isKindOfClass:[MGActionButtonContext class]] ? context : nil;
}

// Builds the "Bulk" section (Download All / Copy All / Select Media) for a
// carousel, titled "<sectionTitle> • N" with N the carousel item count.
// `sectionTitle`/`sectionIconName`/`collapsible` come from the user-orderable
// Bulk section so it behaves like any other section. Resolved lazily from a
// UIDeferredMenuElement so it reflects the fully-loaded carousel at the moment
// the menu opens, not whatever was available when the button was first
// configured (which is stale on the first story of a reel, etc.). Returns an
// empty array when there is no bulk media.
static NSArray<UIMenuElement *> *MGBuildBulkMenuChildren(MGActionButtonConfiguration *configuration,
                                                          MGActionButtonContext *context,
                                                          NSString *sectionTitle,
                                                          NSString *sectionIconName,
                                                          BOOL collapsible) {
    id bulkMedia = MGResolveBulkMediaForContext(context);
    NSArray<MGResolvedMediaEntry *> *bulkEntries = MGDownloadableEntries(MGBulkEntriesForContext(context));
    if (bulkEntries.count <= 1)
        return @[];

    NSString *bulkUsername = MGResolvedBulkUsernameForContext(context, bulkEntries, bulkMedia);
    NSArray<NSString *> *configuredBulkDownloadIdentifiers = MGActionButtonConfiguredBulkDownloadActionsForSource(context.source);
    NSArray<NSString *> *configuredBulkCopyIdentifiers = MGActionButtonConfiguredBulkCopyActionsForSource(context.source);

    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    // Each bulk entry sits in its own inline group so they read as separate rows
    // divided by separator lines. Download All / Copy All carry the download / copy
    // icons (not the generic "more" icon).
    UIMenuElement *downloadAll = MGBulkActionMenuElementForContext(context, bulkEntries, bulkUsername, bulkMedia, configuredBulkDownloadIdentifiers, MGActionButtonTitleForIdentifier(kMGActionDownloadAll), kMGActionDownloadAllLibrary);
    if (downloadAll)
        [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ downloadAll ]]];
    UIMenuElement *copyAll = MGBulkActionMenuElementForContext(context, bulkEntries, bulkUsername, bulkMedia, configuredBulkCopyIdentifiers, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_COPY_TEXT"), kMGActionDownloadAllClipboard);
    if (copyAll)
        [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ copyAll ]]];

    // "Select Media" picker — destinations are the configured bulk actions, in a
    // fixed order: Save to Photos, Share, Copy, Save to Gallery, Copy URLs.
    id media = MGResolveMediaForContext(context);
    NSArray<MGResolvedMediaEntry *> *entries = MGEntriesFromMedia(media);
    NSInteger currentIndex = MGResolveCurrentIndexForContext(context);
    NSArray<NSString *> *configuredBulkIdentifiers = MGConfiguredBulkActionIdentifiersForSource(context.source);
    NSArray<NSString *> *selectMediaOrder = @[
        kMGActionDownloadAllLibrary,
        kMGActionDownloadAllShare,
        kMGActionDownloadAllClipboard,
        kMGActionDownloadAllGallery,
        kMGActionDownloadAllLinks
    ];
    NSMutableArray<MGBulkSelectionDestination *> *destinations = [NSMutableArray array];
    for (NSString *identifier in selectMediaOrder) {
        if (![configuredBulkIdentifiers containsObject:identifier])
            continue;
        if (MGIsActionVisible(context, configuration, identifier, media, entries, currentIndex)) {
            [destinations addObject:[MGBulkSelectionDestination destinationWithIdentifier:identifier
                                                                                     title:MGActionButtonTitleForIdentifier(identifier)
                                                                                  iconName:MGActionDescriptorIconName(identifier)]];
        }
    }
    if (destinations.count > 0) {
        UIAction *selectMediaAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_SELECT_MEDIA")
                                                          image:[MGAssetUtils menuIconNamed:@"circle_check"]
                                                     identifier:nil
                                                        handler:^(__unused UIAction *action) {
                                                            // Re-resolve at tap time as well, in case the carousel changed.
                                                            id tapBulkMedia = MGResolveBulkMediaForContext(context);
                                                            NSArray<MGResolvedMediaEntry *> *tapBulkEntries = MGDownloadableEntries(MGBulkEntriesForContext(context));
                                                            if (tapBulkEntries.count == 0)
                                                                return;
                                                            NSString *tapBulkUsername = MGResolvedBulkUsernameForContext(context, tapBulkEntries, tapBulkMedia);
                                                            NSMutableArray<MGBulkSelectionItem *> *selectionItems = [NSMutableArray array];
                                                            for (MGResolvedMediaEntry *entry in tapBulkEntries) {
                                                                [selectionItems addObject:[MGBulkSelectionItem itemWithThumbnailURL:entry.photoURL ?: entry.videoURL
                                                                                                                             isVideo:(entry.videoURL != nil)]];
                                                            }
                                                            [MGBulkMediaSelectionViewController presentFromViewController:MGActionContextPresenter(context)
                                                                                                                     items:selectionItems
                                                                                                              destinations:destinations
                                                                                                                completion:^(NSIndexSet *selectedIndexes, NSString *destinationIdentifier) {
                                                                                                                    NSArray<MGResolvedMediaEntry *> *selectedEntries = [tapBulkEntries objectsAtIndexes:selectedIndexes];
                                                                                                                    if (selectedEntries.count == 0)
                                                                                                                        return;
                                                                                                                    MGDownloadDestination dest = [destinationIdentifier isEqualToString:kMGActionDownloadAllGallery] ? MGDownloadDestinationGallery : MGDownloadDestinationPhotos;
                                                                                                                    UIViewController *presenter = MGActionContextPresenter(context);
                                                                                                                    UIView *anchorView = MGActionContextAnchorView(context);
                                                                                                                    MGDownloadSourceSurface surface = [MGDownloadHelpers sourceSurfaceForActionButtonSource:context.source];
                                                                                                                    MGPerformBatchDownloadWithQualityPrompt(selectedEntries, context.source, tapBulkUsername, tapBulkMedia, dest, destinationIdentifier, presenter, anchorView, surface);
                                                                                                                }];
                                                        }];
        [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ selectMediaAction ]]];
    }

    if (children.count == 0)
        return @[];
    // Present the bulk actions as their own section, styled like the other
    // collapsible sections. Title carries the carousel item count.
    NSString *baseTitle = sectionTitle.length > 0 ? sectionTitle : MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_BULK_TEXT");
    NSString *title = [NSString stringWithFormat:@"%@ • %lu", baseTitle, (unsigned long)bulkEntries.count];
    UIImage *bulkIcon = [[[MGAssetUtils menuIconNamed:(sectionIconName.length > 0 ? sectionIconName : @"carousel")] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] imageWithTintColor:[UIColor labelColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIMenuElement *section = collapsible
                                 ? MGSubmenuOrSingleElement(title, bulkIcon, children)
                                 : [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:children];
    return section ? @[ section ] : @[];
}

// The posted date shown at the top of the menu, or an empty string.
static NSString *MGActionMenuDateTitle(MGActionButtonContext *context) {
    // Profile pictures have no posted date — the media object is an IGUser. Skip the
    // lookup rather than walking a large user object to conclude nothing every time.
    if (![MGUtils getBoolPref:@"general_action_btn_show_date"] || context.source == MGActionButtonSourceProfile)
        return @"";
    id media = MGResolveMediaForContext(context);
    NSDate *postedDate = [MGUtils postedDateFromMediaObject:media];
    if (!postedDate) {
        MGLog(@"ActionButton", @"menu title has no date: source=%ld media=%@", (long)context.source,
               media ? NSStringFromClass([media class]) : @"(nil)");
        return @"";
    }
    return [MGUtils mg_formattedDateHeader:postedDate] ?: @"";
}

// Builds the ordered section menu elements from a FRESH resolve of the current
// media / carousel slide. Extracted so the feed menu can re-run it lazily at
// open time (via a UIDeferredMenuElement) — this is what makes a mixed carousel
// track the CURRENT slide: video-only actions (Trim, View Thumbnail, audio)
// reflect the visible item instead of whatever slide 0 was when the button was
// first configured. Instants does the same for the snap on screen. Other
// surfaces call it once (their menus are built eagerly, as before).
static NSArray<UIMenuElement *> *MGBuildActionMenuElements(MGActionButtonContext *context,
                                                            MGActionButtonConfiguration *configuration,
                                                            __weak UIButton *weakButton) {
    id media = MGResolveMediaForContext(context);
    NSArray<MGResolvedMediaEntry *> *entries = MGEntriesFromMedia(media);
    NSInteger currentIndex = MGResolveCurrentIndexForContext(context);
    MGResolvedMediaEntry *currentEntry = nil;
    if (entries.count > 0) {
        currentEntry = entries[MGClampedIndex(currentIndex, (NSInteger)entries.count)];
    }
    NSArray<NSString *> *visibleActions = MGVisibleActionsForContext(context, media, entries, currentIndex);

    NSMutableArray<UIMenuElement *> *menuElements = [NSMutableArray array];
    NSArray<MGActionMenuSection *> *visibleSectionsList = [configuration visibleSections];
    NSMutableDictionary<NSString *, MGActionMenuSection *> *visibleSectionsByID = [NSMutableDictionary dictionary];
    for (MGActionMenuSection *visibleSection in visibleSectionsList) {
        if (visibleSection.identifier)
            visibleSectionsByID[visibleSection.identifier] = visibleSection;
    }
    BOOL firstGroup = YES;
    for (MGActionMenuSection *orderedSection in configuration.sections) {
        if ([orderedSection.identifier isEqualToString:@"bulk"]) {
            NSString *bulkTitle = orderedSection.title;
            NSString *bulkIconName = orderedSection.iconName;
            BOOL bulkCollapsible = orderedSection.collapsible;
            UIDeferredMenuElement *bulkDeferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
                completion(MGBuildBulkMenuChildren(configuration, context, bulkTitle, bulkIconName, bulkCollapsible));
            }];
            if (!firstGroup) {
                [menuElements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[]]];
            }
            [menuElements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ bulkDeferred ]]];
            firstGroup = NO;
            continue;
        }
        MGActionMenuSection *group = visibleSectionsByID[orderedSection.identifier];
        if (!group)
            continue;
        NSString *title = group.title;
        NSArray<NSString *> *identifiers = group.actions;
        if (![identifiers isKindOfClass:[NSArray class]] || identifiers.count == 0)
            continue;

        NSMutableArray<UIMenuElement *> *groupElements = [NSMutableArray array];
        UIMenuElement *profileCopyInfoElement = nil; // divided from the rest of Copy by a separator line
        for (NSString *identifier in identifiers) {
            if (![visibleActions containsObject:identifier])
                continue;

            if (context.source == MGActionButtonSourceProfile && [identifier isEqualToString:kMGActionProfileCopyInfo]) {
                NSMutableArray<UIMenuElement *> *copyChildren = [NSMutableArray array];
                for (NSString *copyIdentifier in MGProfileConfiguredCopyInfoActions()) {
                    [copyChildren addObject:[UIAction actionWithTitle:MGActionButtonTitleForIdentifier(copyIdentifier)
                                                                image:MGActionButtonMenuIconForContext(copyIdentifier, context, 22.0)
                                                           identifier:nil
                                                              handler:^(__unused UIAction *action) {
                                                                  UIButton *strongButton = weakButton;
                                                                  if (strongButton) {
                                                                      objc_setAssociatedObject(strongButton, kMGActionButtonLastMenuActionAssocKey, copyIdentifier, OBJC_ASSOCIATION_COPY_NONATOMIC);
                                                                  }
                                                                  MGExecuteActionIdentifier(copyIdentifier, context, NO);
                                                              }]];
                }
                profileCopyInfoElement = MGSubmenuOrSingleElement(MGActionButtonDisplayTitleForContext(identifier, context, currentEntry),
                                                                   MGActionButtonMenuIconForContext(identifier, context, 22.0),
                                                                   copyChildren);
            } else {
                UIAction *menuAction = [UIAction actionWithTitle:MGActionButtonDisplayTitleForContext(identifier, context, currentEntry)
                                                           image:MGActionButtonMenuIconForContext(identifier, context, 22.0)
                                                      identifier:nil
                                                         handler:^(__unused UIAction *action) {
                                                             UIButton *strongButton = weakButton;
                                                             if (strongButton) {
                                                                 objc_setAssociatedObject(strongButton, kMGActionButtonLastMenuActionAssocKey, identifier, OBJC_ASSOCIATION_COPY_NONATOMIC);
                                                             }
                                                             MGExecuteActionIdentifier(identifier, context, NO);
                                                         }];
                [groupElements addObject:menuAction];
            }
        }

        // On profile, divide the "Copy Info" submenu from the rest of the Copy
        // section with a separator line (two inline groups).
        if (profileCopyInfoElement) {
            if (groupElements.count > 0) {
                UIMenu *restGroup = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:[groupElements copy]];
                UIMenu *infoGroup = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ profileCopyInfoElement ]];
                [groupElements removeAllObjects];
                [groupElements addObject:restGroup];
                [groupElements addObject:infoGroup];
            } else {
                [groupElements addObject:profileCopyInfoElement];
            }
        }

        if (groupElements.count == 0)
            continue;
        if (!firstGroup) {
            [menuElements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[]]];
        }
        if (group.collapsible && groupElements.count > 1) {
            UIImage *sectionImage = nil;
            if (group.iconName.length > 0) {
                sectionImage = [[[MGAssetUtils menuIconNamed:group.iconName] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] imageWithTintColor:[UIColor labelColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
            }
            UIMenu *submenu = [UIMenu menuWithTitle:title ?: @""
                                              image:sectionImage
                                         identifier:nil
                                            options:0
                                           children:groupElements];
            [menuElements addObject:[UIMenu menuWithTitle:@""
                                                    image:nil
                                               identifier:nil
                                                  options:UIMenuOptionsDisplayInline
                                                 children:@[ submenu ]]];
        } else {
            [menuElements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:groupElements]];
        }
        firstGroup = NO;
    }

    if (context.source == MGActionButtonSourceProfile) {
        UIDeferredMenuElement *deferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
            id freshMedia = MGResolveMediaForContext(context);
            completion(MGProfileInfoMenuElements(freshMedia));
        }];
        [menuElements addObject:[UIMenu menuWithTitle:@""
                                                image:nil
                                           identifier:nil
                                              options:UIMenuOptionsDisplayInline
                                             children:@[ deferred ]]];
    }

    if (menuElements.count == 0) {
        for (NSString *identifier in visibleActions) {
            [menuElements addObject:[UIAction actionWithTitle:MGActionButtonDisplayTitleForContext(identifier, context, currentEntry)
                                                        image:MGActionButtonMenuIconForContext(identifier, context, 22.0)
                                                   identifier:nil
                                                      handler:^(__unused UIAction *action) {
                                                          UIButton *strongButton = weakButton;
                                                          if (strongButton) {
                                                              objc_setAssociatedObject(strongButton, kMGActionButtonLastMenuActionAssocKey, identifier, OBJC_ASSOCIATION_COPY_NONATOMIC);
                                                          }
                                                          MGExecuteActionIdentifier(identifier, context, NO);
                                                      }]];
        }
    }

    return menuElements;
}

void MGConfigureActionButton(UIButton *button, MGActionButtonContext *context) {
    if (!button || !context)
        return;
    BOOL legacyDiagnostics = MGActionButtonLegacyDiagnosticsEnabled(context.source);
    if (legacyDiagnostics) {
        MGLog(@"ActionButton", @"Configuring feed action button class=%@ view=%@ iOS=%@",
               NSStringFromClass(button.class),
               NSStringFromClass(context.view.class),
               [UIDevice currentDevice].systemVersion);
    }

    if (!objc_getAssociatedObject(button, kMGActionButtonConfigurationObserverAssocKey)) {
        __weak UIButton *weakObservedButton = button;
        id token = [[NSNotificationCenter defaultCenter] addObserverForName:MGActionButtonConfigurationDidChangeNotification
                                                                     object:nil
                                                                      queue:nil
                                                                 usingBlock:^(__unused NSNotification *note) {
                                                                     dispatch_async(dispatch_get_main_queue(), ^{
                                                                         UIButton *strongButton = weakObservedButton;
                                                                         MGActionButtonContext *storedContext = MGActionButtonContextFromButton(strongButton);
                                                                         if (!strongButton || !storedContext)
                                                                             return;
                                                                         objc_setAssociatedObject(strongButton, kMGActionButtonMenuSignatureAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
                                                                         MGConfigureActionButton(strongButton, storedContext);
                                                                     });
                                                                 }];
        objc_setAssociatedObject(button, kMGActionButtonConfigurationObserverAssocKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    id media = MGResolveMediaForContext(context);

    // The action button is how every "download/save/copy this" path across the
    // app is reached (Feed, Stories, Instants, DM media, Profile, Audio, ...).
    // Refusing to configure it at all for a protected account's media is a
    // single choke point that closes all of those at once, rather than
    // special-casing each surface that happens to route through here.
    BOOL protectedMedia = context.source == MGActionButtonSourceDirect
                              ? MGProtectedAccountAppliesToDirectSource(media, context.controller)
                              : MGIsProtectedUsername(MGUsernameFromMediaObject(media));
    if (protectedMedia) {
        button.hidden = YES;
        button.menu = nil;
        return;
    }

    NSArray<MGResolvedMediaEntry *> *entries = MGEntriesFromMedia(media);
    NSInteger currentIndex = MGResolveCurrentIndexForContext(context);
    NSArray<NSString *> *visibleActions = MGVisibleActionsForContext(context, media, entries, currentIndex);
    if (legacyDiagnostics) {
        MGLog(@"ActionButton", @"Feed action button resolved visibleActions=%lu entries=%lu currentIndex=%ld",
               (unsigned long)visibleActions.count,
               (unsigned long)entries.count,
               (long)currentIndex);
    }

    if (visibleActions.count == 0) {
        button.hidden = YES;
        button.menu = nil;
        if (legacyDiagnostics) {
            MGLog(@"ActionButton", @"Feed action button hidden: no visible actions");
        }
        return;
    }

    button.hidden = NO;

    NSString *defaultIdentifier = MGResolvedDefaultActionIdentifier(visibleActions, context.source);
    UIImage *defaultImage = MGButtonDefaultImage(defaultIdentifier, context.source, context);
    MGSetButtonVisualImage(button, defaultImage, context.source, defaultIdentifier);
    BOOL shouldOpenMenuOnTap = [defaultIdentifier isEqualToString:kMGActionNone];
    MGActionButtonConfiguration *configuration = [MGActionButtonConfiguration configurationForSource:context.source
                                                                                            topicTitle:context.settingsTitle ?: MGActionButtonTopicTitleForSource(context.source)
                                                                                      supportedActions:context.supportedActions ?: MGActionButtonSupportedActionsForSource(context.source)
                                                                                       defaultSections:MGActionButtonDefaultSectionsForSource(context.source)];
    // Instants builds its menu contents when it opens (below), so the bulk count is read there
    // instead. Resolving every snap's URLs here ran inside the header's layout pass.
    BOOL defersMenu = context.source == MGActionButtonSourceFeed || context.source == MGActionButtonSourceInstants;
    NSUInteger bulkEntryCount = 0;
    if (context.source != MGActionButtonSourceInstants) {
        id bulkMedia = MGResolveBulkMediaForContext(context);
        bulkEntryCount = MGDownloadableEntries(MGBulkEntriesForContext(context)).count;
    }
    NSString *menuSignature = MGActionButtonMenuSignature(context, configuration, visibleActions, defaultIdentifier, bulkEntryCount);
    NSString *existingSignature = objc_getAssociatedObject(button, kMGActionButtonMenuSignatureAssocKey);
    if ([existingSignature isEqualToString:menuSignature] && button.menu != nil) {
        button.showsMenuAsPrimaryAction = shouldOpenMenuOnTap;
        objc_setAssociatedObject(button, kMGActionButtonContextAssocKey, context, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (legacyDiagnostics) {
            MGLog(@"ActionButton", @"Feed action button reused menu default=%@ opensMenu=%@",
                   defaultIdentifier ?: @"(nil)",
                   shouldOpenMenuOnTap ? @"YES" : @"NO");
        }
        return;
    }

    __weak UIButton *weakButton = button;
    // No bespoke touch-down haptic: the resolved action emits its own completion haptic
    // (via MGNotify, which already respects general_disable_haptics), and the menu-open
    // (None) path uses the system context-menu haptic. A selection haptic on touch-down
    // stacked a second, wrong-feeling tick on top of those. Clear any stale one left on a
    // reused button by an earlier configure pass.
    UIAction *oldHapticAction = objc_getAssociatedObject(button, kMGActionButtonHapticActionAssocKey);
    if (oldHapticAction) {
        [button removeAction:oldHapticAction forControlEvents:UIControlEventTouchDown];
        objc_setAssociatedObject(button, kMGActionButtonHapticActionAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIAction *oldTapAction = objc_getAssociatedObject(button, kMGActionButtonTapActionAssocKey);
    if (oldTapAction)
        [button removeAction:oldTapAction forControlEvents:UIControlEventTouchUpInside];

    if (shouldOpenMenuOnTap) {
        objc_setAssociatedObject(button, kMGActionButtonTapActionAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        UIAction *newTapAction = [UIAction actionWithHandler:^(__unused UIAction *action) {
            UIButton *strongButton = weakButton;
            MGActionButtonContext *strongContext = MGActionButtonContextFromButton(strongButton);
            if (!strongContext)
                return;

            id tapMedia = MGResolveMediaForContext(strongContext);
            NSArray<MGResolvedMediaEntry *> *tapEntries = MGEntriesFromMedia(tapMedia);
            NSArray<NSString *> *tapVisibleActions = MGVisibleActionsForContext(strongContext, tapMedia, tapEntries, MGResolveCurrentIndexForContext(strongContext));
            NSString *tapIdentifier = MGResolvedDefaultActionIdentifier(tapVisibleActions, strongContext.source);
            MGExecuteActionIdentifier(tapIdentifier, strongContext, YES);
        }];
        [button addAction:newTapAction forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(button, kMGActionButtonTapActionAssocKey, newTapAction, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // Feed items have in-line, laterally-swipeable mixed carousels whose current slide
    // changes WITHOUT the bar re-laying-out, and the Instants button keeps one menu for
    // the whole viewer session while the snap under it changes. Both resolve their menu
    // lazily at open time, so video-only actions track what is on screen and the bulk
    // resolve stays off the layout path. Other surfaces build eagerly.
    UIMenu *fullMenu;
    // The Instants menu outlives the snap it was built for; MGActionMenuButton re-dates
    // it each time it opens.
    NSString *menuTitle = MGActionMenuDateTitle(context);

    if (defersMenu) {
        UIDeferredMenuElement *deferred = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
            completion(MGBuildActionMenuElements(context, configuration, weakButton));
        }];
        fullMenu = [UIMenu menuWithTitle:menuTitle children:@[ deferred ]];
    } else {
        fullMenu = [UIMenu menuWithTitle:menuTitle children:MGBuildActionMenuElements(context, configuration, weakButton)];
    }
    button.menu = fullMenu;
    button.showsMenuAsPrimaryAction = shouldOpenMenuOnTap;
    objc_setAssociatedObject(button, kMGActionButtonContextAssocKey, context, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, kMGActionButtonMenuSignatureAssocKey, menuSignature, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (legacyDiagnostics) {
        MGLog(@"ActionButton", @"Feed action button menu complete default=%@ opensMenu=%@",
               defaultIdentifier ?: @"(nil)",
               shouldOpenMenuOnTap ? @"YES" : @"NO");
    }
}
