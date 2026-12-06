#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../Utils.h"

%group MGCopyDescriptionHooks

%hook IGCoreTextView
- (void)didMoveToSuperview {
    %orig;

    if ([MGUtils getBoolPref:@"general_copy_text"]) {
        [self addHandleLongPress];
    }

    return;
}
%new - (void)addHandleLongPress {
UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
longPress.minimumPressDuration = 0.5;
[self addGestureRecognizer:longPress];
}

%new - (void)handleLongPress:(UILongPressGestureRecognizer *)sender {
if (sender.state != UIGestureRecognizerStateBegan)
    return;

// Remove hashtags at end of string
NSRegularExpression *regex =
    [NSRegularExpression regularExpressionWithPattern:@"\\s*(?:#[^\\s]+\\s*)+$"
                                              options:0
                                                error:nil];

NSString *result = [[regex stringByReplacingMatchesInString:self.text
                                                    options:0
                                                      range:NSMakeRange(0, self.text.length)
                                               withTemplate:@""]
    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

MGLog(@"General", @"[MartyGram] Copying description");

// Copy text to system clipboard
UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
pasteboard.string = result;

MGNotify(kMGNotificationCopyDescription, MGL(@"GENERAL_COPY_DESCRIPTION_COPIED_TEXT_CLIPBOARD_TEXT"), nil, @"circle_check_filled", MGNotificationToneSuccess);
}
%end

%end

void MGInstallCopyDescriptionHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"general_copy_text"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGCopyDescriptionHooks);
    });
}
