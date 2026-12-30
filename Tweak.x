// clang-format off
// (Logos directives such as %hook/%end must stay at column 0; do not let an
// editor re-indent this file.)

#import "YTVolumeHUD.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <math.h>
#import <objc/runtime.h>
#import <os/lock.h>

// -----------------------------------------------------
// YouTube Settings Headers
// -----------------------------------------------------

@interface YTSettingsCell : UITableViewCell
@end

@interface YTSettingsSectionItem : NSObject
+ (instancetype)switchItemWithTitle:(NSString *)title
                   titleDescription:(NSString *)titleDescription
            accessibilityIdentifier:(NSString *)accessibilityIdentifier
                           switchOn:(BOOL)switchOn
                        switchBlock:(BOOL (^)(YTSettingsCell *cell,
                                              BOOL enabled))switchBlock
                      settingItemId:(int)settingItemId;
@end

@interface YTSettingsViewController : UIViewController
- (void)setSectionItems:(NSMutableArray<YTSettingsSectionItem *> *)items
            forCategory:(NSUInteger)category
                  title:(NSString *)title
       titleDescription:(NSString *)titleDescription
           headerHidden:(BOOL)headerHidden;
- (void)setSectionItems:(NSMutableArray<YTSettingsSectionItem *> *)items
            forCategory:(NSUInteger)category
                  title:(NSString *)title
                   icon:(id)icon
       titleDescription:(NSString *)titleDescription
           headerHidden:(BOOL)headerHidden;
@end

@interface YTSettingsGroupData : NSObject
@property(nonatomic, assign) NSInteger type;
- (NSArray<NSNumber *> *)orderedCategories;
@end

@interface YTAppSettingsPresentationData : NSObject
+ (NSArray<NSNumber *> *)settingsCategoryOrder;
@end

@interface YTSettingsSectionItemManager : NSObject
- (void)updateVolumeBoostYTSectionWithEntry:(id)entry;
@end

// Settings category ID. YouGroupSettings lists 'ndyt' as VolumeBoostYT in its
// built-in "Tweaks" group, so this value must not change.
static const NSInteger TweakSection = 'ndyt';
static NSString *const kVolumeBoostYTEnabledKey = @"VolumeBoostYTEnabled";

// Cached so the audio hooks (possibly on non-main threads) and the gesture
// recognizer never hit NSUserDefaults on the hot path.
static BOOL gTweakEnabled = YES;

static void LoadTweakEnabled(void) {
  id value = [[NSUserDefaults standardUserDefaults]
      objectForKey:kVolumeBoostYTEnabledKey];
  gTweakEnabled = value ? [value boolValue] : YES; // Default to enabled
}

static BOOL IsVolumeBoostYTEnabled(void) { return gTweakEnabled; }

// Set once in %ctor. Outside YouTube the gesture needs a player to act on.
static BOOL gIsYouTube = NO;

// -----------------------------------------------------
// Gain model
//
// gain is an amplitude multiplier applied on top of the app's own volume:
//   1.0 = app volume untouched, 200.0 = +46 dB, 0 = muted.
// The gesture moves in dB, so equal finger travel gives an equal loudness
// change in both directions. The HUD shows perceived loudness, which roughly
// doubles every +10 dB (sone scale): +46 dB reads ~2429%.
// -----------------------------------------------------

static const float kMaxGain = 200.0f;     // +46 dB
static const float kMaxGainDB = 46.0206f; // 20 * log10(200)
static const float kMinGainDB = -30.0f;   // ~3%; one step below this mutes
static const float kGainStepDB = 0.5f;    // gesture quantisation
static const float kDetentDB = 1.5f;      // flat zone that holds 100%
static const float kPointsPerDB = 12.0f;  // vertical finger travel per dB

// -----------------------------------------------------
// CONFIGURATION: Set to 1 to remember the gain across app restarts, 0 to
// reset to 100% on launch.
// -----------------------------------------------------
#define ENABLE_VOLUME_PERSISTENCE 0

#if ENABLE_VOLUME_PERSISTENCE
static NSString *const kGainKey = @"VolumeBoostYTGain";
#endif

// Written on the main thread, read from audio hooks on any thread (an aligned
// 32-bit float, so a reader sees either the old or the new value).
static float gGain = 1.0f;

