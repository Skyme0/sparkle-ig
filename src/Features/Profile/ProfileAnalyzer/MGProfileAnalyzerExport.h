#import <Foundation/Foundation.h>

#import "MGProfileAnalyzerModels.h"

NS_ASSUME_NONNULL_BEGIN

// RFC 4180 field: quoted when it holds a comma, quote or line break. Text that
// a spreadsheet would evaluate as a formula (leading = + - @ tab CR) gets a
// leading apostrophe so a crafted full name can't run in Excel/Numbers.
NSString *MGPACSVField(NSString *_Nullable value);

// `groups`, when non-nil, has one entry per row and becomes a leading "group"
// column (the section title the row was listed under).
NSString *MGPACSVForUsers(NSArray<MGProfileAnalyzerUser *> *users, NSArray<NSString *> *_Nullable groups);
NSString *MGPACSVForVisits(NSArray<MGProfileAnalyzerVisit *> *visits);
NSString *MGPACSVForProfileChanges(NSArray<MGProfileAnalyzerProfileChange *> *changes, NSArray<NSString *> *_Nullable groups);

// "MartyGram-<title>-yyyyMMdd-HHmmss.csv" with path-unsafe characters replaced.
NSString *MGPACSVFilename(NSString *listTitle, NSDate *date);

NS_ASSUME_NONNULL_END
