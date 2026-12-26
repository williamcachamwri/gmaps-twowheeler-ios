#include "../src/GMMotoPolicy.h"
#include "../src/GMLiquidGlassMath.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void test_country_normalization(void) {
    assert(gm_moto_is_valid_vn_country("VN"));
    assert(gm_moto_is_valid_vn_country("vn"));
    assert(gm_moto_is_valid_vn_country("Vn"));
    assert(!gm_moto_is_valid_vn_country(NULL));
    assert(!gm_moto_is_valid_vn_country(""));
    assert(!gm_moto_is_valid_vn_country("--"));
    assert(!gm_moto_is_valid_vn_country("US"));
    assert(!gm_moto_is_valid_vn_country("us"));
    assert(!gm_moto_is_valid_vn_country("JP"));
    assert(!gm_moto_is_valid_vn_country("jp"));
    assert(!gm_moto_is_valid_vn_country("VNM"));

    assert(!gm_moto_should_override_country("VN"));
    assert(!gm_moto_should_override_country("vn"));
    assert(gm_moto_should_override_country(NULL));
    assert(gm_moto_should_override_country("--"));
    assert(gm_moto_should_override_country("zz"));
    assert(gm_moto_should_override_country("US"));
    assert(gm_moto_should_override_country("jp"));
    printf("PASS: test_country_normalization\n");
}

static void test_mcc_mnc_normalization(void) {
    assert(gm_moto_is_valid_vn_mcc("452"));
    assert(!gm_moto_is_valid_vn_mcc(NULL));
    assert(!gm_moto_is_valid_vn_mcc("310"));
    assert(!gm_moto_is_valid_vn_mcc("440"));
    assert(!gm_moto_is_valid_vn_mcc("65535"));

    assert(!gm_moto_should_override_mcc("452"));
    assert(gm_moto_should_override_mcc("310"));
    assert(gm_moto_should_override_mcc("440"));
    assert(gm_moto_should_override_mcc("65535"));
    assert(gm_moto_should_override_mcc(NULL));

    /* Preserve real Vietnam carrier MNCs when MCC is already 452. */
    assert(!gm_moto_should_override_mnc("452", "01"));
    assert(!gm_moto_should_override_mnc("452", "02"));
    assert(!gm_moto_should_override_mnc("452", "04"));
    assert(!gm_moto_should_override_mnc("452", "05"));

    /* Override locked US/JP carrier MNCs and invalid/redacted MNCs. */
    assert(gm_moto_should_override_mnc("310", "410"));
    assert(gm_moto_should_override_mnc("440", "20"));
    assert(gm_moto_should_override_mnc("65535", "65535"));
    assert(gm_moto_should_override_mnc("452", "99"));
    assert(gm_moto_should_override_mnc("452", NULL));
    assert(gm_moto_should_override_mnc(NULL, "04"));
    printf("PASS: test_mcc_mnc_normalization\n");
}

static void test_country_case_preference(void) {
    assert(gm_moto_prefers_uppercase_country("US"));
    assert(gm_moto_prefers_uppercase_country("JP"));
    assert(!gm_moto_prefers_uppercase_country("us"));
    assert(!gm_moto_prefers_uppercase_country("jp"));
    assert(!gm_moto_prefers_uppercase_country("--"));
    assert(!gm_moto_prefers_uppercase_country(NULL));
    assert(!gm_moto_prefers_uppercase_country("USA"));
    printf("PASS: test_country_case_preference\n");
}

static void test_two_wheeler_keypaths(void) {
    assert(gm_moto_is_two_wheeler_keypath("showTwoWheelerMode"));
    assert(gm_moto_is_two_wheeler_keypath("twoWheeler.showTwoWheelerMode"));
    assert(gm_moto_is_two_wheeler_keypath("twoWheeler.stickyEnableTwoWheelerMode"));
    assert(gm_moto_is_two_wheeler_keypath("twoWheeler.enableTwoWheelerEnroute"));
    assert(gm_moto_is_two_wheeler_keypath("twoWheeler.enableTwoWheelerCommute"));
    assert(gm_moto_is_two_wheeler_keypath("enableFeatures.twoWheelerFeatures"));
    assert(gm_moto_is_two_wheeler_keypath("travelModeOptions.enableTwoWheeler"));
    assert(gm_moto_is_two_wheeler_keypath("two_wheeler/show_two_wheeler_mode"));

    /* Must not falsely match unrelated flags. */
    assert(!gm_moto_is_two_wheeler_keypath(NULL));
    assert(!gm_moto_is_two_wheeler_keypath(""));
    assert(!gm_moto_is_two_wheeler_keypath("enableFeatures.bicycling"));
    assert(!gm_moto_is_two_wheeler_keypath("twoWheeler.agmmEnableTwoWheelerProjected"));
    assert(!gm_moto_is_two_wheeler_keypath("xshowTwoWheelerMode"));
    assert(!gm_moto_is_two_wheeler_keypath("twoWheeler.showTwoWheelerModeExtra"));
    printf("PASS: test_two_wheeler_keypaths\n");
}

