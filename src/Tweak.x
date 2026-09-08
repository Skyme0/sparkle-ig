#import "MGStrings.h"
#import "App/MGFlexLoader.h"
#import "InstagramHeaders.h"
#import "Shared/ActionButton/ActionButtonCore.h"
#import "Shared/Messages/MGDirectSeenContext.h"
#import "Shared/Privacy/MGProtectedAccounts.h"
#import "Shared/Stories/MGStoryContext.h"
#import "Tweak.h"
#import "Utils.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

///////////////////////////////////////////////////////////

// Screenshot handlers

// A protected account's screenshot detection is never disabled, regardless of
// this installer's msgs_disable_screenshot_detection setting. `subject` is
// whatever identifying object a given hook has on hand (a visual message, a
// story viewModel, a controller/session) and is checked three ways: directly
// (does it resolve to a protected username?), as a Direct thread (does the
// active/resolvable DM thread include the protected account?), and against
// whichever story is currently on screen. Hooks that only have a bare
// controller/session still benefit from the latter two, which don't depend
// on `subject` resolving to anything itself.
static inline BOOL MGScreenshotSubjectIsProtected(id subject) {
    if (MGIsProtectedUsername(MGUsernameFromMediaObject(subject)))
        return YES;
    if (MGUsersIncludeProtectedAccount(MGDirectThreadContextFromSource(subject).users))
        return YES;
    MGStoryContext *activeStory = MGStoryContextFromOverlay(MGStoryActiveOverlay());
    if (activeStory && MGIsProtectedUsername(MGStoryUsernameForContext(activeStory)))
        return YES;
    return NO;
}

#define VOID_HANDLESCREENSHOT_SUBJECT(orig, subject) \
    ([MGUtils getBoolPref:@"msgs_disable_screenshot_detection"] && !MGScreenshotSubjectIsProtected(subject)) ? nil : orig;
#define NONVOID_HANDLESCREENSHOT_SUBJECT(orig, subject) return VOID_HANDLESCREENSHOT_SUBJECT(orig, subject)

///////////////////////////////////////////////////////////

// * Tweak version *
NSString *MGVersionString = @"v1.3.1";

// Variables that work across features
__weak id MGPendingDirectVisualMessageToMarkSeen = nil;
NSString *MGForcedStorySeenMediaPK = nil;
BOOL MGForceMarkStoryAsSeen = NO;
BOOL MGForceStoryAutoAdvance = NO;

static NSString *MGIdentifierStringFromValue(id value) {
    if (!value || value == (id)kCFNull)
        return nil;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *string = (NSString *)value;
        return string.length > 0 ? string : nil;
    }
    if ([value respondsToSelector:@selector(stringValue)]) {
        NSString *string = [value stringValue];
        return string.length > 0 ? string : nil;
    }
    return nil;
}

