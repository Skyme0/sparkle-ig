#import "MGStrings.h"
#import "../../Utils.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

extern void MGMarkStoryAsSeenForViewWithAdvancePref(UIView *view, NSString *advancePrefKey);
extern UIView *MGActiveStoryOverlayForInteractions(void);

static inline BOOL MGStoryMarkSeenOnLikeEnabled(void) {
    return [MGUtils getBoolPref:@"stories_mark_seen_on_like"];
}

static inline BOOL MGStoryMarkSeenOnReplyEnabled(void) {
    return [MGUtils getBoolPref:@"stories_mark_seen_on_reply"];
}

static inline BOOL MGStoryQuickReactionConfirmEnabled(void) {
    return [MGUtils getBoolPref:@"stories_confirm_quick_reaction"];
}

static inline BOOL MGStoryInteractionHooksNeeded(void) {
    return [MGUtils getBoolPref:@"stories_confirm_like"] ||
           MGStoryMarkSeenOnLikeEnabled() ||
           MGStoryMarkSeenOnReplyEnabled() ||
           [MGUtils getBoolPref:@"stories_advance_on_like_seen"] ||
           [MGUtils getBoolPref:@"stories_advance_on_reply_seen"] ||
           MGStoryQuickReactionConfirmEnabled();
}

