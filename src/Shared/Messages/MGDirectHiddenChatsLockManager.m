#import "MGDirectHiddenChatsLockManager.h"

#import "MGStrings.h"

@implementation MGDirectHiddenChatsLockManager

+ (instancetype)sharedManager {
    static MGDirectHiddenChatsLockManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MGDirectHiddenChatsLockManager alloc] init];
    });
    return instance;
}

- (NSString *)lockEnabledDefaultsKey {
    return @"msgs_hidden_chats_lock";
}

- (NSString *)keychainService {
    return @"com.martygram.martygram.hiddenchats.passcode";
}

- (NSString *)protectedContentName {
    return MGL(@"MESSAGES_HIDDEN_CHATS_HEADER");
}

- (BOOL)requiresAuthentication {
    return self.isLockEnabled && !self.isUnlocked;
}

@end
