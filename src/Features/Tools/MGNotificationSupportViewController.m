#import "MGNotificationSupportViewController.h"

#import <UIKit/UIKit.h>

#import "../../Settings/MGSetting.h"
#import "../../Settings/MGTopicSettingsSupport.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"
#import "MGNotificationSupport.h"

@interface MGNotificationSupportViewController ()
@property (nonatomic, strong, nullable) MGNotificationSupportReport *report;
@property (nonatomic) BOOL running;
@end

@implementation MGNotificationSupportViewController

- (instancetype)init {
    return [super initWithTitle:MGL(@"TOOLS_NOTIFICATION_SUPPORT_TITLE") sections:@[] reduceMargin:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Coming back from iOS Settings re-checks, so the page never shows stale results.
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(runChecks)
                                               name:UIApplicationWillEnterForegroundNotification
                                             object:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self runChecks];
}

- (void)runChecks {
    if (self.running)
        return;
    self.running = YES;
    if (!self.report)
        [self rebuildSections];
    __weak typeof(self) weakSelf = self;
    [MGNotificationSupport runWithCompletion:^(MGNotificationSupportReport *report) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf)
            return;
        strongSelf.running = NO;
        strongSelf.report = report;
        [strongSelf rebuildSections];
    }];
}

static UIColor *MGStatusColor(MGNotificationCheckStatus status) {
    switch (status) {
    case MGNotificationCheckStatusPass: return [MGUtils MGColor_InstagramSuccess];
    case MGNotificationCheckStatusWarn: return UIColor.systemOrangeColor;
    case MGNotificationCheckStatusFail: return [MGUtils MGColor_InstagramDestructive];
    case MGNotificationCheckStatusInfo: return [MGUtils MGColor_InstagramSecondaryText];
    }
    return [MGUtils MGColor_InstagramSecondaryText];
}

static NSString *MGStatusIconName(MGNotificationCheckStatus status) {
    switch (status) {
    case MGNotificationCheckStatusPass: return @"circle_check";
    case MGNotificationCheckStatusWarn: return @"warning";
    case MGNotificationCheckStatusFail: return @"error";
    case MGNotificationCheckStatusInfo: return @"info";
    }
    return @"info";
}

static NSString *const kMGValueColorKey = @"mgSupportValueColor";

static MGSetting *MGStatusRow(NSString *title, NSString *subtitle, MGNotificationCheckStatus status) {
    MGSetting *row = [MGSetting staticCellWithTitle:title subtitle:subtitle icon:MGSettingsIcon(MGStatusIconName(status))];
    row.iconTintColor = MGStatusColor(status);
    return row;
}

// Title and value side by side behind the status glyph. Anything already
// explained by the verdict keeps its glyph but goes grey.
static MGSetting *MGCheckRow(MGNotificationCheckItem *item) {
    MGSetting *row = [MGSetting valueCellWithTitle:item.title subtitle:item.value icon:MGSettingsIcon(MGStatusIconName(item.status))];
    UIColor *color = item.muted ? [MGUtils MGColor_InstagramTertiaryText] : MGStatusColor(item.status);
    row.iconTintColor = color;
    row.userInfo = @{kMGValueColorKey : color};
    return row;
}

- (void)rebuildSections {
    MGNotificationSupportReport *report = self.report;
    if (!report) {
        [self replaceSections:@[ MGTopicSection(@"", @[ [MGSetting staticCellWithTitle:MGL(@"TOOLS_NOTIFICATION_SUPPORT_CHECKING_TITLE")
                                                                                subtitle:@""
                                                                                    icon:MGSettingsIcon(@"notification")] ],
                                                 nil) ]];
        return;
    }

    NSMutableArray *sections = [NSMutableArray array];

    MGNotificationCheckStatus verdictStatus = report.level == MGNotificationSupportLevelFull      ? MGNotificationCheckStatusPass
                                               : report.level == MGNotificationSupportLevelPartial ? MGNotificationCheckStatusWarn
                                                                                                    : MGNotificationCheckStatusFail;
    // With no notifications at all the title already says it, so the fix is
    // the whole story. Otherwise the detail says what is lost, then the fix.
    NSString *verdictSubtitle = report.verdictDetail;
    if (report.fix.length)
        verdictSubtitle = report.level == MGNotificationSupportLevelNone ? report.fix : [NSString stringWithFormat:@"%@ %@", report.verdictDetail, report.fix];
    MGSetting *verdict = MGStatusRow(report.verdictTitle, verdictSubtitle, verdictStatus);
    verdict.tintColor = MGStatusColor(verdictStatus);
    NSMutableArray *verdictRows = [NSMutableArray arrayWithObject:verdict];
    if (report.permissionNeedsAttention) {
        [verdictRows addObject:[MGSetting buttonCellWithTitle:MGL(@"TOOLS_NOTIFICATION_SUPPORT_OPEN_SETTINGS_TITLE")
                                                      subtitle:nil
                                                          icon:MGSettingsIcon(@"notification")
                                                        action:^{
                                                            NSString *target = UIApplicationOpenSettingsURLString;
                                                            if (@available(iOS 16.0, *))
                                                                target = UIApplicationOpenNotificationSettingsURLString;
                                                            NSURL *url = [NSURL URLWithString:target];
                                                            if (url)
                                                                [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
                                                        }]];
    }
    [sections addObject:MGTopicSection(@"", verdictRows, nil)];

    for (MGNotificationCheckSection *section in report.sections) {
        NSMutableArray *rows = [NSMutableArray array];
        NSMutableArray<NSString *> *notes = [NSMutableArray array];
        for (MGNotificationCheckItem *item in section.items) {
            [rows addObject:MGCheckRow(item)];
            if (item.note.length && !item.muted)
                [notes addObject:[NSString stringWithFormat:MGL(@"TOOLS_NOTIFICATION_SUPPORT_NOTE_FORMAT"), item.title, item.note]];
        }
        NSString *footer = notes.count ? [notes componentsJoinedByString:@"\n"] : nil;
        if (rows.count)
            [sections addObject:MGTopicSection(section.title, rows, footer)];
    }

    __weak typeof(self) weakSelf = self;
    MGSetting *copy = [MGSetting buttonCellWithTitle:MGL(@"TOOLS_NOTIFICATION_SUPPORT_COPY_REPORT_TITLE")
                                              subtitle:nil
                                                  icon:MGSettingsIcon(@"copy")
                                                action:^{
                                                    NSString *text = weakSelf.report.plainTextReport;
                                                    if (!text.length)
                                                        return;
                                                    UIPasteboard.generalPasteboard.string = text;
                                                    MGNotify(kMGNotificationNotificationSupport, MGL(@"TOOLS_NOTIFICATION_SUPPORT_COPIED_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                }];
    [sections addObject:MGTopicSection(@"", @[ copy ], MGL(@"TOOLS_NOTIFICATION_SUPPORT_ACTIONS_FOOTER"))];

    [self replaceSections:sections];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    NSArray *rows = self.sections[indexPath.section][@"rows"];
    MGSetting *row = indexPath.row < (NSInteger)rows.count ? rows[indexPath.row] : nil;
    UIColor *valueColor = [row isKindOfClass:[MGSetting class]] ? row.userInfo[kMGValueColorKey] : nil;
    if ([valueColor isKindOfClass:[UIColor class]] && [cell.contentConfiguration isKindOfClass:[UIListContentConfiguration class]]) {
        UIListContentConfiguration *config = (UIListContentConfiguration *)cell.contentConfiguration;
        config.secondaryTextProperties.color = valueColor;
        cell.contentConfiguration = config;
    }
    return cell;
}

@end