static inline id MGObjectForSelectorIfAvailable(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static BOOL MGBoolValueForSelector(id target, NSString *selectorName, BOOL *resolved) {
    if (resolved)
        *resolved = NO;
    if (!target || !selectorName.length)
        return NO;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return NO;

    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    const char *returnType = signature.methodReturnType;
    if (!returnType || !returnType[0])
        return NO;

    if (returnType[0] == '@') {
        id value = ((id (*)(id, SEL))objc_msgSend)(target, selector);
        if (!value)
            return NO;
        if ([value respondsToSelector:@selector(boolValue)]) {
            if (resolved)
                *resolved = YES;
            return ((BOOL (*)(id, SEL))objc_msgSend)(value, @selector(boolValue));
        }
        if ([value respondsToSelector:@selector(doubleValue)]) {
            if (resolved)
                *resolved = YES;
            return ((double (*)(id, SEL))objc_msgSend)(value, @selector(doubleValue)) != 0.0;
        }
        if ([value respondsToSelector:@selector(integerValue)]) {
            if (resolved)
                *resolved = YES;
            return ((NSInteger (*)(id, SEL))objc_msgSend)(value, @selector(integerValue)) != 0;
        }
        return NO;
    }

    NSNumber *number = [MGUtils numericValueForObj:target selectorName:selectorName];
    if (!number)
        return NO;
    if (resolved)
        *resolved = YES;
    return [number boolValue];
}

static BOOL MGLikeStateFromControl(id control, BOOL *resolved) {
    if (resolved)
        *resolved = NO;
    if (!control)
        return NO;
    // The reels heart (IGSundialLikeButton) keeps its state in isLiked, not selected.
    BOOL likedResolved = NO;
    BOOL liked = MGBoolValueForSelector(control, @"isLiked", &likedResolved);
    if (likedResolved) {
        if (resolved)
            *resolved = YES;
        return liked;
    }
    if ([control isKindOfClass:[UIControl class]]) {
        if (resolved)
            *resolved = YES;
        return ((UIControl *)control).selected;
    }
    return NO;
}

static BOOL MGLikeStateFromModel(id model, BOOL *resolved) {
    if (resolved)
        *resolved = NO;
    if (!model)
        return NO;

    for (NSString *selectorName in @[
             @"hasLiked",
             @"isLiked",
             @"isLikedByCurrentUser",
             @"viewerHasLiked",
             @"isLikedByViewer",
             @"liked"
         ]) {
        BOOL found = NO;
        BOOL liked = MGBoolValueForSelector(model, selectorName, &found);
        if (found) {
            if (resolved)
                *resolved = YES;
            return liked;
        }
    }
    return NO;
}

static void MGPresentLikeToggleConfirmation(BOOL isUnlike,
                                             NSString *likeTitle,
                                             NSString *likeMessage,
                                             NSString *unlikeTitle,
                                             NSString *unlikeMessage,
                                             void (^handler)(void)) {
    [MGUtils showConfirmation:handler
                         title:(isUnlike ? unlikeTitle : likeTitle)
                         message:(isUnlike ? unlikeMessage : likeMessage)];
}

static id MGLikeButtonFromContext(id context) {
    if (!context)
        return nil;
    id button = MGObjectForSelectorIfAvailable(context, @"likeButton");
    if (button)
        return button;

    id ufiView = [MGUtils getIvarForObj:context name:"_ufiButtonBarView"];
    if (!ufiView)
        ufiView = MGObjectForSelectorIfAvailable(context, @"ufiButtonBarView");
    if (!ufiView)
        return nil;

    return MGObjectForSelectorIfAvailable(ufiView, @"likeButton");
}

static id MGMediaFromContext(id context) {
    if (!context)
        return nil;
    id media = [MGUtils getIvarForObj:context name:"_media"];
    if (media)
        return media;

    media = MGObjectForSelectorIfAvailable(context, @"media");
    if (media)
        return media;

    id viewModel = [MGUtils getIvarForObj:context name:"_cellViewModel_DO_NOT_USE"];
    if (!viewModel)
        viewModel = MGObjectForSelectorIfAvailable(context, @"cellViewModel");
    if (!viewModel)
        return nil;

    return MGObjectForSelectorIfAvailable(viewModel, @"media");
}

static id MGCommentFromContext(id context) {
    if (!context)
        return nil;
    id comment = [MGUtils getIvarForObj:context name:"_commentModel"];
    if (comment)
        return comment;

    comment = [MGUtils getIvarForObj:context name:"_comment"];
    if (comment)
        return comment;

    comment = MGObjectForSelectorIfAvailable(context, @"commentModel");
    if (comment)
        return comment;

    return MGObjectForSelectorIfAvailable(context, @"comment");
}

static BOOL MGFeedLikeIsUnlike(id button, id context) {
    BOOL resolved = NO;
    BOOL liked = MGLikeStateFromControl(button, &resolved);
    if (!resolved) {
        id likeButton = MGLikeButtonFromContext(context);
        liked = MGLikeStateFromControl(likeButton, &resolved);
    }
    if (!resolved) {
        id media = MGMediaFromContext(context);
        liked = MGLikeStateFromModel(media, &resolved);
    }
    return resolved && liked;
}

static BOOL MGCommentLikeIsUnlike(id button, id context) {
    BOOL resolved = NO;
    BOOL liked = MGLikeStateFromControl(button, &resolved);
    if (!resolved) {
        id likeButton = MGLikeButtonFromContext(context);
        liked = MGLikeStateFromControl(likeButton, &resolved);
    }
    if (!resolved) {
        id comment = MGCommentFromContext(context);
        liked = MGLikeStateFromModel(comment, &resolved);
    }
    return resolved && liked;
}

static void MGStoryMarkSeenForInteractionView(UIView *view, NSString *advancePrefKey) {
    if (!view)
        return;
    MGMarkStoryAsSeenForViewWithAdvancePref(view, advancePrefKey);
}

static void MGStoryReplySideEffects(void) {
    if (!MGStoryMarkSeenOnReplyEnabled())
        return;
    UIView *overlay = MGActiveStoryOverlayForInteractions();
    if (!overlay)
        return;
    MGStoryMarkSeenForInteractionView(overlay, @"stories_advance_on_reply_seen");
}

///////////////////////////////////////////////////////////

// Confirmation handlers

// Runs `block` with `flag` raised. A confirmed like re-enters the hooked chain
// (IG forwards one tap through several hooked methods), and the raised flag lets
// those forwarded calls through instead of prompting again.
static void MGRunWithLikeConfirmBypass(BOOL *flag, void (^block)(void)) {
    BOOL previous = *flag;
    *flag = YES;
    @try {
        block();
    } @finally {
        *flag = previous;
    }
}

// Shows the like or unlike prompt and, on Confirm, runs `proceed` with `bypass`
// raised.
static void MGPresentLikeConfirmation(BOOL isUnlike,
                                       NSString *likeTitle,
                                       NSString *likeMessage,
                                       NSString *unlikeTitle,
                                       NSString *unlikeMessage,
                                       BOOL *bypass,
                                       void (^proceed)(void)) {
    void (^confirmed)(void) = [proceed copy];
    MGPresentLikeToggleConfirmation(isUnlike, likeTitle, likeMessage, unlikeTitle, unlikeMessage, ^{
        MGRunWithLikeConfirmBypass(bypass, confirmed);
    });
}

static BOOL MGBypassFeedPostLikeConfirm = NO;

// The reels heart's touch-up-inside action can reach a hooked cell method
// (controlsOverlayControllerDidTapLikeButton:) after the button hook already
// confirmed it, so the confirmed run must pass through untouched.
static BOOL MGBypassReelsLikeConfirm = NO;

// A single comment like tap fans out through a forwarding chain: the Swift
// IGCommentCell handler forwards to IGCommentCellController (and the combined
// like/dislike variants forward to the plain ones). Each link is hooked, so
// without the bypass the user sees a second prompt after confirming the first.
static BOOL MGBypassCommentLikeConfirm = NO;

// The confirm-like pref must never affect the dislike button. Its state update
// enum (dislikeUpdate) is unreliable across builds, so we key off the tapped
// button's accessibility identifier ("comment-dislike-button") / label instead.
static BOOL MGCommentButtonIsDislike(id button) {
    if (![button isKindOfClass:[UIView class]])
        return NO;
    UIView *view = (UIView *)button;
    NSString *identifier = view.accessibilityIdentifier.lowercaseString;
    if ([identifier containsString:@"dislike"])
        return YES;
    NSString *label = view.accessibilityLabel.lowercaseString;
    if ([label containsString:@"dislike"])
        return YES;
    return NO;
}

static void MGConfirmFeedPostLike(id context, id button, void (^proceed)(void)) {
    if (MGBypassFeedPostLikeConfirm || ![MGUtils getBoolPref:@"feed_confirm_post_like"]) {
        proceed();
        return;
    }

    BOOL isUnlike = MGFeedLikeIsUnlike(button, context);
    MGLog(@"General", @"[MartyGram] Confirm feed post %@ triggered", isUnlike ? @"unlike" : @"like");
    MGPresentLikeConfirmation(isUnlike,
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_POST_LIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_LIKE_POST_CONFIRMATION_MESSAGE"),
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_POST_UNLIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_UNLIKE_POST_CONFIRMATION_MESSAGE"),
                               &MGBypassFeedPostLikeConfirm,
                               proceed);
}

// A double tap forwards into the hooked like-button path. It always runs with
// the post-like bypass raised so the button confirmation never stacks on top of
// (or substitutes for) the double-tap one.
static void MGConfirmFeedDoubleTapLike(id context, void (^proceed)(void)) {
    if (![MGUtils getBoolPref:@"feed_confirm_double_tap_like"]) {
        MGRunWithLikeConfirmBypass(&MGBypassFeedPostLikeConfirm, proceed);
        return;
    }

    BOOL isUnlike = MGFeedLikeIsUnlike(nil, context);
    MGLog(@"General", @"[MartyGram] Confirm feed double-tap %@ triggered", isUnlike ? @"unlike" : @"like");
    MGPresentLikeConfirmation(isUnlike,
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_POST_LIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_LIKE_POST_CONFIRMATION_MESSAGE"),
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_POST_UNLIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_UNLIKE_POST_CONFIRMATION_MESSAGE"),
                               &MGBypassFeedPostLikeConfirm,
                               proceed);
}

static void MGConfirmCommentLike(id context, id button, void (^proceed)(void)) {
    if (MGBypassCommentLikeConfirm || MGCommentButtonIsDislike(button) ||
        ![MGUtils getBoolPref:@"general_comments_confirm_like"]) {
        proceed();
        return;
    }

    BOOL isUnlike = MGCommentLikeIsUnlike(button, context);
    MGLog(@"General", @"[MartyGram] Confirm comment %@ triggered", isUnlike ? @"unlike" : @"like");
    MGPresentLikeConfirmation(isUnlike,
                               MGL(@"GENERAL_COMMENTS_CONFIRM_COMMENT_LIKE_TITLE"),
                               MGL(@"FEED_LIKE_CONFIRM_LIKE_COMMENT_CONFIRMATION_MESSAGE"),
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_COMMENT_UNLIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_UNLIKE_COMMENT_CONFIRMATION_MESSAGE"),
                               &MGBypassCommentLikeConfirm,
                               proceed);
}

// The combined like/dislike handlers fire for BOTH the like and the dislike
// button. A nonzero `dislikeUpdate` is a secondary signal that the dislike
// button was tapped (the button-identifier check in MGConfirmCommentLike is the
// primary one); either way the confirm-like pref must not apply.
static void MGConfirmCommentLikeOrDislike(id context, id button, long long dislikeUpdate, void (^proceed)(void)) {
    if (dislikeUpdate != 0) {
        proceed();
        return;
    }
    MGConfirmCommentLike(context, button, proceed);
}

static void MGConfirmReelLike(id context, id button, void (^proceed)(void)) {
    if (MGBypassReelsLikeConfirm || ![MGUtils getBoolPref:@"reels_confirm_like"]) {
        proceed();
        return;
    }

    BOOL isUnlike = MGFeedLikeIsUnlike(button, context);
    MGLog(@"General", @"[MartyGram] Confirm reels %@ triggered", isUnlike ? @"unlike" : @"like");
    MGPresentLikeConfirmation(isUnlike,
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_REEL_LIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_LIKE_REEL_CONFIRMATION_MESSAGE"),
                               MGL(@"FEED_LIKE_CONFIRM_CONFIRM_REEL_UNLIKE_TEXT"),
                               MGL(@"FEED_LIKE_CONFIRM_UNLIKE_REEL_CONFIRMATION_MESSAGE"),
                               &MGBypassReelsLikeConfirm,
                               proceed);
}

static void MGConfirmReelDoubleTapLike(id context, void (^proceed)(void)) {
    if (![MGUtils getBoolPref:@"reels_confirm_double_tap_like"]) {
        proceed();
        return;
    }

    BOOL isUnlike = MGFeedLikeIsUnlike(nil, context);
    MGLog(@"General", @"[MartyGram] Confirm reels double-tap %@ triggered", isUnlike ? @"unlike" : @"like");
    MGPresentLikeToggleConfirmation(isUnlike,
                                     MGL(@"FEED_LIKE_CONFIRM_CONFIRM_REEL_LIKE_TEXT"),
                                     MGL(@"FEED_LIKE_CONFIRM_LIKE_REEL_CONFIRMATION_MESSAGE"),
                                     MGL(@"FEED_LIKE_CONFIRM_CONFIRM_REEL_UNLIKE_TEXT"),
                                     MGL(@"FEED_LIKE_CONFIRM_UNLIKE_REEL_CONFIRMATION_MESSAGE"),
                                     [proceed copy]);
}

///////////////////////////////////////////////////////////

// Liking posts
%group MGLikeConfirmHooks

%hook IGUFIButtonBarView
- (void)_onLikeButtonPressed {
    MGConfirmFeedPostLike(self, nil, ^{ %orig; });
}
- (void)_onLikeButtonPressed:(id)arg1 {
    MGConfirmFeedPostLike(self, arg1, ^{ %orig; });
}
%end
%hook IGFeedItemUFICell
- (void)UFIButtonBarDidTapOnLike:(id)arg1 {
    MGConfirmFeedPostLike(self, arg1, ^{ %orig; });
}
%end
%hook IGFeedItemUFICellConfigurableDelegateImpl
- (void)feedItemUFICellDidTapLikeButton:(id)arg1 {
    MGConfirmFeedPostLike(self, arg1, ^{ %orig; });
}
- (void)_performSingleTapLikeToggle {
    MGConfirmFeedPostLike(self, nil, ^{ %orig; });
}
%end
%hook IGFeedPhotoView
- (void)_onDoubleTap {
    MGConfirmFeedDoubleTapLike(self, ^{ %orig; });
}
- (void)_onDoubleTap:(id)arg1 {
    MGConfirmFeedDoubleTapLike(self, ^{ %orig; });
}
%end
%hook IGVideoPlayerOverlayContainerView
- (void)_handleDoubleTapGesture:(id)arg1 {
    MGConfirmFeedDoubleTapLike(self, ^{ %orig; });
}
// IG 436+ : the Swift-rewritten IGModernFeedVideoOverlays.IGVideoPlayerOverlayContainerView
// dropped the leading underscore from this selector.
- (void)handleDoubleTapGesture:(id)arg1 {
    MGConfirmFeedDoubleTapLike(self, ^{ %orig; });
}
%end

// Liking reels
%hook IGSundialViewerVideoCell
- (void)controlsOverlayControllerDidTapLikeButton:(id)arg1 {
    MGConfirmReelLike(self, arg1, ^{ %orig; });
}
- (void)controlsOverlayControllerDidLongPressLikeButton:(id)arg1 gestureRecognizer:(id)arg2 {
    MGConfirmReelLike(self, arg1, ^{ %orig; });
}
- (void)gestureController:(id)arg1 didObserveDoubleTap:(id)arg2 {
    MGConfirmReelDoubleTapLike(self, ^{ %orig; });
}
%end
%hook IGSundialViewerPhotoCell
- (void)controlsOverlayControllerDidTapLikeButton:(id)arg1 {
    MGConfirmReelLike(self, arg1, ^{ %orig; });
}
- (void)gestureController:(id)arg1 didObserveDoubleTap:(id)arg2 {
    MGConfirmReelDoubleTapLike(self, ^{ %orig; });
}
- (void)swift_photoCell:(id)arg1 didObserveDoubleTapWithLocationInfo:(id)arg2 gestureRecognizer:(id)arg3 {
    MGConfirmReelDoubleTapLike(self, ^{ %orig; });
}
%end
%hook IGSundialViewerCarouselCell
- (void)controlsOverlayControllerDidTapLikeButton:(id)arg1 {
    MGConfirmReelLike(self, arg1, ^{ %orig; });
}
- (void)gestureController:(id)arg1 didObserveDoubleTap:(id)arg2 {
    MGConfirmReelDoubleTapLike(self, ^{ %orig; });
}
- (void)carouselCell:(id)arg1 didObserveDoubleTapWithLocationInfo:(id)arg2 gestureRecognizer:(id)arg3 {
    MGConfirmReelDoubleTapLike(self, ^{ %orig; });
}
%end

// Liking comments
%hook IGCommentCellController
- (void)commentCell:(id)arg1 didTapLikeButton:(id)arg2 {
    MGConfirmCommentLike(arg1, arg2, ^{ %orig; });
}
// IG 436+ (comment dislikes): like taps route through this combined handler.
- (void)commentCell:(id)arg1 didTapLikeOrDislikeButton:(id)arg2 likeButton:(id)arg3 dislikeUpdate:(long long)arg4 {
    // arg2 is the button that was actually tapped (like or dislike); check it so
    // the dislike button is filtered by identifier, not just by dislikeUpdate.
    MGConfirmCommentLikeOrDislike(arg1, arg2, arg4, ^{ %orig; });
}
- (void)commentCell:(id)arg1 didTapLikedByButtonForUser:(id)arg2 {
    MGConfirmCommentLike(nil, nil, ^{ %orig; });
}
- (void)commentCellDidLongPressOnLikeButton:(id)arg1 {
    MGConfirmCommentLike(nil, arg1, ^{ %orig; });
}
- (void)commentCellDidEndLongPressOnLikeButton:(id)arg1 {
    MGConfirmCommentLike(nil, arg1, ^{ %orig; });
}
- (void)commentCellDidDoubleTap:(id)arg1 {
    MGConfirmCommentLike(arg1, nil, ^{ %orig; });
}
%end
%hook IGFeedItemPreviewCommentCell
- (void)_didTapLikeButton {
    MGConfirmCommentLike(self, nil, ^{ %orig; });
}
%end
// IG 436+ : in the comment thread/detail view the like (and like/dislike) tap
// lands on the Swift comment cell (IGCommentCells.IGCommentCell) before it
// forwards to its UFI delegate (IGCommentCellController). Both links are hooked
// so gating works whichever fires; the MGBypassCommentLikeConfirm guard keeps
// the forwarded call from surfacing a second prompt after the first is confirmed.
%hook IGCommentCell
- (void)contentViewDidTapLike:(id)arg1 {
    MGConfirmCommentLike(self, arg1, ^{ %orig; });
}
// Combined like/dislike handler. Unlike the controller variant, this method has
// NO tapped-button parameter — it always receives both the dislike button (arg1)
// and the like button (arg2), whichever was tapped — and `dislikeUpdate` is
// unreliable across builds. So we can't tell here whether the user liked or
// disliked. Pass it straight through: a *like* tap fans out to the plain
// contentViewDidTapLike: above (which confirms with the unambiguous like button),
// while a *dislike* tap fans out to an unhooked dislike handler and never
// surfaces the like-confirm prompt.
- (void)contentViewDidTapLikeOrDislikeButtonWithDislikeButton:(id)arg1 likeButton:(id)arg2 dislikeUpdate:(long long)arg3 {
    return %orig;
}
%end

// Liking stories (newer Instagram builds)
static void (*orig_mgStoryLikeTap)(id, SEL, id);
static void new_mgStoryLikeTap(id self, SEL _cmd, id button) {
    if (![MGUtils getBoolPref:@"stories_confirm_like"]) {
        orig_mgStoryLikeTap(self, _cmd, button);
        if (MGStoryMarkSeenOnLikeEnabled() && [button isKindOfClass:[UIView class]]) {
            MGStoryMarkSeenForInteractionView((UIView *)button, @"stories_advance_on_like_seen");
        }
        return;
    }

    BOOL isSelected = [button isKindOfClass:[UIButton class]] ? [(UIButton *)button isSelected] : NO;
    BOOL isUnlike = !isSelected;

    UIButton *btn = [button isKindOfClass:[UIButton class]] ? (UIButton *)button : nil;
    SEL setLikedSel = NSSelectorFromString(@"setIsLiked:animated:");

    [MGUtils
        showConfirmation:^{
            if (btn) {
                [btn setSelected:isSelected];
                if ([btn respondsToSelector:setLikedSel]) {
                    ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(btn, setLikedSel, isSelected, YES);
                }
            }
            orig_mgStoryLikeTap(self, _cmd, button);
            if (!isUnlike && MGStoryMarkSeenOnLikeEnabled() && [button isKindOfClass:[UIView class]]) {
                MGStoryMarkSeenForInteractionView((UIView *)button, @"stories_advance_on_like_seen");
            }
        }
                   title:(isUnlike ? MGL(@"FEED_LIKE_CONFIRM_CONFIRM_STORY_UNLIKE_TEXT") : MGL(@"FEED_LIKE_CONFIRM_CONFIRM_STORY_LIKE_TEXT"))
                   message:(isUnlike ? MGL(@"FEED_LIKE_CONFIRM_UNLIKE_STORY_CONFIRMATION_MESSAGE") : MGL(@"FEED_LIKE_CONFIRM_LIKE_STORY_CONFIRMATION_MESSAGE"))];

    if (btn) {
        [UIView performWithoutAnimation:^{
            [btn setSelected:!isSelected];
            if ([btn respondsToSelector:setLikedSel]) {
                ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(btn, setLikedSel, !isSelected, NO);
            }
        }];
    }
}

static void MGInstallStoryLikeConfirmHookIfNeeded(void) {
    if (!MGStoryInteractionHooksNeeded()) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = NSClassFromString(@"_TtC22IGStoryLikesController38IGStoryLikesInteractionControllingImpl");
        if (!cls)
            cls = NSClassFromString(@"IGStoryLikesInteractionControllingImpl");
        if (!cls)
            return;

        SEL sel = NSSelectorFromString(@"handleStoryLikeTapWith:");
        if (!class_getInstanceMethod(cls, sel)) {
            sel = NSSelectorFromString(@"handleStoryLikeTapWithButton:");
        }
        if (!class_getInstanceMethod(cls, sel))
            return;

        MSHookMessageEx(cls, sel, (IMP)new_mgStoryLikeTap, (IMP *)&orig_mgStoryLikeTap);
    });
}

