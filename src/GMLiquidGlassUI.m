/*
 * GMLiquidGlassUI.m
 *
 * Apple HIG iOS 26/27 Liquid Glass Redesign Engine for Google Maps iOS (26.38.1).
 *
 * Transforms Google Maps' custom Material 3 / ZEN / GDS / OGL UI chrome
 * (sheets, grabbers, floating map controls, search bar, category chips,
 * floating bottom tab bar, placesheet action pills, grouped cards, directions
 * header, travel mode switcher, and account modal) into authentic native
 * Apple Maps Liquid Glass using real UIGlassEffect (iOS 26+) with graceful
 * system material fallback on iOS 16-25 and silky spring physics.
 *
 * The live Google Map canvas, tiles, POI pins, navigation camera, two-wheeler
 * routing, and sign-in persistence remain 100% untouched and fully functional.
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
static const void *const kGMIsPrimaryCTAKey = &kGMIsPrimaryCTAKey;
static const void *const kGMTabGlassCapsuleKey = &kGMTabGlassCapsuleKey;
static const void *const kGMTabSelectionLensKey = &kGMTabSelectionLensKey;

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
/* Native iOS 26/27 UIGlassEffect & Apple HIG Dynamic Color Helpers           */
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
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(
            glassCls, @selector(effectWithStyle:), style);
        if (effect != nil) {
            if ([effect respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(
                    effect, @selector(setInteractive:), interactive);
            }
            if (tintColor != nil && [effect respondsToSelector:@selector(setTintColor:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(
                    effect, @selector(setTintColor:), tintColor);
            }
            return (UIVisualEffect *)effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
}

static UIColor *GMAppleFullnessBackdropColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.094 green:0.094 blue:0.110 alpha:1.0];
            }
            return [UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1.0];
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
                return [UIColor colorWithWhite:1.0 alpha:0.085];
            }
            return [UIColor colorWithWhite:1.0 alpha:0.72];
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
                return [[UIColor systemBlueColor] colorWithAlphaComponent:0.18];
            }
            return [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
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
                return [UIColor colorWithWhite:1.0 alpha:0.11];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.06];
        }] retain];
    });
    return sColor;
}

static UIColor *GMAppleGlassHairlineColor(CGFloat alpha) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:1.0 alpha:alpha];
        }
        return [UIColor colorWithWhite:1.0 alpha:fmin(alpha * 1.6, 0.75)];
    }];
}

static UIColor *GMAppleTabLensColor(void) {
    static UIColor *sColor = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColor = [[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.13];
            }
            return [UIColor colorWithWhite:0.0 alpha:0.075];
        }] retain];
    });
    return sColor;
}

static BOOL GMColorMatchesOpaqueNeutral(UIColor *color, UITraitCollection *traits) {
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
    return gm_glass_is_opaque_neutral_surface(r, g, b, a);
}

static BOOL GMColorMatchesChromaticCTA(UIColor *color, UITraitCollection *traits) {
    if (color == nil || color == [UIColor clearColor]) {
        return NO;
    }
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        return NO;
    }
    return gm_glass_is_chromatic_cta_color(r, g, b, a);
}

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
            strstr(name, "Grippy") != NULL);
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
    if ([root isKindOfClass:[UIScrollView class]] ||
        [root isKindOfClass:[UICollectionViewCell class]] ||
        [root isKindOfClass:[UITableViewCell class]] ||
        [root isKindOfClass:[UIView class]]) {
        if (GMColorMatchesOpaqueNeutral(root.backgroundColor, root.traitCollection)) {
            root.backgroundColor = [UIColor clearColor];
        }
    }
    NSArray *subs = [root.subviews copy];
    for (UIView *sub in subs) {
        if (sub.tag == 0x676D676C || sub.tag == 0x676D6662) {
            continue;
        }
        GMClearOpaqueNeutralBackgrounds(sub, depth + 1);
    }
    [subs release];
}