static void test_constants(void) {
    assert(strcmp(kGMMotoTargetCountryUpper, "VN") == 0);
    assert(strcmp(kGMMotoTargetCountryLower, "vn") == 0);
    assert(strcmp(kGMMotoTargetMCCString, "452") == 0);
    assert(strcmp(kGMMotoTargetMNCString, "04") == 0);
    assert(kGMMotoTargetMCCInt == 452);
    printf("PASS: test_constants\n");
}

static void test_sideload_persistence_policy(void) {
    /* Keychain access group rewrite policy */
    assert(!gm_moto_should_rewrite_access_group(NULL, "TEAM123.com.user.Maps"));
    assert(!gm_moto_should_rewrite_access_group("", "TEAM123.com.user.Maps"));
    assert(!gm_moto_should_rewrite_access_group("TEAM123.com.user.Maps", "TEAM123.com.user.Maps"));
    assert(gm_moto_should_rewrite_access_group("TEAM123.com.google.common.SSO", "TEAM123.com.user.Maps"));
    assert(gm_moto_should_rewrite_access_group("EQHXZ8M8AV.com.google.Maps", "TEAM123.com.user.Maps"));
    assert(gm_moto_should_rewrite_access_group("TEAM123.com.google.common.folsom", NULL));

    /* Restricted SSO group detection */
    assert(gm_moto_is_restricted_sso_access_group("EQHXZ8M8AV.com.google.common.SSO.restricted"));
    assert(gm_moto_is_restricted_sso_access_group("com.google.common.SSO.restricted"));
    assert(!gm_moto_is_restricted_sso_access_group("EQHXZ8M8AV.com.google.common.SSO"));
    assert(!gm_moto_is_restricted_sso_access_group("TEAM123.com.user.Maps"));
    assert(!gm_moto_is_restricted_sso_access_group(NULL));

    /* App group identifier detection */
    assert(gm_moto_is_app_group_identifier("group.com.google.Maps"));
    assert(gm_moto_is_app_group_identifier("group.com.google.common"));
    assert(!gm_moto_is_app_group_identifier("group."));
    assert(!gm_moto_is_app_group_identifier("com.google.Maps"));
    assert(!gm_moto_is_app_group_identifier(NULL));

    /* App group directory sanitization */
    char buf[64];
    assert(gm_moto_sanitize_group_id("group.com.google.Maps", buf, sizeof(buf)));
    assert(strcmp(buf, "group.com.google.Maps") == 0);
    assert(gm_moto_sanitize_group_id("group.a/b:c", buf, sizeof(buf)));
    assert(strcmp(buf, "group.a_b_c") == 0);
    assert(!gm_moto_sanitize_group_id("../escape", buf, sizeof(buf)));
    assert(!gm_moto_sanitize_group_id("..", buf, sizeof(buf)));
    assert(!gm_moto_sanitize_group_id("group..evil", buf, sizeof(buf)));
    assert(!gm_moto_sanitize_group_id("", buf, sizeof(buf)));
    assert(!gm_moto_sanitize_group_id("group.com.google.Maps", buf, 5));
    printf("PASS: test_sideload_persistence_policy\n");
}

