#ifndef GM_LIQUID_GLASS_MATH_H
#define GM_LIQUID_GLASS_MATH_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    double expand_progress;     /* 0.0 = peek/half floating card, 1.0 = fullscreen */
    double horizontal_inset;    /* 8.0 pt floating -> 0.0 pt fullscreen */
    double bottom_inset;        /* 8.0 pt floating -> 0.0 pt fullscreen */
    double corner_radius;       /* 36.0 pt floating -> 28.0 pt fullscreen */
    double fullness_alpha;      /* 0.0 pure refractive glass -> 0.88 readable sheet */
    double specular_alpha;      /* 0.26 floating rim -> 0.08 fullscreen */
} GMSheetGlassMetrics;

/* Computes smooth continuous Apple Maps Liquid Glass sheet morphing metrics. */
GMSheetGlassMetrics gm_glass_compute_sheet_metrics(double sheet_top_y,
                                                   double window_height,
                                                   double safe_top);

/*
 * Returns true if an RGBA color is an opaque neutral surface (white, off-white,
 * light gray, or Material dark gray) that should become transparent over Liquid Glass.
 * Preserves chromatic accents (blue/teal/red/green/amber), clear colors, and subtle tints.
 */
bool gm_glass_is_opaque_neutral_surface(double r, double g, double b, double a);

/*
 * Returns true if an RGBA color is a strongly chromatic CTA fill (such as Google
 * Maps teal/blue Directions or primary action buttons) that should adopt Apple Maps
 * System Blue prominent styling.
 */
bool gm_glass_is_chromatic_cta_color(double r, double g, double b, double a);

/*
 * Clamps and normalizes an animation duration for Apple iOS spring transitions
 * (critically damped feel, never sluggish, never instantaneous jitter).
 */
double gm_glass_spring_duration(double requested_duration);

#ifdef __cplusplus
}
#endif

#endif /* GM_LIQUID_GLASS_MATH_H */