/* Attaches or updates a native UIGlassEffect backdrop at index 0 of targetView. */
static UIVisualEffectView *GMEnsureGlassBackdrop(UIView *host,
                                                 BOOL interactive,
                                                 UIColor *tintColor,
                                                 CGFloat cornerRadius) {
    if (host == nil) {
        return nil;
    }
    UIVisualEffectView *glassView = objc_getAssociatedObject(host, kGMGlassBackdropKey);
    if (glassView == nil || glassView.superview != host) {
        UIVisualEffect *eff = GMCreateGlassEffect(0 /* Regular */, interactive, tintColor);
        glassView = [[[UIVisualEffectView alloc] initWithEffect:eff] autorelease];
        glassView.userInteractionEnabled = NO;
        glassView.tag = 0x676D676C; /* 'gmgl' */
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        [host insertSubview:glassView atIndex:0];
        objc_setAssociatedObject(host, kGMGlassBackdropKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (tintColor != nil && GMHasNativeUIGlassEffect()) {
        id eff = glassView.effect;
        if ([eff respondsToSelector:@selector(setTintColor:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(eff, @selector(setTintColor:), tintColor);
        }
    }
    if ([host.subviews firstObject] != glassView) {
        [host sendSubviewToBack:glassView];
    }
    CGRect targetBounds = host.bounds;
    if (!CGRectEqualToRect(glassView.frame, targetBounds)) {
        glassView.frame = targetBounds;
    }
    if (fabs(glassView.layer.cornerRadius - cornerRadius) > 0.25) {
        glassView.layer.cornerRadius = cornerRadius;
    }
    if (!GMHasNativeUIGlassEffect()) {
        glassView.layer.borderWidth = 0.5;
        glassView.layer.borderColor = GMAppleGlassHairlineColor(0.24).CGColor;
    }
    return glassView;
}

static void GMStripMaterialShadows(UIView *view) {
    if (view == nil) {
        return;
    }
    view.layer.shadowOpacity = 0.0f;
    view.layer.shadowRadius = 0.0;
    if ([view.layer respondsToSelector:@selector(setElevation:)]) {
        ((void (*)(id, SEL, double))objc_msgSend)(view.layer, @selector(setElevation:), 0.0);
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
/* 2. ZENDraggableCardView & GDSStandardBottomSheetView (120fps Glass Sheet)  */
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

    /* Ensure glass & adaptive fullness layers exist at the bottom of cardView. */
    UIVisualEffectView *glassView = objc_getAssociatedObject(cardView, kGMGlassBackdropKey);
    UIView *fullnessView = objc_getAssociatedObject(cardView, kGMGlassFullnessKey);

    if (glassView == nil || glassView.superview != cardView) {
        UIVisualEffect *eff = GMCreateGlassEffect(0 /* Regular */, NO, nil);
        glassView = [[[UIVisualEffectView alloc] initWithEffect:eff] autorelease];
        glassView.userInteractionEnabled = NO;
        glassView.tag = 0x676D676C;
        glassView.clipsToBounds = YES;
        glassView.layer.cornerCurve = kCACornerCurveContinuous;
        [cardView insertSubview:glassView atIndex:0];
        objc_setAssociatedObject(cardView, kGMGlassBackdropKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (fullnessView == nil || fullnessView.superview != cardView) {
        fullnessView = [[[UIView alloc] initWithFrame:cardView.bounds] autorelease];
        fullnessView.userInteractionEnabled = NO;
        fullnessView.tag = 0x676D6662; /* 'gmfb' */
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

    /* Clear opaque Material surfaces inside the sheet while keeping media/CTA intact. */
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
    return 36.0;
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
            full.tag = 0x676D6662;
            full.backgroundColor = GMAppleFullnessBackdropColor();
            full.alpha = 0.86;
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
    /* Style header close/share circular buttons as Apple Liquid Glass circles. */
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:[UIControl class]] &&
            sub.bounds.size.width >= 28.0 && sub.bounds.size.width <= 52.0 &&
            fabs(sub.bounds.size.width - sub.bounds.size.height) <= 8.0) {
            sub.backgroundColor = [UIColor clearColor];
            GMStripMaterialShadows(sub);
            GMEnsureGlassBackdrop(sub, YES, nil, sub.bounds.size.height * 0.5);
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
            div.alpha = 0.35;
        }
    }
}

/* GDSStandardBottomSheetView & GDSGrippyView */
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
                           ? [UIColor colorWithWhite:1.0 alpha:0.36]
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
/* 4. Search Bar, Omnibox & Category Chips (Interactive Liquid Glass Pills)   */
/* -------------------------------------------------------------------------- */

static void (*orig_AZOmniboxBg_layout)(id, SEL) = NULL;
static void (*orig_AZOmniboxBg_configure)(id, SEL, int) = NULL;
static void (*orig_GMDCOpenSearchBar_layout)(id, SEL) = NULL;
static void (*orig_AZChip_layout)(id, SEL) = NULL;
static void (*orig_AZChip_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_MDCChip_layout)(id, SEL) = NULL;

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

static void GMStyleLiquidGlassChip(UIControl *chip) {
    if (chip == nil || chip.bounds.size.height < 20.0) {
        return;
    }
    chip.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(chip);
    chip.layer.borderWidth = 0.0;
    CGFloat radius = chip.bounds.size.height * 0.5;
    chip.layer.cornerRadius = radius;
    chip.layer.cornerCurve = kCACornerCurveContinuous;

    UIColor *tint = chip.selected
                        ? [[UIColor systemBlueColor] colorWithAlphaComponent:0.26]
                        : nil;
    GMEnsureGlassBackdrop(chip, YES, tint, radius);

    /* Ensure Material chip background subviews don't paint opaque fills over glass. */
    for (UIView *sub in chip.subviews) {
        if (sub.tag == 0x676D676C) {
            continue;
        }
        const char *cname = class_getName([sub class]);
        if (cname != NULL && (strstr(cname, "Ripple") != NULL || strstr(cname, "Ink") != NULL)) {
            sub.hidden = YES;
        } else if (GMColorMatchesOpaqueNeutral(sub.backgroundColor, chip.traitCollection)) {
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

/* -------------------------------------------------------------------------- */
/* 5. Floating Map Controls & Placesheet Action Buttons                       */
/* -------------------------------------------------------------------------- */

static void (*orig_MDCFloatingButton_layout)(id, SEL) = NULL;
static void (*orig_M3CButton_layout)(id, SEL) = NULL;
static void (*orig_M3CButton_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZCompassButton_layout)(id, SEL) = NULL;
static void (*orig_AZWeatherButton_layout)(id, SEL) = NULL;
static void (*orig_GDSCircularFAB_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_GDSRectFAB_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_GDSAdaptableButton_layout)(id, SEL) = NULL;
static void (*orig_GDSAdaptableButton_setHighlighted)(id, SEL, BOOL) = NULL;

static BOOL GMRememberPrimaryCTA(UIView *view, UIColor *candidateColor) {
    NSNumber *cached = objc_getAssociatedObject(view, kGMIsPrimaryCTAKey);
    if (cached != nil && [cached boolValue]) {
        return YES;
    }
    if (GMColorMatchesChromaticCTA(candidateColor, view.traitCollection)) {
        objc_setAssociatedObject(view, kGMIsPrimaryCTAKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return YES;
    }
    return NO;
}

static void GMStyleFloatingMapControl(UIView *btn) {
    if (btn == nil || btn.bounds.size.width < 24.0 || btn.bounds.size.height < 24.0) {
        return;
    }
    BOOL isPrimaryCTA = GMRememberPrimaryCTA(btn, btn.backgroundColor);
    UIColor *tint = isPrimaryCTA ? [[UIColor systemBlueColor] colorWithAlphaComponent:0.86] : nil;

    btn.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(btn);

    CGFloat minDim = fmin(btn.bounds.size.width, btn.bounds.size.height);
    CGFloat radius = (fabs(btn.bounds.size.width - btn.bounds.size.height) <= 10.0)
                         ? (minDim * 0.5)
                         : fmin(minDim * 0.5, 20.0);
    btn.layer.cornerRadius = radius;
    btn.layer.cornerCurve = kCACornerCurveContinuous;

    GMEnsureGlassBackdrop(btn, YES, tint, radius);

    if (isPrimaryCTA && [btn isKindOfClass:[UIButton class]]) {
        btn.tintColor = [UIColor whiteColor];
    }
    for (UIView *sub in btn.subviews) {
        if (sub.tag == 0x676D676C) continue;
        const char *cname = class_getName([sub class]);
        if (cname != NULL && (strstr(cname, "Ripple") != NULL || strstr(cname, "Ink") != NULL)) {
            sub.hidden = YES;
        }
    }
}

static void hook_MDCFloatingButton_layout(id self, SEL _cmd) {
    orig_MDCFloatingButton_layout(self, _cmd);
    GMStyleFloatingMapControl((UIView *)self);
}

static void hook_M3CButton_layout(id self, SEL _cmd) {
    orig_M3CButton_layout(self, _cmd);
    UIView *v = (UIView *)self;
    /* Only glass-style floating M3CButtons (inside GDSRectangularFloatingButton or compact floating controls). */
    const char *parentName = v.superview ? class_getName([v.superview class]) : "";
    if (strstr(parentName, "FloatingButton") != NULL) {
        GMStyleFloatingMapControl(v);
    }
}

static void hook_M3CButton_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_M3CButton_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_AZCompassButton_layout(id self, SEL _cmd) {
    orig_AZCompassButton_layout(self, _cmd);
    GMStyleFloatingMapControl((UIView *)self);
}

static void hook_AZWeatherButton_layout(id self, SEL _cmd) {
    orig_AZWeatherButton_layout(self, _cmd);
    UIView *v = (UIView *)self;
    if (v.bounds.size.height >= 24.0) {
        v.backgroundColor = [UIColor clearColor];
        GMStripMaterialShadows(v);
        CGFloat radius = v.bounds.size.height * 0.5;
        v.layer.cornerRadius = radius;
        v.layer.cornerCurve = kCACornerCurveContinuous;
        GMEnsureGlassBackdrop(v, YES, nil, radius);
    }
}

static void hook_GDSCircularFAB_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSCircularFAB_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

static void hook_GDSRectFAB_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSRectFAB_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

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
    UIColor *effectiveBg = (bgView != nil && bgView.backgroundColor != nil) ? bgView.backgroundColor : v.backgroundColor;

    /* Compact circular icon buttons (Close, Share, Layers, etc.) -> Liquid Glass circle. */
    if (w <= 52.0 && h <= 52.0 && fabs(w - h) <= 8.0) {
        BOOL chromatic = GMRememberPrimaryCTA(v, effectiveBg);
        if (bgView != nil) {
            bgView.backgroundColor = [UIColor clearColor];
            bgView.layer.borderWidth = 0.0;
        }
        v.backgroundColor = [UIColor clearColor];
        GMStripMaterialShadows(v);
        UIColor *tint = chromatic ? [[UIColor systemBlueColor] colorWithAlphaComponent:0.88] : nil;
        GMEnsureGlassBackdrop(v, YES, tint, h * 0.5);
        return;
    }

    /* Wide action pills (Directions, Call, Website, Save) -> Apple Maps HIG pills (Images 8 & 9). */
    if (bgView != nil && h >= 34.0 && h <= 64.0) {
        CGFloat pillRadius = fmin(h * 0.5, 16.0);
        bgView.layer.cornerRadius = pillRadius;
        bgView.layer.cornerCurve = kCACornerCurveContinuous;
        bgView.layer.borderWidth = 0.0;
        GMStripMaterialShadows(v);
        if (GMRememberPrimaryCTA(v, effectiveBg)) {
            bgView.backgroundColor = [UIColor systemBlueColor];
        } else if (GMColorMatchesOpaqueNeutral(effectiveBg, v.traitCollection)) {
            bgView.backgroundColor = GMAppleSecondaryPillColor();
        }
    }
}

static void hook_GDSAdaptableButton_setHighlighted(id self, SEL _cmd, BOOL highlighted) {
    orig_GDSAdaptableButton_setHighlighted(self, _cmd, highlighted);
    GMApplySpringHighlight((UIView *)self, highlighted);
}

/* -------------------------------------------------------------------------- */
/* 6. Floating iOS 26/27 Liquid Glass Bottom Tab Bar                          */
/* -------------------------------------------------------------------------- */

static void (*orig_AZBottomTabBar_layout)(id, SEL) = NULL;
static void (*orig_AZBottomTabBar_setSelected)(id, SEL, id) = NULL;
static void (*orig_AZTabBtn_layout)(id, SEL) = NULL;
static void (*orig_AZTabBtn_setSelected)(id, SEL, BOOL) = NULL;
static void (*orig_AZTabBtn_setHighlighted)(id, SEL, BOOL) = NULL;
static void (*orig_AZTabBtn_updateTint)(id, SEL) = NULL;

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

    bar.backgroundColor = [UIColor clearColor];
    GMStripMaterialShadows(bar);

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
        capsule.tag = 0x676D676C;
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

    CGFloat safeBottom = bar.safeAreaInsets.bottom;
    CGFloat capsuleH = 56.0;
    CGFloat hMargin = 18.0;
    CGFloat capsuleW = fmax(200.0, bounds.size.width - hMargin * 2.0);
    CGFloat capsuleY = fmax(2.0, bounds.size.height - safeBottom - capsuleH - 2.0);
    capsule.frame = CGRectMake((bounds.size.width - capsuleW) * 0.5, capsuleY, capsuleW, capsuleH);
    capsule.layer.cornerRadius = capsuleH * 0.5;
    if (!GMHasNativeUIGlassEffect()) {
        capsule.layer.borderWidth = 0.5;
        capsule.layer.borderColor = GMAppleGlassHairlineColor(0.26).CGColor;
    }

    /* Arrange native tab buttons evenly inside the floating capsule. */
    Ivar btnsIvar = class_getInstanceVariable([self class], "_tabButtons");
    NSArray *buttons = (btnsIvar != NULL) ? object_getIvar(self, btnsIvar) : nil;
    NSUInteger count = [buttons count];
    if (count > 0) {
        CGFloat innerPad = 6.0;
        CGFloat itemW = (capsuleW - innerPad * 2.0) / (CGFloat)count;
        for (NSUInteger i = 0; i < count; i++) {
            id obj = buttons[i];
            if ([obj isKindOfClass:[UIView class]]) {
                UIView *btn = (UIView *)obj;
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

static void GMHideLegacyTabIndicator(id tabBtn) {
    Ivar indIvar = class_getInstanceVariable([tabBtn class], "_selectionIndicator");
    if (indIvar != NULL) {
        UIView *ind = object_getIvar(tabBtn, indIvar);
        if ([ind isKindOfClass:[UIView class]]) {
            ind.hidden = YES;
            ind.alpha = 0.0;
        }
    }
}

static void hook_AZTabBtn_layout(id self, SEL _cmd) {
    orig_AZTabBtn_layout(self, _cmd);
    GMHideLegacyTabIndicator(self);
}

static void hook_AZTabBtn_updateTint(id self, SEL _cmd) {
    orig_AZTabBtn_updateTint(self, _cmd);
    UIControl *btn = (UIControl *)self;
    UIColor *tint = btn.selected ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    btn.tintColor = tint;
    if ([btn isKindOfClass:[UIButton class]]) {
        [(UIButton *)btn setTitleColor:tint forState:UIControlStateNormal];
        [(UIButton *)btn setTitleColor:[UIColor systemBlueColor] forState:UIControlStateSelected];
    }
    GMHideLegacyTabIndicator(self);
}

static void hook_AZTabBtn_setSelected(id self, SEL _cmd, BOOL selected) {
    orig_AZTabBtn_setSelected(self, _cmd, selected);
    GMHideLegacyTabIndicator(self);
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
/* 7. Grouped Inset Cards & Dividers (Placesheet, Recents, Search Results)    */
/* -------------------------------------------------------------------------- */

static void (*orig_GDSContainmentBg_apply)(id, SEL, id) = NULL;
static void (*orig_GDSContainmentSolid_setFill)(id, SEL, id) = NULL;
static void (*orig_GDSContainmentDivider_layout)(id, SEL) = NULL;
static void (*orig_GDSNavHeader_layout)(id, SEL) = NULL;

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
        v.alpha = 0.45;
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
            closeBtn.backgroundColor = [UIColor clearColor];
            GMEnsureGlassBackdrop(closeBtn, YES, nil, closeBtn.bounds.size.height * 0.5);
        }
    }
    Ivar secIvar = class_getInstanceVariable([self class], "_secondaryButton");
    if (secIvar != NULL) {
        UIView *secBtn = object_getIvar(self, secIvar);
        if ([secBtn isKindOfClass:[UIView class]] && secBtn.bounds.size.height >= 24.0) {
            secBtn.backgroundColor = [UIColor clearColor];
            GMEnsureGlassBackdrop(secBtn, YES, nil, secBtn.bounds.size.height * 0.5);
        }
    }
    Ivar divIvar = class_getInstanceVariable([self class], "_bottomDivider");
    if (divIvar != NULL) {
        UIView *div = object_getIvar(self, divIvar);
        if ([div isKindOfClass:[UIView class]]) {
            div.backgroundColor = [UIColor separatorColor];
            div.alpha = 0.35;
        }
    }
}

/* -------------------------------------------------------------------------- */
/* 8. Directions Header & Travel Mode Control (Preserves Two-Wheeler Mode!)   */
/* -------------------------------------------------------------------------- */

static void (*orig_AZDirHeader_layout)(id, SEL) = NULL;
static void (*orig_AZDirTextField_layout)(id, SEL) = NULL;
static void (*orig_AZTravelModeCtrl_layout)(id, SEL) = NULL;
static void (*orig_AZTravelModeCtrl_setIndicator)(id, SEL, id) = NULL;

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
            div.alpha = 0.35;
        }
    }
    UIVisualEffectView *gv = GMEnsureGlassBackdrop(v, NO, nil, 28.0);
    if (gv != nil) {
        gv.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void hook_AZDirTextField_layout(id self, SEL _cmd) {
    orig_AZDirTextField_layout(self, _cmd);
    Ivar bgIvar = class_getInstanceVariable([self class], "_backgroundView");
    if (bgIvar != NULL) {
        UIView *bg = object_getIvar(self, bgIvar);
        if ([bg isKindOfClass:[UIView class]]) {
            bg.backgroundColor = GMAppleFieldFillColor();
            bg.layer.cornerRadius = 14.0;
            bg.layer.cornerCurve = kCACornerCurveContinuous;
            bg.layer.borderWidth = 0.0;
        }
    }
}

static void GMStyleTravelModeIndicator(id ctrl, UIView *targetBtn, BOOL animated) {
    Ivar indIvar = class_getInstanceVariable([ctrl class], "_selectionIndicator");
    if (indIvar == NULL) {
        return;
    }
    UIView *ind = object_getIvar(ctrl, indIvar);
    if (![ind isKindOfClass:[UIView class]]) {
        return;
    }
    ind.backgroundColor = GMAppleSecondaryPillColor();
    ind.layer.cornerCurve = kCACornerCurveContinuous;
    if (targetBtn != nil && targetBtn.bounds.size.width > 12.0) {
        CGRect f = CGRectInset(targetBtn.frame, 2.0, 4.0);
        void (^apply)(void) = ^{
            ind.frame = f;
            ind.layer.cornerRadius = fmin(f.size.height * 0.5, 16.0);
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
}

static void hook_AZTravelModeCtrl_layout(id self, SEL _cmd) {
    orig_AZTravelModeCtrl_layout(self, _cmd);
    ((UIView *)self).backgroundColor = [UIColor clearColor];
    GMStyleTravelModeIndicator(self, nil, NO);
}

static void hook_AZTravelModeCtrl_setIndicator(id self, SEL _cmd, id button) {
    orig_AZTravelModeCtrl_setIndicator(self, _cmd, button);
    GMTriggerLightHaptic();
    if ([button isKindOfClass:[UIView class]]) {
        GMStyleTravelModeIndicator(self, (UIView *)button, YES);
    }
}

/* -------------------------------------------------------------------------- */
/* 9. Account / Profile Modal & GDS Modal Bottom Sheets (Image 4 Style!)      */
/* -------------------------------------------------------------------------- */

static void (*orig_OGLAccountMenu_viewDidLoad)(id, SEL) = NULL;
static void (*orig_OGLAccountMenuBase_viewDidLoad)(id, SEL) = NULL;
static void (*orig_OGLAccountMenuBase_layout)(id, SEL) = NULL;
static void (*orig_OGLAccountSelector_willDisplay)(id, SEL, id, id, id) = NULL;
static void (*orig_GDSModalSheetVC_viewDidLoad)(id, SEL) = NULL;
static void (*orig_GDSModalSheetVC_layout)(id, SEL) = NULL;

static void GMStyleLiquidGlassModalVC(UIViewController *vc) {
    if (vc == nil || !vc.isViewLoaded) {
        return;
    }
    UIView *v = vc.view;
    v.backgroundColor = [UIColor clearColor];
    v.layer.cornerRadius = 34.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    GMEnsureGlassBackdrop(v, NO, nil, 34.0);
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
            full.tag = 0x676D6662;
            full.backgroundColor = GMAppleFullnessBackdropColor();
            full.alpha = 0.84;
            [v insertSubview:full aboveSubview:gv];
            objc_setAssociatedObject(v, kGMGlassFullnessKey, full, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            full.frame = v.bounds;
        }
    }
    GMClearOpaqueNeutralBackgrounds(v, 0);
}

static void (*orig_AZSearchInProgress_layout)(id, SEL) = NULL;
static void (*orig_AZDirSearchInProgress_layout)(id, SEL) = NULL;
static void (*orig_AZSuggestInput_layout)(id, SEL) = NULL;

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

        /* 4. Search Bar, Omnibox & Category Chips */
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

        /* 5. Floating Map Controls & Placesheet Action Buttons */
        Class mdcFAB = objc_getClass("MDCFloatingButton");
        GMGlassReplaceInstance(mdcFAB, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_MDCFloatingButton_layout, (IMP *)&orig_MDCFloatingButton_layout);

        Class m3cBtn = objc_getClass("M3CButton");
        GMGlassReplaceInstance(m3cBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_M3CButton_layout, (IMP *)&orig_M3CButton_layout);
        GMGlassReplaceInstance(m3cBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_M3CButton_setHighlighted, (IMP *)&orig_M3CButton_setHighlighted);

        Class compass = objc_getClass("AZCompassButton");
        GMGlassReplaceInstance(compass, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZCompassButton_layout, (IMP *)&orig_AZCompassButton_layout);

        Class weather = objc_getClass("AZWeatherButton");
        GMGlassReplaceInstance(weather, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZWeatherButton_layout, (IMP *)&orig_AZWeatherButton_layout);

        Class circFAB = objc_getClass("GDSCircularFloatingButton");
        GMGlassReplaceInstance(circFAB, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSCircularFAB_setHighlighted, (IMP *)&orig_GDSCircularFAB_setHighlighted);

        Class rectFAB = objc_getClass("GDSRectangularFloatingButton");
        GMGlassReplaceInstance(rectFAB, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSRectFAB_setHighlighted, (IMP *)&orig_GDSRectFAB_setHighlighted);

        Class adaptBtn = objc_getClass("GDSAdaptableButton");
        GMGlassReplaceInstance(adaptBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_GDSAdaptableButton_layout, (IMP *)&orig_GDSAdaptableButton_layout);
        GMGlassReplaceInstance(adaptBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_GDSAdaptableButton_setHighlighted,
                               (IMP *)&orig_GDSAdaptableButton_setHighlighted);

        /* 6. Floating iOS 26/27 Liquid Glass Bottom Tab Bar */
        Class tabBar = objc_getClass("AZBottomTabBar");
        GMGlassReplaceInstance(tabBar, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZBottomTabBar_layout, (IMP *)&orig_AZBottomTabBar_layout);
        GMGlassReplaceInstance(tabBar, @selector(setSelectedItem:), "v24@0:8@16",
                               (IMP)hook_AZBottomTabBar_setSelected, (IMP *)&orig_AZBottomTabBar_setSelected);

        Class tabBtn = objc_getClass("AZBottomTabBarCenteredButton");
        GMGlassReplaceInstance(tabBtn, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTabBtn_layout, (IMP *)&orig_AZTabBtn_layout);
        GMGlassReplaceInstance(tabBtn, @selector(updateTintColors), "v16@0:8",
                               (IMP)hook_AZTabBtn_updateTint, (IMP *)&orig_AZTabBtn_updateTint);
        GMGlassReplaceInstance(tabBtn, @selector(setSelected:), "v20@0:8B16",
                               (IMP)hook_AZTabBtn_setSelected, (IMP *)&orig_AZTabBtn_setSelected);
        GMGlassReplaceInstance(tabBtn, @selector(setHighlighted:), "v20@0:8B16",
                               (IMP)hook_AZTabBtn_setHighlighted, (IMP *)&orig_AZTabBtn_setHighlighted);

        /* 7. Grouped Inset Cards & Dividers */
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

        /* 8. Directions Header & Travel Mode Control */
        Class dirHeader = objc_getClass("AZDirectionsHeaderView");
        GMGlassReplaceInstance(dirHeader, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirHeader_layout, (IMP *)&orig_AZDirHeader_layout);

        Class dirField = objc_getClass("AZDirectionsHeaderTextField");
        GMGlassReplaceInstance(dirField, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZDirTextField_layout, (IMP *)&orig_AZDirTextField_layout);

        Class tmCtrl = objc_getClass("AZTravelModeControl");
        GMGlassReplaceInstance(tmCtrl, @selector(layoutSubviews), "v16@0:8",
                               (IMP)hook_AZTravelModeCtrl_layout, (IMP *)&orig_AZTravelModeCtrl_layout);
        GMGlassReplaceInstance(tmCtrl, @selector(setSelectionIndicatorForButton:), "v24@0:8@16",
                               (IMP)hook_AZTravelModeCtrl_setIndicator, (IMP *)&orig_AZTravelModeCtrl_setIndicator);

        /* 9. Account / Profile Modal & Modal Sheets */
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

        /* 10. Search-in-Progress & Autocomplete Screens (Image 5 Style) */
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