static void test_liquid_glass_math(void) {
    /* Detached peek/half sheet: pure floating glass */
    GMSheetGlassMetrics half = gm_glass_compute_sheet_metrics(480.0, 844.0, 47.0);
    assert(fabs(half.expansion - 0.0) < 0.001);
    assert(fabs(half.horizontal_inset - 8.0) < 0.001);
    assert(fabs(half.bottom_inset - 8.0) < 0.001);
    assert(fabs(half.corner_radius - 38.0) < 0.001);
    assert(fabs(half.fullness_alpha - 0.0) < 0.001);

    /* Mid-drag morph: smooth intermediate inset, radius, and gentle backing */
    GMSheetGlassMetrics mid = gm_glass_compute_sheet_metrics(170.0, 844.0, 47.0);
    assert(mid.expansion > 0.2 && mid.expansion < 0.8);
    assert(mid.horizontal_inset > 1.0 && mid.horizontal_inset < 7.0);
    assert(mid.corner_radius > 22.0 && mid.corner_radius < 38.0);

    /* Fullscreen expanded sheet: 0pt inset, 22pt corners, readable backing */
    GMSheetGlassMetrics full = gm_glass_compute_sheet_metrics(55.0, 844.0, 47.0);
    assert(fabs(full.expansion - 1.0) < 0.001);
    assert(fabs(full.horizontal_inset - 0.0) < 0.001);
    assert(fabs(full.bottom_inset - 0.0) < 0.001);
    assert(fabs(full.corner_radius - 22.0) < 0.001);
    assert(fabs(full.fullness_alpha - 0.94) < 0.001);

    /* Color classification: neutral surfaces, primary CTAs, pale cyan secondary pills, red exit, teal ink */
    assert(gm_glass_is_opaque_neutral_surface(1.0, 1.0, 1.0, 1.0));          /* white */
    assert(gm_glass_is_opaque_neutral_surface(0.12, 0.12, 0.13, 1.0));       /* dark gray */
    assert(!gm_glass_is_opaque_neutral_surface(1.0, 1.0, 1.0, 0.2));         /* translucent */
    assert(!gm_glass_is_opaque_neutral_surface(0.04, 0.52, 1.0, 1.0));       /* systemBlue */

    assert(gm_glass_is_chromatic_cta_color(0.0, 0.47, 0.55, 1.0));           /* Google Maps teal FAB #00798C */
    assert(gm_glass_is_chromatic_cta_color(0.10, 0.45, 0.91, 1.0));          /* Google blue CTA */
    assert(!gm_glass_is_chromatic_cta_color(0.87, 0.96, 0.98, 1.0));         /* Pale cyan #DDF5FA is secondary */
    assert(!gm_glass_is_chromatic_cta_color(1.0, 1.0, 1.0, 1.0));            /* white neutral */
    assert(!gm_glass_is_chromatic_cta_color(0.85, 0.19, 0.15, 1.0));         /* red exit button is destructive */

    assert(gm_glass_is_google_tinted_secondary(0.87, 0.96, 0.98, 1.0));      /* #DDF5FA pale cyan */
    assert(gm_glass_is_google_tinted_secondary(0.76, 0.91, 1.00, 1.0));      /* #C2E7FF ice blue */
    assert(gm_glass_is_google_tinted_secondary(0.10, 0.23, 0.26, 1.0));      /* dark muted teal */
    assert(!gm_glass_is_google_tinted_secondary(0.0, 0.47, 0.55, 1.0));      /* strong primary teal */
    assert(!gm_glass_is_google_tinted_secondary(1.0, 1.0, 1.0, 1.0));        /* white neutral */
    assert(!gm_glass_is_google_tinted_secondary(0.85, 0.19, 0.15, 1.0));     /* exit red */

    assert(gm_glass_is_destructive_red(0.85, 0.19, 0.15, 1.0));
    assert(!gm_glass_is_destructive_red(0.0, 0.47, 0.55, 1.0));
    assert(!gm_glass_is_destructive_red(1.0, 1.0, 1.0, 1.0));

    assert(gm_glass_is_google_teal_foreground(0.0, 0.34, 0.40, 1.0));        /* #005766 */
    assert(gm_glass_is_google_teal_foreground(0.0, 0.47, 0.55, 1.0));        /* #00798C */
    assert(!gm_glass_is_google_teal_foreground(0.1, 0.1, 0.1, 1.0));
    assert(!gm_glass_is_google_teal_foreground(0.85, 0.19, 0.15, 1.0));

    /* Spring duration clamping */
    assert(fabs(gm_glass_spring_duration(0.20) - 0.36) < 0.001);
    assert(fabs(gm_glass_spring_duration(0.45) - 0.53) < 0.001);
    assert(fabs(gm_glass_spring_duration(0.90) - 0.55) < 0.001);
    assert(fabs(gm_glass_spring_duration(0.0) - 0.0) < 0.001);
    printf("PASS: test_liquid_glass_math\n");
}

int main(void) {
    test_country_normalization();
    test_mcc_mnc_normalization();
    test_country_case_preference();
    test_two_wheeler_keypaths();
    test_constants();
    test_sideload_persistence_policy();
    test_liquid_glass_math();
    printf("ALL 7 TEST SUITES PASSED\n");
    return 0;
}
