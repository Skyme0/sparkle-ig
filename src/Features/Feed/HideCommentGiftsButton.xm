#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../Utils.h"

#import <objc/message.h>
#import "../../App/MGPerfMeter.h"

static NSString *const kMGHideCommentGiftsButtonPref = @"general_comments_hide_gifts_button";

static inline BOOL MGHideCommentGiftsButtonEnabled(void) {
    return [MGUtils getBoolPref:kMGHideCommentGiftsButtonPref];
}

static BOOL MGViewMatchesCommentGiftButton(UIView *view) {
    if (![view isKindOfClass:[UIControl class]])
        return NO;

    // Language-independent signals first: a gift tap action or the gift glyph asset
    // name. accessibilityLabel ("Gifts button") is localized, so it's the fallback.
    // The primary code path finds this button via the composer's _giftButton /
    // _lazyGiftButton ivar; this matcher only gates the subtree-search fallback.
    if ([MGUtils control:(UIControl *)view hasTapActionContaining:@"gift"])
        return YES;
    if ([view isKindOfClass:UIButton.class]) {
        NSString *iconName = [MGUtils igImageNameForImage:((UIButton *)view).currentImage];
        if ([iconName containsString:@"gift"])
            return YES;
    }

    return [view.accessibilityLabel isEqualToString:@"Gifts button"];
}

static UIView *MGCommentGiftButtonInView(UIView *view, NSUInteger depth) {
    if (!view || depth > 8)
        return nil;
    if (MGViewMatchesCommentGiftButton(view))
        return view;

    for (UIView *subview in view.subviews) {
        UIView *candidate = MGCommentGiftButtonInView(subview, depth + 1);
        if (candidate)
            return candidate;
    }

    return nil;
}

static UIView *MGCommentGiftButtonFromCandidate(id candidate) {
    if (![candidate isKindOfClass:[UIView class]])
        return nil;

    UIView *view = (UIView *)candidate;
    if (MGViewMatchesCommentGiftButton(view))
        return view;

    UIView *nested = MGCommentGiftButtonInView(view, 0);
    return nested ?: view;
}

static UIView *MGCommentComposerGiftButton(UIView *composerView) {
    for (NSString *ivarName in @[ @"_lazyGiftButton", @"_giftButton" ]) {
        UIView *candidate = MGCommentGiftButtonFromCandidate([MGUtils getIvarForObj:composerView name:ivarName.UTF8String]);
        if (candidate)
            return candidate;
    }

    return MGCommentGiftButtonInView(composerView, 0);
}

static void MGSetCommentComposerGiftButtonEnabled(id composerView, BOOL enabled) {
    SEL selector = @selector(setGiftButtonEnabled:);
    if ([composerView respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(composerView, selector, enabled);
    }
}

static void MGHideCommentComposerGiftButton(UIView *composerView) {
    if (!MGHideCommentGiftsButtonEnabled())
        return;

    MGSetCommentComposerGiftButtonEnabled(composerView, NO);

    UIView *giftButton = MGCommentComposerGiftButton(composerView);
    if (!giftButton)
        return;

    CGRect giftFrame = [giftButton.superview convertRect:giftButton.frame toView:composerView];
    giftButton.hidden = YES;
    giftButton.userInteractionEnabled = NO;
    giftButton.alpha = 0.0;

    UIView *textView = [MGUtils getIvarForObj:composerView name:"_growingTextView"];
    UIView *backgroundView = [MGUtils getIvarForObj:composerView name:"_roundedBackgroundImageView"];
    if (![textView isKindOfClass:[UIView class]])
        return;

    CGRect textFrame = [textView.superview convertRect:textView.frame toView:composerView];
    CGFloat trailingTarget = CGRectGetMaxX(giftFrame);
    if (trailingTarget <= CGRectGetMaxX(textFrame) + 1.0)
        return;
    if (CGRectGetMinX(giftFrame) < CGRectGetMaxX(textFrame) - 2.0)
        return;

    CGRect expandedTextFrame = textFrame;
    expandedTextFrame.size.width = trailingTarget - CGRectGetMinX(textFrame);
    textView.frame = [composerView convertRect:expandedTextFrame toView:textView.superview];

    if ([backgroundView isKindOfClass:[UIView class]]) {
        CGRect backgroundFrame = [backgroundView.superview convertRect:backgroundView.frame toView:composerView];
        if (CGRectGetMaxX(backgroundFrame) <= trailingTarget + 1.0 &&
            CGRectGetMinX(backgroundFrame) <= CGRectGetMinX(textFrame) + 2.0) {
            backgroundFrame.size.width = trailingTarget - CGRectGetMinX(backgroundFrame);
            backgroundView.frame = [composerView convertRect:backgroundFrame toView:backgroundView.superview];
        }
    }
}

%group MGHideCommentGiftsButtonHooks

%hook IGCommentComposerView

- (void)setGiftButtonEnabled:(BOOL)enabled {
    %orig(MGHideCommentGiftsButtonEnabled() ? NO : enabled);
}

- (BOOL)giftButtonEnabled {
    if (MGHideCommentGiftsButtonEnabled())
        return NO;
    return %orig;
}

- (void)layoutSubviews {
    MG_PERF_SCOPE(@"HideCommentGiftsButton.layoutSubviews");
    if (MGHideCommentGiftsButtonEnabled()) {
        MGSetCommentComposerGiftButtonEnabled(self, NO);
    }

    %orig;

    MGHideCommentComposerGiftButton((UIView *)self);
}

- (CGSize)sizeThatFits:(CGSize)size {
    if (MGHideCommentGiftsButtonEnabled()) {
        MGSetCommentComposerGiftButtonEnabled(self, NO);
    }

    return %orig(size);
}

%end

%end

extern "C" void MGInstallHideCommentGiftsButtonHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideCommentGiftsButtonHooks);
    });
}
