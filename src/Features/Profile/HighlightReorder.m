#import "../../Shared/MobileConfig/MGMobileConfigOverrides.h"
#import "../../Utils.h"

// * Reorder highlights
// Instagram ships drag-to-reorder for the highlights tray on your own profile
// (hold a highlight, then drag it), gated by one MobileConfig config,
// igios_highlight_reordering (config 130739):
//   param 0 (bool) context_menu_redesign_enabled, the redesigned highlight menu.
//   param 1 (bool) is_long_press_reorder_enabled, the long-press reorder mode.
// The profile only enters reorder mode when both are on, so with the
// preference on MartyGram answers true for both reads, as an account inside the
// rollout sees. The new order is saved by Instagram's own mutation.
//
// The IDs are looked up by (config, index) at launch; on builds without the
// config (410.1.0) nothing is registered and Instagram stays stock.

static NSString *const kMGHighlightReorderPrefKey = @"profile_highlight_reorder";

static uint32_t const kMGHighlightReorderConfig = 130739;

// The table is scanned once; settings ask for availability before the
// Profile installer may have run.
static unsigned long long sMGHighlightReorderParams[2];
static BOOL sMGHighlightReorderResolved;

static void MGHighlightReorderResolveOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGMobileConfigParamSpec const specs[] = {
            {0, MGMobileConfigParamTypeBool},
            {1, MGMobileConfigParamTypeBool},
        };
        sMGHighlightReorderResolved =
            MGMobileConfigResolveParams(kMGHighlightReorderConfig, specs, 2, sMGHighlightReorderParams);
        if (!sMGHighlightReorderResolved)
            MGLog(@"HighlightReorder", @"Config %u not resolved; keeping Instagram's highlights tray",
                   kMGHighlightReorderConfig);
    });
}

BOOL MGHighlightReorderIsAvailable(void) {
    MGHighlightReorderResolveOnce();
    return sMGHighlightReorderResolved;
}

void MGInstallProfileHighlightReorderHooksIfNeeded(void) {
    // Registered regardless of the preference; the getters re-check it on every
    // read, so the toggle applies to the next profile Instagram builds.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!MGHighlightReorderIsAvailable())
            return;
        MGMobileConfigOverrideBool(sMGHighlightReorderParams[0], kMGHighlightReorderPrefKey, YES);
        MGMobileConfigOverrideBool(sMGHighlightReorderParams[1], kMGHighlightReorderPrefKey, YES);
    });
}
