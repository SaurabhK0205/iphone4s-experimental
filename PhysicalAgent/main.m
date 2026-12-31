#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMotion/CoreMotion.h>
#import "PAEdgeWebSocketClient.h"
#import "PAWakeBlowDetector.h"
#import "PACommandValidator.h"
#import "PAHudLayoutPolicy.h"
#include <pthread.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <signal.h>
#include <libkern/OSAtomic.h>
#include <dlfcn.h>
#include <notify.h>

#ifndef PA_STAGING_BUILD
#define PA_STAGING_BUILD 0
#endif

#ifndef PA_STAGING_EDGE_URL
#define PA_STAGING_EDGE_URL "wss://tars-physical-agent-edge-staging.er-reeler.workers.dev/ws?session=iphone4s-primary"
#endif

// ========================================================
// 1. ATMOSPHERIC CANVAS DEPTH (Pure Obsidian Black Canvas)
// ========================================================
@interface RadialGradientBackgroundView : UIView
@end

@implementation RadialGradientBackgroundView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor blackColor];
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    // Pitch black canvas (#000000) merging seamlessly with iPhone 4S black bezels
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetRGBFillColor(ctx, 0.0f, 0.0f, 0.0f, 1.0f);
        CGContextFillRect(ctx, rect);
    }
}
@end

// ========================================================
// 2. PROCEDURAL EYE CONFIGURATION & MATHEMATICAL UTILITIES
// ========================================================
typedef struct {
    CGFloat centerX;
    CGFloat centerY;
    CGFloat scaleX;
    CGFloat scaleY;
    CGFloat angle;
    CGFloat lowerInnerRadiusX;
    CGFloat lowerInnerRadiusY;
    CGFloat upperInnerRadiusX;
    CGFloat upperInnerRadiusY;
    CGFloat upperOuterRadiusX;
    CGFloat upperOuterRadiusY;
    CGFloat lowerOuterRadiusX;
    CGFloat lowerOuterRadiusY;
    CGFloat upperLidY;
    CGFloat upperLidAngle;
    CGFloat upperLidBend;
    CGFloat lowerLidY;
    CGFloat lowerLidAngle;
    CGFloat lowerLidBend;
    CGFloat saturation;
    CGFloat lightness;
    CGFloat glowSize;
    CGFloat hotSpotCenterX;
    CGFloat hotSpotCenterY;
    CGFloat glowLightness;
} ProceduralEyeConfig;

static inline CGFloat ClampF(CGFloat v, CGFloat minV, CGFloat maxV) {
    if (v < minV) return minV;
    if (v > maxV) return maxV;
    return v;
}

static inline CGFloat LerpF(CGFloat a, CGFloat b, CGFloat t) {
    return a + (b - a) * t;
}

static inline ProceduralEyeConfig ProceduralEyeConfigDefault(void) {
    ProceduralEyeConfig c;
    c.centerX = 0.0f;
    c.centerY = 0.0f;
    c.scaleX = 1.0f;
    c.scaleY = 1.0f;
    c.angle = 0.0f;
    c.lowerInnerRadiusX = 0.55f;
    c.lowerInnerRadiusY = 0.55f;
    c.upperInnerRadiusX = 0.55f;
    c.upperInnerRadiusY = 0.55f;
    c.upperOuterRadiusX = 0.55f;
    c.upperOuterRadiusY = 0.55f;
    c.lowerOuterRadiusX = 0.55f;
    c.lowerOuterRadiusY = 0.55f;
    c.upperLidY = 0.0f;
    c.upperLidAngle = 0.0f;
    c.upperLidBend = 0.0f;
    c.lowerLidY = 0.0f;
    c.lowerLidAngle = 0.0f;
    c.lowerLidBend = 0.0f;
    c.saturation = 0.0f;
    c.lightness = 0.0f;
    c.glowSize = 1.0f;
    c.hotSpotCenterX = 0.0f;
    c.hotSpotCenterY = 0.0f;
    c.glowLightness = 0.85f;
    return c;
}

static inline ProceduralEyeConfig ProceduralEyeConfigLerp(ProceduralEyeConfig a, ProceduralEyeConfig b, CGFloat t) {
    ProceduralEyeConfig c;
    c.centerX = LerpF(a.centerX, b.centerX, t);
    c.centerY = LerpF(a.centerY, b.centerY, t);
    c.scaleX = LerpF(a.scaleX, b.scaleX, t);
    c.scaleY = LerpF(a.scaleY, b.scaleY, t);
    c.angle = LerpF(a.angle, b.angle, t);
    c.lowerInnerRadiusX = LerpF(a.lowerInnerRadiusX, b.lowerInnerRadiusX, t);
    c.lowerInnerRadiusY = LerpF(a.lowerInnerRadiusY, b.lowerInnerRadiusY, t);
    c.upperInnerRadiusX = LerpF(a.upperInnerRadiusX, b.upperInnerRadiusX, t);
    c.upperInnerRadiusY = LerpF(a.upperInnerRadiusY, b.upperInnerRadiusY, t);
    c.upperOuterRadiusX = LerpF(a.upperOuterRadiusX, b.upperOuterRadiusX, t);
    c.upperOuterRadiusY = LerpF(a.upperOuterRadiusY, b.upperOuterRadiusY, t);
    c.lowerOuterRadiusX = LerpF(a.lowerOuterRadiusX, b.lowerOuterRadiusX, t);
    c.lowerOuterRadiusY = LerpF(a.lowerOuterRadiusY, b.lowerOuterRadiusY, t);
    c.upperLidY = LerpF(a.upperLidY, b.upperLidY, t);
    c.upperLidAngle = LerpF(a.upperLidAngle, b.upperLidAngle, t);
    c.upperLidBend = LerpF(a.upperLidBend, b.upperLidBend, t);
    c.lowerLidY = LerpF(a.lowerLidY, b.lowerLidY, t);
    c.lowerLidAngle = LerpF(a.lowerLidAngle, b.lowerLidAngle, t);
    c.lowerLidBend = LerpF(a.lowerLidBend, b.lowerLidBend, t);
    c.saturation = LerpF(a.saturation, b.saturation, t);
    c.lightness = LerpF(a.lightness, b.lightness, t);
    c.glowSize = LerpF(a.glowSize, b.glowSize, t);
    c.hotSpotCenterX = LerpF(a.hotSpotCenterX, b.hotSpotCenterX, t);
    c.hotSpotCenterY = LerpF(a.hotSpotCenterY, b.hotSpotCenterY, t);
    c.glowLightness = LerpF(a.glowLightness, b.glowLightness, t);
    return c;
}

static CGFloat SafeFloatFromArray(NSArray *arr, NSUInteger index, CGFloat fallback) {
    if (!arr || index >= [arr count]) return fallback;
    id obj = [arr objectAtIndex:index];
    if ([obj respondsToSelector:@selector(floatValue)]) {
        CGFloat val = (CGFloat)[obj floatValue];
        if (isnan(val) || isinf(val)) return fallback;
        return val;
    }
    return fallback;
}

static ProceduralEyeConfig ProceduralEyeConfigFromArray(NSArray *arr, ProceduralEyeConfig fallback) {
    if (!arr || ![arr isKindOfClass:[NSArray class]] || [arr count] < 25) {
        return fallback;
    }
    ProceduralEyeConfig c;
    c.centerX = ClampF(SafeFloatFromArray(arr, 0, fallback.centerX), -200.0f, 200.0f);
    c.centerY = ClampF(SafeFloatFromArray(arr, 1, fallback.centerY), -200.0f, 200.0f);
    c.scaleX = ClampF(SafeFloatFromArray(arr, 2, fallback.scaleX), 0.05f, 3.0f);
    c.scaleY = ClampF(SafeFloatFromArray(arr, 3, fallback.scaleY), 0.05f, 3.0f);
    c.angle = ClampF(SafeFloatFromArray(arr, 4, fallback.angle), -180.0f, 180.0f);
    c.lowerInnerRadiusX = ClampF(SafeFloatFromArray(arr, 5, fallback.lowerInnerRadiusX), 0.05f, 1.0f);
    c.lowerInnerRadiusY = ClampF(SafeFloatFromArray(arr, 6, fallback.lowerInnerRadiusY), 0.05f, 1.0f);
    c.upperInnerRadiusX = ClampF(SafeFloatFromArray(arr, 7, fallback.upperInnerRadiusX), 0.05f, 1.0f);
    c.upperInnerRadiusY = ClampF(SafeFloatFromArray(arr, 8, fallback.upperInnerRadiusY), 0.05f, 1.0f);
    c.upperOuterRadiusX = ClampF(SafeFloatFromArray(arr, 9, fallback.upperOuterRadiusX), 0.05f, 1.0f);
    c.upperOuterRadiusY = ClampF(SafeFloatFromArray(arr, 10, fallback.upperOuterRadiusY), 0.05f, 1.0f);
    c.lowerOuterRadiusX = ClampF(SafeFloatFromArray(arr, 11, fallback.lowerOuterRadiusX), 0.05f, 1.0f);
    c.lowerOuterRadiusY = ClampF(SafeFloatFromArray(arr, 12, fallback.lowerOuterRadiusY), 0.05f, 1.0f);
    c.upperLidY = ClampF(SafeFloatFromArray(arr, 13, fallback.upperLidY), 0.0f, 1.0f);
    c.upperLidAngle = ClampF(SafeFloatFromArray(arr, 14, fallback.upperLidAngle), -90.0f, 90.0f);
    c.upperLidBend = ClampF(SafeFloatFromArray(arr, 15, fallback.upperLidBend), -2.0f, 2.0f);
    c.lowerLidY = ClampF(SafeFloatFromArray(arr, 16, fallback.lowerLidY), 0.0f, 1.0f);
    c.lowerLidAngle = ClampF(SafeFloatFromArray(arr, 17, fallback.lowerLidAngle), -90.0f, 90.0f);
    c.lowerLidBend = ClampF(SafeFloatFromArray(arr, 18, fallback.lowerLidBend), -2.0f, 2.0f);
    c.saturation = ClampF(SafeFloatFromArray(arr, 19, fallback.saturation), -1.0f, 1.0f);
    c.lightness = ClampF(SafeFloatFromArray(arr, 20, fallback.lightness), -1.0f, 1.0f);
    c.glowSize = ClampF(SafeFloatFromArray(arr, 21, fallback.glowSize), 0.1f, 3.0f);
    c.hotSpotCenterX = ClampF(SafeFloatFromArray(arr, 22, fallback.hotSpotCenterX), -1.0f, 1.0f);
    c.hotSpotCenterY = ClampF(SafeFloatFromArray(arr, 23, fallback.hotSpotCenterY), -1.0f, 1.0f);
    c.glowLightness = ClampF(SafeFloatFromArray(arr, 24, fallback.glowLightness), 0.0f, 1.0f);
    return c;
}

static NSArray *ProceduralEyeConfigToArray(ProceduralEyeConfig c) {
    return @[
        @(c.centerX), @(c.centerY), @(c.scaleX), @(c.scaleY), @(c.angle),
        @(c.lowerInnerRadiusX), @(c.lowerInnerRadiusY), @(c.upperInnerRadiusX), @(c.upperInnerRadiusY),
        @(c.upperOuterRadiusX), @(c.upperOuterRadiusY), @(c.lowerOuterRadiusX), @(c.lowerOuterRadiusY),
        @(c.upperLidY), @(c.upperLidAngle), @(c.upperLidBend),
        @(c.lowerLidY), @(c.lowerLidAngle), @(c.lowerLidBend),
        @(c.saturation), @(c.lightness), @(c.glowSize),
        @(c.hotSpotCenterX), @(c.hotSpotCenterY), @(c.glowLightness)
    ];
}

// ========================================================
// 3. RETRO CRT SCANLINE OVERLAY
// ========================================================
@interface ScanlineOverlayView : UIView {
    CGFloat _scanlineOpacity;
}
@property (nonatomic, assign) CGFloat scanlineOpacity;
@end

@implementation ScanlineOverlayView
@synthesize scanlineOpacity = _scanlineOpacity;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _scanlineOpacity = 0.10f; // Subtle CRT raster texture without washing out contrast
    }
    return self;
}

- (void)setScanlineOpacity:(CGFloat)opacity {
    _scanlineOpacity = opacity;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    if (_scanlineOpacity <= 0.001f) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextSetRGBFillColor(ctx, 0.0f, 0.0f, 0.0f, _scanlineOpacity);
    for (CGFloat y = 0.0f; y < rect.size.height; y += 3.0f) {
        CGContextFillRect(ctx, CGRectMake(0.0f, y, rect.size.width, 1.0f));
    }
}
@end

// ========================================================
// 4. PROCEDURAL EYE VIEW (Vector & Cozmo Geometry Engine)
// ========================================================
@interface ProceduralEyeView : UIView {
    BOOL _isLeftEye;
    CGPoint _defaultCenter;
    ProceduralEyeConfig _config;

    CGGradientRef _irisGradient;
    CGGradientRef _hotSpotGradient;
    CGColorSpaceRef _rgbColorSpace;
}
@property (nonatomic, assign) ProceduralEyeConfig config;
@property (nonatomic, assign) CGPoint defaultCenter;

- (id)initWithFrame:(CGRect)frame isLeft:(BOOL)isLeft;
- (void)applyConfig:(ProceduralEyeConfig)config;
- (void)setGradientColors:(NSArray *)colors;
- (void)setGlowColor:(UIColor *)color;
@end

@implementation ProceduralEyeView
@synthesize config = _config;
@synthesize defaultCenter = _defaultCenter;

- (id)initWithFrame:(CGRect)frame isLeft:(BOOL)isLeft {
    self = [super initWithFrame:frame];
    if (self) {
        _isLeftEye = isLeft;
        _defaultCenter = CGPointMake(frame.origin.x + frame.size.width / 2.0f, frame.origin.y + frame.size.height / 2.0f);
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;

        _rgbColorSpace = CGColorSpaceCreateDeviceRGB();
        if (_rgbColorSpace) {
            CGFloat irisComponents[8] = {
                0.02f, 0.88f, 1.0f, 1.0f, // Top: electric cyan
                0.00f, 0.62f, 0.88f, 1.0f  // Bottom: deep cyber cyan
            };
            CGFloat irisLocs[2] = { 0.0f, 1.0f };
            _irisGradient = CGGradientCreateWithColorComponents(_rgbColorSpace, irisComponents, irisLocs, 2);

            CGFloat hotComponents[8] = {
                1.0f, 1.0f, 1.0f, 0.95f, // Center: pure glowing white-hot core
                0.02f, 0.88f, 1.0f, 0.0f  // Outer: seamless blend into cyan
            };
            CGFloat hotLocs[2] = { 0.0f, 1.0f };
            _hotSpotGradient = CGGradientCreateWithColorComponents(_rgbColorSpace, hotComponents, hotLocs, 2);
        }

        // High-contrast retro display: zero shadow blur silhouette
        self.layer.shadowColor = nil;
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowRadius = 0.0f;

        _config = ProceduralEyeConfigDefault();
        [self applyConfig:_config];
    }
    return self;
}

- (void)setGradientColors:(NSArray *)colors {
    if (colors && [colors count] >= 2 && _rgbColorSpace) {
        id obj1 = [colors objectAtIndex:0];
        id obj2 = [colors objectAtIndex:1];
        CGColorRef cg1 = [obj1 isKindOfClass:[UIColor class]] ? [(UIColor *)obj1 CGColor] : (CGColorRef)obj1;
        CGColorRef cg2 = [obj2 isKindOfClass:[UIColor class]] ? [(UIColor *)obj2 CGColor] : (CGColorRef)obj2;

        const CGFloat *comp1 = cg1 ? CGColorGetComponents(cg1) : NULL;
        const CGFloat *comp2 = cg2 ? CGColorGetComponents(cg2) : NULL;
        size_t n1 = cg1 ? CGColorGetNumberOfComponents(cg1) : 0;
        size_t n2 = cg2 ? CGColorGetNumberOfComponents(cg2) : 0;

        CGFloat r1 = (n1 >= 3 && comp1) ? comp1[0] : 0.02f;
        CGFloat g1 = (n1 >= 3 && comp1) ? comp1[1] : 0.88f;
        CGFloat b1 = (n1 >= 3 && comp1) ? comp1[2] : 1.0f;
        CGFloat a1 = (n1 >= 4 && comp1) ? comp1[3] : 1.0f;

        CGFloat r2 = (n2 >= 3 && comp2) ? comp2[0] : 0.00f;
        CGFloat g2 = (n2 >= 3 && comp2) ? comp2[1] : 0.62f;
        CGFloat b2 = (n2 >= 3 && comp2) ? comp2[2] : 0.88f;
        CGFloat a2 = (n2 >= 4 && comp2) ? comp2[3] : 1.0f;

        if (_irisGradient) {
            CGGradientRelease(_irisGradient);
            _irisGradient = NULL;
        }
        CGFloat irisComponents[8] = { r1, g1, b1, a1, r2, g2, b2, a2 };
        CGFloat irisLocs[2] = { 0.0f, 1.0f };
        _irisGradient = CGGradientCreateWithColorComponents(_rgbColorSpace, irisComponents, irisLocs, 2);

        if (_hotSpotGradient) {
            CGGradientRelease(_hotSpotGradient);
            _hotSpotGradient = NULL;
        }
        CGFloat hotComponents[8] = { 1.0f, 1.0f, 1.0f, 0.95f, r1, g1, b1, 0.0f };
        CGFloat hotLocs[2] = { 0.0f, 1.0f };
        _hotSpotGradient = CGGradientCreateWithColorComponents(_rgbColorSpace, hotComponents, hotLocs, 2);

        [self setNeedsDisplay];
    }
}

- (void)setGlowColor:(UIColor *)color {
    // Zero-shadow invariant: pure high-contrast retro display
}

- (void)applyConfig:(ProceduralEyeConfig)config {
    BOOL pathChanged = (
        fabsf(_config.upperLidY - config.upperLidY) > 0.005f ||
        fabsf(_config.upperLidAngle - config.upperLidAngle) > 0.1f ||
        fabsf(_config.upperLidBend - config.upperLidBend) > 0.01f ||
        fabsf(_config.lowerLidY - config.lowerLidY) > 0.005f ||
        fabsf(_config.lowerLidAngle - config.lowerLidAngle) > 0.1f ||
        fabsf(_config.lowerLidBend - config.lowerLidBend) > 0.01f ||
        fabsf(_config.upperInnerRadiusX - config.upperInnerRadiusX) > 0.01f ||
        fabsf(_config.upperOuterRadiusX - config.upperOuterRadiusX) > 0.01f ||
        fabsf(_config.lowerInnerRadiusX - config.lowerInnerRadiusX) > 0.01f ||
        fabsf(_config.lowerOuterRadiusX - config.lowerOuterRadiusX) > 0.01f ||
        fabsf(_config.hotSpotCenterX - config.hotSpotCenterX) > 0.01f ||
        fabsf(_config.hotSpotCenterY - config.hotSpotCenterY) > 0.01f ||
        fabsf(_config.glowSize - config.glowSize) > 0.01f
    );

    _config = config;

    // Hardware-accelerated GPU layer transform: translate, rotate, and scale on PowerVR SGX GPU
    // Mutates CALayer affineTransform exclusively with zero main-thread layout thrashing
    CGFloat rad = config.angle * (CGFloat)(M_PI / 180.0);
    CGAffineTransform t = CGAffineTransformMakeTranslation(config.centerX, config.centerY);
    t = CGAffineTransformRotate(t, rad);
    t = CGAffineTransformScale(t, ClampF(config.scaleX, 0.05f, 3.0f), ClampF(config.scaleY, 0.05f, 3.0f));
    self.layer.affineTransform = t;

    if (pathChanged) {
        [self setNeedsDisplay];
    }
}

static BOOL ApplyEyelidEOClip(CGContextRef ctx, CGFloat W, CGFloat H, CGFloat lidNorm, CGFloat angleDeg, CGFloat bend, BOOL isUpper, BOOL isLeftEye) {
    if (!ctx || W <= 0.0f || H <= 0.0f) return NO;
    CGFloat clampedLid = ClampF(lidNorm, 0.0f, 1.0f);
    if (clampedLid <= 0.001f) return YES;

    CGMutablePathRef eoPath = CGPathCreateMutable();
    if (!eoPath) return NO;

    CGFloat cx = W * 0.5f;
    CGFloat cy = H * 0.5f;
    CGFloat rotSign = isLeftEye ? 1.0f : -1.0f;
    CGFloat rotRad = angleDeg * rotSign * (CGFloat)(M_PI / 180.0);

    CGFloat lidY = isUpper ? (clampedLid * H) : (H - clampedLid * H);
    CGFloat bendH = H * (1.0f - clampedLid) * bend;
    CGFloat edgeY = isUpper ? -H : (H * 2.0f);
    CGFloat ctrlY = isUpper ? (lidY + bendH) : (lidY - bendH);

    CGAffineTransform xf = CGAffineTransformMakeTranslation(cx, cy);
    xf = CGAffineTransformRotate(xf, rotRad);
    xf = CGAffineTransformTranslate(xf, -cx, -cy);

    // Outer universe rect + rotated lid polygon in even-odd rule excludes only the eyelid area
    CGPathAddRect(eoPath, NULL, CGRectMake(-W * 2.0f, -H * 2.0f, W * 5.0f, H * 5.0f));
    CGPathMoveToPoint(eoPath, &xf, -W, edgeY);
    CGPathAddLineToPoint(eoPath, &xf, W * 2.0f, edgeY);
    CGPathAddLineToPoint(eoPath, &xf, W * 2.0f, lidY);
    if (fabsf(bend) > 0.01f) {
        CGPathAddQuadCurveToPoint(eoPath, &xf, cx, ctrlY, -W, lidY);
    } else {
        CGPathAddLineToPoint(eoPath, &xf, -W, lidY);
    }
    CGPathCloseSubpath(eoPath);

    CGContextAddPath(ctx, eoPath);
    CGContextEOClip(ctx);
    CGPathRelease(eoPath);
    return YES;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    CGFloat W = self.bounds.size.width;
    CGFloat H = self.bounds.size.height;
    if (W <= 0.0f || H <= 0.0f) return;

    // 1. True Circular Eye Silhouette (Equal width & height, smooth 2x Retina antialiasing)
    CGFloat diameter = fminf(W, H);
    CGRect circleRect = CGRectMake((W - diameter) * 0.5f, (H - diameter) * 0.5f, diameter, diameter);
    UIBezierPath *eyePath = [UIBezierPath bezierPathWithOvalInRect:circleRect];

    // Clip to the circular eye shape; outer SaveGState restores all clips and CTM at end of drawRect
    CGContextSaveGState(ctx);
    [eyePath addClip];

    // 2. Pre-Draw Even-Odd Eyelid Clips (fail closed if path creation fails so partial frames never leak)
    BOOL clippedOK = ApplyEyelidEOClip(ctx, W, H, _config.upperLidY, _config.upperLidAngle, _config.upperLidBend, YES, _isLeftEye) &&
                     ApplyEyelidEOClip(ctx, W, H, _config.lowerLidY, _config.lowerLidAngle, _config.lowerLidBend, NO, _isLeftEye);

    if (clippedOK) {
        // 3. Base Linear Gradient (Electric Cyber Cyan Body)
        if (_irisGradient) {
            CGContextDrawLinearGradient(ctx, _irisGradient, CGPointMake(0, 0), CGPointMake(0, H), 0);
        }

        // 4. Luminous Radial HotSpot (Radiant glowing white-cyan core)
        CGFloat pupilDx = ClampF(_config.hotSpotCenterX, -1.0f, 1.0f) * (W * 0.25f);
        CGFloat pupilDy = ClampF(_config.hotSpotCenterY, -1.0f, 1.0f) * (H * 0.25f);
        CGPoint hotSpotCenter = CGPointMake(W * 0.5f + pupilDx, H * 0.5f + pupilDy);
        CGFloat glowR = (W * 0.55f) * ClampF(_config.glowSize, 0.4f, 2.5f);

        if (_hotSpotGradient) {
            CGContextDrawRadialGradient(ctx, _hotSpotGradient, hotSpotCenter, 0.0f, hotSpotCenter, glowR, kCGGradientDrawsAfterEndLocation);
        }
    }

    CGContextRestoreGState(ctx);
}

- (void)dealloc {
    if (_irisGradient) {
        CGGradientRelease(_irisGradient);
        _irisGradient = NULL;
    }
    if (_hotSpotGradient) {
        CGGradientRelease(_hotSpotGradient);
        _hotSpotGradient = NULL;
    }
    if (_rgbColorSpace) {
        CGColorSpaceRelease(_rgbColorSpace);
        _rgbColorSpace = NULL;
    }
    [super dealloc];
}
@end

// ========================================================
// 5. EMOTION PRESET GENERATOR (Official Cozmo & Vector 21 Rig)
// ========================================================
static void GetEmotionPreset(NSString *name, ProceduralEyeConfig *outLeft, ProceduralEyeConfig *outRight, UIColor **outTop, UIColor **outBottom) {
    ProceduralEyeConfig left = ProceduralEyeConfigDefault();
    ProceduralEyeConfig right = ProceduralEyeConfigDefault();

    // Restrained Instrument Palette (Phase 3)
    UIColor *cyanTop = [UIColor colorWithRed:0.439 green:0.867 blue:0.949 alpha:1.0];    // #70DDF2
    UIColor *cyanBottom = [UIColor colorWithRed:0.263 green:0.545 blue:0.616 alpha:1.0]; // #438B9D

    UIColor *emeraldTop = [UIColor colorWithRed:0.439 green:0.812 blue:0.655 alpha:1.0]; // #70CFA7
    UIColor *emeraldBottom = [UIColor colorWithRed:0.263 green:0.545 blue:0.616 alpha:1.0]; // #438B9D

    UIColor *amberTop = [UIColor colorWithRed:0.914 green:0.722 blue:0.373 alpha:1.0];   // #E9B85F
    UIColor *amberBottom = [UIColor colorWithRed:0.710 green:0.518 blue:0.196 alpha:1.0];

    UIColor *crimsonAmberTop = [UIColor colorWithRed:0.914 green:0.580 blue:0.373 alpha:1.0];
    UIColor *crimsonAmberBottom = [UIColor colorWithRed:0.680 green:0.360 blue:0.200 alpha:1.0];

    UIColor *crimsonTop = [UIColor colorWithRed:0.890 green:0.416 blue:0.447 alpha:1.0]; // #E36A72
    UIColor *crimsonBottom = [UIColor colorWithRed:0.659 green:0.231 blue:0.263 alpha:1.0];

    UIColor *amethystTop = [UIColor colorWithRed:0.624 green:0.561 blue:0.937 alpha:1.0];
    UIColor *amethystBottom = [UIColor colorWithRed:0.408 green:0.345 blue:0.722 alpha:1.0];

    UIColor *slateBlueTop = [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:0.90]; // #687B89
    UIColor *slateBlueBottom = [UIColor colorWithRed:0.243 green:0.302 blue:0.345 alpha:0.90];

    UIColor *topColor = cyanTop;
    UIColor *bottomColor = cyanBottom;

    NSString *n = [name lowercaseString];

    if ([n isEqualToString:@"happy"]) {
        // Cozmo Happy: Domed upper eyelids, smiling upward lower crescent, glowing emerald
        left.upperOuterRadiusX = 1.0f;
        left.upperInnerRadiusX = 1.0f;
        left.lowerLidY = 0.40f;
        left.lowerLidBend = 0.42f;
        left.hotSpotCenterY = -0.15f;

        right.upperOuterRadiusX = 1.0f;
        right.upperInnerRadiusX = 1.0f;
        right.lowerLidY = 0.40f;
        right.lowerLidBend = 0.42f;
        right.hotSpotCenterY = -0.15f;

        topColor = emeraldTop;
        bottomColor = emeraldBottom;
    } else if ([n isEqualToString:@"amused"]) {
        // Restrained asymmetric squint preserving circular outer silhouette
        left.scaleX = 1.0f;
        left.scaleY = 1.0f;
        left.lowerLidY = 0.26f;
        left.lowerLidBend = 0.22f;
        left.hotSpotCenterY = -0.08f;

        right.scaleX = 1.0f;
        right.scaleY = 1.0f;
        right.lowerLidY = 0.32f;
        right.lowerLidBend = 0.26f;
        right.hotSpotCenterY = -0.10f;

        topColor = emeraldTop;
        bottomColor = emeraldBottom;
    } else if ([n isEqualToString:@"glee"]) {
        // Squeezed joy crescent (⌒ ⌒), radiant emerald
        left.scaleY = 0.75f;
        left.scaleX = 1.05f;
        left.upperOuterRadiusX = 1.0f;
        left.upperInnerRadiusX = 1.0f;
        left.lowerLidY = 0.52f;
        left.lowerLidBend = 0.55f;

        right.scaleY = 0.75f;
        right.scaleX = 1.05f;
        right.upperOuterRadiusX = 1.0f;
        right.upperInnerRadiusX = 1.0f;
        right.lowerLidY = 0.52f;
        right.lowerLidBend = 0.55f;

        topColor = emeraldTop;
        bottomColor = emeraldBottom;
    } else if ([n isEqualToString:@"blink_high"] || [n isEqualToString:@"blink-high"] || [n isEqualToString:@"blinkhigh"]) {
        // Thin horizontal squircle slit high in socket
        left.scaleY = 0.06f;
        left.scaleX = 1.05f;
        left.centerY = -18.0f;

        right.scaleY = 0.06f;
        right.scaleX = 1.05f;
        right.centerY = -18.0f;
    } else if ([n isEqualToString:@"blink_low"] || [n isEqualToString:@"blink-low"] || [n isEqualToString:@"blinklow"]) {
        // Thin horizontal squircle slit low in socket
        left.scaleY = 0.06f;
        left.scaleX = 1.05f;
        left.centerY = 18.0f;

        right.scaleY = 0.06f;
        right.scaleX = 1.05f;
        right.centerY = 18.0f;
    } else if ([n isEqualToString:@"sad_down"] || [n isEqualToString:@"sad_looking_down"] || [n isEqualToString:@"sad"]) {
        // Cozmo Sad: Drooping eyelids (/ \) with gaze shifted down
        left.upperLidY = 0.48f;
        left.upperLidAngle = -20.0f;
        left.hotSpotCenterY = 0.35f;
        left.centerY = 14.0f;

        right.upperLidY = 0.48f;
        right.upperLidAngle = -20.0f;
        right.hotSpotCenterY = 0.35f;
        right.centerY = 14.0f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"sad_up"] || [n isEqualToString:@"sad_looking_up"] || [n isEqualToString:@"pleading"]) {
        // Pleading Sad (/ \) with gaze shifted up
        left.upperLidAngle = -28.0f;
        left.lowerLidY = 0.45f;
        left.hotSpotCenterY = -0.40f;
        left.centerY = -12.0f;

        right.upperLidAngle = -28.0f;
        right.lowerLidY = 0.45f;
        right.hotSpotCenterY = -0.40f;
        right.centerY = -12.0f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"worried"]) {
        // Upper lids slanted (/ \) inner corners high, outer drooped, warm amber
        left.upperLidY = 0.35f;
        left.upperLidAngle = -15.0f;
        left.lowerLidY = 0.15f;

        right.upperLidY = 0.35f;
        right.upperLidAngle = -15.0f;
        right.lowerLidY = 0.15f;

        topColor = amberTop;
        bottomColor = amberBottom;
    } else if ([n isEqualToString:@"focused"] || [n isEqualToString:@"determined"] || [n isEqualToString:@"focused_determined"]) {
        // Sharp horizontal squircle bars (flat lids)
        left.scaleY = 0.65f;
        left.scaleX = 1.05f;
        left.upperLidY = 0.35f;
        left.lowerLidY = 0.35f;

        right.scaleY = 0.65f;
        right.scaleX = 1.05f;
        right.upperLidY = 0.35f;
        right.lowerLidY = 0.35f;
    } else if ([n isEqualToString:@"annoyed"]) {
        // Upper lids drooped flat halfway down, fiery amber
        left.upperLidY = 0.50f;
        left.scaleY = 0.90f;

        right.upperLidY = 0.50f;
        right.scaleY = 0.90f;

        topColor = crimsonAmberTop;
        bottomColor = crimsonAmberBottom;
    } else if ([n isEqualToString:@"surprised"]) {
        // Tall rounded squircles, wide open, luminous amber
        left.scaleX = 1.05f;
        left.scaleY = 1.25f;
        left.glowSize = 1.35f;
        left.upperOuterRadiusX = 0.85f;
        left.upperInnerRadiusX = 0.85f;
        left.lowerOuterRadiusX = 0.85f;
        left.lowerInnerRadiusX = 0.85f;

        right.scaleX = 1.05f;
        right.scaleY = 1.25f;
        right.glowSize = 1.35f;
        right.upperOuterRadiusX = 0.85f;
        right.upperInnerRadiusX = 0.85f;
        right.lowerOuterRadiusX = 0.85f;
        right.lowerInnerRadiusX = 0.85f;

        topColor = amberTop;
        bottomColor = amberBottom;
    } else if ([n isEqualToString:@"skeptic"] || [n isEqualToString:@"skepticism"] || [n isEqualToString:@"skeptical"]) {
        // Asymmetric eyelid geometry preserving circular outer arc
        left.scaleX = 1.0f;
        left.scaleY = 1.0f;
        left.upperLidY = 0.0f;
        left.hotSpotCenterX = 0.14f;

        right.scaleX = 1.0f;
        right.scaleY = 1.0f;
        right.upperLidY = 0.42f;
        right.upperLidAngle = -10.0f;
        right.lowerLidY = 0.16f;
        right.hotSpotCenterX = 0.14f;

        topColor = amberTop;
        bottomColor = amberBottom;
    } else if ([n isEqualToString:@"frustrated"] || [n isEqualToString:@"bored"] || [n isEqualToString:@"frustrated_bored"]) {
        // Half-closed flat eyelids
        left.upperLidY = 0.45f;
        left.lowerLidY = 0.20f;
        left.scaleY = 0.88f;

        right.upperLidY = 0.45f;
        right.lowerLidY = 0.20f;
        right.scaleY = 0.88f;

        topColor = crimsonAmberTop;
        bottomColor = crimsonAmberBottom;
    } else if ([n isEqualToString:@"unimpressed"]) {
        // Flat drooped deadpan upper lids
        left.upperLidY = 0.55f;
        left.scaleY = 0.85f;

        right.upperLidY = 0.55f;
        right.scaleY = 0.85f;
    } else if ([n isEqualToString:@"sleepy"] || [n isEqualToString:@"sleepy_eyes"] || [n isEqualToString:@"sleep"]) {
        // Gradual eyelid closure preserving circular outer arc
        left.upperLidY = 0.68f;
        left.upperLidAngle = -6.0f;
        left.lowerLidY = 0.16f;
        left.scaleX = 1.0f;
        left.scaleY = 1.0f;

        right.upperLidY = 0.68f;
        right.upperLidAngle = -6.0f;
        right.lowerLidY = 0.16f;
        right.scaleX = 1.0f;
        right.scaleY = 1.0f;

        topColor = slateBlueTop;
        bottomColor = slateBlueBottom;
    } else if ([n isEqualToString:@"suspicious"]) {
        // Narrow horizontal squint with slight inward slant
        left.upperLidY = 0.42f;
        left.upperLidAngle = 10.0f;
        left.lowerLidY = 0.45f;
        left.scaleY = 0.75f;

        right.upperLidY = 0.42f;
        right.upperLidAngle = 10.0f;
        right.lowerLidY = 0.45f;
        right.scaleY = 0.75f;

        topColor = amberTop;
        bottomColor = amberBottom;
    } else if ([n isEqualToString:@"squint"]) {
        // Tight horizontal slits
        left.upperLidY = 0.46f;
        left.lowerLidY = 0.46f;
        left.scaleY = 0.55f;

        right.upperLidY = 0.46f;
        right.lowerLidY = 0.46f;
        right.scaleY = 0.55f;
    } else if ([n isEqualToString:@"angry"] || [n isEqualToString:@"anger"]) {
        // Authentic Cozmo Angry: Grounded flat baseline, steep inward-slanted upper brow, fiery crimson
        left.scaleX = 1.0f;
        left.scaleY = 0.95f;
        left.upperLidY = 0.55f;
        left.upperLidAngle = 28.0f;

        right.scaleX = 1.0f;
        right.scaleY = 0.95f;
        right.upperLidY = 0.55f;
        right.upperLidAngle = 28.0f;

        topColor = crimsonTop;
        bottomColor = crimsonBottom;
    } else if ([n isEqualToString:@"furious"] || [n isEqualToString:@"fury"]) {
        // Cozmo Furious: Deeper inward brow, tight lower baseline, deep intense crimson
        left.scaleX = 1.0f;
        left.scaleY = 0.88f;
        left.upperLidY = 0.65f;
        left.upperLidAngle = 34.0f;
        left.lowerLidY = 0.15f;

        right.scaleX = 1.0f;
        right.scaleY = 0.88f;
        right.upperLidY = 0.65f;
        right.upperLidAngle = 34.0f;
        right.lowerLidY = 0.15f;

        topColor = crimsonTop;
        bottomColor = crimsonBottom;
    } else if ([n isEqualToString:@"scared"] || [n isEqualToString:@"fear"]) {
        // Wide tall eyes with bottom lid cut, warning amber-crimson
        left.scaleX = 0.95f;
        left.scaleY = 1.15f;
        left.upperLidAngle = -28.0f;
        left.upperLidBend = 0.10f;
        left.lowerLidY = 0.40f;
        left.lowerLidAngle = -10.0f;

        right.scaleX = 0.95f;
        right.scaleY = 1.15f;
        right.upperLidAngle = -28.0f;
        right.upperLidBend = 0.10f;
        right.lowerLidY = 0.40f;
        right.lowerLidAngle = -10.0f;

        topColor = crimsonAmberTop;
        bottomColor = crimsonAmberBottom;
    } else if ([n isEqualToString:@"awe"] || [n isEqualToString:@"amazement"]) {
        // Huge rounded glowing eyes
        left.scaleX = 1.15f;
        left.scaleY = 1.25f;
        left.glowSize = 1.50f;
        left.lowerLidY = 0.20f;
        left.upperOuterRadiusX = 0.90f;
        left.upperInnerRadiusX = 0.90f;
        left.lowerOuterRadiusX = 0.90f;
        left.lowerInnerRadiusX = 0.90f;

        right.scaleX = 1.15f;
        right.scaleY = 1.25f;
        right.glowSize = 1.50f;
        right.lowerLidY = 0.20f;
        right.upperOuterRadiusX = 0.90f;
        right.upperInnerRadiusX = 0.90f;
        right.lowerOuterRadiusX = 0.90f;
        right.lowerInnerRadiusX = 0.90f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"disgust"]) {
        // Asymmetric disgusted reaction
        left.upperLidY = 0.40f;
        left.upperLidAngle = 10.0f;
        left.lowerLidY = 0.25f;

        right.upperLidY = 0.30f;
        right.upperLidAngle = -20.0f;
        right.lowerLidY = 0.20f;

        topColor = crimsonAmberTop;
        bottomColor = crimsonAmberBottom;
    } else if ([n isEqualToString:@"curious"]) {
        // Tilted inquiry
        left.scaleX = 1.08f;
        left.scaleY = 1.12f;
        left.angle = -5.0f;
        left.hotSpotCenterX = 0.30f;
        left.hotSpotCenterY = -0.25f;

        right.scaleX = 0.95f;
        right.scaleY = 0.95f;
        right.upperLidY = 0.15f;
        right.angle = -3.0f;
        right.hotSpotCenterX = 0.30f;
        right.hotSpotCenterY = -0.25f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"thinking"]) {
        left.scaleX = 0.96f;
        left.scaleY = 0.96f;
        left.upperLidY = 0.24f;
        left.lowerLidY = 0.08f;
        left.hotSpotCenterX = 0.32f;
        left.hotSpotCenterY = -0.45f;

        right.scaleX = 0.96f;
        right.scaleY = 0.96f;
        right.upperLidY = 0.14f;
        right.lowerLidY = 0.08f;
        right.hotSpotCenterX = 0.32f;
        right.hotSpotCenterY = -0.45f;

        topColor = amethystTop;
        bottomColor = amethystBottom;
    } else if ([n isEqualToString:@"alert"]) {
        left.scaleX = 1.05f;
        left.scaleY = 1.15f;
        left.upperLidY = 0.18f;
        left.upperLidAngle = 12.0f;
        left.glowSize = 0.85f;

        right.scaleX = 1.05f;
        right.scaleY = 1.15f;
        right.upperLidY = 0.18f;
        right.upperLidAngle = 12.0f;
        right.glowSize = 0.85f;

        topColor = crimsonTop;
        bottomColor = crimsonBottom;
    } else if ([n isEqualToString:@"listening"]) {
        // Uniformly expanded attentive circle
        left.scaleX = 1.04f;
        left.scaleY = 1.04f;
        left.hotSpotCenterY = -0.08f;

        right.scaleX = 1.04f;
        right.scaleY = 1.04f;
        right.hotSpotCenterY = -0.08f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"awaiting_reply"]) {
        // Relaxed, engaged circular aperture
        left.scaleX = 1.0f;
        left.scaleY = 1.0f;
        left.lowerLidY = 0.08f;
        left.hotSpotCenterY = -0.05f;

        right.scaleX = 1.0f;
        right.scaleY = 1.0f;
        right.lowerLidY = 0.08f;
        right.hotSpotCenterY = -0.05f;

        topColor = emeraldTop;
        bottomColor = emeraldBottom;
    } else if ([n isEqualToString:@"error"]) {
        // Serious circular-aperture error geometry independent of color
        left.scaleX = 0.96f;
        left.scaleY = 0.96f;
        left.upperLidY = 0.36f;
        left.upperLidAngle = 14.0f;
        left.lowerLidY = 0.16f;

        right.scaleX = 0.96f;
        right.scaleY = 0.96f;
        right.upperLidY = 0.36f;
        right.upperLidAngle = 14.0f;
        right.lowerLidY = 0.16f;

        topColor = crimsonTop;
        bottomColor = crimsonBottom;
    } else if ([n isEqualToString:@"asleep"]) {
        left.scaleY = 0.35f;
        left.upperLidY = 0.80f;
        left.lowerLidY = 0.20f;
        left.centerY = 20.0f;

        right.scaleY = 0.35f;
        right.upperLidY = 0.80f;
        right.lowerLidY = 0.20f;
        right.centerY = 20.0f;

        topColor = slateBlueTop;
        bottomColor = slateBlueBottom;
    } else if ([n isEqualToString:@"confused"]) {
        left.scaleX = 1.05f;
        left.scaleY = 1.10f;
        left.angle = 6.0f;
        left.upperLidY = 0.15f;
        left.lowerLidY = 0.20f;
        left.lowerLidBend = 0.20f;

        right.scaleX = 0.90f;
        right.scaleY = 0.85f;
        right.angle = -8.0f;
        right.upperLidY = 0.30f;
        right.upperLidAngle = -10.0f;
        right.lowerLidY = 0.20f;
        right.lowerLidAngle = 5.0f;
        right.lowerLidBend = 0.20f;

        topColor = amberTop;
        bottomColor = amberBottom;
    } else if ([n isEqualToString:@"glance_left"]) {
        left.hotSpotCenterX = -0.65f;
        left.centerX = -8.0f;
        right.hotSpotCenterX = -0.65f;
        right.centerX = -8.0f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else if ([n isEqualToString:@"glance_right"]) {
        left.hotSpotCenterX = 0.65f;
        left.centerX = 8.0f;
        right.hotSpotCenterX = 0.65f;
        right.centerX = 8.0f;

        topColor = cyanTop;
        bottomColor = cyanBottom;
    } else {
        // Default Neutral: pure electric cyan rounded squircles
        topColor = cyanTop;
        bottomColor = cyanBottom;
    }

    if (outLeft) *outLeft = left;
    if (outRight) *outRight = right;
    if (outTop) *outTop = topColor;
    if (outBottom) *outBottom = bottomColor;
}

