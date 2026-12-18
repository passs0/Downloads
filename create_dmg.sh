#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Downloads"
DEFAULT_VER=$(awk '/CFBundleShortVersionString/{getline; gsub(/.*<string>|<\/string>.*/, ""); print; exit}' build_app.sh)
VERSION="${1:-${DEFAULT_VER:-1.5.11}}"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
DIST_DIR="dist"
BUILD_DIR="build"

if [ ! -d "${BUILD_DIR}/${APP_NAME}.app" ]; then
    echo "==> Building ${APP_NAME}.app..."
    ./build_app.sh
fi

echo "==> Packaging ${DMG_NAME}..."
rm -rf "${DIST_DIR}"
mkdir -p "${DIST_DIR}"

STAGING_DIR="$(mktemp -d -t downloads_dmg_staging.XXXXXX)"
trap 'rm -rf "${STAGING_DIR}"' EXIT

cp -R "${BUILD_DIR}/${APP_NAME}.app" "${STAGING_DIR}/"
ln -s /Applications "${STAGING_DIR}/Applications"

hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DIST_DIR}/${DMG_NAME}"

echo "==> Generated DMG at: ${DIST_DIR}/${DMG_NAME}"
