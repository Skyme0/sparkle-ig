#import "MGLiquidGlassBisect.h"

#if MG_DEV

#import "MGLiquidGlassGates.h"
#import "../../AssetUtils.h"
#import "../../Shared/Diagnostics/MGDiagnostics.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"

// Test state, device-global like the gate switches it drives. Suspects are
// families: a value MartyGram stores and the getter Instagram reads it back
// through only make sense handed back together.
static NSString *const kMGLGTestPhaseKey = @"tools_lg_test_phase";
static NSString *const kMGLGTestCandidatesKey = @"tools_lg_test_candidates";
static NSString *const kMGLGTestTrialKey = @"tools_lg_test_trial";
static NSString *const kMGLGTestStepKey = @"tools_lg_test_step";
static NSString *const kMGLGTestTotalKey = @"tools_lg_test_total";

static NSString *const kMGLGPhaseVerify = @"verify";
static NSString *const kMGLGPhaseNarrow = @"narrow";

static NSArray<NSString *> *MGLGStoredList(NSString *key) {
    NSString *joined = [MGUtils getStringPref:key];
    return joined.length ? [joined componentsSeparatedByString:@"\n"] : @[];
}

static void MGLGStoreList(NSString *key, NSArray<NSString *> *list) {
    MGPreferenceSetObject([list componentsJoinedByString:@"\n"], key);
}

BOOL MGLiquidGlassBisectIsActive(void) {
    return [MGUtils getStringPref:kMGLGTestPhaseKey].length > 0;
}

static NSString *MGLGFamily(NSDictionary *gate) {
    return MGLiquidGlassGateDisplayName(gate[MGLiquidGlassGateNameKey]);
}

// These two decide which tab bar exists at all. Handing them back swaps the
// floating bar for the classic one, which removes the screen being checked, so
// they always stay forced and are never suspects. The other tab bar values only
// tune the floating bar and are tested like everything else.
static BOOL MGLGIsPinned(NSDictionary *gate) {
    NSString *name = gate[MGLiquidGlassGateNameKey];
    return [name isEqualToString:@"IGFloatingTabBarEnabled"] || [name isEqualToString:@"IGTabBarStyleForLauncherSet"];
}

// Families with at least one value MartyGram changed this launch, in registry order.
static NSArray<NSString *> *MGLGChangedFamilies(void) {
    NSMutableOrderedSet<NSString *> *families = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *gate in MGLiquidGlassGateSnapshot()) {
        if (MGLGIsPinned(gate))
            continue;
        if (![gate[MGLiquidGlassGateInstalledKey] boolValue] || [gate[MGLiquidGlassGateSkippedThisLaunchKey] boolValue])
            continue;
        NSInteger instagramValue = [gate[MGLiquidGlassGateInstagramValueKey] integerValue];
        NSInteger returnedValue = [gate[MGLiquidGlassGateReturnedValueKey] integerValue];
        if (returnedValue < 0)
            continue;
        // A stored value has no Instagram reading, so it always counts.
        if (instagramValue < 0 || instagramValue != returnedValue)
            [families addObject:MGLGFamily(gate)];
    }
    return families.array;
}

// Hands exactly these families back to Instagram from the next launch on.
static void MGLGApplyReleased(NSArray<NSString *> *families) {
    NSSet<NSString *> *released = [NSSet setWithArray:families];
    for (NSDictionary *gate in MGLiquidGlassGateSnapshot()) {
        NSString *name = gate[MGLiquidGlassGateNameKey];
        MGLiquidGlassGateSetSkippedNextLaunch(name, !MGLGIsPinned(gate) && [released containsObject:MGLGFamily(gate)]);
    }
}

static void MGLGClearState(void) {
    for (NSString *key in @[ kMGLGTestPhaseKey, kMGLGTestCandidatesKey, kMGLGTestTrialKey, kMGLGTestStepKey, kMGLGTestTotalKey ])
        MGPreferenceSetObject(nil, key);
}