%hook IGDirectComposer
- (void)_didTapSend {
    %orig;
    MGStoryReplySideEffects();
}

- (void)_didTapSend:(id)arg {
    %orig;
    MGStoryReplySideEffects();
}

- (void)_send {
    %orig;
    MGStoryReplySideEffects();
}

- (void)_didTapEmojiQuickReactionButton:(id)button {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                %orig;
                if (MGActiveStoryOverlayForInteractions())
                    MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (MGActiveStoryOverlayForInteractions()) {
        %orig;
        MGStoryReplySideEffects();
        return;
    }
    %orig;
}

- (void)_didTapEmojiReactionButton:(id)button {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                %orig;
                if (MGActiveStoryOverlayForInteractions())
                    MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (MGActiveStoryOverlayForInteractions()) {
        %orig;
        MGStoryReplySideEffects();
        return;
    }
    %orig;
}
%end

static void (*orig_storyFooterEmojiQuick)(id, SEL, id, id);
static void MGHookedStoryFooterEmojiQuick(id self, SEL _cmd, id inputView, id button) {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                if (orig_storyFooterEmojiQuick)
                    orig_storyFooterEmojiQuick(self, _cmd, inputView, button);
                MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (orig_storyFooterEmojiQuick)
        orig_storyFooterEmojiQuick(self, _cmd, inputView, button);
    MGStoryReplySideEffects();
}

