/*
 * GMLiquidGlassUI.m
 *
 * Apple HIG iOS 26/27 Liquid Glass 1:1 Redesign Engine for Google Maps iOS (26.38.1).
 *
 * Rebuilds Google Maps' Material 3 / ZEN / GDS / QTM / OGL / GMSNav UI chrome
 * to match Apple Maps iOS 26/27 Liquid Glass pixel-for-pixel:
 *   - Native UIGlassEffect (iOS 26/27) with graceful system material fallback (iOS 16-25)
 *   - Continuous 120fps detached-to-fullscreen Liquid Glass bottom sheets
 *   - Seamless translucent collection cells & inset grouped cards (zero white bands)
 *   - Circular interactive Liquid Glass floating map controls & systemBlue Directions FAB
 *   - Single-layer Liquid Glass category filter chips (MDCShapeMediator cleared, exact visibleAreaInsets)
 *   - Apple Maps vertical circular icon badges (clean 54pt blue disc, zero broken halo over text)
 *   - Apple Maps Placesheet & Directions pills (systemBlue primary, systemGreen Start/Go, translucent blue secondary)
 *   - Segmented Liquid Glass travel mode capsule with spring-sliding glass pill (no teal underline)
 *   - Compact 2-tab floating Liquid Glass bottom bar (Contribute tab removed, QTMButton white box eliminated)
 *   - Floating Liquid Glass active turn-by-turn navigation top maneuver banner, right controls & bottom ETA tray
 *   - Authentic Apple Maps SF Symbols across tabs, map controls, actions, travel modes, chips & nav chrome
 *
 * The live Google Map canvas, tiles, POI pins, navigation camera, Vietnam
 * two-wheeler routing, and sideload sign-in persistence remain 100% intact.
 *
 * Compiled with -fno-objc-arc for exact Objective-C swizzling ownership safety.
 */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdatomic.h>
#import <math.h>
#import <string.h>

#import "GMLiquidGlassMath.h"
#import "GMLiquidGlassUI.h"

static os_log_t gGlassLog = NULL;
static atomic_int gGlassInstalledHooks = 0;

/* Associated object keys */
static const void *const kGMGlassBackdropKey = &kGMGlassBackdropKey;
static const void *const kGMGlassFullnessKey = &kGMGlassFullnessKey;
static const void *const kGMButtonToneKey = &kGMButtonToneKey;
static const void *const kGMTabGlassCapsuleKey = &kGMTabGlassCapsuleKey;
static const void *const kGMTabSelectionLensKey = &kGMTabSelectionLensKey;
static const void *const kGMModeSelectionPillKey = &kGMModeSelectionPillKey;
static const void *const kGMVerticalBadgeDiscKey = &kGMVerticalBadgeDiscKey;
static const void *const kGMSymbolAppliedKey = &kGMSymbolAppliedKey;

static const NSInteger kGMTagGlassBackdrop = 0x676D676C; /* 'gmgl' */
static const NSInteger kGMTagFullnessLayer = 0x676D6662; /* 'gmfb' */
static const NSInteger kGMTagBadgeDisc     = 0x676D6264; /* 'gmbd' */
static const NSInteger kGMTagModeLens      = 0x676D6D6C; /* 'gmml' */

typedef NS_ENUM(NSInteger, GMButtonTone) {
    GMButtonToneUnknown = 0,
    GMButtonToneGlassNeutral = 1,
    GMButtonTonePrimaryBlue = 2,
    GMButtonToneSecondaryBlue = 3,
    GMButtonToneStartGreen = 4,
    GMButtonToneExitRed = 5,
};

/* -------------------------------------------------------------------------- */
/* Safe Swizzling Utilities (Strict Type Encoding Verification)               */
/* -------------------------------------------------------------------------- */

static BOOL GMGlassReplaceInstance(Class cls,
                                   SEL sel,
                                   const char *expectedTypes,
                                   IMP newIMP,
                                   IMP *outOrigIMP) {
    if (cls == Nil || sel == NULL || newIMP == NULL || outOrigIMP == NULL) {
        return NO;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        return NO;
    }
    const char *actualTypes = method_getTypeEncoding(m);
    if (expectedTypes != NULL && (actualTypes == NULL || strcmp(actualTypes, expectedTypes) != 0)) {
        os_log_error(gGlassLog,
                     "Skip -[%s %s]: type mismatch actual=%s expected=%s",
                     class_getName(cls), sel_getName(sel),
                     actualTypes ? actualTypes : "(null)", expectedTypes);
        return NO;
    }
    IMP existingIMP = method_getImplementation(m);
    if (existingIMP == NULL || existingIMP == newIMP) {
        return NO;
    }
    *outOrigIMP = existingIMP;
    if (!class_addMethod(cls, sel, newIMP, actualTypes)) {
        *outOrigIMP = method_setImplementation(m, newIMP);
    }
    atomic_fetch_add(&gGlassInstalledHooks, 1);
    return YES;
}

static BOOL GMGlassReplaceClass(Class cls,
                                SEL sel,
                                const char *expectedTypes,
                                IMP newIMP,
                                IMP *outOrigIMP) {
    if (cls == Nil) {
        return NO;
    }
    Class meta = object_getClass((id)cls);
    if (meta == Nil) {
        return NO;
    }
    return GMGlassReplaceInstance(meta, sel, expectedTypes, newIMP, outOrigIMP);
}

/* -------------------------------------------------------------------------- */
/* Native iOS 26/27 UIGlassEffect & Apple HIG Dynamic Color System            */
/* -------------------------------------------------------------------------- */

static BOOL GMHasNativeUIGlassEffect(void) {
    static BOOL sHasGlass = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = NSClassFromString(@"UIGlassEffect");
        sHasGlass = (cls != Nil && [cls respondsToSelector:@selector(effectWithStyle:)]);
    });
    return sHasGlass;
}

static UIVisualEffect *GMCreateGlassEffect(NSInteger style, BOOL interactive, UIColor *tintColor) {
    if (GMHasNativeUIGlassEffect()) {
        Class cls = NSClassFromString(@"UIGlassEffect");
        id eff = ((id (*)(id, SEL, NSInteger))objc_msgSend)(cls, @selector(effectWithStyle:), style);
        if (eff != nil) {
            if ([eff respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(eff, @selector(setInteractive:), interactive);
            }
            if (tintColor != nil && [eff respondsToSelector:@selector(setTintColor:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(eff, @selector(setTintColor:), tintColor);
            }
            return (UIVisualEffect *)eff;
        }
    }
    UIBlurEffectStyle fallback = interactive
                                     ? UIBlurEffectStyleSystemChromeMaterial
                                     : UIBlurEffectStyleSystemUltraThinMaterial;
    return [UIBlurEffect effectWithStyle:fallback];
}

static UIColor *GMAppleFullnessBackdropColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.110 green:0.110 blue:0.118 alpha:1.0]; /* #1C1C1E */
            }
            return [UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1.0]; /* #F2F2F7 */
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleInsetCardColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.11];
            }
            return [UIColor colorWithWhite:1.0 alpha:0.74];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleFieldFillColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.12];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.07];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleSecondaryPillColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [[UIColor systemBlueColor] colorWithAlphaComponent:0.22];
            }
            return [[UIColor systemBlueColor] colorWithAlphaComponent:0.14];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleTabLensColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.18];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.08];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleModeTrackTintColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.09];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.06];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleModeSelectedPillColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.26];
            }
            return [UIColor colorWithWhite:1.0 alpha:0.88];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleGreenGoColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithRed:0.204 green:0.780 blue:0.349 alpha:1.0] retain]; /* #34C759 */
    });
    return sColor;
}

static UIColor *GMAppleRedExitColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.961 green:0.435 blue:0.412 alpha:1.0]; /* Apple Maps coral-red */
            }
            return [UIColor systemRedColor];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleNavManeuverTintColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.055 green:0.075 blue:0.105 alpha:0.56];
            }
            return [UIColor colorWithRed:0.095 green:0.125 blue:0.165 alpha:0.76];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleGlassHairlineColor(CGFloat alpha) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:1.0 alpha:alpha];
        }
        return [UIColor colorWithWhite:0.0 alpha:alpha * 0.45];
    }];
}

/* -------------------------------------------------------------------------- */
/* RGBA Extraction & Semantic Color Classifiers                               */
/* -------------------------------------------------------------------------- */

static BOOL GMExtractRGBA(UIColor *color, UITraitCollection *traits,
                          CGFloat *outR, CGFloat *outG, CGFloat *outB, CGFloat *outA) {
    if (color == nil || color == [UIColor clearColor]) {
        return NO;
    }
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![resolved getWhite:&w alpha:&a]) {
            return NO;
        }
        r = g = b = w;
    }
    *outR = r; *outG = g; *outB = b; *outA = a;
    return YES;
}

static BOOL GMColorMatchesOpaqueNeutral(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!GMExtractRGBA(color, traits, &r, &g, &b, &a)) {
        return NO;
    }
    return gm_glass_is_opaque_neutral_surface(r, g, b, a);
}

static BOOL GMColorMatchesChromaticCTA(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!GMExtractRGBA(color, traits, &r, &g, &b, &a)) {
        return NO;
    }
    return gm_glass_is_chromatic_cta_color(r, g, b, a);
}

static BOOL GMColorMatchesGoogleSecondary(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!GMExtractRGBA(color, traits, &r, &g, &b, &a)) {
        return NO;
    }
    return gm_glass_is_google_tinted_secondary(r, g, b, a);
}

static BOOL GMColorMatchesDestructiveRed(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!GMExtractRGBA(color, traits, &r, &g, &b, &a)) {
        return NO;
    }
    return gm_glass_is_destructive_red(r, g, b, a);
}

static BOOL GMColorMatchesGoogleTealForeground(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!GMExtractRGBA(color, traits, &r, &g, &b, &a)) {
        return NO;
    }
    return gm_glass_is_google_teal_foreground(r, g, b, a);
}

/* -------------------------------------------------------------------------- */
/* Apple Maps SF Symbols Engine                                               */
/* -------------------------------------------------------------------------- */

static UIImage *GMSFSymbolImage(NSString *primaryName,
                                NSString *fallbackName,
                                CGFloat pointSize,
                                UIImageSymbolWeight weight) {
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:weight];
    UIImage *img = primaryName ? [UIImage systemImageNamed:primaryName withConfiguration:cfg] : nil;
    if (img == nil && fallbackName != nil) {
        img = [UIImage systemImageNamed:fallbackName withConfiguration:cfg];
    }
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static NSString *GMJoinedLabelHint(UIView *view) {
    NSMutableString *buf = [NSMutableString string];
    if (view.accessibilityLabel.length > 0) {
        [buf appendString:view.accessibilityLabel];
        [buf appendString:@" "];
    }
    if (view.accessibilityIdentifier.length > 0) {
        [buf appendString:view.accessibilityIdentifier];
        [buf appendString:@" "];
    }
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)view;
        NSString *t = [b titleForState:UIControlStateNormal];
        if (t.length == 0) {
            t = b.currentTitle;
        }
        if (t.length == 0 && b.titleLabel.text.length > 0) {
            t = b.titleLabel.text;
        }
        if (t.length > 0) {
            [buf appendString:t];
            [buf appendString:@" "];
        }
    }
    /* Inspect shallow UILabel children (e.g. MDCChipView._titleLabel, AZConcreteChipView._verticalTitleLabel) */
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:[UILabel class]]) {
            NSString *txt = ((UILabel *)sub).text;
            if (txt.length > 0) {
                [buf appendString:txt];
                [buf appendString:@" "];
            }
        } else if ([sub isKindOfClass:[UIButton class]]) {
            NSString *t = ((UIButton *)sub).currentTitle ?: ((UIButton *)sub).titleLabel.text;
            if (t.length > 0) {
                [buf appendString:t];
                [buf appendString:@" "];
            }
        }
    }
    return [buf lowercaseString];
}

