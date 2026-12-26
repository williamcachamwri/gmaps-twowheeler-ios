#include "GMMotoPolicy.h"

#include <ctype.h>
#include <stddef.h>
#include <string.h>

const char *const kGMMotoTargetCountryUpper = "VN";
const char *const kGMMotoTargetCountryLower = "vn";
const char *const kGMMotoTargetMCCString = "452";
const char *const kGMMotoTargetMNCString = "04";
const char *const kGMMotoTargetCarrierName = "Viettel";
const int32_t kGMMotoTargetMCCInt = 452;

bool gm_moto_is_valid_vn_country(const char *code) {
    if (code == NULL) {
        return false;
    }
    return ((code[0] == 'V' || code[0] == 'v') &&
            (code[1] == 'N' || code[1] == 'n') &&
            code[2] == '\0');
}

bool gm_moto_should_override_country(const char *code) {
    return !gm_moto_is_valid_vn_country(code);
}

bool gm_moto_is_valid_vn_mcc(const char *mcc) {
    if (mcc == NULL) {
        return false;
    }
    return strcmp(mcc, "452") == 0;
}

bool gm_moto_should_override_mcc(const char *mcc) {
    return !gm_moto_is_valid_vn_mcc(mcc);
}

bool gm_moto_is_valid_vn_mnc(const char *mnc) {
    if (mnc == NULL) {
        return false;
    }
    /* Known Vietnam ITU E.212 MNCs: Mobifone(01), Vinaphone(02), S-Fone(03),
     * Viettel(04), Vietnamobile(05), Gmobile(07), I-Telecom(08), Reddi/Wintel(09). */
    static const char *const kValidVnMncs[] = {
        "01", "02", "03", "04", "05", "07", "08", "09"
    };
    size_t count = sizeof(kValidVnMncs) / sizeof(kValidVnMncs[0]);
    for (size_t i = 0; i < count; i++) {
        if (strcmp(mnc, kValidVnMncs[i]) == 0) {
            return true;
        }
    }
    return false;
}

bool gm_moto_should_override_mnc(const char *mcc, const char *mnc) {
    if (gm_moto_is_valid_vn_mcc(mcc) && gm_moto_is_valid_vn_mnc(mnc)) {
        return false;
    }
    return true;
}

bool gm_moto_prefers_uppercase_country(const char *orig_code) {
    if (orig_code == NULL) {
        return false;
    }
    return (orig_code[0] >= 'A' && orig_code[0] <= 'Z' &&
            orig_code[1] >= 'A' && orig_code[1] <= 'Z' &&
            orig_code[2] == '\0');
}

static bool gm_str_has_token_suffix(const char *str, const char *token) {
    if (str == NULL || token == NULL) {
        return false;
    }
    size_t slen = strlen(str);
    size_t tlen = strlen(token);
    if (slen < tlen) {
        return false;
    }
    if (strcmp(str + (slen - tlen), token) != 0) {
        return false;
    }
    if (slen == tlen) {
        return true;
    }
    char prev = str[slen - tlen - 1];
    return (prev == '.' || prev == '/' || prev == ':');
}

bool gm_moto_is_two_wheeler_keypath(const char *key_path) {
    if (key_path == NULL || key_path[0] == '\0') {
        return false;
    }
    static const char *const kTokens[] = {
        "showTwoWheelerMode",
        "stickyEnableTwoWheelerMode",
        "enableTwoWheelerEnroute",
        "enableTwoWheelerCommute",
        "enableModePromos",
        "twoWheelerFeatures",
        "enableTwoWheeler",
        "show_two_wheeler_mode",
        "sticky_enable_two_wheeler_mode",
        "enable_two_wheeler_enroute",
        "enable_two_wheeler_commute",
        "two_wheeler_features",
    };
    size_t count = sizeof(kTokens) / sizeof(kTokens[0]);
    for (size_t i = 0; i < count; i++) {
        if (gm_str_has_token_suffix(key_path, kTokens[i])) {
            return true;
        }
    }
    return false;
}

bool gm_moto_should_rewrite_access_group(const char *group, const char *own_group) {
    if (group == NULL || group[0] == '\0') {
        return false;
    }
    if (own_group != NULL && own_group[0] != '\0' && strcmp(group, own_group) == 0) {
        return false;
    }
    return true;
}

bool gm_moto_is_restricted_sso_access_group(const char *group) {
    if (group == NULL || group[0] == '\0') {
        return false;
    }
    return gm_str_has_token_suffix(group, "com.google.common.SSO.restricted");
}

bool gm_moto_is_app_group_identifier(const char *suite_or_group) {
    if (suite_or_group == NULL) {
        return false;
    }
    return strncmp(suite_or_group, "group.", 6) == 0 && suite_or_group[6] != '\0';
}

bool gm_moto_sanitize_group_id(const char *group_id, char *out_buf, size_t out_size) {
    if (group_id == NULL || group_id[0] == '\0' || out_buf == NULL || out_size < 2) {
        return false;
    }
    size_t w = 0;
    for (size_t r = 0; group_id[r] != '\0'; r++) {
        unsigned char ch = (unsigned char)group_id[r];
        if (w + 1 >= out_size) {
            return false;
        }
        if ((ch >= 'A' && ch <= 'Z') ||
            (ch >= 'a' && ch <= 'z') ||
            (ch >= '0' && ch <= '9') ||
            ch == '.' || ch == '_' || ch == '-') {
            out_buf[w++] = (char)ch;
        } else {
            out_buf[w++] = '_';
        }
    }
    out_buf[w] = '\0';
    if (strcmp(out_buf, ".") == 0 || strcmp(out_buf, "..") == 0 || strstr(out_buf, "..") != NULL) {
        return false;
    }
    return w > 0;
}
