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

static BOOL MGShouldInterceptProfileLongPress(UILongPressGestureRecognizer *gesture) {
    if (![MGUtils getBoolPref:@"profile_photo_zoom"]) {
        return NO;
    }

    if (!gesture || gesture.state != UIGestureRecognizerStateBegan) {
        return NO;
    }

    UIView *view = gesture.view;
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
