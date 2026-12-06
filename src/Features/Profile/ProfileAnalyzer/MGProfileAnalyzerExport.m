#import "MGProfileAnalyzerExport.h"

NSString *MGPACSVField(NSString *value) {
    if (value.length == 0)
        return @"";
    NSString *text = value;
    unichar first = [text characterAtIndex:0];
    if (first == '=' || first == '+' || first == '-' || first == '@' || first == '\t' || first == '\r')
        text = [@"'" stringByAppendingString:text];
    NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@",\"\r\n"];
    if ([text rangeOfCharacterFromSet:special].location == NSNotFound)
        return text;
    return [NSString stringWithFormat:@"\"%@\"", [text stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
}

static NSString *MGPACSVBool(BOOL value) {
    return value ? @"true" : @"false";
}

static NSString *MGPACSVDate(NSDate *date) {
    if (!date)
        return @"";
    static NSISO8601DateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSISO8601DateFormatter new];
        formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    return [formatter stringFromDate:date];
}

static NSString *MGPACSVProfileURL(NSString *username) {
    if (username.length == 0)
        return @"";
    return [NSString stringWithFormat:@"https://www.instagram.com/%@/", username];
}

static void MGPACSVAppendRow(NSMutableString *out, NSArray<NSString *> *fields) {
    NSMutableArray<NSString *> *escaped = [NSMutableArray arrayWithCapacity:fields.count];
    for (NSString *field in fields)
        [escaped addObject:MGPACSVField(field)];
    [out appendString:[escaped componentsJoinedByString:@","]];
    [out appendString:@"\r\n"];
}

static NSArray<NSString *> *MGPACSVHeader(NSArray<NSString *> *groups, NSArray<NSString *> *columns) {
    return groups ? [@[ @"group" ] arrayByAddingObjectsFromArray:columns] : columns;
}

static NSArray<NSString *> *MGPACSVWithGroup(NSArray<NSString *> *groups, NSUInteger index, NSArray<NSString *> *fields) {
    if (!groups)
        return fields;
    NSString *group = index < groups.count ? groups[index] : @"";
    return [@[ group ?: @"" ] arrayByAddingObjectsFromArray:fields];
}

NSString *MGPACSVForUsers(NSArray<MGProfileAnalyzerUser *> *users, NSArray<NSString *> *groups) {
    NSMutableString *out = [NSMutableString string];
    MGPACSVAppendRow(out, MGPACSVHeader(groups, @[ @"username", @"full_name", @"pk", @"private", @"verified", @"profile_url" ]));
    [users enumerateObjectsUsingBlock:^(MGProfileAnalyzerUser *user, NSUInteger idx, __unused BOOL *stop) {
        MGPACSVAppendRow(out, MGPACSVWithGroup(groups, idx, @[
                             user.username ?: @"", user.fullName ?: @"", user.pk ?: @"", MGPACSVBool(user.isPrivate),
                             MGPACSVBool(user.isVerified), MGPACSVProfileURL(user.username)
                         ]));
    }];
    return out;
}

NSString *MGPACSVForVisits(NSArray<MGProfileAnalyzerVisit *> *visits) {
    NSMutableString *out = [NSMutableString string];
    MGPACSVAppendRow(out, @[ @"username", @"full_name", @"pk", @"visit_count", @"first_seen", @"last_seen", @"profile_url" ]);
    for (MGProfileAnalyzerVisit *visit in visits) {
        MGProfileAnalyzerUser *user = visit.user;
        MGPACSVAppendRow(out, @[
            user.username ?: @"", user.fullName ?: @"", user.pk ?: @"", [@(visit.visitCount) stringValue],
            MGPACSVDate(visit.firstSeen), MGPACSVDate(visit.lastSeen), MGPACSVProfileURL(user.username)
        ]);
    }
    return out;
}

NSString *MGPACSVForProfileChanges(NSArray<MGProfileAnalyzerProfileChange *> *changes, NSArray<NSString *> *groups) {
    NSMutableString *out = [NSMutableString string];
    MGPACSVAppendRow(out, MGPACSVHeader(groups, @[
                         @"pk", @"old_username", @"new_username", @"old_full_name", @"new_full_name", @"picture_changed",
                         @"profile_url"
                     ]));
    [changes enumerateObjectsUsingBlock:^(MGProfileAnalyzerProfileChange *change, NSUInteger idx, __unused BOOL *stop) {
        MGPACSVAppendRow(out, MGPACSVWithGroup(groups, idx, @[
                             change.current.pk ?: change.previous.pk ?: @"", change.previous.username ?: @"",
                             change.current.username ?: @"", change.previous.fullName ?: @"", change.current.fullName ?: @"",
                             MGPACSVBool(change.profilePicChanged), MGPACSVProfileURL(change.current.username)
                         ]));
    }];
    return out;
}

NSString *MGPACSVFilename(NSString *listTitle, NSDate *date) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSCharacterSet *unsafe = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\r\n\t"];
    NSString *title = [[listTitle componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"-"];
    title = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (title.length == 0)
        title = @"List"; // MG_I18N_IGNORE: filename fallback, not shown in UI
    return [NSString stringWithFormat:@"MartyGram-%@-%@.csv", title, [formatter stringFromDate:date]];
}
