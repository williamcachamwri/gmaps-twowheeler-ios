#!/usr/bin/env bash
set -euo pipefail

# Xcode Run Script Build Phase:
#   1. Incrementally compiles GMapsMoto.dylib (< 1s)
#   2. Extracts the decrypted Google Maps IPA ONCE into .cache/maps_base.app
#      (strips PlugIns/Watch, injects LC_LOAD_DYLIB, sets UIDesignRequiresCompatibility=false)
#   3. Rsyncs the cached bundle into Xcode's ${TARGET_BUILD_DIR}/${WRAPPER_NAME}
#   4. Copies GMapsMoto.dylib, patches CFBundleIdentifier, and signs nested frameworks/dylib
#      so Xcode's final CodeSign step signs the app bundle and installs directly to iPhone.

if [[ "${ACTION:-build}" == "clean" ]]; then
    exit 0
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
CACHE_DIR="${REPO_ROOT}/.cache"
CACHE_APP="${CACHE_DIR}/maps_base.app"
CACHE_STAMP="${CACHE_DIR}/ipa_stamp.txt"
DYLIB_OUT_DIR="${CACHE_DIR}/dylib_out"
DYLIB_BUILD_DIR="${CACHE_DIR}/dylib_build"

if [[ -z "${GMAPS_SOURCE_IPA:-}" || ! -f "${GMAPS_SOURCE_IPA}" ]]; then
    echo "error: GMAPS_SOURCE_IPA is missing or not found: '${GMAPS_SOURCE_IPA:-}'" >&2
    echo "error: Copy xcode/Local.xcconfig.example to xcode/Local.xcconfig and set GMAPS_SOURCE_IPA." >&2
    exit 1
fi

mkdir -p "${CACHE_DIR}" "${DYLIB_OUT_DIR}" "${DYLIB_BUILD_DIR}"

# 1. Build GMapsMoto.dylib (skips host tests if GMAPS_SKIP_TESTS=1 for sub-second iteration)
DYLIB_PATH="${DYLIB_OUT_DIR}/GMapsMoto.dylib"
NEEDS_DYLIB_BUILD=1
if [[ -f "${DYLIB_PATH}" ]]; then
    NEWEST_SRC="$(find "${REPO_ROOT}/src" "${REPO_ROOT}/tests" -type f \( -name '*.c' -o -name '*.h' -o -name '*.m' -o -name '*.swift' \) -newer "${DYLIB_PATH}" | head -n 1 || true)"
    if [[ -z "${NEWEST_SRC}" ]]; then
        NEEDS_DYLIB_BUILD=0
    fi
fi

if [[ "${NEEDS_DYLIB_BUILD}" -eq 1 ]]; then
    echo "==> [GMapsMoto] Building GMapsMoto.dylib"
    env -i PATH="/usr/bin:/bin:/usr/sbin:/sbin" HOME="${HOME}" \
        "${REPO_ROOT}/scripts/build.sh" "${DYLIB_OUT_DIR}" "${DYLIB_BUILD_DIR}"
else
    echo "==> [GMapsMoto] GMapsMoto.dylib is up to date"
fi

# 2. Extract and pre-patch decrypted Google Maps IPA once into .cache/maps_base.app
CUR_STAMP="$(python3 -c 'import os, sys; p = os.path.realpath(sys.argv[1]); st = os.stat(p); print(f"{p}|{st.st_size}|{int(st.st_mtime)}")' "${GMAPS_SOURCE_IPA}")"
PREV_STAMP=""
if [[ -f "${CACHE_STAMP}" ]]; then
    PREV_STAMP="$(cat "${CACHE_STAMP}")"
fi