static void (*orig_storyFooterEmojiReaction)(id, SEL, id, id);
static void MGHookedStoryFooterEmojiReaction(id self, SEL _cmd, id inputView, id button) {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                if (orig_storyFooterEmojiReaction)
                    orig_storyFooterEmojiReaction(self, _cmd, inputView, button);
                MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (orig_storyFooterEmojiReaction)
        orig_storyFooterEmojiReaction(self, _cmd, inputView, button);
    MGStoryReplySideEffects();
}

static void (*orig_storyQuickReaction)(id, SEL, id, id, id);
static void MGHookedStoryQuickReaction(id self, SEL _cmd, id view, id sourceButton, id emoji) {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                if (orig_storyQuickReaction)
                    orig_storyQuickReaction(self, _cmd, view, sourceButton, emoji);
                MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (orig_storyQuickReaction)
        orig_storyQuickReaction(self, _cmd, view, sourceButton, emoji);
    MGStoryReplySideEffects();
}

static void (*orig_storyPrivateEmojiQuick)(id, SEL, id);
static void MGHookedStoryPrivateEmojiQuick(id self, SEL _cmd, id button) {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                if (orig_storyPrivateEmojiQuick)
                    orig_storyPrivateEmojiQuick(self, _cmd, button);
                MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (orig_storyPrivateEmojiQuick)
        orig_storyPrivateEmojiQuick(self, _cmd, button);
    MGStoryReplySideEffects();
}