// ========================================================
// DISK & MEMORY HYGIENE (/tmp Artifact Pruner)
// ========================================================
static dispatch_queue_t GetPruneQueue(void) {
    static dispatch_queue_t s_pruneQueue = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_pruneQueue = dispatch_queue_create("com.physicalagent.prune", DISPATCH_QUEUE_SERIAL);
    });
    return s_pruneQueue;
}

static void PruneOldTmpArtifacts(void) {
    dispatch_async(GetPruneQueue(), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *candidateDirs = @[@"/tmp", @"/private/var/tmp"];
        NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-1800];

        for (NSString *tmpDir in candidateDirs) {
            NSError *err = nil;
            NSArray *files = [fm contentsOfDirectoryAtPath:tmpDir error:&err];
            if (!files || err) continue;

            for (NSString *file in files) {
                if ([file hasPrefix:@"companion_snapshot_"] ||
                    [file hasPrefix:@"companion_audio_"] ||
                    [file hasPrefix:@"companion_screen_"]) {
                    NSString *ext = [file pathExtension];
                    if (![ext isEqualToString:@"jpg"] && ![ext isEqualToString:@"wav"] && ![ext isEqualToString:@"png"]) {
                        continue;
                    }
                    NSString *fullPath = [tmpDir stringByAppendingPathComponent:file];
                    NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
                    if (![[attrs fileType] isEqualToString:NSFileTypeRegular]) {
                        continue;
                    }
                    NSDate *modDate = [attrs fileModificationDate];
                    if (modDate && [modDate compare:cutoff] == NSOrderedAscending) {
                        [fm removeItemAtPath:fullPath error:nil];
                    }
                }
            }
        }
    });
}

@class DeskCompanionViewController;
static DeskCompanionViewController *g_viewController = nil;

typedef NS_ENUM(NSInteger, MonolithPowerState) {
    MonolithPowerStateActive = 0,
    MonolithPowerStateAmbientIdle = 1,
    MonolithPowerStateObsidianStandby = 2
};

typedef struct {
    void *handle;
    void (*setScreenBlanked)(BOOL);
    void (*willUnblank)(void);
    void (*setBacklightFactorWithFade)(float, float);
    void (*requestProximityMode)(int);
    BOOL (*getObjectWithinProximity)(void);
    BOOL (*isDetectionActive)(void);
    BOOL loaded;
} BKSProximityBridge;

static BKSProximityBridge s_bridge = {NULL, NULL, NULL, NULL, NULL, NULL, NULL, NO};

static BKSProximityBridge GetBKSProximityBridge(void) {
    static dispatch_once_t s_once;
    dispatch_once(&s_once, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW);
        if (handle) {
            s_bridge.handle = handle;
            s_bridge.setScreenBlanked = (void (*)(BOOL))dlsym(handle, "BKSDisplayServicesSetScreenBlanked");
            s_bridge.willUnblank = (void (*)(void))dlsym(handle, "BKSDisplayServicesWillUnblank");
            s_bridge.setBacklightFactorWithFade = (void (*)(float, float))dlsym(handle, "BKSHIDServicesSetBacklightFactorWithFadeDuration");
            s_bridge.requestProximityMode = (void (*)(int))dlsym(handle, "BKSHIDServicesRequestProximityDetectionMode");
            s_bridge.getObjectWithinProximity = (BOOL (*)(void))dlsym(handle, "BKSHIDServicesGetObjectWithinProximity");
            if (!s_bridge.getObjectWithinProximity) {
                s_bridge.getObjectWithinProximity = (BOOL (*)(void))dlsym(handle, "_BKSHIDGetObjectWithinProximity");
            }
            s_bridge.isDetectionActive = (BOOL (*)(void))dlsym(handle, "BKSHIDServicesProximityDetectionActive");
            if (!s_bridge.isDetectionActive) {
                s_bridge.isDetectionActive = (BOOL (*)(void))dlsym(handle, "_BKSHIDGetProximityDetectionActive");
            }
            s_bridge.loaded = YES;
        }
    });
    return s_bridge;
}

static void UnloadBKSProximityBridge(void) {
    if (s_bridge.handle) {
        dlclose(s_bridge.handle);
        s_bridge.handle = NULL;
        s_bridge.loaded = NO;
    }
}

static float s_activeBrightnessFallback = 0.85f;

static void ApplyDisplayBacklightFactor(float factor, float duration) {
    BKSProximityBridge bridge = GetBKSProximityBridge();
    float clamped = ClampF(factor, 0.01f, 1.0f);
    if (bridge.setBacklightFactorWithFade) {
        bridge.setBacklightFactorWithFade(clamped, MAX(0.0f, duration));
    } else {
        [UIScreen mainScreen].brightness = ClampF(s_activeBrightnessFallback * clamped, 0.01f, 1.0f);
    }
}

static void SuppressSpringBoardProximityBlank(int notifyToken) {
    if (notifyToken == 0) return;
    uint64_t state = 0;
    if (notify_get_state(notifyToken, &state) == 0 && state != 0) {
        // Clear notify state and repost immediately so SpringBoard cancels its 0.5s setBacklightFactorToZeroAfterDelay
        notify_set_state(notifyToken, 0);
        notify_post("com.apple.backboard.proximity.changed");
    }
}

static void ForceUnblankDisplay(float brightness) {
    BKSProximityBridge bridge = GetBKSProximityBridge();
    if (bridge.willUnblank) {
        bridge.willUnblank();
    }
    if (bridge.setScreenBlanked) {
        bridge.setScreenBlanked(NO);
    }
    if (bridge.setBacklightFactorWithFade) {
        bridge.setBacklightFactorWithFade(1.0f, 0.0f);
    }
    if (brightness > 0.05f && [UIScreen mainScreen].brightness < brightness - 0.05f) {
        [UIScreen mainScreen].brightness = brightness;
    }
}

static void EnsureProximityModeOnly(int mode) {
    BKSProximityBridge bridge = GetBKSProximityBridge();
    if (bridge.requestProximityMode) {
        bridge.requestProximityMode(mode);
    }
}

static void EnsurePassiveProximityMode(int mode, float brightness) {
    ForceUnblankDisplay(brightness);
    EnsureProximityModeOnly(mode);
}

static volatile int32_t s_activeProximityGen = 0;

typedef enum {
    PAConvStateIdleWakeListening = 0,
    PAConvStateUserSpeaking = 1,
    PAConvStateProcessing = 2,
    PAConvStateTarsSpeaking = 3,
    PAConvStateAwaitingUserReply = 4,
    PAConvStateConversationTimeout = 5
} PAConvState;

@interface DeskCompanionViewController : UIViewController <UIGestureRecognizerDelegate, AVAudioRecorderDelegate, AVAudioPlayerDelegate, PAEdgeWebSocketClientDelegate> {
    // Canvas Background
    RadialGradientBackgroundView *_bgView;

    // HUD Elements
    UIView *_statusBarPill;
    UILabel *_connectionLabel;
    UILabel *_clockLabel;
    UILabel *_batteryLabel;

    // Entity Elements: Recessed Sockets
    UIView *_leftSocket;
    UIView *_rightSocket;

    // Entity Elements: Procedural Vector Eyes (Vector & Cozmo Architecture)
    UIView *_eyeContainer;
    ProceduralEyeView *_leftEye;
    ProceduralEyeView *_rightEye;
    ScanlineOverlayView *_scanlineOverlay;

    // Procedural Interpolator State
    CADisplayLink *_proceduralDisplayLink;
    ProceduralEyeConfig _leftCurrentConfig;
    ProceduralEyeConfig _leftTargetConfig;
    ProceduralEyeConfig _leftStartConfig;
    ProceduralEyeConfig _rightCurrentConfig;
    ProceduralEyeConfig _rightTargetConfig;
    ProceduralEyeConfig _rightStartConfig;
    ProceduralEyeConfig _leftTargetExpressionConfig;
    ProceduralEyeConfig _rightTargetExpressionConfig;
    NSTimeInterval _animStartTime;
    NSTimeInterval _animDuration;
    BOOL _isInterpolating;
    BOOL _interpolateEaseOut;
    void (^_interpolationCompletion)(void);

    // Audio Visualizer Waveform (5 bars)
    UIView *_waveformContainer;
    UIView *_waveBars[5];
    NSTimer *_waveTimer;
    BOOL _isSpeaking;

    // Bottom Thought Pill
    UIView *_thoughtCard;
    UIView *_statusDot;
    UILabel *_statusTitleLabel;
    UILabel *_statusSubtitleLabel;
    UILabel *_hudMetaLabel;

    // Timers & State
    NSTimer *_clockTimer;
    NSTimer *_blinkTimer;
    NSTimer *_saccadeTimer;
    NSTimer *_pruneTimer;
    NSTimer *_reactionTimer;
    NSUInteger _saccadeGeneration;
    NSUInteger _hudTransientGen;
    BOOL _isBlinking;
    BOOL _isPanning;
    BOOL _zenMode;
    BOOL _hudTelemetryVisible;
    BOOL _hudTransientThoughtActive;
    BOOL _isWakeHearing;
    BOOL _hasCriticalBatteryWarning;
    BOOL _hasConnectionError;
    volatile int32_t _wakeWaveDispatchPending;
    volatile int32_t _pendingWakeDBFSBits;
    float _speakingWavePhase;
    BOOL _reducedMotion;
    BOOL _observersAdded;
    NSString *_currentExpression;
    CGPoint _defaultEyePositionLeft;
    CGPoint _defaultEyePositionRight;
    CGRect _defaultEyeFrameLeft;
    CGRect _defaultEyeFrameRight;

    // Audio Microphone & Speaker Hardware
    AVAudioRecorder *_audioRecorder;
    AVAudioPlayer *_audioPlayer;
    NSString *_currentAudioPath;
    NSTimer *_audioTimeoutTimer;
    NSTimer *_micMeterTimer;
    BOOL _isRecording;
    void (^_audioRecordCompletion)(NSString *path, NSUInteger size, NSError *err);

    // Motion & Orientation Sensors (CoreMotion & UIDevice)
    CMMotionManager *_motionManager;
    NSOperationQueue *_motionQueue;
    NSTimeInterval _lastShakeTime;
    CMAcceleration _lastAccel;
    double _prevAccelMag;
    UIInterfaceOrientation _currentOrientation;
    UIInterfaceOrientation _pendingOrientation;
    BOOL _isTransitioningOrientation;
    NSTimeInterval _lastOrientationChangeTime;

    // Monolith Power & Proximity State Machine
    MonolithPowerState _powerState;
    NSTimeInterval _lastActivityTime;
    NSTimeInterval _idleTimeoutSeconds;
    NSTimeInterval _standbyTimeoutSeconds;
    float _activeBrightness;
    float _currentBacklightFactor;
    NSTimer *_standbyWatchdogTimer;
    NSTimer *_antiBlankTimer;
    NSTimer *_proximityPollTimer;
    NSString *_lastWakeReason;
    BOOL _lastProximityNear;
    BOOL _pollHasSampled;
    BOOL _didPlayTouchDownFeedback;
    int _proximityNotifyToken;
    int _blankNotifyToken;
    int _proximityMode;
    float _filteredAx;
    float _filteredAy;
    float _filteredAz;
    UIInterfaceOrientation _candidateOrient;
    int _candidateOrientCount;
    BOOL _isForegroundActive;
    NSUInteger _lifecycleGen;

    // Phase 3.2: Dual-Camera Annoyance & Obstruction Reflex
    BOOL _isCameraBusy;
    BOOL _obstructionActive;
    NSUInteger _obstructionCount;
    NSUInteger _proximityEpisodeGen;
    int _obstructionRetryCount;
    int _rearFlipRetryCount;
    NSTimeInterval _lastObstructionTime;
    float _lastFrontLuminance;
    float _lastRearLuminance;
    NSString *_activeCamera;
    NSString *_lastRearSnapshotPath;
    NSTimer *_obstructionTimer;
    NSTimer *_rearFlipTimer;

    // Phase 3.4: Untethered Cloudflare Edge WebSocket Client
    PAEdgeWebSocketClient *_edgeClient;
    NSString *_edgeLastSpeech;
    NSString *_edgeLastProvider;
    NSDictionary *_edgeLastLatency;
    NSUInteger _edgeSessionGen;
    NSUInteger _edgeTtsSeq;

    // Persistent Identity Offline Cache
    NSDictionary *_cachedPersonality;
    NSDictionary *_cachedMood;
    NSDictionary *_cachedPreferences;
    NSTimeInterval _identitySyncedAt;
    NSTimeInterval _lastPresenceQuipTime;
    NSTimeInterval _lastUserInteractionTime;
    PATurnResponseGate _turnResponseGate;
    NSUInteger _asyncPrepGen;

    // Step 2: Local Behaviour Engine (deterministic, offline-capable)
    float _localAnnoyance;
    float _localCuriosity;
    NSUInteger _recentShakeCount;
    NSUInteger _recentObstructionCount;
    NSUInteger _recentBlowCount;
    NSUInteger _ignoreStreak;
    NSTimeInterval _lastShakeEpisodeTime;
    NSTimeInterval _lastObstructionEpisodeTime;
    NSTimeInterval _lastBlowEpisodeTime;
    NSTimeInterval _lastSpontaneousRoastTime;
    NSTimeInterval _sulkingUntil;
    NSTimeInterval _lastProactiveGlanceTime;
    NSTimeInterval _lastEdgeQuipTime;
    BOOL _pendingProactiveResponse;
    NSTimer *_behaviourTickTimer;

    // Step 4: Continuous VAD Voice Listening
    BOOL _vadAutoStopEnabled;
    BOOL _vadSpeechDetected;
    NSTimeInterval _vadStartTime;
    NSTimeInterval _vadLastSpeechTime;

    // Step 8: Hands-Free Acoustic Wake Listener (AudioQueue 16kHz Mono)
    BOOL _wakeListenEnabled;
    BOOL _wakeListeningActive;
    BOOL _wakeSpeechActive;
    BOOL _wakeUtteranceInFlight;
    AudioQueueRef _wakeQueue;
    AudioQueueBufferRef _wakeQueueBuffers[3];
    int16_t *_wakeRingBuffer;
    NSUInteger _wakeRingWritePos;
    NSUInteger _wakeRingFilled;
    NSUInteger _wakeTriggerRingPos;
    NSUInteger _wakeSpeechSampleCount;
    NSTimeInterval _wakeLastVoiceTime;
    NSTimer *_wakeRestartTimer;
    NSTimer *_wakeResponseTimer;
    NSUInteger _wakeGen;
    PAMicBlowState _micBlowState;
    PAWakeSpeechGateState _wakeSpeechGateState;
    float _wakeNoiseFloorDB;
    float _wakePeakSpeechDB;
    BOOL _edgeWakeCheckSupported;
    NSString *_lastCapturedPhotoPath;
    int _conversationState;
    NSTimeInterval _awaitingReplyUntil;
    NSTimeInterval _suppressWakeUntil;
    BOOL _pendingExpectReply;
    BOOL _wakeUtteranceWasAwaitingReply;
    pthread_mutex_t _convTimingMutex;
    BOOL _convTimingMutexInit;
    NSString *_launchTurnPrefix;
    NSUInteger _turnCounter;
    NSTimeInterval _lastCriticalAlertTime;
    NSString *_lastCriticalAlertType;
}

- (BOOL)startWakeListener;
- (void)stopWakeListener;
- (void)scheduleWakeListenerRestart:(NSTimeInterval)delay;
- (void)handleCapturedWakeWAVData:(NSData *)wavData generation:(NSUInteger)gen;
- (void)onWakeAudioSamples:(const int16_t *)samples count:(NSUInteger)count;
- (void)setWakeListenEnabled:(BOOL)enabled;
- (BOOL)wakeListenEnabled;
- (BOOL)wakeListeningActive;
- (void)clearWakeInFlight;
- (void)setWakeListeningVisualState:(BOOL)hearing levelDB:(float)dbfs;
- (void)updateWakeWaveformLevel:(float)dbfs;
- (void)executeActionCameraCapture:(NSString *)camera inspect:(BOOL)inspect originalTranscript:(NSString *)origTranscript;

- (void)connectEdgeURL:(NSString *)urlString token:(NSString *)token;
- (BOOL)startEdgeVoiceTurnWithDuration:(NSTimeInterval)duration withVision:(BOOL)withVision;
- (BOOL)setEdgeVoiceSpeaker:(NSString *)speaker;
- (void)disconnectEdge;
- (BOOL)sendEdgeTurnText:(NSString *)text withVision:(BOOL)withVision camera:(NSString *)camera;
- (NSDictionary *)getEdgeStatus;
- (NSDictionary *)getBehaviourStatus;
- (BOOL)triggerBehaviourEventNamed:(NSString *)eventName;

- (void)setupProceduralEngine;
- (void)onProceduralDisplayLink:(CADisplayLink *)link;
- (void)interpolateToLeft:(ProceduralEyeConfig)left right:(ProceduralEyeConfig)right duration:(NSTimeInterval)dur easeOut:(BOOL)easeOut completion:(void (^)(void))completion;
- (void)setExpression:(NSString *)expression;
- (void)setExpression:(NSString *)expression duration:(NSTimeInterval)dur;
- (void)lookAtX:(CGFloat)x y:(CGFloat)y duration:(NSTimeInterval)dur;
- (void)setProceduralParamsLeft:(NSArray *)left right:(NSArray *)right duration:(NSTimeInterval)dur;
- (void)setScanlineOpacity:(CGFloat)opacity;
- (void)setStatusTitle:(NSString *)title subtitle:(NSString *)subtitle;
- (void)blink;
- (BOOL)setTorch:(BOOL)enable;
- (void)setSpeaking:(BOOL)speaking;
- (void)playSoundNamed:(NSString *)name;
- (BOOL)playAudioFilePath:(NSString *)path;
- (void)handleProximityChange:(NSNotification *)notification;
- (void)processProximityNear:(BOOL)isNear;
- (void)startProximityMonitor;
- (void)stopProximityMonitor;
- (void)pollProximitySensor:(NSTimer *)timer;
- (void)triggerAmbientBlink;
- (void)registerUserActivityWithReason:(NSString *)reason;
- (void)transitionToPowerState:(MonolithPowerState)newState reason:(NSString *)reason;
- (void)checkStandbyWatchdog:(NSTimer *)timer;
- (void)configureStandbyIdleTimeout:(NSTimeInterval)idleSec standbyTimeout:(NSTimeInterval)standbySec;
- (void)setActiveBrightness:(float)level;
- (void)setProximityMode:(int)mode;
- (void)enforceUnblankTick:(NSTimer *)timer;
- (void)handleDeviceOrientationChange:(NSNotification *)notification;
- (void)handleMotionData:(CMAcceleration)accel;
- (void)setAppOrientation:(UIInterfaceOrientation)orientation;
- (void)transitionToOrientation:(UIInterfaceOrientation)targetOrientation animated:(BOOL)animated duration:(NSTimeInterval)duration;
- (void)handleAppDidEnterBackground:(NSNotification *)notification;
- (void)handleAppWillEnterForeground:(NSNotification *)notification;
- (void)updateAudioMeters:(NSTimer *)timer;
- (void)setReducedMotion:(BOOL)reduced;
- (void)takeSnapshot:(NSString *)cameraPosition completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion;
- (void)recordAudioDuration:(NSTimeInterval)duration completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion;
- (void)captureScreenToPath:(NSString *)path completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion;
- (NSDictionary *)getTelemetry;
- (void)toggleZenMode;
- (void)updateLayout;
- (void)updateLayoutForOrientation:(UIInterfaceOrientation)orientation;
- (void)revertToNeutral;
- (void)handleSingleTap:(UITapGestureRecognizer *)gesture;
- (void)handleDoubleTap:(UITapGestureRecognizer *)gesture;
- (void)handleTwoFingerTap:(UITapGestureRecognizer *)gesture;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
@end

@implementation DeskCompanionViewController

- (void)loadView {
    [super loadView];
    self.view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.view.backgroundColor = [UIColor blackColor];
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    g_viewController = self;
    self.view.backgroundColor = [UIColor blackColor];

    CGFloat screenW = 320.0;
    CGFloat screenH = 480.0;

    // ========================================================
    // 1. TOP INSTRUMENT TELEMETRY STRIP (Borderless, Visible at Idle)
    // ========================================================
    _statusBarPill = [[UIView alloc] initWithFrame:CGRectMake(16, 14, screenW - 32, 24)];
    _statusBarPill.backgroundColor = [UIColor clearColor];
    _statusBarPill.layer.cornerRadius = 0.0;
    _statusBarPill.layer.borderWidth = 0.0;
    _statusBarPill.alpha = 0.72;
    [self.view addSubview:_statusBarPill];

    // Left Clock (HH:mm)
    _clockLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 76, 24)];
    _clockLabel.backgroundColor = [UIColor clearColor];
    _clockLabel.textColor = [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:1.0]; // #687B89
    _clockLabel.font = [UIFont fontWithName:@"Courier" size:11.0];
    _clockLabel.textAlignment = NSTextAlignmentLeft;
    [_statusBarPill addSubview:_clockLabel];

    // Center Connection State
    _connectionLabel = [[UILabel alloc] initWithFrame:CGRectMake(76, 0, screenW - 32 - 152, 24)];
    _connectionLabel.backgroundColor = [UIColor clearColor];
    _connectionLabel.textColor = [UIColor colorWithRed:0.263 green:0.545 blue:0.616 alpha:1.0]; // #438B9D
    _connectionLabel.font = [UIFont fontWithName:@"Courier-Bold" size:10.5];
    _connectionLabel.textAlignment = NSTextAlignmentCenter;
    _connectionLabel.text = @"ONLINE";
    [_statusBarPill addSubview:_connectionLabel];

    // Right Battery
    _batteryLabel = [[UILabel alloc] initWithFrame:CGRectMake(screenW - 32 - 76, 0, 76, 24)];
    _batteryLabel.backgroundColor = [UIColor clearColor];
    _batteryLabel.textColor = [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:1.0]; // #687B89
    _batteryLabel.font = [UIFont fontWithName:@"Courier" size:11.0];
    _batteryLabel.textAlignment = NSTextAlignmentRight;
    _batteryLabel.text = @"100%";
    [_statusBarPill addSubview:_batteryLabel];

    // ========================================================
    // 2. CENTRAL ENTITY: PERFECT CIRCULAR ROBOTIC EYES
    // ========================================================
    _eyeContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screenW, screenH)];
    _eyeContainer.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_eyeContainer];

    CGFloat eyeW = 76.0f;
    CGFloat eyeH = 76.0f;
    CGFloat eyeSpacing = 34.0f;
    PAStageLayoutMetrics initMetrics = PAComputeStageLayoutMetrics(screenW, screenH, eyeW, eyeH, eyeSpacing);
    CGFloat eyeY = initMetrics.eyeTop;
    CGRect leftFrame = CGRectMake(initMetrics.leftX, eyeY, eyeW, eyeH);
    CGRect rightFrame = CGRectMake(initMetrics.rightX, eyeY, eyeW, eyeH);

    _defaultEyeFrameLeft = leftFrame;
    _defaultEyeFrameRight = rightFrame;

    // Procedural Vector & Cozmo Eyes (OLED radiant core, Bézier squircles)
    _leftEye = [[ProceduralEyeView alloc] initWithFrame:leftFrame isLeft:YES];
    [_eyeContainer addSubview:_leftEye];

    _rightEye = [[ProceduralEyeView alloc] initWithFrame:rightFrame isLeft:NO];
    [_eyeContainer addSubview:_rightEye];

    _defaultEyePositionLeft = _leftEye.layer.position;
    _defaultEyePositionRight = _rightEye.layer.position;

    // Scanline CRT Overlay (Retro Screen Texture)
    _scanlineOverlay = [[ScanlineOverlayView alloc] initWithFrame:CGRectMake(0, 0, screenW, screenH)];
    [self.view addSubview:_scanlineOverlay];

    // Initialize Procedural Interpolator Engine
    [self setupProceduralEngine];

    _reducedMotion = [[NSUserDefaults standardUserDefaults] boolForKey:@"PhysicalAgentReducedMotion"];
    _zenMode = NO; // Hybrid Instrument: contextual HUD visible on activity, fades out at rest

    // ========================================================
    // 3. SUB-PERCEPTUAL BREATHING CYCLE (PowerVR SGX GPU)
    // ========================================================
    [self startBreathingCycle];

    // ========================================================
    // 4. AUDIO SPECTRUM WAVEFORM (5 bars for voice feedback)
    // ========================================================
    CGFloat waveW = 80.0;
    CGFloat waveH = 20.0;
    _waveformContainer = [[UIView alloc] initWithFrame:CGRectMake((screenW - waveW)/2.0, eyeY + eyeH + 24.0, waveW, waveH)];
    _waveformContainer.backgroundColor = [UIColor clearColor];
    _waveformContainer.alpha = 0.0;
    [self.view addSubview:_waveformContainer];

    CGFloat barW = 4.0;
    CGFloat barGap = 12.0;
    for (int i = 0; i < 5; i++) {
        CGFloat bx = i * (barW + barGap) + 8.0;
        _waveBars[i] = [[UIView alloc] initWithFrame:CGRectMake(bx, 0.0, barW, waveH)];
        _waveBars[i].backgroundColor = [UIColor colorWithRed:0.22 green:0.75 blue:0.98 alpha:1.0];
        _waveBars[i].layer.cornerRadius = 2.0;
        _waveBars[i].layer.transform = CATransform3DMakeScale(1.0f, 0.20f, 1.0f);
        [_waveformContainer addSubview:_waveBars[i]];
    }

    // ========================================================
    // 5. BOTTOM COMPACT STATUS REGION (Borderless Instrument Label)
    // ========================================================
    CGFloat cardW = screenW - 32.0;
    CGFloat cardH = 44.0;
    _thoughtCard = [[UIView alloc] initWithFrame:CGRectMake(16, screenH - cardH - 16, cardW, cardH)];
    _thoughtCard.backgroundColor = [UIColor clearColor];
    _thoughtCard.layer.cornerRadius = 0.0;
    _thoughtCard.layer.borderWidth = 0.0;
    _thoughtCard.alpha = 0.65;
    [self.view addSubview:_thoughtCard];

    _statusDot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
    _statusDot.alpha = 0.0;
    [_thoughtCard addSubview:_statusDot];

    _statusTitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 2, cardW, 18)];
    _statusTitleLabel.backgroundColor = [UIColor clearColor];
    _statusTitleLabel.textColor = [UIColor colorWithRed:0.439 green:0.867 blue:0.949 alpha:1.0]; // #70DDF2
    _statusTitleLabel.font = [UIFont fontWithName:@"Courier-Bold" size:11.5];
    _statusTitleLabel.textAlignment = NSTextAlignmentCenter;
    _statusTitleLabel.adjustsFontSizeToFitWidth = YES;
    _statusTitleLabel.minimumScaleFactor = 0.80;
    _statusTitleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _statusTitleLabel.text = @"STANDBY";
    [_thoughtCard addSubview:_statusTitleLabel];

    _hudMetaLabel = [[UILabel alloc] initWithFrame:CGRectMake(cardW - 80, 2, 80, 16)];
    _hudMetaLabel.backgroundColor = [UIColor clearColor];
    _hudMetaLabel.alpha = 0.0; // Hidden in minimal instrument HUD
    [_thoughtCard addSubview:_hudMetaLabel];

    _statusSubtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(8, 22, cardW - 16, 18)];
    _statusSubtitleLabel.backgroundColor = [UIColor clearColor];
    _statusSubtitleLabel.textColor = [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:1.0]; // #687B89
    _statusSubtitleLabel.font = [UIFont fontWithName:@"HelveticaNeue" size:11.0];
    _statusSubtitleLabel.textAlignment = NSTextAlignmentCenter;
    _statusSubtitleLabel.numberOfLines = 2;
    _statusSubtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _statusSubtitleLabel.text = @"";
    [_thoughtCard addSubview:_statusSubtitleLabel];

    UILongPressGestureRecognizer *hudVoiceCycle = [[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleHudVoiceLongPress:)] autorelease];
    hudVoiceCycle.minimumPressDuration = 0.5;
    [_thoughtCard addGestureRecognizer:hudVoiceCycle];

    UITapGestureRecognizer *hudVoiceTap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleHudVoiceTap:)] autorelease];
    [hudVoiceTap requireGestureRecognizerToFail:hudVoiceCycle];
    [_thoughtCard addGestureRecognizer:hudVoiceTap];

    // ========================================================
    // 6. GESTURE RECOGNIZERS (Emil Kowalski Interactive Touch)
    // ========================================================
    UIPanGestureRecognizer *pan = [[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)] autorelease];
    pan.delegate = self;
    [self.view addGestureRecognizer:pan];

    UITapGestureRecognizer *twoFingerTap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTwoFingerTap:)] autorelease];
    twoFingerTap.numberOfTouchesRequired = 2;
    [self.view addGestureRecognizer:twoFingerTap];

    UITapGestureRecognizer *tripleTap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTripleTap:)] autorelease];
    tripleTap.numberOfTapsRequired = 3;
    [self.view addGestureRecognizer:tripleTap];

    UITapGestureRecognizer *doubleTap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap:)] autorelease];
    doubleTap.numberOfTapsRequired = 2;
    [doubleTap requireGestureRecognizerToFail:tripleTap];
    [self.view addGestureRecognizer:doubleTap];

    UITapGestureRecognizer *singleTap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSingleTap:)] autorelease];
    singleTap.numberOfTapsRequired = 1;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [self.view addGestureRecognizer:singleTap];

    UILongPressGestureRecognizer *longPress = [[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)] autorelease];
    longPress.minimumPressDuration = 0.5;
    [self.view addGestureRecognizer:longPress];

    // Timers & Observers (invalidate any prior instances if viewDidLoad is re-entered)
    if (_observersAdded) {
        [[NSNotificationCenter defaultCenter] removeObserver:self];
        _observersAdded = NO;
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAudioInterruption:)
                                                 name:AVAudioSessionInterruptionNotification
                                               object:nil];
    _observersAdded = YES;

    if (_clockTimer) { [_clockTimer invalidate]; _clockTimer = nil; }
    if (_blinkTimer) { [_blinkTimer invalidate]; _blinkTimer = nil; }
    if (_saccadeTimer) { [_saccadeTimer invalidate]; _saccadeTimer = nil; }
    if (_pruneTimer) { [_pruneTimer invalidate]; _pruneTimer = nil; }
    [self stopProximityMonitor];
    if (_standbyWatchdogTimer) { [_standbyWatchdogTimer invalidate]; _standbyWatchdogTimer = nil; }
    if (_antiBlankTimer) { [_antiBlankTimer invalidate]; _antiBlankTimer = nil; }
    if (_obstructionTimer) { [_obstructionTimer invalidate]; _obstructionTimer = nil; }
    if (_rearFlipTimer) { [_rearFlipTimer invalidate]; _rearFlipTimer = nil; }
    if (_behaviourTickTimer) { [_behaviourTickTimer invalidate]; _behaviourTickTimer = nil; }
    if (_reactionTimer) { [_reactionTimer invalidate]; _reactionTimer = nil; }
    if (_waveTimer) { [_waveTimer invalidate]; _waveTimer = nil; }

    [self updateClock];
    _hudTelemetryVisible = YES;
    [self updateHudVisibilityAnimated:NO];
    _clockTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(updateClock) userInfo:nil repeats:YES];
    _blinkTimer = [NSTimer scheduledTimerWithTimeInterval:3.8 target:self selector:@selector(triggerRandomBlink) userInfo:nil repeats:YES];
    _saccadeTimer = [NSTimer scheduledTimerWithTimeInterval:5.5 target:self selector:@selector(triggerMicroSaccade) userInfo:nil repeats:YES];
    _pruneTimer = [NSTimer scheduledTimerWithTimeInterval:300.0 target:self selector:@selector(periodicPrune:) userInfo:nil repeats:YES];

    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    float sysBright = [UIScreen mainScreen].brightness;
    _activeBrightness = (sysBright >= 0.45f && sysBright <= 1.0f) ? sysBright : 0.85f;
    s_activeBrightnessFallback = _activeBrightness;
    _currentBacklightFactor = 1.0f;
    [UIScreen mainScreen].brightness = _activeBrightness;
    _isForegroundActive = YES;
    _lifecycleGen = 1;

    // ========================================================
    // 7. HARDWARE SENSORS: PROXIMITY, STANDBY & COREMOTION ACCELEROMETER
    // ========================================================
    _lastAccel = (CMAcceleration){0.0, 0.0, -1.0};
    _filteredAx = 0.0f;
    _filteredAy = -1.0f;
    _filteredAz = 0.0f;
    _candidateOrient = UIInterfaceOrientationPortrait;
    _candidateOrientCount = 0;
    _prevAccelMag = 1.0;
    _lastShakeTime = 0.0;
    _powerState = MonolithPowerStateActive;
    _lastActivityTime = CACurrentMediaTime();
    _lastUserInteractionTime = _lastActivityTime;
    PATurnResponseGateReset(&_turnResponseGate, (uint32_t)_edgeSessionGen);
    _idleTimeoutSeconds = 180.0;
    _standbyTimeoutSeconds = 360.0;
    if (_lastWakeReason) {
        [_lastWakeReason release];
        _lastWakeReason = nil;
    }
    _lastWakeReason = [@"boot" copy];
    _lastProximityNear = NO;
    _proximityMode = 3; // Mode 3 activates IR proximity hardware while UIDevice monitoring stays OFF
    _isCameraBusy = NO;
    _obstructionActive = NO;
    _obstructionCount = 0;
    _proximityEpisodeGen = 0;
    _obstructionRetryCount = 0;
    _rearFlipRetryCount = 0;
    _lastObstructionTime = 0.0;
    _lastFrontLuminance = -1.0f;
    _lastRearLuminance = -1.0f;
    _wakeListenEnabled = YES;
    _wakeListeningActive = NO;
    _wakeSpeechActive = NO;
    _wakeUtteranceInFlight = NO;
    _wakeQueue = NULL;
    _wakeRingBuffer = NULL;
    _wakeGen = 0;
    PAMicBlowStateReset(&_micBlowState, 0);
    _wakeNoiseFloorDB = -52.0f;
    _wakePeakSpeechDB = -96.0f;
    _edgeWakeCheckSupported = NO;
    _lastCapturedPhotoPath = nil;
    if (!_convTimingMutexInit) {
        if (pthread_mutex_init(&_convTimingMutex, NULL) == 0) {
            _convTimingMutexInit = YES;
        }
    }
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    _conversationState = PAConvStateIdleWakeListening;
    _awaitingReplyUntil = 0.0;
    _suppressWakeUntil = 0.0;
    _wakeUtteranceWasAwaitingReply = NO;
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    _pendingExpectReply = NO;
    _launchTurnPrefix = [[NSString stringWithFormat:@"%08x", (unsigned int)arc4random()] copy];
    _turnCounter = 0;
    _lastCriticalAlertTime = 0.0;
    _lastCriticalAlertType = nil;
    if (_activeCamera) {
        [_activeCamera release];
        _activeCamera = nil;
    }
    _activeCamera = [@"front" copy];
    if (_lastRearSnapshotPath) {
        [_lastRearSnapshotPath release];
        _lastRearSnapshotPath = nil;
    }

    // Keep UIDevice telephony proximity OFF so SpringBoard never runs call-blanking or landscape suppression
    [UIDevice currentDevice].proximityMonitoringEnabled = NO;
    EnsurePassiveProximityMode(_proximityMode, _activeBrightness);
    [self startProximityMonitor];

    _standbyWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(checkStandbyWatchdog:) userInfo:nil repeats:YES];

    // Single authoritative orientation tracking via filtered CoreMotion accelerometer (no UIKit rotation conflict)
    _currentOrientation = UIInterfaceOrientationPortrait;
    _isTransitioningOrientation = NO;
    _lastOrientationChangeTime = 0.0;

    // Phase 3.4: Untethered Cloudflare Edge WebSocket Client & Behaviour Engine
    _edgeSessionGen = 0;
    _localAnnoyance = 0.0f;
    _localCuriosity = 32.0f;
    _recentShakeCount = 0;
    _recentObstructionCount = 0;
    _ignoreStreak = 0;
    _lastShakeEpisodeTime = 0.0;
    _lastObstructionEpisodeTime = 0.0;
    _sulkingUntil = 0.0;
    _lastProactiveGlanceTime = CACurrentMediaTime();
    _pendingProactiveResponse = NO;
    _behaviourTickTimer = [NSTimer scheduledTimerWithTimeInterval:10.0 target:self selector:@selector(behaviourTick:) userInfo:nil repeats:YES];
    _edgeClient = [[PAEdgeWebSocketClient alloc] init];
    _edgeClient.delegate = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSDictionary *edgePrefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.physicalagent.edge.plist"];
