#import "MGSettingsLockManager.h"
#import "MGStrings.h"

@implementation MGSettingsLockManager

+ (instancetype)sharedManager {
    static MGSettingsLockManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MGSettingsLockManager alloc] init];
    });
    return instance;
}

- (NSString *)lockEnabledDefaultsKey {
    return @"settings_lock";
}

- (NSString *)keychainService {
    return @"com.martygram.martygram.settings.passcode";
}

- (NSString *)protectedContentName {
    return MGL(@"DATA_GENERAL_SETTINGS_TITLE");
}

- (void)lockSettings {
    [self lockContent];
}

@end
