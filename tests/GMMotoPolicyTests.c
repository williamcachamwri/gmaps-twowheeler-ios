#include "../src/GMMotoPolicy.h"

#include <assert.h>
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

int main(void) {
    test_country_normalization();
    test_mcc_mnc_normalization();
    test_country_case_preference();
    test_two_wheeler_keypaths();
    test_constants();
    test_sideload_persistence_policy();
    printf("ALL 6 TEST SUITES PASSED\n");
    return 0;
}