static void (*orig_directReshareQuickReaction)(id, SEL, id);
static void MGHookedDirectReshareQuickReaction(id self, SEL _cmd, id arg) {
    if (MGStoryQuickReactionConfirmEnabled()) {
        [MGUtils
            showConfirmation:^{
                if (orig_directReshareQuickReaction)
                    orig_directReshareQuickReaction(self, _cmd, arg);
                MGStoryReplySideEffects();
            }
                       title:MGL(@"STORIES_CONFIRMATIONS_CONFIRM_QUICK_REACTION_TITLE")
                     message:MGL(@"FEED_LIKE_CONFIRM_SEND_EMOJI_REACTION_CONFIRMATION_MESSAGE")];
        return;
    }
    if (orig_directReshareQuickReaction)
        orig_directReshareQuickReaction(self, _cmd, arg);
    MGStoryReplySideEffects();
}

static Class MGStoryReplyFooterClass(void) {
    for (NSString *className in @[
             @"IGStoryDefaultFooter.IGStoryFullscreenDefaultFooterView",
             @"IGStoryFullscreenDefaultFooterView"
         ]) {
        Class cls = NSClassFromString(className);
        if (cls)
            return cls;
    }
    return Nil;
}

static void MGInstallStoryReplyHooksIfNeeded(void) {
    if (!MGStoryInteractionHooksNeeded())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class footerClass = MGStoryReplyFooterClass();
        SEL quickSelector = NSSelectorFromString(@"inputView:didTapEmojiQuickReactionButton:");
        if (footerClass && class_getInstanceMethod(footerClass, quickSelector)) {
            MSHookMessageEx(footerClass, quickSelector, (IMP)MGHookedStoryFooterEmojiQuick, (IMP *)&orig_storyFooterEmojiQuick);
        }

        SEL reactionSelector = NSSelectorFromString(@"inputView:didTapEmojiReactionButton:");
        if (footerClass && class_getInstanceMethod(footerClass, reactionSelector)) {
            MSHookMessageEx(footerClass, reactionSelector, (IMP)MGHookedStoryFooterEmojiReaction, (IMP *)&orig_storyFooterEmojiReaction);
        }

        Class quickReactionClass = NSClassFromString(@"IGStoryQuickReactions.IGStoryQuickReactionsController");
        if (!quickReactionClass)
            quickReactionClass = NSClassFromString(@"IGStoryQuickReactionsController");
        SEL quickReactionSelector = NSSelectorFromString(@"quickReactionsView:sourceEmojiButton:didTapEmoji:");
        if (quickReactionClass && class_getInstanceMethod(quickReactionClass, quickReactionSelector)) {
            MSHookMessageEx(quickReactionClass, quickReactionSelector, (IMP)MGHookedStoryQuickReaction, (IMP *)&orig_storyQuickReaction);
        }

        SEL privateQuickSelector = NSSelectorFromString(@"_didTapEmojiQuickReactionButton:");
        if (footerClass && class_getInstanceMethod(footerClass, privateQuickSelector)) {
            MSHookMessageEx(footerClass, privateQuickSelector, (IMP)MGHookedStoryPrivateEmojiQuick, (IMP *)&orig_storyPrivateEmojiQuick);
        }

        Class quickReactionDelegateClass = NSClassFromString(@"_TtC29IGStoryQuickReactionsDelegate33IGStoryQuickReactionsDelegateImpl");
        if (!quickReactionDelegateClass)
            quickReactionDelegateClass = NSClassFromString(@"IGStoryQuickReactionsDelegateImpl");
        SEL directReshareSelector = NSSelectorFromString(@"directReshareMediaReplyFooterViewDidTapQuickReactionEmoji:");
        if (quickReactionDelegateClass && class_getInstanceMethod(quickReactionDelegateClass, directReshareSelector)) {
            MSHookMessageEx(quickReactionDelegateClass, directReshareSelector, (IMP)MGHookedDirectReshareQuickReaction, (IMP *)&orig_directReshareQuickReaction);
        }
    });
}

