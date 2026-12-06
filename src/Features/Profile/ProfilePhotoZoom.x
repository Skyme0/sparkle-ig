#import "../../InstagramHeaders.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryOriginController.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/MediaPreview/MGFullScreenMediaPlayer.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <substrate.h>

@interface IGProfileAvatarView : UIView
@end

@interface IGProfilePhotoView : UIView
@end

static id MGObjectForSelector(id target, NSString *selectorName) {
    if (!target || !selectorName.length)
        return nil;

    SEL selector = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:selector])
        return nil;

    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

static id MGUserFromViewHierarchy(UIView *view) {
    if (!view)
        return nil;

    id user = MGObjectForSelector(view, @"user");
    if (user && [user respondsToSelector:@selector(username)])
        return user;

    user = MGObjectForSelector(view, @"userGQL");
    if (user && [user respondsToSelector:@selector(username)])
        return user;

    id profilePicImageView = MGObjectForSelector(view, @"profilePicImageView");
    if (!profilePicImageView) {
        profilePicImageView = [MGUtils getIvarForObj:view name:"_profilePicImageView"];
    }
    user = MGObjectForSelector(profilePicImageView, @"user");
    if (user && [user respondsToSelector:@selector(username)])
        return user;

    UIViewController *ancestorController = [MGUtils viewControllerForAncestralView:view];
    user = MGObjectForSelector(ancestorController, @"user");
    if (user && [user respondsToSelector:@selector(username)])
        return user;

    user = MGObjectForSelector(ancestorController, @"userGQL");
    if (user && [user respondsToSelector:@selector(username)])
        return user;

    UIResponder *responder = view;
    while ((responder = [responder nextResponder])) {
        user = MGObjectForSelector(responder, @"user");
        if (user && [user respondsToSelector:@selector(username)])
            return user;

        user = MGObjectForSelector(responder, @"userGQL");
        if (user && [user respondsToSelector:@selector(username)])
            return user;
    }

    return nil;
}

static NSString *MGUsernameFromIGUser(id user) {
    if (!user) {
        return nil;
    }
    id name = nil;
    @try {
        name = [user valueForKey:@"username"];
    } @catch (__unused NSException *e) {
    }
    if ([name isKindOfClass:[NSString class]] && [(NSString *)name length] > 0) {
        return (NSString *)name;
    }
    return nil;
}

static NSURL *MGImageURLFromViewHierarchy(UIView *view) {
    Class igImageViewClass = NSClassFromString(@"IGImageView");
    if (igImageViewClass && [view isKindOfClass:igImageViewClass]) {
        IGImageView *iv = (IGImageView *)view;
        if (iv.imageSpecifier && iv.imageSpecifier.url) {
            return iv.imageSpecifier.url;
        }
    }
    for (UIView *sub in view.subviews) {
        NSURL *url = MGImageURLFromViewHierarchy(sub);
        if (url)
            return url;
    }
    return nil;
}

// Demangled: IGProfileStoryViewerPresenter.IGProfileStoryPresenter
static Class MGProfileStoryPresenterClass(void) {
    return objc_getClass("_TtC29IGProfileStoryViewerPresenter23IGProfileStoryPresenter");
}

// Zoom only applies to the profile page header. Avatars elsewhere (explore,
// feed, comments) keep IG's own long press, which is usually the story peek.
static UIViewController *MGProfileControllerForView(UIView *view) {
    Class profileControllerClass = NSClassFromString(@"IGProfileViewController");
    if (!profileControllerClass || !view)
        return nil;
    for (UIViewController *controller = [MGUtils viewControllerForAncestralView:view]; controller; controller = controller.parentViewController) {
        if ([controller isKindOfClass:profileControllerClass])
            return controller;
    }
    return nil;
}

// The profile header uses the same long press for story peek and for the photo.
// When story peek is unlocked and the avatar shows a story ring, IG's peek owns
// the gesture, and the photo zoom moves into the peek's "View profile picture"
// row (see the presenter hook below).
static BOOL MGProfileStoryPeekOwnsLongPress(UIView *view) {
    if (![MGUtils getBoolPref:@"stories_unlock_preview"] || !MGProfileStoryPresenterClass())
        return NO;

    UIViewController *controller = MGProfileControllerForView(view);
    if (!controller)
        return NO;

    UIView *photoView = MGObjectForSelector(view, @"profilePhotoView") ?: view;
    SEL hasRing = NSSelectorFromString(@"hasAnyStoryRing");
    for (UIView *candidate = photoView; candidate; candidate = candidate.superview) {
        if ([candidate respondsToSelector:hasRing])
            return ((BOOL (*)(id, SEL))objc_msgSend)(candidate, hasRing);
        if (candidate == controller.view)
            break;
    }
    return NO;
}