#if PA_STAGING_BUILD
        NSString *edgeURL = @PA_STAGING_EDGE_URL;
        NSString *edgeToken = [edgePrefs objectForKey:@"edge_token_staging"];
        if (![edgeToken isKindOfClass:[NSString class]] || [edgeToken length] == 0) {
            NSLog(@"[EdgeWS] ERROR: Staging build missing edge_token_staging in com.physicalagent.edge.plist; refusing production fallback.");
            edgeToken = nil;
        }
#else
        NSString *edgeToken = [edgePrefs objectForKey:@"edge_token"];
        if (![edgeToken isKindOfClass:[NSString class]]) edgeToken = nil;
        NSString *edgeURL = [edgePrefs objectForKey:@"edge_url"];
        if (![edgeURL isKindOfClass:[NSString class]] || [edgeURL length] == 0) {
            edgeURL = @"wss://tars-physical-agent-edge.saurabhkumar22-comp.workers.dev/ws?session=iphone4s-primary";
        }
#endif
        NSDictionary *cachedIdentity = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.physicalagent.identity.plist"];
        NSDictionary *cachedPers = [cachedIdentity objectForKey:@"personality"];
        NSDictionary *cachedMood = [cachedIdentity objectForKey:@"mood"];
        NSDictionary *cachedPrefs = [cachedIdentity objectForKey:@"preferences"];
        NSNumber *cachedSync = [cachedIdentity objectForKey:@"synced_at"];
        if (![cachedPers isKindOfClass:[NSDictionary class]]) cachedPers = nil;
        if (![cachedMood isKindOfClass:[NSDictionary class]]) cachedMood = nil;
        if (![cachedPrefs isKindOfClass:[NSDictionary class]]) cachedPrefs = nil;
        NSTimeInterval cachedSyncVal = [cachedSync respondsToSelector:@selector(doubleValue)] ? [cachedSync doubleValue] : 0.0;

        NSString *urlCopy = [edgeURL copy];
        NSString *tokCopy = [edgeToken copy];
        NSDictionary *persCopy = [cachedPers copy];
        NSDictionary *moodCopy = [cachedMood copy];
        NSDictionary *prefsCopy = [cachedPrefs copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(self) {
                if (!self->_cachedPersonality && persCopy) {
                    self->_cachedPersonality = [persCopy retain];
                }
                if (!self->_cachedMood && moodCopy) {
                    self->_cachedMood = [moodCopy retain];
                }
                if (!self->_cachedPreferences && prefsCopy) {
                    self->_cachedPreferences = [prefsCopy retain];
                }
                if (self->_identitySyncedAt == 0.0 && cachedSyncVal > 0.0) {
                    self->_identitySyncedAt = cachedSyncVal;
                }
            }
            if (self->_hudMetaLabel) {
                NSInteger hPct = 75;
                NSString *vSpk = @"draco";
                @synchronized(self) {
                    id hObj = [self->_cachedPersonality objectForKey:@"humor_percent"];
                    if ([hObj respondsToSelector:@selector(integerValue)]) hPct = [hObj integerValue];
                    id vObj = [self->_cachedPreferences objectForKey:@"voice_speaker"];
                    if ([vObj isKindOfClass:[NSString class]] && [vObj length] > 0) vSpk = vObj;
                }
                self->_hudMetaLabel.text = [NSString stringWithFormat:@"H%ld | %@", (long)hPct, [vSpk uppercaseString]];
            }
            if (self->_edgeSessionGen == 0) {
#if PA_STAGING_BUILD
                if (!tokCopy || [tokCopy length] == 0) {
                    [self setStatusTitle:@"EDGE STAGING // ERROR" subtitle:@"Missing edge_token_staging"];
                } else {
                    [self connectEdgeURL:urlCopy token:tokCopy];
                }
#else
                [self connectEdgeURL:urlCopy token:tokCopy];
#endif
            }
            [urlCopy release];
            [tokCopy release];
            [persCopy release];
            [moodCopy release];
            [prefsCopy release];
        });
    });
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAppDidEnterBackground:)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleAppWillEnterForeground:)
                                                 name:UIApplicationWillEnterForegroundNotification
                                               object:nil];

    _pendingOrientation = 0;
    if (!_motionQueue) {
        _motionQueue = [[NSOperationQueue alloc] init];
        _motionQueue.maxConcurrentOperationCount = 1;
    }

    _motionManager = [[CMMotionManager alloc] init];
    if ([_motionManager isAccelerometerAvailable]) {
        _motionManager.accelerometerUpdateInterval = 1.0 / 25.0; // 25 Hz responsive desk motion
        __block DeskCompanionViewController *blockSelf = self;
        [_motionManager startAccelerometerUpdatesToQueue:_motionQueue withHandler:^(CMAccelerometerData *data, NSError *err) {
            if (!blockSelf || !data) return;
            [blockSelf handleMotionData:data.acceleration];
        }];
    }
}

- (void)handleDeviceOrientationChange:(NSNotification *)notification {
    // Handled authoritatively by filtered CoreMotion accelerometer
}

- (void)handleAppDidEnterBackground:(NSNotification *)notification {
    if (_motionManager && [_motionManager isAccelerometerActive]) {
        [_motionManager stopAccelerometerUpdates];
    }
    [self stopProximityMonitor];
    if (_standbyWatchdogTimer) {
        [_standbyWatchdogTimer invalidate];
        _standbyWatchdogTimer = nil;
    }
    if (_antiBlankTimer) {
        [_antiBlankTimer invalidate];
        _antiBlankTimer = nil;
    }
    if (_obstructionTimer) {
        [_obstructionTimer invalidate];
        _obstructionTimer = nil;
    }
    if (_rearFlipTimer) {
        [_rearFlipTimer invalidate];
        _rearFlipTimer = nil;
    }
    _obstructionActive = NO;
    _obstructionRetryCount = 0;
    _rearFlipRetryCount = 0;
    _proximityEpisodeGen++;
    _isForegroundActive = NO;
    _lifecycleGen++;
    EnsureProximityModeOnly(0);
    ApplyDisplayBacklightFactor(1.0f, 0.0f);
    _isTransitioningOrientation = NO;
    _pendingOrientation = 0;
    [self.view.layer removeAllAnimations];
    [self updateLayoutForOrientation:_currentOrientation];
}

- (void)handleAppWillEnterForeground:(NSNotification *)notification {
    _isForegroundActive = YES;
    _lifecycleGen++;
    EnsurePassiveProximityMode(_proximityMode, _activeBrightness);
    [self registerUserActivityWithReason:@"foreground"];
    [self startProximityMonitor];
    if (!_standbyWatchdogTimer) {
        _standbyWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(checkStandbyWatchdog:) userInfo:nil repeats:YES];
    }
    [self scheduleWakeListenerRestart:0.8];
    if (_motionManager && [_motionManager isAccelerometerAvailable] && ![_motionManager isAccelerometerActive]) {
        if (!_motionQueue) {
            _motionQueue = [[NSOperationQueue alloc] init];
            _motionQueue.maxConcurrentOperationCount = 1;
        }
        __block DeskCompanionViewController *blockSelf = self;
        [_motionManager startAccelerometerUpdatesToQueue:_motionQueue withHandler:^(CMAccelerometerData *data, NSError *err) {
            if (!blockSelf || !data) return;
            [blockSelf handleMotionData:data.acceleration];
        }];
    }
}

- (void)setAppOrientation:(UIInterfaceOrientation)orientation {
    [self transitionToOrientation:orientation animated:YES duration:0.38];
}

- (void)transitionToOrientation:(UIInterfaceOrientation)targetOrientation animated:(BOOL)animated duration:(NSTimeInterval)duration {
    if (targetOrientation == 0) return;

    NSTimeInterval now = CACurrentMediaTime();
    if (_isTransitioningOrientation) {
        _pendingOrientation = targetOrientation;
        return;
    }

    if (now - _lastOrientationChangeTime < 0.35 && targetOrientation != _currentOrientation) {
        _pendingOrientation = targetOrientation;
        return;
    }

    if (targetOrientation == _currentOrientation) {
        _pendingOrientation = 0;
        return;
    }

    _lastOrientationChangeTime = now;
    _currentOrientation = targetOrientation;
    _pendingOrientation = 0;

    if (animated) {
        _isTransitioningOrientation = YES;
        NSTimeInterval dur = (duration > 0.0) ? duration : 0.38;
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);

        __block DeskCompanionViewController *blockSelf = self;
        [UIView animateWithDuration:dur
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            if (blockSelf) [blockSelf updateLayoutForOrientation:targetOrientation];
        } completion:^(BOOL finished) {
            if (!blockSelf) return;
            blockSelf->_isTransitioningOrientation = NO;
            EnsureProximityModeOnly(blockSelf->_proximityMode);
            [blockSelf->_leftEye setNeedsDisplay];
            [blockSelf->_rightEye setNeedsDisplay];
            [blockSelf->_scanlineOverlay setNeedsDisplay];
            if (blockSelf->_pendingOrientation != 0) {
                UIInterfaceOrientation next = blockSelf->_pendingOrientation;
                blockSelf->_pendingOrientation = 0;
                if (next != blockSelf->_currentOrientation) {
                    [blockSelf transitionToOrientation:next animated:YES duration:0.38];
                }
            }
        }];
    } else {
        [self updateLayoutForOrientation:targetOrientation];
    }
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (!_isTransitioningOrientation) {
        [self updateLayoutForOrientation:_currentOrientation];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
}

// System autorotation is disabled so DeskCompanionViewController manages all 4 orientations via self.view.transform
- (BOOL)shouldAutorotate {
    return NO;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)interfaceOrientation {
    return (interfaceOrientation == UIInterfaceOrientationPortrait);
}

- (void)updateLayout {
    [self updateLayoutForOrientation:_currentOrientation];
}

- (void)updateLayoutForOrientation:(UIInterfaceOrientation)orientation {
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(orientation);
    CGRect screenBounds = [[UIScreen mainScreen] bounds];
    CGFloat screenMax = MAX(screenBounds.size.width, screenBounds.size.height);
    CGFloat screenMin = MIN(screenBounds.size.width, screenBounds.size.height);

    // Keep self.view centered at UIWindow optical midpoint (screenMin * 0.5f, screenMax * 0.5f)
    self.view.center = CGPointMake(screenMin * 0.5f, screenMax * 0.5f);

    CGFloat stageW = isLandscape ? screenMax : screenMin;
    CGFloat stageH = isLandscape ? screenMin : screenMax;
    if (stageW <= 0.0f || stageH <= 0.0f) return;

    self.view.bounds = CGRectMake(0, 0, stageW, stageH);

    // Apply rotation transform matching orientation around window center
    if (orientation == UIInterfaceOrientationLandscapeRight) {
        self.view.transform = CGAffineTransformMakeRotation((CGFloat)M_PI_2);
    } else if (orientation == UIInterfaceOrientationLandscapeLeft) {
        self.view.transform = CGAffineTransformMakeRotation((CGFloat)-M_PI_2);
    } else if (orientation == UIInterfaceOrientationPortraitUpsideDown) {
        self.view.transform = CGAffineTransformMakeRotation((CGFloat)M_PI);
    } else {
        self.view.transform = CGAffineTransformIdentity;
    }

    CGRect fullRect = CGRectMake(0, 0, stageW, stageH);

    _bgView.bounds = fullRect;
    _bgView.center = CGPointMake(stageW * 0.5f, stageH * 0.5f);

    _eyeContainer.bounds = fullRect;
    _eyeContainer.center = CGPointMake(stageW * 0.5f, stageH * 0.5f);

    _scanlineOverlay.bounds = fullRect;
    _scanlineOverlay.center = CGPointMake(stageW * 0.5f, stageH * 0.5f);

    CGFloat eyeW = 76.0f;
    CGFloat eyeH = 76.0f;
    CGFloat eyeSpacing = 34.0f;
    PAStageLayoutMetrics lm = PAComputeStageLayoutMetrics(stageW, stageH, eyeW, eyeH, eyeSpacing);
    CGFloat totalW = lm.totalW;
    CGFloat eyeY = lm.eyeTop;

    CGFloat leftCenterX = lm.leftX + eyeW * 0.5f;
    CGFloat rightCenterX = lm.rightX + eyeW * 0.5f;
    CGFloat centerY = lm.eyeCenterY;

    // Reset layer affine transforms to identity before recalculating geometry and centers
    _leftEye.layer.affineTransform = CGAffineTransformIdentity;
    _rightEye.layer.affineTransform = CGAffineTransformIdentity;

    _leftEye.bounds = CGRectMake(0, 0, eyeW, eyeH);
    _rightEye.bounds = CGRectMake(0, 0, eyeW, eyeH);
    _leftEye.center = CGPointMake(leftCenterX, centerY);
    _rightEye.center = CGPointMake(rightCenterX, centerY);
    _leftEye.defaultCenter = _leftEye.center;
    _rightEye.defaultCenter = _rightEye.center;

    _defaultEyeFrameLeft = CGRectMake((stageW - totalW) * 0.5f, eyeY, eyeW, eyeH);
    _defaultEyeFrameRight = CGRectMake(_defaultEyeFrameLeft.origin.x + eyeW + eyeSpacing, eyeY, eyeW, eyeH);

    _defaultEyePositionLeft = _leftEye.center;
    _defaultEyePositionRight = _rightEye.center;

    [_leftEye applyConfig:_leftCurrentConfig];
    [_rightEye applyConfig:_rightCurrentConfig];

    [_scanlineOverlay setNeedsDisplay];

    CGFloat cardW = stageW - 32.0f;
    [self layoutThoughtCardForWidth:cardW stageHeight:stageH animated:NO];

    _statusBarPill.bounds = CGRectMake(0, 0, stageW - 32.0f, 24.0f);
    _statusBarPill.center = CGPointMake(stageW * 0.5f, (isLandscape ? 10.0f : 14.0f) + 12.0f);

    _clockLabel.frame = CGRectMake(0.0f, 0, 76.0f, 24.0f);
    _connectionLabel.frame = CGRectMake(76.0f, 0, stageW - 32.0f - 152.0f, 24.0f);
    _batteryLabel.frame = CGRectMake(stageW - 32.0f - 76.0f, 0, 76.0f, 24.0f);
    _waveformContainer.bounds = CGRectMake(0, 0, 80.0f, 18.0f);
    _waveformContainer.center = CGPointMake(stageW * 0.5f, (lm.waveformTop + lm.waveformBottom) * 0.5f);
}

- (void)periodicPrune:(NSTimer *)timer {
    PruneOldTmpArtifacts();
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    PruneOldTmpArtifacts();
}

- (void)startBreathingCycle {
    // Quiet intelligence at rest: no constant breathing loop on idle eyes.
    [_eyeContainer.layer removeAnimationForKey:@"breatheScale"];
}

- (void)setReducedMotion:(BOOL)reduced {
    _reducedMotion = reduced;
    [[NSUserDefaults standardUserDefaults] setBool:reduced forKey:@"PhysicalAgentReducedMotion"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (_reducedMotion) {
        [_eyeContainer.layer removeAnimationForKey:@"breatheScale"];
    } else {
        [self startBreathingCycle];
    }
}

- (void)updateClock {
    NSDateFormatter *df = [[[NSDateFormatter alloc] init] autorelease];
    [df setDateFormat:@"HH:mm"];
    _clockLabel.text = [df stringFromDate:[NSDate date]];

    float batt = [UIDevice currentDevice].batteryLevel * 100.0f;
    UIDeviceBatteryState bState = [UIDevice currentDevice].batteryState;
    BOOL edgeConnected = (_edgeClient && _edgeClient.isConnected && !_hasConnectionError);
    if (_hasConnectionError) {
        _connectionLabel.text = @"OFFLINE";
        _connectionLabel.textColor = [UIColor colorWithRed:0.890 green:0.416 blue:0.447 alpha:1.0]; // #E36A72
    } else if (!edgeConnected) {
        _connectionLabel.text = @"CONNECTING";
        _connectionLabel.textColor = [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:1.0]; // #687B89
    } else if (bState == UIDeviceBatteryStateCharging || bState == UIDeviceBatteryStateFull) {
        _connectionLabel.text = @"USB ONLINE";
        _connectionLabel.textColor = [UIColor colorWithRed:0.263 green:0.545 blue:0.616 alpha:1.0]; // #438B9D
    } else {
        _connectionLabel.text = @"ONLINE";
        _connectionLabel.textColor = [UIColor colorWithRed:0.263 green:0.545 blue:0.616 alpha:1.0]; // #438B9D
    }
    if (bState == UIDeviceBatteryStateCharging || bState == UIDeviceBatteryStateFull) {
        _batteryLabel.text = [NSString stringWithFormat:@"⚡%d%%", (int)batt];
        if (_hasCriticalBatteryWarning) {
            _hasCriticalBatteryWarning = NO;
            [self updateHudVisibilityAnimated:YES];
        }
    } else {
        _batteryLabel.text = [NSString stringWithFormat:@"%d%%", (int)batt];
        if (_hasCriticalBatteryWarning && batt > 10.0f) {
            _hasCriticalBatteryWarning = NO;
            [self updateHudVisibilityAnimated:YES];
        }
    }
    _batteryLabel.textColor = _hasCriticalBatteryWarning
        ? [UIColor colorWithRed:0.914 green:0.722 blue:0.373 alpha:1.0] // #E9B85F
        : [UIColor colorWithRed:0.408 green:0.482 blue:0.537 alpha:1.0]; // #687B89
}

// ========================================================
// EMIL KOWALSKI MOTION & PROCEDURAL ANIMATION FRAMEWORK
// ========================================================
- (void)setupProceduralEngine {
    _leftCurrentConfig = ProceduralEyeConfigDefault();
    _rightCurrentConfig = ProceduralEyeConfigDefault();
    _leftTargetConfig = _leftCurrentConfig;
    _rightTargetConfig = _rightCurrentConfig;
    _leftTargetExpressionConfig = _leftCurrentConfig;
    _rightTargetExpressionConfig = _rightCurrentConfig;
    _leftStartConfig = _leftCurrentConfig;
    _rightStartConfig = _rightCurrentConfig;

    _proceduralDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onProceduralDisplayLink:)];
    [_proceduralDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    _proceduralDisplayLink.paused = YES;
}

- (void)onProceduralDisplayLink:(CADisplayLink *)link {
    if (!_isInterpolating) return;

    NSTimeInterval elapsed = CACurrentMediaTime() - _animStartTime;
    CGFloat t = (_animDuration > 0.001) ? (CGFloat)(elapsed / _animDuration) : 1.0f;
    if (t >= 1.0f) {
        t = 1.0f;
        _isInterpolating = NO;
        _proceduralDisplayLink.paused = YES;
    }

    CGFloat easeT;
    if (_interpolateEaseOut) {
        CGFloat inv = 1.0f - t;
        easeT = 1.0f - (inv * inv * inv);
    } else {
        easeT = t * t * t;
    }

    _leftCurrentConfig = ProceduralEyeConfigLerp(_leftStartConfig, _leftTargetConfig, easeT);
    _rightCurrentConfig = ProceduralEyeConfigLerp(_rightStartConfig, _rightTargetConfig, easeT);

    [_leftEye applyConfig:_leftCurrentConfig];
    [_rightEye applyConfig:_rightCurrentConfig];

    if (!_isInterpolating && _interpolationCompletion) {
        void (^comp)(void) = _interpolationCompletion;
        _interpolationCompletion = nil;
        comp();
        [comp release];
    }
}

- (void)interpolateToLeft:(ProceduralEyeConfig)left right:(ProceduralEyeConfig)right duration:(NSTimeInterval)dur easeOut:(BOOL)easeOut completion:(void (^)(void))completion {
    if (_interpolationCompletion) {
        [_interpolationCompletion release];
        _interpolationCompletion = nil;
    }

    if (dur <= 0.005) {
        _isInterpolating = NO;
        _proceduralDisplayLink.paused = YES;
        _leftCurrentConfig = left;
        _rightCurrentConfig = right;
        [_leftEye applyConfig:_leftCurrentConfig];
        [_rightEye applyConfig:_rightCurrentConfig];
        if (completion) completion();
        return;
    }

    if (completion) {
        _interpolationCompletion = [completion copy];
    }

    _leftStartConfig = _leftCurrentConfig;
    _rightStartConfig = _rightCurrentConfig;
    _leftTargetConfig = left;
    _rightTargetConfig = right;
    _animStartTime = CACurrentMediaTime();
    _animDuration = dur;
    _interpolateEaseOut = easeOut;
    _isInterpolating = YES;
    _proceduralDisplayLink.paused = NO;
}

- (void)setExpression:(NSString *)expression {
    NSString *lower = [expression lowercaseString];
    NSTimeInterval dur = 0.25;
    if ([lower isEqualToString:@"alert"] || [lower isEqualToString:@"surprised"] || [lower isEqualToString:@"error"] || [lower isEqualToString:@"listening"]) {
        dur = 0.18;
    } else if ([lower isEqualToString:@"sleepy"] || [lower isEqualToString:@"sleep"] || [lower isEqualToString:@"asleep"]) {
        dur = 0.55;
    }
    [self setExpression:expression duration:dur];
}

- (void)setExpression:(NSString *)expression duration:(NSTimeInterval)dur {
    _isBlinking = NO;
    _saccadeGeneration++;

    [_currentExpression release];
    _currentExpression = [expression copy];

    ProceduralEyeConfig targetLeft, targetRight;
    UIColor *topColor = nil;
    UIColor *bottomColor = nil;
    GetEmotionPreset(expression, &targetLeft, &targetRight, &topColor, &bottomColor);

    _leftTargetExpressionConfig = targetLeft;
    _rightTargetExpressionConfig = targetRight;

    [_leftEye setGradientColors:@[ (id)topColor.CGColor, (id)bottomColor.CGColor ]];
    [_rightEye setGradientColors:@[ (id)topColor.CGColor, (id)bottomColor.CGColor ]];
    [_leftEye setGlowColor:topColor];
    [_rightEye setGlowColor:topColor];
    _statusDot.backgroundColor = topColor;
    _statusDot.layer.shadowColor = topColor.CGColor;

    [self interpolateToLeft:targetLeft right:targetRight duration:dur easeOut:YES completion:nil];
}

- (void)lookAtX:(CGFloat)x y:(CGFloat)y duration:(NSTimeInterval)dur {
    _isBlinking = NO;
    _saccadeGeneration++;

    ProceduralEyeConfig lookLeft = _leftTargetExpressionConfig;
    ProceduralEyeConfig lookRight = _rightTargetExpressionConfig;

    CGFloat cX = ClampF(x, -1.0f, 1.0f);
    CGFloat cY = ClampF(y, -1.0f, 1.0f);

    lookLeft.hotSpotCenterX = cX;
    lookLeft.hotSpotCenterY = cY;
    lookRight.hotSpotCenterX = cX;
    lookRight.hotSpotCenterY = cY;

    lookLeft.centerX = cX * 10.0f;
    lookLeft.centerY = cY * 8.0f;
    lookRight.centerX = cX * 10.0f;
    lookRight.centerY = cY * 8.0f;

    _leftTargetExpressionConfig = lookLeft;
    _rightTargetExpressionConfig = lookRight;

    [self interpolateToLeft:lookLeft right:lookRight duration:(dur > 0 ? dur : 0.22) easeOut:YES completion:nil];
}

- (void)setProceduralParamsLeft:(NSArray *)left right:(NSArray *)right duration:(NSTimeInterval)dur {
    _isBlinking = NO;
    _saccadeGeneration++;

    ProceduralEyeConfig leftCfg = ProceduralEyeConfigFromArray(left, _leftCurrentConfig);
    ProceduralEyeConfig rightCfg = ProceduralEyeConfigFromArray(right, _rightCurrentConfig);

    _leftTargetExpressionConfig = leftCfg;
    _rightTargetExpressionConfig = rightCfg;

    [self interpolateToLeft:leftCfg right:rightCfg duration:(dur > 0 ? dur : 0.28) easeOut:YES completion:nil];
}

- (void)setScanlineOpacity:(CGFloat)opacity {
    if (_scanlineOverlay) {
        _scanlineOverlay.scanlineOpacity = ClampF(opacity, 0.0f, 0.40f);
    }
}

- (void)triggerRandomBlink {
    if (!_isBlinking && !_isSpeaking && !_isPanning && ![_currentExpression hasPrefix:@"sleep"] && ![_currentExpression isEqualToString:@"asleep"]) {
        [self blink];
    }
}

- (void)triggerAmbientBlink {
    if (_powerState == MonolithPowerStateAmbientIdle && !_isBlinking && !_isSpeaking && !_isPanning) {
        [self blink];
    }
}

// Authentic PyCozmo blink: organic vertical squircle squash into razor-thin glowing slit
- (void)blink {
    if (_isPanning || _isBlinking) return;
    _isBlinking = YES;

    ProceduralEyeConfig blinkLeft = _leftTargetExpressionConfig;
    ProceduralEyeConfig blinkRight = _rightTargetExpressionConfig;
    blinkLeft.scaleY = 0.04f;
    blinkLeft.scaleX = 1.04f;
    blinkRight.scaleY = 0.04f;
    blinkRight.scaleX = 1.04f;

    __unsafe_unretained DeskCompanionViewController *weakSelf = self;
    [self interpolateToLeft:blinkLeft right:blinkRight duration:0.080 easeOut:NO completion:^{
        if (!weakSelf) return;
        [weakSelf interpolateToLeft:weakSelf->_leftTargetExpressionConfig right:weakSelf->_rightTargetExpressionConfig duration:0.100 easeOut:YES completion:^{
            if (weakSelf) {
                weakSelf->_isBlinking = NO;
            }
        }];
    }];
}

// Organic Saccade Clusters with Gaze Hotspot Parallax
- (void)triggerMicroSaccade {
    if (_isBlinking || _isSpeaking || _isPanning || _reducedMotion || [_currentExpression hasPrefix:@"sleep"] || [_currentExpression isEqualToString:@"asleep"]) return;

    NSUInteger gen = ++_saccadeGeneration;

    // Natural saccadic displacement in normalized hotspot space: -0.32 to +0.32
    float rx = ((float)(arc4random_uniform(9)) - 4.0f) * 0.08f;
    float ry = ((float)(arc4random_uniform(5)) - 2.0f) * 0.08f;

    ProceduralEyeConfig saccadeLeft = _leftTargetExpressionConfig;
    ProceduralEyeConfig saccadeRight = _rightTargetExpressionConfig;
    saccadeLeft.hotSpotCenterX = ClampF(saccadeLeft.hotSpotCenterX + rx, -1.0f, 1.0f);
    saccadeLeft.hotSpotCenterY = ClampF(saccadeLeft.hotSpotCenterY + ry, -1.0f, 1.0f);
    saccadeRight.hotSpotCenterX = ClampF(saccadeRight.hotSpotCenterX + rx, -1.0f, 1.0f);
    saccadeRight.hotSpotCenterY = ClampF(saccadeRight.hotSpotCenterY + ry, -1.0f, 1.0f);

    // 100ms rapid saccade burst
    __unsafe_unretained DeskCompanionViewController *weakSelf = self;
    [self interpolateToLeft:saccadeLeft right:saccadeRight duration:0.10 easeOut:YES completion:^{
        // Hold fixation for 1.8 seconds, then return
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf && weakSelf->_saccadeGeneration == gen && !weakSelf->_isBlinking && !weakSelf->_isPanning) {
                [weakSelf interpolateToLeft:weakSelf->_leftTargetExpressionConfig right:weakSelf->_rightTargetExpressionConfig duration:0.22 easeOut:YES completion:nil];
            }
        });
    }];
}

- (void)layoutThoughtCardForWidth:(CGFloat)cardW stageHeight:(CGFloat)stageH animated:(BOOL)animated {
    if (!_thoughtCard || !_statusSubtitleLabel) return;
    CGFloat stageW = cardW + 32.0f;
    PAStageLayoutMetrics lm = PAComputeStageLayoutMetrics(stageW, stageH, 76.0f, 76.0f, 34.0f);

    CGFloat labelW = MAX(80.0f, cardW - 16.0f);
    NSString *sub = _statusSubtitleLabel.text ? _statusSubtitleLabel.text : @"";
    BOOL hasSub = ([sub length] > 0);
    CGFloat maxSubH = MAX(16.0f, lm.thoughtCardMaxH - 26.0f);
    CGSize constrained = CGSizeMake(labelW, maxSubH);
    CGSize textSize = hasSub ? [sub sizeWithFont:_statusSubtitleLabel.font
                               constrainedToSize:constrained
                                   lineBreakMode:NSLineBreakByWordWrapping] : CGSizeZero;
    CGFloat subH = hasSub ? MAX(16.0f, ceilf(textSize.height)) : 0.0f;
    CGFloat cardH = hasSub ? ClampF(24.0f + subH + 4.0f, 44.0f, lm.thoughtCardMaxH) : 26.0f;
    CGFloat clampedSubH = hasSub ? MAX(16.0f, cardH - 24.0f) : 0.0f;
    _thoughtCard.bounds = CGRectMake(0, 0, cardW, cardH);
    _thoughtCard.center = CGPointMake(stageW * 0.5f, lm.thoughtCardBottom - cardH * 0.5f);
    _statusTitleLabel.frame = CGRectMake(0.0f, 2.0f, cardW, 18.0f);
    _statusSubtitleLabel.frame = CGRectMake(8.0f, 22.0f, labelW, clampedSubH);
    _statusSubtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
}

- (void)updateHudVisibilityAnimated:(BOOL)animated {
    void (^applyAlpha)(void) = ^{
        PAHudAlphaState alphas = PAComputeHudAlphas((int)self->_powerState,
                                                    (bool)self->_zenMode,
                                                    (bool)self->_hudTelemetryVisible,
                                                    (bool)self->_isSpeaking,
                                                    (bool)self->_isRecording,
                                                    (bool)self->_wakeUtteranceInFlight,
                                                    (bool)self->_isWakeHearing,
                                                    ([self currentConvState] == PAConvStateAwaitingUserReply),
                                                    (bool)self->_hudTransientThoughtActive,
                                                    (bool)self->_hasCriticalBatteryWarning,
                                                    (bool)self->_hasConnectionError);
        self->_statusBarPill.alpha = alphas.statusBarAlpha;
        self->_thoughtCard.alpha = alphas.thoughtCardAlpha;
    };
    if (animated) {
        [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:applyAlpha completion:nil];
    } else {
        applyAlpha();
    }
}

- (void)setStatusTitle:(NSString *)title subtitle:(NSString *)subtitle {
    BOOL preserveCritical = ((_hasConnectionError && ![title isEqualToString:@"OFFLINE"]) ||
                             (_hasCriticalBatteryWarning && ![title isEqualToString:@"Low battery"] && ![title isEqualToString:@"LOW BATTERY"] && !_hasConnectionError));
    if (preserveCritical) {
        [self updateHudVisibilityAnimated:YES];
        return;
    }
    [UIView transitionWithView:_thoughtCard duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        if (title) {
            self->_statusTitleLabel.text = [title uppercaseString];
            if (self->_hasConnectionError || [title isEqualToString:@"Turn failed"] || [title isEqualToString:@"TURN FAILED"]) {
                self->_statusTitleLabel.textColor = [UIColor colorWithRed:0.890 green:0.416 blue:0.447 alpha:1.0]; // #E36A72
            } else if (self->_hasCriticalBatteryWarning) {
                self->_statusTitleLabel.textColor = [UIColor colorWithRed:0.914 green:0.722 blue:0.373 alpha:1.0]; // #E9B85F
            } else if ([title isEqualToString:@"Awaiting reply"] || [title isEqualToString:@"AWAITING REPLY"]) {
                self->_statusTitleLabel.textColor = [UIColor colorWithRed:0.439 green:0.812 blue:0.655 alpha:1.0]; // #70CFA7
            } else {
                self->_statusTitleLabel.textColor = [UIColor colorWithRed:0.439 green:0.867 blue:0.949 alpha:1.0]; // #70DDF2
            }
        }
        if (subtitle) self->_statusSubtitleLabel.text = subtitle;
    } completion:nil];
    CGRect stageBounds = _eyeContainer ? _eyeContainer.bounds : self.view.bounds;
    CGFloat stageW = CGRectGetWidth(stageBounds);
    CGFloat stageH = CGRectGetHeight(stageBounds);
    if (stageW > 64.0f && stageH > 64.0f) {
        [self layoutThoughtCardForWidth:(stageW - 32.0f) stageHeight:stageH animated:YES];
    }
    [self updateHudVisibilityAnimated:YES];
}

// ========================================================
// AUDIO SPECTRUM VISUALIZER (CALayer Transform, Real Metering + Deterministic Cadence)
// ========================================================
- (void)updateWaveformWithNormalizedLevel:(float)norm {
    float clamped = ClampF(norm, 0.12f, 1.0f);
    CGFloat multipliers[5] = { 0.45f, 0.85f, 1.0f, 0.75f, 0.50f };
    for (int i = 0; i < 5; i++) {
        if (_waveBars[i]) {
            CGFloat scaleY = ClampF(clamped * multipliers[i], 0.15f, 1.0f);
            _waveBars[i].layer.transform = CATransform3DMakeScale(1.0f, scaleY, 1.0f);
        }
    }
}

- (void)setSpeaking:(BOOL)speaking {
    _isSpeaking = speaking;
    if (speaking) {
        [UIView animateWithDuration:0.2 animations:^{
            self->_waveformContainer.alpha = 1.0;
        }];
        BOOL hasRealMeter = ((_audioPlayer && [_audioPlayer isPlaying]) || (_audioRecorder && [_audioRecorder isRecording]));
        if (!hasRealMeter && !_waveTimer) {
            _speakingWavePhase = 0.0f;
            _waveTimer = [NSTimer scheduledTimerWithTimeInterval:0.08 target:self selector:@selector(animateWaveBars) userInfo:nil repeats:YES];
        }
    } else {
        [_waveTimer invalidate];
        _waveTimer = nil;
        [UIView animateWithDuration:0.25 animations:^{
            self->_waveformContainer.alpha = 0.0;
            for (int i = 0; i < 5; i++) {
                if (self->_waveBars[i]) {
                    self->_waveBars[i].layer.transform = CATransform3DMakeScale(1.0f, 0.20f, 1.0f);
                }
            }
        }];
    }
    [self updateHudVisibilityAnimated:YES];
}

- (void)animateWaveBars {
    if ((_audioPlayer && [_audioPlayer isPlaying]) || (_audioRecorder && [_audioRecorder isRecording])) {
        return;
    }
    _speakingWavePhase += 0.45f;
    for (int i = 0; i < 5; i++) {
        if (_waveBars[i]) {
            float wave = 0.5f + 0.5f * sinf(_speakingWavePhase + (float)i * 0.85f);
            CGFloat scaleY = ClampF(0.22f + 0.68f * wave, 0.18f, 0.95f);
            _waveBars[i].layer.transform = CATransform3DMakeScale(1.0f, scaleY, 1.0f);
        }
    }
}

// ========================================================
// TOUCH INTERACTIONS & ERGONOMICS (Emil Kowalski Rules)
// ========================================================
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    BOOL wasStandby = (_powerState == MonolithPowerStateObsidianStandby);
    [self registerUserActivityWithReason:@"screen_touch"];
    if (!wasStandby) {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"tock"];
        _didPlayTouchDownFeedback = YES;
    } else {
        // Obsidian wake transition already plays wake vibration and tock
        _didPlayTouchDownFeedback = YES;
    }
}

- (void)revertToNeutral {
    _reactionTimer = nil;
    if (_powerState != MonolithPowerStateActive) return;
    if (CACurrentMediaTime() < _sulkingUntil) {
        [self setExpression:(_localAnnoyance >= 65.0f ? @"annoyed" : @"skeptic")];
    } else {
        [self setExpression:@"neutral"];
    }
    [self lookAtX:0.0f y:0.0f duration:0.25];
}

- (void)handleTwoFingerTap:(UITapGestureRecognizer *)gesture {
    _didPlayTouchDownFeedback = NO;
    [self registerUserActivityWithReason:@"screen_touch"];
    [self toggleZenMode];
}

static const CGFloat kEyeLookSensitivityX = 10.0f;
static const CGFloat kEyeLookSensitivityY = 8.0f;

