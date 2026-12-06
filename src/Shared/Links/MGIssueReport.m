#import "MGIssueReport.h"

#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <sys/sysctl.h>

#import "../../Tweak.h"
#import "MGWebLinkOpener.h"
#import "../../Utils.h"

// Issue forms are opened by name: blank issues are disabled for this repository, so a
// bare issues/new lands on the template chooser and drops every prefilled field.
static NSString *const kMGIssueBaseURL = @"https://github.com/efibalogh/martygram-ig/issues/new";
static NSString *const kMGIssueBugTemplate = @"1-bug.yaml";
static NSString *const kMGIssueFeatureTemplate = @"2-feat.yaml";

/// The marketing name ("iPhone 16 Pro") from MobileGestalt, which has no public
/// equivalent: UIDevice reports only "iPhone". Private and looked up at runtime, so a
/// missing symbol or a refused key just falls back to the hardware id.
static NSString *MGIssueReportMarketingName(void) {
    void *handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    CFTypeRef (*copyAnswer)(CFStringRef) = handle ? (CFTypeRef (*)(CFStringRef))dlsym(handle, "MGCopyAnswer") : NULL;
    if (!copyAnswer)
        return nil;
    CFTypeRef answer = copyAnswer(CFSTR("marketing-name"));
    if (!answer)
        return nil;
    id value = CFBridgingRelease(answer);
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static NSString *MGIssueReportHardwareModel(void) {
    char model[64] = {0};
    size_t size = sizeof(model);
    if (sysctlbyname("hw.machine", model, &size, NULL, 0) != 0 || model[0] == '\0')
        return nil;
    return [NSString stringWithUTF8String:model];
}

/// "iPhone 16 Pro (iPhone17,1)": the name reads naturally and the id is exact.
static NSString *MGIssueReportDeviceModel(void) {
    NSString *hardware = MGIssueReportHardwareModel();
    NSString *name = MGIssueReportMarketingName();
    if (name.length && hardware.length && ![name isEqualToString:hardware])
        return [NSString stringWithFormat:@"%@ (%@)", name, hardware];
    return name ?: hardware;
}

static NSString *MGIssueReportURLString(NSString *templateName, NSDictionary<NSString *, NSString *> *fields) {
    NSURLComponents *components = [NSURLComponents componentsWithString:kMGIssueBaseURL];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"template" value:templateName]];
    for (NSString *field in [fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (fields[field].length)
            [items addObject:[NSURLQueryItem queryItemWithName:field value:fields[field]]];
    }
    components.queryItems = items;
    return components.URL.absoluteString ?: [NSString stringWithFormat:@"%@?template=%@", kMGIssueBaseURL, templateName];
}

// Only text fields are filled: GitHub ignores link values for dropdowns, so the Area and
// Install Type dropdowns are left for the reporter.
NSString *MGIssueReportBugURLString(void) {
    NSMutableDictionary<NSString *, NSString *> *fields = [NSMutableDictionary dictionary];
    fields[@"info-martygram-version"] = MGVersionString;
    fields[@"info-instagram-version"] = [MGUtils IGVersionString];
    fields[@"info-device"] = MGIssueReportDeviceModel();
    fields[@"info-ios-version"] = UIDevice.currentDevice.systemVersion;
    return MGIssueReportURLString(kMGIssueBugTemplate, fields);
}

NSString *MGIssueReportFeatureURLString(void) {
    return MGIssueReportURLString(kMGIssueFeatureTemplate, @{});
}

static void MGIssueReportOpen(NSString *urlString) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url)
        return;
    UIViewController *presenter = UIApplication.sharedApplication.keyWindow.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed)
        presenter = presenter.presentedViewController;
    MGOpenWebLink(url, MGWebLinkOpenModeInApp, presenter, nil);
}

void MGIssueReportOpenBugForm(void) {
    MGIssueReportOpen(MGIssueReportBugURLString());
}

void MGIssueReportOpenFeatureForm(void) {
    MGIssueReportOpen(MGIssueReportFeatureURLString());
}