if [[ ! -d "${CACHE_APP}" || "${CUR_STAMP}" != "${PREV_STAMP}" ]]; then
    echo "==> [GMapsMoto] Extracting base Google Maps IPA once into ${CACHE_APP}"
    STAGE_TMP="$(mktemp -d "${CACHE_DIR}/stage.XXXXXX")"
    trap 'rm -rf "${STAGE_TMP}"' EXIT

    /usr/bin/unzip -q "${GMAPS_SOURCE_IPA}" -d "${STAGE_TMP}"
    EXTRACTED_APP="${STAGE_TMP}/Payload/maps.app"
    if [[ ! -d "${EXTRACTED_APP}" ]]; then
        echo "error: Payload/maps.app not found in ${GMAPS_SOURCE_IPA}" >&2
        exit 1
    fi

    # Strip extensions & watch app so a single App ID / Personal Team profile signs cleanly
    rm -rf "${EXTRACTED_APP}/PlugIns" "${EXTRACTED_APP}/Watch" "${EXTRACTED_APP}/_CodeSignature" "${EXTRACTED_APP}/SC_Info"

    # Inject LC_LOAD_DYLIB @rpath/GMapsMoto.dylib & opt Info.plist into native iOS 26/27 Liquid Glass
    python3 - "${REPO_ROOT}/scripts" "${EXTRACTED_APP}" <<'PY'
import os, sys
sys.path.insert(0, sys.argv[1])
import package
app_dir = sys.argv[2]
bin_path = os.path.join(app_dir, "maps")
package.inject_lc_load_dylib(bin_path, "@rpath/GMapsMoto.dylib")
os.chmod(bin_path, 0o755)
package.enable_ios26_liquid_glass_plist(os.path.join(app_dir, "Info.plist"))
PY

    rm -rf "${CACHE_APP}"
    mv "${EXTRACTED_APP}" "${CACHE_APP}"
    printf '%s' "${CUR_STAMP}" > "${CACHE_STAMP}"
    rm -rf "${STAGE_TMP}"
    trap - EXIT
else
    echo "==> [GMapsMoto] Reusing cached base Google Maps bundle (.cache/maps_base.app)"
fi

# 3. Sync cached maps.app into Xcode's build product (preserving Xcode's embedded.mobileprovision)
echo "==> [GMapsMoto] Syncing patched maps.app into ${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}"
/usr/bin/rsync -a --delete \
    --exclude='embedded.mobileprovision' \
    --exclude='_CodeSignature' \
    "${CACHE_APP}/" "${APP_BUNDLE}/"

# 4. Install freshly built GMapsMoto.dylib
mkdir -p "${APP_BUNDLE}/Frameworks"
cp -f "${DYLIB_PATH}" "${APP_BUNDLE}/Frameworks/GMapsMoto.dylib"
chmod 755 "${APP_BUNDLE}/Frameworks/GMapsMoto.dylib"
chmod 755 "${APP_BUNDLE}/maps"

# 5. Align Info.plist with Xcode's Bundle ID and clean device restrictions
python3 - "${APP_BUNDLE}/Info.plist" "${PRODUCT_BUNDLE_IDENTIFIER}" <<'PY'
import plistlib, sys
plist_path, bundle_id = sys.argv[1], sys.argv[2]
with open(plist_path, "rb") as f:
    pl = plistlib.load(f)
pl["CFBundleIdentifier"] = bundle_id
pl["CFBundleExecutable"] = "maps"
pl["UIDesignRequiresCompatibility"] = False
pl.pop("UISupportedDevices", None)
with open(plist_path, "wb") as f:
    plistlib.dump(pl, f, fmt=plistlib.FMT_BINARY)
print(f"  [ok] Info.plist CFBundleIdentifier={bundle_id}, UIDesignRequiresCompatibility=False")
PY

# 6. Sign all nested frameworks and dylibs with Xcode's selected signing identity
SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [[ -z "${SIGN_ID}" ]]; then
    SIGN_ID="-"
fi

echo "==> [GMapsMoto] Signing nested Frameworks & GMapsMoto.dylib with identity ${SIGN_ID}"
for fw in "${APP_BUNDLE}/Frameworks/"*.framework; do
    if [[ -d "${fw}" ]]; then
        rm -rf "${fw}/_CodeSignature"
        /usr/bin/codesign --force --sign "${SIGN_ID}" --timestamp=none --generate-entitlement-der "${fw}"
    fi
done
for dl in "${APP_BUNDLE}/Frameworks/"*.dylib; do
    if [[ -f "${dl}" ]]; then
        /usr/bin/codesign --force --sign "${SIGN_ID}" --timestamp=none --generate-entitlement-der "${dl}"
    fi
done

echo "==> [GMapsMoto] Ready for Xcode final CodeSign & install"