- (void)handleSingleTap:(UITapGestureRecognizer *)gesture {
    [self registerUserActivityWithReason:@"screen_touch"];
    if (!_zenMode) {
        _hudTelemetryVisible = YES;
        [self updateHudVisibilityAnimated:YES];
    }
    if (_isRecording && _vadAutoStopEnabled && _audioRecorder && [_audioRecorder isRecording]) {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"tink"];
        _vadAutoStopEnabled = NO;
        [_audioRecorder stop];
        return;
    }
    if (_isSpeaking || (_audioPlayer && [_audioPlayer isPlaying])) {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"tink"];
        ++_edgeTtsSeq;
        if (_audioPlayer && [_audioPlayer isPlaying]) {
            [_audioPlayer stop];
            _audioPlayer.delegate = nil;
            [_audioPlayer release];
            _audioPlayer = nil;
        }
        [self cleanupCurrentTTSFile];
        [self setSpeaking:NO];
        _pendingExpectReply = NO;
        BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
        _suppressWakeUntil = 0.0;
        _conversationState = PAConvStateAwaitingUserReply;
        _awaitingReplyUntil = CACurrentMediaTime() + 25.0;
        if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
        if (_edgeClient && _edgeClient.isConnected) {
            [_edgeClient sendJSON:@{ @"type": @"conversation_interrupted" }];
        }
        [self setExpression:@"awaiting_reply" duration:0.20];
        [self setStatusTitle:@"Awaiting reply" subtitle:@"Listening for follow-up"];
        [self scheduleWakeListenerRestart:0.15];
        return;
    }
    CGPoint pt = [gesture locationInView:self.view];
    CGFloat screenW = self.view.bounds.size.width;
    CGFloat screenH = self.view.bounds.size.height;

    if (!_didPlayTouchDownFeedback) {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"tock"];
    }
    _didPlayTouchDownFeedback = NO;

    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }
    _isBlinking = NO;
    _saccadeGeneration++;

    // Organic tactile squash via layer keyframe
    CAKeyframeAnimation *squash = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    squash.values = @[ @(1.0f), @(0.94f), @(1.02f), @(1.0f) ];
    squash.keyTimes = @[ @(0.0f), @(0.35f), @(0.70f), @(1.0f) ];
    squash.duration = 0.22;
    squash.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_eyeContainer.layer addAnimation:squash forKey:@"tapSquash"];

    CGFloat normX = ClampF((pt.x - screenW * 0.5f) / (screenW * 0.5f), -1.0f, 1.0f);
    CGFloat normY = ClampF((pt.y - screenH * 0.5f) / (screenH * 0.5f), -1.0f, 1.0f);

    NSString *reactionExp = @"happy";
    if (fabsf(normX) < 0.35f && fabsf(normY) < 0.35f) {
        // Center tap: happy joy blink
        [self blink];
        reactionExp = @"happy";
    } else if (normX < -0.35f) {
        // Left side tap: curious head tilt
        reactionExp = @"curious";
    } else if (normX > 0.35f) {
        // Right side tap: skeptic wink
        reactionExp = @"skeptic";
    } else if (normY < -0.35f) {
        // Top forehead tap: surprised glance up
        reactionExp = @"surprised";
    } else {
        // Bottom chin tap: cheerful glee smile
        reactionExp = @"glee";
    }

    // Set expression while simultaneously looking toward touched location
    ProceduralEyeConfig targetLeft, targetRight;
    UIColor *topColor = nil, *bottomColor = nil;
    GetEmotionPreset(reactionExp, &targetLeft, &targetRight, &topColor, &bottomColor);

    if (!topColor) {
        topColor = [UIColor colorWithRed:0.22 green:0.75 blue:0.98 alpha:1.0];
    }
    if (!bottomColor) {
        bottomColor = [UIColor colorWithRed:0.01 green:0.48 blue:0.80 alpha:1.0];
    }

    targetLeft.hotSpotCenterX = normX;
    targetLeft.hotSpotCenterY = normY;
    targetLeft.centerX = normX * kEyeLookSensitivityX;
    targetLeft.centerY = normY * kEyeLookSensitivityY;

    targetRight.hotSpotCenterX = normX;
    targetRight.hotSpotCenterY = normY;
    targetRight.centerX = normX * kEyeLookSensitivityX;
    targetRight.centerY = normY * kEyeLookSensitivityY;

    _leftTargetExpressionConfig = targetLeft;
    _rightTargetExpressionConfig = targetRight;

    [_leftEye setGradientColors:@[ (id)topColor.CGColor, (id)bottomColor.CGColor ]];
    [_rightEye setGradientColors:@[ (id)topColor.CGColor, (id)bottomColor.CGColor ]];
    [_leftEye setGlowColor:topColor];
    [_rightEye setGlowColor:topColor];
    _statusDot.backgroundColor = topColor;
    _statusDot.layer.shadowColor = topColor.CGColor;

    [self interpolateToLeft:targetLeft right:targetRight duration:0.18 easeOut:YES completion:nil];

    _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.8 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
}

// Interactive Gaze Pan: Eyes follow finger across screen with procedural gaze kinematics
- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    CGPoint translation = [gesture translationInView:self.view];

    CGFloat normX = ClampF(translation.x / 140.0f, -1.0f, 1.0f);
    CGFloat normY = ClampF(translation.y / 200.0f, -1.0f, 1.0f);

    if (gesture.state == UIGestureRecognizerStateBegan) {
        _isPanning = YES;
        _isBlinking = NO;
        _saccadeGeneration++;
        _isInterpolating = NO;
        _proceduralDisplayLink.paused = YES;
        if (_interpolationCompletion) {
            [_interpolationCompletion release];
            _interpolationCompletion = nil;
        }
    }

    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
        _isPanning = YES;
        ProceduralEyeConfig panLeft = _leftTargetExpressionConfig;
        ProceduralEyeConfig panRight = _rightTargetExpressionConfig;
        panLeft.hotSpotCenterX = normX;
        panLeft.hotSpotCenterY = normY;
        panRight.hotSpotCenterX = normX;
        panRight.hotSpotCenterY = normY;
        panLeft.centerX = normX * 12.0f;
        panLeft.centerY = normY * 10.0f;
        panRight.centerX = normX * 12.0f;
        panRight.centerY = normY * 10.0f;
        _leftCurrentConfig = panLeft;
        _rightCurrentConfig = panRight;
        [_leftEye applyConfig:_leftCurrentConfig];
        [_rightEye applyConfig:_rightCurrentConfig];
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        _isPanning = NO;
        [self interpolateToLeft:_leftTargetExpressionConfig right:_rightTargetExpressionConfig duration:0.25 easeOut:YES completion:nil];
    }
}

// Double Tap: Joyful Glee Celebration Bounce
- (void)handleDoubleTap:(UITapGestureRecognizer *)gesture {
    [self registerUserActivityWithReason:@"screen_touch"];
    [self handleBehaviourTapGlee];

    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }

    [self setExpression:@"glee"];

    CAKeyframeAnimation *bounce = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    bounce.values = @[ @(1.0f), @(1.12f), @(0.95f), @(1.03f), @(1.0f) ];
    bounce.keyTimes = @[ @(0.0f), @(0.35f), @(0.70f), @(1.0f) ];
    bounce.duration = 0.28;
    bounce.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_eyeContainer.layer addAnimation:bounce forKey:@"gleeBounce"];

    _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.8 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
}

// Long Press: Rest & Purr Drowsy State
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        if (_reactionTimer) {
            [_reactionTimer invalidate];
            _reactionTimer = nil;
        }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self setExpression:@"sleepy"];
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        [self blink];
        [self setExpression:@"neutral"];
        [self lookAtX:0.0f y:0.0f duration:0.25];
    }
}

- (void)toggleZenMode {
    _zenMode = !_zenMode;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"confirm"];

    _hudTelemetryVisible = !_zenMode;
    [self updateHudVisibilityAnimated:YES];
}

// ========================================================
// HARDWARE ACTUATORS, SENSORS & MULTIMODAL PERCEPTION
// ========================================================
- (void)playSoundNamed:(NSString *)name {
    static SystemSoundID s_soundTock = 0;
    static SystemSoundID s_soundChirp = 0;
    static SystemSoundID s_soundConfirm = 0;
    static SystemSoundID s_soundTink = 0;
    static SystemSoundID s_soundBeep = 0;

    SystemSoundID targetID = 0;
    NSString *soundFile = nil;

    if ([name isEqualToString:@"tock"]) {
        if (s_soundTock == 0) {
            NSString *p = @"/System/Library/Audio/UISounds/Tock.caf";
            AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:p], &s_soundTock);
        }
        targetID = s_soundTock;
    } else if ([name isEqualToString:@"chirp"] || [name isEqualToString:@"robot"]) {
        if (s_soundChirp == 0) {
            NSString *p = @"/System/Library/Audio/UISounds/short_double_high.caf";
            AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:p], &s_soundChirp);
        }
        targetID = s_soundChirp;
    } else if ([name isEqualToString:@"confirm"]) {
        if (s_soundConfirm == 0) {
            NSString *p = @"/System/Library/Audio/UISounds/jbl_confirm.caf";
            AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:p], &s_soundConfirm);
        }
        targetID = s_soundConfirm;
    } else if ([name isEqualToString:@"tink"]) {
        if (s_soundTink == 0) {
            NSString *p = @"/System/Library/Audio/UISounds/Tink.caf";
            AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:p], &s_soundTink);
        }
        targetID = s_soundTink;
    } else if ([name isEqualToString:@"begin"]) soundFile = @"jbl_begin.caf";
    else if ([name isEqualToString:@"cancel"]) soundFile = @"jbl_cancel.caf";
    else if ([name isEqualToString:@"shutter"]) soundFile = @"photoShutter.caf";
    else if ([name isEqualToString:@"tweet"]) soundFile = @"tweet_sent.caf";
    else if ([name isEqualToString:@"mail"]) soundFile = @"new-mail.caf";
    else if ([name isEqualToString:@"beep"]) {
        static dispatch_once_t onceBeep;
        dispatch_once(&onceBeep, ^{
            NSString *p = @"/System/Library/Audio/UISounds/beep-beep.caf";
            AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:p], &s_soundBeep);
        });
        targetID = s_soundBeep;
    } else if ([name isEqualToString:@"alarm"]) soundFile = @"alarm.caf";
    else soundFile = @"jbl_confirm.caf";

    if (targetID != 0) {
        AudioServicesPlaySystemSound(targetID);
    } else if (soundFile) {
        NSString *fullPath = [NSString stringWithFormat:@"/System/Library/Audio/UISounds/%@", soundFile];
        SystemSoundID soundID;
        OSStatus err = AudioServicesCreateSystemSoundID((CFURLRef)[NSURL fileURLWithPath:fullPath], &soundID);
        if (err == kAudioServicesNoError) {
            AudioServicesPlaySystemSound(soundID);
        }
    }
}

- (BOOL)setTorch:(BOOL)enable {
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if ([device hasTorch] && [device hasFlash]) {
        NSError *lockErr = nil;
        if ([device lockForConfiguration:&lockErr]) {
            if (enable) {
                [device setTorchMode:AVCaptureTorchModeOn];
            } else {
                [device setTorchMode:AVCaptureTorchModeOff];
            }
            [device unlockForConfiguration];
            return YES;
        }
    }
    return NO;
}

static dispatch_queue_t GetCameraSessionQueue(void) {
    static dispatch_queue_t s_camQueue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_camQueue = dispatch_queue_create("com.antigravity.deskcompanion.camera", DISPATCH_QUEUE_SERIAL);
    });
    return s_camQueue;
}

static float ComputeMeanLuminanceFromJPEGData(NSData *jpegData) {
    if (!jpegData || [jpegData length] == 0) return -1.0f;
    UIImage *img = [[UIImage alloc] initWithData:jpegData];
    CGImageRef cgImg = img ? img.CGImage : NULL;
    if (!cgImg) {
        [img release];
        return -1.0f;
    }
    size_t srcW = CGImageGetWidth(cgImg);
    size_t srcH = CGImageGetHeight(cgImg);
    if (srcW == 0 || srcH == 0) {
        [img release];
        return -1.0f;
    }
    const size_t w = (srcW < 16) ? srcW : 16;
    const size_t h = (srcH < 16) ? srcH : 16;
    uint8_t pixels[16 * 16 * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) {
        [img release];
        return -1.0f;
    }
    // CGContextDrawImage downsamples the full source CGImage into a normalized 8-bit RGBA buffer
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        [img release];
        return -1.0f;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cgImg);
    CGContextRelease(ctx);
    [img release];

    double sumLuma = 0.0;
    for (size_t i = 0; i < w * h; i++) {
        uint8_t r = pixels[i * 4 + 0];
        uint8_t g = pixels[i * 4 + 1];
        uint8_t b = pixels[i * 4 + 2];
        sumLuma += (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
    }
    return (float)(sumLuma / (double)(w * h));
}

// Dual-Camera Perception: Front (VGA selfie/desk) and Back (8MP macro scanner)
- (void)captureFrameAndMeasureLuminanceForCamera:(NSString *)cameraPosition saveFile:(BOOL)saveFile completion:(void (^)(NSString *path, NSUInteger size, float meanLuminance, NSError *err))completion {
    if (_isCameraBusy) {
        if (completion) {
            NSError *busyErr = [NSError errorWithDomain:@"DeskCompanionCamera" code:-10 userInfo:@{NSLocalizedDescriptionKey: @"Camera capture already in progress"}];
            completion(nil, 0, -1.0f, busyErr);
        }
        return;
    }
    _isCameraBusy = YES;
    BOOL isFront = [cameraPosition isEqualToString:@"front"];
    AVCaptureDevicePosition pos = isFront ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack;
    // Note on MRC (Manual Reference Counting):
    // PhysicalAgent is compiled with -fno-objc-arc targeting iOS 6.1.3 ARMv7.
    // Under MRC, __weak is not supported by Clang. To guarantee zero use-after-free,
    // we explicitly retain self for the duration of the async capture and release
    // inside the terminal main-queue completion dispatch.
    [self retain];
    __block DeskCompanionViewController *blockSelf = self;
    void (^copiedCompletion)(NSString *, NSUInteger, float, NSError *) = [completion copy];
    dispatch_queue_t camQueue = GetCameraSessionQueue();

    dispatch_async(camQueue, ^{
        @autoreleasepool {
            AVCaptureSession *session = [[AVCaptureSession alloc] init];
            session.sessionPreset = AVCaptureSessionPreset640x480;

            AVCaptureDevice *chosenDevice = nil;
            NSArray *devices = [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo];
            for (AVCaptureDevice *dev in devices) {
                if (dev.position == pos) {
                    chosenDevice = dev;
                    break;
                }
            }
            if (!chosenDevice) chosenDevice = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];

            NSError *inputErr = nil;
            AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:chosenDevice error:&inputErr];
            if (!input || ![session canAddInput:input]) {
                [session release];
                NSError *errCopy = inputErr ? [inputErr copy] : [[NSError errorWithDomain:@"DeskCompanion" code:-1 userInfo:nil] retain];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (blockSelf) blockSelf->_isCameraBusy = NO;
                    if (copiedCompletion) copiedCompletion(nil, 0, -1.0f, errCopy);
                    [copiedCompletion release];
                    [errCopy release];
                    [blockSelf release];
                });
                return;
            }
            [session addInput:input];

            AVCaptureStillImageOutput *output = [[AVCaptureStillImageOutput alloc] init];
            output.outputSettings = @{ AVVideoCodecKey : AVVideoCodecJPEG };
            if (![session canAddOutput:output]) {
                [output release];
                [session release];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (blockSelf) blockSelf->_isCameraBusy = NO;
                    if (copiedCompletion) copiedCompletion(nil, 0, -1.0f, [NSError errorWithDomain:@"DeskCompanion" code:-2 userInfo:nil]);
                    [copiedCompletion release];
                    [blockSelf release];
                });
                return;
            }
            [session addOutput:output];

            [session startRunning];

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), camQueue, ^{
                @autoreleasepool {
                    AVCaptureConnection *videoConn = nil;
                    for (AVCaptureConnection *conn in output.connections) {
                        for (AVCaptureInputPort *port in [conn inputPorts]) {
                            if ([[port mediaType] isEqual:AVMediaTypeVideo]) {
                                videoConn = conn;
                                break;
                            }
                        }
                        if (videoConn) break;
                    }

                    if (!videoConn) {
                        [session stopRunning];
                        [output release];
                        [session release];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (blockSelf) blockSelf->_isCameraBusy = NO;
                            if (copiedCompletion) copiedCompletion(nil, 0, -1.0f, [NSError errorWithDomain:@"DeskCompanion" code:-3 userInfo:nil]);
                            [copiedCompletion release];
                            [blockSelf release];
                        });
                        return;
                    }

                    [output captureStillImageAsynchronouslyFromConnection:videoConn completionHandler:^(CMSampleBufferRef sbuf, NSError *err) {
                        NSData *jpegCopy = nil;
                        if (!err && sbuf) {
                            NSData *jpeg = [AVCaptureStillImageOutput jpegStillImageNSDataRepresentation:sbuf];
                            if (jpeg) jpegCopy = [jpeg copy];
                        }
                        NSError *errCopy = err ? [err copy] : nil;

                        dispatch_async(camQueue, ^{
                            @autoreleasepool {
                                [session stopRunning];
                                [output release];
                                [session release];

                                if (errCopy || !jpegCopy) {
                                    dispatch_async(dispatch_get_main_queue(), ^{
                                        if (blockSelf) blockSelf->_isCameraBusy = NO;
                                        if (copiedCompletion) copiedCompletion(nil, 0, -1.0f, errCopy);
                                        [copiedCompletion release];
                                        [errCopy release];
                                        if (jpegCopy) [jpegCopy release];
                                        [blockSelf release];
                                    });
                                    return;
                                }

                                float luma = ComputeMeanLuminanceFromJPEGData(jpegCopy);
                                NSUInteger jpegLen = [jpegCopy length];
                                NSString *savePathCopy = nil;
                                BOOL written = NO;
                                if (saveFile) {
                                    NSString *snapId = [[NSProcessInfo processInfo] globallyUniqueString];
                                    NSString *savePath = [NSString stringWithFormat:@"/tmp/companion_snapshot_%@.jpg", snapId];
                                    written = [jpegCopy writeToFile:savePath atomically:YES];
                                    if (written) savePathCopy = [savePath copy];
                                }
                                [jpegCopy release];

                                dispatch_async(dispatch_get_main_queue(), ^{
                                    if (blockSelf) {
                                        blockSelf->_isCameraBusy = NO;
                                        if (luma >= 0.0f) {
                                            if (isFront) {
                                                blockSelf->_lastFrontLuminance = luma;
                                            } else {
                                                blockSelf->_lastRearLuminance = luma;
                                            }
                                        }
                                    }
                                    if (!saveFile) {
                                        if (copiedCompletion) copiedCompletion(nil, jpegLen, luma, nil);
                                    } else {
                                        if (blockSelf) [blockSelf playSoundNamed:@"shutter"];
                                        if (written && savePathCopy) {
                                            if (copiedCompletion) copiedCompletion(savePathCopy, jpegLen, luma, nil);
                                        } else {
                                            if (copiedCompletion) copiedCompletion(nil, 0, luma, [NSError errorWithDomain:@"DeskCompanion" code:-4 userInfo:nil]);
                                        }
                                    }
                                    if (savePathCopy) [savePathCopy release];
                                    [copiedCompletion release];
                                    [blockSelf release];
                                });
                            }
                        });
                    }];
                }
            });
        }
    });
}

- (void)takeSnapshot:(NSString *)cameraPosition completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion {
    void (^copied)(NSString *, NSUInteger, NSError *) = [completion copy];
    [self captureFrameAndMeasureLuminanceForCamera:cameraPosition saveFile:YES completion:^(NSString *path, NSUInteger size, float meanLuminance, NSError *err) {
        if (copied) {
            copied(path, size, err);
            [copied release];
        }
    }];
}

// Microphone Perception: Record linear PCM 16kHz mono audio on iPhone 4S
- (void)recordAudioDuration:(NSTimeInterval)duration completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion {
    [self recordAudioWithMaxDuration:duration vadAutoStop:NO completion:completion];
}

- (void)recordAudioWithMaxDuration:(NSTimeInterval)duration vadAutoStop:(BOOL)vadAutoStop completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion {
    @synchronized(self) {
        if (_isRecording) {
            if (completion) {
                NSError *busyErr = [NSError errorWithDomain:@"DeskCompanionAudio" code:-10 userInfo:@{NSLocalizedDescriptionKey: @"Audio recording already in progress"}];
                completion(nil, 0, busyErr);
            }
            return;
        }

        if (_audioTimeoutTimer) {
            [_audioTimeoutTimer invalidate];
            _audioTimeoutTimer = nil;
        }
        if (_audioRecorder) {
            if ([_audioRecorder isRecording]) [_audioRecorder stop];
            _audioRecorder.delegate = nil;
            [_audioRecorder release];
            _audioRecorder = nil;
        }
        if (_audioRecordCompletion) {
            Block_release(_audioRecordCompletion);
            _audioRecordCompletion = nil;
        }
    }

    [self stopWakeListener];

    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    NSError *categoryErr = nil;
    if (![audioSession setCategory:AVAudioSessionCategoryPlayAndRecord error:&categoryErr]) {
        [self scheduleWakeListenerRestart:0.8];
        if (completion) completion(nil, 0, categoryErr ? categoryErr : [NSError errorWithDomain:@"DeskCompanionAudio" code:-1 userInfo:nil]);
        return;
    }
    UInt32 defaultToSpeaker = 1;
    AudioSessionSetProperty(kAudioSessionProperty_OverrideCategoryDefaultToSpeaker, sizeof(defaultToSpeaker), &defaultToSpeaker);
    UInt32 mixWithOthers = 1;
    AudioSessionSetProperty(kAudioSessionProperty_OverrideCategoryMixWithOthers, sizeof(mixWithOthers), &mixWithOthers);
    NSError *activeErr = nil;
    if (![audioSession setActive:YES error:&activeErr]) {
        [self scheduleWakeListenerRestart:0.8];
        if (completion) completion(nil, 0, activeErr ? activeErr : [NSError errorWithDomain:@"DeskCompanionAudio" code:-2 userInfo:nil]);
        return;
    }

    NSString *audioId = [[NSProcessInfo processInfo] globallyUniqueString];
    NSString *recordPath = [NSString stringWithFormat:@"/tmp/companion_audio_%@.wav", audioId];
    NSURL *recordURL = [NSURL fileURLWithPath:recordPath];

    NSDictionary *recordSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(16000.0f),
        AVNumberOfChannelsKey: @(1),
        AVLinearPCMBitDepthKey: @(16),
        AVLinearPCMIsBigEndianKey: @(NO),
        AVLinearPCMIsFloatKey: @(NO)
    };

    NSError *recorderErr = nil;
    _audioRecorder = [[AVAudioRecorder alloc] initWithURL:recordURL settings:recordSettings error:&recorderErr];
    if (recorderErr || !_audioRecorder) {
        if (_audioRecorder) {
            [_audioRecorder release];
            _audioRecorder = nil;
        }
        [audioSession setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        [self scheduleWakeListenerRestart:0.8];
        if (completion) completion(nil, 0, recorderErr ? recorderErr : [NSError errorWithDomain:@"DeskCompanionAudio" code:-3 userInfo:nil]);
        return;
    }

    _audioRecorder.delegate = self;
    _audioRecorder.meteringEnabled = YES;
    _audioRecordCompletion = Block_copy(completion);
    _isRecording = YES;
    _vadAutoStopEnabled = vadAutoStop;
    _vadSpeechDetected = NO;
    _vadStartTime = CACurrentMediaTime();
    _vadLastSpeechTime = _vadStartTime;

    if (![_audioRecorder recordForDuration:duration]) {
        @synchronized(self) {
            _isRecording = NO;
            _audioRecorder.delegate = nil;
            [_audioRecorder release];
            _audioRecorder = nil;
            if (_audioRecordCompletion) {
                Block_release(_audioRecordCompletion);
                _audioRecordCompletion = nil;
            }
        }
        [audioSession setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        [self scheduleWakeListenerRestart:0.8];
        if (completion) completion(nil, 0, [NSError errorWithDomain:@"DeskCompanionAudio" code:-4 userInfo:nil]);
        return;
    }

    // Animate audio waveform to reflect active listening
    [self setSpeaking:YES];
    [self setStatusTitle:@"AGENT LISTENING //" subtitle:@"Recording audio via iPhone 4S mic"];

    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    _micMeterTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
                                                      target:self
                                                    selector:@selector(updateAudioMeters:)
                                                    userInfo:nil
                                                     repeats:YES];

    if (_audioTimeoutTimer) {
        [_audioTimeoutTimer invalidate];
        _audioTimeoutTimer = nil;
    }
    _audioTimeoutTimer = [NSTimer scheduledTimerWithTimeInterval:(duration + 1.5)
                                                          target:self
                                                        selector:@selector(audioRecordingDidTimeout:)
                                                        userInfo:_audioRecorder
                                                         repeats:NO];
}

- (void)audioRecordingDidTimeout:(NSTimer *)timer {
    @synchronized(self) {
        AVAudioRecorder *targetRecorder = (AVAudioRecorder *)[timer userInfo];
        if (_audioTimeoutTimer == timer) {
            _audioTimeoutTimer = nil;
        }
        if (_isRecording && _audioRecorder && _audioRecorder == targetRecorder) {
            if ([_audioRecorder isRecording]) {
                [_audioRecorder stop];
            }
        }
    }
}

#pragma mark - AVAudioRecorderDelegate

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)flag {
    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    [self setSpeaking:NO];
    [self setStatusTitle:@"PHYSICAL AGENT // ONLINE" subtitle:@"Awaiting multimodal input"];

    NSString *filePath = [recorder.url path];
    void (^comp)(NSString *, NSUInteger, NSError *) = nil;

    @synchronized(self) {
        if (_audioTimeoutTimer) {
            [_audioTimeoutTimer invalidate];
            _audioTimeoutTimer = nil;
        }
        _isRecording = NO;
        _vadAutoStopEnabled = NO;
        if (_audioRecorder) {
            _audioRecorder.delegate = nil;
            [_audioRecorder release];
            _audioRecorder = nil;
        }
        if (_audioRecordCompletion) {
            comp = _audioRecordCompletion;
            _audioRecordCompletion = nil;
        }
    }

    [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:filePath error:nil];
    NSUInteger fileSize = [attrs fileSize];

    if (comp) {
        if (flag && fileSize > 0) {
            comp(filePath, fileSize, nil);
        } else {
            NSError *err = [NSError errorWithDomain:@"DeskCompanionAudio" code:-5 userInfo:@{NSLocalizedDescriptionKey: @"Audio recording failed to write valid data"}];
            comp(nil, 0, err);
        }
        Block_release(comp);
    }
    [self scheduleWakeListenerRestart:0.8];
}

- (void)abortRecordingWithError:(NSError *)error {
    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    void (^comp)(NSString *, NSUInteger, NSError *) = nil;

    @synchronized(self) {
        if (_audioTimeoutTimer) {
            [_audioTimeoutTimer invalidate];
            _audioTimeoutTimer = nil;
        }
        _isRecording = NO;
        _vadAutoStopEnabled = NO;
        if (_audioRecorder) {
            _audioRecorder.delegate = nil;
            [_audioRecorder release];
            _audioRecorder = nil;
        }
        if (_audioRecordCompletion) {
            comp = _audioRecordCompletion;
            _audioRecordCompletion = nil;
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [self setSpeaking:NO];
        [self setStatusTitle:@"PHYSICAL AGENT // ONLINE" subtitle:@"Awaiting multimodal input"];
    });

    [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];

    if (comp) {
        comp(nil, 0, error ? error : [NSError errorWithDomain:@"DeskCompanionAudio" code:-6 userInfo:nil]);
        Block_release(comp);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self scheduleWakeListenerRestart:0.8];
    });
}

- (void)audioRecorderEncodeErrorDidOccur:(AVAudioRecorder *)recorder error:(NSError *)error {
    [self abortRecordingWithError:error];
}

- (void)handleAudioInterruption:(NSNotification *)notification {
    NSNumber *interruptionType = [notification.userInfo objectForKey:AVAudioSessionInterruptionTypeKey];
    NSUInteger typeVal = [interruptionType unsignedIntegerValue];
    @synchronized(self) {
        if (typeVal == AVAudioSessionInterruptionTypeBegan) {
            [self stopWakeListener];
            if (_isRecording) {
                if (_audioRecorder && [_audioRecorder isRecording]) {
                    [_audioRecorder stop];
                }
                NSError *intErr = [NSError errorWithDomain:@"DeskCompanionAudio" code:-7 userInfo:@{NSLocalizedDescriptionKey: @"Audio recording was interrupted"}];
                [self abortRecordingWithError:intErr];
            }
        } else if (typeVal == AVAudioSessionInterruptionTypeEnded) {
            [self scheduleWakeListenerRestart:0.8];
        }
    }
}

- (void)handleProximityChange:(NSNotification *)notification {
    BOOL isNear = [UIDevice currentDevice].proximityState;
    BKSProximityBridge bridge = GetBKSProximityBridge();
    if (bridge.getObjectWithinProximity) {
        isNear = isNear || bridge.getObjectWithinProximity();
    }
    [self processProximityNear:isNear];
}

- (void)startProximityMonitor {
    [self stopProximityMonitor];

    int32_t gen = OSAtomicIncrement32(&s_activeProximityGen);
    _pollHasSampled = NO;

    notify_register_dispatch("com.apple.backboard.proximity.changed", &_proximityNotifyToken, dispatch_get_main_queue(), ^(int token) {
        if (!g_viewController || s_activeProximityGen != gen) return;
        uint64_t state = 0;
        notify_get_state(token, &state);
        BKSProximityBridge bridge = GetBKSProximityBridge();
        if (bridge.getObjectWithinProximity) {
            if (state != 0) {
                SuppressSpringBoardProximityBlank(token);
            }
            BOOL isNear = bridge.getObjectWithinProximity();
            [g_viewController processProximityNear:isNear];
        } else {
            BOOL isNear = (state != 0);
            [g_viewController processProximityNear:isNear];
        }
    });

    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &_blankNotifyToken, dispatch_get_main_queue(), ^(int token) {
        if (!g_viewController || s_activeProximityGen != gen) return;
        if (g_viewController->_lastProximityNear && g_viewController->_powerState == MonolithPowerStateActive) {
            SuppressSpringBoardProximityBlank(g_viewController->_proximityNotifyToken);
            ForceUnblankDisplay(g_viewController->_activeBrightness);
        }
    });

    // Main-thread 2.0 Hz (0.50s) fallback poll: private BackBoardServices calls remain strictly on main thread
    _proximityPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.50 target:self selector:@selector(pollProximitySensor:) userInfo:nil repeats:YES];
    [self pollProximitySensor:nil];
}

- (void)pollProximitySensor:(NSTimer *)timer {
    BKSProximityBridge bridge = GetBKSProximityBridge();
    if (!bridge.getObjectWithinProximity) return;
    SuppressSpringBoardProximityBlank(_proximityNotifyToken);
    BOOL isNear = bridge.getObjectWithinProximity();
    if (!_pollHasSampled || isNear != _lastProximityNear) {
        _pollHasSampled = YES;
        [self processProximityNear:isNear];
    }
}

- (void)stopProximityMonitor {
    OSAtomicIncrement32(&s_activeProximityGen);
    if (_proximityPollTimer) {
        [_proximityPollTimer invalidate];
        _proximityPollTimer = nil;
    }
    if (_proximityNotifyToken != 0) {
        notify_cancel(_proximityNotifyToken);
        _proximityNotifyToken = 0;
    }
    if (_blankNotifyToken != 0) {
        notify_cancel(_blankNotifyToken);
        _blankNotifyToken = 0;
    }
}

- (void)setProximityMode:(int)mode {
    if (mode < 0 || mode > 3) mode = 3;
    _proximityMode = mode;
    [UIDevice currentDevice].proximityMonitoringEnabled = NO;
    EnsureProximityModeOnly(_proximityMode);
}

- (void)enforceUnblankTick:(NSTimer *)timer {
    if (!_lastProximityNear || _powerState != MonolithPowerStateActive) {
        if (_antiBlankTimer) {
            [_antiBlankTimer invalidate];
            _antiBlankTimer = nil;
        }
        return;
    }
    SuppressSpringBoardProximityBlank(_proximityNotifyToken);
    ForceUnblankDisplay(_activeBrightness);
}

- (void)processProximityNear:(BOOL)isNear {
    if (isNear == _lastProximityNear) {
        if (isNear && _powerState == MonolithPowerStateActive) {
            ForceUnblankDisplay(_activeBrightness);
        }
        return;
    }
    _lastProximityNear = isNear;
    _proximityEpisodeGen++;
    _obstructionRetryCount = 0;
    _rearFlipRetryCount = 0;

    if (!isNear && _powerState != MonolithPowerStateActive) {
        // Departing hand while asleep should sync state quietly without lighting or animating standby
        if (_antiBlankTimer) {
            [_antiBlankTimer invalidate];
            _antiBlankTimer = nil;
        }
        if (_obstructionTimer) {
            [_obstructionTimer invalidate];
            _obstructionTimer = nil;
        }
        if (_rearFlipTimer) {
            [_rearFlipTimer invalidate];
            _rearFlipTimer = nil;
        }
        _obstructionActive = NO;
        return;
    }

    if (isNear) {
        SuppressSpringBoardProximityBlank(_proximityNotifyToken);
        [self registerUserActivityWithReason:@"proximity_hover"];
        EnsurePassiveProximityMode(_proximityMode, _activeBrightness);
        if (_antiBlankTimer) {
            [_antiBlankTimer invalidate];
            _antiBlankTimer = nil;
        }
        _antiBlankTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(enforceUnblankTick:) userInfo:nil repeats:YES];

        // Hand hover detected above physical earpiece bezel: look directly toward the sensor edge in any orientation
        if (_reactionTimer) {
            [_reactionTimer invalidate];
            _reactionTimer = nil;
        }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"chirp"];
        [self setExpression:@"surprised" duration:0.18];
        CGFloat lookX = 0.0f;
        CGFloat lookY = -0.75f;
        if (_currentOrientation == UIInterfaceOrientationLandscapeRight) {
            lookX = -0.75f;
            lookY = 0.0f;
        } else if (_currentOrientation == UIInterfaceOrientationLandscapeLeft) {
            lookX = 0.75f;
            lookY = 0.0f;
        } else if (_currentOrientation == UIInterfaceOrientationPortraitUpsideDown) {
            lookX = 0.0f;
            lookY = 0.75f;
        }
        [self lookAtX:lookX y:lookY duration:0.16];
        [self setStatusTitle:@"PROXIMITY ALERT //" subtitle:@"Object detected near bezel sensor"];

        if (_obstructionTimer) {
            [_obstructionTimer invalidate];
            _obstructionTimer = nil;
        }
        if (_rearFlipTimer) {
            [_rearFlipTimer invalidate];
            _rearFlipTimer = nil;
        }
        _obstructionTimer = [NSTimer scheduledTimerWithTimeInterval:0.75 target:self selector:@selector(evaluateFrontObstruction:) userInfo:nil repeats:NO];
    } else {
        if (_antiBlankTimer) {
            [_antiBlankTimer invalidate];
            _antiBlankTimer = nil;
        }
        if (_obstructionTimer) {
            [_obstructionTimer invalidate];
            _obstructionTimer = nil;
        }
        if (_rearFlipTimer) {
            [_rearFlipTimer invalidate];
            _rearFlipTimer = nil;
        }
        _obstructionActive = NO;
        if (_activeCamera) {
            [_activeCamera release];
        }
        _activeCamera = [@"front" copy];
        ForceUnblankDisplay(_activeBrightness);
        // Hand removed: grateful happy expression and smooth return to neutral
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        [self playSoundNamed:@"tock"];
        [self setExpression:@"happy" duration:0.20];
        [self setStatusTitle:@"TARS // ONLINE" subtitle:@"Desk companion active"];
        if (_reactionTimer) {
            [_reactionTimer invalidate];
            _reactionTimer = nil;
        }
        _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.6 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
    }
}

- (void)evaluateFrontObstruction:(NSTimer *)timer {
    _obstructionTimer = nil;
    if (!_lastProximityNear || !_isForegroundActive || _powerState != MonolithPowerStateActive) {
        return;
    }
    if (_isCameraBusy || _isRecording) {
        if (_obstructionRetryCount < 5) {
            _obstructionRetryCount++;
            _obstructionTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(evaluateFrontObstruction:) userInfo:nil repeats:NO];
        }
        return;
    }
    _obstructionRetryCount = 0;
    NSTimeInterval now = CACurrentMediaTime();
    if (_lastObstructionTime > 0.0 && (now - _lastObstructionTime) < 8.0) {
        return;
    }
    NSUInteger gen = _lifecycleGen;
    NSUInteger episodeGen = _proximityEpisodeGen;
    [self retain];
    __block DeskCompanionViewController *blockSelf = self;
    [self captureFrameAndMeasureLuminanceForCamera:@"front" saveFile:NO completion:^(NSString *path, NSUInteger size, float meanLuminance, NSError *err) {
        if (!blockSelf || blockSelf->_lifecycleGen != gen || blockSelf->_proximityEpisodeGen != episodeGen || !blockSelf->_isForegroundActive || !blockSelf->_lastProximityNear || blockSelf->_powerState != MonolithPowerStateActive) {
            [blockSelf release];
            return;
        }
        if (!err && meanLuminance >= 0.0f && meanLuminance <= 0.12f) {
            blockSelf->_obstructionActive = YES;
            blockSelf->_obstructionCount++;
            blockSelf->_rearFlipRetryCount = 0;
            blockSelf->_lastObstructionTime = CACurrentMediaTime();
            if (blockSelf->_activeCamera) {
                [blockSelf->_activeCamera release];
            }
            blockSelf->_activeCamera = [@"back" copy];

            [blockSelf handleBehaviourObstruction];
            [blockSelf lookAtX:0.0f y:0.0f duration:0.18];

            [blockSelf retain];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.24 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (blockSelf && blockSelf->_lifecycleGen == gen && blockSelf->_proximityEpisodeGen == episodeGen && blockSelf->_isForegroundActive) {
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                }
                [blockSelf release];
            });

            if (blockSelf->_rearFlipTimer) {
                [blockSelf->_rearFlipTimer invalidate];
                blockSelf->_rearFlipTimer = nil;
            }
            // 1.0s mediaserverd ISP settle delay before switching to rear 8MP sensor
            blockSelf->_rearFlipTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:blockSelf selector:@selector(performRearMacroInspection:) userInfo:nil repeats:NO];
        }
        [blockSelf release];
    }];
}

