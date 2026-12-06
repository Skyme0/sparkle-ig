#import "MGNotificationHistoryViewController.h"

#import <UIKit/UIKit.h>

#import "../AssetUtils.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Shared/UI/MGMediaChrome.h"
#import "../Shared/UI/MGNotificationCenter.h"
#import "../Shared/UI/MGNotificationHistory.h"
#import "../Shared/i18n/MGStrings.h"
#import "../Utils.h"
#import "MGSetting.h"
#import "MGTopicSettingsSupport.h"

@interface MGNotificationHistoryViewController ()
// Group id the list is narrowed to, or nil for everything.
@property (nonatomic, copy, nullable) NSString *groupFilter;
@end

@implementation MGNotificationHistoryViewController

- (instancetype)init {
    return [super initWithTitle:MGL(@"NOTIFICATION_HISTORY_TITLE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(historyChanged)
                                               name:kMGNotificationHistoryDidChangeNotification
                                             object:nil];
    [self rebuildSections];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)historyChanged {
    [self rebuildSections];
    [self setupNavigationItems];
}

#pragma mark - Groups

static NSDictionary<NSString *, NSDictionary *> *MGHistoryGroupByIdentifier(void) {
    NSMutableDictionary<NSString *, NSDictionary *> *map = [NSMutableDictionary dictionary];
    for (NSDictionary *group in MGNotificationGroups()) {
        for (NSString *identifier in group[@"identifiers"])
            map[identifier] = group;
    }
    return map;
}

static UIColor *MGHistoryToneColor(MGNotificationTone tone) {
    switch (tone) {
    case MGNotificationToneSuccess: return [MGUtils MGColor_InstagramSuccess];
    case MGNotificationToneError: return [MGUtils MGColor_InstagramDestructive];
    default: return [MGUtils MGColor_InstagramSecondaryText];
    }
}

#pragma mark - Formatting

static NSDateFormatter *MGHistoryDayFormatter(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [MGUtils mg_activeFormattingLocale];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterNoStyle;
        formatter.doesRelativeDateFormatting = YES;
    });
    return formatter;
}

static NSDateFormatter *MGHistoryTimeFormatter(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [MGUtils mg_activeFormattingLocale];
        formatter.dateStyle = NSDateFormatterNoStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
    });
    return formatter;
}

#pragma mark - Sections

- (NSArray<NSDictionary *> *)filteredEntries {
    NSArray<NSDictionary *> *entries = MGNotificationHistoryEntries();
    if (self.groupFilter.length == 0)
        return entries;
    NSDictionary<NSString *, NSDictionary *> *groups = MGHistoryGroupByIdentifier();
    NSMutableArray<NSDictionary *> *filtered = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        if ([groups[entry[kMGNotificationHistoryIdentifierKey]][@"group"] isEqualToString:self.groupFilter])
            [filtered addObject:entry];
    }
    return filtered;
}

- (MGSetting *)rowForEntry:(NSDictionary *)entry {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:[entry[kMGNotificationHistoryDateKey] doubleValue]];
    NSString *time = [MGHistoryTimeFormatter() stringFromDate:date];
    NSString *detail = entry[kMGNotificationHistorySubtitleKey];
    NSString *subtitle = detail.length > 0 ? [NSString stringWithFormat:@"%@ · %@", time, detail] : time;
    MGSetting *row = [MGSetting staticCellWithTitle:entry[kMGNotificationHistoryTitleKey] subtitle:subtitle icon:nil];
    NSString *icon = entry[kMGNotificationHistoryIconKey];
    row.icon = icon.length > 0 ? MGNotificationIconNamed(icon, NO) : nil;
    row.iconTintColor = MGHistoryToneColor((MGNotificationTone)[entry[kMGNotificationHistoryToneKey] unsignedIntegerValue]);
    return row;
}