// -----------------------------------------------------
// Renderer registry + per-renderer base volume
//
// Every hooked player remembers the volume the app itself asked for (the
// "base" volume); the setter applies base x gain. Re-applying the gain starts
// from base, so it never overrides what the app set (mute, ads, ducking, ...).
//
// The getter is deliberately not hooked: AVFoundation may read its own
// property internally, and handing it the base value could silently drop the
// boost. Known limitation: if the app reads volume and writes a scaled value
// back, the gain is applied to the already boosted value (same as before).
// -----------------------------------------------------

@protocol VBVolumeControllable <NSObject>
@property(nonatomic) float volume;
@end

static NSHashTable *gRenderers = nil;
static os_unfair_lock gRenderersLock = OS_UNFAIR_LOCK_INIT;
static const void *kBaseVolumeKey = &kBaseVolumeKey;

static void RegisterRenderer(id renderer) {
  if (!renderer)
    return;
  os_unfair_lock_lock(&gRenderersLock);
  [gRenderers addObject:renderer];
  os_unfair_lock_unlock(&gRenderersLock);
}

static NSArray *RegisteredRenderers(void) {
  os_unfair_lock_lock(&gRenderersLock);
  NSArray *renderers = gRenderers.allObjects;
  os_unfair_lock_unlock(&gRenderersLock);
  return renderers;
}

// In YouTube the gesture is always available. In any other app it is only
// available while the app holds a player we can boost; everywhere else a swipe
// from the right edge would do nothing but block the app's own gesture.
static BOOL IsGestureAvailable(void) {
  return IsVolumeBoostYTEnabled() &&
         (gIsYouTube || RegisteredRenderers().count > 0);
}

static NSNumber *StoredBaseVolume(id renderer) {
  return objc_getAssociatedObject(renderer, kBaseVolumeKey);
}

static void StoreBaseVolume(id renderer, float volume) {
  objc_setAssociatedObject(renderer, kBaseVolumeKey, @(volume),
                           OBJC_ASSOCIATION_RETAIN);
}

static float EffectiveVolume(float baseVolume) {
  return IsVolumeBoostYTEnabled() ? baseVolume * gGain : baseVolume;
}

// Sets base x gain on one renderer through the setter hook. Until the app
// calls setVolume: we have never touched the renderer, so its current volume
// is still the app's own value.
static void ApplyGain(id renderer) {
  if (![renderer respondsToSelector:@selector(volume)] ||
      ![renderer respondsToSelector:@selector(setVolume:)])
    return;
  id<VBVolumeControllable> controllable = renderer;
  NSNumber *base = StoredBaseVolume(renderer);
  controllable.volume = base ? base.floatValue : controllable.volume;
}

static void ReapplyGainToAllRenderers(void) {
  for (id renderer in RegisteredRenderers()) {
    ApplyGain(renderer);
  }
}

// New players (e.g. the next video) get the current gain even if the app
// never calls setVolume: on them.
static void RendererDidInit(id renderer) {
  if (!renderer)
    return;
  RegisterRenderer(renderer);
  if (IsVolumeBoostYTEnabled() && gGain != 1.0f) {
    ApplyGain(renderer);
  }
}

static void SetGain(float gain) {
  if (!(gain >= 0.0f)) // also catches NaN
    gain = 0.0f;
  if (gain > kMaxGain)
    gain = kMaxGain;
  if (gain == gGain)
    return;
  gGain = gain;
#if ENABLE_VOLUME_PERSISTENCE
  [[NSUserDefaults standardUserDefaults] setFloat:gain forKey:kGainKey];
#endif
  ReapplyGainToAllRenderers();
}

// -----------------------------------------------------
// Audio diagnostics (test builds)
//
// Shown as extra HUD lines while dragging: which renderer classes carry
// audio, the format YouTube feeds AVSampleBufferAudioRenderer, and the source
// peak level. This tells whether a sample-level limiter is feasible (needs
// LPCM) and whether the current boost pushes peaks past full scale, where
// more gain only adds clipping instead of loudness.
// -----------------------------------------------------
// Set to 1 for test builds only; releases ship with 0.
#define ENABLE_AUDIO_DIAGNOSTICS 0

static const CFAbsoluteTime kPeakHoldSeconds = 3.0;

static struct {
  BOOL seen;
  AudioStreamBasicDescription format;
  BOOL peakValid;
  float peak; // linear full scale, max over the hold window
  CFAbsoluteTime peakTime;
  float baseVolume; // the app's own volume on the renderer being fed
} gAudioDiag;
static os_unfair_lock gAudioDiagLock = OS_UNFAIR_LOCK_INIT;

