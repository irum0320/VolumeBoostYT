#import "YTVolumeHUD.h"
#import <UIKit/UIKit.h>
#import <math.h>

static const CGFloat kHUDHeight = 40.0;
static const NSTimeInterval kHUDHideDelay = 1.0;

@implementation YTVolumeHUD

+ (instancetype)sharedHUD {
  static YTVolumeHUD *sharedInstance = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    sharedInstance = [[self alloc] init];
  });
  return sharedInstance;
}

// Gain is the amplitude multiplier actually applied (1.0 = 100%).
+ (NSString *)textForGain:(float)gain {
  if (gain <= 0.0f) {
    return @"App Vol: Muted";
  }
  float db = 20.0f * log10f(gain);
  if (fabsf(db) < 0.05f) {
    return @"App Vol: 100%";
  }
  return [NSString stringWithFormat:@"App Vol: %ld%%  (%+.1f dB)",
                                    lroundf(gain * 100.0f), db];
}

- (instancetype)init {
  UIFont *font = [UIFont monospacedDigitSystemFontOfSize:16
                                                  weight:UIFontWeightBold];
  // Fixed width sized for the longest text, so the HUD never resizes while
  // the value changes.
  CGFloat textWidth =
      [@"App Vol: 2000%  (+26.0 dB)"
          sizeWithAttributes:@{NSFontAttributeName : font}]
          .width;
  CGFloat width = ceil(textWidth) + 32.0;

  self = [super initWithFrame:CGRectMake(0, 0, width, kHUDHeight)];
  if (self) {
    self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.8];
    self.layer.cornerRadius = kHUDHeight / 2.0;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.alpha = 0.0;

    self.textLabel = [[UILabel alloc] initWithFrame:self.bounds];
    self.textLabel.textColor = [UIColor whiteColor];
    self.textLabel.textAlignment = NSTextAlignmentCenter;
    self.textLabel.font = font;
    self.textLabel.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:self.textLabel];
  }
  return self;
}

- (void)positionInHost {
  UIView *host = self.superview;
  if (!host)
    return;
  // Centered near the top, below the status bar / Dynamic Island.
  self.center = CGPointMake(CGRectGetMidX(host.bounds),
                            host.safeAreaInsets.top + 36.0);
}

- (void)beginTrackingInView:(UIView *)view gain:(float)gain {
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(hide)
                                             object:nil];
  UIView *host = view.window ?: view;
  if (!host)
    return;

  if (self.superview != host) {
    [host addSubview:self];
  }
  [host bringSubviewToFront:self];
  [self updateGain:gain];

  [UIView animateWithDuration:0.2
                        delay:0
                      options:UIViewAnimationOptionBeginFromCurrentState
                   animations:^{
                     self.alpha = 1.0;
                   }
                   completion:nil];
}

- (void)updateGain:(float)gain {
  self.textLabel.text = [YTVolumeHUD textForGain:gain];
  [self positionInHost];
}

- (void)endTracking {
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(hide)
                                             object:nil];
  [self performSelector:@selector(hide) withObject:nil afterDelay:kHUDHideDelay];
}

- (void)hide {
  [UIView animateWithDuration:0.3
      delay:0
      options:UIViewAnimationOptionBeginFromCurrentState
      animations:^{
        self.alpha = 0.0;
      }
      completion:^(BOOL finished) {
        // Not finished = a new gesture started during the fade; keep it.
        if (finished) {
          [self removeFromSuperview];
        }
      }];
}

@end