static BOOL GMStringContainsAny(NSString *haystack, NSArray<NSString *> *needles) {
    if (haystack.length == 0) {
        return NO;
    }
    for (NSString *n in needles) {
        if ([haystack rangeOfString:n].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

/* Maps Google Maps localized button/chip titles & accessibility labels to Apple Maps SF Symbols. */
static NSString *GMAppleSymbolForHint(NSString *hint, NSString **outFallback) {
    if (outFallback != NULL) {
        *outFallback = nil;
    }
    if (hint.length == 0) {
        return nil;
    }
    if (GMStringContainsAny(hint, @[@"chỉ đường", @"direction", @"tuyến đường", @"route"])) {
        if (outFallback) *outFallback = @"arrow.triangle.turn.up.right.diamond.fill";
        return @"arrow.trianglehead.turn.up.right.diamond.fill";
    }
    if (GMStringContainsAny(hint, @[@"bắt đầu", @"start nav", @"bắt đầu đi", @"đi ngay"])) {
        return @"location.fill";
    }
    if (GMStringContainsAny(hint, @[@"vị trí của tôi", @"my location", @"vị trí hiện tại", @"định vị", @"recenter", @"re-center"])) {
        return @"location.fill";
    }
    if (GMStringContainsAny(hint, @[@"loại bản đồ", @"lớp bản đồ", @"map type", @"layers"])) {
        return @"square.3.layers.3d";
    }
    if (GMStringContainsAny(hint, @[@"tổng quan", @"overview"])) {
        if (outFallback) *outFallback = @"map";
        return @"point.topleft.down.to.point.bottomright.curvepath";
    }
    if (GMStringContainsAny(hint, @[@"tắt tiếng", @"muted", @"mute"])) {
        return @"speaker.slash.fill";
    }
    if (GMStringContainsAny(hint, @[@"âm thanh", @"giọng nói", @"sound", @"voice", @"audio"])) {
        return @"speaker.wave.2.fill";
    }
    if (GMStringContainsAny(hint, @[@"báo cáo", @"report", @"sự cố", @"vấn đề"])) {
        return @"exclamationmark.bubble.fill";
    }
    if (GMStringContainsAny(hint, @[@"gọi", @"call", @"điện thoại"])) {
        return @"phone.fill";
    }
    if (GMStringContainsAny(hint, @[@"trang web", @"website", @"web"])) {
        return @"safari.fill";
    }
    if (GMStringContainsAny(hint, @[@"chia sẻ", @"share"])) {
        return @"square.and.arrow.up";
    }
    if (GMStringContainsAny(hint, @[@"thêm điểm dừng", @"add stop"])) {
        return @"plus.circle.fill";
    }
    if (GMStringContainsAny(hint, @[@"lưu", @"save"])) {
        return @"bookmark.fill";
    }
    if (GMStringContainsAny(hint, @[@"đóng", @"close", @"dismiss"])) {
        return @"xmark";
    }
    if (GMStringContainsAny(hint, @[@"quay lại", @"back"])) {
        return @"chevron.backward";
    }
    if (GMStringContainsAny(hint, @[@"tùy chọn", @"bộ lọc", @"options", @"filter"])) {
        return @"slider.horizontal.3";
    }
    if (GMStringContainsAny(hint, @[@"thông báo", @"notification", @"alert"])) {
        return @"bell";
    }
    if (GMStringContainsAny(hint, @[@"tìm kiếm", @"search"])) {
        return @"magnifyingglass";
    }
    if (GMStringContainsAny(hint, @[@"dòng thời", @"timeline"])) {
        return @"clock.arrow.circlepath";
    }
    if (GMStringContainsAny(hint, @[@"bản đồ", @"maps"])) {
        return @"map.fill";
    }
    if (GMStringContainsAny(hint, @[@"thêm địa điểm", @"add place"])) {
        return @"mappin.and.ellipse";
    }
    if (GMStringContainsAny(hint, @[@"cập nhật", @"chỉnh sửa", @"edit", @"update"])) {
        return @"pencil";
    }
    if (GMStringContainsAny(hint, @[@"đánh giá", @"review"])) {
        return @"square.and.pencil";
    }
    if (GMStringContainsAny(hint, @[@"thêm ảnh", @"add photo", @"photo"])) {
        return @"camera.fill";
    }
    if (GMStringContainsAny(hint, @[@"nhà hàng", @"restaurant", @"quán ăn"])) {
        return @"fork.knife";
    }
    if (GMStringContainsAny(hint, @[@"cà phê", @"coffee", @"cafe"])) {
        return @"cup.and.saucer.fill";
    }
    if (GMStringContainsAny(hint, @[@"xăng", @"gas", @"nhiên liệu"])) {
        return @"fuelpump.fill";
    }
    if (GMStringContainsAny(hint, @[@"tạp hóa", @"siêu thị", @"grocer", @"market"])) {
        return @"cart.fill";
    }
    if (GMStringContainsAny(hint, @[@"atm", @"ngân hàng", @"bank"])) {
        return @"banknote.fill";
    }
    if (GMStringContainsAny(hint, @[@"khách sạn", @"hotel"])) {
        return @"bed.double.fill";
    }
    if (GMStringContainsAny(hint, @[@"thuốc", @"pharmac"])) {
        return @"cross.case.fill";
    }
    if (GMStringContainsAny(hint, @[@"mua sắm", @"shopping"])) {
        return @"bag.fill";
    }
    if (GMStringContainsAny(hint, @[@"đỗ xe", @"parking"])) {
        return @"parkingsign.circle.fill";
    }
    if (hint.length <= 16 && GMStringContainsAny(hint, @[@"thêm", @"more", @"khác"])) {
        return @"ellipsis";
    }
    return nil;
}

static void GMApplyAppleSymbolToButtonIfMatched(UIButton *btn,
                                                NSString *hint,
                                                CGFloat ptSize,
                                                UIImageSymbolWeight weight) {
    if (btn == nil || hint.length == 0) {
        return;
    }
    /* Only replace icons on buttons that actually carry an image (avoid adding icons to text-only links). */
    BOOL hasExistingImage = (btn.currentImage != nil || [btn imageForState:UIControlStateNormal] != nil);
    if (@available(iOS 15.0, *)) {
        if (!hasExistingImage && btn.configuration != nil && btn.configuration.image != nil) {
            hasExistingImage = YES;
        }
    }
    if (!hasExistingImage) {
        return;
    }
    NSString *fallback = nil;
    NSString *symName = GMAppleSymbolForHint(hint, &fallback);
    if (symName == nil) {
        return;
    }
    NSString *prev = objc_getAssociatedObject(btn, kGMSymbolAppliedKey);
    if ([prev isEqualToString:symName]) {
        return;
    }
    UIImage *sym = GMSFSymbolImage(symName, fallback, ptSize, weight);
    if (sym == nil) {
        return;
    }
    objc_setAssociatedObject(btn, kGMSymbolAppliedKey, symName, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (@available(iOS 15.0, *)) {
        if (btn.configuration != nil) {
            UIButtonConfiguration *cfg = [[btn.configuration copy] autorelease];
            cfg.image = sym;
            btn.configuration = cfg;
            return;
        }
    }
    [btn setImage:sym forState:UIControlStateNormal];
    [btn setImage:sym forState:UIControlStateHighlighted];
}

/* -------------------------------------------------------------------------- */
/* Haptics & Spring Physics                                                   */
/* -------------------------------------------------------------------------- */

static void GMTriggerLightHaptic(void) {
    if (![NSThread isMainThread]) {
        return;
    }
    static UIImpactFeedbackGenerator *sGen = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sGen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    });
    [sGen impactOccurredWithIntensity:0.55];
}

static void GMApplySpringHighlight(UIView *view, BOOL highlighted) {
    if (view == nil) {
        return;
    }
    if (highlighted) {
        GMTriggerLightHaptic();
    }
    CGAffineTransform target = highlighted
                                   ? CGAffineTransformMakeScale(0.94, 0.94)
                                   : CGAffineTransformIdentity;
    [UIView animateWithDuration:0.26
                          delay:0.0
         usingSpringWithDamping:0.74
          initialSpringVelocity:0.4
                        options:(UIViewAnimationOptionBeginFromCurrentState |
                                 UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
                         view.transform = target;
                     }
                     completion:nil];
}

/* -------------------------------------------------------------------------- */
/* Shared Glass Backdrop, Shadow Stripper & Material Backing Neutralizer      */
/* -------------------------------------------------------------------------- */

static void GMStripMaterialShadows(UIView *view) {
    if (view == nil) {
        return;
    }
    view.layer.shadowOpacity = 0.0f;
    view.layer.shadowRadius = 0.0;
    view.layer.shadowPath = NULL;
    if ([view.layer respondsToSelector:@selector(setElevation:)]) {
        ((void (*)(id, SEL, double))objc_msgSend)(view.layer, @selector(setElevation:), 0.0);
    }
}

static UIVisualEffectView *GMEnsureGlassBackdropInRect(UIView *host,
                                                       CGRect targetFrame,
                                                       BOOL interactive,
                                                       UIColor *tintColor,
                                                       CGFloat cornerRadius) {
    if (host == nil || targetFrame.size.width < 12.0 || targetFrame.size.height < 12.0) {
        return nil;
    }
    UIVisualEffectView *glassView = objc_getAssociatedObject(host, kGMGlassBackdropKey);
    if (glassView == nil || glassView.superview != host) {
        UIVisualEffect *eff = GMCreateGlassEffect(0 /* Regular */, interactive, tintColor);
        glassView = [[[UIVisualEffectView alloc] initWithEffect:eff] autorelease];
        glassView.userInteractionEnabled = NO;
        glassView.tag = kGMTagGlassBackdrop;
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        [host insertSubview:glassView atIndex:0];
        objc_setAssociatedObject(host, kGMGlassBackdropKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (GMHasNativeUIGlassEffect()) {
        id eff = glassView.effect;
        if ([eff respondsToSelector:@selector(setTintColor:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(eff, @selector(setTintColor:), tintColor);
        }
    }
    if ([host.subviews firstObject] != glassView) {
        [host sendSubviewToBack:glassView];
    }
    if (!CGRectEqualToRect(glassView.frame, targetFrame)) {
        glassView.frame = targetFrame;
    }
    if (fabs(glassView.layer.cornerRadius - cornerRadius) > 0.25) {
        glassView.layer.cornerRadius = cornerRadius;
    }
    if (!GMHasNativeUIGlassEffect()) {
        glassView.layer.borderWidth = 0.5;
        glassView.layer.borderColor = GMAppleGlassHairlineColor(0.24).CGColor;
        glassView.contentView.backgroundColor = tintColor ?: [UIColor clearColor];
    }
    return glassView;
}

static UIVisualEffectView *GMEnsureGlassBackdrop(UIView *host,
                                                 BOOL interactive,
                                                 UIColor *tintColor,
                                                 CGFloat cornerRadius) {
    if (host == nil) {
        return nil;
    }
    return GMEnsureGlassBackdropInRect(host, host.bounds, interactive, tintColor, cornerRadius);
}

static void GMRemoveGlassBackdropIfAny(UIView *host) {
    if (host == nil) {
        return;
    }
    UIVisualEffectView *gv = objc_getAssociatedObject(host, kGMGlassBackdropKey);
    if (gv != nil) {
        [gv removeFromSuperview];
        objc_setAssociatedObject(host, kGMGlassBackdropKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

/* Extracts the original Material fill color from UIView, MDCShapeMediator,
 * MDCShapedShadowLayer, _backgroundColors dict, or UIButtonConfiguration. */
static UIColor *GMExtractMaterialFillColor(UIView *v) {
    if (v == nil) {
        return nil;
    }
    if (v.backgroundColor != nil && v.backgroundColor != [UIColor clearColor]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (GMExtractRGBA(v.backgroundColor, v.traitCollection, &r, &g, &b, &a) && a > 0.05) {
            return v.backgroundColor;
        }
    }
    Ivar shapedIvar = class_getInstanceVariable([v class], "_shapedLayer");
    if (shapedIvar != NULL) {
        id mediator = object_getIvar(v, shapedIvar);
        if (mediator != nil) {
            if ([mediator respondsToSelector:@selector(shapedBackgroundColor)]) {
                UIColor *sc = ((id (*)(id, SEL))objc_msgSend)(mediator, @selector(shapedBackgroundColor));
                if (sc != nil && sc != [UIColor clearColor]) {
                    return sc;
                }
            }
            Ivar colorLayerIvar = class_getInstanceVariable([mediator class], "_colorLayer");
            if (colorLayerIvar != NULL) {
                CAShapeLayer *cl = object_getIvar(mediator, colorLayerIvar);
                if ([cl isKindOfClass:[CAShapeLayer class]] && cl.fillColor != NULL) {
                    return [UIColor colorWithCGColor:cl.fillColor];
                }
            }
        }
    }
    if ([v.layer respondsToSelector:@selector(shapedBackgroundColor)]) {
        UIColor *sc = ((id (*)(id, SEL))objc_msgSend)(v.layer, @selector(shapedBackgroundColor));
        if (sc != nil && sc != [UIColor clearColor]) {
            return sc;
        }
    }
    Ivar bgDictIvar = class_getInstanceVariable([v class], "_backgroundColors");
    if (bgDictIvar != NULL) {
        NSDictionary *dict = object_getIvar(v, bgDictIvar);
        if ([dict isKindOfClass:[NSDictionary class]]) {
            UIColor *c = dict[@(UIControlStateNormal)];
            if ([c isKindOfClass:[UIColor class]] && c != [UIColor clearColor]) {
                return c;
            }
        }
    }
    if (@available(iOS 15.0, *)) {
        if ([v isKindOfClass:[UIButton class]]) {
            UIButtonConfiguration *cfg = ((UIButton *)v).configuration;
            if (cfg != nil && cfg.background.backgroundColor != nil &&
                cfg.background.backgroundColor != [UIColor clearColor]) {
                return cfg.background.backgroundColor;
            }
        }
    }
    if (v.layer.backgroundColor != NULL) {
        UIColor *lc = [UIColor colorWithCGColor:v.layer.backgroundColor];
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (GMExtractRGBA(lc, v.traitCollection, &r, &g, &b, &a) && a > 0.05) {
            return lc;
        }
    }
    return nil;
}

static GMButtonTone GMClassifyAndCacheButtonTone(UIView *v, UIColor *candidateColor, NSString *hint) {
    NSNumber *cached = objc_getAssociatedObject(v, kGMButtonToneKey);
    GMButtonTone existing = cached ? (GMButtonTone)[cached integerValue] : GMButtonToneUnknown;

    /* Title/accessibility semantics take highest priority for Start (Green) and Exit (Red). */
    if (GMStringContainsAny(hint, @[@"bắt đầu", @"start nav", @"bắt đầu đi", @"đi ngay"])) {
        if (existing != GMButtonToneStartGreen) {
            objc_setAssociatedObject(v, kGMButtonToneKey, @(GMButtonToneStartGreen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return GMButtonToneStartGreen;
    }
    if (GMStringContainsAny(hint, @[@"thoát", @"kết thúc", @"exit nav", @"end route"])) {
        if (existing != GMButtonToneExitRed) {
            objc_setAssociatedObject(v, kGMButtonToneKey, @(GMButtonToneExitRed), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return GMButtonToneExitRed;
    }
    if (existing != GMButtonToneUnknown && existing != GMButtonToneGlassNeutral) {
        return existing;
    }

    UIColor *col = candidateColor ?: GMExtractMaterialFillColor(v);
    GMButtonTone tone = existing;
    if (col != nil) {
        if (GMColorMatchesDestructiveRed(col, v.traitCollection)) {
            tone = GMButtonToneExitRed;
        } else if (GMColorMatchesChromaticCTA(col, v.traitCollection)) {
            tone = GMButtonTonePrimaryBlue;
        } else if (GMColorMatchesGoogleSecondary(col, v.traitCollection)) {
            tone = GMButtonToneSecondaryBlue;
        } else if (GMColorMatchesOpaqueNeutral(col, v.traitCollection)) {
            tone = GMButtonToneGlassNeutral;
        }
    }
    if (tone == GMButtonToneUnknown) {
        if (GMStringContainsAny(hint, @[@"chỉ đường", @"direction"])) {
            tone = GMButtonTonePrimaryBlue;
        } else {
            tone = GMButtonToneGlassNeutral;
        }
    }
    objc_setAssociatedObject(v, kGMButtonToneKey, @(tone), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return tone;
}

/* Clears ALL Material background layers (MDCShapeMediator, MDCShapedShadowLayer,
 * UIButtonConfiguration, QTMButton, Ripple/Ink, shadows) so ONLY our Liquid Glass shows. */
static void GMClearMaterialBackingLayers(UIView *v) {
    if (v == nil) {
        return;
    }
    v.backgroundColor = [UIColor clearColor];
    v.layer.backgroundColor = NULL;
    v.layer.borderWidth = 0.0;
    GMStripMaterialShadows(v);

    /* 1. MDCShapeMediator (_shapedLayer on MDCButton / MDCFloatingButton / MDCChipView) */
    Ivar shapedIvar = class_getInstanceVariable([v class], "_shapedLayer");
    if (shapedIvar != NULL) {
        id mediator = object_getIvar(v, shapedIvar);
        if (mediator != nil) {
            if ([mediator respondsToSelector:@selector(setShapedBackgroundColor:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(mediator, @selector(setShapedBackgroundColor:), [UIColor clearColor]);
            }
            if ([mediator respondsToSelector:@selector(setShapedBorderWidth:)]) {
                ((void (*)(id, SEL, double))objc_msgSend)(mediator, @selector(setShapedBorderWidth:), 0.0);
            }
            Ivar clIvar = class_getInstanceVariable([mediator class], "_colorLayer");
            if (clIvar != NULL) {
                CAShapeLayer *cl = object_getIvar(mediator, clIvar);
                if ([cl isKindOfClass:[CALayer class]]) {
                    cl.fillColor = NULL;
                    cl.strokeColor = NULL;
                    cl.hidden = YES;
                }
            }
            Ivar slIvar = class_getInstanceVariable([mediator class], "_shapeLayer");
            if (slIvar != NULL) {
                CAShapeLayer *sl = object_getIvar(mediator, slIvar);
                if ([sl isKindOfClass:[CALayer class]]) {
                    sl.fillColor = NULL;
                    sl.strokeColor = NULL;
                    sl.hidden = YES;
                }
            }
        }
    }

    /* 2. MDCShapedShadowLayer directly as v.layer */
    if ([v.layer respondsToSelector:@selector(setShapedBackgroundColor:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(v.layer, @selector(setShapedBackgroundColor:), [UIColor clearColor]);
    }
    if ([v.layer respondsToSelector:@selector(setShapedBorderWidth:)]) {
        ((void (*)(id, SEL, double))objc_msgSend)(v.layer, @selector(setShapedBorderWidth:), 0.0);
    }
    Ivar layerColorIvar = class_getInstanceVariable([v.layer class], "_colorLayer");
    if (layerColorIvar != NULL) {
        CAShapeLayer *cl = object_getIvar(v.layer, layerColorIvar);
        if ([cl isKindOfClass:[CALayer class]]) {
            cl.fillColor = NULL;
            cl.strokeColor = NULL;
            cl.hidden = YES;
        }
    }

    /* 3. Hide Google's partial M3CMaterialGlassEffectView if present (prevents double glass) */
    Ivar gEffIvar = class_getInstanceVariable([v class], "_glassEffectView");
    if (gEffIvar != NULL) {
        UIView *m3Glass = object_getIvar(v, gEffIvar);
        if ([m3Glass isKindOfClass:[UIView class]]) {
            m3Glass.hidden = YES;
            m3Glass.alpha = 0.0;
        }
    }

    if ([v respondsToSelector:@selector(setElevation:forState:)]) {
        ((void (*)(id, SEL, double, UIControlState))objc_msgSend)(v, @selector(setElevation:forState:), 0.0, UIControlStateNormal);
        ((void (*)(id, SEL, double, UIControlState))objc_msgSend)(v, @selector(setElevation:forState:), 0.0, UIControlStateHighlighted);
    }

    /* Hide any Material Shadow sublayers on v.layer */
    for (CALayer *subL in v.layer.sublayers) {
        const char *lcn = class_getName([subL class]);
        if (lcn != NULL && (strstr(lcn, "Shadow") != NULL || strstr(lcn, "MDCShape") != NULL)) {
            subL.hidden = YES;
            subL.shadowOpacity = 0.0f;
        }
    }

    /* 4. UIButton background image & UIButtonConfiguration (M3CButton / iOS 15+ UIButton) */
    if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if ([b backgroundImageForState:UIControlStateNormal] != nil) {
            [b setBackgroundImage:nil forState:UIControlStateNormal];
            [b setBackgroundImage:nil forState:UIControlStateHighlighted];
        }
        if (@available(iOS 15.0, *)) {
            UIButtonConfiguration *cfg = b.configuration;
            if (cfg != nil) {
                BOOL needsCfgFix = NO;
                if (cfg.background.backgroundColor != nil &&
                    ![cfg.background.backgroundColor isEqual:[UIColor clearColor]]) {
                    needsCfgFix = YES;
                }
                if (cfg.background.strokeWidth > 0.01 || cfg.background.visualEffect != nil) {
                    needsCfgFix = YES;
                }
                if (needsCfgFix) {
                    UIButtonConfiguration *copyCfg = [[cfg copy] autorelease];
                    copyCfg.background.backgroundColor = [UIColor clearColor];
                    copyCfg.background.strokeWidth = 0.0;
                    copyCfg.background.visualEffect = nil;
                    b.configuration = copyCfg;
                }
            }
        }
    }

    /* 5. Hide Material ripple / ink subviews */
    for (UIView *sub in v.subviews) {
        if (sub.tag == kGMTagGlassBackdrop || sub.tag == kGMTagFullnessLayer ||
            sub.tag == kGMTagBadgeDisc || sub.tag == kGMTagModeLens) {
            continue;
        }
        const char *cname = class_getName([sub class]);
        if (cname != NULL &&
            (strstr(cname, "Ripple") != NULL ||
             strstr(cname, "Ink") != NULL ||
             strstr(cname, "Shadow") != NULL)) {
            sub.hidden = YES;
        }
    }
}

static BOOL GMIsProtectedMapOrMediaView(UIView *v) {
    if (v == nil) {
        return YES;
    }
    if ([v isKindOfClass:[UIImageView class]] ||
        [v isKindOfClass:[UIControl class]] ||
        [v isKindOfClass:[UIVisualEffectView class]]) {
        return YES;
    }
    const char *name = class_getName([v class]);
    if (name == NULL) {
        return NO;
    }
    return (strstr(name, "MapView") != NULL ||
            strstr(name, "MTKView") != NULL ||
            strstr(name, "GMSVector") != NULL ||
            strstr(name, "Copyright") != NULL ||
            strstr(name, "ScaleBar") != NULL ||
            strstr(name, "MyLocation") != NULL ||
            strstr(name, "WKWebView") != NULL ||
            strstr(name, "Lottie") != NULL ||
            strstr(name, "Badge") != NULL ||
            strstr(name, "Avatar") != NULL ||
            strstr(name, "Grippy") != NULL ||
            strstr(name, "ContainmentSlice") != NULL ||
            strstr(name, "PKContainment") != NULL ||
            strstr(name, "InlineCardPromo") != NULL);
}

static void GMClearOpaqueNeutralBackgrounds(UIView *root, int depth) {
    if (root == nil || depth > 5) {
        return;
    }
    if (GMIsProtectedMapOrMediaView(root)) {
        return;
    }
    if (depth > 0 &&
        (objc_getAssociatedObject(root, kGMGlassFullnessKey) != nil ||
         objc_getAssociatedObject(root, kGMGlassBackdropKey) != nil)) {
        return;
    }
    if (GMColorMatchesOpaqueNeutral(root.backgroundColor, root.traitCollection)) {
        root.backgroundColor = [UIColor clearColor];
    }
    NSArray *subs = [root.subviews copy];
    for (UIView *sub in subs) {
        if (sub.tag == kGMTagGlassBackdrop || sub.tag == kGMTagFullnessLayer ||
            sub.tag == kGMTagBadgeDisc || sub.tag == kGMTagModeLens) {
            continue;
        }
        GMClearOpaqueNeutralBackgrounds(sub, depth + 1);
    }
    [subs release];
}

static BOOL GMViewHasGlassSheetAncestor(UIView *v) {
    UIView *cur = v.superview;
    int hops = 0;
    while (cur != nil && hops < 10) {
        if (objc_getAssociatedObject(cur, kGMGlassBackdropKey) != nil ||
            objc_getAssociatedObject(cur, kGMGlassFullnessKey) != nil) {
            return YES;
        }
        const char *n = class_getName([cur class]);
        if (n != NULL &&
            (strstr(n, "ZENDraggableCard") != NULL ||
             strstr(n, "ZENFullscreenCard") != NULL ||
             strstr(n, "GMSNavFooter") != NULL ||
             strstr(n, "OGLAccountMenu") != NULL)) {
            return YES;
        }
        cur = cur.superview;
        hops++;
    }
    return NO;
}

/* Recolors Google Maps Teal labels/images inside pills or cards to Apple systemBlue. */
static void GMRemapTealForegroundsToAppleBlue(UIView *root, int depth) {
    if (root == nil || depth > 3) {
        return;
    }
    if ([root isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)root;
        if (GMColorMatchesGoogleTealForeground(lbl.textColor, root.traitCollection)) {
            lbl.textColor = [UIColor systemBlueColor];
        }
    } else if ([root isKindOfClass:[UIImageView class]]) {
        if (GMColorMatchesGoogleTealForeground(root.tintColor, root.traitCollection)) {
            root.tintColor = [UIColor systemBlueColor];
        }
    } else if ([root isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)root;
        if (GMColorMatchesGoogleTealForeground(b.tintColor, root.traitCollection)) {
            b.tintColor = [UIColor systemBlueColor];
        }
        UIColor *tc = [b titleColorForState:UIControlStateNormal];
        if (GMColorMatchesGoogleTealForeground(tc, root.traitCollection)) {
            [b setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        }
    }
    for (UIView *sub in root.subviews) {
        GMRemapTealForegroundsToAppleBlue(sub, depth + 1);
    }
}

/* -------------------------------------------------------------------------- */
/* 1. Native Google Liquid Glass Feature Flags                                */
/* -------------------------------------------------------------------------- */

static BOOL (*orig_M3CLiquidGlass_avail)(id, SEL) = NULL;
static BOOL (*orig_M3CLiquidGlass_compute)(id, SEL) = NULL;
static BOOL (*orig_GRWStyle_liquidGlass)(id, SEL) = NULL;
static BOOL (*orig_GNP_liquidGlassSheet)(id, SEL) = NULL;

static BOOL hook_M3CLiquidGlass_avail(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_M3CLiquidGlass_avail;
    return GMHasNativeUIGlassEffect();
}

static BOOL hook_M3CLiquidGlass_compute(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_M3CLiquidGlass_compute;
    return GMHasNativeUIGlassEffect();
}

static BOOL hook_GRWStyle_liquidGlass(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_GRWStyle_liquidGlass;
    return GMHasNativeUIGlassEffect();
}

static BOOL hook_GNP_liquidGlassSheet(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_GNP_liquidGlassSheet;
    return GMHasNativeUIGlassEffect();
}

/* -------------------------------------------------------------------------- */
/* 2. Draggable & Fullscreen Bottom Sheets + Grabber (120fps Apple Morphing)  */
/* -------------------------------------------------------------------------- */

static void GMUpdateDraggableSheetGlass(UIView *cardView) {
    if (cardView == nil || cardView.bounds.size.width < 100.0 || cardView.bounds.size.height < 40.0) {
        return;
    }
    UIWindow *win = cardView.window;
    double winH = win ? win.bounds.size.height : [UIScreen mainScreen].bounds.size.height;
    double safeTop = win ? win.safeAreaInsets.top : 47.0;
    CGRect rectInWin = win ? [cardView convertRect:cardView.bounds toView:win] : cardView.frame;

    GMSheetGlassMetrics metrics = gm_glass_compute_sheet_metrics(
        rectInWin.origin.y, winH, safeTop);

    UIVisualEffectView *glassView = objc_getAssociatedObject(cardView, kGMGlassBackdropKey);
    UIView *fullnessView = objc_getAssociatedObject(cardView, kGMGlassFullnessKey);

    if (glassView == nil || glassView.superview != cardView) {
        UIVisualEffect *eff = GMCreateGlassEffect(0 /* Regular */, NO, nil);
        glassView = [[[UIVisualEffectView alloc] initWithEffect:eff] autorelease];
        glassView.userInteractionEnabled = NO;
        glassView.tag = kGMTagGlassBackdrop;
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        [cardView insertSubview:glassView atIndex:0];
        objc_setAssociatedObject(cardView, kGMGlassBackdropKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (fullnessView == nil || fullnessView.superview != cardView) {
        fullnessView = [[[UIView alloc] initWithFrame:cardView.bounds] autorelease];
        fullnessView.userInteractionEnabled = NO;
        fullnessView.tag = kGMTagFullnessLayer;
        fullnessView.backgroundColor = GMAppleFullnessBackdropColor();
        fullnessView.layer.cornerCurve = kCACornerCurveContinuous;
        fullnessView.clipsToBounds = YES;
        [cardView insertSubview:fullnessView aboveSubview:glassView];
        objc_setAssociatedObject(cardView, kGMGlassFullnessKey, fullnessView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ([cardView.subviews firstObject] != glassView) {
        [cardView sendSubviewToBack:fullnessView];
        [cardView sendSubviewToBack:glassView];
    }

    CGRect bounds = cardView.bounds;
    CGFloat hInset = (CGFloat)(metrics.horizontal_inset * 0.75); /* 6pt floating -> 0pt fullscreen */
    CGFloat bInset = (CGFloat)metrics.bottom_inset;
    CGRect glassFrame = CGRectMake(hInset, 0.0,
                                   fmax(0.0, bounds.size.width - hInset * 2.0),
                                   fmax(0.0, bounds.size.height - bInset));

    if (!CGRectEqualToRect(glassView.frame, glassFrame)) {
        glassView.frame = glassFrame;
        fullnessView.frame = glassFrame;
    }
    CGFloat radius = (CGFloat)metrics.corner_radius;
    if (fabs(glassView.layer.cornerRadius - radius) > 0.25) {
        glassView.layer.cornerRadius = radius;
        fullnessView.layer.cornerRadius = radius;
    }
    fullnessView.alpha = (CGFloat)metrics.fullness_alpha;

    Ivar scrollIvar = class_getInstanceVariable([cardView class], "_scrollableView");
    if (scrollIvar != NULL) {
        UIView *sv = object_getIvar(cardView, scrollIvar);
        if ([sv isKindOfClass:[UIView class]]) {
            sv.layer.cornerRadius = radius;
            sv.layer.cornerCurve = kCACornerCurveContinuous;
            sv.clipsToBounds = YES;
        }
    }

    if (!GMHasNativeUIGlassEffect()) {
        glassView.layer.borderWidth = 0.5;
        glassView.layer.borderColor = GMAppleGlassHairlineColor((CGFloat)metrics.specular_alpha).CGColor;
    }

    cardView.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(cardView);
    GMClearOpaqueNeutralBackgrounds(cardView, 0);
}

static void (*orig_ZENDraggableCardView_layout)(id, SEL) = NULL;
static void (*orig_ZENDraggableCardView_setFrame)(id, SEL, CGRect) = NULL;
static double (*orig_ZENDraggableCardView_cornerRadius)(id, SEL) = NULL;
static void (*orig_ZENDraggableCardView_setBg)(id, SEL, id) = NULL;
static void (*orig_ZENDraggableCardView_updateContentPos)(id, SEL, double) = NULL;
static void (*orig_ZENFullscreenCardView_layout)(id, SEL) = NULL;
static void (*orig_ZENCardHeaderView_layout)(id, SEL) = NULL;
static void (*orig_ZENCardHeaderView_updateDivider)(id, SEL) = NULL;

static void hook_ZENDraggableCardView_layout(id self, SEL _cmd) {
    orig_ZENDraggableCardView_layout(self, _cmd);
    GMUpdateDraggableSheetGlass((UIView *)self);
}

static void hook_ZENDraggableCardView_setFrame(id self, SEL _cmd, CGRect frame) {
    orig_ZENDraggableCardView_setFrame(self, _cmd, frame);
    GMUpdateDraggableSheetGlass((UIView *)self);
}

static double hook_ZENDraggableCardView_cornerRadius(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_ZENDraggableCardView_cornerRadius;
    return 38.0;
}

static void hook_ZENDraggableCardView_setBg(id self, SEL _cmd, id color) {
    (void)color;
    orig_ZENDraggableCardView_setBg(self, _cmd, [UIColor clearColor]);
}

static void hook_ZENDraggableCardView_updateContentPos(id self, SEL _cmd, double pos) {
    orig_ZENDraggableCardView_updateContentPos(self, _cmd, pos);
    GMUpdateDraggableSheetGlass((UIView *)self);
}

static void hook_ZENFullscreenCardView_layout(id self, SEL _cmd) {
    orig_ZENFullscreenCardView_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    UIVisualEffectView *gv = GMEnsureGlassBackdrop(v, NO, nil, 0.0);
    if (gv != nil) {
        UIView *full = objc_getAssociatedObject(v, kGMGlassFullnessKey);
        if (full == nil || full.superview != v) {
            full = [[[UIView alloc] initWithFrame:v.bounds] autorelease];
            full.userInteractionEnabled = NO;
            full.tag = kGMTagFullnessLayer;
            full.backgroundColor = GMAppleFullnessBackdropColor();
            full.alpha = 0.90;
            [v insertSubview:full aboveSubview:gv];
            objc_setAssociatedObject(v, kGMGlassFullnessKey, full, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            full.frame = v.bounds;
        }
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_ZENCardHeaderView_layout(id self, SEL _cmd) {
    orig_ZENCardHeaderView_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:[UIControl class]] &&
            sub.bounds.size.width >= 28.0 && sub.bounds.size.width <= 54.0 &&
            fabs(sub.bounds.size.width - sub.bounds.size.height) <= 8.0) {
            /* Do not add outer ring if sub is GDSAdaptableButton (handled cleanly on its _backgroundView). */
            const char *cn = class_getName([sub class]);
            if (cn != NULL && strcmp(cn, "GDSAdaptableButton") == 0) {
                continue;
            }
            GMClearMaterialBackingLayers(sub);
            GMEnsureGlassBackdrop(sub, YES, nil, sub.bounds.size.height * 0.5);
            if ([sub isKindOfClass:[UIButton class]]) {
                GMApplyAppleSymbolToButtonIfMatched((UIButton *)sub, GMJoinedLabelHint(sub), 16.0, UIImageSymbolWeightSemibold);
            }
        }
    }
}

static void hook_ZENCardHeaderView_updateDivider(id self, SEL _cmd) {
    orig_ZENCardHeaderView_updateDivider(self, _cmd);
    Ivar iv = class_getInstanceVariable([self class], "_headerDivider");
    if (iv != NULL) {
        UIView *div = object_getIvar(self, iv);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.28;
        }
    }
}

static void (*orig_GDSBottomSheet_layout)(id, SEL) = NULL;
static void (*orig_GDSBottomSheet_updateConfig)(id, SEL) = NULL;
static void (*orig_GDSBottomSheet_updateShadow)(id, SEL) = NULL;
static void (*orig_GDSGrippyView_layout)(id, SEL) = NULL;

static void hook_GDSBottomSheet_layout(id self, SEL _cmd) {
    orig_GDSBottomSheet_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
}

static void hook_GDSBottomSheet_updateConfig(id self, SEL _cmd) {
    orig_GDSBottomSheet_updateConfig(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
}

static void hook_GDSBottomSheet_updateShadow(id self, SEL _cmd) {
    orig_GDSBottomSheet_updateShadow(self, _cmd);
    GMStripMaterialShadows((UIView *)self);
}

static void hook_GDSGrippyView_layout(id self, SEL _cmd) {
    orig_GDSGrippyView_layout(self, _cmd);
    UIView *v = (UIView *)self;
    Ivar iv = class_getInstanceVariable([self class], "_grippyView");
    if (iv != NULL) {
        UIView *pill = object_getIvar(self, iv);
        if ([pill isKindOfClass:[UIView class]]) {
            CGFloat w = 36.0;
            CGFloat h = 5.0;
            pill.frame = CGRectMake((v.bounds.size.width - w) * 0.5, 7.0, w, h);
            pill.layer.cornerRadius = 2.5;
            pill.layer.cornerCurve = kCACornerCurveContinuous;
            pill.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                return (tc.userInterfaceStyle == UIUserInterfaceStyleDark)
                           ? [UIColor colorWithWhite:1.0 alpha:0.38]
                           : [UIColor colorWithWhite:0.0 alpha:0.22];
            }];
        }
    }
}

/* -------------------------------------------------------------------------- */
/* 3. Spring Motion Engine (ZENAnimationParameters + Kill Material Ripples)   */
/* -------------------------------------------------------------------------- */

static id (*orig_ZENAnim_initCurve)(id, SEL, double, NSInteger) = NULL;
static id (*orig_ZENAnim_initTiming)(id, SEL, double, id) = NULL;
static void (*orig_MDCRipple_begin)(id, SEL, CGPoint, BOOL, id) = NULL;
static void (*orig_MDCInk_begin)(id, SEL, CGPoint, id) = NULL;

static id hook_ZENAnim_initCurve(id self, SEL _cmd, double duration, NSInteger curve) {
    double springDur = gm_glass_spring_duration(duration);
    if (springDur >= 0.30 && orig_ZENAnim_initTiming != NULL) {
        UISpringTimingParameters *spring =
            [[[UISpringTimingParameters alloc] initWithDampingRatio:0.86] autorelease];
        return orig_ZENAnim_initTiming(self, @selector(initWithDuration:timingParameters:),
                                       springDur, spring);
    }
    return orig_ZENAnim_initCurve(self, _cmd, duration, curve);
}

static id hook_ZENAnim_initTiming(id self, SEL _cmd, double duration, id timing) {
    return orig_ZENAnim_initTiming(self, _cmd, gm_glass_spring_duration(duration), timing);
}

static void hook_MDCRipple_begin(id self, SEL _cmd, CGPoint pt, BOOL animated, id completion) {
    (void)self; (void)_cmd; (void)pt; (void)animated; (void)orig_MDCRipple_begin;
    if (completion != nil) {
        ((void (^)(void))completion)();
    }
}

static void hook_MDCInk_begin(id self, SEL _cmd, CGPoint pt, id completion) {
    (void)self; (void)_cmd; (void)pt; (void)orig_MDCInk_begin;
    if (completion != nil) {
        ((void (^)(void))completion)();
    }
}

/* -------------------------------------------------------------------------- */
/* 4. Search Bar, Category Chips & Vertical Circular Badges (Images 4 & 16!)  */
/* -------------------------------------------------------------------------- */

static void (*orig_AZOmniboxBg_layout)(id, SEL) = NULL;
static void (*orig_AZOmniboxBg_configure)(id, SEL, int) = NULL;
static void (*orig_GMDCOpenSearchBar_layout)(id, SEL) = NULL;
static void (*orig_AZChip_layout)(id, SEL) = NULL;
static void (*orig_AZChip_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_MDCChip_layout)(id, SEL) = NULL;
static void (*orig_MDCChip_updateBg)(id, SEL) = NULL;
static void (*orig_AZLabeledIcon_layout)(id, SEL) = NULL;
static void (*orig_AZDiscoveryShortcut_layout)(id, SEL) = NULL;

static void GMStyleSearchCapsule(UIView *v) {
    if (v == nil || v.bounds.size.height < 24.0) {
        return;
    }
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
    CGFloat radius = fmin(v.bounds.size.height * 0.5, 26.0);
    v.layer.cornerRadius = radius;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    GMEnsureGlassBackdrop(v, YES, nil, radius);
}

static void hook_AZOmniboxBg_layout(id self, SEL _cmd) {
    orig_AZOmniboxBg_layout(self, _cmd);
    GMStyleSearchCapsule((UIView *)self);
}

static void hook_AZOmniboxBg_configure(id self, SEL _cmd, int style) {
    orig_AZOmniboxBg_configure(self, _cmd, style);
    GMStyleSearchCapsule((UIView *)self);
}

static void hook_GMDCOpenSearchBar_layout(id self, SEL _cmd) {
    orig_GMDCOpenSearchBar_layout(self, _cmd);
    GMStyleSearchCapsule((UIView *)self);
}

static BOOL GMIsVerticalBadgeChip(UIControl *chip) {
    if (chip == nil) {
        return NO;
    }
    Ivar vLblIvar = class_getInstanceVariable([chip class], "_verticalTitleLabel");
    if (vLblIvar != NULL) {
        UILabel *vLbl = object_getIvar(chip, vLblIvar);
        if ([vLbl isKindOfClass:[UILabel class]] && !vLbl.hidden && vLbl.text.length > 0) {
            return YES;
        }
    }
    /* Tall square-ish badge with an icon on top and label underneath */
    if (chip.bounds.size.height >= 64.0 && chip.bounds.size.width <= 120.0) {
        return YES;
    }
    return NO;
}

static CGRect GMChipVisibleRect(UIControl *chip) {
    CGRect bounds = chip.bounds;
    Ivar insIvar = class_getInstanceVariable([chip class], "_currentVisibleAreaInsets");
    if (insIvar != NULL) {
        ptrdiff_t off = ivar_getOffset(insIvar);
        UIEdgeInsets insets;
        memcpy(&insets, ((const char *)chip) + off, sizeof(UIEdgeInsets));
        CGRect insetRect = UIEdgeInsetsInsetRect(bounds, insets);
        if (insetRect.size.width >= 24.0 && insetRect.size.height >= 20.0) {
            return insetRect;
        }
    }
    return bounds;
}

/* Styles vertical circular icon-above-label badges cleanly like Apple Maps
 * (54pt translucent blue disc strictly behind the icon, crisp label below!). */
static void GMStyleVerticalCircularBadge(UIView *host, UIImageView *iconView, NSString *hint) {
    if (host == nil) {
        return;
    }
    GMRemoveGlassBackdropIfAny(host);
    GMClearMaterialBackingLayers(host);

    /* Clear any pale cyan subview circle painted by Google behind the icon */
    for (UIView *sub in host.subviews) {
        if (sub.tag == kGMTagBadgeDisc || sub == iconView) {
            continue;
        }
        if ([sub isKindOfClass:[UILabel class]]) {
            GMRemapTealForegroundsToAppleBlue(sub, 0);
            continue;
        }
        if (GMColorMatchesGoogleSecondary(sub.backgroundColor, host.traitCollection) ||
            GMColorMatchesOpaqueNeutral(sub.backgroundColor, host.traitCollection)) {
            sub.backgroundColor = [UIColor clearColor];
            sub.layer.borderWidth = 0.0;
        }
    }

    CGFloat discSize = 52.0;
    CGPoint discCenter = CGPointMake(host.bounds.size.width * 0.5, 28.0);
    if (iconView != nil && !CGRectIsEmpty(iconView.frame)) {
        discCenter = iconView.center;
        discSize = fmax(48.0, fmin(58.0, fmax(iconView.bounds.size.width, iconView.bounds.size.height) + 20.0));
    }
    CGRect discFrame = CGRectMake(discCenter.x - discSize * 0.5,
                                  discCenter.y - discSize * 0.5,
                                  discSize, discSize);

    UIView *disc = objc_getAssociatedObject(host, kGMVerticalBadgeDiscKey);
    if (disc == nil || disc.superview != host) {
        disc = [[[UIView alloc] initWithFrame:discFrame] autorelease];
        disc.userInteractionEnabled = NO;
        disc.tag = kGMTagBadgeDisc;
        disc.layer.cornerCurve = kCACornerCurveContinuous;
        disc.clipsToBounds = YES;
        [host insertSubview:disc atIndex:0];
        objc_setAssociatedObject(host, kGMVerticalBadgeDiscKey, disc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([host.subviews firstObject] != disc) {
        [host sendSubviewToBack:disc];
    }
    disc.frame = discFrame;
    disc.layer.cornerRadius = discSize * 0.5;
    disc.backgroundColor = GMAppleSecondaryPillColor();

    if (iconView != nil) {
        iconView.tintColor = [UIColor systemBlueColor];
        NSString *fallback = nil;
        NSString *symName = GMAppleSymbolForHint(hint, &fallback);
        if (symName != nil) {
            NSString *prev = objc_getAssociatedObject(iconView, kGMSymbolAppliedKey);
            if (![prev isEqualToString:symName]) {
                UIImage *sym = GMSFSymbolImage(symName, fallback, 22.0, UIImageSymbolWeightMedium);
                if (sym != nil) {
                    objc_setAssociatedObject(iconView, kGMSymbolAppliedKey, symName, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    iconView.image = sym;
                    iconView.contentMode = UIViewContentModeCenter;
                }
            }
        }
    }
}

static void GMStyleLiquidGlassChip(UIControl *chip) {
    if (chip == nil || chip.bounds.size.height < 20.0 || chip.bounds.size.width < 24.0) {
        return;
    }
    NSString *hint = GMJoinedLabelHint(chip);

    /* Case A: Vertical circular icon+label badge (Timeline, Maps, Contribute shortcuts) */
    if (GMIsVerticalBadgeChip(chip)) {
        Ivar iv = class_getInstanceVariable([chip class], "_imageView");
        UIImageView *imgV = (iv != NULL) ? object_getIvar(chip, iv) : nil;
        GMStyleVerticalCircularBadge(chip, [imgV isKindOfClass:[UIImageView class]] ? imgV : nil, hint);
        return;
    }

    /* Case B: Horizontal pill chip (Category filters, Action bar chips, Saved collection pill) */
    UIColor *origColor = GMExtractMaterialFillColor(chip);
    GMButtonTone tone = GMClassifyAndCacheButtonTone(chip, origColor, hint);
    GMClearMaterialBackingLayers(chip);

    CGRect visibleRect = GMChipVisibleRect(chip);
    CGFloat radius = visibleRect.size.height * 0.5;

    /* Remove any stale vertical disc if cell was reused */
    UIView *staleDisc = objc_getAssociatedObject(chip, kGMVerticalBadgeDiscKey);
    if (staleDisc != nil) {
        [staleDisc removeFromSuperview];
        objc_setAssociatedObject(chip, kGMVerticalBadgeDiscKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    Ivar titleIvar = class_getInstanceVariable([chip class], "_titleLabel");
    UILabel *titleLbl = (titleIvar != NULL) ? object_getIvar(chip, titleIvar) : nil;
    Ivar imgIvar = class_getInstanceVariable([chip class], "_imageView");
    UIImageView *imgV = (imgIvar != NULL) ? object_getIvar(chip, imgIvar) : nil;

    if (tone == GMButtonToneStartGreen || tone == GMButtonTonePrimaryBlue || tone == GMButtonToneExitRed) {
        UIColor *solid = (tone == GMButtonToneStartGreen)
                             ? GMAppleGreenGoColor()
                             : ((tone == GMButtonToneExitRed) ? GMAppleRedExitColor() : [UIColor systemBlueColor]);
        GMEnsureGlassBackdropInRect(chip, visibleRect, YES, [solid colorWithAlphaComponent:0.92], radius);
        if ([titleLbl isKindOfClass:[UILabel class]]) {
            titleLbl.textColor = [UIColor whiteColor];
        }
        if ([imgV isKindOfClass:[UIImageView class]]) {
            imgV.tintColor = [UIColor whiteColor];
        }
    } else if (tone == GMButtonToneSecondaryBlue) {
        GMEnsureGlassBackdropInRect(chip, visibleRect, YES, GMAppleSecondaryPillColor(), radius);
        if ([titleLbl isKindOfClass:[UILabel class]]) {
            titleLbl.textColor = [UIColor systemBlueColor];
        }
        if ([imgV isKindOfClass:[UIImageView class]]) {
            imgV.tintColor = [UIColor systemBlueColor];
        }
    } else {
        UIColor *tint = chip.selected ? [[UIColor systemBlueColor] colorWithAlphaComponent:0.24] : nil;
        GMEnsureGlassBackdropInRect(chip, visibleRect, YES, tint, radius);
        if ([titleLbl isKindOfClass:[UILabel class]]) {
            titleLbl.textColor = chip.selected ? [UIColor systemBlueColor] : [UIColor labelColor];
        }
        if ([imgV isKindOfClass:[UIImageView class]]) {
            imgV.tintColor = chip.selected ? [UIColor systemBlueColor] : [UIColor labelColor];
        }
    }

    /* Swap chip leading icon to crisp Apple SF Symbol when matched */
    if ([imgV isKindOfClass:[UIImageView class]] && !imgV.hidden && imgV.image != nil) {
        NSString *fallback = nil;
        NSString *symName = GMAppleSymbolForHint(hint, &fallback);
        if (symName != nil) {
            NSString *prev = objc_getAssociatedObject(imgV, kGMSymbolAppliedKey);
            if (![prev isEqualToString:symName]) {
                UIImage *sym = GMSFSymbolImage(symName, fallback, 15.0, UIImageSymbolWeightMedium);
                if (sym != nil) {
                    objc_setAssociatedObject(imgV, kGMSymbolAppliedKey, symName, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    imgV.image = sym;
                }
            }
        }
    }

    /* Clear any stray opaque neutral background subviews */
    for (UIView *sub in chip.subviews) {
        if (sub.tag == kGMTagGlassBackdrop || sub == imgV || sub == titleLbl) {
            continue;
        }
        if (GMColorMatchesOpaqueNeutral(sub.backgroundColor, chip.traitCollection) ||
            GMColorMatchesGoogleSecondary(sub.backgroundColor, chip.traitCollection)) {
            sub.backgroundColor = [UIColor clearColor];
        }
    }
}

static void hook_AZChip_layout(id self, SEL _cmd) {
    orig_AZChip_layout(self, _cmd);
    GMStyleLiquidGlassChip((UIControl *)self);
}

static void hook_AZChip_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_AZChip_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_MDCChip_layout(id self, SEL _cmd) {
    orig_MDCChip_layout(self, _cmd);
    GMStyleLiquidGlassChip((UIControl *)self);
}

static void hook_MDCChip_updateBg(id self, SEL _cmd) {
    orig_MDCChip_updateBg(self, _cmd);
    GMStyleLiquidGlassChip((UIControl *)self);
}

static void hook_AZLabeledIcon_layout(id self, SEL _cmd) {
    orig_AZLabeledIcon_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    Ivar btnIvar = class_getInstanceVariable([self class], "_button");
    UIButton *btn = (btnIvar != NULL) ? object_getIvar(self, btnIvar) : nil;
    if ([btn isKindOfClass:[UIButton class]]) {
        GMStyleVerticalCircularBadge(btn, btn.imageView, GMJoinedLabelHint(btn));
    }
}

static void hook_AZDiscoveryShortcut_layout(id self, SEL _cmd) {
    orig_AZDiscoveryShortcut_layout(self, _cmd);
    UIView *v = (UIView *)self;
    Ivar bgImgIvar = class_getInstanceVariable([self class], "_backgroundColorImageView");
    if (bgImgIvar != NULL) {
        UIView *bgImg = object_getIvar(self, bgImgIvar);
        if ([bgImg isKindOfClass:[UIView class]]) {
            bgImg.hidden = YES;
        }
    }
    Ivar iconIvar = class_getInstanceVariable([self class], "_iconImageView");
    UIImageView *iconV = (iconIvar != NULL) ? object_getIvar(self, iconIvar) : nil;
    GMStyleVerticalCircularBadge(v, [iconV isKindOfClass:[UIImageView class]] ? iconV : nil, GMJoinedLabelHint(v));
}

/* -------------------------------------------------------------------------- */
/* 5. Floating Map Controls & FABs (Image 3 100% Fixed — True Liquid Glass!)  */
/* -------------------------------------------------------------------------- */

static void (*orig_MDCFloatingButton_layout)(id, SEL) = NULL;
static void (*orig_MDCButton_updateBg)(id, SEL) = NULL;
static void (*orig_M3CButton_layout)(id, SEL) = NULL;
static void (*orig_M3CButton_updateColors)(id, SEL) = NULL;
static void (*orig_M3CButton_updateShadows)(id, SEL) = NULL;
static void (*orig_M3CButton_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZCompassButton_layout)(id, SEL) = NULL;
static void (*orig_AZWeatherButton_layout)(id, SEL) = NULL;
static void (*orig_GDSCircularFAB_layout)(id, SEL) = NULL;
static void (*orig_GDSCircularFAB_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_GDSRectFAB_layout)(id, SEL) = NULL;
static void (*orig_GDSRectFAB_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZFABController_redraw)(id, SEL, id) = NULL;

static void GMStyleFloatingMapControl(UIView *btn, BOOL allowSymbolSwap) {
    if (btn == nil || btn.bounds.size.width < 24.0 || btn.bounds.size.height < 24.0) {
        return;
    }
    NSString *hint = GMJoinedLabelHint(btn);
    UIColor *origColor = GMExtractMaterialFillColor(btn);
    GMButtonTone tone = GMClassifyAndCacheButtonTone(btn, origColor, hint);

    /* Strip MDCShapeMediator, MDCShadowLayer, UIButtonConfiguration, ripples! */
    GMClearMaterialBackingLayers(btn);

    /* Apple Maps floating map controls are crisp full circles (or full pill if wide). */
    CGFloat w = btn.bounds.size.width;
    CGFloat h = btn.bounds.size.height;
    CGFloat minDim = fmin(w, h);
    CGFloat radius = minDim * 0.5;
    btn.layer.cornerRadius = radius;
    btn.layer.cornerCurve = kCACornerCurveContinuous;

    UIColor *glassTint = nil;
    if (tone == GMButtonTonePrimaryBlue) {
        glassTint = [[UIColor systemBlueColor] colorWithAlphaComponent:0.90];
    } else if (tone == GMButtonToneStartGreen) {
        glassTint = [GMAppleGreenGoColor() colorWithAlphaComponent:0.92];
    } else if (tone == GMButtonToneExitRed) {
        glassTint = [GMAppleRedExitColor() colorWithAlphaComponent:0.92];
    } else if (tone == GMButtonToneSecondaryBlue) {
        glassTint = GMAppleSecondaryPillColor();
    }

    GMEnsureGlassBackdrop(btn, YES, glassTint, radius);

    if ([btn isKindOfClass:[UIButton class]]) {
        UIButton *uiBtn = (UIButton *)btn;
        if (tone == GMButtonTonePrimaryBlue || tone == GMButtonToneStartGreen || tone == GMButtonToneExitRed) {
            uiBtn.tintColor = [UIColor whiteColor];
            [uiBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else if (tone == GMButtonToneSecondaryBlue) {
            uiBtn.tintColor = [UIColor systemBlueColor];
            [uiBtn setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        } else {
            uiBtn.tintColor = [UIColor labelColor];
        }
        if (allowSymbolSwap) {
            /* If it's the primary blue FAB without text hint, it's Directions! */
            NSString *effectiveHint = hint;
            if (effectiveHint.length == 0 && tone == GMButtonTonePrimaryBlue && fabs(w - h) <= 12.0) {
                effectiveHint = @"directions";
            }
            GMApplyAppleSymbolToButtonIfMatched(uiBtn, effectiveHint, 21.0, UIImageSymbolWeightSemibold);
        }
    }
}

static void hook_MDCFloatingButton_layout(id self, SEL _cmd) {
    orig_MDCFloatingButton_layout(self, _cmd);
    BOOL isCompass = [NSStringFromClass([self class]) rangeOfString:@"Compass"].location != NSNotFound;
    GMStyleFloatingMapControl((UIView *)self, !isCompass);
}

static void hook_MDCButton_updateBg(id self, SEL _cmd) {
    orig_MDCButton_updateBg(self, _cmd);
    if ([self isKindOfClass:objc_getClass("MDCFloatingButton")]) {
        BOOL isCompass = [NSStringFromClass([self class]) rangeOfString:@"Compass"].location != NSNotFound;
        GMStyleFloatingMapControl((UIView *)self, !isCompass);
    }
}

static BOOL GMIsFloatingM3CButton(UIView *v) {
    if (v == nil) {
        return NO;
    }
    const char *parentName = v.superview ? class_getName([v.superview class]) : "";
    if (strstr(parentName, "FloatingButton") != NULL ||
        strstr(parentName, "Overlay") != NULL ||
        strstr(parentName, "FAB") != NULL) {
        return YES;
    }
    /* Also catch standalone square/squircle map FAB M3CButtons (44-68pt) */
    CGFloat w = v.bounds.size.width;
    CGFloat h = v.bounds.size.height;
    if (w >= 40.0 && w <= 68.0 && h >= 40.0 && h <= 68.0 && fabs(w - h) <= 8.0) {
        return YES;
    }
    return NO;
}

static void hook_M3CButton_layout(id self, SEL _cmd) {
    orig_M3CButton_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMIsFloatingM3CButton(v)) {
        GMStyleFloatingMapControl(v, YES);
    }
}

static void hook_M3CButton_updateColors(id self, SEL _cmd) {
    orig_M3CButton_updateColors(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMIsFloatingM3CButton(v)) {
        GMStyleFloatingMapControl(v, YES);
    }
}

static void hook_M3CButton_updateShadows(id self, SEL _cmd) {
    orig_M3CButton_updateShadows(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMIsFloatingM3CButton(v)) {
        GMStripMaterialShadows(v);
    }
}

static void hook_M3CButton_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_M3CButton_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_GDSCircularFAB_layout(id self, SEL _cmd) {
    orig_GDSCircularFAB_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
    Ivar btnIvar = class_getInstanceVariable([self class], "_button");
    UIView *inner = (btnIvar != NULL) ? object_getIvar(self, btnIvar) : nil;
    if ([inner isKindOfClass:[UIView class]]) {
        GMStyleFloatingMapControl(inner, YES);
    }
}

static void hook_GDSCircularFAB_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSCircularFAB_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_GDSRectFAB_layout(id self, SEL _cmd) {
    orig_GDSRectFAB_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
    Ivar btnIvar = class_getInstanceVariable([self class], "_button");
    UIView *inner = (btnIvar != NULL) ? object_getIvar(self, btnIvar) : nil;
    if ([inner isKindOfClass:[UIView class]]) {
        GMStyleFloatingMapControl(inner, YES);
    }
}

static void hook_GDSRectFAB_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSRectFAB_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_AZFABController_redraw(id self, SEL _cmd, id state) {
    orig_AZFABController_redraw(self, _cmd, state);
    Ivar btnIvar = class_getInstanceVariable([self class], "_button");
    UIView *btn = (btnIvar != NULL) ? object_getIvar(self, btnIvar) : nil;
    if ([btn isKindOfClass:[UIView class]]) {
        GMStyleFloatingMapControl(btn, YES);
    }
}

static void hook_AZCompassButton_layout(id self, SEL _cmd) {
    orig_AZCompassButton_layout(self, _cmd);
    /* Preserve live rotating compass needle! */
    GMStyleFloatingMapControl((UIView *)self, NO);
}

static void hook_AZWeatherButton_layout(id self, SEL _cmd) {
    orig_AZWeatherButton_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (v.bounds.size.height >= 24.0) {
        GMClearMaterialBackingLayers(v);
        CGFloat radius = v.bounds.size.height * 0.5;
        v.layer.cornerRadius = radius;
        v.layer.cornerCurve = kCACornerCurveContinuous;
        GMEnsureGlassBackdrop(v, YES, nil, radius);
    }
}

/* -------------------------------------------------------------------------- */
/* 6. Placesheet / Directions Action Pills & Bottom Action Bars (Images 5-6)  */
/* -------------------------------------------------------------------------- */

static void (*orig_GDSAdaptableButton_layout)(id, SEL) = NULL;
static void (*orig_GDSAdaptableButton_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZTBottomBar_layout)(id, SEL) = NULL;
static void (*orig_AZBottomBar_layout)(id, SEL) = NULL;
static void (*orig_AZActionBarContent_layout)(id, SEL) = NULL;
static void (*orig_AZActionButtonView_layout)(id, SEL) = NULL;
static void (*orig_AZTransitTripFooter_layout)(id, SEL) = NULL;

static void hook_GDSAdaptableButton_layout(id self, SEL _cmd) {
    orig_GDSAdaptableButton_layout(self, _cmd);
    UIView *v = (UIView *)self;
    CGFloat w = v.bounds.size.width;
    CGFloat h = v.bounds.size.height;
    if (w < 24.0 || h < 24.0) {
        return;
    }

    Ivar bgIvar = class_getInstanceVariable([self class], "_backgroundView");
    UIView *bgView = (bgIvar != NULL) ? object_getIvar(self, bgIvar) : nil;
    Ivar customBgIvar = class_getInstanceVariable([self class], "_customBackgroundView");
    UIView *customBg = (customBgIvar != NULL) ? object_getIvar(self, customBgIvar) : nil;
    Ivar btnIvar = class_getInstanceVariable([self class], "_button");
    UIButton *innerBtn = (btnIvar != NULL) ? object_getIvar(self, btnIvar) : nil;

    NSString *hint = GMJoinedLabelHint(v);
    if (hint.length == 0 && innerBtn != nil) {
        hint = GMJoinedLabelHint(innerBtn);
    }

    /* Extract true pre-styled color from _backgroundView / _customBackgroundView / _button */
    UIColor *rawColor = nil;
    if (bgView != nil) rawColor = GMExtractMaterialFillColor(bgView);
    if (rawColor == nil && customBg != nil) rawColor = GMExtractMaterialFillColor(customBg);
    if (rawColor == nil && innerBtn != nil) rawColor = GMExtractMaterialFillColor(innerBtn);
    if (rawColor == nil) rawColor = GMExtractMaterialFillColor(v);

    GMButtonTone tone = GMClassifyAndCacheButtonTone(v, rawColor, hint);

    /* Never paint a conflicting outer border on v — style bgView directly if valid! */
    v.backgroundColor = [UIColor clearColor];
    v.layer.borderWidth = 0.0;
    GMStripMaterialShadows(v);
    GMRemoveGlassBackdropIfAny(v);

    if (customBg != nil) {
        customBg.backgroundColor = [UIColor clearColor];
        customBg.layer.borderWidth = 0.0;
    }

    UIView *target = (bgView != nil && bgView.bounds.size.width >= 20.0 && bgView.bounds.size.height >= 20.0)
                         ? bgView
                         : v;
    CGFloat tw = target.bounds.size.width;
    CGFloat th = target.bounds.size.height;
    BOOL isCompactCircle = (tw <= 54.0 && th <= 54.0 && fabs(tw - th) <= 8.0);
    CGFloat radius = isCompactCircle ? (fmin(tw, th) * 0.5) : fmin(th * 0.5, 18.0);

    target.layer.cornerRadius = radius;
    target.layer.cornerCurve = kCACornerCurveContinuous;
    target.layer.borderWidth = 0.0;
    target.clipsToBounds = YES;
    GMStripMaterialShadows(target);

    if (isCompactCircle) {
        target.backgroundColor = [UIColor clearColor];
        UIColor *tint = nil;
        if (tone == GMButtonTonePrimaryBlue) {
            tint = [[UIColor systemBlueColor] colorWithAlphaComponent:0.90];
        } else if (tone == GMButtonToneStartGreen) {
            tint = [GMAppleGreenGoColor() colorWithAlphaComponent:0.92];
        } else if (tone == GMButtonToneExitRed) {
            tint = [GMAppleRedExitColor() colorWithAlphaComponent:0.92];
        } else if (tone == GMButtonToneSecondaryBlue) {
            tint = GMAppleSecondaryPillColor();
        }
        GMEnsureGlassBackdrop(target, YES, tint, radius);
    } else {
        GMRemoveGlassBackdropIfAny(target);
        if (tone == GMButtonToneStartGreen) {
            target.backgroundColor = GMAppleGreenGoColor();
        } else if (tone == GMButtonToneExitRed) {
            target.backgroundColor = GMAppleRedExitColor();
        } else if (tone == GMButtonTonePrimaryBlue) {
            target.backgroundColor = [UIColor systemBlueColor];
        } else if (tone == GMButtonToneSecondaryBlue ||
                   GMColorMatchesOpaqueNeutral(rawColor, v.traitCollection)) {
            target.backgroundColor = GMAppleSecondaryPillColor();
        }
    }

    /* Update inner UIButton foreground colors & Apple Maps SF Symbols */
    if ([innerBtn isKindOfClass:[UIButton class]]) {
        if (tone == GMButtonToneStartGreen || tone == GMButtonTonePrimaryBlue || tone == GMButtonToneExitRed) {
            innerBtn.tintColor = [UIColor whiteColor];
            [innerBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else if (tone == GMButtonToneSecondaryBlue) {
            innerBtn.tintColor = [UIColor systemBlueColor];
            [innerBtn setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        } else {
            GMRemapTealForegroundsToAppleBlue(innerBtn, 0);
        }
        CGFloat symPt = isCompactCircle ? 17.0 : 16.0;
        GMApplyAppleSymbolToButtonIfMatched(innerBtn, hint, symPt, UIImageSymbolWeightSemibold);
    }
}

static void hook_GDSAdaptableButton_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSAdaptableButton_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

/* Strip hard opaque white bottom footer bars inside Placesheet & Directions sheets! */
static void GMClearSheetFooterBar(UIView *bar) {
    if (bar == nil) {
        return;
    }
    bar.backgroundColor = [UIColor clearColor];
    bar.layer.backgroundColor = NULL;
    GMStripMaterialShadows(bar);
    Ivar divIvar = class_getInstanceVariable([bar class], "_dividerView");
    if (divIvar != NULL) {
        UIView *div = object_getIvar(bar, divIvar);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.25;
        }
    }
    Ivar shIvar = class_getInstanceVariable([bar class], "_shadowView");
    if (shIvar != NULL) {
        UIView *sh = object_getIvar(bar, shIvar);
        if ([sh isKindOfClass:[UIView class]]) {
            sh.hidden = YES;
        }
    }
    /* Clear container / content views inside the bar */
    GMClearOpaqueNeutralBackgrounds(bar, 0);
}

static void hook_AZTBottomBar_layout(id self, SEL _cmd) {
    orig_AZTBottomBar_layout(self, _cmd);
    GMClearSheetFooterBar((UIView *)self);
}

static void hook_AZBottomBar_layout(id self, SEL _cmd) {
    orig_AZBottomBar_layout(self, _cmd);
    GMClearSheetFooterBar((UIView *)self);
}

static void hook_AZActionBarContent_layout(id self, SEL _cmd) {
    orig_AZActionBarContent_layout(self, _cmd);
    GMClearSheetFooterBar((UIView *)self);
}

static void hook_AZActionButtonView_layout(id self, SEL _cmd) {
    orig_AZActionButtonView_layout(self, _cmd);
    GMClearSheetFooterBar((UIView *)self);
}

static void hook_AZTransitTripFooter_layout(id self, SEL _cmd) {
    orig_AZTransitTripFooter_layout(self, _cmd);
    GMClearSheetFooterBar((UIView *)self);
}

/* -------------------------------------------------------------------------- */
/* 7. Floating 2-Tab Apple Maps Liquid Glass Bottom Bar (Contribute Removed!) */
/* -------------------------------------------------------------------------- */

static void (*orig_AZBottomTabBar_setTabItems)(id, SEL, id) = NULL;
static void (*orig_AZBottomTabBar_layout)(id, SEL) = NULL;
static void (*orig_AZBottomTabBar_setSelected)(id, SEL, id) = NULL;
static void (*orig_AZTabBtn_layout)(id, SEL) = NULL;
static void (*orig_AZTabBtn_setBg)(id, SEL, id) = NULL;
static void (*orig_AZTabBtn_setSelected)(id, SEL, BOOL) = NULL;
static void (*orig_AZTabBtn_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZTabBtn_updateTint)(id, SEL) = NULL;
static id (*orig_AZTabItem_icon)(id, SEL) = NULL;
static id (*orig_AZTabItem_selectedIcon)(id, SEL) = NULL;

static BOOL GMIsContributeTabItem(id tabBar, id item) {
    if (item == nil) {
        return NO;
    }
    /* 1. Exact ivar identity match against AZBottomTabBarController._contributeTabBarItem */
    if (tabBar != nil) {
        Ivar delIvar = class_getInstanceVariable([tabBar class], "_delegate");
        if (delIvar != NULL) {
            id del = object_getIvar(tabBar, delIvar);
            if (del != nil) {
                Ivar contribIvar = class_getInstanceVariable([del class], "_contributeTabBarItem");
                if (contribIvar != NULL && object_getIvar(del, contribIvar) == item) {
                    return YES;
                }
            }
        }
    }
    /* 2. Fallback localized title check */
    if ([item respondsToSelector:@selector(title)]) {
        NSString *t = [((id (*)(id, SEL))objc_msgSend)(item, @selector(title)) lowercaseString];
        if (GMStringContainsAny(t, @[@"đóng góp", @"contribute"])) {
            return YES;
        }
    }
    return NO;
}

static UIImage *GMAppleTabIconForItem(id item, BOOL selected) {
    if (item == nil || ![item respondsToSelector:@selector(title)]) {
        return nil;
    }
    NSString *t = [((id (*)(id, SEL))objc_msgSend)(item, @selector(title)) lowercaseString];
    if (GMStringContainsAny(t, @[@"khám phá", @"explore"])) {
        return GMSFSymbolImage(selected ? @"map.fill" : @"map", nil, 20.0, UIImageSymbolWeightMedium);
    }
    if (GMStringContainsAny(t, @[@"đã lưu", @"bạn", @"saved", @"you"])) {
        return GMSFSymbolImage(selected ? @"bookmark.fill" : @"bookmark", nil, 20.0, UIImageSymbolWeightMedium);
    }
    if (GMStringContainsAny(t, @[@"đi", @"go"])) {
        return GMSFSymbolImage(selected ? @"location.fill" : @"location", nil, 20.0, UIImageSymbolWeightMedium);
    }
    return nil;
}

static id hook_AZTabItem_icon(id self, SEL _cmd) {
    UIImage *sym = GMAppleTabIconForItem(self, NO);
    if (sym != nil) {
        return sym;
    }
    return orig_AZTabItem_icon(self, _cmd);
}

static id hook_AZTabItem_selectedIcon(id self, SEL _cmd) {
    UIImage *sym = GMAppleTabIconForItem(self, YES);
    if (sym != nil) {
        return sym;
    }
    return orig_AZTabItem_selectedIcon(self, _cmd);
}

static void hook_AZBottomTabBar_setTabItems(id self, SEL _cmd, id items) {
    if ([items isKindOfClass:[NSArray class]] && [(NSArray *)items count] > 2) {
        NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:[(NSArray *)items count]];
        for (id item in (NSArray *)items) {
            if (!GMIsContributeTabItem(self, item)) {
                [filtered addObject:item];
            }
        }
        if (filtered.count >= 2 && filtered.count < [(NSArray *)items count]) {
            orig_AZBottomTabBar_setTabItems(self, _cmd, filtered);
            return;
        }
    }
    orig_AZBottomTabBar_setTabItems(self, _cmd, items);
}

static void GMStripQTMTabButtonBackground(id tabBtn) {
    if (![tabBtn isKindOfClass:[UIView class]]) {
        return;
    }
    UIView *v = (UIView *)tabBtn;
    v.opaque = NO;
    v.backgroundColor = [UIColor clearColor];
    v.layer.backgroundColor = NULL;
    GMStripMaterialShadows(v);

    /* QTMButton paints an opaque white rectangle via _enabledBackgroundColor / _flatButtonHasOpaqueBackground! */
    if ([tabBtn respondsToSelector:@selector(setFlatButtonHasOpaqueBackground:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(tabBtn, @selector(setFlatButtonHasOpaqueBackground:), NO);
    }
    if ([tabBtn respondsToSelector:@selector(setEnabledBackgroundColor:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tabBtn, @selector(setEnabledBackgroundColor:), [UIColor clearColor]);
    }
    if ([tabBtn respondsToSelector:@selector(setUnderlyingColor:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tabBtn, @selector(setUnderlyingColor:), [UIColor clearColor]);
    }
    Ivar indIvar = class_getInstanceVariable([tabBtn class], "_selectionIndicator");
    if (indIvar != NULL) {
        UIView *ind = object_getIvar(tabBtn, indIvar);
        if ([ind isKindOfClass:[UIView class]]) {
            ind.hidden = YES;
            ind.alpha = 0.0;
        }
    }
    Ivar inkIvar = class_getInstanceVariable([tabBtn class], "_inkView");
    if (inkIvar != NULL) {
        UIView *ink = object_getIvar(tabBtn, inkIvar);
        if ([ink isKindOfClass:[UIView class]]) {
            ink.hidden = YES;
        }
    }
    for (UIView *sub in v.subviews) {
        if (![sub isKindOfClass:[UILabel class]] && ![sub isKindOfClass:[UIImageView class]]) {
            if (GMColorMatchesOpaqueNeutral(sub.backgroundColor, v.traitCollection)) {
                sub.backgroundColor = [UIColor clearColor];
            }
        }
    }
}

static void GMAnimateTabSelectionLens(UIView *tabBar, BOOL animated) {
    if (tabBar == nil) {
        return;
    }
    UIView *capsule = objc_getAssociatedObject(tabBar, kGMTabGlassCapsuleKey);
    UIView *lens = objc_getAssociatedObject(tabBar, kGMTabSelectionLensKey);
    if (capsule == nil || lens == nil) {
        return;
    }
    Ivar btnsIvar = class_getInstanceVariable([tabBar class], "_tabButtons");
    NSArray *buttons = (btnsIvar != NULL) ? object_getIvar(tabBar, btnsIvar) : nil;
    UIButton *selectedBtn = nil;
    for (id obj in buttons) {
        if ([obj isKindOfClass:[UIControl class]] && [(UIControl *)obj isSelected]) {
            selectedBtn = (UIButton *)obj;
            break;
        }
    }
    if (selectedBtn == nil) {
        lens.alpha = 0.0;
        return;
    }
    CGRect btnInCapsule = [selectedBtn convertRect:selectedBtn.bounds toView:capsule];
    CGRect target = CGRectInset(btnInCapsule, 4.0, 5.0);
    if (target.size.width < 40.0 || target.size.height < 28.0) {
        return;
    }
    void (^apply)(void) = ^{
        lens.alpha = 1.0;
        lens.frame = target;
        lens.layer.cornerRadius = target.size.height * 0.5;
    };
    if (animated) {
        [UIView animateWithDuration:0.38
                              delay:0.0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.3
                            options:(UIViewAnimationOptionBeginFromCurrentState |
                                     UIViewAnimationOptionAllowUserInteraction)
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

static void hook_AZBottomTabBar_layout(id self, SEL _cmd) {
    orig_AZBottomTabBar_layout(self, _cmd);
    UIView *bar = (UIView *)self;
    CGRect bounds = bar.bounds;
    if (bounds.size.width < 120.0 || bounds.size.height < 40.0) {
        return;
    }

    bar.opaque = NO;
    bar.backgroundColor = [UIColor clearColor];
    bar.layer.backgroundColor = NULL;
    GMStripMaterialShadows(bar);
    if (bar.superview != nil && GMColorMatchesOpaqueNeutral(bar.superview.backgroundColor, bar.traitCollection)) {
        bar.superview.backgroundColor = [UIColor clearColor];
    }

    Ivar shadowIvar = class_getInstanceVariable([self class], "_shadowView");
    if (shadowIvar != NULL) {
        UIView *shadow = object_getIvar(self, shadowIvar);
        if ([shadow isKindOfClass:[UIView class]]) {
            shadow.hidden = YES;
        }
    }

    UIVisualEffectView *capsule = objc_getAssociatedObject(bar, kGMTabGlassCapsuleKey);
    UIView *lens = objc_getAssociatedObject(bar, kGMTabSelectionLensKey);
    if (capsule == nil || capsule.superview != bar) {
        UIVisualEffect *eff = GMCreateGlassEffect(0 /* Regular */, YES, nil);
        capsule = [[[UIVisualEffectView alloc] initWithEffect:eff] autorelease];
        capsule.userInteractionEnabled = NO;
        capsule.tag = kGMTagGlassBackdrop;
        capsule.clipsToBounds = YES;
        capsule.layer.cornerCurve = kCACornerCurveContinuous;
        [bar insertSubview:capsule atIndex:0];
        objc_setAssociatedObject(bar, kGMTabGlassCapsuleKey, capsule, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        lens = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
        lens.userInteractionEnabled = NO;
        lens.backgroundColor = GMAppleTabLensColor();
        lens.layer.cornerCurve = kCACornerCurveContinuous;
        lens.clipsToBounds = YES;
        [capsule.contentView addSubview:lens];
        objc_setAssociatedObject(bar, kGMTabSelectionLensKey, lens, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if ([bar.subviews firstObject] != capsule) {
        [bar sendSubviewToBack:capsule];
    }

    Ivar btnsIvar = class_getInstanceVariable([self class], "_tabButtons");
    NSArray *buttons = (btnsIvar != NULL) ? object_getIvar(self, btnsIvar) : nil;
    NSUInteger count = [buttons count];

    /* Compact sleek floating glass capsule (like Apple Maps bottom floating pill!) */
    CGFloat safeBottom = bar.safeAreaInsets.bottom;
    CGFloat capsuleH = 56.0;
    CGFloat maxCapsuleW = (count <= 2) ? 248.0 : (bounds.size.width - 36.0);
    CGFloat capsuleW = fmin(maxCapsuleW, fmax(196.0, bounds.size.width - 36.0));
    CGFloat capsuleY = fmax(2.0, bounds.size.height - safeBottom - capsuleH - 4.0);
    capsule.frame = CGRectMake((bounds.size.width - capsuleW) * 0.5, capsuleY, capsuleW, capsuleH);
    capsule.layer.cornerRadius = capsuleH * 0.5;
    if (!GMHasNativeUIGlassEffect()) {
        capsule.layer.borderWidth = 0.5;
        capsule.layer.borderColor = GMAppleGlassHairlineColor(0.26).CGColor;
    }

    if (count > 0) {
        CGFloat innerPad = 6.0;
        CGFloat itemW = (capsuleW - innerPad * 2.0) / (CGFloat)count;
        for (NSUInteger i = 0; i < count; i++) {
            id obj = buttons[i];
            if ([obj isKindOfClass:[UIView class]]) {
                UIView *btn = (UIView *)obj;
                GMStripQTMTabButtonBackground(btn);
                btn.frame = CGRectMake(capsule.frame.origin.x + innerPad + itemW * (CGFloat)i,
                                       capsule.frame.origin.y,
                                       itemW,
                                       capsuleH);
            }
        }
    }

    GMAnimateTabSelectionLens(bar, NO);
}

static void hook_AZBottomTabBar_setSelected(id self, SEL _cmd, id item) {
    orig_AZBottomTabBar_setSelected(self, _cmd, item);
    GMTriggerLightHaptic();
    GMAnimateTabSelectionLens((UIView *)self, YES);
}

static void hook_AZTabBtn_layout(id self, SEL _cmd) {
    orig_AZTabBtn_layout(self, _cmd);
    GMStripQTMTabButtonBackground(self);
}

static void hook_AZTabBtn_setBg(id self, SEL _cmd, id color) {
    (void)color;
    orig_AZTabBtn_setBg(self, _cmd, [UIColor clearColor]);
}

static void hook_AZTabBtn_updateTint(id self, SEL _cmd) {
    orig_AZTabBtn_updateTint(self, _cmd);
    GMStripQTMTabButtonBackground(self);
    UIControl *btn = (UIControl *)self;
    UIColor *tint = btn.selected ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    btn.tintColor = tint;
    if ([btn isKindOfClass:[UIButton class]]) {
        [(UIButton *)btn setTitleColor:tint forState:UIControlStateNormal];
        [(UIButton *)btn setTitleColor:[UIColor systemBlueColor] forState:UIControlStateSelected];
    }
}

static void hook_AZTabBtn_setSelected(id self, SEL _cmd, BOOL selected) {
    orig_AZTabBtn_setSelected(self, _cmd, selected);
    GMStripQTMTabButtonBackground(self);
    UIView *v = (UIView *)self;
    if (selected && v.superview != nil) {
        GMAnimateTabSelectionLens(v.superview, YES);
    }
}

static void hook_AZTabBtn_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_AZTabBtn_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

/* -------------------------------------------------------------------------- */
/* 8. Seamless Sheet Collection Cells & Translucent Grouped Cards (Image 2!)  */
/* -------------------------------------------------------------------------- */

static void (*orig_GMCSCell_layout)(id, SEL) = NULL;
static void (*orig_AZContainmentWrapper_layout)(id, SEL) = NULL;
static void (*orig_AZPKContainment_layout)(id, SEL) = NULL;
static void (*orig_AZPKContainment_updateLayer)(id, SEL) = NULL;
static void (*orig_GDSContainmentBg_apply)(id, SEL, id) = NULL;
static void (*orig_GDSContainmentSolid_setFill)(id, SEL, id) = NULL;
static void (*orig_GDSContainmentDivider_layout)(id, SEL) = NULL;
static void (*orig_GDSNavHeader_layout)(id, SEL) = NULL;

static void hook_GMCSCell_layout(id self, SEL _cmd) {
    orig_GMCSCell_layout(self, _cmd);
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (!GMViewHasGlassSheetAncestor(cell)) {
        return;
    }
    if (GMColorMatchesOpaqueNeutral(cell.backgroundColor, cell.traitCollection)) {
        cell.backgroundColor = [UIColor clearColor];
    }
    if (GMColorMatchesOpaqueNeutral(cell.contentView.backgroundColor, cell.traitCollection)) {
        cell.contentView.backgroundColor = [UIColor clearColor];
    }
    Ivar bgImgIvar = class_getInstanceVariable([self class], "_backgroundImageView");
    if (bgImgIvar != NULL) {
        UIImageView *bgImg = object_getIvar(self, bgImgIvar);
        if ([bgImg isKindOfClass:[UIImageView class]] && bgImg.image == nil &&
            GMColorMatchesOpaqueNeutral(bgImg.backgroundColor, cell.traitCollection)) {
            bgImg.backgroundColor = [UIColor clearColor];
        }
    }
    Ivar innerIvar = class_getInstanceVariable([self class], "_innerContentView");
    if (innerIvar != NULL) {
        UIView *inner = object_getIvar(self, innerIvar);
        if ([inner isKindOfClass:[UIView class]]) {
            if (GMColorMatchesOpaqueNeutral(inner.backgroundColor, cell.traitCollection)) {
                inner.backgroundColor = [UIColor clearColor];
            }
        }
    }
    Ivar divIvar = class_getInstanceVariable([self class], "_dividerView");
    if (divIvar != NULL) {
        UIView *div = object_getIvar(self, divIvar);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.28;
        }
    }
}

static void hook_AZContainmentWrapper_layout(id self, SEL _cmd) {
    orig_AZContainmentWrapper_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMColorMatchesOpaqueNeutral(v.backgroundColor, v.traitCollection)) {
        v.backgroundColor = [UIColor clearColor];
    }
    Ivar cIvar = class_getInstanceVariable([self class], "_containmentView");
    if (cIvar != NULL) {
        UIView *cv = object_getIvar(self, cIvar);
        if ([cv isKindOfClass:[UIView class]] &&
            GMColorMatchesOpaqueNeutral(cv.backgroundColor, v.traitCollection)) {
            cv.backgroundColor = GMAppleInsetCardColor();
            cv.layer.cornerRadius = 20.0;
            cv.layer.cornerCurve = kCACornerCurveContinuous;
            cv.clipsToBounds = YES;
        }
    }
}

static void GMStylePKContainment(UIView *v) {
    if (v == nil) {
        return;
    }
    Ivar shIvar = class_getInstanceVariable([v class], "_shapeLayer");
    if (shIvar != NULL) {
        CAShapeLayer *sl = object_getIvar(v, shIvar);
        if ([sl isKindOfClass:[CAShapeLayer class]] && sl.fillColor != NULL) {
            UIColor *fc = [UIColor colorWithCGColor:sl.fillColor];
            if (GMColorMatchesOpaqueNeutral(fc, v.traitCollection)) {
                sl.fillColor = [GMAppleInsetCardColor() resolvedColorWithTraitCollection:v.traitCollection].CGColor;
            }
        }
    }
    if (GMColorMatchesOpaqueNeutral(v.backgroundColor, v.traitCollection)) {
        v.backgroundColor = GMAppleInsetCardColor();
    }
}

static void hook_AZPKContainment_layout(id self, SEL _cmd) {
    orig_AZPKContainment_layout(self, _cmd);
    GMStylePKContainment((UIView *)self);
}

static void hook_AZPKContainment_updateLayer(id self, SEL _cmd) {
    orig_AZPKContainment_updateLayer(self, _cmd);
    GMStylePKContainment((UIView *)self);
}

static void hook_GDSContainmentBg_apply(id self, SEL _cmd, id attrs) {
    orig_GDSContainmentBg_apply(self, _cmd, attrs);
    UIView *v = (UIView *)self;
    v.layer.cornerRadius = 20.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
}

static void hook_GDSContainmentSolid_setFill(id self, SEL _cmd, id color) {
    UIView *v = (UIView *)self;
    if ([color isKindOfClass:[UIColor class]] &&
        GMColorMatchesOpaqueNeutral((UIColor *)color, v.traitCollection)) {
        orig_GDSContainmentSolid_setFill(self, _cmd, GMAppleInsetCardColor());
        v.layer.cornerRadius = 20.0;
        v.layer.cornerCurve = kCACornerCurveContinuous;
        v.clipsToBounds = YES;
        return;
    }
    orig_GDSContainmentSolid_setFill(self, _cmd, color);
}

static void hook_GDSContainmentDivider_layout(id self, SEL _cmd) {
    orig_GDSContainmentDivider_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMColorMatchesOpaqueNeutral(v.backgroundColor, v.traitCollection)) {
        v.backgroundColor = [UIColor separatorColor];
        v.alpha = 0.35;
    }
}

static void hook_GDSNavHeader_layout(id self, SEL _cmd) {
    orig_GDSNavHeader_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    Ivar closeIvar = class_getInstanceVariable([self class], "_closeButton");
    if (closeIvar != NULL) {
        UIView *closeBtn = object_getIvar(self, closeIvar);
        if ([closeBtn isKindOfClass:[UIView class]] && closeBtn.bounds.size.height >= 24.0) {
            const char *cn = class_getName([closeBtn class]);
            if (cn == NULL || strcmp(cn, "GDSAdaptableButton") != 0) {
                GMClearMaterialBackingLayers(closeBtn);
                GMEnsureGlassBackdrop(closeBtn, YES, nil, closeBtn.bounds.size.height * 0.5);
            }
        }
    }
    Ivar secIvar = class_getInstanceVariable([self class], "_secondaryButton");
    if (secIvar != NULL) {
        UIView *secBtn = object_getIvar(self, secIvar);
        if ([secBtn isKindOfClass:[UIView class]] && secBtn.bounds.size.height >= 24.0) {
            const char *cn = class_getName([secBtn class]);
            if (cn == NULL || strcmp(cn, "GDSAdaptableButton") != 0) {
                GMClearMaterialBackingLayers(secBtn);
                GMEnsureGlassBackdrop(secBtn, YES, nil, secBtn.bounds.size.height * 0.5);
            }
        }
    }
    Ivar divIvar = class_getInstanceVariable([self class], "_bottomDivider");
    if (divIvar != NULL) {
        UIView *div = object_getIvar(self, divIvar);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.28;
        }
    }
}

/* -------------------------------------------------------------------------- */
/* 9. Directions Header, Segmented Glass Mode Switcher & Route Cards (Img 15) */
/* -------------------------------------------------------------------------- */

static void (*orig_AZDirHeader_layout)(id, SEL) = NULL;
static void (*orig_AZDirTextFieldContainer_layout)(id, SEL) = NULL;
static void (*orig_AZDirTextField_layout)(id, SEL) = NULL;
static void (*orig_AZTravelModeCtrl_layout)(id, SEL) = NULL;
static void (*orig_AZTravelModeCtrl_setIndicator)(id, SEL, id) = NULL;
static void (*orig_AZTravelModeCtrl_setImages)(id, SEL, id, int) = NULL;
static void (*orig_MDCTabBarView_layout)(id, SEL) = NULL;
static void (*orig_MDCTabBarView_setSelected)(id, SEL, id, BOOL) = NULL;
static void (*orig_MDCTabBarShape_updateFill)(id, SEL) = NULL;
static void (*orig_MDCTabBarItemView_layout)(id, SEL) = NULL;
static void (*orig_AZDTripCard_layout)(id, SEL) = NULL;
static void (*orig_GDSInlinePromo_layout)(id, SEL) = NULL;
static void (*orig_AZGeminiNudge_layout)(id, SEL) = NULL;

static void hook_AZDirHeader_layout(id self, SEL _cmd) {
    orig_AZDirHeader_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
    Ivar shadowIvar = class_getInstanceVariable([self class], "_shadowView");
    if (shadowIvar != NULL) {
        UIView *shadow = object_getIvar(self, shadowIvar);
        if ([shadow isKindOfClass:[UIView class]]) {
            shadow.hidden = YES;
        }
    }
    Ivar divIvar = class_getInstanceVariable([self class], "_bottomDividerView");
    if (divIvar != NULL) {
        UIView *div = object_getIvar(self, divIvar);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.25;
        }
    }
    UIVisualEffectView *gv = GMEnsureGlassBackdrop(v, NO, nil, 30.0);
    if (gv != nil) {
        gv.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_AZDirTextFieldContainer_layout(id self, SEL _cmd) {
    orig_AZDirTextFieldContainer_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_AZDirTextField_layout(id self, SEL _cmd) {
    orig_AZDirTextField_layout(self, _cmd);
    Ivar bgIvar = class_getInstanceVariable([self class], "_backgroundView");
    if (bgIvar != NULL) {
        UIView *bg = object_getIvar(self, bgIvar);
        if ([bg isKindOfClass:[UIView class]]) {
            bg.backgroundColor = GMAppleFieldFillColor();
            bg.layer.cornerRadius = 15.0;
            bg.layer.cornerCurve = kCACornerCurveContinuous;
            bg.layer.borderWidth = 0.0;
        }
    }
}

/* Maps Google Maps travelMode enum -> Apple Maps SF Symbols */
static UIImage *GMAppleTravelModeSymbol(int travelMode) {
    switch (travelMode) {
        case 0: /* DRIVING */
            return GMSFSymbolImage(@"car.fill", nil, 17.0, UIImageSymbolWeightMedium);
        case 1: /* BICYCLING */
            return GMSFSymbolImage(@"bicycle", nil, 17.0, UIImageSymbolWeightMedium);
        case 2: /* WALKING */
            return GMSFSymbolImage(@"figure.walk", nil, 17.0, UIImageSymbolWeightMedium);
        case 3: /* TRANSIT */
            return GMSFSymbolImage(@"tram.fill", nil, 17.0, UIImageSymbolWeightMedium);
        case 4: /* TAXI / RIDESHARE */
            return GMSFSymbolImage(@"figure.wave", nil, 17.0, UIImageSymbolWeightMedium);
        case 9: /* TWO_WHEELER (Motorcycle) */
            return GMSFSymbolImage(@"motorcycle.fill", @"scooter", 17.0, UIImageSymbolWeightMedium);
        default:
            return nil;
    }
}

static void hook_AZTravelModeCtrl_setImages(id self, SEL _cmd, id button, int mode) {
    orig_AZTravelModeCtrl_setImages(self, _cmd, button, mode);
    UIImage *sym = GMAppleTravelModeSymbol(mode);
    if (sym != nil && [button isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)button;
        [b setImage:sym forState:UIControlStateNormal];
        [b setImage:sym forState:UIControlStateSelected];
        [b setImage:sym forState:UIControlStateHighlighted];
    }
}

/* Renders Apple Maps' segmented Liquid Glass capsule track + sliding glass pill (Image 15!) */
static void GMStyleTravelModeSegmentedTrack(UIView *ctrl, UIView *targetBtn, BOOL animated) {
    if (ctrl == nil || ctrl.bounds.size.width < 120.0 || ctrl.bounds.size.height < 28.0) {
        return;
    }
    ctrl.backgroundColor = [UIColor clearColor];
    CGRect trackRect = CGRectInset(ctrl.bounds, 10.0, 2.0);
    if (trackRect.size.height < 28.0) {
        trackRect = ctrl.bounds;
    }
    GMEnsureGlassBackdropInRect(ctrl, trackRect, NO, GMAppleModeTrackTintColor(), trackRect.size.height * 0.5);

    Ivar indIvar = class_getInstanceVariable([ctrl class], "_selectionIndicator");
    UIView *ind = (indIvar != NULL) ? object_getIvar(ctrl, indIvar) : nil;
    if (![ind isKindOfClass:[UIView class]]) {
        return;
    }
    ind.backgroundColor = GMAppleModeSelectedPillColor();
    ind.layer.cornerCurve = kCACornerCurveContinuous;
    ind.clipsToBounds = YES;

    if (targetBtn == nil) {
        Ivar btnsIvar = class_getInstanceVariable([ctrl class], "_buttons");
        NSArray *btns = (btnsIvar != NULL) ? object_getIvar(ctrl, btnsIvar) : nil;
        for (id b in btns) {
            if ([b isKindOfClass:[UIControl class]] && [(UIControl *)b isSelected]) {
                targetBtn = (UIView *)b;
                break;
            }
        }
    }
    if (targetBtn != nil && targetBtn.bounds.size.width > 12.0) {
        CGRect f = CGRectInset(targetBtn.frame, 2.0, 4.0);
        void (^apply)(void) = ^{
            ind.frame = f;
            ind.layer.cornerRadius = f.size.height * 0.5;
        };
        if (animated) {
            [UIView animateWithDuration:0.34
                                  delay:0.0
                 usingSpringWithDamping:0.78
                  initialSpringVelocity:0.3
                                options:(UIViewAnimationOptionBeginFromCurrentState |
                                         UIViewAnimationOptionAllowUserInteraction)
                             animations:apply
                             completion:nil];
        } else {
            apply();
        }
    }
    GMRemapTealForegroundsToAppleBlue(ctrl, 0);
}

static void hook_AZTravelModeCtrl_layout(id self, SEL _cmd) {
    orig_AZTravelModeCtrl_layout(self, _cmd);
    GMStyleTravelModeSegmentedTrack((UIView *)self, nil, NO);
}

static void hook_AZTravelModeCtrl_setIndicator(id self, SEL _cmd, id button) {
    orig_AZTravelModeCtrl_setIndicator(self, _cmd, button);
    GMTriggerLightHaptic();
    GMStyleTravelModeSegmentedTrack((UIView *)self,
                                    [button isKindOfClass:[UIView class]] ? (UIView *)button : nil,
                                    YES);
}

/* Transforms MDCTabBarView (used for Directions route mode strip: 29 phút | 28 phút | 1 giờ 31)
 * from Material Teal underline -> Apple Maps segmented Liquid Glass capsule track! */
static void GMUpdateMDCTabBarCapsule(UIView *tabBar, BOOL animated) {
    if (tabBar == nil || tabBar.bounds.size.width < 120.0 || tabBar.bounds.size.height < 28.0) {
        return;
    }
    tabBar.backgroundColor = [UIColor clearColor];
    if ([tabBar respondsToSelector:@selector(setBottomDividerColor:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tabBar, @selector(setBottomDividerColor:), [UIColor clearColor]);
    }
    Ivar scrollIvar = class_getInstanceVariable([tabBar class], "_scrollView");
    UIScrollView *sv = (scrollIvar != NULL) ? object_getIvar(tabBar, scrollIvar) : nil;
    if (![sv isKindOfClass:[UIScrollView class]]) {
        return;
    }
    sv.backgroundColor = [UIColor clearColor];

    /* Hide Google's built-in glass overlay if present so we draw one unified Apple track */
    Ivar gIvar = class_getInstanceVariable([tabBar class], "_glassEffectView");
    if (gIvar != NULL) {
        UIView *gv = object_getIvar(tabBar, gIvar);
        if ([gv isKindOfClass:[UIView class]]) {
            gv.hidden = YES;
        }
    }

    CGRect trackRect = CGRectInset(tabBar.bounds, 12.0, 4.0);
    if (trackRect.size.height >= 28.0) {
        GMEnsureGlassBackdropInRect(tabBar, trackRect, NO, GMAppleModeTrackTintColor(), trackRect.size.height * 0.5);
    }

    /* Find selected MDCTabBarViewItemView inside sv and slide a rounded glass pill behind it! */
    UIView *selectedItemView = nil;
    for (UIView *sub in sv.subviews) {
        const char *cn = class_getName([sub class]);
        if (cn != NULL && strcmp(cn, "MDCTabBarViewItemView") == 0) {
            Ivar selIvar = class_getInstanceVariable([sub class], "_selected");
            if (selIvar != NULL) {
                BOOL isSel = *((const BOOL *)(((const char *)sub) + ivar_getOffset(selIvar)));
                if (isSel) {
                    selectedItemView = sub;
                }
            }
            GMRemapTealForegroundsToAppleBlue(sub, 0);
        } else if (cn != NULL && strstr(cn, "Indicator") != NULL) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }

    UIView *pill = objc_getAssociatedObject(tabBar, kGMModeSelectionPillKey);
    if (pill == nil || pill.superview != sv) {
        pill = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
        pill.userInteractionEnabled = NO;
        pill.tag = kGMTagModeLens;
        pill.backgroundColor = GMAppleModeSelectedPillColor();
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.clipsToBounds = YES;
        [sv insertSubview:pill atIndex:0];
        objc_setAssociatedObject(tabBar, kGMModeSelectionPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([sv.subviews firstObject] != pill) {
        [sv sendSubviewToBack:pill];
    }

    if (selectedItemView != nil && selectedItemView.bounds.size.width > 16.0) {
        CGRect target = CGRectInset(selectedItemView.frame, 2.0, 6.0);
        void (^apply)(void) = ^{
            pill.alpha = 1.0;
            pill.frame = target;
            pill.layer.cornerRadius = target.size.height * 0.5;
        };
        if (animated) {
            [UIView animateWithDuration:0.34
                                  delay:0.0
                 usingSpringWithDamping:0.78
                  initialSpringVelocity:0.3
                                options:(UIViewAnimationOptionBeginFromCurrentState |
                                         UIViewAnimationOptionAllowUserInteraction)
                             animations:apply
                             completion:nil];
        } else {
            apply();
        }
    } else {
        pill.alpha = 0.0;
    }
}

static void hook_MDCTabBarView_layout(id self, SEL _cmd) {
    orig_MDCTabBarView_layout(self, _cmd);
    GMUpdateMDCTabBarCapsule((UIView *)self, NO);
}

static void hook_MDCTabBarView_setSelected(id self, SEL _cmd, id item, BOOL animated) {
    orig_MDCTabBarView_setSelected(self, _cmd, item, animated);
    GMTriggerLightHaptic();
    GMUpdateMDCTabBarCapsule((UIView *)self, animated);
}

static void hook_MDCTabBarShape_updateFill(id self, SEL _cmd) {
    orig_MDCTabBarShape_updateFill(self, _cmd);
    UIView *v = (UIView *)self;
    v.hidden = YES;
    v.alpha = 0.0;
}

static void hook_MDCTabBarItemView_layout(id self, SEL _cmd) {
    orig_MDCTabBarItemView_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMRemapTealForegroundsToAppleBlue(v, 0);
}

static void hook_AZDTripCard_layout(id self, SEL _cmd) {
    orig_AZDTripCard_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (GMColorMatchesOpaqueNeutral(v.backgroundColor, v.traitCollection)) {
        v.backgroundColor = [UIColor clearColor];
    }
    GMRemapTealForegroundsToAppleBlue(v, 0);
}

static void hook_GDSInlinePromo_layout(id self, SEL _cmd) {
    orig_GDSInlinePromo_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = GMAppleInsetCardColor();
    v.layer.cornerRadius = 20.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    GMStripMaterialShadows(v);
    GMRemapTealForegroundsToAppleBlue(v, 0);
}

static void hook_AZGeminiNudge_layout(id self, SEL _cmd) {
    orig_AZGeminiNudge_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
}

/* -------------------------------------------------------------------------- */
/* 10. Active Turn-by-Turn Navigation (Apple Maps Nav Top/Right/Bottom 1:1!)  */
/* -------------------------------------------------------------------------- */

static void (*orig_GMSNavHeader_layout)(id, SEL) = NULL;
static void (*orig_GMSNavHeaderBanner_layout)(id, SEL) = NULL;
static void (*orig_GMSNavFooterContainer_layout)(id, SEL) = NULL;
static void (*orig_GMSNFooterControls_layout)(id, SEL) = NULL;
static void (*orig_GMSNavMenuVC_viewDidLoad)(id, SEL) = NULL;
static void (*orig_AZNavRoundOverlayBtn_layout)(id, SEL) = NULL;
static void (*orig_GMSNOverlayBtn_layout)(id, SEL) = NULL;

static void hook_GMSNavHeader_layout(id self, SEL _cmd) {
    orig_GMSNavHeader_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);
}

/* Floating detached dark refractive Liquid Glass maneuver card (Apple Maps Nav!) */
static void hook_GMSNavHeaderBanner_layout(id self, SEL _cmd) {
    orig_GMSNavHeaderBanner_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);

    Ivar bgIvar = class_getInstanceVariable([self class], "_backgroundView");
    UIView *bgV = (bgIvar != NULL) ? object_getIvar(self, bgIvar) : nil;
    if ([bgV isKindOfClass:[UIView class]]) {
        bgV.backgroundColor = [UIColor clearColor];
        GMStripMaterialShadows(bgV);
        CGFloat radius = 28.0;
        bgV.layer.cornerRadius = radius;
        bgV.layer.cornerCurve = kCACornerCurveContinuous;
        bgV.clipsToBounds = YES;
        GMEnsureGlassBackdrop(bgV, NO, GMAppleNavManeuverTintColor(), radius);
    } else if (v.bounds.size.width > 120.0 && v.bounds.size.height > 40.0) {
        CGRect cardRect = CGRectInset(v.bounds, 10.0, 2.0);
        GMEnsureGlassBackdropInRect(v, cardRect, NO, GMAppleNavManeuverTintColor(), 28.0);
    }

    Ivar nextIvar = class_getInstanceVariable([self class], "_nextStepView");
    UIView *nextV = (nextIvar != NULL) ? object_getIvar(self, nextIvar) : nil;
    if ([nextV isKindOfClass:[UIView class]] && !nextV.hidden) {
        nextV.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.42];
        nextV.layer.cornerRadius = 18.0;
        nextV.layer.cornerCurve = kCACornerCurveContinuous;
        nextV.clipsToBounds = YES;
    }
}

/* Clears AZCBackgroundLayerManager's opaque black card and floats native Liquid Glass ETA tray! */
static void hook_GMSNavFooterContainer_layout(id self, SEL _cmd) {
    orig_GMSNavFooterContainer_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (v.bounds.size.width < 120.0 || v.bounds.size.height < 48.0) {
        return;
    }
    v.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(v);

    /* Neutralize AZCBackgroundLayerManager._backgroundLayer & _shadowLayer (solid black bug in Image 7!) */
    Ivar mgrIvar = class_getInstanceVariable([self class], "_backgroundLayerManager");
    if (mgrIvar != NULL) {
        id mgr = object_getIvar(self, mgrIvar);
        if (mgr != nil) {
            Ivar bgLIvar = class_getInstanceVariable([mgr class], "_backgroundLayer");
            if (bgLIvar != NULL) {
                CAShapeLayer *bl = object_getIvar(mgr, bgLIvar);
                if ([bl isKindOfClass:[CALayer class]]) {
                    bl.fillColor = NULL;
                    bl.hidden = YES;
                }
            }
            Ivar shLIvar = class_getInstanceVariable([mgr class], "_shadowLayer");
            if (shLIvar != NULL) {
                CALayer *sl = object_getIvar(mgr, shLIvar);
                if ([sl isKindOfClass:[CALayer class]]) {
                    sl.hidden = YES;
                    sl.shadowOpacity = 0.0f;
                }
            }
        }
    }

    CGRect glassFrame = CGRectMake(8.0, 0.0,
                                   fmax(0.0, v.bounds.size.width - 16.0),
                                   fmax(0.0, v.bounds.size.height - 6.0));
    GMEnsureGlassBackdropInRect(v, glassFrame, NO, nil, 34.0);
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_GMSNFooterControls_layout(id self, SEL _cmd) {
    orig_GMSNFooterControls_layout(self, _cmd);
    UIView *v = (UIView *)self;
    v.backgroundColor = [UIColor clearColor];

    /* Style Exit button as vibrant Apple coral-red pill */
    Ivar exitIvar = class_getInstanceVariable([self class], "_exitButton");
    UIView *exitBtn = (exitIvar != NULL) ? object_getIvar(self, exitIvar) : nil;
    if ([exitBtn isKindOfClass:[UIView class]] && exitBtn.bounds.size.height >= 28.0) {
        GMClearMaterialBackingLayers(exitBtn);
        exitBtn.backgroundColor = GMAppleRedExitColor();
        exitBtn.layer.cornerRadius = exitBtn.bounds.size.height * 0.5;
        exitBtn.layer.cornerCurve = kCACornerCurveContinuous;
        exitBtn.clipsToBounds = YES;
        if ([exitBtn isKindOfClass:[UIButton class]]) {
            [(UIButton *)exitBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            exitBtn.tintColor = [UIColor whiteColor];
        }
    }

    /* Style circular Gemini / Overview / Menu buttons inside nav footer as interactive Liquid Glass */
    const char *circleIvars[] = { "_geminiButton", "_overviewButton", "_menuButton" };
    for (size_t i = 0; i < 3; i++) {
        Ivar iv = class_getInstanceVariable([self class], circleIvars[i]);
        if (iv != NULL) {
            UIView *btn = object_getIvar(self, iv);
            if ([btn isKindOfClass:[UIView class]] && !btn.hidden && btn.bounds.size.height >= 28.0) {
                GMClearMaterialBackingLayers(btn);
                CGFloat r = btn.bounds.size.height * 0.5;
                btn.layer.cornerRadius = r;
                btn.layer.cornerCurve = kCACornerCurveContinuous;
                GMEnsureGlassBackdrop(btn, YES, nil, r);
            }
        }
    }
}

static void hook_GMSNavMenuVC_viewDidLoad(id self, SEL _cmd) {
    orig_GMSNavMenuVC_viewDidLoad(self, _cmd);
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded) {
        vc.view.backgroundColor = [UIColor clearColor];
    }
    Ivar cvIvar = class_getInstanceVariable([self class], "_collectionView");
    if (cvIvar != NULL) {
        UICollectionView *cv = object_getIvar(self, cvIvar);
        if ([cv isKindOfClass:[UICollectionView class]]) {
            cv.backgroundColor = [UIColor clearColor];
        }
    }
}

static void GMStyleNavOverlayCircleButton(UIView *btn) {
    if (btn == nil || btn.bounds.size.width < 28.0 || btn.bounds.size.height < 28.0) {
        return;
    }
    GMClearMaterialBackingLayers(btn);
    CGFloat radius = fmin(btn.bounds.size.width, btn.bounds.size.height) * 0.5;
    btn.layer.cornerRadius = radius;
    btn.layer.cornerCurve = kCACornerCurveContinuous;
    GMEnsureGlassBackdrop(btn, YES, nil, radius);
    if ([btn isKindOfClass:[UIButton class]]) {
        btn.tintColor = [UIColor labelColor];
        GMApplyAppleSymbolToButtonIfMatched((UIButton *)btn, GMJoinedLabelHint(btn), 20.0, UIImageSymbolWeightMedium);
    }
}

static void hook_AZNavRoundOverlayBtn_layout(id self, SEL _cmd) {
    orig_AZNavRoundOverlayBtn_layout(self, _cmd);
    GMStyleNavOverlayCircleButton((UIView *)self);
}

static void hook_GMSNOverlayBtn_layout(id self, SEL _cmd) {
    orig_GMSNOverlayBtn_layout(self, _cmd);
    GMStyleNavOverlayCircleButton((UIView *)self);
}

/* -------------------------------------------------------------------------- */
/* 11. Account / Profile Modal & Search Screens (Images 11, 12, 13, 14)       */
/* -------------------------------------------------------------------------- */

static void (*orig_OGLAccountMenu_viewDidLoad)(id, SEL) = NULL;
static void (*orig_OGLAccountMenuBase_viewDidLoad)(id, SEL) = NULL;
static void (*orig_OGLAccountMenuBase_layout)(id, SEL) = NULL;
static void (*orig_OGLAccountSelector_willDisplay)(id, SEL, id, id, id) = NULL;
static void (*orig_GDSModalSheetVC_viewDidLoad)(id, SEL) = NULL;
static void (*orig_GDSModalSheetVC_layout)(id, SEL) = NULL;
static void (*orig_AZSearchInProgress_layout)(id, SEL) = NULL;
static void (*orig_AZDirSearchInProgress_layout)(id, SEL) = NULL;
static void (*orig_AZSuggestInput_layout)(id, SEL) = NULL;

static void GMStyleLiquidGlassModalVC(UIViewController *vc) {
    if (vc == nil || !vc.isViewLoaded) {
        return;
    }
    UIView *v = vc.view;
    v.backgroundColor = [UIColor clearColor];
    v.layer.cornerRadius = 36.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    GMEnsureGlassBackdrop(v, NO, nil, 36.0);
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded && child.view != nil) {
            if (GMColorMatchesOpaqueNeutral(child.view.backgroundColor, child.view.traitCollection)) {
                child.view.backgroundColor = [UIColor clearColor];
            }
            GMClearOpaqueNeutralBackgrounds(child.view, 0);
        }
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void GMStyleLiquidGlassSearchScreenVC(UIViewController *vc) {
    if (vc == nil || !vc.isViewLoaded) {
        return;
    }
    UIView *v = vc.view;
    v.backgroundColor = [UIColor clearColor];
    UIVisualEffectView *gv = GMEnsureGlassBackdrop(v, NO, nil, 0.0);
    if (gv != nil) {
        UIView *full = objc_getAssociatedObject(v, kGMGlassFullnessKey);
        if (full == nil || full.superview != v) {
            full = [[[UIView alloc] initWithFrame:v.bounds] autorelease];
            full.userInteractionEnabled = NO;
            full.tag = kGMTagFullnessLayer;
            full.backgroundColor = GMAppleFullnessBackdropColor();
            full.alpha = 0.88;
            [v insertSubview:full aboveSubview:gv];
            objc_setAssociatedObject(v, kGMGlassFullnessKey, full, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            full.frame = v.bounds;
        }
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_AZSearchInProgress_layout(id self, SEL _cmd) {
    orig_AZSearchInProgress_layout(self, _cmd);
    GMStyleLiquidGlassSearchScreenVC((UIViewController *)self);
}

static void hook_AZDirSearchInProgress_layout(id self, SEL _cmd) {
    orig_AZDirSearchInProgress_layout(self, _cmd);
    GMStyleLiquidGlassSearchScreenVC((UIViewController *)self);
}

static void hook_AZSuggestInput_layout(id self, SEL _cmd) {
    orig_AZSuggestInput_layout(self, _cmd);
    GMStyleLiquidGlassSearchScreenVC((UIViewController *)self);
}

static void hook_OGLAccountMenu_viewDidLoad(id self, SEL _cmd) {
    orig_OGLAccountMenu_viewDidLoad(self, _cmd);
    GMStyleLiquidGlassModalVC((UIViewController *)self);
}

static void hook_OGLAccountMenuBase_viewDidLoad(id self, SEL _cmd) {
    orig_OGLAccountMenuBase_viewDidLoad(self, _cmd);
    GMStyleLiquidGlassModalVC((UIViewController *)self);
}

static void hook_OGLAccountMenuBase_layout(id self, SEL _cmd) {
    orig_OGLAccountMenuBase_layout(self, _cmd);
    GMStyleLiquidGlassModalVC((UIViewController *)self);
}

static void hook_OGLAccountSelector_willDisplay(id self, SEL _cmd, id tableView, id cell, id indexPath) {
    orig_OGLAccountSelector_willDisplay(self, _cmd, tableView, cell, indexPath);
    if ([tableView isKindOfClass:[UITableView class]]) {
        ((UITableView *)tableView).backgroundColor = [UIColor clearColor];
    }
    if ([cell isKindOfClass:[UITableViewCell class]]) {
        UITableViewCell *c = (UITableViewCell *)cell;
        c.backgroundColor = [UIColor clearColor];
        c.contentView.backgroundColor = GMAppleInsetCardColor();
        c.contentView.layer.cornerRadius = 18.0;
        c.contentView.layer.cornerCurve = kCACornerCurveContinuous;
        c.contentView.clipsToBounds = YES;
    }
}

static void hook_GDSModalSheetVC_viewDidLoad(id self, SEL _cmd) {
    orig_GDSModalSheetVC_viewDidLoad(self, _cmd);
    GMStyleLiquidGlassModalVC((UIViewController *)self);
}

static void hook_GDSModalSheetVC_layout(id self, SEL _cmd) {
    orig_GDSModalSheetVC_layout(self, _cmd);
    GMStyleLiquidGlassModalVC((UIViewController *)self);
}

/* -------------------------------------------------------------------------- */
/* Public Installer (Called from GMMotoInitialize)                            */
/* -------------------------------------------------------------------------- */

void GMLiquidGlassUIInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gGlassLog = os_log_create("com.gmapsmoto.twowheeler", "liquidglass");

        /* 1. Native Liquid Glass opt-in flags */
        Class m3cGlass = objc_getClass("M3CLiquidGlass");
        GMGlassReplaceClass(m3cGlass, @selector(isLiquidGlassAvailable), "B16@0:8",
                            (IMP)hook_M3CLiquidGlass_avail, (IMP *)&orig_M3CLiquidGlass_avail);
        GMGlassReplaceClass(m3cGlass, @selector(computeIsLiquidGlassAvailable), "B16@0:8",
                            (IMP)hook_M3CLiquidGlass_compute, (IMP *)&orig_M3CLiquidGlass_compute);

        Class grwStyle = objc_getClass("GRWStyle");
        GMGlassReplaceClass(grwStyle, @selector(isLiquidGlassEnabled), "B16@0:8",
                            (IMP)hook_GRWStyle_liquidGlass, (IMP *)&orig_GRWStyle_liquidGlass);

        Class gnpFlags = objc_getClass("GNPPhenotypeFlagServiceImpl");
        GMGlassReplaceInstance(gnpFlags, @selector(LiquidGlass__dialog_and_bottom_sheet_enabled), "B16@0:8",
                               (IMP)hook_GNP_liquidGlassSheet, (IMP *)&orig_GNP_liquidGlassSheet);

        /* 2. Draggable & Fullscreen Bottom Sheets + Grabber */
        Class zenDrag = objc_getClass("ZENDraggableCardView");
        GMGlassReplaceInstance(zenDrag, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_ZENDraggableCardView_layout, (IMP *)&orig_ZENDraggableCardView_layout);
        GMGlassReplaceInstance(zenDrag, @selector(setFrame:), "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
                               (IMP)hook_ZENDraggableCardView_setFrame, (IMP *)&orig_ZENDraggableCardView_setFrame);
        GMGlassReplaceInstance(zenDrag, @selector(cornerRadius), "d16@0:8",
                               (IMP)hook_ZENDraggableCardView_cornerRadius, (IMP *)&orig_ZENDraggableCardView_cornerRadius);
        GMGlassReplaceInstance(zenDrag, @selector(setBackgroundColor:), "v24@0:8@16",
                               (IMP)hook_ZENDraggableCardView_setBg, (IMP *)&orig_ZENDraggableCardView_setBg);
        GMGlassReplaceInstance(zenDrag, @selector(updateContentPosition:), "v24@0:8d16",
                               (IMP)hook_ZENDraggableCardView_updateContentPos,
                               (IMP *)&orig_ZENDraggableCardView_updateContentPos);

        Class zenFull = objc_getClass("ZENFullscreenCardView");
        GMGlassReplaceInstance(zenFull, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_ZENFullscreenCardView_layout, (IMP *)&orig_ZENFullscreenCardView_layout);

        Class zenHeader = objc_getClass("ZENCardHeaderView");
        GMGlassReplaceInstance(zenHeader, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_ZENCardHeaderView_layout, (IMP *)&orig_ZENCardHeaderView_layout);
        GMGlassReplaceInstance(zenHeader, @selector(updateHeaderDivider), "v16@0:8",
                               (IMP)hook_ZENCardHeaderView_updateDivider, (IMP *)&orig_ZENCardHeaderView_updateDivider);

        Class gdsSheet = objc_getClass("GDSStandardBottomSheetView");
        GMGlassReplaceInstance(gdsSheet, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSBottomSheet_layout, (IMP *)&orig_GDSBottomSheet_layout);
        GMGlassReplaceInstance(gdsSheet, @selector(updateConfiguration), "v16@0:8",
                               (IMP)hook_GDSBottomSheet_updateConfig, (IMP *)&orig_GDSBottomSheet_updateConfig);
        GMGlassReplaceInstance(gdsSheet, @selector(updateShadow), "v16@0:8",
                               (IMP)hook_GDSBottomSheet_updateShadow, (IMP *)&orig_GDSBottomSheet_updateShadow);

        Class grippy = objc_getClass("GDSGrippyView");
        GMGlassReplaceInstance(grippy, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSGrippyView_layout, (IMP *)&orig_GDSGrippyView_layout);

        /* 3. Spring Motion + Kill Material Ripples */
        Class zenAnim = objc_getClass("ZENAnimationParameters");
        GMGlassReplaceInstance(zenAnim, @selector(initWithDuration:curve:), "@32@0:8d16q24",
                               (IMP)hook_ZENAnim_initCurve, (IMP *)&orig_ZENAnim_initCurve);
        GMGlassReplaceInstance(zenAnim, @selector(initWithDuration:timingParameters:), "@32@0:8d16@24",
                               (IMP)hook_ZENAnim_initTiming, (IMP *)&orig_ZENAnim_initTiming);

        Class mdcRipple = objc_getClass("MDCRippleView");
        GMGlassReplaceInstance(mdcRipple, @selector(beginRippleTouchDownAtPoint:animated:completion:),
                               "v44@0:8{CGPoint=dd}16B32@?36",
                               (IMP)hook_MDCRipple_begin, (IMP *)&orig_MDCRipple_begin);

        Class mdcInk = objc_getClass("MDCInkView");
        GMGlassReplaceInstance(mdcInk, @selector(startTouchBeganAnimationAtPoint:completion:),
                               "v40@0:8{CGPoint=dd}16@?32",
                               (IMP)hook_MDCInk_begin, (IMP *)&orig_MDCInk_begin);

        /* 4. Search Bar, Category Chips & Vertical Circular Badges */
        Class omnibox = objc_getClass("AZOmniboxBackgroundView");
        GMGlassReplaceInstance(omnibox, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZOmniboxBg_layout, (IMP *)&orig_AZOmniboxBg_layout);
        GMGlassReplaceInstance(omnibox, @selector(configureForStyle:), "v20@0:8i16",
                               (IMP)hook_AZOmniboxBg_configure, (IMP *)&orig_AZOmniboxBg_configure);

        Class openSearch = objc_getClass("GMDCOpenSearchBarView");
        GMGlassReplaceInstance(openSearch, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMDCOpenSearchBar_layout, (IMP *)&orig_GMDCOpenSearchBar_layout);

        Class azChip = objc_getClass("AZConcreteChipView");
        GMGlassReplaceInstance(azChip, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZChip_layout, (IMP *)&orig_AZChip_layout);
        GMGlassReplaceInstance(azChip, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_AZChip_setHighlighted, (IMP *)&orig_AZChip_setHighlighted);

        Class mdcChip = objc_getClass("MDCChipView");
        GMGlassReplaceInstance(mdcChip, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_MDCChip_layout, (IMP *)&orig_MDCChip_layout);
        GMGlassReplaceInstance(mdcChip, @selector(updateBackgroundColor), "v16@0:8",
                               (IMP)hook_MDCChip_updateBg, (IMP *)&orig_MDCChip_updateBg);

        Class labeledIcon = objc_getClass("AZLabeledIconButtonContentView");
        GMGlassReplaceInstance(labeledIcon, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZLabeledIcon_layout, (IMP *)&orig_AZLabeledIcon_layout);

        Class discShortcut = objc_getClass("AZDiscoverySearchShortcutButton");
        GMGlassReplaceInstance(discShortcut, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDiscoveryShortcut_layout, (IMP *)&orig_AZDiscoveryShortcut_layout);

        /* 5. Floating Map Controls & FABs (Image 3 100% Fixed) */
        Class mdcFAB = objc_getClass("MDCFloatingButton");
        GMGlassReplaceInstance(mdcFAB, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_MDCFloatingButton_layout, (IMP *)&orig_MDCFloatingButton_layout);

        Class mdcBtn = objc_getClass("MDCButton");
        GMGlassReplaceInstance(mdcBtn, @selector(updateBackgroundColor), "v16@0:8",
                               (IMP)hook_MDCButton_updateBg, (IMP *)&orig_MDCButton_updateBg);

        Class m3cBtn = objc_getClass("M3CButton");
        GMGlassReplaceInstance(m3cBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_M3CButton_layout, (IMP *)&orig_M3CButton_layout);
        GMGlassReplaceInstance(m3cBtn, @selector(updateColors), "v16@0:8",
                               (IMP)hook_M3CButton_updateColors, (IMP *)&orig_M3CButton_updateColors);
        GMGlassReplaceInstance(m3cBtn, @selector(updateShadows), "v16@0:8",
                               (IMP)hook_M3CButton_updateShadows, (IMP *)&orig_M3CButton_updateShadows);
        GMGlassReplaceInstance(m3cBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_M3CButton_setHighlighted, (IMP *)&orig_M3CButton_setHighlighted);

        Class circFAB = objc_getClass("GDSCircularFloatingButton");
        GMGlassReplaceInstance(circFAB, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSCircularFAB_layout, (IMP *)&orig_GDSCircularFAB_layout);
        GMGlassReplaceInstance(circFAB, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSCircularFAB_setHighlighted, (IMP *)&orig_GDSCircularFAB_setHighlighted);

        Class rectFAB = objc_getClass("GDSRectangularFloatingButton");
        GMGlassReplaceInstance(rectFAB, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSRectFAB_layout, (IMP *)&orig_GDSRectFAB_layout);
        GMGlassReplaceInstance(rectFAB, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSRectFAB_setHighlighted, (IMP *)&orig_GDSRectFAB_setHighlighted);

        Class fabCtrl = objc_getClass("AZFABController");
        GMGlassReplaceInstance(fabCtrl, @selector(redrawState:), "v24@0:8@16",
                               (IMP)hook_AZFABController_redraw, (IMP *)&orig_AZFABController_redraw);

        Class compass = objc_getClass("AZCompassButton");
        GMGlassReplaceInstance(compass, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZCompassButton_layout, (IMP *)&orig_AZCompassButton_layout);

        Class weather = objc_getClass("AZWeatherButton");
        GMGlassReplaceInstance(weather, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZWeatherButton_layout, (IMP *)&orig_AZWeatherButton_layout);

        /* 6. Placesheet / Directions Action Pills & Sheet Footer Bars */
        Class adaptBtn = objc_getClass("GDSAdaptableButton");
        GMGlassReplaceInstance(adaptBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSAdaptableButton_layout, (IMP *)&orig_GDSAdaptableButton_layout);
        GMGlassReplaceInstance(adaptBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSAdaptableButton_setHighlighted,
                               (IMP *)&orig_GDSAdaptableButton_setHighlighted);

        Class tBottomBar = objc_getClass("AZTBottomBarView");
        GMGlassReplaceInstance(tBottomBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTBottomBar_layout, (IMP *)&orig_AZTBottomBar_layout);

        Class bottomBar = objc_getClass("AZBottomBarView");
        GMGlassReplaceInstance(bottomBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZBottomBar_layout, (IMP *)&orig_AZBottomBar_layout);

        Class actionBar = objc_getClass("AZActionBarContentView");
        GMGlassReplaceInstance(actionBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZActionBarContent_layout, (IMP *)&orig_AZActionBarContent_layout);

        Class actionBtnV = objc_getClass("AZActionButtonView");
        GMGlassReplaceInstance(actionBtnV, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZActionButtonView_layout, (IMP *)&orig_AZActionButtonView_layout);

        Class transitFooter = objc_getClass("AZTransitTripFooterView");
        GMGlassReplaceInstance(transitFooter, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTransitTripFooter_layout, (IMP *)&orig_AZTransitTripFooter_layout);

        /* 7. Floating 2-Tab Apple Maps Liquid Glass Bottom Bar (Contribute Removed) */
        Class tabItem = objc_getClass("AZBottomTabItem");
        GMGlassReplaceInstance(tabItem, @selector(icon), "@16@0:8",
                               (IMP)hook_AZTabItem_icon, (IMP *)&orig_AZTabItem_icon);
        GMGlassReplaceInstance(tabItem, @selector(selectedIcon), "@16@0:8",
                               (IMP)hook_AZTabItem_selectedIcon, (IMP *)&orig_AZTabItem_selectedIcon);

        Class tabBar = objc_getClass("AZBottomTabBar");
        GMGlassReplaceInstance(tabBar, @selector(setTabItems:), "v24@0:8@16",
                               (IMP)hook_AZBottomTabBar_setTabItems, (IMP *)&orig_AZBottomTabBar_setTabItems);
        GMGlassReplaceInstance(tabBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZBottomTabBar_layout, (IMP *)&orig_AZBottomTabBar_layout);
        GMGlassReplaceInstance(tabBar, @selector(setSelectedItem:), "v24@0:8@16",
                               (IMP)hook_AZBottomTabBar_setSelected, (IMP *)&orig_AZBottomTabBar_setSelected);

        Class tabBtn = objc_getClass("AZBottomTabBarCenteredButton");
        GMGlassReplaceInstance(tabBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTabBtn_layout, (IMP *)&orig_AZTabBtn_layout);
        GMGlassReplaceInstance(tabBtn, @selector(setBackgroundColor:), "v24@0:8@16",
                               (IMP)hook_AZTabBtn_setBg, (IMP *)&orig_AZTabBtn_setBg);
        GMGlassReplaceInstance(tabBtn, @selector(updateTintColors), "v16@0:8",
                               (IMP)hook_AZTabBtn_updateTint, (IMP *)&orig_AZTabBtn_updateTint);
        GMGlassReplaceInstance(tabBtn, @selector(setSelected:), "v20@0:8B16",
                               (IMP)hook_AZTabBtn_setSelected, (IMP *)&orig_AZTabBtn_setSelected);
        GMGlassReplaceInstance(tabBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_AZTabBtn_setHighlighted, (IMP *)&orig_AZTabBtn_setHighlighted);

        /* 8. Seamless Sheet Collection Cells & Translucent Grouped Cards */
        Class gmcsCell = objc_getClass("GMCSCollectionViewCell");
        GMGlassReplaceInstance(gmcsCell, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMCSCell_layout, (IMP *)&orig_GMCSCell_layout);

        Class containWrap = objc_getClass("AZContainmentCellWrapperContentView");
        GMGlassReplaceInstance(containWrap, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZContainmentWrapper_layout, (IMP *)&orig_AZContainmentWrapper_layout);

        Class pkContain = objc_getClass("AZPKContainmentView");
        GMGlassReplaceInstance(pkContain, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZPKContainment_layout, (IMP *)&orig_AZPKContainment_layout);
        GMGlassReplaceInstance(pkContain, @selector(updateLayerConfiguration), "v16@0:8",
                               (IMP)hook_AZPKContainment_updateLayer, (IMP *)&orig_AZPKContainment_updateLayer);

        Class containBg = objc_getClass("GDSContainmentSliceBackgroundDecorationView");
        GMGlassReplaceInstance(containBg, @selector(applyLayoutAttributes:), "v24@0:8@16",
                               (IMP)hook_GDSContainmentBg_apply, (IMP *)&orig_GDSContainmentBg_apply);

        Class containSolid = objc_getClass("GDSContainmentSliceSolidColorView");
        GMGlassReplaceInstance(containSolid, @selector(setFillColor:), "v24@0:8@16",
                               (IMP)hook_GDSContainmentSolid_setFill, (IMP *)&orig_GDSContainmentSolid_setFill);

        Class containDiv = objc_getClass("GDSContainmentDividerDecorationView");
        GMGlassReplaceInstance(containDiv, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSContainmentDivider_layout, (IMP *)&orig_GDSContainmentDivider_layout);

        Class navHeader = objc_getClass("GDSNavigationHeaderView");
        GMGlassReplaceInstance(navHeader, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSNavHeader_layout, (IMP *)&orig_GDSNavHeader_layout);

        /* 9. Directions Header, Segmented Glass Travel Mode Switcher & Route Cards */
        Class dirHeader = objc_getClass("AZDirectionsHeaderView");
        GMGlassReplaceInstance(dirHeader, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirHeader_layout, (IMP *)&orig_AZDirHeader_layout);

        Class dirFieldCont = objc_getClass("AZDirectionsHeaderTextFieldContainer");
        GMGlassReplaceInstance(dirFieldCont, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirTextFieldContainer_layout, (IMP *)&orig_AZDirTextFieldContainer_layout);

        Class dirField = objc_getClass("AZDirectionsHeaderTextField");
        GMGlassReplaceInstance(dirField, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirTextField_layout, (IMP *)&orig_AZDirTextField_layout);

        Class tmCtrl = objc_getClass("AZTravelModeControl");
        GMGlassReplaceInstance(tmCtrl, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTravelModeCtrl_layout, (IMP *)&orig_AZTravelModeCtrl_layout);
        GMGlassReplaceInstance(tmCtrl, @selector(setSelectionIndicatorForButton:), "v24@0:8@16",
                               (IMP)hook_AZTravelModeCtrl_setIndicator, (IMP *)&orig_AZTravelModeCtrl_setIndicator);
        GMGlassReplaceInstance(tmCtrl, @selector(setImagesforButton:travelMode:), "v28@0:8@16i24",
                               (IMP)hook_AZTravelModeCtrl_setImages, (IMP *)&orig_AZTravelModeCtrl_setImages);

        Class mdcTabBar = objc_getClass("MDCTabBarView");
        GMGlassReplaceInstance(mdcTabBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_MDCTabBarView_layout, (IMP *)&orig_MDCTabBarView_layout);
        GMGlassReplaceInstance(mdcTabBar, @selector(setSelectedItem:animated:), "v28@0:8@16B24",
                               (IMP)hook_MDCTabBarView_setSelected, (IMP *)&orig_MDCTabBarView_setSelected);

        Class mdcTabShape = objc_getClass("MDCTabBarViewIndicatorShapeView");
        GMGlassReplaceInstance(mdcTabShape, @selector(updateLayerFillColor), "v16@0:8",
                               (IMP)hook_MDCTabBarShape_updateFill, (IMP *)&orig_MDCTabBarShape_updateFill);

        Class mdcTabItemV = objc_getClass("MDCTabBarViewItemView");
        GMGlassReplaceInstance(mdcTabItemV, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_MDCTabBarItemView_layout, (IMP *)&orig_MDCTabBarItemView_layout);

        Class tripCard = objc_getClass("AZDTripCardContentView");
        GMGlassReplaceInstance(tripCard, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDTripCard_layout, (IMP *)&orig_AZDTripCard_layout);

        Class inlinePromo = objc_getClass("GDSInlineCardPromoView");
        GMGlassReplaceInstance(inlinePromo, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSInlinePromo_layout, (IMP *)&orig_GDSInlinePromo_layout);

        Class geminiNudge = objc_getClass("AZGeminiNudgeView");
        GMGlassReplaceInstance(geminiNudge, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZGeminiNudge_layout, (IMP *)&orig_AZGeminiNudge_layout);

        /* 10. Active Turn-by-Turn Navigation (Apple Maps Nav Top/Right/Bottom) */
        Class gmsNavHeader = objc_getClass("GMSNavHeaderView");
        GMGlassReplaceInstance(gmsNavHeader, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMSNavHeader_layout, (IMP *)&orig_GMSNavHeader_layout);

        Class gmsNavBanner = objc_getClass("GMSNavHeaderBannerView");
        GMGlassReplaceInstance(gmsNavBanner, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMSNavHeaderBanner_layout, (IMP *)&orig_GMSNavHeaderBanner_layout);

        Class gmsNavFooter = objc_getClass("GMSNavFooterContainerView");
        GMGlassReplaceInstance(gmsNavFooter, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMSNavFooterContainer_layout, (IMP *)&orig_GMSNavFooterContainer_layout);

        Class gmsNFooterCtrl = objc_getClass("GMSNFooterControlsView");
        GMGlassReplaceInstance(gmsNFooterCtrl, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMSNFooterControls_layout, (IMP *)&orig_GMSNFooterControls_layout);

        Class gmsNavMenu = objc_getClass("GMSNavMenuViewController");
        GMGlassReplaceInstance(gmsNavMenu, @selector(viewDidLoad), "v16@0:8",
                               (IMP)hook_GMSNavMenuVC_viewDidLoad, (IMP *)&orig_GMSNavMenuVC_viewDidLoad);

        Class navRoundBtn = objc_getClass("AZNavRoundOverlayButton");
        GMGlassReplaceInstance(navRoundBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZNavRoundOverlayBtn_layout, (IMP *)&orig_AZNavRoundOverlayBtn_layout);

        Class navOverlayBtn = objc_getClass("GMSNOverlayButton");
        GMGlassReplaceInstance(navOverlayBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GMSNOverlayBtn_layout, (IMP *)&orig_GMSNOverlayBtn_layout);

        /* 11. Account / Profile Modal & Search Screens */
        Class oglMenu = objc_getClass("OGLAccountMenuViewController");
        GMGlassReplaceInstance(oglMenu, @selector(viewDidLoad), "v16@0:8",
                               (IMP)hook_OGLAccountMenu_viewDidLoad, (IMP *)&orig_OGLAccountMenu_viewDidLoad);

        Class oglBase = objc_getClass("OGLAccountMenuViewControllerBase");
        GMGlassReplaceInstance(oglBase, @selector(viewDidLoad), "v16@0:8",
                               (IMP)hook_OGLAccountMenuBase_viewDidLoad, (IMP *)&orig_OGLAccountMenuBase_viewDidLoad);
        GMGlassReplaceInstance(oglBase, @selector(viewDidLayoutSubviews), "v16@0:8",
                               (IMP)hook_OGLAccountMenuBase_layout, (IMP *)&orig_OGLAccountMenuBase_layout);

        Class oglSelector = objc_getClass("OGLGM2AccountSelectorViewController");
        GMGlassReplaceInstance(oglSelector, @selector(tableView:willDisplayCell:forRowAtIndexPath:),
                               "v40@0:8@16@24@32",
                               (IMP)hook_OGLAccountSelector_willDisplay, (IMP *)&orig_OGLAccountSelector_willDisplay);

        Class gdsModalVC = objc_getClass("GDSModalBottomSheetViewController");
        GMGlassReplaceInstance(gdsModalVC, @selector(viewDidLoad), "v16@0:8",
                               (IMP)hook_GDSModalSheetVC_viewDidLoad, (IMP *)&orig_GDSModalSheetVC_viewDidLoad);
        GMGlassReplaceInstance(gdsModalVC, @selector(viewWillLayoutSubviews), "v16@0:8",
                               (IMP)hook_GDSModalSheetVC_layout, (IMP *)&orig_GDSModalSheetVC_layout);

        Class searchInProg = objc_getClass("AZSearchInProgressViewController");
        GMGlassReplaceInstance(searchInProg, @selector(viewDidLayoutSubviews), "v16@0:8",
                               (IMP)hook_AZSearchInProgress_layout, (IMP *)&orig_AZSearchInProgress_layout);

        Class dirSearchInProg = objc_getClass("AZDirectionsSearchInProgressViewController");
        GMGlassReplaceInstance(dirSearchInProg, @selector(viewDidLayoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirSearchInProgress_layout, (IMP *)&orig_AZDirSearchInProgress_layout);

        Class suggestInput = objc_getClass("AZSuggestionQueryInputViewController");
        GMGlassReplaceInstance(suggestInput, @selector(viewDidLayoutSubviews), "v16@0:8",
                               (IMP)hook_AZSuggestInput_layout, (IMP *)&orig_AZSuggestInput_layout);

        os_log_info(gGlassLog, "GMLiquidGlassUI installed %d Apple HIG Liquid Glass hooks (nativeUIGlass=%d)",
                    atomic_load(&gGlassInstalledHooks), GMHasNativeUIGlassEffect());
    });
}