// Peak of a buffer's first contiguous segment; -1 if the format is not
// supported for scanning.
static float ScanPeak(const AudioStreamBasicDescription *asbd,
                      const char *data, size_t length) {
  BOOL isFloat = (asbd->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
  float peak = 0.0f;
  if (isFloat && asbd->mBitsPerChannel == 32) {
    const float *samples = (const float *)data;
    size_t count = length / sizeof(float);
    for (size_t i = 0; i < count; i++) {
      float v = fabsf(samples[i]);
      if (v > peak)
        peak = v;
    }
  } else if (!isFloat && asbd->mBitsPerChannel == 16) {
    const int16_t *samples = (const int16_t *)data;
    size_t count = length / sizeof(int16_t);
    int maxAbs = 0;
    for (size_t i = 0; i < count; i++) {
      int v = abs((int)samples[i]);
      if (v > maxAbs)
        maxAbs = v;
    }
    peak = maxAbs / 32768.0f;
  } else if (!isFloat && asbd->mBitsPerChannel == 32) {
    const int32_t *samples = (const int32_t *)data;
    size_t count = length / sizeof(int32_t);
    double maxAbs = 0;
    for (size_t i = 0; i < count; i++) {
      double v = fabs((double)samples[i]);
      if (v > maxAbs)
        maxAbs = v;
    }
    peak = (float)(maxAbs / 2147483648.0);
  } else {
    return -1.0f;
  }
  return peak;
}

static void InspectSampleBuffer(id renderer, CMSampleBufferRef sampleBuffer) {
  if (!sampleBuffer || !CMSampleBufferIsValid(sampleBuffer) ||
      !CMSampleBufferDataIsReady(sampleBuffer))
    return;
  CMFormatDescriptionRef description =
      CMSampleBufferGetFormatDescription(sampleBuffer);
  if (!description ||
      CMFormatDescriptionGetMediaType(description) != kCMMediaType_Audio)
    return;
  const AudioStreamBasicDescription *asbd =
      CMAudioFormatDescriptionGetStreamBasicDescription(description);
  if (!asbd)
    return;

  float peak = -1.0f;
  if (asbd->mFormatID == kAudioFormatLinearPCM) {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sampleBuffer);
    size_t lengthAtOffset = 0, totalLength = 0;
    char *data = NULL;
    if (block &&
        CMBlockBufferGetDataPointer(block, 0, &lengthAtOffset, &totalLength,
                                    &data) == kCMBlockBufferNoErr &&
        data && lengthAtOffset > 0) {
      peak = ScanPeak(asbd, data, lengthAtOffset);
    }
  }

  // No stored value means the app never set a volume, i.e. the 1.0 default.
  NSNumber *base = StoredBaseVolume(renderer);
  float baseVolume = base ? base.floatValue : 1.0f;

  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  os_unfair_lock_lock(&gAudioDiagLock);
  gAudioDiag.seen = YES;
  gAudioDiag.format = *asbd;
  gAudioDiag.baseVolume = baseVolume;
  if (peak >= 0.0f) {
    if (!gAudioDiag.peakValid || peak >= gAudioDiag.peak ||
        now - gAudioDiag.peakTime > kPeakHoldSeconds) {
      gAudioDiag.peak = peak;
      gAudioDiag.peakTime = now;
    }
    gAudioDiag.peakValid = YES;
  } else {
    gAudioDiag.peakValid = NO;
  }
  os_unfair_lock_unlock(&gAudioDiagLock);
}

static NSString *FourCCString(UInt32 code) {
  unsigned char chars[5] = {(code >> 24) & 0xFF, (code >> 16) & 0xFF,
                            (code >> 8) & 0xFF, code & 0xFF, 0};
  for (int i = 0; i < 4; i++) {
    if (chars[i] < 32 || chars[i] > 126)
      chars[i] = '?';
  }
  NSString *string = [NSString stringWithUTF8String:(const char *)chars];
  return [string stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceCharacterSet]];
}

