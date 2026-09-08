// Full Last Active — rewrites the chat header presence subtitle
// ("Active 2h ago") into an absolute timestamp ("Active at 1:15 AM").
//
// Instagram already delivers the recipient's exact last-active date to the
// client (the header title view's backing view model carries `lastActiveTime`);
// it just renders it as a relative string. We pull that date out and re-render
// the subtitle. No extra tracking — only the label Instagram already shows is
// reformatted.
//
// Controlled by a single tri-state pref `msgs_last_active_format`:
//   "off"      — feature disabled (hooks not installed)
//   "smart"    — time alone for today, adds the date for older days
//   "datetime" — always shows the date and time
//
// Reciprocity note: this only surfaces presence that Instagram is already
// sending. When your own activity status is off, the server withholds others'
// presence entirely, so there is nothing to reformat — that tie is enforced
// server-side and cannot be undone from the client.

#import "../../InstagramHeaders.h"
#import "MGStrings.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "../../App/MGPerfMeter.h"

// Instagram's presence "Active now" window. Inside it we leave IG's own string
// alone so the live indicator keeps reading "Active now".
static const NSTimeInterval kMGActiveNowWindow = 300.0;

// The feature is on whenever the format pref is anything other than "off".
static BOOL MGLastActiveEnabled(void) {
    NSString *style = [MGUtils getStringPref:@"msgs_last_active_format"] ?: @"off";
    return ![style isEqualToString:@"off"];
}

// Builds a locale-aware absolute timestamp and wraps it in the localized
// "Last active" status. Date order, punctuation and hour cycle come from the
// active MartyGram language rather than English source literals.
static NSString *MGFormattedLastActive(NSDate *date) {
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDate *now = [NSDate date];
    BOOL sameDay = [cal isDate:date inSameDayAsDate:now];
    BOOL sameYear = [cal component:NSCalendarUnitYear fromDate:date] ==
                    [cal component:NSCalendarUnitYear fromDate:now];

    NSString *style = [MGUtils getStringPref:@"msgs_last_active_format"] ?: @"smart";
    NSString *body = nil;
    if ([style isEqualToString:@"smart"] && sameDay) {
        body = [MGUtils mg_formattedTime:date];
    } else {
        body = [MGUtils mg_formattedDateTime:date includingYear:!sameYear];
    }
    if (!body.length)
        return nil;
    return [NSString stringWithFormat:MGL(@"MESSAGES_LAST_ACTIVE_STATUS_FORMAT"), body];
}

// Digs the recipient's last-active date out of the title view. Primary path
// mirrors IG's own wiring (delegate → state provider → thread view model);
// fallbacks probe the title view's own models. All KVC, all guarded — a miss
// just no-ops the feature on that build.
static NSDate *MGCoerceDate(id value) {
    if ([value isKindOfClass:[NSDate class]])
        return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        double t = [value doubleValue];
        if (t > 1e12)
            t /= 1000.0;  // milliseconds → seconds
        if (t > 1e6)
            return [NSDate dateWithTimeIntervalSince1970:t];
    }
    return nil;
}

static NSDate *MGValueForKeyPathSafely(id object, NSString *key) {
    if (!object)
        return nil;
    @try {
        return MGCoerceDate([object valueForKey:key]);
    } @catch (__unused NSException *e) {
    }
    return nil;
}

static NSDate *MGLastActiveDateForTitleView(IGDirectLeftAlignedTitleView *titleView) {
    // Path 1: delegate's state provider view model (IG's own source of truth).
    if ([titleView respondsToSelector:@selector(delegate)]) {
        id delegate = [titleView delegate];
        if (delegate) {
            Ivar spIvar = class_getInstanceVariable([delegate class], "_stateProvider");
            if (spIvar) {
                id stateProvider = object_getIvar(delegate, spIvar);
                SEL vmSel = NSSelectorFromString(@"viewModel");
                if ([stateProvider respondsToSelector:vmSel]) {
                    id viewModel = ((id (*)(id, SEL))objc_msgSend)(stateProvider, vmSel);
                    NSDate *date = MGValueForKeyPathSafely(viewModel, @"lastActiveTime");
                    if (date)
                        return date;
                }
            }
        }
    }

    // Path 2/3: the title view's own models sometimes carry the date directly.
    NSDate *date = MGValueForKeyPathSafely(titleView.titleViewModel, @"lastActiveTime");
    if (date)
        return date;
    if ([titleView respondsToSelector:@selector(_currentSubtitleViewModel)])
        date = MGValueForKeyPathSafely([titleView _currentSubtitleViewModel], @"lastActiveTime");
    return date;
}

// Given the presence string IG produced and the recipient's last-active date,
// builds the "Active at ..." replacement while preserving IG's styling. Returns
// nil (leave IG's string) inside the "Active now" window, when there's nothing
// to format, or when the result would be identical.
static NSAttributedString *MGFormattedPresenceAttributedString(NSAttributedString *orig, NSDate *date) {
    if (!date)
        return nil;
    // Within IG's presence window — let it keep rendering "Active now".
    if ([[NSDate date] timeIntervalSinceDate:date] < kMGActiveNowWindow)
        return nil;

    NSString *formatted = MGFormattedLastActive(date);
    if (!formatted.length)
        return nil;

    // Preserve IG's styling (font/color) so it stays native.
    NSDictionary *attrs = orig.length > 0 ? [orig attributesAtIndex:0 effectiveRange:NULL] : nil;
    NSAttributedString *replacement = [[NSAttributedString alloc] initWithString:formatted attributes:attrs];
    if ([replacement isEqualToAttributedString:orig])
        return nil;
    return replacement;
}

static void MGRewriteLastActiveSubtitle(IGDirectLeftAlignedTitleView *titleView) {
    if (!MGLastActiveEnabled())
        return;
    if (![titleView respondsToSelector:@selector(_currentSubtitleViewModel)])
        return;

    id subtitle = [titleView _currentSubtitleViewModel];
    if (!subtitle)
        return;

    NSDate *date = MGLastActiveDateForTitleView(titleView);
    if (!date)
        return;

    @try {
        id current = [subtitle valueForKey:@"text"];
        if (![current isKindOfClass:[NSAttributedString class]])
            return;
        NSAttributedString *replacement = MGFormattedPresenceAttributedString(current, date);
        if (!replacement)
            return;

        [subtitle setValue:replacement forKey:@"text"];

        // IG reads the subtitle text once before our overwrite lands, so mirror
        // it straight onto the label too.
        Ivar labelIvar = class_getInstanceVariable([titleView class], "_subtitleLabel");
        if (labelIvar) {
            UILabel *label = object_getIvar(titleView, labelIvar);
            if ([label isKindOfClass:[UILabel class]])
                label.attributedText = replacement;
        }
    } @catch (__unused NSException *e) {
    }
}

%group MGFullLastActiveHooks

%hook IGDirectLeftAlignedTitleView

- (void)setTitleViewModel:(id)titleViewModel {
    %orig;
    MGRewriteLastActiveSubtitle(self);
}

- (void)animationCoordinatorDidUpdate:(id)coordinator {
    %orig;
    MGRewriteLastActiveSubtitle(self);
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"FullLastActive.layoutSubviews");
    MGRewriteLastActiveSubtitle(self);
}

%end

%end

void MGInstallFullLastActiveHooksIfEnabled(void) {
    if (!MGLastActiveEnabled())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGFullLastActiveHooks);
    });
}
