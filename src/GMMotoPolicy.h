#ifndef GM_MOTO_POLICY_H
#define GM_MOTO_POLICY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

extern const char *const kGMMotoTargetCountryUpper;
extern const char *const kGMMotoTargetCountryLower;
extern const char *const kGMMotoTargetMCCString;
extern const char *const kGMMotoTargetMNCString;
extern const char *const kGMMotoTargetCarrierName;
extern const int32_t kGMMotoTargetMCCInt;

/* Returns true if code is "VN" or "vn" (exact 2-char ISO-3166-1 alpha-2). */
bool gm_moto_is_valid_vn_country(const char *code);

/* Returns true if country code is missing, redacted ("--", "zz"), or non-VN. */
bool gm_moto_should_override_country(const char *code);

/* Returns true if mcc is exact "452" (Vietnam ITU E.212 MCC). */
bool gm_moto_is_valid_vn_mcc(const char *mcc);

/* Returns true if mcc is missing, redacted ("65535"), or non-452. */
bool gm_moto_should_override_mcc(const char *mcc);

/* Returns true if mnc is a known valid 2-digit Vietnam MNC. */
bool gm_moto_is_valid_vn_mnc(const char *mnc);

/*
 * Returns true if MNC should be replaced with default VN MNC ("04").
 * Preserves an existing valid Vietnam MNC when MCC is already "452".
 */
bool gm_moto_should_override_mnc(const char *mcc, const char *mnc);

/*
 * Returns true if the input country code consists of 2 ASCII uppercase letters
 * (used to preserve caller casing convention when overriding SIMCountryCode).
 */
bool gm_moto_prefers_uppercase_country(const char *orig_code);

/*
 * Returns true if keyPath corresponds to a verified Google Maps two-wheeler
 * boolean parameter in GMSClientParametersFlagDataSource.
 */
bool gm_moto_is_two_wheeler_keypath(const char *key_path);

/*
 * Returns true if an explicit kSecAttrAccessGroup string should be rewritten
 * to the app's own default keychain access group (to avoid errSecMissingEntitlement
 * -34018 on sideloaded installs while leaving ungrouped probe queries untouched).
 */
bool gm_moto_should_rewrite_access_group(const char *group, const char *own_group);

/*
 * Returns true if group targets Google's restricted SSO keychain group
 * (suffix ".com.google.common.SSO.restricted" or exact "com.google.common.SSO.restricted"),
 * so restricted queries stay isolated from normal signed-in identities.
 */
bool gm_moto_is_restricted_sso_access_group(const char *group);

/*
 * Returns true if suite_or_group is an iOS App Group identifier ("group.<...>").
 */
bool gm_moto_is_app_group_identifier(const char *suite_or_group);

/*
 * Sanitizes an App Group identifier into a safe single-segment directory name
 * inside the app's own sandbox container (blocks path traversal and slashes).
 */
bool gm_moto_sanitize_group_id(const char *group_id, char *out_buf, size_t out_size);

#ifdef __cplusplus
}
#endif

#endif /* GM_MOTO_POLICY_H */