// Two HUD lines; *overFullScale is set when boosted peaks exceed 0 dBFS.
static NSString *AudioDiagnosticsText(float gain, BOOL *overFullScale) {
  *overFullScale = NO;

  NSCountedSet *kinds = [NSCountedSet set];
  for (id renderer in RegisteredRenderers()) {
    if ([renderer isKindOfClass:[AVSampleBufferAudioRenderer class]])
      [kinds addObject:@"SBAR"];
    else if ([renderer isKindOfClass:[AVPlayer class]])
      [kinds addObject:@"AVP"];
    else if ([renderer isKindOfClass:[AVAudioPlayer class]])
      [kinds addObject:@"AVAP"];
    else if ([renderer isKindOfClass:[AVAudioPlayerNode class]])
      [kinds addObject:@"NODE"];
  }
  NSMutableArray<NSString *> *kindParts = [NSMutableArray array];
  for (NSString *kind in @[ @"SBAR", @"AVP", @"AVAP", @"NODE" ]) {
    NSUInteger count = [kinds countForObject:kind];
    if (count)
      [kindParts addObject:[NSString stringWithFormat:@"%@x%lu", kind,
                                                      (unsigned long)count]];
  }
  NSString *renderers =
      kindParts.count ? [kindParts componentsJoinedByString:@" "] : @"none";

  os_unfair_lock_lock(&gAudioDiagLock);
  __typeof__(gAudioDiag) diag = gAudioDiag;
  os_unfair_lock_unlock(&gAudioDiagLock);

  if (!diag.seen) {
    return [NSString
        stringWithFormat:@"src: no SBAR buffers seen | %@\npeak: n/a",
                         renderers];
  }

  const AudioStreamBasicDescription *f = &diag.format;
  NSString *format;
  if (f->mFormatID == kAudioFormatLinearPCM) {
    BOOL isFloat = (f->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    format = [NSString stringWithFormat:@"lpcm %@%u %.1fk %uch",
                                        isFloat ? @"f" : @"i",
                                        (unsigned)f->mBitsPerChannel,
                                        f->mSampleRate / 1000.0,
                                        (unsigned)f->mChannelsPerFrame];
  } else {
    format = [NSString stringWithFormat:@"%@ %.1fk %uch",
                                        FourCCString(f->mFormatID),
                                        f->mSampleRate / 1000.0,
                                        (unsigned)f->mChannelsPerFrame];
  }

  NSString *peakLine;
  if (!diag.peakValid) {
    peakLine = (f->mFormatID == kAudioFormatLinearPCM)
                   ? @"peak: n/a (unsupported layout)"
                   : @"peak: n/a (compressed)";
  } else if (diag.peak <= 0.0f) {
    peakLine = @"peak: silent";
  } else {
    // Output peak = source peak x app volume x gain.
    float srcDB = 20.0f * log10f(diag.peak);
    float applied = diag.baseVolume * gain;
    if (applied > 0.0f) {
      float outDB = srcDB + 20.0f * log10f(applied);
      *overFullScale = outDB > 0.0f;
      peakLine = [NSString
          stringWithFormat:@"peak %.1f, app x%.2f -> %+.1f dBFS%@", srcDB,
                           diag.baseVolume, outDB,
                           *overFullScale ? @" CLIP" : @""];
    } else {
      peakLine = [NSString stringWithFormat:@"peak %.1f, app x%.2f -> muted",
                                            srcDB, diag.baseVolume];
    }
  }

  return [NSString
      stringWithFormat:@"src: %@ | %@\n%@", format, renderers, peakLine];
}

// -----------------------------------------------------
// Gesture position <-> gain
//
// The gesture keeps a "raw" position in dB. A flat detent of +-kDetentDB
// around 0 dB holds exactly 100%; outside it the value moves in kGainStepDB
// steps. The raw position is clamped, so reversing after overshooting an end
// responds immediately.
// -----------------------------------------------------

static float RawPositionMin(void) {
  return kMinGainDB - kGainStepDB - kDetentDB;
}

static float RawPositionMax(void) { return kMaxGainDB + kDetentDB; }

static float EffectiveDBFromRaw(float raw) {
  if (fabsf(raw) <= kDetentDB)
    return 0.0f;
  float db = raw - copysignf(kDetentDB, raw);
  return roundf(db / kGainStepDB) * kGainStepDB;
}

static float GainFromEffectiveDB(float db) {
  if (db < kMinGainDB - kGainStepDB * 0.5f)
    return 0.0f; // muted
  if (db > kMaxGainDB - kGainStepDB * 0.5f)
    return kMaxGain; // land exactly on the maximum
  return powf(10.0f, db / 20.0f);
}

static float RawFromGain(float gain) {
  float db = (gain > 0.0f) ? 20.0f * log10f(gain) : kMinGainDB - kGainStepDB;
  if (fabsf(db) < 0.001f)
    return 0.0f;
  float raw = db + copysignf(kDetentDB, db);
  return fminf(fmaxf(raw, RawPositionMin()), RawPositionMax());
}

// -----------------------------------------------------
// High level AVFoundation / MediaPlayer Hooks
// -----------------------------------------------------

%hook AVPlayer
- (instancetype)init {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (instancetype)initWithPlayerItem:(AVPlayerItem *)item {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (void)setVolume:(float)volume {
  RegisterRenderer(self);
  StoreBaseVolume(self, volume);
  %orig(EffectiveVolume(volume));
}
%end

%hook AVAudioPlayerNode
- (instancetype)init {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (void)setVolume:(float)volume {
  RegisterRenderer(self);
  StoreBaseVolume(self, volume);
  %orig(EffectiveVolume(volume));
}
%end

%hook AVAudioPlayer
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)outError {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (void)setVolume:(float)volume {
  RegisterRenderer(self);
  StoreBaseVolume(self, volume);
  %orig(EffectiveVolume(volume));
}
%end

%hook AVSampleBufferAudioRenderer
- (instancetype)init {
  id orig = %orig;
  RendererDidInit(orig);
  return orig;
}
- (void)setVolume:(float)volume {
  RegisterRenderer(self);
  StoreBaseVolume(self, volume);
  %orig(EffectiveVolume(volume));
}
%end

%group AudioDiagnostics
%hook AVSampleBufferAudioRenderer
- (void)enqueueSampleBuffer:(CMSampleBufferRef)sampleBuffer {
  InspectSampleBuffer(self, sampleBuffer);
  %orig;
}
%end
%end

// -----------------------------------------------------
// Right-edge volume gesture
//
// A gesture recognizer on the app's window instead of swallowing events in
// -[UIWindow sendEvent:]. Touches reach the app untouched until the gesture
// is recognized; only then does UIKit cancel them in the views below. Taps
// and scrolls that start at the edge therefore keep working, and UIKit
// arbitrates against scroll views and other tweaks' gestures.
//
// Recognition: the touch starts within kEdgeZoneWidth of the right edge, it is
// the only finger on screen, and after kDecisionDistance points of travel it
// is moving inward (left) at most ~40 degrees off horizontal. Steeper
// swipes fail and go to the scroll view as usual.
// -----------------------------------------------------

static const CGFloat kEdgeZoneWidth = 25.0;
static const CGFloat kDecisionDistance = 12.0;
static const CGFloat kHorizontalRatio = 1.2; // inward dx >= 1.2 x |dy| (~40 deg)

@interface VBEdgeVolumeGestureRecognizer : UIGestureRecognizer
- (CGFloat)consumeVerticalDelta;
@end

@implementation VBEdgeVolumeGestureRecognizer {
  UITouch *_trackedTouch;
  CGPoint _startPoint;
  CGPoint _lastPoint;
  CGFloat _pendingDeltaY;
}

- (instancetype)initWithTarget:(id)target action:(SEL)action {
  self = [super initWithTarget:target action:action];
  if (self) {
    self.cancelsTouchesInView = YES; // views get touchesCancelled on takeover
    self.delaysTouchesBegan = NO;    // the app sees every touch immediately
    self.delaysTouchesEnded = NO;
  }
  return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesBegan:touches withEvent:event];

  if (_trackedTouch) {
    // Already following one finger: extra fingers never drive the volume.
    for (UITouch *touch in touches) {
      if (touch != _trackedTouch)
        [self ignoreTouch:touch forEvent:event];
    }
    return;
  }

  UITouch *touch = touches.anyObject;
  UIView *view = self.view;
  if (!view || touches.count != 1 || event.allTouches.count != 1 ||
      touch.type != UITouchTypeDirect) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }

  CGPoint point = [touch locationInView:view];
  if (point.x < CGRectGetWidth(view.bounds) - kEdgeZoneWidth ||
      !IsGestureAvailable()) {
    self.state = UIGestureRecognizerStateFailed;
    return;
  }

  _trackedTouch = touch;
  _startPoint = point;
  _lastPoint = point;
  _pendingDeltaY = 0;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesMoved:touches withEvent:event];
  if (!_trackedTouch || ![touches containsObject:_trackedTouch])
    return;

  CGPoint point = [_trackedTouch locationInView:self.view];

  if (self.state == UIGestureRecognizerStatePossible) {
    CGFloat inward = _startPoint.x - point.x; // > 0 when moving left
    CGFloat vertical = fabs(point.y - _startPoint.y);
    if (hypot(inward, vertical) < kDecisionDistance)
      return; // not enough movement to decide yet

    if (inward > 0 && inward >= kHorizontalRatio * vertical) {
      _lastPoint = point; // vertical tracking starts here: no jump on lock-in
      _pendingDeltaY = 0;
      self.state = UIGestureRecognizerStateBegan;
    } else {
      self.state = UIGestureRecognizerStateFailed;
    }
    return;
  }

  _pendingDeltaY += point.y - _lastPoint.y;
  _lastPoint = point;
  self.state = UIGestureRecognizerStateChanged;
}

- (void)finishTrackedTouchIn:(NSSet<UITouch *> *)touches
                   cancelled:(BOOL)cancelled {
  if (!_trackedTouch || ![touches containsObject:_trackedTouch])
    return;
  if (self.state == UIGestureRecognizerStatePossible) {
    self.state = UIGestureRecognizerStateFailed; // a tap: leave it to the app
  } else if (self.state == UIGestureRecognizerStateBegan ||
             self.state == UIGestureRecognizerStateChanged) {
    self.state = cancelled ? UIGestureRecognizerStateCancelled
                           : UIGestureRecognizerStateEnded;
  }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesEnded:touches withEvent:event];
  [self finishTrackedTouchIn:touches cancelled:NO];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches
               withEvent:(UIEvent *)event {
  [super touchesCancelled:touches withEvent:event];
  [self finishTrackedTouchIn:touches cancelled:YES];
}

- (void)reset {
  [super reset];
  _trackedTouch = nil;
  _pendingDeltaY = 0;
}

- (CGFloat)consumeVerticalDelta {
  CGFloat delta = _pendingDeltaY;
  _pendingDeltaY = 0;
  return delta;
}

// Pans and swipes (scroll views, YouTube's own gestures, other tweaks) wait
// for this recognizer to decide. It fails on touch-down for anything outside
// the edge zone, so normal interaction is not delayed; for edge touches the
// decision comes within kDecisionDistance points of travel.
- (BOOL)shouldBeRequiredToFailByGestureRecognizer:
    (UIGestureRecognizer *)otherGestureRecognizer {
  return [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] ||
         [otherGestureRecognizer isKindOfClass:[UISwipeGestureRecognizer class]];
}

// This recognizer sits on the window, so by default any recognizer deeper in
// the app that recognizes first (a press, a custom or SwiftUI gesture) would
// cancel it. An edge swipe must win regardless.
- (BOOL)canBePreventedByGestureRecognizer:
    (UIGestureRecognizer *)preventingGestureRecognizer {
  return NO;
}

@end

@interface VBVolumeGestureController : NSObject
+ (instancetype)sharedController;
- (void)attachToWindow:(UIWindow *)window;
- (void)attachToAllWindows;
@end

static const void *kGestureAttachedKey = &kGestureAttachedKey;

static BOOL IsEligibleGestureWindow(UIWindow *window) {
  if (![window isKindOfClass:[UIWindow class]])
    return NO;
  if (window.windowLevel >= UIWindowLevelStatusBar)
    return NO;
  // Never attach to keyboard / text-effects windows: key presses at the right
  // edge must not be touched.
  NSString *className = NSStringFromClass([window class]);
  if ([className containsString:@"Keyboard"] ||
      [className containsString:@"TextEffects"])
    return NO;
  return YES;
}

@implementation VBVolumeGestureController {
  float _rawPosition;
  UISelectionFeedbackGenerator *_feedback;
  CFAbsoluteTime _lastDiagnosticsUpdate;
}

+ (instancetype)sharedController {
  static VBVolumeGestureController *sharedInstance = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    sharedInstance = [[self alloc] init];
  });
  return sharedInstance;
}

