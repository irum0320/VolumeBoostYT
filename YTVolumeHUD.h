#import <UIKit/UIKit.h>

@interface YTVolumeHUD : UIView
@property (nonatomic, strong) UILabel *textLabel;
+ (instancetype)sharedHUD;
// Shows the HUD in |view|'s window and keeps it visible until -endTracking.
- (void)beginTrackingInView:(UIView *)view gain:(float)gain;
- (void)updateGain:(float)gain;
// Hides the HUD after a short delay.
- (void)endTracking;
- (void)hide;
@end