// DM like button (seems to be hidden)
%hook IGDirectThreadViewController
- (void)_didTapLikeButton {
    %orig;
}
- (void)_didTapLikeButton:(id)arg1 {
    %orig;
}
%end

%end

// The reels heart is a UIControl (IGSundialLikeButton). On recent IG builds it
// reaches the like handler through Swift direct calls, which skip the cell
// hooks above (still the live path on 410), so the reliable choke point is the
// button's own target-action dispatch. Only
// the touch-up-inside action toggles the like; touch-down actions (bounce,
// haptics) pass straight through.
static IMP MGReelsLikeButtonSuperSendAction = NULL;

// One heart tap sends its touch-up-inside action more than once (device logs
// show two sends a few ms apart). Actions that arrive while the prompt is up
// join it, so the user sees one alert and Confirm runs them all together.
static NSMutableArray<void (^)(void)> *MGPendingReelLikeActions = nil;

static void MGRunPendingReelLikeActions(BOOL confirmed) {
    NSArray<void (^)(void)> *actions = MGPendingReelLikeActions;
    MGPendingReelLikeActions = nil;
    if (!confirmed)
        return;
    MGRunWithLikeConfirmBypass(&MGBypassReelsLikeConfirm, ^{
        for (void (^action)(void) in actions)
            action();
    });
}