- (void)rebuildSections {
    NSArray<NSDictionary *> *entries = [self filteredEntries];
    if (entries.count == 0) {
        BOOL recording = [MGUtils getBoolPref:kMGNotificationHistoryEnabledKey];
        MGSetting *empty = [MGSetting staticCellWithTitle:MGL(@"NOTIFICATION_HISTORY_EMPTY_TITLE")
                                                 subtitle:recording ? MGL(@"NOTIFICATION_HISTORY_EMPTY_SUBTITLE")
                                                                    : MGL(@"NOTIFICATION_HISTORY_DISABLED_SUBTITLE")
                                                     icon:MGSettingsIcon(@"notification")];
        [self replaceSections:@[ MGTopicSection(@"", @[ empty ], nil) ]];
        return;
    }

    NSMutableArray *sections = [NSMutableArray array];
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *currentDay = nil;
    NSMutableArray<MGSetting *> *rows = nil;
    for (NSDictionary *entry in entries) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:[entry[kMGNotificationHistoryDateKey] doubleValue]];
        NSDate *day = [calendar startOfDayForDate:date];
        if (!currentDay || ![day isEqualToDate:currentDay]) {
            if (rows.count)
                [sections addObject:MGTopicSection([MGHistoryDayFormatter() stringFromDate:currentDay], rows, nil)];
            currentDay = day;
            rows = [NSMutableArray array];
        }
        [rows addObject:[self rowForEntry:entry]];
    }
    if (rows.count)
        [sections addObject:MGTopicSection([MGHistoryDayFormatter() stringFromDate:currentDay], rows, nil)];
    [self replaceSections:sections];
}

#pragma mark - Navigation items

- (UIMenu *)filterMenu {
    // Only groups that actually have entries are offered.
    NSDictionary<NSString *, NSDictionary *> *groups = MGHistoryGroupByIdentifier();
    NSMutableSet<NSString *> *present = [NSMutableSet set];
    for (NSDictionary *entry in MGNotificationHistoryEntries()) {
        NSString *group = groups[entry[kMGNotificationHistoryIdentifierKey]][@"group"];
        if (group.length)
            [present addObject:group];
    }

    __weak typeof(self) weakSelf = self;
    void (^select)(NSString *) = ^(NSString *group) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf)
            return;
        strongSelf.groupFilter = group;
        [strongSelf rebuildSections];
        [strongSelf setupNavigationItems];
    };

    UIAction *all = [UIAction actionWithTitle:MGL(@"NOTIFICATION_HISTORY_FILTER_ALL")
                                        image:nil
                                   identifier:nil
                                      handler:^(__unused UIAction *action) {
                                          select(nil);
                                      }];
    all.state = self.groupFilter.length == 0 ? UIMenuElementStateOn : UIMenuElementStateOff;

    NSMutableArray<UIMenuElement *> *groupActions = [NSMutableArray array];
    for (NSDictionary *group in MGNotificationGroups()) {
        NSString *groupId = group[@"group"];
        if (![present containsObject:groupId])
            continue;
        UIAction *action = [UIAction actionWithTitle:group[@"title"]
                                               image:[MGAssetUtils menuIconNamed:group[@"iconName"]]
                                          identifier:nil
                                             handler:^(__unused UIAction *a) {
                                                 select(groupId);
                                             }];
        action.state = [self.groupFilter isEqualToString:groupId] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [groupActions addObject:action];
    }

    UIMenu *groupSection = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:groupActions];
    return [UIMenu menuWithTitle:MGL(@"NOTIFICATION_HISTORY_FILTER_TITLE") children:@[ all, groupSection ]];
}

- (void)setupNavigationItems {
    [super setupNavigationItems];
    BOOL hasEntries = MGNotificationHistoryEntries().count > 0;
    UIBarButtonItem *filterItem = MGMediaChromeTopBarMenuButtonItem(@"filter", [self filterMenu], MGL(@"NOTIFICATION_HISTORY_FILTER_TITLE"));
    UIBarButtonItem *clearItem = MGMediaChromeTopBarButtonItemWithTint(@"trash", self, @selector(confirmClear),
                                                                        [MGUtils MGColor_InstagramPrimaryText],
                                                                        MGL(@"NOTIFICATION_HISTORY_CLEAR_TITLE"));
    clearItem.enabled = hasEntries;
    filterItem.enabled = hasEntries;
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ clearItem, filterItem ]);
}

- (void)confirmClear {
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                 title:MGL(@"NOTIFICATION_HISTORY_CLEAR_TITLE")
                                               message:MGL(@"NOTIFICATION_HISTORY_CLEAR_MESSAGE")
                                               actions:@[
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                              style:MGIGAlertActionStyleCancel
                                                                            handler:nil],
                                                   [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                                              style:MGIGAlertActionStyleDestructive
                                                                            handler:^{
                                                                                MGNotificationHistoryClear();
                                                                            }],
                                               ]];
}

@end
