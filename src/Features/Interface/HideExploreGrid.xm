#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "../../Shared/Account/MGAccountManager.h"

%group MGHideExploreGridHooks

%hook IGExploreGridViewController

- (void)viewDidLoad {
    %orig;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_updateExploreGridVisibility)
                                                 name:MGHideExploreGridPreferenceDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_updateExploreGridVisibility)
                                                 name:MGAccountDidChangeNotification
                                               object:nil];
    [self mg_updateExploreGridVisibility];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [self mg_updateExploreGridVisibility];
}

%new
- (void)mg_updateExploreGridVisibility {
    BOOL hidden = [MGUtils getBoolPref:@"interface_hide_explore_grid"];
    self.view.hidden = hidden;
    MGLog(@"General", @"[MartyGram] Explore grid visibility updated: %@", hidden ? @"hidden" : @"visible");
}

%end

%hook IGExploreViewController

- (void)viewDidLoad {
    %orig;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_updateExploreShimmerVisibility)
                                                 name:MGHideExploreGridPreferenceDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_updateExploreShimmerVisibility)
                                                 name:MGAccountDidChangeNotification
                                               object:nil];
    [self mg_updateExploreShimmerVisibility];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [self mg_updateExploreShimmerVisibility];
}

%new
- (void)mg_updateExploreShimmerVisibility {
    IGShimmeringGridView *shimmeringGridView = MSHookIvar<IGShimmeringGridView *>(self, "_shimmeringGridView");
    shimmeringGridView.hidden = [MGUtils getBoolPref:@"interface_hide_explore_grid"];
}

%end

%end

extern "C" void MGInstallHideExploreGridHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideExploreGridHooks);
    });
}
