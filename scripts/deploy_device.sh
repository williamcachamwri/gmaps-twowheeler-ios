#!/usr/bin/env bash
set -euo pipefail

# One-command build + direct install to a paired iPhone via Xcode & devicectl.
# Usage:
#   ./scripts/deploy_device.sh [--launch] [--console] [--device <UDID>]

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="${REPO_ROOT}/xcode/GMapsMoto.xcodeproj"
DERIVED_DATA="${REPO_ROOT}/.cache/DerivedData"
SCHEME="GMapsMoto"

LAUNCH=0
CONSOLE=0
DEVICE_ID=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --launch) LAUNCH=1; shift ;;
        --console) LAUNCH=1; CONSOLE=1; shift ;;
        --device) DEVICE_ID="$2"; shift 2 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

if [[ ! -f "${REPO_ROOT}/xcode/Local.xcconfig" ]]; then
    echo "error: Missing xcode/Local.xcconfig. Copy xcode/Local.xcconfig.example and fill in your Team ID & IPA path." >&2
    exit 1
fi

if [[ -z "${DEVICE_ID}" ]]; then
    DEVICE_ID="$(xcrun devicectl list devices 2>/dev/null | awk '/(connected|available \(paired\))/ && /physical/ {print $3; exit}')"
fi

if [[ -z "${DEVICE_ID}" ]]; then
    echo "error: No paired physical iPhone found via 'xcrun devicectl list devices'." >&2
    exit 1
fi

echo "==> Target iPhone: ${DEVICE_ID}"
echo "==> Building & signing via xcodebuild..."
xcodebuild \
    -project "${PROJECT}" \
    -scheme "${SCHEME}" \
    -configuration Debug \
    -destination "id=${DEVICE_ID}" \
    -derivedDataPath "${DERIVED_DATA}" \
    -allowProvisioningUpdates \
    build

APP_PATH="${DERIVED_DATA}/Build/Products/Debug-iphoneos/maps.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_PATH}/Info.plist")"

echo "==> Installing ${APP_PATH} (${BUNDLE_ID}) directly to iPhone..."
xcrun devicectl device install app --device "${DEVICE_ID}" "${APP_PATH}"

if [[ "${LAUNCH}" -eq 1 ]]; then
    if [[ "${CONSOLE}" -eq 1 ]]; then
        echo "==> Launching ${BUNDLE_ID} with live console (Ctrl+C to detach)..."
        xcrun devicectl device process launch --console --terminate-existing --device "${DEVICE_ID}" "${BUNDLE_ID}"
    else
        echo "==> Launching ${BUNDLE_ID}..."
        xcrun devicectl device process launch --terminate-existing --device "${DEVICE_ID}" "${BUNDLE_ID}"
    fi
fi
