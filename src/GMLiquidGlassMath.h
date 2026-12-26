/*
 * GMLiquidGlassMath.h
 *
 * Pure C geometry, color classification, and motion math for the Apple HIG
 * iOS 26/27 Liquid Glass UI redesign layer. Kept framework-free so it is
 * directly unit-tested on the host alongside GMMotoPolicy.
 */

#ifndef GM_LIQUID_GLASS_MATH_H
#define GM_LIQUID_GLASS_MATH_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    double expansion;        /* 0.0 = floating peek/medium, 1.0 = fullscreen */
    double horizontal_inset; /* 8.0 pt floating -> 0.0 pt fullscreen */
    double bottom_inset;     /* 8.0 pt floating -> 0.0 pt fullscreen */
    double corner_radius;    /* 38.0 pt floating -> 22.0 pt expanded */
    double glass_alpha;      /* 1.0 floating -> 0.25 fullscreen */
    double fullness_alpha;   /* 0.0 floating -> 0.94 fullscreen (matches Apple Maps) */
    double specular_alpha;   /* 0.28 floating -> 0.08 fullscreen */
} GMSheetGlassMetrics;

/* Computes continuous Apple Maps iOS 26/27 detached-sheet -> fullscreen-sheet
 * morphing parameters from the sheet's top Y coordinate in window space. */
GMSheetGlassMetrics gm_glass_compute_sheet_metrics(double sheet_top_y,
                                                   double window_height,
                                                   double safe_top_inset);

/* Returns true if an RGBA color (0..1) is an opaque neutral surface (white,
 * off-white, Material light gray, dark charcoal, or pure black) suitable for
 * clearing so a native Liquid Glass surface shines through. Preserves
 * chromatic brand accents, route colors, and translucent overlays. */
bool gm_glass_is_opaque_neutral_surface(double r, double g, double b, double a);

/* Returns true if an RGBA color (0..1) represents a saturated primary CTA
 * accent (e.g. Google Blue or dark Google Teal Directions FAB) that should be
 * remapped to Apple HIG systemBlue (or Apple systemGreen for Start/Go). */
bool gm_glass_is_chromatic_cta_color(double r, double g, double b, double a);

/* Returns true if an RGBA color (0..1) represents Google Maps' Material 3 pale
 * cyan / ice teal secondary pill fill (#DDF5FA, #C2E7FF, dark muted teal) that
 * should be remapped to Apple Maps' translucent systemBlue secondary pill. */
bool gm_glass_is_google_tinted_secondary(double r, double g, double b, double a);

/* Returns true if an RGBA color (0..1) represents Google's destructive exit red
 * (#D93025, #EA4335) that should map cleanly to Apple HIG systemRed. */
bool gm_glass_is_destructive_red(double r, double g, double b, double a);

/* Returns true if an RGBA color (0..1) is Google Maps' dark teal foreground
 * ink (#006A7A, #005766, #00798C) used for icons/text on secondary pills or
 * travel mode tabs, so it can be remapped to Apple HIG systemBlue. */
bool gm_glass_is_google_teal_foreground(double r, double g, double b, double a);

/* Clamps a legacy Material animation duration into Apple HIG spring timing. */
double gm_glass_spring_duration(double legacy_duration);

#ifdef __cplusplus
}
#endif

#endif /* GM_LIQUID_GLASS_MATH_H */