- (void)attachToWindow:(UIWindow *)window {
  if (!IsEligibleGestureWindow(window) ||
      objc_getAssociatedObject(window, kGestureAttachedKey))
    return;
  VBEdgeVolumeGestureRecognizer *recognizer =
      [[VBEdgeVolumeGestureRecognizer alloc]
          initWithTarget:self
                  action:@selector(handleGesture:)];
  [window addGestureRecognizer:recognizer];
  objc_setAssociatedObject(window, kGestureAttachedKey, @YES,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)attachToAllWindows {
  for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]])
      continue;
    for (UIWindow *window in ((UIWindowScene *)scene).windows) {
      [self attachToWindow:window];
    }
  }
}

- (void)refreshDiagnosticsForce:(BOOL)force {
  if (!ENABLE_AUDIO_DIAGNOSTICS)
    return;
  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  if (!force && now - _lastDiagnosticsUpdate < 0.25)
    return;
  _lastDiagnosticsUpdate = now;
  BOOL over = NO;
  NSString *text = AudioDiagnosticsText(gGain, &over);
  [[YTVolumeHUD sharedHUD] setDetailText:text warning:over];
}

- (void)handleGesture:(VBEdgeVolumeGestureRecognizer *)recognizer {
  YTVolumeHUD *hud = [YTVolumeHUD sharedHUD];

  switch (recognizer.state) {
  case UIGestureRecognizerStateBegan:
    _rawPosition = RawFromGain(gGain);
    _feedback = [[UISelectionFeedbackGenerator alloc] init];
    [_feedback prepare];
    [hud beginTrackingInView:recognizer.view gain:gGain];
    [self refreshDiagnosticsForce:YES];
    break;

  case UIGestureRecognizerStateChanged: {
    // Finger up (negative dy) = louder.
    CGFloat dy = [recognizer consumeVerticalDelta];
    float raw = _rawPosition - (float)dy / kPointsPerDB;
    _rawPosition = fminf(fmaxf(raw, RawPositionMin()), RawPositionMax());

    float gain = GainFromEffectiveDB(EffectiveDBFromRaw(_rawPosition));
    if (gain != gGain) {
      SetGain(gain);
      // Haptic tick when landing on 100%, the maximum, or mute.
      if (gain == 1.0f || gain == kMaxGain || gain == 0.0f) {
        [_feedback selectionChanged];
        [_feedback prepare];
      }
      [hud updateGain:gain];
      [self refreshDiagnosticsForce:YES];
    } else {
      [self refreshDiagnosticsForce:NO]; // keep the peak reading live
    }
    break;
  }

  case UIGestureRecognizerStateEnded:
  case UIGestureRecognizerStateCancelled:
    _feedback = nil;
    [hud endTracking];
    break;

  default:
    break;
  }
}

