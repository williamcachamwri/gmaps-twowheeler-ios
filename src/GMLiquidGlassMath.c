/*
 * GMLiquidGlassMath.c
 */

#include "GMLiquidGlassMath.h"

static double gm_clamp01(double v) {
    if (v < 0.0) return 0.0;
    if (v > 1.0) return 1.0;
    return v;
}

static double gm_lerp(double a, double b, double t) {
    return a + (b - a) * t;
}

/* Smooth cubic hermite interpolation for silky 120fps sheet morphing. */
static double gm_smoothstep(double edge0, double edge1, double x) {
    if (edge1 <= edge0) {
        return (x >= edge1) ? 1.0 : 0.0;
    }
    double t = gm_clamp01((x - edge0) / (edge1 - edge0));
    return t * t * (3.0 - 2.0 * t);
}

GMSheetGlassMetrics gm_glass_compute_sheet_metrics(double sheet_top_y,
                                                   double window_height,
                                                   double safe_top_inset) {
    GMSheetGlassMetrics m;
    if (window_height <= 1.0) {
        window_height = 844.0;
    }
    if (safe_top_inset < 20.0) {
        safe_top_inset = 20.0;
    }

    /* Apple Maps sheet stays fully detached & refractive below ~34% of screen
     * height, then smoothly morphs into an edge-to-edge elevated sheet as it
     * rises toward safe_top_inset + 12pt. */
    double morph_start_y = window_height * 0.34;
    double morph_end_y = safe_top_inset + 12.0;

    /* Invert because smaller Y means higher (more expanded). */
    double expansion = gm_smoothstep(morph_start_y, morph_end_y, sheet_top_y);
    if (sheet_top_y <= morph_end_y) {
        expansion = 1.0;
    } else if (sheet_top_y >= morph_start_y) {
        expansion = 0.0;
    } else {
        double raw = (morph_start_y - sheet_top_y) / (morph_start_y - morph_end_y);
        double t = gm_clamp01(raw);
        expansion = t * t * (3.0 - 2.0 * t);
    }

    m.expansion = expansion;
    m.horizontal_inset = gm_lerp(8.0, 0.0, expansion);
    m.bottom_inset = gm_lerp(8.0, 0.0, expansion);
    m.corner_radius = gm_lerp(38.0, 22.0, expansion);
    m.glass_alpha = gm_lerp(1.0, 0.25, expansion);
    m.fullness_alpha = gm_lerp(0.0, 0.94, expansion);
    m.specular_alpha = gm_lerp(0.28, 0.08, expansion);
    return m;
}

bool gm_glass_is_opaque_neutral_surface(double r, double g, double b, double a) {
    if (a < 0.88) {
        return false;
    }
    double maxc = r;
    if (g > maxc) maxc = g;
    if (b > maxc) maxc = b;

    double minc = r;
    if (g < minc) minc = g;
    if (b < minc) minc = b;

    double delta = maxc - minc;
    double sat = (maxc > 1e-6) ? (delta / maxc) : 0.0;
    /* Neutral white, off-white, Material light slate, or dark charcoal. */
    return (delta <= 0.10 && sat <= 0.14);
}

bool gm_glass_is_chromatic_cta_color(double r, double g, double b, double a) {
    if (a < 0.70) {
        return false;
    }
    if (gm_glass_is_destructive_red(r, g, b, a)) {
        return false;
    }
    double maxc = r;
    if (g > maxc) maxc = g;
    if (b > maxc) maxc = b;

    double minc = r;
    if (g < minc) minc = g;
    if (b < minc) minc = b;

    double delta = maxc - minc;
    double sat = (maxc > 1e-6) ? (delta / maxc) : 0.0;
    double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    /* Saturated blue/teal/green primary CTA (not pale pastel container). */
    return (delta >= 0.18 && sat >= 0.34 && lum < 0.78);
}

bool gm_glass_is_google_tinted_secondary(double r, double g, double b, double a) {
    if (a < 0.55) {
        return false;
    }
    if (gm_glass_is_destructive_red(r, g, b, a) ||
        gm_glass_is_chromatic_cta_color(r, g, b, a)) {
        return false;
    }
    double maxc = r;
    if (g > maxc) maxc = g;
    if (b > maxc) maxc = b;

    double minc = r;
    if (g < minc) minc = g;
    if (b < minc) minc = b;

    double delta = maxc - minc;
    double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;

    /* Light-mode Google Material 3 pale cyan / ice blue (#DDF5FA, #C2E7FF, #E0F4F8) */
    if (lum >= 0.65 && delta >= 0.04 && b >= r + 0.04 && g >= r + 0.02) {
        return true;
    }
    /* Dark-mode Google Material 3 muted teal / blue secondary container (#183A42) */
    if (lum >= 0.06 && lum <= 0.42 && delta >= 0.04 && b >= r + 0.04 && g >= r + 0.02) {
        return true;
    }
    return false;
}

bool gm_glass_is_destructive_red(double r, double g, double b, double a) {
    if (a < 0.70) {
        return false;
    }
    return (r >= 0.55 && (r - g) >= 0.22 && (r - b) >= 0.22);
}

bool gm_glass_is_google_teal_foreground(double r, double g, double b, double a) {
    if (a < 0.65) {
        return false;
    }
    /* Google Maps Teal ink (#005766, #006A7A, #00798C, #387D89) */
    return (b > r + 0.10 && g > r + 0.08 && b >= g * 0.85 && r < 0.45);
}

double gm_glass_spring_duration(double legacy_duration) {
    if (legacy_duration <= 0.01) {
        return legacy_duration;
    }
    if (legacy_duration < 0.30) {
        return 0.36;
    }
    if (legacy_duration > 0.65) {
        return 0.55;
    }
    return legacy_duration + 0.08;
}