static BOOL MGShowProfilePhotoZoomFromView(UIView *view) {
    if (!view) {
        return NO;
    }

    id user = MGUserFromViewHierarchy(view);
    NSURL *url = [MGUtils getBestProfilePictureURLForUser:user];
    if (!url) {
        url = MGImageURLFromViewHierarchy(view);
    }
    if (!url) {
        return NO;
    }

    NSString *username = MGUsernameFromIGUser(user);
    MGGallerySaveMetadata *meta = [[MGGallerySaveMetadata alloc] init];
    meta.source = (int16_t)MGGallerySourceProfile;
    [MGGalleryOriginController populateProfileMetadata:meta username:username user:user];

    UIViewController *presentingController = [MGUtils viewControllerForAncestralView:view];
    [MGFullScreenMediaPlayer showRemoteImageURL:url
                                        metadata:meta
                                  playbackSource:MGFullScreenPlaybackSourceProfile
                                      sourceView:view
                                      controller:presentingController
                                   pausePlayback:nil
                                  resumePlayback:nil];
    return YES;
}

static BOOL MGShouldInterceptProfileLongPress(UILongPressGestureRecognizer *gesture) {
    if (![MGUtils getBoolPref:@"profile_photo_zoom"]) {
        return NO;
    }

    if (!gesture || gesture.state != UIGestureRecognizerStateBegan || !gesture.view) {
        return NO;
    }

    if (!MGProfileControllerForView(gesture.view) || MGProfileStoryPeekOwnsLongPress(gesture.view)) {
        return NO;
    }

    return MGShowProfilePhotoZoomFromView(gesture.view);
}

static id MGProfilePhotoZoomBlock(id original, UIView *view) {
    if (!view)
        return original;
    void (^fallback)(void) = original;
    __weak UIView *weakView = view;
    return [^{
        if ([MGUtils getBoolPref:@"profile_photo_zoom"] && MGShowProfilePhotoZoomFromView(weakView))
            return;
        if (fallback)
            fallback();
    } copy];
}

static void (*orig_coinFlipLongPress)(id, SEL, UILongPressGestureRecognizer *);
static void MGHookedCoinFlipLongPress(id self, SEL _cmd, UILongPressGestureRecognizer *gesture) {
    if (MGShouldInterceptProfileLongPress(gesture)) {
        return;
    }

    if (orig_coinFlipLongPress) {
        orig_coinFlipLongPress(self, _cmd, gesture);
    }
}

%group MGProfilePhotoZoomHooks

%hook IGProfileAvatarView
- (void)_profilePictureLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (MGShouldInterceptProfileLongPress(gesture)) {
        return;
    }

    %orig;
}
%end

%hook IGProfilePhotoView
- (void)_profilePictureLongPress:(UILongPressGestureRecognizer *)gesture {
    if (MGShouldInterceptProfileLongPress(gesture)) {
        return;
    }

    %orig;
}
%end

// When story peek owns the long press (see MGProfileStoryPeekOwnsLongPress) but
// Instagram then declines to peek for this account, it falls back to its own
// expanded picture through this delegate callback. Showing the zoom here keeps a
// long press on a story ring from ever landing on Instagram's viewer.
%hook IGProfileViewController
- (void)profileAvatarActionsController:(id)controller showExpandedProfilePicFrom:(id)from isLongPress:(BOOL)isLongPress {
    if (isLongPress && [MGUtils getBoolPref:@"profile_photo_zoom"]) {
        UIView *sourceView = [from isKindOfClass:[UIView class]] ? from : self.view;
        if (MGShowProfilePhotoZoomFromView(sourceView))
            return;
    }
    %orig;
}
%end

// The profile story peek's "View profile picture" row, and the expanded photo IG
// falls back to when a peek cannot load, both open the zoom instead.
%hook _TtC29IGProfileStoryViewerPresenter23IGProfileStoryPresenter
- (void)showStoryPeekFromView:(UIView *)view storyViewModel:(id)model showExpandedPicFallbackHandler:(id)fallback onFollowUser:(id)onFollow onViewProfilePicture:(id)onViewProfilePicture {
    UIView *sourceView = [view isKindOfClass:[UIView class]] ? view : nil;
    %orig(view, model, MGProfilePhotoZoomBlock(fallback, sourceView), onFollow, MGProfilePhotoZoomBlock(onViewProfilePicture, sourceView));
}
%end

%end

void MGInstallProfilePhotoZoomHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"profile_photo_zoom"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGProfilePhotoZoomHooks);

        Class coinFlipClass = NSClassFromString(@"IGProfilePhotoCoinFlipUI.IGProfilePhotoCoinFlipView");
        SEL selector = NSSelectorFromString(@"viewLongPressedWithGesture:");

        if (coinFlipClass && class_getInstanceMethod(coinFlipClass, selector)) {
            MSHookMessageEx(coinFlipClass,
                            selector,
                            (IMP)MGHookedCoinFlipLongPress,
                            (IMP *)&orig_coinFlipLongPress);
        }
    });
}
