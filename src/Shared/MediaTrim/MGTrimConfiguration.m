#import "MGStrings.h"
#import "MGTrimConfiguration.h"

@implementation MGTrimDoneOption

+ (instancetype)optionWithTitle:(NSString *)title
                     identifier:(NSString *)identifier
                       iconName:(NSString *)iconName {
    MGTrimDoneOption *option = [[self alloc] init];
    option.title = title;
    option.identifier = identifier;
    option.iconName = iconName;
    return option;
}

@end

@implementation MGTrimConfiguration

- (instancetype)init {
    self = [super init];
    if (self) {
        _mediaKind = MGTrimMediaKindVideo;
        _allowsFrameOnly = YES;
        _allowsAudioOnly = YES;
        _allowsCrop = YES;
        _minimumDuration = 0.3;
        _title = MGL(@"ALERT_ACTION_TRIM");
    }
    return self;
}

+ (instancetype)configurationWithVideoURL:(NSURL *)videoURL {
    MGTrimConfiguration *config = [[self alloc] init];
    config.sourceURL = videoURL;
    config.mediaKind = MGTrimMediaKindVideo;
    return config;
}

+ (instancetype)configurationWithAudioURL:(NSURL *)audioURL {
    MGTrimConfiguration *config = [[self alloc] init];
    config.sourceURL = audioURL;
    config.mediaKind = MGTrimMediaKindAudio;
    config.allowsFrameOnly = NO;
    config.allowsCrop = NO;
    config.title = MGL(@"MEDIA_TRIM_TRIM_CONFIGURATION_TRIM_AUDIO_TEXT");
    return config;
}

@end
