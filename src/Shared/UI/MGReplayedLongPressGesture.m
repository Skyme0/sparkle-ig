#import "MGReplayedLongPressGesture.h"

@implementation MGReplayedLongPressGesture
- (UIGestureRecognizerState)state {
    return self.mg_state;
}
- (UIView *)view {
    return self.mg_original.view;
}
- (CGPoint)locationInView:(UIView *)view {
    return self.mg_original ? [self.mg_original locationInView:view] : CGPointZero;
}
@end
