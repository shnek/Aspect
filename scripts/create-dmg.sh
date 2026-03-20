#!/usr/bin/env bash
#
# create-dmg.sh
# Builds the Aspect macOS app in Release configuration and packages it
# into a distributable .dmg with a drag-to-Applications layout.
#
# Usage: ./scripts/create-dmg.sh
# Output: build/Aspect.dmg
#
# Requirements:
#   - Xcode command-line tools installed
#   - Valid signing identity (or use CODE_SIGN_IDENTITY="" for ad-hoc)
#

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

PROJECT="${PROJECT_ROOT}/Aspect.xcodeproj"
SCHEME="Aspect"
CONFIGURATION="Release"
APP_NAME="Aspect"

BUILD_DIR="${PROJECT_ROOT}/build"
ARCHIVE_PATH="${BUILD_DIR}/${APP_NAME}.xcarchive"
EXPORT_PATH="${BUILD_DIR}/export"
DMG_STAGING="${BUILD_DIR}/dmg-staging"
DMG_OUTPUT="${BUILD_DIR}/${APP_NAME}.dmg"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

log() { echo "[create-dmg] $*"; }

cleanup() {
    log "Cleaning up temporary files..."
    rm -rf "${ARCHIVE_PATH}" "${EXPORT_PATH}" "${DMG_STAGING}"
}

# Register cleanup to run on exit (success or failure)
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Step 0 — Load .env and generate Secrets.xcconfig
# ---------------------------------------------------------------------------

log "Generating Config/Secrets.xcconfig..."
"${SCRIPT_DIR}/generate-xcconfig.sh"

# ---------------------------------------------------------------------------
# Step 1 — Prepare build directory
# ---------------------------------------------------------------------------

log "Creating build directory at ${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

# Remove any previous .dmg so hdiutil does not prompt to overwrite
rm -f "${DMG_OUTPUT}"

# ---------------------------------------------------------------------------
# Step 2 — Archive
# ---------------------------------------------------------------------------

log "Archiving ${SCHEME} (${CONFIGURATION})..."

xcodebuild archive \
    -project "${PROJECT}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -archivePath "${ARCHIVE_PATH}" \
    -destination "generic/platform=macOS" \
    CODE_SIGN_IDENTITY="Aspect Development" \
    MACOSX_DEPLOYMENT_TARGET=14.0 \
    | xcpretty 2>/dev/null || true   # xcpretty is optional; raw output shown if absent

# Verify the archive was created
if [[ ! -d "${ARCHIVE_PATH}" ]]; then
    echo "ERROR: Archive not found at ${ARCHIVE_PATH}" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Step 3 — Export the .app from the archive
# ---------------------------------------------------------------------------

log "Exporting .app from archive..."

# Build an exportOptions plist on the fly (non-sandboxed, no signing)
EXPORT_OPTIONS_PLIST="${BUILD_DIR}/ExportOptions.plist"
cat > "${EXPORT_OPTIONS_PLIST}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>teamID</key>
    <string></string>
</dict>
</plist>
PLIST

# Fall back to a direct copy from the archive Products folder, which is
# simpler and does not require an Apple Developer account.
APP_IN_ARCHIVE="${ARCHIVE_PATH}/Products/Applications/${APP_NAME}.app"

if [[ ! -d "${APP_IN_ARCHIVE}" ]]; then
    echo "ERROR: .app not found inside archive at ${APP_IN_ARCHIVE}" >&2
    exit 1
fi

mkdir -p "${EXPORT_PATH}"
cp -R "${APP_IN_ARCHIVE}" "${EXPORT_PATH}/"

APP_PATH="${EXPORT_PATH}/${APP_NAME}.app"
log "Exported app: ${APP_PATH}"

# ---------------------------------------------------------------------------
# Step 4 — Stage the DMG contents
# ---------------------------------------------------------------------------

log "Staging DMG contents..."
rm -rf "${DMG_STAGING}"
mkdir -p "${DMG_STAGING}"

# Copy the .app into the staging folder
cp -R "${APP_PATH}" "${DMG_STAGING}/"

# Add a symlink to /Applications for drag-to-install UX
ln -s /Applications "${DMG_STAGING}/Applications"

# ---------------------------------------------------------------------------
# Step 5 — Create the DMG
# ---------------------------------------------------------------------------

log "Creating DMG at ${DMG_OUTPUT}..."

hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${DMG_STAGING}" \
    -ov \
    -format UDBZ \
    "${DMG_OUTPUT}"

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------

log "Done. DMG created at:"
log "  ${DMG_OUTPUT}"
