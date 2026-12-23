#import <UIKit/UIKit.h>

@interface YTVolumeHUD : UIView
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, strong) UILabel *detailLabel;
+ (instancetype)sharedHUD;
// Shows the HUD in |view|'s window and keeps it visible until -endTracking.
// |gain| is the applied amplitude multiplier (1.0 = unchanged).
- (void)beginTrackingInView:(UIView *)view gain:(float)gain;
- (void)updateGain:(float)gain;
// Optional extra lines under the main value (nil hides them). |warning| tints
// the main value, e.g. when boosted peaks clip.
- (void)setDetailText:(NSString *)text warning:(BOOL)warning;
// Hides the HUD after a short delay.
- (void)endTracking;
- (void)hide;
@end
