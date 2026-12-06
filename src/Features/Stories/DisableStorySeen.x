#import "../../InstagramHeaders.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Shared/Stories/MGStoryLocalSeen.h"
#import "../../Tweak.h"
#import "../../Utils.h"

static inline BOOL MGShouldBlockStoryAutoAdvance(void) {
    return [MGUtils getBoolPref:@"stories_stop_auto_advance"] && !MGForceStoryAutoAdvance;
}

// Shared by both seen entry points. `viewer` only has to answer `userSession`
// (and optionally `currentViewModel`) for Seen Locally, so the 454+ viewer
// context stands in for the view controller.
static void MGHandleStorySeenReport(id viewer, id sectionController, id item, void (^orig)(void)) {
    BOOL forcedStoryMatches = MGForceMarkStoryAsSeen;
    if (forcedStoryMatches && MGForcedStorySeenMediaPK.length > 0) {
        NSString *mediaPK = MGStoryMediaIdentifier(item);
        forcedStoryMatches = [mediaPK isEqualToString:MGForcedStorySeenMediaPK];
    }

    BOOL shouldBlockSeen = !MGStorySeenReceiptsSessionEnabled() &&
                           MGStoryManualSeenAppliesToContext(MGStoryContextFromMedia(item));
    if (shouldBlockSeen && !forcedStoryMatches) {
        MGLog(@"General", @"[MartyGram] Prevented automatic story seen marking");
        // Keep Seen Locally: the story still turns seen on this device, without
        // the view receipt Instagram's own mark would queue.
        if (MGStoryLocalSeenEnabled())
            MGStoryLocalSeenMarkItem(viewer, sectionController, item);
        return;
    }

    orig();
    if (shouldBlockSeen)
        MGStoryLocalSeenNoteItemSent(viewer, sectionController, item);
}

// Up to 453 the viewer view controller receives the seen callback.
%group MGDisableStorySeenLegacyHooks

%hook IGStoryViewerViewController
- (void)fullscreenSectionController:(id)arg1 didMarkItemAsSeen:(id)arg2 {
    MGHandleStorySeenReport(self, arg1, arg2, ^{
        %orig;
    });
}
%end

%end

// 454+ moved the callback into a dedicated reporter object.
%group MGDisableStorySeenReporterHooks

%hook IGStoryViewerItemSeenReporter
- (void)reportSeenItem:(id)item sectionController:(id)sectionController {
    // IG 455 rewrote the reporter in Swift: the ivar lost its underscore.
    id viewerContext = [MGUtils getIvarForObj:self name:"_viewerContext"];
    if (!viewerContext)
        viewerContext = [MGUtils getIvarForObj:self name:"viewerContext"];
    Class viewerContextClass = NSClassFromString(@"IGStoryViewerContext");
    if (viewerContextClass && viewerContext && ![viewerContext isKindOfClass:viewerContextClass])
        viewerContext = nil;
    MGHandleStorySeenReport(viewerContext, sectionController, item, ^{
        %orig;
    });
}
%end

%end

%group MGDisableStorySeenHooks

%hook IGStoryViewerViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig(animated);
    MGStoryEndSeenReceiptsSessionForViewer((UIViewController *)self);
}
%end

%end

// Auto-advance installs unconditionally and re-checks the pref per item, so the
// toggle works after enabling it mid-session or switching to an account that
// has it on.
%group MGStoryAutoAdvanceHooks

%hook IGStoryFullscreenSectionController
- (void)storyPlayerMediaViewDidPlayToEnd:(id)arg1 {
    if (MGShouldBlockStoryAutoAdvance()) {
        return;
    }

    %orig;
}
%end

%end

// Instagram 450+ can serve a Swift section controller in place of the Objective-C
// one, chosen per account server-side. It receives the same play-to-end callback.
%group MGStoryAutoAdvanceSwiftHooks

%hook MGStoryFullscreenSectionControllerSwift
- (void)storyPlayerMediaViewDidPlayToEnd:(id)arg1 {
    if (MGShouldBlockStoryAutoAdvance()) {
        return;
    }

    %orig;
}
%end

%end

void MGInstallDisableStorySeenHooksIfNeeded(void) {
    static dispatch_once_t advanceOnceToken;
    dispatch_once(&advanceOnceToken, ^{
        // IG 455 folded the Swift twin into a Swift IGStoryFullscreenSectionController,
        // so the plain name no longer resolves and the twin class is gone.
        Class sectionController = MGStoryFullscreenSectionControllerClass();
        if (sectionController)
            %init(MGStoryAutoAdvanceHooks, IGStoryFullscreenSectionController = sectionController);
        Class swiftSectionController = objc_getClass("_TtC39IGStoryFullscreenSectionControllerSwift39IGStoryFullscreenSectionControllerSwift");
        if (swiftSectionController)
            %init(MGStoryAutoAdvanceSwiftHooks, MGStoryFullscreenSectionControllerSwift = swiftSectionController);
    });

    if (!MGStoryManualSeenEnabled() &&
        MGStoryManualSeenUserList(NO).count == 0) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableStorySeenHooks);
        Class viewerClass = objc_getClass("IGStoryViewerViewController");
        if (viewerClass && class_getInstanceMethod(viewerClass, NSSelectorFromString(@"fullscreenSectionController:didMarkItemAsSeen:")))
            %init(MGDisableStorySeenLegacyHooks);
        Class reporterClass = MGStoryViewerItemSeenReporterClass();
        if (reporterClass && class_getInstanceMethod(reporterClass, @selector(reportSeenItem:sectionController:)))
            %init(MGDisableStorySeenReporterHooks, IGStoryViewerItemSeenReporter = reporterClass);
    });
}
