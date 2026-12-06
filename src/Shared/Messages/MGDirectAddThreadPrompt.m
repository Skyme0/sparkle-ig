#import "MGStrings.h"
#import "MGDirectAddThreadPrompt.h"

#import "../../Networking/MGInstagramAPI.h"
#import "../../Utils.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../UI/MGIGAlertPresenter.h"

@implementation MGDirectAddThreadPromptCopy
@end

static void MGDirectAddThreadPresentError(UIViewController *host, NSString *title, NSString *message) {
    [MGIGAlertPresenter presentAlertFromViewController:host
                                                  title:title
                                                message:message
                                                actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK")
                                                                                       style:MGIGAlertActionStyleCancel
                                                                                     handler:nil] ]];
}

// A username is not enough on its own: these lists are keyed by thread, and a user you
// have never messaged has no thread to key on.
static void MGDirectAddThreadResolveThread(UIViewController *host,
                                            MGDirectAddThreadPromptCopy *copy,
                                            NSString *pk,
                                            NSString *username,
                                            NSString *fullName,
                                            NSString *profilePicUrl,
                                            void (^completion)(NSDictionary *entry, NSString *username)) {
    NSString *encodedRecipients = [[NSString stringWithFormat:@"[%@]", pk]
        stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    [MGInstagramAPI sendRequestWithMethod:@"GET"
                                      path:[NSString stringWithFormat:@"direct_v2/threads/get_by_participants/?recipient_users=%@", encodedRecipients]
                                      body:nil
                                completion:^(NSDictionary *threadResponse, NSError *threadError) {
                                    NSDictionary *thread = threadResponse[@"thread"];
                                    NSString *threadId = [thread isKindOfClass:[NSDictionary class]]
                                                             ? MGStringFromValue(thread[@"thread_id"] ?: thread[@"threadId"])
                                                             : nil;
                                    if (threadId.length == 0 || threadError) {
                                        MGDirectAddThreadPresentError(host, copy.errorTitle,
                                                                       [NSString stringWithFormat:copy.noThreadFormat, username]);
                                        return;
                                    }

                                    NSMutableDictionary *userEntry = [@{@"pk" : pk, @"username" : username, @"fullName" : fullName} mutableCopy];
                                    if (profilePicUrl.length > 0)
                                        userEntry[@"profilePicUrl"] = profilePicUrl;
                                    NSDictionary *entry = @{
                                        @"threadId" : threadId,
                                        @"threadName" : MGStringFromValue(thread[@"thread_title"]) ?: username,
                                        @"isGroup" : @(NO),
                                        @"users" : @[ userEntry.copy ],
                                    };

                                    NSString *message = fullName.length > 0
                                                            ? [NSString stringWithFormat:@"@%@ (%@)", username, fullName]
                                                            : [@"@" stringByAppendingString:username];
                                    [MGIGAlertPresenter
                                        presentAlertFromViewController:host
                                                                 title:copy.confirmTitle
                                                               message:message
                                                               actions:@[
                                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                               style:MGIGAlertActionStyleCancel
                                                                                             handler:nil],
                                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_ADD")
                                                                                               style:MGIGAlertActionStyleDefault
                                                                                             handler:^{
                                                                                                 completion(entry, username);
                                                                                             }],
                                                               ]];
                                }];
}

static void MGDirectAddThreadLookupUsername(UIViewController *host,
                                             MGDirectAddThreadPromptCopy *copy,
                                             NSString *rawUsername,
                                             void (^completion)(NSDictionary *entry, NSString *username)) {
    NSString *username = [MGUtils usernameFromUserInput:rawUsername];
    if (username.length == 0) {
        MGDirectAddThreadPresentError(host, copy.errorTitle, MGL(@"NETWORK_INSTAGRAM_API_INVALID_USERNAME_TEXT"));
        return;
    }

    [MGInstagramAPI resolveUserForUsername:username
                                 completion:^(NSDictionary *user, NSError *error) {
                                     if (![user isKindOfClass:[NSDictionary class]] || error) {
                                         MGDirectAddThreadPresentError(host, copy.errorTitle,
                                                                        [NSString stringWithFormat:copy.userNotFoundFormat, username]);
                                         return;
                                     }
                                     NSString *pk = MGStringFromValue(user[@"pk"] ?: user[@"id"]);
                                     if (pk.length == 0) {
                                         MGDirectAddThreadPresentError(host, copy.errorTitle, copy.unresolvedUserText);
                                         return;
                                     }
                                     MGDirectAddThreadResolveThread(host,
                                                                     copy,
                                                                     pk,
                                                                     MGStringFromValue(user[@"username"]) ?: username,
                                                                     MGStringFromValue(user[@"full_name"] ?: user[@"fullName"]) ?: @"",
                                                                     MGStringFromValue(user[@"profile_pic_url"] ?: user[@"profile_pic_url_hd"]),
                                                                     completion);
                                 }];
}

void MGDirectPresentAddThreadPrompt(UIViewController *host,
                                     MGDirectAddThreadPromptCopy *copy,
                                     void (^completion)(NSDictionary *entry, NSString *username)) {
    if (!host || !copy || !completion)
        return;
    [MGIGAlertPresenter presentTextInputAlertFromViewController:host
                                                           title:copy.promptTitle
                                                         message:copy.promptMessage
                                                     placeholder:MGL(@"INSTANTS_INSTANTS_AUTO_SAVE_USERNAME_TEXT")
                                                     initialText:nil
                                                 autocapitalized:NO
                                                    confirmTitle:MGL(@"PROFILE_PROFILE_ANALYZER_LIST_SEARCH_TEXT")
                                                     cancelTitle:MGL(@"VC_BTN_CANCEL")
                                                    confirmStyle:MGIGAlertActionStyleDefault
                                                    confirmBlock:^(NSString *text) {
                                                        MGDirectAddThreadLookupUsername(host, copy, text, completion);
                                                    }
                                                     cancelBlock:nil];
}
