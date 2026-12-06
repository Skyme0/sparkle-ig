// Sharing from the Edits app into a re-signed Instagram.
//
// Edits renders the video into a container both apps reach through a Meta app
// group, then opens instagram://basel_share naming that file. A sideload signer
// remaps every app group to its own team, so this process is denied the read and
// Instagram's handler gives up without any UI. Nothing can make the file readable
// from here, so this only replaces the silent failure with an explanation. A
// handoff that is readable (stock entitlements) is left alone.

#import "../../InstagramHeaders.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"

#import <UIKit/UIKit.h>

typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

// A cold launch can deliver the same URL through both hooks.
static BOOL mg_editsShareAlertPending = NO;

// The URL names the file but not where it lives, and asking NSFileManager for the
// group container proves nothing: the sideload shim answers that with a private
// stand-in directory. What decides the read is the entitlement this process was
// actually signed with.
static BOOL MGEditsShareHandoffIsReadable(void) {
    static BOOL entitled = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
        if (!task)
            return;
        id groups = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.security.application-groups"), NULL));
        CFRelease(task);
        entitled = [groups isKindOfClass:[NSArray class]] && [(NSArray *)groups containsObject:@"group.com.facebook.family"];
    });
    return entitled;
}

static void MGEditsSharePresentAlert(void) {
    // On a cold launch the URL arrives before there is anything to present from.
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MGEditsSharePresentAlert();
        });
        return;
    }
    mg_editsShareAlertPending = NO;
    [MGIGAlertPresenter presentAlertFromViewController:topMostController()
                                                  title:MGL(@"GENERAL_EDITS_SHARE_UNAVAILABLE_TITLE")
                                                message:MGL(@"GENERAL_EDITS_SHARE_UNAVAILABLE_MESSAGE")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK")
                                                                                style:MGIGAlertActionStyleDefault
                                                                              handler:nil],
                                                ]];
}

// YES when the URL is an Edits handoff this process cannot read.
static BOOL MGEditsShareInterceptURL(NSURL *url) {
    if (![url isKindOfClass:[NSURL class]] ||
        ![url.scheme.lowercaseString isEqualToString:@"instagram"] ||
        ![url.host.lowercaseString isEqualToString:@"basel_share"] ||
        MGEditsShareHandoffIsReadable()) {
        return NO;
    }
    if (!mg_editsShareAlertPending) {
        mg_editsShareAlertPending = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MGEditsSharePresentAlert();
        });
    }
    return YES;
}

%group MGEditsShareFallback

%hook IGAppCoordinator

// Warm opens: the scene delegate forwards its URL contexts here.
- (BOOL)application:(id)application openURL:(NSURL *)url options:(id)options {
    if (MGEditsShareInterceptURL(url))
        return YES;
    return %orig;
}

- (void)scene:(UIScene *)scene willConnectToSession:(id)session options:(UISceneConnectionOptions *)options window:(id)window {
    %orig;
    if (![options isKindOfClass:[UISceneConnectionOptions class]])
        return;
    for (UIOpenURLContext *context in options.URLContexts) {
        MGEditsShareInterceptURL(context.URL);
    }
}

%end

%end

void MGInstallEditsShareFallbackHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (objc_getClass("IGAppCoordinator")) {
            %init(MGEditsShareFallback);
        }
    });
}