static void MGLGCloseApp(void) {
    [[NSUserDefaults standardUserDefaults] synchronize];
    exit(0);
}

static NSUInteger MGLGStepsFor(NSUInteger count) {
    NSUInteger steps = 0;
    while (count > 1) {
        count = (count + 1) / 2;
        steps++;
    }
    return steps;
}

// Releases the first half of the candidates for the next launch.
static void MGLGStartStep(NSArray<NSString *> *candidates, NSInteger step) {
    NSArray<NSString *> *trial = [candidates subarrayWithRange:NSMakeRange(0, (candidates.count + 1) / 2)];
    MGPreferenceSetObject(kMGLGPhaseNarrow, kMGLGTestPhaseKey);
    MGLGStoreList(kMGLGTestCandidatesKey, candidates);
    MGLGStoreList(kMGLGTestTrialKey, trial);
    MGPreferenceSetObject(@(step), kMGLGTestStepKey);
    MGLGApplyReleased(trial);
    MGLog(@"LiquidGlass", @"Test step %ld: releasing %@ of %@", (long)step, trial, candidates);
}

static void MGLGFinishWithCulprit(NSString *family) {
    MGLGClearState();
    MGLGApplyReleased(@[ family ]);
    [[NSUserDefaults standardUserDefaults] synchronize];
    NSMutableArray<NSString *> *symbols = [NSMutableArray array];
    for (NSDictionary *gate in MGLiquidGlassGateSnapshot()) {
        if ([MGLGFamily(gate) isEqualToString:family])
            [symbols addObject:gate[MGLiquidGlassGateNameKey]];
    }
    NSString *details = [NSString stringWithFormat:@"%@\n%@", family, [symbols componentsJoinedByString:@"\n"]];
    MGLog(@"LiquidGlass", @"Test result: %@", details);
    [UIPasteboard generalPasteboard].string = details;
    [MGUtils showConfirmation:^{
        MGLGCloseApp();
    }
                         title:MGL(@"DEV_LG_TEST_FOUND_TITLE")
                       message:[NSString stringWithFormat:MGL(@"DEV_LG_TEST_FOUND_MESSAGE_FORMAT"), family, [symbols componentsJoinedByString:@"\n"]]];
}

static void MGLGAnswer(BOOL problemGone) {
    NSString *phase = [MGUtils getStringPref:kMGLGTestPhaseKey];
    NSArray<NSString *> *candidates = MGLGStoredList(kMGLGTestCandidatesKey);
    NSArray<NSString *> *trial = MGLGStoredList(kMGLGTestTrialKey);
    NSInteger step = (NSInteger)[MGUtils getDoublePref:kMGLGTestStepKey];

    if ([phase isEqualToString:kMGLGPhaseVerify]) {
        if (!problemGone) {
            // Every changed value was with Instagram and the problem stayed.
            MGLGClearState();
            MGLiquidGlassGateSetAllSkippedNextLaunch(NO);
            [[NSUserDefaults standardUserDefaults] synchronize];
            [MGUtils showConfirmation:^{
                MGLGCloseApp();
            }
                                 title:MGL(@"DEV_LG_TEST_NOT_LIQUID_GLASS_TITLE")
                               message:MGL(@"DEV_LG_TEST_NOT_LIQUID_GLASS_MESSAGE")];
            return;
        }
        if (candidates.count == 1) {
            MGLGFinishWithCulprit(candidates.firstObject);
            return;
        }
        MGLGStartStep(candidates, step + 1);
        MGLGCloseApp();
        return;
    }

    NSArray<NSString *> *remaining;
    if (problemGone) {
        remaining = trial;
    } else {
        NSMutableArray<NSString *> *rest = [candidates mutableCopy];
        [rest removeObjectsInArray:trial];
        remaining = rest;
    }
    if (remaining.count <= 1) {
        if (remaining.count == 1)
            MGLGFinishWithCulprit(remaining.firstObject);
        else
            MGLGClearState();
        return;
    }
    MGLGStartStep(remaining, step + 1);
    MGLGCloseApp();
}

