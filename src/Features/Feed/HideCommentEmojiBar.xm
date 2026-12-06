#import "../../InstagramHeaders.h"
#import "../../Utils.h"

#import <objc/runtime.h>

static NSString *const kMGHideCommentEmojiBarPref = @"general_comments_hide_emoji_bar";

static inline BOOL MGHideCommentEmojiBarEnabled(void) {
    return [MGUtils getBoolPref:kMGHideCommentEmojiBarPref];
}

// The composer controller reserves a fixed band for the emoji row through its
// stored emojiSelectionViewHeight, whether or not a row is attached. Zeroing it
// lets the composer collapse to its own height.
static void MGZeroCommentComposerEmojiBarHeight(id controller) {
    if (!controller)
        return;

    Ivar ivar = class_getInstanceVariable(object_getClass(controller), "emojiSelectionViewHeight");
    if (!ivar)
        return;

    *(CGFloat *)((uint8_t *)(__bridge void *)controller + ivar_getOffset(ivar)) = 0.0;
}

%group MGHideCommentEmojiBarHooks

// The composer controller hands its quick-reaction row (IGEmojiSelectionView) to
// the composer view through this setter on 410 and current builds. Keeping the
// property nil leaves the row out of the composer's layout.
%hook IGCommentComposerView

- (void)setEmojiBar:(UIView *)emojiBar {
    if (!MGHideCommentEmojiBarEnabled()) {
        %orig;
        return;
    }

    if ([emojiBar isKindOfClass:[UIView class]]) {
        emojiBar.hidden = YES;
        if (emojiBar.superview == (UIView *)self)
            [emojiBar removeFromSuperview];
    }
    %orig(nil);
}

%end

%end

// emojiSelectionViewHeight is a constant assigned in the controller's init, and
// the comment thread reads it when sizing the composer, so it has to be cleared
// as soon as init returns. 410 lacks the trailing commentSheetSessionID argument.
typedef id (*MGCommentComposerInit9)(id, SEL, id, id, id, id, id, id, id, id, id);
typedef id (*MGCommentComposerInit10)(id, SEL, id, id, id, id, id, id, id, id, id, id);
static MGCommentComposerInit9 orig_MGCommentComposerInit9;
static MGCommentComposerInit10 orig_MGCommentComposerInit10;

static void MGCommentComposerControllerDidInit(id controller) {
    if (!MGHideCommentEmojiBarEnabled())
        return;
    MGZeroCommentComposerEmojiBarHeight(controller);
}

static id hook_MGCommentComposerInit9(id self, SEL _cmd, id session, id media, id loggingDelegate, id presenter, id module, id navigationState, id keyboardObserver, id options, id configurations) {
    id result = orig_MGCommentComposerInit9(self, _cmd, session, media, loggingDelegate, presenter, module, navigationState, keyboardObserver, options, configurations);
    MGCommentComposerControllerDidInit(result);
    return result;
}

static id hook_MGCommentComposerInit10(id self, SEL _cmd, id session, id media, id loggingDelegate, id presenter, id module, id navigationState, id keyboardObserver, id options, id configurations, id sessionID) {
    id result = orig_MGCommentComposerInit10(self, _cmd, session, media, loggingDelegate, presenter, module, navigationState, keyboardObserver, options, configurations, sessionID);
    MGCommentComposerControllerDidInit(result);
    return result;
}

extern "C" void MGInstallHideCommentEmojiBarHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideCommentEmojiBarHooks);

        Class controllerClass = objc_getClass("_TtC17IGCommentComposer27IGCommentComposerController");
        if (!controllerClass)
            return;

        SEL init10 = @selector(initWithUserSession:media:loggingDelegate:presentingViewController:analyticsModule:navigationState:keyboardObserver:composerOptions:composerConfigurations:commentSheetSessionID:);
        SEL init9 = @selector(initWithUserSession:media:loggingDelegate:presentingViewController:analyticsModule:navigationState:keyboardObserver:composerOptions:composerConfigurations:);
        if (class_getInstanceMethod(controllerClass, init10))
            MSHookMessageEx(controllerClass, init10, (IMP)hook_MGCommentComposerInit10, (IMP *)&orig_MGCommentComposerInit10);
        if (class_getInstanceMethod(controllerClass, init9))
            MSHookMessageEx(controllerClass, init9, (IMP)hook_MGCommentComposerInit9, (IMP *)&orig_MGCommentComposerInit9);
    });
}