- (void)performRearMacroInspection:(NSTimer *)timer {
    _rearFlipTimer = nil;
    if (!_isForegroundActive || _powerState != MonolithPowerStateActive || !_obstructionActive || !_lastProximityNear) {
        return;
    }
    if (_isCameraBusy || _isRecording) {
        if (_rearFlipRetryCount < 5) {
            _rearFlipRetryCount++;
            _rearFlipTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(performRearMacroInspection:) userInfo:nil repeats:NO];
        }
        return;
    }
    _rearFlipRetryCount = 0;
    NSUInteger gen = _lifecycleGen;
    NSUInteger episodeGen = _proximityEpisodeGen;
    [self retain];
    __block DeskCompanionViewController *blockSelf = self;
    [self captureFrameAndMeasureLuminanceForCamera:@"back" saveFile:YES completion:^(NSString *path, NSUInteger size, float meanLuminance, NSError *err) {
        if (!blockSelf || blockSelf->_lifecycleGen != gen || blockSelf->_proximityEpisodeGen != episodeGen || !blockSelf->_isForegroundActive || !blockSelf->_obstructionActive || blockSelf->_powerState != MonolithPowerStateActive) {
            [blockSelf release];
            return;
        }
        if (path) {
            if (blockSelf->_lastRearSnapshotPath) {
                [blockSelf->_lastRearSnapshotPath release];
            }
            blockSelf->_lastRearSnapshotPath = [path copy];
        }
        if (!err && meanLuminance >= 0.0f) {
            if (meanLuminance < 0.12f) {
                [blockSelf setStatusTitle:@"REAR MACRO // TORCH" subtitle:[NSString stringWithFormat:@"Low light (%.0f%%): pulsing LED", meanLuminance * 100.0f]];
                [blockSelf setTorch:YES];
                [blockSelf retain];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (blockSelf && blockSelf->_powerState == MonolithPowerStateActive) {
                        [blockSelf setTorch:NO];
                    }
                    [blockSelf release];
                });
            } else {
                [blockSelf setStatusTitle:@"REAR 8MP // ACTIVE" subtitle:[NSString stringWithFormat:@"Rear scene luminance: %.0f%%", meanLuminance * 100.0f]];
            }
        }
        [blockSelf release];
    }];
}

- (void)registerUserActivityWithReason:(NSString *)reason {
    NSTimeInterval now = CACurrentMediaTime();
    _lastActivityTime = now;
    NSString *reasonStr = reason ? reason : @"activity";
    PAWakeIntentClass intent = PAWakeClassifyIntent([reasonStr UTF8String]);
    if ([reasonStr isEqualToString:@"screen_touch"] ||
        [reasonStr isEqualToString:@"remote_command"] ||
        [reasonStr isEqualToString:@"edge_action"]) {
        _ignoreStreak = 0;
        _pendingProactiveResponse = NO;
    }
    if (_powerState != MonolithPowerStateActive) {
        [self transitionToPowerState:MonolithPowerStateActive reason:reasonStr];
    } else if (intent == PAWakeIntentIntentional) {
        _lastUserInteractionTime = now;
    }
}

- (void)configureStandbyIdleTimeout:(NSTimeInterval)idleSec standbyTimeout:(NSTimeInterval)standbySec {
    if (isnan(idleSec) || isinf(idleSec) || idleSec < 5.0) idleSec = 5.0;
    if (isnan(standbySec) || isinf(standbySec) || standbySec < idleSec + 5.0) standbySec = idleSec + 5.0;
    _idleTimeoutSeconds = idleSec;
    _standbyTimeoutSeconds = standbySec;
    _lastActivityTime = CACurrentMediaTime();
}

- (void)setActiveBrightness:(float)level {
    if (isnan(level) || isinf(level)) level = 0.85f;
    level = ClampF(level, 0.0f, 1.0f);
    _activeBrightness = level;
    s_activeBrightnessFallback = level;
    _currentBacklightFactor = 1.0f;
    [self registerUserActivityWithReason:@"remote_brightness"];
    [UIScreen mainScreen].brightness = level;
    ApplyDisplayBacklightFactor(1.0f, 0.0f);
}

- (void)checkStandbyWatchdog:(NSTimer *)timer {
    if (_isRecording || _isSpeaking || (_audioPlayer && [_audioPlayer isPlaying])) {
        _lastActivityTime = CACurrentMediaTime();
        return;
    }
    NSTimeInterval idleElapsed = CACurrentMediaTime() - _lastActivityTime;
    if (_powerState == MonolithPowerStateActive && idleElapsed >= _idleTimeoutSeconds) {
        [self transitionToPowerState:MonolithPowerStateAmbientIdle reason:@"inactivity_idle"];
    } else if (_powerState == MonolithPowerStateAmbientIdle && idleElapsed >= _standbyTimeoutSeconds) {
        [self transitionToPowerState:MonolithPowerStateObsidianStandby reason:@"inactivity_standby"];
    }
}

static const char *PAPowerStateName(MonolithPowerState state) {
    switch (state) {
        case MonolithPowerStateActive: return "Active";
        case MonolithPowerStateAmbientIdle: return "AmbientIdle";
        case MonolithPowerStateObsidianStandby: return "ObsidianStandby";
        default: return "Unknown";
    }
}

- (void)transitionToPowerState:(MonolithPowerState)newState reason:(NSString *)reason {
    if (_powerState == newState) return;
    MonolithPowerState prevState = _powerState;
    _powerState = newState;

    NSString *reasonStr = (reason && [reason length] > 0) ? reason : @"unknown";
    if (newState == MonolithPowerStateActive) {
        NSTimeInterval now = CACurrentMediaTime();
        NSTimeInterval prevUserInteraction = _lastUserInteractionTime;
        PAWakeIntentClass intent = PAWakeClassifyIntent([reasonStr UTF8String]);
        [_lastWakeReason release];
        _lastWakeReason = [reasonStr copy];
        _lastActivityTime = now;
        if (intent == PAWakeIntentIntentional) {
            _lastUserInteractionTime = now;
        }
        NSLog(@"[Power] Woke from %s -> %s (reason=%@)",
              PAPowerStateName(prevState), PAPowerStateName(newState), reasonStr);

        _currentBacklightFactor = 1.0f;
        ForceUnblankDisplay(_activeBrightness);
        [UIScreen mainScreen].brightness = _activeBrightness;
        if (_proceduralDisplayLink) {
            _proceduralDisplayLink.paused = NO;
        }
        if (!_blinkTimer || ![_blinkTimer isValid]) {
            _blinkTimer = [NSTimer scheduledTimerWithTimeInterval:3.8 target:self selector:@selector(triggerRandomBlink) userInfo:nil repeats:YES];
        }
        if (!_saccadeTimer || ![_saccadeTimer isValid]) {
            _saccadeTimer = [NSTimer scheduledTimerWithTimeInterval:5.5 target:self selector:@selector(triggerMicroSaccade) userInfo:nil repeats:YES];
        }

        __block DeskCompanionViewController *blockSelf = self;
        [UIView animateWithDuration:0.18 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            if (!blockSelf) return;
            blockSelf->_eyeContainer.alpha = 1.0f;
            blockSelf->_scanlineOverlay.alpha = 1.0f;
        } completion:nil];
        _hudTelemetryVisible = YES;
        [self updateHudVisibilityAnimated:YES];

        BOOL fromStandbyOrAmbient = (prevState == MonolithPowerStateObsidianStandby || prevState == MonolithPowerStateAmbientIdle);
        BOOL shouldEmitAbsence = PAWakeShouldEmitAbsenceReturn(fromStandbyOrAmbient,
                                                               intent,
                                                               now,
                                                               prevUserInteraction,
                                                               _lastPresenceQuipTime,
                                                               kWakeAbsenceMinSeconds,
                                                               kWakeAbsenceCooldownSeconds);
        if (prevState == MonolithPowerStateObsidianStandby && intent == PAWakeIntentIntentional) {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
            [self playSoundNamed:@"tock"];
        }
        if (shouldEmitAbsence) {
            _lastPresenceQuipTime = now;
            [self emitEdgeEvent:@"absence_return" requestQuip:YES];
        }
        [self setExpression:@"neutral" duration:0.22];
        [self lookAtX:0.0f y:0.0f duration:0.20];
        [self setStatusTitle:@"STANDBY" subtitle:@""];
        [self scheduleWakeListenerRestart:0.5];
    } else if (newState == MonolithPowerStateAmbientIdle) {
        // Dim via UIKit brightness and layer alpha so iOS 6.1.3 keeps touch delivery active.
        _hudTelemetryVisible = NO;
        _isWakeHearing = NO;
        float ambientBrightness = PAAmbientIdleDimmedBrightness(_activeBrightness);
        _currentBacklightFactor = ClampF(ambientBrightness / MAX(0.30f, _activeBrightness), 0.12f, 0.35f);
        [UIScreen mainScreen].brightness = ambientBrightness;
        if (_proceduralDisplayLink) {
            _proceduralDisplayLink.paused = NO;
        }
        if (_saccadeTimer) {
            [_saccadeTimer invalidate];
            _saccadeTimer = nil;
        }
        if (_blinkTimer) {
            [_blinkTimer invalidate];
            _blinkTimer = nil;
        }
        _blinkTimer = [NSTimer scheduledTimerWithTimeInterval:12.0 target:self selector:@selector(triggerAmbientBlink) userInfo:nil repeats:YES];

        __block DeskCompanionViewController *blockSelf = self;
        [UIView animateWithDuration:0.25 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            if (!blockSelf) return;
            blockSelf->_eyeContainer.alpha = 0.28f;
            blockSelf->_scanlineOverlay.alpha = 0.35f;
        } completion:nil];
        [self updateHudVisibilityAnimated:YES];

        [self setExpression:@"sleepy" duration:0.45];
        [self lookAtX:0.0f y:0.0f duration:0.35];
        [self setStatusTitle:@"Ambient idle" subtitle:@""];
        [self scheduleWakeListenerRestart:0.5];
    } else if (newState == MonolithPowerStateObsidianStandby) {
        _hudTelemetryVisible = NO;
        _isWakeHearing = NO;
        [self stopWakeListener];
        if (_blinkTimer) {
            [_blinkTimer invalidate];
            _blinkTimer = nil;
        }
        if (_saccadeTimer) {
            [_saccadeTimer invalidate];
            _saccadeTimer = nil;
        }
        if (_reactionTimer) {
            [_reactionTimer invalidate];
            _reactionTimer = nil;
        }
        [self setStatusTitle:@"Standby" subtitle:@""];
        NSUInteger currentGen = _lifecycleGen;
        __block DeskCompanionViewController *blockSelf = self;
        [UIView animateWithDuration:0.45 delay:0.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            if (!blockSelf) return;
            blockSelf->_eyeContainer.alpha = 0.0f;
            blockSelf->_scanlineOverlay.alpha = 0.0f;
            blockSelf->_thoughtCard.alpha = 0.0f;
            blockSelf->_waveformContainer.alpha = 0.0f;
            blockSelf->_statusBarPill.alpha = 0.0f;
        } completion:^(BOOL finished) {
            if (!blockSelf) return;
            if (blockSelf->_lifecycleGen == currentGen && blockSelf->_isForegroundActive && blockSelf->_powerState == MonolithPowerStateObsidianStandby) {
                blockSelf->_currentBacklightFactor = 0.01f;
                ApplyDisplayBacklightFactor(0.01f, 0.25f);
                if (blockSelf->_proceduralDisplayLink) {
                    blockSelf->_proceduralDisplayLink.paused = YES;
                }
            }
        }];
    }
}

- (void)handleMotionData:(CMAcceleration)accel {
    _lastAccel = accel;
    NSTimeInterval now = CACurrentMediaTime();

    // Low-pass filter accelerometer on _motionQueue (alpha=0.28) to suppress rotational jerk spikes
    const float alpha = 0.28f;
    _filteredAx = _filteredAx + alpha * ((float)accel.x - _filteredAx);
    _filteredAy = _filteredAy + alpha * ((float)accel.y - _filteredAy);
    _filteredAz = _filteredAz + alpha * ((float)accel.z - _filteredAz);

    // Physical orientation tracking from filtered accelerometer with 3-sample hysteresis confirmation
    UIInterfaceOrientation detectedOrient = 0;
    float absX = fabsf(_filteredAx);
    float absY = fabsf(_filteredAy);
    float absZ = fabsf(_filteredAz);

    if (absZ < 0.85f) {
        if (absX > absY + 0.26f && absX > 0.44f) {
            // Counter-clockwise turn (Home on right = LandscapeRight): gravity pulls toward -X hardware axis
            // Clockwise turn (Home on left = LandscapeLeft): gravity pulls toward +X hardware axis
            detectedOrient = (_filteredAx < 0.0f) ? UIInterfaceOrientationLandscapeRight : UIInterfaceOrientationLandscapeLeft;
        } else if (absY > absX + 0.26f && absY > 0.44f) {
            detectedOrient = (_filteredAy < 0.0f) ? UIInterfaceOrientationPortrait : UIInterfaceOrientationPortraitUpsideDown;
        }
    }
    if (detectedOrient != 0) {
        if (detectedOrient == _candidateOrient) {
            _candidateOrientCount++;
        } else {
            _candidateOrient = detectedOrient;
            _candidateOrientCount = 1;
        }
        if (_candidateOrientCount >= 3) {
            UIInterfaceOrientation confirmedOrient = detectedOrient;
            __block DeskCompanionViewController *blockSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!blockSelf) return;
                [blockSelf transitionToOrientation:confirmedOrient animated:YES duration:0.38];
            });
        }
    } else {
        _candidateOrientCount = 0;
    }

    // Detect sudden desk knocks or device shake
    double mag = sqrt(accel.x * accel.x + accel.y * accel.y + accel.z * accel.z);
    double deltaMag = fabs(mag - _prevAccelMag);
    _prevAccelMag = mag;

    if (deltaMag > 0.28 && (now - _lastShakeTime > 0.8)) {
        __block DeskCompanionViewController *blockSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!blockSelf) return;
            if (blockSelf->_powerState != MonolithPowerStateActive) {
                [blockSelf registerUserActivityWithReason:@"desk_knock"];
            }
        });
    }

    if (mag > 2.2 || fabsf((float)accel.x) > 1.4f || fabsf((float)accel.y) > 1.6f) {
        if (now - _lastShakeTime > 1.8) {
            _lastShakeTime = now;
            __block DeskCompanionViewController *blockSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!blockSelf) return;
                [blockSelf registerUserActivityWithReason:@"motion_shake"];
                [blockSelf handleBehaviourShakeWithMagnitude:mag];
            });
        }
    } else if (!_isInterpolating && !_isPanning && !_isBlinking && (!_reactionTimer || ![_reactionTimer isValid])) {
        // Ambient desk tilt parallax: slight organic eye offset tracking gravity
        if (!_reducedMotion) {
            CGFloat tiltX = ClampF((CGFloat)accel.x * 0.40f, -0.40f, 0.40f);
            CGFloat tiltY = ClampF((CGFloat)(-accel.y) * 0.30f, -0.30f, 0.30f);
            __block DeskCompanionViewController *blockSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!blockSelf) return;
                if (!blockSelf->_isInterpolating && !blockSelf->_isPanning && !blockSelf->_isBlinking && (!blockSelf->_reactionTimer || ![blockSelf->_reactionTimer isValid])) {
                    ProceduralEyeConfig leftCfg = blockSelf->_leftTargetExpressionConfig;
                    ProceduralEyeConfig rightCfg = blockSelf->_rightTargetExpressionConfig;
                    leftCfg.centerX += tiltX * 8.0f;
                    leftCfg.centerY += tiltY * 6.0f;
                    rightCfg.centerX += tiltX * 8.0f;
                    rightCfg.centerY += tiltY * 6.0f;
                    leftCfg.hotSpotCenterX = tiltX;
                    leftCfg.hotSpotCenterY = tiltY;
                    rightCfg.hotSpotCenterX = tiltX;
                    rightCfg.hotSpotCenterY = tiltY;
                    blockSelf->_leftCurrentConfig = leftCfg;
                    blockSelf->_rightCurrentConfig = rightCfg;
                    [blockSelf->_leftEye applyConfig:blockSelf->_leftCurrentConfig];
                    [blockSelf->_rightEye applyConfig:blockSelf->_rightCurrentConfig];
                }
            });
        }
    }
}

// Speaker Output: Play audio file with live waveform visualizer metering
- (BOOL)playAudioFilePath:(NSString *)path {
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return NO;
    }

    if (_audioPlayer) {
        if ([_audioPlayer isPlaying]) [_audioPlayer stop];
        _audioPlayer.delegate = nil;
        [_audioPlayer release];
        _audioPlayer = nil;
    }
    if (_currentAudioPath && ![_currentAudioPath isEqualToString:path]) {
        [self cleanupCurrentTTSFile];
    }
    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }

    [self stopWakeListener];

    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setActive:NO error:nil];
    NSError *sessionErr = nil;
    BOOL catOk = [session setCategory:AVAudioSessionCategoryPlayback
                          withOptions:AVAudioSessionCategoryOptionMixWithOthers
                                error:&sessionErr];
    if (!catOk) {
        NSLog(@"[TTS] Playback+Mix setup failed (err=%@); retrying plain Playback", sessionErr);
        sessionErr = nil;
        if (![session setCategory:AVAudioSessionCategoryPlayback error:&sessionErr]) {
            NSLog(@"[TTS] Playback setup failed: %@", sessionErr);
            [self scheduleWakeListenerRestart:0.8];
            return NO;
        }
    }
    NSError *actErr = nil;
    if (![session setActive:YES error:&actErr]) {
        NSLog(@"[TTS] AudioSession setActive failed: %@", actErr);
        [self scheduleWakeListenerRestart:0.8];
        return NO;
    }

    NSError *audioErr = nil;
    NSURL *url = [NSURL fileURLWithPath:path];
    _audioPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&audioErr];
    if (audioErr || !_audioPlayer) {
        NSLog(@"[TTS] AVAudioPlayer init failed for %@: %@", [path lastPathComponent], audioErr);
        if (_audioPlayer) {
            [_audioPlayer release];
            _audioPlayer = nil;
        }
        [self scheduleWakeListenerRestart:0.8];
        return NO;
    }

    _audioPlayer.delegate = self;
    _audioPlayer.volume = 1.0f;
    _audioPlayer.meteringEnabled = YES;
    [_audioPlayer prepareToPlay];
    BOOL started = [_audioPlayer play];
    NSLog(@"[TTS] play %@ started=%d duration=%.2fs", [path lastPathComponent], started, _audioPlayer.duration);
    if (started) {
        [_currentAudioPath release];
        _currentAudioPath = [path copy];
        [self setSpeaking:YES];
        [self setStatusTitle:@"Speaking" subtitle:(_edgeLastSpeech ? _edgeLastSpeech : @"")];

        _micMeterTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
                                                          target:self
                                                        selector:@selector(updateAudioMeters:)
                                                        userInfo:nil
                                                         repeats:YES];
    } else {
        _audioPlayer.delegate = nil;
        [_audioPlayer release];
        _audioPlayer = nil;
        [self scheduleWakeListenerRestart:0.8];
    }
    return started;
}

- (void)cleanupCurrentTTSFile {
    if (_currentAudioPath) {
        if ([_currentAudioPath hasPrefix:@"/tmp/tars_edge_tts_"]) {
            [[NSFileManager defaultManager] removeItemAtPath:_currentAudioPath error:nil];
        }
        [_currentAudioPath release];
        _currentAudioPath = nil;
    }
}

#pragma mark - AVAudioPlayerDelegate

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (_audioPlayer != player) {
        return;
    }
    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    [self setSpeaking:NO];
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    _suppressWakeUntil = CACurrentMediaTime() + 0.6;
    if (flag && _pendingExpectReply) {
        _pendingExpectReply = NO;
        _conversationState = PAConvStateAwaitingUserReply;
        _awaitingReplyUntil = CACurrentMediaTime() + 25.0;
        if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
        [self setExpression:@"awaiting_reply" duration:0.22];
        [self setStatusTitle:@"Awaiting reply" subtitle:@"Listening for follow-up"];
    } else {
        _pendingExpectReply = NO;
        _conversationState = PAConvStateIdleWakeListening;
        _awaitingReplyUntil = 0.0;
        if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
        [self setStatusTitle:@"STANDBY" subtitle:@""];
    }
    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }
    if ([self currentConvState] != PAConvStateAwaitingUserReply) {
        _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
    }
    if (_audioPlayer == player) {
        _audioPlayer.delegate = nil;
        [_audioPlayer release];
        _audioPlayer = nil;
    }
    [self cleanupCurrentTTSFile];
    [self scheduleWakeListenerRestart:0.8];
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    [self setSpeaking:NO];
    _pendingExpectReply = NO;
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    _suppressWakeUntil = CACurrentMediaTime() + 0.6;
    _conversationState = PAConvStateIdleWakeListening;
    _awaitingReplyUntil = 0.0;
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    [self setStatusTitle:@"Online" subtitle:@""];
    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }
    if ([self currentConvState] != PAConvStateAwaitingUserReply) {
        _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
    }
    if (_audioPlayer == player) {
        _audioPlayer.delegate = nil;
        [_audioPlayer release];
        _audioPlayer = nil;
    }
    [self cleanupCurrentTTSFile];
    [self scheduleWakeListenerRestart:0.8];
}

// Real-Time Audio Level Metering (Microphone Recording and Speaker Playback)
- (void)updateAudioMeters:(NSTimer *)timer {
    float power = -60.0f;
    if (_audioPlayer && [_audioPlayer isPlaying]) {
        [_audioPlayer updateMeters];
        power = [_audioPlayer averagePowerForChannel:0];
    } else if (_audioRecorder && [_audioRecorder isRecording]) {
        [_audioRecorder updateMeters];
        power = [_audioRecorder averagePowerForChannel:0];
        if (_vadAutoStopEnabled) {
            NSTimeInterval now = CACurrentMediaTime();
            if (power > -38.0f) {
                _vadSpeechDetected = YES;
                _vadLastSpeechTime = now;
            } else if (_vadSpeechDetected && (now - _vadLastSpeechTime) >= 1.5 && (now - _vadStartTime) >= 0.8) {
                _vadAutoStopEnabled = NO;
                [_audioRecorder stop];
            } else if (!_vadSpeechDetected && (now - _vadStartTime) >= 6.0) {
                _vadAutoStopEnabled = NO;
                [_audioRecorder stop];
            }
        }
    } else {
        if (_micMeterTimer) {
            [_micMeterTimer invalidate];
            _micMeterTimer = nil;
        }
        return;
    }

    float norm = ClampF((power + 50.0f) / 45.0f, 0.12f, 1.0f);
    [self updateWaveformWithNormalizedLevel:norm];
}

// Pixel-Exact Retina Screen Capture
- (void)captureScreenToPath:(NSString *)path completion:(void (^)(NSString *path, NSUInteger size, NSError *err))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        UIWindow *win = self.view.window ? self.view.window : [UIApplication sharedApplication].keyWindow;
        UIImage *img = nil;
        if (win) {
            UIGraphicsBeginImageContextWithOptions(win.bounds.size, YES, 2.0);
            [win.layer renderInContext:UIGraphicsGetCurrentContext()];
            img = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        } else {
            UIGraphicsBeginImageContextWithOptions(self.view.bounds.size, YES, 2.0);
            [self.view.layer renderInContext:UIGraphicsGetCurrentContext()];
            img = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }

        if (!img) {
            [pool drain];
            if (completion) completion(nil, 0, [NSError errorWithDomain:@"DeskCompanionScreen" code:-1 userInfo:nil]);
            return;
        }

        NSData *pngData = UIImagePNGRepresentation(img);
        BOOL written = [pngData writeToFile:path atomically:YES];
        NSUInteger len = [pngData length];
        [pool drain];

        if (written) {
            if (completion) completion(path, len, nil);
        } else {
            if (completion) completion(nil, 0, [NSError errorWithDomain:@"DeskCompanionScreen" code:-2 userInfo:nil]);
        }
    });
}

#pragma mark - Step 2: Deterministic Local Behaviour Engine

- (void)emitEdgeEvent:(NSString *)eventName requestQuip:(BOOL)requestQuip {
    if (!eventName || !_edgeClient || !_edgeClient.isConnected) return;
    NSDateComponents *comps = [[NSCalendar currentCalendar] components:NSHourCalendarUnit fromDate:[NSDate date]];
    NSMutableDictionary *payload = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @"event", @"type",
        eventName, @"event",
        @(comps ? [comps hour] : 12), @"local_hour",
        nil];
    if (requestQuip) {
        NSTimeInterval now = CACurrentMediaTime();
        if (_lastEdgeQuipTime == 0.0 || (now - _lastEdgeQuipTime) >= 60.0) {
            _lastEdgeQuipTime = now;
            [payload setObject:@(YES) forKey:@"request_quip"];
        }
    }
    [_edgeClient sendJSON:payload];
}

- (void)emitEdgeEvent:(NSString *)eventName {
    [self emitEdgeEvent:eventName requestQuip:NO];
}

- (NSDictionary *)getBehaviourStatus {
    BOOL isSulking = (CACurrentMediaTime() < _sulkingUntil);
    return @{
        @"local_annoyance": @(_localAnnoyance),
        @"local_curiosity": @(_localCuriosity),
        @"recent_shakes": @(_recentShakeCount),
        @"recent_obstructions": @(_recentObstructionCount),
        @"ignore_streak": @(_ignoreStreak),
        @"is_sulking": @(isSulking)
    };
}

- (void)handleBehaviourShakeWithMagnitude:(double)mag {
    NSTimeInterval now = CACurrentMediaTime();
    if (_lastShakeEpisodeTime == 0.0 || (now - _lastShakeEpisodeTime) > 45.0) {
        _recentShakeCount = 1;
    } else {
        _recentShakeCount++;
    }
    _lastShakeEpisodeTime = now;
    _localAnnoyance = fminf(100.0f, _localAnnoyance + 22.0f);
    _pendingProactiveResponse = NO;

    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"beep"];

    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }

    if (_recentShakeCount >= 3 || _localAnnoyance >= 65.0f) {
        _sulkingUntil = now + 15.0;
        [self setExpression:@"angry" duration:0.16];
        [self setStatusTitle:@"MOTION JOLT //" subtitle:@"Seriously. Stop."];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
        });
    } else if (_recentShakeCount == 2 || _localAnnoyance >= 40.0f) {
        [self setExpression:@"skeptic" duration:0.16];
        [self setStatusTitle:@"MOTION JOLT //" subtitle:@"Could you not?"];
    } else {
        [self setExpression:@"confused" duration:0.15];
        [self setStatusTitle:@"MOTION JOLT //" subtitle:[NSString stringWithFormat:@"Shake detected (%.1fg)", mag]];
    }

    if (!_reducedMotion) {
        CAKeyframeAnimation *wobble = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
        wobble.values = @[ @(0.0f), @(-0.10f), @(0.10f), @(-0.06f), @(0.04f), @(0.0f) ];
        wobble.duration = 0.35;
        wobble.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_eyeContainer.layer addAnimation:wobble forKey:@"dizzyWobble"];
    }

    _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:2.2 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
    [self emitEdgeEvent:@"shake" requestQuip:(_recentShakeCount >= 3)];
}

- (void)handleBehaviourObstruction {
    NSTimeInterval now = CACurrentMediaTime();
    if (_lastObstructionEpisodeTime == 0.0 || (now - _lastObstructionEpisodeTime) > 60.0) {
        _recentObstructionCount = 1;
    } else {
        _recentObstructionCount++;
    }
    _lastObstructionEpisodeTime = now;
    _localAnnoyance = fminf(100.0f, _localAnnoyance + 18.0f);
    _pendingProactiveResponse = NO;

    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"beep"];

    if (_recentObstructionCount >= 2 || _localAnnoyance >= 50.0f) {
        _sulkingUntil = now + 12.0;
        [self setExpression:@"angry" duration:0.20];
        [self setStatusTitle:@"OPTICAL OBSTRUCTION //" subtitle:@"Really? Again?"];
    } else {
        [self setExpression:@"annoyed" duration:0.22];
        [self setStatusTitle:@"OPTICAL OBSTRUCTION //" subtitle:@"Switching to rear 8MP sensor"];
    }

    [self emitEdgeEvent:@"obstruction" requestQuip:(_recentObstructionCount >= 2)];
}

- (void)handleBehaviourMicBlow {
    NSTimeInterval now = CACurrentMediaTime();
    if (_lastBlowEpisodeTime == 0.0 || (now - _lastBlowEpisodeTime) > 60.0) {
        _recentBlowCount = 1;
    } else {
        _recentBlowCount++;
    }
    _lastBlowEpisodeTime = now;
    _localAnnoyance = fminf(100.0f, _localAnnoyance + 22.0f);
    _pendingProactiveResponse = NO;

    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"beep"];

    if (_recentBlowCount >= 2 || _localAnnoyance >= 40.0f) {
        _sulkingUntil = now + 10.0;
        [self setExpression:@"angry" duration:0.18];
        [self setStatusTitle:@"MIC TURBULENCE //" subtitle:@"Stop blowing in my mic"];
    } else {
        [self setExpression:@"surprised" duration:0.18];
        [self setStatusTitle:@"MIC TURBULENCE //" subtitle:@"Did you just blow on me?"];
    }

    [self emitEdgeEvent:@"mic_blow" requestQuip:YES];
}

- (void)handleBehaviourTapGlee {
    _localAnnoyance = fmaxf(0.0f, _localAnnoyance - 12.0f);
    _sulkingUntil = 0.0;
    _ignoreStreak = 0;
    _pendingProactiveResponse = NO;

    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"chirp"];
    [self emitEdgeEvent:@"tap_glee"];
}

- (void)triggerProactiveCuriosityGlance {
    NSTimeInterval now = CACurrentMediaTime();
    if (_powerState != MonolithPowerStateActive || !_isForegroundActive || now < _sulkingUntil ||
        _isPanning || _isSpeaking || (_reactionTimer && [_reactionTimer isValid])) {
        return;
    }
    _lastProactiveGlanceTime = now;
    _pendingProactiveResponse = YES;

    [self setExpression:@"skeptic" duration:0.24];
    if (!_reducedMotion) {
        CGFloat gx = (arc4random_uniform(2) == 0) ? -0.55f : 0.55f;
        [self lookAtX:gx y:-0.15f duration:0.28];
    }
    _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.4 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
}

- (void)behaviourTick:(NSTimer *)timer {
    _localAnnoyance = fmaxf(0.0f, _localAnnoyance - 2.0f);

    if (_powerState != MonolithPowerStateActive || !_isForegroundActive) {
        return;
    }
    NSTimeInterval now = CACurrentMediaTime();
    if (now < _sulkingUntil) {
        return;
    }
    if ((!_reactionTimer || ![_reactionTimer isValid]) &&
        ([_currentExpression isEqualToString:@"annoyed"] ||
         [_currentExpression isEqualToString:@"angry"] ||
         [_currentExpression isEqualToString:@"skeptic"])) {
        [self revertToNeutral];
    }

    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    BOOL replyTimedOut = (_conversationState == PAConvStateAwaitingUserReply && now > _awaitingReplyUntil);
    if (replyTimedOut) {
        _conversationState = PAConvStateConversationTimeout;
        _awaitingReplyUntil = 0.0;
    }
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    if (replyTimedOut) {
        _pendingExpectReply = NO;
        if (_edgeClient && _edgeClient.isConnected) {
            [_edgeClient sendJSON:@{ @"type": @"conversation_timeout" }];
        }
        BOOL convLocked2 = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
        _conversationState = PAConvStateIdleWakeListening;
        if (convLocked2) pthread_mutex_unlock(&_convTimingMutex);
        if (_powerState == MonolithPowerStateActive && [_currentExpression isEqualToString:@"awaiting_reply"]) {
            [self setExpression:@"neutral" duration:0.22];
        }
        if (!_hasCriticalBatteryWarning && !_hasConnectionError) {
            [self setStatusTitle:@"STANDBY" subtitle:@""];
        }
        [self setWakeListeningVisualState:NO levelDB:-60.0f];
    }

    if (_pendingProactiveResponse && (now - _lastProactiveGlanceTime) >= 18.0) {
        _pendingProactiveResponse = NO;
        _ignoreStreak++;
        if (_ignoreStreak % 2 == 0) {
            [self emitEdgeEvent:@"ignored_prompt" requestQuip:YES];
        }
    }

    if (_lastSpontaneousRoastTime == 0.0) {
        _lastSpontaneousRoastTime = now;
    }
    if (_edgeClient && _edgeClient.isConnected &&
        [self currentConvState] == PAConvStateIdleWakeListening &&
        !_isSpeaking && !_wakeSpeechActive && !_wakeUtteranceInFlight && !_isRecording &&
        (now - _lastActivityTime) >= 120.0 && (now - _lastSpontaneousRoastTime) >= 5400.0 &&
        (now - _lastEdgeQuipTime) >= 1800.0) {
        _lastSpontaneousRoastTime = now;
        [self emitEdgeEvent:@"spontaneous_roast" requestQuip:YES];
    }

    // Critical alert guard: only fire on genuine critical battery (<=10% unplugged), never routine status.
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    float batt = [UIDevice currentDevice].batteryLevel;
    UIDeviceBatteryState bState = [UIDevice currentDevice].batteryState;
    if (batt >= 0.0f && batt <= 0.10f && bState == UIDeviceBatteryStateUnplugged) {
        BOOL wasWarning = _hasCriticalBatteryWarning;
        _hasCriticalBatteryWarning = YES;
        BOOL sameAlert = (_lastCriticalAlertType && [_lastCriticalAlertType isEqualToString:@"low_battery"]);
        if (!wasWarning || !sameAlert || (now - _lastCriticalAlertTime) >= 1800.0) {
            _lastCriticalAlertTime = now;
            [_lastCriticalAlertType release];
            _lastCriticalAlertType = [@"low_battery" copy];
            [self setStatusTitle:@"Low battery" subtitle:@"Connect dock power."];
            [self setExpression:@"error" duration:0.3];
        } else {
            [self updateHudVisibilityAnimated:YES];
        }
    } else if (_hasCriticalBatteryWarning && (bState != UIDeviceBatteryStateUnplugged || batt > 0.10f)) {
        _hasCriticalBatteryWarning = NO;
        [self updateHudVisibilityAnimated:YES];
    }

    NSTimeInterval cooldown = 45.0 + (NSTimeInterval)MIN(_ignoreStreak, (NSUInteger)6) * 30.0;
    if ([self currentConvState] == PAConvStateIdleWakeListening &&
        (now - _lastProactiveGlanceTime) >= cooldown && (now - _lastActivityTime) >= 20.0) {
        [self triggerProactiveCuriosityGlance];
    }
}

- (BOOL)triggerBehaviourEventNamed:(NSString *)eventName {
    if (![eventName isKindOfClass:[NSString class]]) return NO;
    NSString *ev = [eventName lowercaseString];
    if ([ev isEqualToString:@"shake"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        [self handleBehaviourShakeWithMagnitude:2.4];
        return YES;
    }
    if ([ev isEqualToString:@"obstruction"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        [self handleBehaviourObstruction];
        return YES;
    }
    if ([ev isEqualToString:@"tap_glee"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        [self handleBehaviourTapGlee];
        [self setExpression:@"glee"];
        if (_reactionTimer) { [_reactionTimer invalidate]; _reactionTimer = nil; }
        _reactionTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(revertToNeutral) userInfo:nil repeats:NO];
        return YES;
    }
    if ([ev isEqualToString:@"proactive_glance"]) {
        [self triggerProactiveCuriosityGlance];
        return YES;
    }
    if ([ev isEqualToString:@"absence_return"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        [self emitEdgeEvent:@"absence_return" requestQuip:YES];
        return YES;
    }
    if ([ev isEqualToString:@"mic_blow"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        [self handleBehaviourMicBlow];
        return YES;
    }
    if ([ev isEqualToString:@"spontaneous_roast"]) {
        [self registerUserActivityWithReason:@"remote_command"];
        _lastSpontaneousRoastTime = CACurrentMediaTime();
        [self emitEdgeEvent:@"spontaneous_roast" requestQuip:YES];
        return YES;
    }
    if ([ev isEqualToString:@"ignored_prompt"]) {
        _ignoreStreak++;
        [self emitEdgeEvent:@"ignored_prompt" requestQuip:YES];
        return YES;
    }
    return NO;
}

#pragma mark - Untethered Cloudflare Edge WebSocket Integration

- (void)connectEdgeURL:(NSString *)urlString token:(NSString *)token {
    _edgeSessionGen++;
    _edgeTtsSeq++;
    _asyncPrepGen++;
    PATurnResponseGateOnReconnect(&_turnResponseGate, (uint32_t)_edgeSessionGen);
    if (!_edgeClient) {
        _edgeClient = [[PAEdgeWebSocketClient alloc] init];
        _edgeClient.delegate = self;
    }
    NSString *resolvedToken = ([token isKindOfClass:[NSString class]] && [token length] > 0) ? token : nil;
    [_edgeClient connectToURL:urlString token:resolvedToken];
}

- (void)disconnectEdge {
    _edgeSessionGen++;
    _edgeTtsSeq++;
    _asyncPrepGen++;
    PATurnResponseGateOnReconnect(&_turnResponseGate, (uint32_t)_edgeSessionGen);
    if (_edgeClient) {
        [_edgeClient disconnect];
    }
}

- (NSDictionary *)getEdgeStatus {
    NSDictionary *snap = _edgeClient ? [_edgeClient statusSnapshot] : nil;
    NSDictionary *persCopy = nil;
    NSDictionary *moodCopy = nil;
    NSDictionary *prefCopy = nil;
    NSTimeInterval syncedAt = 0.0;
    @synchronized(self) {
        persCopy = _cachedPersonality ? [[_cachedPersonality copy] autorelease] : @{};
        moodCopy = _cachedMood ? [[_cachedMood copy] autorelease] : @{};
        prefCopy = _cachedPreferences ? [[_cachedPreferences copy] autorelease] : @{};
        syncedAt = _identitySyncedAt;
    }
    return @{
        @"connected": (snap ? [snap objectForKey:@"connected"] : @(NO)),
        @"endpoint": (snap ? [snap objectForKey:@"endpoint"] : @""),
        @"last_provider": (_edgeLastProvider ? [[_edgeLastProvider copy] autorelease] : @""),
        @"last_speech": (_edgeLastSpeech ? [[_edgeLastSpeech copy] autorelease] : @""),
        @"last_error": (snap ? [snap objectForKey:@"last_error"] : @""),
        @"identity_cached": @([persCopy count] > 0),
        @"personality": persCopy,
        @"mood": moodCopy,
        @"preferences": prefCopy,
        @"identity_synced_at": @(syncedAt),
        @"behaviour": [self getBehaviourStatus]
    };
}

- (void)updateCachedIdentityFromPayload:(NSDictionary *)payload {
    if (![payload isKindOfClass:[NSDictionary class]]) return;
    id pers = [payload objectForKey:@"personality"];
    id mood = [payload objectForKey:@"mood"];
    id prefs = [payload objectForKey:@"preferences"];
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];

    @synchronized(self) {
        BOOL changed = NO;
        if ([pers isKindOfClass:[NSDictionary class]]) {
            [_cachedPersonality release];
            _cachedPersonality = [pers copy];
            changed = YES;
        }
        if ([mood isKindOfClass:[NSDictionary class]]) {
            [_cachedMood release];
            _cachedMood = [mood copy];
            changed = YES;
        }
        if ([prefs isKindOfClass:[NSDictionary class]]) {
            [_cachedPreferences release];
            _cachedPreferences = [prefs copy];
            changed = YES;
        }
        if (!changed) return;

        _identitySyncedAt = [[NSDate date] timeIntervalSince1970];
        if (_cachedPersonality) [snapshot setObject:_cachedPersonality forKey:@"personality"];
        if (_cachedMood) [snapshot setObject:_cachedMood forKey:@"mood"];
        if (_cachedPreferences) [snapshot setObject:_cachedPreferences forKey:@"preferences"];
        [snapshot setObject:@(_identitySyncedAt) forKey:@"synced_at"];
    }

    NSDictionary *snapshotCopy = [snapshot copy];
    static dispatch_queue_t s_identityWriteQueue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_identityWriteQueue = dispatch_queue_create("com.physicalagent.identity.write", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(s_identityWriteQueue, ^{
        @autoreleasepool {
            BOOL ok = [snapshotCopy writeToFile:@"/var/mobile/Library/Preferences/com.physicalagent.identity.plist" atomically:YES];
            if (!ok) {
                NSLog(@"[IdentityCache] Failed to write identity snapshot plist");
            }
            [snapshotCopy release];
        }
    });

    float annoy = 0.0f;
    float warm = 50.0f;
    NSInteger humorPct = 75;
    NSString *voiceSpk = @"draco";
    BOOL hasMood = NO;
    @synchronized(self) {
        if ([_cachedMood isKindOfClass:[NSDictionary class]]) {
            hasMood = YES;
            id annoyObj = [_cachedMood objectForKey:@"annoyance"];
            id warmObj = [_cachedMood objectForKey:@"warmth"];
            annoy = [annoyObj respondsToSelector:@selector(floatValue)] ? [annoyObj floatValue] : 0.0f;
            warm = [warmObj respondsToSelector:@selector(floatValue)] ? [warmObj floatValue] : 50.0f;
        }
        id hObj = [_cachedPersonality objectForKey:@"humor_percent"];
        if ([hObj respondsToSelector:@selector(integerValue)]) humorPct = [hObj integerValue];
        id vObj = [_cachedPreferences objectForKey:@"voice_speaker"];
        if ([vObj isKindOfClass:[NSString class]] && [vObj length] > 0) voiceSpk = vObj;
    }
    NSString *badgeState = (hasMood && annoy >= 60.0f) ? @"ANNOYED" : ((hasMood && warm >= 70.0f) ? @"WARM" : [NSString stringWithFormat:@"H%ld", (long)humorPct]);
    NSString *badgeText = [NSString stringWithFormat:@"%@ | %@", badgeState, [voiceSpk uppercaseString]];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_hudMetaLabel) {
            self->_hudMetaLabel.text = badgeText;
        }
        if (!hasMood || !self->_statusDot || self->_powerState != MonolithPowerStateActive) return;
        if (annoy >= 60.0f) {
            self->_statusDot.backgroundColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.15 alpha:1.0];
        } else if (warm >= 70.0f) {
            self->_statusDot.backgroundColor = [UIColor colorWithRed:0.18 green:0.95 blue:0.68 alpha:1.0];
        } else {
            self->_statusDot.backgroundColor = [UIColor colorWithRed:0.12 green:0.86 blue:0.98 alpha:1.0];
        }
    });
}