@end

// -----------------------------------------------------
// YouTube In-App Settings Integration
// -----------------------------------------------------

// The settings view controller is only reachable through a private ivar. Look
// it up defensively: if YouTube renames it, the section stays empty instead of
// throwing NSUndefinedKeyException.
static id SettingsViewControllerForManager(id manager) {
  Ivar ivar = class_getInstanceVariable(object_getClass(manager),
                                        "_settingsViewControllerDelegate");
  return ivar ? object_getIvar(manager, ivar) : nil;
}

%group YouTubeSettings

%hook YTSettingsGroupData

- (NSArray<NSNumber *> *)orderedCategories {
  NSArray<NSNumber *> *categories = %orig;

  // Only inject into the main settings group (type 1)
  if (self.type != 1 || !categories)
    return categories;

  // If YouGroupSettings is installed it already lists this section in its
  // "Tweaks" group; let it handle grouping.
  if (class_getClassMethod(objc_getClass("YTSettingsGroupData"),
                           @selector(tweaks)))
    return categories;

  if ([categories containsObject:@(TweakSection)])
    return categories;

  NSMutableArray<NSNumber *> *mutableCategories = [categories mutableCopy];
  // Insert our tweak section near the top
  [mutableCategories insertObject:@(TweakSection) atIndex:0];
  return [mutableCategories copy];
}

