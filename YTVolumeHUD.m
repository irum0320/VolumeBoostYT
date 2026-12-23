#import "YTVolumeHUD.h"
#import <UIKit/UIKit.h>
#import <math.h>

static const CGFloat kHUDHeight = 40.0;
static const CGFloat kHUDDetailHeight = 34.0;
static const CGFloat kHUDMinDetailWidth = 300.0;
static const NSTimeInterval kHUDHideDelay = 1.0;

@implementation YTVolumeHUD {
  CGFloat _baseWidth;
}

+ (instancetype)sharedHUD {
  static YTVolumeHUD *sharedInstance = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    sharedInstance = [[self alloc] init];
  });
  return sharedInstance;
}

// |gain| is the amplitude multiplier actually applied. The percentage is
// perceived loudness, which roughly doubles every +10 dB (sone scale), so
// +10 dB reads 200%, +20 dB 400%, +46 dB ~2429%.
+ (NSString *)textForGain:(float)gain {
  if (gain <= 0.0f) {
    return @"App Vol: Muted";
  }
  float db = 20.0f * log10f(gain);
  if (fabsf(db) < 0.05f) {
    return @"App Vol: 100%";
  }
  long perceivedPercent = lroundf(100.0f * powf(2.0f, db / 10.0f));
  return [NSString
      stringWithFormat:@"App Vol: %ld%%  (%+.1f dB)", perceivedPercent, db];
}

- (instancetype)init {
  UIFont *font = [UIFont monospacedDigitSystemFontOfSize:16
                                                  weight:UIFontWeightBold];
  // Fixed width sized for the longest value text, so the HUD never resizes
  // while the value changes.
  CGFloat textWidth =
      [@"App Vol: 2429%  (+46.0 dB)"
          sizeWithAttributes:@{NSFontAttributeName : font}]
          .width;
  CGFloat width = ceil(textWidth) + 32.0;

  self = [super initWithFrame:CGRectMake(0, 0, width, kHUDHeight)];
  if (self) {
    _baseWidth = width;
    self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.8];
    self.layer.cornerRadius = kHUDHeight / 2.0;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.alpha = 0.0;

    self.textLabel = [[UILabel alloc] init];
    self.textLabel.textColor = [UIColor whiteColor];
    self.textLabel.textAlignment = NSTextAlignmentCenter;
    self.textLabel.font = font;
    [self addSubview:self.textLabel];

    self.detailLabel = [[UILabel alloc] init];
    self.detailLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    self.detailLabel.textAlignment = NSTextAlignmentCenter;
    self.detailLabel.font =
        [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
    self.detailLabel.numberOfLines = 2;
    self.detailLabel.adjustsFontSizeToFitWidth = YES;
    self.detailLabel.minimumScaleFactor = 0.7;
    self.detailLabel.hidden = YES;
    [self addSubview:self.detailLabel];

    [self applyLayout];
  }
  return self;
}

- (void)applyLayout {
  BOOL showDetail = !self.detailLabel.hidden;
  CGFloat width = showDetail ? MAX(_baseWidth, kHUDMinDetailWidth) : _baseWidth;
  CGFloat height = showDetail ? kHUDHeight + kHUDDetailHeight : kHUDHeight;
  self.bounds = CGRectMake(0, 0, width, height);
  self.layer.cornerRadius = showDetail ? 16.0 : kHUDHeight / 2.0;
  self.textLabel.frame = CGRectMake(0, 0, width, kHUDHeight);
  self.detailLabel.frame =
      CGRectMake(12.0, kHUDHeight - 6.0, width - 24.0, kHUDDetailHeight);
  [self positionInHost];
}

- (void)positionInHost {
  UIView *host = self.superview;
  if (!host)
    return;
  // Centered near the top, below the status bar / Dynamic Island.
  self.center =
      CGPointMake(CGRectGetMidX(host.bounds),
                  host.safeAreaInsets.top + 16.0 + self.bounds.size.height / 2.0);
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

- (void)setDetailText:(NSString *)text warning:(BOOL)warning {
  BOOL wasHidden = self.detailLabel.hidden;
  self.detailLabel.text = text;
  self.detailLabel.hidden = (text.length == 0);
  self.textLabel.textColor =
      warning ? [UIColor systemOrangeColor] : [UIColor whiteColor];
  if (wasHidden != self.detailLabel.hidden) {
    [self applyLayout];
  }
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
