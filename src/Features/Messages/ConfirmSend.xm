#import "MGStrings.h"
#import "../../Utils.h"
#import <objc/runtime.h>

static NSString *const kMGConfirmSendPref = @"general_confirm_send";

@interface IGTextButton : UIButton
@property (copy, nonatomic) NSString *text;
@end

static NSString *MGGetShareTypeFromController(UIViewController *vc) {
    if (!vc)
        return nil;

    id recipientListVC = nil;
    id delegate = nil;

    // IGDirectShareSheetContainerViewController has recipientListViewController
    if ([vc respondsToSelector:@selector(recipientListViewController)]) {
        recipientListVC = [vc performSelector:@selector(recipientListViewController)];
    }
    if ([vc respondsToSelector:@selector(delegate)]) {
        delegate = [vc performSelector:@selector(delegate)];
    }

    // Try finding the delegate of the recipient list view controller if we don't have delegate yet
    if (!delegate && recipientListVC && [recipientListVC respondsToSelector:@selector(delegate)]) {
        delegate = [recipientListVC performSelector:@selector(delegate)];
    }

    // 1. Check Comment
    id commentIdObj = nil;
    if (delegate)
        commentIdObj = [MGUtils getIvarForObj:delegate name:"_commentId"];
    if (!commentIdObj && recipientListVC)
        commentIdObj = [MGUtils getIvarForObj:recipientListVC name:"_commentId"];
    if (commentIdObj && [commentIdObj isKindOfClass:[NSString class]] && [(NSString *)commentIdObj length] > 0) {
        return @"comment";
    }

    // 2. Check Story
    id storyItem = nil;
    if (delegate)
        storyItem = [MGUtils getIvarForObj:delegate name:"_currentStoryItem"];
    if (!storyItem && recipientListVC)
        storyItem = [MGUtils getIvarForObj:recipientListVC name:"_currentStoryItem"];
    if (storyItem) {
        return @"story";
    }

    // 3. Check Media
    id media = nil;
    if (recipientListVC && [recipientListVC respondsToSelector:@selector(media)]) {
        media = [recipientListVC performSelector:@selector(media)];
    }
    if (!media && delegate) {
        media = [MGUtils getIvarForObj:delegate name:"_media"];
    }
    if (!media && recipientListVC) {
        media = [MGUtils getIvarForObj:recipientListVC name:"_media"];
    }

    if (media) {
        if ([media respondsToSelector:@selector(isClipsMedia)] && [media isClipsMedia]) {
            return @"reel";
        }
        if ([media respondsToSelector:@selector(isIGTVMedia)] && [media isIGTVMedia]) {
            return MGL(@"MESSAGES_CONFIRM_SEND_IGTV_VIDEO_TEXT");
        }
        if ([media respondsToSelector:@selector(isFeedPost)] && [media isFeedPost]) {
            return @"post";
        }
        return @"post";
    }

    // 4. Check SelectedPost (KVC/ivar fallback)
    id selectedPost = nil;
    if (delegate)
        selectedPost = [MGUtils getIvarForObj:delegate name:"_selectedPost"];
    if (!selectedPost && recipientListVC)
        selectedPost = [MGUtils getIvarForObj:recipientListVC name:"_selectedPost"];
    if (selectedPost) {
        if ([selectedPost respondsToSelector:@selector(isClipsMedia)] && [selectedPost isClipsMedia]) {
            return @"reel";
        }
        return @"post";
    }

    // 5. Check other types
    id collection = nil;
    if (delegate)
        collection = [MGUtils getIvarForObj:delegate name:"_collection"];
    if (!collection && recipientListVC)
        collection = [MGUtils getIvarForObj:recipientListVC name:"_collection"];
    if (collection) {
        return MGL(@"MESSAGES_CONFIRM_SEND_COLLECTION_TEXT");
    }

    id audioTrack = nil;
    if (delegate)
        audioTrack = [MGUtils getIvarForObj:delegate name:"_musicTrack"];
    if (!audioTrack && recipientListVC)
        audioTrack = [MGUtils getIvarForObj:recipientListVC name:"_musicTrack"];
    if (audioTrack) {
        return @"audio";
    }

    id location = nil;
    if (delegate)
        location = [MGUtils getIvarForObj:delegate name:"_location"];
    if (!location && recipientListVC)
        location = [MGUtils getIvarForObj:recipientListVC name:"_location"];
    if (location) {
        return @"location";
    }

    id broadcastOwner = nil;
    if (delegate)
        broadcastOwner = [MGUtils getIvarForObj:delegate name:"_broadcastOwner"];
    if (!broadcastOwner && recipientListVC)
        broadcastOwner = [MGUtils getIvarForObj:recipientListVC name:"_broadcastOwner"];
    if (broadcastOwner) {
        return MGL(@"MESSAGES_CONFIRM_SEND_BROADCAST_CHANNEL_TEXT");
    }

    return nil;
}

%group MGConfirmSendHooks

%hook MGBottomButtonsViewClass

- (void)primaryButtonTappedWithButton:(id)button {
    if (![MGUtils getBoolPref:kMGConfirmSendPref]) {
        %orig;
        return;
    }

    if (!button) {
        %orig;
        return;
    }

    // This hook is bound only to the share sheet's bottom-buttons view
    // (IGSharesheetBottomButtonsView), whose primary button IS the
    // Send button — so confirm on any primary tap. (The old send/share title sniff
    // was both redundant and localized, silently disabling confirm on non-English.)

    UIViewController *vc = [MGUtils nearestViewControllerForView:(UIView *)self];
    NSString *contentType = MGGetShareTypeFromController(vc);
    NSString *title = nil;
    NSString *message = nil;
    if (contentType) {
        title = [NSString stringWithFormat:MGL(@"MESSAGES_CONFIRM_SEND_CONFIRM_SENDING_VALUE_FORMAT"), [contentType capitalizedString]];
        message = [NSString stringWithFormat:MGL(@"MESSAGES_CONFIRM_SEND_SEND_VALUE_FORMAT"), contentType];
    } else {
        title = MGL(@"MESSAGES_CONFIRM_SEND_CONFIRM_SEND_TEXT");
        message = MGL(@"MESSAGES_CONFIRM_SEND_SEND_CONFIRMATION_MESSAGE");
    }

    [MGUtils
        showConfirmation:^{
            %orig;
        }
                   title:title
                 message:message];
}

%end

%end // group MGConfirmSendHooks

extern "C" void MGInstallConfirmSendHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // IG 451 moved the share sheet's Swift module from IGShareSheet to IGDirectShareSheetUI.
        Class bottomButtonsViewClass = MGResolveIGClass(@"IGDirectShareSheetUI.IGSharesheetBottomButtonsView", @"IGShareSheet.IGSharesheetBottomButtonsView");
        if (bottomButtonsViewClass) {
            %init(MGConfirmSendHooks, MGBottomButtonsViewClass = bottomButtonsViewClass);
        }
    });
}
