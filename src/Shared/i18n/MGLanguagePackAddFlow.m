//  MGLanguagePackAddFlow.m

#import "MGLanguagePackAddFlow.h"
#import "MGLanguagePackURLImporter.h"
#import "MGLanguageCatalogViewController.h"
#import "MGLanguagePack.h"
#import "MGStrings.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGNotificationCenter.h"
#import "../../Settings/MGLanguagePicker.h"   // MGLanguageDisplayName

@implementation MGLanguagePackAddFlow

+ (void)presentURLPromptFrom:(UIViewController *)presenter
                    onImport:(nullable void (^)(NSString *))onImport {
    if (!presenter) return;
    // Instagram's own text-input alert, so the one place MartyGram asks for a URL looks like every
    // other prompt in the app rather than a stock UIAlertController.
    //
    // Deliberately NOT seeding the field from UIPasteboard: reading .string fires the system
    // "<App> pasted from …" banner unprompted, and would let whatever is on the clipboard become the
    // download URL. The user pastes with the normal keyboard affordance instead.
    [MGIGAlertPresenter presentTextInputAlertFromViewController:presenter
                                                           title:MGL(@"LANGUAGE_PACK_URL_PROMPT_TITLE")
                                                         message:MGL(@"LANGUAGE_PACK_URL_PROMPT_MESSAGE")
                                                     placeholder:MGL(@"LANGUAGE_PACK_URL_PROMPT_PLACEHOLDER")
                                                     initialText:nil
                                                 autocapitalized:NO
                                                    confirmTitle:MGL(@"ALERT_ACTION_INSTALL")
                                                     cancelTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                    confirmStyle:MGIGAlertActionStyleDefault
                                                    confirmBlock:^(NSString *text) {
        NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSURL *url = trimmed.length ? [NSURL URLWithString:trimmed] : nil;
        [self downloadURL:url from:presenter onImport:onImport];
    }
                                                     cancelBlock:nil];
}

+ (void)downloadURL:(NSURL *)url from:(UIViewController *)presenter onImport:(nullable void (^)(NSString *))onImport {
    if (!url) {  // e.g. the pasted text wasn't a URL at all
        [self presentError:MGL(@"LANGUAGE_PACK_URL_INVALID") from:presenter];
        return;
    }
    __weak UIViewController *weakPresenter = presenter;
    __block MGLanguagePackURLImporter *importer = nil;
    __block BOOL cancelledByUser = NO;
    // A progress pill rather than a modal alert: downloading a pack is background work, and blocking
    // the screen behind a dialog for it means the user cannot keep reading the settings underneath.
    // The pill also owns its own Cancel, so there is no second dismissal to sequence against.
    MGNotificationPillView *pill = MGNotifyProgress(kMGNotificationLanguagePackUpdate,
                                                      MGL(@"LANGUAGE_PACK_DOWNLOADING"),
                                                      ^{
        cancelledByUser = YES;
        [importer cancel];
    });
    importer = [MGLanguagePackURLImporter importFromURL:url
                                          expectedSHA256:nil
                                                progress:^(double fraction) {
        [pill setProgress:(float)fraction animated:YES];
    }
                                              completion:^(MGLanguagePack *pack, NSError *error) {
        [pill dismiss];
        // Domain-qualified: a code 7 from importPackAtURL:'s own error domain must NOT be mistaken
        // for our Cancelled and silently swallow a real failure.
        BOOL wasCancel = [error.domain isEqualToString:MGLanguagePackURLImportErrorDomain]
                         && error.code == MGLanguagePackURLImportErrorCancelled;
        if (pack) {
            MGNotify(kMGNotificationLanguagePackUpdate, MGL(@"LANGUAGE_PACK_INSTALLED_TOAST"),
                      MGLanguageDisplayName(pack.code), @"translate",
                      MGNotificationToneForIconResource(@"translate"));
            if (onImport) onImport(pack.code);
            return;
        }
        if (cancelledByUser || wasCancel) return;
        UIViewController *strongPresenter = weakPresenter;
        if (strongPresenter)
            [self presentError:(error.localizedDescription ?: MGL(@"LANGUAGE_PACK_DOWNLOAD_FAILED")) from:strongPresenter];
    }];
}

+ (void)presentCatalogFrom:(UIViewController *)presenter onImport:(nullable void (^)(NSString *))onImport {
    if (!presenter) return;
    MGLanguageCatalogViewController *catalog = [MGLanguageCatalogViewController new];
    catalog.onInstall = onImport;
    if (presenter.navigationController) {
        [presenter.navigationController pushViewController:catalog animated:YES];
        return;
    }
    // Standing on its own it is still a MartyGram sheet, so it wears MartyGram's chrome rather than a
    // bare navigation bar. This path only runs if the caller was presented without one.
    MGChromeNavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:catalog];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    catalog.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:catalog
                                                      action:@selector(dismissCatalog)];
    [presenter presentViewController:nav animated:YES completion:nil];
}

+ (void)presentError:(NSString *)message from:(UIViewController *)presenter {
    [MGIGAlertPresenter presentAlertFromViewController:presenter
                                                  title:MGL(@"LANGUAGE_PACK_IMPORT_ERROR_TITLE")
                                                message:message
                                                actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK")
                                                                                       style:MGIGAlertActionStyleCancel
                                                                                     handler:nil] ]];
}

@end