static void mgReelsLikeButtonSendAction(UIControl *self, SEL _cmd, SEL action, id target, UIEvent *event) {
    void (*superSend)(id, SEL, SEL, id, UIEvent *) = (void (*)(id, SEL, SEL, id, UIEvent *))MGReelsLikeButtonSuperSendAction;
    if (!superSend)
        return;

    NSArray<NSString *> *tapActions = target ? [self actionsForTarget:target forControlEvent:UIControlEventTouchUpInside] : nil;
    BOOL isLikeTap = action && [tapActions containsObject:NSStringFromSelector(action)];
    if (!isLikeTap || MGBypassReelsLikeConfirm || ![MGUtils getBoolPref:@"reels_confirm_like"]) {
        superSend(self, _cmd, action, target, event);
        return;
    }

    __strong UIControl *button = self;
    __strong id strongTarget = target;
    __strong UIEvent *strongEvent = event;
    void (^send)(void) = ^{
        superSend(button, _cmd, action, strongTarget, strongEvent);
    };

    if (MGPendingReelLikeActions) {
        MGLog(@"General", @"[MartyGram] Reels like extra action %@ joined the open prompt", NSStringFromSelector(action));
        [MGPendingReelLikeActions addObject:[send copy]];
        return;
    }
    MGPendingReelLikeActions = [NSMutableArray arrayWithObject:[send copy]];

    BOOL isUnlike = MGFeedLikeIsUnlike(button, nil);
    MGLog(@"General", @"[MartyGram] Reels like button confirm %@ (%@)", isUnlike ? @"unlike" : @"like", NSStringFromSelector(action));
    [MGUtils showConfirmation:^{
        MGRunPendingReelLikeActions(YES);
    }
        cancelHandler:^{
            MGRunPendingReelLikeActions(NO);
        }
        title:MGL(isUnlike ? @"FEED_LIKE_CONFIRM_CONFIRM_REEL_UNLIKE_TEXT" : @"FEED_LIKE_CONFIRM_CONFIRM_REEL_LIKE_TEXT")
        message:MGL(isUnlike ? @"FEED_LIKE_CONFIRM_UNLIKE_REEL_CONFIRMATION_MESSAGE" : @"FEED_LIKE_CONFIRM_LIKE_REEL_CONFIRMATION_MESSAGE")];
}