static void MGLGStop(void) {
    MGLGClearState();
    MGLiquidGlassGateSetAllSkippedNextLaunch(NO);
    [[NSUserDefaults standardUserDefaults] synchronize];
    [MGUtils showRestartConfirmation];
}

void MGLiquidGlassBisectStart(void) {
    if ([MGUtils mg_liquidGlassMode] == MGLiquidGlassModeFollow) {
        [MGUtils showConfirmation:^{
        }
                             title:MGL(@"DEV_LG_TEST_TITLE")
                           message:MGL(@"DEV_LG_TEST_NEEDS_FORCED_MESSAGE")];
        return;
    }
    NSArray<NSString *> *families = MGLGChangedFamilies();
    if (families.count == 0) {
        [MGUtils showConfirmation:^{
        }
                             title:MGL(@"DEV_LG_TEST_TITLE")
                           message:MGL(@"DEV_LG_TEST_NOTHING_CHANGED_MESSAGE")];
        return;
    }
    NSUInteger total = MGLGStepsFor(families.count) + 1;
    NSString *message = [NSString stringWithFormat:MGL(@"DEV_LG_TEST_START_MESSAGE_FORMAT"), (unsigned long)families.count, (unsigned long)total];
    [MGUtils showConfirmation:^{
        // Step 1 hands everything back, to prove a forced value is involved at all.
        MGPreferenceSetObject(kMGLGPhaseVerify, kMGLGTestPhaseKey);
        MGLGStoreList(kMGLGTestCandidatesKey, families);
        MGLGStoreList(kMGLGTestTrialKey, families);
        MGPreferenceSetObject(@1, kMGLGTestStepKey);
        MGPreferenceSetObject(@(total), kMGLGTestTotalKey);
        MGLGApplyReleased(families);
        MGLog(@"LiquidGlass", @"Test started with %@", families);
        MGLGCloseApp();
    }
                         title:MGL(@"DEV_LG_TEST_TITLE")
                       message:message];
}

NSArray<UIMenuElement *> *MGLiquidGlassBisectMenuElements(void) {
    if (!MGLiquidGlassBisectIsActive()) {
        return @[ [UIAction actionWithTitle:MGL(@"DEV_LG_TEST_START_ACTION")
                                      image:[MGAssetUtils menuIconNamed:@"search"]
                                 identifier:nil
                                    handler:^(__unused UIAction *action) {
                                        MGLiquidGlassBisectStart();
                                    }] ];
    }

    NSInteger step = (NSInteger)[MGUtils getDoublePref:kMGLGTestStepKey];
    NSInteger total = MAX(step, (NSInteger)[MGUtils getDoublePref:kMGLGTestTotalKey]);
    UIAction *stillThere = [UIAction actionWithTitle:MGL(@"DEV_LG_TEST_ANSWER_STILL_THERE")
                                               image:[MGAssetUtils menuIconNamed:@"xmark"]
                                          identifier:nil
                                             handler:^(__unused UIAction *action) {
                                                 MGLGAnswer(NO);
                                             }];
    UIAction *gone = [UIAction actionWithTitle:MGL(@"DEV_LG_TEST_ANSWER_GONE")
                                         image:[MGAssetUtils menuIconNamed:@"circle_check"]
                                    identifier:nil
                                       handler:^(__unused UIAction *action) {
                                           MGLGAnswer(YES);
                                       }];
    UIAction *stop = [UIAction actionWithTitle:MGL(@"DEV_LG_TEST_STOP")
                                         image:[MGAssetUtils menuIconNamed:@"trash"]
                                    identifier:nil
                                       handler:^(__unused UIAction *action) {
                                           MGLGStop();
                                       }];
    stop.attributes = UIMenuElementAttributesDestructive;
    NSString *title = [NSString stringWithFormat:MGL(@"DEV_LG_TEST_STEP_FORMAT"), (long)step, (long)total];
    return @[ [UIMenu menuWithTitle:title image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ stillThere, gone, stop ]] ];
}

#endif