- (BOOL)sendEdgeTurnText:(NSString *)text withVision:(BOOL)withVision camera:(NSString *)camera {
    if (!_edgeClient || !_edgeClient.isConnected) return NO;
    [self setExpression:@"thinking"];

    if (!withVision) {
        ++_asyncPrepGen;
        NSString *turnId = [NSString stringWithFormat:@"ios-%@-%lu-%lu",
                            (_launchTurnPrefix ? _launchTurnPrefix : @"0"),
                            (unsigned long)_edgeSessionGen,
                            (unsigned long)(++_turnCounter)];
        NSMutableDictionary *payload = [NSMutableDictionary dictionary];
        [payload setObject:@"turn" forKey:@"type"];
        [payload setObject:turnId forKey:@"turn_id"];
        [payload setObject:@(YES) forKey:@"include_tts"];
        if (text) [payload setObject:text forKey:@"text"];
        if ([_edgeClient sendJSON:payload]) {
            _edgeTtsSeq++;
            PATurnResponseGateOnTurnStart(&_turnResponseGate, (uint32_t)_edgeSessionGen, [turnId UTF8String]);
            return YES;
        }
        return NO;
    }

    NSString *cam = ([camera isKindOfClass:[NSString class]] && [camera isEqualToString:@"back"]) ? @"back" : @"front";
    NSUInteger targetGen = _edgeSessionGen;
    NSUInteger prepGen = ++_asyncPrepGen;
    PAEdgeWebSocketClient *targetClient = _edgeClient;
    NSString *textCopy = [[text copy] autorelease];

    [self takeSnapshot:cam completion:^(NSString *path, NSUInteger size, NSError *err) {
        if (targetGen != self->_edgeSessionGen || prepGen != self->_asyncPrepGen || targetClient != self->_edgeClient || !targetClient.isConnected) {
            NSLog(@"[EdgeWS] Dropping vision payload for stale or superseded turn");
            return;
        }
        if (!path || err) {
            NSLog(@"[EdgeWS] Vision snapshot failed: %@", err ? [err localizedDescription] : @"missing_path");
            if (self->_statusSubtitleLabel) {
                [self setStatusTitle:nil subtitle:@"Camera capture failed"];
            }
            [self setExpression:@"neutral"];
            return;
        }

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSData *imgData = [NSData dataWithContentsOfFile:path];
            if (!imgData || [imgData length] == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient) return;
                    if (self->_statusSubtitleLabel) {
                    [self setStatusTitle:nil subtitle:@"Camera image read failed"];
                    }
                    [self setExpression:@"neutral"];
                });
                return;
            }
            NSString *b64 = [targetClient base64EncodeData:imgData];
            if (!b64 || [b64 length] == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient) return;
                    [self setExpression:@"neutral"];
                });
                return;
            }
            NSMutableDictionary *payload = [NSMutableDictionary dictionary];
            [payload setObject:@"turn" forKey:@"type"];
            [payload setObject:@(YES) forKey:@"include_tts"];
            if (textCopy) [payload setObject:textCopy forKey:@"text"];
            NSString *key = [cam isEqualToString:@"back"] ? @"back_image_b64" : @"front_image_b64";
            [payload setObject:b64 forKey:key];

            dispatch_async(dispatch_get_main_queue(), ^{
                if (targetGen == self->_edgeSessionGen && prepGen == self->_asyncPrepGen && targetClient == self->_edgeClient && targetClient.isConnected) {
                    NSString *turnId = [NSString stringWithFormat:@"ios-%@-%lu-%lu",
                                        (self->_launchTurnPrefix ? self->_launchTurnPrefix : @"0"),
                                        (unsigned long)targetGen,
                                        (unsigned long)(++self->_turnCounter)];
                    [payload setObject:turnId forKey:@"turn_id"];
                    if ([targetClient sendJSON:payload]) {
                        PATurnResponseGateOnTurnStart(&self->_turnResponseGate, (uint32_t)targetGen, [turnId UTF8String]);
                    }
                }
            });
        });
    }];
    return YES;
}

- (BOOL)startEdgeVoiceTurnWithDuration:(NSTimeInterval)duration withVision:(BOOL)withVision {
    if (!_edgeClient || !_edgeClient.isConnected) return NO;

    BOOL useVAD = (duration <= 0.0);
    NSTimeInterval clamped = useVAD ? 30.0 : ((duration >= 1.0 && duration <= 30.0) ? duration : 5.0);
    NSUInteger targetGen = _edgeSessionGen;
    NSUInteger prepGen = ++_asyncPrepGen;
    PAEdgeWebSocketClient *targetClient = _edgeClient;
    NSString *cam = ([_activeCamera isEqualToString:@"back"]) ? @"back" : @"front";

    [self registerUserActivityWithReason:@"edge_voice_turn"];
    [self setExpression:@"listening"];
    NSString *sub = useVAD
        ? (withVision ? @"Listening with vision (tap to send)" : @"Listening (tap to send)")
        : (withVision ? @"Recording voice + vision" : @"Recording voice");
    [self setStatusTitle:@"Listening" subtitle:sub];

    void (^dispatchVoicePayload)(NSString *, NSString *) = ^(NSString *audioPath, NSString *imagePath) {
        [self setExpression:@"thinking"];
        [self setStatusTitle:@"Thinking" subtitle:(imagePath ? @"Processing voice + vision" : @"Processing voice")];

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSData *audioData = [NSData dataWithContentsOfFile:audioPath];
            if (!audioData || [audioData length] == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient) return;
                    if (self->_statusSubtitleLabel) {
                    [self setStatusTitle:nil subtitle:@"Voice file read failed"];
                    }
                    [self setExpression:@"neutral"];
                });
                return;
            }
            NSString *b64 = [targetClient base64EncodeData:audioData];
            if (!b64 || [b64 length] == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient) return;
                    [self setExpression:@"neutral"];
                });
                return;
            }
            NSMutableDictionary *payload = [NSMutableDictionary dictionary];
            [payload setObject:@"turn" forKey:@"type"];
            [payload setObject:b64 forKey:@"audio_b64"];
            [payload setObject:@(YES) forKey:@"include_tts"];
            [payload setObject:@(YES) forKey:@"supports_camera_capture"];

            if (imagePath) {
                NSData *imgData = [NSData dataWithContentsOfFile:imagePath];
                if (imgData && [imgData length] > 0) {
                    NSString *imgB64 = [targetClient base64EncodeData:imgData];
                    if (imgB64 && [imgB64 length] > 0) {
                        NSString *key = [cam isEqualToString:@"back"] ? @"back_image_b64" : @"front_image_b64";
                        [payload setObject:imgB64 forKey:key];
                    }
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (targetGen == self->_edgeSessionGen && prepGen == self->_asyncPrepGen && targetClient == self->_edgeClient && targetClient.isConnected) {
                    NSString *turnId = [NSString stringWithFormat:@"ios-%@-%lu-%lu",
                                        (self->_launchTurnPrefix ? self->_launchTurnPrefix : @"0"),
                                        (unsigned long)targetGen,
                                        (unsigned long)(++self->_turnCounter)];
                    [payload setObject:turnId forKey:@"turn_id"];
                    if ([targetClient sendJSON:payload]) {
                        PATurnResponseGateOnTurnStart(&self->_turnResponseGate, (uint32_t)targetGen, [turnId UTF8String]);
                    }
                }
            });
        });
    };

    [self recordAudioWithMaxDuration:clamped vadAutoStop:useVAD completion:^(NSString *path, NSUInteger size, NSError *err) {
        if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient || !targetClient.isConnected) {
            NSLog(@"[EdgeWS] Dropping voice payload for stale session");
            return;
        }
        if (err || !path || size == 0) {
            NSLog(@"[EdgeWS] Voice recording failed: %@", err ? [err localizedDescription] : @"empty_recording");
            if (self->_statusSubtitleLabel) {
                [self setStatusTitle:nil subtitle:@"Voice capture failed"];
            }
            [self setExpression:@"neutral"];
            return;
        }

        if (!withVision) {
            dispatchVoicePayload(path, nil);
            return;
        }

        NSString *audioPathCopy = [[path copy] autorelease];
        [self takeSnapshot:cam completion:^(NSString *imgPath, NSUInteger imgSize, NSError *imgErr) {
            if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient || !targetClient.isConnected) {
                return;
            }
            NSString *validImg = (!imgErr && imgPath && imgSize > 0) ? imgPath : nil;
            dispatchVoicePayload(audioPathCopy, validImg);
        }];
    }];
    if (_isRecording) {
        [self setStatusTitle:@"LISTENING" subtitle:sub];
    }
    return YES;
}

- (BOOL)setEdgeVoiceSpeaker:(NSString *)speaker {
    if (![speaker isKindOfClass:[NSString class]] || [speaker length] == 0) return NO;
    if (!_edgeClient || !_edgeClient.isConnected) return NO;
    NSString *clean = [[speaker lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL ok = [_edgeClient sendJSON:@{ @"type": @"set_voice", @"speaker": clean }];
    if (ok) {
        [self setStatusTitle:@"VOICE ACCENT //" subtitle:[clean uppercaseString]];
    }
    return ok;
}

- (void)handleHudVoiceLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"tink"];
    NSArray *accents = @[ @"draco", @"hyperion", @"troy", @"angus" ];
    NSString *current = nil;
    @synchronized(self) {
        current = [_cachedPreferences objectForKey:@"voice_speaker"];
    }
    NSUInteger idx = current ? [accents indexOfObject:current] : NSNotFound;
    NSString *next = (idx == NSNotFound) ? [accents objectAtIndex:0] : [accents objectAtIndex:((idx + 1) % [accents count])];
    if (![self setEdgeVoiceSpeaker:next]) {
        [self setStatusTitle:@"OFFLINE" subtitle:@"Not connected to edge"];
    }
}

- (void)handleHudVoiceTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"tink"];
    if (_thoughtCard) {
        [UIView animateWithDuration:0.08 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self->_thoughtCard.transform = CGAffineTransformMakeScale(0.96f, 0.96f);
        } completion:^(BOOL finished) {
            [UIView animateWithDuration:0.10 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                self->_thoughtCard.transform = CGAffineTransformIdentity;
            } completion:nil];
        }];
    }
    if (_isRecording && _vadAutoStopEnabled && _audioRecorder && [_audioRecorder isRecording]) {
        _vadAutoStopEnabled = NO;
        [_audioRecorder stop];
        return;
    }
    if (![self startEdgeVoiceTurnWithDuration:0.0 withVision:NO]) {
        [self setStatusTitle:@"OFFLINE" subtitle:@"Not connected to edge"];
    }
}

- (void)handleTripleTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self playSoundNamed:@"tink"];
    if (_isRecording && _vadAutoStopEnabled && _audioRecorder && [_audioRecorder isRecording]) {
        _vadAutoStopEnabled = NO;
        [_audioRecorder stop];
        return;
    }
    if (![self startEdgeVoiceTurnWithDuration:0.0 withVision:NO]) {
        [self setStatusTitle:@"OFFLINE" subtitle:@"Not connected to edge"];
    }
}

#define kWakeSampleRate 16000
#define kWakeBufSamples 1600
#define kWakeNumQueueBufs 3
#define kWakeRingSamples 256000
#define kWakePreRollSamples 6400
#define kWakeMaxUtteranceSamples 240000
#define kWakeLongUtteranceSamples 40000
#define kWakeMinVoicedSamples 4800 // 300ms minimum voiced audio before cloud wake check
#define kWakeSilenceTimeoutShortSec 1.0
#define kWakeSilenceTimeoutLongSec 1.5
#define kWakeResponseTimeoutSec 20.0

// Delivered strictly on CFRunLoopGetMain() via AudioQueueNewInput(..., CFRunLoopGetMain(), ...).
static void WakeAudioInputCallback(void *inUserData,
                                   AudioQueueRef inAQ,
                                   AudioQueueBufferRef inBuffer,
                                   const AudioTimeStamp *inStartTime,
                                   UInt32 inNumPackets,
                                   const AudioStreamPacketDescription *inPacketDesc) {
    if (![NSThread isMainThread]) return;
    @autoreleasepool {
        DeskCompanionViewController *vc = (DeskCompanionViewController *)inUserData;
        if (!vc || vc != g_viewController || !inBuffer || inBuffer->mAudioDataByteSize == 0) {
            if (vc && vc == g_viewController && [vc wakeListeningActive] && inAQ && inBuffer) {
                AudioQueueEnqueueBuffer(inAQ, inBuffer, 0, NULL);
            }
            return;
        }
        NSUInteger sampleCount = (NSUInteger)(inBuffer->mAudioDataByteSize / sizeof(int16_t));
        if (sampleCount > 0) {
            [vc onWakeAudioSamples:(const int16_t *)inBuffer->mAudioData count:sampleCount];
        }
        if ([vc wakeListeningActive]) {
            AudioQueueEnqueueBuffer(inAQ, inBuffer, 0, NULL);
        }
    }
}

static NSData *NewWAVFromRing(const int16_t *ring,
                                NSUInteger ringCapacity,
                                NSUInteger startPos,
                                NSUInteger sampleCount) {
    if (!ring || ringCapacity == 0 || sampleCount == 0) return nil;
    uint32_t dataBytes = (uint32_t)(sampleCount * sizeof(int16_t));
    uint32_t riffChunkSize = 36 + dataBytes;
    uint32_t sampleRate = kWakeSampleRate;
    uint32_t byteRate = kWakeSampleRate * 2;
    uint16_t audioFormat = 1;
    uint16_t numChannels = 1;
    uint16_t blockAlign = 2;
    uint16_t bitsPerSample = 16;
    uint32_t subchunk1Size = 16;

    NSMutableData *wav = [[NSMutableData alloc] initWithCapacity:(44 + dataBytes)];
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&riffChunkSize length:4];
    [wav appendBytes:"WAVE" length:4];
    [wav appendBytes:"fmt " length:4];
    [wav appendBytes:&subchunk1Size length:4];
    [wav appendBytes:&audioFormat length:2];
    [wav appendBytes:&numChannels length:2];
    [wav appendBytes:&sampleRate length:4];
    [wav appendBytes:&byteRate length:4];
    [wav appendBytes:&blockAlign length:2];
    [wav appendBytes:&bitsPerSample length:2];
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataBytes length:4];

    NSUInteger firstChunk = MIN(sampleCount, ringCapacity - startPos);
    [wav appendBytes:&ring[startPos] length:(firstChunk * sizeof(int16_t))];
    if (firstChunk < sampleCount) {
        [wav appendBytes:&ring[0] length:((sampleCount - firstChunk) * sizeof(int16_t))];
    }
    return wav;
}

- (int)currentConvState {
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    int state = _conversationState;
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    return state;
}

- (void)resetConversationToIdleNotifyEdge:(BOOL)notifyEdge {
    _pendingExpectReply = NO;
    PATurnResponseGateOnExplicitEnd(&_turnResponseGate);
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    _conversationState = PAConvStateIdleWakeListening;
    _awaitingReplyUntil = 0.0;
    _wakeUtteranceWasAwaitingReply = NO;
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    if (notifyEdge && _edgeClient && _edgeClient.isConnected) {
        [_edgeClient sendJSON:@{ @"type": @"conversation_timeout" }];
    }
    void (^resetHud)(void) = ^{
        if (self->_powerState == MonolithPowerStateActive &&
            !self->_isSpeaking && !self->_isRecording &&
            !self->_wakeUtteranceInFlight && !self->_isWakeHearing) {
            if ([self->_currentExpression isEqualToString:@"awaiting_reply"]) {
                [self setExpression:@"neutral" duration:0.22];
            }
            if (!self->_hasCriticalBatteryWarning && !self->_hasConnectionError) {
                [self setStatusTitle:@"STANDBY" subtitle:@""];
            }
        }
        [self updateHudVisibilityAnimated:YES];
    };
    if ([NSThread isMainThread]) {
        resetHud();
    } else {
        DeskCompanionViewController *strongSelf = [self retain];
        dispatch_async(dispatch_get_main_queue(), ^{
            resetHud();
            [strongSelf release];
        });
    }
}

- (void)onWakeAudioSamples:(const int16_t *)samples count:(NSUInteger)count {
    if (count == 0 || !_wakeListeningActive || !_wakeRingBuffer || _wakeUtteranceInFlight) return;
    NSTimeInterval now = CACurrentMediaTime();
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    BOOL suppressed = (now < _suppressWakeUntil);
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    if (_isSpeaking || (_audioPlayer && [_audioPlayer isPlaying]) || suppressed) {
        return;
    }

    for (NSUInteger i = 0; i < count; i++) {
        _wakeRingBuffer[_wakeRingWritePos] = samples[i];
        _wakeRingWritePos = (_wakeRingWritePos + 1) % kWakeRingSamples;
        if (_wakeRingFilled < kWakeRingSamples) {
            _wakeRingFilled++;
        }
    }

    PAMicBlowMetrics metrics = PAMicBlowAnalyzeSamples(samples, (size_t)count);
    float dbfs = metrics.dbfs;
    PAMicBlowDecision blowDecision = PAMicBlowEvaluateBuffer(&_micBlowState, (uint32_t)_wakeGen, metrics, now);
    if (dbfs >= -16.0f) {
        NSLog(@"[Wake] High-SPL buffer: %.1f dBFS clip=%.2f zcr=%.2f streak=%u",
              dbfs, metrics.nearClipRatio, metrics.zcrRatio, (unsigned)_micBlowState.streak);
    }
    if (blowDecision.shouldClearRing) {
        if (_wakeSpeechActive) {
            _wakeSpeechActive = NO;
            _wakeSpeechSampleCount = 0;
            _wakePeakSpeechDB = -96.0f;
            PAWakeSpeechGateReset(&_wakeSpeechGateState);
            BOOL convLocked2 = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
            _conversationState = (now <= _awaitingReplyUntil) ? PAConvStateAwaitingUserReply : PAConvStateIdleWakeListening;
            _wakeUtteranceWasAwaitingReply = NO;
            if (convLocked2) pthread_mutex_unlock(&_convTimingMutex);
        }
        _wakeRingFilled = 0;
        _wakeRingWritePos = 0;
    }
    if (blowDecision.shouldTriggerEvent) {
        NSLog(@"[Wake] Mic blow detected (%.1f dBFS, clip=%.2f, zcr=%.2f)",
              dbfs, metrics.nearClipRatio, metrics.zcrRatio);
        DeskCompanionViewController *strongSelf = [self retain];
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf registerUserActivityWithReason:@"mic_blow"];
            [strongSelf setWakeListeningVisualState:NO levelDB:-60.0f];
            [strongSelf handleBehaviourMicBlow];
            [strongSelf release];
        });
    }
    if (blowDecision.suppressSpeech) {
        return;
    }

    float clampedFloorSample = fmaxf(-60.0f, fminf(-28.0f, dbfs));
    if (!_wakeSpeechActive && _wakeRingFilled <= (NSUInteger)(kWakeBufSamples * 3)) {
        _wakeNoiseFloorDB = (_wakeRingFilled <= count)
            ? clampedFloorSample
            : ((_wakeNoiseFloorDB * 0.5f) + (clampedFloorSample * 0.5f));
        return;
    }

    float onsetDB = fmaxf(-34.0f, _wakeNoiseFloorDB + 10.0f);
    float holdDB = fmaxf(-38.0f, fmaxf(_wakeNoiseFloorDB + 7.0f, _wakePeakSpeechDB - 14.0f));

    if (!_wakeSpeechActive) {
        if (dbfs >= onsetDB) {
            _wakeSpeechActive = YES;
            BOOL convLocked2 = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
            _wakeUtteranceWasAwaitingReply = (_conversationState == PAConvStateAwaitingUserReply && now <= _awaitingReplyUntil);
            _conversationState = PAConvStateUserSpeaking;
            if (convLocked2) pthread_mutex_unlock(&_convTimingMutex);
            _wakeLastVoiceTime = now;
            _wakePeakSpeechDB = dbfs;
            NSUInteger preRoll = MIN(_wakeRingFilled, MIN((NSUInteger)(kWakePreRollSamples + count), (NSUInteger)(kWakeRingSamples - 1)));
            _wakeTriggerRingPos = (_wakeRingWritePos + kWakeRingSamples - preRoll) % kWakeRingSamples;
            _wakeSpeechSampleCount = preRoll;
            PAWakeSpeechGateOnset(&_wakeSpeechGateState, metrics, (uint32_t)count);
            NSLog(@"[Wake] Speech onset detected (%.1f dBFS, floor %.1f dBFS)", dbfs, _wakeNoiseFloorDB);
            NSUInteger onsetGen = _wakeGen;
            DeskCompanionViewController *strongSelf = [self retain];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (strongSelf->_wakeGen == onsetGen &&
                    strongSelf->_wakeSpeechActive &&
                    !strongSelf->_wakeUtteranceInFlight) {
                    [strongSelf setWakeListeningVisualState:YES levelDB:dbfs];
                }
                [strongSelf release];
            });
        } else {
            _wakeNoiseFloorDB = (_wakeNoiseFloorDB * 0.92f) + (clampedFloorSample * 0.08f);
        }
        return;
    }

    _wakeSpeechSampleCount += count;
    PAWakeSpeechGateStepResult gateStep = PAWakeSpeechGateStep(&_wakeSpeechGateState, metrics, holdDB, (uint32_t)count);
    _wakePeakSpeechDB = _wakeSpeechGateState.peakDBFS;
    if (gateStep.isEnergyActive) {
        _wakeLastVoiceTime = now;
    }

    NSTimeInterval silenceHangover = (_wakeSpeechSampleCount >= kWakeLongUtteranceSamples)
        ? kWakeSilenceTimeoutLongSec
        : kWakeSilenceTimeoutShortSec;
    BOOL silenceElapsed = ((now - _wakeLastVoiceTime) >= silenceHangover);
    BOOL reachedMax = (_wakeSpeechSampleCount >= kWakeMaxUtteranceSamples);
    if (silenceElapsed || reachedMax) {
        const char *rejectReason = "unknown";
        BOOL acceptUtterance = PAWakeSpeechGateShouldAccept(&_wakeSpeechGateState,
                                                            (uint32_t)kWakeMinVoicedSamples,
                                                            kWakeMinConsecutiveSpeechBuffers,
                                                            &rejectReason);
        NSUInteger activeVoiceSamples = (NSUInteger)_wakeSpeechGateState.activeVoiceSamples;
        uint32_t maxStreak = _wakeSpeechGateState.maxConsecutiveSpeechBuffers;
        float peakDBFS = _wakeSpeechGateState.peakDBFS;
        NSUInteger captureSamples = MIN(_wakeSpeechSampleCount, _wakeRingFilled);
        captureSamples = MIN(captureSamples, (NSUInteger)kWakeRingSamples);
        _wakeSpeechActive = NO;
        _wakeSpeechSampleCount = 0;
        _wakePeakSpeechDB = -96.0f;
        PAWakeSpeechGateReset(&_wakeSpeechGateState);

        if (!acceptUtterance) {
            NSLog(@"[Wake] Dropped transient (energySamples=%lu maxStreak=%u peak=%.1f dBFS reason=%s)",
                  (unsigned long)activeVoiceSamples, (unsigned)maxStreak, peakDBFS, rejectReason);
            BOOL convLocked2 = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
            _conversationState = (_wakeUtteranceWasAwaitingReply && now <= _awaitingReplyUntil)
                ? PAConvStateAwaitingUserReply
                : PAConvStateIdleWakeListening;
            _wakeUtteranceWasAwaitingReply = NO;
            if (convLocked2) pthread_mutex_unlock(&_convTimingMutex);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setWakeListeningVisualState:NO levelDB:-60.0f];
            });
        } else {
            // WakeAudioInputCallback re-enqueues inBuffer unconditionally after this method returns.
            NSData *wavData = NewWAVFromRing(_wakeRingBuffer, kWakeRingSamples, _wakeTriggerRingPos, captureSamples);

            if (wavData && [wavData length] > 44) {
                _wakeUtteranceInFlight = YES;
                NSUInteger capturedGen = _wakeGen;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self handleCapturedWakeWAVData:wavData generation:capturedGen];
                    [wavData release];
                });
            } else if (wavData) {
                [wavData release];
            }
        }
    } else {
        int32_t dbfsBits = 0;
        memcpy(&dbfsBits, &dbfs, sizeof(dbfsBits));
        int32_t prevBits = _pendingWakeDBFSBits;
        while (!OSAtomicCompareAndSwap32Barrier(prevBits, dbfsBits, &_pendingWakeDBFSBits)) {
            prevBits = _pendingWakeDBFSBits;
        }
        if (OSAtomicCompareAndSwap32Barrier(0, 1, &_wakeWaveDispatchPending)) {
            NSUInteger waveGen = _wakeGen;
            DeskCompanionViewController *strongSelf = [self retain];
            dispatch_async(dispatch_get_main_queue(), ^{
                int32_t curBits = OSAtomicAdd32Barrier(0, &strongSelf->_pendingWakeDBFSBits);
                float latestDB = -60.0f;
                memcpy(&latestDB, &curBits, sizeof(latestDB));
                OSAtomicCompareAndSwap32Barrier(1, 0, &strongSelf->_wakeWaveDispatchPending);
                if (strongSelf->_wakeGen == waveGen &&
                    strongSelf->_wakeSpeechActive &&
                    !strongSelf->_wakeUtteranceInFlight) {
                    [strongSelf updateWakeWaveformLevel:latestDB];
                }
                [strongSelf release];
            });
        }
    }
}

- (void)updateWakeWaveformLevel:(float)dbfs {
    if (_isSpeaking || _isRecording || !_waveformContainer) return;
    float norm = ClampF((dbfs + 50.0f) / 40.0f, 0.15f, 1.0f);
    [self updateWaveformWithNormalizedLevel:norm];
}

- (void)setWakeListeningVisualState:(BOOL)hearing levelDB:(float)dbfs {
    if (![NSThread isMainThread]) {
        DeskCompanionViewController *strongSelf = [self retain];
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf setWakeListeningVisualState:hearing levelDB:dbfs];
            [strongSelf release];
        });
        return;
    }
    if (_powerState != MonolithPowerStateActive) {
        _isWakeHearing = NO;
        return;
    }
    if (hearing) {
        _isWakeHearing = YES;
        if (!_isSpeaking && !_isRecording && !_isInterpolating) {
            [self setExpression:@"listening" duration:0.15];
        }
        [self setStatusTitle:@"Listening" subtitle:@""];
        if (_statusDot) {
            UIColor *cyan = [UIColor colorWithRed:0.0f green:0.95f blue:1.0f alpha:1.0f];
            _statusDot.backgroundColor = cyan;
            _statusDot.layer.shadowColor = cyan.CGColor;
        }
        if (_waveformContainer) {
            [UIView animateWithDuration:0.12 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                self->_waveformContainer.alpha = 1.0f;
            } completion:nil];
            [self updateWakeWaveformLevel:dbfs];
        }
    } else {
        _isWakeHearing = NO;
        if (!_isSpeaking && !_isRecording && !_isInterpolating &&
            ([_currentExpression isEqualToString:@"listening"] || [_currentExpression isEqualToString:@"curious"])) {
            if ([self currentConvState] == PAConvStateAwaitingUserReply) {
                [self setExpression:@"awaiting_reply" duration:0.20];
            } else {
                [self setExpression:@"neutral" duration:0.20];
            }
        }
        if (!_isSpeaking && !_isRecording && _waveformContainer) {
            [UIView animateWithDuration:0.18 delay:0.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
                self->_waveformContainer.alpha = 0.0f;
                for (int i = 0; i < 5; i++) {
                    if (self->_waveBars[i]) {
                        self->_waveBars[i].layer.transform = CATransform3DMakeScale(1.0f, 0.20f, 1.0f);
                    }
                }
            } completion:nil];
        }
        [self updateHudVisibilityAnimated:YES];
        if (!_isSpeaking && !_isRecording) {
            BOOL connected = (_edgeClient && _edgeClient.isConnected);
            if (_statusDot) {
                UIColor *idleColor = connected
                    ? [UIColor colorWithRed:0.15f green:0.90f blue:0.45f alpha:1.0f]
                    : [UIColor colorWithRed:0.35f green:0.42f blue:0.50f alpha:1.0f];
                _statusDot.backgroundColor = idleColor;
                _statusDot.layer.shadowColor = idleColor.CGColor;
            }
            if (_statusTitleLabel && !_hasCriticalBatteryWarning && !_hasConnectionError) {
                _statusTitleLabel.text = ([self currentConvState] == PAConvStateAwaitingUserReply)
                    ? @"AWAITING REPLY"
                    : (connected ? @"STANDBY" : @"OFFLINE");
            }
            if (_statusSubtitleLabel && !_hasCriticalBatteryWarning && !_hasConnectionError) {
                _statusSubtitleLabel.text = ([self currentConvState] == PAConvStateAwaitingUserReply)
                    ? @"Listening for follow-up"
                    : @"";
            }
        }
    }
}

- (void)clearWakeInFlight {
    if (_wakeResponseTimer) {
        [_wakeResponseTimer invalidate];
        _wakeResponseTimer = nil;
    }
    _wakeUtteranceInFlight = NO;
    _isWakeHearing = NO;
    [self updateHudVisibilityAnimated:YES];
}

- (void)onWakeResponseTimeout:(NSTimer *)timer {
    _wakeResponseTimer = nil;
    id userInfoObj = [timer userInfo];
    if ([userInfoObj isKindOfClass:[NSNumber class]]) {
        uint32_t timerTurnGen = [userInfoObj unsignedIntValue];
        if (!_turnResponseGate.hasPendingTurn || timerTurnGen != _turnResponseGate.activeTurnGen) {
            NSLog(@"[Wake] Ignoring obsolete response timeout (timerGen=%u activeGen=%u)",
                  (unsigned)timerTurnGen, (unsigned)_turnResponseGate.activeTurnGen);
            return;
        }
    }
    NSLog(@"[Wake] Response timeout; resetting listener");
    PATurnResponseGateOnTimeout(&_turnResponseGate);
    _edgeTtsSeq++;
    [self clearWakeInFlight];
    [self resetConversationToIdleNotifyEdge:YES];
    [self setWakeListeningVisualState:NO levelDB:-60.0f];
    [self scheduleWakeListenerRestart:0.4];
}

- (void)handleCapturedWakeWAVData:(NSData *)wavData generation:(NSUInteger)gen {
    if (gen != _wakeGen || !_wakeListenEnabled || !_edgeClient || !_edgeClient.isConnected || _isRecording || !_edgeWakeCheckSupported) {
        [self clearWakeInFlight];
        [self resetConversationToIdleNotifyEdge:NO];
        return;
    }

    [self stopWakeListener];

    _wakeUtteranceInFlight = YES;
    BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
    BOOL wasAwaitingReply = _wakeUtteranceWasAwaitingReply;
    _wakeUtteranceWasAwaitingReply = NO;
    _conversationState = PAConvStateProcessing;
    if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
    NSUInteger sendWakeGen = _wakeGen;
    NSString *turnId = [NSString stringWithFormat:@"ios-%@-%lu-%lu",
                        (_launchTurnPrefix ? _launchTurnPrefix : @"0"),
                        (unsigned long)_edgeSessionGen,
                        (unsigned long)(++_turnCounter)];

    if (_statusSubtitleLabel && _powerState == MonolithPowerStateActive) {
        [self setStatusTitle:nil subtitle:(wasAwaitingReply ? @"Processing reply..." : @"Checking wake phrase...")];
    }

    NSUInteger targetGen = _edgeSessionGen;
    NSUInteger prepGen = ++_asyncPrepGen;
    PAEdgeWebSocketClient *targetClient = [_edgeClient retain];
    NSData *wavCopy = [wavData retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *b64 = [targetClient base64EncodeData:wavCopy];
        [wavCopy release];
        if (!b64 || [b64 length] == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [targetClient release];
                [self clearWakeInFlight];
                [self resetConversationToIdleNotifyEdge:wasAwaitingReply];
                [self scheduleWakeListenerRestart:0.4];
            });
            return;
        }
        NSDictionary *payload = @{
            @"type": @"turn",
            @"turn_id": turnId,
            @"audio_b64": b64,
            @"wake_check": @(YES),
            @"conversation_active": @(wasAwaitingReply),
            @"include_tts": @(YES),
            @"supports_camera_capture": @(YES)
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL valid = (targetGen == self->_edgeSessionGen &&
                          prepGen == self->_asyncPrepGen &&
                          targetClient == self->_edgeClient &&
                          targetClient.isConnected &&
                          self->_wakeListenEnabled &&
                          self->_edgeWakeCheckSupported &&
                          sendWakeGen == self->_wakeGen);
            if (valid && [targetClient sendJSON:payload]) {
                self->_edgeTtsSeq++;
                uint32_t turnGen = PATurnResponseGateOnTurnStart(&self->_turnResponseGate, (uint32_t)targetGen, [turnId UTF8String]);
                if (self->_wakeResponseTimer) {
                    [self->_wakeResponseTimer invalidate];
                    self->_wakeResponseTimer = nil;
                }
                self->_wakeResponseTimer = [NSTimer scheduledTimerWithTimeInterval:kWakeResponseTimeoutSec
                                                                           target:self
                                                                         selector:@selector(onWakeResponseTimeout:)
                                                                         userInfo:@(turnGen)
                                                                          repeats:NO];
            } else {
                [self clearWakeInFlight];
                [self resetConversationToIdleNotifyEdge:wasAwaitingReply];
                [self scheduleWakeListenerRestart:0.5];
            }
            [targetClient release];
        });
    });
}

- (BOOL)startWakeListener {
    if (!_wakeListenEnabled || _wakeListeningActive || _wakeUtteranceInFlight || _isRecording) return NO;
    if (_audioPlayer && [_audioPlayer isPlaying]) return NO;
    if (!_edgeClient || !_edgeClient.isConnected || !_edgeWakeCheckSupported) return NO;
    if (_powerState == MonolithPowerStateObsidianStandby) return NO;

    if (_wakeRestartTimer) {
        [_wakeRestartTimer invalidate];
        _wakeRestartTimer = nil;
    }

    // _wakeRingBuffer stays allocated across restarts and is freed on main thread in dealloc.
    if (!_wakeRingBuffer) {
        _wakeRingBuffer = (int16_t *)calloc(kWakeRingSamples, sizeof(int16_t));
        if (!_wakeRingBuffer) return NO;
    }
    _wakeRingWritePos = 0;
    _wakeRingFilled = 0;
    _wakeTriggerRingPos = 0;
    _wakeSpeechSampleCount = 0;
    _wakeSpeechActive = NO;
    _wakeNoiseFloorDB = -52.0f;
    _wakePeakSpeechDB = -96.0f;
    PAWakeSpeechGateReset(&_wakeSpeechGateState);

    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
    UInt32 defaultToSpeaker = 1;
    AudioSessionSetProperty(kAudioSessionProperty_OverrideCategoryDefaultToSpeaker, sizeof(defaultToSpeaker), &defaultToSpeaker);
    UInt32 mixWithOthers = 1;
    AudioSessionSetProperty(kAudioSessionProperty_OverrideCategoryMixWithOthers, sizeof(mixWithOthers), &mixWithOthers);
    [session setActive:YES error:nil];

    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = (Float64)kWakeSampleRate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 1;
    fmt.mBitsPerChannel = 16;
    fmt.mBytesPerPacket = 2;
    fmt.mBytesPerFrame = 2;

    OSStatus st = AudioQueueNewInput(&fmt, WakeAudioInputCallback, self, CFRunLoopGetMain(), kCFRunLoopCommonModes, 0, &_wakeQueue);
    if (st != noErr || !_wakeQueue) {
        NSLog(@"[Wake] AudioQueueNewInput failed: %d", (int)st);
        _wakeQueue = NULL;
        [self scheduleWakeListenerRestart:1.0];
        return NO;
    }

    _wakeGen++;
    PAMicBlowStateResetGeneration(&_micBlowState, (uint32_t)_wakeGen);
    _wakeListeningActive = YES;

    UInt32 bufBytes = kWakeBufSamples * sizeof(int16_t);
    for (int i = 0; i < kWakeNumQueueBufs; i++) {
        st = AudioQueueAllocateBuffer(_wakeQueue, bufBytes, &_wakeQueueBuffers[i]);
        if (st != noErr) {
            [self stopWakeListener];
            [self scheduleWakeListenerRestart:1.0];
            return NO;
        }
        st = AudioQueueEnqueueBuffer(_wakeQueue, _wakeQueueBuffers[i], 0, NULL);
        if (st != noErr) {
            [self stopWakeListener];
            [self scheduleWakeListenerRestart:1.0];
            return NO;
        }
    }

    st = AudioQueueStart(_wakeQueue, NULL);
    if (st != noErr) {
        NSLog(@"[Wake] AudioQueueStart failed: %d", (int)st);
        [self stopWakeListener];
        [self scheduleWakeListenerRestart:1.0];
        return NO;
    }
    NSLog(@"[Wake] Hands-free listener active (16kHz mono AudioQueue)");
    [self setWakeListeningVisualState:NO levelDB:-60.0f];
    return YES;
}

