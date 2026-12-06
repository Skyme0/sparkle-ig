#import "../Utils.h"
#import "MGSetting.h"
#import "TweakSettings.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGSettingsViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating>

- (instancetype)initWithTitle:(NSString *)title sections:(NSArray *)sections reduceMargin:(BOOL)reduceMargin;
- (instancetype)init;

@property (nonatomic, strong, readonly) UITableView *tableView;
@property (nonatomic, strong, readonly) NSArray *sections;

@property (nonatomic, assign) BOOL searchesAllSettings;

/// Table style for this page. Defaults to UITableViewStyleInsetGrouped; override
/// to return UITableViewStylePlain for a flat, edge-to-edge list.
- (UITableViewStyle)preferredTableViewStyle;

- (void)switchChanged:(UISwitch *)sender;
- (void)stepperChanged:(UIStepper *)sender;
/// Applies a menu selection to its `defaultsKey`. Exposed so pages whose rows depend
/// on a menu's value (titles, footers) can override, call super, and rebuild.
- (void)menuChanged:(UICommand *)command;
- (MGSetting *)settingForSender:(id)sender;
/// Builds the leading/trailing bar buttons. Runs on load and on every appearance,
/// and resets both sets, so a page adding its own button must override this and
/// re-add after calling super rather than installing it once.
- (void)setupNavigationItems;
- (void)replaceSections:(NSArray *)sections;

/// Re-evaluate every row's `hiddenProvider` and reload the table. Call after
/// changing state that a row's `hiddenProvider` depends on. No-op while searching.
- (void)rebuildVisibleSections;

@end

NS_ASSUME_NONNULL_END