+ (NSMutableArray<NSNumber *> *)tweaks {
  NSMutableArray<NSNumber *> *tweaks = %orig;
  if (tweaks && ![tweaks containsObject:@(TweakSection)]) {
    [tweaks addObject:@(TweakSection)];
  }
  return tweaks;
}

%end

%hook YTAppSettingsPresentationData

+ (NSArray<NSNumber *> *)settingsCategoryOrder {
  NSArray<NSNumber *> *order = %orig;
  if (!order || [order containsObject:@(TweakSection)])
    return order;

  NSUInteger insertIndex = [order indexOfObject:@(1)];
  if (insertIndex == NSNotFound)
    return order;

  NSMutableArray<NSNumber *> *mutableOrder = [order mutableCopy];
  [mutableOrder insertObject:@(TweakSection) atIndex:insertIndex + 1];
  return [mutableOrder copy];
}

%end

%hook YTSettingsSectionItemManager

%new(v@:@)
- (void)updateVolumeBoostYTSectionWithEntry:(id)entry {
  Class YTSettingsSectionItemClass = %c(YTSettingsSectionItem);
  YTSettingsViewController *settingsViewController =
      SettingsViewControllerForManager(self);
  if (!YTSettingsSectionItemClass || !settingsViewController)
    return;

  NSMutableArray<YTSettingsSectionItem *> *sectionItems =
      [NSMutableArray array];

  YTSettingsSectionItem *enableTweak = [YTSettingsSectionItemClass
          switchItemWithTitle:@"Enable VolumeBoostYT"
             titleDescription:@"Swipe in from the right edge, then drag up "
                              @"or down to change YouTube's volume (up to "
                              @"+46 dB)."
      accessibilityIdentifier:nil
                     switchOn:IsVolumeBoostYTEnabled()
                  switchBlock:^BOOL(YTSettingsCell *cell, BOOL enabled) {
                    [[NSUserDefaults standardUserDefaults]
                        setBool:enabled
                         forKey:kVolumeBoostYTEnabledKey];
                    gTweakEnabled = enabled;

                    // Disabling restores every player to the app's own volume
                    // and starts from 100% when re-enabled.
                    if (!enabled) {
                      SetGain(1.0f);
                    }
                    ReapplyGainToAllRenderers();
                    return YES;
                  }
                settingItemId:0];
  [sectionItems addObject:enableTweak];

  if ([settingsViewController
          respondsToSelector:@selector
          (setSectionItems:
               forCategory:title:icon:titleDescription:headerHidden:)]) {
    [settingsViewController setSectionItems:sectionItems
                                forCategory:TweakSection
                                      title:@"VolumeBoostYT"
                                       icon:nil
                           titleDescription:nil
                               headerHidden:NO];
  } else if ([settingsViewController
                 respondsToSelector:@selector
                 (setSectionItems:
                      forCategory:title:titleDescription:headerHidden:)]) {
    [settingsViewController setSectionItems:sectionItems
                                forCategory:TweakSection
                                      title:@"VolumeBoostYT"
                           titleDescription:nil
                               headerHidden:NO];
  }
}

- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry {
  if (category == TweakSection) {
    [self updateVolumeBoostYTSectionWithEntry:entry];
    return;
  }
  %orig;
}

%end

%end // end group YouTubeSettings

%ctor {
  // Never inject into SpringBoard (Home Screen)
  NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
  if ([bundleID isEqualToString:@"com.apple.springboard"]) {
    return;
  }

  LoadTweakEnabled();
  gRenderers = [[NSHashTable alloc]
      initWithOptions:NSPointerFunctionsWeakMemory |
                      NSPointerFunctionsObjectPointerPersonality
             capacity:8];
#if ENABLE_VOLUME_PERSISTENCE
  NSNumber *savedGain =
      [[NSUserDefaults standardUserDefaults] objectForKey:kGainKey];
  if (savedGain) {
    float gain = savedGain.floatValue;
    gGain = (gain >= 0.0f && gain <= kMaxGain) ? gain : 1.0f;
  }
#endif

  // Check if YouTube classes exist instead of relying on Bundle ID,
  // because sideloaded apps (like LiveContainer) often change their Bundle IDs.
  if (NSClassFromString(@"YTSettingsGroupData")) {
    gIsYouTube = YES;
    %init(YouTubeSettings);
  }

  // Core audio hooks are always installed (sideload-friendly).
  %init;
  if (ENABLE_AUDIO_DIAGNOSTICS) {
    %init(AudioDiagnostics);
  }

  // Attach the edge gesture to every eligible window that is shown or becomes
  // key, plus any window that was already up before we got here.
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  for (NSNotificationName name in @[
         UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeKeyNotification
       ]) {
    [center addObserverForName:name
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                      [[VBVolumeGestureController sharedController]
                          attachToWindow:note.object];
                    }];
  }
  [center addObserverForName:UIApplicationDidBecomeActiveNotification
                      object:nil
                       queue:[NSOperationQueue mainQueue]
                  usingBlock:^(NSNotification *note) {
                    [[VBVolumeGestureController sharedController]
                        attachToAllWindows];
                  }];
}