static void MGInstallReelsLikeButtonHook(void) {
    Class cls = MGResolveIGClass(@"IGSundialViewerUFI.IGSundialLikeButton", nil);
    if (!cls)
        cls = MGResolveIGClass(@"IGSundialCommonUISwift.IGSundialLikeButton", nil);
    MGLog(@"General", @"[MartyGram] Reels like button class %@", cls ? NSStringFromClass(cls) : @"MISSING");
    if (!cls || ![cls isSubclassOfClass:[UIControl class]])
        return;

    SEL sel = @selector(sendAction:to:forEvent:);
    Method own = class_getInstanceMethod(cls, sel);
    Method inherited = class_getInstanceMethod(class_getSuperclass(cls), sel);
    if (!own || !inherited)
        return;

    if (method_getImplementation(own) == method_getImplementation(inherited)) {
        // Inherited from UIControl: add an override that forwards to super.
        MGReelsLikeButtonSuperSendAction = method_getImplementation(inherited);
        class_addMethod(cls, sel, (IMP)mgReelsLikeButtonSendAction, method_getTypeEncoding(inherited));
    } else {
        MSHookMessageEx(cls, sel, (IMP)mgReelsLikeButtonSendAction, &MGReelsLikeButtonSuperSendAction);
    }
}

static void MGInstallReelsLikeButtonHookIfNeeded(void) {
    if (![MGUtils getBoolPref:@"reels_confirm_like"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGInstallReelsLikeButtonHook();
    });
}

void MGInstallLikeConfirmHooksIfNeeded(void) {
    if (![MGUtils getBoolPref:@"feed_confirm_post_like"] &&
        ![MGUtils getBoolPref:@"feed_confirm_double_tap_like"] &&
        ![MGUtils getBoolPref:@"general_comments_confirm_like"] &&
        ![MGUtils getBoolPref:@"reels_confirm_like"] &&
        ![MGUtils getBoolPref:@"reels_confirm_double_tap_like"] &&
        !MGStoryInteractionHooksNeeded()) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGLikeConfirmHooks,
                       IGVideoPlayerOverlayContainerView = MGResolveIGClass(@"IGModernFeedVideoOverlays.IGVideoPlayerOverlayContainerView", @"IGVideoPlayerOverlayContainerView"),
                       IGCommentCell = MGResolveIGClass(@"IGCommentCells.IGCommentCell", @"IGCommentCell"));
    });

    MGInstallStoryLikeConfirmHookIfNeeded();
    MGInstallStoryReplyHooksIfNeeded();
    MGInstallReelsLikeButtonHookIfNeeded();
}