static id MGValueForSelectorOrKey(id object, NSString *name) {
    if (!object || name.length == 0)
        return nil;

    SEL selector = NSSelectorFromString(name);
    if ([object respondsToSelector:selector]) {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    }

    @try {
        return [object valueForKey:name];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL MGObjectIsKindOfClassNamed(id object, NSString *className) {
    if (!object || className.length == 0)
        return NO;
    Class cls = NSClassFromString(className);
    if (cls && [object isKindOfClass:cls])
        return YES;

    // IG 436+ : several of these view models became Swift classes whose runtime
    // name is mangled (_TtC<len><Module><len><Class>) or dotted (Module.Class), so
    // NSClassFromString(bareName) returns nil. Walk the class chain and compare the
    // simple (last dotted component) name, with a mangled-suffix backstop.
    for (Class c = [object class]; c; c = class_getSuperclass(c)) {
        NSString *name = NSStringFromClass(c);
        if (name.length == 0)
            continue;
        if ([name isEqualToString:className])
            return YES;
        NSString *simple = [[name componentsSeparatedByString:@"."] lastObject];
        if ([simple isEqualToString:className])
            return YES;
        // Mangled form ".._TtC..NN<ClassName>" ends with the digit-length-prefixed name.
        NSString *mangledSuffix = [NSString stringWithFormat:@"%lu%@", (unsigned long)className.length, className];
        if ([name hasSuffix:mangledSuffix])
            return YES;
    }
    return NO;
}

static NSArray *MGFilterDirectInboxObjects(NSArray *originalObjs) {
    if (![originalObjs isKindOfClass:[NSArray class]])
        return originalObjs;

    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Section header
        if (MGObjectIsKindOfClassNamed(obj, @"IGDirectInboxHeaderCellViewModel")) {
            NSString *title = MGValueForSelectorOrKey(obj, @"title");

            // "Suggestions" header
            if ([title isEqualToString:@"Suggestions"]) {
                if ([MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested chats (header: messages tab)");
                    shouldHide = YES;
                }
            }

            // "Accounts to follow/message" header
            else if ([title hasPrefix:@"Accounts to"]) {
                if ([MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested users: (header: inbox view)");
                    shouldHide = YES;
                }
            }
        }

        // Suggested recipients
        else if (MGObjectIsKindOfClassNamed(obj, @"IGDirectInboxSuggestedThreadCellViewModel")) {
            if ([MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested chats (recipients: channels tab)");
                shouldHide = YES;
            }
        }

        // "Accounts to follow" recipients
        else if (MGObjectIsKindOfClassNamed(obj, @"IGDiscoverPeopleItemConfiguration") ||
                 MGObjectIsKindOfClassNamed(obj, @"IGDiscoverPeopleConnectionItemConfiguration")) {
            if ([MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested chats: (recipients: inbox view)");
                shouldHide = YES;
            }
        }

        // Hide notes tray
        else if (MGObjectIsKindOfClassNamed(obj, @"IGDirectNotesTrayRowViewModel")) {
            if ([MGUtils getBoolPref:@"msgs_hide_notes_tray"]) {
                MGLog(@"General", @"[MartyGram] Hiding notes tray");
                shouldHide = YES;
            }
        }

        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}

static NSString *MGStoryMediaIdentifierFromObject(id object, NSInteger depth) {
    if (!object || depth > 3)
        return nil;

    for (NSString *name in @[ @"pk", @"mediaPK", @"mediaPk", @"mediaID", @"mediaId", @"id", @"itemID", @"itemId" ]) {
        NSString *identifier = MGIdentifierStringFromValue(MGValueForSelectorOrKey(object, name));
        if (identifier.length > 0)
            return identifier;
    }

    for (NSString *name in @[ @"media", @"mediaItem", @"storyItem", @"item", @"model" ]) {
        id nested = MGValueForSelectorOrKey(object, name);
        if (nested && nested != object) {
            NSString *identifier = MGStoryMediaIdentifierFromObject(nested, depth + 1);
            if (identifier.length > 0)
                return identifier;
        }
    }

    return nil;
}

NSString *MGStoryMediaIdentifier(id media) {
    return MGStoryMediaIdentifierFromObject(media, 0);
}

static void MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSource source) {
    NSDictionary<NSString *, NSString *> *feedback = MGConsumePendingRepostFeedback(source);
    if (!feedback)
        return;
    NSString *iconResource = feedback[@"iconResource"] ?: @"ig_icon_reshare_outline_24";
    MGNotify(kMGNotificationRepost, feedback[@"title"] ?: MGL(@"GENERAL_REPOST_TAPPED_TOAST"), nil, iconResource, MGNotificationToneForIconResource(iconResource));
}

@interface _UISheetDetent : NSObject
+ (instancetype)_mediumDetent;
+ (instancetype)_largeDetent;
@end

@interface _UISheetPresentationController : NSObject
@property (nonatomic, assign, setter=_setPresentsAtStandardHalfHeight:) BOOL _presentsAtStandardHalfHeight;
@property (nonatomic, copy, setter=_setDetents:) NSArray *_detents;
@property (nonatomic, assign, setter=_setIndexOfCurrentDetent:) NSInteger _indexOfCurrentDetent;
@property (nonatomic, assign, setter=_setPrefersScrollingExpandsToLargerDetentWhenScrolledToEdge:) BOOL _prefersScrollingExpandsToLargerDetentWhenScrolledToEdge;
@property (nonatomic, assign, setter=_setIndexOfLastUndimmedDetent:) NSInteger _indexOfLastUndimmedDetent;
@end

static const void *kMGFlexThreeFingerGestureKey = &kMGFlexThreeFingerGestureKey;

// MARK: Liquid glass

%group MGTweakLaunchCriticalHooks

%hook IGDSLauncherConfig
- (_Bool)isLiquidGlassInAppNotificationEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
- (_Bool)isLiquidGlassContextMenuEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
- (_Bool)isLiquidGlassToastEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
- (_Bool)isLiquidGlassToastPeekEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
- (_Bool)isLiquidGlassAlertDialogEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
- (_Bool)isLiquidGlassIconBarButtonEnabled {
    return [MGUtils mg_liquidGlassLauncherPrefKey:@"interface_liquid_glass" orig:%orig];
}
%end

// MARK: Bug reports

// Disable sending modded insta bug reports
%hook IGWindow
- (void)showDebugMenu {
    return;
}
%end

%hook IGBugReportUploader
- (id)initWithNetworker:(id)arg1
             pandoGraphQLService:(id)arg2
                 analyticsLogger:(id)arg3
                    userDefaults:(id)arg4
             launcherSetProvider:(id)arg5
    shouldPersistLastBugReportId:(id)arg6 {
    return nil;
}
%end

%end

// MARK: Screenshots

%group MGTweakPrivacyHooks

// Disable anti-screenshot feature on visual messages
%hook IGStoryViewerContainerView
- (void)setShouldBlockScreenshot:(BOOL)arg1 viewModel:(id)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, arg2);
}
%end

// Disable screenshot logging/detection
%hook IGDirectVisualMessageViewerSession
- (id)visualMessageViewerController:(id)arg1 didDetectScreenshotForVisualMessage:(id)arg2 atIndex:(NSInteger)arg3 {
    NONVOID_HANDLESCREENSHOT_SUBJECT(%orig, arg2);
}
%end

%hook IGDirectVisualMessageReplayService
- (id)visualMessageViewerController:(id)arg1 didDetectScreenshotForVisualMessage:(id)arg2 atIndex:(NSInteger)arg3 {
    NONVOID_HANDLESCREENSHOT_SUBJECT(%orig, arg2);
}
%end

%hook IGDirectVisualMessageReportService
- (id)visualMessageViewerController:(id)arg1 didDetectScreenshotForVisualMessage:(id)arg2 atIndex:(NSInteger)arg3 {
    NONVOID_HANDLESCREENSHOT_SUBJECT(%orig, arg2);
}
%end

%hook IGDirectVisualMessageScreenshotSafetyLogger
- (id)initWithUserSession:(id)arg1 entryPoint:(NSInteger)arg2 {
    if ([MGUtils getBoolPref:@"msgs_disable_screenshot_detection"] && !MGScreenshotSubjectIsProtected(arg1)) {
        MGLog(@"General", @"[MartyGram] Disable visual message screenshot safety logger");
        return nil;
    }

    return %orig;
}
%end

%hook IGScreenshotObserver
- (id)initForController:(id)arg1 {
    NONVOID_HANDLESCREENSHOT_SUBJECT(%orig, arg1);
}
%end

%hook IGScreenshotObserverDelegate
- (void)screenshotObserverDidSeeScreenshotTaken:(id)arg1 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
- (void)screenshotObserverDidSeeActiveScreenCapture:(id)arg1 event:(NSInteger)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
%end

%hook IGDirectMediaViewerViewController
- (void)screenshotObserverDidSeeScreenshotTaken:(id)arg1 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
- (void)screenshotObserverDidSeeActiveScreenCapture:(id)arg1 event:(NSInteger)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
%end

%hook IGStoryViewerViewController
- (void)screenshotObserverDidSeeScreenshotTaken:(id)arg1 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
- (void)screenshotObserverDidSeeActiveScreenCapture:(id)arg1 event:(NSInteger)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
%end

%hook IGSundialFeedViewController
- (void)screenshotObserverDidSeeScreenshotTaken:(id)arg1 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
- (void)screenshotObserverDidSeeActiveScreenCapture:(id)arg1 event:(NSInteger)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
%end

%hook IGDirectVisualMessageViewerController
- (void)screenshotObserverDidSeeScreenshotTaken:(id)arg1 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
- (void)screenshotObserverDidSeeActiveScreenCapture:(id)arg1 event:(NSInteger)arg2 {
    VOID_HANDLESCREENSHOT_SUBJECT(%orig, self);
}
%end

%end

/////////////////////////////////////////////////////////////////////////////

// MARK: Hide items

// Direct suggested chats (in search bar)
BOOL showSearchSectionLabelForTag(NSInteger tag) {
    if (
        (tag == 18 && [MGUtils getBoolPref:@"general_hide_meta_ai_msgs"])           // AI
        || (tag == 20 && [MGUtils getBoolPref:@"general_hide_meta_ai_msgs"])        // Ask Meta AI
        || (tag == 2 && [MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) // More suggestions
        || (tag == 13 && [MGUtils getBoolPref:@"msgs_hide_suggested_chats"])        // Suggested channels
    ) {
        return false;
    }

    return true;
}

%group MGTweakMessagesHooks

%hook IGDirectInboxSearchSectionPartitioningComponent
- (id)initWithSectionTitle:(id)arg1
               maxRecipients:(NSInteger)maxRecipients
                 filterBlock:(id)arg3
                  comparator:(id)arg4
            expandedSections:(id)arg5
                        type:(NSInteger)arg6
    recipientListSectionType:(NSInteger)tag {
    if (showSearchSectionLabelForTag(tag)) {
        return %orig(arg1, maxRecipients, arg3, arg4, arg5, arg6, tag);
    } else {
        return %orig(arg1, 0, arg3, arg4, arg5, arg6, tag);
    }
}
%end

%hook IGDirectInboxSearchListAdapterDataSource
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig();
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Section headers
        if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {

            NSNumber *tag = [obj valueForKey:@"tag"];
            if (tag && !showSearchSectionLabelForTag([tag intValue])) {
                shouldHide = YES;
            }

        }

        // AI agents section
        else if (
            [obj isKindOfClass:%c(IGDirectInboxSearchAIAgentsPillsSectionViewModel)] || [obj isKindOfClass:%c(IGDirectInboxSearchAIAgentsSuggestedPromptViewModel)] || [obj isKindOfClass:%c(IGDirectInboxSearchAIAgentsSuggestedPromptLoggingViewModel)]) {

            if ([MGUtils getBoolPref:@"general_hide_meta_ai_msgs"]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested chats (ai agents)");

                shouldHide = YES;
            }

        }

        // Recipients list
        else if ([obj isKindOfClass:%c(IGDirectRecipientCellViewModel)]) {

            // Broadcast channels
            if ([[obj recipient] isBroadcastChannel]) {
                if ([MGUtils getBoolPref:@"msgs_hide_suggested_chats"]) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested chats (broadcast channels recipient)");

                    shouldHide = YES;
                }
            }

            // Meta AI (special section types)
            else if (([obj sectionType] == 20) || [obj sectionType] == 18) {
                if ([MGUtils getBoolPref:@"general_hide_meta_ai_msgs"]) {
                    MGLog(@"General", @"[MartyGram] Hiding meta ai suggested chats (meta ai recipient)");

                    shouldHide = YES;
                }
            }

            // Meta AI (catch-all)
            else if ([[[obj recipient] threadName] isEqualToString:@"Meta AI"]) {
                if ([MGUtils getBoolPref:@"general_hide_meta_ai_msgs"]) {
                    MGLog(@"General", @"[MartyGram] Hiding meta ai suggested chats (meta ai recipient)");

                    shouldHide = YES;
                }
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

// Direct suggested chats (thread creation view)
%hook IGDirectThreadCreationViewController
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig();
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Meta AI suggested user in direct new message view
        if ([MGUtils getBoolPref:@"general_hide_meta_ai_msgs"]) {

            if ([obj isKindOfClass:%c(IGDirectCreateChatCellViewModel)]) {

                // "AI Chats"
                if ([[obj valueForKey:@"title"] isEqualToString:@"AI chats"]) {
                    MGLog(@"General", @"[MartyGram] Hiding meta ai: direct thread creation ai chats section");

                    shouldHide = YES;
                }

            }

            else if ([obj isKindOfClass:%c(IGDirectRecipientCellViewModel)]) {

                // Meta AI suggested user
                if ([[[obj recipient] threadName] isEqualToString:@"Meta AI"]) {
                    MGLog(@"General", @"[MartyGram] Hiding meta ai: direct thread creation ai suggestion");

                    shouldHide = YES;
                }
            }
        }

        // Invite friends to insta contacts upsell
        if ([MGUtils getBoolPref:@"general_hide_suggested_users_msgs"]) {
            if ([obj isKindOfClass:%c(IGContactInvitesSearchUpsellViewModel)]) {
                MGLog(@"General", @"[MartyGram] Hiding suggested users: invite contacts upsell");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

// Direct suggested chats (inbox view)
%hook IGDirectInboxListAdapterDataSource
- (id)objectsForListAdapter:(id)arg1 {
    return MGFilterDirectInboxObjects(%orig());
}
%end

// Direct suggested chats (inbox view, latest Swift data source)
%hook _TtC34IGDirectInboxListAdapterDataSource34IGDirectInboxListAdapterDataSource
- (id)objectsForListAdapter:(id)arg1 {
    return MGFilterDirectInboxObjects(%orig());
}
%end

%end

%group MGTweakGeneralUIHooks

// Explore page results
%hook IGSearchListKitDataSource
- (id)objectsForListAdapter:(id)arg1 {
    NSArray *originalObjs = %orig();
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Meta AI
        if ([MGUtils getBoolPref:@"general_hide_meta_ai_explore"]) {

            // Section header
            if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {

                // "Ask Meta AI" search results header
                if ([[obj valueForKey:@"labelTitle"] isEqualToString:@"Ask Meta AI"]) {
                    shouldHide = YES;
                }

            }

            // Empty search bar upsell view
            else if ([obj isKindOfClass:%c(IGSearchNullStateUpsellViewModel)]) {
                shouldHide = YES;
            }

            // Meta AI search suggestions
            else if ([obj isKindOfClass:%c(IGSearchResultNestedGroupViewModel)]) {
                shouldHide = YES;
            }

            // Meta AI suggested search results
            else if ([obj isKindOfClass:MGResolveIGClass(@"IGSearchViewModels.IGSearchResultViewModel", @"IGSearchResultViewModel")]) {

                // itemType 6 is meta ai suggestions
                if ([obj itemType] == 6) {
                    if ([MGUtils getBoolPref:@"general_hide_meta_ai_explore"]) {
                        shouldHide = YES;
                    }

                }

                // Meta AI user account in search results
                else if ([[[obj title] string] isEqualToString:@"meta.ai"]) {
                    if ([MGUtils getBoolPref:@"general_hide_meta_ai_explore"]) {
                        shouldHide = YES;
                    }
                }
            }
        }

        // No suggested users
        if ([MGUtils getBoolPref:@"general_hide_suggested_users_search"]) {

            // Section header
            if ([obj isKindOfClass:%c(IGLabelItemViewModel)]) {

                // "Suggested for you" search results header
                if ([[obj valueForKey:@"labelTitle"] isEqualToString:@"Suggested for you"]) {
                    shouldHide = YES;
                }

            }

            // Instagram users
            else if ([obj isKindOfClass:%c(IGDiscoverPeopleItemConfiguration)]) {
                shouldHide = YES;
            }

            // See all suggested users
            else if ([obj isKindOfClass:%c(IGSeeAllItemConfiguration)] && ((IGSeeAllItemConfiguration *)obj).destination == 4) {
                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

%end

%group MGTweakFeedHooks

// Story tray
%hook IGMainStoryTrayDataSource
- (id)allItemsForTrayUsingCachedValue:(BOOL)cached {
    NSArray *originalObjs = %orig(cached);
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (IGStoryTrayViewModel *obj in originalObjs) {
        BOOL shouldHide = NO;

        if ([MGUtils getBoolPref:@"general_hide_suggested_users_feed"]) {
            if ([obj isKindOfClass:%c(IGStoryTrayViewModel)]) {
                NSNumber *type = [((IGStoryTrayViewModel *)obj) valueForKey:@"type"];

                // 8/9 looks to be the types for recommended stories
                if ([type isEqual:@(8)] || [type isEqual:@(9)]) {
                    MGLog(@"General", @"[MartyGram] Hiding suggested users: story tray");

                    shouldHide = YES;
                }
            }
        }

        if ([MGUtils getBoolPref:@"general_hide_ads_feed"]) {
            // "New!" account id is 3538572169
            if ([obj isKindOfClass:%c(IGStoryTrayViewModel)] && (obj.isUnseenNux == YES || [obj.pk isEqualToString:@"3538572169"])) {
                MGLog(@"General", @"[MartyGram] Removing ads: story tray");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return [filteredObjs copy];
}
%end

// Story tray expanded footer (Suggested accounts to follow)
%hook IGStoryTraySectionController
- (void)storyTrayControllerShowSUPOGEducationBump {
    if ([MGUtils getBoolPref:@"general_hide_suggested_users_feed"])
        return;

    return %orig();
}
%end

%end

%group MGTweakGeneralMenuHooks

// Modern IGDS app menus
%hook IGDSMenu
- (id)initWithMenuItems:(NSArray<IGDSMenuItem *> *)originalObjs edr:(BOOL)edr headerLabelText:(id)headerLabelText {
    NSMutableArray *filteredObjs = [NSMutableArray arrayWithCapacity:[originalObjs count]];

    for (id obj in originalObjs) {
        BOOL shouldHide = NO;

        // Meta AI
        if (
            [[obj valueForKey:@"title"] isEqualToString:@"AI images"] || [[obj valueForKey:@"title"] isEqualToString:@"Meta AI"]) {

            if ([MGUtils getBoolPref:@"general_hide_meta_ai_global"]) {
                MGLog(@"General", @"[MartyGram] Hiding meta ai from IGDS menu");

                shouldHide = YES;
            }
        }

        // Populate new objs array
        if (!shouldHide) {
            [filteredObjs addObject:obj];
        }
    }

    return %orig([filteredObjs copy], edr, headerLabelText);
}
%end

%end

/////////////////////////////////////////////////////////////////////////////

// MARK: Confirm buttons

%group MGTweakFeedConfirmHooks

%hook IGFeedItemUFICell
- (void)UFIButtonBarDidTapOnLike:(id)arg1 {
    %orig;
}

- (void)UFIButtonBarDidTapOnRepost:(id)arg1 {
    if ([MGUtils getBoolPref:@"feed_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
                MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceFeed);
            }
            cancelHandler:^{
                MGConsumePendingRepostFeedback(MGActionButtonSourceFeed);
            }
            title:MGL(@"FEED_CONFIRMATION_CONFIRM_REPOST_TITLE")
            message:MGL(@"GENERAL_TWEAK_REPOST_POST_CONFIRMATION_MESSAGE")];
    } else {
        %orig;
        MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceFeed);
        return;
    }
}

- (void)UFIButtonBarDidLongPressOnRepost:(id)arg1 {
    if ([MGUtils getBoolPref:@"feed_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered (long press ignored)");
    } else {
        return %orig;
    }
}
- (void)UFIButtonBarDidLongPressOnRepost:(id)arg1 withGestureRecognizer:(id)arg2 {
    if ([MGUtils getBoolPref:@"feed_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered (long press ignored)");
    } else {
        return %orig;
    }
}
%end

%end

%group MGTweakReelsConfirmHooks

%hook IGSundialViewerVerticalUFI
// IG 436+ variant: handler renamed to `didTapRepostButton` (no underscore, no arg).
- (void)didTapRepostButton {
    if ([MGUtils getBoolPref:@"reels_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
                MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
            }
            cancelHandler:^{
                MGConsumePendingRepostFeedback(MGActionButtonSourceReels);
            }
            title:MGL(@"GENERAL_TWEAK_CONFIRM_REEL_REPOST_TEXT")
            message:MGL(@"GENERAL_TWEAK_REPOST_REEL_CONFIRMATION_MESSAGE")];
    } else {
        %orig;
        MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
        return;
    }
}

- (void)_didTapRepostButton {
    if ([MGUtils getBoolPref:@"reels_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
                MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
            }
            cancelHandler:^{
                MGConsumePendingRepostFeedback(MGActionButtonSourceReels);
            }
            title:MGL(@"GENERAL_TWEAK_CONFIRM_REEL_REPOST_TEXT")
            message:MGL(@"GENERAL_TWEAK_REPOST_REEL_CONFIRMATION_MESSAGE")];
    } else {
        %orig;
        MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
        return;
    }
}

- (void)_didTapRepostButton:(id)arg1 {
    if ([MGUtils getBoolPref:@"reels_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered");

        [MGUtils
            showConfirmation:^(void) {
                %orig;
                MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
            }
            cancelHandler:^{
                MGConsumePendingRepostFeedback(MGActionButtonSourceReels);
            }
            title:MGL(@"GENERAL_TWEAK_CONFIRM_REEL_REPOST_TEXT")
            message:MGL(@"GENERAL_TWEAK_REPOST_REEL_CONFIRMATION_MESSAGE")];
    } else {
        %orig;
        MGShowPendingRepostFeedbackIfNeeded(MGActionButtonSourceReels);
        return;
    }
}

- (void)_didLongPressRepostButton:(id)arg1 {
    if ([MGUtils getBoolPref:@"reels_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered (long press ignored)");
    } else {
        return %orig;
    }
}

// IG 436+ renamed this handler to drop the leading underscore.
- (void)didLongPressRepostButton:(id)arg1 {
    if ([MGUtils getBoolPref:@"reels_confirm_repost"]) {
        MGLog(@"General", @"[MartyGram] Confirm repost triggered (long press ignored)");
    } else {
        return %orig;
    }
}
%end

%end

/////////////////////////////////////////////////////////////////////////////

%group MGTweakFlexEarlyCompatibilityHooks

%hook UIWindow
- (BOOL)_shouldCreateContextAsSecure {
    Class flexWindowClass = MGFlexWindowClass();
    if (flexWindowClass && [self isKindOfClass:flexWindowClass]) {
        return YES;
    }
    return %orig;
}

- (void)becomeKeyWindow {
    %orig;

    if (objc_getAssociatedObject(self, kMGFlexThreeFingerGestureKey)) {
        return;
    }

    Class flexWindowClass = MGFlexWindowClass();
    if (flexWindowClass && [self isKindOfClass:flexWindowClass]) {
        return;
    }

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(mg_handleFlexGesture:)];
    longPress.minimumPressDuration = 1.0;
    longPress.numberOfTouchesRequired = 3;
    longPress.cancelsTouchesInView = NO;
    longPress.delaysTouchesBegan = NO;
    longPress.delaysTouchesEnded = NO;
    [self addGestureRecognizer:longPress];
    objc_setAssociatedObject(self, kMGFlexThreeFingerGestureKey, longPress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%new - (void)mg_handleFlexGesture:(UILongPressGestureRecognizer *)sender {
if (sender.state != UIGestureRecognizerStateBegan)
    return;

if ([MGUtils getBoolPref:@"tools_flex_instagram"]) {
    MGFlexShowExplorer(@"three_finger");
}
}
%end

%hook _UISheetPresentationController
- (id)initWithPresentedViewController:(id)present presentingViewController:(id)presenter {
    self = %orig;
    if ([present isKindOfClass:%c(FLEXNavigationController)]) {
        if ([self respondsToSelector:@selector(_setPresentsAtStandardHalfHeight:)]) {
            self._presentsAtStandardHalfHeight = YES;
        } else {
            self._detents = @[ [%c(_UISheetDetent) _mediumDetent], [%c(_UISheetDetent) _largeDetent] ];
        }
        self._indexOfCurrentDetent = 1;
        self._prefersScrollingExpandsToLargerDetentWhenScrolledToEdge = NO;
        self._indexOfLastUndimmedDetent = 1;
    }

    return self;
}
%end

%end

%group MGTweakFlexLoadedCompatibilityHooks

%hook FLEXExplorerViewController
- (BOOL)_canShowWhileLocked {
    return YES;
}
%end

%end

// Disable safe mode (defaults reset upon subsequent crashes)
%group MGTweakSafeModeHooks

%hook IGSafeModeChecker
- (id)initWithInstacrashCounterProvider:(void *)provider crashThreshold:(unsigned long long)threshold {
    if ([MGUtils getBoolPref:@"tools_disable_safe_mode"])
        return nil;

    return %orig(provider, threshold);
}
- (unsigned long long)crashCount {
    if ([MGUtils getBoolPref:@"tools_disable_safe_mode"]) {
        return 0;
    }

    return %orig;
}
%end

%end

static BOOL MGPrefEnabled(NSString *key) {
    return [MGUtils getBoolPref:key];
}

static BOOL MGAnyPrefEnabled(NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        if (MGPrefEnabled(key)) {
            return YES;
        }
    }

    return NO;
}

static void MGInstallTweakPrivacyHooksIfNeeded(void) {
    if (!MGPrefEnabled(@"msgs_disable_screenshot_detection")) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGTweakPrivacyHooks,
                       IGDirectVisualMessageViewerSession = MGResolveIGClass(@"IGDirectVisualMessageViewerSession.IGDirectVisualMessageViewerSession", @"IGDirectVisualMessageViewerSession"),
                       IGDirectVisualMessageReplayService = MGResolveIGClass(@"IGDirectVisualMessageServiceKit.IGDirectVisualMessageReplayService", @"IGDirectVisualMessageReplayService"),
                       IGDirectMediaViewerViewController = MGResolveIGClass(@"IGDirectMediaViewerKitSwift.IGDirectMediaViewerViewController", @"IGDirectMediaViewerViewController"));
    });
}

static void MGInstallTweakFlexSupportHooksIfNeeded(void) {
    if (!MGFlexIsBundled()) {
        return;
    }

    static dispatch_once_t flexEarlyOnceToken;
    dispatch_once(&flexEarlyOnceToken, ^{
        %init(MGTweakFlexEarlyCompatibilityHooks);
    });
}

void MGInstallFlexLoadedCompatibilityHooksIfNeeded(void) {
    static dispatch_once_t flexLoadedOnceToken;
    dispatch_once(&flexLoadedOnceToken, ^{
        %init(MGTweakFlexLoadedCompatibilityHooks);
    });
}

void MGInstallTweakLaunchCriticalHooks(void) {
    static dispatch_once_t launchOnceToken;
    dispatch_once(&launchOnceToken, ^{
        %init(MGTweakLaunchCriticalHooks);
    });

    static dispatch_once_t safeModeOnceToken;
    dispatch_once(&safeModeOnceToken, ^{
        %init(MGTweakSafeModeHooks);
    });

    MGInstallTweakFlexSupportHooksIfNeeded();
}

void MGInstallTweakFeedHooksIfNeeded(void) {
    if (MGAnyPrefEnabled(@[
            @"general_hide_ads_feed",
            @"general_hide_suggested_users_feed"
        ])) {
        static dispatch_once_t feedOnceToken;
        dispatch_once(&feedOnceToken, ^{
            %init(MGTweakFeedHooks,
                           IGMainStoryTrayDataSource = MGResolveIGClass(@"IGMainStoryTrayDataSource.IGMainStoryTrayDataSource", @"IGMainStoryTrayDataSource"));
        });
    }

    if (MGAnyPrefEnabled(@[
            @"feed_confirm_repost"
        ])) {
        static dispatch_once_t confirmOnceToken;
        dispatch_once(&confirmOnceToken, ^{
            %init(MGTweakFeedConfirmHooks);
        });
    }
}

void MGInstallTweakStoryHooksIfNeeded(void) {
    MGInstallTweakPrivacyHooksIfNeeded();
    MGInstallTweakFeedHooksIfNeeded();
}

void MGInstallTweakReelsHooksIfNeeded(void) {
    MGInstallTweakPrivacyHooksIfNeeded();

    if (!MGAnyPrefEnabled(@[
            @"reels_confirm_repost"
        ])) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGTweakReelsConfirmHooks, IGSundialViewerVerticalUFI = MGReelsVerticalUFIClass());
    });
}

void MGInstallTweakMessagesHooksIfNeeded(void) {
    MGInstallTweakPrivacyHooksIfNeeded();

    if (!MGAnyPrefEnabled(@[
            @"general_hide_meta_ai_msgs",
            @"general_hide_suggested_users_msgs",
            @"msgs_hide_suggested_chats",
            @"msgs_hide_notes_tray"
        ])) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGTweakMessagesHooks);
    });
}

void MGInstallTweakGeneralUIHooksIfNeeded(void) {
    if (MGAnyPrefEnabled(@[
            @"general_hide_meta_ai_explore",
            @"general_hide_suggested_users_search"
        ])) {
        static dispatch_once_t generalOnceToken;
        dispatch_once(&generalOnceToken, ^{
            %init(MGTweakGeneralUIHooks,
                           IGSearchListKitDataSource = MGResolveIGClass(@"IGGenericSearch.IGSearchListKitDataSource", @"IGSearchListKitDataSource"));
        });
    }

    if (MGPrefEnabled(@"general_hide_meta_ai_global")) {
        static dispatch_once_t menuOnceToken;
        dispatch_once(&menuOnceToken, ^{
            %init(MGTweakGeneralMenuHooks);
        });
    }

    MGInstallTweakFlexSupportHooksIfNeeded();
}
