#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ROOT_DIR="$(cd "${PKG_DIR}/../.." && pwd)"
APP_NAME="SyncTheaterHost"
APP_BUNDLE="${PKG_DIR}/dist/${APP_NAME}.app"
ICONSET_DIR="${PKG_DIR}/dist/AppIcon.iconset"
ICNS_FILE="${PKG_DIR}/dist/AppIcon.icns"

echo "Building ${APP_NAME} (release)..."
swift build --package-path "${PKG_DIR}" -c release --product "${APP_NAME}"

BIN_PATH="$(swift build --package-path "${PKG_DIR}" -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

rm -rf "${APP_BUNDLE}" "${ICONSET_DIR}" "${ICNS_FILE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PKG_DIR}/Sources/SyncTheaterHost/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
printf "APPL????" > "${APP_BUNDLE}/Contents/PkgInfo"

# Generate matching AppIcon.icns
swift "${SCRIPT_DIR}/generate-mac-icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
rm -rf "${ICONSET_DIR}"

# Bundle latest release Android APK if available for zero-USB Wi-Fi sharing (:9001)
APK_SRC="${ROOT_DIR}/native/client-android/dist/SyncTheater-1.0.0-mvp.apk"
if [[ -f "${APK_SRC}" ]]; then
  cp "${APK_SRC}" "${APP_BUNDLE}/Contents/Resources/SyncTheater.apk"
  echo "Bundled Android APK into Resources/SyncTheater.apk"
fi

codesign --force --deep --sign - "${APP_BUNDLE}"

ZIP_PATH="${PKG_DIR}/dist/SyncTheaterHost-macOS.zip"
rm -f "${ZIP_PATH}"
ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

echo "Built bundle: ${APP_BUNDLE}"
echo "Built archive: ${ZIP_PATH}"
echo "Launch with : open \"${APP_BUNDLE}\""