- (void)stopWakeListener {
    if (_wakeRestartTimer) {
        [_wakeRestartTimer invalidate];
        _wakeRestartTimer = nil;
    }
    _wakeListeningActive = NO;
    _wakeSpeechActive = NO;
    _wakeSpeechSampleCount = 0;
    _wakePeakSpeechDB = -96.0f;
    PAWakeSpeechGateReset(&_wakeSpeechGateState);
    _wakeGen++;
    PAMicBlowStateResetGeneration(&_micBlowState, (uint32_t)_wakeGen);

    if (_wakeQueue) {
        AudioQueueStop(_wakeQueue, true);
        AudioQueueDispose(_wakeQueue, true);
        _wakeQueue = NULL;
    }
    for (int i = 0; i < kWakeNumQueueBufs; i++) {
        _wakeQueueBuffers[i] = NULL;
    }
}

- (void)scheduleWakeListenerRestart:(NSTimeInterval)delay {
    if (_wakeRestartTimer) {
        [_wakeRestartTimer invalidate];
        _wakeRestartTimer = nil;
    }
    if (!_wakeListenEnabled || _wakeUtteranceInFlight || !_edgeClient || !_edgeClient.isConnected || !_edgeWakeCheckSupported || _powerState == MonolithPowerStateObsidianStandby) {
        return;
    }
    NSTimeInterval clamped = (delay < 0.1) ? 0.1 : delay;
    _wakeRestartTimer = [NSTimer scheduledTimerWithTimeInterval:clamped
                                                         target:self
                                                       selector:@selector(onWakeRestartTimer:)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)onWakeRestartTimer:(NSTimer *)timer {
    _wakeRestartTimer = nil;
    [self startWakeListener];
}

- (void)setWakeListenEnabled:(BOOL)enabled {
    _wakeListenEnabled = enabled;
    if (enabled) {
        [self startWakeListener];
    } else {
        [self stopWakeListener];
        [self setWakeListeningVisualState:NO levelDB:-60.0f];
    }
}

- (BOOL)wakeListenEnabled {
    return _wakeListenEnabled;
}

- (BOOL)wakeListeningActive {
    return _wakeListeningActive;
}

- (NSString *)persistCapturedPhotoFromPath:(NSString *)tmpPath camera:(NSString *)cam {
    if (!tmpPath) return nil;
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docsDir = ([docs count] > 0) ? [docs objectAtIndex:0] : @"/tmp";
    NSString *capDir = [docsDir stringByAppendingPathComponent:@"Captures"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:capDir withIntermediateDirectories:YES attributes:nil error:nil];

    long long ts = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSString *destName = [NSString stringWithFormat:@"capture_%lld_%@.jpg", ts, cam ? cam : @"photo"];
    NSString *destPath = [capDir stringByAppendingPathComponent:destName];
    if ([fm copyItemAtPath:tmpPath toPath:destPath error:nil]) {
        [fm removeItemAtPath:tmpPath error:nil];
        [_lastCapturedPhotoPath release];
        _lastCapturedPhotoPath = [destPath copy];
        NSArray *files = [[fm contentsOfDirectoryAtPath:capDir error:nil] sortedArrayUsingSelector:@selector(compare:)];
        if ([files count] > 30) {
            NSUInteger toRemove = [files count] - 30;
            for (NSUInteger i = 0; i < toRemove; i++) {
                [fm removeItemAtPath:[capDir stringByAppendingPathComponent:[files objectAtIndex:i]] error:nil];
            }
        }
        return destPath;
    }
    return tmpPath;
}

static NSData *BoundedVisionJPEGData(NSData *rawData) {
    if (!rawData || [rawData length] == 0) return nil;
    if ([rawData length] <= 512 * 1024) return rawData;
    UIImage *img = [UIImage imageWithData:rawData];
    if (!img) return nil;
    CGSize sz = img.size;
    CGFloat maxDim = 640.0f;
    CGFloat scale = (sz.width > maxDim || sz.height > maxDim)
        ? MIN(maxDim / MAX(1.0f, sz.width), maxDim / MAX(1.0f, sz.height))
        : 1.0f;
    CGSize target = CGSizeMake(floorf(sz.width * scale), floorf(sz.height * scale));
    UIGraphicsBeginImageContextWithOptions(target, YES, 1.0f);
    [img drawInRect:CGRectMake(0, 0, target.width, target.height)];
    UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *jpeg = scaled ? UIImageJPEGRepresentation(scaled, 0.68f) : nil;
    CGSize outputSize = target;
    while (jpeg && [jpeg length] > 512 * 1024 && outputSize.width > 160.0f && outputSize.height > 160.0f) {
        outputSize = CGSizeMake(floorf(outputSize.width * 0.8f), floorf(outputSize.height * 0.8f));
        UIGraphicsBeginImageContextWithOptions(outputSize, YES, 1.0f);
        [scaled drawInRect:CGRectMake(0, 0, outputSize.width, outputSize.height)];
        UIImage *smaller = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (!smaller) break;
        scaled = smaller;
        jpeg = UIImageJPEGRepresentation(scaled, 0.68f);
    }
    return (jpeg && [jpeg length] <= 512 * 1024) ? jpeg : nil;
}

- (void)dispatchCapturedImagesForInspection:(NSDictionary *)camPaths
                         originalTranscript:(NSString *)origTranscript
                                 sessionGen:(NSUInteger)targetGen
                                 edgeClient:(PAEdgeWebSocketClient *)client {
    if (!camPaths || [camPaths count] == 0 || !client) {
        return;
    }
    NSUInteger prepGen = ++_asyncPrepGen;
    DeskCompanionViewController *blockSelf = [self retain];
    PAEdgeWebSocketClient *retainedClient = [client retain];
    NSDictionary *pathsCopy = [camPaths copy];
    NSString *transcriptCopy = [origTranscript ? origTranscript : @"" copy];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSMutableDictionary *payload = [NSMutableDictionary dictionary];
            [payload setObject:@"turn" forKey:@"type"];
            [payload setObject:@(YES) forKey:@"include_tts"];
            [payload setObject:@(YES) forKey:@"is_vision_followup"];

            NSUInteger attached = 0;
            NSString *frontPath = [[pathsCopy objectForKey:@"front"] retain];
            if ([frontPath isKindOfClass:[NSString class]]) {
                NSData *d = BoundedVisionJPEGData([NSData dataWithContentsOfFile:frontPath]);
                NSString *b64 = (d && [d length] > 0) ? [retainedClient base64EncodeData:d] : nil;
                if (b64 && [b64 length] > 0) {
                    [payload setObject:b64 forKey:@"front_image_b64"];
                    attached++;
                }
            }
            [frontPath release];
            NSString *backPath = [[pathsCopy objectForKey:@"back"] retain];
            if ([backPath isKindOfClass:[NSString class]]) {
                NSData *d = BoundedVisionJPEGData([NSData dataWithContentsOfFile:backPath]);
                NSString *b64 = (d && [d length] > 0) ? [retainedClient base64EncodeData:d] : nil;
                if (b64 && [b64 length] > 0) {
                    [payload setObject:b64 forKey:@"back_image_b64"];
                    attached++;
                }
            }
            [backPath release];
            [pathsCopy release];

            if (attached > 0) {
                NSString *promptText = ([transcriptCopy length] > 0)
                    ? [NSString stringWithFormat:@"Analyze the captured photo(s) for user request: \"%@\". Tell the user clearly what you see.", transcriptCopy]
                    : @"Analyze the captured photo(s) and tell the user clearly what you see.";
                [payload setObject:promptText forKey:@"text"];
            }

            NSDictionary *finalPayload = (attached > 0) ? [payload retain] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!finalPayload) {
                    if (blockSelf->_statusSubtitleLabel) {
                        [blockSelf setStatusTitle:nil subtitle:@"Photo encoding failed"];
                    }
                    [blockSelf setStatusTitle:@"CAPTURE // FAILED" subtitle:@"Photo encoding failed"];
                    [blockSelf playSoundNamed:@"tink"];
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                    [blockSelf resetConversationToIdleNotifyEdge:YES];
                    [blockSelf scheduleWakeListenerRestart:0.8];
                } else {
                    BOOL sent = NO;
                    uint32_t visionTurnGen = 0;
                    if (targetGen == blockSelf->_edgeSessionGen && prepGen == blockSelf->_asyncPrepGen && retainedClient == blockSelf->_edgeClient && retainedClient.isConnected) {
                        NSString *visionTurnId = [NSString stringWithFormat:@"ios-%@-%lu-%lu",
                                                  (blockSelf->_launchTurnPrefix ? blockSelf->_launchTurnPrefix : @"0"),
                                                  (unsigned long)targetGen,
                                                  (unsigned long)(++blockSelf->_turnCounter)];
                        [(NSMutableDictionary *)finalPayload setObject:visionTurnId forKey:@"turn_id"];
                        sent = [retainedClient sendJSON:finalPayload];
                        if (sent) {
                            blockSelf->_edgeTtsSeq++;
                            visionTurnGen = PATurnResponseGateOnTurnStart(&blockSelf->_turnResponseGate, (uint32_t)targetGen, [visionTurnId UTF8String]);
                        }
                    }
                    if (!sent) {
                        [blockSelf setStatusTitle:@"CAPTURE // FAILED" subtitle:@"Vision inspection send failed"];
                        [blockSelf playSoundNamed:@"tink"];
                        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                        [blockSelf resetConversationToIdleNotifyEdge:NO];
                        [blockSelf scheduleWakeListenerRestart:0.8];
                    } else {
                        if (blockSelf->_wakeResponseTimer) {
                            [blockSelf->_wakeResponseTimer invalidate];
                            blockSelf->_wakeResponseTimer = nil;
                        }
                        blockSelf->_wakeResponseTimer = [NSTimer scheduledTimerWithTimeInterval:kWakeResponseTimeoutSec
                                                                                        target:blockSelf
                                                                                      selector:@selector(onWakeResponseTimeout:)
                                                                                      userInfo:@(visionTurnGen)
                                                                                       repeats:NO];
                    }
                    [finalPayload release];
                }
                [retainedClient release];
                [transcriptCopy release];
                [blockSelf release];
            });
        }
    });
}

- (void)executeActionCameraCapture:(NSString *)camera inspect:(BOOL)inspect originalTranscript:(NSString *)origTranscript {
    NSString *cleanCam = [[camera lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL captureBoth = [cleanCam isEqualToString:@"both"];
    NSString *firstCam = [cleanCam isEqualToString:@"front"] ? @"front" : @"back";

    DeskCompanionViewController *blockSelf = [self retain];
    NSUInteger targetGen = _edgeSessionGen;
    NSUInteger prepGen = ++_asyncPrepGen;
    PAEdgeWebSocketClient *targetClient = [_edgeClient retain];
    NSString *firstCopy = [firstCam copy];
    NSString *transcriptCopy = [origTranscript ? origTranscript : @"" copy];

    [self takeSnapshot:firstCam completion:^(NSString *imgPath, NSUInteger imgSize, NSError *imgErr) {
        if (imgErr || !imgPath || imgSize == 0) {
            NSLog(@"[Action] Camera capture (%@) failed: %@", firstCopy, imgErr ? [imgErr localizedDescription] : @"empty");
            [blockSelf setStatusTitle:@"CAPTURE // FAILED" subtitle:@"Camera capture failed"];
            [blockSelf playSoundNamed:@"tink"];
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
            if (inspect) {
                [blockSelf resetConversationToIdleNotifyEdge:YES];
                [blockSelf scheduleWakeListenerRestart:0.8];
            }
            [targetClient release];
            [firstCopy release];
            [transcriptCopy release];
            [blockSelf release];
            return;
        }

        NSString *savedFirst = [blockSelf persistCapturedPhotoFromPath:imgPath camera:firstCopy];
        NSLog(@"[Action] Captured %@ photo (%lu bytes): %@", firstCopy, (unsigned long)imgSize, savedFirst);

        if (captureBoth) {
            NSString *firstPathCopy = [(savedFirst ? savedFirst : imgPath) copy];
            [blockSelf takeSnapshot:@"front" completion:^(NSString *frontPath, NSUInteger frontSize, NSError *frontErr) {
                if (frontErr || !frontPath || frontSize == 0) {
                    NSLog(@"[Action] Front camera capture failed in both mode: %@", frontErr ? [frontErr localizedDescription] : @"empty");
                    [firstPathCopy release];
                    [blockSelf setStatusTitle:@"CAPTURE // FAILED" subtitle:@"Front camera capture failed"];
                    [blockSelf playSoundNamed:@"tink"];
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                    if (inspect) {
                        [blockSelf resetConversationToIdleNotifyEdge:YES];
                        [blockSelf scheduleWakeListenerRestart:0.8];
                    }
                    [targetClient release];
                    [firstCopy release];
                    [transcriptCopy release];
                    [blockSelf release];
                    return;
                }
                NSString *savedFront = [blockSelf persistCapturedPhotoFromPath:frontPath camera:@"front"];
                NSLog(@"[Action] Captured front photo (%lu bytes): %@", (unsigned long)frontSize, savedFront);
                NSDictionary *paths = @{
                    @"back": firstPathCopy,
                    @"front": (savedFront ? savedFront : frontPath)
                };
                [firstPathCopy release];
                if (inspect) {
                    if (targetGen == blockSelf->_edgeSessionGen && targetClient == blockSelf->_edgeClient && targetClient.isConnected) {
                        [blockSelf dispatchCapturedImagesForInspection:paths
                                                    originalTranscript:transcriptCopy
                                                            sessionGen:targetGen
                                                            edgeClient:targetClient];
                    } else {
                        [blockSelf resetConversationToIdleNotifyEdge:NO];
                        [blockSelf scheduleWakeListenerRestart:0.8];
                    }
                }
                [targetClient release];
                [firstCopy release];
                [transcriptCopy release];
                [blockSelf release];
            }];
            return;
        }

        if (inspect) {
            if (targetGen == blockSelf->_edgeSessionGen && targetClient == blockSelf->_edgeClient && targetClient.isConnected) {
                NSDictionary *paths = @{ firstCopy: (savedFirst ? savedFirst : imgPath) };
                [blockSelf dispatchCapturedImagesForInspection:paths
                                            originalTranscript:transcriptCopy
                                                    sessionGen:targetGen
                                                    edgeClient:targetClient];
            } else {
                [blockSelf resetConversationToIdleNotifyEdge:NO];
                [blockSelf scheduleWakeListenerRestart:0.8];
            }
        }
        [targetClient release];
        [firstCopy release];
        [transcriptCopy release];
        [blockSelf release];
    }];
}

- (void)edgeWebSocketDidConnect:(PAEdgeWebSocketClient *)client {
    if (client != _edgeClient) return;
    _edgeWakeCheckSupported = NO;
    _edgeTtsSeq++;
    _asyncPrepGen++;
    PATurnResponseGateOnReconnect(&_turnResponseGate, (uint32_t)_edgeSessionGen);
    NSLog(@"[EdgeWS] Connected to %@", client.endpointURL);
    _hasConnectionError = NO;
    if (!_hasCriticalBatteryWarning) {
        if ([_currentExpression isEqualToString:@"error"]) {
            [self setExpression:@"neutral" duration:0.22];
        }
        [self setStatusTitle:@"STANDBY" subtitle:@""];
    }
    [self updateClock];
    [self updateHudVisibilityAnimated:YES];
}

- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didDisconnectWithError:(NSError *)error {
    if (client != _edgeClient) return;
    _edgeWakeCheckSupported = NO;
    _edgeTtsSeq++;
    _asyncPrepGen++;
    PATurnResponseGateOnReconnect(&_turnResponseGate, (uint32_t)_edgeSessionGen);
    [self clearWakeInFlight];
    [self stopWakeListener];
    NSLog(@"[EdgeWS] Disconnected: %@", [error localizedDescription]);
    _hasConnectionError = YES;
    NSString *errSub = ([error localizedDescription] && [[error localizedDescription] length] > 0)
        ? [error localizedDescription]
        : @"Reconnecting...";
    [self setStatusTitle:@"OFFLINE" subtitle:errSub];
    [self setExpression:@"error" duration:0.22];
    [self updateClock];
}

- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didReceiveJSON:(NSDictionary *)json {
    if (client != _edgeClient) return;
    NSString *msgType = [json objectForKey:@"type"];
    if (![msgType isKindOfClass:[NSString class]]) return;

    if ([msgType isEqualToString:@"welcome"] ||
        [msgType isEqualToString:@"identity_state"] ||
        [msgType isEqualToString:@"personality_updated"]) {
        if ([msgType isEqualToString:@"welcome"]) {
            [self resetConversationToIdleNotifyEdge:YES];
            _edgeWakeCheckSupported = [[json objectForKey:@"wake_check_supported"] boolValue];
            if (_edgeWakeCheckSupported) {
                [self scheduleWakeListenerRestart:0.5];
            }
        }
        [self updateCachedIdentityFromPayload:json];
        NSLog(@"[EdgeWS] Identity state synced (%@)", msgType);
        return;
    }

    if ([msgType isEqualToString:@"event_throttled"]) {
        NSLog(@"[EdgeWS] Event throttled: %@", [json objectForKey:@"event"]);
        return;
    }

    if ([msgType isEqualToString:@"duplicate_turn_ignored"]) {
        NSString *respTurnId = [json objectForKey:@"turn_id"];
        const char *termReject = "unknown";
        if (!PATurnResponseGateShouldAcceptTerminal(&_turnResponseGate,
                                                    (uint32_t)_edgeSessionGen,
                                                    ([respTurnId isKindOfClass:[NSString class]] ? [respTurnId UTF8String] : NULL),
                                                    &termReject)) {
            NSLog(@"[EdgeWS] Ignored stale duplicate_turn_ignored (reason=%s)", termReject);
            return;
        }
        [self clearWakeInFlight];
        [self resetConversationToIdleNotifyEdge:NO];
        [self scheduleWakeListenerRestart:0.25];
        return;
    }

    if ([msgType isEqualToString:@"wake_ignored"]) {
        NSString *respTurnId = [json objectForKey:@"turn_id"];
        const char *termReject = "unknown";
        if (!PATurnResponseGateShouldAcceptTerminal(&_turnResponseGate,
                                                    (uint32_t)_edgeSessionGen,
                                                    ([respTurnId isKindOfClass:[NSString class]] ? [respTurnId UTF8String] : NULL),
                                                    &termReject)) {
            NSLog(@"[EdgeWS] Ignored stale wake_ignored (reason=%s)", termReject);
            return;
        }
        [self clearWakeInFlight];
        [self resetConversationToIdleNotifyEdge:NO];
        id sttMsObj = [json objectForKey:@"stt_ms"];
        NSString *ignoredTranscript = [json objectForKey:@"transcript"];
        NSUInteger ignoredLen = [ignoredTranscript isKindOfClass:[NSString class]] ? [ignoredTranscript length] : 0;
        if ([sttMsObj respondsToSelector:@selector(intValue)]) {
            [_edgeLastLatency release];
            _edgeLastLatency = [@{
                @"stt_ms": @([sttMsObj intValue]),
                @"wake_ignored": @(YES)
            } retain];
        }
        NSLog(@"[Wake] Ignored non-wake speech (%lu chars)", (unsigned long)ignoredLen);
        [self setWakeListeningVisualState:NO levelDB:-60.0f];
        [self scheduleWakeListenerRestart:0.25];
        return;
    }

    if ([msgType isEqualToString:@"error"]) {
        NSString *respTurnId = [json objectForKey:@"turn_id"];
        const char *termReject = "unknown";
        if (!PATurnResponseGateShouldAcceptTerminal(&_turnResponseGate,
                                                    (uint32_t)_edgeSessionGen,
                                                    ([respTurnId isKindOfClass:[NSString class]] ? [respTurnId UTF8String] : NULL),
                                                    &termReject)) {
            NSLog(@"[EdgeWS] Ignored stale turn error (reason=%s): %@", termReject, json);
            return;
        }
        [self clearWakeInFlight];
        [self resetConversationToIdleNotifyEdge:YES];
        NSString *errCode = [json objectForKey:@"error"];
        NSLog(@"[EdgeWS] Turn error: %@", json);
        [self setWakeListeningVisualState:NO levelDB:-60.0f];
        NSString *errDesc = [errCode isKindOfClass:[NSString class]] ? errCode : @"unknown";
        [self setStatusTitle:@"TURN FAILED" subtitle:errDesc];
        [self setExpression:@"error"];
        _hudTransientThoughtActive = YES;
        [self updateHudVisibilityAnimated:YES];
        NSUInteger tGen = ++_hudTransientGen;
        DeskCompanionViewController *strongSelf = [self retain];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (strongSelf->_hudTransientGen == tGen) {
                strongSelf->_hudTransientThoughtActive = NO;
                if (!strongSelf->_hasConnectionError && !strongSelf->_hasCriticalBatteryWarning) {
                    if ([strongSelf->_statusTitleLabel.text isEqualToString:@"TURN FAILED"]) {
                        if ([strongSelf currentConvState] == PAConvStateAwaitingUserReply) {
                            [strongSelf setStatusTitle:@"AWAITING REPLY" subtitle:@"Listening for follow-up"];
                        } else {
                            [strongSelf setStatusTitle:@"STANDBY" subtitle:@""];
                        }
                    }
                    if (strongSelf->_powerState == MonolithPowerStateActive &&
                        [strongSelf->_currentExpression isEqualToString:@"error"]) {
                        [strongSelf setExpression:@"neutral"];
                    }
                }
                [strongSelf updateHudVisibilityAnimated:YES];
            }
            [strongSelf release];
        });
        [self scheduleWakeListenerRestart:0.8];
        return;
    }

    if ([msgType isEqualToString:@"action"]) {
        NSString *evTranscript = [json objectForKey:@"transcript"];
        id isEventObj = [json objectForKey:@"is_event"];
        BOOL isEventAction = ([isEventObj isKindOfClass:[NSNumber class]] && [isEventObj boolValue]);
        NSString *respTurnId = [json objectForKey:@"turn_id"];
        const char *gateRejectReason = "unknown";
        if (!PATurnResponseGateShouldAccept(&_turnResponseGate,
                                            (uint32_t)_edgeSessionGen,
                                            isEventAction,
                                            ([respTurnId isKindOfClass:[NSString class]] ? [respTurnId UTF8String] : NULL),
                                            &gateRejectReason)) {
            NSLog(@"[EdgeWS] Dropped stale action (reason=%s)", gateRejectReason);
            return;
        }
        if (isEventAction && (_turnResponseGate.hasPendingTurn || _isSpeaking || (_audioPlayer && [_audioPlayer isPlaying]))) {
            NSLog(@"[EdgeWS] Dropped proactive event action during active turn/playback");
            return;
        }
        [self clearWakeInFlight];
        [self updateCachedIdentityFromPayload:json];
        NSDictionary *action = [json objectForKey:@"action"];
        if (![action isKindOfClass:[NSDictionary class]]) return;

        NSString *provider = [json objectForKey:@"provider"];
        if ([provider isKindOfClass:[NSString class]]) {
            [_edgeLastProvider release];
            _edgeLastProvider = [provider copy];
        }
        NSDictionary *latency = [json objectForKey:@"latency"];
        if ([latency isKindOfClass:[NSDictionary class]]) {
            [_edgeLastLatency release];
            _edgeLastLatency = [latency copy];
        }

        NSString *speech = [action objectForKey:@"speech"];
        id expectReplyObj = [json objectForKey:@"expect_reply"];
        if (!expectReplyObj) expectReplyObj = [action objectForKey:@"expect_reply"];
        BOOL expectReply = ([expectReplyObj isKindOfClass:[NSNumber class]] && [expectReplyObj boolValue]);
        _pendingExpectReply = NO;
        if (!expectReply && !isEventAction) {
            PATurnResponseGateOnExplicitEnd(&_turnResponseGate);
        }
        BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
        _conversationState = PAConvStateTarsSpeaking;
        if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
        if ([speech isKindOfClass:[NSString class]]) {
            [_edgeLastSpeech release];
            _edgeLastSpeech = [speech copy];
            if (_statusSubtitleLabel) {
                [self setStatusTitle:nil subtitle:speech];
            }
        }

        BOOL isProactiveRoast = ([evTranscript isKindOfClass:[NSString class]] &&
                                 ([evTranscript isEqualToString:@"[event:spontaneous_roast]"] ||
                                  [evTranscript isEqualToString:@"[event:ignored_prompt]"]));
        if (!isProactiveRoast) {
            [self registerUserActivityWithReason:(isEventAction ? @"proactive_event" : @"edge_voice_turn")];
        }

        NSString *expr = [action objectForKey:@"expression"];
        if ([expr isKindOfClass:[NSString class]] && [expr length] > 0) {
            [self setExpression:expr];
        }

        NSArray *lookAt = [action objectForKey:@"look_at"];
        if ([lookAt isKindOfClass:[NSArray class]] && [lookAt count] >= 2) {
            id xObj = [lookAt objectAtIndex:0];
            id yObj = [lookAt objectAtIndex:1];
            if ([xObj respondsToSelector:@selector(floatValue)] && [yObj respondsToSelector:@selector(floatValue)]) {
                [self lookAtX:[xObj floatValue] y:[yObj floatValue] duration:0.35];
            }
        }

        id torchVal = [action objectForKey:@"torch"];
        if ([torchVal isKindOfClass:[NSNumber class]]) {
            [self setTorch:[torchVal boolValue]];
        }

        NSString *haptic = [action objectForKey:@"haptic"];
        if ([haptic isKindOfClass:[NSString class]]) {
            if ([haptic isEqualToString:@"pulse"]) {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
            } else if ([haptic isEqualToString:@"double"]) {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                });
            }
        }

        NSString *captureCam = [action objectForKey:@"capture_camera"];
        BOOL willInspectCapture = NO;
        if ([captureCam isKindOfClass:[NSString class]] && [captureCam length] > 0) {
            id inspectObj = [action objectForKey:@"inspect_after_capture"];
            willInspectCapture = ([inspectObj isKindOfClass:[NSNumber class]] && [inspectObj boolValue]);
            NSString *origTranscript = [json objectForKey:@"transcript"];
            [self executeActionCameraCapture:captureCam
                                     inspect:willInspectCapture
                          originalTranscript:([origTranscript isKindOfClass:[NSString class]] ? origTranscript : @"")];
        }

        NSString *ttsB64 = [json objectForKey:@"tts_audio_b64"];
        NSString *ttsProvider = [json objectForKey:@"tts_provider"];
        if (![ttsProvider isKindOfClass:[NSString class]]) ttsProvider = @"";
        if ([ttsB64 isKindOfClass:[NSString class]] && [ttsB64 length] > 0) {
            NSUInteger targetGen = _edgeSessionGen;
            NSUInteger targetSeq = ++_edgeTtsSeq;
            PAEdgeWebSocketClient *targetClient = _edgeClient;
            NSString *ttsCopy = [[ttsB64 copy] autorelease];
            NSString *ttsFormat = [json objectForKey:@"tts_format"];
            NSString *ext = ([ttsFormat isKindOfClass:[NSString class]] && [[ttsFormat lowercaseString] isEqualToString:@"wav"])
                ? @"wav"
                : @"mp3";
            NSString *ttsPath = [NSString stringWithFormat:@"/tmp/tars_edge_tts_%lu_%lu.%@",
                (unsigned long)targetGen, (unsigned long)targetSeq, ext];
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSData *audioData = [targetClient base64DecodeString:ttsCopy];
                BOOL wrote = (audioData && [audioData length] > 0 && [audioData writeToFile:ttsPath atomically:YES]);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (targetGen != self->_edgeSessionGen || targetClient != self->_edgeClient || targetSeq != self->_edgeTtsSeq) {
                        [[NSFileManager defaultManager] removeItemAtPath:ttsPath error:nil];
                        return;
                    }
                    if (wrote && [self playAudioFilePath:ttsPath]) {
                        self->_pendingExpectReply = expectReply;
                        return;
                    }
                    [[NSFileManager defaultManager] removeItemAtPath:ttsPath error:nil];
                    NSUInteger fallbackSeq = targetSeq;
                    [self setSpeaking:YES];
                    [self playSoundNamed:@"chirp"];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        if (fallbackSeq != self->_edgeTtsSeq) return;
                        [self setSpeaking:NO];
                        self->_pendingExpectReply = NO;
                        BOOL convLocked = (self->_convTimingMutexInit && pthread_mutex_lock(&self->_convTimingMutex) == 0);
                        self->_suppressWakeUntil = CACurrentMediaTime() + 0.6;
                        if (expectReply) {
                            self->_conversationState = PAConvStateAwaitingUserReply;
                            self->_awaitingReplyUntil = CACurrentMediaTime() + 25.0;
                        } else {
                            self->_conversationState = PAConvStateIdleWakeListening;
                            self->_awaitingReplyUntil = 0.0;
                        }
                        if (convLocked) pthread_mutex_unlock(&self->_convTimingMutex);
                        [self scheduleWakeListenerRestart:0.5];
                    });
                });
            });
        } else if (!willInspectCapture) {
            NSLog(@"[TTS] Empty tts_audio_b64 from edge (provider=%@); playing chirp fallback", ttsProvider);
            NSUInteger fallbackSeq = ++_edgeTtsSeq;
            [self setSpeaking:YES];
            [self playSoundNamed:@"chirp"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (fallbackSeq != self->_edgeTtsSeq) return;
                [self setSpeaking:NO];
                self->_pendingExpectReply = NO;
                BOOL convLocked = (self->_convTimingMutexInit && pthread_mutex_lock(&self->_convTimingMutex) == 0);
                self->_suppressWakeUntil = CACurrentMediaTime() + 0.6;
                if (expectReply) {
                    self->_conversationState = PAConvStateAwaitingUserReply;
                    self->_awaitingReplyUntil = CACurrentMediaTime() + 25.0;
                } else {
                    self->_conversationState = PAConvStateIdleWakeListening;
                    self->_awaitingReplyUntil = 0.0;
                }
                if (convLocked) pthread_mutex_unlock(&self->_convTimingMutex);
                [self scheduleWakeListenerRestart:0.5];
            });
        } else {
            // Camera inspection follow-up will issue its own turn and spoken action.
            BOOL convLocked = (_convTimingMutexInit && pthread_mutex_lock(&_convTimingMutex) == 0);
            _conversationState = PAConvStateProcessing;
            if (convLocked) pthread_mutex_unlock(&_convTimingMutex);
        }
    }
}

- (NSDictionary *)getTelemetry {
    if ([NSThread isMainThread]) {
        return [self _syncGetTelemetry];
    }
    __block NSDictionary *dict = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        dict = [[self _syncGetTelemetry] retain];
    });
    NSDictionary *result = [dict autorelease];
    return result ? result : @{};
}

- (NSDictionary *)_syncGetTelemetry {
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    float batt = [UIDevice currentDevice].batteryLevel * 100.0f;
    UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
    NSString *stateStr = @"unknown";
    if (state == UIDeviceBatteryStateCharging) stateStr = @"charging";
    else if (state == UIDeviceBatteryStateFull) stateStr = @"full";
    else if (state == UIDeviceBatteryStateUnplugged) stateStr = @"unplugged";

    vm_size_t pagesize;
    mach_port_t host_port = mach_host_self();
    mach_msg_type_number_t host_size = sizeof(vm_statistics_data_t) / sizeof(integer_t);
    host_page_size(host_port, &pagesize);
    vm_statistics_data_t vm_stat;
    int freeMemMB = 0;
    if (host_statistics(host_port, HOST_VM_INFO, (host_info_t)&vm_stat, &host_size) == KERN_SUCCESS) {
        freeMemMB = (int)((vm_stat.free_count * pagesize) / (1024 * 1024));
    }

    NSString *powerStr = @"active";
    if (_powerState == MonolithPowerStateAmbientIdle) powerStr = @"ambient_idle";
    else if (_powerState == MonolithPowerStateObsidianStandby) powerStr = @"obsidian_standby";
    NSTimeInterval idleElapsed = MAX(0.0, CACurrentMediaTime() - _lastActivityTime);
    BKSProximityBridge bksBridge = GetBKSProximityBridge();

    CGAffineTransform vt = self.view.transform;
    NSDictionary *edgeSnap = _edgeClient ? [_edgeClient statusSnapshot] : nil;
    NSDictionary *persCopy = nil;
    NSDictionary *moodCopy = nil;
    NSTimeInterval syncedAt = 0.0;
    @synchronized(self) {
        persCopy = _cachedPersonality ? [[_cachedPersonality copy] autorelease] : @{};
        moodCopy = _cachedMood ? [[_cachedMood copy] autorelease] : @{};
        syncedAt = _identitySyncedAt;
    }
    return @{
        @"device": @"iPhone 4S (N94AP)",
        @"os": @"iOS 6.1.3 (10B329)",
        @"battery_percent": @((int)batt),
        @"battery_state": stateStr,
        @"screen_brightness": @(_powerState == MonolithPowerStateActive ? [UIScreen mainScreen].brightness : (_activeBrightness * _currentBacklightFactor)),
        @"active_brightness": @(_activeBrightness),
        @"backlight_factor": @(_currentBacklightFactor),
        @"power_state": powerStr,
        @"idle_seconds": @((int)idleElapsed),
        @"idle_timeout": @(_idleTimeoutSeconds),
        @"standby_timeout": @(_standbyTimeoutSeconds),
        @"last_wake_reason": (_lastWakeReason ? _lastWakeReason : @"boot"),
        @"passive_proximity_supported": @(bksBridge.requestProximityMode != NULL),
        @"bks_detection_active": @(bksBridge.isDetectionActive ? bksBridge.isDetectionActive() : NO),
        @"bks_prox_read_supported": @(bksBridge.getObjectWithinProximity != NULL),
        @"bks_prox_near": @(_lastProximityNear),
        @"bks_prox_mode": @(_proximityMode),
        @"free_memory_mb": @(freeMemMB),
        @"conversation_state": @([self currentConvState]),
        @"expression": (_currentExpression ? _currentExpression : @"neutral"),
        @"zen_mode": @(_zenMode),
        @"reduced_motion": @(_reducedMotion),
        @"scanline_opacity": @(_scanlineOverlay ? _scanlineOverlay.scanlineOpacity : 0.0f),
        @"proximity_near": @([UIDevice currentDevice].proximityState),
        @"motion_accelerometer": @{
            @"x": @(_lastAccel.x),
            @"y": @(_lastAccel.y),
            @"z": @(_lastAccel.z)
        },
        @"vc_interface_orientation": @((int)self.interfaceOrientation),
        @"current_orientation": @((int)_currentOrientation),
        @"status_bar_orientation": @((int)[UIApplication sharedApplication].statusBarOrientation),
        @"device_orientation": @((int)[UIDevice currentDevice].orientation),
        @"view_bounds": NSStringFromCGRect(self.view.bounds),
        @"view_frame": NSStringFromCGRect(self.view.frame),
        @"view_center": NSStringFromCGPoint(self.view.center),
        @"view_transform": [NSString stringWithFormat:@"[%.2f, %.2f, %.2f, %.2f, %.2f, %.2f]",
            vt.a, vt.b, vt.c, vt.d, vt.tx, vt.ty],
        @"eye_container_frame": NSStringFromCGRect(_eyeContainer ? _eyeContainer.frame : CGRectZero),
        @"left_eye_center": NSStringFromCGPoint(_leftEye ? _leftEye.center : CGPointZero),
        @"right_eye_center": NSStringFromCGPoint(_rightEye ? _rightEye.center : CGPointZero),
        @"is_recording": @(_isRecording),
        @"is_playing_audio": @(_audioPlayer != nil && [_audioPlayer isPlaying]),
        @"wake_listen_enabled": @(_wakeListenEnabled),
        @"wake_listening_active": @(_wakeListeningActive),
        @"camera_available": @(YES),
        @"active_camera": (_activeCamera ? _activeCamera : @"front"),
        @"obstruction_detected": @(_obstructionActive),
        @"obstruction_count": @(_obstructionCount),
        @"last_front_luminance": @(_lastFrontLuminance),
        @"last_rear_luminance": @(_lastRearLuminance),
        @"last_rear_snapshot": (_lastRearSnapshotPath ? _lastRearSnapshotPath : @""),
        @"last_captured_photo": (_lastCapturedPhotoPath ? _lastCapturedPhotoPath : @""),
        @"torch_available": @(YES),
        @"speaker_available": @(YES),
        @"microphone_available": @(YES),
        @"left_eye_params": ProceduralEyeConfigToArray(_leftCurrentConfig),
        @"right_eye_params": ProceduralEyeConfigToArray(_rightCurrentConfig),
        @"edge_connected": (edgeSnap ? [edgeSnap objectForKey:@"connected"] : @(NO)),
        @"edge_endpoint": (edgeSnap ? [edgeSnap objectForKey:@"endpoint"] : @""),
        @"edge_last_provider": (_edgeLastProvider ? [[_edgeLastProvider copy] autorelease] : @""),
        @"edge_last_latency": (_edgeLastLatency ? [[_edgeLastLatency copy] autorelease] : @{}),
        @"edge_last_speech": (_edgeLastSpeech ? [[_edgeLastSpeech copy] autorelease] : @""),
        @"edge_last_error": (edgeSnap ? [edgeSnap objectForKey:@"last_error"] : @""),
        @"identity_cached": @([persCopy count] > 0),
        @"personality": persCopy,
        @"mood": moodCopy,
        @"identity_synced_at": @(syncedAt),
        @"behaviour": [self getBehaviourStatus]
    };
}

