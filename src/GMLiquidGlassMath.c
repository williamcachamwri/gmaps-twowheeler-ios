#include "GMLiquidGlassMath.h"

#include <math.h>

static double gm_clamp(double v, double lo, double hi) {
    if (isnan(v)) {
        return lo;
    }
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static double gm_smoothstep(double t) {
    t = gm_clamp(t, 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

GMSheetGlassMetrics gm_glass_compute_sheet_metrics(double sheet_top_y,
                                                   double window_height,
                                                   double safe_top) {
    GMSheetGlassMetrics m;
    if (window_height <= 1.0 || isnan(sheet_top_y) || isnan(safe_top)) {
        m.expand_progress = 0.0;
        m.horizontal_inset = 8.0;
        m.bottom_inset = 8.0;
        m.corner_radius = 36.0;
        m.fullness_alpha = 0.0;
        m.specular_alpha = 0.26;
        return m;
    }

    /*
     * Apple Maps iOS 26/27 detached sheet morph curve:
     * - Below (safe_top + 180pt): pure detached floating Liquid Glass card
     *   (8pt inset, 36pt continuous corner radius, 0% opaque backing).
     * - Between (safe_top + 180pt) and (safe_top + 24pt): continuous 120fps
     *   morph into full-width readable sheet (0pt inset, 28pt top corners,
     *   adaptive dark/light reading backing ramping smoothly to 0.88).
     */
    double start_y = safe_top + 180.0;
    double end_y = safe_top + 24.0;
    double raw_t = (start_y - sheet_top_y) / (start_y - end_y);
    double t = gm_smoothstep(raw_t);

    /* Ramp reading backdrop only in the upper 65% of expansion so half-sheet stays pure glass. */
    double backing_t = gm_smoothstep((t - 0.30) / 0.70);

    m.expand_progress = t;
    m.horizontal_inset = 8.0 * (1.0 - t);
    m.bottom_inset = 8.0 * (1.0 - t);
    m.corner_radius = 36.0 - (8.0 * t);
    m.fullness_alpha = 0.88 * backing_t;
    m.specular_alpha = 0.26 - (0.18 * t);
    return m;
}

static void gm_rgb_to_sv(double r, double g, double b, double *out_sat, double *out_val) {
    double max_c = fmax(r, fmax(g, b));
    double min_c = fmin(r, fmin(g, b));
    double delta = max_c - min_c;
    *out_val = max_c;
    *out_sat = (max_c > 0.0001) ? (delta / max_c) : 0.0;
}

bool gm_glass_is_opaque_neutral_surface(double r, double g, double b, double a) {
    if (a < 0.82) {
        return false;
    }
    double sat = 0.0, val = 0.0;
    gm_rgb_to_sv(r, g, b, &sat, &val);
    /* Neutral white, light gray, or Material dark gray surface (low saturation). */
    return sat <= 0.14;
}

bool gm_glass_is_chromatic_cta_color(double r, double g, double b, double a) {
    if (a < 0.75) {
        return false;
    }
    double sat = 0.0, val = 0.0;
    gm_rgb_to_sv(r, g, b, &sat, &val);
    /* Google Maps teal/blue CTA buttons have strong saturation and moderate-to-high value. */
    return (sat >= 0.32 && val >= 0.35 && b >= r);
}

double gm_glass_spring_duration(double requested_duration) {
    if (isnan(requested_duration) || requested_duration <= 0.05) {
        return requested_duration;
    }
    if (requested_duration < 0.32) {
        return 0.38;
    }
    if (requested_duration > 0.52) {
        return 0.52;
    }
    return requested_duration;
}
