#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

// The Swift controls expose the button as a property and have no underscored ivar,
// so MSHookIvar would dereference NULL there; the Obj-C variants keep the ivar
static IGStoryEyedropperToggleButton *MGEyedropperToggleButton(UIView *controls) {
    SEL getter = @selector(eyedropperToggleButton);
    if ([controls respondsToSelector:getter]) {
        id button = ((id (*)(id, SEL))objc_msgSend)(controls, getter);
        return [button isKindOfClass:%c(IGStoryEyedropperToggleButton)] ? button : nil;
    }

    Ivar ivar = class_getInstanceVariable(object_getClass(controls), "_eyedropperToggleButton");
    if (ivar == NULL)
        return nil;
    id button = object_getIvar(controls, ivar);
    return [button isKindOfClass:%c(IGStoryEyedropperToggleButton)] ? button : nil;
}

%group MGDetailedColorPickerHooks

%hook IGStoryEyedropperToggleButton
- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"DetailedColorPicker.didMoveToWindow");

    if ([MGUtils getBoolPref:@"stories_detailed_color_picker"]) {
        [self addLongPressGestureRecognizer];
    }

    return;
}

%new - (void)addLongPressGestureRecognizer {
if ([self.gestureRecognizers count] == 0) {
    MGLog(@"General", @"[MartyGram] Adding color eyedroppper long press gesture recognizer");

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.25;
    [self addGestureRecognizer:longPress];
}
}
%new - (void)handleLongPress:(UILongPressGestureRecognizer *)sender {
if (sender.state != UIGestureRecognizerStateBegan)
    return;

UIColorPickerViewController *colorPickerController = [[UIColorPickerViewController alloc] init];

colorPickerController.delegate = (id<UIColorPickerViewControllerDelegate>)self; // cast to suppress warnings
colorPickerController.title = MGL(@"GENERAL_DETAILED_COLOR_PICKER_SELECT_COLOR_TEXT");
colorPickerController.modalPresentationStyle = UIModalPresentationPopover;
colorPickerController.supportsAlpha = NO;
colorPickerController.selectedColor = self.color;

UIViewController *presentingVC = [MGUtils nearestViewControllerForView:self];

if (presentingVC != nil) {
    [presentingVC presentViewController:colorPickerController animated:YES completion:nil];
}
}

// UIColorPickerViewControllerDelegate Protocol
%new - (void)colorPickerViewController:(UIColorPickerViewController *)viewController
didSelectColor : (UIColor *)color
                 continuously : (BOOL)continuously {
    MGLog(@"General", @"[MartyGram] Selected text color: %@", color);

    UIColor *opaque = [color colorWithAlphaComponent:1.0];
    self.color = opaque;

    [self setPushedDown:YES];

    // Trigger change for text color
    id presentingVC = [MGUtils nearestViewControllerForView:self];

    if ([presentingVC isKindOfClass:%c(IGStoryTextEntryViewController)]) {
        // 446 added a trailing text color effect argument; nil keeps the plain color
        if ([presentingVC respondsToSelector:@selector(textViewControllerDidUpdateWithColor:colorSource:textColorEffect:)]) {
            [presentingVC textViewControllerDidUpdateWithColor:color colorSource:0 textColorEffect:nil];
        } else if ([presentingVC respondsToSelector:@selector(textViewControllerDidUpdateWithColor:colorSource:)]) {
            [presentingVC textViewControllerDidUpdateWithColor:color colorSource:0];
        }
    } else if (
        [presentingVC isKindOfClass:MGResolveIGClass(@"IGStoryPostCaptureDrawing.IGStoryCreationDrawingViewController", @"IGStoryCreationDrawingViewController")] || [presentingVC isKindOfClass:%c(IGDirectThreadViewDrawingViewController)]) {
        [presentingVC drawingControls:nil didSelectColor:color];
    }
};
%end

%hook IGStoryColorPaletteView
- (void)collectionView:(id)view didSelectItemAtIndexPath:(id)index {
    UIView *colorPickingControls = [self superview];

    if (
        [colorPickingControls isKindOfClass:MGResolveIGClass(@"IGStoryPostCaptureDrawingControls.IGStoryColorPickingControls", @"IGStoryColorPickingControls")] || [colorPickingControls isKindOfClass:%c(IGDirectThreadColorPickingControls)]) {
        IGStoryEyedropperToggleButton *eyedropperToggleButton = MGEyedropperToggleButton(colorPickingControls);
        if ([eyedropperToggleButton respondsToSelector:@selector(setPushedDown:)]) {
            [eyedropperToggleButton setPushedDown:NO];
        }
    }

    %orig;
}
%end

%end

extern "C" void MGInstallDetailedColorPickerHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"stories_detailed_color_picker"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDetailedColorPickerHooks);
    });
}