- (void)viewDidUnload {
    if (_clockTimer) { [_clockTimer invalidate]; _clockTimer = nil; }
    if (_blinkTimer) { [_blinkTimer invalidate]; _blinkTimer = nil; }
    if (_saccadeTimer) { [_saccadeTimer invalidate]; _saccadeTimer = nil; }
    if (_waveTimer) { [_waveTimer invalidate]; _waveTimer = nil; }
    if (_pruneTimer) { [_pruneTimer invalidate]; _pruneTimer = nil; }
    if (_reactionTimer) { [_reactionTimer invalidate]; _reactionTimer = nil; }
    if (_standbyWatchdogTimer) { [_standbyWatchdogTimer invalidate]; _standbyWatchdogTimer = nil; }
    if (_antiBlankTimer) { [_antiBlankTimer invalidate]; _antiBlankTimer = nil; }
    if (_obstructionTimer) { [_obstructionTimer invalidate]; _obstructionTimer = nil; }
    if (_rearFlipTimer) { [_rearFlipTimer invalidate]; _rearFlipTimer = nil; }
    if (_behaviourTickTimer) { [_behaviourTickTimer invalidate]; _behaviourTickTimer = nil; }
    _obstructionActive = NO;
    _obstructionRetryCount = 0;
    _rearFlipRetryCount = 0;
    _proximityEpisodeGen++;
    [self stopProximityMonitor];
    [self stopWakeListener];
    [super viewDidUnload];
}

- (void)dealloc {
    BOOL wasActiveController = (g_viewController == self);
    if (wasActiveController) {
        g_viewController = nil;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _observersAdded = NO;
    [self stopProximityMonitor];
    [self stopWakeListener];
    if (_convTimingMutexInit) {
        pthread_mutex_destroy(&_convTimingMutex);
        _convTimingMutexInit = NO;
    }
    if (_wakeResponseTimer) {
        [_wakeResponseTimer invalidate];
        _wakeResponseTimer = nil;
    }
    if (_wakeRingBuffer) {
        free(_wakeRingBuffer);
        _wakeRingBuffer = NULL;
    }

    if (_micMeterTimer) {
        [_micMeterTimer invalidate];
        _micMeterTimer = nil;
    }
    if (_motionManager) {
        [_motionManager stopAccelerometerUpdates];
        [_motionManager release];
        _motionManager = nil;
    }
    if (_behaviourTickTimer) {
        [_behaviourTickTimer invalidate];
        _behaviourTickTimer = nil;
    }
    if (_motionQueue) {
        [_motionQueue cancelAllOperations];
        [_motionQueue release];
        _motionQueue = nil;
    }
    if (_audioPlayer) {
        if ([_audioPlayer isPlaying]) [_audioPlayer stop];
        _audioPlayer.delegate = nil;
        [_audioPlayer release];
        _audioPlayer = nil;
    }
    [self cleanupCurrentTTSFile];
    if (_proceduralDisplayLink) {
        [_proceduralDisplayLink invalidate];
        _proceduralDisplayLink = nil;
    }
    if (_interpolationCompletion) {
        [_interpolationCompletion release];
        _interpolationCompletion = nil;
    }
    [_bgView release];
    [_statusBarPill release];
    [_connectionLabel release];
    [_clockLabel release];
    [_batteryLabel release];
    [_leftSocket release];
    [_rightSocket release];
    [_eyeContainer release];
    [_leftEye release];
    [_rightEye release];
    [_scanlineOverlay release];
    [_waveformContainer release];
    for (int i = 0; i < 5; i++) [_waveBars[i] release];
    [_thoughtCard release];
    [_statusDot release];
    [_statusTitleLabel release];
    [_statusSubtitleLabel release];
    [_hudMetaLabel release];
    if (_edgeClient) {
        _edgeClient.delegate = nil;
        [_edgeClient disconnect];
        [_edgeClient release];
        _edgeClient = nil;
    }
    [_edgeLastSpeech release];
    _edgeLastSpeech = nil;
    [_edgeLastProvider release];
    _edgeLastProvider = nil;
    [_edgeLastLatency release];
    _edgeLastLatency = nil;
    [_cachedPersonality release];
    _cachedPersonality = nil;
    [_cachedMood release];
    _cachedMood = nil;
    [_cachedPreferences release];
    _cachedPreferences = nil;
    [_clockTimer invalidate];
    [_blinkTimer invalidate];
    [_saccadeTimer invalidate];
    [_waveTimer invalidate];
    [_pruneTimer invalidate];
    if (_reactionTimer) {
        [_reactionTimer invalidate];
        _reactionTimer = nil;
    }
    if (_standbyWatchdogTimer) {
        [_standbyWatchdogTimer invalidate];
        _standbyWatchdogTimer = nil;
    }
    if (_antiBlankTimer) {
        [_antiBlankTimer invalidate];
        _antiBlankTimer = nil;
    }
    if (_obstructionTimer) {
        [_obstructionTimer invalidate];
        _obstructionTimer = nil;
    }
    if (_rearFlipTimer) {
        [_rearFlipTimer invalidate];
        _rearFlipTimer = nil;
    }
    _obstructionActive = NO;
    [self stopProximityMonitor];
    if (wasActiveController || !g_viewController) {
        EnsureProximityModeOnly(0);
        ApplyDisplayBacklightFactor(1.0f, 0.0f);
    }
    [_lastWakeReason release];
    _lastWakeReason = nil;
    [_activeCamera release];
    _activeCamera = nil;
    [_lastRearSnapshotPath release];
    _lastRearSnapshotPath = nil;
    [_lastCapturedPhotoPath release];
    _lastCapturedPhotoPath = nil;
    [_lastCriticalAlertType release];
    _lastCriticalAlertType = nil;
    [_launchTurnPrefix release];
    _launchTurnPrefix = nil;
    if (_audioTimeoutTimer) {
        [_audioTimeoutTimer invalidate];
        _audioTimeoutTimer = nil;
    }
    [_currentExpression release];
    if (_audioRecorder) {
        if ([_audioRecorder isRecording]) [_audioRecorder stop];
        _audioRecorder.delegate = nil;
        [_audioRecorder release];
        _audioRecorder = nil;
    }
    if (_audioRecordCompletion) {
        Block_release(_audioRecordCompletion);
        _audioRecordCompletion = nil;
    }
    [super dealloc];
}

@end

// ========================================================
// TCP COMMAND SERVER (Port 5000)
// ========================================================
@interface CompanionClientContext : NSObject {
@public
    int clientFd;
    int64_t generation;
    BOOL isClosed;
}
- (id)initWithFd:(int)fd generation:(int64_t)gen;
@end

@implementation CompanionClientContext
- (id)initWithFd:(int)fd generation:(int64_t)gen {
    self = [super init];
    if (self) {
        clientFd = fd;
        generation = gen;
        isClosed = NO;
    }
    return self;
}
@end

static int64_t g_connectionGeneration = 0;

static void SafeSendAndClose(CompanionClientContext *ctx, NSData *data) {
    if (!ctx) return;
    int fdToClose = -1;
    @synchronized(ctx) {
        if (!ctx->isClosed) {
            ctx->isClosed = YES;
            fdToClose = ctx->clientFd;
            ctx->clientFd = -1;
            if (fdToClose >= 0 && data && [data length] > 0) {
                const char *buf = (const char *)[data bytes];
                size_t remaining = (size_t)[data length];
                int attempts = 0;
                while (remaining > 0 && attempts++ < 100) {
                    ssize_t sent = send(fdToClose, buf, remaining, 0);
                    if (sent <= 0) {
                        if (sent < 0 && (errno == EINTR || errno == EAGAIN)) {
                            continue;
                        }
                        break;
                    }
                    buf += sent;
                    remaining -= sent;
                }
                if (remaining == 0) {
                    send(fdToClose, "\n", 1, 0);
                }
            }
            if (fdToClose >= 0) {
                close(fdToClose);
            }
        }
    }
}

static void *SocketServerThread(void *arg) {
    int server_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (server_fd < 0) return NULL;

    int opt = 1;
    setsockopt(server_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = INADDR_ANY;
    address.sin_port = htons(5000);

    if (bind(server_fd, (struct sockaddr *)&address, sizeof(address)) < 0) {
        close(server_fd);
        return NULL;
    }

    if (listen(server_fd, 5) < 0) {
        close(server_fd);
        return NULL;
    }

    NSLog(@"[Server] DeskCompanion socket server active on port 5000");

    while (1) {
        struct sockaddr_in client_addr;
        socklen_t client_len = sizeof(client_addr);
        int client_fd = accept(server_fd, (struct sockaddr *)&client_addr, &client_len);
        if (client_fd < 0) continue;

        // Network isolation filter: restrict ingress to loopback and private RFC1918 subnets
        uint32_t ip = ntohl(client_addr.sin_addr.s_addr);
        BOOL isLoopback = ((ip >> 24) == 127);
        BOOL isPrivate10 = ((ip >> 24) == 10);
        BOOL isPrivate172 = ((ip >> 20) == 0xAC1);
        BOOL isPrivate192 = ((ip >> 16) == 0xC0A8);
        if (!isLoopback && !isPrivate10 && !isPrivate172 && !isPrivate192) {
            close(client_fd);
            continue;
        }

        int nosigpipe = 1;
        setsockopt(client_fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof(nosigpipe));
        struct timeval tv;
        tv.tv_sec = 10;
        tv.tv_usec = 0;
        setsockopt(client_fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(client_fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        int64_t gen = OSAtomicIncrement64Barrier(&g_connectionGeneration);
        CompanionClientContext *ctx = [[CompanionClientContext alloc] initWithFd:client_fd generation:gen];

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSMutableData *readBuffer = [NSMutableData data];
            char chunk[1024];
            BOOL hasNewline = NO;
            size_t frameLen = 0;

            while (readBuffer.length < 16384) {
                ssize_t bytes_read = read(ctx->clientFd, chunk, sizeof(chunk));
                if (bytes_read <= 0) break;
                [readBuffer appendBytes:chunk length:bytes_read];
                const char *raw = (const char *)[readBuffer bytes];
                for (size_t i = 0; i < readBuffer.length; i++) {
                    if (raw[i] == '\n') {
                        hasNewline = YES;
                        frameLen = i;
                        break;
                    }
                }
                if (hasNewline) break;
            }

            if (readBuffer.length > 0) {
                if (!hasNewline) frameLen = readBuffer.length;
                NSData *jsonData = [NSData dataWithBytes:[readBuffer bytes] length:frameLen];
                NSDictionary *cmdDict = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
                NSMutableDictionary *response = [NSMutableDictionary dictionary];

                if (cmdDict && [cmdDict isKindOfClass:[NSDictionary class]]) {
                    // Command authorization validation
                    NSString *configuredToken = [[NSUserDefaults standardUserDefaults] stringForKey:@"PhysicalAgentAuthToken"];
                    if (!configuredToken || [configuredToken length] == 0) {
                        configuredToken = [[[NSProcessInfo processInfo] environment] objectForKey:@"PHYSICAL_AGENT_AUTH_TOKEN"];
                    }
                    if (configuredToken && [configuredToken length] > 0) {
                        id rawToken = [cmdDict objectForKey:@"token"];
                        NSString *token = [rawToken isKindOfClass:[NSString class]] ? (NSString *)rawToken : nil;
                        if (!token || ![token isEqualToString:configuredToken]) {
                            NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Command authentication required"};
                            NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                            SafeSendAndClose(ctx, errData);
                            [ctx release];
                            return;
                        }
                    }

                    BOOL handledAsynchronously = NO;

                    BOOL hasConfiguredToken = (configuredToken && [configuredToken length] > 0);
                    if (!hasConfiguredToken && !isLoopback) {
                        NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Loopback or configured token required for sensitive commands"};
                        NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                        SafeSendAndClose(ctx, errData);
                        [ctx release];
                        return;
                    }

                    NSString *valErr = nil;
                    NSString *valDetails = nil;
                    NSString *command = PAValidateCommandPayload(cmdDict, &valErr, &valDetails);
                    if (!command) {
                        NSDictionary *errResp = @{
                            @"status": @"error",
                            @"error": valErr ? valErr : @"invalid_command",
                            @"details": valDetails ? valDetails : @"command validation failed"
                        };
                        NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                        SafeSendAndClose(ctx, errData);
                        [ctx release];
                        return;
                    }

                    if ([command isEqualToString:@"ping"]) {
                        [response setObject:@"pong" forKey:@"status"];
                        if (g_viewController) [response addEntriesFromDictionary:[g_viewController getTelemetry]];
                    } else if ([command isEqualToString:@"vibrate"]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) [g_viewController registerUserActivityWithReason:@"remote_command"];
                        });
                        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
                        [response setObject:@"vibrated" forKey:@"status"];
                    } else if ([command isEqualToString:@"sound"]) {
                        NSString *soundName = [cmdDict objectForKey:@"name"];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController playSoundNamed:soundName];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:(soundName ? soundName : @"") forKey:@"sound"];
                    } else if ([command isEqualToString:@"play_audio"]) {
                        NSString *audioPath = [cmdDict objectForKey:@"path"];
                        NSString *soundName = [cmdDict objectForKey:@"name"];
                        if (soundName && !audioPath) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    [g_viewController registerUserActivityWithReason:@"remote_command"];
                                    [g_viewController playSoundNamed:soundName];
                                }
                            });
                            [response setObject:@"ok" forKey:@"status"];
                            [response setObject:soundName forKey:@"sound"];
                        } else if (audioPath) {
                            __block BOOL started = NO;
                            dispatch_sync(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    started = [g_viewController playAudioFilePath:audioPath];
                                    if (started) [g_viewController registerUserActivityWithReason:@"remote_command"];
                                }
                            });
                            if (started) {
                                [response setObject:@"ok" forKey:@"status"];
                                [response setObject:audioPath forKey:@"path"];
                            } else {
                                [response setObject:@"failed" forKey:@"status"];
                                [response setObject:@"playback_error_or_file_missing" forKey:@"error"];
                            }
                        } else {
                            [response setObject:@"missing_parameter" forKey:@"error"];
                            [response setObject:@"'path' or 'name' parameter required" forKey:@"details"];
                        }
                    } else if ([command isEqualToString:@"expression"]) {
                        NSString *exp = [cmdDict objectForKey:@"name"];
                        id durObj = [cmdDict objectForKey:@"duration"];
                        NSTimeInterval dur = (durObj && [durObj respondsToSelector:@selector(doubleValue)]) ? [durObj doubleValue] : 0.28;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController setExpression:exp duration:dur];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:(exp ? exp : @"") forKey:@"expression"];
                    } else if ([command isEqualToString:@"look_at"]) {
                        id xObj = [cmdDict objectForKey:@"x"];
                        id yObj = [cmdDict objectForKey:@"y"];
                        id durObj = [cmdDict objectForKey:@"duration"];
                        CGFloat x = (xObj && [xObj respondsToSelector:@selector(floatValue)]) ? [xObj floatValue] : 0.0f;
                        CGFloat y = (yObj && [yObj respondsToSelector:@selector(floatValue)]) ? [yObj floatValue] : 0.0f;
                        NSTimeInterval dur = (durObj && [durObj respondsToSelector:@selector(doubleValue)]) ? [durObj doubleValue] : 0.22;
                        if (isnan(x) || isinf(x)) x = 0.0f;
                        if (isnan(y) || isinf(y)) y = 0.0f;
                        x = ClampF(x, -1.0f, 1.0f);
                        y = ClampF(y, -1.0f, 1.0f);
                        if (isnan(dur) || isinf(dur) || dur < 0.0) dur = 0.22;
                        dur = fmin(dur, 60.0);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController lookAtX:x y:y duration:dur];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:@(x) forKey:@"x"];
                        [response setObject:@(y) forKey:@"y"];
                    } else if ([command isEqualToString:@"procedural_eye_params"]) {
                        NSArray *leftArr = [cmdDict objectForKey:@"left"];
                        NSArray *rightArr = [cmdDict objectForKey:@"right"];
                        id durObj = [cmdDict objectForKey:@"duration"];
                        NSTimeInterval dur = (durObj && [durObj respondsToSelector:@selector(doubleValue)]) ? [durObj doubleValue] : 0.28;
                        if (isnan(dur) || isinf(dur) || dur < 0.0) dur = 0.28;
                        dur = fmin(dur, 60.0);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController setProceduralParamsLeft:leftArr right:rightArr duration:dur];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"scanlines"]) {
                        id opObj = [cmdDict objectForKey:@"opacity"];
                        CGFloat op = (opObj && [opObj respondsToSelector:@selector(floatValue)]) ? [opObj floatValue] : 0.12f;
                        if (isnan(op) || isinf(op)) op = 0.12f;
                        op = ClampF(op, 0.0f, 0.40f);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController setScanlineOpacity:op];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:@(op) forKey:@"scanlines"];
                    } else if ([command isEqualToString:@"status"]) {
                        NSString *title = [cmdDict objectForKey:@"title"];
                        NSString *subtitle = [cmdDict objectForKey:@"subtitle"];
                        if (!title && [cmdDict objectForKey:@"text"]) {
                            title = [cmdDict objectForKey:@"text"];
                        }
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController setStatusTitle:title subtitle:subtitle];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"speaking"]) {
                        id en = [cmdDict objectForKey:@"enable"];
                        if (!en || ![en isKindOfClass:[NSNumber class]] || CFGetTypeID((CFTypeRef)en) != CFBooleanGetTypeID()) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                            [response setObject:@"'enable' parameter must be a JSON boolean (true or false)" forKey:@"details"];
                        } else {
                            BOOL isSpk = [en boolValue];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    [g_viewController registerUserActivityWithReason:@"remote_command"];
                                    [g_viewController setSpeaking:isSpk];
                                }
                            });
                            [response setObject:@"ok" forKey:@"status"];
                        }
                    } else if ([command isEqualToString:@"zen"]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController toggleZenMode];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"orientation"]) {
                        NSString *orientStr = [cmdDict objectForKey:@"orientation"];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            UIInterfaceOrientation targetOrient = UIInterfaceOrientationPortrait;
                            if ([orientStr isEqualToString:@"landscape_left"]) targetOrient = UIInterfaceOrientationLandscapeLeft;
                            else if ([orientStr isEqualToString:@"landscape_right"] || [orientStr isEqualToString:@"landscape"]) targetOrient = UIInterfaceOrientationLandscapeRight;
                            else if ([orientStr isEqualToString:@"upside_down"]) targetOrient = UIInterfaceOrientationPortraitUpsideDown;
                            else targetOrient = UIInterfaceOrientationPortrait;

                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController setAppOrientation:targetOrient];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:(orientStr ? orientStr : @"portrait") forKey:@"orientation"];
                    } else if ([command isEqualToString:@"reduced_motion"]) {
                        id en = [cmdDict objectForKey:@"enable"];
                        if (!en || ![en isKindOfClass:[NSNumber class]] || CFGetTypeID((CFTypeRef)en) != CFBooleanGetTypeID()) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                            [response setObject:@"'enable' parameter must be a JSON boolean (true or false)" forKey:@"details"];
                        } else {
                            BOOL red = [en boolValue];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    [g_viewController registerUserActivityWithReason:@"remote_command"];
                                    [g_viewController setReducedMotion:red];
                                }
                            });
                            [response setObject:@"ok" forKey:@"status"];
                            [response setObject:@(red) forKey:@"reduced_motion"];
                        }
                    } else if ([command isEqualToString:@"blink"]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController blink];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"torch"]) {
                        id en = [cmdDict objectForKey:@"enable"];
                        if (!en || ![en isKindOfClass:[NSNumber class]] || CFGetTypeID((CFTypeRef)en) != CFBooleanGetTypeID()) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                            [response setObject:@"'enable' parameter must be a JSON boolean (true or false)" forKey:@"details"];
                        } else {
                            BOOL torchOn = [en boolValue];
                            __block BOOL ok = NO;
                            dispatch_sync(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    [g_viewController registerUserActivityWithReason:@"remote_command"];
                                    ok = [g_viewController setTorch:torchOn];
                                }
                            });
                            if (ok) {
                                [response setObject:@"ok" forKey:@"status"];
                                [response setObject:@(torchOn) forKey:@"torch"];
                            } else {
                                [response setObject:@"failed" forKey:@"status"];
                                [response setObject:@"hardware_unavailable" forKey:@"error"];
                            }
                        }
                    } else if ([command isEqualToString:@"brightness"]) {
                        id lvl = [cmdDict objectForKey:@"level"];
                        float level = [lvl respondsToSelector:@selector(floatValue)] ? [lvl floatValue] : 0.5f;
                        if (isnan(level) || isinf(level)) level = 0.7f;
                        level = ClampF(level, 0.0f, 1.0f);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController setActiveBrightness:level];
                            }
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:@(level) forKey:@"brightness"];
                    } else if ([command isEqualToString:@"wake"]) {
                        NSString *reason = [cmdDict objectForKey:@"reason"];
                        if (!reason || ![reason isKindOfClass:[NSString class]]) reason = @"remote_wake";
                        __block BOOL applied = NO;
                        dispatch_sync(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:reason];
                                applied = YES;
                            }
                        });
                        if (applied) {
                            [response setObject:@"ok" forKey:@"status"];
                            [response setObject:@"active" forKey:@"power_state"];
                        } else {
                            [response setObject:@"failed" forKey:@"status"];
                            [response setObject:@"controller_unavailable" forKey:@"error"];
                        }
                    } else if ([command isEqualToString:@"sleep"]) {
                        NSString *mode = [cmdDict objectForKey:@"mode"];
                        MonolithPowerState targetState = ([mode isKindOfClass:[NSString class]] && [mode isEqualToString:@"ambient"])
                            ? MonolithPowerStateAmbientIdle
                            : MonolithPowerStateObsidianStandby;
                        __block BOOL applied = NO;
                        dispatch_sync(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController transitionToPowerState:targetState reason:@"remote_sleep"];
                                applied = YES;
                            }
                        });
                        if (applied) {
                            [response setObject:@"ok" forKey:@"status"];
                            [response setObject:(targetState == MonolithPowerStateAmbientIdle ? @"ambient_idle" : @"obsidian_standby") forKey:@"power_state"];
                        } else {
                            [response setObject:@"failed" forKey:@"status"];
                            [response setObject:@"controller_unavailable" forKey:@"error"];
                        }
                    } else if ([command isEqualToString:@"standby_config"]) {
                        id idleObj = [cmdDict objectForKey:@"idle_timeout"];
                        id standbyObj = [cmdDict objectForKey:@"standby_timeout"];
                        NSTimeInterval idleSec = (idleObj && [idleObj respondsToSelector:@selector(doubleValue)]) ? [idleObj doubleValue] : 60.0;
                        NSTimeInterval standbySec = (standbyObj && [standbyObj respondsToSelector:@selector(doubleValue)]) ? [standbyObj doubleValue] : 180.0;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) [g_viewController configureStandbyIdleTimeout:idleSec standbyTimeout:standbySec];
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"set_proximity_mode"]) {
                        id modeObj = [cmdDict objectForKey:@"mode"];
                        int mode = (modeObj && [modeObj respondsToSelector:@selector(intValue)]) ? [modeObj intValue] : 3;
                        if (mode < 0 || mode > 3) mode = 3;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) [g_viewController setProximityMode:mode];
                        });
                        [response setObject:@"ok" forKey:@"status"];
                        [response setObject:@(mode) forKey:@"mode"];
                    } else if ([command isEqualToString:@"snapshot"]) {
                        handledAsynchronously = YES;
                        NSString *cam = [cmdDict objectForKey:@"camera"];
                        if (!cam || ![cam isKindOfClass:[NSString class]]) cam = @"back";

                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController takeSnapshot:cam completion:^(NSString *path, NSUInteger size, NSError *err) {
                                    NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                    if (path) {
                                        [resp setObject:@"ok" forKey:@"status"];
                                        [resp setObject:path forKey:@"path"];
                                        [resp setObject:@(size) forKey:@"size"];
                                        [resp setObject:cam forKey:@"camera"];
                                    } else {
                                        [resp setObject:@"failed" forKey:@"status"];
                                        if (err) [resp setObject:[err localizedDescription] forKey:@"error"];
                                    }
                                    NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                        SafeSendAndClose(ctx, data);
                                        [ctx release];
                                    });
                                }];
                            } else {
                                NSMutableDictionary *resp = [NSMutableDictionary dictionaryWithObject:@"controller_unavailable" forKey:@"error"];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            }
                        });
                    } else if ([command isEqualToString:@"probe_luminance"]) {
                        handledAsynchronously = YES;
                        NSString *cam = [cmdDict objectForKey:@"camera"];
                        if (!cam || ![cam isKindOfClass:[NSString class]] || (![cam isEqualToString:@"front"] && ![cam isEqualToString:@"back"])) {
                            cam = @"front";
                        }

                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController captureFrameAndMeasureLuminanceForCamera:cam saveFile:NO completion:^(NSString *path, NSUInteger size, float meanLuminance, NSError *err) {
                                    NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                    if (!err && meanLuminance >= 0.0f) {
                                        [resp setObject:@"ok" forKey:@"status"];
                                        [resp setObject:cam forKey:@"camera"];
                                        [resp setObject:@(meanLuminance) forKey:@"luminance"];
                                        [resp setObject:@(meanLuminance <= 0.12f) forKey:@"obstructed"];
                                    } else {
                                        [resp setObject:@"failed" forKey:@"status"];
                                        if (err) [resp setObject:[err localizedDescription] forKey:@"error"];
                                    }
                                    NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                        SafeSendAndClose(ctx, data);
                                        [ctx release];
                                    });
                                }];
                            } else {
                                NSMutableDictionary *resp = [NSMutableDictionary dictionaryWithObject:@"controller_unavailable" forKey:@"error"];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            }
                        });
                    } else if ([command isEqualToString:@"record_audio"]) {
                        handledAsynchronously = YES;
                        NSTimeInterval duration = 3.0;
                        id durObj = [cmdDict objectForKey:@"duration"];
                        if (durObj && [durObj respondsToSelector:@selector(doubleValue)]) {
                            duration = [durObj doubleValue];
                        }
                        if (duration <= 0.0) duration = 3.0;
                        else if (duration < 0.1) duration = 0.1;
                        else if (duration > 30.0) duration = 30.0;

                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController registerUserActivityWithReason:@"remote_command"];
                                [g_viewController recordAudioDuration:duration completion:^(NSString *path, NSUInteger size, NSError *err) {
                                    NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                    if (path) {
                                        [resp setObject:@"ok" forKey:@"status"];
                                        [resp setObject:path forKey:@"path"];
                                        [resp setObject:@(size) forKey:@"size"];
                                        [resp setObject:@(duration) forKey:@"duration"];
                                    } else {
                                        [resp setObject:@"failed" forKey:@"status"];
                                        if (err) [resp setObject:[err localizedDescription] forKey:@"error"];
                                    }
                                    NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                        SafeSendAndClose(ctx, data);
                                        [ctx release];
                                    });
                                }];
                            } else {
                                NSMutableDictionary *resp = [NSMutableDictionary dictionaryWithObject:@"controller_unavailable" forKey:@"error"];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            }
                        });
                    } else if ([command isEqualToString:@"screenshot"]) {
                        handledAsynchronously = YES;
                        NSString *shotId = [[NSProcessInfo processInfo] globallyUniqueString];
                        NSString *savePath = [NSString stringWithFormat:@"/tmp/companion_screen_%@.png", shotId];

                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) {
                                [g_viewController captureScreenToPath:savePath completion:^(NSString *path, NSUInteger size, NSError *err) {
                                    NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                    if (path) {
                                        [resp setObject:@"ok" forKey:@"status"];
                                        [resp setObject:path forKey:@"path"];
                                        [resp setObject:@(size) forKey:@"size"];
                                    } else {
                                        [resp setObject:@"failed" forKey:@"status"];
                                        if (err) [resp setObject:[err localizedDescription] forKey:@"error"];
                                    }
                                    NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                        SafeSendAndClose(ctx, data);
                                        [ctx release];
                                    });
                                }];
                            } else {
                                NSMutableDictionary *resp = [NSMutableDictionary dictionaryWithObject:@"controller_unavailable" forKey:@"error"];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            }
                        });
                    } else if ([command isEqualToString:@"edge_connect"]) {
                        if (!hasConfiguredToken && !isLoopback) {
                            NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Loopback or configured token required for edge_connect"};
                            NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                            SafeSendAndClose(ctx, errData);
                            [ctx release];
                            return;
                        }
                        NSString *urlStr = [cmdDict objectForKey:@"url"];
                        NSString *edgeToken = [cmdDict objectForKey:@"edge_token"];
                        NSDictionary *edgePrefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.physicalagent.edge.plist"];
#if PA_STAGING_BUILD
                        NSString *defaultUrl = @PA_STAGING_EDGE_URL;
                        NSString *requestedHost = (urlStr && [urlStr isKindOfClass:[NSString class]] && [urlStr length] > 0)
                            ? [[[NSURL URLWithString:urlStr] host] lowercaseString]
                            : nil;
                        NSString *stagingHost = [[[NSURL URLWithString:defaultUrl] host] lowercaseString];
                        NSString *plistStagingToken = [edgePrefs objectForKey:@"edge_token_staging"];
                        const char *stagingErrReason = "unknown";
                        if (PAStagingValidateEdgeConnect(requestedHost ? [requestedHost UTF8String] : NULL,
                                                         stagingHost ? [stagingHost UTF8String] : NULL,
                                                         ([edgeToken isKindOfClass:[NSString class]] ? [edgeToken UTF8String] : NULL),
                                                         ([plistStagingToken isKindOfClass:[NSString class]] ? [plistStagingToken UTF8String] : NULL),
                                                         &stagingErrReason)) {
                            urlStr = defaultUrl;
                            edgeToken = plistStagingToken;
                        } else {
                            NSString *errCodeStr = [NSString stringWithUTF8String:stagingErrReason];
                            NSLog(@"[EdgeWS] ERROR: Staging edge_connect rejected (%@).", errCodeStr);
                            [response setObject:@"error" forKey:@"status"];
                            [response setObject:errCodeStr forKey:@"error"];
                            urlStr = nil;
                            edgeToken = nil;
                        }
#else
                        NSString *defaultUrl = [edgePrefs objectForKey:@"edge_url"];
                        if (![defaultUrl isKindOfClass:[NSString class]] || [defaultUrl length] == 0) {
                            defaultUrl = @"wss://tars-physical-agent-edge.saurabhkumar22-comp.workers.dev/ws?session=iphone4s-primary";
                        }
                        if (!urlStr || ![urlStr isKindOfClass:[NSString class]] || [urlStr length] == 0) {
                            urlStr = defaultUrl;
                        }
                        if (![edgeToken isKindOfClass:[NSString class]] || [edgeToken length] == 0) {
                            NSString *targetHost = [[[NSURL URLWithString:urlStr] host] lowercaseString];
                            NSString *trustedHost = [[[NSURL URLWithString:defaultUrl] host] lowercaseString];
                            if (targetHost && trustedHost && [targetHost isEqualToString:trustedHost]) {
                                edgeToken = [edgePrefs objectForKey:@"edge_token"];
                            } else {
                                edgeToken = nil;
                            }
                        }
#endif
                        if (urlStr) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (g_viewController) {
                                    [g_viewController connectEdgeURL:urlStr token:([edgeToken isKindOfClass:[NSString class]] ? edgeToken : nil)];
                                }
                            });
                            [response setObject:@"ok" forKey:@"status"];
                            [response setObject:urlStr forKey:@"url"];
                        }
                    } else if ([command isEqualToString:@"edge_disconnect"]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (g_viewController) [g_viewController disconnectEdge];
                        });
                        [response setObject:@"ok" forKey:@"status"];
                    } else if ([command isEqualToString:@"edge_set_voice"]) {
                        NSString *speaker = [cmdDict objectForKey:@"speaker"];
                        if (!speaker || ![speaker isKindOfClass:[NSString class]] || [speaker length] == 0) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                        } else {
                            handledAsynchronously = YES;
                            NSString *speakerCopy = [speaker copy];
                            [ctx retain];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                if (g_viewController && [g_viewController setEdgeVoiceSpeaker:speakerCopy]) {
                                    [resp setObject:@"ok" forKey:@"status"];
                                    [resp setObject:speakerCopy forKey:@"speaker"];
                                } else {
                                    [resp setObject:@"failed" forKey:@"status"];
                                    [resp setObject:@"edge_not_connected" forKey:@"error"];
                                }
                                [speakerCopy release];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            });
                        }
                    } else if ([command isEqualToString:@"edge_status"]) {
                        if (!hasConfiguredToken && !isLoopback) {
                            NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Loopback or configured token required for edge_status"};
                            NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                            SafeSendAndClose(ctx, errData);
                            [ctx release];
                            return;
                        }
                        handledAsynchronously = YES;
                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSMutableDictionary *resp = [NSMutableDictionary dictionaryWithObject:@"ok" forKey:@"status"];
                            if (g_viewController) {
                                NSDictionary *edgeInfo = [g_viewController getEdgeStatus];
                                if (edgeInfo) [resp addEntriesFromDictionary:edgeInfo];
                            }
                            NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                SafeSendAndClose(ctx, data);
                                [ctx release];
                            });
                        });
                    } else if ([command isEqualToString:@"edge_turn"]) {
                        NSString *text = [cmdDict objectForKey:@"text"];
                        id withVisionObj = [cmdDict objectForKey:@"with_vision"];
                        BOOL withVision = (withVisionObj && [withVisionObj respondsToSelector:@selector(boolValue)]) ? [withVisionObj boolValue] : NO;
                        id camObj = [cmdDict objectForKey:@"camera"];
                        NSString *cam = [camObj isKindOfClass:[NSString class]] ? camObj : nil;
                        if (!text || ![text isKindOfClass:[NSString class]] || [text length] == 0) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                        } else {
                            handledAsynchronously = YES;
                            NSString *textCopy = [[text copy] autorelease];
                            NSString *camCopy = [[cam copy] autorelease];
                            [ctx retain];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                if (g_viewController && [g_viewController sendEdgeTurnText:textCopy withVision:withVision camera:camCopy]) {
                                    [resp setObject:@"ok" forKey:@"status"];
                                } else {
                                    [resp setObject:@"failed" forKey:@"status"];
                                    [resp setObject:@"edge_not_connected" forKey:@"error"];
                                }
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            });
                        }
                    } else if ([command isEqualToString:@"wake_listen"]) {
                        BOOL hasConfiguredToken = (configuredToken && [configuredToken length] > 0);
                        if (!hasConfiguredToken && !isLoopback) {
                            NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Loopback or configured token required for wake_listen"};
                            NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                            SafeSendAndClose(ctx, errData);
                            [ctx release];
                            return;
                        }
                        id enObj = [cmdDict objectForKey:@"enabled"];
                        handledAsynchronously = YES;
                        [enObj retain];
                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                            if (g_viewController) {
                                if (enObj && [enObj respondsToSelector:@selector(boolValue)]) {
                                    [g_viewController setWakeListenEnabled:[enObj boolValue]];
                                }
                                [resp setObject:@"ok" forKey:@"status"];
                                [resp setObject:@([g_viewController wakeListenEnabled]) forKey:@"wake_listen_enabled"];
                                [resp setObject:@([g_viewController wakeListeningActive]) forKey:@"wake_listening_active"];
                            } else {
                                [resp setObject:@"failed" forKey:@"status"];
                                [resp setObject:@"controller_unavailable" forKey:@"error"];
                            }
                            if (enObj) [enObj release];
                            NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                SafeSendAndClose(ctx, data);
                                [ctx release];
                            });
                        });
                    } else if ([command isEqualToString:@"edge_voice_turn"]) {
                        if (!hasConfiguredToken && !isLoopback) {
                            NSDictionary *errResp = @{@"status": @"error", @"error": @"unauthorized", @"message": @"Loopback or configured token required for edge_voice_turn"};
                            NSData *errData = [NSJSONSerialization dataWithJSONObject:errResp options:0 error:nil];
                            SafeSendAndClose(ctx, errData);
                            [ctx release];
                            return;
                        }
                        id durObj = [cmdDict objectForKey:@"duration"];
                        NSTimeInterval dur = (durObj && [durObj respondsToSelector:@selector(doubleValue)]) ? [durObj doubleValue] : 3.0;
                        id withVisionObj = [cmdDict objectForKey:@"with_vision"];
                        BOOL withVision = (withVisionObj && [withVisionObj respondsToSelector:@selector(boolValue)]) ? [withVisionObj boolValue] : NO;
                        handledAsynchronously = YES;
                        [ctx retain];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                            if (g_viewController && [g_viewController startEdgeVoiceTurnWithDuration:dur withVision:withVision]) {
                                [resp setObject:@"ok" forKey:@"status"];
                            } else {
                                [resp setObject:@"failed" forKey:@"status"];
                                [resp setObject:@"edge_not_connected" forKey:@"error"];
                            }
                            NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                SafeSendAndClose(ctx, data);
                                [ctx release];
                            });
                        });
                    } else if ([command isEqualToString:@"behaviour_event"]) {
                        NSString *ev = [cmdDict objectForKey:@"event"];
                        if (!ev || ![ev isKindOfClass:[NSString class]] || [ev length] == 0) {
                            [response setObject:@"invalid_parameter" forKey:@"error"];
                        } else {
                            handledAsynchronously = YES;
                            NSString *evCopy = [ev copy];
                            [ctx retain];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                NSMutableDictionary *resp = [NSMutableDictionary dictionary];
                                BOOL ok = g_viewController ? [g_viewController triggerBehaviourEventNamed:evCopy] : NO;
                                [resp setObject:(ok ? @"ok" : @"failed") forKey:@"status"];
                                if (!ok) [resp setObject:@"unknown_event" forKey:@"error"];
                                if (g_viewController) [resp setObject:[g_viewController getBehaviourStatus] forKey:@"behaviour"];
                                [evCopy release];
                                NSData *data = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
                                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                    SafeSendAndClose(ctx, data);
                                    [ctx release];
                                });
                            });
                        }
                    } else if ([command isEqualToString:@"telemetry"]) {
                        [response setObject:@"ok" forKey:@"status"];
                        if (g_viewController) [response addEntriesFromDictionary:[g_viewController getTelemetry]];
                    } else {
                        [response setObject:@"unknown_command" forKey:@"error"];
                    }

                    if (!handledAsynchronously) {
                        NSData *respData = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
                        SafeSendAndClose(ctx, respData);
                    }
                } else {
                    [response setObject:@"invalid_json" forKey:@"error"];
                    NSData *respData = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
                    SafeSendAndClose(ctx, respData);
                }
            } else {
                SafeSendAndClose(ctx, nil);
            }
            [ctx release];
        });
    }
    return NULL;
}

// ========================================================
// APPLICATION DELEGATE
// ========================================================
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) DeskCompanionViewController *viewController;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.viewController = [[[DeskCompanionViewController alloc] init] autorelease];
    self.window.rootViewController = self.viewController;
    [self.window makeKeyAndVisible];

    pthread_t thread;
    pthread_create(&thread, NULL, SocketServerThread, NULL);

    return YES;
}

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url sourceApplication:(NSString *)sourceApplication annotation:(id)annotation {
    return YES;
}

- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    return UIInterfaceOrientationMaskAll;
}

- (void)applicationWillTerminate:(UIApplication *)application {
    UnloadBKSProximityBridge();
}

- (void)dealloc {
    UnloadBKSProximityBridge();
    [_window release];
    [_viewController release];
    [super dealloc];
}

@end

int main(int argc, char *argv[]) {
    signal(SIGPIPE, SIG_IGN);
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
