#import "MGWebLinkOpener.h"

#import <SafariServices/SafariServices.h>

#import "../../Utils.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../i18n/MGStrings.h"

NSString *const MGWebLinkOpenModeInstagram = @"instagram";
NSString *const MGWebLinkOpenModeInApp = @"in_app";
NSString *const MGWebLinkOpenModeSafari = @"safari";
NSString *const MGWebLinkOpenModeAsk = @"ask";

NSString *MGLinkOpeningModeSetting(void) {
    NSString *mode = [MGUtils getStringPref:@"general_link_opening_mode"];
    return mode.length > 0 ? mode : @"default";
}

NSString *MGBrowserLinkOpeningMode(void) {
    NSString *mode = MGLinkOpeningModeSetting();
    return [mode isEqualToString:@"default"] ? MGWebLinkOpenModeInstagram : mode;
}

NSString *MGTappableLinkOpeningMode(void) {
    NSString *mode = MGLinkOpeningModeSetting();
    return [mode isEqualToString:@"default"] ? MGWebLinkOpenModeInApp : mode;
}

BOOL MGWebLinkIsWebURL(NSURL *url) {
    NSString *scheme = url.scheme.lowercaseString;
    return url.host.length > 0 && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]);
}

static BOOL MGWebLinkHostMatches(NSString *host, NSArray<NSString *> *domains) {
    NSString *lowered = host.lowercaseString;
    for (NSString *domain in domains) {
        if ([lowered isEqualToString:domain] || [lowered hasSuffix:[@"." stringByAppendingString:domain]])
            return YES;
    }
    return NO;
}

BOOL MGWebLinkIsMetaOwnedURL(NSURL *url) {
    static NSArray<NSString *> *domains;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        domains = @[ @"instagram.com", @"facebook.com", @"fb.com", @"fb.me", @"meta.com", @"messenger.com", @"threads.net", @"threads.com", @"whatsapp.com" ];
    });
    return url.host.length > 0 && MGWebLinkHostMatches(url.host, domains);
}

// l.instagram.com/?u=<destination>&e=<click token>, and Facebook's equivalents.
static NSURL *MGWebLinkUnwrappedRedirect(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    if (![host isEqualToString:@"l.instagram.com"] && ![host isEqualToString:@"l.facebook.com"] && ![host isEqualToString:@"lm.facebook.com"])
        return url;
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in components.queryItems) {
        if (![item.name isEqualToString:@"u"] || item.value.length == 0)
            continue;
        NSURL *destination = [NSURL URLWithString:item.value];
        return MGWebLinkIsWebURL(destination) ? destination : url;
    }
    return url;
}

static BOOL MGWebLinkIsTrackingQueryItem(NSString *name) {
    static NSSet<NSString *> *names;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = [NSSet setWithArray:@[ @"fbclid", @"igsh", @"igshid", @"ig_rid", @"ig_mid", @"mibextid", @"gclid", @"aem" ]];
    });
    NSString *lowered = name.lowercaseString;
    return [names containsObject:lowered] || [lowered hasPrefix:@"utm_"];
}

NSURL *MGWebLinkCleanedURL(NSURL *url) {
    if (!MGWebLinkIsWebURL(url))
        return url;
    NSURL *destination = MGWebLinkUnwrappedRedirect(url);
    NSURLComponents *components = [NSURLComponents componentsWithURL:destination resolvingAgainstBaseURL:NO];
    // Percent-encoded items keep the original encoding, so a literal %2B is not
    // rewritten to a bare + that the site would read as a space.
    NSArray<NSURLQueryItem *> *items = components.percentEncodedQueryItems;
    if (items.count == 0)
        return destination;

    NSMutableArray<NSURLQueryItem *> *kept = [NSMutableArray arrayWithCapacity:items.count];
    for (NSURLQueryItem *item in items) {
        if (!MGWebLinkIsTrackingQueryItem(item.name.stringByRemovingPercentEncoding ?: item.name))
            [kept addObject:item];
    }
    if (kept.count == items.count)
        return destination;
    components.percentEncodedQueryItems = kept.count > 0 ? kept : nil;
    return components.URL ?: destination;
}

static void MGPresentSafariViewController(NSURL *url, UIViewController *presenter) {
    if (!presenter || !presenter.view.window) {
        MGLog(@"Links", @"No presenter for in-app browser, handing off to Safari host=%@", url.host ?: @"(none)");
        [MGUtils openURL:url];
        return;
    }
    SFSafariViewControllerConfiguration *configuration = [SFSafariViewControllerConfiguration new];
    configuration.entersReaderIfAvailable = NO;
    SFSafariViewController *browser = [[SFSafariViewController alloc] initWithURL:url configuration:configuration];
    browser.dismissButtonStyle = SFSafariViewControllerDismissButtonStyleClose;
    [presenter presentViewController:browser animated:YES completion:nil];
}

void MGOpenWebLink(NSURL *url, NSString *mode, UIViewController *presenter, dispatch_block_t instagramHandler) {
    if (!MGWebLinkIsWebURL(url)) {
        MGLog(@"Links", @"Refusing to open non-web URL scheme=%@", url.scheme ?: @"(none)");
        return;
    }

    if ([mode isEqualToString:MGWebLinkOpenModeInstagram] && instagramHandler) {
        instagramHandler();
        return;
    }
    if ([mode isEqualToString:MGWebLinkOpenModeSafari]) {
        if (![MGUtils openURL:url])
            MGLog(@"Links", @"Safari handoff rejected host=%@", url.host ?: @"(none)");
        return;
    }
    if (![mode isEqualToString:MGWebLinkOpenModeAsk] || !presenter) {
        MGPresentSafariViewController(url, presenter);
        return;
    }

    NSMutableArray<MGIGAlertAction *> *actions = [NSMutableArray array];
    [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"COMMON_LINK_OPEN_IN_APP_BROWSER_TEXT")
                                                   style:MGIGAlertActionStyleDefault
                                                 handler:^{
                                                     MGPresentSafariViewController(url, presenter);
                                                 }]];
    [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"COMMON_LINK_OPEN_SAFARI_TEXT")
                                                   style:MGIGAlertActionStyleDefault
                                                 handler:^{
                                                     if (![MGUtils openURL:url])
                                                         MGLog(@"Links", @"Safari handoff rejected host=%@", url.host ?: @"(none)");
                                                 }]];
    if (instagramHandler) {
        [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"COMMON_LINK_OPEN_INSTAGRAM_BROWSER_TEXT")
                                                       style:MGIGAlertActionStyleDefault
                                                     handler:instagramHandler]];
    }
    [actions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                   style:MGIGAlertActionStyleCancel
                                                 handler:nil]];
    [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                        title:MGL(@"COMMON_LINK_OPEN_SHEET_TITLE")
                                                      message:url.host
                                                      actions:actions];
}
